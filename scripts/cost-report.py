#!/usr/bin/env python3
"""Where did a /pm-loop run spend its tokens?

Reads one run's local Claude Code transcripts (the PM session plus every
subagent it dispatched) and prints: active vs idle wall time, context
compactions per agent type, price-weighted token use and wall time by stage
and org, review dispatches per PR round, and each PR's own busy time, rounds
and round-1 verdicts. Local files only; no network.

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
import statistics
import sys
from collections import defaultdict
from datetime import datetime

WEIGHTS = {"inp": 1.0, "cw": 1.25, "cr": 0.1, "out": 5.0}
STAGES = r"implement|address|review|rereview|adversarial|triage|plan|design|memo"
DESC_RE = re.compile(r"^(" + STAGES + r")(?: #(\d+))?(?: r(\d+))?(?: (\S.*))?$", re.IGNORECASE)
REVIEW_STAGES = ("review", "rereview", "adversarial")
PM_RE = re.compile(r"<command-name>/pm-loop(?::pm-loop)?</command-name>")  # not /pm-loop-init
IDLE_GAP_S = 600  # a longer silence between records counts as idle
COMPACTION_MARK = "continued from a previous conversation that ran out of context"
VERDICT_RE = re.compile(
    r"\*\*Verdict:\*\*\s*(?:(clean)\b|changes-requested\s*\(\d+\):\s*"
    r"(\d+) blockers?,\s*(\d+) majors?,\s*(\d+) minors?,\s*(\d+) nits?)"
)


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


def parse_verdict(text: str) -> tuple[int, int, int, int] | None:
    """Last review verdict in `text` as (blocker, major, minor, nit), or None."""
    found = None
    for m in VERDICT_RE.finditer(text):
        found = (0, 0, 0, 0) if m.group(1) else tuple(int(g) for g in m.groups()[1:])
    return found


def active_intervals(times: list[float], gap: float = IDLE_GAP_S) -> list[tuple[float, float]]:
    return [(a, b) for a, b in zip(times, times[1:]) if b - a < gap]


def union_seconds(intervals: list[tuple[float, float]]) -> float:
    total, end = 0.0, float("-inf")
    for a, b in sorted(intervals):
        total += max(0.0, b - max(a, end))
        end = max(end, b)
    return total


def load_usage(path: str) -> dict:
    """Sum one transcript's usage, de-duplicating assistant records by message id."""
    calls = {}
    first = last = loop_start = None
    times = []
    compactions = 0
    pr_created = verdict = None
    pr_create_ids = set()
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
                times.append(t.timestamp())
            msg = rec.get("message")
            if not isinstance(msg, dict):
                continue
            content = msg.get("content")
            if isinstance(content, str):
                content = [{"type": "text", "text": content}]
            blocks = [b for b in content if isinstance(b, dict)] if isinstance(content, list) else []
            text = "\n".join(str(b.get("text") or "") for b in blocks if b.get("type") == "text")
            if rec.get("type") == "user":
                compactions += COMPACTION_MARK in text[:400]
                if loop_start is None and t and PM_RE.search(text):
                    loop_start = t
                for b in blocks:
                    if pr_created is None and b.get("type") == "tool_result" and b.get("tool_use_id") in pr_create_ids:
                        url = re.search(r"/pull/(\d+)", json.dumps(b.get("content")))
                        pr_created = int(url.group(1)) if url else None
            if rec.get("type") != "assistant":
                continue
            verdict = parse_verdict(text) or verdict
            for b in blocks:
                if b.get("type") == "tool_use" and b.get("name") == "SubagentHandback":  # how most agents return
                    verdict = parse_verdict(json.dumps(b.get("input"), ensure_ascii=False)) or verdict
                if b.get("type") == "tool_use" and "gh pr create" in json.dumps(b.get("input")):
                    pr_create_ids.add(b.get("id"))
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
        loop_start=loop_start,
        times=sorted(times),
        compactions=compactions,
        pr_created=pr_created,
        verdict=verdict,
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
        meta = meta if isinstance(meta, dict) else {}
        agent_type = str(meta.get("agentType") or "agent").split(":")[-1]
        out.append((meta.get("description", ""), agent_type, load_usage(jp)))
    return out


def _rereviews_off_by_one(parsed) -> set:
    """PRs whose re-reviews carry the address round's number (r1) instead of their own (r2)."""
    return {num for stage, num, rnd, org in parsed
            if stage == "rereview" and (rnd or 1) == 1 and not _is_base_update(org)}


def _is_base_update(org) -> bool:
    """`address #<pr> update` / `rereview #<pr> update <org>`: merging the base in is not a round."""
    return org.lower().split()[:1] == ["update"]


def _review_round(stage, num, rnd, off_by_one) -> int:
    return (rnd or 1) + (stage == "rereview" and num in off_by_one)


