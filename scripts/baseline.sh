#!/usr/bin/env bash
# baseline.sh [--runs N]   (`factory baseline`)  Can this code be delivered on as it is today? No agent, no change to the code.
# Runs the full gate and the critical tests N times (default 2) on the current integration commit, in a checkout of its own.
# Everything the factory proves later rests on this: a red gate blocks every delivery, a flaky one blocks them at random.
# Prints one line per check: GREEN | RED (failed every time) | FLAKY (differed on the same commit) | COULD-NOT-RUN | MISSING.
# The result is kept in state/baseline.txt. Exit 0 = all green; 1 = not (references/15-existing-projects.md says what to do).
. "$(dirname "$0")/lib/common.sh"
runs=2; case "${1:-}" in --runs) runs=${2:-2} ;; "") ;; *) echo "usage: factory baseline [--runs N]" >&2; exit 2 ;; esac
case "$runs" in ''|*[!0-9]*|0) echo "usage: factory baseline [--runs N]" >&2; exit 2 ;; esac
sha=$(git -C "$REPO" rev-parse --verify "$INTEGRATION_BRANCH^{commit}") || exit 2
wt="$WORKTREES/baseline"; res="$STATE_DIR/baseline.txt"; bad=0
clean() { git -C "$REPO" worktree remove --force "$wt" >/dev/null 2>&1 || rm -rf "$wt"; git -C "$REPO" worktree prune; }
trap clean EXIT; clean
git -C "$REPO" worktree add -q --detach "$wt" "$sha" || exit 2
echo "baseline of $INTEGRATION_BRANCH $(git -C "$REPO" rev-parse --short "$sha"), $(ts), $runs run(s)" | tee "$res"
gate() { export_stack_env baseline "$wt" "$sha"; cd "$wt" && "$FACTORY_BIN/heavy" sh -c "$CMD_GATE_FULL"; }
critical() { "$FACTORY_BIN/heavy" "$FACTORY_BIN/critical-e2e.sh" "$sha"; }
judge() {  # judge <name> <function>
  local i=1 pass=0 failed=0 broken=0 rc log word
  while [ $i -le "$runs" ]; do
    log="$RUNS/baseline-$2.$i.log"; rc=0; ( "$2" ) > "$log" 2>&1 < /dev/null || rc=$?
    if [ $rc = 0 ]; then pass=$((pass + 1)); elif [ $rc -gt 125 ] || [ $rc = 75 ] || { [ "$2" = critical ] && [ $rc != 1 ]; }; then broken=$((broken + 1)); else failed=$((failed + 1)); fi
    i=$((i + 1))
  done
  if [ $pass = "$runs" ]; then word=GREEN; elif [ $pass -gt 0 ]; then word=FLAKY; elif [ $broken -gt 0 ]; then word=COULD-NOT-RUN; else word=RED; fi
  [ $word = GREEN ] || bad=1
  echo "$word  $1: $pass passed, $failed failed, $broken could not run (state/runs/baseline-$2.*.log)" | tee -a "$res"
}
if [ -n "$CMD_GATE_FULL" ]; then judge "full gate" gate; else bad=1; echo "MISSING  full gate: CMD_GATE_FULL is not set" | tee -a "$res"; fi
if [ -n "$CMD_E2E_CRITICAL" ] && [ -n "$E2E_VERDICT_FILE" ]; then judge "critical tests" critical; else bad=1; echo "MISSING  critical tests: CMD_E2E_CRITICAL or E2E_VERDICT_FILE is not set" | tee -a "$res"; fi
if [ $bad = 0 ]; then echo "baseline: READY to deliver on"; else echo "baseline: NOT READY; repair this before any feature (references/15-existing-projects.md, step 3)"; fi | tee -a "$res"
exit $bad
