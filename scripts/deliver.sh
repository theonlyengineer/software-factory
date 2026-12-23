#!/usr/bin/env bash
# deliver.sh <story>: deliver a finished story branch.
#   1. rebase the story on the integration branch
#   2. refuse changes to protected paths; run the full gate; record the critical-test pass - all on the REBASED commit
#   3. fast-forward the integration branch to exactly that commit, push it
#   4. release to production (AUTO_RELEASE=1), refresh the demo, remove the worktree, stack and branch
# Exit - each code asks for a different reaction, so a fix run is paid for only when the code is at fault:
#   0 delivered (a push or release that failed afterwards is retried by the supervisor)
#   1 rebase conflict      3 the full gate failed      5 a critical test failed            -> fix run
#   6 the verification could not complete                                                  -> same commit again
#   8 the integration branch moved during the tests (another machine or a human)           -> rebase and test again
#   7 the story changes protected paths                                                    -> the human decides
#   4 the delivery line itself has a problem (dirty or missing checkout)                   -> the coordinator repairs it
#
# Rules that each exist because of a failure (references/08-failure-catalog.md):
#  - Nothing reaches the integration branch that has not passed the gate and the critical tests on that exact commit, and what
#    is merged is that commit id, not the branch name: a branch can gain a commit while the tests run.
#  - One delivery at a time, and the same lock guards every manual write to the main checkout.
#  - Story runs are paused once this delivery holds the heavy lock and stay paused until the delivery ends (one resume,
#    in the EXIT trap): a build resumed in between starts its own gate and the delivery waits a whole gate for the machine.
. "$(dirname "$0")/lib/common.sh"
main() {
story=${1:?usage: deliver.sh <story>}
wt=$(story_wt "$story"); out="$RUNS/$story.merge"; br=$(story_branch "$story")
[ -d "$wt" ] || { echo "deliver: no worktree for $story" >&2; exit 4; }
held=""; while hold_active deliveries; do [ -n "$held" ] || { held=1; log_event "$story" DELIVERY-HOLD "$(hold_text deliveries)"; }; sleep 60; done
lock_take "$DELIVER_LOCK" || exit 4
pid_register deliver "$story"
cleanup() { "$FACTORY_BIN/quiet.sh" resume; pid_unregister deliver "$story"; lock_release "$DELIVER_LOCK"; }
trap cleanup EXIT
export FACTORY_HEAVY_PRIORITY=1     # this delivery's tests, push gate and release go before story runs' gates
export FACTORY_DELIVER_LOCK_HELD=1
: > "$out"
problem() { echo "deliver: $*" >> "$out"; echo "deliver: $*" >&2; exit 4; }

cd "$REPO" || exit 4
hooks_restore
[ "$(git branch --show-current)" = "$INTEGRATION_BRANCH" ] || git switch -q "$INTEGRATION_BRANCH" 2>> "$out" || problem "the main checkout cannot switch to $INTEGRATION_BRANCH"
[ "$(git -C "$wt" branch --show-current)" = "$br" ] || [ -d "$(git -C "$wt" rev-parse --path-format=absolute --git-dir)/rebase-merge" ] || problem "$wt is not on $br"
git fetch -q "$REMOTE" 2>/dev/null || true
remote_ref="refs/remotes/$REMOTE/$INTEGRATION_BRANCH"
if git rev-parse -q --verify "$remote_ref" >/dev/null && [ "$(git rev-parse "$INTEGRATION_BRANCH")" != "$(git rev-parse "$remote_ref")" ]; then
  if git merge-base --is-ancestor "$INTEGRATION_BRANCH" "$remote_ref"; then
    git merge -q --ff-only "$remote_ref" >> "$out" 2>&1 || problem "$INTEGRATION_BRANCH cannot follow $remote_ref (uncommitted files in the main checkout?)"    # another machine delivered first
  elif ! git merge-base --is-ancestor "$remote_ref" "$INTEGRATION_BRANCH"; then problem "$INTEGRATION_BRANCH and $remote_ref have diverged (references/09-operations-runbook.md, Diverged)"; fi
fi
if [ "$(story_ahead "$story")" = 0 ]; then
  # interrupted between the merge and its log line: the work is integrated, only the rest of the delivery is missing
  [ -f "$STATE_DIR/.built.$story" ] || problem "$br has no commit beyond $INTEGRATION_BRANCH: nothing to deliver"
  sha=$(git rev-parse "$br")
else
  if [ ! -d "$(git -C "$wt" rev-parse --path-format=absolute --git-dir)/rebase-merge" ] && [ -n "$(git -C "$wt" status --porcelain --untracked-files=no)" ]; then
    # nothing is lost and nothing untested slips through: the leftovers become a commit, and that commit is what gets tested
    git -C "$wt" commit -q -a -m "$story: changes left uncommitted by the run" >> "$out" 2>&1 || problem "$wt has uncommitted changes that cannot be committed"
  fi
  if ! (cd "$wt" && git rebase "$INTEGRATION_BRANCH") >> "$out" 2>&1; then exit 1; fi
  sha=$(sha_of "$wt")
  if [ ! -f "$STATE_DIR/.allow-protected.$story" ]; then
    touched=$(git diff --name-only "$INTEGRATION_BRANCH...$sha" | while read -r f; do for p in $PROTECTED_PATHS; do case "$f" in ("$p"*) echo "$f"; break ;; esac; done; done)
    [ -z "$touched" ] || { printf 'deliver: the story changes protected paths:\n%s\n' "$touched" >> "$out"; exit 7; }
  fi
  CODE=0
  if [ "$VERIFY_MODE" = remote ] && [ "$VERIFY_FALLBACK" = 1 ] && ! verifier_answers; then
    log_event "$story" VERIFY-LOCAL "no verifier answers; the critical tests run on this machine"; VERIFY_MODE=local; export FACTORY_VERIFY_MODE=local
  fi
  if [ "$VERIFY_MODE" = remote ]; then "$FACTORY_BIN/deliver-verify.sh" "$story" "$wt" "$sha" >> "$out" 2>&1 || CODE=$?
  else "$FACTORY_BIN/heavy" "$FACTORY_BIN/deliver-verify.sh" "$story" "$wt" "$sha" >> "$out" 2>&1 || CODE=$?; fi
  case $CODE in
    0) ;;
    3) log_event "$story" GATE-FAILED "on the rebased commit $(git rev-parse --short "$sha") (see runs/$story.merge)"; exit 3 ;;
    1) log_event "$story" CRITICAL-E2E-FAILED "on the rebased result (see runs/$story.merge)"; exit 5 ;;
    *) echo "deliver: the verification could not complete (exit $CODE)" >> "$out"; exit 6 ;;
  esac
  git fetch -q "$REMOTE" "$INTEGRATION_BRANCH" 2>/dev/null || true
  if git rev-parse -q --verify "$remote_ref" >/dev/null && ! git merge-base --is-ancestor "$remote_ref" "$sha"; then echo "deliver: another machine delivered to $INTEGRATION_BRANCH during the tests" >> "$out"; exit 8; fi
  before=$(git rev-parse "$INTEGRATION_BRANCH")
  if ! git merge-base --is-ancestor "$INTEGRATION_BRANCH" "$sha"; then echo "deliver: $INTEGRATION_BRANCH moved during the tests" >> "$out"; exit 8; fi
  git merge --ff-only "$sha" >> "$out" 2>&1 || problem "$INTEGRATION_BRANCH cannot take $sha (uncommitted or stray files in the main checkout?)"
