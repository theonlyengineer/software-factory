#!/usr/bin/env bash
# selftest.sh [part...] [keep]   Proves the factory on throw-away toy projects with STUB agents: no model, no network, no docker.
# The parts are independent and run side by side; together they take about a minute. Exit 0 = everything passed.
#   unit       result parsing, process identity, locks, time limits, the heavy lock
#   adapters   each agent CLI's command line, input, output and error handling, against fake CLIs
#   line       two lanes: rebase conflict, failing critical test, dependency, release, deploy guard, protected production branch
#   faults     what once broke the delivery line: dirty checkouts, late commits, failed stacks, false claims, protected paths
#   outage     usage limit, broken setup, failed release, holds: the lanes wait and recover, no story loses an attempt
#   supervise  parking, pausing, dead lanes, watchdogs, daemons
#   machines   optional extra machines: one is enough, joining, a verifier, a verifier that disappears
#   builders   two machines that both build and deliver, and the races between them
#   existing   a repository with a history: its own hooks, a careful init, the baseline, features that are already built
#   package    the skill's own files: init, update, front matter, syntax, nothing machine-specific
# `keep` leaves the temporary folders in place. Runs on macOS and Linux with git, bash 3.2+ and python3.
set -u
SRC=$(cd "$(dirname "$0")" && pwd); ME="$SRC/$(basename "$0")"; SKILL=$(cd "$SRC/.." && pwd)
ALL="unit adapters line faults outage supervise machines builders existing package"
unset FACTORY_AGENT_RUN FACTORY_DIR FACTORY_BIN FACTORY_CONF FACTORY_HEAVY_HELD HEAVY_LOCK STATE_DIR 2>/dev/null

if [ "${1:-}" != --part ]; then
  parts=""; KEEP=""; for a in "$@"; do case "$a" in keep) KEEP=keep ;; *) case " $ALL " in *" $a "*) parts="$parts $a" ;; *) echo "selftest: no part named $a ($ALL)" >&2; exit 2 ;; esac ;; esac; done
  parts=${parts:-$ALL}; R=$(mktemp -d "${TMPDIR:-/tmp}/factory-selftest.XXXXXX"); start=$(date +%s)
  for p in $parts; do ( KEEP=$KEEP python3 -I "$SRC/run-limited.py" --minutes "${SELFTEST_LIMIT_MIN:-4}" -- bash "$ME" --part "$p" > "$R/$p.out" 2>&1 < /dev/null; echo $? > "$R/$p.code" ) & done
  wait
  pass=0; fail=0
  for p in $parts; do
    echo "== $p"; grep -E '^  (ok|FAIL)|^kept' "$R/$p.out"
    n=$(grep -c '^  ok' "$R/$p.out"); pass=$((pass + n)); n=$(grep -c '^  FAIL' "$R/$p.out"); fail=$((fail + n))
    grep -q '^part finished$' "$R/$p.out" || { echo "  FAIL part $p stopped early (exit $(cat "$R/$p.code")):"; tail -5 "$R/$p.out" | sed 's/^/       /'; fail=$((fail + 1)); }
  done
  echo; echo "selftest: $pass passed, $fail failed, $(( $(date +%s) - start ))s"
  if [ $fail = 0 ]; then rm -rf "$R"; else echo "full output: $R"; fi
  [ $fail = 0 ]; exit
fi

PART=$2
T=$(cd "$(mktemp -d "${TMPDIR:-/tmp}/factory-$PART.XXXXXX")" && pwd -P)
trap 'if [ -n "${KEEP:-}" ]; then echo "kept: $T"; else rm -rf "$T"; fi' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=selftest GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=selftest GIT_COMMITTER_EMAIL=t@example.invalid
export LOCK_POLL=1 VERIFY_POLL=1 VERIFIER_POLL=1 VERIFIER_RETRY_SLEEP=0 RETRY_SLEEP=0 FIX_SLEEP=0 DEFER_POLL=1 START_POLL=1
ok()  { echo "  ok   $*"; }
bad() { echo "  FAIL $*"; }
check()  { local what=$1; shift; if "$@" >/dev/null 2>&1; then ok "$what"; else bad "$what"; fi; }
refuse() { local what=$1; shift; if "$@" >/dev/null 2>&1; then bad "$what"; else ok "$what"; fi; }
is()     { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (expected '$3', got '$2')"; fi; }
has()    { check "$1" grep -qE "$2" "$3"; }
hasnt()  { refuse "$1" grep -qE "$2" "$3"; }
wait_for() { local n=0 max=$1; shift; while ! "$@" >/dev/null 2>&1; do n=$((n + 1)); [ $n -ge $((max * 5)) ] && return 1; sleep 0.2; done; }
conf()   { printf '%s\n' "$@" >> "$F/factory.conf"; }
story()  { printf '### %s · toy\n- Depends on: %s\n- Acceptance:\n  - AC1 file exists\n' "$1" "${2:-none}" >> "$P/plan/epics/EP-$(echo "$1" | cut -d- -f2).md"; }
drive()  { (cd "$F/bin" && ./drive.sh "$@") > "$T/drive.out" 2>&1; }
count()  { grep -cE "$1" "$2" 2>/dev/null; }

project() {  # project <story>...: a repository with a remote, a plan with these stories, and an installed factory
  P="$T/proj"; F="$P/.factory"; LOG="$F/state/progress.log"
  git init -q --bare "$T/origin.git"; git -C "$T/origin.git" symbolic-ref HEAD refs/heads/main; git init -q -b main "$P"; cd "$P" || exit 1
  mkdir -p "$T/locks" plan/epics features; echo "line one" > shared.txt; echo kept > features/.keep; echo original > tracked.txt
  printf '#!/bin/sh\n[ -z "${GATE_LOG:-}" ] || echo gate >> "$GATE_LOG"\n! grep -rq GATEBAD features\n' > gate.sh
  cat > critical.sh <<'EOS'
#!/bin/sh
# toy critical test: fails when a feature contains BREAK, writes its verdict like a real runner, and leaves a tracked file dirty
echo dirty > tracked.txt
[ ! -x "$TOY/during-tests" ] || "$TOY/during-tests"
if grep -rq BREAK features; then printf '{"commit":"%s","ok":false,"passed":2,"failed":1,"retries":0,"reasons":["feature contains BREAK"]}' "$1" > verdict.json; exit 1; fi
printf '{"commit":"%s","ok":true,"passed":3,"failed":0,"retries":0}' "$1" > verdict.json
EOS
  echo verdict.json > .gitignore; for s in "$@"; do case "$s" in *:*) story "${s%%:*}" "${s#*:}" ;; *) story "$s" ;; esac; done
  printf '.factory/\n' > .git/info/exclude
  git add -A; git commit -q -m init; git branch staging; git remote add origin "$T/origin.git"; git push -q origin main staging; git switch -q staging
  bash "$SRC/factory" init "$P" --name toy --agent generic >/dev/null
  conf "PLAN_DIR=$P/plan" "HEAVY_LOCK=$T/locks/heavy.lock" "CMD_GATE_FULL='sh gate.sh'" "CMD_GATE_FAST='sh gate.sh'" "CMD_STACK_RESET=true" "CMD_E2E_CRITICAL='sh critical.sh \"\$1\"'" "E2E_VERDICT_FILE=verdict.json" \
    "AGENT_CMD='sh $T/agent.sh'" INFRA_RETRY_SLEEP=0 UNVERIFIED_RETRY_SLEEP=0 AGENT_PROBE_MIN=0.01 DISK_CRITICAL_GB=0 DISK_LOW_GB=0 START_MIN_MEM_GB=0 NOTIFY_CMD=
  export TOY=$T
  cat > "$T/agent.sh" <<'EOS'
