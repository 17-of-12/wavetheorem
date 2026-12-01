#!/usr/bin/env python3
"""check-split-mutation.py — confinement checker for the C re-parameterization.

Q1 obligation 1 (docs/15-KERNEL-QUEUE.md): prove mechanically that the C-variant
produced by inkling's tools/c2/make_splits.py differs from its base only at the
declared mutation sites.

Given (base, variant, C), the checker:
  * parses both files as text, line by line;
  * requires equal line counts (a make_splits mutation never adds or removes
    lines, so a splice — e.g. the 302-line _l1 kernel — is refused outright);
  * classifies every differing line: admissible only if it is exactly one base
    line with one declared pattern replaced by its C-variant, inside the
    matching context (one of the five declared kernels, or the llm_advance /
    llm_verify command body for the two scratch allocations);
  * refuses on any line that is anything else, naming the line number and the
    neighbouring kernel.def / command.def context;
  * also refuses if an old-pattern occurrence survives in an unchanged line
    (make_splits must replace every occurrence), for C != 64.

What it proves: the diff is confined to the declared mutation set
(text-exactness). What it does NOT prove: that the five kernels are
semantically unchanged for a new C — that is Q1 obligations 2 and 3
(partition coverage, combine consistency), a separate Lean-level job.
Confinement is not semantic equivalence.

Usage:
  check-split-mutation.py BASE VARIANT C             # JSON report on stdout
  check-split-mutation.py BASE VARIANT C --json F    # ... also written to F
  check-split-mutation.py --selftest [BASE]          # positive + 2 negative controls

Exit codes: 0 = verdict "pass", 1 = "refuse", 2 = usage/IO error.
"""
import hashlib
import json
import os
import re
import sys
import tempfile

# ---------------------------------------------------------------------------
# The declared mutation set (Q1 obligation 1).
#
# Mirrors the PATCHES table in inkling's tools/c2/make_splits.py (pinned
# 2026-11-25; extended 2026-11-28 with the chunk1/ch1 numerator-bound rows,
# inkling commit 2baa677): twelve literal patterns, ten confined to the five
# declared attention kernels, two the decode split-K scratch allocations. Every
# constant is a literal and no kernel body is modified — that is the safety
# property this checker enforces on the output. The declared set is NOT
# widened to make anything pass: a diff line outside it is the finding.
#
# The 2026-11-28 rows exist because the base's chunk1/ch1 assume bounds
# (2097216/1088/1048640/1092) were C=64 residuals (n_max + 64) that
# make_splits had to re-derive as n_max + C for every emitted C; the
# corrected variant therefore differs from the base exactly at those assume
# lines, in addition to the original eight constant sites.
# ---------------------------------------------------------------------------

FIVE_KERNELS = (
    "g_ink_attn_split",
    "g_ink_attn_split_swa",
    "g_ink_attn_combine",
    "g_ink_attn_split_span",
    "g_ink_attn_split_swa_span",
)

# The two scratch constants sit in two command bodies: @llm_advance (the
# "llm_advance command" of the make_splits.py docstring) and the identical
# twin block in @llm_verify. Both command bodies are part of the declared set.
SCRATCH_COMMANDS = ("llm_advance", "llm_verify")


