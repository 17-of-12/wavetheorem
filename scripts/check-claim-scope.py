#!/usr/bin/env python3
"""Claim scope: schema validation and invocation coverage (docs/41).

Two jobs, one file, because the vocabulary and the checker have to agree:

  check-claim-scope.py --check-schemas
      Validate every kernels/*/certificates/manifest.json it can find: each
      manifest against schemas/kernel-package.schema.json (when python
      jsonschema is importable) and every claim's structured `scope` against
      the vocabulary in schemas/claim-scope.schema.json. This is the section
      wired into scripts/cpu-only-check.sh. It reports the per-file schema
      verdicts and exits non-zero on any invalid manifest or scope.

  check-claim-scope.py --manifest M --invocation I
      Answer, per claim in M, whether invocation I lies inside the scope the
      claim covers. Prints a JSON report and exits 0 (the answer is the
      product; a non-zero exit means the inputs are malformed, never that a
      claim lost).

  check-claim-scope.py --selftest
      Re-run the recorded cases from fixtures/invocations/ and the negative
      schema cases, and assert each produces the expected answer. This is the
      machine reproduction of the hand-found mismatch in
      [project-home]/projects/inkling/CERTIFICATION.md: the five
      g_dsp_zero_state claims are scoped to the demo shape (grid 1, block 256)
      while the deployed listing is parametric in %blocks over [1, 1024].

VOCABULARY (full text in docs/41-CLAIM-SCOPE.md)
  A scope states, per dimension, the SET of values the claim covers, or
  {"known": false} when the claim does not state that dimension. Coverage is
  set containment: the claim covers an invocation when every value the
  invocation exhibits is inside the set the claim covers.

  Verdicts, and the precedence NOT_COVERED > UNKNOWN > COVERED:
    COVERED      every dimension is stated on both sides and the claim's set
                 contains the invocation's value.
    NOT_COVERED  some dimension is provably outside the claim's set. A single
                 provably-outside dimension decides the claim, whatever else
                 is undecidable.
    UNKNOWN      nothing is provably outside, but at least one dimension
                 cannot be read -- on the claim side, on the invocation side,
                 or both. UNKNOWN is never reported as COVERED: "the manifest
                 does not say" is not evidence of coverage.

Two rules JSON Schema cannot express and this file enforces in code (the same
split schemas/kernel-package.schema.json uses for file hashes): min <= max,
and the agreement between a `parametric` dimension and its entry in the
`parametric` list. A third rule is also code-only: a claim whose status
asserts a result (proved_*, tested) may not leave grid, block and warp all
unknown -- a proved claim always names the shape it was proved at.

Exit codes: 0 = ran and every input was well formed · 1 = a validation or
self-test failure · 2 = usage error.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCHEMAS = ROOT / "schemas"
MANIFEST_GLOB = "kernels/*/certificates/manifest.json"
INVOCATION_DIR = ROOT / "fixtures" / "invocations"
INVOCATION_SCHEMA = "invocation"

REPORT_SCHEMA = "claim-scope-check/1"
STATUSES = (
    "proved_symbolic",
    "proved_concrete",
    "tested",
    "refuted",
    "unsupported",
    "timeout",
    "not_attempted",
)
ASSERTING_STATUSES = ("proved_symbolic", "proved_concrete", "tested")
ALIASES = ("none", "page_table_injective", "prefix_shared", "unbounded")
AXES = ("grid", "block", "warp", "other")
DIMENSIONS = ("grid", "block", "warp", "dtypes", "aliasing", "in_place")
SCOPED = ("COVERED", "NOT_COVERED", "UNKNOWN")

# ---------------------------------------------------------------------------
# reading files
# ---------------------------------------------------------------------------


def load_json(path: Path):
    return json.loads(Path(path).read_text())


def write_json(path: Path, doc) -> None:
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    Path(path).write_text(json.dumps(doc, indent=2) + "\n")


def find_manifests(root: Path = ROOT) -> list:
    return sorted(str(p.relative_to(root)) for p in root.glob(MANIFEST_GLOB))


# ---------------------------------------------------------------------------
# structured scope: the code half of the schema (docs/41)
# ---------------------------------------------------------------------------

NUMERIC_KEYS = {"known", "parametric", "min", "max", "one_of"}
SET_KEYS = {"known", "values"}
PARAM_KEYS = {"name", "axis", "min", "max", "one_of"}


def _is_int(v) -> bool:
    return isinstance(v, int) and not isinstance(v, bool)


def numeric_dim_errors(dim: str, spec, prefix: str) -> list:
    """Structural + code-only rules for a grid/block/warp dimension."""
    if not isinstance(spec, dict):
        return [f"{prefix}: {dim} must be an object"]
    if spec.get("known") is False:
        extra = set(spec) - {"known"}
        return [] if not extra else [f"{prefix}: {dim}.known is false but carries {sorted(extra)}"]
    if spec.get("known") is not True:
        return [f"{prefix}: {dim}.known must be true or false"]
    errs = [f"{prefix}: {dim} has unknown key(s) {sorted(set(spec) - NUMERIC_KEYS)}"] if set(spec) - NUMERIC_KEYS else []
    if "parametric" not in spec:
        errs.append(f"{prefix}: {dim} is stated but has no `parametric` flag")
        return errs
    parametric = spec["parametric"]
    if not isinstance(parametric, bool):
        errs.append(f"{prefix}: {dim}.parametric must be a boolean")
        return errs
    has_range = "min" in spec or "max" in spec
    has_set = "one_of" in spec
    if has_range and has_set:
        errs.append(f"{prefix}: {dim} cannot carry both min/max and one_of")
    elif has_set:
        vals = spec["one_of"]
        if not isinstance(vals, list) or not vals or not all(_is_int(v) for v in vals):
            errs.append(f"{prefix}: {dim}.one_of must be a non-empty unique list of integers")
        elif len(set(vals)) != len(vals):
            errs.append(f"{prefix}: {dim}.one_of has duplicates")
        elif not parametric:
            # a value set is a parameter's value set; a concrete constant is min == max
            errs.append(f"{prefix}: {dim}.one_of requires parametric=true")
    elif has_range:
        if "min" not in spec or "max" not in spec:
            errs.append(f"{prefix}: {dim} needs both min and max")
        else:
            # code-only rule JSON Schema cannot express
            if spec["min"] > spec["max"]:
                errs.append(f"{prefix}: {dim}.min {spec['min']} > max {spec['max']}")
            for k in ("min", "max"):
                if spec[k] < 0:
                    errs.append(f"{prefix}: {dim}.{k} is negative")
    else:
        errs.append(f"{prefix}: {dim} states neither min/max nor one_of")
    return errs


def value_set_errors(kind: str, spec, prefix: str, item_type=str, enum_values=None) -> list:
    """Structural rules for a dtypes / aliasing / in_place value set: either
    {"known": false} or {"known": true, "values": [...]} with in-vocabulary,
    duplicate-free members."""
    if not isinstance(spec, dict):
        return [f"{prefix}: {kind} must be an object"]
    if spec.get("known") is False:
        extra = set(spec) - {"known"}
        return [] if not extra else [f"{prefix}: {kind}.known is false but carries {sorted(extra)}"]
    if spec.get("known") is not True:
        return [f"{prefix}: {kind}.known must be true or false"]
    errs = [f"{prefix}: {kind} has unknown key(s) {sorted(set(spec) - SET_KEYS)}"] if set(spec) - SET_KEYS else []
    vals = spec.get("values")
    if not isinstance(vals, list) or not vals:
        return errs + [f"{prefix}: {kind}.values must be a non-empty list"]
    if len(set(vals)) != len(vals):
        errs.append(f"{prefix}: {kind}.values has duplicates")
    for v in vals:
        if not isinstance(v, item_type):
            errs.append(f"{prefix}: {kind}.values holds {v!r}, not a {item_type.__name__}")
        elif enum_values is not None and v not in enum_values:
            errs.append(f"{prefix}: {kind}.values holds {v!r}, outside the vocabulary {list(enum_values)}")
    return errs


def param_decl_errors(entry, index: int, prefix: str) -> list:
    if not isinstance(entry, dict):
        return [f"{prefix}: parametric[{index}] must be an object"]
    errs = [f"{prefix}: parametric[{index}] has unknown key(s) {sorted(set(entry) - PARAM_KEYS)}"] if set(entry) - PARAM_KEYS else []
    name = entry.get("name")
    if not isinstance(name, str) or not name:
        errs.append(f"{prefix}: parametric[{index}].name must be a non-empty string")
    axis = entry.get("axis")
    if axis not in AXES:
        errs.append(f"{prefix}: parametric[{index}].axis {axis!r} not in {list(AXES)}")
    has_range = "min" in entry and "max" in entry
    has_set = "one_of" in entry
    if has_range == has_set:
        errs.append(f"{prefix}: parametric[{index}] needs exactly one of (min,max) or one_of")
    if has_range:
        if _is_int(entry["min"]) and _is_int(entry["max"]) and entry["min"] > entry["max"]:
            errs.append(f"{prefix}: parametric[{index}].min {entry['min']} > max {entry['max']}")
    if has_set and (not isinstance(entry["one_of"], list) or not entry["one_of"]
                    or not all(_is_int(v) for v in entry["one_of"])):
        errs.append(f"{prefix}: parametric[{index}].one_of must be a non-empty list of integers")
    return errs


def scope_errors(scope, prefix: str = "scope") -> list:
    """Every rule for a scope object: the JSON Schema in
    schemas/claim-scope.schema.json (when jsonschema is importable) plus the
    structural and code-only rules in structural_scope_errors, which run
    either way."""
    if not isinstance(scope, dict):
        return [f"{prefix}: must be an object"]
    return (structural_scope_errors(scope, prefix)
            + [f"{prefix}: {e}" for e in schema_errors(scope, "claim-scope.schema.json")])


def structural_scope_errors(scope: dict, prefix: str) -> list:
    """The structural and code-only half of the scope vocabulary: what
    schemas/claim-scope.schema.json says that JSON Schema cannot check (the
    min <= max rule, the parametric-dimension agreement) and everything the
    schema checks that still has to be checked in a tree without jsonschema."""
    if not isinstance(scope, dict):
        return [f"{prefix}: must be an object"]
    required = set(DIMENSIONS) | {"parametric", "note"}
    errs = []
    missing = required - set(scope)
    if missing:
        errs.append(f"{prefix}: missing key(s) {sorted(missing)}")
    for dim in ("grid", "block", "warp"):
        if dim in scope:
            errs += numeric_dim_errors(dim, scope[dim], prefix)
    if "dtypes" in scope:
        errs += value_set_errors("dtypes", scope["dtypes"], prefix)
    if "aliasing" in scope:
        errs += value_set_errors("aliasing", scope["aliasing"], prefix, str, ALIASES)
    if "in_place" in scope:
        errs += value_set_errors("in_place", scope["in_place"], prefix, bool)
    if "parametric" in scope and not isinstance(scope["parametric"], list):
        errs.append(f"{prefix}: parametric must be a list")
    elif isinstance(scope.get("parametric"), list):
        names = [e.get("name") for e in scope["parametric"] if isinstance(e, dict)]
        if len(names) != len(set(names)):
            errs.append(f"{prefix}: duplicate parameter name(s) {sorted({n for n in names if names.count(n) > 1})}")
        for i, e in enumerate(scope["parametric"]):
            errs += param_decl_errors(e, i, prefix)
        # code-only rule: a parametric dimension and its declaration must agree
        for axis in ("grid", "block", "warp"):
            if axis not in scope:
                continue
            dim = scope[axis]
            decls = [e for e in scope["parametric"] if isinstance(e, dict) and e.get("axis") == axis]
            if isinstance(dim, dict) and dim.get("known") is True and dim.get("parametric") is True:
                if len(decls) != 1:
                    errs.append(f"{prefix}: {axis} is parametric but {len(decls)} parametric entries declare axis {axis}")
                elif not _same_bounds(dim, decls[0]):
                    errs.append(f"{prefix}: {axis} bounds disagree with parametric entry {decls[0].get('name')}")
            elif decls:
                errs.append(f"{prefix}: parametric entry {decls[0].get('name')} declares axis {axis} but {axis} is not a parametric dimension")
    if "note" in scope and not (isinstance(scope["note"], str) and scope["note"].strip()):
        errs.append(f"{prefix}: note must be a non-empty string")
    return errs


def _same_bounds(dim, decl) -> bool:
    if "one_of" in dim or "one_of" in decl:
        a, b = dim.get("one_of"), decl.get("one_of")
        return isinstance(a, list) and isinstance(b, list) and set(a) == set(b)
    return dim.get("min") == decl.get("min") and dim.get("max") == decl.get("max")


def schema_errors(obj, schema_name: str) -> list:
    """jsonschema validation, [] when jsonschema is not importable (the
    caller still ran the structural checks in this file)."""
    try:
        import jsonschema
    except Exception:
        return []
    schema = load_json(SCHEMAS / schema_name)
    return [
        f"{'/'.join(str(p) for p in e.path) or '<root>'}: {e.message}"
        for e in jsonschema.Draft7Validator(schema).iter_errors(obj)
    ]


def claim_errors(claims, source: str) -> list:
    """Every claim-level rule: the status vocabulary, the scope vocabulary, and
    the code-only rule that a claim asserting a result names its geometry."""
    errs: list = []
    for i, claim in enumerate(claims or []):
        if not isinstance(claim, dict):
            errs.append(f"{source}: claims[{i}] must be an object")
            continue
        status = claim.get("status")
        if status not in STATUSES:
            errs.append(f"{source}: claims[{i}].status {status!r} not in {list(STATUSES)}")
        scope = claim.get("scope")
        if isinstance(scope, dict):
            prefix = f"{source}: claims[{i}] ({claim.get('property')}) scope"
            errs += scope_errors(scope, prefix)
            # code-only rule: a proved/tested claim always names a shape
            if status in ASSERTING_STATUSES:
                unstated = [d for d in ("grid", "block", "warp")
                            if isinstance(scope.get(d), dict) and scope[d].get("known") is False]
                if len(unstated) == 3:
                    errs.append(f"{prefix}: status {status} asserts a result but leaves grid, block and warp all unknown")
    return errs


def manifest_errors(manifest_path: Path) -> list:
    """All schema errors for one manifest: the manifest envelope (when
    jsonschema is available) plus every claim's structured scope."""
    try:
        manifest = load_json(manifest_path)
    except Exception as e:  # a manifest that does not parse is a named failure
        return [f"{manifest_path}: not valid JSON: {e}"]
    errs = [f"{manifest_path}: {e}" for e in schema_errors(manifest, "kernel-package.schema.json")]
    return errs + claim_errors(manifest.get("claims"), str(manifest_path))


