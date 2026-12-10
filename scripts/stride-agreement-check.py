#!/usr/bin/env python3
"""stride-agreement-check.py — Lean-backed adjudication of a KV (writer, reader)
stride pair.

The job this serves: the 2026-12-06 f16 arena defect (AGENTS trap 46) was a
layout split — writers at 1,024 B/plane, readers at 2,048 B/plane — that was
in bounds, numerically incoherent, and invisible to any check that read only
one side. The static gate (`scripts/arena-geometry-check.py`, check
`stride_agreement`) detects a split by reading a program and its storage
declarations. This checker is the PROVED half: given a pair
(position_bytes_writer, position_bytes_reader) it adjudicates the pair over the
deployed region (planes 16, pool 4,194,304) by ELABORATING the verdict in Lean
against `WaveTheorem.Campaign.KvStorePaged`:

  * equal strides   -> proved-consistent, via `stride_agreement_consistent`
                       (and, for the exact deployed pair (1024, 1024), the
                       record theorem `deployed_stride_pair_consistent`;
                       for the fp4 pair (1104, 1104), `fp4_pair_stride_consistent`);
  * unequal strides -> refuted, via `stride_split_incoherent` (coherence over a
                       nondegenerate region forces P_w = P_r; the decided
                       inequality turns that into ¬strideCoherent) — and, for
                       the exact split pair (1024, 2048), the Lean-checked
                       REFUTED record `f16_arena_split_refuted`.

The verdict is Lean-checked, not a script assertion: the script emits a driver
that proves the verdict from the module's theorems, and a driver whose branch
disagrees with the constants FAILS to elaborate (the `decide` inequality or
the coherence term do not typecheck), so a mis-branched run errors out instead
of reporting. `--selftest` exercises both pinned pairs, the fp4 pair, and both
wrong-branch controls.

The deployed region (planes 16, pool 4,194,304) is the default and is not an
argument: the record theorems pin those constants, and the adjudication rule
(`stride_split_incoherent`) is instantiated at exactly them. One extra region
is known: the fp4 pair region (planes 8, pool 4,194,304, 1,104 B records —
`loom-optimized:tools/c2/apu-kv-fp4b-patch-20261208/work/storage.f4e2m1-pair.loom`), resolved
from the (1104, 1104) pair via
`REGION_OVERRIDES` and witnessed by `kvPairRegion_nondegenerate`. A different
region needs a new nondegeneracy theorem, not a flag.

Exit codes (the project's vocabulary): 0 = adjudication ran and produced a
verdict (consistent OR refuted — a refuted verdict is a successful refusal,
not a failure) · 1 = adjudication failed or `--expect` mismatch · 2 = usage ·
3 = infrastructure (lean/lake missing, timeout, module not built).
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

LEAN_TIMEOUT_S = 120  # bounded per docs/18 rule 5; one attempt, then report

# The deployed region, pinned. Mirrors kvDeployedRegion_nondegenerate and the
# record theorems in WaveTheorem/Campaign/KvStorePaged.lean.
PLANES = 16
POOL = 4194304

# Regions the checker knows besides the deployed one, resolved from the pair:
# (writer, reader) -> (planes, pool, nondegeneracy theorem). The fp4 pair region
# (planes 8, pool 4,194,304, 1,104 B records - storage.f4e2m1-pair.loom, the
# 2026-12-09 pair layout) halves the deployed plane count so the same 64 GiB
# deck holds the record arena. A pair not listed here is adjudicated over the
# deployed region, exactly as before; a region outside this map AND the deployed
# one needs a new nondegeneracy theorem, not a flag.
REGION_OVERRIDES = {
    (1104, 1104): (8, 4194304, "kvPairRegion_nondegenerate"),
}


def known_regions():
    """Every (planes, pool) region this checker can adjudicate: the deployed pin
    plus every REGION_OVERRIDES region. decision-replay.py's region leg uses this
    instead of the scalar pin, so a record over a known extra region replays and
    an unknown one still fails closed."""
    return {(PLANES, POOL)} | {(p, q) for (p, q, _nd) in REGION_OVERRIDES.values()}


# The exact-constant records, if any. (writer, reader) -> record theorem.
RECORDS = {
    (1024, 1024): "WaveTheorem.Campaign.deployed_stride_pair_consistent",
    (1024, 2048): "WaveTheorem.Campaign.f16_arena_split_refuted",
    (1104, 1104): "WaveTheorem.Campaign.fp4_pair_stride_consistent",
}

EXIT_OK, EXIT_FAIL, EXIT_USAGE, EXIT_INFRA = 0, 1, 2, 3

DRIVER_HEADER = f"""\
import WaveTheorem.Campaign.KvStorePaged
open WaveTheorem.Campaign