def patterns(c):
    """The twelve declared literal mutations for split count c, in
    make_splits order: (name, old, new, kind) with kind in {'kernel',
    'scratch'}."""
    return [
        ("cS_grid",   "%cS = index.constant 64 : index",   f"%cS = index.constant {c} : index",      "kernel"),
        ("sp_id",     "range(%sp_id, 0, 63)",              f"range(%sp_id, 0, {c - 1})",             "kernel"),
        ("s_eff",     "range(%s_eff0, 1, 64)",             f"range(%s_eff0, 1, {c})",                "kernel"),
        ("s_range",   "range(%s, 0, 63)",                  f"range(%s, 0, {c - 1})",                 "kernel"),
        ("pm_view",   "x24x64xf32",                        f"x24x{c}xf32",                           "kernel"),
        ("po_view",   "x24x64x32x4xf32",                   f"x24x{c}x32x4xf32",                      "kernel"),
        ("pm_bytes",  "%pm_bytes = index.constant 6144",   f"%pm_bytes = index.constant {24 * c * 4}",   "scratch"),
        ("po_bytes",  "%po_bytes = index.constant 786432", f"%po_bytes = index.constant {24 * c * 128 * 4}", "scratch"),
        ("chunk1_split", "range(%chunk1_raw, 1, 2097216)", f"range(%chunk1_raw, 1, {2097152 + c})", "kernel"),
        ("chunk1_swa",   "range(%chunk1_raw, 1, 1088)",    f"range(%chunk1_raw, 1, {1024 + c})",    "kernel"),
        ("ch1_span",     "range(%ch1_r, 1, 1048640)",      f"range(%ch1_r, 1, {1048576 + c})",      "kernel"),
        ("ch1_swa_span", "range(%ch1_r, 1, 1092)",         f"range(%ch1_r, 1, {1028 + c})",         "kernel"),
    ]


def transform(text, c):
    """Apply the declared mutation set to a base program (selftest use only;
    the real-pair check verifies make_splits.py's own output, not this)."""
    for _, old, new, _ in patterns(c):
        text = text.replace(old, new)
    return text


# A .loom program is flat: top-level kernel.def / command.def blocks, each
# closed by a column-0 '}'. The last def line of either kind before a line is
# that line's enclosing context.
DEF_NAME = re.compile(r"@([A-Za-z0-9_]+)\s*\(")


def scan_contexts(lines):
    """Per-line (kernel, kdef_line, command, cdef_line); line numbers 1-based,
    None where not yet defined."""
    out = []
    kernel = kdef = command = cdef = None
    for i, line in enumerate(lines, 1):
        if line.startswith("kernel.def"):
            names = DEF_NAME.findall(line)
            kernel, kdef, command, cdef = (names[-1] if names else None), i, None, None
        elif line.startswith("command.def"):
            names = DEF_NAME.findall(line)
            command, cdef, kernel, kdef = (names[-1] if names else None), i, None, None
        out.append((kernel, kdef, command, cdef))
    return out


def _ctx_str(kernel, kdef, command, cdef):
    if kernel is not None and (cdef is None or kdef > cdef):
        return f"kernel {kernel} (kernel.def line {kdef})"
    if command is not None:
        return f"command {command} (command.def line {cdef})"
    return "top-level (no enclosing kernel.def/command.def)"


def classify(b, v, kernel, kdef, command, cdef, pats):
    """Classify one changed line. Returns (site, None) or (None, reason)."""
    for name, old, new, kind in pats:
        if old in b and v == b.replace(old, new):
            if kind == "kernel":
                if kernel in FIVE_KERNELS and (cdef is None or kdef > cdef):
                    return {"pattern": name, "kind": "kernel", "kernel": kernel}, None
                return None, (f"declared pattern {name!r} outside the five declared "
                              f"kernels (context: {_ctx_str(kernel, kdef, command, cdef)})")
            if command in SCRATCH_COMMANDS and (kdef is None or cdef > kdef):
                return {"pattern": name, "kind": "scratch", "kernel": None,
                        "command": command}, None
            return None, (f"declared scratch pattern {name!r} outside the declared "
                          f"command bodies (context: {_ctx_str(kernel, kdef, command, cdef)})")
    return None, "line change matches no declared mutation pattern"


