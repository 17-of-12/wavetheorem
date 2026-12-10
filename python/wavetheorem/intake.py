#!/usr/bin/env python3
"""Kernel-package intake (docs/14): the pipeline a manually written kernel
must pass to get a proof attempt.

Five stages, in order:

  1. classify   what the input file is, from evidence (Loom IR? HIP/CUDA
                source? LLVM IR? PTX? unknown). Loom IR is the only
                admissible format today.
  2. contract   the package's trusted contract (schemas/contract.schema.json),
                named by path and sha256 in the manifest.
  3. reference  an independent CPU reference exists and is readable. Intake
                never runs it.
  4. Reader     the pinned Loom Reader (tmp/lark, docs/09) translates the
                kernel against its task.json, or refuses with a named code.
  5. obligations  the structural obligations (docs/11 §1) and their claim
                statuses. Intake reports which claims are `not_attempted`
                and what blocks them.

Honesty rules (binding):
  * intake never marks a claim proved. It only reports the status the
    author wrote and whether the evidence behind it holds.
  * a claim moves only on evidence with a hash (docs/13 §4 vocabulary:
    proved_symbolic, proved_concrete, tested, refuted, unsupported,
    timeout, not_attempted).
  * a kernel that is not Loom IR cannot get a certificate today; the
    refusal says so and says what to do instead.
"""

from __future__ import annotations

import hashlib
import json
import os
import re
import stat
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCHEMAS = ROOT / "schemas"
TEMPLATE = ROOT / "kernels" / "_template"

# Pinned Loom Reader (docs/09 §1). Read-only: intake never writes under tmp/.
LARK_CHECKOUT = ROOT / "tmp" / "lark"
LARK_VENV_PYTHON = ROOT / "tmp" / "venv-lark" / "bin" / "python"

REPORT_KIND = "wavetheorem-admission-report"

# Claim vocabulary, docs/13 §4. Do not extend without a policy change:
# there is no status meaning "probably fine".
VOCABULARY = (
    "proved_symbolic",
    "proved_concrete",
    "tested",
    "refuted",
    "unsupported",
    "timeout",
    "not_attempted",
)
# Statuses that assert a result about the kernel: a claim in one of these
# must stand on a non-empty, hash-verified evidence list. `refuted` is
# code-enforced only; the schema's non-null rule is scoped, per docs/13 §4,
# to proved_* and tested.
EVIDENCE_REQUIRED = {"proved_symbolic", "proved_concrete", "tested", "refuted"}

# Obligations a source-extraction binding can support: address/layout
# arithmetic on a byte-exact slice, plus the byte-level reading of
# `numerical_bitwise` (ADR-017): for a copy kernel, "the store's bytes are
# the load's bytes" is a statement about the element index map and the byte
# offsets with the element type opaque - no FP or cross-lane semantics. A
# value-preservation reading of `numerical_bitwise` (f16 arithmetic) is still
# a machine obligation and still needs a Reader/certificate; the claim's
# `scope` field must say which reading it is. Every other contract
# obligation is a machine property and needs a Reader/certificate, not a
# digest. This is an allowlist on purpose: the claim `property` is free
# text, so a denylist is evadable by spelling and by the obligations the
# denylist forgot.
SOURCE_EXTRACTION_OBLIGATIONS = {
    "address_equivalence",
    "bounds_in_allocation",
    "byte_range_valid",
    "no_address_wrap",
    "numerical_bitwise",
    # Stride-agreement records (added 2026-12-07, docs/14 rule 5, docs/50 item 7):
    # static address arithmetic proved in the byte-identical proof file
    # (WaveTheorem.Campaign.KvStorePaged, stride-agreement section) - the same
    # class as the five above, not machine obligations. Each record carries a
    # Challenge twin (challenge comparator), a theorem name in the proof file
    # (rule 6) and hash-bound evidence; the refutation is a Lean-checked
    # statement, not a script assertion (scripts/stride-agreement-check.py).
    "stride_agreement",
    "stride_agreement_deployed_pair",
    "stride_agreement_split_refuted_f16_arena",
    # stride_agreement_fp4_pair added 2026-12-09 (decision
    # 2026-12-09-fp4-parameter-space): the fp4 pair layout's concrete record
    # (1104, 1104) coherent over the pair region (planes 8, pool 4,194,304) -
    # same class: static address arithmetic proved in the byte-identical proof
    # file (WaveTheorem.Campaign.KvStorePaged, stride-agreement section).
    "stride_agreement_fp4_pair",
}
# ADR-019: a claim whose theorem lives in the pinned verifier tree carries a
# per-claim proof override (schemas/kernel-package.schema.json claim.proof) and
# is bound by the verifier-tree pin, not by this package's source-extraction
# slice: the challenge comparator validates the override and routes the claim
# (docs/32 section 9), scripts/kvread-agree-check.py carries the substance
# (gate section kvread-agree). The binding stage routes such claims out of the
# allowlist/declaration checks below - after validating the override's shape,
# so a malformed override is a named refusal and never a silent exclusion.
ASSERTING_STATUSES = {"proved_symbolic", "proved_concrete", "tested"}
BINDING_ASSERTING_STATUSES = ASSERTING_STATUSES | {"refuted"}
PROGRAM_SIZE_CAP = 256 * 1024 * 1024

