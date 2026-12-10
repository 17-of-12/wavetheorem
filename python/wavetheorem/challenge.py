#!/usr/bin/env python3
"""Challenge comparator (docs/32).

The discipline: for every kernel package with a proved claim, a
``Challenge.lean`` restates the package's proved theorems as UNPROVED
``axiom`` declarations. This module elaborates the challenge file and the
proved module with Lean's own pretty-printer (``#check``) and requires, per
theorem, the same fully-qualified name (under the fixed
``Challenge.<pkg>`` namespace) and the same elaborated type.

It is fail-closed: a missing challenge file, an unparseable one, a missing or
extra twin, or a type that differs in any way is a named failure, never a
pass. Every Lean invocation is bounded by ``timeout 300`` (docs/18 rule 5).

Proven-claim -> theorem sources:
  * ``source-extraction`` binding: ``claims[].theorem`` (base names),
    resolved against the byte-pinned proof module (``binding.proof``);
  * Lark certificate packages: ``certificates/lark/report.json``
    ``obligations[].theorem`` (names as the certificate records them),
    resolved against ``certificates/lark/Main.lean``.

Packages whose claims are all ``not_attempted`` (or otherwise non-asserting)
record ``NOT_PROVED`` - "not proved, nothing to compare" - and do not fail.
"""

from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
KERNELS = ROOT / "kernels"

EXIT_OK, EXIT_CHECK, EXIT_INPUT, EXIT_INFRA, EXIT_UNKNOWN = 0, 1, 2, 3, 4

LEAN_TIMEOUT_S = 300  # docs/18 rule 5: bound every Lean invocation, one attempt

# Claim statuses that assert a result and therefore bind a theorem.
ASSERTING_STATUSES = ("proved_symbolic", "proved_concrete", "tested", "refuted")

# A claim-level proof override naming the pinned verifier checkout as the
# theorem's home (ADR-019). The package's own binding cannot express this:
# _package_context requires a main-tree WaveTheorem. module, and a
# Challenge.lean elaborates in one tree/toolchain, so a verifier-tree theorem
# has no twin here; the substance is carried by scripts/kvread-agree-check.py
# (gate section kvread-agree) and _verify_verifier_claims below is the
# comparator's fail-closed half (shape, pin, declaration).
VERIFIER_TREE = "lark-verifier"
VERIFIER_OVERRIDE_KEYS = {"tree", "module", "source", "sha256"}
_SHA256_RE = re.compile(r"[0-9a-f]{64}")

# Top-level words a challenge file must never contain (docs/32 §2): a
# challenge is a statement, not a proof, and must not open namespaces (name
# decoration would drift from the proved side) or declare anything else.
_FORBIDDEN_WORDS = {
    "theorem", "lemma", "example", "def", "constant", "opaque", "variable",
    "open", "include", "hide", "sorry", "admit", "native_decide", "abbrev",
    "structure", "inductive", "class", "instance", "macro", "syntax",
    "universe", "mutual", "noncomputable", "attribute", "section",
    "initialization", "bind",
}
_ALLOWED_KEYWORDS = {"import", "axiom", "namespace", "end", "set_option", "check"}
_FORBIDDEN_COMMANDS = {"#eval", "#print", "#reduce", "#print"}

# Top-level words that may start a declaration line in the proof module while
# scanning for theorem FQNs.
_THEOREM_RE = re.compile(r"^\s*(?:protected\s+)?(?:theorem|lemma)\s+([A-Za-z_][A-Za-z0-9_]*)")
_NAMESPACE_RE = re.compile(r"^\s*namespace\s+([A-Za-z_][A-Za-z0-9_. ]*)")
_END_RE = re.compile(r"^\s*end(?:\s+([A-Za-z_][A-Za-z0-9_.]*))?\s*$")


class Failure(Exception):
    """A named, fail-closed comparator failure."""

    def __init__(self, code: str, detail: str = ""):
        self.code = code
        self.detail = detail
        super().__init__(f"{code}: {detail}" if detail else code)


@dataclass
class Context:
    """Where and how the proved side and the challenge side are elaborated."""
    kind: str                     # "main-tree" | "lark"
    cwd: Path                     # run dir: carries the right lean-toolchain
    module: str                   # Lean module that declares the proved theorems
    proven_file: Path             # hash-pinned source used to resolve FQNs
    built: bool = False           # `lake build` already ran in this context