#!/bin/sh
# the stub agent: starts inside the story's worktree, like a real one
prompt=$(cat); story=$FACTORY_STORY; echo "$story $PWD" >> "$TOY/agent-calls"
case "$prompt" in *"harmless self-test"*) echo "smoke ok" > factory-smoke.txt; git add -A; git commit -q -m "smoke: gate=pass"; echo "RESULT: DONE $(git rev-parse --short HEAD)"; exit 0 ;; esac
case "$prompt" in *"availability check"*) [ -f "$TOY/limit" ] && { echo "You have hit your usage limit. Resets at 5pm."; exit 1; }; echo "RESULT: DONE probe"; exit 0 ;; esac
[ -f "$TOY/limit" ] && { echo "You have hit your usage limit. Resets at 5pm."; exit 1; }
if [ -x "$TOY/act" ]; then . "$TOY/act"; fi
case "$prompt" in
  *"is finished on branch"*) kind=fix ;; *) kind=build ;;
esac
if [ $kind = build ]; then
  dep=$(sed -n "/^### $story /,/^### /s/^- Depends on: //p" plan/epics/*.md | head -1)
  if [ "$dep" != none ] && [ ! -f "features/$dep.txt" ]; then echo "RESULT: BLOCKED deps $dep"; exit 0; fi
  echo "feature $story" > "features/$story.txt"
  case "$story" in ST-A-*) sleep 1; echo "line from $story" >> shared.txt ;; ST-C-*) echo BREAK >> "features/$story.txt" ;; ST-G-*) echo GATEBAD >> "features/$story.txt" ;; ST-W-*) mkdir -p .github/workflows; echo x > .github/workflows/ci.yml ;; esac
  git add -A && git commit -q -m "$story: built"
else
  if [ -d "$(git rev-parse --git-dir)/rebase-merge" ]; then grep -v '^[<=>]' shared.txt > s && mv s shared.txt; git add -A; GIT_EDITOR=true git rebase --continue >/dev/null 2>&1; fi
  if grep -qE 'BREAK|GATEBAD' "features/$story.txt" 2>/dev/null; then echo "feature $story" > "features/$story.txt"; git add -A; git commit -q -m "$story: fixed"; fi
fi
echo "RESULT: DONE $(git rev-parse --short HEAD)"
EOS
  check "install-hooks" bash "$F/bin/install-hooks.sh" "$P"
}

case "$PART" in
unit)
  parse() { printf '%b' "$1" > "$T/o"; printf '%s' "${2:-}" > "$T/e"; python3 -I "$SRC/parse-result.py" "$T/o" --err "$T/e" --code "${3:-0}"; }
  starts() { local got; got=$(parse "$3" "${4:-}" "${5:-0}"); case "$got" in "$2"*) ok "$1" ;; *) bad "$1 (got: $got)" ;; esac; }
  is "a DONE result with its cost" "$(parse '{"result":"all done\\nRESULT: DONE abc1234","num_turns":3,"total_cost_usd":1.5,"modelUsage":{"m":{"inputTokens":10,"outputTokens":5}}}')" 'DONE abc1234 | turns=3 tokens=15 out=5 cost=$1.50 denied=0'
  starts "a RESULT line inside markdown counts" "DONE abc" '{"result":"done\\n**RESULT: DONE abc**"}'
  starts "a network failure is INFRA" "INFRA" '{"is_error":true,"api_error":"connection_failed","result":"API Error: ENOTFOUND"}' "" 1
  starts "a usage limit is LIMIT" "LIMIT" '{"is_error":true,"result":"You have hit your weekly limit"}' "" 1
  starts "a limit message with exit 0 is LIMIT" "LIMIT" '{"result":"You have hit your usage limit. Resets at 5pm."}'
  starts "an expired login is AUTH" "AUTH" '' "Error: not logged in" 1
  starts "an unknown flag is CONFIG, not an outage" "CONFIG" '' "error: unexpected argument '--x' found" 2
  starts "a missing CLI is CONFIG" "CONFIG" '' "run-limited: cannot start x" 127
  starts "a prompt that is too long is the story's problem" "BLOCKED run-limit" '{"is_error":true,"result":"Prompt is too long"}' "" 1
  starts "a story about rate limits is not an outage" "BLOCKED no-result-line" '{"result":"I built the quota page with rate limit handling and will check the tests later."}'
  starts "the time limit is the story's problem" "BLOCKED run-limit" 'half a line' "" 124
  starts "a killed run is INFRA" "INFRA killed" '' "" 143
  starts "an error the run recovered from is not one" "DONE 1" '{"type":"error","message":"stream error, retrying"}\n{"type":"item.completed","item":{"type":"agent_message","text":"RESULT: DONE 1"}}\n{"type":"turn.completed","usage":{}}'

  . "$SRC/lib/proc.sh"
  sleep 100 & p=$!; s=$(pid_start $p)
  check "a live process is alive" pid_alive $p "$s"; refuse "a reused pid is somebody else" pid_alive $p "another-start"
  check "a process we may not signal is alive, not dead" pid_alive 1
  pause_tree $p; end_tree $p 5; wait $p 2>/dev/null; refuse "a paused process can be ended" pid_alive $p
  refuse "a dead process is dead" pid_alive $p
  # a stale lock with many waiters: never two owners at once
  mkdir "$T/lock"; echo 999999 > "$T/lock/pid"
  cat > "$T/w.sh" <<EOS
. "$SRC/lib/proc.sh"; LOCK_POLL=0.05; lock_take() { while :; do lock_try "\$1" && return 0; lock_stale "\$1" && lock_reap "\$1"; sleep 0.02; done; }
lock_take "$T/lock"; mkdir "$T/inside" 2>/dev/null || echo overlap >> "$T/overlap"; sleep 0.02; rmdir "$T/inside"; echo x >> "$T/turns"; lock_release "$T/lock"
EOS
  pids=""; for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do bash "$T/w.sh" & pids="$pids $!"; done; wait $pids
  is "a stale lock: every waiter got one turn" "$(count x "$T/turns")" 12; refuse "a stale lock: never two owners" test -e "$T/overlap"
  mkdir "$T/other"; echo $PPID > "$T/other/pid"; lock_release "$T/other"; check "a lock is released only by its owner" test -d "$T/other"

  L="python3 -I $SRC/run-limited.py"
  $L --minutes 0.03 -- sleep 60 2>/dev/null; is "the running-time limit ends a run" $? 124
  $L -- sh -c 'sleep 60 & echo $! > '"$T/left"'; exit 3'; is "the exit code is passed on" $? 3
  refuse "a server the run left behind is ended" kill -0 "$(cat "$T/left")"
  $L --minutes 0.05 -- sh -c "sleep 1.5; echo finished > $T/paused" & p=$!; sleep 0.5; pause_tree $p; sleep 5; resume_tree $p; wait $p
  check "paused time does not count against the limit" test -f "$T/paused"

  export HEAVY_LOCK="$T/hl"
  "$SRC/heavy" sh -c "echo A-start >> $T/order; sleep 3; echo A-end >> $T/order" 2>/dev/null & a=$!
  sleep 0.7; "$SRC/heavy" sh -c "echo B >> $T/order; cp $T/hl/since $T/since.b" 2>/dev/null & b=$!; t0=$(date +%s)
  sleep 0.7; FACTORY_HEAVY_PRIORITY=1 "$SRC/heavy" sh -c "echo P >> $T/order" 2>/dev/null & c=$!
  wait $a $b $c
  is "the heavy lock serialises and honours priority" "$(tr '\n' ' ' < "$T/order")" "A-start A-end P B "
  check "a job's time starts when it gets the lock, not when it queues" test "$(cat "$T/since.b")" -gt "$t0"
  HEAVY_LOCK=/nonexistent/l "$SRC/heavy" true 2>/dev/null; is "a lock that cannot be made fails at once" $? 75
  ;;

adapters)
  project ST-X-1; mkdir -p "$T/cli" "$F/agent-settings"
  for c in claude codex agy opencode; do cat > "$T/cli/$c" <<EOS
#!/bin/bash
[ "\${1:-}" = --version ] && { echo "$c 0"; exit 0; }
for a in "\$@"; do printf '%s\n' "\$a"; done > "$T/$c.argv"; pwd > "$T/$c.cwd"; cat > "$T/$c.stdin"; env | grep '^FACTORY_' > "$T/$c.env"
if [ -f "$T/fail" ]; then cat "$T/$c.failure"; exit 1; fi
cat "$T/$c.answer"
EOS
  done; chmod +x "$T/cli/"*
  printf '%s' '{"type":"result","subtype":"success","result":"RESULT: DONE c1","num_turns":2,"total_cost_usd":0.5,"modelUsage":{}}' > "$T/claude.answer"
  printf '%s' '{"type":"result","subtype":"success","is_error":true,"result":"You have hit your session limit"}' > "$T/claude.failure"
  printf '%s\n' '{"type":"thread.started","thread_id":"t"}' '{"type":"item.completed","item":{"type":"agent_message","text":"RESULT: DONE x1"}}' '{"type":"turn.completed","usage":{"input_tokens":7,"output_tokens":3}}' > "$T/codex.answer"
  printf '%s\n' '{"type":"turn.failed","error":{"message":"You have hit your usage limit."}}' > "$T/codex.failure"
  printf '%s' '{"status":"SUCCESS","response":"RESULT: DONE a1","num_turns":1,"usage":{"input_tokens":4,"output_tokens":2}}' > "$T/agy.answer"
  printf '%s' '{"status":"ERROR","response":"","error":"quota exceeded"}' > "$T/agy.failure"
  printf '%s\n' '{"type":"text","part":{"text":"RESULT: DONE o1"}}' '{"type":"step_finish","part":{"cost":0.25,"tokens":{"input":5,"output":1}}}' > "$T/opencode.answer"
  printf '%s\n' '{"type":"error","error":{"message":"rate limit"}}' > "$T/opencode.failure"
  echo '{}' > "$F/agent-settings/claude.json"
  git worktree add -q "$T/proj-wt/ST-X-1" -b story/ST-X-1; wt="$T/proj-wt/ST-X-1"; printf 'the prompt "with quotes"\n' > "$T/prompt"
  run() { PATH="$T/cli:$PATH" "$F/bin/run-agent.sh" build ST-X-1 "$T/prompt" "$wt" high; }
  arg() { grep -qxF -- "$2" "$T/$1.argv"; }
  for pair in claude:claude codex:codex antigravity:agy opencode:opencode; do
    a=${pair%%:*}; c=${pair#*:}; conf "AGENT_ADAPTER=$a" AGENT_MODEL=some/model "AGENT_EXTRA_FLAGS=\"--extra 'two words'\""
    case $a in antigravity|opencode)
      case "$(run)" in "CONFIG adapter:"*) ok "$a: refuses to start without permission settings" ;; *) bad "$a: started without permission settings" ;; esac
      if [ $a = antigravity ]; then echo '{}' > "$F/agent-settings/antigravity.json"; else echo '{"permissions":[]}' > "$wt/opencode.json"; fi ;; esac
    rm -f "$T/fail"; line=$(run)
    case "$line" in "DONE ${c%${c#?}}1 "*|"DONE x1 "*) ok "$a: result read ($line)" ;; *) bad "$a: result: $line" ;; esac
    is "$a: starts in the story's worktree" "$(cat "$T/$c.cwd")" "$wt"
    if [ $a = antigravity ]; then check "$a: prompt as one argument, stdin empty" sh -c "grep -qF 'with quotes' '$T/agy.argv' && [ ! -s '$T/agy.stdin' ]"; else check "$a: prompt on stdin" grep -qF 'the prompt "with quotes"' "$T/$c.stdin"; fi
    check "$a: extra flags keep their quoting" arg $c "two words"
    check "$a: marked as an agent run for the git hooks" grep -qx FACTORY_AGENT_RUN=1 "$T/$c.env"
    : > "$T/fail"; line=$(run); case "$line" in LIMIT*) ok "$a: a limit is recognised" ;; *) bad "$a: limit read as: $line" ;; esac
  done
  G="$P/.git"
  check "codex: may write this story's git data" sh -c "grep -qF '\"$G/refs/heads/story\"' '$T/codex.argv' && grep -qF '\"$G/worktrees/ST-X-1\"' '$T/codex.argv'"
  refuse "codex: may not write the whole .git, hooks or config" grep -qE "\"$G/?\"|$G/hooks|$G/config" "$T/codex.argv"
  conf "HEAVY_LOCK=$T/heavy.lock"; conf AGENT_ADAPTER=codex; case "$(run)" in CONFIG*) ok "codex: a lock beside the repository is refused, it would open the hooks" ;; *) bad "codex: started with the whole repository writable" ;; esac
  is "codex: reads the prompt from stdin (last argument)" "$(tail -1 "$T/codex.argv")" "-"
  check "opencode: the effort is the model's variant" arg opencode "some/model#high"
  conf 'AGENT_ADAPTER=none-such'; case "$(run)" in CONFIG*) ok "an unknown adapter is CONFIG" ;; *) bad "an unknown adapter was not reported" ;; esac
  mkdir -p "$F/adapters"; echo 'agent_command() { AGENT_ARGV=(echo "RESULT: DONE mine"); }' > "$F/adapters/mine.sh"; conf AGENT_ADAPTER=mine AGENT_EXTRA_FLAGS=
  case "$(run)" in "DONE mine"*) ok "a project can bring its own adapter" ;; *) bad "the project's adapter was not used" ;; esac
  check "runs without a reported cost are still counted" sh -c "'$F/bin/usage.sh' | grep -q 'reported no cost'"
  ;;

line)
  project ST-A-1 ST-A-2 ST-C-1 ST-B-1:ST-A-1; conf "GATE_LOG=$T/gates; export GATE_LOG"
  check "plan-check passes" python3 -I "$F/bin/plan-check.py" --plan "$P/plan" --inventory /nonexistent
  python3 -I "$F/bin/queue.py" --plan "$P/plan" --lanes 3 --out "$T/q3" >/dev/null
  check "fewer areas than lanes: every lane gets work" sh -c "for i in 1 2 3; do [ -s '$T/q3/lane-'\$i'.txt' ] || exit 1; done"
  ( cd "$F/bin" && ./drive.sh --lane one ST-A-1 ST-C-1 > "$T/one.out" 2>&1 ) & a=$!
  ( cd "$F/bin" && ./drive.sh --lane two ST-A-2 ST-B-1 > "$T/two.out" 2>&1 ) & b=$!
  wait $a $b
  for s in ST-A-1 ST-A-2 ST-C-1 ST-B-1; do has "$s released" "^$s RELEASED " "$LOG"; done
  has "the rebase conflict went through a fix run" "^ST-A-[12] REBASE-FIX rebase conflict" "$LOG"
  has "the failing critical test blocked its delivery first" "^ST-C-1 CRITICAL-E2E-FAILED " "$LOG"
  check "the delivery ran the full gate itself" test -s "$T/gates"
  git fetch -q origin
  check "production has all four features" sh -c "for s in ST-A-1 ST-A-2 ST-C-1 ST-B-1; do git cat-file -e origin/main:features/\$s.txt || exit 1; done"
  refuse "production has no BREAK" git grep -q BREAK origin/main -- features
  check "both sides of the conflict are there" sh -c "git show origin/main:shared.txt | grep -q ST-A-1 && git show origin/main:shared.txt | grep -q ST-A-2"
  check "every released commit has a recorded critical pass" sh -c "for c in \$(sed -n 's/^[A-Z0-9-]* RELEASED \\([0-9a-f]*\\) .*/\\1/p' '$LOG'); do git ls-remote --tags origin \"refs/tags/e2e-critical/\$(git rev-parse \$c)\" | grep -q . || exit 1; done"
  story ST-B-2 ST-NOT-THERE; story ST-B-3 ST-NOT-THERE; git add -A; git commit -q -m plan; : > "$T/agent-calls"
  ( cd "$F/bin" && ./drive.sh --lane three ST-B-2 > "$T/3.out" 2>&1 ) & a=$!; ( cd "$F/bin" && ./drive.sh --lane four ST-B-3 > "$T/4.out" 2>&1 ) & b=$!; wait $a $b
  is "two lanes that wait for missing stories do not wait for each other" "$(count '^lane STUCK' "$LOG")" 2; check "... nor pay for run after run" test "$(count . "$T/agent-calls")" -le 4
  story ST-D-1 none; story ST-D-2 ST-D-1; story ST-D-3 ST-D-2; git add -A; git commit -q -m plan
  printf 'case "$story" in ST-D-[12]) sleep 40 ;; esac\n' > "$T/act"; chmod +x "$T/act"
  ( cd "$F/bin" && DEFER_WAIT_MIN=1 DEFER_POLL=2 ./drive.sh --lane five ST-D-3 > "$T/5.out" 2>&1 ) & a=$!
  ( cd "$F/bin" && ./drive.sh --lane six ST-D-1 ST-D-2 > "$T/6.out" 2>&1 ) & b=$!; wait $a $b; rm -f "$T/act"
  has "a waiting lane outlasts its wait limit while the others keep delivering" "^ST-D-3 RELEASED " "$LOG"
  story ST-E-1 none; story ST-E-2 ST-E-1; git add -A; git commit -q -m plan; : > "$T/agent-calls"; drive ST-E-2 ST-E-1
  is "a dependency the plan names and nobody delivered costs no agent run" "$(count '^ST-E-2 ' "$T/agent-calls")" 1
  has "... and the story is built once the dependency is" "^ST-E-2 RELEASED " "$LOG"
  is "worktrees were removed" "$(ls "$T/proj-wt" | grep -v verify- | tr '\n' ' ')" ""
  is "no stray pid files or markers" "$(ls -A "$F/state/pids" "$F/state" | grep -E '^(build|fix|lane|deliver)\.|^\.(built|fixing|run)' | tr '\n' ' ')" ""
  is "the main checkout is clean, on the integration branch" "$(git status --porcelain --untracked-files=no; git branch --show-current)" staging
  G="$SKILL/templates/ci/check-e2e-marker.sh"; git clone -q "$T/origin.git" "$T/clone" 2>/dev/null; cd "$T/clone" || exit 1; z=0000000000000000000000000000000000000000
  check "deploy guard accepts a proven commit" bash "$G" "$(git rev-parse origin/main)"
  refuse "deploy guard refuses an unproven commit" bash "$G" $z
  check "deploy guard takes a reason for an exception" sh -c "bash '$G' $z 'owner says go' 2>&1 | grep -q 'owner says go'"
  cd "$P" || exit 1
  refuse "production cannot be moved by hand" git update-ref refs/heads/main "$(git commit-tree -m stray 'staging^{tree}' -p main)"
  c=$(git commit-tree -m stray 'staging^{tree}' -p staging)
  refuse "an agent run cannot move the integration branch" env FACTORY_AGENT_RUN=1 git update-ref refs/heads/staging "$c"
  mkdir "$T/locks/heavy.lock"; echo $$ > "$T/locks/heavy.lock/pid"; git push -q origin HEAD:refs/heads/by-hand 2> "$T/push.err" & a=$!; sleep 1.5; rm -r "$T/locks/heavy.lock"; wait $a
  has "a push by hand waits for the factory's own heavy lock" "waiting for the machine" "$T/push.err"
  refuse "an agent run cannot push the integration branch" env FACTORY_AGENT_RUN=1 git push -q origin "$c:refs/heads/staging"
  refuse "an agent run cannot record a critical pass" env FACTORY_AGENT_RUN=1 git tag "e2e-critical/$c" "$c"
  ;;

faults)
  project ST-D-1 ST-D-2 ST-L-1 ST-S-1 ST-S-2 ST-G-1 ST-W-1 ST-N-1 ST-U-1 ST-I-1 ST-M-1
  drive ST-D-1 ST-D-2
  has "a test that dirtied the verification checkout does not block the next delivery" "^ST-D-2 RELEASED" "$LOG"; hasnt "... and cost no fix run" "^ST-D-[12] REBASE-FIX" "$LOG"

  printf '#!/bin/sh\n[ -d "%s" ] && cd "%s" && echo late > late.txt && git add -A && git commit -q -m late\n' "$T/proj-wt/ST-L-1" "$T/proj-wt/ST-L-1" > "$T/during-tests"; chmod +x "$T/during-tests"
  drive ST-L-1; rm "$T/during-tests"
  has "a commit that arrives during the tests is reported" "^ST-L-1 LATE-COMMITS" "$LOG"; refuse "... and never merged untested" git cat-file -e staging:late.txt
  check "... and kept" git -C "$T/proj-wt/ST-L-1" cat-file -e HEAD:late.txt

  printf '#!/bin/sh\necho x >> "%s/stack"; [ $(wc -l < "%s/stack") -gt 2 ]\n' "$T" "$T" > "$T/stack.sh"; conf "CMD_STACK_RESET='sh $T/stack.sh'"
  : > "$T/agent-calls"; drive ST-S-1
  is "a stack that does not start: the same commit is tried again" "$(count '^ST-S-1 UNVERIFIED' "$LOG")" 2; is "... with no fix run paid for" "$(count '^ST-S-1 ' "$T/agent-calls")" 1; has "... and it is delivered" "^ST-S-1 RELEASED" "$LOG"
  conf CMD_STACK_RESET=false; : > "$T/agent-calls"; drive ST-S-2
  is "a stack that never starts gets one fix run, not an endless loop" "$(count '^ST-S-2 ' "$T/agent-calls")" 2; has "... and is given back" "^ST-S-2 DELIVERY-FAILED" "$LOG"; conf CMD_STACK_RESET=true

  drive ST-G-1; has "the full gate stops a commit before the merge" "^ST-G-1 GATE-FAILED" "$LOG"; has "... and a fix run repairs it" "^ST-G-1 RELEASED" "$LOG"

  drive ST-W-1; has "a story that changes protected paths is parked" "^ST-W-1 PARKED" "$LOG"; refuse "... and not merged" git cat-file -e staging:.github/workflows/ci.yml
  refuse "an agent cannot allow itself" env FACTORY_AGENT_RUN=1 "$F/bin/factory" allow ST-W-1
  "$F/bin/factory" allow ST-W-1 >/dev/null; "$F/bin/factory" unpark ST-W-1 >/dev/null; drive ST-W-1; check "... until the human allows it" git cat-file -e staging:.github/workflows/ci.yml

  echo 'case $story in ST-N-1) echo "RESULT: DONE abc1234"; exit 0 ;; ST-U-1) echo x > "features/$story.txt"; echo "RESULT: DONE abc1234"; exit 0 ;; esac' > "$T/act"; chmod +x "$T/act"
  drive ST-N-1 ST-U-1; rm "$T/act"
  has "DONE without a commit is not believed" "^ST-N-1 FAILED .*no commit" "$LOG"; has "DONE with uncommitted files is not believed" "^ST-U-1 FAILED .*not committed" "$LOG"
  has "the next try is told what stopped the last one" "What stopped the previous try" "$F/state/runs/ST-U-1.build.prompt"

  git worktree add -q "$T/proj-wt/ST-I-1" -b story/ST-I-1 staging; (cd "$T/proj-wt/ST-I-1" && echo i > features/ST-I-1.txt && git add -A && git commit -q -m i); : > "$F/state/.built.ST-I-1"; : > "$T/agent-calls"
  drive ST-I-1; has "a delivery interrupted by a crash is resumed" "^ST-I-1 RELEASED" "$LOG"; is "... without building again" "$(count . "$T/agent-calls")" 0
  git worktree add -q "$T/proj-wt/ST-M-1" -b story/ST-M-1 staging; : > "$F/state/.built.ST-M-1"; drive ST-M-1; has "a crash after the merge finishes the delivery" "^ST-M-1 DELIVERED" "$LOG"
  ;;

