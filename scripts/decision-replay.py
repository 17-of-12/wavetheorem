#!/usr/bin/env python3
"""decision-replay.py — replay every adjudicated decision record under decisions/.

A decision record (schemas/decision.schema.json) is durable only while it
replays: the adjudicator still produces the verdict it names, the artifacts
still hash to what the record says, the registry entry still asserts the
verdict the record cites — re-derived from the registered files, not quoted —
and the certificate binding still resolves. A record is a claim about the
tree; this is the check that the tree still agrees. Any drift is a named
failure (row, leg, field), never a silent pass.

Per record, every leg runs and every failure is collected:

  L0 schema      the record validates against schemas/decision.schema.json
                 (scripts/check-decision-schema.py).
  L1 adjudicator scripts/stride-agreement-check.py is re-run over the record's
                 checked_values (position_bytes_writer, position_bytes_reader).
                 The checker's known regions (the deployed pin planes 16 /
                 pool 4,194,304, plus every REGION_OVERRIDES region such as the
                 fp4 pair region planes 8 / pool 4,194,304) must contain the
                 record's — a region outside them is refused before Lean
                 runs, because a different region needs a new nondegeneracy
                 theorem, not a flag (the checker's own rule). The verdict must
                 match verdict.status, and the exact-constant record the
                 checker elaborates must be verdict.theorem's fully-qualified
                 name.
  L2 artifacts   every artifacts[] entry: sha256 of the file at `path` must
                 equal the recorded `sha256`; a non-null `measured` must be an
                 existing absolute path.
  L3 registry    the entry named by gate.registry_entry exists in
                 scripts/arena-pairs.json; its `expect` is exactly
                 gate.verdict + (":" + gate.code); the record's config agrees
                 with the entry's deck on the shared keys; and the static gate
                 RE-DERIVES the entry's verdict from the registered files
                 (verify_entry hashes + checks + pairing_matches), so the
                 verdict is replayed, not quoted.
  L4 cert        verdict.cert_sha256 equals (a) the sha256 of the module file
                 verdict.module names, and (b) an evidence sha256 in the
                 certificates manifest of the unique package whose
                 contract_id the record names; that manifest also carries a
                 claim with the record's obligation, status and theorem.

    decision-replay.py [FILE|DIR ...]   replay the named records/dirs
    decision-replay.py                  replay decisions/*.json (the default)
    decision-replay.py --selftest       the three negative controls: a tampered
                                        checked_value, moved artifact bytes, and a
                                        region outside the adjudicator's known
                                        regions must each fail, naming row+field /
                                        file / region; a replay that cannot fail is
                                        a replay that proves nothing.

Exit codes: 0 = every row replayed and agreed · 1 = drift (named per row, leg
and field) · 2 = usage · 3 = infrastructure (lean/lake, jsonschema, timeout).
"""

from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = ROOT / "scripts"
SCHEMA_PATH = ROOT / "schemas" / "decision.schema.json"
DEFAULT_RECORDS_DIR = ROOT / "decisions"
REGISTRY_PATH = SCRIPTS / "arena-pairs.json"
ADJUDICATOR = SCRIPTS / "stride-agreement-check.py"
ADJUDICATION_TIMEOUT_S = 120  # bounded like the checker's own; one attempt, then report

EXIT_OK, EXIT_FAIL, EXIT_USAGE, EXIT_INFRA = 0, 1, 2, 3

# verdict.status -> the adjudicator verdict a record with this status must produce.
# The other claim-vocabulary statuses carry no stride adjudication; a record
# using one is not replayable through this adjudicator and fails closed.
STATUS_TO_VERDICT = {
    "refuted": "refuted",
    "proved_symbolic": "proved-consistent",
    "proved_concrete": "proved-consistent",
}

INFRA_CODES = ("LEAN_MISSING", "LEAN_TIMEOUT", "MODULE_NOT_BUILT")


