#!/usr/bin/env python3
"""Lane ledger and cohort planner for subagent dispatch.

Why this exists
---------------
Dispatches were being chosen by topic, so a 20-minute lane and a 10-hour lane
landed in the same pair: the short one finished, the orchestrator idled, and the
long one held the only GPU.  The measurable shape of that is in the session
logs (median lane 0.32 h, a handful over 5 h), and the fix is to dispatch
cohorts matched on (a) resource class and (b) expected end time, never pairs.

Resource classes
----------------
  CARD  a window on [strix-host]'s GPU.  Exactly one, always serial: a second
        loom-serve on a held device exits 1, so two long card lanes are not a
        scheduling choice, they are an impossibility.
  CPU   compile, disassemble, emulator runs, gate checks, static analysis.
  SIM   rocjitsu / L1 chains: CPU-bound, shares cores with CPU.
  READ  long-context reading (deepseek flash), 1M ctx, no local resource.

The rule the planner enforces
-----------------------------
  * at most one CARD lane per cohort;
  * the cohort's wall clock is the CARD lane's expected hours when a card lane
    is present, otherwise the longest lane's;
  * every other lane is sized to that clock (ratio floor, default 0.5x), so a
    30-minute auditor is not dispatched beside a 6-hour window;
  * a card lane expected over --chunk-hours must declare stages (>=2), because
    an unbroken multi-hour burst cannot yield the device.

Usage
-----
  lane-ledger.py add --class CARD --model [llm-host] --planned 6.0 --actual 6.4 \
      --outcome ship --note "bf cap16 soak"
  lane-ledger.py plan --card-hours 6 --chunk-hours 2
  lane-ledger.py stats

The ledger is JSONL, append-only, under $LANE_LEDGER (default
~/[agent-config]/lane-ledger.jsonl) so it outlives any one repository.
"""
from __future__ import annotations

import argparse
import json
import os
import statistics as stats
import sys
from pathlib import Path

LEDGER = Path(os.environ.get("LANE_LEDGER", Path.home() / "[agent-config]/lane-ledger.jsonl"))

CLASSES = ("CARD", "CPU", "SIM", "READ")

# Capacity from the fleet table in APPEND_SYSTEM.md.  Kept here so the planner
# refuses an over-subscribed cohort instead of a human remembering the limits.
SLOTS = {
    "qwen4": 2,            # [gpu-host] card 0, radiance, :8081
    "[llm-host]": 2,         # vLLM, 4 batched slots but the dispatch rule is 2
    "[local-ai-service]": 2,          # :8731
    "inkling": 2,          # [gpu-host] card 1, :8402 -- production KV rows, never during a window
    "deepseek-flash": 2,
    "deepseek-pro": 2,
    "qwen4-max": 1,        # architect lane, read-only, one pass at a time
}

# A lane whose report would be read by the orchestrator; kept for the cohort
# count check, since my context is the real ceiling on breadth.
MAX_COHORT = 6


def die(msg: str, code: int = 2) -> None:
    print(f"lane-ledger: {msg}", file=sys.stderr)
    raise SystemExit(code)


def cmd_add(a: argparse.Namespace) -> int:
    if a.lane_class not in CLASSES:
        die(f"unknown class {a.lane_class!r}; expected one of {', '.join(CLASSES)}")
    if a.planned <= 0:
        die("--planned must be > 0")
    if a.actual is not None and a.actual < 0:
        die("--actual must be >= 0")
    if a.stages is not None and a.stages < 1:
        die("--stages must be >= 1")
    row = {
        "id": a.id,
        "ts": a.ts,
        "class": a.lane_class,
        "model": a.model,
        "host": a.host,
        "planned_h": round(a.planned, 3),
        "actual_h": None if a.actual is None else round(a.actual, 3),
        "stages": a.stages,
        "outcome": a.outcome,
        "note": a.note,
    }
    LEDGER.parent.mkdir(parents=True, exist_ok=True)
    with LEDGER.open("a") as f:
        f.write(json.dumps(row, sort_keys=True) + "\n")
    print(f"lane-ledger: appended {row['id']} ({row['class']}, planned {row['planned_h']}h)")
    return 0


def load() -> list[dict]:
    if not LEDGER.exists():
        return []
    rows = []
    for line in LEDGER.read_text().splitlines():
        line = line.strip()
        if not line:
            continue
        try:
            rows.append(json.loads(line))
        except json.JSONDecodeError:
            die(f"corrupt ledger line: {line[:80]}")
    return rows


