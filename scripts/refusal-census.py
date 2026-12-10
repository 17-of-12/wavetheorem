#!/usr/bin/env python3
"""Reader refusal census -- the docs/43 §7.2 method, kept as a script.

docs/43 documented its census as an inline script that "lived in /tmp because
this task was read-only" (its own Friction section) and its §7.2 snippet is the
reference.  This is that method, in the tree, so a ranking can be regenerated
and diffed instead of retyped.

Method (docs/43 §1): for every `kernel.def` block of a Loom program
(brace-matched, the `def` line to the close of its `launch` body) every
statement is classified against the Reader's dispatch tables -- the
launch-body assignment set (`assignment()`), the statement set
(`statement()`), the `kernel.def` body set (`def_constant()`) -- plus the
view-dtype table (`loom.py:60`) and the axis refusals (`loom-yz`).  Gates are
ordered by line; the earliest is that kernel's **first gate** (what blocks it
today).  Because the docs/43 amendment shows first gate and occurrence
measuring different things, both are reported: `first_gates()` and
`occurrences()`.

Launch counts come from a kernel index when present -- `docs/20` for [gpu-host]'s
program, `docs/51` for the APU program (the `launches` column, docs/43 §7.1) --
otherwise from the program's own `kernel.launch` sites; every share is a share of
launch sites, not of kernels.

    python3 scripts/refusal-census.py                      # current reader set
    python3 scripts/refusal-census.py --without index.rem  # what removing one op costs
    python3 scripts/refusal-census.py --all-constructs     # every construct per kernel,
                                                           # not only the first refusal
    python3 scripts/refusal-census.py --program PATH --docs20 PATH --json DIR
    python3 scripts/refusal-census.py --selftest           # accept/refuse fixtures
    python3 scripts/refusal-census.py --classes            # the fix-class table + evidence
    python3 scripts/refusal-census.py --compare A.json B.json   # diff two censuses

`--without` removes one accepted op from the set and reports both rankings plus
the kernels that move, which is how `index.rem` -> `Index.mod` was measured.
`--compare` takes two `--json` row dumps (either side may be a `--without` run or
a dump written by an earlier revision of this script) and reports what moved:
per-kernel first gates, the first-gate tables, and the class split.
"""
from __future__ import annotations

import argparse
import collections
import functools
import json
import os
import re
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def lark_dir():
    """The lark checkout, found the way `scripts/check-patch.sh` finds it."""
    for candidate in ("third_party/lark", "tmp/lark"):
        if os.path.isdir(os.path.join(REPO, candidate, "lark_kernels")):
            return os.path.join(REPO, candidate)
    return None


@functools.lru_cache(maxsize=1)
def reader_module():
    """Import the Reader (`tmp/lark/lark_kernels/loom.py`), or None when absent.

    The v0 def-body rule is kept below as *data*.  The current rule
    (docs/44-DEF-GRID-GRAMMAR.md) is not copied here -- `--def-grammar current`
    asks the Reader itself, because a second copy of a grammar is how docs/43 and
    the reader came to disagree before (AGENTS.md: "before quoting a count from a
    patcher's docstring, count the deployed artefact").
    """
    d = lark_dir()
    if d is None:
        return None
    sys.path.insert(0, d)
    try:
        from lark_kernels import loom  # noqa: PLC0415
    except Exception:
        return None
    return loom


# ---------------------------------------------------------------------------
# The Reader's tables (tmp/lark/lark_kernels/loom.py), as data.
# ---------------------------------------------------------------------------
# `assignment()` -- the ops a launch-body `%x = <op>` may use (docs/43 §7.2).
# Pinned to the Reader at verifier commit 2cef4ec: the INDEX_OPS table
# (add/sub/mul/div/rem/min/max) plus the reader-only desugars `index.scale`
# and `index.madd` (commit b07577b), which emit the existing Index.mul /
# Index.add constructors and are therefore launch-body-accepted like the rest.
# `--selftest` cross-checks this set against the Reader when the lark
# checkout is present, so a reader-side op that never reached this table
# fails the selftest instead of silently under-reporting acceptance (the
# defect the docs/43 fourth addendum recorded).
ASSIGN_OPS = {
    "index.constant", "index.assume", "index.cast", "index.add", "index.sub",
    "index.mul", "index.div", "index.rem", "index.min", "index.max",
    "index.scale", "index.madd", "index.cmp", "kernel.workgroup.id",
    "kernel.workitem.id", "kernel.subgroup.id", "kernel.subgroup.lane.id",
    "scalar.constant", "buffer.view",
    "view.load", "vector.load",
    # `vector.splatf` / `vector.splati` (the SDK's attribute-valued vector
    # producers) landed as reader-only landings too -- the value is the
    # `scalar.constant` value node of the element type, named once per lane
    # (docs/43 seventh addendum).  While they were missing here the census
    # called 721 + 332 launch sites `loom-op unknown operation`.
    "vector.splatf", "vector.splati",
}
# `statement()` -- statements that are not assignments.
STMT_OPS = {"scf.if", "view.store", "vector.store", "kernel.return"}
# `def_constant()` -- what a kernel.def body may declare.  Two grammars exist:
#   v0    -- `index.constant` and `index.div %arg, %const` only (docs/09 §11.4,
#            and the rule every docs/43 table was measured with);
#   wide  -- docs/44-DEF-GRID-GRAMMAR.md: `index.add/sub/mul/div` over exactly
#            one launch argument and integer constants, as `loom.py`'s
#            `DEF_BINOPS` + `grid_form` now implement (asked of the Reader, not
#            copied here -- see `reader_module()`).
DEF_BODY_OPS_V0 = {"index.constant", "index.div"}
# Back-compat alias: this module's historical table is the v0 grammar.
DEF_BODY_OPS = DEF_BODY_OPS_V0
# View/buffer storage dtypes.
DTYPES = {"f32", "f16", "i32", "f8E4M3"}

# docs/43 §2.4/§3.0 fix classes.  "reader-only" = the construct already exists
# in the pinned model and the emitter; "machine-model addition" = needs a new
# Lean constructor or semantics; anything not listed is reported as
# "unclassified" rather than guessed.
#
# HOW THE CLASS IS DECIDED (stated once, 2026-12-08 census lane; docs/43 ninth
# addendum).  The model of record is `lean/Lark/Model.lean` -- the model every
# Loom certificate embeds (`certificate.py:63` `model_text(extended=False)`),
# i.e. `Lark.Model` with `Expr` = lit/reg/load/bin (`Model.lean:81-86`),
# `Binary` = add/sub/mul/max (:77-79), `Predicate` = lt/le/eq/ne (:70-75) over
# `Index` only, and `Instr` = index/assign/store/branch/jump/barrier/halt
# (:92-100).  A construct is *reader-only* when its value is a composition of
# those nodes and nothing else -- then only a Reader table row and a lowering
# are missing.  It is a *machine-model addition* when the value it denotes has
# no node in that list (an unary/transcendental op, a conversion, an integer
# comparison of loaded values, a select/phi, a cross-lane collective, a layout
# encoding, a register/asm value).  `lean/Lark/Nonlinear.lean` is a **second**
# pinned model (`LarkNonlinear`, namespace at :10) that `certificate.py:63`
# already selects when a translation carries an `un` node or `Binary.div`
# (`certificate.py:94-104`); it adds `Binary.div` (:82-83) and
# `Unary.exp/tanh/rsqrt/fromHalf/toHalf` (:86-87).  So for those five ops the
# constructor **already exists** and the work is to lower Loom onto that model,
# not to add Lean -- the class stays "machine-model addition" (the certificate
# switches model family, which is a semantics decision, not a table row), but
# `CLASS_EVIDENCE` says so, because it changes the cost of the fix.
#
# Two entries were removed here on 2026-12-08 because the model has no node
# behind them at all: `scalar.divf`, `scalar.minnumf`, `scf.select`,
# `vector.select`.  Evidence (each read, not remembered): no `div`/`min` (and
# no unary) constructor in `Model.lean:77-86`; `rg -c select lean/Lark/Model.lean
# lark_kernels/machine.py lark_kernels/ir.py` = 0 hits in all three; and
# `lark_kernels/loom.py`'s `assignment()` dispatch (:1788-1832) has no
# `scf.select`/`vector.select` arm, so both are refused `loom-op` today.  A
# div/float-min/select therefore cannot be "already in the pinned model".  (The
# three of them that DO have a home -- div in `LarkNonlinear.Binary.div`, and
# none for min or select -- are recorded in CLASS_EVIDENCE.)
READER_ONLY_OPS = {
    "index.add", "index.sub", "index.mul", "index.div", "index.rem", "index.cast",
    "index.constant", "index.assume", "index.cmp", "index.scale", "index.madd",
    "scalar.constant",
    "scalar.mulf", "scalar.addf", "scalar.subf", "scalar.fmaf", "scalar.maxnumf",
    "scalar.absf", "scalar.negf",
    "vector.splat", "vector.splatf", "vector.splati", "vector.addf", "vector.mulf",
    "vector.absf", "vector.fmaf", "vector.extract", "vector.slice",
    "vector.from_elements", "vector.reduce", "vector.store",
    "func.call", "buffer.view", "view.load", "view.store", "scf.for",
    "kernel.workgroup.id", "kernel.workitem.id", "kernel.subgroup.id",
    "kernel.subgroup.lane.id", "kernel.barrier",
    # `kernel.workgroup.id<z>` moved here from MACHINE_OPS on 2026-12-08: the
    # z axis landed as `bid / (gnx*gny)` on the existing `Index.div` (verifier
    # commit 25061c0), so no `Geometry` field and no new node was needed -- the
    # docs/43 §3.0 line that called it machine-model ("a grid z needs a third
    # factor") was wrong, and the census gated the construct as `loom-yz` on the
    # strength of it.  The name is kept in this table (not deleted) so a
    # historical `--json` dump still classifies; the census can no longer
    # produce it.
    "kernel.workgroup.id<z>",
    "kernel.return",
    "buffer.alloca", "scf.if", "scf.if-else",
    # --- classified 2026-12-08 (docs/43 ninth addendum): integer value ops and
    # element-list reassembly, i.e. the existing `Binary`/element-list nodes.
    # `Model.lean:77-79` is type-generic (`Expr.bin : Binary -> Expr -> Expr ->
    # Expr`, `Ops` :11-17), so an i32 add and an f32 add are the SAME node; the
    # scalar twins `scalar.addf/subf/mulf` are already reader-only above, and
    # the Reader carries a vector as its element list (docs/43 seventh
    # addendum), so a per-lane op is the scalar class.
    "scalar.addi", "scalar.subi", "scalar.muli", "scalar.maxsi",
    "vector.addi", "vector.subf", "vector.negf",
    # element-list reassembly, no arithmetic: `vector.iota` is `start + i*step`
    # per lane (Binary.add/mul, :78), `vector.interleave<d>`/`vector.concat`
    # permute/concatenate the element lists the Reader already holds
    # (loom/dialect/vector/defs.py:676-714, :1070-1113).
    "vector.iota", "vector.interleave", "vector.concat",
}
MACHINE_OPS = {
    # `index.min`/`index.max` stay listed here as the class of change that
    # landed them (new Index constructors, verifier commit 2cef4ec); since
    # then the Reader accepts both in the launch body, so they are in
    # ASSIGN_OPS and can no longer be a first gate.  `index.scale`/`index.madd`
    # were removed from this set: they landed as reader-only desugars
    # (commit b07577b) and listing them here under-reported acceptance
    # (docs/43 fourth addendum).  `kernel.subgroup.id` was removed for the
    # same reason: it landed as a reader-only lowering onto the existing
    # `Index.div` (`tid / warp`, the model's own wave formula -- docs/43
    # sixth addendum), and while it sat here the census called it a
    # machine-model addition against docs/43 §3's reader-only prose; the
    # disagreement is settled in favour of the prose.  `kernel.subgroup.lane.id`
    # was removed for the same reason one addendum later: it landed as a
    # reader-only lowering onto the existing `Index.mod` (`tid mod warp`, the
    # model's own lane residue -- docs/43 eighth addendum), which is the first
    # gate the sixth addendum handed off when `kernel.subgroup.id` moved the
    # wall onto it (64 kernels / 4,375 sites / 48.11 % of the APU program).
    "index.min", "index.max",
    "scalar.cmpi", "scalar.cmpf", "scalar.assume",
    "kernel.subgroup.shuffle", "kernel.subgroup.reduce",
    "kernel.subgroup.broadcast", "kernel.workgroup.reduce", "kernel.workgroup.scan",
    "kernel.workitem.id<y|z>",
    "vector.dot4i", "vector.table.lookup", "vector.dotf", "vector.mma",
    "vector.fragment", "vector.fragment.load", "vector.fragment.store",
    "vector.bitcast", "view.atomic.rmw",
    "scalar.andi", "scalar.xori", "scalar.ori", "scalar.shli", "scalar.shrui",
    "scalar.sitofp", "scalar.uitofp", "scalar.extf", "scalar.fptrunc",
    "scalar.bitcast", "scalar.extui", "scalar.expf", "scalar.logf",
    "scalar.logisticf", "scalar.rsqrtf", "scalar.sinf", "scalar.cosf", "scalar.tanhf",
    "scalar.sqrtf", "scalar.siluf",
    # --- moved here 2026-12-08 (docs/43 ninth addendum): reader-only was wrong.
    # `Model.lean:77-86` has no `div`, no `min` and no unary constructor at all,
    # and no `select` node exists in `Model.lean`, `machine.py` or `ir.py`
    # (0 hits in each); the Reader refuses both select forms `loom-op`
    # (`loom.py:1788-1832`).  `scalar.divf` is the one of the four whose
    # constructor exists in the *other* pinned model (`Nonlinear.lean:82-83`,
    # selected by `certificate.py:94-104`): the fix is to route the lowering
    # into a model that exists, not to add Lean -- see CLASS_EVIDENCE.
    "scalar.divf", "scalar.minnumf", "scf.select", "vector.select",
    # --- classified 2026-12-08 (docs/43 ninth addendum, the census's own
    # "unclassified" rows).  Every one needs a node `Model.lean:57-100` does not
    # have; the per-construct file:line is in CLASS_EVIDENCE below.
    # integer min (no `Binary.min`) and the i32/i8 conversions + rounding:
    "scalar.minsi", "scalar.trunci", "scalar.fptosi", "scalar.roundf",
    "vector.minnumf", "vector.fptosi", "vector.roundf", "vector.sitofp",
    "vector.extf", "vector.fptrunc",
    # integer comparison and bitwise/shift, per-lane (`Predicate` compares
    # `Index` only, and there is no bitwise node):
    "vector.cmpi", "vector.andi", "vector.ori", "vector.shrui", "vector.shli",
    # float division and the transcendentals, per-lane:
    "vector.divf", "vector.expf", "vector.exp2f", "scalar.exp2f",
    "vector.logisticf", "vector.tanhf", "vector.siluf",
    # control flow, encoding, cross-lane, asm:
    "scf.yield", "encoding.layout.strided", "kernel.subgroup.vote.any", "low.invoke",
}

