#!/usr/bin/env python3
"""fp4-pair-assume-honest.py — narrow the fp4 pair program's physical32 assumes to the
arena's honest bound (decision 2026-12-09-fp4-parameter-space, step 2).

THE CHANGE
----------
The pair program's two inline KV addressers each state

    %bounded_physical = scalar.assume %physical32 [range(%physical32, 0, 134217727)] : i32

— physical32 in [0, 2^27-1], a contract ~64x wider than the pair arena admits at the
deck's pool (the pre-patch sweep's deck-basis threshold is 2,097,152 for the kv region
and 1,048,576 for the draft region; the TOP-basis thresholds, which are the binding
ones for a literal bound, are 262,143 and 1,048,576). The honest bound is the largest
physical32 whose box sup stays in bounds — one below the top-basis refusal threshold:

  * @g_kv_offset8 (the 1,104 B pair record, kv region): 262,142.
    NOT 262,143: the readers still move 1,024 B e4m3 spans, and at the last record the
    V access sits at record_base + 528 with a 1,024 B width, so slot = pool-1 already
    overruns the arena end by 447 B (measured: last byte arena+975 at physical32
    262,143, plane 15). physical32 <= 262,142 is exactly the V-span boundary
    (slot <= pool-2), measured, not derived by hand alone - the sweep's box sup at
    262,142 is arena-16,689, in bounds.
  * @g_kv_offset (the 2,048 B/plane draft region): 1,048,575 = pool_draft/16 - 1
    (top-basis threshold 1,048,576 at both bases).

Everything else in the program is untouched: this is a two-literal change. The
residual over-promise (pool < the deck's pool, which no literal bound can track -
closing it needs a symbolic bound tied to %pool, which the sweep records as symbolic
and does not enumerate) is stated in the decision record, not fixed here.

FAIL-CLOSED
-----------
The script refuses (exit 1, named code) when:
  * the program's sha256 is not the pinned pair program (unless --expect-sha is given);
  * either addresser body does not contain EXACTLY one physical32 assume site with the
    literal 134,217,727, or the addresser's stride constant (1104 / 2048) is not the
    one expected (the addresser identification is structural, not by name alone);
  * any OTHER `assume %physical32 [range(..., 134217727)]` site exists outside the two
    addressers (an unexpected restatement would be silently missed otherwise).

SELFTEST (negative controls)
---------------------------
--selftest builds synthetic addresser bodies and requires: the honest two-site program
is accepted; a missing site, a doubled site, a wrong stride constant, and a stray
third site are each REFUSED with a named code. A patcher that cannot fail is not a
patcher.

USAGE
    fp4-pair-assume-honest.py [--program P] [--output OUT] [--expect-sha SHA|any]
    fp4-pair-assume-honest.py --selftest
"""

from __future__ import annotations

import argparse
import hashlib
import os
import re
import sys
from typing import List, Optional, Tuple

PINNED_PROGRAM = ("[project-home]/projects/loom-optimized/tools/c2/apu-kv-fp4b3-20261209/"
                  "work/out/llm.fp4b3-far2v.loom")
PINNED_SHA256 = "565b74dee4640d227a2b279c7b84ab27dde6261bc30d7517f8ec50194f451a85"

# The two addressers, in program order. (name, stride constant that identifies it,
# honest physical32 bound). The bound is top-basis-threshold - 1 from the pre-patch
# sweep record (scratch/sweep-pair-prepatch.json -> committed alongside the decision):
# kv top threshold 262,143; draft top threshold 1,048,576.
ADDRESSERS = (
    ("g_kv_offset", 2048, 1048575),
    ("g_kv_offset8", 1104, 262142),
)

OLD = "range(%physical32, 0, 134217727)"

RE_DEF = re.compile(r"^[ \t]*(?:func\.def|kernel\.def)[ \t]+.*@([A-Za-z0-9_.]+)")
RE_PHYS = re.compile(r"(?:index|scalar)\.assume\s+%physical32\s*\["
                     r"range\(\s*%physical32\s*,\s*0\s*,\s*134217727\s*\)\]")