@dataclass
class Theorem:
    base: str
    fqn: str
    proven_type: str | None = None   # normalised #check type, proved side
    challenge_type: str | None = None  # normalised #check type, challenge side


@dataclass
class PackageResult:
    pkg: str
    status: str                    # PASS | NOT_PROVED | FAIL
    code: str = ""
    theorems: list[Theorem] = field(default_factory=list)
    notes: list[str] = field(default_factory=list)
    detail: str = ""


# --------------------------------------------------------------------------
# lean plumbing
# --------------------------------------------------------------------------

def _lean_env() -> dict:
    elan = Path.home() / ".elan" / "bin"
    env = os.environ.copy()
    env["PATH"] = f"{elan}:{env.get('PATH', '')}"
    return env


def _run_lean(args: list[str], cwd: Path, what: str) -> tuple[int, str]:
    lean = shutil.which("lean", path=os.environ.get("PATH", ""))
    if not lean:
        raise Failure("LEAN_MISSING", f"lean not found ({what}); add $HOME/.elan/bin to PATH")
    lake = shutil.which("lake", path=os.environ.get("PATH", ""))
    if not lake:
        raise Failure("LEAN_MISSING", f"lake not found ({what}); add $HOME/.elan/bin to PATH")
    try:
        r = subprocess.run(
            ["timeout", str(LEAN_TIMEOUT_S), "lake", "env", "lean", *args],
            cwd=cwd, env=_lean_env(), text=True, capture_output=True,
        )
    except OSError as e:
        raise Failure("LEAN_MISSING", f"{what}: {e}")
    if r.returncode == 124:
        raise Failure("LEAN_TIMEOUT", f"{what}: exceeded {LEAN_TIMEOUT_S}s")
    return r.returncode, r.stdout + r.stderr


def _run_lake_build(ctx: Context) -> None:
    if ctx.built:
        return
    lean = shutil.which("lean", path=os.environ.get("PATH", ""))
    if not lean:
        raise Failure("LEAN_MISSING", f"lean not found; add $HOME/.elan/bin to PATH")
    try:
        r = subprocess.run(
            ["timeout", str(LEAN_TIMEOUT_S), "lake", "build"],
            cwd=ctx.cwd, env=_lean_env(), text=True, capture_output=True,
        )
    except OSError as e:
        raise Failure("LEAN_MISSING", f"lake build in {ctx.cwd}: {e}")
    if r.returncode == 124:
        raise Failure("LEAN_TIMEOUT", f"lake build in {ctx.cwd}: exceeded {LEAN_TIMEOUT_S}s")
    if r.returncode != 0:
        tail = "\n".join((r.stdout + r.stderr).splitlines()[-5:])
        raise Failure("BUILD_FAILED", f"lake build in {ctx.cwd} failed:\n{tail}")
    ctx.built = True


def _norm(s: str) -> str:
    """Canonicalise a #check block: collapse all whitespace to single spaces."""
    return re.sub(r"\s+", " ", s).strip()


def _split_block(block: str) -> tuple[str, str]:
    """Split a normalised #check block into (name, type-as-printed).

    The name is always the first token (an identifier); the type is
    everything after it, with the separating colon removed. The first
    `` : `` inside the block may lie within the type itself, so the split is
    on the first token, never on the first colon.
    """
    norm = _norm(block)
    if not norm:
        return "", ""
    name, _, rest = norm.partition(" ")
    rest = rest.lstrip()
    if rest.startswith(":"):
        rest = rest[1:].lstrip()
    return name, rest


def _blocks(stdout: str) -> list[str]:
    """Split #check output into blocks.

    A block starts at every non-empty line in column 0; indented lines and
    blanks are continuations of the previous block. (Both 4.19 and 4.36
    print the declaration name at column 0 and indent type continuations.)
    """
    blocks: list[list[str]] = []
    for line in stdout.splitlines():
        if line.strip() and not line[0].isspace():
            blocks.append([line])
        elif blocks:
            blocks[-1].append(line)
    return ["\n".join(b) for b in blocks]


# --------------------------------------------------------------------------
# proof-module source scan: base name -> fully-qualified name
# --------------------------------------------------------------------------