fi
pushed=1
if git remote get-url "$REMOTE" >/dev/null 2>&1 && ! git push "$REMOTE" "$INTEGRATION_BRANCH" >> "$out" 2>&1; then
  pushed=0; git fetch -q "$REMOTE" "$INTEGRATION_BRANCH" 2>/dev/null || true
  if git merge-base --is-ancestor "$sha" "$remote_ref" 2>/dev/null; then pushed=1      # it is there already
  elif [ -n "${before:-}" ] && git rev-parse -q --verify "$remote_ref" >/dev/null && ! git merge-base --is-ancestor "$remote_ref" "$sha"; then
    # another machine was faster by seconds: take the merge back, or this checkout stays diverged and delivers nothing any more
    git reset -q --keep "$before" >> "$out" 2>&1 || problem "$INTEGRATION_BRANCH diverged from $remote_ref and could not be set back to $before"
    echo "deliver: another machine delivered to $INTEGRATION_BRANCH first" >> "$out"; exit 8
  fi
fi
log_event "$story" DELIVERED "$(git rev-parse --short "$sha") to $INTEGRATION_BRANCH"
if [ $pushed = 0 ]; then
  log_event "$story" PUSH-PENDING "merged here, the push was refused, not released (see runs/$story.merge)"; notify "$story: the push of $INTEGRATION_BRANCH was refused; it is retried"
fi
if [ "$AUTO_RELEASE" = 1 ] && [ $pushed = 1 ]; then
  if hold_active releases; then log_event "$story" RELEASE-HELD "$(hold_text releases)"
  elif "$FACTORY_BIN/release.sh" >> "$out" 2>&1; then
    log_event "$story" RELEASED "$(git rev-parse --short HEAD) to production"
    notify "Released $story ($(git rev-parse --short HEAD))"
  else
    log_event "$story" RELEASE-FAILED "it is on $INTEGRATION_BRANCH; the supervisor retries the release (see runs/$story.merge)"
    notify "Release of $story failed; it is on $INTEGRATION_BRANCH"
  fi
fi
[ -n "$CMD_DEMO_REFRESH" ] && { run_cmd "$CMD_DEMO_REFRESH" "$REPO" >> "$out" 2>&1 || echo "deliver: demo refresh failed (non-fatal)" >> "$out"; }
export_stack_env "$story" "$wt"
[ -n "$CMD_STACK_DOWN" ] && run_cmd "$CMD_STACK_DOWN" "$wt" >/dev/null 2>&1
if [ "$(git rev-parse "$br")" = "$sha" ]; then
  git worktree remove --force "$wt" >/dev/null 2>&1 || rm -rf "$wt"
  git worktree prune
  git branch -d "$br" >/dev/null 2>&1 || true
else log_event "$story" LATE-COMMITS "$br gained commits during its delivery; they are not tested and not merged (worktree kept)"; notify "$story: commits arrived during its delivery and were not merged; its worktree is kept"; fi
rm -f "$STATE_DIR/.built.$story" "$STATE_DIR/.allow-protected.$story"
exit 0
}
main "$@"; exit
