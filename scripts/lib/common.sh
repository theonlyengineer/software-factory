#!/usr/bin/env bash
# Shared helpers for every factory script. Source it; it loads the project's factory.conf and defines portable
# helpers (macOS and Linux, bash 3.2 compatible: no associative arrays, no mapfile, no ${var^^}).
#
#   FACTORY_DIR   the project's .factory directory (default: the parent of the scripts directory)
#   FACTORY_CONF  the configuration file (default: $FACTORY_DIR/factory.conf)
#
# Never print secrets from here. Nothing in this file is specific to a product, a stack or a machine.

[ -n "${FACTORY_COMMON_LOADED:-}" ] && return 0
FACTORY_COMMON_LOADED=1

_fac_here() { cd "$(dirname "${BASH_SOURCE[1]:-${BASH_SOURCE[0]}}")" && pwd; }
FACTORY_BIN=${FACTORY_BIN:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}
FACTORY_DIR=${FACTORY_DIR:-$(cd "$FACTORY_BIN/.." && pwd)}
FACTORY_CONF=${FACTORY_CONF:-$FACTORY_DIR/factory.conf}
. "$FACTORY_BIN/lib/proc.sh"
export FACTORY_BIN FACTORY_DIR   # factory.conf commands reference the scripts as "$FACTORY_BIN/..." (a fresh worktree does not contain .factory)

# ---------------------------------------------------------------- defaults (overridden by factory.conf)
PROJECT_NAME=project
REPO=                                  # the main checkout (absolute path); required
WORKTREES=                             # where story worktrees live; default: $REPO/../<repo-name>-wt
INTEGRATION_BRANCH=staging             # stories merge here after the critical tests passed on the exact commit
PRODUCTION_BRANCH=main                 # equal to INTEGRATION_BRANCH when there is a single environment
REMOTE=origin
STORY_BRANCH_PREFIX=story/             # one branch per story: story/<ID>
STATE_DIR=                             # runtime state; default: $FACTORY_DIR/state (keep it out of git)
PLAN_DIR=                              # where the plan (epics/stories) lives; used by plan checks and story lookup
AUTO_RELEASE=1                         # 1 = release to production after every delivery; 0 = stop at the integration branch

# agent runner (see adapters/README.md): antigravity | claude | codex | opencode | generic | your own. No default: name it.
AGENT_ADAPTER=
AGENT_MODEL=                           # empty = the CLI's default model
AGENT_EFFORT=medium
AGENT_FIX_EFFORT=medium
AGENT_EXTRA_FLAGS=                     # more arguments for the CLI; shell quoting inside the value is honoured
AGENT_SETTINGS=                        # permission settings file (default: .factory/agent-settings/<adapter>.json)
AGENT_WRITABLE_DIRS=                   # more folders a sandboxed agent may write, separated by ':'
AGENT_NETWORK=0                        # 1 = a sandboxed agent may use the network and listen on localhost
AGENT_RUN_LIMIT_MIN=900                # running time after which an agent run is ended (paused time does not count)
AGENT_PROBE_MIN=15                     # while the agent is unavailable (limit, login, broken setup): minutes between probes
COMMIT_TRAILERS=                       # lines appended to every commit message the agents make, separated by \n

# commands that adapt the factory to a stack. Run inside the worktree unless noted. See references/11-adapting-to-stack.md
CMD_STACK_UP=                          # start the story's isolated stack (optional)
CMD_STACK_DOWN=                        # stop it and WIPE its data (optional)
CMD_STACK_RESET=                       # wipe and start again (used by the critical E2E for a fresh database)
CMD_GATE_FAST=                         # pre-push gate: format, lint, unit tests, plan/trace checks
CMD_GATE_FULL=                         # the full gate
DELIVERY_GATE=1                        # 1 = the delivery runs CMD_GATE_FULL itself on the rebased commit (the builder never judges its own work)
PROTECTED_PATHS=".github/workflows/ .gitlab-ci.yml .factory/bin/ .factory/adapters/ .factory/agent-settings/ .factory/factory.conf .githooks/ .claude/settings .claude/hooks/ .codex/ opencode.json"
                                       # path prefixes a story may not change; `factory allow <story>` makes one exception
