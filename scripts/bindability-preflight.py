#!/usr/bin/env python3
"""Bindability preflight (docs/14 §6, P1-P3).

Report, before a proof obligation is scheduled:
  * P1: the operation inventory of the kernel (SSA ops + statement heads,
        func.def/func.call names), with counts;
  * P2: the index-provenance red flags (every index.cast, buffer.view with a
        non-zero/pinned offset, and any load feeding an index) -- reported by
        line number, not judged;
  * P3: the task geometry against the Reader's bounded profile
        (grid*block <= 256, size <= 4096 cells/buffer);
  * the pinned Reader's exact JSON outcome, by running it (the only
        "bindable" answer).

Usage:
  python3 scripts/bindability-preflight.py <kernel.loom> <task.json>

Exit 0 only when the Reader says translated; 1 on refusal/mismatch; 2 on a
missing or unreadable input. This script never edits the kernel or the task.
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "python"))

import wavetheorem.intake as intake  # noqa: E402

SSA_OP = re.compile(r"=\s*(?P<op>[A-Za-z_][\w.]*)\b")
STMT_HEAD = re.compile(r"^\s*(?P<head>scf\.[A-Za-z_][\w.]*|view\.(?:store|load)|kernel\.return|func\.return)\b")
FUNC_DEF = re.compile(r"func\.def\s+(?:inline\s+)?@(?P<name>[A-Za-z_]\w*)")
FUNC_CALL = re.compile(r"@(?P<name>[A-Za-z_]\w*)")
CAST = re.compile(r"index\.cast\s+%(?P<src>[A-Za-z_]\w*)")
VIEW = re.compile(r"buffer\.view\s+%(?P<buf>[A-Za-z_]\w*)\[(?P<off>[^\]]*)\]")


def inventory(text: str) -> dict:
    ops: Counter[str] = Counter()
    funcs: list[str] = []
    calls: Counter[str] = Counter()
    casts: list[dict] = []
    views: list[dict] = []
    for n, line in enumerate(text.splitlines(), 1):
        code = line.split("//", 1)[0]
        m = SSA_OP.search(code)
        if m:
            ops[m.group("op")] += 1
        m = STMT_HEAD.search(code)
        if m:
            ops[m.group("head")] += 1
        m = FUNC_DEF.search(code)
        if m:
            funcs.append(m.group("name"))
        for m in FUNC_CALL.finditer(code):
            calls[m.group("name")] += 1
        m = CAST.search(code)
        if m:
            casts.append({"line": n, "source": m.group("src"), "text": line.strip()})
        m = VIEW.search(code)
        if m:
            views.append({"line": n, "buffer": m.group("buf"), "offset": m.group("off").strip()})
    return {
        "ops": dict(sorted(ops.items())),
        "func_defs": funcs,
        "call_names": dict(sorted(calls.items())),
        "index_casts": casts,
        "buffer_views": views,
    }


def geometry(task_path: Path) -> dict:
    try:
        task = json.loads(task_path.read_text())
    except (OSError, ValueError) as e:
        return {"error": f"task unreadable: {e}"}
    launch = task.get("launch") or {}
    grid = launch.get("grid")
    block = launch.get("block")
    out: dict = {"grid": grid, "block": block, "limits": {"threads": 256, "cells_per_buffer": 4096}}
    if isinstance(grid, int) and isinstance(block, int):
        threads = grid * block
        out["threads"] = threads
        out["threads_ok"] = threads <= 256
    bufs = []
    for b in task.get("buffers", []):
        shape = b.get("shape") or []
        size = 1
        for d in shape:
            if isinstance(d, int) and d > 0:
                size *= d
            else:
                size = None
                break
        rec = {"name": b.get("name"), "shape": shape, "cells": size}
        if size is not None:
            rec["cells_ok"] = size <= 4096
        bufs.append(rec)
    out["buffers"] = bufs
    out["capacity_ok"] = bool(out.get("threads_ok")) and all(b.get("cells_ok", False) for b in bufs)
    return out


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Bindability preflight (docs/14 §6)")
    ap.add_argument("kernel", type=Path)
    ap.add_argument("task", type=Path)
    ap.add_argument("--out", type=Path, default=None)
    args = ap.parse_args(argv)
    if not args.kernel.is_file():
        print(f"kernel missing: {args.kernel}", file=sys.stderr)
        return 2
    if not args.task.is_file():
        print(f"task missing: {args.task}", file=sys.stderr)
        return 2
    try:
        text = args.kernel.read_text()
    except OSError as e:
        print(f"kernel unreadable: {e}", file=sys.stderr)
        return 2

    report = {
        "kernel": str(args.kernel),
        "task": str(args.task),
        "inventory": inventory(text),
        "geometry": geometry(args.task),
        "reader": intake.run_reader(args.kernel, args.task),
    }
    if args.out:
        args.out.parent.mkdir(parents=True, exist_ok=True)
        args.out.write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report, indent=2))
    outcome = report["reader"].get("outcome")
    if outcome == "translated":
        return 0
    if outcome == "unavailable":
        return 2
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
