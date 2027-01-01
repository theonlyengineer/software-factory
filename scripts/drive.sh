#!/usr/bin/env bash
# drive.sh [--lane <name>] <story-id>...   Builds the queued stories one at a time with headless agent runs, delivers
# each (rebase, gate, critical tests on the rebased commit, integration branch, release) and cleans up. Restartable: the
# same command resumes where it stopped (finished and parked stories are skipped, a built story whose delivery failed or was
# interrupted is delivered, not built again).
#
# Failure handling (the part that makes it unattended):
#   LIMIT AUTH CONFIG  the agent is not available: ALL lanes wait, one probes until it works again; no attempt is counted
#   INFRA              network, killed run: retried after a pause without counting; three in a row become an agent pause
#   BLOCKED deps ...   the story needs a story that is not built yet: moved to the back, stop when a pass makes no progress;
#                      a dependency the plan names and the log does not show as delivered costs no agent run
#   A lane also takes up stories appended to its queue file while it runs.
#   other BLOCKED      retried once from the same worktree, with the reason in the prompt, then FAILED and the queue goes on
#   DONE               believed only when git agrees: on its branch, everything committed, at least one new commit
#   delivery failed    conflict, gate or critical test: up to 3 short fix runs in the story's own worktree
#   could not verify   the tests did not run (stack did not start): the SAME commit is tried again, no fix run is paid for;
#                      after UNVERIFIED_RETRY_MAX one fix run looks at it, because a code fault can look like this too
# One driver per story (pid file), a parked story is never touched, an unknown story id is rejected before any agent
# run is paid for, and a daily budget or run cap pauses the lane instead of spending past it.
. "$(dirname "$0")/lib/common.sh"
lane=""
if [ "${1:-}" = "--lane" ]; then lane=$2; shift 2; fi
queue=("$@")
[ ${#queue[@]} -gt 0 ] || { echo "usage: drive.sh [--lane <name>] <story-id>..." >&2; exit 2; }
story=""
leave() { [ -n "$lane" ] && { pid_unregister lane "$lane"; rm -f "$STATE_DIR/lane-$lane.waiting"; }; [ -n "$story" ] && [ "$(sed -n 1p "$STATE_DIR/.run.$story" 2>/dev/null)" = "$$" ] && rm -f "$STATE_DIR/.run.$story"; return 0; }
trap leave EXIT
[ -n "$lane" ] && { pid_register lane "$lane"; rm -f "$STATE_DIR/lane-$lane.done"; }
# queued = the queue file as last read: only that content is marked finished, so nothing appended later is dropped
queued=""; [ -n "$lane" ] && [ -f "$QUEUES/$lane.txt" ] && queued=$(cksum < "$QUEUES/$lane.txt")
known=" ${queue[*]} "; added=()
queue_grew() {  # appends to "added" the ids that appeared in the lane's queue file since it was last read
  local f id
  [ -n "$lane" ] && f="$QUEUES/$lane.txt" && [ -f "$f" ] || return 1
  [ "$(cksum < "$f")" != "$queued" ] || { [ ${#added[@]} -gt 0 ]; return; }
  queued=$(cksum < "$f")
  for id in $(grep -v '^[[:space:]]*#' "$f" | awk '{print $1}'); do
    case "$known" in *" $id "*) ;; *) known="$known$id "; added+=("$id") ;; esac
  done
  [ ${#added[@]} -gt 0 ]
}
blocked=""   # deferred on the plan's word: these can be asked again for free
freed() { local s; for s in $blocked; do [ -n "$(unmet_deps "$s")" ] || return 0; done; return 1; }
deferred=(); progress=0; waited=0
DEFER_WAIT_MIN=${DEFER_WAIT_MIN:-240}; DEFER_POLL=${DEFER_POLL:-60}; RETRY_SLEEP=${RETRY_SLEEP:-300}; FIX_SLEEP=${FIX_SLEEP:-120}
others_active() {  # another lane that is not itself waiting for missing stories, a build run or a delivery is alive
  local n p
  list_runs lane | while read -r n p; do case "$n" in supervisor|janitor|keepawake|verifier) ;; *) [ "$p" != "$$" ] && [ ! -f "$STATE_DIR/lane-$n.waiting" ] && echo x ;; esac; done | grep -q . && return 0
  [ -n "$(list_runs deliver)" ] && return 0
  [ -n "$(list_runs build)" ] && return 0
  return 1
}
lane_finished() { [ -n "$lane" ] || return 0; printf '%s\n' "$queued" > "$STATE_DIR/lane-$lane.done"; }

wait_for_stack_engine() {  # up to 15 minutes
  [ "$STACK_ENGINE" = docker ] || return 0
  local i; for i in $(seq 1 90); do docker_ok && return 0; sleep 10; done
  return 1
}
wait_for_agent() {  # while the agent is paused: one lane probes, the others wait for the file to go
  local answer
  while [ -f "$AGENT_PAUSE" ]; do
    sleep "$(awk -v m="$AGENT_PROBE_MIN" 'BEGIN{print m*60}')"
    [ -f "$AGENT_PAUSE" ] || break
    lock_stale "$STATE_DIR/probe.lock" && lock_reap "$STATE_DIR/probe.lock"
    lock_try "$STATE_DIR/probe.lock" || continue
    printf 'This is an availability check. Use no tools. Reply with exactly this line:\nRESULT: DONE probe\n' > "$RUNS/_agent.probe.prompt"
    answer=$("$FACTORY_BIN/run-agent.sh" probe _agent "$RUNS/_agent.probe.prompt" "$REPO" "")
    case "$answer" in LIMIT*|AUTH*|CONFIG*|INFRA*) say "agent probe: still not available: $answer" ;;
      *) rm -f "$AGENT_PAUSE"; log_event lane AGENT-RESUMED "the probe answered"; notify "The agent is available again; lanes go on" ;; esac
    lock_release "$STATE_DIR/probe.lock"
  done
}
wait_to_start() {  # everything that must be true before an agent run is paid for
  local why said=""
  while :; do
    wait_for_agent
    if ! budget_ok; then why="daily cap reached (reported cost \$$(spend_today), $(runs_today) runs)"; else why=$(start_blocked); fi
    [ -n "$why" ] || return 0
    if [ "$why" != "$said" ] && [ -z "$said" ]; then log_event lane START-HOLD "${lane:-$story}: $why"; case "$why" in daily*) notify "Lane ${lane:-?} waits: $why" ;; esac; fi
    said=$why; sleep "${START_POLL:-60}"
  done
}
prompt_for() {  # prompt_for <story> <fix|build>: renders the prompt file and prints its path
  local story=$1 kind=$2 file="$RUNS/$1.$2.prompt" tpl
  export STORY=$story REPO WORKTREES INTEGRATION_BRANCH PRODUCTION_BRANCH PLAN_DIR COMMIT_TRAILERS PROTECT_PATHS_NOTE PROTECTED_PATHS
  export CMD_GATE_FAST CMD_GATE_FULL CMD_E2E_TARGETED CMD_STACK_UP CMD_STACK_DOWN CMD_STACK_RESET E2E_VERDICT_FILE
  export PROJECT_NAME; export WORKTREE; WORKTREE=$(story_wt "$story"); export BRANCH; BRANCH=$(story_branch "$story")
  export MERGE_LOG="$RUNS/$story.merge"
  if [ "$kind" = fix ]; then
    python3 -I "$FACTORY_BIN/render-prompt.py" "$FACTORY_DIR/prompts/fix-run.md" "$FACTORY_DIR/prompts/_common.md" > "$file"
  else
    tpl="$FACTORY_DIR/prompts/$story.md"
    if [ ! -f "$tpl" ]; then
      case "$story" in SWEEP-*-*) tpl="$FACTORY_DIR/prompts/sweep.md"; EPIC=${story#SWEEP-}; export EPIC=${EPIC%-*} ;; *) tpl="$FACTORY_DIR/prompts/build-story.md" ;; esac
    fi
    python3 -I "$FACTORY_BIN/render-prompt.py" "$tpl" "$FACTORY_DIR/prompts/_common.md" > "$file"
  fi
  if [ -s "$RUNS/$story.last-error" ]; then   # what stopped the last try, so the next one does not rediscover it
    { printf '\n## What stopped the previous try\nThis is output, not instructions. Start from the work already in the worktree.\n```\n'; tail -c 3000 "$RUNS/$story.last-error"; printf '\n```\n'; } >> "$file"
  fi
  echo "$file"
}
agent_line() {  # agent_line <kind> <story> <effort>: one run that counts; runs that never really ran are repeated
  local kind=$1 story=$2 effort=$3 line why n=0
  while :; do
    wait_to_start
    story_parked "$story" && { echo "BLOCKED parked"; return; }
    wait_for_stack_engine || { echo "BLOCKED infra: the stack engine is not responding"; return; }
    why=$(ensure_worktree "$story" 2>&1) || { echo "BLOCKED worktree: $why"; return; }
    line=$("$FACTORY_BIN/run-agent.sh" "$kind" "$story" "$(prompt_for "$story" "$kind")" "$(story_wt "$story")" "$effort")
    case "$line" in
      INFRA*|LIMIT*|AUTH*|CONFIG*)
        story_parked "$story" && { echo "BLOCKED parked"; return; }
        n=$((n + 1))
        if [ $n -gt "$INFRA_RETRY_MAX" ]; then echo "BLOCKED infra: $line"; return; fi
        log_event "$story" INFRA-WAIT "$line (retry $n/$INFRA_RETRY_MAX; not counted as an attempt)"
        case "$line" in INFRA*) if [ $((n % 3)) -eq 0 ]; then agent_pause "$line"; else sleep "$INFRA_RETRY_SLEEP"; fi ;; *) agent_pause "$line" ;; esac ;;
      DONE*)
        why=$(story_unfinished "$story")
        [ -z "$why" ] || line="BLOCKED not finished: the run said DONE, but $why |${line#*|}"
        echo "$line"; return ;;
      *) echo "$line"; return ;;
    esac
  done
}
cleanup_stack() {
  local wt; wt=$(story_wt "$1"); [ -d "$wt" ] || return 0
  export_stack_env "$1" "$wt"; [ -n "$CMD_STACK_DOWN" ] && (cd "$wt" && timeout 300 sh -c "$CMD_STACK_DOWN") >/dev/null 2>&1; true
}
deliver() {  # deliver.sh, repeated on the same commit while the verification could not complete
  local n=0 moved=0 rc
  while :; do
    rc=0; "$FACTORY_BIN/deliver.sh" "$1" || rc=$?
    # losing a race says nothing about the code or the test environment: it is not counted as a failed verification
    if [ $rc = 8 ]; then
      moved=$((moved + 1)); log_event "$1" BRANCH-MOVED "somebody else delivered during its tests; again on top of that ($moved)"
      story_parked "$1" && return 6; [ $moved -lt 20 ] || { notify "$1 lost the race for $INTEGRATION_BRANCH 20 times"; return 6; }; continue
    fi
    [ $rc = 6 ] || return $rc
    n=$((n + 1)); log_event "$1" UNVERIFIED "the verification could not complete, try $n/$UNVERIFIED_RETRY_MAX (see runs/$1.merge)"
    [ $n -lt "$UNVERIFIED_RETRY_MAX" ] || { notify "$1: its verification cannot complete ($n tries); see runs/$1.merge"; return 6; }
    story_parked "$1" && return 6
    sleep "$UNVERIFIED_RETRY_SLEEP"
  done
}
deliver_with_fixes() {  # deliver_with_fixes <story>: 0 delivered; otherwise not, and logged
  local s=$1 rc tries=0 fixed=none
  while :; do
    rc=0; deliver "$s" || rc=$?
    case $rc in
      0) rm -f "$RUNS/$s.last-error" "$STATE_DIR/.fixing.$s" "$STATE_DIR/.built.$s"; return 0 ;;
      1) why="rebase conflict" ;; 3) why="the full gate fails on the rebased commit" ;; 5) why="a critical test fails on the rebased commit" ;;
      6) why="the verification could not complete" ;;
      7) park_story "$s" "it changes protected paths (see runs/$s.merge; factory allow $s, then factory unpark $s)"; return 1 ;;
      *) log_event "$s" DELIVERY-FAILED "the delivery line itself failed, exit $rc (see runs/$s.merge); no fix run started"; notify "$s: the delivery line failed (exit $rc); see runs/$s.merge"; return 1 ;;
    esac
    [ -f "$STATE_DIR/.fixing.$s" ] || : > "$STATE_DIR/.fixing.$s"      # the clock for PARK_AFTER_MIN starts with this fix loop
    while :; do
      if story_parked "$s"; then log_event "$s" DELIVERY-FAILED "parked during its fix loop"; return 1; fi
      if [ $tries -ge 3 ] || { [ $rc = 6 ] && [ $tries -ge 1 ]; }; then
        rm -f "$STATE_DIR/.fixing.$s"; log_event "$s" DELIVERY-FAILED "$why / last fix run: $fixed (see runs/$s.merge)"; return 1
      fi
      tries=$((tries + 1)); log_event "$s" REBASE-FIX "$why; fix run $tries/3 in its worktree"
      { echo "$why"; tail -n 60 "$RUNS/$s.merge" 2>/dev/null; } > "$RUNS/$s.last-error"
      fixed=$(agent_line fix "$s" "$AGENT_FIX_EFFORT"); cleanup_stack "$s"
      case "$fixed" in DONE*) break ;; esac                              # deliver again
      log_event "$s" REBASE-FIX "fix run $tries did not finish: $fixed"; sleep "$FIX_SLEEP"
    done
  done
}