CMD_E2E_TARGETED=                      # run a few E2E specs (optional, for fix runs)
CMD_E2E_CRITICAL=                      # run the critical end-to-end tests of the commit in $1; must write $E2E_VERDICT_FILE
E2E_VERDICT_FILE=                      # relative to the verification worktree; JSON: {commit, ok, passed, failed, retries, reasons}
CMD_E2E_MATRIX=                        # the full matrix, scheduled (matrix-check.sh)
CMD_DEMO_REFRESH=                      # in the main checkout: refresh the live demo/staging after a delivery (optional)
CMD_DEPLOY_STATUS=                     # print the state of the last production deploy; exit 0 = healthy (optional)
CMD_POST_RELEASE_CHECK=                # smoke check run after a release; non-zero = release suspect (optional)
CMD_STORY_EXISTS=                      # exit 0 if story id $1 exists in the plan; default: grep the plan dir for the id
CMD_AGENT_AUTH_CHECK=                  # exit 0 if the agent CLI is logged in (optional)
NOTIFY_CMD=                            # called as: $NOTIFY_CMD "<one-line message>" for things the owner must see (optional)

# verification of the rebased commit before the integration branch moves
VERIFY_MODE=local                      # local = this machine runs the critical tests; remote = a verifier machine does (see 10-multi-machine.md)
VERIFY_TIMEOUT_MIN=120
VERIFY_FALLBACK=1                      # 1 = when no verifier answers, this machine runs the critical tests itself; 0 = wait (only the verifier can run them)

# more machines (optional; `factory machine join` writes these into .factory/machine.conf on each extra machine)
MACHINE_NAME=                          # empty = the ordinary case: one machine
MACHINE_ROLE=                          # verifier | builder
MACHINE_ID=
MACHINE_READY=
MACHINE_STALE_MIN=30                   # a machine silent for this long is treated as gone
CMD_MACHINE_CHECK=                     # exit 0 if a machine has what this project needs (SDKs, images, secrets); run when a machine joins
QUEUES=                                # the lane queues of this machine; default: $FACTORY_DIR/queues

# machine protection
HEAVY_LOCK=/tmp/software-factory-heavy.lock   # machine-wide: one heavy job (gate, E2E) at a time
MAX_FIX_RUNS=2                         # fix runs allowed at once while other work is held back (release first)
FIX_PAUSES_BUILDS=1                    # 0: builds go on during fix runs (a machine with room for both); deliveries still pause them
PARK_AFTER_MIN=180                     # a story in its fix loop this long is parked so it cannot block the queue
HEAVY_LIMIT_MIN=150                    # kill a heavy job (gate, critical E2E) held this long
HEAVY_TARGETED_LIMIT_MIN=45            # kill a targeted E2E held this long (it takes minutes; longer means it loops)
HEAVY_WARN_MIN=90
RELEASE_STALL_MIN=180                  # no release this long while stories wait => self-heal and notify
REDELIVER_MAX=3                        # automatic re-deliveries per story and window
REDELIVER_WINDOW_MIN=120
UNVERIFIED_RETRY_MAX=3                 # tries for a commit whose verification could not complete (stack did not start), before a fix run
UNVERIFIED_RETRY_SLEEP=180
RELEASE_RETRY_MIN=30                   # minutes between automatic retries of a release or push that failed
DISK_PATH=/                            # path whose free space is watched
DISK_LOW_GB=40                         # janitor cleans below this
DISK_CRITICAL_GB=10
MAX_AGENT_RUNS=0                       # agent runs at once on this machine, all lanes together (0 = one per lane)
MAX_LANE_STARTS=2                      # lanes the supervisor starts per round: many at once fill the disk and the memory
START_MIN_MEM_GB=1                     # no new agent run below this much free memory, or below DISK_CRITICAL_GB of disk
INFRA_RETRY_MAX=24                     # retries (not counted as failures) for infrastructure errors per run
INFRA_RETRY_SLEEP=300                  # seconds between those retries
DAILY_BUDGET_USD=0                     # 0 = no cap; otherwise lanes pause when the day's REPORTED cost passes it
DAILY_RUN_CAP=0                        # 0 = no cap; the cap to use with agents that report no cost
STACK_MEM_GB=4                         # rough memory of one full stack; used by `factory doctor` to size parallelism
STACK_ENGINE=none                      # none | docker  (docker enables container throttling and leftover-stack cleanup)
STACK_NAME_PREFIX=                     # prefix of stacks to manage (docker project names); default fac-<PROJECT_NAME>
VERIFY_STACK_PREFIX=                   # prefix of verification stacks (default: <STACK_NAME_PREFIX>-verify)
PROTECT_PATHS_NOTE=                    # free text shown to agents about files they must not touch (see templates/prompts)

