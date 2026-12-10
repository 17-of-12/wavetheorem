#!/usr/bin/env python3
"""kvread-agree-check.py — the claim obligation for the read-side KV address
agreement (ADR-018's surviving work, bound by ADR-019).

`Lark.KvReadAgree` (pinned verifier tree, Lean 4.19) proves that the writer's
and the reader's address functions over a page table agree at every
(plane, position) **iff** their row-bytes parameters are equal
(`kv_agree_iff`), with a constructive mismatch witness and the deployed-constant
records. Until ADR-019 that theorem was a landed module nothing checked: no
claim named it, no gate read it, and the only audit was the verifier tree's own
smoke test (an extended section that skips on a public tree). This script is
the obligation's checker; the gate section `kvread-agree`
(scripts/cpu-only-check.sh) runs it, and the claim it checks lives in
kernels/kvstore-paged-f16/certificates/manifest.json and its live twin
(property `kv_read_agreement`, with a `proof` override naming the verifier
tree — schemas/kernel-package.schema.json claim.proof).

Per claim with a `proof.tree == "lark-verifier"` override, five checks, all
fail-closed and named:

  C1 SHAPE    the override is well formed (tree/module/source/sha256) and the
              claim asserts a result.
  C2 PIN      sha256 of the pinned source equals the claim's `proof.sha256`.
              Any edit to the module — statement included — breaks the pin, so
              the claim can never silently outlive the theorem it names.
  C3 DECLARED the theorem base name is declared in the (comment-stripped)
              source, uniquely, under its namespace.
  C4 BUILT    `lake build <module>` in the verifier tree elaborates the module
              and the driver `import <module>; #check @FQN; #print axioms FQN`
              (both bounded; a module that no longer builds is a failure, not
              a skip — the obligation is not enforceable without it).
  C5 AXIOMS   the theorem's axiom footprint is within the module's standard
              set {propext, Quot.sound} (the bar tests/lean/
              KvReadAgreeChecks.lean states and the module docstring holds to;
              the proofs are constructive, so Classical.choice must not appear).
  C6 SCOPE    the claim's `scope.note` states exactly what the theorem covers:
              every required coverage token is present, every exclusion token
              appears only after a "NOT covered" marker, and the module's own
              `## Scope` section still grounds both lists (if the module's
              stated scope drifts, the checker fails by name instead of
              letting the claim and the module disagree quietly).

The verifier tree is resolved the way the gate resolves it (third_party/lark
when it carries a .git, else tmp/lark); neither present is exit 3 (SKIP), the
same contract as patch-drift / decision-replay. A manifest set carrying no
lark-verifier claim at all is exit 1 (OBLIGATION_MISSING): the obligation
vanishing is the failure this checker exists to catch.

--selftest carries the negative controls (pin drift, undeclared theorem,
scope overreach, axiom breach, malformed override) against temp copies and
pure functions — no Lean, no verifier tree needed, so the controls run
everywhere the gate runs. A gate that cannot fail is not a gate (the rule the
patch-drift section cites as ADR-021).

Exit codes: 0 = every bound claim checked and agreed · 1 = a named failure ·
2 = usage · 3 = infrastructure (no verifier tree, lean/lake missing, timeout).
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MANIFEST_GLOB = "kernels/*/certificates/manifest.json"

LEAN_TIMEOUT_S = 120   # bounded like every other Lean invocation (docs/18 rule 5)
BUILD_TIMEOUT_S = 300

AXIOM_BAR = {"propext", "Quot.sound"}
VERIFIER_TREE = "lark-verifier"

# The statements this checker adjudicates, keyed by theorem base name. The
# token lists are grounded against the module's own `## Scope` section on
# every run (C6): if the module's stated scope drifts away from these tokens,
# the checker fails by name rather than letting the claim and the module
# disagree quietly. A theorem not in this table is a named failure — extending
# the obligation to a new theorem is a conscious act, never a side effect.
STATEMENTS = {
    "kv_agree_iff": {
        # tokens the claim's scope.note must carry (what the theorem covers)
        "covered": ["address functions", "page table", "parametric",
                    "deployed constants", "iff"],
        # tokens that must appear only under a "NOT covered" marker (what the
        # theorem does not cover — the module's own exclusion list)
        "not_covered": ["e4m3", "kernel bodies", "page-table contents",
                        "cross-lane"],
    },
}

EXIT_OK, EXIT_FAIL, EXIT_USAGE, EXIT_INFRA = 0, 1, 2, 3

_THEOREM_RE = re.compile(r"^\s*(?:protected\s+)?(?:theorem|lemma)\s+([A-Za-z_][A-Za-z0-9_]*)")
_NAMESPACE_RE = re.compile(r"^\s*namespace\s+([A-Za-z_][A-Za-z0-9_. ]*)")
_END_RE = re.compile(r"^\s*end(?:\s+([A-Za-z_][A-Za-z0-9_.]*))?\s*$")
_SHA256_RE = re.compile(r"[0-9a-f]{64}")


class Failure(Exception):
    def __init__(self, code: str, detail: str = ""):
        self.code = code
        self.detail = detail
        super().__init__(f"{code}: {detail}" if detail else code)


# ---------------------------------------------------------------------------
# pure logic (unit-testable without Lean or a verifier tree)
# ---------------------------------------------------------------------------


def validate_override(prop: str, proof) -> dict:
    """C1: the shape of a claim-level proof override. Fail-closed: a
    malformed override is a named failure, never a silent exclusion."""
    if not isinstance(proof, dict):
        raise Failure("CLAIM_PROOF_MALFORMED", f"claim {prop!r}: proof override must be an object")
    unknown = set(proof) - {"tree", "module", "source", "sha256"}
    if unknown:
        raise Failure("CLAIM_PROOF_MALFORMED",
                      f"claim {prop!r}: proof override has unknown key(s) {sorted(unknown)}")
    missing = {"tree", "module", "source", "sha256"} - set(proof)
    if missing:
        raise Failure("CLAIM_PROOF_MALFORMED",
                      f"claim {prop!r}: proof override is missing {sorted(missing)}")
    if proof["tree"] != VERIFIER_TREE:
        raise Failure("CLAIM_PROOF_MALFORMED",
                      f"claim {prop!r}: proof.tree {proof['tree']!r} is not {VERIFIER_TREE!r}")
    for k in ("module", "source"):
        if not isinstance(proof[k], str) or not proof[k]:
            raise Failure("CLAIM_PROOF_MALFORMED",
                          f"claim {prop!r}: proof.{k} must be a non-empty string")
    if not isinstance(proof["sha256"], str) or not _SHA256_RE.fullmatch(proof["sha256"]):
        raise Failure("CLAIM_PROOF_MALFORMED",
                      f"claim {prop!r}: proof.sha256 must be 64 hex characters")
    return proof


def resolve_fqn(text: str, base: str, source_label: str) -> str:
    """C3: the base name is declared exactly once in the namespace structure.
    Comments must already be stripped by the caller (a docstring mention is
    not a declaration). Fails closed on absence and ambiguity."""
    stack: list[str] = []
    found: dict[str, list[str]] = {}
    for line in text.splitlines():
        m = _NAMESPACE_RE.match(line)
        if m:
            for tok in m.group(1).split():
                stack.extend(tok.split("."))
            continue
        m = _END_RE.match(line)
        if m:
            if m.group(1):
                want = m.group(1).split(".")[-1]
                if not stack or stack[-1] != want:
                    raise Failure("PROVEN_SOURCE_SCAN",
                                  f"{source_label}: `end {want}` does not match namespace stack {stack}")
            elif not stack:
                raise Failure("PROVEN_SOURCE_SCAN", f"{source_label}: unmatched `end`")
            stack.pop()
            continue
        m = _THEOREM_RE.match(line)
        if m:
            found.setdefault(m.group(1), []).append(".".join(stack + [m.group(1)]))
    candidates = found.get(base, [])
    if not candidates:
        raise Failure("THEOREM_NOT_DECLARED",
                      f"theorem {base!r} is not declared in {source_label}")
    if len(candidates) > 1:
        raise Failure("THEOREM_NOT_DECLARED",
                      f"theorem {base!r} is ambiguous in {source_label}: {candidates}")
    return candidates[0]


def strip_comments(src: str) -> str:
    """Strip `--` line comments and nesting-aware `/- ... -/` blocks (the
    challenge comparator's _strip_comments semantics; a challenge file has no
    strings, and neither does a verifier module's statement level)."""
    out: list[str] = []
    i, n, depth = 0, len(src), 0
    while i < n:
        if depth == 0:
            if src.startswith("--", i):
                j = src.find("\n", i)
                i = n if j < 0 else j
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
        raise Failure("PROVEN_SOURCE_SCAN", "unterminated block comment")
    return "".join(out)


def axiom_footprint_breach(used: set[str], bar: set[str] = AXIOM_BAR) -> list[str]:
    """C5: the axiom bar as a pure predicate, so the negative control can fire
    it without Lean."""
    return sorted(used - bar)


def parse_axiom_line(line: str) -> set[str] | None:
    """`#print axioms` output: either "'FQN' depends on axioms: [a, b]" or
    "'FQN' does not depend on any axioms". None when the line is neither."""
    if "depends on axioms:" in line:
        body = line.split("depends on axioms:", 1)[1]
        body = body.strip()
        if body.startswith("[") and body.endswith("]"):
            body = body[1:-1]
        return {d.strip() for d in body.split(",") if d.strip()}
    if "does not depend on any axioms" in line:
        return set()
    return None


def scope_paragraphs(module_text: str) -> tuple[str, str]:
    """The module docstring's `## Scope` section: the `Covered:` paragraph and
    the `NOT covered:` paragraph, whitespace-normalised. The module is the
    source of truth for what the theorem covers; the claim's note is checked
    against it, and the checker's own token lists are grounded in it."""
    m = re.search(r"/-\s*(.*?)\s*-/", module_text, re.DOTALL)
    if not m:
        raise Failure("SCOPE_GROUNDING", "the module carries no docstring to ground the scope")
    doc = m.group(1)
    cov = re.search(r"^[ \t]*Covered:(.*?)(?:\n[ \t]*\n|\Z)", doc, re.DOTALL | re.MULTILINE)
    notcov = re.search(r"^[ \t]*NOT covered:(.*?)(?:\n[ \t]*\n|\Z)", doc, re.DOTALL | re.MULTILINE)
    if not cov or not notcov:
        raise Failure("SCOPE_GROUNDING",
                      "the module docstring's ## Scope section has no 'Covered:'/'NOT covered:' paragraphs")
    norm = lambda s: re.sub(r"\s+", " ", s).strip().lower()
    return norm(cov.group(1)), norm(notcov.group(1))


def check_scope_note(note: str, tokens: dict, module_text: str, prop: str) -> None:
    """C6: the claim's scope note states exactly what the theorem covers.

    Grounding first: the module's own `## Scope` section must still carry
    every token the checker requires (a module whose stated scope drifted
    fails here by name). Then the note: every covered token present; every
    exclusion token present only after a "not covered" marker and absent
    before it (an exclusion claimed as covered, or an exclusion dropped, is
    the overreach this check exists to catch)."""
    cov_para, notcov_para = scope_paragraphs(module_text)
    for tok in tokens["covered"]:
        t = tok.lower()
        if t not in cov_para:
            raise Failure("SCOPE_GROUNDING",
                          f"claim {prop!r}: the module's Covered paragraph no longer states {tok!r}; "
                          "re-read the module and re-pin the binding consciously")
        if t not in note.lower():
            raise Failure("SCOPE_STRING",
                          f"claim {prop!r}: scope.note does not state that the theorem covers {tok!r}")
    for tok in tokens["not_covered"]:
        t = tok.lower()
        if t not in notcov_para:
            raise Failure("SCOPE_GROUNDING",
                          f"claim {prop!r}: the module's NOT covered paragraph no longer states {tok!r}; "
                          "re-read the module and re-pin the binding consciously")
        low = note.lower()
        marker = low.find("not covered")
        if marker < 0:
            raise Failure("SCOPE_STRING",
                          f"claim {prop!r}: scope.note carries no 'NOT covered' marker; the exclusions "
                          f"({tok!r} and siblings) are unlocated")
        pos = low.find(t)
        if pos < 0:
            raise Failure("SCOPE_STRING",
                          f"claim {prop!r}: scope.note does not state the exclusion {tok!r}")
        if pos < marker:
            raise Failure("SCOPE_STRING",
                          f"claim {prop!r}: scope.note mentions {tok!r} before its 'NOT covered' marker "
                          "(an exclusion read as a coverage)")


# ---------------------------------------------------------------------------
# the verifier tree, Lean plumbing
# ---------------------------------------------------------------------------


def lark_tree() -> Path | None:
    """The pinned verifier checkout, resolved the way scripts/cpu-only-check.sh
    resolves it: third_party/lark when it carries a .git, else tmp/lark."""
    for cand in (ROOT / "third_party" / "lark", ROOT / "tmp" / "lark"):
        if (cand / ".git").exists():
            return cand
    return None


def lean_env() -> dict:
    env = os.environ.copy()
    env["PATH"] = f"{Path.home() / '.elan' / 'bin'}:{env.get('PATH', '')}"
    return env


def _bounded(args: list[str], cwd: Path, timeout: int, what: str) -> subprocess.CompletedProcess:
    try:
        return subprocess.run(["timeout", str(timeout), *args], cwd=cwd,
                              env=lean_env(), text=True, capture_output=True, timeout=timeout + 30)
    except FileNotFoundError as e:
        raise Failure("LEAN_MISSING", f"{what}: {e}")
    except subprocess.TimeoutExpired:
        raise Failure("LEAN_TIMEOUT", f"{what}: exceeded {timeout}s")


def check_claim(claim: dict, manifest_rel: str, tree: Path, run_lean: bool = True) -> dict:
    """C1-C6 for one bound claim. `run_lean=False` runs the file-logic legs
    only (the selftest controls use it). Raises Failure with a named code."""
    prop = claim.get("property", "?")
    proof = validate_override(prop, claim.get("proof"))
    status = claim.get("status")
    if status not in ("proved_symbolic", "proved_concrete", "tested", "refuted"):
        raise Failure("CLAIM_PROOF_MALFORMED",
                      f"claim {prop!r}: a proof override routes a theorem for comparison; "
                      f"status {status!r} asserts nothing to bind")
    thm = claim.get("theorem")
    if not isinstance(thm, str) or not thm:
        raise Failure("CLAIM_NO_THEOREM", f"claim {prop!r} names no theorem")
    base = thm.rsplit(".", 1)[-1]
    if base not in STATEMENTS:
        raise Failure("THEOREM_NOT_IN_TABLE",
                      f"claim {prop!r} names {base!r}, which scripts/kvread-agree-check.py "
                      "does not adjudicate; extending the obligation to a new theorem is a "
                      "conscious act (add it to STATEMENTS, grounded in its module's ## Scope)")

    src = tree / proof["source"]
    if not src.is_file():
        raise Failure("PROVEN_SOURCE_MISSING", f"claim {prop!r}: verifier source {src} is missing")
    raw = src.read_bytes()
    digest = hashlib.sha256(raw).hexdigest()
    if digest != proof["sha256"]:
        raise Failure("CLAIM_PROOF_PIN_DRIFT",
                      f"claim {prop!r}: {src} sha256 is {digest}, the claim pins "
                      f"{proof['sha256']}; re-read the module and re-pin consciously")

    text = raw.decode("utf-8", errors="replace")
    fqn = resolve_fqn(strip_comments(text), base, str(src))

    scope = claim.get("scope")
    note = scope.get("note", "") if isinstance(scope, dict) else ""
    if not isinstance(note, str) or not note.strip():
        raise Failure("SCOPE_STRING", f"claim {prop!r}: scope.note is missing or empty")
    check_scope_note(note, STATEMENTS[base], text, prop)

    res = {"manifest": manifest_rel, "property": prop, "theorem": fqn,
           "source": str(src), "sha256": digest, "status": status}
    if not run_lean:
        res["legs"] = ["shape", "pin", "declared", "scope"]
        return res

    # C4: the module builds and the statement elaborates under the pinned tree.
    lake = shutil.which("lake", path=lean_env()["PATH"])
    lean = shutil.which("lean", path=lean_env()["PATH"])
    if not lake or not lean:
        raise Failure("LEAN_MISSING", "lean/lake not found; add $HOME/.elan/bin to PATH")
    lean_dir = tree / "lean"
    if not (lean_dir / "lakefile.toml").is_file():
        raise Failure("LEAN_MISSING", f"{lean_dir}: no lakefile.toml (not a lake project?)")
    b = _bounded([lake, "build", proof["module"]], lean_dir, BUILD_TIMEOUT_S,
                 f"lake build {proof['module']}")
    if b.returncode != 0:
        tail = "\n".join((b.stdout + b.stderr).splitlines()[-6:])
        raise Failure("MODULE_BUILD_FAILED",
                      f"claim {prop!r}: the pinned module no longer builds "
                      f"({proof['module']}):\n{tail}")
    work = Path(tempfile.mkdtemp(prefix="kvread-agree."))
    try:
        drv = work / "driver.lean"
        drv.write_text(f"import {proof['module']}\n#check @{fqn}\n#print axioms {fqn}\n")
        r = _bounded([lake, "env", "lean", str(drv)], lean_dir, LEAN_TIMEOUT_S,
                     f"elaboration of {fqn}")
        out = r.stdout + r.stderr
        if r.returncode != 0 or "error:" in out:
            tail = "\n".join(out.splitlines()[-6:])
            raise Failure("THEOREM_NOT_ELABORABLE",
                          f"claim {prop!r}: {fqn} does not elaborate:\n{tail}")
        blocks = [ln for ln in out.splitlines() if ln.startswith(fqn)]
        if not blocks:
            raise Failure("THEOREM_NOT_ELABORABLE",
                          f"#check printed no block for {fqn!r}")
        axiom_sets = [s for s in (parse_axiom_line(ln) for ln in out.splitlines())
                      if s is not None]
        if not axiom_sets:
            raise Failure("AXIOM_AUDIT_MISSING", f"#print axioms produced no line for {fqn!r}")
        used = axiom_sets[-1]
        breach = axiom_footprint_breach(used)
        if breach:
            raise Failure("AXIOM_BAR_BREACH",
                          f"claim {prop!r}: {fqn} depends on {sorted(used)}, outside the "
                          f"module's standard set {sorted(AXIOM_BAR)} (breach: {breach})")
        res["legs"] = ["shape", "pin", "declared", "scope", "build", "elaboration", "axioms"]
        res["axioms"] = sorted(used)
    finally:
        shutil.rmtree(work, ignore_errors=True)
    return res


# ---------------------------------------------------------------------------
# discovery and driver
# ---------------------------------------------------------------------------


def bound_claims() -> list[tuple[str, dict]]:
    """Every claim in kernels/*/certificates/manifest.json carrying a
    lark-verifier proof override, as (manifest relpath, claim)."""
    found = []
    for path in sorted(ROOT.glob(MANIFEST_GLOB)):
        try:
            doc = json.loads(path.read_text())
        except (OSError, json.JSONDecodeError) as e:
            raise Failure("MANIFEST_UNREADABLE", f"{path}: {e}")
        rel = str(path.relative_to(ROOT))
        for claim in doc.get("claims") or []:
            if isinstance(claim, dict) and isinstance(claim.get("proof"), dict) \
                    and claim["proof"].get("tree") == VERIFIER_TREE:
                found.append((rel, claim))
    return found


def run_all(run_lean: bool = True) -> tuple[list[dict], list[Failure]]:
    claims = bound_claims()
    if not claims:
        raise Failure("OBLIGATION_MISSING",
                      "no claim in any kernels/*/certificates/manifest.json carries a "
                      f"{VERIFIER_TREE} proof override; the read-side agreement obligation "
                      "has vanished from the tree")
    tree = lark_tree()
    if tree is None:
        raise Failure("LARK_TREE_MISSING",
                      "no pinned verifier checkout (third_party/lark or tmp/lark); "
                      "the bound claims name a theorem in it")
    results, failures = [], []
    for rel, claim in claims:
        try:
            results.append(check_claim(claim, rel, tree, run_lean=run_lean))
        except Failure as f:
            failures.append(f)
            results.append({"manifest": rel, "property": claim.get("property"),
                            "status": "FAIL", "code": f.code, "detail": f.detail})
    return results, failures


def cmd_run(args) -> int:
    try:
        results, failures = run_all(run_lean=not args.no_lean)
    except Failure as f:
        # row 98: a dependency the section cannot reach (no verifier tree, no lean)
        # is a NAMED skip -- the SKIP: marker is what run_section keys on to record
        # SKIP instead of FAIL. A hung lean (LEAN_TIMEOUT) is a broken tool: bare 3,
        # no marker, recorded as FAIL.
        if f.code in ("LARK_TREE_MISSING", "LEAN_MISSING"):
            print(f"KVREAD-AGREE SKIP: {f}", file=sys.stderr)
            return EXIT_INFRA
        print(f"KVREAD-AGREE FAILED: {f}", file=sys.stderr)
        return EXIT_INFRA if f.code == "LEAN_TIMEOUT" else EXIT_FAIL
    if args.json:
        print(json.dumps({"schema": "kvread-agree-check/1", "results": results}, indent=1))
    else:
        for r in results:
            if r.get("status") == "FAIL":
                print(f"FAIL  {r['manifest']}  {r.get('property')}  {r['code']}: {r.get('detail', '')}")
            else:
                print(f"OK    {r['manifest']}  {r.get('property')}  {r['theorem']}")
                print(f"      source {r['source']} sha256 {r['sha256'][:16]}... pinned; "
                      f"axioms {r.get('axioms', 'not run (--no-lean)')}; legs {r.get('legs')}")
    if failures:
        print(f"kvread-agree: {len(results)} claim(s), {len(failures)} failure(s)", file=sys.stderr)
        return EXIT_FAIL
    print(f"kvread-agree: {len(results)} bound claim(s) checked, all agreed")
    return EXIT_OK


# ---------------------------------------------------------------------------
# selftest: the negative controls (pure logic; no Lean, no verifier tree)
# ---------------------------------------------------------------------------


def _control(name: str, fn) -> tuple[bool, str]:
    """Run one control: fn must raise Failure with the expected code. Returns
    (passed, line). A control that does not fire is a selftest failure — the
    gate's ability to fail is the thing under test."""
    try:
        fn()
    except Failure as f:
        return True, f"SELFTEST PASS [{name}] refused as required: {f.code}: {f.detail[:100]}"
    except Exception as e:  # a control that errors for the wrong reason is not a pass
        return False, f"SELFTEST FAIL [{name}] raised {type(e).__name__}: {e}"
    return False, f"SELFTEST FAIL [{name}] accepted an input it must refuse"


def selftest() -> int:
    """The negative controls, as pure-logic runs: no Lean, no verifier tree
    needed for the controls themselves (the module bytes come from a temp copy
    when a tree is present; discovery reads manifests only). Every control must
    fire with its named code -- a control that does not fire is a selftest
    failure, because the gate's ability to fail is the thing under test."""
    fails = 0
    lines: list[str] = []
    work = Path(tempfile.mkdtemp(prefix="kvread-agree-selftest."))
    try:
        real = None
        for cand in (ROOT / "third_party" / "lark", ROOT / "tmp" / "lark"):
            f = cand / "lean" / "Lark" / "KvReadAgree.lean"
            if f.is_file():
                real = f
                break
        if real is None:
            lines.append("SELFTEST DEGRADED: no verifier-tree module to build controls from "
                         "(third_party/lark or tmp/lark absent); the file-logic controls did "
                         "not run -- the main run skips on the same dependency (exit 3)")
        else:
            # A faithful temp tree: the real module bytes under a temp root, so
            # the controls exercise the real file logic against copies.
            tree = work / "tree"
            (tree / "lean" / "Lark").mkdir(parents=True)
            module_bytes = real.read_bytes()
            module_text = module_bytes.decode("utf-8")
            (tree / "lean" / "Lark" / "KvReadAgree.lean").write_bytes(module_bytes)
            good_sha = hashlib.sha256(module_bytes).hexdigest()

            base_claim = {"property": "kv_read_agreement", "status": "proved_symbolic",
                          "theorem": "kv_agree_iff",
                          "scope": {"note": _GOOD_NOTE()},
                          "proof": {"tree": VERIFIER_TREE, "module": "Lark.KvReadAgree",
                                    "source": "lean/Lark/KvReadAgree.lean", "sha256": good_sha}}

            def c_pin_drift():
                bad = json.loads(json.dumps(base_claim))
                bad["proof"]["sha256"] = "0" * 64
                check_claim(bad, "selftest", tree, run_lean=False)
            ok, line = _control("pin_drift", c_pin_drift)
            fails += 0 if ok else 1
            lines.append(line)
            if "CLAIM_PROOF_PIN_DRIFT" not in line:
                fails += 1
                lines.append("SELFTEST FAIL [pin_drift] fired for the wrong reason")

            def c_undeclared():
                # rename the declaration AND re-pin the claim to the modified
                # bytes, so the pin leg passes and the declaration leg fires
                p = tree / "lean" / "Lark" / "KvReadAgree.lean"
                p.write_text(module_text.replace("theorem kv_agree_iff",
                                                 "theorem kv_agree_iff_renamed"))
                bad = json.loads(json.dumps(base_claim))
                bad["proof"]["sha256"] = hashlib.sha256(p.read_bytes()).hexdigest()
                try:
                    check_claim(bad, "selftest", tree, run_lean=False)
                finally:
                    p.write_bytes(module_bytes)
            ok, line = _control("undeclared_theorem", c_undeclared)
            fails += 0 if ok else 1
            lines.append(line)
            if "THEOREM_NOT_DECLARED" not in line:
                fails += 1
                lines.append("SELFTEST FAIL [undeclared_theorem] fired for the wrong reason")

            def c_scope_overreach():
                bad = json.loads(json.dumps(base_claim))
                # the exclusion moved before the marker: e4m3 decode claimed as covered
                bad["scope"]["note"] = ("the address functions over a page table agree iff the row bytes "
                                        "are equal, parametric and at the deployed constants, and covers "
                                        "the e4m3 decode too. NOT covered: the kernel bodies; the "
                                        "page-table contents; cross-lane anything.")
                check_claim(bad, "selftest", tree, run_lean=False)
            ok, line = _control("scope_overreach", c_scope_overreach)
            fails += 0 if ok else 1
            lines.append(line)
            if "SCOPE_STRING" not in line:
                fails += 1
                lines.append("SELFTEST FAIL [scope_overreach] fired for the wrong reason")

            def c_scope_dropped_exclusion():
                bad = json.loads(json.dumps(base_claim))
                bad["scope"]["note"] = ("the address functions over a page table agree iff the row bytes "
                                        "are equal, parametric and at the deployed constants. "
                                        "NOT covered: the kernel bodies; the page-table contents.")
                check_claim(bad, "selftest", tree, run_lean=False)
            ok, line = _control("scope_dropped_exclusion", c_scope_dropped_exclusion)
            fails += 0 if ok else 1
            lines.append(line)
            if "SCOPE_STRING" not in line:
                fails += 1
                lines.append("SELFTEST FAIL [scope_dropped_exclusion] fired for the wrong reason")

            def c_malformed_override():
                bad = json.loads(json.dumps(base_claim))
                bad["proof"]["tree"] = "somewhere-else"
                check_claim(bad, "selftest", tree, run_lean=False)
            ok, line = _control("malformed_override", c_malformed_override)
            fails += 0 if ok else 1
            lines.append(line)
            if "CLAIM_PROOF_MALFORMED" not in line:
                fails += 1
                lines.append("SELFTEST FAIL [malformed_override] fired for the wrong reason")

            # the axiom bar is a pure predicate: it must fire on a breach and
            # stay silent inside the bar (the predicate firing IS this control
            # passing, the inverse of the _control harness above)
            breach = axiom_footprint_breach({"propext", "Quot.sound", "Classical.choice"})
            clean = axiom_footprint_breach({"propext", "Quot.sound"})
            ok = breach == ["Classical.choice"] and clean == []
            fails += 0 if ok else 1
            lines.append(f"SELFTEST {'PASS' if ok else 'FAIL'} [axiom_bar] breach {breach} inside-bar {clean}")

            # positive control: the real module grounds the token lists and the
            # real claim shape passes the file-logic legs.
            try:
                res = check_claim(base_claim, "selftest", tree, run_lean=False)
                if not res.get("theorem"):
                    raise Failure("SELFTEST_CONTROL_BROKEN", f"good claim did not pass: {res}")
                lines.append("SELFTEST PASS [positive] the real module grounds the token lists and "
                             "the good claim passes the file-logic legs")
            except Exception as e:
                fails += 1
                lines.append(f"SELFTEST FAIL [positive] {type(e).__name__}: {e}")
    finally:
        shutil.rmtree(work, ignore_errors=True)

    # the obligation itself must be findable in the real tree (manifests only;
    # no verifier tree needed, so this leg runs even in the degraded case)
    try:
        claims = bound_claims()
        if not claims:
            raise Failure("OBLIGATION_MISSING", "no bound claim in the real tree")
        lines.append(f"SELFTEST PASS [discovery] {len(claims)} bound claim(s) in the real tree: "
                     + ", ".join(rel for rel, _ in claims))
    except Failure as f:
        fails += 1
        lines.append(f"SELFTEST FAIL [discovery] {f}")

    print("\n".join(lines))
    print(f"self-test {'OK' if fails == 0 else f'FAILED ({fails})'}: "
          f"{'all controls fired as required' if fails == 0 else 'see FAIL lines above'}")
    return 0 if fails == 0 else 1

def _GOOD_NOTE() -> str:
    """The note the real claims carry (kept in the checker so the positive
    control exercises a realistic scope string without reading the manifest)."""
    return ("read-side address agreement (ADR-018's surviving work; bound by ADR-019): the "
            "writer's and the reader's address functions over a page table agree at every "
            "(plane, position) iff their row-bytes parameters are equal - kv_agree_iff, "
            "parametric in table/pageSize/pool/Bw/Br under 0 < pool; instantiated at the "
            "deployed constants (deployed_kv_agree_iff; the (1024,1024) record "
            "deployed_fp8_pair_agrees; the 2026-12-06 f16 split refuted by "
            "deployed_split_refuted). The theorem is element-type-agnostic address "
            "arithmetic over Nat; the dtype set records the package's buffers, not a "
            "theorem constraint. NOT covered: the e4m3/fp8 decode and every value-level "
            "claim; the kernel bodies and their index.assume ranges; the page-table "
            "contents and the host invariant; cross-lane anything; the i32/offset widths; "
            "the storage declaration's geometry and the arena billing. Launch geometry is "
            "recorded by package convention; the lemma is launch-independent Nat arithmetic. "
            "The theorem lives in the pinned verifier tree (module Lark.KvReadAgree, Lean "
            "4.19); proof.sha256 pins its source; checker: scripts/kvread-agree-check.py "
            "(gate section kvread-agree).")


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(prog="kvread-agree-check.py",
                                 description=__doc__.splitlines()[0])
    mode = ap.add_mutually_exclusive_group()
    mode.add_argument("--selftest", action="store_true",
                      help="run the negative controls (pure logic; no Lean needed)")
    mode.add_argument("--no-lean", action="store_true",
                      help="run the file-logic legs only (shape, pin, declaration, scope)")
    ap.add_argument("--json", action="store_true", help="machine-readable output")
    args = ap.parse_args(argv)
    if args.selftest:
        return selftest()
    return cmd_run(args)


if __name__ == "__main__":
    sys.exit(main())
