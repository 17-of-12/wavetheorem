#!/usr/bin/env python3
"""
parameter-space.py — enumerate a deployed Loom program's own legal parameter space and run the
static gates over every point of it.

WHY THIS EXISTS
---------------
`scripts/arena-geometry-check.py` checks one (program, storage, deck) triple at the deck point:
one verdict per pair, computed from interval arithmetic over the program's `index.assume` ranges.
That answers "is the served configuration in bounds". It does not answer the question the
parameter space raises: **which points of the program's own contract space does the arena
arithmetic refuse?** The deliverable (docs/54) is the sweep: every `index.assume` range the
program states, the geometry the storage declares, the values the deck passes as policy, and the
legality of each point of the resulting product — with the refusal NAME per point, and every
contract disagreement (a point the program's assume admits but the arena refuses, or a deck
value the program's assume excludes) listed with both sides' file:line.

THE THREE KINDS OF NUMBER (never mixed)
---------------------------------------
  * contract   — the program's own `index.assume` / `scalar.assume` ranges (launch arguments in
                 the kernel launch bodies, and the addresser func.defs' ranges on their
                 parameters). What the program promises to tolerate. Enumerated per site.
  * geometry   — the storage's declared region constants (pos_bytes, planes, block_bytes,
                 slots_per_page) and the arena they imply at a given pool. What can be addressed.
  * policy     — the deck's values (rows, context, memory_bytes, per-region pools). What the
                 service actually passes. A deck value outside a contract range is a finding
                 (DECK_OUTSIDE_ASSUME); a contract range wider than the geometry is a finding
                 (ASSUME_ADMITS_ARENA_REFUSES). Neither is silently corrected.

THE SWEEP AND ITS REDUCTION
---------------------------
The legal product (one point = one value per assume-bounded leaf that enters an arena address)
is astronomical — pool alone runs to 4,194,304 and the page-map value the addressers assume to
134,217,727. The sweep does not enumerate it; it decides it, completely, and then enumerates
witnesses:

  1. BOX SUP (complete). For every arena-addressing kernel, every assume-bounded leaf of its
     address expression is pinned at its interval maximum and the offset is evaluated by the
     same interval arithmetic `arena-geometry-check.py` uses. The ops in the address expressions
     (+, -, x, /, rem-by-constant, madd, scale, cast) are interval-exact under SSA — each leaf
     occurs once — so `box sup < arena` proves EVERY point of the box legal, and `box sup >=
     arena` proves the refused set non-empty. No sampling is needed for the yes/no question.
  2. WITNESSES (when the sup refuses). The all-max corner, plus per-axis refusal thresholds at
     two bases — the deck-policy base (deck values where stated, else interval lo) and the top
     base (all axes at hi, this axis at lo) — each verified by exact point evaluation.
     Monotonicity per axis is probed (lo/mid/hi); a non-monotone axis additionally gets a
     stated stratified interior sample and its threshold is marked HEURISTIC.
  3. DECK POINT. One exact evaluation per kernel at the values the service passes (the region's
     pool, the page/position caps derived from rows x context). This is the point the registered
     pair's verdict is about; it is recomputed here as a cross-check of the gate's number.
  4. LAUNCH SHAPES. Every `kernel.launch.config workgroup_size(...)` the program pins is run
     through a mirror of `ConfigSearch.legal` (ConfigSearch.lean) on the r9700 device record
     (WaveTheorem/AMD/Gfx1201.lean). Device-limit refusals (workgroup > maxWorkgroupItems) are
     hardware facts; the model's other checks refuse with the mirror's own strings but are
     labelled `outside_proved_model` — a shape the proved KV-layout model does not cover is not
     a shape the device refuses (docs/41 claim scope).

WHAT REMAINS UNEXERCISED (stated, per the task)
-----------------------------------------------
  * Individual interior points of a box proven legal — the sup proves them legal without
    visiting them; that is a proof, not a gap, but no point-level record exists for them.
  * Launch-level consistency ACROSS kernels: a point is an assignment to the SSA leaves of one
    kernel's address expression. A value that one kernel derives from its launch argument and
    another assumes about is checked in each kernel's own box, not as one joint configuration.
  * Non-launch-argument data (the page map's contents) is swept at its ASSUMED range only; the
    sweep cannot know what a fixture actually contains (AGENTS.md trap 34 quantified).
  * Symbolic assume bounds (`lt(%page_value, %blocks)` where `%blocks` is an unresolvable launch
    parameter) are recorded as symbolic, never guessed; points through them are not enumerated.

SELFTEST WITH NEGATIVE CONTROLS
-------------------------------
`--selftest` builds synthetic (program, storage, deck) triples and requires:
  * honest-exact: assume interval exactly the arena-admitted range -> ZERO disagreements, and
    the box sup must equal arena-1 exactly;
  * control A  : a deliberately WIDENED pool assume (hi = 2^31) against the same arena ->
                 at least one ASSUME_ADMITS_ARENA_REFUSES (the assume admits what the arena
                 refuses — the detector is not vacuous);
  * control B  : a deliberately NARROWED pool assume (hi below the pool the storage passes) ->
                 at least one DECK_OUTSIDE_ASSUME (the policy/contract detector fires).
A selftest case producing the wrong outcome fails the run (exit 1).

USAGE
-----
    parameter-space.py extract [--program P] [--storage S] [--registry R] [--json OUT]
    parameter-space.py sweep   [--program P] [--storage S] [--registry R] [--json OUT]
    parameter-space.py --selftest

The defaults name the APU arm-B program (sha c8ab834b...) and the registered fp8 storage; a
registry entry is found by the program's sha256 (the deployed copy lives at a different path
than the window that registered the pair — matching by path would find nothing).

EXIT CODES  0 ok · 1 refused / selftest failed / --fail-on-disagreement tripped
           · 2 usage / missing input
"""

from __future__ import annotations

import argparse
import importlib.util
import itertools
import json
import os
import re
import sys
import time
from typing import Any, Dict, List, Optional, Sequence, Tuple

VERSION = "1"
SCHEMA_SPACE = "parameter-space/1"
SCHEMA_SWEEP = "parameter-sweep/1"
HERE = os.path.dirname(os.path.abspath(__file__))

DEFAULT_PROGRAM = "[project-home]/projects/inkling/tmp/reproduce/apu/llm.loom"
DEFAULT_STORAGE = ("[project-home]/projects/loom-optimized/tools/c2/apu-rebase-20261206/"
                   "out/storage.rebase-fp8.loom")
DEFAULT_REGISTRY = os.path.join(HERE, "arena-pairs.json")

# The device record the ConfigSearch mirror consumes: WaveTheorem/AMD/Gfx1201.lean (r9700).
DEVICE = {
    "name": "AMD Radeon AI PRO R9700 (Navi 48, gfx1201)",
    "wave_size": 32,
    "max_workgroup_items": 1024,
    "lds_bytes_per_wgp": 131072,
    "lds_bytes_per_wg": 65536,
    "lds_alloc_granule_bytes": 256,
    "simd_per_cu": 2,
    "cu_count": 64,
    "max_waves_per_simd": 16,
    "source": "WaveTheorem/AMD/Gfx1201.lean (r9700 record)",
}
# WaveTheorem/Campaign/KvConfig.lean: legalVectorBytes.
LEGAL_VECTOR_BYTES = (4, 8, 16)


