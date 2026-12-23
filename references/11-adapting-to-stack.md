# 11 - Adapting the factory to a stack (`factory.conf`)

The scripts know nothing about languages, frameworks or hosting. Everything stack-specific is a shell command in
`factory.conf`, run with `sh -c` inside the right directory with the **stack contract** in its environment:

| Variable | Meaning |
|---|---|
| `FACTORY_STORY` | story id, or `verify-<n>` for a verification slot |
| `FACTORY_WORKTREE` | the checkout the command runs in |
| `FACTORY_COMMIT` | the commit under test (verification only) |
| `FACTORY_STACK_NAME` | unique lowercase name, safe as a compose project / namespace / database prefix |
| `FACTORY_PORT_BASE` | first of 20 consecutive ports reserved for this stack (never hard-code ports) |

## The commands
| Setting | Contract | Failure meaning |
|---|---|---|
| `CMD_STACK_UP` | start this worktree's isolated stack (db, services, web) and wait until healthy | cannot test |
| `CMD_STACK_DOWN` | stop it AND wipe its data. **Test that the wipe really happens** (a wrapper once ignored the flag) | leaks volumes, pollutes later runs |
| `CMD_STACK_RESET` | wipe + start; used before the critical run | "could not verify": the same commit is tried again, no fix run is paid for |
| `CMD_GATE_FAST` | seconds-to-minutes: format, lint, typecheck, unit tests of what changed, plan/trace/migration checks | blocks push |
| `CMD_GATE_FULL` | all non-end-to-end checks: every unit/db/api/component test, generated-file freshness, build, scans, coverage ratchet. The delivery runs it itself on the rebased commit (`DELIVERY_GATE=1`) | a fix run |
| `CMD_E2E_TARGETED` | run a few specs; args appended | optional, for fix runs |
| `CMD_E2E_CRITICAL` | run the critical set of the commit in `$1`, **zero retries**, write the verdict to `E2E_VERDICT_FILE` (JSON: commit, ok, passed, failed, retries, reasons) | a fix run |
| `CMD_DEMO_REFRESH` | in the MAIN checkout: rebuild the demo from the integration branch | non-fatal |
| `CMD_POST_RELEASE_CHECK` | smoke test of production; exit 0 = healthy; version endpoint equals the released sha | alerts, release marked suspect |
| `CMD_DEPLOY_STATUS` | print the last deploy's state; exit 0 = healthy | health WARN/FAIL |
| `CMD_STORY_EXISTS` | exit 0 if story `$FACTORY_STORY` exists (default: grep the plan) | the id is rejected before any run |
| `CMD_CACHE_TRIM` | trim build caches; **must be safe while builds run** | disk fills |

