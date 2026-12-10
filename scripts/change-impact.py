#!/usr/bin/env python3
"""change-impact.py — when one variable changes, which claims are still true?

The premise this serves, stated the way it was actually meant: a kernel's obligations are proved
*for a set of named values*. Change a value — a stride, a plane count, a pool bound, a tile shape —
and the claims whose support domain mentions it are **stale**, mechanically, without anyone
remembering why. Change nothing they mention and they are untouched. Anything the tool cannot decide
is UNKNOWN and refuses to be read as "fine".

The data already existed. Every `kernels/<pkg>/contract.json` declares `support_domain.shapes[].constraints`
(a real change surface: `position_bytes`, `planes`, `page_positions`, `pool_max`, `position_max`, …),
its `obligations`, and a `kernel.symbol`. Every `certificates/manifest.json` records a claim per
obligation with a status. What was missing was three joins, and this is them:

    variable  ->  contracts that constrain it          (--vars, --changed)
    contract  ->  obligations and their claim status   (every report line)
    program   ->  the values a contract is checked at  (--program/--storage)

Three verdicts, no fourth:

    COMPATIBLE   the changed value satisfies every constraint that mentions it
    STALE        it violates one; the named obligations must be re-proved before the claim is reused
    UNKNOWN      the constraint is not a decidable comparison, or the value is not derivable

A tool that says COMPATIBLE when it cannot parse the constraint is worse than no tool, so every
UNKNOWN is loud and the exit code distinguishes it (0 all compatible, 1 any stale, 3 any unknown).

Usage
-----
  change-impact.py --vars
  change-impact.py --changed position_bytes=2048
  change-impact.py --program P.loom --storage S.loom        # actual values vs every contract
  change-impact.py --pkg kvstore-paged-f16                  # one package in full
  change-impact.py --selftest
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
KERNELS = ROOT / "kernels"

# Constraints that are bounds rather than equalities, with the direction they bound.
BOUNDS = {"pool_min": ">=", "pool_max": "<=", "position_max": "<=", "scale_max": "<=",
          "tokens_max": "<=", "blocks_max": "<=", "context_max": "<="}


def rel(path: Path) -> str:
    try:
        return str(path.relative_to(ROOT))
    except ValueError:
        return str(path)


def load_contracts(kernels: Path, only: str | None) -> tuple[list[dict], list[str]]:
    """Return (contracts, problems). A contract that is not a JSON object is a named problem."""
    out, problems = [], []
    for f in sorted(kernels.glob("*/contract.json")):
        pkg = f.parent.name
        if only and pkg != only:
            continue
        try:
            d = json.loads(f.read_text())
        except json.JSONDecodeError as exc:
            problems.append(f"{rel(f)}: not JSON ({exc})")
            continue
        if not isinstance(d, dict):
            problems.append(f"{rel(f)}: contains {type(d).__name__}, not a contract object "
                            f"(a template package must still be a valid contract)")
            continue
        out.append({"pkg": pkg, "path": f, "contract": d})
    return out, problems


def claims_of(pkg_dir: Path) -> dict[str, str]:
    """obligation/property -> claim status, from the package's certificate manifest."""
    m = pkg_dir / "certificates" / "manifest.json"
    if not m.exists():
        return {}
    try:
        d = json.loads(m.read_text())
    except json.JSONDecodeError:
        return {}
    out = {}
    for c in (d.get("claims") or []):
        if isinstance(c, dict) and "property" in c:
            out[c["property"]] = c.get("status", "?")
    return out


def shapes_of(contract: dict) -> list[dict]:
    sd = contract.get("support_domain") or {}
    return [s for s in (sd.get("shapes") or []) if isinstance(s, dict)]


def variable_surface(contracts: list[dict]) -> dict[str, dict[str, set]]:
    """variable -> {value: {packages}} over every declared shape."""
    surf: dict[str, dict[str, set]] = {}
    for c in contracts:
        for sh in shapes_of(c["contract"]):
            for k, v in (sh.get("constraints") or {}).items():
                surf.setdefault(k, {}).setdefault(str(v), set()).add(c["pkg"])
    return surf