namespace StrideAdjudication
"""

DRIVER_CONSISTENT = """\
-- (P_w, P_r) = ({w}, {r}), region planes {planes}, pool {pool}.
-- The consistency witness elaborates only when the two strides ARE equal:
-- stride_agreement_consistent proves strideCoherent pool planes P P, and the
-- declared type mentions both literals, so a wrong branch cannot typecheck.
theorem coherent : strideCoherent {pool} {planes} {w} {r} :=
  stride_agreement_consistent {pool} {planes} {w}

end StrideAdjudication

#check @StrideAdjudication.coherent
"""

DRIVER_REFUTED = """\
-- (P_w, P_r) = ({w}, {r}), region planes {planes}, pool {pool}.
-- The refusal is Lean-checked, not asserted: stride_split_incoherent turns the
-- decided inequality into ¬strideCoherent, and `decide` proves the inequality
-- only for genuinely unequal literals, so a wrong branch cannot elaborate.
theorem not_coherent : ¬ strideCoherent {pool} {planes} {w} {r} :=
  stride_split_incoherent {nd} (by decide)

end StrideAdjudication

#check @StrideAdjudication.not_coherent
"""

RECORD_TAIL = """\
#check @{record}
#print axioms {record}
"""


class Failure(Exception):
    def __init__(self, code: str, detail: str = ""):
        self.code = code
        self.detail = detail
        super().__init__(f"{code}: {detail}" if detail else code)


def _lean_env() -> dict:
    elan = Path.home() / ".elan" / "bin"
    env = os.environ.copy()
    env["PATH"] = f"{elan}:{os.environ.get('PATH', '')}"
    return env


def _run_driver(src: str, work: Path, what: str) -> tuple[int, str]:
    """Write a driver and elaborate it. Returns (returncode, combined output)."""
    lean = shutil.which("lean", path=_lean_env()["PATH"])
    lake = shutil.which("lake", path=_lean_env()["PATH"])
    if not lean or not lake:
        raise Failure("LEAN_MISSING", "lean/lake not found; add $HOME/.elan/bin to PATH")
    drv = work / f"{what}.lean"
    drv.write_text(src)
    try:
        r = subprocess.run(
            ["timeout", str(LEAN_TIMEOUT_S), "lake", "env", "lean", str(drv)],
            cwd=ROOT, env=_lean_env(), text=True, capture_output=True,
        )
    except OSError as e:
        raise Failure("LEAN_MISSING", f"{what}: {e}")
    if r.returncode == 124:
        raise Failure("LEAN_TIMEOUT", f"{what}: exceeded {LEAN_TIMEOUT_S}s")
    return r.returncode, r.stdout + r.stderr


def _adjudicate(w: int, r: int, work: Path, tag: str) -> dict:
    """Elaborate the verdict for the pair (w, r). Fail-closed on every branch."""
    branch = "consistent" if w == r else "refuted"
    planes, pool, nd = REGION_OVERRIDES.get((w, r), (PLANES, POOL, "kvDeployedRegion_nondegenerate"))
    tmpl = DRIVER_CONSISTENT if branch == "consistent" else DRIVER_REFUTED
    src = DRIVER_HEADER + tmpl.format(w=w, r=r, pool=pool, planes=planes, nd=nd)
    record = RECORDS.get((w, r))
    if record:
        src += RECORD_TAIL.format(record=record)
    rc, out = _run_driver(src, work, f"adjudicate_{tag}")
    if rc != 0:
        if "does not exist" in out and ".olean" in out:
            raise Failure("MODULE_NOT_BUILT",
                          "WaveTheorem.Campaign.KvStorePaged olean missing; run `lake build` first")
        tail = "\n".join(out.splitlines()[-6:])
        raise Failure("ADJUDICATION_FAILED",
                      f"the {branch}-branch driver for ({w}, {r}) did not elaborate:\n{tail}")
    # The driver must have produced its own #check block: the verdict is tied to
    # a named, elaborated declaration, not to a string this script printed.
    expect_block = ("StrideAdjudication.coherent" if branch == "consistent"
                    else "StrideAdjudication.not_coherent")
    if expect_block not in out:
        raise Failure("ADJUDICATION_FAILED",
                      f"#check block {expect_block!r} missing from the elaboration output")
    res = {
        "writer": w,
        "reader": r,
        "verdict": "proved-consistent" if branch == "consistent" else "refuted",
        "branch": branch,
        "region": {"planes": planes, "pool": pool},
        "theorem": ("WaveTheorem.Campaign.stride_agreement_consistent"
                    if branch == "consistent"
                    else "WaveTheorem.Campaign.stride_split_incoherent"),
        "driver_block": expect_block,
        "record": record,
    }
    if record:
        if record not in out:
            raise Failure("ADJUDICATION_FAILED",
                          f"record {record!r} did not #check in the elaboration output")
        m = re.search(r"depends on axioms: \[([^\]]*)\]|does not depend on any axioms",
                      out.split(record)[-1])
        res["record_axioms"] = (m.group(0) if m else "unknown")
    return res


def _selftest() -> int:
    """Both pinned pairs with their expected verdicts, plus the two wrong-branch
    controls: a driver whose branch disagrees with the constants MUST fail to
    elaborate. Without the controls, a checker that always printed the same
    verdict would pass."""
    work = Path(tempfile.mkdtemp(prefix="stride-agreement-selftest."))
    fails = 0
    try:
        # 1-3: the pinned pairs, deployed region then the fp4 pair region.
        for (w, r), want in (((1024, 1024), "proved-consistent"),
                             ((1024, 2048), "refuted"),
                             ((1104, 1104), "proved-consistent")):
            try:
                res = _adjudicate(w, r, work, f"pinned_{w}_{r}")
                ok = res["verdict"] == want
                print(f"  {'OK ' if ok else 'BAD'} pair ({w},{r}) expect {want:<17} "
                      f"got {res['verdict']} region {res['region']}")
                fails += 0 if ok else 1
            except Failure as e:
                print(f"  BAD pair ({w},{r}): {e}")
                fails += 1
        # 3b: the fp4 pair must adjudicate over the PAIR region and cite its
        # record; the deployed-region result would be a silent region drift.
        try:
            res = _adjudicate(1104, 1104, work, "pair_region_check")
            ok = (res["region"] == {"planes": 8, "pool": 4194304}
                  and res["record"] == "WaveTheorem.Campaign.fp4_pair_stride_consistent")
            print(f"  {'OK ' if ok else 'BAD'} pair (1104,1104) region+record: "
                  f"{res['region']} {res['record']}")
            fails += 0 if ok else 1
        except Failure as e:
            print(f"  BAD pair (1104,1104) region+record: {e}")
            fails += 1
        # 3-4: wrong-branch controls. Force the opposite branch's driver text at
        # the opposite pair; elaboration must refuse.
        for (w, r), wrong_branch in (((1024, 2048), "consistent"),
                                     ((1024, 1024), "refuted")):
            tmpl = DRIVER_CONSISTENT if wrong_branch == "consistent" else DRIVER_REFUTED
            src = DRIVER_HEADER + tmpl.format(w=w, r=r, pool=POOL, planes=PLANES,
                                              nd="kvDeployedRegion_nondegenerate")
            try:
                rc, out = _run_driver(src, work, f"control_{w}_{r}_{wrong_branch}")
                if rc == 0:
                    print(f"  BAD control ({w},{r}) {wrong_branch}-branch: elaborated, "
                          "must refuse")
                    fails += 1
                else:
                    print(f"  OK  control ({w},{r}) {wrong_branch}-branch refuses "
                          "(elaboration error, as required)")
            except Failure as e:
                # A timeout/missing-tooling control result is not a pass.
                print(f"  BAD control ({w},{r}) {wrong_branch}-branch: {e}")
                fails += 1
        # 5: the reverse split also refutes (symmetry of the rule at constants).
        try:
            res = _adjudicate(2048, 1024, work, "reverse_split")
            ok = res["verdict"] == "refuted"
            print(f"  {'OK ' if ok else 'BAD'} pair (2048,1024) expect refuted            "
                  f"got {res['verdict']}")
            fails += 0 if ok else 1
        except Failure as e:
            print(f"  BAD pair (2048,1024): {e}")
            fails += 1
    finally:
        shutil.rmtree(work, ignore_errors=True)
    print(f"SELFTEST: {'PASS' if fails == 0 else f'FAIL ({fails})'}")
    return 0 if fails == 0 else 1


def main(argv: list[str] | None) -> int:
    ap = argparse.ArgumentParser(
        prog="stride-agreement-check.py",
        description="Lean-backed adjudication of a KV (writer, reader) stride pair "
                    "over the deployed region (planes 16, pool 4,194,304), or over "
                    "the fp4 pair region (planes 8, pool 4,194,304) for (1104, 1104).")
    ap.add_argument("writer", nargs="?", type=int,
                    help="position_bytes of the writer (B/plane)")
    ap.add_argument("reader", nargs="?", type=int,
                    help="position_bytes of the reader (B/plane)")
    ap.add_argument("--expect", choices=("consistent", "refuted"),
                    help="fail (exit 1) unless the verdict is this one")
    ap.add_argument("--json", action="store_true", help="machine-readable output")
    ap.add_argument("--selftest", action="store_true",
                    help="run the pinned pairs and the wrong-branch controls")
    args = ap.parse_args(argv)

    if args.selftest:
        return _selftest()
    if args.writer is None or args.reader is None:
        ap.error("WRITER and READER are required unless --selftest")
    if args.writer < 0 or args.reader < 0:
        print("usage error: strides are non-negative integers", file=sys.stderr)
        return EXIT_USAGE

    work = Path(tempfile.mkdtemp(prefix="stride-agreement."))
    try:
        try:
            res = _adjudicate(args.writer, args.reader, work, "run")
        except Failure as e:
            # row 98: a dependency the section cannot reach (no lean, unbuilt module)
            # is a NAMED skip -- the SKIP: marker is what run_section keys on. A hung
            # lean (LEAN_TIMEOUT) is a broken tool: bare 3, no marker, recorded FAIL.
            if e.code in ("LEAN_MISSING", "MODULE_NOT_BUILT"):
                print(f"STRIDE-ADJUDICATION SKIP pair (writer={args.writer}, "
                      f"reader={args.reader}): {e.code}: {e.detail}", file=sys.stderr)
                return EXIT_INFRA
            infra = e.code == "LEAN_TIMEOUT"
            print(f"STRIDE-ADJUDICATION FAILED pair (writer={args.writer}, "
                  f"reader={args.reader}): {e.code}: {e.detail}", file=sys.stderr)
            return EXIT_INFRA if infra else EXIT_FAIL
        if args.json:
            print(json.dumps(res, indent=1))
        else:
            print(f"STRIDE-ADJUDICATION pair (writer={res['writer']}, "
                  f"reader={res['reader']}) over region "
                  f"(planes={res['region']['planes']}, pool={res['region']['pool']}):")
            print(f"  verdict:  {res['verdict']}")
            print(f"  theorem:  {res['theorem']} "
                  f"(driver block {res['driver_block']}, elaborated)")
            if res.get("record"):
                print(f"  record:   {res['record']} (exact-constant; #check elaborated; "
                      f"{res.get('record_axioms', 'axioms unknown')})")
        if args.expect:
            want = ("proved-consistent" if args.expect == "consistent" else "refuted")
            if res["verdict"] != want:
                print(f"EXPECT MISMATCH: expected {want}, got {res['verdict']}",
                      file=sys.stderr)
                return EXIT_FAIL
        return EXIT_OK
    finally:
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