outage)
  project ST-P-1 ST-P-2 ST-R-1 ST-H-1 ST-F-1 ST-C-1
  : > "$T/limit"; ( cd "$F/bin" && exec ./drive.sh --lane l ST-P-1 > "$T/l.out" 2>&1 ) & d=$!
  check "a usage limit pauses the agent for every lane" wait_for 20 test -f "$F/state/.agent-pause"
  check "health says so" sh -c "'$F/bin/health.sh' | grep -q 'FAIL the agent is not available'"
  sleep 2; rm "$T/limit"; wait $d
  has "a probe ends the pause" "AGENT-RESUMED" "$LOG"; has "the story is delivered" "^ST-P-1 RELEASED" "$LOG"; hasnt "no attempt was lost" "^ST-P-1 (RETRY|FAILED)" "$LOG"

  printf '#!/bin/sh\n[ "$1" != refs/heads/main ]\n' > "$T/origin.git/hooks/update"; chmod +x "$T/origin.git/hooks/update"
  drive ST-R-1; has "a refused release is reported" "^ST-R-1 RELEASE-FAILED" "$LOG"; rm "$T/origin.git/hooks/update"
  bash "$F/bin/supervisor.sh" --once
  check "... and the supervisor brings production up to date by itself" wait_for 20 sh -c "[ \"\$(git ls-remote origin refs/heads/main | cut -f1)\" = \"\$(git rev-parse staging)\" ]"
  wait_for 5 test ! -d "$F/state/deliver.lock"

  refuse "a hold needs an end or a name" "$F/bin/factory" hold releases "testing"
  "$F/bin/factory" hold releases "demo day" --until-lifted-by owner >/dev/null; drive ST-H-1
  has "a release hold stops only the release" "^ST-H-1 DELIVERED" "$LOG"; has "... with its reason in the log" "^ST-H-1 RELEASE-HELD .*demo day.*owner" "$LOG"; check "... and in health" sh -c "'$F/bin/health.sh' | grep -q 'WARN releases held.*demo day'"
  "$F/bin/factory" unhold releases >/dev/null
  "$F/bin/factory" hold starts "short" --for 1 >/dev/null; sed -i.bak "1s/.*/1/" "$F/state/holds/starts"; drive ST-P-2; has "a hold ends when its time is over" "^ST-P-2 RELEASED" "$LOG"

  conf "AGENT_CMD=\"echo 'error: unknown flag' >&2; exit 2\"" INFRA_RETRY_MAX=1; ( cd "$F/bin" && exec ./drive.sh ST-F-1 > "$T/f.out" 2>&1 ) & d=$!
  check "a broken setup pauses the lanes instead of failing stories" wait_for 20 grep -q "CONFIG error: unknown flag" "$F/state/.agent-pause"
  conf "AGENT_CMD='sh $T/agent.sh'"; wait $d; has "... and they go on after the repair" "^ST-F-1 RELEASED" "$LOG"
  drive ST-C-1; is "fix runs are in the run log too" "$(count '^ST-C-1 (build|fix) DONE' "$F/state/agent-runs.log")" 2
  ;;