# ---------------------------------------------------------------------------
# invocation records
# ---------------------------------------------------------------------------

INVOCATION_KEYS = {"kernel_id", "source", "target", "scope"}


def invocation_errors(invocation) -> list:
    """The invocation-record envelope (docs/41 'invocation record'); the
    payload is validated as a scope."""
    if not isinstance(invocation, dict):
        return ["invocation: must be an object"]
    errs = [f"invocation: unknown key(s) {sorted(set(invocation) - INVOCATION_KEYS)}"] if set(invocation) - INVOCATION_KEYS else []
    for key in ("kernel_id", "source", "target"):
        v = invocation.get(key)
        if not isinstance(v, str) or not v.strip():
            errs.append(f"invocation: {key} must be a non-empty string")
    if "scope" not in invocation:
        errs.append("invocation: missing scope")
        return errs
    return errs + scope_errors(invocation["scope"], "invocation.scope")


# ---------------------------------------------------------------------------
# coverage
# ---------------------------------------------------------------------------


def fmt_num(spec) -> str:
    if spec.get("one_of") is not None:
        body = "{" + ",".join(str(v) for v in sorted(spec["one_of"])) + "}"
    else:
        lo, hi = spec["min"], spec["max"]
        body = str(lo) if lo == hi else f"{lo}..{hi}"
    return body + (" (parametric)" if spec.get("parametric") else "")