if [ -f "$FACTORY_CONF" ]; then
  # shellcheck disable=SC1090
  . "$FACTORY_CONF"
else
  [ "${FACTORY_ALLOW_NO_CONF:-}" = 1 ] || { echo "factory: no configuration at $FACTORY_CONF (run: factory init <repo>)" >&2; exit 2; }
fi

# shellcheck disable=SC1091
[ ! -f "$FACTORY_DIR/machine.conf" ] || . "$FACTORY_DIR/machine.conf"
[ -z "${FACTORY_VERIFY_MODE:-}" ] || VERIFY_MODE=$FACTORY_VERIFY_MODE     # one delivery decided to verify here
[ -n "$REPO" ] || { [ "${FACTORY_ALLOW_NO_CONF:-}" = 1 ] || { echo "factory: REPO is not set in $FACTORY_CONF" >&2; exit 2; }; }
[ -z "$WORKTREES" ] && [ -n "$REPO" ] && WORKTREES="$(dirname "$REPO")/$(basename "$REPO")-wt"
[ -n "$STATE_DIR" ] || STATE_DIR="$FACTORY_DIR/state"
export HEAVY_LOCK      # `heavy` is its own program: without this it would lock another file than the one the supervisor watches
[ -n "$QUEUES" ] || QUEUES="$FACTORY_DIR/queues"
[ -n "$STACK_NAME_PREFIX" ] || STACK_NAME_PREFIX="fac-$PROJECT_NAME"
[ -n "$VERIFY_STACK_PREFIX" ] || VERIFY_STACK_PREFIX="${STACK_NAME_PREFIX}-verify"
LOG="$STATE_DIR/progress.log"
SUPLOG="$STATE_DIR/supervisor.log"
RUNLOG="$STATE_DIR/agent-runs.log"     # one line per agent run, successful or not: the source for cost and rate
RUNS="$STATE_DIR/runs"
PIDS="$STATE_DIR/pids"
mkdir -p "$STATE_DIR" "$RUNS" "$PIDS" 2>/dev/null || true

# ---------------------------------------------------------------- time, logs
ts()  { date '+%Y-%m-%d %H:%M'; }
now() { date +%s; }
# progress.log is the single human-readable event stream:  <ID> <EVENT> <text> <YYYY-MM-DD HH:MM>
log_event() { printf '%s %s %s\n' "$1" "$2" "${3:-} $(ts)" >> "$LOG"; }
say() { printf '%s %s\n' "$(ts)" "$*" >> "$SUPLOG"; }
notify() {  # notify "<message>": best effort, never fatal, rate-limited per message text
  local msg=$1 key
  [ -n "$NOTIFY_CMD" ] || return 0
  key=$(printf '%s' "$msg" | cksum | cut -d' ' -f1)
  if [ -f "$STATE_DIR/.notified.$key" ] && [ -n "$(find "$STATE_DIR/.notified.$key" -mmin -60 2>/dev/null)" ]; then return 0; fi
  : > "$STATE_DIR/.notified.$key"
  sh -c "$NOTIFY_CMD \"\$1\"" notify "$msg" >/dev/null 2>&1 || true   # sh expands $FACTORY_BIN etc. in the configured command
}