supervise)
  project ST-Z-1; mkdir -p "$F/state/pids"; sup() { bash "$F/bin/supervisor.sh" --once; }
  sleep 600 & fake=$!; echo $fake > "$F/state/pids/fix.ST-K-1"; kill -STOP $fake; touch -t 202001010000 "$F/state/.fixing.ST-K-1"
  sup; check "a story stuck in its fix loop is parked" test -f "$F/state/.parked.ST-K-1"
  wait $fake 2>/dev/null; refuse "... and its run ended, even when it was paused" kill -0 $fake
  ( sleep 300 & echo $! > "$T/b.child"; wait ) & b=$!; ( sleep 300 & wait ) & f=$!; sleep 0.3
  echo $b > "$F/state/pids/build.ST-Q-1"; echo $f > "$F/state/pids/fix.ST-Q-2"; st() { ps -o stat= -p "$1" | cut -c1; }
  bash "$F/bin/quiet.sh" pause; is "pause freezes builds, their children and fix runs" "$(st $b)$(st "$(cat "$T/b.child")")$(st $f)" TTT
  bash "$F/bin/quiet.sh" resume; case "$(st $b)$(st $f)" in *T*) bad "resume continues them" ;; *) ok "resume continues them" ;; esac
  sup; is "release first: a build waits while a fix run exists" "$(st $b)" T
  conf FIX_PAUSES_BUILDS=0; sup; case "$(st $b)" in T) bad "with FIX_PAUSES_BUILDS=0 a build goes on beside a fix run" ;; *) ok "with FIX_PAUSES_BUILDS=0 a build goes on beside a fix run" ;; esac; conf FIX_PAUSES_BUILDS=1; sup
  rm "$F/state/pids/fix.ST-Q-2"; sup; case "$(st $b)" in T) bad "the build goes on afterwards" ;; *) ok "the build goes on afterwards" ;; esac
  kill -9 "$(cat "$T/b.child")" $b $f 2>/dev/null; pkill -P $f 2>/dev/null; wait $b $f 2>/dev/null; rm -f "$F/state/pids/build.ST-Q-1"
  printf '%s\nanother-start\n' $$ > "$F/state/pids/build.ST-Q-3"; bash "$F/bin/quiet.sh" pause; ok "a reused pid is not paused (this test is still running)"; refuse "... and its file is removed" test -e "$F/state/pids/build.ST-Q-3"

  conf HEAVY_LIMIT_MIN=60 HEAVY_WARN_MIN=30; sleep 600 & h=$!
  mkdir "$T/locks/heavy.lock"; echo $h > "$T/locks/heavy.lock/pid"; echo "full gate" > "$T/locks/heavy.lock/what"; echo $(( $(date +%s) - 60 )) > "$T/locks/heavy.lock/since"; sup; check "a heavy job within its limit is left alone" kill -0 $h
  echo $(( $(date +%s) - 7200 )) > "$T/locks/heavy.lock/since"; sup; wait $h 2>/dev/null; refuse "a heavy job over its limit is ended" kill -0 $h; rm -rf "$T/locks/heavy.lock"

  conf MAX_LANE_STARTS=1; printf 'ST-ZZ-8\n' > "$F/queues/g1.txt"; printf 'ST-ZZ-9\n' > "$F/queues/g2.txt"
  sup; wait_for 10 test -f "$F/state/lane-g1.done"; refuse "lanes start a few at a time" test -f "$F/state/lane-g2.done"; sup
  check "a lane that is not running is started from its queue" wait_for 10 test -f "$F/state/lane-g2.done"; has "an id that is not in the plan costs no agent run" "^ST-ZZ-9 FAILED unknown story" "$LOG"
  rm "$F/queues/"g?.txt
  check "health reports (exit 0 to 2)" sh -c "'$F/bin/health.sh' >/dev/null; [ \$? -le 2 ]"
  echo "ST-O-1 INFRA-WAIT INFRA old 2020-01-01 10:00" >> "$LOG"; refuse "an old failure is not a recent one" sh -c "'$F/bin/health.sh' | grep -q 'in the last hour'"
  check "the release stamp holds two numbers" awk 'NF==2 && $1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ {ok=1} END{exit !ok}' "$F/state/.release-stamp"

  conf "NOTIFY_CMD='\$FACTORY_BIN/notify.sh'"; ( export NOTIFY_FILE="$T/notes" FACTORY_DIR="$F"; bash -c ". '$F/bin/lib/common.sh'; notify 'selftest message'" ); has "notify reaches the configured command" "selftest message" "$T/notes"
  cd "$F/bin" || exit 1; python3 -I ./run-limited.py --minutes 0.3 -- ./factory start --no-keepawake >/dev/null 2>&1 < /dev/null; is "factory start returns at once" $? 0
  # run-limited ends what a command leaves behind, so start the daemons again without it
  # stories appended while a lane runs are taken up by it; ones appended after it finished, by the supervisor's restart
  story ST-Q-1; story ST-Q-2; story ST-Q-3; git -C "$P" add -A; git -C "$P" commit -q -m queue-stories
  printf 'echo ST-Q-2 >> "%s/queues/q.txt"\nrm -f "%s/act"\n' "$F" "$T" > "$T/act"; chmod +x "$T/act"
  echo ST-Q-1 > "$F/queues/q.txt"; drive --lane q ST-Q-1
  has "a story queued while its lane runs is built by that lane" "^ST-Q-2 DONE" "$LOG"
  is "... which marks the whole file finished" "$(cat "$F/state/lane-q.done")" "$(cksum < "$F/queues/q.txt")"
  echo ST-Q-3 >> "$F/queues/q.txt"
  sup; wait_for 30 grep -q "^ST-Q-3 DONE" "$LOG"; has "a story queued after the lane finished: the supervisor starts it again" "^ST-Q-3 DONE" "$LOG"
  ./factory start --no-keepawake > /dev/null 2>&1 < /dev/null; check "the daemons run" wait_for 10 sh -c "[ -s '$F/state/pids/lane.supervisor' ] && [ -s '$F/state/pids/lane.janitor' ]"
  p1=$(sed -n 1p "$F/state/pids/lane.supervisor"); check "a second supervisor refuses to start" sh -c "./supervisor.sh | grep -q 'already running'"
  echo "# changed" >> "$F/bin/notify.sh"; check "health sees daemons that run old scripts" sh -c "'$F/bin/health.sh' | grep -q 'WARN supervisor still runs'"
  ./factory restart > /dev/null 2>&1; check "restart replaces the daemon" wait_for 10 sh -c "p=\$(sed -n 1p '$F/state/pids/lane.supervisor' 2>/dev/null); [ -n \"\$p\" ] && [ \"\$p\" != $p1 ]"
  ./factory stop >/dev/null 2>&1; is "stop ends them" "$(ls "$F/state/pids" | grep -c lane)" 0
  mkdir -p "$T/noengine"; printf '#!/bin/sh\nexit 1\n' > "$T/noengine/docker"; chmod +x "$T/noengine/docker"
  conf STACK_ENGINE=docker; refuse "no start while the stack engine does not answer" env PATH="$T/noengine:$PATH" ./factory start --no-keepawake; is "... and nothing was started" "$(ls "$F/state/pids" | grep -c lane)" 0; conf STACK_ENGINE=none
  ;;