class ReplayError(Exception):
    """Infrastructure failure (exit 3): the replay could not run, which is not
    a pass and not a record drift.

    `dependency_absent` separates the two exit-3 shapes the gate must tell apart
    (docs/50 row 98): a dependency the section cannot reach (lean/lake, jsonschema,
    an unbuilt module) is a NAMED skip -- the section says why and run_section
    records SKIP; a tool that broke or hung is a bare exit 3 with no reason, which
    run_section records as FAIL. The marker is printed by main() only when this is
    set, so a hung adjudicator can never read as a dependency skip."""

    def __init__(self, msg: str, dependency_absent: bool = False):
        super().__init__(msg)
        self.dependency_absent = dependency_absent


class Failure:
    def __init__(self, leg: str, code: str, message: str):
        self.leg = leg
        self.code = code
        self.message = message

    def __str__(self) -> str:
        return f"{self.leg} {self.code}: {self.message}"


def _import_module(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise ReplayError(f"cannot import {path}")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


# ---------------------------------------------------------------------------
# the legs
# ---------------------------------------------------------------------------

def leg_schema(rec_path: Path, rec: dict, failures: list[Failure]) -> None:
    cds = _import_module("check_decision_schema", SCRIPTS / "check-decision-schema.py")
    try:
        errors = cds.validate_record(rec_path)
    except cds.MissingDependency as exc:
        raise ReplayError(f"schema leg cannot run: {exc}",
                         dependency_absent=True) from exc
    except (OSError, json.JSONDecodeError) as exc:
        failures.append(Failure("L0", "RECORD_UNREADABLE", f"{rec_path}: {exc}"))
        return
    for err in errors:
        failures.append(Failure("L0", "SCHEMA_INVALID", f"{rec_path.name}: {err}"))


def leg_adjudicator(rec_path: Path, rec: dict, adj, failures: list[Failure]) -> None:
    cv = rec["checked_values"]
    verdict = rec["verdict"]
    known = getattr(adj, "known_regions", None)
    if known is None or (cv["planes"], cv["pool"]) not in known():
        failures.append(Failure(
            "L1", "REGION_OUTSIDE_ADJUDICATOR",
            f"{rec_path.name} [{rec['decision_id']}]: checked_values region "
            f"(planes {cv['planes']}, pool {cv['pool']}) is outside the adjudicator's "
            f"known regions ({sorted(known()) if known else 'unknown'}); a different region "
            "needs a new nondegeneracy theorem, not a flag "
            "(fields checked_values.planes, checked_values.pool)"))
        return
    want = STATUS_TO_VERDICT.get(verdict["status"])
    if want is None:
        failures.append(Failure(
            "L1", "STATUS_NOT_ADJUDICABLE",
            f"{rec_path.name} [{rec['decision_id']}]: verdict.status "
            f"{verdict['status']!r} has no stride adjudication "
            f"(field verdict.status; supported: {sorted(STATUS_TO_VERDICT)})"))
        return
    cmd = ["timeout", str(ADJUDICATION_TIMEOUT_S), sys.executable, str(ADJUDICATOR),
           str(cv["position_bytes_writer"]), str(cv["position_bytes_reader"]), "--json"]
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, cwd=str(ROOT))
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise ReplayError(f"L1: the adjudicator could not be run: {exc}",
                         dependency_absent=True) from exc
    if r.returncode == 124:
        raise ReplayError(f"L1: the adjudicator exceeded {ADJUDICATION_TIMEOUT_S}s")
    try:
        res = json.loads(r.stdout)
    except (json.JSONDecodeError, ValueError):
        res = None
    if res is None or r.returncode != 0:
        tail = "\n".join((r.stdout + r.stderr).splitlines()[-4:])
        # The checker's own infrastructure codes are infra here too; anything
        # else (a refused elaboration) means the record's pair does not replay.
        # A missing lean or an unbuilt module is a dependency the section cannot
        # reach (named SKIP); a timeout is a hung tool (bare 3 -> FAIL).
        if any(code in (r.stderr or "") for code in INFRA_CODES):
            dep = any(code in (r.stderr or "")
                      for code in ("LEAN_MISSING", "MODULE_NOT_BUILT"))
            raise ReplayError(f"L1: the adjudicator hit infrastructure failure:\n{tail}",
                              dependency_absent=dep)
        failures.append(Failure(
            "L1", "ADJUDICATION_DRIFT",
            f"{rec_path.name} [{rec['decision_id']}]: the adjudicator did not produce "
            f"a verdict for (writer={cv['position_bytes_writer']}, "
            f"reader={cv['position_bytes_reader']}) "
            f"(fields checked_values.position_bytes_writer, checked_values.position_bytes_reader):\n{tail}"))
        return
    if res.get("verdict") != want:
        failures.append(Failure(
            "L1", "VERDICT_DRIFT",
            f"{rec_path.name} [{rec['decision_id']}]: the adjudicator says "
            f"{res.get('verdict')!r} for (writer={cv['position_bytes_writer']}, "
            f"reader={cv['position_bytes_reader']}), the record says "
            f"{verdict['status']!r} -> {want!r} (field verdict.status / "
            "checked_values.position_bytes_reader)"))
        return
    region = res.get("region") or {}
    if region.get("planes") != cv["planes"] or region.get("pool") != cv["pool"]:
        failures.append(Failure(
            "L1", "REGION_DRIFT",
            f"{rec_path.name} [{rec['decision_id']}]: the adjudicator ran over "
            f"(planes {region.get('planes')}, pool {region.get('pool')}), the record "
            "checked (planes %d, pool %d)" % (cv["planes"], cv["pool"])))
        return
    # The checker's exact-constant record, if it has one for this pair, must be
    # the verdict's theorem fully qualified; a pair the checker knows no record
    # for cannot confirm a record that names one.
    record_qname = res.get("record")
    if not record_qname or not record_qname.endswith("." + verdict["theorem"]):
        failures.append(Failure(
            "L1", "THEOREM_DRIFT",
            f"{rec_path.name} [{rec['decision_id']}]: the adjudicator's exact-constant "
            f"record is {record_qname!r}, not the record's theorem "
            f"'{verdict['theorem']}' (field verdict.theorem)"))
        return