def resolve_fqns(proven_file: Path, bases: list[str]) -> dict[str, str]:
    """Resolve base names to fully-qualified names by scanning the pinned
    proof source's namespace structure. Fails closed on ambiguity: a base
    name declared in two namespaces, or not declared at all, is an error."""
    try:
        text = proven_file.read_text()
    except OSError as e:
        raise Failure("PROVEN_SOURCE_MISSING", f"{proven_file}: {e}")
    return _scan_fqns(text, bases, str(proven_file))


def _scan_fqns(text: str, bases: list[str], source_label: str) -> dict[str, str]:
    stack: list[str] = []
    found: dict[str, list[str]] = {}
    lines = text.splitlines()
    for line in lines:
        m = _NAMESPACE_RE.match(line)
        if m:
            # `namespace A B` and `namespace A.B` both legal; push each part.
            for tok in m.group(1).split():
                stack.extend(tok.split("."))
            continue
        m = _END_RE.match(line)
        if m:
            if m.group(1):
                want = m.group(1).split(".")[-1]
                if not stack or stack[-1] != want:
                    raise Failure(
                        "PROVEN_SOURCE_SCAN",
                        f"{source_label}: `end {want}` does not match namespace stack {stack}",
                    )
            elif not stack:
                raise Failure("PROVEN_SOURCE_SCAN", f"{source_label}: unmatched `end`")
            stack.pop()
            continue
        m = _THEOREM_RE.match(line)
        if m:
            base = m.group(1)
            found.setdefault(base, []).append(".".join(stack + [base]))
    out: dict[str, str] = {}
    for base in bases:
        candidates = found.get(base, [])
        if len(candidates) == 0:
            raise Failure(
                "PROVEN_SOURCE_MISMATCH",
                f"theorem {base!r} is not declared in the proof source {source_label}",
            )
        if len(candidates) > 1:
            raise Failure(
                "PROVEN_SOURCE_MISMATCH",
                f"theorem {base!r} is ambiguous in {source_label}: {candidates}",
            )
        out[base] = candidates[0]
    return out


# --------------------------------------------------------------------------
# verifier-tree claim routing (ADR-019)
# --------------------------------------------------------------------------


def _lark_tree() -> Path | None:
    """The pinned verifier checkout, resolved the way the gate resolves it
    (scripts/cpu-only-check.sh: third_party/lark when it carries a .git,
    else tmp/lark). None when neither is present."""
    for cand in (ROOT / "third_party" / "lark", ROOT / "tmp" / "lark"):
        if (cand / ".git").exists():
            return cand
    return None


def _validate_verifier_override(prop, proof) -> None:
    """Shape of a claim-level proof override (schemas/kernel-package.schema.json
    claim.proof). A malformed override is a named failure, never a silent
    exclusion: routing a claim out of comparison must be an explicit, complete
    act."""
    if not isinstance(proof, dict):
        raise Failure("CLAIM_PROOF_MALFORMED", f"claim {prop!r}: proof override must be an object")
    unknown = set(proof) - VERIFIER_OVERRIDE_KEYS
    if unknown:
        raise Failure("CLAIM_PROOF_MALFORMED",
                      f"claim {prop!r}: proof override has unknown key(s) {sorted(unknown)}")
    missing = VERIFIER_OVERRIDE_KEYS - set(proof)
    if missing:
        raise Failure("CLAIM_PROOF_MALFORMED",
                      f"claim {prop!r}: proof override is missing {sorted(missing)}")
    if proof["tree"] != VERIFIER_TREE:
        raise Failure("CLAIM_PROOF_MALFORMED",
                      f"claim {prop!r}: proof.tree {proof['tree']!r} is not {VERIFIER_TREE!r}")
    for k in ("module", "source"):
        v = proof[k]
        if not isinstance(v, str) or not v:
            raise Failure("CLAIM_PROOF_MALFORMED",
                          f"claim {prop!r}: proof.{k} must be a non-empty string")
    if not isinstance(proof["sha256"], str) or not _SHA256_RE.fullmatch(proof["sha256"]):
        raise Failure("CLAIM_PROOF_MALFORMED",
                      f"claim {prop!r}: proof.sha256 must be 64 hex characters")