# Constructs that stay explicitly **unclassified**, with the reason.  A class here
# would be a guess: `classify()` reports `unclassified` and the reason is printed
# by `--classes`, so the gap is visible instead of silently landing in a bucket.
UNCLASSIFIED_WHY = {
    "global.load": (
        "the global it loads (`@dsp_head_map`, llm.loom:58294/:63801/:63871) is "
        "declared in no def of the program (248 kernel.def + 29 func.def + 36 "
        "template.def + 1 low.func.def; no global.def), so whether it is a task "
        "buffer (reader-only, the `defarg:buffer` precedent) or a new memory "
        "space (`Model.lean:18-20` has global/shared/local only) cannot be "
        "decided from the program text"
    ),
}

# `construct -> file:line evidence` for the classes decided in the 2026-12-08
# census lane (the four moves above and the 37 former `unclassified` rows).
# Every value names something that was read, not remembered: the model node the
# lowering lands on (reader-only) or the node that does not exist
# (machine-model addition).  Printed by `--classes`, quoted in docs/43.
CLASS_EVIDENCE = {
    # -- reader-only: compositions of Model.lean nodes.
    "scalar.addi": "Model.lean:78 `Binary.add` (Expr.bin is type-generic, :81-86); the i32/f32 split is a reader map, not a node",
    "scalar.subi": "Model.lean:78 `Binary.sub`",
    "scalar.muli": "Model.lean:78 `Binary.mul`",
    "scalar.maxsi": "Model.lean:79 `Binary.max` over Int -- `Binary` is type-generic, so signed int max is the same node as float max",
    "vector.addi": "per-lane `Binary.add` (Model.lean:78); the Reader holds a vector as its element list (docs/43 seventh addendum)",
    "vector.subf": "per-lane `Binary.sub` (Model.lean:78); scalar.subf is reader-only above",
    "vector.negf": "per-lane `Binary.sub (lit 0) x` (Model.lean:78); scalar.negf is reader-only above",
    "vector.iota": "`start + i*step` per lane = `Binary.add`/`Binary.mul` (Model.lean:78); op at loom/dialect/vector/defs.py:676-714, program spelling llm.loom:1898 `vector.iota %c0_i32 step %c1_i32m`",
    "vector.interleave": "element-list permutation, no arithmetic (loom/dialect/vector/defs.py:1070-1113; llm.loom:1334 `vector.interleave<0>`)",
    "vector.concat": "element-list concatenation, no arithmetic; nothing to lower but the list",
    "kernel.workgroup.id<z>": "landed as `bid / (gnx*gny)` on the existing `Index.div` (Model.lean:64; verifier 25061c0) -- no `Geometry` field, contrary to the §3.0 row that kept it in MACHINE_OPS; the census can no longer emit it",
    # -- machine-model additions moved out of reader-only.
    "scalar.divf": "no `Binary.div` in Model.lean:77-79; `LarkNonlinear.Binary.div` DOES exist (Nonlinear.lean:82-83) and certificate.py:94-104 already switches to that model for a `bin` `div` -- so no new Lean, but the certificate's model family changes, which is not a table row",
    "scalar.minnumf": "no `Binary.min` anywhere (Model.lean:77-79, Nonlinear.lean:82-83); the `0 - max(0-a, 0-b)` desugar is exact for Int and not for floats (minnum vs min on NaN), so it is not a reader row",
    "scf.select": "no select node: 0 hits for `select` in Model.lean, machine.py, ir.py; `Expr` :81-86 cannot name it and `Instr` :92-100 has no phi. SDK: loom/dialect/scf/defs.py:187-216 (whole-value select, the reduction of yield-only scf.if regions)",
    "vector.select": "per-lane select, same missing node as scf.select; loom/dialect/vector/defs.py (lanewise mask select, distinct op from scf.select per scf defs.py:191-205)",
    "scalar.minsi": "no `Binary.min` (Model.lean:77-79); Integer-desugarable, but the float twin has no exact desugar, so one node serves both or neither",
    "scalar.trunci": "no conversion/unary node (Model.lean:81-86 Expr has no `un`; Nonlinear.lean:86-87 Unary has no integer conversion)",
    "scalar.fptosi": "no float->int conversion node (Model.lean:77-86; Nonlinear.lean:86-87)",
    "scalar.roundf": "no rounding node (Model.lean:77-86; Nonlinear.lean:86-87)",
    "vector.minnumf": "per-lane `scalar.minnumf`, which has no node (Model.lean:77-79)",
    "vector.fptosi": "per-lane `scalar.fptosi` (no conversion node)",
    "vector.roundf": "per-lane `scalar.roundf` (no rounding node)",
    "vector.sitofp": "per-lane `scalar.sitofp`, already machine-model above",
    "vector.extf": "per-lane `scalar.extf`, already machine-model above",
    "vector.fptrunc": "per-lane `scalar.fptrunc`, already machine-model above",
    "vector.cmpi": "per-lane `scalar.cmpi`, already machine-model: `Predicate` (Model.lean:70-75) compares `Index`, not loaded i32 values",
    "vector.andi": "per-lane bitwise and; no bitwise node anywhere (Model.lean:77-86); `scalar.andi` is already machine-model above",
    "vector.ori": "per-lane bitwise or; as vector.andi (`scalar.ori` machine-model above)",
    "vector.shrui": "per-lane shift; as vector.andi (`scalar.shrui` machine-model above)",
    "vector.shli": "per-lane shift; as vector.andi (`scalar.shli` machine-model above)",
    "vector.divf": "per-lane `scalar.divf` (no `Binary.div` in Model.lean:77-79; Nonlinear.lean:82-83 is the other model family)",
    "vector.expf": "per-lane exp: no unary in Model.lean (`Expr` :81-86); `LarkNonlinear.Unary.exp` exists (Nonlinear.lean:86-87) and certificate.py:94-104 selects that model for an `un` node -- no new Lean, a model-family decision (the `scalar.expf` row above has the same shape)",
    "vector.exp2f": "no `Unary.exp2` in either pinned model (Model.lean:81-86, Nonlinear.lean:86-87); exp(x*ln2) is a rounding argument, not an identity",
    "scalar.exp2f": "as vector.exp2f: no `Unary.exp2`",
    "vector.logisticf": "per-lane logistic; no node (Model.lean:81-86); `scalar.logisticf` is machine-model above",
    "vector.tanhf": "per-lane tanh; `LarkNonlinear.Unary.tanh` exists (Nonlinear.lean:86-87) -- same model-family note as vector.expf",
    "vector.siluf": "per-lane silu; no node (Model.lean:81-86); `scalar.siluf` is machine-model above",
    "scf.yield": "variadic value-forwarding terminator (loom/dialect/scf/defs.py:125-146): 2232 lines in the APU program, 0 of them operand-free, some forwarding three values (e.g. llm.loom:315, :914) -- forwarding a value out of a region needs the phi/select node the model lacks (Model.lean:81-86, :92-100)",
    "encoding.layout.strided": "explicit element-stride layout (loom/dialect/encoding/defs.py:909-938; llm.loom:1003 `[%n, %c1]`); `Model.lean:38-42` `Layout` has role/size only and `Location` (:22-27) has no stride, so the address algebra has no place for it",
    "kernel.subgroup.vote.any": "cross-lane predicate reduction (loom/dialect/kernel/defs.py:1138-1150); the model has per-thread registers only (`State.regs`, Model.lean:118) -- the same family as `kernel.subgroup.broadcast`, already machine-model above (docs/43 sixth addendum's paragraph)",
    "low.invoke": "the callee is a target-pinned inline-asm body: llm.loom:63944-63990 `low.func.def target<amdgpu.gfx11.generic.core> @g_nvfp4_deq16_low(...) asm { v_mov_b32 / v_perm_b32 / vgprs }` -- inlining does not help, since no Model.lean node names a vgpr or a `v_perm_b32`",
}
TASK_ONLY = "already binds (task authoring only)"