def judge(name: str, value, constraint) -> tuple[str, str]:
    """Decide one (variable, new value, declared constraint). Returns (verdict, why)."""
    if constraint is None:
        return "UNKNOWN", "not declared in this shape"
    op = BOUNDS.get(name)
    if isinstance(constraint, (int, float)) and isinstance(value, (int, float)):
        if op is None:
            return ("COMPATIBLE", f"== {constraint}") if value == constraint else \
                   ("STALE", f"declared {constraint}, now {value}")
        ok = {">=": value >= constraint, "<=": value <= constraint}[op]
        return ("COMPATIBLE", f"{value} {op} {constraint}") if ok else \
               ("STALE", f"{value} violates {op} {constraint}")
    if isinstance(constraint, str) and isinstance(value, str):
        return ("COMPATIBLE", "same") if constraint == value else ("STALE", f"declared {constraint!r}")
    # non-numeric (an expression such as ceil((context+15)/16)): not decidable here
    return "UNKNOWN", f"constraint {constraint!r} is not a numeric comparison"


def cmd_vars(contracts: list[dict]) -> int:
    surf = variable_surface(contracts)
    print(f"  change surface: {len(surf)} variables over {len(contracts)} contracts\n")
    for k in sorted(surf):
        vals = surf[k]
        desc = ", ".join(f"{v} ({', '.join(sorted(p))})" for v, p in sorted(vals.items()))
        print(f"    {k:20s} {desc}")
    return 0


def cmd_changed(contracts: list[dict], name: str, value: str) -> int:
    try:
        value = int(value)
    except ValueError:
        pass
    rows, worst = [], 0
    for c in contracts:
        cont = c["contract"]
        status = claims_of(c["path"].parent)
        obligations = cont.get("obligations") or []
        for sh in shapes_of(cont):
            cons = (sh.get("constraints") or {})
            if name not in cons:
                continue
            verdict, why = judge(name, value, cons[name])
            worst = max(worst, {"COMPATIBLE": 0, "STALE": 1, "UNKNOWN": 3}[verdict])
            claims = ", ".join(f"{o}:{status.get(o, 'no claim')}" for o in obligations)
            rows.append((verdict, c["pkg"], sh.get("name", "?"), why, claims))
    if not rows:
        print(f"  {name}: declared by no contract — nothing to invalidate (and nothing to prove)")
        return 0
    print(f"  change {name} -> {value}\n")
    for verdict, pkg, shape, why, claims in sorted(rows):
        print(f"    {verdict:10s} {pkg:26s} {shape:22s} {why}")
        print(f"               obligations: {claims}")
    n = {v: sum(1 for r in rows if r[0] == v) for v in ("COMPATIBLE", "STALE", "UNKNOWN")}
    print(f"\n  {n['COMPATIBLE']} compatible, {n['STALE']} stale, {n['UNKNOWN']} unknown")
    return {0: 0, 1: 1, 3: 3}[worst]


def program_values(program: Path, storage: Path | None) -> dict:
    """The values a contract can be checked against, read from the artifact itself."""
    vals = {}
    if storage and storage.exists():
        m = re.search(r"kv_position_bytes\s*=\s*scalar\.constant\s+(\d+)", storage.read_text(errors="replace"))
        if m:
            vals["position_bytes"] = int(m.group(1))
    if program.exists():
        text = program.read_text(errors="replace")
        vals["_path"] = str(program)
        # plane count from the arena view: f8E4M3 for fp8, f16 otherwise
        vals["_fp8"] = "f8E4M3" in text
        m = re.search(r"(?:kernel|func)\.def[^\n]*@g_kv_offset8\b", text)
        vals["_has_kv_offset8"] = bool(m)
    return vals


def cmd_program(contracts: list[dict], program: Path, storage: Path | None) -> int:
    vals = program_values(program, storage)
    if "position_bytes" not in vals:
        print("  cannot derive position_bytes from the given program/storage — refusing to guess",
              file=sys.stderr)
        return 2
    print(f"  actual: position_bytes={vals['position_bytes']}  fp8={'yes' if vals.get('_fp8') else 'no'}  "
          f"kv_offset8={'yes' if vals.get('_has_kv_offset8') else 'no'}")
    worst = 0
    for c in contracts:
        cont = c["contract"]
        status = claims_of(c["path"].parent)
        for sh in shapes_of(cont):
            cons = sh.get("constraints") or {}
            if "position_bytes" not in cons:
                continue
            verdict, why = judge("position_bytes", vals["position_bytes"], cons["position_bytes"])
            if cons.get("fp8") is True and vals.get("_fp8") is False:
                verdict, why = "STALE", "shape is fp8-only; this program is not fp8"
            worst = max(worst, {"COMPATIBLE": 0, "STALE": 1, "UNKNOWN": 3}[verdict])
            note = "" if status else "  (no certificate manifest)"
            print(f"    {verdict:10s} {c['pkg']:26s} {why}{note}")
    print("\n  a STALE package is not wrong — it describes a different geometry. What it cannot do is "
          "lend its proof to this program.")
    return {0: 0, 1: 1, 3: 3}[worst]


