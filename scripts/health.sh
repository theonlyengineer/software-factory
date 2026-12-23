#!/usr/bin/env bash
# health.sh [--fix] [--short]   One-shot health report; exit 0 healthy, 1 degraded, 2 broken.
# This is the check the coordinating agent runs on a schedule (every 30 minutes) and acts on WITHOUT asking. Tag meaning:
#   OK    nothing to do        INFO  state worth knowing        WARN  act soon        FAIL  broken, act now
# --fix repairs what is safe to repair: restarts a dead supervisor/janitor, removes stale locks, starts idle lanes.
# Rule for the reader: say nothing when everything is OK; tell the owner when a release went out or when something broke
# that could not be fixed. Fix first, report after.
. "$(dirname "$0")/lib/common.sh"
FIX=0; SHORT=0
for a in "$@"; do case "$a" in --fix) FIX=1 ;; --short) SHORT=1 ;; esac; done
worst=0
out() { local tag=$1; shift; echo "$tag $*"; case "$tag" in WARN) [ $worst -lt 1 ] && worst=1 ;; FAIL) worst=2 ;; esac; }

# holds and pauses come first: they explain everything below
for h in starts deliveries releases; do hold_active $h && out WARN "$(hold_text $h)"; done
[ -f "$AGENT_PAUSE" ] && out FAIL "the agent is not available for $(file_age_min "$AGENT_PAUSE") min, lanes wait and probe: $(head -1 "$AGENT_PAUSE" | cut -c1-160)"
# daemons
ver=$(factory_version)
for d in $(role_daemons); do
  if pid_running lane "$d"; then
    out OK "$d running (pid $(pid_of lane "$d"))"
    if [ -f "$STATE_DIR/$d.version" ] && [ "$(cat "$STATE_DIR/$d.version")" != "$ver" ]; then out WARN "$d still runs the scripts from before the last update: factory restart"; fi
  else
    out FAIL "$d is not running"
    if [ $FIX = 1 ]; then
      (cd "$FACTORY_BIN" && nohup "./$(daemon_script "$d")" > "$STATE_DIR/$d.out" 2>&1 < /dev/null &); out INFO "$d restarted"
    fi
  fi
done
# other machines, only when this factory uses them
if [ "$VERIFY_MODE" = remote ]; then
  if verifier_answers; then out OK "a verifier answers"
  elif [ "$VERIFY_FALLBACK" = 1 ]; then out WARN "no verifier answers: the critical tests run on this machine, slower but nothing stops (factory machine list)"
  else out FAIL "no verifier answers and VERIFY_FALLBACK=0: nothing can be delivered (factory machine list)"; fi