def classify(code: str, construct: str) -> str:
    if code == "(none)":
        return TASK_ONLY
    if construct.startswith("defarg:") or construct.startswith("view-dtype:"):
        return "reader-only"
    if construct in READER_ONLY_OPS:
        return "reader-only"
    if construct in MACHINE_OPS:
        return "machine-model addition"
    return "unclassified"


def block_end(lines, i):
    """Line index of the `}` that closes the block opened on line `i`."""
    depth, started = 0, False
    for j in range(i, len(lines)):
        for ch in lines[j]:
            if ch == "{":
                depth += 1
                started = True
            elif ch == "}":
                depth -= 1
        if started and depth == 0:
            return j
    return len(lines) - 1


ASSIGN_RE = re.compile(r"^\s*(?:%[A-Za-z0-9_]+(?:\s*,\s*%[A-Za-z0-9_]+)*)\s*=\s*([A-Za-z_][\w.]*)")
LEAD_RE = re.compile(r"^\s*([A-Za-z_][\w.]*)")
# A `kernel.def` declaration with its right-hand side kept whole, so the current
# grammar can be applied to the line (`%x = index.add %n, %c3 : index`).
DEF_DECL_RE = re.compile(r"^\s*(%[A-Za-z0-9_]+)\s*=\s*([A-Za-z_][\w.]*)\s*(.*)$")
DEF_CONST_RE = re.compile(r"^(\d+)\s*:\s*(index|offset)$")
DEF_OPERANDS_RE = re.compile(r"^(\S+)\s*,\s*(\S+)\s*:\s*(index|offset)$")


def def_header_args(header_line):
    """The `kernel.def` argument names written in the header (`(%n: index, ...)`).

    The argument list is the parentheses after `@name` -- `export("...")` comes
    first and its parentheses must not be mistaken for it.
    """
    m = re.search(r"@[A-Za-z_][\w]*\s*\(([^)]*)\)", header_line) or \
        re.search(r"\(([^)]*)\)$", header_line.strip().rstrip("{").strip())
    if not m:
        return []
    out = []
    for part in m.group(1).split(","):
        name = part.strip().split(":")[0].strip()
        if re.fullmatch(r"%[A-Za-z0-9_]+", name):
            out.append(name)
    return out


def def_operand(text, def_args, scope, L):
    """`(node, arg)` for a def-body operand written as text, or None.

    `arg` is the launch argument the operand depends on (None for a constant),
    exactly the pair `def_constant()` stores; `scope` holds the names the body has
    already declared, so a later line resolves an earlier one.
    """
    if re.fullmatch(r"\d+", text):
        return (L.node("const", int(text)), None)
    if text in def_args:
        return (L.node("var", text), text)
    return scope.get(text)


def def_body_gate(line, header_line, scope, L):
    """Apply the Reader's current def-body grammar (docs/44) to one line.

    Returns `(construct, where, code)`, or None when the line is accepted -- and
    when it is accepted, the declaration is added to `scope`, because the Reader
    resolves later statements against earlier ones.  The grammar itself is not
    restated here: `L.DEF_BINOPS`, `L.grid_form` and the operand rules are the
    Reader's, so the census cannot drift from the code it measures (the failure
    mode AGENTS.md calls "a plan note, not a measurement").
    """
    m = DEF_DECL_RE.match(line)
    if not m:
        return (line.split()[0], "defbody-raw", "loom-field")
    name, op, rest = m.groups()
    if op == "index.constant":
        cm = DEF_CONST_RE.match(rest)
        if not cm:
            return (op, "defbody-shape", "loom-field")
        if name not in scope:
            scope[name] = (L.node("const", int(cm.group(1))), None)
        return None
    if op in L.DEF_ID_OPS:
        # a workgroup/workitem id is computed FROM the grid: circular as a grid.
        return (op, "defbody", "loom-def-grid")
    if op not in L.DEF_BINOPS:
        # index.rem, index.mod, index.cast, view.load, scalar.constant, func.call
        return (op, "defbody", "loom-field")
    om = DEF_OPERANDS_RE.match(rest)
    if not om or om.group(3) != "index":
        return (op, "defbody-shape", "loom-field")
    left_text, right_text = om.group(1), om.group(2)
    left, right = def_operand(left_text, def_header_args(header_line), scope, L), None
    if left is None:
        return (op, "defbody-operand", "loom-field")
    right = def_operand(right_text, def_header_args(header_line), scope, L)
    if right is None:
        return (op, "defbody-operand", "loom-field")
    if op == "index.div" and (left[1] is None or right[0].op != "const"):
        # v0's rules, kept verbatim: the dividend must mention the argument and
        # the divisor must be a constant.
        return (op, "defbody-shape", "loom-field")
    nd = L.node(L.DEF_BINOPS[op], left[0], right[0])
    try:
        form = L.grid_form(nd, name)
    except L.Refusal:
        return (op, "defbody-grid", "loom-def-grid")
    if name not in scope:
        scope[name] = (L.node("const", form.b) if form.arg is None else nd, form.arg)
    return None
DIV_RE = re.compile(r"^%[A-Za-z0-9_]+ = index\.div %[A-Za-z0-9_]+, (%[A-Za-z0-9_]+|\d+) : index$")
DEF_RE = re.compile(r'export\("([^"]+)"\)')
LAUNCH_RE = re.compile(r"\s*kernel\.launch\s+@([A-Za-z0-9_]+)")
VIEW_DTYPE_RE = re.compile(r"view<[^>]*?(x[a-z][a-z0-9]*)>")


def launch_counts(program_lines, docs20):
    """Launch-site counts: docs/20's `launches` column when available."""
    counts = collections.Counter()
    if docs20 and os.path.isfile(docs20):
        for line in open(docs20, encoding="utf-8", errors="replace"):
            if line.startswith("| `"):
                parts = [p.strip() for p in line.split("|")]
                if len(parts) > 3:
                    try:
                        counts[parts[1].strip("`")] = int(parts[3])
                    except ValueError:
                        pass
    if counts:
        return counts
    for line in program_lines:
        m = LAUNCH_RE.match(line)
        if m:
            counts[m.group(1)] += 1
    return counts


def kernel_defs(lines):
    """`(line_index, name)` for every `kernel.def` header, in source order."""
    return [(i, m.group(1)) for i, line in enumerate(lines)
            if line.startswith("kernel.def") and (m := DEF_RE.search(line))]


