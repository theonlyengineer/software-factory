#!/usr/bin/env bash
# deliver-verify.sh <story> <worktree> <commit>: the checks of a delivery, run by deliver.sh (inside the heavy lock when this
# machine verifies): pause the story runs, run the full gate in the story's worktree, then the critical tests on the commit.
# A gate that passed on a commit is not run again for it.
# Exit: 0 all passed; 3 the gate failed; 1 a critical test failed; 2 could not complete.
. "$(dirname "$0")/lib/common.sh"
story=$1 wt=$2 sha=$3
[ "$VERIFY_MODE" = remote ] || "$FACTORY_BIN/quiet.sh" pause
mark="$STATE_DIR/verdicts/$sha.gate"; mkdir -p "$STATE_DIR/verdicts"
if [ "$DELIVERY_GATE" = 1 ] && [ -n "$CMD_GATE_FULL" ] && [ ! -f "$mark" ]; then
  export_stack_env "$story" "$wt" "$sha"
  CODE=0; run_cmd "$CMD_GATE_FULL" "$wt" || CODE=$?
  if [ $CODE -gt 128 ] || [ $CODE = 75 ]; then echo "deliver-verify: the gate was stopped (exit $CODE)" >&2; exit 2; fi
  [ $CODE = 0 ] || { echo "deliver-verify: the full gate failed (exit $CODE) on $sha" >&2; exit 3; }
  : > "$mark"
fi
"$FACTORY_BIN/record-critical.sh" "$sha"; CODE=$?
case $CODE in 0|1) exit $CODE ;; *) exit 2 ;; esac
