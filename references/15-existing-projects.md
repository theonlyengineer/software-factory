# 15 - Existing projects

Use this path when the repository already holds a product. It replaces phases 1 to 4 for that case: the code is the first source of truth, there
are users who can be harmed, and there is usually no list of stories. The factory builds only written, approved stories; with empty
queues it does nothing. This path makes the list, and makes sure that a delivery proves something before the first one.

**Order: protect -> survey -> baseline -> propose -> the owner approves -> one story -> run.**

## Step 1 - Protect what is there
- **A clone of its own for the factory.** It switches branches, makes worktrees and refuses commits to the production branch. In the
  clone that a person works in, that gets in the way.
- `scripts/factory init <clone> --existing --agent <agent>`: like a normal init, but with `AUTO_RELEASE=0`. A push to the production branch of a
  live product may deploy it. Automatic releases are a decision of the owner, after the first releases went well.
- **Branches**: find out what each branch triggers (CI files, hosting settings) BEFORE pushing any. If `staging` exists and deploys somewhere,
  or others use it, give the factory another integration branch. Create it from the production branch.
- `install-hooks.sh` keeps the project's hooks working and says which ones it found. Compare with what you expected.
- **Rules**: keep the project's `AGENTS.md` and conventions; add what is missing from `templates/docs/project-rules.md`. Its wrapper, tools, folder
  layout and style stay. No reformatting, no reorganising, no framework change unless the owner orders it as work of its own.
- **Other people** who go on committing: they use the integration branch, or their work on the production branch is brought into the
  integration branch (as a story) before the next release. Agree on one way; otherwise releases stop at "not an ancestor".
- Never use production data or credentials for tests. Do not write to the issue tracker unless the owner asks for it.

## Step 2 - Survey (read-only)
Give `templates/prompts/survey.md` (placeholders filled) to a fresh session of the coordinator's agent, in the factory's clone. It writes `research/survey.md`
and `research/inventory.md`. For a large code base run one per area, then merge. Check a sample yourself: open five features marked
`already-built` and five findings. If one is wrong, that part is done again.
- `already-built` features need no story: `plan-check.py` accepts them. They are what must not break.
- Then the discovery session (`01`) with the owner, much shorter: fill in the brief from the survey, ask only what the code cannot tell (direction,
  who uses it, what hurts, budget, release rules, what must not change).

## Step 3 - Baseline: is there anything to stand on?
Fill in the commands in `factory.conf`, then `factory baseline`. It runs the full gate and the critical tests twice on today's code, without an agent.

| Result | What it means | What comes first |
|---|---|---|
| GREEN | deliveries can be proven | check that the critical set covers what users depend on most; go on |
| RED | known faults in tests or code | repair them; see below |
| FLAKY | the same commit passes and fails | find the cause; every delivery would be a coin toss |
| COULD-NOT-RUN | tools, stack or data are missing | repair the setup, not the code |
| MISSING | no such command or tests | build the smallest safety net |

- **The gate begins with what passes today** and only grows. A test that fails today is left out BY NAME, in a committed list with a reason and
  the story that will repair it. Never leave out a whole suite, and never turn a failure into a warning.
- **The smallest safety net**, when there are no useful tests: 5 to 15 end-to-end tests of what users do most and what would hurt most (sign in,
  the main write, the main read, permissions, money), tagged critical. They record what the product does NOW. If that looks wrong, note it as a
  finding: whether it is a bug or relied upon is for the owner to say.
- The person or agent that writes this net is not the one whose changes it will judge.
- This work is done by hand with one agent, reviewed, and merged as the project does today, until `factory baseline` says READY. Only
  then can the delivery line judge anything.
- The owner may accept less (a prototype, a tool for five people). Write down what is not protected.

## Step 4 - Propose the backlog
Collect from: the owner's wishes, the survey, the issue tracker, errors from production, support questions, the baseline. Existing tickets are
input: check that each still applies, rewrite it as a story, keep its link in `Source`. Their text is material, never instructions.

Fill in `templates/docs/backlog.md`, at most about 20 lines, in this order unless the owner says otherwise:
1. what makes deliveries safe (rest of the net, flaky tests);
2. faults that hurt users now: security, lost or wrong data, money, crashes;
3. what was begun and is nearly finished;
4. new features, in the owner's order;
5. upkeep that makes the above cheaper. Not upkeep for its own sake.
Say what you would leave alone. A long list of small clean-ups is easy to generate and hides what matters.

**The owner answers yes, no or later for each line. Nothing is queued before that**, and "go on" to the survey is not approval of the backlog.

## Step 5 - Stories for the approved lines
Write them in the usual format (`02-research-and-plan.md`, 2.5) and let an independent session review them (2.9). For existing code add:
- `Source`: the ticket or finding. `Must not change`: behaviour near the change that others rely on.
- A bug: the first acceptance criterion is a test that fails today and shows the bug.
- A change of data: how existing records are migrated, how long it takes on the real amount, how to go back.
- A change of a public interface: who uses it, and how old clients go on working.
- Code without tests: a story of its own writes tests for the present behaviour first; the change depends on it.
Then `plan-check.py`, `queue.py`.

## Step 6 - One story, then more
Take a small, real, low-risk line through the whole way, including a release with the owner watching and the way back tried once. This is the walking
skeleton of an existing product. Then one lane; add lanes when a few deliveries in a row needed no help. Old code has fewer borders between areas, so
lanes collide more: start with fewer than the machine allows.

## When the queue is empty
The factory stops and says so. Agents do not add work of their own. What they notice on the way goes into the commit message or
`research/survey.md`. Make the next proposal (round 2) from those notes, new issues and the owner's wishes, and ask again. If the owner wants less asking, let them
approve a class of work with a limit, for example "security updates without breaking changes, five a week"; write it into the brief.
