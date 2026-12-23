#!/usr/bin/env python3
"""Turn one agent run into a single status line the driver can act on, whichever agent CLI produced it.

    parse-result.py <output-file> [--err <stderr-file>] [--code <exit code>]
    prints:  <STATUS> | turns=N tokens=N out=N cost=$X|n/a denied=N

The agent's own verdict, from the last line "RESULT: ..." of its message (markdown around it is tolerated):
    DONE <sha>              the driver still checks the commit itself: a claim is not evidence
    BLOCKED <reason>
The factory's verdicts about runs that did not finish:
    LIMIT <reason>          usage/session/rate limit or no credit   } every lane waits; a small probe run finds out when it
    AUTH <reason>           not logged in, invalid key              } works again. No attempt is counted.
    CONFIG <reason>         the CLI refused to start: unknown flag, model or command. Needs a repair, not a retry.
    INFRA <reason>          network, overloaded service, killed: retried after a pause, not counted
    BLOCKED run-limit ...   too long, too many turns, prompt too long: a story-level failure
    BLOCKED no-result-line  the agent ended its turn without the RESULT line

Error words are looked for only where errors are reported (error fields, stderr of a failed run, a short plain message that
starts like an error). A story ABOUT quotas or rate limits must not look like an outage.

Formats: a JSON object (Claude Code `result`, Antigravity `response`), JSON lines (Codex and opencode events), plain text.
Standard library only; run it with `python3 -I`."""
import json
import re
import sys

I = re.I
STORY_LIMIT = re.compile(r"prompt is too long|context (window|length)|maximum context|too many tokens in|max[_ -]?turns|max[_ -]?budget|print-timeout|timed? ?out after \d+ ?m", I)
LIMIT = re.compile(r"(usage|session|weekly|daily|monthly|5-hour|spend(ing)?|request|token)s? limit|hit your .{0,30}limit|limit reached|rate[ _-]?limit|too many requests|quota|resource[_ ]exhausted|credit balance|out of credits|insufficient (credit|balance|funds)|\b429\b", I)
AUTH = re.compile(r"invalid (api|x-api)[ -]?key|not (logged|signed) in|log ?in (again|required|to)|/login|unauthori[sz]ed|unauthenticated|authentication[_ ](error|failed|required)|token (has )?expired|expired token|refresh token|\b401\b", I)
CONFIG = re.compile(r"unexpected argument|unknown (option|argument|flag|command|model)|unrecogni[sz]ed (option|argument|flag|subcommand)|flags? provided but not defined|invalid value|invalid (configuration|config|settings)|error loading config|command not found|no such file or directory|cannot start|model\b.{0,60}\b(not found|does not exist|is not supported|not available|invalid)|not inside a trusted directory|adapter:", I)
START_OF_ERROR = re.compile(r"^\W*(api error|error[: ]|you('ve| have) (hit|reached)|.{0,30}limit reached|not (logged|signed) in|please (run|log|sign)|invalid api key|credit balance)", I)
RESULT = re.compile(r"^[\s>*_`#-]*RESULT:[\s*_`]*(.+?)[\s*_`]*$", re.M)


