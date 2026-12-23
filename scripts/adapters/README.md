# Agent adapters

One small file per agent CLI. It is the only place that knows the CLI; the driver, the prompts and the delivery line do not.
`run-agent.sh` sources `<name>.sh` (first from the project's `.factory/adapters/`, then from here), calls `agent_command`, and
runs what it set, inside the story's worktree, under a time limit, with stdin, stdout and stderr redirected.

```bash
agent_command() {   # agent_command <prompt-file> <worktree> <effort>
  AGENT_ARGV=(my-agent --headless --json)   # required: the command and its arguments
  AGENT_STDIN=$1                            # what it reads on stdin: the prompt file, or /dev/null
}
```
To report a problem in the setup, print a reason on stderr and return 1: the run becomes `CONFIG`, and lanes wait for a repair.

Requirements for any CLI: it runs without a terminal, never waits for an answer, and its last message ends with the
`RESULT:` line. `parse-result.py` reads JSON, JSON lines and plain text. A CLI that prints plain text needs no parser change.
Then prove it: `factory agent-smoke`. Do not write to the user's own agent configuration from an adapter.

The facts each adapter relies on, with sources, are in `references/14-agent-compatibility.md`.