machines)
  project ST-V-1 ST-C-2 ST-E-1 ST-X-1
  has "one machine is enough: the list says so" "runs on one machine" <("$F/bin/factory" machine list)
  conf VERIFY_MODE=remote VERIFY_TIMEOUT_MIN=2 'PLAN_DIR=$REPO/plan' "CMD_STACK_RESET='sh $T/vstack.sh'" "CMD_MACHINE_CHECK='test -f $T/sdk'"; echo 'exit 0' > "$T/vstack.sh"
  sed -i.bak "/^PLAN_DIR=.*proj/d" "$F/factory.conf"; rm "$F/factory.conf.bak"
  git add -f .factory/bin .factory/prompts .factory/factory.conf; git commit -q -m factory; git push -q origin staging
  drive ST-V-1; has "no verifier has joined: the tests run here" "^ST-V-1 VERIFY-LOCAL" "$LOG"; has "... and the story is released" "^ST-V-1 RELEASED" "$LOG"

  git clone -q "$T/origin.git" "$T/v" 2>/dev/null; V="$T/v/.factory"; join() { "$V/bin/factory" machine join --role verifier --name "$1" > "$T/join.out" 2>&1; }
  refuse "a clone that has not joined does not start" "$V/bin/factory" start
  refuse "a machine without the project's tools does not join" join v1; has "... and is told why" "FAIL .*machine check" "$T/join.out"; refuse "... nor does it start" "$V/bin/factory" start
  : > "$T/sdk"; echo 'exit 1' > "$T/vstack.sh"; refuse "a verifier that cannot run the critical tests does not join" join v1; is "... and is not on the list" "$(git ls-remote origin 'refs/factory/machines/*' | wc -l | tr -d ' ')" 0
  echo 'exit 0' > "$T/vstack.sh"; check "the same command finishes after the repair" join v1; has "the machine is listed" "^v1  verifier  answers" <("$F/bin/factory" machine list)
  is "its settings stay out of git" "$(git -C "$T/v" status --porcelain)" ""; hasnt "no host name or user goes to the remote" "(^|[^A-Za-z])($(hostname -s)|$(id -un))([^A-Za-z]|$)" <(git cat-file -p refs/factory/machines/v1)
  check "it finds the plan in its own clone" grep -q "$T/v/plan" <(bash -c ". '$V/bin/lib/common.sh'; echo \$PLAN_DIR")
  ( cd "$V/bin" && exec ./verifier-daemon.sh > "$T/verifier.out" 2>&1 ) & v=$!
  drive ST-C-2; hasnt "with a verifier the tests do not run here" "^ST-C-2 VERIFY-LOCAL" "$LOG"; has "the verifier rejects a failing commit" "^ST-C-2 CRITICAL-E2E-FAILED" "$LOG"; has "a fix run repairs it" "^ST-C-2 RELEASED" "$LOG"
  printf 'echo x >> "%s/vs"; [ $(wc -l < "%s/vs") -gt 3 ]\n' "$T" "$T" > "$T/vstack.sh"; : > "$T/agent-calls"; drive ST-E-1
  has "a verifier that could not test does not reject the commit" "^ST-E-1 UNVERIFIED" "$LOG"; has "... the commit is offered again and passes" "^ST-E-1 RELEASED" "$LOG"; is "... with no fix run" "$(count '^ST-E-1 ' "$T/agent-calls")" 1

  # the verifier dies in the middle of the work
  . "$SRC/lib/proc.sh"; end_tree $v 5; wait $v 2>/dev/null; ( cd "$F/bin" && ./drive.sh ST-X-1 > "$T/x.out" 2>&1 ) & w=$!
  check "a dead verifier: the delivery waits for its answer" wait_for 20 sh -c "git ls-remote origin 'refs/factory/candidates/*' | grep -q ."; "$F/bin/factory" machine remove v1 >/dev/null; wait $w
  has "... and tests here once the verifier counts as gone" "^ST-X-1 VERIFY-LOCAL" "$LOG"; has "... the story is released" "^ST-X-1 RELEASED" "$LOG"
  has "... and the factory is on one machine again" "runs on one machine" <("$F/bin/factory" machine list)
  ;;

