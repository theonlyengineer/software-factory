# Claude Code, headless. Least privilege: file edits are accepted, every command must be allowed by the settings file, and a
# headless run cannot answer a prompt (an unapproved call is denied).
#   AGENT_PERMISSION_MODE  default acceptEdits. bypassPermissions is opt-in, for a dedicated machine only.
#   AGENT_SETTINGS         the settings file; default .factory/agent-settings/claude.json, then <repo>/.claude/settings.json.
#                          It is passed explicitly because a folder that was never trusted ignores the project's ALLOW rules.
#   AGENT_ALLOWED_TOOLS    optional extra allow list, one string: 'Bash(make *),Bash(npm run *)'
agent_command() {
  local settings
  AGENT_ARGV=(claude -p --output-format json --permission-mode "${AGENT_PERMISSION_MODE:-${CLAUDE_PERMISSION_MODE:-acceptEdits}}")
  [ -n "$AGENT_MODEL" ] && AGENT_ARGV+=(--model "$AGENT_MODEL")
  [ -n "$3" ] && AGENT_ARGV+=(--effort "$3")
  [ -n "${AGENT_ALLOWED_TOOLS:-}" ] && AGENT_ARGV+=(--allowedTools "$AGENT_ALLOWED_TOOLS")
  settings=$(agent_settings claude.json "${CLAUDE_SETTINGS_FILE:-$REPO/.claude/settings.json}")
  [ -n "$settings" ] && AGENT_ARGV+=(--settings "$settings")
  AGENT_STDIN=$1
}
