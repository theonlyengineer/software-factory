#!/usr/bin/env python3
"""run-limited.py --minutes N -- <command...>: run a command in its own process group with a limit on RUNNING time.

  - Only awake time counts. A run that the factory pauses (SIGSTOP) or a laptop that sleeps does not use up its limit:
    each tick adds at most one second, however long the clock jumped.
  - At the limit the whole group gets TERM (then CONT, so a stopped process can act on it), and KILL after a grace period.
  - When the command ends, anything it left behind in its group (a dev server, a headless browser) is ended too.

Exit: the command's own code; 124 at the limit; 127 when the command does not exist; 128+N when a signal ended it.
stdin/stdout/stderr are inherited. Standard library only (`timeout` is not part of macOS)."""
import os
import signal
import subprocess
import sys
import time

TICK = 1.0


def signal_group(pgid, *signals):
    for s in signals:
        try:
            os.killpg(pgid, s)
        except (ProcessLookupError, PermissionError):
            return


def end_group(pgid, grace=10.0):
    signal_group(pgid, signal.SIGTERM, signal.SIGCONT)
    end = time.monotonic() + grace
    while time.monotonic() < end:
        try:
            os.killpg(pgid, 0)
        except (ProcessLookupError, PermissionError):
            return
        time.sleep(0.2)
    signal_group(pgid, signal.SIGKILL)


def main():
    args = sys.argv[1:]
    limit = 0.0
    if args[:1] == ["--minutes"]:
        limit = float(args[1]) * 60
        args = args[2:]
    if args[:1] == ["--"]:
        args = args[1:]
    if not args:
        sys.exit("usage: run-limited.py --minutes N -- <command...>")
    try:
        proc = subprocess.Popen(args, start_new_session=False, preexec_fn=os.setpgrp)
    except OSError as exc:
        print("run-limited: cannot start %s: %s" % (args[0], exc.strerror), file=sys.stderr)
        return 127 if isinstance(exc, FileNotFoundError) else 126

    def stop(signum, _frame):
        end_group(proc.pid)
        proc.wait()
        os._exit(128 + signum)

    for s in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
        signal.signal(s, stop)

    used, last = 0.0, time.monotonic()
    while True:
        try:
            code = proc.wait(timeout=TICK)
            break
        except subprocess.TimeoutExpired:
            here = time.monotonic()
            used += min(here - last, TICK)
            last = here
            if limit and used >= limit:
                print("run-limited: stopped after %.0f minutes of running time" % (used / 60), file=sys.stderr)
                end_group(proc.pid)
                proc.wait()
                return 124
    end_group(proc.pid, 3.0)
    return code if code >= 0 else 128 - code


if __name__ == "__main__":
    sys.exit(main())
