#!/usr/bin/env bash
# verifier-daemon.sh: runs on an optional verification machine (`factory machine join --role verifier`; VERIFY_MODE=remote on the builders). Polls the remote for
# candidate commits (refs/factory/candidates/*), runs the critical tests on each exactly once, and answers through the
# remote: tag e2e-critical/<sha> on a pass, annotated tag refs/factory/rejected/<sha> (message = the reasons) on a failure.
# The builders never need to reach this machine; the git remote is the only bus.
. "$(dirname "$0")/lib/common.sh"
daemon_single verifier
machine_beat
( while sleep $((MACHINE_STALE_MIN * 20)) && pid_alive $$; do machine_beat; done ) & beat=$!     # also during a long test run
trap 'end_tree $beat 2; daemon_end verifier' EXIT
trap 'exit 143' TERM INT HUP
cd "$REPO" || exit 2
while :; do
  git fetch -q --prune "$REMOTE" '+refs/factory/candidates/*:refs/factory/candidates/*' '+refs/tags/e2e-critical/*:refs/tags/e2e-critical/*' 2>/dev/null
  for ref in $(git for-each-ref --format='%(refname)' refs/factory/candidates); do
    sha=${ref##*/}
    git rev-parse -q --verify "refs/tags/e2e-critical/$sha" >/dev/null && { git update-ref -d "$ref"; continue; }
    git ls-remote --exit-code "$REMOTE" "refs/factory/rejected/$sha" >/dev/null 2>&1 && { git update-ref -d "$ref"; continue; }
    echo "$(ts) verifying $sha" >> "$STATE_DIR/verifier.log"
    out="$RUNS/verify-$sha.log"
    # only exit 1 says something about the code; "could not complete" is tried again and then answered as unverified, not rejected
    for try in 1 2 3; do
      CODE=0; FACTORY_HEAVY_PRIORITY=1 FACTORY_VERIFY_MODE=local "$FACTORY_BIN/record-critical.sh" "$sha" > "$out" 2>&1 || CODE=$?
      [ $CODE -gt 1 ] || break
      echo "$(ts) UNVERIFIED $sha (exit $CODE, try $try)" >> "$STATE_DIR/verifier.log"; [ "$try" = 3 ] || sleep "${VERIFIER_RETRY_SLEEP:-60}"
    done
    if [ $CODE = 0 ]; then
      echo "$(ts) PASS $sha" >> "$STATE_DIR/verifier.log"
    else
      head="critical tests failed on $sha at $(ts)"; [ $CODE = 1 ] || head="unverified: the tests could not complete on $sha at $(ts)"
      msg="$head
$(tail -n 60 "$out")"
      git tag -a -f "factory-rejected-$sha" -m "$msg" "$sha" 2>/dev/null
      git push -q "$REMOTE" "+refs/tags/factory-rejected-$sha:refs/factory/rejected/$sha" 2>/dev/null
      git tag -d "factory-rejected-$sha" >/dev/null 2>&1
      echo "$(ts) $([ $CODE = 1 ] && echo FAIL || echo GAVE-UP) $sha" >> "$STATE_DIR/verifier.log"
    fi
    git update-ref -d "$ref"
  done
  sleep "${VERIFIER_POLL:-30}"
done
