# 10 - More machines (optional)

**One machine is a complete factory.** Everything in this skill works on one: building, testing, delivering, releasing. Nothing asks for
a second one, no phase waits for one, and a factory that used more goes on when they disappear. Skip this page until a
measurement says otherwise.

## When another machine is worth it
Look first at what one machine loses time on; most of it is cheaper to fix than a machine is to run.
1. `factory health` and `state/progress.log`: do finished stories wait for the critical run of others? Is memory or disk the reason for `START-HOLD`?
2. Make the critical set smaller or faster, remove flakes, lower the number of lanes to what `factory doctor` prints.
3. Still waiting for tests most of the day -> add **one verifier**. Tests no longer pause the builds.
4. Tests keep up, but there are more ready stories than lanes -> add **a builder**.
A machine of another kind can be a need instead of a gain: tests that only run on one operating system or with one device need a verifier of
that kind (then set `VERIFY_FALLBACK=0`).

| Role | Runs | Needs |
|---|---|---|
| (none) | everything; the ordinary case | - |
| **verifier** | the critical tests of the others' deliveries, nothing else | the project's test tools; no agent, no agent login |
| **builder** | its own lanes, and delivers them itself | the same, plus the agent CLI, logged in |

Start with a verifier: it is simpler, and it removes the bottleneck. A second builder makes deliveries compete: each one that loses the
race is rebased and tested again. That is safe, but it costs test time, so with several builders a verifier should come first.

## Onboarding: the same five steps for every machine
Before the first one, once per project: commit `.factory` (scripts, prompts, `factory.conf`; not `state/`), write `CMD_MACHINE_CHECK` in `factory.conf`, one command that exits 0 when a machine has what
this project needs (SDK versions, container engine, images, simulator, secrets present). And let paths in `factory.conf` use `$REPO`.

1. **Prepare** the machine: git, bash, python3, the project's tools; its own user account without personal credentials; time
   synchronisation on; it does not sleep; for a builder the agent CLI, logged in.
2. **Access**: its own key or token for the repository, with write access, so that it can be withdrawn alone.
3. **Clone** the project (`.factory` comes with it) and **join**:
   ```
   git clone <url> project && cd project
   .factory/bin/factory machine join --role verifier --name v1
   ```
4. **Start** it: `factory start` and `factory schedule --install` (restarts what died). Services that must survive a reboot without a
   login need the system's own way (on Linux `loginctl enable-linger <user>`).
5. **Use** it: a verifier needs `VERIFY_MODE=remote` in the shared `factory.conf`, once. A builder needs stories: `factory queue <lane> <story>...`
   on that machine. Then watch the first delivery that uses it.

`join` does the rest and is the same everywhere:

| Stage | What it does |
|---|---|
| 1 configuration | writes `.factory/machine.conf` (name, role, this clone's paths, its own queues); names settings that still point to another machine |
| 2 repository | branches, git hooks, proves that it may push |
| 3 machine and tools | `factory doctor` and `CMD_MACHINE_CHECK` |
| 4 proof | verifier: the critical tests pass here on a commit that is already integrated. Builder: `factory agent-smoke` (one small paid run) |
| 5 registration | puts it on the list; only now `factory start` works |

It stops at the first stage that fails, says why, and is run again after the repair. A machine that is not READY takes no work.
What is particular to a machine (`HEAVY_LOCK`, `DISK_PATH`, `STACK_MEM_GB`, another agent) goes below the marked line in `machine.conf`; it
never goes into git. Caps such as `DAILY_RUN_CAP` count per machine.

**See them**: `factory machine list` (answers, silent, clock differs, other script version). **Take one out**: `factory machine leave` on it, or
`factory machine remove <name>` from anywhere when it is gone, then withdraw its key. **Update**: update `.factory` in the repository, pull
on each machine, then there `install-hooks.sh <repo>` (hooks are not part of a clone) and `factory restart`. A verifier from an older
version of this skill (`FACTORY_VERIFIER=1`) joins once like a new machine; until then the others test for themselves.

## How it works
The git remote is the only connection; machines never need to reach each other. What they write there is visible to everyone who can read the
repository: the name you chose, role, system, size, time. No host name, address or user.
- A machine is one ref, `refs/factory/machines/<name>`, renewed every few minutes. Silent for `MACHINE_STALE_MIN` = gone.
- A delivery offers its rebased commit as `refs/factory/candidates/<sha>`. The verifier answers with the tag `e2e-critical/<sha>`, or with
  `refs/factory/rejected/<sha>`, whose message holds the failing tests, or says that it could not test.
- **No verifier answers**: the delivery runs the tests on its own machine (`VERIFY-LOCAL`), also when the verifier dies during the test. Slower, but
  nothing stops. With `VERIFY_FALLBACK=0` it waits, and health reports a FAIL.
- **Two builders deliver at once**: the remote decides. The loser takes its merge back, rebases on the winner and is tested again.
- A story belongs to one machine's queue. Give machines different epics; the same story in two queues is built twice.
- One verifier is enough for several builders. A second one is a spare: both test the same commits.

## Size of a machine
parallel story stacks <= min(cores / 3, (RAM_GB - 2) / STACK_MEM_GB), plus one verification stack. `factory doctor` prints it. Measure
`STACK_MEM_GB` from a real run. A verifier runs one stack at a time and must be otherwise quiet.

## Shared machines
When others use the machine too: cap the factory as a whole, not run by run (on Linux one systemd slice with `MemoryMax` and `CPUQuota` for the
user or the services), keep a log of memory and the largest processes so that a freeze can be explained afterwards, and do small
clean-up jobs in one container, not one container each. Copy results back as an archive stream; a hung copy tool looks like a
running job.

## What goes wrong with several machines
Clocks that differ (`machine list` shows it) - time synchronisation. A cold first build is slow - warm the caches before step 5. Two machines
with one token hit rate limits - one each. Different tool versions - `CMD_MACHINE_CHECK` compares them, and the proof run finds the rest.
