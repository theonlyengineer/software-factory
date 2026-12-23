# Antigravity CLI, headless: `agy -p`. Edits in the worktree are accepted; commands need an allow rule in the settings file.
# A call without one is denied, and the run goes on and still exits 0: the RESULT line and the commit decide, never the code.
#   AGENT_SETTINGS         default .factory/agent-settings/antigravity.json (passed for this session only, never saved)
# The time limit around the run is essential here: a denied call inside a batch of tool calls is reported to hang the CLI.
agent_command() {
  local settings
  settings=$(agent_settings antigravity.json)
  [ -n "$settings" ] || { echo "adapter: no settings file; copy templates/agent-settings/antigravity.example.json to .factory/agent-settings/antigravity.json" >&2; return 1; }
  AGENT_ARGV=(agy -p "$(cat "$1")" --mode "${AGENT_PERMISSION_MODE:-accept-edits}" --output-format json --settings "$settings")
  [ -n "$AGENT_MODEL" ] && AGENT_ARGV+=(--model "$AGENT_MODEL")
  [ -n "$3" ] && AGENT_ARGV+=(--effort "$3")
  AGENT_STDIN=/dev/null
}