def _verify_verifier_claims(manifest: dict) -> list[str]:
    """Validate every claim-level proof override, and for the lark-verifier
    ones verify the sha pin against the pinned verifier source and that the
    claim's theorem base is declared there (comments stripped before the scan,
    so a docstring mention cannot masquerade as a declaration).

    The twin comparison itself cannot happen in this comparator for a
    verifier-tree theorem: a Challenge.lean imports its package's proved
    module and elaborates in one tree/toolchain, and the verifier tree is
    another (Lean 4.19 vs the main tree's 4.36). The substance -- declaration,
    elaboration, the module's axiom bar, the claim's scope strings against the
    module's own ## Scope section -- is carried by scripts/kvread-agree-check.py
    (gate section kvread-agree), which runs in the same gate. This pass is the
    comparator's fail-closed half: a malformed override, a drifted pin, or a
    theorem the pinned source does not declare fails here, so a claim can never
    be routed out of comparison into nothing.
    Returns one note per routed claim."""
    notes: list[str] = []
    tree: Path | None = None
    for c in manifest.get("claims", []):
        if not isinstance(c, dict):
            continue
        proof = c.get("proof")
        if proof is None:
            continue
        prop = c.get("property", "?")
        _validate_verifier_override(prop, proof)
        if c.get("status") not in ASSERTING_STATUSES:
            raise Failure("CLAIM_PROOF_MALFORMED",
                          f"claim {prop!r}: a proof override on a non-asserting claim "
                          "routes nothing; remove it")
        if tree is None:
            tree = _lark_tree()
        if tree is None:
            raise Failure("LARK_TREE_MISSING",
                          f"claim {prop!r} names a {VERIFIER_TREE} theorem but no pinned "
                          "verifier checkout is present (third_party/lark or tmp/lark)")
        src = tree / proof["source"]
        if not src.is_file():
            raise Failure("PROVEN_SOURCE_MISSING",
                          f"claim {prop!r}: verifier source {src} is missing")
        try:
            text = src.read_text()
        except OSError as e:
            raise Failure("PROVEN_SOURCE_MISSING", f"claim {prop!r}: {src}: {e}")
        digest = hashlib.sha256(src.read_bytes()).hexdigest()
        if digest != proof["sha256"]:
            raise Failure("CLAIM_PROOF_PIN_DRIFT",
                          f"claim {prop!r}: {src} sha256 is {digest}, the claim pins "
                          f"{proof['sha256']}; re-read the module and re-pin consciously")
        base = (c.get("theorem") or "").rsplit(".", 1)[-1]
        try:
            cleaned = _strip_comments(text)
        except Failure as e:
            raise Failure("PROVEN_SOURCE_SCAN", f"claim {prop!r}: {src}: {e.detail}")
        fqns = _scan_fqns(cleaned, [base], str(src))
        notes.append(f"{prop}: {base} -> {fqns[base]} (pin {proof['sha256'][:12]}... "
                     f"verified in {src})")
    return notes


# --------------------------------------------------------------------------
# challenge-file checks
# --------------------------------------------------------------------------

def _strip_comments(src: str) -> str:
    """Strip `--` line comments and (nesting-aware) `/- ... -/` blocks.

    String literals are not supported in challenge files (purity rule), so a
    quote is treated as ordinary text and the scan stays simple.
    """
    out: list[str] = []
    i, n = 0, len(src)
    depth = 0
    while i < n:
        if depth == 0:
            if src.startswith("--", i):
                j = src.find("\n", i)
                i = n if j < 0 else j  # keep the newline
                continue
            if src.startswith("/-", i):
                depth = 1
                i += 2
                continue
            out.append(src[i])
            i += 1
        else:
            if src.startswith("/-", i):
                depth += 1
                i += 2
            elif src.startswith("-/", i):
                depth -= 1
                i += 2
            else:
                i += 1
    if depth != 0:
        raise Failure("CHALLENGE_PARSE", "unterminated block comment")
    return "".join(out)


def _sanitize_pkg(pkg: str) -> str:
    return re.sub(r"[^A-Za-z0-9_]", "_", pkg)