def read(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            return fh.read()
    except OSError:
        return ""


def num(value):
    return value if isinstance(value, (int, float)) and not isinstance(value, bool) else 0


def strings(value):
    if isinstance(value, str):
        return [value]
    if isinstance(value, dict):
        return [s for k in ("result", "text", "message") for s in strings(value.get(k))]
    if isinstance(value, list):
        return [s for v in value for s in strings(v)]
    return []


def as_text(value):
    if not value:
        return ""
    return value if isinstance(value, str) else " ".join(strings(value)) or json.dumps(value)[:400]


class Run:
    def __init__(self):
        self.messages, self.errors = [], []      # what the agent said, in order; what the CLI reported as an error
        self.failed = False
        self.turns = self.tokens = self.out = self.denied = 0
        self.cost = None

    def fail(self, text):
        self.failed = True
        self.errors.append(as_text(text) or "agent error")


def from_object(d):
    r = Run()
    if "result" in d or "is_error" in d or "modelUsage" in d:                     # Claude Code
        r.messages = strings(d.get("earlier_results")) + strings(d.get("result"))
        models = [m for m in (d.get("modelUsage") or {}).values() if isinstance(m, dict)]
        r.tokens = sum(num(m.get(k)) for m in models for k in ("inputTokens", "outputTokens", "cacheReadInputTokens", "cacheCreationInputTokens"))
        r.out = sum(num(m.get("outputTokens")) for m in models)
        r.turns, r.cost = num(d.get("num_turns")), d.get("total_cost_usd")
        r.denied = len(d.get("permission_denials") or [])
        if d.get("is_error") or d.get("api_error"):
            subtype = str(d.get("subtype") or "")
            r.fail(" ".join(x for x in (as_text(d.get("api_error")), subtype if subtype != "success" else "", as_text(d.get("errors")), as_text(d.get("result"))) if x))
    else:                                                                       # Antigravity
        r.messages = strings(d.get("response"))
        u = d.get("usage") or {}
        r.out = num(u.get("output_tokens") or u.get("outputTokens"))
        r.tokens = num(u.get("total_tokens") or u.get("totalTokens")) or num(u.get("input_tokens") or u.get("inputTokens")) + r.out
        r.turns = num(d.get("num_turns"))
        r.denied = len(d.get("denied_actions") or [])
        if d.get("error") or str(d.get("status") or "").lower() in ("error", "failed", "failure"):
            r.fail(d.get("error") or d.get("status"))
    return r


def from_events(events):
    r = Run()
    pending = []
    for e in events:
        kind = e.get("type")
        item, part = e.get("item") or {}, e.get("part") or {}
        if kind == "item.completed" and item.get("type") == "agent_message":      # Codex
            r.messages.append(item.get("text") or "")
        elif kind == "turn.completed":
            u = e.get("usage") or {}
            r.turns += 1
            r.out += num(u.get("output_tokens"))
            r.tokens += num(u.get("input_tokens")) + num(u.get("output_tokens"))
            pending = []                                                        # the turn recovered from earlier errors
        elif kind == "turn.failed":
            r.fail(e.get("error"))
        elif kind == "text":                                                    # opencode
            r.messages.append(part.get("text") or "")
            pending = []
        elif kind == "step_finish":
            r.turns += 1
            t = part.get("tokens") or {}
            cache = t.get("cache") or {}
            r.out += num(t.get("output"))
            r.tokens += num(t.get("input")) + num(t.get("output")) + num(t.get("reasoning")) + num(cache.get("read")) + num(cache.get("write"))
            if part.get("cost") is not None:
                r.cost = num(r.cost) + num(part.get("cost"))
        elif kind == "error":
            pending.append(as_text(e.get("message") or e.get("error")) or "agent error")
    for p in pending:
        r.fail(p)
    return r


def load(raw):
    raw = raw.strip()
    if raw.startswith("{"):
        try:
            d = json.loads(raw)
            if isinstance(d, dict) and "type" in d and not ("result" in d or "is_error" in d):
                return from_events([d])
            if isinstance(d, dict):
                return from_object(d)
        except ValueError:
            pass
        events = []
        for line in raw.splitlines():
            try:
                e = json.loads(line)
                if isinstance(e, dict):
                    events.append(e)
            except ValueError:
                continue                                                        # a line cut off by a kill
        if events:
            last = [e for e in events if e.get("type") == "result"]             # stream-json ends with the result object
            return from_object(last[-1]) if last else from_events(events)
    r = Run()
    r.messages = [raw] if raw else []
    return r


def classify(error, code):
    why = " ".join(error.split())[:160] or "no output"
    if code == 124:
        return "BLOCKED run-limit: stopped at AGENT_RUN_LIMIT_MIN"
    if code in (130, 137, 143):
        return "INFRA killed (exit %d)" % code
    if STORY_LIMIT.search(error):
        return "BLOCKED run-limit: " + why
    if LIMIT.search(error):
        return "LIMIT " + why
    if AUTH.search(error):
        return "AUTH " + why
    if code in (2, 126, 127) or CONFIG.search(error):
        return "CONFIG " + why
    return "INFRA " + why


def main():
    args, err, code = sys.argv[1:], "", 0
    path = args.pop(0) if args else ""
    while args:
        flag, value = args.pop(0), (args.pop(0) if args else "")
        if flag == "--err":
            err = read(value)
        elif flag == "--code":
            code = int(value or 0)
    r = load(read(path))
    final = r.messages[-1].strip() if r.messages else ""
    found = RESULT.findall(final) or ([] if (r.failed or code) else RESULT.findall("\n".join(r.messages)))
    if found and code not in (124, 130, 137, 143):
        status = found[-1].strip()
    elif r.failed or code:
        # a failed run: its error fields first, its stderr next, and what it printed only when there is nothing else
        text = " ".join(r.errors) + " " + err[-3000:]
        status = classify(text if text.strip() else final[-1500:], code)
    elif not final:
        status = classify(err[-3000:], code) if err.strip() else "INFRA empty-output"
    elif len(final) < 600 and START_OF_ERROR.search(final):                      # CLIs that print an error and exit 0
        status = classify(final, code)
    else:
        status = "BLOCKED no-result-line"
    cost = "n/a" if r.cost is None else "$%.2f" % float(r.cost)
    print("%s | turns=%s tokens=%d out=%d cost=%s denied=%d" % (" ".join(status.split()), r.turns, r.tokens, r.out, cost, r.denied))


if __name__ == "__main__":
    main()
