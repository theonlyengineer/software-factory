# opencode, headless: `opencode run`. By default it allows EVERY command with your own authority, so this adapter refuses to
# start until the repository carries an opencode.json(c) with permission rules (example: templates/agent-settings).
#   AGENT_MODEL              provider/model; the effort is added as its #variant (set AGENT_EFFORT= if the model has none)
#   AGENT_ALLOW_UNRESTRICTED=1  start without rules; for a dedicated machine only
agent_command() {
  local f ok="" model=$AGENT_MODEL
  for f in "$2/opencode.json" "$2/opencode.jsonc"; do [ -f "$f" ] && grep -q '"permissions"' "$f" && ok=1; done
  [ -n "$ok" ] || [ "${AGENT_ALLOW_UNRESTRICTED:-}" = 1 ] || { echo "adapter: no opencode.json(c) with \"permissions\" in the repository; without it opencode allows everything" >&2; return 1; }
  AGENT_ARGV=(opencode run --standalone --format json)
  if [ -n "$model" ]; then case "$model" in *'#'*) ;; *) [ -n "$3" ] && model="$model#$3" ;; esac; AGENT_ARGV+=(--model "$model"); fi
  AGENT_STDIN=$1
}