def scan_kernel(lines, i, name, assign_ops, def_grammar, loom_module):
    """Every construct of the `kernel.def` at line `i`, in source order.

    Yields `(line_no, op, where, status, code)`: `status` is `accept` or
    `refuse`, and a refuse entry carries the same code the census reports as
    a gate.  This is the one scan both views come from -- `census()` keeps the
    refuse entries (the docs/43 §2.2 gate list, whose earliest entry is the
    kernel's first gate), `--all-constructs` keeps all of them.  The second
    view exists because the first counts the *first* refusal only: clearing
    one construct moves the wall to the next, so a fix-class ranking built on
    first gates never reflects constructs a kernel would meet later (the
    premise `loom-optimized:tools/c2/kv-path-gates-20261207/NOTES.md` measures on the KV
    address path).

    Span: the `kernel.def` signature line, the def body and the launch body
    (the `} launch(` line itself excluded, as in the historical `census()`);
    `kernel.launch.config` lines are the launch grammar itself, not reader
    constructs, and are skipped in both views.  The refusal rules are the
    historical `census()`'s, moved here unchanged -- same sets, same codes,
    same `break` after a bad signature argument.
    """
    end = block_end(lines, i)
    # read() parses the signature first.  v0 accepted `index`-typed arguments
    # only; the current Reader also accepts `buffer` (loom.DEF_ARG_TYPES,
    # docs/43 seventh addendum), so in `current` mode the accepted set is
    # asked of the Reader rather than copied here -- the same reason
    # ASSIGN_OPS is cross-checked against the Reader's tables instead of
    # being maintained twice.
    accepted = loom_module.DEF_ARG_TYPES if loom_module else ("index",)
    for m in re.finditer(r"%[A-Za-z0-9_]+:\s*(\w+)", lines[i]):
        if m.group(1) not in accepted:
            yield (i + 1, f"defarg:{m.group(1)}", "signature", "refuse", "loom-field")
            break
        yield (i + 1, f"defarg:{m.group(1)}", "signature", "accept", None)
    lb = next((j for j in range(i, end + 1) if re.match(r"\}\s*launch\(", lines[j])), None)
    def_scope = {}  # the kernel's own declarations, rebuilt per block
    for j in range(i + 1, lb if lb else end + 1):                     # kernel.def body
        s = lines[j].strip()
        if not s or s.startswith("//") or s.startswith("kernel.launch.config"):
            continue
        if def_grammar == "v0":
            m = ASSIGN_RE.match(s)
            if not m:
                yield (j + 1, s.split()[0], "defbody-raw", "refuse", "loom-field")
                continue
            op = m.group(1)
            if op not in DEF_BODY_OPS_V0:
                yield (j + 1, op, "defbody", "refuse", "loom-field")
            elif op == "index.div" and not DIV_RE.match(s):
                yield (j + 1, "index.div", "defbody-shape", "refuse", "loom-field")
            else:
                yield (j + 1, op, "defbody", "accept", None)
            continue
        gate = def_body_gate(s, lines[i], def_scope, loom_module)
        if gate:
            yield (j + 1, gate[0], gate[1], "refuse", gate[2])
        else:
            m = ASSIGN_RE.match(s)
            yield (j + 1, m.group(1) if m else s.split()[0], "defbody", "accept", None)
    for j in range(lb + 1, end + 1) if lb else range(i + 1, end + 1):  # launch body
        s = lines[j].strip()
        if not s or s.startswith("//"):
            continue
        if s.startswith("} else"):
            yield (j + 1, "scf.if-else", "else", "refuse", "loom-else")
            continue
        if s.startswith("}"):
            continue
        m = ASSIGN_RE.match(s)
        if m:
            op = m.group(1)
            # The z workgroup axis is NOT a gate: the Reader accepts
            # `kernel.workgroup.id<z>` (z landed as `bid / (gnx*gny)` on the
            # existing `Index.div`, verifier commit 25061c0;
            # `loom.py:1139` `if axis not in {"x", "y", "z"}` is the only axis
            # check left) and `kernel.workgroup.id` is in `ASSIGN_OPS`.
            # The census gated it as `loom-yz` until 2026-12-08 and six (11)
            # union kernels' first gate was this artefact -- see docs/43 ninth
            # addendum.  A workITEM id is still x-only (`loom.py:1130`, refusal
            # `loom-yz`), so that row stays.  The Reader's remaining y/z
            # refusals -- a non-constant y/z workgroup count, or a symbolic x
            # with no pinned grid (`loom.py:1133-1146`, `loom-symbolic-launch`)
            # -- are task/shape-dependent and are counted with the rest of that
            # family (docs/43 §3: never as a static gate).
            if op == "kernel.workitem.id" and ("id<y>" in s or "id<z>" in s):
                yield (j + 1, "kernel.workitem.id<y|z>", "axis", "refuse", "loom-yz")
            elif op not in assign_ops:
                yield (j + 1, op, "assign", "refuse", "loom-op")
            else:
                yield (j + 1, op, "assign", "accept", None)
        else:
            m2 = LEAD_RE.match(s)
            if m2 and "." in m2.group(1):
                if m2.group(1) not in STMT_OPS:
                    yield (j + 1, m2.group(1), "stmt", "refuse", "loom-field")
                else:
                    yield (j + 1, m2.group(1), "stmt", "accept", None)
        for dt in VIEW_DTYPE_RE.findall(s):                            # DTYPES check
            if dt[1:] not in DTYPES:
                yield (j + 1, f"view-dtype:{dt[1:]}", "dtype", "refuse", "loom-dtype")


def census(lines, launch, assign_ops, def_grammar="v0"):
    """rows[name] = {'def': line, 'launches': n, 'gates': [(line, op, where, code), ...]}

    `assign_ops` is the accepted launch-body assignment set; every other op on
    a launch-body line is a `loom-op` refusal.  The scan is `scan_kernel()`;
    this keeps its refuse entries sorted by line, which is the docs/43 §2.2
    gate list whose earliest entry is the kernel's first gate.
    """
    rows = {}
    loom_module = reader_module() if def_grammar != "v0" else None
    if def_grammar != "v0" and loom_module is None:
        raise SystemExit(
            "--def-grammar current needs the lark checkout (third_party/lark or "
            "tmp/lark); use --def-grammar v0 to measure the historical rule"
        )
    for i, name in kernel_defs(lines):
        gates = sorted((ln, op, where, code)
                       for (ln, op, where, status, code)
                       in scan_kernel(lines, i, name, assign_ops, def_grammar, loom_module)
                       if status == "refuse")
        rows[name] = {"def": i + 1, "launches": launch.get(name, 0), "gates": gates,
                      "first_class": row_class(gates)}
    return rows


def row_class(gates):
    """The fix class of a row's FIRST gate, stored in the `--json` dump.

    Written into every row so two dumps can be compared on class as well as on
    gates (`--compare`): a pure reclassification then shows up as 'same gate,
    class reader-only -> machine-model addition' instead of as 'no difference'.
    An older dump has no `first_class`; `--compare` recomputes it from the
    current tables and says which side it did that for.
    """
    if not gates:
        return TASK_ONLY
    return classify(gates[0][3], gates[0][1])


def class_split(rows, total):
    """docs/43 §2.4 -- first-gated kernels grouped by fix class."""
    kernels = collections.Counter()
    sites = collections.Counter()
    for r in rows.values():
        k = r.get("first_class") or row_class(r["gates"])
        kernels[k] += 1
        sites[k] += r["launches"]
    return {k: (kernels[k], sites[k], 100.0 * sites[k] / total if total else 0.0)
            for k in kernels}


def all_construct_rows(lines, launch, assign_ops, def_grammar="current"):
    """Like `census()`, but each row also carries `constructs`: every entry
    `scan_kernel()` yielded, accepted and refused, in source order."""
    rows = {}
    loom_module = reader_module() if def_grammar != "v0" else None
    if def_grammar != "v0" and loom_module is None:
        raise SystemExit(
            "--def-grammar current needs the lark checkout (third_party/lark or "
            "tmp/lark); use --def-grammar v0 to measure the historical rule"
        )
    for i, name in kernel_defs(lines):
        entries = list(scan_kernel(lines, i, name, assign_ops, def_grammar, loom_module))
        rows[name] = {
            "def": i + 1,
            "launches": launch.get(name, 0),
            "gates": sorted((ln, op, where, code)
                            for (ln, op, where, status, code) in entries
                            if status == "refuse"),
            "constructs": [list(e) for e in entries],
        }
    return rows


def first_gate_label(r):
    """The first-gate summary string for a row: `code/construct @line`, or `binds`."""
    if not r["gates"]:
        return "binds"
    g = r["gates"][0]
    return f"{g[3]}/{g[1]} @line {g[0]}"


def distinct_constructs(entry_list):
    """Distinct ops in first-appearance order: `order` (list of ops), `seen`
    (op -> [count, status, code, where, first_line]).  An op that appears in
    both an accepted and a refused position (`scf.if`: statement form accepted,
    assignment/value form refused) reports `refuse`, with the FIRST refusal's
    code/where/line: a construct that blocks the kernel at any position blocks
    it, which is the view this mode exists for."""
    seen, order = {}, []
    for (ln, op, where, status, code) in entry_list:
        if op not in seen:
            seen[op] = [0, status, code, where, ln]
            order.append(op)
        seen[op][0] += 1
        if status == "refuse" and seen[op][1] != "refuse":
            seen[op][1], seen[op][2], seen[op][3], seen[op][4] = "refuse", code, where, ln
    return order, seen


def print_all_constructs(rows, total=None):
    """The `--all-constructs` view: every construct each kernel uses, source
    order, first gate marked.  Per-kernel rows sorted by launch sites."""
    print(f"\n=== all constructs per kernel ({len(rows)} kernels) ===")
    for name in sorted(rows, key=lambda n: (-rows[n]["launches"], n)):
        r = rows[name]
        share = f", {100.0 * r['launches'] / total:.2f}%" if total else ""
        print(f"\n{name}  [kernel.def @line {r['def']}, {r['launches']} launch sites{share};"
              f" first gate: {first_gate_label(r)}]")
        order, seen = distinct_constructs(r["constructs"])
        fg = r["gates"][0] if r["gates"] else None
        print(f"  {'line':>7s}  {'op':42s} {'where':10s} {'status':6s} {'code':16s} class")
        for op in order:
            cnt, status, code, where, ln = seen[op]
            cls = "accepted" if status == "accept" else classify(code, op)
            mark = "   <== FIRST GATE" if fg and status == "refuse" and op == fg[1] else ""
            print(f"  {ln:7d}  {op:42s} {where:10s} {status:6s} {str(code or '-'):16s}"
                  f" {cls}{mark}  x{cnt}")


def by_code(rows, total):
    """docs/43 §2.2 -- one row per refusal code: kernels and launch sites."""
    per_code = collections.defaultdict(lambda: [set(), 0])
    for name, r in rows.items():
        codes = {g[3] for g in r["gates"]}
        for code in codes:
            per_code[code][0].add(name)
            per_code[code][1] += r["launches"]
    return {c: (len(v[0]), v[1], 100.0 * v[1] / total if total else 0.0)
            for c, v in per_code.items()}


def first_gates(rows, total):
    """docs/43 §2.2/§2.3 -- the EARLIEST gate per kernel, by (code, construct)."""
    counter = collections.Counter(
        (r["gates"][0][3], r["gates"][0][1]) for r in rows.values() if r["gates"]
    )
    out = {}
    for key, k in counter.items():
        sites = sum(r["launches"] for r in rows.values()
                    if r["gates"] and (r["gates"][0][3], r["gates"][0][1]) == key)
        out[key] = (k, sites, 100.0 * sites / total if total else 0.0)
    n = sum(1 for r in rows.values() if not r["gates"])
    s = sum(r["launches"] for r in rows.values() if not r["gates"])
    out[("(none)", "binds at first")] = (n, s, 100.0 * s / total if total else 0.0)
    return out


def occurrences(rows, total):
    """docs/43 amendment -- EVERY gate per kernel, not only the first."""
    by = collections.defaultdict(list)
    for name, r in rows.items():
        for key in {(g[3], g[1]) for g in r["gates"]}:
            by[key].append(name)
    return {k: (len(v), sum(rows[n]["launches"] for n in v),
                100.0 * sum(rows[n]["launches"] for n in v) / total if total else 0.0)
            for k, v in by.items()}


def print_first_gate_table(before, after, label_before, label_after):
    print(f"\n=== first gate: {label_before} vs {label_after} ===")
    print(f"{'code':12s} {'construct':28s} {label_before:>18s} {label_after:>18s}")
    keys = sorted(set(before) | set(after), key=lambda k: -before.get(k, (0, 0, 0.0))[1])
    for k in keys:
        b = before.get(k, (0, 0, 0.0))
        a = after.get(k, (0, 0, 0.0))
        print(f"{k[0]:12s} {k[1]:28s} {b[0]:5d} {b[1]:6d} {b[2]:5.2f}%  "
              f"{a[0]:5d} {a[1]:6d} {a[2]:5.2f}%")