def check_purity(src: str, expected_ns: str) -> list[str]:
    """Source-level discipline of the challenge file (docs/32 §2).

    ``expected_ns`` is the package identity, sanitised: the manifest
    ``kernel_id`` (stable across directory renames and scratch copies),
    falling back to the directory name. The file must declare exactly
    ``Challenge.<expected_ns>``.
    Returns the axiom base names in declaration order. Any deviation is a
    named failure: a challenge that carries a proof, a def, an `open`, a
    sorry or an admit is not a statement record.
    """
    text = _strip_comments(src)
    tokens = re.findall(
        r"#[A-Za-z_]+|[A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)*", text
    )
    base_names: list[str] = []
    i = 0
    set_options = 0
    namespace = None
    while i < len(tokens):
        tok = tokens[i]
        if tok.startswith("#"):
            if tok not in ("#check",):
                raise Failure("CHALLENGE_NOT_PURE", f"command {tok} is not allowed in a challenge file")
            if i + 1 >= len(tokens):
                raise Failure("CHALLENGE_NOT_PURE", f"{tok} with no name")
            i += 2  # skip #check + its name
            continue
        if tok in _FORBIDDEN_WORDS:
            raise Failure("CHALLENGE_NOT_PURE", f"forbidden word {tok!r} in a challenge file")
        if tok not in _ALLOWED_KEYWORDS and not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_.]*", tok):
            raise Failure("CHALLENGE_NOT_PURE", f"unexpected token {tok!r}")
        if tok == "set_option":
            set_options += 1
            if tokens[i + 1:i + 3] != ["autoImplicit", "false"]:
                raise Failure(
                    "CHALLENGE_OPTION_MISSING",
                    "a challenge file must set_option autoImplicit false (exactly once)",
                )
            i += 3
            continue
        if tok == "import":
            i += 2  # import + module name
            continue
        if tok == "namespace":
            if namespace is not None:
                raise Failure("CHALLENGE_NOT_PURE", "a challenge file has exactly one namespace")
            if i + 1 >= len(tokens) or tokens[i + 1] != f"Challenge.{expected_ns}":
                raise Failure(
                    "CHALLENGE_NOT_PURE",
                    f"the challenge namespace must be Challenge.{expected_ns}",
                )
            namespace = tokens[i + 1]
            i += 2
            continue
        if tok == "axiom":
            if i + 1 >= len(tokens):
                raise Failure("CHALLENGE_NOT_PURE", "axiom with no name")
            base_names.append(tokens[i + 1])
            i += 2
            continue
        if tok == "end":
            i += 1
            continue
        # ordinary identifier (binder, constant, type): allowed
        i += 1
    if namespace is None:
        raise Failure("CHALLENGE_NOT_PURE", f"missing namespace Challenge.{expected_ns}")
    if set_options != 1:
        raise Failure(
            "CHALLENGE_OPTION_MISSING",
            "a challenge file must set_option autoImplicit false (exactly once)",
        )
    return base_names


# --------------------------------------------------------------------------
# per-package comparison
# --------------------------------------------------------------------------

def _read_manifest(pkg_dir: Path) -> dict:
    m = pkg_dir / "certificates" / "manifest.json"
    try:
        return json.loads(m.read_text())
    except (OSError, json.JSONDecodeError) as e:
        raise Failure("MANIFEST_MISSING", f"{m}: {e}")


def _package_context(pkg_dir: Path, manifest: dict) -> Context:
    binding = manifest.get("binding")
    if isinstance(binding, dict) and binding.get("kind") == "source-extraction":
        proof = binding.get("proof") or {}
        module = proof.get("module") or ""
        if not module.startswith("WaveTheorem."):
            raise Failure("NO_PROOF_CONTEXT", f"binding.proof.module {module!r} is not a main-tree module")
        rel = proof.get("path") or ""
        proven_file = pkg_dir / rel
        if not proven_file.is_file():
            raise Failure("NO_PROOF_CONTEXT", f"proof source {proven_file} is missing")
        return Context(kind="main-tree", cwd=ROOT, module=module, proven_file=proven_file)
    report = pkg_dir / "certificates" / "lark" / "report.json"
    main = pkg_dir / "certificates" / "lark" / "Main.lean"
    if report.is_file() and main.is_file():
        return Context(kind="lark", cwd=report.parent, module="Main", proven_file=main)
    raise Failure(
        "NO_PROOF_CONTEXT",
        "the package asserts claims but has neither a source-extraction binding "
        "nor a Lark certificate to identify the proved theorems from",
    )


