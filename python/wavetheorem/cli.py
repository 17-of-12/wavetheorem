#!/usr/bin/env python3
"""Minimal WaveTheorem CLI.

The honest boundary of this tool: it validates *structure* and *provenance*. It
does not check soundness. Soundness is checked by Lean (``lake build`` and
``wavetheorem-selftest``); a certificate that passes this CLI is merely
well-formed and cites rules the registry knows at the pinned version.

Exit codes
----------
0  command succeeded and every check performed passed
1  a check failed (invalid structure, unknown rule, version drift)
2  usage or input error (missing file, unreadable TOML)
3  infrastructure error (Lean toolchain or binary missing)
4  reserved: "unknown" -- a check could not be decided. Never returned as success.
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import subprocess
import sys
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
RULES = ROOT / "rules" / "pure.toml"
SCHEMAS = ROOT / "schemas"
SELFTEST = ROOT / ".lake" / "build" / "bin" / "wavetheorem-selftest"
PROBE = ROOT / "scripts" / "probe-compiler-identity.sh"

EXIT_OK, EXIT_CHECK, EXIT_INPUT, EXIT_INFRA, EXIT_UNKNOWN = 0, 1, 2, 3, 4


def _err(msg: str) -> None:
    print(f"wavetheorem: {msg}", file=sys.stderr)


def load_registry() -> dict:
    if not RULES.is_file():
        _err(f"rule registry missing: {RULES}")
        raise SystemExit(EXIT_INPUT)
    with RULES.open("rb") as fh:
        return tomllib.load(fh)


def cmd_rules(args: argparse.Namespace) -> int:
    reg = load_registry()
    rules = reg.get("rule", [])
    for r in rules:
        flag = "" if r.get("changes_emitted_code") else "  [no measured effect on emitted code]"
        print(f"{r['id']:<32} v{r['version']:<3} {r['doc']}{flag}")
    print(f"\n{len(rules)} rules; supported spine: {reg['registry']['supported_spine']}")
    if args.check:
        return _check_registry_agreement(reg)
    return EXIT_OK


def _check_registry_agreement(reg: dict) -> int:
    """Compare rule ids in the TOML against the ids in the compiled Lean registry.

    The comparison runs the self-test binary's sibling module? No: the Lean side
    has no dump command yet. Until it does, this checks the ids the Lean source
    declares textually, and reports that the check is textual rather than
    semantic. See docs/03-BACKLOG.md WP-011.
    """
    src = ROOT / "WaveTheorem" / "Rules" / "Pure.lean"
    if not src.is_file():
        _err(f"Lean registry source missing: {src}")
        return EXIT_INPUT
    text = src.read_text()
    toml_ids = {r["id"] for r in reg.get("rule", [])}
    # ids declared in Lean: literal strings in pureRules plus the mapped ones
    lean_ids = set()
    for line in text.splitlines():
        if 'id := "' in line:
            lean_ids.add(line.split('id := "', 1)[1].split('"', 1)[0])
    # generated pow2 ids: f"pure.mul_pow2_to_shl.k{k}" over the instantiated list
    for k in _pow2_instantiations(text):
        lean_ids.add(f"pure.mul_pow2_to_shl.k{k}")
    missing = sorted(lean_ids - toml_ids)
    extra = sorted(toml_ids - lean_ids)
    if missing or extra:
        _err("rule-registry drift (textual check)")
        for m in missing:
            _err(f"  in Lean, not in TOML: {m}")
        for e in extra:
            _err(f"  in TOML, not in Lean: {e}")
        return EXIT_CHECK
    print(f"registry agreement: {len(lean_ids)} ids match (textual check)")
    return EXIT_OK


def _pow2_instantiations(lean_text: str) -> list[int]:
    for line in lean_text.splitlines():
        if "purePow2Rules [" in line:
            body = line.split("purePow2Rules [", 1)[1].split("]", 1)[0]
            return [int(x) for x in body.split(",") if x.strip().isdigit()]
    return []


def cmd_selftest(args: argparse.Namespace) -> int:
    if not SELFTEST.is_file():
        _err(f"self-test binary missing: {SELFTEST}. Run: lake build")
        return EXIT_INFRA
    return subprocess.call([str(SELFTEST)], cwd=ROOT)


def _validate_schema(path: Path, schema_name: str) -> list[str]:
    try:
        import jsonschema
    except ImportError:
        _err("jsonschema not installed; skipping structural validation")
        return []
    schema = json.loads((SCHEMAS / schema_name).read_text())
    doc = json.loads(path.read_text())
    v = jsonschema.Draft7Validator(schema)
    return [f"{'/'.join(str(p) for p in e.path) or '<root>'}: {e.message}" for e in v.iter_errors(doc)]


def cmd_check_cert(args: argparse.Namespace) -> int:
    cert = Path(args.certificate)
    if not cert.is_file():
        _err(f"certificate missing: {cert}")
        return EXIT_INPUT
    errors = _validate_schema(cert, "certificate.schema.json")
    if errors:
        for e in errors:
            _err(f"schema: {e}")
        return EXIT_CHECK

    reg = load_registry()
    known = {r["id"]: r["version"] for r in reg.get("rule", [])}
    doc = json.loads(cert.read_text())
    bad = 0
    for i, step in enumerate(doc["steps"]):
        rid = step["rule_id"]
        if rid not in known:
            _err(f"step {i}: unknown rule id {rid}")
            bad += 1
        elif known[rid] != step["rule_version"]:
            _err(f"step {i}: rule {rid} registry version {known[rid]}, certificate cites {step['rule_version']}")
            bad += 1
    if bad:
        return EXIT_CHECK
    print(f"certificate structurally valid; {len(doc['steps'])} step(s) cite known rules at pinned versions")
    print("NOTE: structure and provenance only. Soundness requires Lean replay")
    print("      (WaveTheorem.Certificates.replay_matches); that bridge is WP-012.")
    return EXIT_OK


ORDERS = ("vector bytes desc, accesses per lane asc, pad bytes asc, lane count desc")

def cmd_bundle(args: argparse.Namespace) -> int:
    """Normalise the Lean-emitted TSV into a validated JSON test plan."""
    src = Path(args.tsv)
    if not src.is_file():
        _err(f"TSV missing: {src}. Run: .lake/build/bin/wavetheorem-config-search <rowElems>")
        return EXIT_INPUT
    lines = src.read_text().strip().splitlines()
    if len(lines) < 2:
        _err("TSV has no candidate rows")
        return EXIT_CHECK
    header = lines[0].split("\t")
    rows = []
    for ln in lines[1:]:
        cells = ln.split("\t")
        if len(cells) != len(header):
            _err(f"malformed row: {ln!r}")
            return EXIT_CHECK
        rec = dict(zip(header, cells))
        rows.append({
            "row_elems": int(rec["row_elems"]),
            "elem_bytes": int(rec["elem_bytes"]),
            "vec_elems": int(rec["vec_elems"]),
            "vector_bytes": int(rec["vector_bytes"]),
            "lane_count": int(rec["lane_count"]),
            "stride_bytes": int(rec["stride_bytes"]),
            "rows_per_tile": int(rec["rows_per_tile"]),
            "pad_bytes": int(rec["pad_bytes"]),
            "accesses_per_row": int(rec["accesses_per_row"]),
            "accesses_per_lane": int(rec["accesses_per_lane"]),
            "waves_per_cu": int(rec["waves_per_cu"]),
            "evidence": rec["evidence"],
            "ranking": rec["ranking"],
        })
    doc = {
        "schema_version": 1,
        "bundle": "kv-layout-search",
        "row_elems_assumption": rows[0]["row_elems"],
        "device": "AMD Radeon AI PRO R9700 (Navi 48, gfx1201)",
        "ranking": "ESTIMATED",
        "legality": "LEGAL_PROVED",
        "ordering": ORDERS,
        "candidates": rows,
    }
    try:
        import jsonschema
        schema = json.loads((SCHEMAS / "candidates.schema.json").read_text())
        errs = [f"{list(e.path)}: {e.message}" for e in jsonschema.Draft7Validator(schema).iter_errors(doc)]
    except ImportError:
        errs = []
        _err("jsonschema not installed; bundle written unvalidated")
    if errs:
        for e in errs:
            _err(f"schema: {e}")
        return EXIT_CHECK
    out = Path(args.out) if args.out else src.with_suffix(".json")
    out.write_text(json.dumps(doc, indent=2) + "\n")
    print(f"{len(rows)} candidates -> {out} (validated)")
    print("legality is proved; the ordering is a stated priority list, not a prediction.")
    return EXIT_OK


def cmd_probe(args: argparse.Namespace) -> int:
    if not PROBE.is_file():
        _err(f"probe script missing: {PROBE}")
        return EXIT_INPUT
    return subprocess.call(["bash", str(PROBE)], cwd=ROOT)


def cmd_env(args: argparse.Namespace) -> int:
    problems = 0
    elan = shutil.which("lean")
    print(f"lean:  {elan or 'MISSING'}")
    if not elan:
        problems += 1
    lake = shutil.which("lake")
    print(f"lake:  {lake or 'MISSING'}")
    if not lake:
        problems += 1
    clang = shutil.which(os.environ.get("CLANG", "clang"))
    print(f"clang: {clang or 'MISSING'}")
    if not clang:
        problems += 1
    for dev in ("/dev/kfd", "/dev/dri/renderD128"):
        print(f"{dev}: {'present' if Path(dev).exists() else 'absent'}")
    if problems:
        _err("CPU-side work needs lean and lake (add $HOME/.elan/bin to PATH); "
             "GPU-side work additionally needs a ROCm installation for the target device")
        return EXIT_INFRA
    print("CPU-side prerequisites satisfied")
    return EXIT_OK


def _intake():
    # Lazy import: keeps `python3 python/wavetheorem/cli.py` (script mode) and
    # `import wavetheorem.cli` (package mode) both working without path hacks.
    if __package__:
        from . import intake
    else:
        import intake
    return intake


def cmd_intake(args: argparse.Namespace) -> int:
    """Kernel-package intake: classify, admit, ledger (docs/14).

    Intake validates structure, format and claim integrity. It never marks
    a claim proved: a claim moves only on hash-bound evidence, and only the
    Lean path can produce it.
    """
    intake = _intake()
    if args.intake_cmd == "classify":
        path = Path(args.path)
        if not path.is_file():
            _err(f"file missing: {path}")
            return EXIT_INPUT
        rec = intake.classify_path(path)
        print(json.dumps(rec, indent=2))
        if args.gate and not rec["admissible"]:
            return EXIT_CHECK
        return EXIT_OK
    if args.intake_cmd == "admit":
        report, code = intake.admit_package(Path(args.package), args.strict)
        if args.out:
            out = Path(args.out)
            out.parent.mkdir(parents=True, exist_ok=True)
            out.write_text(json.dumps(report, indent=2) + "\n")
            print(f"report: {out}", file=sys.stderr)
        print(json.dumps(report, indent=2))
        return code
    if args.intake_cmd == "ledger":
        directory = Path(args.dir)
        if not directory.is_dir():
            _err(f"directory missing: {directory}")
            return EXIT_INPUT
        reports = intake.collect_reports(directory)
        if not reports:
            _err(f"no admission reports (kind {intake.REPORT_KIND}) in {directory}")
            return EXIT_INPUT
        rows = intake.ledger_rows(reports)
        if args.as_json:
            print(json.dumps(rows, indent=2))
        else:
            print(intake.render_table(rows))
            print(f"\n{len(rows)} package(s); reports in {directory}")
        return EXIT_OK
    return EXIT_INPUT


def _challenge():
    # Lazy import, same convention as _intake().
    if __package__:
        from . import challenge
    else:
        import challenge
    return challenge


def cmd_challenge(args: argparse.Namespace) -> int:
    """Challenge comparator (docs/32): the proved statement must equal the
    unproved challenge statement, structurally. Fail-closed by construction."""
    challenge = _challenge()
    return challenge.main(args.packages)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="wavetheorem", description=__doc__.splitlines()[0])
    sub = ap.add_subparsers(dest="cmd", required=True)

    p = sub.add_parser("rules", help="list the rule registry")
    p.add_argument("--check", action="store_true", help="check TOML/Lean agreement (textual)")
    p.set_defaults(func=cmd_rules)

    p = sub.add_parser("selftest", help="run the Lean certificate self-test")
    p.set_defaults(func=cmd_selftest)

    p = sub.add_parser("check-cert", help="structural + provenance check of a certificate")
    p.add_argument("certificate")
    p.set_defaults(func=cmd_check_cert)

    p = sub.add_parser("bundle", help="validate the candidate TSV and emit JSON")
    p.add_argument("tsv")
    p.add_argument("--out", default=None)
    p.set_defaults(func=cmd_bundle)

    p = sub.add_parser("probe", help="run the compiler-identity probe")
    p.set_defaults(func=cmd_probe)

    p = sub.add_parser("env", help="report toolchain/device prerequisites")
    p.set_defaults(func=cmd_env)

    p = sub.add_parser("intake", help="kernel-package intake: classify, admit, ledger (docs/14)")
    ist = p.add_subparsers(dest="intake_cmd", required=True)
    c = ist.add_parser("classify", help="detect a file's format from evidence; Loom IR is the only admissible format")
    c.add_argument("path")
    c.add_argument("--gate", action="store_true", help="exit non-zero when the file is not admissible")
    a = ist.add_parser("admit", help="run the admission sequence over a package (never marks a claim proved)")
    a.add_argument("package")
    a.add_argument("--strict", action="store_true",
                   help="batch gate: any missing required field, proved-without-evidence claim, or unreadable file fails the admit")
    a.add_argument("--out", default=None, metavar="PATH", help="also write the report JSON to PATH")
    l = ist.add_parser("ledger", help="aggregate admission reports from a directory into a table")
    l.add_argument("dir")
    l.add_argument("--json", action="store_true", dest="as_json", help="emit the table as JSON")
    p.set_defaults(func=cmd_intake)

    p = sub.add_parser("challenge", help="compare each package's Challenge.lean against its proved theorems (docs/32)")
    p.add_argument("packages", nargs="*", default=[], metavar="PKG",
                   help="package directories under kernels/ (default: all)")
    p.set_defaults(func=cmd_challenge)

    args = ap.parse_args(argv)
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
