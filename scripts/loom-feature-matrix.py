#!/usr/bin/env python3
"""loom-feature-matrix.py — which features exist in which Loom program, counted.

Why this exists
---------------
2026-12-06: a brief asserted that "the fork uses `fp8_e4m3_encode_rne`", an agent found zero
occurrences in any *program* and reported the premise refuted, and the note went into AGENTS.md as
"neither program has such a symbol". Both were partly right and the disagreement cost a lane a turn:
`fp8_e4m3_encode_rne` is a **Python oracle** in the L1 harness
(`loom-optimized:tools/c2/apu-l1-harness-20261206/work/gen_inputs.py`), while the
device side converts with `vector.fptrunc` in every program. A feature lives in a *program*, a
*generator*, or a *harness*, and a claim that does not say which is not a fact.

This tool answers the mechanical half: for a set of programs (plus each one's storage), count the
markers that distinguish them. The narrative half -- what each marker means and where the semantics
are verified -- belongs in the document that quotes this table.

Usage
-----
  loom-feature-matrix.py --out docs/FEATURE-MATRIX.md   P1.loom:P1.storage "label" ...
  loom-feature-matrix.py --check docs/FEATURE-MATRIX.md ...   # fail on drift
  loom-feature-matrix.py --selftest

Program arguments are `PROGRAM[:STORAGE]` pairs; the label is the next positional argument after each
pair, or defaults to the file name.
"""
from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

# (label, regex, what a hit means). Ordered as the columns of the table.
MARKERS: list[tuple[str, str, str]] = [
    # Kernel/function markers are DEF-ANCHORED: matching the bare symbol counts call sites too,
    # which made "swa" 2 in one program and 81 in another. Element-type and constant markers are
    # plain substring counts, with no word boundary -- the type appears as `xf8E4M3`, where \b
    # does not fire between `x` and `f`.
    ("f8E4M3 views", r"f8E4M3", "the fp8 KV element type appears at all"),
    ("vector.fptrunc", r"vector\.fptrunc", "device-side conversion to the KV element type"),
    ("kv_offset8", r"kernel\.def[^\n]*@g_kv_offset8\b|func\.def[^\n]*@g_kv_offset8\b", "the 1024 B/plane address helper (fp8 stride)"),
    ("g_kv_offset (shared)", r"func\.def[^\n]*@g_kv_offset\b", "one address helper used by every reader"),
    ("far", r"kernel\.def[^\n]*@g_ink_attention_flash2_far\b", "separate far/near prefill kernel"),
    ("swa", r"kernel\.def[^\n]*@g_ink_attention_flash2_swa\b", "sliding-window prefill kernel"),
    ("ts2", r"kernel\.def[^\n]*@g_ink_attention_flash2_ts2\b", "two-token-in-tile prefill kernel"),
    ("partial", r"kernel\.def[^\n]*@g_ink_attention_flash2_partial\b", "partial-tile kernel"),
    ("attn_split_span_q1", r"kernel\.def[^\n]*@g_ink_attn_split_span_q1\b", "span reader fusing 1 query token"),
    ("attn_split_span_q2", r"kernel\.def[^\n]*@g_ink_attn_split_span_q2\b", "span reader fusing 2 query tokens"),
    ("attn_split_span_q4", r"kernel\.def[^\n]*@g_ink_attn_split_span_q4\b", "span reader fusing 4 query tokens"),
    ("attn_split_l1", r"kernel\.def[^\n]*@g_ink_attn_split_span_l1\b", "our LDS-staged span reader"),
    ("drafter kernels", r"kernel\.def[^\n]*@g_dsp_", "in-model draft head kernels"),
    ("rdna4 twins", r"rdna4", "gfx1201-specialised variants (any position)"),
    ("pool bound 2^22 (64 GiB)", r"4194304", "the conservative positions bound we raised"),
    ("pool bound 2^31-64", r"2147483584", "the permissive bound the reference uses"),
    ("sconv fusion", r"kernel\.def[^\n]*@g_ink_sconvt?_stat", "short-conv fused kernels"),
    ("q8 GEMM store", r"kernel\.def[^\n]*@g_gemm_q8_0_store_m256\b", "the quantised GEMM store kernel"),
]

STRIDE_RX = re.compile(r"kv_position_bytes\s*=\s*scalar\.constant\s+(\d+)")