# The shape of a claim-level proof override (ADR-019; mirrors
# schemas/kernel-package.schema.json claim.proof and challenge.py
# _validate_verifier_override). Returns None when the override is well-formed,
# else a named defect string. The binding stage calls this before routing a
# verifier-tree claim out of the source-extraction checks: a malformed override
# is a refusal, never a silent exclusion.
VERIFIER_TREE = "lark-verifier"
VERIFIER_OVERRIDE_KEYS = {"tree", "module", "source", "sha256"}
_VERIFIER_SHA256_RE = re.compile(r"[0-9a-f]{64}")


def _verifier_override_defect(prop, proof):
    if not isinstance(proof, dict):
        return f"claim {prop!r}: proof override must be an object"
    unknown = set(proof) - VERIFIER_OVERRIDE_KEYS
    if unknown:
        return f"claim {prop!r}: proof override has unknown key(s) {sorted(unknown)}"
    missing = VERIFIER_OVERRIDE_KEYS - set(proof)
    if missing:
        return f"claim {prop!r}: proof override is missing {sorted(missing)}"
    if proof["tree"] != VERIFIER_TREE:
        return f"claim {prop!r}: proof.tree {proof['tree']!r} is not {VERIFIER_TREE!r}"
    for k in ("module", "source"):
        v = proof[k]
        if not isinstance(v, str) or not v:
            return f"claim {prop!r}: proof.{k} must be a non-empty string"
    if not isinstance(proof["sha256"], str) or not _VERIFIER_SHA256_RE.fullmatch(proof["sha256"]):
        return f"claim {prop!r}: proof.sha256 must be 64 hex characters"
    return None

# The nearest supported path for every non-Loom input.
NEAREST_PATH = (
    "compile to Loom IR with `loom-compile`, or hand-port to the Reader's "
    "subset (docs/09 §3)"
)

# Package layout (docs/14 §1). The four core files are required for any
# admission; the strict gate additionally requires the full skeleton.
CORE_FILES = (
    "certificates/manifest.json",
    "task.json",
    "src/kernel.loom",
    "reference.py",
)
STRICT_EXTRA_FILES = ("contract.json", "README.md", "spec.lean", "provenance.json")
MANIFEST_REL = "certificates/manifest.json"
KERNEL_REL = "src/kernel.loom"
TASK_REL = "task.json"
CONTRACT_REL = "contract.json"
KNOWN_FILES = CORE_FILES + STRICT_EXTRA_FILES

# Same exit-code contract as cli.py (kept here so intake has no import
# edge onto the CLI).
EXIT_OK, EXIT_CHECK, EXIT_INPUT, EXIT_INFRA = 0, 1, 2, 3


# ---------------------------------------------------------------------------
# Stage 1: classify
# ---------------------------------------------------------------------------

def classify_path(path: Path) -> dict:
    """Say what a file is, from evidence in the file itself.

    Returns {path, detected, why, admissible, reason, next_step}. Loom IR
    with a kernel.def is the only admissible format; everything else comes
    back admissible=false with a one-line reason and the nearest supported
    path.
    """
    rec = {
        "path": str(path),
        "detected": "unknown",
        "why": "",
        "admissible": False,
        "reason": None,
        "next_step": None,
    }
    try:
        raw = path.read_bytes()
    except OSError as e:
        rec["why"] = "file is unreadable"
        rec["reason"] = f"cannot read {path} ({e.strerror or e})"
        rec["next_step"] = NEAREST_PATH
        return rec
    if not raw:
        rec["why"] = "empty file"
        rec["reason"] = "no content to classify"
        rec["next_step"] = NEAREST_PATH
        return rec
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError:
        rec["why"] = "binary data (not UTF-8 text)"
        rec["reason"] = "compiled artifact or binary; the Reader reads Loom IR text only"
        rec["next_step"] = NEAREST_PATH
        return rec

    first_line = next((ln for ln in text.splitlines() if ln.strip()), "")
    # Structural markers: the Loom constructs at the start of a line, not a
    # mention in a comment (a stub file may well talk about kernel.def).
    has_kernel = bool(
        re.search(r"^\s*kernel\.def\b", text, re.MULTILINE)
        or re.search(r"^\s*kernel\.launch\.config\b", text, re.MULTILINE)
    )
    has_func = bool(re.search(r"^\s*func\.def\b", text, re.MULTILINE))

    if first_line.startswith(".version"):
        rec.update(
            detected="ptx",
            why=f"PTX header: {first_line.strip()!r}",
            reason="PTX is not an input to the Reader",
            next_step=NEAREST_PATH,
        )
    elif has_kernel:
        rec.update(
            detected="loom",
            why="Loom IR markers present at line start: kernel.def / kernel.launch.config",
            admissible=True,
        )
    elif has_func:
        rec.update(
            detected="loom",
            why="Loom IR text, but no kernel.def (a func.def helper only)",
            reason="a helper function is not a certifiable kernel; the Reader certifies kernels",
            next_step="wrap the helper in the kernel.def that dispatches it, or " + NEAREST_PATH,
        )
    elif "__global__" in text:
        rec.update(
            detected="cuda_or_hip",
            why="'__global__' device-kernel marker (HIP/CUDA source)",
            reason="HIP/CUDA source is not an input to the Reader",
            next_step=NEAREST_PATH,
        )
    elif "; ModuleID =" in text or (
        "define " in text and ("target datalayout" in text or "target triple" in text)
    ):
        rec.update(
            detected="llvm_ir",
            why="LLVM IR markers (ModuleID / target datalayout, define)",
            reason="LLVM IR is not an input to the Reader",
            next_step=NEAREST_PATH,
        )
    else:
        rec["why"] = (
            "no recognized structure (no kernel.def, __global__, .version, "
            "func.def, or LLVM ModuleID)"
        )
        rec["reason"] = "unrecognized format; not Loom IR"
        rec["next_step"] = NEAREST_PATH
    return rec


