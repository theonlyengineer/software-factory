#!/usr/bin/env bash
# machine.sh   (`factory machine ...`)  OPTIONAL: more machines for one factory. One machine is a complete factory and never
# needs this command. Every extra machine joins the same way, and the factory goes on without it when it is gone.
#   join --role verifier|builder --name <name>   run ON THE NEW MACHINE, in its own clone. Configures it, checks it, proves it with
#                                                one real job and registers it. Safe to repeat: it continues after a repair.
#   list                                         the machines that joined, whether they answer, and what they run
#   leave                                        run ON THE MACHINE: stop its daemons, take it off the list
#   remove <name>                                from any machine: take one off the list that no longer exists
# Roles: verifier = runs the critical tests of the others' deliveries; builder = runs its own lanes and delivers them itself.
# The git remote is the only connection. What is particular to a machine is in .factory/machine.conf, which never goes into git.
# Exit: 0 done/READY; 1 not ready (see the FAIL lines); 2 wrong use.
. "$(dirname "$0")/lib/common.sh"
usage() { echo "usage: factory machine join --role verifier|builder --name <name> | list | leave | remove <name>" >&2; exit 2; }
[ -z "${FACTORY_AGENT_RUN:-}" ] || { echo "refused: an agent run does not manage machines" >&2; exit 1; }
sub=${1:-}; [ $# -gt 0 ] && shift
mc="$FACTORY_DIR/machine.conf"
drop_ref() { git -C "$REPO" push -q "$REMOTE" ":refs/factory/machines/$1" 2>/dev/null; git -C "$REPO" update-ref -d "refs/factory/machines/$1" 2>/dev/null; }

case "$sub" in
  join)
    role=""; name=""
    while [ $# -gt 0 ]; do case "$1" in --role) role=${2:-}; shift 2 || usage ;; --name) name=${2:-}; shift 2 || usage ;; *) usage ;; esac; done
    case "$role" in verifier|builder) ;; *) usage ;; esac
    case "$name" in ''|*[!a-z0-9-]*|-*) echo "a name has lower-case letters, digits and hyphens (it is visible to everyone who can read the repository)" >&2; exit 2 ;; esac
    bad=0; ok() { echo "OK    $*"; }; fail() { echo "FAIL  $*"; bad=1; }
    stop_if_bad() { [ $bad = 0 ] || { echo "machine: NOT READY. Repair the FAIL lines and run the same command again."; exit 1; }; }
    here=$(git -C "$FACTORY_DIR" rev-parse --show-toplevel 2>/dev/null) || { echo "machine: $FACTORY_DIR is not inside a clone of the project" >&2; exit 2; }
    [ -z "$(list_runs lane | grep -v '^keepawake '; list_runs build; list_runs fix; list_runs deliver)" ] || { echo "machine: a factory is running here; stop it first (factory stop --all)" >&2; exit 2; }

    echo "== 1/5 configuration"
    # shellcheck disable=SC1090
    shared=$(REPO=""; . "$FACTORY_CONF" >/dev/null 2>&1; printf '%s' "$REPO")
    id=$( [ -f "$mc" ] && . "$mc"; printf '%s' "${MACHINE_ID:-}"); [ -n "$id" ] || id="$(date +%s)$$"
    {
      echo "# This machine only; written by 'factory machine join'. Overrides factory.conf. Never commit it."
      printf 'MACHINE_NAME=%q\nMACHINE_ROLE=%q\nMACHINE_ID=%q\nREPO=%q\n' "$name" "$role" "$id" "$here"
      # settings that point into the other machine's checkout point into this one
      for v in PLAN_DIR WORKTREES STATE_DIR AGENT_SETTINGS; do
        val=$(unset "$v"; REPO=""; . "$FACTORY_CONF" >/dev/null 2>&1; eval "printf '%s' \"\${$v:-}\"")
        case "$val" in "$shared"|"$shared"[/-]*) printf '%s=%q\n' "$v" "$here${val#"$shared"}" ;; esac
      done
      echo 'QUEUES=$FACTORY_DIR/state/queues      # this machine has its own lanes, it does not start those of another one'
      [ "$role" = verifier ] && echo 'VERIFY_MODE=local                     # it runs the tests itself, whatever the builders do'
      echo '# Your own lines for this machine go below (HEAVY_LOCK, DISK_PATH, STACK_MEM_GB, AGENT_ADAPTER ...); a repeated join keeps them.'
      # everything after the marker line, also when somebody wrote the file by hand and the marker is its first line
      [ -f "$mc" ] && awk 'own; /^# Your own lines/ { own = 1 }' "$mc" | grep -v '^MACHINE_READY='
    } > "$mc.new"; mv "$mc.new" "$mc"
    unset FACTORY_COMMON_LOADED; . "$FACTORY_BIN/lib/common.sh"
    # everything below must act on THIS clone, never on the checkout that the shared configuration names
    [ "$MACHINE_NAME" = "$name" ] && [ "$REPO" = "$here" ] || { echo "machine: $mc could not be written or read" >&2; exit 1; }
    mkdir -p "$QUEUES"
    exclude=$(git -C "$REPO" rev-parse --path-format=absolute --git-path info/exclude); mkdir -p "$(dirname "$exclude")"
    for l in .factory/state/ .factory/machine.conf; do grep -qxF "$l" "$exclude" 2>/dev/null || echo "$l" >> "$exclude"; done
    ok "$mc written ($role $name)"
    if [ "$shared" != "$here" ]; then
      left=$(grep -vE '^[[:space:]]*(#|(export )?(REPO|PLAN_DIR|WORKTREES|STATE_DIR|AGENT_SETTINGS)=)' "$FACTORY_CONF" | grep -F "$shared/" | cut -d= -f1 | tr '\n' ' ')
      [ -z "$left" ] || fail "factory.conf names a folder of another machine in: $left(write \$REPO/... or \$FACTORY_DIR/... there, or set them in machine.conf)"
    fi

    echo "== 2/5 repository"
    if git -C "$REPO" fetch -q "$REMOTE" 2>/dev/null; then ok "the remote answers"; else fail "the remote $REMOTE does not answer (network, credentials)"; fi
    for b in "$INTEGRATION_BRANCH" "$PRODUCTION_BRANCH"; do
      git -C "$REPO" rev-parse -q --verify "refs/heads/$b" >/dev/null || git -C "$REPO" branch -q "$b" "$REMOTE/$b" 2>/dev/null || fail "no branch $b here or on $REMOTE"
    done
    stop_if_bad
    if [ -n "$(git -C "$REPO" status --porcelain --untracked-files=no)" ]; then fail "the checkout has uncommitted changes"
    elif git -C "$REPO" switch -q "$INTEGRATION_BRANCH" 2>/dev/null && git -C "$REPO" merge -q --ff-only "$REMOTE/$INTEGRATION_BRANCH" >/dev/null 2>&1; then ok "on $INTEGRATION_BRANCH, same as the remote"
    else fail "the checkout cannot follow $REMOTE/$INTEGRATION_BRANCH"; fi
    if git -C "$REPO" push -q "$REMOTE" "HEAD:refs/factory/probe/$name" 2>/dev/null; then git -C "$REPO" push -q "$REMOTE" ":refs/factory/probe/$name" 2>/dev/null; ok "may write factory refs on the remote"
    else fail "may not push to $REMOTE (this machine needs write access)"; fi
    machines_fetch; other=$(machine_field "$name" id)
    [ -z "$other" ] || [ "$other" = "$MACHINE_ID" ] || fail "the name $name belongs to another machine (choose another, or: factory machine remove $name)"
    "$FACTORY_BIN/install-hooks.sh" "$REPO" >/dev/null && ok "git hooks installed" || fail "the git hooks could not be installed"

    echo "== 3/5 machine and tools"
    "$FACTORY_BIN/preflight.sh" | grep -v '^Next:' ; [ "${PIPESTATUS[0]}" = 0 ] || bad=1
    if [ -n "$CMD_MACHINE_CHECK" ]; then if run_cmd "$CMD_MACHINE_CHECK" "$REPO"; then ok "the project's own machine check passed"; else fail "the project's own machine check failed (CMD_MACHINE_CHECK)"; fi
    else echo "WARN  no CMD_MACHINE_CHECK: nothing says what else this project needs here (SDKs, images, secrets)"; fi
    stop_if_bad

    echo "== 4/5 proof"
    if [ "$role" = verifier ]; then
      sha=$(git -C "$REPO" rev-parse "$INTEGRATION_BRANCH"); echo "running the critical tests on the current $INTEGRATION_BRANCH, as for a delivery"
      CODE=0; "$FACTORY_BIN/heavy" "$FACTORY_BIN/critical-e2e.sh" "$sha" > "$RUNS/machine-proof.log" 2>&1 || CODE=$?
      case $CODE in 0) ok "the critical tests pass here" ;;
        1) tail -5 "$RUNS/machine-proof.log"; fail "critical tests fail here on a commit that is already integrated: this machine differs from the others ($RUNS/machine-proof.log)" ;;
        *) tail -5 "$RUNS/machine-proof.log"; fail "the critical tests could not run here ($RUNS/machine-proof.log)" ;; esac
    else "$FACTORY_BIN/agent-smoke.sh" || bad=1; fi
    stop_if_bad

    echo "== 5/5 registration"
    echo "MACHINE_READY=1" >> "$mc"
    if machine_beat; then ok "registered as $name"; else fail "the registration could not be pushed"; stop_if_bad; fi
    echo "machine: READY. Now, here:"
    echo "  $FACTORY_BIN/factory start && $FACTORY_BIN/factory schedule --install"
    if [ "$role" = verifier ]; then [ "$(. "$FACTORY_CONF" >/dev/null 2>&1; echo "$VERIFY_MODE")" = remote ] || echo "  and once, in the shared factory.conf: VERIFY_MODE=remote"
    else echo "  $FACTORY_BIN/factory queue <lane> <story>...     (stories no other machine has in its queues)"; fi
    ;;
  list)
    machines_fetch || echo "(the remote does not answer; this is the last known state)"
    n=0; v=$(factory_version)
    for m in $(machine_names); do
      n=$((n + 1)); age=$(machine_age_min "$m"); state=answers
      [ "$age" -lt "$MACHINE_STALE_MIN" ] || state="SILENT"
      [ "$age" -ge -2 ] || state="CLOCK DIFFERS"
      [ "$(machine_field "$m" version)" = "$v" ] || state="$state, other script version"
      echo "$m  $(machine_field "$m" role)  $state (${age} min ago)  $(machine_field "$m" os), $(machine_field "$m" cpus) cpus, $(machine_field "$m" mem) GB"
    done
    [ $n -gt 0 ] || echo "no extra machines: this factory runs on one machine, which is all it needs"
    ;;
  leave)
    [ -n "$MACHINE_NAME" ] || { echo "machine: this one never joined" >&2; exit 2; }
    busy="$(list_runs lane | awk '$1!="supervisor" && $1!="janitor" && $1!="keepawake" && $1!="verifier"'; list_runs build; list_runs fix; list_runs deliver; waiting_stories)"
    [ -z "$busy" ] || { printf 'machine: there is unfinished work here; let it finish (factory hold starts ...) or move it first:\n%s\n' "$busy" >&2; exit 1; }
    "$FACTORY_BIN/factory" stop; drop_ref "$MACHINE_NAME"; mv "$mc" "$mc.left"
    echo "machine: $MACHINE_NAME left. The others go on; the clone can be deleted."
    ;;
  remove) [ -n "${1:-}" ] || usage; machines_fetch; [ -n "$(machine_field "$1" role)" ] || { echo "machine: no machine named $1" >&2; exit 1; }; drop_ref "$1"; echo "machine: $1 removed from the list" ;;
  *) usage ;;
esac