def cmd_pkg(contracts: list[dict], pkg: str) -> int:
    for c in contracts:
        if c["pkg"] != pkg:
            continue
        cont, status = c["contract"], claims_of(c["path"].parent)
        k = cont.get("kernel") or {}
        print(f"  {pkg}\n    kernel: {k.get('symbol')}  target {k.get('target')}")
        print(f"    obligations: {cont.get('obligations')}")
        for o in cont.get("obligations") or []:
            print(f"      {o:26s} {status.get(o, 'NO CLAIM')}")
        for sh in shapes_of(cont):
            print(f"    shape {sh.get('name')}: {json.dumps(sh.get('constraints'))}")
        return 0
    print(f"  no such package: {pkg}", file=sys.stderr)
    return 2


SELFTEST = {
    "a.json": {"contract_id": "a", "kernel": {"symbol": "g_a"}, "obligations": ["bounds_in_allocation"],
               "support_domain": {"shapes": [{"name": "s", "constraints": {"position_bytes": 1024, "pool_max": 100}}]}},
    "b.json": {"contract_id": "b", "kernel": {"symbol": "g_b"}, "obligations": ["byte_range_valid"],
               "support_domain": {"shapes": [{"name": "s", "constraints": {"position_bytes": 2048, "blocks": "ceil(x)"}}]}},
}


def selftest() -> int:
    import tempfile
    d = Path(tempfile.mkdtemp(prefix="ci-selftest-")) / "kernels"
    checks = []
    for name, body in SELFTEST.items():
        p = d / name.split(".")[0]
        (p / "certificates").mkdir(parents=True)
        (p / "contract.json").write_text(json.dumps(body))
        (p / "certificates" / "manifest.json").write_text(json.dumps(
            {"claims": [{"property": body["obligations"][0], "status": "proved_symbolic"}]}))
    (d / "_template").mkdir()
    (d / "_template" / "contract.json").write_text("null")
    contracts, problems = load_contracts(d, None)
    checks.append(("null template is a named problem, not a contract", len(problems) == 1, problems))
    checks.append(("two real contracts load", len(contracts) == 2, len(contracts)))
    checks.append(("surface sees both stride values", len(variable_surface(contracts)["position_bytes"]) == 2, None))
    checks.append(("1024 is STALE against b", judge("position_bytes", 1024, 2048)[0] == "STALE", None))
    checks.append(("1024 is COMPATIBLE against a", judge("position_bytes", 1024, 1024)[0] == "COMPATIBLE", None))
    checks.append(("bound respected", judge("pool_max", 50, 100)[0] == "COMPATIBLE", None))
    checks.append(("bound violated", judge("pool_max", 200, 100)[0] == "STALE", None))
    checks.append(("expression is UNKNOWN", judge("blocks", 4, "ceil(x)")[0] == "UNKNOWN", None))
    checks.append(("missing constraint is UNKNOWN", judge("channels", 96, None)[0] == "UNKNOWN", None))
    bad = 0
    for name, ok, detail in checks:
        print(f"  {'PASS' if ok else 'FAIL'}  {name}" + ("" if ok or detail is None else f" -> {detail}"))
        bad += 0 if ok else 1
    print("  selftest:", "PASS" if bad == 0 else f"FAIL ({bad})")
    return 0 if bad == 0 else 1


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--kernels", default=str(KERNELS))
    ap.add_argument("--vars", action="store_true")
    ap.add_argument("--changed", metavar="NAME=VALUE")
    ap.add_argument("--program")
    ap.add_argument("--storage")
    ap.add_argument("--pkg")
    ap.add_argument("--selftest", action="store_true")
    a = ap.parse_args(argv)
    if a.selftest:
        return selftest()
    contracts, problems = load_contracts(Path(a.kernels), a.pkg)
    for p in problems:
        print(f"  PROBLEM {p}", file=sys.stderr)
    if not contracts:
        print("  no contracts found", file=sys.stderr)
        return 2
    if a.vars:
        return cmd_vars(contracts)
    if a.changed:
        name, _, value = a.changed.partition("=")
        return cmd_changed(contracts, name, value)
    if a.program:
        return cmd_program(contracts, Path(a.program), Path(a.storage) if a.storage else None)
    if a.pkg:
        return cmd_pkg(contracts, a.pkg)
    ap.print_help()
    return 2


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
