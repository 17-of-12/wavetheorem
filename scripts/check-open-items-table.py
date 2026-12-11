#!/usr/bin/env python3
"""Structural check on docs/50-OPEN-ITEMS.md: every row is a row.

Why this exists. Twice on 2026-12-10/11 a row was appended to this file without a
leading newline, so it became the tail of the previous row's line. The document still
rendered, the numbers were all still there, and every existing check passed: the
staleness gate resolves paths (and did), docs-index regenerates from front matter (and
did), and the CPU gate's own legs never parse this table. The only thing that noticed
was a human reading a diff.

The invariants enforced here are the ones a Markdown table actually needs:
  * a row marker `| N |` starts a line;
  * row numbers are unique;
  * a row has the same number of unescaped cells as the header above it (4 columns).
Numbering gaps are NOT a failure: rows are retired and merged, and the file documents
that. Gaps are printed so a reader can tell a retirement from a typo.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DOC = ROOT / "docs" / "50-OPEN-ITEMS.md"
ROW = re.compile(r"\|\s*(\d{1,3})\s*\|")
CELLS = re.compile(r"(?<!\\)\|")


def cells(line: str) -> int:
    return len(CELLS.split(line.strip())) - 2


def main() -> int:
    if not DOC.is_file():
        print(f"open-items-table SKIP: {DOC} is not in this tree")
        return 3
    lines = DOC.read_text().split("\n")
    fail = 0
    seen: dict[int, int] = {}
    header_cells: int | None = None

    sep = lambda l: (l.strip().startswith("|") and "---" in l
                     and set(l.strip()) <= set("|-: "))
    for i, line in enumerate(lines, 1):
        nxt = lines[i] if i < len(lines) else ""
        if sep(line):
            continue                      # a separator is not a row
        if sep(nxt):
            header_cells = cells(line)    # this line is ITS OWN table's header
            continue
        m = ROW.match(line)
        if m:
            n = int(m.group(1))
            if n in seen:
                print(f"FAIL open-items-table: row {n} appears twice (lines {seen[n]} and {i})")
                fail += 1
            seen[n] = i
        # a row number inside a line that does not start a row: the concatenation defect
        if not line.startswith("|"):
            for mm in ROW.finditer(line):
                print(f"FAIL open-items-table line {i}: row {mm.group(1)} does not start a line "
                      f"-- a row was appended without a newline")
                fail += 1
        if line.startswith("|") and line.strip().endswith("|"):
            if header_cells is not None and cells(line) != header_cells:
                print(f"FAIL open-items-table line {i}: {cells(line)} cells, header has {header_cells}")
                fail += 1

    nums = sorted(seen)
    gaps = [n for n in range(1, max(nums) + 1) if n not in seen] if nums else []
    print(f"open-items-table: {len(nums)} rows, unique, line-anchored"
          + (f"; numbering gaps (retired/merged): {gaps}" if gaps else ""))
    if fail:
        print(f"open-items-table: FAIL ({fail} structural defect(s))")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