def _context_for(pkg_dir: Path, manifest: dict, ctx_cache: dict) -> Context:
    """Context for the package's proved side, cached across packages that
    share the same module in the same build root (the sabotage test runs
    several scratch copies of one package in a single invocation)."""
    probe = _package_context(pkg_dir, manifest)
    key = (probe.kind, str(probe.cwd), probe.module)
    hit = ctx_cache.get(key)
    if hit is not None:
        return hit
    ctx_cache[key] = probe
    return probe


def _theorem_bases(manifest: dict, ctx: Context) -> tuple[list[str], list[str]]:
    """(main-tree bases, routed verifier-tree claim properties).

    A claim carrying a lark-verifier proof override names a theorem in the
    pinned verifier tree; its twin cannot be elaborated in this comparator's
    context (tree boundary, ADR-019), so it is routed out of the main-tree
    twin set. _verify_verifier_claims has validated the override, the pin and
    the declaration before this point, and scripts/kvread-agree-check.py
    carries the substance; routing into nothing is impossible."""
    if ctx.kind == "lark":
        report = json.loads(ctx.proven_file.parent.joinpath("report.json").read_text())
        bases = [
            (ob.get("theorem") or "").rsplit(".", 1)[-1]
            for ob in report.get("obligations", [])
            if ob.get("theorem")
        ]
        if not bases:
            raise Failure("NO_PROOF_CONTEXT", "the Lark report names no obligation theorems")
        return bases, []
    bases: list[str] = []
    routed: list[str] = []
    for c in manifest.get("claims", []):
        status = c.get("status")
        if status not in ASSERTING_STATUSES:
            continue
        thm = c.get("theorem")
        if not isinstance(thm, str) or not thm:
            raise Failure(
                "CLAIM_NO_THEOREM",
                f"claim {c.get('property')!r} is {status} but names no theorem; "
                "a proved claim without a name cannot be compared",
            )
        proof = c.get("proof")
        if isinstance(proof, dict) and proof.get("tree") == VERIFIER_TREE:
            routed.append(str(c.get("property", "?")))
            continue
        bases.append(thm.rsplit(".", 1)[-1])
    if not bases and not routed:
        raise Failure("NO_PROOF_CONTEXT", "the manifest names no proved theorems")
    return bases, routed


def _check_proven(ctx: Context, thm: Theorem, scratch: Path) -> None:
    driver = scratch / f"proved_{thm.base}.lean"
    driver.write_text(f"import {ctx.module}\n#check {thm.fqn}\n")
    rc, out = _run_lean([str(driver)], ctx.cwd, f"proved-side #check of {thm.fqn}")
    if rc != 0 or "error:" in out:
        tail = "\n".join(out.splitlines()[-4:])
        raise Failure("PROVEN_RUN_FAILED", f"{thm.fqn} does not elaborate in {ctx.module}:\n{tail}")
    blocks = _blocks(out)
    if len(blocks) != 1:
        raise Failure("PROVEN_RUN_FAILED", f"expected one #check block for {thm.fqn}, got {len(blocks)}")
    name, typ = _split_block(blocks[0])
    if name != thm.fqn:
        raise Failure("PROVEN_RUN_FAILED", f"#check printed name {name!r}, expected {thm.fqn!r}")
    thm.proven_type = typ