# ---------------------------------------------------------------- portable system helpers
OS=$(uname -s)
if ! command -v timeout >/dev/null 2>&1; then   # not part of macOS
  if command -v gtimeout >/dev/null 2>&1; then timeout() { gtimeout "$@"; }
  else timeout() { local s=$1; shift; python3 -I "$FACTORY_BIN/run-limited.py" --minutes "$(awk -v s="$s" 'BEGIN{print s/60}')" -- "$@"; }; fi
fi
file_mtime() { if [ "$OS" = Darwin ]; then stat -f %m "$1" 2>/dev/null; else stat -c %Y "$1" 2>/dev/null; fi; }
file_age_min() { local m; m=$(file_mtime "$1") || return 1; echo $(( ($(now) - m) / 60 )); }
hour_ago() { if [ "$OS" = Darwin ]; then date -v-1H '+%Y-%m-%d %H'; else date -d '1 hour ago' '+%Y-%m-%d %H'; fi; }
free_gb() { df -Pk "${1:-$DISK_PATH}" 2>/dev/null | awk 'NR==2{print int($4/1048576)}'; }
mem_free_gb() {
  if [ "$OS" = Darwin ]; then
    vm_stat 2>/dev/null | awk '/page size of/{ps=$8} /Pages free/{f=$3} /Pages inactive/{i=$3} /Pages speculative/{s=$3} END{printf "%d", (f+i+s)*ps/1073741824}'
  else
    awk '/MemAvailable/{printf "%d", $2/1048576}' /proc/meminfo 2>/dev/null
  fi
}
cpu_count() { getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4; }
mem_total_gb() {
  if [ "$OS" = Darwin ]; then echo $(( $(sysctl -n hw.memsize) / 1073741824 )); else awk '/MemTotal/{printf "%d", $2/1048576}' /proc/meminfo; fi
}
etime_min() {  # etime_min <pid>: elapsed minutes of a process (ps etime is [[dd-]hh:]mm:ss on both systems)
  local e; e=$(ps -o etime= -p "$1" 2>/dev/null | tr -d ' ') || return 1
  [ -n "$e" ] || return 1
  printf '%s' "$e" | awk -F'[-:]' '{ n=NF; if (n==2) m=$1; else if (n==3) m=$1*60+$2; else m=$1*1440+$2*60+$3; print int(m) }'
}
sedi() { if [ "$OS" = Darwin ]; then sed -i '' "$@"; else sed -i "$@"; fi; }