def _values(spec):
    if spec.get("one_of") is not None:
        return "set", frozenset(spec["one_of"])
    return "range", (spec["min"], spec["max"])


def numeric_covered(claim, invocation) -> bool:
    """Is every value the invocation exhibits inside the claim's value set?"""
    ck, cv = _values(claim)
    ik, iv = _values(invocation)
    if ck == "set" and ik == "set":
        return iv <= cv
    if ck == "range" and ik == "set":
        return all(cv[0] <= v <= cv[1] for v in iv)
    if ck == "range" and ik == "range":
        return cv[0] <= iv[0] and iv[1] <= cv[1]
    # a finite set covers a range only if the range is small enough to enumerate
    if ik == "range" and iv[1] - iv[0] > 65536:
        return False
    return all(v in cv for v in range(iv[0], iv[1] + 1))


def compare_dimension(dim: str, claim, invocation) -> tuple:
    """(verdict, detail) for one dimension of a claim against one invocation."""
    if dim in ("dtypes", "aliasing", "in_place"):
        if claim.get("known") is False:
            return "UNKNOWN", f"claim does not state {dim}; nothing to check it against"
        if invocation.get("known") is False:
            return "UNKNOWN", f"invocation does not state {dim}; the claim's set cannot be confirmed"
        cs, ivs = set(claim["values"]), set(invocation["values"])
        if ivs <= cs:
            return "COVERED", f"claim covers {sorted(cs)}; invocation exhibits {sorted(ivs)}"
        return "NOT_COVERED", (f"claim covers {sorted(cs)}; "
                               f"invocation exhibits {sorted(ivs - cs)} which is outside that set")
    if claim.get("known") is False:
        return "UNKNOWN", f"claim does not state {dim}; nothing to check it against"
    if invocation.get("known") is False:
        return "UNKNOWN", f"invocation does not state {dim}; the claim's set cannot be confirmed"
    if numeric_covered(claim, invocation):
        return "COVERED", f"claim covers {fmt_num(claim)}; invocation is {fmt_num(invocation)}"
    return "NOT_COVERED", (f"claim covers {fmt_num(claim)}; "
                           f"invocation is {fmt_num(invocation)}, which is outside that set")


