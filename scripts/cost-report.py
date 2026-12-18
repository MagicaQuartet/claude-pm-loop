#!/usr/bin/env python3
"""Where did a /pm-loop run spend its tokens?

Reads one run's local Claude Code transcripts (the PM session plus every
subagent it dispatched) and prints price-weighted token use by stage and
org, plus review dispatches per PR round. Local files only; no network.

Units are input-token equivalents under relative price weights (WEIGHTS),
not dollars. The transcript format is Claude Code-internal, so this is a
best-effort diagnostic: unrecognized records are skipped, not fatal.

Usage:
  python3 scripts/cost-report.py                 # latest /pm-loop run of this repo
  python3 scripts/cost-report.py <session-id>    # a specific session of this repo
  python3 scripts/cost-report.py <path.jsonl>    # any transcript file
Options: --projects-dir DIR (default ~/.claude/projects), --project PATH (default cwd)
"""
from __future__ import annotations

import argparse
import glob
import json
import os
import re
import sys
from collections import defaultdict
from datetime import datetime

WEIGHTS = {"inp": 1.0, "cw": 1.25, "cr": 0.1, "out": 5.0}
STAGES = r"implement|address|review|rereview|adversarial|triage|plan|design"
DESC_RE = re.compile(r"^(" + STAGES + r")(?: #(\d+))?(?: r(\d+))?(?: (\S.*))?$", re.IGNORECASE)
REVIEW_STAGES = ("review", "rereview", "adversarial")
PM_RE = re.compile(r"<command-name>/pm-loop(?::pm-loop)?</command-name>")  # not /pm-loop-init


def parse_description(desc: str) -> tuple[str, int | None, int | None, str]:
    """Split a dispatch description `<stage>[ #<n>][ r<k>][ <org/lens>]`."""
    m = DESC_RE.match((desc or "").strip())
    if not m:
        return ("other", None, None, "-")
    stage, num, rnd, org = m.groups()
    return (stage.lower(), int(num) if num else None, int(rnd) if rnd else None, org or "-")


def _ts(value):
    try:
        return datetime.fromisoformat(value.replace("Z", "+00:00"))
    except (AttributeError, ValueError):
        return None


def load_usage(path: str) -> dict:
    """Sum one transcript's usage, de-duplicating assistant records by message id."""
    calls = {}
    first = last = None
    with open(path, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            try:
                rec = json.loads(line)
            except ValueError:
                continue
            if not isinstance(rec, dict):
                continue
            t = _ts(rec.get("timestamp"))
            if t:
                first = first if first and first <= t else t
                last = last if last and last >= t else t
            msg = rec.get("message")
            if rec.get("type") != "assistant" or not isinstance(msg, dict):
                continue
            usage = msg.get("usage")
            if isinstance(usage, dict):
                calls[msg.get("id") or rec.get("uuid") or len(calls)] = usage
    tok = {"inp": 0, "cw": 0, "cr": 0, "out": 0}
    ctx_total = 0
    for u in calls.values():
        inp = u.get("input_tokens") or 0
        cw = u.get("cache_creation_input_tokens") or 0
        cr = u.get("cache_read_input_tokens") or 0
        tok["inp"] += inp
        tok["cw"] += cw
        tok["cr"] += cr
        tok["out"] += u.get("output_tokens") or 0
        ctx_total += inp + cw + cr
    if not calls:
        print(f"warning: no usage records in {path} (transcript format changed?)", file=sys.stderr)
    return dict(
        tok,
        calls=len(calls),
        cost=sum(tok[k] * w for k, w in WEIGHTS.items()),
        avg_ctx=ctx_total / len(calls) if calls else 0.0,
        first=first,
        last=last,
    )


def _encode_project(path: str) -> str:
    return re.sub(r"[^A-Za-z0-9]", "-", os.path.abspath(path))


def _find_session(session, projects_dir, project):
    if session and (session.endswith(".jsonl") or os.sep in session):
        return session if os.path.isfile(session) else None
    proj_dir = os.path.join(projects_dir, _encode_project(project))
    if session:
        cand = os.path.join(proj_dir, session + ".jsonl")
        return cand if os.path.isfile(cand) else None
    found = []
    for path in glob.glob(os.path.join(proj_dir, "*.jsonl")):
        try:
            with open(path, encoding="utf-8", errors="replace") as fh:
                if PM_RE.search(fh.read()):
                    found.append((os.path.getmtime(path), path))
        except OSError:
            continue
    return max(found)[1] if found else None


def _subagents(session_path):
    base = session_path[: -len(".jsonl")] if session_path.endswith(".jsonl") else session_path
    out = []
    for jp in sorted(glob.glob(os.path.join(base, "subagents", "agent-*.jsonl"))):
        meta = {}
        try:
            with open(jp[: -len(".jsonl")] + ".meta.json", encoding="utf-8") as fh:
                meta = json.load(fh)
        except (OSError, ValueError):
            pass
        out.append((meta.get("description", "") if isinstance(meta, dict) else "", load_usage(jp)))
    return out


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description="Price-weighted token report for one /pm-loop run.")
    ap.add_argument("session", nargs="?", help="session id or transcript .jsonl path (default: latest /pm-loop run)")
    ap.add_argument("--projects-dir", default=os.path.expanduser("~/.claude/projects"))
    ap.add_argument("--project", default=os.getcwd())
    args = ap.parse_args(argv)

    path = _find_session(args.session, args.projects_dir, args.project)
    if not path:
        print("error: no /pm-loop session transcript found (pass a session id or a .jsonl path)", file=sys.stderr)
        return 2
    try:
        pm = load_usage(path)
        subs = _subagents(path)
    except OSError as exc:
        print(f"error: cannot read {path}: {exc}", file=sys.stderr)
        return 2

    total = pm["cost"] + sum(u["cost"] for _, u in subs) or 1.0
    wall = (pm["last"] - pm["first"]).total_seconds() / 3600 if pm["first"] and pm["last"] else 0.0
    print(f"pm-loop cost report: {path}")
    print(f"wall {wall:.1f}h | PM calls {pm['calls']} | PM share {pm['cost'] / total * 100:.0f}% "
          f"| subagents {len(subs)} | total {total / 1e6:.2f}M units")

    rows = defaultdict(lambda: {"n": 0, "cost": 0.0, "ctx": 0.0, "calls": 0})
    rounds = defaultdict(lambda: defaultdict(int))
    for desc, u in subs:
        stage, num, rnd, org = parse_description(desc)
        row = rows[(stage, org)]
        row["n"] += 1
        row["cost"] += u["cost"]
        row["ctx"] += u["avg_ctx"] * u["calls"]
        row["calls"] += u["calls"]
        if stage in REVIEW_STAGES and num is not None:
            rounds[num][rnd or 1] += 1

    print(f"{'stage':<12}{'org/lens':<12}{'n':>3}  share  avg-ctx")
    for (stage, org), row in sorted(rows.items(), key=lambda kv: -kv[1]["cost"]):
        avg_ctx = row["ctx"] / row["calls"] if row["calls"] else 0.0
        print(f"{stage:<12}{org[:11]:<12}{row['n']:>3}  {row['cost'] / total * 100:>4.0f}%  {avg_ctx / 1000:>5.0f}k")
    print("per item: review dispatches by round")
    for num in sorted(rounds):
        cells = " ".join(f"r{k}:{v}" for k, v in sorted(rounds[num].items()))
        print(f"#{str(num):<5} {cells}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
