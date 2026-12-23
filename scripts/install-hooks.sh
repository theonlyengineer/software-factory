#!/usr/bin/env bash
# install-hooks.sh <repo>   Installs the factory git hooks into the repository's SHARED git directory (outside every
# working tree) and records the settings the hooks read. Run it once per clone, by the human operator: agents must never be
# able to edit the guards they run under, so their settings deny editing .git and this script.
# Hooks that the project already has go on working: a hook folder of its own (core.hooksPath, as hook managers set it) gets a
# forwarder per hook, and an own pre-push or reference-transaction is kept as <hook>.project and called by the factory's.
FACTORY_ALLOW_NO_CONF=1 . "$(dirname "$0")/lib/common.sh"
repo=${1:-$REPO}; [ -n "$repo" ] || { echo "usage: install-hooks.sh <repo>" >&2; exit 2; }
common=$(cd -P "$(git -C "$repo" rev-parse --path-format=absolute --git-common-dir)" && pwd -P)
hooks="$common/hooks"; mkdir -p "$hooks"
prev=$(git -C "$repo" config --get core.hooksPath 2>/dev/null)
kept=""
if [ -n "$prev" ] && [ "$prev" != "$hooks" ]; then
  git -C "$repo" config factory.projectHooks "$prev"
  case "$prev" in /*) dir=$prev ;; "~/"*) dir="$HOME/${prev#"~/"}"; git -C "$repo" config factory.projectHooks "$dir" ;; *) dir="$(git -C "$repo" rev-parse --show-toplevel)/$prev" ;; esac
  for f in "$dir"/*; do
    h=$(basename "$f"); [ -f "$f" ] && [ -x "$f" ] || continue
    case "$h" in *[!a-z0-9-]*|h) continue ;; esac
    kept="$kept $h"; case "$h" in pre-push|reference-transaction) continue ;; esac
    [ ! -e "$hooks/$h" ] || grep -q 'factory-forward' "$hooks/$h" || mv "$hooks/$h" "$hooks/$h.before-factory"
    # git resolves a relative hooks folder from the top of the current worktree; the forwarder does the same
    printf '#!/bin/sh\n# factory-forward: the hook of the project itself\nh="$(git config --get factory.projectHooks)/%s"\n[ -x "$h" ] || exit 0\nexec "$h" "$@"\n' "$h" > "$hooks/$h"; chmod 755 "$hooks/$h"
  done
fi
for h in reference-transaction pre-push; do
  if [ -f "$hooks/$h" ] && [ -x "$hooks/$h" ] && ! grep -q 'factory\.productionBranch' "$hooks/$h"; then mv "$hooks/$h" "$hooks/$h.project"; kept="$kept $h"; fi
  cp "$FACTORY_BIN/githooks/$h" "$hooks/$h.new" && chmod 755 "$hooks/$h.new" && mv -f "$hooks/$h.new" "$hooks/$h"
done
git -C "$repo" config core.hooksPath "$hooks"
git -C "$repo" config factory.hooksPath "$hooks"
git -C "$repo" config factory.productionBranch "$PRODUCTION_BRANCH"
git -C "$repo" config factory.integrationBranch "$INTEGRATION_BRANCH"
[ -n "$CMD_GATE_FAST" ] && git -C "$repo" config factory.gateFast "$CMD_GATE_FAST"
git -C "$repo" config factory.heavy "$FACTORY_BIN/heavy"
git -C "$repo" config factory.heavyLock "$HEAVY_LOCK"      # a push by hand must wait for the same lock as the factory
echo "factory hooks installed in $hooks (production branch: $PRODUCTION_BRANCH)"
[ -z "$kept" ] || echo "the project's own hooks go on working:$kept"