class PatchRefusal(Exception):
    def __init__(self, code: str, message: str):
        super().__init__("%s: %s" % (code, message))
        self.code = code


def sha256_file(path: str) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def def_spans(lines: List[str]) -> List[Tuple[str, int, int]]:
    """(name, first_line, last_line) 1-indexed inclusive, for every def header.
    A span runs to the line before the next def header (or EOF)."""
    headers = []
    for i, line in enumerate(lines):
        m = RE_DEF.match(line)
        if m:
            headers.append((m.group(1), i + 1))
    spans = []
    for j, (name, start) in enumerate(headers):
        end = (headers[j + 1][1] - 1) if j + 1 < len(headers) else len(lines)
        spans.append((name, start, end))
    return spans


def patch_lines(lines: List[str]) -> Tuple[List[str], dict]:
    """Apply the two-site narrowing. Returns (new_lines, report). Raises PatchRefusal."""
    spans = def_spans(lines)
    by_name = {}
    for name, start, end in spans:
        by_name.setdefault(name, []).append((start, end))

    report = {"sites": []}
    out = list(lines)

    # 1. every physical32@134217727 site in the file must be inside one of the two
    #    addressers (a stray restatement elsewhere is a refusal, not a miss).
    addr_spans = {}
    for name, start, end in spans:
        if name in ("g_kv_offset", "g_kv_offset8"):
            addr_spans.setdefault(name, []).append((start, end))

    stray = []
    for i, line in enumerate(lines, 1):
        if RE_PHYS.search(line):
            inside = any(s <= i <= e for spans_ in addr_spans.values() for s, e in spans_)
            if not inside:
                stray.append(i)
    if stray:
        raise PatchRefusal("UNEXPECTED_PHYSICAL32_SITE",
                           "physical32@134217727 assume outside the two addressers: %s"
                           % ", ".join(str(n) for n in stray))

    # 2. per addresser: exactly one site, and the addresser carries its stride constant.
    for name, stride, bound in ADDRESSERS:
        spans_ = addr_spans.get(name) or []
        if len(spans_) != 1:
            raise PatchRefusal("ADDRESSER_NOT_FOUND",
                               "expected exactly one @%s body, found %d" % (name, len(spans_)))
        start, end = spans_[0]
        body = lines[start - 1:end]
        if not any(re.search(r"index\.constant\s+%s\b" % stride, b) for b in body):
            raise PatchRefusal("STRIDE_CONSTANT_MISSING",
                               "@%s body (lines %d-%d) carries no %d B stride constant - "
                               "this is not the addresser the bound was measured on"
                               % (name, start, end, stride))
        hits = [j for j, b in enumerate(body) if RE_PHYS.search(b)]
        if len(hits) != 1:
            raise PatchRefusal("SITE_COUNT",
                               "@%s body: expected exactly 1 physical32@134217727 site, "
                               "found %d" % (name, len(hits)))
        j = hits[0]
        body[j] = body[j].replace("134217727", str(bound))
        out[start - 1:end] = body
        report["sites"].append({"addresser": name, "line": start + j, "stride": stride,
                                "bound": bound})

    # 3. the file must now carry no physical32@134217727 site at all.
    left = [i for i, line in enumerate(out, 1) if RE_PHYS.search(line)]
    if left:
        raise PatchRefusal("RESIDUAL_SITE", "unpatched physical32@134217727 remains: %s"
                           % ", ".join(str(n) for n in left))
    return out, report


def run(program: str, output: str, expect_sha: str) -> int:
    if not os.path.isfile(program):
        print("fp4-pair-assume-honest.py: program does not exist: %s" % program,
              file=sys.stderr)
        return 2
    got = sha256_file(program)
    if expect_sha != "any" and got != expect_sha:
        raise PatchRefusal("PROGRAM_SHA_MISMATCH",
                           "%s sha256 is %s, expected %s" % (program, got, expect_sha))
    with open(program, "r", encoding="utf-8") as fh:
        lines = fh.read().splitlines()
    try:
        out, report = patch_lines(lines)
    except PatchRefusal as exc:
        print("fp4-pair-assume-honest.py: %s" % exc, file=sys.stderr)
        return 1
    with open(output, "w", encoding="utf-8") as fh:
        fh.write("\n".join(out) + "\n")
    out_sha = sha256_file(output)
    print("patched %s" % program)
    for s in report["sites"]:
        print("  @%s line %d: physical32 [0, 134217727] -> [0, %d] (stride %d B region)"
              % (s["addresser"], s["line"], s["bound"], s["stride"]))
    print("wrote %s" % output)
    print("input  sha256 %s" % got)
    print("output sha256 %s" % out_sha)
    return 0


