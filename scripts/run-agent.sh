#!/usr/bin/env bash
# run-agent.sh <build|fix|probe> <story> <prompt-file> <cwd> [effort]
# One headless agent run: registered by pid (so it can be paused, parked and counted), limited in running time, its output
# kept under state/runs/, its cost written to state/agent-runs.log, and one status line printed (see parse-result.py).
# The adapter is the only part that knows the agent CLI (adapters/README.md); swapping the agent never touches the driver.
. "$(dirname "$0")/lib/common.sh"
kind=$1 story=$2 prompt=$3 cwd=$4 effort=${5-$AGENT_EFFORT}
out="$RUNS/$story.$kind.json"; err="$RUNS/$story.$kind.err"
finish() { printf '%s %s %s %s\n' "$story" "$kind" "$1" "$(ts)" >> "$RUNLOG"; echo "$1"; exit 0; }
[ -n "$AGENT_ADAPTER" ] || finish "CONFIG AGENT_ADAPTER is not set in factory.conf | cost=n/a"
adapter="$FACTORY_DIR/adapters/$AGENT_ADAPTER.sh"; [ -f "$adapter" ] || adapter="$FACTORY_BIN/adapters/$AGENT_ADAPTER.sh"
[ -f "$adapter" ] || finish "CONFIG no adapter named $AGENT_ADAPTER | cost=n/a"
[ -d "$cwd" ] || finish "CONFIG the folder $cwd does not exist | cost=n/a"

agent_settings() {  # agent_settings <file name> [fallback path]: the settings file to pass, or nothing
  local f; for f in "${AGENT_SETTINGS:-}" "$FACTORY_DIR/agent-settings/$1" "${2:-}"; do [ -n "$f" ] && [ -f "$f" ] && { echo "$f"; return 0; }; done; return 0
}
AGENT_ARGV=(); AGENT_STDIN=/dev/null; AGENT_STDIN_ARG=""
. "$adapter"
pid_register "$kind" "$story"
trap 'pid_unregister "$kind" "$story"' EXIT
: > "$out"; : > "$err"
if ! type agent_command >/dev/null 2>&1 || ! agent_command "$prompt" "$cwd" "$effort" 2> "$err" || [ ${#AGENT_ARGV[@]} -eq 0 ]; then
  why=$(tail -1 "$err"); finish "CONFIG ${why:-adapter: $AGENT_ADAPTER.sh does not define agent_command (see adapters/README.md)} | cost=n/a"
fi
if [ -n "$AGENT_EXTRA_FLAGS" ]; then eval "extra=($AGENT_EXTRA_FLAGS)"; AGENT_ARGV+=("${extra[@]}"); fi   # quoting in factory.conf is honoured
[ -n "$AGENT_STDIN_ARG" ] && AGENT_ARGV+=("$AGENT_STDIN_ARG")
# FACTORY_AGENT_RUN marks everything the agent starts: the git hooks refuse to move or push a protected branch when it is set.
hooks_restore
export FACTORY_AGENT_RUN=1 FACTORY_REPO="$REPO" FACTORY_INTEGRATION_BRANCH="$INTEGRATION_BRANCH" HEAVY_LOCK
export_stack_env "$story" "$cwd"
limit=$AGENT_RUN_LIMIT_MIN; [ "$kind" = probe ] && limit=5
code=0
(cd "$cwd" && exec python3 -I "$FACTORY_BIN/run-limited.py" --minutes "$limit" -- "${AGENT_ARGV[@]}" < "$AGENT_STDIN" > "$out" 2>> "$err") || code=$?
finish "$(python3 -I "$FACTORY_BIN/parse-result.py" "$out" --err "$err" --code "$code")"