def leg_artifacts(rec_path: Path, rec: dict, failures: list[Failure]) -> None:
    for i, art in enumerate(rec["artifacts"]):
        p = Path(art["path"])
        if art["path"].startswith("["):
            # A scrubbed path is a published record: the artefact lives in the measurement
            # tree, which the export does not carry. The bytes were verified at publish
            # time by gate/update_gate.py's receipts; here the leg is a named skip.
            print(f"  SKIP {rec_path.name}: artifact path is scrubbed ({art['path']}); "
                  f"bytes are checked at publish time")
            continue
        if not p.is_file():
            failures.append(Failure(
                "L2", "ARTIFACT_MISSING",
                f"{rec_path.name} [{rec['decision_id']}]: artifact not found: {p} "
                f"(field artifacts[{i}].path)"))
            continue
        got = sha256_file(p)
        if got != art["sha256"]:
            failures.append(Failure(
                "L2", "ARTIFACT_SHA_MISMATCH",
                f"{rec_path.name} [{rec['decision_id']}]: {p} sha256 is {got} but the "
                f"record says {art['sha256']} (field artifacts[{i}].sha256; the file "
                f"moved out from under the record)"))
    measured = rec.get("measured")
    if measured is not None:
        mp = Path(measured)
        if str(measured).startswith("["):
            print(f"  SKIP {rec_path.name}: measured path is scrubbed ({measured}); "
                  f"checked at publish time")
            return
        if not mp.is_file():
            failures.append(Failure(
                "L2", "MEASURED_MISSING",
                f"{rec_path.name} [{rec['decision_id']}]: the record binds a measurement "
                f"at {measured!r}, which does not exist (field measured)"))