# ---------------------------------------------------------------------------
# Stage 4: the pinned Loom Reader (subprocess; tmp/ is read-only here)
# ---------------------------------------------------------------------------

_READER_DRIVER = r"""
import json, sys
from pathlib import Path
from lark_kernels.frontend import translate
from lark_kernels.ir import Refusal, Task
try:
    src = Path(sys.argv[1]).read_text()
    task = Task.read(Path(sys.argv[2]))
    t = translate(src, task)
    print(json.dumps({"outcome": "translated", "entry": t.entry,
                      "instructions": len(t.program)}))
except Refusal as r:
    print(json.dumps({"outcome": "refused", "code": r.code, "detail": r.detail}))
except Exception as e:
    print(json.dumps({"outcome": "error", "type": type(e).__name__, "detail": str(e)}))
"""


def reader_available(venv_python: Path = LARK_VENV_PYTHON) -> tuple[bool, str]:
    if not venv_python.is_file():
        return False, f"pinned Lark venv missing: {venv_python}"
    if not LARK_CHECKOUT.is_dir():
        return False, f"pinned Lark checkout missing: {LARK_CHECKOUT}"
    return True, ""


def run_reader(
    kernel_path: Path,
    task_path: Path,
    venv_python: Path = LARK_VENV_PYTHON,
) -> dict:
    """Translate the kernel against its task with the pinned Reader.

    Outcome is one of:
      translated  {"outcome", "entry", "instructions"}
      refused     {"outcome", "code", "detail"}  -- the exact refusal code
      unavailable {"outcome", "reason"}          -- pinned checkout absent
      error       {"outcome", "type", "detail"}  -- the Reader crashed
    """
    ok, why = reader_available(venv_python)
    if not ok:
        return {"outcome": "unavailable", "reason": why}
    env = dict(os.environ, PYTHONDONTWRITEBYTECODE="1")
    try:
        proc = subprocess.run(
            [
                str(venv_python),
                "-c",
                _READER_DRIVER,
                str(Path(kernel_path).resolve()),
                str(Path(task_path).resolve()),
            ],
            capture_output=True,
            text=True,
            timeout=120,
            cwd=str(LARK_CHECKOUT),
            env=env,
        )
    except (subprocess.TimeoutExpired, OSError) as e:
        return {"outcome": "unavailable", "reason": f"reader did not run: {e}"}
    if proc.returncode != 0:
        tail = proc.stderr.strip().splitlines()
        return {"outcome": "error", "type": "reader-crash", "detail": tail[-1] if tail else f"exit {proc.returncode}"}
    out = proc.stdout.strip().splitlines()
    try:
        return json.loads(out[-1]) if out else {"outcome": "error", "type": "empty-output", "detail": repr(proc.stdout[:200])}
    except ValueError:
        return {"outcome": "error", "type": "bad-output", "detail": repr(proc.stdout[:200])}


# ---------------------------------------------------------------------------
# Stage 2/3: manifest, contract, evidence
# ---------------------------------------------------------------------------

