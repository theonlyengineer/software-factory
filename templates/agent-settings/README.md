# Permission settings for unattended agents

A headless run cannot answer a permission question. It needs exactly the commands the prompts use, approved before, and nothing
more. The human approves this file once; no agent widens it.

| `AGENT_ADAPTER` | Start from | Put it at |
|---|---|---|
| `codex` | nothing: the adapter opens the sandbox for this story only | set `AGENT_NETWORK` and `AGENT_WRITABLE_DIRS` in `factory.conf` |
| `antigravity` | `antigravity.example.json` | `.factory/agent-settings/antigravity.json` |
| `opencode` | `opencode.example.json` | `opencode.json` in the repository, committed (story worktrees need it) |
| `claude` | `claude-settings.example.json`, `protect-rails.sh` | `.factory/agent-settings/claude.json` and `.factory/agent-settings/protect-rails.sh` |
| other | the same intent in its own format | wherever it reads it |

Then:
1. Replace `./run` with the project's own commands: the gate, the tests, the generators.
2. Check that every command in the prompts is allowed. A rule that would "ask" stops a headless run.
3. As the human, install the git hooks: `.factory/bin/install-hooks.sh <repo>`. They hold for every agent CLI.
4. Run `factory agent-smoke`. It checks the rails itself and does not believe the agent.

An allow list of commands is a guard against mistakes, not a wall: an allowed `sed` or test script can write anywhere the user
can. The wall is an operating-system sandbox (Codex has one), a separate user, a container or a dedicated machine. What catches the
rest is the delivery: it refuses protected paths, tests the exact commit itself, and the hooks refuse protected branches.
