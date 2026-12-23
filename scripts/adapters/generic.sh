# Any other agent: AGENT_CMD (a shell command in factory.conf) reads the prompt on stdin and prints its final message, which
# ends with the RESULT line. It finds AGENT_MODEL, AGENT_RUN_EFFORT and FACTORY_WORKTREE in its environment.
agent_command() {
  [ -n "${AGENT_CMD:-}" ] || { echo "adapter: AGENT_CMD is not set" >&2; return 1; }
  export AGENT_MODEL AGENT_RUN_EFFORT="$3"
  AGENT_ARGV=(sh -c "$AGENT_CMD")
  AGENT_STDIN=$1
}