def check(base_text, variant_text, c):
    pats = patterns(c)
    blines = base_text.splitlines()
    vlines = variant_text.splitlines()
    sites, undeclared = [], []
    count_mismatch = len(blines) != len(vlines)

    if count_mismatch:
        report = {
            "base_sha256": hashlib.sha256(base_text.encode()).hexdigest(),
            "variant_sha256": hashlib.sha256(variant_text.encode()).hexdigest(),
            "c": c,
            "kernels_touched": [],
            "sites": [],
            "undeclared": [],
            "line_counts": {"base": len(blines), "variant": len(vlines)},
            "verdict": "refuse",
            "refuse_reason": (
                f"line count differs ({len(blines)} vs {len(vlines)}): a make_splits "
                f"mutation never adds or removes lines - the diff contains insertions "
                f"(e.g. a spliced kernel), which is outside the declared mutation set"),
        }
        return report

    ctx = scan_contexts(blines)
    for i, (b, v) in enumerate(zip(blines, vlines), 1):
        kernel, kdef, command, cdef = ctx[i - 1]
        if b == v:
            if c != 64:
                for name, old, new, kind in pats:
                    if old in b:
                        undeclared.append({
                            "line": i, "kernel": kernel, "kdef_line": kdef,
                            "command": command, "cdef_line": cdef,
                            "before": b, "after": v,
                            "reason": (f"unchanged line still carries declared pattern "
                                       f"{name!r}; make_splits must replace every occurrence"),
                        })
                        break
            continue
        site, reason = classify(b, v, kernel, kdef, command, cdef, pats)
        if site is not None:
            sites.append({"line": i, **site, "before": b, "after": v})
        else:
            undeclared.append({
                "line": i, "kernel": kernel, "kdef_line": kdef,
                "command": command, "cdef_line": cdef,
                "before": b, "after": v, "reason": reason,
            })

    verdict = "pass" if not undeclared else "refuse"
    return {
        "base_sha256": hashlib.sha256(base_text.encode()).hexdigest(),
        "variant_sha256": hashlib.sha256(variant_text.encode()).hexdigest(),
        "c": c,
        "kernels_touched": sorted({s["kernel"] for s in sites if s["kind"] == "kernel"}),
        "sites": sites,
        "undeclared": undeclared,
        "verdict": verdict,
        **({"refuse_reason": f"{len(undeclared)} undeclared difference(s)"}
           if verdict == "refuse" else {}),
    }


def print_refuse(report):
    print(f"REFUSE: base {report['base_sha256'][:12]}... variant "
          f"{report['variant_sha256'][:12]}... c={report['c']}", file=sys.stderr)
    if "refuse_reason" in report:
        print(f"  {report['refuse_reason']}", file=sys.stderr)
    for u in report["undeclared"][:20]:
        print(f"  line {u['line']} in {_ctx_str(u['kernel'], u['kdef_line'], u['command'], u['cdef_line'])}",
              file=sys.stderr)
        print(f"    reason: {u['reason']}", file=sys.stderr)
        print(f"    before: {u['before'].strip()[:110]}", file=sys.stderr)
        print(f"    after:  {u['after'].strip()[:110]}", file=sys.stderr)
    if len(report["undeclared"]) > 20:
        print(f"  ... and {len(report['undeclared']) - 20} more", file=sys.stderr)


def _with_line(text, lineno, new):
    parts = text.split("\n")
    parts[lineno - 1] = new
    return "\n".join(parts)


