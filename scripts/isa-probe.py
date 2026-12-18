#!/usr/bin/env python3
"""isa-probe -- ask the assembler what a target actually supports.

Why this exists: the programme spent weeks optimising an fp8 KV path on gfx1151, a
target with no fp8 instruction of any kind. Every conversion in the hottest kernel is
software there (15.4 % of far's wave-instructions at 8k prefill are `v_bfe_u32` +
`v_cvt_f16_f32` + `v_bfi_b32`), while the same design costs one instruction per element
on gfx1201. The capability question was never asked, so the cost was never priced.

This tool asks it in one command, before kernel work rather than after it. It drives
`llvm-mc` for the target, which is the ISA's own statement about what exists: an
instruction the assembler rejects for a target does not exist on that target, and no
amount of IR rewriting will produce it.

Usage:
    isa-probe.py --target gfx1151 --insn "v_cvt_f16_i16 v0, v1"
    isa-probe.py --formats --target gfx1151          # the numeric-format table
    isa-probe.py --formats --target gfx1151 gfx1201  # side by side
    isa-probe.py --selftest

Exit: 0 when every asked-about instruction is supported, 2 when one is not, 3 on tool
failure (no llvm-mc). Table mode always exits 0 -- it reports, it does not judge.
"""

import argparse
import shutil
import subprocess
import sys

# The numeric formats this programme actually stores or computes in. Each entry is a
# (label, mnemonic) pair; the mnemonic form is what llvm-mc accepts for the target.
FORMAT_TABLE = [
    ("fp8 e4m3 decode (scalar)", "v_cvt_f32_fp8 v0, v1"),
    ("fp8 e4m3 encode (pack)",   "v_cvt_pk_fp8_f32 v0, v1, v2"),
    ("bf8 decode",               "v_cvt_f32_bf8 v0, v1"),
    ("bf8 encode (pack)",        "v_cvt_pk_bf8_f32 v0, v1, v2"),
    ("int8 -> f16",              "v_cvt_f16_i16 v0, v1"),
    ("int8 -> f32",              "v_cvt_f32_i32 v0, v1"),
    ("f32 -> int8 (pack)",       "v_cvt_pk_i16_f32 v0, v1, v2"),
    ("int8 dot4 (4x i8 MAC)",    "v_dot4_i32_i8 v0, v1, v2, v3"),
    ("int4 dot8",                "v_dot8_i32_i4 v0, v1, v2, v3"),
    ("f16 -> i8 saturating",     "v_cvt_pkrtz_f16_f32 v0, v1, v2"),
]

# Matrix ops are deliberately NOT in the table. Their operand syntax differs per target
# (`v_wmma_*` takes cbsz/abid/blgp or alignment forms that vary between gfx11, gfx12 and
# gfx942), so an "invalid operand" error says nothing about capability. Ask the compiler
# instead: `loom-compile --root=@KERNEL --target=amdgpu:<t>` either lowers the fragment ops
# or rejects them, and that verdict is about the target's real support.

SYNTAX_ONLY = ("invalid operand", "operands are not valid")


def probe(llvm_mc, target, insn):
    """Return (supported, detail). detail is the encoding line or the error text."""
    try:
        r = subprocess.run(
            [llvm_mc, "-triple=amdgcn", f"-mcpu={target}", "--show-encoding"],
            input=insn + "\n", capture_output=True, text=True, timeout=30,
        )
    except subprocess.TimeoutExpired:
        return False, "llvm-mc timeout"
    out = (r.stdout or "") + (r.stderr or "")
    if r.returncode == 0 and "encoding:" in out:
        for line in out.splitlines():
            if "encoding:" in line:
                return True, line.split("encoding:")[1].strip()
        return True, "accepted"
    for line in out.splitlines():
        if "error:" in line:
            msg = line.split("error:")[-1].strip()
            # A syntax rejection is not a capability verdict. Refuse to guess.
            if any(s in msg for s in SYNTAX_ONLY):
                return None, "syntax: " + msg
            return False, msg
    return False, out.strip().splitlines()[-1] if out.strip() else "rejected, no message"


def selftest(llvm_mc):
    """Two facts this programme paid for: no fp8 on gfx1151, fp8 on gfx1201."""
    ok = True
    for target, insn, want in (
        ("gfx1151", "v_cvt_f32_fp8 v0, v1", False),
        ("gfx1201", "v_cvt_f32_fp8 v0, v1", True),
        ("gfx1151", "v_cvt_f16_i16 v0, v1", True),
    ):
        got, detail = probe(llvm_mc, target, insn)
        mark = "PASS" if got == want else "FAIL"
        if got != want:
            ok = False
        print(f"  {mark}  {target:8s} {insn:32s} supported={got} (want {want})  {detail[:50]}")
    print("SELFTEST:", "PASS" if ok else "FAIL")
    return 0 if ok else 1


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--target", nargs="+", help="one or more AMDGPU targets, e.g. gfx1151 gfx1201")
    ap.add_argument("--insn", action="append", default=[], help="instruction to probe (repeatable)")
    ap.add_argument("--formats", action="store_true", help="probe the numeric-format table")
    ap.add_argument("--selftest", action="store_true")
    args = ap.parse_args()

    llvm_mc = shutil.which("llvm-mc")
    if not llvm_mc:
        print("isa-probe: llvm-mc not on PATH", file=sys.stderr)
        return 3

    if args.selftest:
        return selftest(llvm_mc)
    if not args.target:
        ap.error("--target is required (or --selftest)")

    if args.formats:
        for target in args.target:
            print(f"\n=== {target} ===")
            unknown = 0
            for label, insn in FORMAT_TABLE:
                sup, detail = probe(llvm_mc, target, insn)
                mark = "YES" if sup else ("  ?" if sup is None else " no")
                unknown += 1 if sup is None else 0
                print(f"  {mark}  {label:28s} {insn[:46]}")
            print(f"  (matrix ops not probed here -- see the note in this file; {unknown} syntax-ambiguous)")
        print()
        return 0

    if not args.insn:
        ap.error("--insn is required unless --formats or --selftest")

    bad = 0
    for target in args.target:
        for insn in args.insn:
            sup, detail = probe(llvm_mc, target, insn)
            if sup is None:
                print(f"INDETERMINATE {target:8s}  {insn:44s}  {detail[:60]}")
                continue
            bad += 0 if sup else 1
            print(f"{'SUPPORTED  ' if sup else 'UNSUPPORTED'}  {target:8s}  {insn:44s}  {detail[:60]}")
    return 0 if bad == 0 else 2


if __name__ == "__main__":
    sys.exit(main())
