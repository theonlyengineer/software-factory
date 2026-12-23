# 14 - Running the factory with any coding agent

The skill and the factory work with any agent that can (a) read a Markdown skill or be pointed at `SKILL.md`, and (b) run a
prompt without a terminal and print its last message. Facts below were checked in December 2026 against official documentation,
source code and `--help`. CLIs change fast: `factory agent-smoke` after every CLI update is the real check.

## 14.1 Two different uses of an agent
1. **The coordinator** reads this skill in an interactive session. It needs the skill installed (14.2).
2. **The headless runs** build and fix stories. They need an adapter (14.3) and permissions (14.4); they never load this skill.
The two may be different agents, and different projects may use different ones.

## 14.2 Installing the skill
`SKILL.md` follows the open Agent Skills format (https://agentskills.io/specification): `name` equal to the folder name,
`description` up to 1024 characters, body under 500 lines, details in `references/`. Keep the folder named `software-factory`.

| Agent | Project folder | User folder | Call it |
|---|---|---|---|
| Codex | `.agents/skills/` | `~/.agents/skills/` | `$software-factory` |
| Antigravity | `.agents/skills/` | `~/.gemini/config/skills/`; also `~/.agents/skills/` from CLI 1.5.16 | `/software-factory` |
| opencode | `.agents/skills/`, `.opencode/skills/` | `~/.agents/skills/`, `~/.config/opencode/skills/` | `@software-factory` |
| Claude Code | `.claude/skills/` | `~/.claude/skills/` | `/software-factory` |
| any other | - | - | "read <path>/SKILL.md and follow it" |

`.agents/skills/` is the shared place. Where an agent does not read it, link the folder from its own place. Antigravity CLIs before
1.6.1 can refuse a linked global skill: clone there instead.

**Rules for the agents of the target project belong in one `AGENTS.md`** at its root (from `templates/docs/project-rules.md`).
Codex, Antigravity and opencode read it; Claude Code reads it from 2.1.277 when the project has no rules file of its own kind.
Keep it short: Codex stops at 32 KiB for all of them together, Antigravity at 24 KB for each file.

## 14.3 The headless contract
`scripts/adapters/README.md` is the interface. What every adapter relies on, and what differs:

| | Codex | Antigravity | opencode | Claude Code |
|---|---|---|---|---|
| Command | `codex exec --json -` | `agy -p` | `opencode run --format json` | `claude -p --output-format json` |
| Prompt | stdin | argument | stdin | stdin |
| Output | JSON lines | JSON | JSON lines | JSON |
| Reports cost | no | no | yes | yes |
| Unapproved action | refused, run goes on | refused, run goes on, **exit 0** | refused, run goes on | refused, run goes on |
| Commands run in an OS sandbox | yes | not with the adapter's settings | no | optional |

Consequences the scripts already handle:
- **Exit codes and claims are not evidence.** A run is done when git shows a clean worktree with a new commit on its branch.
- **stdin is always a file or /dev/null.** Several CLIs wait for ever on an open pipe.
- **The factory creates the worktree and starts the agent inside it.** Permissions, sandboxes and rules files are all scoped to
  the start folder, and a sandboxed agent cannot create a worktree.
- **Every run has a time limit** (`AGENT_RUN_LIMIT_MIN`), and what it leaves running is ended with it.
- **No cost, no budget.** With agents that report none, `DAILY_BUDGET_USD` never triggers; use `DAILY_RUN_CAP`.

## 14.4 Permissions, from strongest to weakest
1. **Delivery line** (every agent): protected paths, the full gate and the critical tests on the exact commit.
2. **Git hooks** (every agent): `run-agent.sh` marks its runs, and the hooks refuse to move or push a protected branch for them.
   This stops mistakes. An agent that removes the mark gets past it, so it is not a wall.
3. **An operating-system sandbox.** The Codex adapter opens the story's worktree, its own refs, the object store and the folder of
   the heavy lock. Hooks, git config, the protected branches, the main checkout and other stories stay read-only. Do not "fix" a
   refused commit by opening the whole `.git`: a hook written there runs later, outside the sandbox.
4. **Command allow lists** (`templates/agent-settings/`). An allowed script can still write anywhere the user can.
For anything valuable on the same machine, run the factory as its own user, in a VM or on its own machine.

Sandboxed agents and tests: `AGENT_NETWORK=1` is needed to download packages and to listen on localhost. Package caches outside the
worktree go into `AGENT_WRITABLE_DIRS`. A container engine, a simulator or a device bridge is usually not reachable from inside
the sandbox. Then either let the delivery run those tests (it runs outside), or use a dedicated machine with
`AGENT_SANDBOX=danger-full-access` as a recorded decision of the owner.

Inside a sandbox a process may not see others: `kill -0` answers "not permitted" and `ps` may fail. Never read that as "gone"
(`lib/proc.sh`).

## 14.5 When the agent is not available
`parse-result.py` turns every CLI's way of saying it into `LIMIT`, `AUTH`, `CONFIG` or `INFRA`. All lanes then wait together, one
sends a tiny probe every `AGENT_PROBE_MIN` minutes, and they go on when it answers. No story loses an attempt, however long it
takes. `factory health` shows the reason.

## 14.6 Adding an agent
Write `.factory/adapters/<name>.sh` in the project (updates leave it alone), or use `AGENT_ADAPTER=generic` with `AGENT_CMD`.
Then: a run that finishes, a run that is refused something, a limit or login error, a wrong flag. Check that each gives the right
status word, then `factory agent-smoke`.

## 14.7 Sources
Agent Skills: agentskills.io/specification. Codex: learn.chatgpt.com/docs (build-skills, non-interactive-mode,
agent-approvals-security, agent-configuration/agents-md) and github.com/openai/codex. Antigravity: antigravity.google/docs (skills,
rules, permissions, cli/headless) and github.com/google-antigravity/antigravity-cli. opencode: github.com/anomalyco/opencode
(docs content, `packages/cli/src/run`). Claude Code: code.claude.com/docs/en (skills, memory, headless, permissions, errors).
