# software-factory

An agent skill that runs an **autonomous software factory**: from a product idea (discovery with the human, research and
reverse engineering of reference software, a dependency-ordered plan) to continuously tested, automatically released software,
built by unattended coding-agent runs that are scheduled, proven, supervised and repaired without a human in the loop.

It is the generalised, hardened form of a factory that built a large product for weeks; every failure it met is catalogued with
the guard that now prevents it (`references/08-failure-catalog.md`). Nothing in it is specific to a product, a stack or a
machine - the single adapter is a `factory.conf` per project.

## What is inside
| Path | |
|---|---|
| `SKILL.md` | the entry point for the agent: phases, hard rules, where everything is |
| `references/` | the knowledge: overview, discovery checklist (mandatory info), research/reverse-engineering/planning, story lifecycle, environments and deploy guard, testing and gates, orchestration, prompts, **failure catalog**, operations runbook, stack adapters (web, mobile, desktop, service, command line, library), foundations + walking skeleton, coding agents, more machines (optional) |
| `scripts/` | the orchestration: lane driver, delivery, critical-test proof, release, heavy lock, supervisor, janitor, health, doctor, agent adapters, onboarding of optional extra machines, hooks, plan/trace/queue tools, `selftest.sh` |
| `templates/` | `factory.conf`, prompts, flow/TIP/review/change-request/test-report templates, CI workflow + deploy guard, agent permission settings, the brief |
| `examples/` | a worked failure cascade, three example configs |

## Requirements
git, bash 3.2+ (macOS default is fine), python3 (standard library only), and for real runs a coding agent that works without a terminal.
Adapters: Codex, Antigravity, opencode, Claude Code, and a generic one for any other. Docker only if your stack uses it. **One machine is
enough**; more are optional and join with one command (`references/10-multi-machine.md`). macOS and Linux.

## Install the skill
It is one folder in the open [Agent Skills](https://agentskills.io/specification) format. Clone it once to the place most agents share:
```
git clone <this repo> ~/.agents/skills/software-factory
```
Codex, opencode and current Antigravity read it there. Claude Code reads its own folder, so link it:
`mkdir -p ~/.claude/skills && ln -s ~/.agents/skills/software-factory ~/.claude/skills/software-factory`. Older Antigravity versions, installation per
project, and other agents: `references/14-agent-compatibility.md`. Any agent can also be told to read `SKILL.md` and follow it.
Then start a fresh session and say what you want, for example:

> Use the software-factory skill. I want to build <product>. Start with the discovery session.

For a project that already has code:

> Use the software-factory skill on this existing project. Survey it, check its tests, and propose a backlog for my approval.

## Prove it works on a machine (about 1 minute)
`scripts/selftest.sh` builds toy projects with stub agents, in independent parts that run side by side: two lanes with a rebase conflict,
failing tests repaired by fix runs, the guards of the production branch, outages and usage limits, every agent adapter against a fake CLI,
watchdogs, and extra machines that join and disappear. It must print `0 failed`. Then `factory agent-smoke` in your project does one small
real run with your agent and checks that its limits hold.

## Use it in a project
```
scripts/factory init /path/to/project --agent codex   # or antigravity, opencode, claude, generic. Copies the scripts into <project>/.factory/bin, writes factory.conf + prompts
$EDITOR /path/to/project/.factory/factory.conf   # the stack adapter (references/11-adapting-to-stack.md)
/path/to/project/.factory/bin/factory doctor     # checks the machine, the config, sizes the parallelism
/path/to/project/.factory/bin/install-hooks.sh /path/to/project   # human operator: protects the production branch
/path/to/project/.factory/bin/factory agent-smoke   # one small real run: login, permissions, limits
/path/to/project/.factory/bin/factory queue lane-1 STORY-1 STORY-2   # or drop queues/*.txt
/path/to/project/.factory/bin/factory start      # supervisor + janitor; lanes start from queues
/path/to/project/.factory/bin/factory health --fix   # run every 30 minutes
```
After an update of the skill: `scripts/factory init /path/to/project --update`, `install-hooks.sh` again, `factory restart`.
The first real story should be a thin vertical slice delivered by hand through the whole line (phase 4) before lanes multiply.

## Design principles (why it is different from "run an agent in a loop")
Prove the exact commit before it moves; never weaken a check; independent writer/reviewer/approver; one heavy job at a time;
release before building; park instead of blocking; infrastructure faults are not story failures; processes are tracked by pid
file, never by name; every pipeline change is exercised before it is relied on; the human is asked only about money, accounts,
contracts, legal text, devices and acceptance.

## Status: what has been tested, and how
- **Scripts**: `scripts/selftest.sh`, about 200 checks, all passed on macOS with bash 3.2. This version has not been run on Linux yet; the one before it passed on Ubuntu 24.04.
- **Agents, one real `agent-smoke` run each**: Codex CLI 0.164.0 and Claude Code 2.1.357, both READY. Antigravity CLI 1.4.12 started but
  was not logged in on the test machine; opencode was not installed. For these two only the command line, input, output and error handling
  are tested, against fake CLIs. Run `factory agent-smoke` before you rely on any of them.
- **A real project** (a website rebuild, 13 stories, Claude Code) ran from discovery to release with an earlier version of this skill; what
  it found is in `references/08-failure-catalog.md`, section G. Section H comes from factories that ran for months.
- **Not tested for real**: the path for existing projects as a whole (its scripts are in the self-test), extra machines on separate hardware (the self-test uses separate clones on one machine), a hosted deploy workflow,
  and mobile or desktop products (guidance and an example configuration, no real project yet).