def selftest() -> int:
    """Synthetic addresser bodies; the honest case is accepted, four defects refused."""
    def addr(name: str, stride: int, n_sites: int = 1, bound_old: str = "134217727") -> List[str]:
        body = ["func.def inline @%s(%%origins: buffer) -> (offset) {" % name,
                "  %%c16 = index.constant 16 : index",
                "  %%position_bytes = index.constant %d : offset" % stride]
        for k in range(n_sites):
            body.append("  %%bounded_physical_%d = scalar.assume %%physical32 "
                        "[range(%%physical32, 0, %s)] : i32" % (k, bound_old))
        body += ["  func.return %%zero : offset", "}", ""]
        return body

    def prog(*blocks: List[str], extra: Optional[List[str]] = None) -> List[str]:
        lines = ["// synthetic", ""]
        for b in blocks:
            lines += b
        if extra:
            lines += extra
        return lines

    honest = prog(addr("g_kv_offset", 2048), addr("g_kv_offset8", 1104))
    fails = 0

    def case(name: str, lines: List[str], want_ok: bool, want_code: str = ""):
        nonlocal fails
        try:
            out, report = patch_lines(lines)
            ok = want_ok and len(report["sites"]) == 2
            got = "ok" if ok else "accepted-but-wrong"
            code = ""
        except PatchRefusal as exc:
            ok = (not want_ok) and exc.code == want_code
            got, code = "refused", exc.code
        print("  %s %-28s want %-8s got %s%s" % ("OK " if ok else "BAD", name,
              "accept" if want_ok else "refuse:" + want_code, got,
              (" (%s)" % code) if code else ""))
        fails += 0 if ok else 1

    case("honest two-site", honest, True)
    case("missing draft site", prog(addr("g_kv_offset8", 1104)), False,
         "ADDRESSER_NOT_FOUND")
    case("doubled site", prog(addr("g_kv_offset", 2048), addr("g_kv_offset8", 1104, 2)),
         False, "SITE_COUNT")
    case("wrong stride", prog(addr("g_kv_offset", 1024), addr("g_kv_offset8", 1104)),
         False, "STRIDE_CONSTANT_MISSING")
    case("stray third site", prog(addr("g_kv_offset", 2048), addr("g_kv_offset8", 1104),
                                  extra=["kernel.def export(\"k\") @k {",
                                         "  %x = scalar.assume %physical32 "
                                         "[range(%physical32, 0, 134217727)] : i32",
                                         "  kernel.return", "}"]),
         False, "UNEXPECTED_PHYSICAL32_SITE")
    print("SELFTEST: %s" % ("PASS" if fails == 0 else "FAIL (%d)" % fails))
    return 0 if fails == 0 else 1


def main(argv: Optional[List[str]] = None) -> int:
    p = argparse.ArgumentParser(prog="fp4-pair-assume-honest.py",
                                description=__doc__.splitlines()[0])
    p.add_argument("--program", default=PINNED_PROGRAM)
    p.add_argument("--output", default=None,
                   help="default: the program path with .assume-honest.loom appended")
    p.add_argument("--expect-sha", default=PINNED_SHA256,
                   help="the program sha256 this patch is pinned to, or 'any'")
    p.add_argument("--selftest", action="store_true")
    args = p.parse_args(argv)
    if args.selftest:
        return selftest()
    output = args.output or (args.program + ".assume-honest.loom")
    try:
        return run(args.program, output, args.expect_sha)
    except PatchRefusal as exc:
        print("fp4-pair-assume-honest.py: %s" % exc, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())