def _load_agc():
    """Import scripts/arena-geometry-check.py (dashed filename) as a module."""
    path = os.path.join(HERE, "arena-geometry-check.py")
    spec = importlib.util.spec_from_file_location("arena_geometry_check", path)
    if spec is None or spec.loader is None:
        raise SystemExit("parameter-space.py: cannot load %s" % path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


agc = _load_agc()

# The deployed program's fp8 view element is spelled `f8E4M3`; the gate's ELEMENT_BYTES table
# carries `f8E4M3FN` only, so a `view<8x128xf8E4M3>` measures 0 bytes there and the last-byte
# check falls back to width 1. Register the deployed spelling so this sweep measures the real
# access width (the gate process itself is untouched; filed as a pre-existing finding).
agc.ELEMENT_BYTES.setdefault("f8E4M3", 1)

# The gate's `type_bytes` regex handles ONE leading count (`8xf16` -> 16) and returns None for a
# multidim shape (`8x128xf16`), even though its own docstring promises `8x128xf16`->2048; the
# deployed program's arena views are multidim (`8x128xf8E4M3`, `8x32x4`, `8x2x8x16x8`), so the
# gate measures every real access at width 0 -> fallback 1 byte (verified: the honest triple's
# gate record carries access_bytes 0 for all 40 shown addresses). The sweep measures the true
# span instead - strictly tighter, so a refusal found here is real; the gate file itself is
# untouched and the divergence is filed as a pre-existing finding.
_RE_MULTIDIM = re.compile(r"^(?:([0-9]+)x)+([A-Za-z0-9_]+)$")
_agc_type_bytes = agc.type_bytes


def _type_bytes_with_multidim(ty: str) -> Optional[int]:
    n = _agc_type_bytes(ty)
    if n is not None:
        return n
    t = (ty or "").strip()
    m = _RE_MULTIDIM.match(t)
    if m is None:
        return None
    tokens = t.split("x")
    dims = [int(tok) for tok in tokens[:-1]]
    esz = agc.ELEMENT_BYTES.get(tokens[-1])
    if esz is None or not dims:
        return None
    out = esz
    for d in dims:
        out *= d
    return out


agc.type_bytes = _type_bytes_with_multidim
# `view_bytes` delegates to type_bytes on its last line, so it inherits the fix; the gate's
# other width paths (stores, inline arrays) go through type_bytes too.

LEAF_KINDS = ("assume", "opaque", "param", "alloca", "load", "workgroup_id")
NON_MONOTONE_OPS = ("sub", "subi", "sub_offset", "div", "divi", "divui", "divsi",
                    "rem", "remi", "remui", "remsi", "select", "select_cast",
                    "min", "max", "cmp", "cmpi", "cmpui", "cmpsi")


class SweepRefusal(Exception):
    def __init__(self, code: str, message: str):
        super().__init__("%s: %s" % (code, message))
        self.code = code


# ---------------------------------------------------------------------------
# interval evaluation at a point (the gate's arithmetic, pinned)
# ---------------------------------------------------------------------------

def propagate(e: "agc.E") -> "agc.E":
    """Recompute an expression's interval from its (already instantiated) children.

    Mirrors `agc.E.apply`'s op handling; used after `instantiate` has pinned leaves so the
    parent nodes carry exact or correctly over-approximated intervals.
    """
    op = e.kind
    args = list(e.args)
    if not args:
        return e
    known = all(a.lo is not None and a.hi is not None for a in args)
    if op in ("add", "addi", "add_offset", "addui", "addsi") and known:
        return agc.E.make(op, args, sum(a.lo for a in args), sum(a.hi for a in args))
    if op in ("sub", "subi", "sub_offset", "subui", "subsi"):
        if len(args) == 2 and known:
            return agc.E.make(op, args, args[0].lo - args[1].hi, args[0].hi - args[1].lo)
        return agc.E.make(op, args, None, None)
    if op in ("mul", "muli", "mului", "scale", "scale_offset"):
        if len(args) >= 2 and known:
            iv = (args[0].lo * args[1].lo, args[0].hi * args[1].hi)
            for extra in args[2:]:
                nxt = agc._mul_iv(iv, (extra.lo, extra.hi))
                iv = nxt or iv
            return agc.E.make(op, args, iv[0], iv[1])
        return agc.E.make(op, args, None, None)
    if op in ("div", "divi", "divui", "divsi"):
        if len(args) == 2 and known and args[1].hi:
            return agc.E.make(op, args, args[0].lo // max(args[1].hi, 1),
                              args[0].hi // max(args[1].lo, 1))
        return agc.E.make(op, args, None, None)
    if op in ("rem", "remi", "remui", "remsi"):
        if len(args) == 2 and known and args[1].hi:
            if args[0].lo == args[0].hi:
                return agc.E.make(op, args, args[0].lo % args[1].hi, args[0].lo % args[1].hi)
            return agc.E.make(op, args, 0, args[1].hi - 1)
        return agc.E.make(op, args, None, None)
    if op in ("madd", "maddi", "madd_offset") and len(args) == 3 and known:
        return agc.E.make(op, args, args[0].lo * args[1].lo + args[2].lo,
                          args[0].hi * args[1].hi + args[2].hi)
    if op in ("cast", "index_cast", "trunc", "zext", "extui", "extsi", "bitcast", "broadcast"):
        los = [a.lo for a in args if a.lo is not None]
        his = [a.hi for a in args if a.hi is not None]
        return agc.E.make(op, args, min(los) if los else None, max(his) if his else None)
    if op.startswith("cmp"):
        return agc.E.make(op, args, 0, 1)
    if op in ("select", "select_cast", "min", "max"):
        los = [a.lo for a in args if a.lo is not None]
        his = [a.hi for a in args if a.hi is not None]
        return agc.E.make(op, args, min(los) if los else None, max(his) if his else None)
    his = [a.hi for a in args if a.hi is not None]
    return agc.E.make(op, args, None, max(his) if his else None)


def instantiate(e: "agc.E", point: Dict[str, int]) -> "agc.E":
    """The expression with every leaf whose name is in `point` pinned to that exact value.

    Pinned leaves become singletons and `propagate` rebuilds the parents, so a fully pinned
    expression evaluates exactly (lo == hi at the root).
    """
    if e.kind == "const":
        return e
    src = (e.src or "").lstrip("%")
    if not e.args and e.kind in LEAF_KINDS and src and src in point:
        v = point[src]
        return agc.E(e.kind, v, v, "%s=%d" % (e.expr, v), (), e.src)
    if not e.args and e.kind not in LEAF_KINDS and src and src in point:
        v = point[src]
        return agc.E(e.kind, v, v, "%s=%d" % (e.expr, v), (), e.src)
    return propagate(agc.E(e.kind, e.lo, e.hi, e.expr,
                           tuple(instantiate(a, point) for a in e.args), e.src))


def last_byte(e: "agc.E", width: int) -> Optional[int]:
    return None if e.hi is None else e.hi + max(width, 1) - 1


def collect_leaves(e: "agc.E",
                   out: Optional[Dict[str, List[Tuple[str, Optional[int], Optional[int]]]]] = None
                   ) -> Dict[str, List[Tuple[str, Optional[int], Optional[int]]]]:
    """Every leaf of the expression: name -> [(kind, lo, hi), ...].

    A leaf is a node without children. Assume leaves carry their declared interval; the same
    name assumed twice in one body appears twice (the conjunction narrows — caller's job).
    """
    if out is None:
        out = {}
    if e.kind == "const":
        return out
    if not e.args:
        name = (e.src or "").lstrip("%")
        if name:
            out.setdefault(name, []).append((e.kind, e.lo, e.hi))
        return out
    for a in e.args:
        collect_leaves(a, out)
    return out


def assume_intervals(leaves: Dict[str, List[Tuple[str, Optional[int], Optional[int]]]]
                     ) -> Tuple[Dict[str, Tuple[int, int]], List[str]]:
    """(dims, unbounded): assume-bounded leaves with intersected intervals; every other leaf."""
    dims: Dict[str, Tuple[int, int]] = {}
    unbounded: List[str] = []
    for name, occs in leaves.items():
        kinds = [k for k, _, _ in occs]
        los = [lo for k, lo, _ in occs if k == "assume" and lo is not None]
        his = [hi for k, _, hi in occs if k == "assume" and hi is not None]
        if "assume" in kinds and los and his and len(los) == len([k for k in kinds if k == "assume"]) \
                and len(his) == len(los):
            lo, hi = max(los), min(his)
            if lo > hi:
                unbounded.append(name + " (EMPTY assume intersection)")
                continue
            dims[name] = (lo, hi)
        else:
            unbounded.append(name)
    return dims, unbounded


def has_non_monotone(e: "agc.E") -> bool:
    if e.kind in NON_MONOTONE_OPS:
        return True
    return any(has_non_monotone(a) for a in e.args)


# ---------------------------------------------------------------------------
# assume extraction (text level, for provenance)
# ---------------------------------------------------------------------------

RE_LAUNCH_CONFIG = re.compile(r"kernel\.launch\.config\s+workgroups\(([^)]*)\)\s*"
                              r"workgroup_size\(([^)]*)\)")


def _bound_symbolic(name: str, consts: Dict[str, int],
                    assume_iv: Dict[str, Tuple[int, int]]) -> Tuple[Optional[int], Optional[str]]:
    """Resolve one bound operand. Returns (value or None, symbolic-name or None).

    A name that is another assume's subject resolves to that assume's hi — the same value the
    gate's `_bound` reads — and the name is recorded so the record says the bound is derived,
    not literal.
    """
    n = agc.as_int(name)
    if n is not None:
        return n, None
    bare = name.lstrip("%")
    if bare in consts:
        return consts[bare], bare
    if bare in assume_iv:
        return assume_iv[bare][1], bare
    return None, bare


def _resolve_site(defn: "agc.Definition", offset: int, line: str, file_path: str,
                  consts: Dict[str, int], assume_iv: Dict[str, Tuple[int, int]]
                  ) -> Optional[Dict[str, Any]]:
    assumed = agc.assume_line(line)
    if assumed is None:
        return None
    dst, src, rest = assumed
    clauses = agc._constraint_clauses(rest)
    subjects = {src, "%" + src, dst, "%" + dst}
    lo = hi = None
    lo_sym = hi_sym = None
    matched = False
    for name, args in clauses:
        if name not in agc.CONSTRAINT_NAMES or not args:
            continue
        subject = args[0] if args[0].startswith("%") else "%" + args[0]
        if subject not in subjects:
            continue
        matched = True
        if name == "range" and len(args) >= 3:
            a, sa = _bound_symbolic(args[1], consts, assume_iv)
            b, sb = _bound_symbolic(args[2], consts, assume_iv)
            if sa:
                lo_sym = sa
            if sb:
                hi_sym = sb
            if a is None or b is None:
                continue
            lo = a if lo is None else min(lo, a)
            hi = b if hi is None else min(hi, b)
        elif name in ("lt", "ule") and len(args) == 2:
            a, sa = _bound_symbolic(args[1], consts, assume_iv)
            if sa:
                hi_sym = sa
            if a is None:
                continue
            v = a - (1 if name == "lt" else 0)
            lo = 0 if lo is None else lo
            hi = v if hi is None else min(hi, v)
        elif name in ("gt", "uge") and len(args) == 2:
            a, sa = _bound_symbolic(args[1], consts, assume_iv)
            if sa:
                lo_sym = sa
            if a is None:
                continue
            v = a + (1 if name == "gt" else 0)
            lo = v if lo is None else max(lo, v)
            hi = 1 << 62 if hi is None else hi
        elif name == "multiple_of":
            continue  # a congruence, not an interval; recorded in the raw clause list
    if not matched:
        return None
    if lo is not None and hi is not None and lo > hi:
        lo, hi = None, None  # a contradictory conjunction: recorded as unresolved, never guessed
    return {"file": file_path, "line": defn.line + offset + 1,
            "def": defn.name, "def_line": defn.line, "subject": src,
            "clauses": [{"kind": n, "args": a} for n, a in clauses],
            "lo": lo, "hi": hi, "lo_symbolic": lo_sym, "hi_symbolic": hi_sym,
            "raw": line.strip()}


def extract_assumes(defn: "agc.Definition", file_path: str) -> List[Dict[str, Any]]:
    """Every assume site in one definition, with bounds resolved against the def's own names.

    Two passes: the first populates the interval table from fully literal bounds, the second
    resolves bounds that reference another assume's subject. A bound that references neither a
    constant nor an assume stays symbolic and is recorded as such, never guessed.
    """
    consts: Dict[str, int] = {}
    for line in defn.body:
        m = agc.RE_CONST.match(line)
        if m:
            consts.setdefault(m.group(1), int(m.group(2), 0))
    assume_iv: Dict[str, Tuple[int, int]] = {}
    sites: List[Dict[str, Any]] = []
    lines = list(enumerate(defn.body))

    def note_iv(site: Dict[str, Any]) -> None:
        if site["lo_symbolic"] or site["hi_symbolic"]:
            return
        if site["lo"] is None or site["hi"] is None:
            return
        prev = assume_iv.get(site["subject"])
        lo, hi = site["lo"], site["hi"]
        assume_iv[site["subject"]] = (max(prev[0], lo), min(prev[1], hi)) if prev else (lo, hi)

    for offset, line in lines:
        site = _resolve_site(defn, offset, line, file_path, consts, assume_iv)
        if site is not None:
            note_iv(site)
    for offset, line in lines:
        site = _resolve_site(defn, offset, line, file_path, consts, assume_iv)
        if site is None:
            continue
        sites.append(site)
        note_iv(site)
    return sites


def extract_launch_shapes(prog: "agc.Program", file_path: str) -> Dict[str, Any]:
    """Every `kernel.launch.config` the program pins: workgroups/workgroup_size, resolved."""
    out: Dict[str, Any] = {}
    for defn in prog.defs:
        consts: Dict[str, int] = {}
        for l2 in defn.body:
            mc = agc.RE_CONST.match(l2)
            if mc:
                consts.setdefault(mc.group(1), int(mc.group(2), 0))
        for offset, line in enumerate(defn.body):
            m = RE_LAUNCH_CONFIG.search(line)
            if m is None:
                continue

            def resolve(operands: str) -> Dict[str, Any]:
                vals: List[Any] = []
                for tok in (t.strip() for t in operands.split(",")):
                    if not tok:
                        continue
                    n = agc.as_int(tok)
                    if n is not None:
                        vals.append(n)
                        continue
                    bare = tok.lstrip("%")
                    vals.append(consts[bare] if bare in consts else {"symbolic": bare})
                return {"operands": vals}

            entry = {"kernel": defn.name, "file": file_path, "line": defn.line + offset + 1,
                     "workgroups": resolve(m.group(1)),
                     "workgroup_size": resolve(m.group(2))}
            out.setdefault(defn.name, []).append(entry)
    return out


def registry_entries_by_sha(program_path: str, registry_path: str
                            ) -> Tuple[Optional[Dict[str, Any]], List[str]]:
    """Every registry entry whose recorded program sha256 matches the file (path may differ).

    Returns (first-match or None, all matching names). The registry CAN carry two entries with
    the same program sha and different storages (c8ab834b does: the fp8 storage and the f4e2m1
    one); the caller records the ambiguity rather than hiding it.
    """
    if not os.path.isfile(registry_path):
        return None, []
    try:
        data = agc.load_registry(registry_path)
    except agc.Refusal:
        return None, []
    want = agc.sha256_file(program_path)
    matches = [e for e in data.get("pairs", []) if e.get("program_sha256") == want]
    return (matches[0] if matches else None), [e.get("name", "?") for e in matches]


def registry_entry_by_sha(program_path: str, registry_path: str) -> Optional[Dict[str, Any]]:
    """The first registry entry whose recorded program sha256 matches the file."""
    entry, _ = registry_entries_by_sha(program_path, registry_path)
    return entry


def deck_from_entry_or_cli(entry: Optional[Dict[str, Any]],
                           st: "agc.Storage") -> "agc.Deck":
    if entry is not None:
        return agc.deck_from_entry(entry, st)
    return agc.Deck(source="cli-default")


def extract(program_path: str, storage_path: str, registry_path: str) -> Dict[str, Any]:
    """Build the parameter-space record: every parameter, its admissible set, its provenance."""
    prog = agc.parse_program(program_path)
    st = agc.parse_storage(storage_path)
    entry, entry_names = registry_entries_by_sha(program_path, registry_path)
    deck = deck_from_entry_or_cli(entry, st)
    agc.derive_pools(st, deck.pools, deck.memory_bytes)

    assume_params: Dict[str, Any] = {}
    launch_shapes = extract_launch_shapes(prog, program_path)
    n_sites = 0
    for defn in prog.defs:
        for site in extract_assumes(defn, program_path):
            n_sites += 1
            rec = assume_params.setdefault(site["subject"], {
                "kind": "program-assume",
                "contract_or_policy": "contract (index.assume / scalar.assume)",
                "declarations": [], "intervals_observed": [], "symbolic_bounds": []})
            rec["declarations"].append(site)
            iv = [site["lo"], site["hi"]]
            if None not in iv and iv not in rec["intervals_observed"]:
                rec["intervals_observed"].append(iv)
            if site["lo_symbolic"] or site["hi_symbolic"]:
                tag = "%s:%d lo=%s hi=%s" % (os.path.basename(site["file"]), site["line"],
                                             site["lo_symbolic"] or site["lo"],
                                             site["hi_symbolic"] or site["hi"])
                if tag not in rec["symbolic_bounds"]:
                    rec["symbolic_bounds"].append(tag)
    for rec in assume_params.values():
        rec["n_sites"] = len(rec["declarations"])
        rec["intervals_observed"].sort()

    storage_geometry = {}
    for r in st.regions:
        storage_geometry[r.name] = {
            "pos_bytes": r.pos_bytes, "planes": r.planes, "block_bytes": r.block_bytes,
            "slots_per_page": st.s_per_page or None, "pool": r.pool, "arena_bytes": r.arena_bytes,
            "declared_by": r.declared_by, "line": r.line,
            "contract_or_policy": "geometry (storage declaration)"}
    deck_policy = {
        "rows": {"value": deck.rows, "contract_or_policy": "policy (deck)"},
        "context": {"value": deck.context, "contract_or_policy": "policy (deck)"},
        "memory_bytes": {"value": deck.memory_bytes, "contract_or_policy": "policy (deck)"},
        "pools": {k: {"value": v, "contract_or_policy": "policy (deck)"}
                  for k, v in sorted(deck.pools.items())},
        "derived_pools_per_region": {r.name: r.pool for r in st.regions},
        "source": deck.source,
    }
    return {
        "schema": SCHEMA_SPACE,
        "version": VERSION,
        "generated_by": "scripts/parameter-space.py",
        "inputs": {
            "program": {"path": program_path, "sha256": agc.sha256_file(program_path),
                        "lines": len(agc.read_program_lines(program_path)),
                        "definitions": len(prog.defs),
                        "kernel_defs": len(prog.kernels),
                        "func_defs": sum(1 for d in prog.defs if d.kind == "func"),
                        "command_defs": len(prog.command_defs)},
            "storage": {"path": storage_path, "sha256": st.sha256, "roots": st.roots},
            "registry_entry": (entry or {}).get("name"),
            "registry_entries_with_same_program_sha": entry_names,
            "registry_ambiguous": len(entry_names) > 1,
            "registry_matched_by": "program sha256" if entry else None,
        },
        "parameters": {
            "assume": assume_params,
            "storage_geometry": storage_geometry,
            "deck_policy": deck_policy,
            "launch_shapes": launch_shapes,
        },
        "counts": {"assume_sites": n_sites, "assume_subjects": len(assume_params),
                   "launch_shape_sites": sum(len(v) for v in launch_shapes.values()),
                   "storage_regions": len(st.regions)},
    }


# ---------------------------------------------------------------------------
# the sweep
# ---------------------------------------------------------------------------

class KernelBox:
    """One kernel's arena-addressing parameter box: dims, accesses, sup verdict."""

    def __init__(self, defn: "agc.Definition", file_path: str):
        self.defn = defn
        self.file = file_path
        self.accesses: List[Tuple["agc.Address", int]] = []   # (Address, region pool or -1)
        self.dims: Dict[str, Tuple[int, int]] = {}            # assume-bounded leaves
        self.unbounded: List[str] = []                        # leaves with no assume
        self.non_monotone = False
        self.spaces: Dict[int, List["agc.Address"]] = {}


def _scf_for_induction_vars(defn: "agc.Definition") -> set:
    """Names bound as an `scf.for` induction variable in this body (`scf.for %j = [...]`).

    The gate's analyzer does not track loop structure, so an induction variable that enters an
    arena address shows up as an unbounded leaf. Naming it here lets the record say whether the
    unbounded leaf is loop-bounded-but-untracked or a genuinely free parameter.
    """
    out = set()
    rx = re.compile(r"scf\.for\s+%([A-Za-z0-9_.]+)\s*=")
    for line in defn.body:
        for m in rx.finditer(line):
            out.add(m.group(1))
    return out


def build_boxes(prog: "agc.Program", st: "agc.Storage", file_path: str,
                region_pool: Dict[int, int]) -> List[KernelBox]:
    """Analyze every definition; keep the ones whose bodies address a declared region.

    Analysis runs with an EMPTY caps table: the sweep evaluates the RAW contract (the program's
    own assumes), not the deck-narrowed one. The deck point is then pinned on top of the raw
    expressions by `instantiate`, which dominates any stored interval.
    """
    boxes: List[KernelBox] = []
    caps = agc.Caps()
    for defn in prog.defs:
        # kernel.def bodies only: a func.def addresser's parameters are opaque at the func level
        # (its callers state the assumes and are inlined into the kernel's own address); sweeping
        # the addresser standalone would report BOUNDS_UNBOUNDED for every caller that DOES
        # assume its arguments. A kernel that calls an addresser without assuming the argument
        # still shows up here: its inlined leaves stay opaque.
        if defn.kind != "kernel":
            continue
        res = agc.analyze(defn, prog, caps)
        touching = {k: v for k, v in res.spaces.items() if v.accesses}
        if not touching:
            continue
        box = KernelBox(defn, file_path)
        for pos_bytes, space in sorted(touching.items()):
            for addr in space.accesses:
                box.accesses.append((addr, region_pool.get(pos_bytes, -1)))
                box.spaces.setdefault(pos_bytes, []).append(addr)
        for pos_bytes, addrs in box.spaces.items():
            leaves: Dict[str, List[Tuple[str, Optional[int], Optional[int]]]] = {}
            for addr in addrs:
                for name, occs in collect_leaves(addr.offset).items():
                    leaves.setdefault(name, []).extend(occs)
                box.non_monotone = box.non_monotone or has_non_monotone(addr.offset)
            dims, unbounded = assume_intervals(leaves)
            for name, iv in dims.items():
                prev = box.dims.get(name)
                box.dims[name] = (max(prev[0], iv[0]), min(prev[1], iv[1])) if prev else iv
            for name in unbounded:
                if name not in box.unbounded:
                    box.unbounded.append(name)
        boxes.append(box)
    return boxes


def eval_at(box: KernelBox, point: Dict[str, int]) -> Tuple[Optional[int], List[Dict[str, Any]]]:
    """Exact last byte of every access at `point`; (max over accesses, per-access rows)."""
    rows: List[Dict[str, Any]] = []
    top: Optional[int] = None
    for addr, pool in box.accesses:
        e = instantiate(addr.offset, point)
        lb = last_byte(e, addr.width)
        rows.append({"pos_bytes": addr.pos_bytes, "pool": pool, "last_byte": lb,
                     "offset_hi": e.hi, "width": max(addr.width, 1), "at": addr.at,
                     "kind": addr.kind})
        if lb is not None and (top is None or lb > top):
            top = lb
    return top, rows


def arena_of(st: "agc.Storage", pos_bytes: int) -> Optional[int]:
    for r in st.regions:
        if r.pos_bytes == pos_bytes and r.pool is not None:
            return r.pool * r.pos_bytes * r.planes
    return None


def threshold_for_axis(box: KernelBox, dim: str, base: Dict[str, int],
                       arena: int) -> Tuple[Optional[int], bool]:
    """Least value of `dim` whose max last byte reaches `arena` (None when the axis never does).

    Monotonicity is probed at lo/mid/hi; a non-monotone axis gets a stratified 64-probe scan
    and the result is marked inexact (HEURISTIC).
    """
    lo, hi = box.dims[dim]

    def refuses(v: int) -> bool:
        pt = dict(base)
        pt[dim] = v
        top, _ = eval_at(box, pt)
        return top is not None and top >= arena

    if not refuses(hi):
        return None, True
    if refuses(lo):
        return lo, True
    mid = (lo + hi) // 2
    seq = [refuses(v) for v in (lo, mid, hi)]
    monotone = seq in ([False, False, True], [False, True, True])
    if not monotone:
        step = max((hi - lo) // 64, 1)
        v = lo
        while v <= hi:
            if refuses(v):
                return v, False
            v += step
        return None, False
    a, b = lo, hi
    while a < b:
        m = (a + b) // 2
        if refuses(m):
            b = m
        else:
            a = m + 1
    return b, True


def fmt_th(n: Optional[int]) -> str:
    return "unbounded" if n is None else format(n, ",")


def deck_point_check(box: "KernelBox", rec: Dict[str, Any], deck: "agc.Deck",
                     deck_caps: "agc.Caps", declared: Dict[int, Any],
                     assume_index: Dict[str, List[Dict[str, Any]]], program_path: str,
                     disagreements: List[Dict[str, Any]], refuse) -> Tuple[int, int]:
    """Exact evaluation at the values the service passes + the deck-vs-contract check.

    Runs for legal boxes too: a box whose sup is in bounds can still carry a deck value the
    program's own assume excludes, and that is a finding (DECK_OUTSIDE_ASSUME), not a pass.
    Returns (points_checked_delta, points_legal_delta).
    """
    checked = legal = 0
    deck_points: List[Dict[str, Any]] = []
    for pb in sorted(box.spaces):
        region = declared.get(pb)
        if region is None or region.pool is None:
            continue
        deck_pt: Dict[str, int] = {}
        outside: List[Tuple[str, int]] = []
        for d, (lo, hi) in box.dims.items():
            if agc._is_pool_name(d):
                val = region.pool
            else:
                cap = deck_caps.for_name(d)
                val = cap if cap is not None else hi
            if not (lo <= val <= hi):
                outside.append((d, val))
            deck_pt[d] = val
        top, _ = eval_at(box, deck_pt)
        checked += 1
        arena = region.pool * region.pos_bytes * region.planes
        deck_ok = top is not None and top < arena and not outside
        if deck_ok:
            legal += 1
        deck_points.append({"region": region.name, "pos_bytes": pb, "point": deck_pt,
                            "last_byte": top, "arena_bytes": arena,
                            "verdict": "in_bounds" if deck_ok else "refused"})
        for name, val in outside:
            disagreements.append({
                "kind": "DECK_OUTSIDE_ASSUME",
                "kernel": box.defn.name, "kernel_line": box.defn.line,
                "dim": name, "deck_value": val, "assume_interval": list(box.dims[name]),
                "assume_sites": assume_sites_for(assume_index, name, box.dims[name],
                                                 program_path),
                "policy_site": "deck: %s (region %s pool %d; memory_bytes %s)"
                % (deck.source, region.name, region.pool, fmt_th(deck.memory_bytes)),
                "note": "the value the service passes is outside the program's own assume"})
            refuse("DECK_OUTSIDE_ASSUME")
    if deck_points:
        rec["deck_point"] = deck_points[0] if len(deck_points) == 1 else deck_points
    return checked, legal


def build_assume_index(lines: List[str]) -> Dict[str, List[Dict[str, Any]]]:
    """subject -> [{line, lo, hi, raw}] for every literal-range assume site in the file."""
    idx: Dict[str, List[Dict[str, Any]]] = {}
    rx = re.compile(r"(index|scalar)\.assume\s+%([A-Za-z0-9_.]+)\s*"
                    r"\[[^\]]*range\(\s*%[A-Za-z0-9_.]+\s*,\s*(\d+)\s*,\s*(\d+)\s*\)")
    for i, line in enumerate(lines, 1):
        for m in rx.finditer(line):
            subject = m.group(2)
            idx.setdefault(subject, []).append(
                {"line": i, "lo": int(m.group(3)), "hi": int(m.group(4)),
                 "raw": line.strip()})
    return idx


def assume_sites_for(index: Dict[str, List[Dict[str, Any]]], dim: str,
                     interval: Tuple[int, int], path: str) -> List[str]:
    """file:line of the assume sites stating `dim`'s exact interval (all sites of the subject
    when no literal site matches the interval — e.g. a deck-narrowed or symbolic variant)."""
    sites = index.get(dim, [])
    exact = ["%s:%d" % (path, s["line"]) for s in sites
             if s["lo"] == interval[0] and s["hi"] == interval[1]]
    if exact:
        return exact[:16]
    return ["%s:%d" % (path, s["line"]) for s in sites[:8]]


def sweep(program_path: str, storage_path: str, registry_path: str,
          max_interior: int = 4096) -> Dict[str, Any]:
    t0 = time.time()
    prog = agc.parse_program(program_path)
    st = agc.parse_storage(storage_path)
    entry, entry_names = registry_entries_by_sha(program_path, registry_path)
    deck = deck_from_entry_or_cli(entry, st)
    agc.derive_pools(st, deck.pools, deck.memory_bytes)
    region_pool = {r.pos_bytes: r.pool for r in st.regions if r.pool is not None}
    declared = {r.pos_bytes: r for r in st.regions}
    lines = agc.read_program_lines(program_path)
    assume_index = build_assume_index(lines)

    disagreements: List[Dict[str, Any]] = []
    refusals_by_rule: Dict[str, int] = {}
    points_checked = 0
    points_legal = 0
    kernel_records: List[Dict[str, Any]] = []

    def refuse(rule: str) -> None:
        refusals_by_rule[rule] = refusals_by_rule.get(rule, 0) + 1

    # -- stride agreement is point-independent: decided once for the whole space ------------
    boxes = build_boxes(prog, st, program_path, region_pool)
    program_bytes: set = set()
    for box in boxes:
        program_bytes |= set(box.spaces.keys())
    stride_verdict = "pass"
    if program_bytes - set(declared.keys()):
        stride_verdict = "STRIDE_MISMATCH"
    reader_bytes = {a.pos_bytes for b in boxes for a, _ in b.accesses if a.kind == "read"}
    writer_bytes = {a.pos_bytes for b in boxes for a, _ in b.accesses if a.kind == "write"}
    if reader_bytes and writer_bytes and reader_bytes != writer_bytes:
        stride_verdict = "LAYOUT_SPLIT"

    deck_caps = deck.caps()
    for box in boxes:
        rec: Dict[str, Any] = {"kernel": box.defn.name, "kernel_line": box.defn.line,
                               "regions": sorted(box.spaces.keys()),
                               "dims": {k: list(v) for k, v in sorted(box.dims.items())},
                               "unbounded_dims": sorted(box.unbounded),
                               "non_monotone": box.non_monotone,
                               "n_accesses": len(box.accesses)}
        kernel_records.append(rec)

        # a leaf in an arena address with no assume: the raw contract does not bound it
        if box.unbounded:
            rec["verdict"] = "BOUNDS_UNBOUNDED"
            refuse("BOUNDS_UNBOUNDED")
            # A leaf can be unbounded for two different reasons, and they are different findings:
            #  * an `scf.for` induction variable (e.g. `%j` in `scf.for %j = [%c0 to %n_in_pg ...]`)
            #    is bounded by the loop structure, which the analyzer does not track - the gate
            #    silently drops such addresses from max_offset (it reports the max of the evaluable
            #    accesses), so a PASS does not mean this address was bounded;
            #  * a genuinely free leaf (a launch parameter with no assume) - the exact defect class
            #    of trap 46. We distinguish them by whether the name is an scf.for induction var.
            induction = _scf_for_induction_vars(box.defn)
            is_induction = [n for n in sorted(box.unbounded) if n in induction]
            is_free = [n for n in sorted(box.unbounded) if n not in induction]
            rec["unbounded_is_scf_for_induction"] = is_induction
            rec["unbounded_is_free"] = is_free
            disagreements.append({
                "kind": "BOUNDS_UNBOUNDED",
                "kernel": box.defn.name, "kernel_line": box.defn.line,
                "leaves": sorted(box.unbounded),
                "scf_for_induction_vars": is_induction, "free_leaves": is_free,
                "note": ("an arena-address leaf carries no index.assume; the raw contract does "
                         "not bound this kernel. %s" % (
                             ("The gate's max_offset drops unbounded addresses and reports the "
                              "max of the evaluable ones, so a gate PASS does not bound them.")
                             if is_induction else
                             ("Free leaf (launch parameter with no assume) - the trap-46 defect "
                              "class: the address can name any offset.")
                             if is_free else ""))})
            continue

        arenas = {pb: arena_of(st, pb) for pb in box.spaces}
        rec["arenas"] = {str(k): v for k, v in arenas.items()}
        undeclared = [pb for pb in sorted(box.spaces) if pb not in declared]
        unresolved = [pb for pb in sorted(box.spaces)
                      if pb in declared and arenas.get(pb) is None]
        if undeclared or unresolved:
            rec["verdict"] = "STRIDE_MISMATCH" if undeclared else "POOL_UNRESOLVED"
            refuse(rec["verdict"])
            disagreements.append({
                "kind": rec["verdict"], "kernel": box.defn.name,
                "kernel_line": box.defn.line, "regions": undeclared or unresolved,
                "note": ("the kernel addresses a per-position stride the storage does not "
                         "declare" if undeclared else
                         "a declared region has no resolvable pool")})
            continue
        smallest_arena = min(arenas.values())

        # -- 1. box sup (complete for the bounds question) ----------------------------------
        sup_point = {d: hi for d, (lo, hi) in box.dims.items()}
        sup_top, _ = eval_at(box, sup_point)
        box_size = 1
        for lo, hi in box.dims.values():
            box_size *= (hi - lo + 1)
        rec["box_size"] = box_size
        rec["sup_corner"] = dict(sup_point)
        rec["sup_last_byte"] = sup_top
        sup_refuses = sup_top is not None and smallest_arena is not None \
            and sup_top >= smallest_arena
        rec["sup_verdict"] = "OUT_OF_BOUNDS" if sup_refuses else "in_bounds"

        if not sup_refuses:
            points_checked += 1
            points_legal += 1
            rec["verdict"] = "legal_box"
            rec["note"] = ("box sup < every arena it addresses: the whole legal product is in "
                           "bounds (interval-exact; no point of it is unexamined)")
            dc, dl = deck_point_check(box, rec, deck, deck_caps, declared, assume_index,
                                      program_path, disagreements, refuse)
            points_checked += dc
            points_legal += dl
            continue

        # -- 2. witnesses --------------------------------------------------------------------
        witnesses: List[Dict[str, Any]] = []
        corner_top, _ = eval_at(box, sup_point)
        points_checked += 1
        corner_refuses = corner_top is not None and smallest_arena is not None \
            and corner_top >= smallest_arena
        witnesses.append({"point": dict(sup_point), "last_byte": corner_top,
                          "basis": "all-axes-max corner",
                          "verdict": "OUT_OF_BOUNDS" if corner_refuses else "in_bounds"})
        if corner_refuses:
            refuse("OUT_OF_BOUNDS")

        # per-axis thresholds at two bases: deck-policy, and top (all-hi, this axis at lo)
        pool_values = {region_pool.get(pb) for pb in box.spaces}
        pool_values = {p for p in pool_values if p is not None}
        axis_thresholds: Dict[str, Any] = {}
        for dim in sorted(box.dims):
            by_basis: Dict[str, Dict[str, Any]] = {}
            for basis, base in (
                    ("deck", {d: (deck_caps.for_name(d) if deck_caps.for_name(d) is not None
                                  else (next(iter(pool_values))
                                        if agc._is_pool_name(d) and len(pool_values) == 1
                                        else lo))
                              for d, (lo, hi) in box.dims.items()}),
                    ("top", {d: (lo if d == dim else hi) for d, (lo, hi) in box.dims.items()})):
                base = {d: min(v, box.dims[d][1]) for d, v in base.items()}
                base = {d: max(v, box.dims[d][0]) for d, v in base.items()}
                th, exact = threshold_for_axis(box, dim, base, smallest_arena)
                if th is None:
                    continue
                pt = dict(base)
                pt[dim] = th
                top, _ = eval_at(box, pt)
                points_checked += 1
                refuse("OUT_OF_BOUNDS")
                witnesses.append({"point": pt, "last_byte": top, "basis": basis, "axis": dim,
                                  "verdict": "OUT_OF_BOUNDS" if exact else "OUT_OF_BOUNDS(HEURISTIC)"})
                by_basis[basis] = {"threshold": th, "exact": exact, "basis": basis,
                                   "point": pt, "last_byte": top}
            if not by_basis:
                continue
            # The deck basis is the operationally meaningful one: "given the values the service
            # passes for every other axis, this axis refuses from here up". The top basis is the
            # conservative fallback (all other axes at their assume max) used only when the deck
            # basis does not refuse this axis at all. Prefer deck; record both.
            found = by_basis.get("deck") or by_basis["top"]
            axis_thresholds[dim] = {"primary": found, "by_basis": by_basis}
            disagreements.append({
                "kind": "ASSUME_ADMITS_ARENA_REFUSES",
                "kernel": box.defn.name, "kernel_line": box.defn.line,
                "dim": dim, "threshold": found["threshold"],
                "exact": found["exact"], "basis": found["basis"],
                "witness_point": found["point"],
                "assume_interval": list(box.dims[dim]),
                "last_byte": found["last_byte"], "arena_bytes": smallest_arena,
                "assume_sites": assume_sites_for(assume_index, dim, box.dims[dim],
                                                 program_path),
                "arena_site": _arena_site(st, box.spaces),
                "note": "the program's own assume admits %s up to %d; the arena the storage "
                        "declares refuses %s >= %s (exact threshold at the %s basis%s)"
                        % (dim, box.dims[dim][1], dim, fmt_th(found["threshold"]),
                           found["basis"],
                           "" if len(by_basis) == 1 else
                           "; the %s basis also refuses it" % ",".join(
                               b for b in by_basis if b != found["basis"]))})
        if corner_refuses and not axis_thresholds:
            disagreements.append({
                "kind": "ASSUME_ADMITS_ARENA_REFUSES",
                "kernel": box.defn.name, "kernel_line": box.defn.line,
                "dim": None, "threshold": None, "exact": True, "basis": "corner",
                "witness_point": sup_point, "assume_interval": None,
                "last_byte": corner_top, "arena_bytes": smallest_arena,
                "assume_sites": [],
                "arena_site": _arena_site(st, box.spaces),
                "note": "the all-max corner refuses but no single axis does at either basis: "
                        "the refusal is a joint point of the assume product"})
        rec["axis_thresholds"] = axis_thresholds
        rec["witnesses"] = witnesses
        rec["verdict"] = "refused_points_exist"

        # non-monotone interior sample (stated reduction; the sup verdict stands on its own)
        if box.non_monotone and max_interior > 0:
            sample_vals = {}
            for d, (lo, hi) in box.dims.items():
                if hi - lo <= 8:
                    sample_vals[d] = list(range(lo, hi + 1))
                else:
                    mid = (lo + hi) // 2
                    sample_vals[d] = sorted({lo, lo + (mid - lo) // 2, mid,
                                             mid + (hi - mid) // 2, hi})
            names = sorted(sample_vals)
            n_pts = n_legal = truncated = 0
            for combo in itertools.product(*(sample_vals[n] for n in names)):
                if n_pts >= max_interior:
                    truncated = 1
                    break
                pt = dict(zip(names, combo))
                top, _ = eval_at(box, pt)
                n_pts += 1
                ok = top is None or all(v is None or top < v for v in arenas.values())
                if ok:
                    n_legal += 1
                    points_legal += 1
                points_checked += 1
            rec["interior_sample"] = {"points": n_pts, "legal": n_legal,
                                      "truncated": bool(truncated), "budget": max_interior}

        # -- 3. deck point + deck-vs-contract ------------------------------------------------
        dc, dl = deck_point_check(box, rec, deck, deck_caps, declared, assume_index,
                                  program_path, disagreements, refuse)
        points_checked += dc
        points_legal += dl
    return _finish_sweep(boxes=boxes, kernel_records=kernel_records,
                         disagreements=disagreements, refusals_by_rule=refusals_by_rule,
                         points_checked=points_checked, points_legal=points_legal,
                         stride_verdict=stride_verdict, deck=deck, st=st, entry=entry,
                         entry_names=entry_names,
                         program_path=program_path, storage_path=storage_path, prog=prog,
                         wall=time.time() - t0, max_interior=max_interior)


def _arena_site(st: "agc.Storage", spaces: Dict[int, List]) -> str:
    parts = []
    for pb in sorted(spaces):
        for r in st.regions:
            if r.pos_bytes == pb:
                # declared_by already carries "path:line"; only fall back to st.path:r.line
                site = r.declared_by if ":" in (r.declared_by or "") else "%s:%d" % (st.path, r.line)
                parts.append("%s (region %s: %d B/plane x %d planes, pool %s)"
                             % (site, r.name, r.pos_bytes, r.planes, r.pool))
    return "; ".join(parts)


def _finish_sweep(boxes, kernel_records, disagreements, refusals_by_rule, points_checked,
                  points_legal, stride_verdict, deck, st, entry, entry_names, program_path,
                  storage_path, prog, wall, max_interior) -> Dict[str, Any]:
    launch_records = launch_mirror(prog, st, boxes)
    for lr in launch_records:
        # device (workgroup-shape) refusals are hardware facts, counted once per shape
        dev = lr.get("device", {}).get("refused", [])
        for rule in dev:
            key = "DEVICE:" + rule["reason"]
            refusals_by_rule[key] = refusals_by_rule.get(key, 0) + 1
        # the KV-model refusal names are counted once per shape, and only for shapes the device
        # checks do not already refuse (a device-refused shape's model analysis is moot)
        km = lr.get("kv_model", {})
        if km.get("applies") and not dev:
            for rn in km.get("refusal_names", []):
                key = ("DEVICE:" if rn["scope"] == "device" else "outside_proved_model:") \
                    + rn["reason"]
                refusals_by_rule[key] = refusals_by_rule.get(key, 0) + 1
    return {
        "schema": SCHEMA_SWEEP,
        "version": VERSION,
        "inputs": {"program": program_path, "program_sha256": agc.sha256_file(program_path),
                   "storage": storage_path, "storage_sha256": st.sha256,
                   "registry_entry": (entry or {}).get("name"),
                   "registry_entries_with_same_program_sha": entry_names,
                   "registry_ambiguous": len(entry_names) > 1,
                   "deck": deck.as_dict()}, 
        "stride_agreement": stride_verdict,
        "coverage": {
            "points_checked": points_checked,
            "points_legal": points_legal,
            "refused_by_rule": dict(sorted(refusals_by_rule.items())),
            "kernels_arena_addressing": len(boxes),
            "kernels_with_refused_points": sum(1 for r in kernel_records
                                               if r.get("verdict") == "refused_points_exist"),
            "kernels_legal_box": sum(1 for r in kernel_records if r.get("verdict") == "legal_box"),
            "boxes_decided_whole": sum(1 for r in kernel_records
                                       if r.get("verdict") == "legal_box"),
            "wall_seconds": round(wall, 2),
        },
        "reduction": {
            "method": "box sup (interval-exact; complete for the bounds verdict) + witness "
                      "enumeration on refusal (corner + per-axis thresholds at the deck and "
                      "top bases) + deck point + bounded interior sample for non-monotone "
                      "expressions",
            "unexercised": [
                "individual interior points of a box proven legal (the sup proves them; no "
                "per-point record exists)",
                "launch-level consistency across kernels (points are per-kernel SSA-leaf "
                "assignments, not joint configurations)",
                "page-map fixture contents beyond their assumed range (AGENTS.md trap 34)",
                "symbolic assume bounds (never guessed)",
            ],
            "max_interior_points_per_kernel": max_interior,
        },
        "disagreements": disagreements,
        "launch_shapes": launch_records,
        "kernels": kernel_records,
    }


# ---------------------------------------------------------------------------
# the ConfigSearch.legal mirror
# ---------------------------------------------------------------------------

# ConfigSearch.lean `enumerate` ranges. The program pins laneCount (workgroup_size) and, for an
# arena-addressing kernel, the row geometry (pos_bytes); it does NOT pin elemBytes, vecElems or
# rowsPerTile, so those are swept over the ranges ConfigSearch itself enumerates. The deployed
# stride is the region's pos_bytes (the addressers compute contiguous positions; ConfigSearch's
# padded-stride axis is a tuning axis the deployed program does not take, so it is not swept).
CONFIGSEARCH_ELEM_BYTES = (1, 2)
CONFIGSEARCH_VEC_ELEMS = (1, 2, 4, 8, 16)
CONFIGSEARCH_ROWS_PER_TILE = (1, 2, 4, 8)

# refusalReason strings -> scope. The ONLY two true device (hardware/runtime) facts are that a
# workgroup is non-empty and within the device limit - a workgroup that violates either cannot be
# launched at all. "whole number of waves" is NOT a device fact: AMD launches a workgroup of any
# size >= 1 and pads the partial wave, so a 1-item workgroup is launchable; the whole-waves
# requirement is an assumption of the proved KV model, and the tiling obligations are its theorems.
_REASON_SCOPE = {
    "vector width outside {4,8,16} bytes": "outside_proved_model",
    "vector width does not divide the row": "outside_proved_model",
    "row does not fit in the stride": "outside_proved_model",
    "empty workgroup": "device",
    "workgroup is not a whole number of waves": "outside_proved_model",
    "lane count does not divide a row's accesses (tail mask needed)": "outside_proved_model",
    "workgroup exceeds the device limit": "device",
    "empty tile": "outside_proved_model",
}


def _waves_per_cu(items: int, lds_per_wg: int) -> int:
    """Mirror of Device.wavesPerCu on the r9700 record (AMD/Occupancy.lean). ESTIMATED."""
    wave_slots_per_cu = DEVICE["max_waves_per_simd"] * DEVICE["simd_per_cu"]

    def waves_per_wg(n: int) -> int:
        return (n + DEVICE["wave_size"] - 1) // DEVICE["wave_size"] if n else 0

    def blocks_from_size(n: int) -> int:
        w = waves_per_wg(n)
        return wave_slots_per_cu // w if w else 0

    def align_up(granule: int, n: int) -> int:
        return ((n + granule - 1) // granule) * granule

    def blocks_from_lds(lds: int) -> int:
        if lds == 0:
            return wave_slots_per_cu
        lds_per_cu = DEVICE["lds_bytes_per_wgp"] // 2
        return min(wave_slots_per_cu,
                   lds_per_cu // align_up(DEVICE["lds_alloc_granule_bytes"], lds))

    return min(blocks_from_size(items), blocks_from_lds(lds_per_wg)) * waves_per_wg(items)


def _legal_cfg(c: Dict[str, int]) -> bool:
    """Exact mirror of ConfigSearch.lean `legal` (check order and semantics identical).

    `divides d n` is `n % d == 0`; `vectorLegal c` is `c.vecElems * c.elemBytes in {4,8,16}`;
    `accessCount` is `accessesPerRow` = `rowElems / vecElems` (0 when vecElems is 0).
    """
    row_elems, elem_bytes = c["row_elems"], c["elem_bytes"]
    vec_elems, lane_count = c["vec_elems"], c["lane_count"]
    stride_bytes, rows_per_tile = c["stride_bytes"], c["rows_per_tile"]
    row_bytes = row_elems * elem_bytes
    vector_bytes = vec_elems * elem_bytes
    access_count = 0 if vec_elems == 0 else row_elems // vec_elems
    return (
        vector_bytes in (4, 8, 16)                                  # vectorLegal
        and (vec_elems == 0 or row_elems % vec_elems == 0)          # divides vecElems rowElems
        and (row_bytes <= stride_bytes)                             # rowsFit
        and (0 < lane_count)                                        # 0 < laneCount
        and (lane_count % DEVICE["wave_size"] == 0)                 # divides waveSize laneCount
        and (access_count == 0 or access_count % lane_count == 0)   # divides laneCount accessCount
        and (lane_count <= DEVICE["max_workgroup_items"])           # laneCount <= maxWorkgroupItems
        and (0 < rows_per_tile)                                     # 0 < rowsPerTile
    )


def _refusal_reason(c: Dict[str, int]) -> str:
    """Exact mirror of ConfigSearch.lean `refusalReason`: the FIRST false check, same strings.

    `legal` and this function share their check order by construction; a config for which this
    returns "legal" is exactly one for which `_legal_cfg` returns True.
    """
    row_elems, elem_bytes = c["row_elems"], c["elem_bytes"]
    vec_elems, lane_count = c["vec_elems"], c["lane_count"]
    stride_bytes, rows_per_tile = c["stride_bytes"], c["rows_per_tile"]
    row_bytes = row_elems * elem_bytes
    vector_bytes = vec_elems * elem_bytes
    access_count = 0 if vec_elems == 0 else row_elems // vec_elems
    if vector_bytes not in (4, 8, 16):
        return "vector width outside {4,8,16} bytes"
    if vec_elems != 0 and row_elems % vec_elems != 0:
        return "vector width does not divide the row"
    if not (row_bytes <= stride_bytes):
        return "row does not fit in the stride"
    if not (0 < lane_count):
        return "empty workgroup"
    if lane_count % DEVICE["wave_size"] != 0:
        return "workgroup is not a whole number of waves"
    if access_count != 0 and access_count % lane_count != 0:
        return "lane count does not divide a row's accesses (tail mask needed)"
    if not (lane_count <= DEVICE["max_workgroup_items"]):
        return "workgroup exceeds the device limit"
    if not (0 < rows_per_tile):
        return "empty tile"
    return "legal"


def _device_facts(lane_count: int) -> List[Dict[str, Any]]:
    """The two workgroup constraints that are true device facts (KvConfig.workgroupLegal minus the
    whole-waves assumption): a workgroup must be non-empty and within the device limit. A violation
    means the workgroup cannot be launched as stated. Whole-waves is NOT here - it is a model
    assumption (the device pads a partial wave), so it lives only in the `legal` mirror."""
    out: List[Dict[str, Any]] = []
    if not (0 < lane_count):
        out.append({"check": "0 < laneCount", "reason": "empty workgroup",
                    "scope": _REASON_SCOPE["empty workgroup"]})
    if not (lane_count <= DEVICE["max_workgroup_items"]):
        out.append({"check": "laneCount <= maxWorkgroupItems",
                    "reason": "workgroup exceeds the device limit",
                    "scope": _REASON_SCOPE["workgroup exceeds the device limit"]})
    return out


def launch_mirror(prog: "agc.Program", st: "agc.Storage",
                  boxes: Sequence[KernelBox]) -> List[Dict[str, Any]]:
    """Run every pinned launch shape through the ConfigSearch.legal mirror.

    A shape is checked when its workgroup_size operands resolve to constants. The program pins
    laneCount and (for an arena-addressing kernel) the row geometry; it does not pin elemBytes,
    vecElems or rowsPerTile, so those are swept over ConfigSearch's own `enumerate` ranges and the
    shape is legal iff SOME completion of it satisfies `legal`. The refusal NAMES are the
    deliverable: the distinct `refusalReason` strings the free parameters produce, each tagged with
    whether it is a device fact or an obligation of the proved model. A non-arena kernel has no row
    to tile, so only the device checks apply and the KV model is reported as not applying.
    """
    arena_kernel_regions: Dict[str, set] = {}
    for box in boxes:
        for pb in box.spaces:
            arena_kernel_regions.setdefault(box.defn.name, set()).add(pb)
    out: List[Dict[str, Any]] = []
    shapes = extract_launch_shapes(prog, prog.path)
    for kernel, entries in sorted(shapes.items()):
        for e in entries:
            wg = e["workgroup_size"]["operands"]
            symbolic = [v["symbolic"] for v in wg if isinstance(v, dict)]
            rec: Dict[str, Any] = {"kernel": kernel, "line": e["line"],
                                   "workgroup_size_operands": wg,
                                   "workgroups_operands": e["workgroups"]["operands"]}
            if symbolic:
                rec["verdict"] = "symbolic"
                rec["note"] = "workgroup_size not constant-pinned: %s" % ", ".join(symbolic)
                out.append(rec)
                continue
            lane_count = 1
            for v in wg:
                lane_count *= int(v)
            rec["lane_count"] = lane_count

            # device facts (workgroup launchability) - hardware, independent of any swept parameter
            dev = _device_facts(lane_count)
            rec["device"] = {"verdict": "refused" if dev else "ok", "refused": dev}

            pbs = sorted(arena_kernel_regions.get(kernel, ()))
            if not pbs:
                rec["kv_model"] = {"applies": False,
                                   "note": "non-arena kernel: the ConfigSearch paged-KV layout "
                                           "model has no row to tile, so neither its tiling "
                                           "obligations nor its whole-waves assumption apply; "
                                           "only the two device workgroup facts are checked"}
                rec["verdict"] = ("device_refused" if dev else "device_ok_no_kv_model")
                out.append(rec)
                continue

            # arena-addressing: sweep the parameters the program does not pin
            pb = pbs[0]
            stride_bytes = pb  # deployed: contiguous positions, no padding
            refusal_counts: Dict[str, int] = {}
            legal_example: Optional[Dict[str, int]] = None
            n_legal = n_total = 0
            row_elems_by_eb: Dict[int, int] = {}
            for elem_bytes in CONFIGSEARCH_ELEM_BYTES:
                row_elems = pb // elem_bytes
                row_elems_by_eb[elem_bytes] = row_elems
                for vec_elems in CONFIGSEARCH_VEC_ELEMS:
                    for rows_per_tile in CONFIGSEARCH_ROWS_PER_TILE:
                        cfg = {"row_elems": row_elems, "elem_bytes": elem_bytes,
                               "vec_elems": vec_elems, "lane_count": lane_count,
                               "stride_bytes": stride_bytes, "rows_per_tile": rows_per_tile}
                        n_total += 1
                        reason = _refusal_reason(cfg)
                        if reason == "legal":
                            n_legal += 1
                            if legal_example is None:
                                legal_example = dict(cfg)
                        else:
                            refusal_counts[reason] = refusal_counts.get(reason, 0) + 1
            refusal_names = [{"reason": r, "scope": _REASON_SCOPE.get(r, "outside_proved_model"),
                              "n_combos": n}
                             for r, n in sorted(refusal_counts.items(),
                                                key=lambda kv: (-kv[1], kv[0]))]
            rec["kv_model"] = {
                "applies": True, "pos_bytes": pb, "stride_bytes": stride_bytes,
                "row_elems_by_elem_bytes": row_elems_by_eb,
                "swept": {"elem_bytes": list(CONFIGSEARCH_ELEM_BYTES),
                          "vec_elems": list(CONFIGSEARCH_VEC_ELEMS),
                          "rows_per_tile": list(CONFIGSEARCH_ROWS_PER_TILE)},
                "not_pinned_by_program": ["elem_bytes", "vec_elems", "rows_per_tile"],
                "enumerated": n_total, "legal_completions": n_legal,
                "legal_example": legal_example,
                "refusal_names": refusal_names,
                "note": "the deployed stride is pos_bytes (no padding); ConfigSearch's padded-"
                        "stride axis is a tuning axis the deployed program does not take"}
            rec["waves_per_cu_estimated"] = _waves_per_cu(lane_count, 0)
            if dev:
                rec["verdict"] = "device_refused"
            elif n_legal:
                rec["verdict"] = "legal_in_model"
            else:
                rec["verdict"] = "outside_proved_model"
            out.append(rec)
    return out


# ---------------------------------------------------------------------------
# selftest
# ---------------------------------------------------------------------------

def _control_program(pos_bytes: int, planes: int, slot_max: int,
                     pool_lo: int, pool_hi: int) -> str:
    """A paged-KV program whose pool assume is [pool_lo, pool_hi] (the control variable)."""
    return """func.def inline @addr(%%plane, %%pool, %%slot) -> (offset) {
  %%pos_bytes = index.constant %(pos)s : offset
  %%idx = index.madd %%plane, %%pool, %%slot : index
  %%bytes = index.scale %%idx, %%pos_bytes : index
  func.return %%bytes : offset
}

kernel.def "kv" @kv(%%plane, %%pool, %%slot) {
  index.assume %%plane, [range(%%plane, 0, %(plane_max)d)]
  index.assume %%pool, [range(%%pool, %(pool_lo)d, %(pool_hi)s)]
  index.assume %%slot, [range(%%slot, 0, %(slot_max)d)]
  %%off = func.call @addr(%%plane, %%pool, %%slot) : (index, index, index) -> (offset)
  %%rd = buffer.view %%arena[%%off] : buffer -> view<8x128xf16>
  %%x = vector.load %%rd[0] : f16
  %%wr = buffer.view %%arena_b[%%off] : buffer -> view<8x128xf16>
  vector.store %%x, %%wr[0] : f16
  func.return
} launch(%%workgroup_id_x : index) {
  func.return
}

command.def @llm_launch(%%a) {
  kernel.launch @kv(...)
}
""" % {"pos": pos_bytes, "plane_max": planes - 1, "pool_lo": pool_lo,
       "pool_hi": agc.fmt(pool_hi).replace(",", ""), "slot_max": slot_max}


def run_selftest() -> int:
    import tempfile
    failures = 0
    pos_bytes, planes, pool = 2048, 16, 2097152
    arena = pool * pos_bytes * planes
    slot_max = pool - 1
    with tempfile.TemporaryDirectory(prefix="parameter-space-") as tmp:
        cases = [
            # (name, pool_lo, pool_hi, expect_kind_or_None, deck_pool)
            ("honest-exact", pool, pool, None, pool),
            ("control-A-wide-assume", 16, 1 << 31, "ASSUME_ADMITS_ARENA_REFUSES", pool),
            ("control-B-narrow-assume", 16, 1048576, "DECK_OUTSIDE_ASSUME", pool),
        ]
        for name, pool_lo, pool_hi, expect, deck_pool in cases:
            pdir = os.path.join(tmp, name)
            os.makedirs(pdir, exist_ok=True)
            ppath = os.path.join(pdir, "llm.loom")
            spath = os.path.join(pdir, "storage.loom")
            with open(ppath, "w", encoding="utf-8") as fh:
                fh.write(_control_program(pos_bytes, planes, slot_max, pool_lo, pool_hi))
            with open(spath, "w", encoding="utf-8") as fh:
                fh.write(agc._inline_storage(pos_bytes, planes, deck_pool))
            deck = agc.Deck(rows=4, context=196608, memory_bytes=arena,
                            pools={"kv": deck_pool}, source="selftest")
            # the sweep builds its deck from the registry; for the synthetic cases the deck is
            # passed through a minimal registry file so the pools are the ones stated above.
            regpath = os.path.join(pdir, "registry.json")
            with open(regpath, "w", encoding="utf-8") as fh:
                json.dump({"schema": "arena-pairs/1", "pairs": []}, fh)
            rec = _sweep_with_deck(ppath, spath, deck)
            kinds = sorted({d["kind"] for d in rec["disagreements"]})
            ok = (expect is None and not rec["disagreements"]) or \
                 (expect is not None and expect in kinds)
            if not ok:
                failures += 1
            print("  %-6s %-26s expect %-30s got %s (points %d checked, %d legal, %.2fs)"
                  % ("OK" if ok else "FAIL", name, expect or "no disagreement",
                     kinds or "none", rec["coverage"]["points_checked"],
                     rec["coverage"]["points_legal"], rec["coverage"]["wall_seconds"]))
            if name == "honest-exact":
                top = rec["kernels"][0].get("sup_last_byte")
                if top != arena - 1:
                    failures += 1
                    print("  FAIL   honest-exact sup last byte %s != arena-1 %s"
                          % (fmt_th(top), fmt_th(arena - 1)))
                else:
                    print("  OK     honest-exact sup last byte = arena - 1 = %s"
                          % fmt_th(arena - 1))
    print("SELFTEST: %s" % ("PASS" if failures == 0 else "FAIL (%d)" % failures))
    return 1 if failures else 0


def _sweep_with_deck(program_path: str, storage_path: str, deck: "agc.Deck") -> Dict[str, Any]:
    """sweep() with an explicit deck (the selftest's synthetic triples have no registry entry)."""
    orig = globals()["deck_from_entry_or_cli"]
    globals()["deck_from_entry_or_cli"] = lambda entry, st: deck
    try:
        return sweep(program_path, storage_path, "/nonexistent-registry.json")
    finally:
        globals()["deck_from_entry_or_cli"] = orig


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------

def main(argv: Optional[List[str]] = None) -> int:
    p = argparse.ArgumentParser(
        prog="parameter-space.py",
        description="enumerate a program's legal parameter space and sweep it")
    p.add_argument("command", nargs="?", default="sweep", choices=("extract", "sweep"))
    p.add_argument("--selftest", action="store_true",
                   help="run the synthetic cases with negative controls and exit")
    p.add_argument("--program", default=DEFAULT_PROGRAM)
    p.add_argument("--storage", default=None,
                   help="default: the registry entry's storage for this program's sha, "
                        "else the built-in default")
    p.add_argument("--registry", default=DEFAULT_REGISTRY)
    p.add_argument("--json", default=None, metavar="FILE")
    p.add_argument("--max-interior", type=int, default=4096,
                   help="interior sample cap per non-monotone kernel (default 4096)")
    p.add_argument("--fail-on-disagreement", action="store_true",
                   help="exit 1 when the sweep finds a contract disagreement")
    p.add_argument("--quiet", "-q", action="store_true")
    args = p.parse_args(argv)

    if args.selftest:
        return run_selftest()

    storage = args.storage
    if storage is None:
        entry = registry_entry_by_sha(args.program, args.registry)
        storage = (entry or {}).get("storage") or DEFAULT_STORAGE
    if not os.path.isfile(args.program):
        print("parameter-space.py: program does not exist: %s" % args.program, file=sys.stderr)
        return 2
    if not os.path.isfile(storage):
        print("parameter-space.py: storage does not exist: %s" % storage, file=sys.stderr)
        return 2

    try:
        if args.command == "extract":
            record = extract(args.program, storage, args.registry)
        else:
            record = sweep(args.program, storage, args.registry, args.max_interior)
    except agc.Refusal as exc:
        print(str(exc), file=sys.stderr)
        return 1

    if args.json:
        with open(args.json, "w", encoding="utf-8") as fh:
            json.dump(record, fh, indent=2, sort_keys=True)
            fh.write("\n")
        if not args.quiet:
            print("wrote %s" % args.json)
    if not args.quiet:
        if args.command == "extract":
            c = record["counts"]
            print("parameter space: %d assume sites / %d subjects / %d launch-shape sites / "
                  "%d storage regions" % (c["assume_sites"], c["assume_subjects"],
                                          c["launch_shape_sites"], c["storage_regions"]))
        else:
            cov = record["coverage"]
            print("VERDICT sweep: stride=%s" % record["stride_agreement"])
            print("  kernels arena-addressing %d (legal box %d, refused points %d)"
                  % (cov["kernels_arena_addressing"], cov["kernels_legal_box"],
                     cov["kernels_with_refused_points"]))
            print("  points checked %d / legal %d / wall %ss"
                  % (cov["points_checked"], cov["points_legal"], cov["wall_seconds"]))
            print("  refused by rule: %s" % json.dumps(cov["refused_by_rule"], sort_keys=True))
            print("  disagreements: %d" % len(record["disagreements"]))
            for d in record["disagreements"][:12]:
                print("    [%s] %s %s" % (d["kind"], d.get("kernel", ""),
                                          (d.get("note") or "")[:110]))
    if args.fail_on_disagreement and record.get("disagreements"):
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
