#!/usr/bin/env bash
# Process identity and locks, shared by lib/common.sh and heavy (which must work without a factory.conf).
#
# Three rules, each learned from a real failure:
#  - "cannot tell" is ALIVE. Inside an agent's sandbox `kill -0` on an outside process fails with "Operation not permitted"
#    and `ps` may be refused. Reading that as "dead" would let a sandboxed agent steal the lock of a running delivery.
#  - A pid alone is not an identity: after a reboot or a wrap-around the number belongs to somebody else. The start time is
#    stored beside it, and a pid whose start time differs is dead.
#  - Removing a dead owner's lock is itself a critical section: two waiters that both saw the dead owner would each remove
#    "the stale lock", and the second would remove the first one's new lock. A short reaper lock makes it one at a time.

[ -n "${FACTORY_PROC_LOADED:-}" ] && return 0
FACTORY_PROC_LOADED=1

pid_start() {  # pid_start <pid>: a token that identifies this incarnation of the pid; empty when it cannot be read
  if [ -r "/proc/$1/stat" ]; then sed 's/^.*) //' "/proc/$1/stat" 2>/dev/null | awk '{print $20}'
  else LC_ALL=C TZ=UTC ps -o lstart= -p "$1" 2>/dev/null | tr -s ' ' '_' | sed 's/^_//;s/_$//'; fi
}
pid_alive() {  # pid_alive <pid> [start-token]: false only when the process is certainly gone (or is another incarnation)
  local e cur
  case "${1:-}" in ''|*[!0-9]*) return 1 ;; esac
  e=$(LC_ALL=C; export LC_ALL; kill -0 "$1" 2>&1) || case "$e" in *[Nn]"o such process"*) return 1 ;; esac
  [ -n "${2:-}" ] || return 0
  cur=$(pid_start "$1"); [ -z "$cur" ] || [ "$cur" = "$2" ]
}
children() { pgrep -P "$1" 2>/dev/null || true; }
descendants() {  # descendants <pid>: all children, grandchildren, ...
  local c
  for c in $(children "$1"); do echo "$c"; descendants "$c"; done
}
kill_tree() {  # kill_tree <pid> [signal]: the whole process tree
  # A stopped (paused) process does not act on TERM until it is continued: without the CONT a parked run never dies.
  local p all sig=${2:-TERM}
  all="$(descendants "$1") $1"
  for p in $all; do kill "-$sig" "$p" 2>/dev/null || true; done
  case "$sig" in TERM|INT|HUP) for p in $all; do kill -CONT "$p" 2>/dev/null || true; done ;; esac
}
end_tree() {  # end_tree <pid> [grace-seconds]: TERM, then KILL whatever is left. Remembers the tree first: orphans are re-parented.
  local p all n=0
  all="$(descendants "$1") $1"
  kill_tree "$1" TERM
  while [ $n -lt "${2:-10}" ]; do
    for p in $all; do pid_alive "$p" && { sleep 1; n=$((n + 1)); continue 2; }; done
    return 0
  done
  for p in $all; do kill -KILL "$p" 2>/dev/null || true; done
}
pause_tree()  { kill_tree "$1" STOP; }
resume_tree() { kill_tree "$1" CONT; }
proc_state() { ps -o stat= -p "$1" 2>/dev/null | cut -c1; }   # T = stopped

# ---------------------------------------------------------------- locks (mkdir is atomic on every filesystem)
# A lock is a directory holding: pid, start (identity of the owner), since (epoch when it was TAKEN, not when the owner
# started waiting), and optionally what.
_older_than_a_minute() { [ -d "$1" ] && [ -z "$(find "$1" -prune -mmin -1 2>/dev/null)" ]; }
lock_owner() { cat "$1/pid" 2>/dev/null; }
lock_stale() {  # the owner is certainly gone, or the lock was created and never filled
  local o; o=$(lock_owner "$1")
  if [ -n "$o" ]; then ! pid_alive "$o" "$(cat "$1/start" 2>/dev/null)"; else _older_than_a_minute "$1"; fi
}
lock_reap() {  # remove a stale lock, one reaper at a time, re-checking inside
  local r="$1.reap"
  if ! mkdir "$r" 2>/dev/null; then _older_than_a_minute "$r" && rmdir "$r" 2>/dev/null; return 0; fi
  # read the owner first and again last: the lock can change hands between the check and the removal (an owner that
  # releases and exits looks dead, and by then the folder is the next owner's)
  local o; o=$(lock_owner "$1")
  lock_stale "$1" && [ "$(lock_owner "$1")" = "$o" ] && rm -rf "$1"
  rmdir "$r" 2>/dev/null
  return 0
}
lock_try() {  # lock_try <dir>: 0 taken; 1 held by somebody; 2 impossible (the parent folder is missing or not writable)
  if mkdir "$1" 2>/dev/null; then
    date +%s > "$1/since"; pid_start "$$" > "$1/start"; echo "$$" > "$1/pid"; return 0
  fi
  [ -d "$1" ] && return 1
  [ -d "$(dirname "$1")" ] && [ -w "$(dirname "$1")" ] && return 1     # it was released this instant: try again
  return 2
}
lock_take() {  # lock_take <dir> [wait-seconds, 0 = for ever]
  local d=$1 max=${2:-0} waited=0 r
  while :; do
    r=0; lock_try "$d" || r=$?
    [ $r = 0 ] && return 0
    [ $r = 2 ] && { echo "lock: cannot create $d (is its folder writable for this process?)" >&2; return 2; }
    if lock_stale "$d"; then lock_reap "$d"; [ -d "$d" ] || continue; fi
    [ "$max" -gt 0 ] && [ "$waited" -ge "$max" ] && return 1
    sleep "${LOCK_POLL:-5}"; waited=$((waited + ${LOCK_POLL:-5}))
  done
}
lock_release() { [ "$(lock_owner "$1")" = "$$" ] && rm -rf "$1"; return 0; }   # only ever our own
lock_held_min() {  # minutes since the lock was TAKEN (a long wait in the queue is not running time)
  local s; s=$(cat "$1/since" 2>/dev/null); case "$s" in ''|*[!0-9]*) return 1 ;; esac
  echo $(( ($(date +%s) - s) / 60 ))
}
