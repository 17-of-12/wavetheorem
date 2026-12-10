#!/usr/bin/env python3
"""Schema-validate every kernels/<pkg>/contract.json (docs/50 open item 13).

Generalises scripts/check-template-contract.py, which validated only
kernels/_template/contract.json -- the gap that let a schema-invalid contract
(q3-flash2-ts2-rdna4's, four stray top-level keys; fixed 2026-12-07) sit
unnoticed, because no gate read any other package's contract.

Rules (fail-closed):
  * every kernels/<pkg>/ directory must carry a contract.json. A missing one is
    a named failure -- a package that cannot be checked is a failure, not a
    skip;
  * every contract.json must parse as JSON and validate against
    schemas/contract.schema.json. A failure names the file and the JSON path
    that failed;
  * the only package with a template identity is one explicitly listed in
    TEMPLATE_PACKAGES below. The template's contract is STILL validated -- it
    is the promise about what a new package looks like (docs/14 tells agents to
    copy it) -- it is only reported as a template. Nothing may be skipped by
    name pattern, prefix or guess: the explicit list is the whole mechanism,
    and it grants no exemption from validation.

Exit codes: 0 every contract valid; 1 at least one failure; 2 the selftest
could not prove the checker fires.

--selftest builds a synthetic tree in a temp dir -- a valid contract, a
syntactically valid but schema-invalid one (the q3 defect class: a stray
top-level key plus a removed required key), a JSON-syntax-error one, and a
package directory with no contract -- and requires scan() to pass the valid
one and fail the other three by name. Without it, a checker regression that
stopped reading files would be invisible.
"""
from __future__ import annotations

import argparse
import contextlib
import io
import json
import sys
import tempfile
import shutil
from pathlib import Path

DEFAULT_ROOT = Path(__file__).resolve().parent.parent
SCHEMA_REL = "schemas/contract.schema.json"

# The explicit template list: the only packages whose contract is REPORTED as a
# skeleton. Membership here does not exempt the package from validation --
# nothing is exempted from validation -- it exists so that "this directory is a
# template" is a written decision, never a pattern match (`_*`, "has no
# Challenge.lean", ...) that could silently swallow a real package.
TEMPLATE_PACKAGES = ("_template",)


def _structural_check(doc: object, schema: dict) -> list[str]:
    """The no-jsonschema fallback: top-level shape only (required keys present,
    no stray top-level properties). Weaker than full validation; the call site
    labels the run DEGRADED, never presents it as a schema pass."""
    errs: list[str] = []
    if not isinstance(doc, dict):
        return [f"top level is {type(doc).__name__}, expected object"]
    for k in schema.get("required", []):
        if k not in doc:
            errs.append(f"missing required field {k!r}")
    allowed = set(schema.get("properties", {}))
    for k in doc:
        if k not in allowed:
            errs.append(f"stray top-level key {k!r}")
    return errs


def scan(root: Path) -> tuple[list[str], int]:
    """Validate every contract under root/kernels. Prints one PASS/FAIL line per
    file. Returns (failed relative paths, total package dirs seen)."""
    schema_path = root / SCHEMA_REL
    if not schema_path.is_file():
        print(f"FAIL {SCHEMA_REL}: schema missing at {schema_path}")
        return [SCHEMA_REL], 0
    schema = json.loads(schema_path.read_text())
    kernels = root / "kernels"
    if not kernels.is_dir():
        print(f"FAIL kernels/: no such directory at {kernels}")
        return ["kernels/"], 0
    try:
        import jsonschema
        have_jsonschema = True
    except ImportError:
        have_jsonschema = False
        print("DEGRADED: jsonschema not installed; structural check only "
              "(top-level required keys and stray keys) -- not full validation")

    failures: list[str] = []
    total = 0
    # `kernels/*/contract.json` glob semantics: leading-dot entries are not
    # packages, everything else is, and must carry a contract.
    for pkg_dir in sorted(p for p in kernels.iterdir()
                          if p.is_dir() and not p.name.startswith(".")):
        name = pkg_dir.name
        contract = pkg_dir / "contract.json"
        rel = f"kernels/{name}/contract.json"
        total += 1
        tag = "template" if name in TEMPLATE_PACKAGES else "package"
        if not contract.is_file():
            print(f"  FAIL {rel}: missing ({tag})")
            failures.append(rel)
            continue
        try:
            doc = json.loads(contract.read_text())
        except json.JSONDecodeError as exc:
            print(f"  FAIL {rel}: JSON parse error: {exc}")
            failures.append(rel)
            continue
        if have_jsonschema:
            v = jsonschema.Draft7Validator(schema)
            errs = [f"{'/'.join(map(str, e.path)) or '<root>'}: {e.message}"
                    for e in sorted(v.iter_errors(doc), key=lambda e: list(e.path))]
        else:
            errs = _structural_check(doc, schema)
        if errs:
            for e in errs:
                print(f"  FAIL {rel}: {e}")
            failures.append(rel)
        else:
            print(f"  PASS {rel} ({tag})")
    if total == 0:
        print(f"FAIL kernels/: no package directories found under {kernels}")
        return ["kernels/"], 0
    return failures, total