def cmd_stats(a: argparse.Namespace) -> int:
    rows = load()
    if not rows:
        print(f"lane-ledger: no rows yet ({LEDGER})")
        print("  priors start empty on purpose: a guessed median is worse than none.")
        return 0
    print(f"  ledger: {LEDGER}  ({len(rows)} rows)")
    hdr = f"  {'class':6}{'n':>4}{'median plan':>13}{'median act':>12}{'bias':>9}   outcomes"
    print(hdr)
    for cls in CLASSES:
        sel = [r for r in rows if r["class"] == cls]
        if not sel:
            continue
        plans = [r["planned_h"] for r in sel]
        acts = [r["actual_h"] for r in sel if r.get("actual_h") is not None]
        med_p = stats.median(plans)
        if acts:
            med_a = stats.median(acts)
            bias = (med_a / med_p - 1.0) * 100 if med_p else float("nan")
            bias_s = f"{bias:+.0f}%"
            med_a_s = f"{med_a:.2f}h"
        else:
            med_a_s, bias_s = "-", "-"
        outs = {}
        for r in sel:
            outs[r.get("outcome") or "?"] = outs.get(r.get("outcome") or "?", 0) + 1
        print(f"  {cls:6}{len(sel):>4}{med_p:>12.2f}h{med_a_s:>12}{bias_s:>9}   "
              + ", ".join(f"{k}={v}" for k, v in sorted(outs.items())))
    return 0


def cmd_plan(a: argparse.Namespace) -> int:
    rows = load()
    # Priors: measured medians where we have them, otherwise the caller's number.
    priors: dict[str, float] = {}
    for cls in CLASSES:
        acts = [r["actual_h"] for r in rows if r["class"] == cls and r.get("actual_h") is not None]
        if acts:
            priors[cls] = stats.median(acts)

    if a.card_hours:
        clock = a.card_hours
        if a.chunk_hours and a.card_hours > a.chunk_hours:
            stages = int(-(-a.card_hours // a.chunk_hours))  # ceil
        else:
            stages = 1
    else:
        clock = max(priors.values()) if priors else 2.0
        stages = 1

    if (a.card_hours and a.chunk_hours and stages < 2
            and a.card_hours > a.chunk_hours):
        die(f"a {a.card_hours:.1f}h card window needs stages; got {stages}")

    floor = clock * a.floor_ratio
    # Proposed cohort: card lane alone in its class, then CPU/SIM/READ fillers.
    cohort = []
    if a.card_hours:
        cohort.append(("CARD", "[llm-host]", clock, a.card_hours))
    fillers = a.fill
    for cls, model, hours in fillers:
        if cls not in ("CPU", "SIM", "READ"):
            die(f"filler class {cls!r} must be CPU, SIM or READ -- CARD is serial")
        if hours < floor:
            die(f"{cls} lane sized {hours:.2f}h is under the {floor:.2f}h floor: "
                "it would finish while the card lane runs")
        cohort.append((cls, model, hours, hours))

    counts: dict[str, int] = {}
    for cls, model, hours, _ in cohort:
        if model in SLOTS:
            counts[model] = counts.get(model, 0) + 1
            if counts[model] > SLOTS[model]:
                die(f"{model} would run {counts[model]} lanes, capacity is {SLOTS[model]}")
    if len(cohort) > MAX_COHORT:
        die(f"cohort of {len(cohort)} exceeds {MAX_COHORT}: report-reading is the binding constraint")

    print(f"  cohort clock: {clock:.2f}h  (source: {'card window' if a.card_hours else 'longest prior'})")
    print(f"  other lanes must be sized >= {floor:.2f}h ({a.floor_ratio:.0%} of clock) or be omitted")
    if stages >= 2:
        print(f"  card lane stages: {stages} x {clock / stages:.2f}h, each with a restore point")
    else:
        print(f"  card lane stages: 1 (unbroken) -- acceptable only under {a.chunk_hours or 2:.1f}h")
    print(f"\n  {'class':6}{'model':16}{'hours':>7}{'ends':>8}")
    for cls, model, hours, _ in cohort:
        print(f"  {cls:6}{model:16}{hours:>7.2f}{clock:>8.2f}")
    total = sum(1 for _ in cohort)
    print(f"\n  {total} lane(s), all ending at {clock:.2f}h; the card lane is the only serial one.")
    return 0


def main(argv: list[str]) -> int:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)

    ap = sub.add_parser("add", help="append one lane record")
    ap.add_argument("--id", required=True)
    ap.add_argument("--class", dest="lane_class", required=True, choices=CLASSES)
    ap.add_argument("--model", required=True)
    ap.add_argument("--host", default="")
    ap.add_argument("--planned", type=float, required=True, help="expected hours")
    ap.add_argument("--actual", type=float, default=None, help="measured hours, when known")
    ap.add_argument("--stages", type=int, default=None, help="card-window stages")
    ap.add_argument("--outcome", default="")
    ap.add_argument("--note", default="")
    ap.add_argument("--ts", default="")
    ap.set_defaults(func=cmd_add)

    sp = sub.add_parser("stats", help="planned vs actual per class")
    sp.set_defaults(func=cmd_stats)

    pp = sub.add_parser("plan", help="propose a cohort")
    pp.add_argument("--card-hours", type=float, default=None)
    pp.add_argument("--chunk-hours", type=float, default=2.0)
    pp.add_argument("--floor-ratio", type=float, default=0.5)
    pp.add_argument("--fill", nargs=3, action="append", metavar=("CLASS", "MODEL", "HOURS"),
                    type=lambda s: s, default=[])
    pp.set_defaults(func=cmd_plan)

    a = p.parse_args(argv)
    if a.cmd == "plan":
        a.fill = [(c, m, float(h)) for c, m, h in a.fill]
    return a.func(a)


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