builders)
  project ST-R-1 ST-R-2 ST-R-3; conf 'PLAN_DIR=$REPO/plan'; sed -i.bak "/^PLAN_DIR=.*proj/d" "$F/factory.conf"; rm "$F/factory.conf.bak"
  echo ST-R-2 > "$F/queues/mine.txt"; git add -f .factory/bin .factory/prompts .factory/factory.conf .factory/queues; git commit -q -m factory; git push -q origin staging staging:main; FACTORY_ALLOW_PRODUCTION_UPDATE=1 git fetch -q . staging:main
  # a second builder, delivering at the same time as the first
  git clone -q "$T/origin.git" "$T/b" 2>/dev/null; B="$T/b/.factory"; check "a builder joins the same way" "$B/bin/factory" machine join --role builder --name b1
  rm "$B/machine.conf"; "$F/bin/factory" machine remove b1 >/dev/null 2>&1; printf '# Your own lines for this machine go below\nMAX_AGENT_RUNS=7\n' > "$B/machine.conf"; "$B/bin/factory" machine join --role builder --name b1 >/dev/null 2>&1
  has "settings written before the first join are kept" "^MAX_AGENT_RUNS=7$" "$B/machine.conf"
  bash "$B/bin/supervisor.sh" --once; refuse "it does not start the lanes of the other machine" grep -q LANE-START "$B/state/progress.log"
  refuse "a name that is in use is refused" sh -c "rm '$B/machine.conf'; '$B/bin/factory' machine join --role builder --name b1"; check "... a repeated join needs its own name back" sh -c "'$F/bin/factory' machine remove b1 && '$B/bin/factory' machine join --role builder --name b1"
  ( cd "$B/bin" && ./drive.sh ST-R-1 > "$T/b.out" 2>&1 ) & w=$!; drive ST-R-2; wait $w
  git fetch -q origin; check "two builders deliver at the same time, both arrive" sh -c "git cat-file -e origin/staging:features/ST-R-1.txt && git cat-file -e origin/staging:features/ST-R-2.txt"
  # the narrowest race: the other machine's push lands while this one pushes
  git fetch -q origin; c=$(git commit-tree -m other 'origin/staging^{tree}' -p origin/staging); git push -q origin "$c:refs/heads/side" 
  printf '#!/bin/sh\n[ "$1" = refs/heads/staging ] && [ ! -e "%s/raced" ] || exit 0\n: > "%s/raced"; unset GIT_QUARANTINE_PATH; git update-ref refs/heads/staging %s; exit 1\n' "$T" "$T" "$c" > "$T/origin.git/hooks/update"; chmod +x "$T/origin.git/hooks/update"
  drive ST-R-3; rm "$T/origin.git/hooks/update"; check "the race happened" test -e "$T/raced"; has "a delivery that loses the race is delivered on top of the winner" "^ST-R-3 RELEASED" "$LOG"; hasnt "... and the lost race is not counted as a failed verification" "^ST-R-3 UNVERIFIED" "$LOG"; check "... which is still there" git merge-base --is-ancestor "$c" origin/staging
  check "a machine leaves" "$B/bin/factory" machine leave; has "... and the factory is on one machine again" "runs on one machine" <("$F/bin/factory" machine list)
  ;;