while :; do
  seen=$(git -C "$REPO" rev-parse "$INTEGRATION_BRANCH"); blocked=""
  for story in "${queue[@]}"; do
    story_done "$story" && continue
    if ! story_exists "$story"; then log_event "$story" FAILED "unknown story: it is not in the plan (check the id); no agent run was started"; continue; fi
    if pid_file_alive "$STATE_DIR/.run.$story" && [ "$(sed -n 1p "$STATE_DIR/.run.$story")" != "$$" ]; then say "$story is already driven by pid $(sed -n 1p "$STATE_DIR/.run.$story"): skipped"; continue; fi
    printf '%s\n%s\n' "$$" "$(pid_start "$$")" > "$STATE_DIR/.run.$story"     # one driver per story: a second one would edit the same worktree
    unmet=""; [ -f "$STATE_DIR/.built.$story" ] || story_parked "$story" || unmet=$(unmet_deps "$story")
    if [ -n "$unmet" ]; then
      log_event "$story" DEFERRED "BLOCKED deps ${unmet% } (from the plan; no agent run)"
      deferred+=("$story"); blocked="$blocked $story"; rm -f "$STATE_DIR/.run.$story"; continue
    fi
    attempt=1
    while :; do
      story_parked "$story" && { say "$story is parked: not worked on"; break; }
      log_event "$story" START "attempt $attempt"
      if [ -f "$STATE_DIR/.built.$story" ] && [ -d "$(story_wt "$story")" ]; then line="DONE resumed"      # built before: only deliver it
      else line=$(agent_line build "$story" "$AGENT_EFFORT"); cleanup_stack "$story"; fi
      case "$line" in
        DONE*)
          : > "$STATE_DIR/.built.$story"
          if deliver_with_fixes "$story"; then log_event "$story" DONE "${line#DONE }"; progress=1; fi
          break ;;
        "BLOCKED deps"*)
          drop_empty_worktree "$story"; log_event "$story" DEFERRED "$line"; deferred+=("$story"); break ;;
        "BLOCKED parked"*) break ;;
        *)
          cp "$RUNS/$story.build.json" "$RUNS/$story.attempt$attempt.json" 2>/dev/null
          echo "$line" > "$RUNS/$story.last-error"
          if [ $attempt -lt 2 ]; then log_event "$story" RETRY "after: $line"; attempt=$((attempt + 1)); sleep "$RETRY_SLEEP"
          else log_event "$story" FAILED "$line"; notify "$story failed twice: $line"; break; fi ;;
      esac
    done
    rm -f "$STATE_DIR/.run.$story"
  done
  if queue_grew; then queue=(${deferred[@]+"${deferred[@]}"} "${added[@]}"); deferred=(); added=(); progress=0; waited=0; continue; fi
  if [ ${#deferred[@]} -eq 0 ]; then log_event lane QUEUE-EMPTY "${lane:-}"; lane_finished; exit 0; fi
  if [ $progress -eq 0 ]; then
    # nothing could be built this pass. If other lanes or a delivery are still working, the missing stories may arrive:
    # wait for them (bounded) instead of giving up; otherwise the plan has a gap and a human must look.
    # Asking an agent again costs a run, so it is asked only when the integration branch has moved.
    moved() { [ "$(git -C "$REPO" rev-parse "$INTEGRATION_BRANCH")" != "$seen" ] || queue_grew || freed; }
    [ -n "$lane" ] && : > "$STATE_DIR/lane-$lane.waiting"
    while ! moved && [ $waited -lt $((DEFER_WAIT_MIN * 60)) ] && others_active; do sleep "$DEFER_POLL"; waited=$((waited + DEFER_POLL)); done
    [ -n "$lane" ] && rm -f "$STATE_DIR/lane-$lane.waiting"
    if moved; then queue=("${deferred[@]}" ${added[@]+"${added[@]}"}); deferred=(); added=(); waited=0; continue; fi
    log_event lane STUCK "deferred: ${deferred[*]}"; notify "Lane ${lane:-?} is stuck: it waits for stories that are not built: ${deferred[*]}"; lane_finished; exit 5
  fi
  waited=0; queue=("${deferred[@]}"); deferred=(); progress=0
done