def compare_target(manifest, invocation) -> tuple:
    """Target coverage comes from the manifest's `targets[]` array, which is
    already structured and schema-bound, so scope does not duplicate it."""
    target = invocation["target"]
    targets = manifest.get("targets")
    if targets is None:
        return "UNKNOWN", (f"manifest declares no targets; cannot decide whether the invocation's "
                           f"target {target} is covered")
    entry = next((t for t in targets if t.get("target") == target), None)
    if entry is None:
        declared = sorted(t.get("target", "?") for t in targets)
        return "NOT_COVERED", f"manifest targets {declared}; invocation ran on {target}"
    wave = entry.get("wave_size")
    warp = invocation["scope"].get("warp")
    if warp.get("known") is True and warp.get("parametric") is False:
        # a non-parametric warp is a constant: either one_of [...] or min == max
        warp_values = set(warp["one_of"]) if "one_of" in warp else {warp["min"]}
        if warp_values != {wave}:
            return "NOT_COVERED", (f"target {target} declares wave_size {wave}; "
                                   f"the invocation records warp {sorted(warp_values)}")
    return "COVERED", f"manifest targets {sorted(t.get('target', '?') for t in targets)}; invocation ran on {target}"


def check(manifest, invocation, manifest_path: str = "") -> dict:
    """Per-claim verdicts for one invocation of one kernel."""
    errors = invocation_errors(invocation)
    if not manifest.get("kernel_id"):
        errors.append("manifest: kernel_id is empty")
    elif manifest["kernel_id"] != invocation["kernel_id"]:
        errors.append(f"kernel mismatch: manifest is {manifest['kernel_id']}, "
                      f"invocation is {invocation['kernel_id']}")
    if errors:
        raise ValueError("; ".join(errors))

    results = []
    summary = {v: 0 for v in SCOPED}
    for claim in manifest.get("claims") or []:
        reasons = []
        verdict_by_dim = []
        target_verdict, target_detail = compare_target(manifest, invocation)
        verdict_by_dim.append(("target", target_verdict, target_detail))
        for dim in DIMENSIONS:
            if dim not in claim.get("scope", {}):
                continue
            verdict, detail = compare_dimension(dim, claim["scope"][dim], invocation["scope"][dim])
            verdict_by_dim.append((dim, verdict, detail))
        # precedence: a provably-outside dimension decides the claim; otherwise an
        # unreadable dimension keeps it UNKNOWN; only an all-covered claim is COVERED.
        if any(v == "NOT_COVERED" for _, v, _ in verdict_by_dim):
            verdict = "NOT_COVERED"
        elif any(v == "UNKNOWN" for _, v, _ in verdict_by_dim):
            verdict = "UNKNOWN"
        else:
            verdict = "COVERED"
        summary[verdict] += 1
        results.append({
            "property": claim.get("property"),
            "status": claim.get("status"),
            "verdict": verdict,
            "scope_note": claim["scope"].get("note") if isinstance(claim.get("scope"), dict) else claim.get("scope"),
            "reasons": [{"dimension": d, "verdict": v, "detail": t} for d, v, t in verdict_by_dim if v != "COVERED"],
            "dimensions": {d: v for d, v, _ in verdict_by_dim},
        })
    return {
        "schema": REPORT_SCHEMA,
        "manifest": manifest_path,
        "kernel_id": manifest["kernel_id"],
        "invocation": {"kernel_id": invocation["kernel_id"], "target": invocation["target"],
                       "source": invocation["source"]},
        "summary": summary,
        "results": results,
    }