# Minimal program carrying every declared pattern exactly once, in the right
# contexts: one declared kernel (with a non-constant body line), one
# non-declared kernel (with a constant line), one declared command body.
SYNTHETIC = """kernel.def export("g_ink_attn_split") @g_ink_attn_split(%tokens: index) {
  %cS = index.constant 64 : index
  kernel.launch.config workgroups(%tokens, %c1, %cS) workgroup_size(%c1, %c1, %c1) : index
} launch(%tokens_arg: index) {
  %sp_id = kernel.workgroup.id<z> : index
  %sp = index.assume %sp_id [range(%sp_id, 0, 63)] : index
  %s_eff0 = index.assume %se [range(%s_eff0, 1, 64)] : index
  %s = index.assume %ss [range(%s, 0, 63)] : index
  %pm = buffer.view %a[%zero] : buffer -> view<[%tokens]x24x64xf32>
  %po = buffer.view %b[%zero] : buffer -> view<[%tokens]x24x64x32x4xf32>
  %hd = index.mul %kh, %cG : index
  %chunk1_raw = index.add %n_keys, %seff : index
  %c1a = index.assume %chunk1_raw [range(%chunk1_raw, 1, 2097216)] : index
  %c1b = index.assume %chunk1_raw [range(%chunk1_raw, 1, 1088)] : index
  %ch1_a = index.assume %ch1 [range(%ch1_r, 1, 1048640)] : index
  %ch1_b = index.assume %ch1 [range(%ch1_r, 1, 1092)] : index
}
kernel.def export("g_quant_q8") @g_quant_q8(%rows: index) {
  %c1 = index.constant 1 : index
} launch(%rows: index) {
  %x = index.add %rows, %c1 : index
}
command.def public target(@device) @llm_advance() launch(%t: index) {
  %pm_bytes = index.constant 6144 : offset
  %po_bytes = index.constant 786432 : offset
}
"""

DEFAULT_BASE = ("[project-home]/projects/inkling/dist/pkg/inkling-kernel-handoff"
                "/programs/llm.fp8.loom")
CONST_RE = re.compile(r"= index\.constant (\d+) :")


def selftest(base_arg):
    """Positive control (checker's own transform must pass with the exact
    per-pattern site counts) plus two mandatory negative controls: a mutated
    kernel-body line (not a constant) and a mutated constant inside a
    non-declared kernel — both must be refused at the mutated line."""
    base = base_arg if base_arg else DEFAULT_BASE
    if not os.path.isfile(base):
        if base_arg is not None:
            print(f"selftest: base not found: {base}", file=sys.stderr)
            return 2
        base_text, label = SYNTHETIC, "synthetic fixture (inkling base not found)"
    else:
        with open(base) as f:
            base_text = f.read()
        label = base

    c = 256
    pats = patterns(c)
    blines = base_text.splitlines()
    ctx = scan_contexts(blines)
    total = {name: base_text.count(old) for name, old, new, kind in pats}
    if any(n == 0 for n in total.values()):
        print("selftest FAIL: a declared pattern is absent from the base; "
              "the fixture/base would leave the positive control partially vacuous",
              file=sys.stderr)
        return 1

    with tempfile.TemporaryDirectory(prefix="split-mut-") as td:
        bp = os.path.join(td, "base.loom")
        vp = os.path.join(td, "variant.loom")
        mp = os.path.join(td, "mutated.loom")
        with open(bp, "w") as f:
            f.write(base_text)
        vtext = transform(base_text, c)
        with open(vp, "w") as f:
            f.write(vtext)

        def run(path):
            with open(path) as f:
                return check(base_text, f.read(), c)

        # 1. positive control
        r = run(vp)
        if r["verdict"] != "pass":
            print(f"selftest FAIL: positive control not accepted; {r}", file=sys.stderr)
            return 1
        for name, old, new, kind in pats:
            n_sites = len([s for s in r["sites"] if s["pattern"] == name])
            if n_sites != total[name]:
                print(f"selftest FAIL: pattern {name!r}: {n_sites} sites vs "
                      f"{total[name]} occurrences in base", file=sys.stderr)
                return 1
        if not r["kernels_touched"] or set(r["kernels_touched"]) - set(FIVE_KERNELS):
            print(f"selftest FAIL: kernels_touched {r['kernels_touched']}", file=sys.stderr)
            return 1

        # 2. negative control A: one body line (an op line, not a constant)
        #    inside a declared kernel, mutated in a temp copy of the variant.
        la = None
        for i, (b, (kernel, kdef, command, cdef)) in enumerate(zip(blines, ctx), 1):
            if (kernel in FIVE_KERNELS and "index." in b
                    and "index.constant" not in b and b == vtext.splitlines()[i - 1]):
                la = i
                line_a = b
                break
        if la is None:
            print("selftest FAIL: no body candidate line found", file=sys.stderr)
            return 1
        with open(mp, "w") as f:
            f.write(_with_line(vtext, la, vtext.splitlines()[la - 1].replace("index.", "indexX.", 1)))
        r2 = run(mp)
        if not (r2["verdict"] == "refuse" and len(r2["undeclared"]) == 1
                and r2["undeclared"][0]["line"] == la):
            print(f"selftest FAIL: body-line mutation at {la} not refused exactly; "
                  f"{r2['verdict']} {r2['undeclared'][:2]}", file=sys.stderr)
            return 1

        # 3. negative control B: a constant inside a NON-declared kernel.
        lj = jkernel = None
        for i, (b, (kernel, kdef, command, cdef)) in enumerate(zip(blines, ctx), 1):
            if kernel is not None and kernel not in FIVE_KERNELS and CONST_RE.search(b):
                lj = i
                line_j = b
                jkernel = kernel
                break
        if lj is None:
            print("selftest FAIL: no non-declared-kernel constant line found", file=sys.stderr)
            return 1
        with open(mp, "w") as f:
            f.write(_with_line(vtext, lj, CONST_RE.sub(
                lambda m: f"= index.constant {int(m.group(1)) + 1} :",
                vtext.splitlines()[lj - 1], count=1)))
        r3 = run(mp)
        if not (r3["verdict"] == "refuse" and len(r3["undeclared"]) == 1
                and r3["undeclared"][0]["line"] == lj):
            print(f"selftest FAIL: non-declared-kernel constant at {lj} not refused exactly; "
                  f"{r3['verdict']} {r3['undeclared'][:2]}", file=sys.stderr)
            return 1

    print(f"selftest base: {label} (sha {hashlib.sha256(base_text.encode()).hexdigest()[:16]}...)")
    print(f"  positive: pass - {len(r['sites'])} sites, kernels: {', '.join(r['kernels_touched'])}")
    print(f"  negative A: body line {la} ({line_a.strip()[:64]}) mutated in temp copy "
          f"-> refused at line {r2['undeclared'][0]['line']} ({r2['undeclared'][0]['reason']})")
    print(f"  negative B: constant line {lj} in non-declared kernel {jkernel} "
          f"({line_j.strip()[:40]}) mutated in temp copy "
          f"-> refused at line {r3['undeclared'][0]['line']}")
    print("selftest ok (positive + 2 negative controls)")
    return 0