# ---------------------------------------------------------------------------
# --compare: two `--json` dumps in, one diff out.
#
# Why this is a mode and not a paste: two lanes on 2026-12-08 each wrote an
# ad-hoc importer to diff a census against a `--without` run, and both had to
# re-derive the row shape (`--json` writes `{name: {def, launches, gates,
# first_class?}}`) by hand.  Both sides may be: a current dump, a `--without`
# dump, or a dump written before `first_class` existed -- a missing
# `first_class` is recomputed from this script's tables and labelled, never
# assumed.  Classes are compared as recorded, so a pure reclassification (a
# construct moving table) is visible as "same gate, class X -> Y".
# ---------------------------------------------------------------------------
def load_census(path):
    """One `--json` row dump, with the shape checked loudly."""
    try:
        with open(path, encoding="utf-8") as fh:
            rows = json.load(fh)
    except OSError as e:
        raise SystemExit(f"--compare {path}: {e}")
    except json.JSONDecodeError as e:
        raise SystemExit(f"--compare {path}: not JSON ({e})")
    if not isinstance(rows, dict) or not rows:
        raise SystemExit(f"--compare {path}: expected a non-empty object of kernel rows")
    sample = next(iter(rows.values()))
    if not isinstance(sample, dict) or "gates" not in sample or "launches" not in sample:
        raise SystemExit(
            f"--compare {path}: rows are not census rows (need 'gates' and 'launches'; "
            f"got keys {sorted(sample) if isinstance(sample, dict) else type(sample).__name__})"
        )
    return rows


def gate_label(g):
    return f"{g[3]}/{g[1]} @line {g[0]}" if g else "binds"


def compare(path_a, path_b):
    """Diff two census dumps: kernels, first gates, first-gate table, classes."""
    a, b = load_census(path_a), load_census(path_b)
    ta = sum(r["launches"] for r in a.values())
    tb = sum(r["launches"] for r in b.values())
    recomputed = [lab for lab, rows in (("A", a), ("B", b))
                  if any("first_class" not in r for r in rows.values())]
    print(f"=== compare ===\nA: {path_a}  {len(a)} kernels, {ta} sites"
          f"\nB: {path_b}  {len(b)} kernels, {tb} sites")
    if recomputed:
        print(f"note: {', '.join(recomputed)} carried no `first_class` in some rows; "
              f"class computed from this script's current tables")
    only_a = sorted(set(a) - set(b))
    only_b = sorted(set(b) - set(a))
    for label, names, rows in (("only in A", only_a, a), ("only in B", only_b, b)):
        print(f"kernels {label}: {len(names)}"
              + ("".join(f"\n  {n} ({rows[n]['launches']} sites)" for n in names) or ""))

    changed = []
    for name in sorted(set(a) & set(b)):
        ra, rb = a[name], b[name]
        ga = ra["gates"][0] if ra["gates"] else None
        gb = rb["gates"][0] if rb["gates"] else None
        if ga == gb:
            continue
        changed.append((name, ra, rb, ga, gb))
    changed.sort(key=lambda t: -(t[1]["launches"] + t[2]["launches"]))
    moved_sites = sum(t[1]["launches"] for t in changed)
    print(f"\nfirst gate changed: {len(changed)} kernels ({moved_sites} sites in A)")
    for name, ra, rb, ga, gb in changed:
        ca = ra.get("first_class") or row_class(ra["gates"])
        cb = rb.get("first_class") or row_class(rb["gates"])
        cls = f"  [class {ca} -> {cb}]" if ca != cb else ""
        print(f"  {name:44s} {ra['launches']:5d} sites  "
              f"A: {gate_label(ga):38s} -> B: {gate_label(gb)}{cls}")

    # a kernel whose gate did not move but whose CLASS did (pure reclassification)
    reclass = []
    for name in sorted(set(a) & set(b)):
        ra, rb = a[name], b[name]
        if (ra["gates"][:1] or [None]) == (rb["gates"][:1] or [None]):
            ca = ra.get("first_class") or row_class(ra["gates"])
            cb = rb.get("first_class") or row_class(rb["gates"])
            if ca != cb:
                reclass.append((name, ra, ca, cb))
    print(f"\nsame first gate, class changed: {len(reclass)} kernels")
    if reclass:
        groups = collections.Counter((ca, cb, (ra["gates"][0][3], ra["gates"][0][1])
                                      if ra["gates"] else ("(none)", "binds"))
                                     for _, ra, ca, cb in reclass)
        sites = collections.Counter()
        for _, ra, ca, cb in reclass:
            sites[(ca, cb, (ra["gates"][0][3], ra["gates"][0][1]) if ra["gates"]
                   else ("(none)", "binds"))] += ra["launches"]
        for key, k in groups.most_common():
            print(f"  {key[2][0]:12s} {key[2][1]:30s} {k:4d} kernels {sites[key]:6d} sites"
                  f"  {key[0]} -> {key[1]}")

    print_first_gate_table(first_gates(a, ta), first_gates(b, tb), "A", "B")
    sa, sb = class_split(a, ta), class_split(b, tb)
    print("\n=== fix-class split (docs/43 \u00a72.4) ===")
    print(f"{'class':30s} {'A kernels':>10s} {'A sites':>9s} {'A share':>8s}"
          f" {'B kernels':>10s} {'B sites':>9s} {'B share':>8s}")
    for k in sorted(set(sa) | set(sb), key=lambda k: -(sa.get(k, (0, 0, 0.0))[1])):
        ka, kb = sa.get(k, (0, 0, 0.0)), sb.get(k, (0, 0, 0.0))
        print(f"{k:30s} {ka[0]:10d} {ka[1]:9d} {ka[2]:7.2f}% {kb[0]:10d} {kb[1]:9d} "
              f"{kb[2]:7.2f}%")
    return 0


def print_classes(only=()):
    """The fix-class table with the file:line evidence behind each row.

    No program needed: this is the script's own classification, printed so a
    class can be checked against the model without reading this file.  Rows are
    grouped reader-only / machine-model / unclassified; `--classes OP ...`
    narrows the output to the given constructs.
    """
    def line(construct, klass, note):
        print(f"  {construct:32s} {klass:24s} {note or '(no note)'}")

    wanted = set(only or ())
    groups = (
        ("reader-only (needs a Reader table row + lowering, no Lean)", READER_ONLY_OPS),
        ("machine-model addition (needs a new Lean constructor or semantics)", MACHINE_OPS),
        ("unclassified (a class here would be a guess)", set(UNCLASSIFIED_WHY)),
    )
    seen = set()
    for title, ops in groups:
        ops = sorted(ops & wanted) if wanted else sorted(ops)
        if not ops:
            continue
        print(f"=== {title} ===")
        for op in ops:
            klass = ("reader-only" if op in READER_ONLY_OPS
                     else "machine-model addition" if op in MACHINE_OPS
                     else "unclassified")
            line(op, klass, CLASS_EVIDENCE.get(op) or UNCLASSIFIED_WHY.get(op, ""))
            seen.add(op)
        print()
    missing = sorted(wanted - seen)
    if missing:
        print(f"not in any class table: {', '.join(missing)}")
        return 1
    return 0