def _sha256_file(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def _package_rel(package: Path, rel: object) -> Path | None:
    """Resolve a package-relative path, refusing absolute paths, `..` and
    symlinks that escape the package. None means the path is not confined."""
    if not isinstance(rel, str) or not rel:
        return None
    p = Path(rel)
    if p.is_absolute() or ".." in p.parts:
        return None
    try:
        target = (package / p).resolve()
        target.relative_to(package.resolve())
    except (OSError, ValueError):
        return None
    return target


def _validate_against_schema(doc, schema_name: str) -> list[str]:
    """Validate doc against schemas/<schema_name>; [] when clean.

    Raises LookupError when the schema file itself is missing, ValueError
    when the document is not JSON.
    """
    import jsonschema

    schema = json.loads((SCHEMAS / schema_name).read_text())
    errors = sorted(
        (
            f"{'/'.join(str(p) for p in e.path) or '<root>'}: {e.message}"
            for e in jsonschema.Draft7Validator(schema).iter_errors(doc)
        ),
    )
    return errors


def _claim_view(doc) -> list[dict]:
    claims = doc.get("claims")
    if not isinstance(claims, list):
        return []
    return [c for c in claims if isinstance(c, dict)]


def _check_evidence(package: Path, manifest: dict, report: dict, strict: bool) -> None:
    """Hash-verify every listed evidence file (code-enforced part of the
    'claims move only on hashed evidence' rule)."""
    findings = report["findings"]
    ev = manifest.get("evidence")
    errs = []
    checked = 0
    if ev is not None and not isinstance(ev, list):
        errs.append("evidence is not a list (schema)")
    elif isinstance(ev, list):
        for i, entry in enumerate(ev):
            if not isinstance(entry, dict) or "path" not in entry or "sha256" not in entry:
                errs.append(f"evidence[{i}]: not a {{path, sha256}} record")
                continue
            p = _package_rel(package, entry["path"])
            if p is None:
                errs.append(f"evidence {entry['path']}: path must be package-relative and inside the package")
                continue
            if not p.is_file():
                errs.append(f"evidence {entry['path']}: file missing")
                continue
            try:
                actual = _sha256_file(p)
            except (OSError, MemoryError) as e:
                errs.append(f"evidence {entry['path']}: unreadable ({getattr(e, 'strerror', None) or e})")
                continue
            checked += 1
            if actual != entry["sha256"]:
                errs.append(
                    f"evidence {entry['path']}: sha256 mismatch (manifest {entry['sha256']}, "
                    f"file {actual})"
                )
    ev_hashes = {e.get("sha256") for e in (ev if isinstance(ev, list) else []) if isinstance(e, dict)}
    for i, t in enumerate(manifest.get("targets") or []):
        if isinstance(t, dict) and t.get("artifact_sha256"):
            if t["artifact_sha256"] not in ev_hashes:
                errs.append(f"targets[{i}].artifact_sha256 is not backed by an evidence entry")
    report["evidence"] = {"checked": checked, "errors": errs}
    for e in errs:
        findings.append({"severity": "error", "stage": "evidence", "message": e})

    # A claim that asserts a result must stand on non-empty, verified
    # evidence. The schema already forces a non-empty list when a claim is
    # proved_*/tested; this catches the refuted case (code-only, by design)
    # and the empty-list-with-proved-claim edge the schema's minItems covers.
    statuses = {c.get("status") for c in _claim_view(manifest)}
    asserting = sorted(statuses & EVIDENCE_REQUIRED)
    if asserting and (ev is None or (isinstance(ev, list) and not ev)):
        findings.append(
            {
                "severity": "error",
                "stage": "evidence",
                "message": (
                    f"claim(s) in status {asserting} but package evidence is "
                    "empty: a claim moves only on evidence with a hash"
                ),
            }
        )


def _check_contract(package: Path, manifest: dict, report: dict, strict: bool) -> None:
    """The contract pointer must hash-match a schema-valid contract.json."""
    findings = report["findings"]
    sec = report["contract"]
    pointer = manifest.get("contract")
    if pointer is None:
        sec["pointer"] = None
        if strict:
            findings.append(
                {
                    "severity": "error",
                    "stage": "contract",
                    "message": (
                        "strict: manifest contract pointer is null; a batch "
                        "package names its trusted contract by path and sha256"
                    ),
                }
            )
        return
    sec["pointer"] = pointer
    if not isinstance(pointer, dict) or "path" not in pointer or "sha256" not in pointer:
        findings.append(
            {"severity": "error", "stage": "contract", "message": "contract pointer is not a {path, sha256} record (schema)"}
        )
        return
    p = _package_rel(package, pointer["path"])
    if p is None:
        findings.append(
            {"severity": "error", "stage": "contract", "message": f"contract {pointer['path']}: path must be package-relative and inside the package"}
        )
        return
    if not p.is_file():
        findings.append(
            {"severity": "error", "stage": "contract", "message": f"contract file missing: {pointer['path']}"}
        )
        return
    try:
        actual = _sha256_file(p)
    except (OSError, MemoryError) as e:
        findings.append(
            {"severity": "error", "stage": "contract", "message": f"contract file unreadable: {pointer['path']} ({getattr(e, 'strerror', None) or e})"}
        )
        return
    sec["sha256_matches"] = actual == pointer["sha256"]
    if not sec["sha256_matches"]:
        findings.append(
            {
                "severity": "error",
                "stage": "contract",
                "message": (
                    f"contract {pointer['path']}: sha256 mismatch (manifest "
                    f"{pointer['sha256']}, file {actual})"
                ),
            }
        )
    try:
        doc = json.loads(p.read_text())
    except (OSError, ValueError):
        findings.append(
            {"severity": "error", "stage": "contract", "message": f"contract {pointer['path']}: not valid JSON"}
        )
        return
    try:
        errs = _validate_against_schema(doc, "contract.schema.json")
    except Exception as e:  # missing schema, jsonschema absent
        findings.append(
            {"severity": "error" if strict else "warning", "stage": "contract", "message": f"contract could not be schema-validated: {e}"}
        )
        return
    sec["schema_errors"] = errs
    if isinstance(doc, dict):
        krec = doc.get("kernel") or {}
        co = krec.get("code_object_sha256")
        ev_hashes = {e.get("sha256") for e in (manifest.get("evidence") or []) if isinstance(e, dict)}
        binding = manifest.get("binding")
        is_source = isinstance(binding, dict) and binding.get("kind") == "source-extraction"
        if is_source and co == "0" * 64:
            findings.append(
                {
                    "severity": "error",
                    "stage": "contract",
                    "message": "source-extraction requires a real kernel.code_object_sha256; the zero placeholder is refused",
                }
            )
        elif isinstance(co, str) and co != "0" * 64 and co not in ev_hashes:
            findings.append(
                {
                    "severity": "error",
                    "stage": "contract",
                    "message": "contract code_object_sha256 is not backed by an evidence entry",
                }
            )
        for i, t in enumerate(manifest.get("targets") or []):
            if not isinstance(t, dict):
                continue
            if krec.get("target") is not None and t.get("target") != krec.get("target"):
                findings.append(
                    {
                        "severity": "error",
                        "stage": "contract",
                        "message": f"targets[{i}].target {t.get('target')!r} does not equal contract kernel.target {krec.get('target')!r}",
                    }
                )
            if krec.get("wave_size") is not None and t.get("wave_size") != krec.get("wave_size"):
                findings.append(
                    {
                        "severity": "error",
                        "stage": "contract",
                        "message": f"targets[{i}].wave_size {t.get('wave_size')!r} does not equal contract kernel.wave_size {krec.get('wave_size')!r}",
                    }
                )
    if errs:
        findings.append(
            {
                "severity": "error",
                "stage": "contract",
                "message": f"contract {pointer['path']} invalid: " + "; ".join(errs[:5]),
            }
        )


# ---------------------------------------------------------------------------
# admit
# ---------------------------------------------------------------------------

def _check_binding(
    package: Path, manifest: dict, report: dict, strict: bool
) -> dict | None:
    """Validate a manifest `binding` block.

    Absent or kind=reader: the Reader path (returns None). kind=source-extraction:
    the kernel must be a byte-exact slice of a named program, bound by
    program_sha256 + line_ranges + slice_sha256, with a proof file that is a
    byte copy of the canonical Lean module and a theorem name per asserted
    claim. The Reader is not run; the transcription into the Lean model is
    review-trusted (docs/14 §1b).
    """
    binding = manifest.get("binding")
    if binding is None:
        return None
    if not isinstance(binding, dict):
        report["findings"].append(
            {"severity": "error", "stage": "binding", "message": "binding is not an object"}
        )
        return {"outcome": "refused", "code": "binding", "detail": "binding is not an object"}

    def refuse(code: str, detail: str) -> dict:
        report["findings"].append(
            {"severity": "error", "stage": "binding", "message": f"{code}: {detail}"}
        )
        return {"outcome": "refused", "code": code, "detail": detail}

    kind = binding.get("kind")
    if kind == "reader":
        if "source" in binding or "proof" in binding:
            return refuse("binding", "a reader binding may not carry a source or proof record")
        return None
    if kind != "source-extraction":
        return refuse("binding", f"unknown binding kind: {kind!r}")

    src = binding.get("source")
    proof = binding.get("proof")
    if not isinstance(src, dict):
        return refuse("binding-source", "source-extraction binding requires a source record")
    if not isinstance(proof, dict):
        return refuse("binding-proof", "source-extraction binding requires a proof record")

    program_path = Path(str(src.get("program_path", "")))
    if not program_path.is_absolute():
        return refuse("source-binding", f"program_path must be absolute, got {str(program_path)!r}")
    try:
        st = program_path.stat()
    except OSError as e:
        return refuse("source-binding", f"program file unreadable: {program_path} ({e.strerror or e})")
    if not stat.S_ISREG(st.st_mode):
        return refuse("source-binding", f"program_path is not a regular file: {program_path}")
    if st.st_size > PROGRAM_SIZE_CAP:
        return refuse(
            "source-binding",
            f"program file is {st.st_size} bytes, above the {PROGRAM_SIZE_CAP}-byte cap",
        )
    try:
        program_bytes = program_path.read_bytes()
    except MemoryError:
        return refuse("source-binding", f"program file too large to read: {program_path}")
    except OSError as e:
        return refuse("source-binding", f"program file unreadable: {program_path} ({e.strerror or e})")
    actual_program = hashlib.sha256(program_bytes).hexdigest()
    if actual_program != src.get("program_sha256"):
        return refuse(
            "source-binding",
            f"program sha256 mismatch (manifest {src.get('program_sha256')}, file {actual_program})",
        )

    kernel_path = package / KERNEL_REL
    if not kernel_path.is_file():
        return refuse("source-binding", f"kernel file missing: {KERNEL_REL}")
    try:
        kernel_bytes = kernel_path.read_bytes()
    except OSError as e:
        return refuse("source-binding", f"kernel file unreadable: {KERNEL_REL} ({e.strerror or e})")
    actual_slice = hashlib.sha256(kernel_bytes).hexdigest()
    if actual_slice != src.get("slice_sha256"):
        return refuse(
            "source-binding",
            f"slice sha256 mismatch (manifest {src.get('slice_sha256')}, file {actual_slice})",
        )
    if actual_program == actual_slice:
        return refuse(
            "source-binding",
            "program is byte-identical to the kernel slice; a package cannot be its own source program",
        )
    if program_path.resolve() == kernel_path.resolve():
        return refuse(
            "source-binding",
            "program_path is the kernel file itself; a package cannot be its own source program",
        )

    # A source-extraction binding must name the program in the contract too;
    # a byte-identical copy of the kernel would otherwise pass the digest test.
    pointer = manifest.get("contract")
    if not isinstance(pointer, dict):
        return refuse("source-binding", "contract pointer is required to carry kernel.source_revision")
    cpath = _package_rel(package, pointer.get("path"))
    if cpath is None or not cpath.is_file():
        return refuse("source-binding", "contract file is required to carry kernel.source_revision")
    try:
        cdoc = json.loads(cpath.read_text())
    except (OSError, ValueError):
        return refuse("source-binding", "contract is unreadable; cannot verify kernel.source_revision")
    if not isinstance(cdoc, dict):
        return refuse("source-binding", "contract is not an object")
    krec = cdoc.get("kernel")
    rev = krec.get("source_revision") if isinstance(krec, dict) else None
    if not isinstance(rev, str) or not rev:
        return refuse("source-binding", "contract kernel.source_revision is required for a source-extraction binding")
    if rev != actual_program:
        return refuse(
            "source-binding",
            f"contract kernel.source_revision {rev} does not equal program sha256 {actual_program}",
        )

    ranges = src.get("line_ranges")
    if not isinstance(ranges, list) or not ranges:
        return refuse("source-binding", "line_ranges must be a non-empty list")
    lines = program_bytes.splitlines(keepends=True)
    prev_b = 0
    clean = []
    for i, r in enumerate(ranges):
        if (
            not isinstance(r, list)
            or len(r) != 2
            or any(isinstance(x, bool) or not isinstance(x, int) for x in r)
        ):
            return refuse("source-binding", f"line_ranges[{i}] is not an integer pair")
        a, b = r
        if a < 1 or b < a or b > len(lines):
            return refuse(
                "source-binding",
                f"line_ranges[{i}] = [{a}, {b}] is outside 1..{len(lines)} or reversed",
            )
        if a <= prev_b:
            return refuse(
                "source-binding",
                f"line_ranges[{i}] = [{a}, {b}] overlaps or precedes the previous range (prev end {prev_b})",
            )
        prev_b = b
        clean.append([a, b])
    extracted = b"".join(line for a, b in clean for line in lines[a - 1 : b])
    if extracted != kernel_bytes:
        return refuse(
            "source-binding",
            f"extraction mismatch: {KERNEL_REL} is not the byte concatenation of {clean}",
        )

    proof_path = _package_rel(package, proof.get("path"))
    if proof_path is None:
        return refuse("binding-proof", f"proof.path must be package-relative and inside the package: {proof.get('path')!r}")
    if not proof_path.is_file():
        return refuse("binding-proof", f"proof file missing: {proof.get('path')!r}")
    if _sha256_file(proof_path) != proof.get("sha256"):
        return refuse("binding-proof", f"proof sha256 mismatch for {proof.get('path')!r}")
    evidence = manifest.get("evidence") or []
    if not any(
        isinstance(e, dict)
        and e.get("path") == proof.get("path")
        and e.get("sha256") == proof.get("sha256")
        for e in evidence
    ):
        return refuse("binding-proof", "proof file must also be listed in evidence with the same hash")
    module = proof.get("module")
    if not isinstance(module, str) or not module.startswith("WaveTheorem."):
        return refuse("binding-proof", f"proof.module must name a WaveTheorem module, got {module!r}")
    module_path = ROOT / (module.replace(".", "/") + ".lean")
    try:
        module_path.resolve().relative_to(ROOT.resolve())
    except (OSError, ValueError):
        return refuse("binding-proof", f"proof.module escapes the repository: {module!r}")
    if not module_path.is_file():
        return refuse("binding-proof", f"canonical module file missing: {module_path}")
    if _sha256_file(module_path) != _sha256_file(proof_path):
        return refuse(
            "binding-proof",
            f"proof {proof.get('path')!r} is not a byte copy of {module} ({module_path})",
        )

    proof_bytes = proof_path.read_bytes()
    for c in _claim_view(manifest):
        status = c.get("status")
        prop = c.get("property")
        if status not in BINDING_ASSERTING_STATUSES:
            continue
        claim_proof = c.get("proof")
        if claim_proof is not None:
            defect = _verifier_override_defect(prop, claim_proof)
            if defect:
                return refuse("source-binding", defect)
            continue
        if prop not in SOURCE_EXTRACTION_OBLIGATIONS:
            return refuse(
                "source-binding",
                f"obligation {prop!r} is claimed {status}; a source-extraction binding "
                f"can only support {sorted(SOURCE_EXTRACTION_OBLIGATIONS)}",
            )
        thm = c.get("theorem")
        if not isinstance(thm, str) or not thm:
            return refuse(
                "source-binding",
                f"claim {prop!r} is {status} but has no theorem name; a digest is not a proof",
            )
        short = thm.rsplit(".", 1)[-1]
        decl = re.compile(
            rb"(?:theorem|lemma|def|abbrev)\s+" + re.escape(short.encode()) + rb"(?![A-Za-z0-9_'])"
        )
        if not decl.search(proof_bytes):
            return refuse(
                "source-binding",
                f"theorem {thm!r} is not declared in the proof file {proof.get('path')!r}",
            )
        if thm != short and thm.encode() not in proof_bytes:
            return refuse(
                "source-binding",
                f"qualified theorem {thm!r} does not occur in the proof file {proof.get('path')!r}",
            )

    return {
        "outcome": "source-bound",
        "program_path": str(program_path),
        "program_sha256": actual_program,
        "line_ranges": clean,
        "slice_sha256": actual_slice,
        "proof": {
            "path": proof.get("path"),
            "sha256": proof.get("sha256"),
            "module": module,
        },
    }


def admit_package(
    package_dir: Path,
    strict: bool,
    venv_python: Path = LARK_VENV_PYTHON,
) -> tuple[dict, int]:
    """Run the admission sequence over a package. Never marks a claim proved.

    Returns (report, exit_code): 0 admitted (strict: zero findings),
    1 not admitted or strict findings, 2 package dir missing, 3 reader
    infrastructure unavailable.
    """
    package_dir = Path(package_dir)
    report: dict = {
        "kind": REPORT_KIND,
        "schema_version": 1,
        "package": str(package_dir),
        "strict": strict,
        "kernel_id": None,
        "admitted": False,
        "files": {},
        "manifest": {"parses": False, "schema_errors": [], "claims": [], "claim_statuses": {}},
        "contract": {"pointer": None, "sha256_matches": None},
        "classification": None,
        "binding": None,
        "reader": None,
        "evidence": {"checked": 0, "errors": []},
        "blocked": [],
        "findings": [],
        "next_step": None,
    }
    if not package_dir.is_dir():
        report["findings"].append(
            {"severity": "error", "stage": "package", "message": f"package directory missing: {package_dir}"}
        )
        report["next_step"] = "create the package from kernels/_template (docs/14 §1)"
        return report, EXIT_INPUT
    findings = report["findings"]

    # -- files present ------------------------------------------------------
    # All known package files are listed (ok/missing) as information; the
    # required set depends on strictness and on whether the manifest points
    # at a contract, so the missing-file findings come after the manifest
    # is parsed.
    for rel in KNOWN_FILES:
        report["files"][rel] = "ok" if (package_dir / rel).is_file() else "missing"

    # -- manifest: parses + schema ------------------------------------------
    manifest_path = package_dir / MANIFEST_REL
    manifest = None
    if report["files"].get(MANIFEST_REL) == "ok":
        try:
            manifest = json.loads(manifest_path.read_text())
            report["manifest"]["parses"] = True
        except (OSError, ValueError) as e:
            report["files"][MANIFEST_REL] = "unreadable"
            findings.append(
                {"severity": "error", "stage": "manifest", "message": f"manifest is not valid JSON: {e}"}
            )
    if manifest is not None:
        if isinstance(manifest, dict):
            report["kernel_id"] = manifest.get("kernel_id")
        try:
            errs = _validate_against_schema(manifest, "kernel-package.schema.json")
        except ImportError:
            errs = []
            findings.append(
                {
                    "severity": "error" if strict else "warning",
                    "stage": "manifest",
                    "message": (
                        "jsonschema not installed; manifest not schema-validated "
                        + ("(strict gate cannot pass unvalidated)" if strict else "")
                    ),
                }
            )
        except Exception as e:
            errs = [f"schema load failed: {e}"]
        report["manifest"]["schema_errors"] = errs
        if errs:
            findings.append(
                {
                    "severity": "error",
                    "stage": "manifest",
                    "message": f"manifest schema-invalid ({len(errs)} error(s)): " + "; ".join(errs[:5]),
                }
            )
        claims = _claim_view(manifest)
        report["manifest"]["claims"] = [
            {"property": c.get("property"), "scope": c.get("scope"), "status": c.get("status")}
            for c in claims
        ]
        statuses: dict[str, int] = {}
        for c in claims:
            s = c.get("status")
            statuses[s] = statuses.get(s, 0) + 1
        report["manifest"]["claim_statuses"] = statuses

    # -- stage 1: classify the kernel ---------------------------------------
    kernel_path = package_dir / KERNEL_REL
    if report["files"].get(KERNEL_REL) == "ok":
        report["classification"] = classify_path(kernel_path)
    else:
        report["classification"] = {
            "path": str(kernel_path),
            "detected": "missing",
            "why": "kernel file absent",
            "admissible": False,
            "reason": "no kernel file to classify",
            "next_step": "provide src/kernel.loom (Loom IR)",
        }
    cls = report["classification"]
    if not cls["admissible"]:
        msg = f"kernel is not admissible Loom IR (detected: {cls['detected']}); {cls.get('reason') or cls['why']}"
        if cls.get("next_step"):
            msg += f" — {cls['next_step']}"
        findings.append(
            {
                "severity": "error",
                "stage": "classify",
                "message": msg,
            }
        )

    # -- stage 3b: binding (source-extraction skips the Reader) --------------
    binding = None
    if manifest is not None and isinstance(manifest, dict):
        declared = manifest.get("binding")
        if cls["admissible"]:
            binding = _check_binding(package_dir, manifest, report, strict)
            report["binding"] = binding
        elif isinstance(declared, dict) and declared.get("kind") == "source-extraction":
            report["binding"] = {
                "outcome": "not-evaluated",
                "declared_kind": "source-extraction",
                "reason": "kernel not admissible Loom IR",
            }

    # -- stage 4: Reader ------------------------------------------------------
    task_path = package_dir / TASK_REL
    if binding is not None and binding.get("outcome") == "source-bound":
        report["reader"] = {
            "outcome": "source-bound",
            "program_sha256": binding["program_sha256"],
            "slice_sha256": binding["slice_sha256"],
            "line_ranges": binding["line_ranges"],
            "proof": binding["proof"],
            "task": "inert draft (source-extraction binding)",
        }
    elif binding is not None and binding.get("outcome") == "refused":
        report["reader"] = {"outcome": "skipped", "reason": "source-binding refused"}
    elif cls["admissible"] and report["files"].get(TASK_REL) == "ok":
        report["reader"] = run_reader(kernel_path, task_path, venv_python)
    else:
        why = (
            "kernel not admissible Loom IR"
            if not cls["admissible"]
            else "task.json missing or unreadable"
        )
        report["reader"] = {"outcome": "skipped", "reason": why}
    rd = report["reader"]
    if rd["outcome"] == "refused":
        findings.append(
            {
                "severity": "error",
                "stage": "reader",
                "message": f"Reader refused: {rd['code']}: {rd['detail']}",
            }
        )
    elif rd["outcome"] in ("unavailable", "error"):
        findings.append(
            {
                "severity": "error",
                "stage": "reader",
                "message": f"Reader {rd['outcome']}: {rd.get('reason') or rd.get('detail')}",
            }
        )

    # -- stages 2/3: contract + evidence (only meaningful with a manifest) ----
    if manifest is not None and isinstance(manifest, dict):
        _check_contract(package_dir, manifest, report, strict)
        _check_evidence(package_dir, manifest, report, strict)
        if strict:
            for field, what in (
                ("targets", "manifest targets is null"),
                ("provenance", "manifest provenance is null"),
            ):
                if manifest.get(field) is None:
                    findings.append(
                        {"severity": "error", "stage": "manifest", "message": f"strict: {what}; a batch package declares its targets and origin"}
                    )

    # -- missing required files (now that the contract pointer is known) ------
    required = set(CORE_FILES)
    if strict:
        required |= set(STRICT_EXTRA_FILES)
    elif report["contract"].get("pointer") is not None:
        required.add(CONTRACT_REL)
    for rel in sorted(required):
        if report["files"].get(rel) != "ok":
            findings.append(
                {"severity": "error", "stage": "files", "message": f"required file missing: {rel}"}
            )

    # -- stage 5: blocked claims ---------------------------------------------
    def block_reason(prop: str | None = None) -> str:
        if report["files"].get(MANIFEST_REL) != "ok":
            return "manifest: missing or unreadable"
        if report["manifest"]["schema_errors"]:
            return "manifest: schema-invalid"
        if not cls["admissible"]:
            return f"format:{cls['detected']} — {cls.get('reason') or cls['why']}"
        b = report.get("binding") or {}
        if b.get("outcome") == "refused":
            return f"source-binding:{b.get('code')} — {b.get('detail')}"
        if b.get("outcome") == "source-bound":
            if prop is not None and prop not in SOURCE_EXTRACTION_OBLIGATIONS:
                return (
                    "the source-extraction binding cannot support this obligation; "
                    "it needs a Reader/certificate (docs/14 §1b)"
                )
            return (
                "none: source-bound (digest-bound slice); the transcription is "
                "review-trusted and the Lean path (docs/11 §1) is separate"
            )
        if rd["outcome"] == "refused":
            return f"reader:{rd['code']} — {rd['detail']}"
        if rd["outcome"] in ("unavailable", "error"):
            return f"reader:{rd['outcome']} — {rd.get('reason') or rd.get('detail')}"
        return (
            "none: the kernel translates; the obligation awaits the Lean path "
            "(docs/11 §1). A claim moves only on evidence with a hash."
        )

    if manifest is not None and isinstance(manifest, dict):
        for c in _claim_view(manifest):
            if c.get("status") == "not_attempted":
                report["blocked"].append(
                    {
                        "claim": f"{c.get('property')} [{c.get('scope')}]",
                        "status": "not_attempted",
                        "blocked_by": block_reason(c.get("property")),
                    }
                )

    # -- verdict ---------------------------------------------------------------
    errors = [f for f in findings if f["severity"] == "error"]
    report["admitted"] = not errors
    if not report["admitted"]:
        report["next_step"] = errors[0]["message"]
    else:
        statuses = set(report["manifest"]["claim_statuses"])
        if statuses <= {"not_attempted"}:
            report["next_step"] = (
                "attempt the obligations via the Lean path (docs/11 §1); "
                "every claim status change needs new hash-bound evidence"
            )
        elif any(c.get("status") == "not_attempted" for c in _claim_view(manifest or {})):
            report["next_step"] = (
                "complete the not_attempted claims; every status change needs "
                "new hash-bound evidence (docs/14 §5)"
            )
        else:
            report["next_step"] = (
                "all claims are off not_attempted; keep the hash-bound evidence "
                "current (docs/14 §5)"
            )

    if rd["outcome"] in ("unavailable", "error"):
        return report, EXIT_INFRA
    if report["admitted"] and (not strict or not findings):
        return report, EXIT_OK
    return report, EXIT_CHECK


# ---------------------------------------------------------------------------
# ledger
# ---------------------------------------------------------------------------

def collect_reports(directory: Path) -> list[dict]:
    """All admission reports (by kind) in a directory, in filename order."""
    directory = Path(directory)
    reports = []
    for f in sorted(directory.glob("*.json")):
        try:
            doc = json.loads(f.read_text())
        except (OSError, ValueError):
            continue
        if isinstance(doc, dict) and doc.get("kind") == REPORT_KIND:
            reports.append(doc)
    return reports


def ledger_rows(reports: list[dict]) -> list[dict]:
    rows = []
    for r in reports:
        cls = r.get("classification") or {}
        rd = r.get("reader") or {}
        outcome = rd.get("outcome", "missing")
        if outcome == "refused":
            outcome = f"refused:{rd.get('code')}"
        elif outcome == "skipped":
            outcome = f"skipped ({rd.get('reason')})"
        elif outcome in ("unavailable", "error"):
            outcome = f"{outcome}: {rd.get('reason') or rd.get('detail')}"
        blocked = []
        for b in r.get("blocked", []):
            prop = str(b.get("claim", "")).split(" [")[0]
            if prop and prop not in blocked:
                blocked.append(prop)
        b = r.get("binding") or {}
        binding = b.get("outcome") or "reader"
        rows.append(
            {
                "kernel": r.get("kernel_id") or Path(r.get("package", "?")).name,
                "admitted": bool(r.get("admitted")),
                "format": cls.get("detected", "?"),
                "binding": binding,
                "reader": outcome,
                "blocked_obligations": "; ".join(blocked) if blocked else "—",
                "next_step": r.get("next_step") or "—",
            }
        )
    return rows


def render_table(rows: list[dict]) -> str:
    cols = ("kernel", "admitted", "format", "binding", "reader", "blocked_obligations", "next_step")
    widths = {c: len(c) for c in cols}
    for row in rows:
        for c in cols:
            v = "yes" if c == "admitted" and row[c] else ("no" if c == "admitted" else str(row[c]))
            widths[c] = max(widths[c], len(v))
    # wrap long cells at ~60 cols by ellipsising: the full text is in the JSON
    def cell(c, v):
        v = str(v)
        return v if len(v) <= widths[c] else v[: widths[c] - 1] + "…"

    lines = [
        "  ".join(cell(c, c).ljust(widths[c]) for c in cols),
        "  ".join("-" * widths[c] for c in cols),
    ]
    for row in rows:
        vals = []
        for c in cols:
            v = "yes" if c == "admitted" and row[c] else ("no" if c == "admitted" else str(row[c]))
            vals.append(cell(c, v).ljust(widths[c]))
        lines.append("  ".join(vals).rstrip())
    return "\n".join(lines)