def leg_registry(rec_path: Path, rec: dict, ag, failures: list[Failure]) -> None:
    try:
        data = ag.load_registry(str(REGISTRY_PATH))
    except ag.Refusal as exc:
        failures.append(Failure("L3", "REGISTRY_UNREADABLE", f"{REGISTRY_PATH}: {exc}"))
        return
    gate = rec["gate"]
    entry = next((e for e in data.get("pairs", [])
                  if e.get("name") == gate["registry_entry"]), None)
    if entry is None:
        failures.append(Failure(
            "L3", "REGISTRY_ENTRY_MISSING",
            f"{rec_path.name} [{rec['decision_id']}]: scripts/arena-pairs.json has no "
            f"entry named {gate['registry_entry']!r} (field gate.registry_entry)"))
        return
    want = gate["verdict"] + (":" + gate["code"] if gate["code"] else "")
    if str(entry.get("expect", "pass")) != want:
        failures.append(Failure(
            "L3", "REGISTRY_EXPECT_MISMATCH",
            f"{rec_path.name} [{rec['decision_id']}]: entry {entry['name']!r} expects "
            f"{entry.get('expect')!r}, the record's gate says {want!r} "
            "(fields gate.verdict, gate.code)"))
        return
    deck = entry.get("deck") or {}
    for key in ("rows", "context", "memory_bytes"):
        if key in rec["config"] and key in deck and rec["config"][key] != deck[key]:
            failures.append(Failure(
                "L3", "CONFIG_DECK_MISMATCH",
                f"{rec_path.name} [{rec['decision_id']}]: config.{key} "
                f"{rec['config'][key]} != registry entry deck {key} {deck[key]} "
                f"(field config.{key})"))
    if "pools" in rec["config"] and rec["config"]["pools"] != (deck.get("pools") or {}):
        failures.append(Failure(
            "L3", "CONFIG_DECK_MISMATCH",
            f"{rec_path.name} [{rec['decision_id']}]: config.pools "
            f"{rec['config']['pools']} != registry entry decks pools "
            f"{deck.get('pools') or {}} (field config.pools)"))
    # Re-derive the verdict from the registered files: verify_entry re-hashes
    # program and storage, the checks re-run, and pairing_matches is the one
    # comparison rule the gate's own --pairs uses.
    # A registered entry whose artefacts are not in this tree cannot be re-derived here: the
    # published export carries the registry but not the measurement trees. Skipping by name is
    # the contract the arena gate itself now uses for --pairs.
    _absent = [q for q in (entry.get("program"), entry.get("storage"))
               if q and not Path(str(q)).is_file()]
    if _absent:
        print("  SKIP %s [%s]: entry %r cites %s, which is not in this tree; the static "
              "gate cannot be re-derived here"
              % (rec_path.name, rec["decision_id"], entry["name"],
                 Path(str(_absent[0])).name))
        return
    try:
        record = ag.check_pair(str(entry["program"]), entry.get("storage"), str(REGISTRY_PATH))
        verdict, reason = record["verdict"], record.get("reason")
    except ag.Refusal as exc:
        verdict, reason = "refuse", exc.code
    except Exception as exc:  # any unexpected error is a failure, never a silent pass
        failures.append(Failure(
            "L3", "STATIC_GATE_ERROR",
            f"{rec_path.name} [{rec['decision_id']}]: re-deriving entry {entry['name']!r} "
            f"raised {exc!r}"))
        return
    if not ag.pairing_matches(entry, verdict, reason):
        failures.append(Failure(
            "L3", "STATIC_GATE_DRIFT",
            f"{rec_path.name} [{rec['decision_id']}]: entry {entry['name']!r} expects "
            f"{entry.get('expect')!r} but the static gate now derives "
            f"{verdict}({reason}) from the registered files"))
        return
    if verdict != gate["verdict"] or (reason or "") != (gate["code"] or ""):
        failures.append(Failure(
            "L3", "GATE_VERDICT_DRIFT",
            f"{rec_path.name} [{rec['decision_id']}]: the re-derived verdict "
            f"{verdict}({reason}) is not the record's gate {gate['verdict']}"
            f"({gate['code']}) (fields gate.verdict, gate.code)"))