# ---------------------------------------------------------------------------
# self-test: the recorded cases (docs/41 'worked example')
# ---------------------------------------------------------------------------


def selftest_cases() -> list:
    """(case name, manifest, invocation record, expected verdict, expected substring)

    The first two are the hand-found finding reproduced mechanically: the
    invocation read off the deployed listing vs the same kernel's certified
    demo shape, both against kernels/g_dsp_zero_state/certificates/manifest.json.
    """
    return [
        ("deployed_invocation_is_not_covered",
         "kernels/g_dsp_zero_state/certificates/manifest.json",
         "fixtures/invocations/g_dsp_zero_state.deployed.json",
         "NOT_COVERED", "grid"),
        ("certified_demo_invocation_is_covered",
         "kernels/g_dsp_zero_state/certificates/manifest.json",
         "fixtures/invocations/g_dsp_zero_state.demo.json",
         "COVERED", None),
        ("unstated_invocation_dimension_is_unknown",
         "kernels/g_dsp_zero_state/certificates/manifest.json",
         "fixtures/invocations/g_dsp_zero_state.block_unstated.json",
         "UNKNOWN", "block"),
        ("unproven_placeholder_scope_is_unknown",
         "kernels/q3-flash2-ts2-rdna4/certificates/manifest.json",
         "fixtures/invocations/g_ink_attention_flash2_ts2_rdna4.demo.json",
         "UNKNOWN", "target"),
        ("wrong_target_is_not_covered",
         "kernels/g_dsp_zero_state/certificates/manifest.json",
         "fixtures/invocations/g_dsp_zero_state.gfx1151.json",
         "NOT_COVERED", "target"),
    ]