# ---------------------------------------------------------------------------
# --selftest: one desugared op (accepted; verifier b07577b for scale/madd,
# 2cef4ec for min/max), two reader-only coordinate reads (accepted; the
# verifier tree's `subgroup_id` and `subgroup_lane_id`, docs/43 sixth and
# eighth addenda), the two vector literal producers (accepted; `vector_splat`,
# docs/43 seventh addendum), and one still-refused op (scalar.cmpi, a
# machine-model addition per docs/43 §3.0).
# Syntax is copied from the deployed APU program (c8ab834b: index.scale at :17,
# index.madd at :32, index.min at :899, scalar.cmpi at :311, kernel.subgroup.id
# at :816, kernel.subgroup.lane.id at :818, vector.splatf at :39127,
# vector.splati at :125) so the fixtures cannot drift from what the Reader must
# face.  The census-level checks need no Reader; the Reader cross-checks run
# and must pass when the lark checkout is present, and are named skips when it
# is not.
# ---------------------------------------------------------------------------
SELFTEST_KERNELS = [
    ("k_scale", """\
kernel.def export("k_scale") @k_scale(%a: index) {
  %c1 = index.constant 1 : index
  %c8 = index.constant 8 : index
  %c32 = index.constant 32 : index
  kernel.launch.config workgroups(%c8, %c1, %c1) workgroup_size(%c32, %c1, %c1) : index
} launch(%a_arg: index) {
  %tid = kernel.workitem.id<x> : index
  %e = index.constant 8 : index
  %c8 = index.constant 8 : index
  %off = index.scale %tid, %e : index, offset -> offset
  %addr = index.madd %tid, %c8, %e : index
  %lo = index.min %tid, %e : index
  %hi = index.max %tid, %e : index
  kernel.return
}""", "accept"),
    ("k_subgroup", """\
kernel.def export("k_subgroup") @k_subgroup(%a: index) {
  %c1 = index.constant 1 : index
  %c8 = index.constant 8 : index
  %c32 = index.constant 32 : index
  kernel.launch.config workgroups(%c8, %c1, %c1) workgroup_size(%c32, %c1, %c1) : index
} launch(%a_arg: index) {
  %tid = kernel.workitem.id<x> : index
  %sg = kernel.subgroup.id : index
  kernel.return
}""", "accept"),
    # The sibling read the deployed kernels pair with `kernel.subgroup.id`
    # (apu/llm.loom:816-818): the lane index within the wave, `tid mod warp`
    # on the existing `Index.mod` (docs/43 eighth addendum).
    ("k_lane", """\
kernel.def export("k_lane") @k_lane(%a: index) {
  %c1 = index.constant 1 : index
  %c8 = index.constant 8 : index
  %c32 = index.constant 32 : index
  kernel.launch.config workgroups(%c8, %c1, %c1) workgroup_size(%c32, %c1, %c1) : index
} launch(%a_arg: index) {
  %tid = kernel.workitem.id<x> : index
  %lane = kernel.subgroup.lane.id : index
  kernel.return
}""", "accept"),
    # Both vector literal producers, spelled as the deployed program spells
    # them (apu/llm.loom:39127 `vector.splatf`, :125 `vector.splati`); the
    # value is an attribute, so the kernel needs no operands and no buffers.
    ("k_splat", """\
kernel.def export("k_splat") @k_splat(%a: index) {
  %c1 = index.constant 1 : index
  %c8 = index.constant 8 : index
  %c32 = index.constant 32 : index
  kernel.launch.config workgroups(%c8, %c1, %c1) workgroup_size(%c32, %c1, %c1) : index
} launch(%a_arg: index) {
  %sc = vector.splatf 0.4472135954999579 : vector<4xf32>
  %nibble_mask = vector.splati 252645135 : vector<8xi32>
  kernel.return
}""", "accept"),
    ("k_cmpi", """\
kernel.def export("k_cmpi") @k_cmpi(%a: index) {
  %c1 = index.constant 1 : index
  %c8 = index.constant 8 : index
  %c32 = index.constant 32 : index
  kernel.launch.config workgroups(%c8, %c1, %c1) workgroup_size(%c32, %c1, %c1) : index
} launch(%a_arg: index) {
  %tid = kernel.workitem.id<x> : index
  %e = index.constant 8 : index
  %flag = scalar.cmpi eq, %tid, %e : i32
  kernel.return
}""", "refuse"),
    # A multi-construct kernel for the `--all-constructs` view: three accepted
    # constructs, three refusals of two fix classes, ordered so the first gate
    # (scalar.cmpi, an assign-level machine-model op) is NOT the last refusal
    # (scf.for, a stmt-level reader-only op).  `func.call` is the op the KV
    # address path enters through (`@g_kv_offset8` at apu/llm.loom:37): refused
    # today as `loom-op`, classified reader-only because the fix is inlining,
    # which is why the all-constructs view must list refusals *after* the first
    # gate, not stop at it.
    ("k_multi", """\
kernel.def export("k_multi") @k_multi(%a: index) {
  %c1 = index.constant 1 : index
  %c8 = index.constant 8 : index
  %c32 = index.constant 32 : index
  kernel.launch.config workgroups(%c8, %c1, %c1) workgroup_size(%c32, %c1, %c1) : index
} launch(%a_arg: index) {
  %tid = kernel.workitem.id<x> : index
  %e = index.constant 8 : index
  %off = index.scale %tid, %e : index, offset -> offset
  %flag = scalar.cmpi eq, %tid, %e : i32
  %fn = func.call @g_kv_offset8(%tid) : (index) -> (offset)
  scf.for %i = %e to %e step %e {
  }
  kernel.return
}""", "refuse"),
    # The z workgroup axis (docs/43 ninth addendum, defect 1).  The Reader has
    # accepted it since verifier 25061c0 (`workgroup_axis()`, `loom.py:1139`
    # `axis not in {"x", "y", "z"}` is the only axis check left), so the kernel
    # must bind; the census gated it `loom-yz` until 2026-12-08.  Geometry is
    # 1 x 2 x 4 = 8 workgroups x 32 threads, inside the bounded profile, so the
    # Reader cross-check can read it too.  Line spellings are the deployed
    # program's (apu/llm.loom:42888 `%sp_id = kernel.workgroup.id<z>`).
    ("k_zaxis", """\
kernel.def export("k_zaxis") @k_zaxis(%a: index) {
  %c1 = index.constant 1 : index
  %c2 = index.constant 2 : index
  %c4 = index.constant 4 : index
  %c32 = index.constant 32 : index
  kernel.launch.config workgroups(%c1, %c2, %c4) workgroup_size(%c32, %c1, %c1) : index
} launch(%a_arg: index) {
  %gx = kernel.workgroup.id<x> : index
  %gy = kernel.workgroup.id<y> : index
  %gz = kernel.workgroup.id<z> : index
  kernel.return
}""", "accept"),
    # The negative control for the line above: the workITEM id is still x-only
    # (`loom.py:1130`, refusal `loom-yz`), so this one must refuse, and it must
    # refuse with the same code the removed workgroup rule used -- if this ever
    # stops refusing, the axis rule was deleted rather than narrowed.
    ("k_workitem_z", """\
kernel.def export("k_workitem_z") @k_workitem_z(%a: index) {
  %c1 = index.constant 1 : index
  %c2 = index.constant 2 : index
  %c4 = index.constant 4 : index
  %c32 = index.constant 32 : index
  kernel.launch.config workgroups(%c1, %c2, %c4) workgroup_size(%c32, %c1, %c1) : index
} launch(%a_arg: index) {
  %tz = kernel.workitem.id<z> : index
  kernel.return
}""", "refuse"),
    # The four constructs moved out of reader-only on 2026-12-08 (defect 2): the
    # model has no node behind any of them, so the census must call them
    # machine-model additions and the Reader must refuse them `loom-op`.  One
    # kernel per construct keeps the negative control per construct: if any of
    # them goes back into READER_ONLY_OPS, that construct's class check fails by
    # name.  Spellings: llm.loom:2388 (scalar.divf), :31587 (scalar.minnumf),
    # :83 (scf.select), :2211 (vector.select).
    ("k_select", """\
kernel.def export("k_select") @k_select(%a: index) {
  %c1 = index.constant 1 : index
  %c8 = index.constant 8 : index
  %c32 = index.constant 32 : index
  kernel.launch.config workgroups(%c8, %c1, %c1) workgroup_size(%c32, %c1, %c1) : index
} launch(%a_arg: index) {
  %tid = kernel.workitem.id<x> : index
  %mask = index.cmp lt, %tid, %tid : index
  %picked = scf.select %mask, %tid, %tid : index
  kernel.return
}""", "refuse"),
]