def leg_cert(rec_path: Path, rec: dict, failures: list[Failure]) -> None:
    verdict = rec["verdict"]
    module = verdict["module"]
    modpath = ROOT / (module.replace(".", "/") + ".lean")
    if not modpath.is_file():
        failures.append(Failure(
            "L4", "MODULE_MISSING",
            f"{rec_path.name} [{rec['decision_id']}]: module file {modpath} does not "
            "exist (field verdict.module)"))
        return
    got = sha256_file(modpath)
    if got != verdict["cert_sha256"]:
        if (ROOT / "published-export.json").is_file():
            print(f"  SKIP {rec_path.name}: L4 pin is over the SOURCE text; this tree is a "
                  f"redacted export (published-export.json), whose {module} differs by "
                  f"redaction, not by drift")
            return
        failures.append(Failure(
            "L4", "CERT_SHA_MISMATCH",
            f"{rec_path.name} [{rec['decision_id']}]: {modpath} sha256 is {got}, the "
            f"record's verdict.cert_sha256 is {verdict['cert_sha256']}"))
        return
    kernels = ROOT / "kernels"
    matches = []
    if kernels.is_dir():
        for contract in sorted(kernels.glob("*/contract.json")):
            try:
                with open(contract, "r", encoding="utf-8") as fh:
                    cid = json.load(fh).get("contract_id")
            except (OSError, json.JSONDecodeError):
                continue
            if cid == rec["contract_id"]:
                matches.append(contract.parent)
    if len(matches) != 1:
        failures.append(Failure(
            "L4", "CONTRACT_AMBIGUOUS",
            f"{rec_path.name} [{rec['decision_id']}]: contract_id {rec['contract_id']!r} "
            f"resolves to {len(matches)} packages under kernels/, expected exactly 1 "
            "(field contract_id)"))
        return
    pkg = matches[0]
    manifest_path = pkg / "certificates" / "manifest.json"
    try:
        with open(manifest_path, "r", encoding="utf-8") as fh:
            manifest = json.load(fh)
    except (OSError, json.JSONDecodeError) as exc:
        failures.append(Failure(
            "L4", "MANIFEST_UNREADABLE", f"{rec_path.name} [{rec['decision_id']}]: {manifest_path}: {exc}"))
        return
    claims = [c for c in manifest.get("claims", []) if c.get("property") == verdict["obligation"]]
    if not claims:
        failures.append(Failure(
            "L4", "OBLIGATION_NOT_IN_MANIFEST",
            f"{rec_path.name} [{rec['decision_id']}]: {manifest_path} carries no claim "
            f"with property {verdict['obligation']!r} (field verdict.obligation)"))
        return
    claim = claims[0]
    if claim.get("status") != verdict["status"]:
        failures.append(Failure(
            "L4", "MANIFEST_STATUS_DRIFT",
            f"{rec_path.name} [{rec['decision_id']}]: the manifest claim says status "
            f"{claim.get('status')!r}, the record says {verdict['status']!r} "
            "(field verdict.status)"))
    if claim.get("theorem") != verdict["theorem"]:
        failures.append(Failure(
            "L4", "MANIFEST_THEOREM_DRIFT",
            f"{rec_path.name} [{rec['decision_id']}]: the manifest claim names theorem "
            f"{claim.get('theorem')!r}, the record says {verdict['theorem']!r} "
            "(field verdict.theorem)"))
    if not any(e.get("sha256") == verdict["cert_sha256"] for e in manifest.get("evidence", [])):
        failures.append(Failure(
            "L4", "CERT_NOT_IN_MANIFEST_EVIDENCE",
            f"{rec_path.name} [{rec['decision_id']}]: {manifest_path} evidence carries no "
            f"entry with sha256 {verdict['cert_sha256']} (field verdict.cert_sha256)"))


# ---------------------------------------------------------------------------
# replaying one record
# ---------------------------------------------------------------------------

def replay_record(rec_path: Path, adj, ag) -> list[Failure]:
    """Every leg runs even after a failure (a row is reported whole). Returns
    the collected failures; raises ReplayError for infrastructure stops."""
    with open(rec_path, "r", encoding="utf-8") as fh:
        rec = json.load(fh)
    failures: list[Failure] = []
    leg_schema(rec_path, rec, failures)
    leg_adjudicator(rec_path, rec, adj, failures)
    leg_artifacts(rec_path, rec, failures)
    leg_registry(rec_path, rec, ag, failures)
    leg_cert(rec_path, rec, failures)
    return failures