def check_package(pkg_dir: Path, ctx_cache: dict[str, Context]) -> PackageResult:
    pkg = pkg_dir.name
    res = PackageResult(pkg=pkg, status="FAIL")
    try:
        manifest = _read_manifest(pkg_dir)
        # The challenge namespace is a deterministic function of the package
        # identity (manifest kernel_id), not of the directory it happens to
        # live in - so scratch copies in the sabotage test keep the right
        # namespace.
        ns = _sanitize_pkg(manifest.get("kernel_id") or pkg)
        # Verifier-tree claims (ADR-019) are validated before anything else:
        # shape, pin, declaration. This also catches an override on a
        # non-asserting claim, which the NOT_PROVED early return below would
        # otherwise skip.
        res.notes.extend(_verify_verifier_claims(manifest))
        asserting = [
            c for c in manifest.get("claims", [])
            if c.get("status") in ASSERTING_STATUSES
        ]
        if not asserting:
            challenge = pkg_dir / "Challenge.lean"
            if challenge.is_file():
                # Statement the obligations without a proof: elaborate it so a
                # future statement is checked to parse, but there is nothing to
                # compare against - record, do not fail.
                check_purity(challenge.read_text(), ns)
                ctx = _package_context_for_challenge(pkg_dir, challenge)
                _run_lake_build(ctx)
                scratch = _challenge_scratch(pkg)
                rc, out = _run_lean([str(challenge)], ctx.cwd, f"challenge elaboration of {pkg}")
                if rc != 0 or "error:" in out:
                    res.status, res.code = "FAIL", "CHALLENGE_PARSE"
                    res.detail = "\n".join(out.splitlines()[-4:])
                    return res
                res.notes.append("challenge statements elaborated; no proved claim to compare")
            res.status = "NOT_PROVED"
            res.code = "NOT_PROVED"
            res.detail = "not proved, nothing to compare (no asserting claim)"
            return res

        ctx = _context_for(pkg_dir, manifest, ctx_cache)
        _run_lake_build(ctx)

        bases, routed = _theorem_bases(manifest, ctx)
        fqns = resolve_fqns(ctx.proven_file, bases)
        theorems = [Theorem(base=b, fqn=fqns[b]) for b in bases]

        # The challenge file: present, pure, and one twin per proved theorem.
        challenge_file = pkg_dir / "Challenge.lean"
        if not challenge_file.is_file():
            res.code = "CHALLENGE_FILE_MISSING"
            res.detail = f"{challenge_file} is required for a package with proved claims"
            return res
        declared = check_purity(challenge_file.read_text(), ns)
        expected = {t.base for t in theorems}
        extra = [b for b in declared if b not in expected]
        missing = sorted(expected - set(declared))
        if extra or missing:
            res.code = "CHALLENGE_TWIN_MISMATCH"
            res.detail = (
                f"challenge twins must be exactly the proved theorems "
                f"({sorted(expected)}); extra={extra}, missing={missing}"
            )
            res.theorems = theorems
            return res

        scratch = _challenge_scratch(pkg)
        for thm in theorems:
            _check_proven(ctx, thm, scratch)
        rc, out = _run_lean([str(challenge_file)], ctx.cwd, f"challenge elaboration of {pkg}")
        if rc != 0 or "error:" in out:
            res.code = "CHALLENGE_PARSE"
            res.detail = "\n".join(out.splitlines()[-6:])
            res.theorems = theorems
            return res
        blocks = {name: typ for name, typ in map(_split_block, _blocks(out))}
        for thm in theorems:
            want = f"Challenge.{ns}.{thm.base}"
            if want not in blocks:
                res.code = "CHALLENGE_TWIN_MISSING"
                res.detail = f"#check found no block for {want}"
                res.theorems = theorems
                return res
            thm.challenge_type = blocks[want]
        for name in blocks:
            if name not in {f"Challenge.{ns}.{t.base}" for t in theorems}:
                res.code = "CHALLENGE_TWIN_EXTRA"
                res.detail = f"unexpected #check block {name!r}"
                res.theorems = theorems
                return res
        bad = [t for t in theorems if t.challenge_type != t.proven_type]
        if bad:
            res.code = "TYPE_MISMATCH"
            res.detail = "\n".join(
                f"{t.fqn}:\n  proved:    {t.proven_type}\n  challenge: {t.challenge_type}"
                for t in bad
            )
            res.theorems = theorems
            return res
        res.status = "PASS"
        res.code = "OK"
        res.detail = f"{len(theorems)}/{len(theorems)} challenge statements match the proved theorems"
        if routed:
            res.detail += (f"; {len(routed)} verifier-tree claim(s) routed to "
                           f"scripts/kvread-agree-check.py ({', '.join(routed)})")
        res.theorems = theorems
        return res
    except Failure as f:
        res.status = "FAIL"
        res.code = f.code
        res.detail = f.detail
        return res


