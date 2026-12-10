#!/usr/bin/env python3
"""check-decision-schema.py — validate decision records against schemas/decision.schema.json.

    check-decision-schema.py [FILE ...]     validate the named records
    check-decision-schema.py                validate decisions/*.json (the default)

A record is valid when it parses as JSON and validates against
schemas/decision.schema.json (draft-07). Every violation is printed with its
instance path; the first bad record fails the run. Fail-closed: a missing file,
a missing schema, a record that does not parse, or a record set that is empty
(DECISION_RECORDS_MISSING — the records are committed; an empty set is drift,
not an empty tree) are named failures, never a silent pass.

Exit codes: 0 = every record valid · 1 = an invalid or unreadable record, or
no records at all · 2 = usage · 3 = python jsonschema not installed (a gate
section records that as SKIP, never as PASS).

Importable: decision-replay.py uses `validate_record` / `MissingDependency`
for its schema leg; nothing runs at import time.
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCHEMA_PATH = ROOT / "schemas" / "decision.schema.json"
DEFAULT_RECORDS_DIR = ROOT / "decisions"

EXIT_OK, EXIT_FAIL, EXIT_USAGE, EXIT_INFRA = 0, 1, 2, 3


class MissingDependency(Exception):
    """jsonschema is not importable: the check cannot run, and must not fake a pass."""


def _validator():
    try:
        from jsonschema import Draft7Validator
    except ImportError as exc:
        raise MissingDependency(f"python jsonschema not installed: {exc}") from exc
    if not SCHEMA_PATH.is_file():
        raise MissingDependency(f"schema missing: {SCHEMA_PATH}")
    with open(SCHEMA_PATH, "r", encoding="utf-8") as fh:
        schema = json.load(fh)
    return Draft7Validator(schema)


def validate_record(path: Path) -> list[str]:
    """One record -> list of violation strings (empty = valid). Raises
    MissingDependency when jsonschema/the schema is unavailable, and
    json.JSONDecodeError / OSError when the record does not parse or read."""
    validator = _validator()
    with open(path, "r", encoding="utf-8") as fh:
        doc = json.load(fh)
    return [
        "{}: {}".format("/".join(str(p) for p in e.absolute_path) or "<root>", e.message)
        for e in validator.iter_errors(doc)
    ]


def resolve_paths(argv: list[str]) -> list[Path]:
    """Named files or directories; default decisions/*.json. A directory names
    its *.json records. Fail-closed on an empty set."""
    paths: list[Path] = []
    if argv:
        for arg in argv:
            p = Path(arg)
            if not p.is_absolute():
                p = (ROOT / p).resolve() if not p.exists() else p.resolve()
            if p.is_dir():
                paths.extend(sorted(p.glob("*.json")))
            elif p.is_file():
                paths.append(p)
            else:
                raise FileNotFoundError(f"record not found: {arg}")
    else:
        if not DEFAULT_RECORDS_DIR.is_dir():
            raise FileNotFoundError(
                f"DECISION_RECORDS_MISSING: {DEFAULT_RECORDS_DIR} does not exist "
                "(the records are committed; their absence is drift)")
        paths.extend(sorted(DEFAULT_RECORDS_DIR.glob("*.json")))
    if not paths:
        raise FileNotFoundError(
            f"DECISION_RECORDS_MISSING: no decision records found under {DEFAULT_RECORDS_DIR}")
    return paths


def main(argv: list[str] | None) -> int:
    argv = list(sys.argv[1:] if argv is None else argv)
    try:
        paths = resolve_paths(argv)
    except FileNotFoundError as exc:
        print(f"check-decision-schema: {exc}", file=sys.stderr)
        return EXIT_FAIL
    try:
        validator = _validator()
    except MissingDependency as exc:
        print(f"check-decision-schema: SKIP — {exc}", file=sys.stderr)
        return EXIT_INFRA
    del validator  # validate_record rebuilds per record; the import check is the point here
    bad = 0
    for path in paths:
        try:
            errors = validate_record(path)
        except MissingDependency as exc:
            print(f"check-decision-schema: SKIP — {exc}", file=sys.stderr)
            return EXIT_INFRA
        except (OSError, json.JSONDecodeError) as exc:
            print(f"INVALID {path}: unreadable/unparsable: {exc}")
            bad += 1
            continue
        if errors:
            bad += 1
            print(f"INVALID {path}:")
            for err in errors:
                print(f"  {err}")
        else:
            print(f"VALID   {path}")
    if bad:
        print(f"check-decision-schema: {bad} of {len(paths)} record(s) invalid", file=sys.stderr)
        return EXIT_FAIL
    print(f"check-decision-schema: {len(paths)} record(s) valid")
    return EXIT_OK


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
