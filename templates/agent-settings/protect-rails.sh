#!/usr/bin/env bash
# PreToolUse hook (Claude Code): refuse edits to the guard rails and to already-merged migrations. Reads the tool call JSON
# on stdin; exit 2 blocks the call and shows the message to the agent. Install as
# .factory/agent-settings/protect-rails.sh (executable). Set FACTORY_INTEGRATION_BRANCH if yours is not staging.
input=$(cat)
path=$(printf '%s' "$input" | python3 -I -c 'import json,sys; d=json.load(sys.stdin); print((d.get("tool_input") or {}).get("file_path") or (d.get("tool_input") or {}).get("notebook_path") or "")' 2>/dev/null)
[ -n "$path" ] || exit 0
case "$path" in
  */.git/*|*/.githooks/*|*/.claude/settings*|*/.claude/hooks/*|*/.github/workflows/*|*/.factory/*|*/deploy/check-e2e-marker.sh)
    echo "blocked: $path is a guard rail owned by the human operator" >&2; exit 2 ;;
esac
# merged migrations are immutable: compare against the integration branch (any folder named migrations)
case "$path" in
  */migrations/*)
    rel=${path##*/}
    if git -C "$(dirname "$path")" cat-file -e "${FACTORY_INTEGRATION_BRANCH:-staging}:${path#"$(git -C "$(dirname "$path")" rev-parse --show-toplevel 2>/dev/null)"/}" 2>/dev/null; then
      echo "blocked: $rel is already merged; add a new migration instead" >&2; exit 2
    fi ;;
esac
exit 0