fi
hw=$(git -C "$REPO" config --get factory.hooksPath 2>/dev/null)
[ -z "$hw" ] || [ "$(git -C "$REPO" config --get core.hooksPath 2>/dev/null)" = "$hw" ] || { out FAIL "the factory's git hooks are switched off (a hook manager set core.hooksPath)"; [ $FIX = 1 ] && hooks_restore && out INFO "git hooks restored"; }
# lanes and runs
nb=$(list_runs build | wc -l | tr -d ' '); nf=$(list_runs fix | wc -l | tr -d ' ')
paused=0; for k in build fix; do for p in $(list_runs $k | awk '{print $2}'); do [ "$(proc_state "$p")" = T ] && paused=$((paused + 1)); done; done
out INFO "runs: $nb building, $nf fixing, $paused paused"
for q in "$QUEUES"/*.txt; do
  [ -e "$q" ] || continue; lane=$(basename "$q" .txt)
  grep -qv '^[[:space:]]*\(#.*\)\{0,1\}$' "$q" || continue   # an empty queue is not a lane
  if pid_running lane "$lane"; then out OK "lane $lane running"
  elif [ -f "$STATE_DIR/lane-$lane.done" ]; then out INFO "lane $lane finished its queue"
  elif [ -f "$STATE_DIR/lane-$lane.stopped" ]; then out INFO "lane $lane is stopped on purpose"
  else out WARN "lane $lane is not running (the supervisor restarts it within 2 minutes)"; fi
done
# releases
rel=$(grep -E "^[^ ]+ RELEASED " "$LOG" 2>/dev/null | tail -1)
if [ -n "$rel" ]; then
  stamp=$(sed -n 's/.* \([0-9-]\{10\} [0-9:]\{5\}\)$/\1/p' <<<"$rel")
  out INFO "last release: ${rel%% to production*} at $stamp"
fi
if [ -f "$STATE_DIR/.release-stamp" ]; then
  read -r _c t < "$STATE_DIR/.release-stamp"; case "$t" in ''|*[!0-9]*) t=$(now) ;; esac; age=$(( ($(now) - t) / 60 ))
  w=$(waiting_stories | tr '\n' ' ')
  if [ "$age" -ge "$RELEASE_STALL_MIN" ] && [ -n "$w" ]; then out FAIL "nothing delivered for ${age} min while these wait: $w"; else out OK "last delivery ${age} min ago; waiting for delivery: ${w:-none}"; fi
fi
parked=$(ls "$STATE_DIR"/.parked.* 2>/dev/null | sed 's/.*\.parked\.//' | tr '\n' ' ')
[ -n "$parked" ] && out WARN "parked stories (need a look): $parked"
# unreleased commits
if git -C "$REPO" rev-parse -q --verify "$PRODUCTION_BRANCH" >/dev/null 2>&1 && [ "$PRODUCTION_BRANCH" != "$INTEGRATION_BRANCH" ]; then
  pr="refs/remotes/$REMOTE/$PRODUCTION_BRANCH"; git -C "$REPO" rev-parse -q --verify "$pr" >/dev/null 2>&1 || pr=$PRODUCTION_BRANCH
  n=$(git -C "$REPO" rev-list --count "$pr..$INTEGRATION_BRANCH" 2>/dev/null); n=${n:-0}
  [ "$n" -gt 0 ] && out INFO "$n commit(s) on $INTEGRATION_BRANCH not yet in production"
fi
# heavy lock
if [ -f "$HEAVY_LOCK/pid" ]; then
  hp=$(lock_owner "$HEAVY_LOCK"); m=$(lock_held_min "$HEAVY_LOCK") || m="?"
  out INFO "heavy lock held ${m} min by pid $hp: $(cat "$HEAVY_LOCK/what" 2>/dev/null | cut -c1-90)"
  if [ "$m" != "?" ] && [ "$m" -ge "$HEAVY_LIMIT_MIN" ]; then out FAIL "heavy job over the limit (${HEAVY_LIMIT_MIN} min); the supervisor kills it"; fi
fi
# machine
f=$(free_gb)
if [ -n "$f" ]; then
  if [ "$f" -lt "$DISK_CRITICAL_GB" ]; then out FAIL "disk ${f} GB free"; elif [ "$f" -lt "$DISK_LOW_GB" ]; then out WARN "disk ${f} GB free (janitor cleaning)"; else out OK "disk ${f} GB free"; fi
fi
out INFO "memory free $(mem_free_gb) GB of $(mem_total_gb) GB; cpus $(cpu_count)"
# infrastructure failures in the last hour
recent=$(grep -E " INFRA-WAIT .* ($(date '+%Y-%m-%d %H')|$(hour_ago)):[0-9]+$" "$LOG" 2>/dev/null | tail -3 | tr '\n' ';' | cut -c1-240)
[ -n "$recent" ] && out WARN "agent infrastructure failures in the last hour: $recent"
# long runs
for k in build fix; do list_runs $k | while read -r n p; do m=$(etime_min "$p") || continue; [ "$m" -ge $((AGENT_RUN_LIMIT_MIN / 2)) ] && echo "INFO $k run of $n has been open for $m min (limit $AGENT_RUN_LIMIT_MIN min of running time)"; done; done
# pushed?
if git -C "$REPO" rev-parse -q --verify "refs/remotes/$REMOTE/$INTEGRATION_BRANCH" >/dev/null 2>&1; then
  n=$(git -C "$REPO" rev-list --count "refs/remotes/$REMOTE/$INTEGRATION_BRANCH..$INTEGRATION_BRANCH" 2>/dev/null)
  if [ "${n:-0}" != 0 ] && ! git -C "$REPO" merge-base --is-ancestor "refs/remotes/$REMOTE/$INTEGRATION_BRANCH" "$INTEGRATION_BRANCH"; then out FAIL "$INTEGRATION_BRANCH here and on $REMOTE have diverged: nothing can be delivered (runbook: Diverged)"
  elif [ "${n:-0}" != 0 ]; then out WARN "$n commit(s) on $INTEGRATION_BRANCH are not pushed (retried every $RELEASE_RETRY_MIN min; state/runs/catch-up.out)"; fi
fi
# deploy
if [ -n "$CMD_DEPLOY_STATUS" ]; then
  if st=$(run_cmd "$CMD_DEPLOY_STATUS" "$REPO" 2>&1); then out OK "deploy: $(echo "$st" | head -1 | cut -c1-100)"; else out FAIL "deploy: $(echo "$st" | head -1 | cut -c1-100)"; fi
fi
if [ -n "$CMD_AGENT_AUTH_CHECK" ] && ! run_cmd "$CMD_AGENT_AUTH_CHECK" "$REPO" >/dev/null 2>&1; then out FAIL "the agent CLI is not logged in"; fi
# stale locks
if [ -d "$DELIVER_LOCK" ]; then
  if lock_stale "$DELIVER_LOCK"; then out WARN "stale delivery lock"; [ $FIX = 1 ] && lock_reap "$DELIVER_LOCK" && out INFO "stale delivery lock removed"; fi
fi
out INFO "agent today: $(runs_today) runs, reported cost \$$(spend_today) (caps: $DAILY_RUN_CAP runs, \$$DAILY_BUDGET_USD; 0 = none)"
case $worst in 0) echo "SUMMARY healthy" ;; 1) echo "SUMMARY degraded" ;; *) echo "SUMMARY broken" ;; esac
exit $worst