def _print_time(pm, subs):
    # a session may hold other work before /pm-loop was typed; that is not the run's time
    since = pm["loop_start"].timestamp() if pm["loop_start"] else float("-inf")
    pm_times = [t for t in pm["times"] if t >= since]
    sub_times = [[t for t in u["times"] if t >= since] for _, _, u in subs]
    agents = [iv for times in sub_times for iv in active_intervals(times)]
    everyone = agents + active_intervals(pm_times)
    stamps = pm_times + [t for times in sub_times for t in times]
    span = max(stamps) - min(stamps) if stamps else 0.0
    active = union_seconds(everyone)
    # idle while a dispatched agent hadn't finished: usually the computer slept, not a human being waited for
    in_flight = [(times[0], times[-1]) for times in sub_times if times]
    mid_task = union_seconds(everyone + in_flight) - active
    print(f"time: active {active / 3600:.1f}h | idle {max(0.0, span - active) / 3600:.1f}h (mid-task {mid_task / 3600:.1f}h) "
          f"| PM alone {(active - union_seconds(agents)) / 3600:.1f}h")


def _print_compactions(pm, subs):
    counts = defaultdict(int)
    counts["pm"] = pm["compactions"]
    for _, agent_type, u in subs:
        counts[agent_type] += u["compactions"]
    print("compactions: " + (", ".join(f"{k} {n}" for k, n in sorted(counts.items()) if n) or "none"))


def _print_per_pr(subs):
    parsed = [(parse_description(desc), u) for desc, _, u in subs]
    issue_to_pr = {num: u["pr_created"] for (stage, num, _, _), u in parsed
                   if stage == "implement" and num is not None and u["pr_created"]}
    off_by_one = _rereviews_off_by_one(p for p, _ in parsed)
    prs = defaultdict(lambda: {"iv": [], "rounds": 0, "address": 0, "r1": None})
    for (stage, num, rnd, org), u in parsed:
        pr = u["pr_created"] or (issue_to_pr.get(num, num) if stage in ("memo", "implement", "design") else num)
        if pr is None:
            continue
        row = prs[pr]
        row["iv"] += active_intervals(u["times"])
        if stage in REVIEW_STAGES and not _is_base_update(org):
            row["rounds"] = max(row["rounds"], _review_round(stage, num, rnd, off_by_one))
        if stage == "address" and not _is_base_update(org):
            row["address"] += 1
        if stage == "review" and (rnd or 1) == 1 and u["verdict"]:
            row["r1"] = [a + b for a, b in zip(row["r1"] or (0, 0, 0, 0), u["verdict"])]
    print("per PR: own busy, rounds, address, round-1 verdicts (b/M/m/n)")
    busy = []
    for pr in sorted(n for n, row in prs.items() if row["rounds"]):
        row = prs[pr]
        busy.append(union_seconds(row["iv"]) / 3600)
        r1 = "/".join(map(str, row["r1"])) if row["r1"] else "-"
        print(f"#{pr:<5} {busy[-1]:>4.1f}h  rounds {row['rounds']}  address {row['address']}  r1 {r1}")
    if busy:
        print(f"per-PR own busy: median {statistics.median(busy):.1f}h mean {statistics.mean(busy):.1f}h over {len(busy)} PRs")
    else:
        print("per-PR own busy: none")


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

    total = pm["cost"] + sum(u["cost"] for _, _, u in subs) or 1.0
    start = pm["loop_start"] or pm["first"]
    wall = (pm["last"] - start).total_seconds() / 3600 if start and pm["last"] else 0.0
    print(f"pm-loop cost report: {path}")
    print(f"wall {wall:.1f}h | PM calls {pm['calls']} | PM share {pm['cost'] / total * 100:.0f}% "
          f"| subagents {len(subs)} | total {total / 1e6:.2f}M units")

    _print_time(pm, subs)
    _print_compactions(pm, subs)

    rows = defaultdict(lambda: {"n": 0, "cost": 0.0, "ctx": 0.0, "calls": 0, "iv": []})
    rounds = defaultdict(lambda: defaultdict(int))
    off_by_one = _rereviews_off_by_one(parse_description(desc) for desc, _, _ in subs)
    for desc, _, u in subs:
        stage, num, rnd, org = parse_description(desc)
        row = rows[(stage, org)]
        row["n"] += 1
        row["cost"] += u["cost"]
        row["ctx"] += u["avg_ctx"] * u["calls"]
        row["calls"] += u["calls"]
        row["iv"] += active_intervals(u["times"])
        if stage in REVIEW_STAGES and num is not None:
            key = "update" if _is_base_update(org) else f"r{_review_round(stage, num, rnd, off_by_one)}"
            rounds[num][key] += 1

    print(f"{'stage':<12}{'org/lens':<12}{'n':>3}  share  avg-ctx   wall")
    for (stage, org), row in sorted(rows.items(), key=lambda kv: -kv[1]["cost"]):
        avg_ctx = row["ctx"] / row["calls"] if row["calls"] else 0.0
        print(f"{stage:<12}{org[:11]:<12}{row['n']:>3}  {row['cost'] / total * 100:>4.0f}%  {avg_ctx / 1000:>5.0f}k  "
              f"{union_seconds(row['iv']) / 3600:>5.1f}h")
    print("per item: review dispatches by round")
    for num in sorted(rounds):
        cells = " ".join(f"{k}:{v}" for k, v in sorted(rounds[num].items()))
        print(f"#{str(num):<5} {cells}")
    _print_per_pr(subs)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