Make the project's own wrapper (a `./run`, `make`, `just` or `./dev` script) the single entry point, and have `factory.conf` call
it. Pin the toolchain: a container where the platform allows it, a version file and a lock file where it does not (mobile and
desktop builds need the platform's own SDK on the host).

## What each kind of product needs
"Stack" means whatever a test run needs of its own: a database, a server, a simulator, a temporary home folder. The rules are the
same for all: one per run, named and numbered by the factory, fresh for the critical run, wiped afterwards.

| Product | The stack of one run | The critical set drives | Production means | Post-release check |
|---|---|---|---|---|
| **Web app** | services, database, ports | the real pages in a real browser, each promised width and language | the deployed site | version endpoint equals the commit, one read, one write |
| **Service / API** | the same without pages | the public interface over the network | the deployed service | the same |
| **Mobile app** | one simulator or emulator per run, plus its test backend | the installed app: launch, sign-in, core flow, offline and resume | an internal or beta track; the store itself is the owner's step | the build with this version is available on the track and starts |
| **Desktop app** | a clean user profile or VM snapshot | the packaged, installed app, including upgrade from the last version | the signed package on the download or update channel | the update channel offers this version; the package installs |
| **Command-line tool** | a temporary home and working folder | the built binary: exit codes, output, errors | the package registry or release page | install by the documented command, run `--version` |
| **Library / SDK** | a small consumer project | the published interface from the consumer's side, each supported runtime | the package registry | the consumer project installs and builds with the new version |
| **Data / batch job** | a small fixed dataset, its own schema | input to output with values computed by hand; run twice gives the same | the scheduler | one run on real input, checked by counts and totals |
| **Embedded / hardware** | an emulator; hardware in the scheduled matrix | the image on the emulator | a signed image offered to a first group | devices of the first group report the version |

**Mobile and other device builds, in detail**
- Create the device in `CMD_STACK_RESET` under the name `$FACTORY_STACK_NAME`, boot it, wait until it is ready; delete it in
  `CMD_STACK_DOWN`. Never use "the booted device": two runs would share it. Take emulator ports from `FACTORY_PORT_BASE`.
- One simulator with its build is a heavy job. Measure it, set `STACK_MEM_GB`, and expect one or two lanes on a laptop. Give each
  worktree its own build-output folder; share only read-only package caches.
- Building for a platform can need a machine of that platform. The simplest factory runs entirely on such a machine; only when it cannot,
  add one as a verifier (`10-multi-machine.md`).
- Signing keys and store credentials stay in the CI or the owner's hands; gates use debug signing. A store review cannot be
  rolled back quickly: use staged roll-outs and a remote switch for risky features. `AUTO_RELEASE=1` should reach an internal
  track at most.
- Physical devices, more OS versions and more screen sizes belong in the scheduled matrix, not in the critical set.

**One product, several platforms**: one plan. A story names the platforms it covers; the critical command runs the set of each
platform the commit touches (a shared core touches all) and merges them into ONE verdict. If platforms release separately, give
each its own factory (`.factory`, branches, production) and one shared `HEAVY_LOCK`.

## Verdict producers (`scripts/verdict-from-*.py`)
- Playwright: `npx playwright test --grep @critical --retries=0 --reporter=json > report.json; verdict-from-playwright.py report.json "$1" verdict.json`
- JUnit XML (pytest `--junitxml`, go-junit-report, Gradle, Cypress junit reporter): `verdict-from-junit.py report.xml "$1" verdict.json`
- Anything else: write the JSON yourself; `verdict-check.py` validates it (ok, passed>=1, failed=0, skipped=0, flaky=0, retries=0, commit matches).

## Worked examples (adapt the names)
**Web app, Node/TypeScript, Docker Compose, Playwright**
```
STACK_ENGINE=docker
CMD_STACK_UP='docker compose -p "$FACTORY_STACK_NAME" up -d --wait'
CMD_STACK_DOWN='docker compose -p "$FACTORY_STACK_NAME" down -v --remove-orphans'
CMD_STACK_RESET='docker compose -p "$FACTORY_STACK_NAME" down -v --remove-orphans && docker compose -p "$FACTORY_STACK_NAME" up -d --wait && ./scripts/migrate-and-seed'
CMD_GATE_FAST='./run lint && ./run typecheck && ./run test --changed'
CMD_GATE_FULL='./run lint && ./run typecheck && ./run test --coverage && ./run build && ./run audit'
CMD_E2E_CRITICAL='./run e2e --grep @critical --retries=0 --reporter=json > e2e/report.json; python3 -I "$FACTORY_BIN"/verdict-from-playwright.py e2e/report.json "$1" e2e/critical-result.json'
E2E_VERDICT_FILE=e2e/critical-result.json
```
Compose file: take ports from `${FACTORY_PORT_BASE}` + offsets; name volumes per project; mount a shared READ-ONLY dependency cache.

**Python service, pytest**
```
CMD_GATE_FULL='ruff check . && mypy . && pytest -q --cov --cov-fail-under=85'
CMD_E2E_CRITICAL='pytest -m critical -p no:randomly --maxfail=0 --junitxml=report.xml; python3 -I "$FACTORY_BIN"/verdict-from-junit.py report.xml "$1" critical-result.json'
```
**Rust workspace**: `cargo fmt --check && cargo clippy -D warnings && cargo nextest run`; mount a persistent build-output volume
shared by story worktrees (cold compiles are slow) and trim it with `CMD_CACHE_TRIM` (incremental data and files untouched for a
day) because it grows without bound.
**Go**: `golangci-lint run && go test ./... -race`; E2E with the project's integration binary; JUnit via `gotestsum`.
**Rails/Django**: gate = linters + test suite; stack = compose with the app, database and a headless browser; seed script.
**Android (Gradle)**, one emulator per run:
```
CMD_STACK_RESET='./run emulator-delete "$FACTORY_STACK_NAME"; ./run emulator-create-and-boot "$FACTORY_STACK_NAME" "$FACTORY_PORT_BASE"'
CMD_STACK_DOWN='./run emulator-delete "$FACTORY_STACK_NAME"'
CMD_GATE_FULL='./gradlew lint testDebugUnitTest assembleDebug'
CMD_E2E_CRITICAL='./run connected-tests critical "$FACTORY_STACK_NAME" report.xml; python3 -I "$FACTORY_BIN"/verdict-from-junit.py report.xml "$1" critical-result.json'
```
**Apple platforms (Xcode)**, one simulator per run: `xcrun simctl create "$FACTORY_STACK_NAME" ...` and `simctl delete`; the gate builds
and runs the unit tests; the critical command runs the UI test plan against that simulator with its own `-derivedDataPath`, and
converts the result to JUnit XML for `verdict-from-junit.py`.
**Cross-platform UI toolkits**: unit and component tests in the gate; the critical set runs the same flows on one simulator and one
emulator, one after the other, and writes one verdict.
**Desktop app**: the critical command builds the package, installs it into a clean profile, drives it, uninstalls it.
**Command-line tool / library**: `STACK_ENGINE=none`; the critical command installs the built package into a temporary folder and uses it
as a user would.
**Static site / library**: single environment, `PRODUCTION_BRANCH=INTEGRATION_BRANCH`, critical set = build + link check + a
smoke render; release = publish step in CI behind the same tag guard.

## Rails and settings for the agent
See `14-agent-compatibility.md` and `templates/agent-settings/`. Allow the commands the prompts use, deny destructive and
guard-bypassing forms, and put nothing the prompts rely on where it would need an answer. List what no story may change in
`PROTECTED_PATHS` (CI, hooks, agent settings, signing configuration, already merged migrations).

## Checklist when adapting
1. `CMD_STACK_RESET` followed by `CMD_STACK_DOWN` leaves nothing behind (list containers/volumes/ports afterwards).
2. Two stacks with different `FACTORY_STACK_NAME` run side by side without port or data collisions.
3. The fast gate is quick (< 2 min typical) and the full gate completes headless with no prompts.
4. The critical command fails (exit and verdict) when you break a critical test on purpose, and fails when zero tests match.
5. The post-release check fails against a broken deploy.
6. `factory doctor` is clean; `scripts/selftest.sh` passes; one walking-skeleton story delivers and releases.