def selftest():
    npass = nfail = nskip = 0

    def check(name, ok, detail=""):
        nonlocal npass, nfail
        if ok:
            npass += 1
            print(f"  [pass] {name}" + (f" -- {detail}" if detail else ""))
        else:
            nfail += 1
            print(f"  [FAIL] {name}" + (f" -- {detail}" if detail else ""))

    print("--selftest: reader refusal census (op classification)")
    new_ops = ("index.scale", "index.madd", "index.min", "index.max")
    check("ASSIGN_OPS accepts the four new ops",
          all(op in ASSIGN_OPS for op in new_ops),
          "missing: " + ", ".join(op for op in new_ops if op not in ASSIGN_OPS)
          if any(op not in ASSIGN_OPS for op in new_ops) else "")
    check("ASSIGN_OPS accepts kernel.subgroup.id (sixth-addendum landing)",
          "kernel.subgroup.id" in ASSIGN_OPS)
    check("ASSIGN_OPS accepts kernel.subgroup.lane.id (eighth-addendum landing)",
          "kernel.subgroup.lane.id" in ASSIGN_OPS)
    check("ASSIGN_OPS accepts vector.splatf/vector.splati (seventh-addendum landing)",
          "vector.splatf" in ASSIGN_OPS and "vector.splati" in ASSIGN_OPS,
          "missing: " + ", ".join(op for op in ("vector.splatf", "vector.splati")
                                  if op not in ASSIGN_OPS)
          if any(op not in ASSIGN_OPS for op in ("vector.splatf", "vector.splati")) else "")
    check("index.scale/index.madd classified reader-only (b07577b desugars)",
          classify("loom-op", "index.scale") == "reader-only"
          and classify("loom-op", "index.madd") == "reader-only")
    check("kernel.subgroup.id classified reader-only (tid / warp on the existing algebra)",
          classify("loom-op", "kernel.subgroup.id") == "reader-only")
    check("kernel.subgroup.lane.id classified reader-only (tid mod warp on the existing algebra)",
          classify("loom-op", "kernel.subgroup.lane.id") == "reader-only")
    check("scalar.cmpi still classified machine-model addition",
          classify("loom-op", "scalar.cmpi") == "machine-model addition")

    # ------------------------------------------------------------------
    # The 2026-12-08 census lane (docs/43 ninth addendum): every construct whose
    # class this lane decided is asserted IN ITS NEW CLASS, one check per
    # construct, so a revert fails by name instead of by count.
    # ------------------------------------------------------------------
    class_changes = [   # (construct, code as the census reports it, expected class)
        ("kernel.workgroup.id<z>", "loom-yz", "reader-only"),
        ("scalar.divf", "loom-op", "machine-model addition"),
        ("scalar.minnumf", "loom-op", "machine-model addition"),
        ("scf.select", "loom-op", "machine-model addition"),
        ("vector.select", "loom-op", "machine-model addition"),
        # the 10 former-unclassified constructs that are reader-only
        ("scalar.addi", "loom-op", "reader-only"),
        ("scalar.subi", "loom-op", "reader-only"),
        ("scalar.muli", "loom-op", "reader-only"),
        ("scalar.maxsi", "loom-op", "reader-only"),
        ("vector.addi", "loom-op", "reader-only"),
        ("vector.subf", "loom-op", "reader-only"),
        ("vector.negf", "loom-op", "reader-only"),
        ("vector.iota", "loom-op", "reader-only"),
        ("vector.interleave", "loom-op", "reader-only"),
        ("vector.concat", "loom-op", "reader-only"),
        # ... and the 26 that are machine-model additions
        ("scalar.minsi", "loom-op", "machine-model addition"),
        ("scalar.trunci", "loom-op", "machine-model addition"),
        ("scalar.fptosi", "loom-op", "machine-model addition"),
        ("scalar.roundf", "loom-op", "machine-model addition"),
        ("scalar.exp2f", "loom-op", "machine-model addition"),
        ("vector.minnumf", "loom-op", "machine-model addition"),
        ("vector.fptosi", "loom-op", "machine-model addition"),
        ("vector.roundf", "loom-op", "machine-model addition"),
        ("vector.sitofp", "loom-op", "machine-model addition"),
        ("vector.extf", "loom-op", "machine-model addition"),
        ("vector.fptrunc", "loom-op", "machine-model addition"),
        ("vector.cmpi", "loom-op", "machine-model addition"),
        ("vector.andi", "loom-op", "machine-model addition"),
        ("vector.ori", "loom-op", "machine-model addition"),
        ("vector.shrui", "loom-op", "machine-model addition"),
        ("vector.shli", "loom-op", "machine-model addition"),
        ("vector.divf", "loom-op", "machine-model addition"),
        ("vector.expf", "loom-op", "machine-model addition"),
        ("vector.exp2f", "loom-op", "machine-model addition"),
        ("vector.logisticf", "loom-op", "machine-model addition"),
        ("vector.tanhf", "loom-op", "machine-model addition"),
        ("vector.siluf", "loom-op", "machine-model addition"),
        ("scf.yield", "loom-field", "machine-model addition"),
        ("encoding.layout.strided", "loom-op", "machine-model addition"),
        ("kernel.subgroup.vote.any", "loom-op", "machine-model addition"),
        ("low.invoke", "loom-op", "machine-model addition"),
        # and the one that stays explicitly unclassified
        ("global.load", "loom-op", "unclassified"),
    ]
    for construct, code, want in class_changes:
        got = classify(code, construct)
        check(f"class: {construct} -> {want}", got == want, f"got {got}")

    # negative controls for the class tables themselves
    check("negative control: the class tables are disjoint (no construct has two classes)",
          not (READER_ONLY_OPS & MACHINE_OPS),
          "both: " + ", ".join(sorted(READER_ONLY_OPS & MACHINE_OPS))
          if READER_ONLY_OPS & MACHINE_OPS else "")
    back = {"scalar.divf", "scalar.minnumf", "scf.select", "vector.select"} & READER_ONLY_OPS
    check("negative control: the four defect-2 constructs are NOT reader-only",
          not back, f"moved back to reader-only: {', '.join(sorted(back))}" if back else "")
    check("negative control: global.load has a RECORDED reason, not a class",
          "global.load" not in (READER_ONLY_OPS | MACHINE_OPS)
          and bool(UNCLASSIFIED_WHY.get("global.load")))
    dangling = sorted(k for k in CLASS_EVIDENCE
                      if k not in (READER_ONLY_OPS | MACHINE_OPS | set(UNCLASSIFIED_WHY)))
    check("negative control: every CLASS_EVIDENCE key is a construct in a class table",
          not dangling, f"dangling: {', '.join(dangling)}" if dangling else "")

    # ------------------------------------------------------------------
    # census level: the desugared-op kernel must produce no gate, the
    # still-refused kernel must produce loom-op/scalar.cmpi as its first gate.
    prog = "\n".join(src for _, src, _ in SELFTEST_KERNELS)
    lines = prog.split("\n")
    launch = {name: 1 for name, _, _ in SELFTEST_KERNELS}
    rows = census(lines, launch, set(ASSIGN_OPS), def_grammar="v0")
    scale_gates = rows["k_scale"]["gates"]
    check("census: k_scale (desugared ops) has no gate", not scale_gates,
          f"gates: {scale_gates}" if scale_gates else "")
    subgroup_gates = rows["k_subgroup"]["gates"]
    check("census: k_subgroup (wave index) has no gate", not subgroup_gates,
          f"gates: {subgroup_gates}" if subgroup_gates else "")
    lane_gates = rows["k_lane"]["gates"]
    check("census: k_lane (lane index) has no gate", not lane_gates,
          f"gates: {lane_gates}" if lane_gates else "")
    splat_gates = rows["k_splat"]["gates"]
    check("census: k_splat (vector literal producers) has no gate", not splat_gates,
          f"gates: {splat_gates}" if splat_gates else "")
    cmpi_gates = rows["k_cmpi"]["gates"]
    check("census: k_cmpi (still-refused op) first gate is loom-op/scalar.cmpi",
          bool(cmpi_gates) and cmpi_gates[0][3] == "loom-op"
          and cmpi_gates[0][1] == "scalar.cmpi",
          f"first gate: {cmpi_gates[0] if cmpi_gates else None}")

    # --all-constructs view: the multi-construct kernel must list every
    # distinct construct in source order with its status, keep every refusal
    # (not only the first), and mark the first gate correctly.
    ac_rows = all_construct_rows(lines, launch, set(ASSIGN_OPS), def_grammar="v0")
    multi = ac_rows["k_multi"]
    order, seen = distinct_constructs(multi["constructs"])
    check("all-constructs: k_multi lists every distinct construct in source order",
          order == ["defarg:index", "index.constant", "kernel.workitem.id",
                    "index.scale", "scalar.cmpi", "func.call", "scf.for", "kernel.return"],
          f"order: {order}")
    check("all-constructs: k_multi statuses (scalar.cmpi/func.call/scf.for refused, rest accepted)",
          all(seen[op][1] == "refuse" for op in ("scalar.cmpi", "func.call", "scf.for"))
          and all(seen[op][1] == "accept" for op in ("index.constant", "kernel.workitem.id",
                                                      "index.scale", "kernel.return")),
          f"statuses: {[(op, seen[op][1]) for op in order]}")
    check("all-constructs: k_multi keeps EVERY refusal, first gate is the first in source order",
          [g[1] for g in multi["gates"]] == ["scalar.cmpi", "func.call", "scf.for"]
          and multi["gates"][0][3] == "loom-op"
          and multi["gates"][-1] == (multi["gates"][-1][0], "scf.for", "stmt", "loom-field"),
          f"gates: {multi['gates']}")
    check("all-constructs: refusal classes (scalar.cmpi machine-model; func.call/scf.for reader-only)",
          classify("loom-op", "scalar.cmpi") == "machine-model addition"
          and classify("loom-op", "func.call") == "reader-only"
          and classify("loom-field", "scf.for") == "reader-only")
    check("first_gate_label: k_multi names the first refusal, not the whole set",
          first_gate_label(multi) == f"loom-op/scalar.cmpi @line {multi['gates'][0][0]}",
          first_gate_label(multi))

    # ---- the z workgroup axis (defect 1, 2026-12-08) -----------------
    # k_zaxis must not gate at all, and its `kernel.workgroup.id<z>` line must be
    # ACCEPTED by the scan (not merely gate-free elsewhere); k_workitem_z must
    # still refuse `loom-yz`, which is the negative control: if the axis rule is
    # deleted rather than narrowed to the workitem id, that check fails.
    z_rows = rows["k_zaxis"]["gates"]
    check("census: k_zaxis (z workgroup axis) has no gate", not z_rows,
          f"gates: {z_rows}" if z_rows else "")
    z_codes = {g[3] for r in rows.values() for g in r["gates"]}
    check("census: no kernel yields a loom-yz gate for a workgroup axis",
          not any(g[3] == "loom-yz" and "workgroup" in g[1]
                  for r in rows.values() for g in r["gates"]),
          f"codes seen: {sorted(z_codes)}")
    ac_z = all_construct_rows(lines, launch, set(ASSIGN_OPS), def_grammar="v0")
    z_entry = [e for e in ac_z["k_zaxis"]["constructs"]
               if e[1] == "kernel.workgroup.id"]
    check("all-constructs: kernel.workgroup.id<z> is ACCEPT (status, not just absence of a gate)",
          bool(z_entry) and all(e[3] == "accept" for e in z_entry),
          f"entries: {z_entry}")
    wz_gates = rows["k_workitem_z"]["gates"]
    check("negative control: k_workitem_z still gates loom-yz/kernel.workitem.id<y|z>",
          bool(wz_gates) and wz_gates[0][3] == "loom-yz"
          and wz_gates[0][1] == "kernel.workitem.id<y|z>",
          f"first gate: {wz_gates[0] if wz_gates else None}")
    check("negative control: the loom-yz code is still reachable (rule narrowed, not deleted)",
          "loom-yz" in z_codes, f"codes seen: {sorted(z_codes)}")

    # ---- scf.select is refused by the scan AND is machine-model (defect 2) ---
    sel_gates = rows["k_select"]["gates"]
    check("census: k_select first gate is loom-op/scf.select at machine-model class",
          bool(sel_gates) and sel_gates[0][3] == "loom-op"
          and sel_gates[0][1] == "scf.select"
          and classify(sel_gates[0][3], sel_gates[0][1]) == "machine-model addition",
          f"first gate: {sel_gates[0] if sel_gates else None}")

    # reader cross-checks: run the real Reader on the same fixtures.
    loom = reader_module()
    if loom is None:
        nskip += len(SELFTEST_KERNELS) + 4
        print("  [skip] reader cross-checks: no lark checkout "
              "(third_party/lark or tmp/lark) -- tables not verified against the Reader")
    else:
        check("reader cross-check: the Reader's INDEX_OPS are all in ASSIGN_OPS",
              set(loom.INDEX_OPS) <= ASSIGN_OPS,
              f"INDEX_OPS not covered: {sorted(set(loom.INDEX_OPS) - ASSIGN_OPS)}")
        check("reader cross-check: the Reader's VECTOR_LITERAL_OPS are all in ASSIGN_OPS",
              set(loom.VECTOR_LITERAL_OPS) <= ASSIGN_OPS,
              "missing: " + ", ".join(sorted(set(loom.VECTOR_LITERAL_OPS) - ASSIGN_OPS)))
        from lark_kernels.ir import Task, Refusal  # noqa: PLC0415
        # The signature rule, also asked of the Reader instead of copied: v0
        # accepted `index` alone, so a buffer-typed `kernel.def` argument was a
        # `defarg:buffer` gate; the Reader now accepts it (loom.DEF_ARG_TYPES,
        # docs/43 seventh addendum), so `current` mode must stop gating while
        # `v0` mode keeps reporting the historical rule.
        defbuf_src = (
            'kernel.def export("k_defbuf") @k_defbuf(%tbl: buffer) {\n'
            "  %c1 = index.constant 1 : index\n"
            "  kernel.launch.config workgroups(%c1, %c1, %c1)"
            " workgroup_size(%c1, %c1, %c1) : index\n"
            "} launch(%tbl: buffer) {\n"
            "  %zero = index.constant 0 : offset\n"
            "  %zv = scalar.constant 0.0 : f32\n"
            "  %bv = buffer.view %tbl[%zero] : buffer -> view<1xf32>\n"
            "  view.store %zv, %bv[%zero] : f32, view<1xf32>\n"
            "  kernel.return\n}\n"
        )
        v0_rows = census(defbuf_src.split("\n"), {"k_defbuf": 1}, set(ASSIGN_OPS),
                         def_grammar="v0")
        cur_rows = census(defbuf_src.split("\n"), {"k_defbuf": 1}, set(ASSIGN_OPS),
                          def_grammar="current")
        check(
            "census: a buffer-typed kernel.def argument gates in v0 mode, not in current mode",
            v0_rows["k_defbuf"]["gates"][:1]
            == [(1, "defarg:buffer", "signature", "loom-field")]
            and not cur_rows["k_defbuf"]["gates"],
            f"v0: {v0_rows['k_defbuf']['gates'][:1]} "
            f"current: {cur_rows['k_defbuf']['gates']}",
        )
        defbuf_task = Task.parse(json.dumps({
            "name": "t", "entry": "k_defbuf", "language": "loom",
            "buffers": [{"name": "tbl", "role": "output", "shape": [1], "dtype": "float32"}],
            "launch": {"grid": 1, "block": 1, "warp": 32}, "fuel": [128, 16, 16, 16],
        }))
        try:
            loom.Reader(defbuf_src, defbuf_task).read()
            ok, detail = True, ""
        except Refusal as e:
            ok, detail = False, f"{e.code}: {e.detail}"
        check("reader cross-check: k_defbuf (buffer-typed kernel.def argument) is accepted",
              ok, detail)
        for name, src, want in SELFTEST_KERNELS:
            task = Task(name="t", entry=name, language="loom", buffers=(),
                        grid=8, block=32, warp=32, fuel=(4, 2, 2, 2))
            try:
                loom.Reader(src, task).read()
                got, detail = "accept", ""
            except Refusal as e:
                got, detail = "refuse", f"{e.code}: {e.detail}"
            except Exception as e:  # a crash is a failure, not a refusal
                got, detail = f"error:{type(e).__name__}", str(e)
            check(f"reader cross-check: {name} ({want})",
                  got == want, f"got {got} {detail}".strip())

        # The three axis/select fixtures, with the CODE the reference must be,
        # not only accept/refuse: the z workgroup axis must READ (that is the
        # whole of defect 1), and the two refusals must refuse for the reason
        # the census gives -- a refusal at some other line would pass a bare
        # accept/refuse check while measuring nothing about this rule.
        for name, want_code, want_op in (("k_zaxis", None, None),
                                         ("k_workitem_z", "loom-yz", "kernel.workitem.id"),
                                         ("k_select", "loom-op", "scf.select")):
            src = dict((n, s) for n, s, _ in SELFTEST_KERNELS)[name]
            task = Task(name="t", entry=name, language="loom", buffers=(),
                        grid=8, block=32, warp=32, fuel=(4, 2, 2, 2))
            try:
                loom.Reader(src, task).read()
                got, detail = None, ""
            except Refusal as e:
                got, detail = e.code, e.detail
            check(f"reader cross-check (code): {name} -> "
                  + ("accept" if want_code is None else f"{want_code} naming {want_op}"),
                  got == want_code and (want_op is None or want_op in detail.lower()
                                        or want_op.split(".")[-1] in detail.lower()),
                  f"got {got} {detail}".strip())

    total = npass + nfail + nskip
    print(f"selftest: {npass}/{total - nskip} pass"
          + (f", {nskip} skipped (reader absent)" if nskip else "")
          + (f", {nfail} FAIL" if nfail else ""))
    return 1 if nfail else 0


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--selftest", action="store_true",
                    help="run the accept/refuse fixtures (one desugared op, one "
                         "still-refused op) and exit")
    ap.add_argument("--program", default="/tmp/llm.loom")
    ap.add_argument("--docs20", default=os.path.join(REPO, "docs", "20-DEPLOYED-KERNEL-INDEX.md"))
    ap.add_argument("--without", action="append", default=[], metavar="OP",
                    help="an op the Reader accepts, removed to measure its cost "
                         "(repeatable); prints the before/after comparison")
    ap.add_argument("--all-constructs", action="store_true",
                    help="list every construct each kernel uses -- accepted and "
                         "refused, in source order, first gate marked -- instead "
                         "of the first-gate ranking; with --json also writes "
                         "all-constructs.json")
    ap.add_argument("--def-grammar", choices=("current", "v0"), default="current",
                    help="which `kernel.def` body grammar to measure: `current` asks "
                         "the Reader (docs/44; and prints the v0 -> current comparison "
                         "docs/43's amendment asks for), `v0` measures the historical "
                         "`index.constant` + `index.div %%arg, %%const` rule")
    ap.add_argument("--json", metavar="DIR", default=None, help="write the row dicts here")
    ap.add_argument("--compare", nargs=2, metavar=("A.json", "B.json"), default=None,
                    help="diff two `--json` censuses: per-kernel first gates, the "
                         "first-gate table and the fix-class split (either side may "
                         "be a `--without` run); exits without reading a program")
    ap.add_argument("--classes", nargs="*", metavar="OP", default=None,
                    help="print the fix-class table with the file:line evidence "
                         "behind each row (optionally only for the named "
                         "constructs) and exit")
    args = ap.parse_args(argv)
    if args.selftest:
        return selftest()
    if args.compare:
        return compare(*args.compare)
    if args.classes is not None:
        return print_classes(args.classes)

    lines = open(args.program, encoding="utf-8", errors="replace").read().split("\n")
    launch = launch_counts(lines, args.docs20)
    total = sum(launch.values())
    n_defs = sum(l.startswith("kernel.def") for l in lines)
    print(f"program={args.program} kernel.def={n_defs} launch_sites={total}")
    if not total:
        print("no launch sites counted; pass --docs20 or a program with launches",
              file=sys.stderr)
        return 1

    if args.all_constructs:
        ac = all_construct_rows(lines, launch, set(ASSIGN_OPS),
                                def_grammar=args.def_grammar)
        if args.json:
            os.makedirs(args.json, exist_ok=True)
            with open(os.path.join(args.json, "all-constructs.json"), "w") as fh:
                json.dump(ac, fh)
            print(f"all-construct rows written to {args.json}/all-constructs.json")
        print_all_constructs(ac, total)
        return 0

    current = census(lines, launch, set(ASSIGN_OPS), def_grammar=args.def_grammar)
    ops = []
    for op in args.without:
        if op in ASSIGN_OPS:
            ops.append(op)
        else:
            print(f"--without {op}: not in ASSIGN_OPS, skipped", file=sys.stderr)
    runs = [("current", current)] + [
        (f"before-{op}", census(lines, launch, set(ASSIGN_OPS) - {op})) for op in ops
    ]
    # docs/43's amendment: a grammar change must be reported as the pair (what it
    # removed, what it exposed), so `current` is always shown against `v0`.
    if args.def_grammar == "current":
        runs.append(("before-def-v0", census(lines, launch, set(ASSIGN_OPS), def_grammar="v0")))

    if args.json:
        os.makedirs(args.json, exist_ok=True)
        for label, rows in runs:
            with open(os.path.join(args.json, f"{label}.json"), "w") as fh:
                json.dump(rows, fh)
        print(f"rows written to {args.json}")

    print(f"\n=== any-occurrence by code, def-grammar={args.def_grammar} "
          f"(docs/43 \u00a72.1 shape) ===")
    for code, (k, s, pct) in sorted(by_code(current, total).items(), key=lambda kv: -kv[1][1]):
        print(f"{code:18s} {k:5d} kernels {s:7d} sites {pct:6.2f}%")

    for op in ops:
        before = dict(runs)[f"before-{op}"]
        print_first_gate_table(first_gates(before, total), first_gates(current, total),
                               f"before (-{op})", "after (current)")
        occ = occurrences(before, total)
        print(f"{op}: occurrence before {occ.get(('loom-op', op), (0, 0, 0.0))} -> after "
              f"{occurrences(current, total).get(('loom-op', op), (0, 0, 0.0))} "
              f"(kernels, sites, share)")
        carriers = sorted((n for n, r in before.items() if any(g[1] == op for g in r["gates"])),
                          key=lambda n: -before[n]["launches"])
        moved = [n for n in carriers if before[n]["gates"] and before[n]["gates"][0][1] == op]
        print(f"kernels whose FIRST gate was {op}: {len(moved)} "
              f"({sum(before[n]['launches'] for n in moved)} sites)")
        for n in moved:
            now = current[n]["gates"]
            nxt = f"{now[0][3]}/{now[0][1]} @line {now[0][0]}" if now else "no gate (binds)"
            print(f"  {n:44s} {before[n]['launches']:5d} sites -> now {nxt}")
        print(f"carriers gated by something EARLIER ({len(carriers) - len(moved)}), "
              f"and what that gate is:")
        fc = collections.Counter(
            (before[n]["gates"][0][3], before[n]["gates"][0][1])
            for n in carriers if before[n]["gates"] and before[n]["gates"][0][1] != op
        )
        for key, k in fc.most_common():
            s = sum(before[n]["launches"] for n in carriers
                    if before[n]["gates"]
                    and (before[n]["gates"][0][3], before[n]["gates"][0][1]) == key)
            print(f"  {key[0]:12s} {key[1]:28s} {k:4d} carriers {s:6d} sites "
                  f"{100.0 * s / total:5.2f}%")
        # a carrier whose SECOND gate was the op now shows a new second gate
        demoted = [(n, before[n]["gates"][1], current[n]["gates"][1:]) for n in carriers
                   if len(before[n]["gates"]) > 1 and before[n]["gates"][1][1] == op]
        for n, old, rest in demoted:
            nxt = f"{rest[0][3]}/{rest[0][1]} @line {rest[0][0]}" if rest else "no further gate"
            print(f"  {n:44s} second gate moves {old[3]}/{old[1]} -> {nxt}")
        print(f"gate entries removed from the carriers: "
              f"{sum(len(before[n]['gates']) - len(current[n]['gates']) for n in carriers)}")

    if args.def_grammar == "current":
        # The def-body grammar change, measured the same way: first gate v0 vs now,
        # then every kernel whose first gate was a def-body declaration and what
        # first-gates it now (docs/43: "the value of clearing an op is occurrence -
        # first-gate", and a widened grammar that only moves the wall is worth
        # saying so about).
        v0 = dict(runs)["before-def-v0"]
        print_first_gate_table(first_gates(v0, total), first_gates(current, total),
                              "def-body v0", "def-body current (docs/44)")
        moved = sorted((n for n, r in v0.items()
                        if r["gates"] and r["gates"][0][3] in ("loom-def-grid",)
                        or (r["gates"] and r["gates"][0][2].startswith("defbody")
                            and r["gates"][0][3] == "loom-field")),
                       key=lambda n: -v0[n]["launches"])
        unblocked = [n for n in moved if not current[n]["gates"] or
                     current[n]["gates"][0][3] != v0[n]["gates"][0][3]
                     or current[n]["gates"][0][1] != v0[n]["gates"][0][1]]
        print(f"kernels whose first gate was a v0 def-body refusal: {len(moved)} "
              f"({sum(v0[n]['launches'] for n in moved)} sites); "
              f"first gate moved for {len(unblocked)} of them")
        for n in unblocked:
            now = current[n]["gates"]
            nxt = f"{now[0][3]}/{now[0][1]} @line {now[0][0]}" if now else "no gate (binds)"
            print(f"  {n:44s} {v0[n]['launches']:5d} sites -> now {nxt}")
        still = [n for n in moved if n not in unblocked]
        for n in still:
            print(f"  {n:44s} {v0[n]['launches']:5d} sites -> STILL {v0[n]['gates'][0][3]}"
                  f"/{v0[n]['gates'][0][1]} (still refused, and why differs)")

    # Printed on every run, not only under `--without`: the fix-class split is
    # the number a follow-on lane acts on, and it used to be absent from the
    # plain census (found 2026-12-08; no historical table changes, this run just
    # prints what `--without` already printed).
    print("\n=== fix-class view (docs/43 §2.4), current reader ===")
    split = class_split(current, total)
    for k in sorted(split, key=lambda k: -split[k][1]):
        kn, sites, share = split[k]
        print(f"{k:28s} {kn:4d} kernels {sites:7d} sites {share:6.2f}%")
    unclassified = sorted({r["gates"][0][1] for r in current.values()
                           if r["gates"] and classify(r["gates"][0][3],
                                                       r["gates"][0][1]) == "unclassified"})
    for op in unclassified:
        why = UNCLASSIFIED_WHY.get(op)
        print(f"  unclassified first gate: {op}"
              + (f" -- {why}" if why else " -- no reason recorded"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