def main(argv):
    args = argv[1:]
    if args and args[0] == "--selftest":
        if len(args) > 2:
            print("usage: check-split-mutation.py --selftest [BASE]", file=sys.stderr)
            return 2
        return selftest(args[1] if len(args) == 2 else None)
    if len(args) == 3:
        base, variant, c_s, json_file = args[0], args[1], args[2], None
    elif len(args) == 5 and args[3] == "--json":
        base, variant, c_s, json_file = args[0], args[1], args[2], args[4]
    else:
        print("usage: check-split-mutation.py BASE VARIANT C [--json FILE]\n"
              "       check-split-mutation.py --selftest [BASE]", file=sys.stderr)
        return 2
    try:
        c = int(c_s)
    except ValueError:
        print(f"error: C must be an integer, got {c_s!r}", file=sys.stderr)
        return 2
    try:
        with open(base) as f:
            base_text = f.read()
        with open(variant) as f:
            variant_text = f.read()
    except OSError as e:
        print(f"error: {e}", file=sys.stderr)
        return 2

    report = check(base_text, variant_text, c)
    out = json.dumps(report, indent=2)
    print(out)
    if json_file:
        with open(json_file, "w") as f:
            f.write(out + "\n")
    if report["verdict"] != "pass":
        print_refuse(report)
        return 1
    n_scratch = sum(1 for s in report["sites"] if s["kind"] == "scratch")
    print(f"pass: {len(report['sites'])} sites "
          f"({len(report['sites']) - n_scratch} kernel, {n_scratch} scratch) "
          f"in kernels: {', '.join(report['kernels_touched'])}", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