NEGATIVE_SCHEMA_CASES = [
    ("min_greater_than_max",
     {"grid": {"known": True, "parametric": False, "min": 4, "max": 1}, "block": {"known": True, "parametric": False, "min": 1, "max": 1},
      "warp": {"known": True, "parametric": False, "min": 32, "max": 32}, "dtypes": {"known": True, "values": ["float32"]},
      "aliasing": {"known": True, "values": ["none"]}, "in_place": {"known": True, "values": [False]},
      "parametric": [], "note": "negative control: min > max"},
     "min 4 > max 1"),
    ("unknown_dim_with_stray_key",
     {"grid": {"known": False, "min": 1}, "block": {"known": True, "parametric": False, "min": 1, "max": 1},
      "warp": {"known": True, "parametric": False, "min": 32, "max": 32}, "dtypes": {"known": True, "values": ["float32"]},
      "aliasing": {"known": True, "values": ["none"]}, "in_place": {"known": True, "values": [False]},
      "parametric": [], "note": "negative control: known:false with a min"},
     "known is false but carries"),
    ("parametric_dim_without_declaration",
     {"grid": {"known": True, "parametric": True, "min": 1, "max": 1024},
      "block": {"known": True, "parametric": False, "min": 256, "max": 256},
      "warp": {"known": True, "parametric": False, "min": 32, "max": 32}, "dtypes": {"known": True, "values": ["float32"]},
      "aliasing": {"known": True, "values": ["none"]}, "in_place": {"known": True, "values": [False]},
      "parametric": [], "note": "negative control: parametric grid with no parametric entry"},
     "is parametric but 0 parametric entries declare axis grid"),
    ("set_valued_dim_not_parametric",
     {"grid": {"known": True, "parametric": False, "one_of": [1024, 2048]},
      "block": {"known": True, "parametric": False, "min": 256, "max": 256},
      "warp": {"known": True, "parametric": False, "min": 32, "max": 32}, "dtypes": {"known": True, "values": ["float32"]},
      "aliasing": {"known": True, "values": ["none"]}, "in_place": {"known": True, "values": [False]},
      "parametric": [], "note": "negative control: one_of on a non-parametric dimension"},
     "one_of requires parametric=true"),
    ("aliasing_outside_vocabulary",
     {"grid": {"known": True, "parametric": False, "min": 1, "max": 1},
      "block": {"known": True, "parametric": False, "min": 256, "max": 256},
      "warp": {"known": True, "parametric": False, "min": 32, "max": 32}, "dtypes": {"known": True, "values": ["float32"]},
      "aliasing": {"known": True, "values": ["magically_shared"]}, "in_place": {"known": True, "values": [False]},
      "parametric": [], "note": "negative control: aliasing value outside the vocabulary"},
     "outside the vocabulary"),
    ("proved_claim_with_empty_geometry",
     {"grid": {"known": False}, "block": {"known": False}, "warp": {"known": False},
      "dtypes": {"known": True, "values": ["float32"]}, "aliasing": {"known": True, "values": ["none"]},
      "in_place": {"known": True, "values": [False]}, "parametric": [],
      "note": "negative control: a proved claim may not be shape-less"},
     "leaves grid, block and warp all unknown"),
]