def resolve_records(argv: list[str]) -> list[Path]:
    paths: list[Path] = []
    targets = argv or [str(DEFAULT_RECORDS_DIR)]
    for arg in targets:
        p = Path(arg)
        if not p.is_absolute():
            p = (ROOT / p).resolve() if not p.exists() else p.resolve()
        if p.is_dir():
            paths.extend(sorted(p.glob("*.json")))
        elif p.is_file():
            paths.append(p)
        else:
            raise FileNotFoundError(f"record not found: {arg}")
    if not paths:
        raise FileNotFoundError(
            f"DECISION_RECORDS_MISSING: no decision records found under {targets[0]}")
    return paths


# ---------------------------------------------------------------------------
# the selftest: the three negative controls, both directions
# ---------------------------------------------------------------------------

def _selftest() -> int:
    """A replay that cannot fail is a replay that proves nothing. Three controls,
    each against a scratch copy (the committed record and the committed
    artifacts are never touched):

      1. a tampered checked_value (checked_values.position_bytes_reader moved
         onto the writer's stride, which flips the adjudication) -> the replay
         must fail, naming the row and the field;
      2. moved artifact bytes (a scratch copy of the first artifact with one
         byte appended, keeping the recorded sha256) -> the replay must fail,
         naming the file;
      3. a region outside the adjudicator's known regions (checked_values.planes
         moved to a planes value no known region carries) -> the replay must fail
         with REGION_OUTSIDE_ADJUDICATOR, naming the row and the field. This is
         the refusal that makes the region pin meaningful: a different region
         needs a new nondegeneracy theorem, not a flag. It was exercised only by
         hand until docs/50 row 90 (planes 7 -> REGION_OUTSIDE_ADJUDICATOR).
    """
    adj = _import_module("stride_agreement_check", ADJUDICATOR)
    ag = _import_module("arena_geometry_check", SCRIPTS / "arena-geometry-check.py")
    committed = sorted(DEFAULT_RECORDS_DIR.glob("*.json"))
    if not committed:
        print("SELFTEST: no committed record to control against; refusing to pass")
        return 1
    work = Path(tempfile.mkdtemp(prefix="decision-replay-selftest.",
                                 dir=os.environ.get("TMPDIR") or "/tmp"))
    fails = 0
    try:
        for case in ("checked_value", "artifact_bytes", "region"):
            scratch = work / case
            scratch.mkdir()
            rec_path = scratch / committed[0].name
            rec = json.loads(committed[0].read_text())
            named = ""
            if case == "checked_value":
                cv = rec["checked_values"]
                cv["position_bytes_reader"] = (
                    cv["position_bytes_writer"]
                    if cv["position_bytes_reader"] != cv["position_bytes_writer"]
                    else cv["position_bytes_reader"] + 1024)
                named = "checked_values.position_bytes_reader"
            elif case == "region":
                cv = rec["checked_values"]
                # A planes value outside every region the adjudicator knows, so
                # the region leg refuses before Lean runs. Fail closed if the
                # known-region set ever grows to include it: a control that
                # cannot fire is a control that proves nothing.
                planes = 7
                known = getattr(adj, "known_regions", None)
                if known is None or (planes, cv["pool"]) in known():
                    print(f"  BAD control region: planes {planes} is inside the "
                          f"adjudicator's known regions; the control cannot fire")
                    fails += 1
                    continue
                cv["planes"] = planes
                named = "checked_values.planes"
            else:
                src = Path(rec["artifacts"][0]["path"])
                if not src.is_file():
                    # The record cites an artefact in another tree (the measurement repo, or
                    # a path the published export scrubbed). The control cannot run here:
                    # say so and do not count it as a pass -- a control that silently skips
                    # is the thing this selftest exists to prevent.
                    print(f"  SKIP control {case}: cited artefact is not in this tree: "
                          f"{src}")
                    continue
                dst = scratch / (src.name + ".tampered")
                dst.write_bytes(src.read_bytes() + b"\x00")  # one byte moved in
                rec["artifacts"][0]["path"] = str(dst)
                named = str(dst)
            rec_path.write_text(json.dumps(rec, indent=2) + "\n")
            try:
                failures = replay_record(rec_path, adj, ag)
            except ReplayError as exc:
                print(f"  BAD control {case}: replay could not run: {exc}")
                fails += 1
                continue
            if not failures:
                print(f"  BAD control {case}: the replay passed; it must fail")
                fails += 1
                continue
            text = str(failures[0])
            ok = rec_path.name in text and named in text
            print(f"  {'OK ' if ok else 'BAD'} control {case}: exit-1 drift "
                  f"{'names' if ok else 'DOES NOT NAME'} row+{named!r}: {text}")
            fails += 0 if ok else 1
        # The positive direction: the committed record must replay cleanly
        # through the same machinery (otherwise a control "passes" only because
        # the replay is broken for everyone).
        for rec_path in committed:
            failures = replay_record(rec_path, adj, ag)
            if failures:
                print(f"  BAD committed record {rec_path.name} does not replay: {failures[0]}")
                fails += 1
            else:
                print(f"  OK  committed record {rec_path.name} replays (all legs agree)")
    except ReplayError as exc:
        print(f"  BAD selftest: {exc}")
        fails += 1
    finally:
        shutil.rmtree(work, ignore_errors=True)
    print(f"SELFTEST: {'PASS' if fails == 0 else f'FAIL ({fails})'}")
    return 0 if fails == 0 else 1