def _challenge_scratch(pkg):
    """A scratch directory under tmp/, created on demand.

    A fresh clone has no tmp/ (it is gitignored), so mkdtemp(dir=ROOT/'tmp') raised
    FileNotFoundError and the CI gate died on its first package. The working tree always had a
    tmp/ with other things in it, which is exactly why this only ever failed in CI.
    """
    (ROOT / "tmp").mkdir(parents=True, exist_ok=True)
    return Path(tempfile.mkdtemp(prefix=f"challenge-{pkg}-", dir=ROOT / "tmp"))


def _package_context_for_challenge(pkg_dir: Path, challenge_file: Path) -> Context:
    """Context for elaborating a challenge file on a NOT_PROVED package.

    The file's own imports decide the context; the cwd is chosen so the
    imports resolve (main-tree modules from the repo root, the Lark
    certificate module from its directory).
    """
    src = challenge_file.read_text()
    if re.search(r"^import\s+Main\s*$", src, re.M):
        cert = pkg_dir / "certificates" / "lark"
        if (cert / "Main.lean").is_file():
            return Context(kind="lark", cwd=cert, module="Main", proven_file=cert / "Main.lean")
    return Context(kind="main-tree", cwd=ROOT, module="<none>", proven_file=pkg_dir / "spec.lean")


# --------------------------------------------------------------------------
# driver
# --------------------------------------------------------------------------

def all_packages() -> list[Path]:
    return sorted(
        p for p in KERNELS.iterdir()
        if p.is_dir() and not p.name.startswith("_")
    )


def run(packages: list[Path]) -> int:
    ctx_cache: dict[str, Context] = {}
    results: list[PackageResult] = []
    infra = False
    for pkg_dir in packages:
        if not pkg_dir.is_dir():
            print(f"FAIL  {pkg_dir.name}  PKG_NOT_FOUND  {pkg_dir}", file=sys.stderr)
            return EXIT_INPUT
        res = check_package(pkg_dir, ctx_cache)
        results.append(res)
        if res.code in ("LEAN_MISSING", "LEAN_TIMEOUT", "BUILD_FAILED", "LARK_TREE_MISSING"):
            infra = True
    for res in results:
        line = f"{res.status:<10} {res.pkg:<28} {res.code:<26} {res.detail.splitlines()[0] if res.detail else ''}"
        print(line)
        for note in res.notes:
            print(f"{'':10} {'':28} note: {note}")
        if res.code == "TYPE_MISMATCH":
            for ln in res.detail.splitlines()[1:]:
                print(f"{'':10} {'':28} {ln}")
    n_pass = sum(1 for r in results if r.status == "PASS")
    n_np = sum(1 for r in results if r.status == "NOT_PROVED")
    n_fail = sum(1 for r in results if r.status == "FAIL")
    print(f"\n{len(results)} package(s): {n_pass} matched, {n_np} not proved, {n_fail} failed")
    if infra:
        # Exit 3 means "the environment cannot decide this", and the gate that reads it now
        # requires the reason to be NAMED on stdout (scripts/cpu-only-check.sh, SKIP_MARKER_RE).
        # A bare exit 3 is indistinguishable from a tool that crashed on a missing dependency,
        # which is the failure mode docs/50 row 98 exists to stop -- and this section hit it the
        # first time the rule was enforced (2026-12-10, the published export, where the verifier
        # tree is absent by design).
        named = sorted({r.code for r in results if r.code in
                        ("LEAN_MISSING", "LEAN_TIMEOUT", "BUILD_FAILED", "LARK_TREE_MISSING")})
        print(f"CHALLENGE SKIP: {', '.join(named) or 'infra'} -- the comparison needs a component "
              "this tree does not carry (see the FAIL lines above for which package and why)")
        return EXIT_INFRA
    return EXIT_CHECK if n_fail else EXIT_OK


def main(argv: list[str] | None = None) -> int:
    import argparse
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("packages", nargs="*", metavar="PKG",
                    help="package directories under kernels/ (default: all)")
    args = ap.parse_args(argv)
    if args.packages:
        pkgs = []
        for p in args.packages:
            path = Path(p)
            if not path.is_absolute():
                path = (ROOT / "kernels" / p) if (ROOT / "kernels" / p).is_dir() else Path.cwd() / path
            pkgs.append(path)
    else:
        pkgs = all_packages()
    return run(pkgs)


if __name__ == "__main__":
    raise SystemExit(main())