def run_selftest(root: Path = ROOT) -> tuple:
    """Returns (n_passed, lines, rc). Mirrors scripts/doc-staleness-check.sh's
    self-test contract: every case must produce the recorded answer."""
    lines, failures = [], 0

    def check_case(label, expected, actual, detail):
        nonlocal failures
        ok = expected == actual
        if not ok:
            failures += 1
        lines.append(f"SELFTEST {'PASS' if ok else 'FAIL'} [{label}] expected {expected}, got {actual}{': ' + detail if detail else ''}")

    for name, manifest_rel, invocation_rel, expected, want_substring in selftest_cases():
        manifest_path = root / manifest_rel
        invocation_path = root / invocation_rel
        try:
            report = check(load_json(manifest_path), load_json(invocation_path), manifest_rel)
        except Exception as e:
            failures += 1
            lines.append(f"SELFTEST FAIL [{name}] {e}")
            continue
        per_claim = {r["property"]: r["verdict"] for r in report["results"]}
        if len(set(per_claim.values())) != 1:
            failures += 1
            lines.append(f"SELFTEST FAIL [{name}] claims disagree: {per_claim}")
            continue
        verdict = next(iter(per_claim.values()))
        detail = json.dumps(report["results"][0]["reasons"])[:120] if report["results"][0]["reasons"] else ""
        if want_substring and want_substring not in detail:
            failures += 1
            lines.append(f"SELFTEST FAIL [{name}] verdict {verdict} but no {want_substring!r} in reasons: {detail}")
            continue
        check_case(name, expected, verdict, detail)

    for name, bad_scope, expected_substring in NEGATIVE_SCHEMA_CASES:
        if name == "proved_claim_with_empty_geometry":
            errs = claim_errors([{"property": "bounds_in_allocation", "scope": bad_scope,
                              "status": "proved_concrete"}], f"selftest[{name}]")
        else:
            errs = scope_errors(bad_scope, f"{name} scope")
        hit = [e for e in errs if expected_substring in e]
        ok = bool(hit)
        if not ok:
            failures += 1
        lines.append(f"SELFTEST {'PASS' if ok else 'FAIL'} [schema:{name}] "
                     f"{'refused: ' + hit[0] if hit else 'accepted an invalid scope: ' + json.dumps(errs)[:120]}")

    # the invocation envelope is validated too
    bad_inv = invocation_errors({"kernel_id": "x", "source": "s", "scope": {}})
    ok = any("target" in e for e in bad_inv)
    failures += 0 if ok else 1
    lines.append(f"SELFTEST {'PASS' if ok else 'FAIL'} [invocation:missing_target] "
                 f"{'refused: ' + next(e for e in bad_inv if 'target' in e) if ok else json.dumps(bad_inv)[:120]}")

    n = len(lines)
    rc = 1 if failures else 0
    return n, lines, rc


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------