# ---------------------------------------------------------------- pid registry (never match processes by name)
# Every agent run, lane driver and delivery registers a pid file; the supervisor and quiet.sh only trust these files.
pid_file() { echo "$PIDS/$1.$2"; }         # pid_file <kind> <name>   kinds: build fix lane deliver verify
pid_register() { pid_register_as "$1" "$2" "$$"; }
pid_register_as() { printf '%s\n%s\n' "$3" "$(pid_start "$3")" > "$(pid_file "$1" "$2")"; }   # line 2 = start time: a reused pid is somebody else
pid_unregister() { rm -f "$(pid_file "$1" "$2")"; }
pid_of() { sed -n 1p "$(pid_file "$1" "$2")" 2>/dev/null; }
pid_file_alive() { [ -f "$1" ] && pid_alive "$(sed -n 1p "$1" 2>/dev/null)" "$(sed -n 2p "$1" 2>/dev/null)"; }
pid_running() { pid_file_alive "$(pid_file "$1" "$2")"; }
list_runs() {  # list_runs <kind>: "<name> <pid>" of every live registered process of that kind (stale files removed)
  local f n
  for f in "$PIDS"/"$1".*; do
    [ -e "$f" ] || continue
    n=${f##*/}; n=${n#"$1".}
    if pid_file_alive "$f"; then echo "$n $(sed -n 1p "$f")"; else rm -f "$f"; fi
  done
}
daemon_single() {  # daemon_single <name>: register this daemon, or exit when one already runs (two copies double every action)
  if ! lock_try "$STATE_DIR/$1.lock"; then
    lock_stale "$STATE_DIR/$1.lock" && lock_reap "$STATE_DIR/$1.lock"
    lock_try "$STATE_DIR/$1.lock" || { echo "$1 already running (pid $(lock_owner "$STATE_DIR/$1.lock"))"; exit 0; }
  fi
  if pid_running lane "$1" && [ "$(pid_of lane "$1")" != "$$" ]; then lock_release "$STATE_DIR/$1.lock"; echo "$1 already running (pid $(pid_of lane "$1"))"; exit 0; fi
  pid_register lane "$1"; factory_version > "$STATE_DIR/$1.version"
}
daemon_end() { pid_unregister lane "$1"; lock_release "$STATE_DIR/$1.lock"; }
factory_version() { (cd "$FACTORY_BIN" && cat ./*.sh ./*.py ./heavy ./factory lib/*.sh adapters/*.sh 2>/dev/null | cksum | tr ' ' '-'); }

# ---------------------------------------------------------------- git and worktrees
git_main() { git -C "$REPO" "$@"; }
story_branch() { echo "${STORY_BRANCH_PREFIX}$1"; }
story_wt() { echo "$WORKTREES/$1"; }
sha_of() { git -C "$1" rev-parse HEAD; }
story_ahead() { git -C "$REPO" rev-list --count "$INTEGRATION_BRANCH..$(story_branch "$1")" 2>/dev/null || true; }   # commits of the story not yet integrated
ensure_worktree() {  # ensure_worktree <story>: the FACTORY makes the worktree, and the agent starts inside it
  # Every agent CLI scopes its permissions, rules files and sandbox to its start folder, and a sandboxed agent cannot create a
  # worktree at all. Work of an interrupted run is kept; a worktree without any work is brought up to the integration branch.
  local wt br; wt=$(story_wt "$1"); br=$(story_branch "$1")
  mkdir -p "$WORKTREES"; git -C "$REPO" worktree prune
  if [ ! -e "$wt/.git" ]; then
    [ -z "$(ls -A "$wt" 2>/dev/null)" ] || { echo "$wt exists and is not a worktree" >&2; return 1; }
    if git -C "$REPO" rev-parse -q --verify "refs/heads/$br" >/dev/null; then git -C "$REPO" worktree add -q "$wt" "$br"
    else git -C "$REPO" worktree add -q "$wt" -b "$br" "$INTEGRATION_BRANCH"; fi || return 1
  fi
  if [ "$(story_ahead "$1")" = 0 ] && [ -z "$(git -C "$wt" status --porcelain)" ]; then git -C "$wt" merge -q --ff-only "$INTEGRATION_BRANCH" >/dev/null 2>&1; fi
  return 0
}
drop_empty_worktree() {  # nothing was built (a missing dependency): leave no trace
  local wt; wt=$(story_wt "$1")
  [ -d "$wt" ] && [ "$(story_ahead "$1")" = 0 ] && [ -z "$(git -C "$wt" status --porcelain 2>/dev/null)" ] || return 0
  git -C "$REPO" worktree remove "$wt" >/dev/null 2>&1 && git -C "$REPO" branch -d "$(story_branch "$1")" >/dev/null 2>&1; return 0
}
story_unfinished() {  # why a run that claims DONE is not done, or nothing. A claim is not evidence.
  local wt gd n; wt=$(story_wt "$1")
  [ -d "$wt" ] || { echo "there is no worktree"; return; }
  gd=$(git -C "$wt" rev-parse --path-format=absolute --git-dir)
  if [ -d "$gd/rebase-merge" ] || [ -d "$gd/rebase-apply" ]; then echo "a rebase is still in progress"; return; fi
  [ "$(git -C "$wt" branch --show-current)" = "$(story_branch "$1")" ] || { echo "the worktree is not on branch $(story_branch "$1")"; return; }
  n=$(git -C "$wt" status --porcelain | wc -l | tr -d ' ')
  [ "$n" = 0 ] || { echo "$n changed or untracked file(s) are not committed: $(git -C "$wt" status --porcelain | head -3 | tr '\n' ';')"; return; }
  [ "$(story_ahead "$1")" != 0 ] || echo "the branch has no commit beyond $INTEGRATION_BRANCH"
}

# ---------------------------------------------------------------- locks: see lib/proc.sh
DELIVER_LOCK="$STATE_DIR/deliver.lock"   # serialises every write to the main checkout (deliveries AND manual fixes)

# ---------------------------------------------------------------- agent run result protocol
# An agent run ends with one line:  RESULT: DONE <short sha>   |   RESULT: BLOCKED <reason>
# parse-result.py turns the run's output into:  <STATUS> | turns=N tokens=N out=N cost=$X
parse_result() { python3 -I "$FACTORY_BIN/parse-result.py" "$1"; }

# ---------------------------------------------------------------- stacks (docker engine only)
docker_ok() { timeout 20 docker info >/dev/null 2>&1; }
# stop_containers <name-prefix>: one by one; a bulk stop can fail on some engines
stop_containers() {
  local c
  [ "$STACK_ENGINE" = docker ] || return 0
  for c in $(docker ps -q --filter "name=$1" 2>/dev/null); do docker stop -t 2 "$c" >/dev/null 2>&1 || true; done
}

# ---------------------------------------------------------------- stack contract
# Every CMD_* command that touches a stack runs with these variables, so a project's commands can name and port
# their stack without guessing, and two stacks never collide:
#   FACTORY_STORY      story id (or "verify-<n>" for a verification slot)
#   FACTORY_WORKTREE   the checkout the command runs in
#   FACTORY_COMMIT     the commit under test (verification only)
#   FACTORY_STACK_NAME unique, lowercase, safe as a docker compose project name: <prefix>-<story>
#   FACTORY_PORT_BASE  first of 20 consecutive ports reserved for this stack (20000 + 20 * hash(name) % 1000)
export_stack_env() {  # export_stack_env <story> <worktree> [commit] [stack-prefix]
  local story=$1 wt=$2 commit=${3:-} prefix=${4:-$STACK_NAME_PREFIX} h
  FACTORY_STORY=$story; FACTORY_WORKTREE=$wt; FACTORY_COMMIT=$commit
  FACTORY_STACK_NAME=$(printf '%s-%s' "$prefix" "$story" | tr 'A-Z' 'a-z' | tr -c 'a-z0-9\n-' '-' | cut -c1-48)
  h=$(printf '%s' "$FACTORY_STACK_NAME" | cksum | cut -d' ' -f1)
  FACTORY_PORT_BASE=$((20000 + (h % 1000) * 20))
  export FACTORY_STORY FACTORY_WORKTREE FACTORY_COMMIT FACTORY_STACK_NAME FACTORY_PORT_BASE
}
# run_cmd <command-string> [cwd]: run a configured command through sh with the stack contract in its environment.
run_cmd() {
  local c=$1 d=${2:-$PWD}
  [ -n "$c" ] || return 0
  (cd "$d" && sh -c "$c")
}

# ---------------------------------------------------------------- story state, read from progress.log
last_event() {  # last_event <story>: the last event word logged for the story, or empty
  grep -E "^$1 [A-Z][A-Z-]+" "$LOG" 2>/dev/null | tail -1 | awk '{print $2}'
}
story_done()     { grep -qE "^$1 (DONE|DELIVERED|RELEASED)( |$)" "$LOG" 2>/dev/null; }   # DELIVERED = on the integration branch
story_released() { grep -qE "^$1 RELEASED( |$)" "$LOG" 2>/dev/null; }
story_parked()   { [ -f "$STATE_DIR/.parked.$1" ]; }
waiting_stories() {  # built stories whose delivery failed and that are not delivered or parked, one per line
  grep -E "^[^ ]+ (DELIVERY-FAILED|CRITICAL-E2E-FAILED|GATE-FAILED|UNVERIFIED) " "$LOG" 2>/dev/null | awk '{print $1}' | sort -u | while read -r s; do
    story_done "$s" || story_parked "$s" || { [ -d "$(story_wt "$s")" ] && echo "$s"; }
  done
}
park_story() {  # park_story <story> <reason>
  : > "$STATE_DIR/.parked.$1"; log_event "$1" PARKED "$2 (worktree kept; needs a look)"; notify "$1 is parked: $2. Its worktree is kept."
}
story_exists() {
  if [ -n "$CMD_STORY_EXISTS" ]; then FACTORY_STORY=$1 run_cmd "$CMD_STORY_EXISTS" "$REPO"; return $?; fi
  [ -n "$PLAN_DIR" ] || return 0
  case "$1" in   # SWEEP-<EPIC>-<n>: a batch of the not-yet-built stories of an epic
    SWEEP-*-*) local e=${1#SWEEP-}; e=${e%-*}; grep -rqE "^#{1,4} +$e-" "$PLAN_DIR" 2>/dev/null; return $? ;;
  esac
  grep -rqE "^#{1,4} +$1([^A-Za-z0-9-]|$)" "$PLAN_DIR" 2>/dev/null
}

# The plan's "- Depends on:" line of a story, read before a run is paid for: prints the named stories that are in the plan
# and not delivered yet. A dependency the plan does not contain, or no plan folder, is left to the agent's judgement.
unmet_deps() {  # unmet_deps <story>
  local d
  [ -n "$PLAN_DIR" ] && [ -d "$PLAN_DIR" ] || return 0
  find "$PLAN_DIR" -name '*.md' -exec awk -v id="$1" '
    /^#+[ \t]/ { on = ($2 == id || index($2, id ":") == 1) }
    on && tolower($0) ~ /^[ \t]*- depends on:/ { sub(/^[^:]*:/, ""); gsub(/\([^)]*\)/, ""); n = split($0, a, ",")
      for (i = 1; i <= n; i++) { split(a[i], w, " "); if (w[1] != "") print w[1] } }' {} + 2>/dev/null |
  sed 's/[^A-Za-z0-9-]*$//' | grep -E '^[A-Z][A-Z0-9]*(-[A-Z0-9]+)+$' | sort -u | while read -r d; do
    story_done "$d" && continue
    grep -rqE "^#{1,4} +$d([^A-Za-z0-9-]|$)" "$PLAN_DIR" 2>/dev/null && printf '%s ' "$d"
  done
}

# ---------------------------------------------------------------- holds
# A hold stops one kind of work on purpose: starts (new agent runs), deliveries, releases. Each one says why, and carries an
# end time or the name of who lifts it: a hold without them outlives its reason and stalls the factory in silence.
# File state/holds/<name>: line 1 = epoch when it ends (0 = when somebody lifts it), line 2 = who lifts it, line 3 = why.
hold_active() {
  local f="$STATE_DIR/holds/$1" end
  [ -f "$f" ] || return 1
  end=$(sed -n 1p "$f"); case "$end" in ''|*[!0-9]*) end=0 ;; esac
  if [ "$end" -gt 0 ] && [ "$(now)" -ge "$end" ]; then rm -f "$f"; log_event lane HOLD-ENDED "$1: its time is over"; return 1; fi
  return 0
}
hold_text() { local f="$STATE_DIR/holds/$1" e; e=$(sed -n 1p "$f" 2>/dev/null); echo "$1 held for $(file_age_min "$f") min: $(sed -n 3p "$f") ($( [ "${e:-0}" -gt 0 ] && echo "ends in $(( (e - $(now)) / 60 )) min" || echo "until $(sed -n 2p "$f") lifts it"))"; }

# ---------------------------------------------------------------- agent availability
# One file for all lanes: state/.agent-pause. A usage limit, an expired login or a broken setup hits every run alike, so the
# lanes stop together, one of them probes, and all go on when the probe answers. No story loses an attempt.
AGENT_PAUSE="$STATE_DIR/.agent-pause"
agent_pause() { [ -f "$AGENT_PAUSE" ] || { printf '%s\n' "$1" > "$AGENT_PAUSE"; log_event lane AGENT-PAUSE "$1"; notify "The agent is not available, lanes wait: $1"; }; }

# ---------------------------------------------------------------- spend
spend_today() {  # reported agent cost in USD of all of today's runs, failed ones and fix runs included
  grep -F " $(date '+%Y-%m-%d') " "$RUNLOG" 2>/dev/null | sed -n 's/.*cost=\$\([0-9.]*\).*/\1/p' | awk '{s+=$1} END{printf "%.2f", s}'
}
runs_today() { grep -F " $(date '+%Y-%m-%d') " "$RUNLOG" 2>/dev/null | grep -cv ' probe ' | tr -d ' '; }
budget_ok() {
  if [ "${DAILY_RUN_CAP:-0}" != 0 ] && [ "$(runs_today)" -ge "$DAILY_RUN_CAP" ]; then return 1; fi
  [ "${DAILY_BUDGET_USD:-0}" = 0 ] && return 0
  awk -v s="$(spend_today)" -v b="$DAILY_BUDGET_USD" 'BEGIN{exit !(s < b)}'
}
start_blocked() {  # why no new agent run may start now, or nothing
  local n f m
  hold_active starts && { hold_text starts; return; }
  f=$(free_gb); [ -n "$f" ] && [ "$f" -lt "$DISK_CRITICAL_GB" ] && { echo "disk: ${f} GB free"; return; }
  m=$(mem_free_gb); [ -n "$m" ] && [ "$m" -lt "$START_MIN_MEM_GB" ] && { echo "memory: ${m} GB free"; return; }
  if [ "$MAX_AGENT_RUNS" -gt 0 ]; then n=$( (list_runs build; list_runs fix) | wc -l | tr -d ' '); [ "$n" -ge "$MAX_AGENT_RUNS" ] && echo "$n agent runs are active (MAX_AGENT_RUNS)"; fi
}

# ---------------------------------------------------------------- more machines (optional)
# A machine is one ref on the remote, refs/factory/machines/<name>: a tag object whose text says what it is and when it last spoke.
role_daemons() { case "$MACHINE_ROLE" in verifier) echo janitor verifier ;; *) echo supervisor janitor ;; esac; }
daemon_script() { case "$1" in verifier) echo verifier-daemon.sh ;; *) echo "$1.sh" ;; esac; }
machines_fetch() { timeout 60 git -C "$REPO" fetch -q --prune "$REMOTE" '+refs/factory/machines/*:refs/factory/machines/*' 2>/dev/null; }
machine_names() { git -C "$REPO" for-each-ref --format='%(refname)' refs/factory/machines | sed 's#.*/##'; }
machine_field() { git -C "$REPO" cat-file -p "refs/factory/machines/$1" 2>/dev/null | sed -n "s/^$2=//p" | head -1; }
machine_age_min() { local b; b=$(machine_field "$1" beat); case "$b" in ''|*[!0-9]*) echo 999999 ;; *) echo $(( ($(now) - b) / 60 )) ;; esac; }
machine_beat() {  # say "I am here" on the remote; nothing personal goes into it: no host name, no address, no user
  local o
  [ -n "$MACHINE_NAME" ] || return 0
  o=$(printf 'object %s\ntype commit\ntag machine-%s\ntagger factory <factory@localhost> %s +0000\n\nrole=%s\nid=%s\nversion=%s\nos=%s\ncpus=%s\nmem=%s\nbeat=%s\n' \
    "$(git -C "$REPO" rev-parse HEAD)" "$MACHINE_NAME" "$(now)" "$MACHINE_ROLE" "$MACHINE_ID" "$(factory_version)" "$OS" "$(cpu_count)" "$(mem_total_gb)" "$(now)" | git -C "$REPO" mktag) || return 1
  timeout 60 git -C "$REPO" push -q "$REMOTE" "+$o:refs/factory/machines/$MACHINE_NAME" 2>/dev/null
}
verifier_answers() {  # is there a verifier that spoke recently?
  local m; machines_fetch
  for m in $(machine_names); do [ "$(machine_field "$m" role)" = verifier ] && [ "$(machine_age_min "$m")" -lt "$MACHINE_STALE_MIN" ] && return 0; done
  return 1
}
hooks_restore() {  # hook managers set core.hooksPath again on every install of dependencies, which would switch the factory's guards off
  local want; want=$(git -C "$REPO" config --get factory.hooksPath 2>/dev/null); [ -n "$want" ] || return 0
  [ "$(git -C "$REPO" config --get core.hooksPath 2>/dev/null)" = "$want" ] && return 0
  git -C "$REPO" config core.hooksPath "$want" && log_event lane HOOKS-RESTORED "something had switched the factory's git hooks off (a hook manager?)"
}