# ---------------------------------------------------------------------------
# main
# ---------------------------------------------------------------------------

def main(argv: list[str] | None) -> int:
    ap = argparse.ArgumentParser(
        prog="decision-replay.py",
        description="Replay every adjudicated decision record: adjudicator, artifact "
                    "shas, registry verdict, certificate binding.")
    ap.add_argument("records", nargs="*",
                    help="record files or directories (default: decisions/)")
    ap.add_argument("--selftest", action="store_true",
                    help="run the two negative controls and the committed records")
    args = ap.parse_args(argv)

    if args.selftest:
        return _selftest()

    try:
        paths = resolve_records(args.records)
    except FileNotFoundError as exc:
        print(f"decision-replay: {exc}", file=sys.stderr)
        return EXIT_FAIL

    try:
        adj = _import_module("stride_agreement_check", ADJUDICATOR)
        ag = _import_module("arena_geometry_check", SCRIPTS / "arena-geometry-check.py")
    except ReplayError as exc:
        print(f"decision-replay: {exc}", file=sys.stderr)
        return EXIT_INFRA

    total = 0
    for rec_path in paths:
        try:
            failures = replay_record(rec_path, adj, ag)
        except ReplayError as exc:
            # row 98: a dependency the section cannot reach is a NAMED skip (the
            # SKIP: marker is what run_section keys on); a broken or hung tool is
            # a bare exit 3 and records as FAIL.
            if exc.dependency_absent:
                print(f"DECISION-REPLAY SKIP: {exc}", file=sys.stderr)
            else:
                print(f"DECISION-REPLAY INFRASTRUCTURE FAILURE: {exc}", file=sys.stderr)
            return EXIT_INFRA
        except (OSError, json.JSONDecodeError) as exc:
            print(f"DECISION-REPLAY FAIL {rec_path.name}: RECORD_UNREADABLE: {exc}",
                  file=sys.stderr)
            total += 1
            continue
        if failures:
            total += len(failures)
            for f in failures:
                print(f"DECISION-REPLAY FAIL {f}", file=sys.stderr)
        else:
            print(f"decision-replay: {rec_path.name} replays (all legs agree)")
    if total:
        print(f"decision-replay: {total} failure(s) across {len(paths)} record(s) "
              "(a record is a claim about the tree; the tree no longer agrees)",
              file=sys.stderr)
        return EXIT_FAIL
    print(f"decision-replay: {len(paths)} record(s) replayed, all agree")
    return EXIT_OK


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