existing)
  project ST-E-1; conf "GATE_LOG=$T/gates; export GATE_LOG"
  # the project comes with a hook manager (its own hooks folder, relative) and with a hook in .git/hooks
  git config --unset core.hooksPath; rm -f .git/hooks/pre-push .git/hooks/reference-transaction; for k in hooksPath projectHooks; do git config --unset factory.$k; done
  mkdir -p .hooks; printf '#!/bin/sh\necho commit >> "%s/own"\n' "$T" > .hooks/pre-commit; printf '#!/bin/sh\ncat >> "%s/own-push"; echo "$1" >> "%s/own-remote"; [ ! -e "%s/no-push" ]\n' "$T" "$T" "$T" > .hooks/pre-push; chmod +x .hooks/*
  git add -A; git commit -q -m hooks; git config core.hooksPath .hooks
  has "installing names the project's hooks" "own hooks go on working:.*pre-commit.*pre-push" <(bash "$F/bin/install-hooks.sh" "$P"); bash "$F/bin/install-hooks.sh" "$P" >/dev/null   # twice: must not lose them
  echo x > x.txt; git add x.txt; git commit -q -m x; check "the project's commit hook still runs" test -s "$T/own"
  git push -q origin staging 2>/dev/null; has "its push hook still runs, with the refs" "refs/heads/staging" "$T/own-push"; has "... and the remote's name" "^origin$" "$T/own-remote"
  : > "$T/no-push"; refuse "... and can still refuse a push" git push -q origin HEAD:refs/heads/other; rm "$T/no-push"
  c=$(git commit-tree -m stray 'staging^{tree}' -p main); refuse "the factory's guard holds beside them" git update-ref refs/heads/main "$c"
  git config core.hooksPath .hooks; has "health sees the guards switched off" "FAIL the factory's git hooks are switched off" <("$F/bin/health.sh")
  drive ST-E-1; has "a run switches them on again" "HOOKS-RESTORED" "$LOG"; has "... and the story is delivered" "^ST-E-1 RELEASED" "$LOG"
  mkdir "$T/r2"; git -C "$T/r2" init -q; printf '#!/bin/sh\n# git lfs pre-push\necho "$1" >> "%s/lfs"\n' "$T" > "$T/r2/.git/hooks/pre-push"; chmod +x "$T/r2/.git/hooks/pre-push"
  bash "$SRC/factory" init "$T/r2" --agent generic --existing > "$T/i2"; has "a live product: no automatic release" "^AUTO_RELEASE=0" "$T/r2/.factory/factory.conf"
  bash "$T/r2/.factory/bin/install-hooks.sh" "$T/r2" >/dev/null; (cd "$T/r2" && git commit -q --allow-empty -m a && git push -q "$T/origin.git" "HEAD:refs/factory/probe/x") 2>/dev/null; check "large-file upload also runs for factory refs" test -s "$T/lfs"
  check "baseline: green code" "$F/bin/factory" baseline; has "... is reported" "^GREEN  critical tests: 2 passed" "$F/state/baseline.txt"; is "... without leaving a checkout behind" "$(ls "$T/proj-wt" | grep -c baseline)" 0
  conf "CMD_GATE_FULL='echo x >> $T/fl; [ \$((\$(wc -l < $T/fl) % 2)) = 0 ]'" CMD_STACK_RESET=false; refuse "baseline: unreliable code" "$F/bin/factory" baseline
  has "... a flaky gate is called flaky" "^FLAKY  full gate" "$F/state/baseline.txt"; has "... a missing stack is not called a failing test" "^COULD-NOT-RUN  critical" "$F/state/baseline.txt"
  conf CMD_GATE_FULL=false CMD_E2E_CRITICAL=; "$F/bin/factory" baseline >/dev/null; has "... a failing gate is red" "^RED  full gate" "$F/state/baseline.txt"; has "... missing tests are named" "^MISSING  critical" "$F/state/baseline.txt"
  printf -- '- FT-ONE · login · already-built: src/login\n' > "$T/inv.md"; check "plan-check: a feature that exists needs no story" python3 -I "$F/bin/plan-check.py" --plan "$P/plan" --inventory "$T/inv.md"
  echo '- FT-TWO · export' >> "$T/inv.md"; refuse "... an unfinished one does" python3 -I "$F/bin/plan-check.py" --plan "$P/plan" --inventory "$T/inv.md"
  ;;

package)
  for f in "$SRC"/*.sh "$SRC"/lib/*.sh "$SRC"/adapters/*.sh "$SRC"/factory "$SRC"/heavy "$SRC"/githooks/* "$SKILL"/templates/ci/*.sh "$SKILL"/templates/agent-settings/*.sh; do bash -n "$f" 2>/dev/null || bad "syntax of $f"; done; ok "shell syntax"
  if [ -f "$SKILL/SKILL.md" ]; then
    check "SKILL.md follows the Agent Skills format" python3 -I - "$SKILL/SKILL.md" <<'EOS'
import re, sys
t = open(sys.argv[1], encoding="utf-8").read(); m = re.match(r"---\n(.*?)\n---\n", t, re.S); assert m
d = dict(l.split(":", 1) for l in m.group(1).splitlines() if re.match(r"[a-z-]+:", l))
assert re.fullmatch(r"[a-z0-9]+(-[a-z0-9]+)*", d["name"].strip()) and len(d["name"].strip()) <= 64
assert 0 < len(d["description"].strip()) <= 1024 and len(d.get("compatibility", "").strip()) <= 500
assert set(d) <= {"name", "description", "license", "compatibility", "metadata", "allowed-tools"} and t.count("\n") < 500
EOS
    check "every file SKILL.md names exists" sh -c "cd '$SKILL' && for f in \$(grep -oE '(references|scripts|templates|examples)/[A-Za-z0-9_./-]+[a-z]' SKILL.md | sort -u); do [ -e \"\$f\" ] || { echo \$f; exit 1; }; done"
    hits=$(grep -rnE '/(Users|home)/[a-z]' "$SKILL" --include='*' --exclude-dir=.git --exclude=selftest.sh | head -3); is "nothing machine-specific" "$hits" ""
    for j in "$SKILL"/templates/agent-settings/*.json; do python3 -I -m json.tool "$j" >/dev/null 2>&1 || bad "JSON of $j"; done; ok "settings templates are valid JSON"
  fi
  project ST-T-1; echo 'agent_command() { :; }' > "$F/bin/adapters/own.sh"; echo mine > "$F/prompts/build-story.md"; echo "AGENT_MODEL=kept" >> "$F/factory.conf"; sed -i.bak '/^DAILY_RUN_CAP=/d' "$F/factory.conf"
  bash "$SRC/factory" init "$P" --update > "$T/up"
  "$F/bin/factory" schedule --print systemd > "$T/units"
  has "the scheduled health check leaves the daemons it starts running" "^KillMode=process$" "$T/units"; has "... and gives them the installer's PATH" '^Environment="PATH=/' "$T/units"
  check "an update keeps the project's own adapter" test -f "$F/adapters/own.sh"; has "... names changed prompts" "prompts/build-story.md" "$T/up"; is "... leaves them alone" "$(cat "$F/prompts/build-story.md")" mine
  has "... names new settings" "DAILY_RUN_CAP" "$T/up"; has "... keeps the configuration" "AGENT_MODEL=kept" "$F/factory.conf"; check "... leaves no half copy" sh -c "[ ! -e '$F/bin.new' ] && [ ! -e '$F/bin.old' ] && [ -x '$F/bin/factory' ]"
  mkdir "$T/r2"; git -C "$T/r2" init -q; PATH=/usr/bin:/bin bash "$SRC/factory" init "$T/r2" > "$T/i2"; has "no agent is guessed" "set AGENT_ADAPTER" "$T/i2"
  ;;
esac
echo "part finished"