GOOD = {
    "schema_version": 1,
    "contract_id": "selftest-good",
    "kernel": {"symbol": "g_selftest", "target": "gfx1201",
               "code_object_sha256": "0" * 64},
    "support_domain": {"shapes": [{"name": "t"}]},
    "obligations": ["address_equivalence"],
    "numerical_contract": {"kind": "exact_bitwise"},
}


def selftest() -> int:
    """Four synthetic controls on a temp tree built from the REAL schema:
    valid passes; schema-invalid, syntax-error and missing all fail by name."""
    tmp = Path(tempfile.mkdtemp(prefix="check-contracts-selftest-"))
    try:
        real_schema = DEFAULT_ROOT / SCHEMA_REL
        if not real_schema.is_file():
            print(f"SELFTEST FAIL: cannot build the synthetic tree, "
                  f"{real_schema} is missing")
            return 2
        (tmp / "schemas").mkdir()
        (tmp / SCHEMA_REL).write_text(real_schema.read_text())
        kernels = tmp / "kernels"
        (kernels / "selftest-good").mkdir(parents=True)
        (kernels / "selftest-good" / "contract.json").write_text(
            json.dumps(GOOD, indent=2))
        bad = json.loads(json.dumps(GOOD))
        bad["status"] = "draft"        # stray top-level key (additionalProperties: false)
        del bad["obligations"]         # required field removed
        (kernels / "selftest-bad").mkdir()
        (kernels / "selftest-bad" / "contract.json").write_text(json.dumps(bad, indent=2))
        (kernels / "selftest-syntax").mkdir()
        (kernels / "selftest-syntax" / "contract.json").write_text(
            '{"schema_version": 1, ')  # syntactically invalid JSON
        (kernels / "selftest-missing").mkdir()  # no contract.json at all

        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            failures, total = scan(tmp)
        expected = {"kernels/selftest-bad/contract.json",
                    "kernels/selftest-syntax/contract.json",
                    "kernels/selftest-missing/contract.json"}
        if set(failures) != expected or total != 4:
            print("SELFTEST FAIL: expected exactly "
                  f"{sorted(expected)} to fail over 4 packages; got "
                  f"{sorted(failures)} over {total}")
            print(buf.getvalue(), end="")
            return 2
        out = buf.getvalue()
        for rel in sorted(expected):
            if rel not in out:
                print(f"SELFTEST FAIL: the failure output does not name {rel}")
                return 2
        if "kernels/selftest-good/contract.json" in out and \
                "PASS kernels/selftest-good/contract.json" not in out:
            print("SELFTEST FAIL: the valid contract was not reported PASS")
            return 2
        print("selftest OK: valid contract passes; schema-invalid, syntax-error "
              "and missing contracts all fail by name (4 synthetic packages, "
              "real schema)")
        return 0
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--selftest", action="store_true",
                    help="run the synthetic negative controls and exit")
    ap.add_argument("--root", default=None,
                    help="tree root to check (default: this script's parent's "
                         "parent); used by the negative-control runs")
    args = ap.parse_args(argv)
    if args.selftest:
        return selftest()
    root = Path(args.root).resolve() if args.root else DEFAULT_ROOT
    failures, total = scan(root)
    if failures:
        print(f"{total - len(failures)}/{total} contracts valid; failures: "
              f"{', '.join(failures)}")
        return 1
    print(f"{total}/{total} contracts valid against {SCHEMA_REL}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