def cmd_check_schemas(args) -> int:
    manifests = find_manifests(ROOT)
    if not manifests:
        print(f"NO MANIFESTS FOUND under {MANIFEST_GLOB}", file=sys.stderr)
        return 1
    if not args.quiet:
        try:
            import jsonschema  # noqa: F401
        except Exception:
            print("note: python jsonschema not installed; structural scope checks only "
                  "(the manifest-envelope schema was not run)", file=sys.stderr)
    bad = 0
    for rel in manifests:
        errs = manifest_errors(ROOT / rel)
        doc = load_json(ROOT / rel)
        n = len(doc.get("claims") or [])
        structured = sum(1 for c in (doc.get("claims") or []) if isinstance(c.get("scope"), dict))
        if errs:
            bad += 1
            print(f"INVALID {rel} ({n} claims, {structured} structured)")
            for e in errs[:8]:
                print(f"  {e}")
            if len(errs) > 8:
                print(f"  ... {len(errs) - 8} more")
        elif not args.quiet:
            print(f"OK {rel} ({n} claims, {structured} structured)")
    print(f"claim-scope schema check: {len(manifests)} manifests, {bad} invalid")
    return 1 if bad else 0


def cmd_report(args) -> int:
    manifest_path = Path(args.manifest)
    invocation_path = Path(args.invocation)
    try:
        report = check(load_json(manifest_path), load_json(invocation_path), str(manifest_path))
    except Exception as e:
        print(f"ERROR: {e}", file=sys.stderr)
        return 1
    if args.out:
        write_json(Path(args.out), report)
    if not args.quiet:
        print(json.dumps(report, indent=2))
    return 0


def cmd_selftest(args) -> int:
    n, lines, rc = run_selftest(ROOT)
    for line in lines:
        print(line)
    print(f"self-test {'OK' if rc == 0 else 'FAILED'}: {n} cases, "
          f"{'all produced the recorded answer' if rc == 0 else 'see FAIL lines above'} (rc={rc})")
    if args.out and rc == 0:
        report = check(load_json(ROOT / selftest_cases()[0][1]),
                       load_json(ROOT / selftest_cases()[0][2]), selftest_cases()[0][1])
        write_json(Path(args.out), report)
    return rc


def main(argv=None) -> int:
    p = argparse.ArgumentParser(prog="check-claim-scope.py", description=__doc__.splitlines()[0],
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    mode = p.add_mutually_exclusive_group(required=True)
    mode.add_argument("--check-schemas", action="store_true", help="validate every kernels/*/certificates/manifest.json (gate section)")
    mode.add_argument("--selftest", action="store_true", help="re-run the recorded cases and the negative controls")
    mode.add_argument("--manifest", help="claim manifest to check")
    p.add_argument("--invocation", help="invocation record to check the manifest against")
    p.add_argument("--out", help="write the JSON report here instead of stdout")
    p.add_argument("--quiet", action="store_true", help="suppress the per-file / per-report listing")
    args = p.parse_args(argv)

    if args.check_schemas:
        return cmd_check_schemas(args)
    if args.selftest:
        if args.manifest:
            p.error("--selftest does not take --manifest")
        return cmd_selftest(args)
    if not args.manifest or not args.invocation:
        p.error("--manifest needs --invocation")
    return cmd_report(args)


if __name__ == "__main__":
    sys.exit(main())
