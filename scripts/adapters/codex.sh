# Codex CLI, headless: `codex exec`. The operating system enforces the sandbox: the agent writes in its worktree and in the
# folders below, and nowhere else.
#
# A linked worktree keeps its git data in the main repository, which the sandbox leaves read-only, so a plain run cannot
# commit. Opening the whole .git would let the agent write hooks and config, which run outside the sandbox. Only what a
# commit and a rebase of THIS story need is opened; the protected branches, hooks and config stay read-only.
#   AGENT_NETWORK=1        allow network and listening on localhost (needed by most tests that start a server)
#   AGENT_WRITABLE_DIRS    more writable folders, separated by ':' (package caches, build output)
#   AGENT_SANDBOX          default workspace-write. danger-full-access is opt-in, for a dedicated machine only.
agent_command() {
  local wt=$2 common gitdir branch roots d old
  common=$(git -C "$wt" rev-parse --path-format=absolute --git-common-dir) && gitdir=$(git -C "$wt" rev-parse --path-format=absolute --git-dir) || { echo "adapter: $wt is not a git worktree" >&2; return 1; }
  roots=""
  add_root() { local e=${1//\\/\\\\}; e=${e//\"/\\\"}; roots="$roots${roots:+,}\"$e\""; }
  if [ "$common" != "$gitdir" ]; then
    branch="refs/heads/${STORY_BRANCH_PREFIX%/*}"
    case "$STORY_BRANCH_PREFIX" in */*) ;; *) echo "adapter: STORY_BRANCH_PREFIX must contain a '/' (story branches need their own folder)" >&2; return 1 ;; esac
    mkdir -p "$common/$branch" "$common/logs/$branch"
    for d in "$common/objects" "$common/$branch" "$common/logs/$branch" "$gitdir" "$common/packed-refs.lock"; do add_root "$d"; done
  fi
  # the lock needs a writable folder; one that contains the repository would open the hooks and every other story too
  d=$(cd -P "$(dirname "$HEAVY_LOCK")" 2>/dev/null && pwd -P) || { echo "adapter: the folder of HEAVY_LOCK ($HEAVY_LOCK) does not exist" >&2; return 1; }
  case "$(cd -P "$common" && pwd -P)/" in "$d"/*) echo "adapter: HEAVY_LOCK ($HEAVY_LOCK) lies in a folder that contains the repository; give it a folder of its own" >&2; return 1 ;; esac
  add_root "$(dirname "$HEAVY_LOCK")"
  old=$IFS; IFS=:; for d in ${AGENT_WRITABLE_DIRS:-}; do [ -n "$d" ] && add_root "$d"; done; IFS=$old
  AGENT_ARGV=(codex exec --json -C "$wt" -s "${AGENT_SANDBOX:-workspace-write}" -c 'approval_policy="never"' -c "sandbox_workspace_write.writable_roots=[$roots]")
  [ "${AGENT_NETWORK:-0}" = 1 ] && AGENT_ARGV+=(-c sandbox_workspace_write.network_access=true)
  [ -n "$AGENT_MODEL" ] && AGENT_ARGV+=(-m "$AGENT_MODEL")
  [ -n "$3" ] && AGENT_ARGV+=(-c "model_reasoning_effort=\"$3\"")
  AGENT_STDIN=$1; AGENT_STDIN_ARG=-      # "-" (read the prompt from stdin) goes last, after AGENT_EXTRA_FLAGS
}