def scan(program: Path, storage: Path | None) -> dict:
    text = program.read_text(errors="replace")
    row = {"program": str(program), "bytes": len(program.read_bytes()),
           "lines": text.count("\n") + 1,
           "sha256": __import__("hashlib").sha256(program.read_bytes()).hexdigest()}
    for label, rx, _ in MARKERS:
        row[label] = len(re.findall(rx, text))
    stride = None
    if storage and storage.exists():
        m = STRIDE_RX.search(storage.read_text(errors="replace"))
        stride = int(m.group(1)) if m else None
    row["kv stride (B/pos)"] = stride if stride is not None else "?"
    row["kv bytes/token (16 planes)"] = (stride * 16) if stride else "?"
    return row


def render(rows: list[dict]) -> str:
    cols = ["label", "lines", "kv stride (B/pos)", "kv bytes/token (16 planes)"] + [m[0] for m in MARKERS]
    head = "| " + " | ".join(cols) + " |"
    sep = "|" + "|".join("---" for _ in cols) + "|"
    body = []
    for r in rows:
        body.append("| " + " | ".join(str(r.get(c, "")) for c in cols) + " |")
    legend = "\n".join(f"- **{label}** — {why}" for label, _, why in MARKERS)
    return (head + "\n" + sep + "\n" + "\n".join(body) + "\n\n" + legend + "\n")


def selftest() -> int:
    import tempfile
    d = Path(tempfile.mkdtemp(prefix="lfm-selftest-"))
    prog = d / "p.loom"
    prog.write_text('kernel.def export("g_ink_attn_split_span_q2") @g_ink_attn_split_span_q2(%t: index) {\n'
                    '  %v = vector.fptrunc %x : vector<4xf16> to vector<4xf8E4M3>\n}\n'
                    'func.def inline @g_kv_offset8(%a: index) -> (offset) {\n  %o = index.muli %a, %b : index\n}\n')
    stor = d / "p.storage.loom"
    stor.write_text("%kv_position_bytes = scalar.constant 1024 : i64\n")
    r = scan(prog, stor)
    checks = [
        ("f8E4M3 views == 1", r["f8E4M3 views"] == 1, r["f8E4M3 views"]),
        ("fptrunc == 1", r["vector.fptrunc"] == 1, r["vector.fptrunc"]),
        ("q2 def present, q4 def absent", r["attn_split_span_q2"] == 1 and r["attn_split_span_q4"] == 0, None),
        ("kv stride parsed == 1024", r["kv stride (B/pos)"] == 1024, r["kv stride (B/pos)"]),
        ("kv bytes/token == 16384", r["kv bytes/token (16 planes)"] == 16384, r["kv bytes/token (16 planes)"]),
        ("missing storage yields '?'", scan(prog, None)["kv stride (B/pos)"] == "?", None),
    ]
    bad = 0
    for name, ok, detail in checks:
        print(f"  {'PASS' if ok else 'FAIL'}  {name}" + ("" if ok or detail is None else f" -> {detail}"))
        bad += 0 if ok else 1
    print("  selftest:", "PASS" if bad == 0 else f"FAIL ({bad})")
    return 0 if bad == 0 else 1


def main(argv: list[str]) -> int:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("items", nargs="*", help="PROGRAM[:STORAGE] LABEL pairs")
    p.add_argument("--out", metavar="PATH")
    p.add_argument("--check", metavar="PATH")
    p.add_argument("--selftest", action="store_true")
    a = p.parse_args(argv)
    if a.selftest:
        return selftest()
    pairs, i = [], 0
    while i < len(a.items):
        spec = a.items[i]
        label = a.items[i + 1] if i + 1 < len(a.items) and ":" not in a.items[i + 1] or \
            (i + 1 < len(a.items) and a.items[i + 1].count("/") == 0) else spec
        prog, _, stor = spec.partition(":")
        pairs.append((label, Path(prog), Path(stor) if stor else None))
        i += 2 if label != spec else 1
    if not pairs:
        p.error("no programs given (or --selftest)")
    rows = []
    for label, prog, stor in pairs:
        if not prog.exists():
            print(f"loom-feature-matrix: {prog} does not exist", file=sys.stderr)
            return 2
        r = scan(prog, stor)
        r["label"] = label
        rows.append(r)
    text = render(rows)
    if a.check:
        committed = Path(a.check)
        if not committed.exists():
            print(f"loom-feature-matrix: {committed} does not exist", file=sys.stderr)
            return 2
        if text not in committed.read_text():
            print("loom-feature-matrix: DRIFT — the committed table no longer matches the programs",
                  file=sys.stderr)
            return 1
        print("loom-feature-matrix: table matches the programs")
        return 0
    if a.out:
        Path(a.out).write_text(text)
        print(f"loom-feature-matrix: wrote {a.out}")
    else:
        print(text)
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
