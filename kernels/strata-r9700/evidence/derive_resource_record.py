#!/usr/bin/env python3
"""Derive the package-level resource record from the gfx1201 kernel inventory.

Input : gfx1201-kernel-inventory.json (the RE-lane dump of the shipped code
        object's .note metadata; see source-manifest.json for its hash chain)
Output: resource-record-summary.json  (maxima + distribution over all
        kernel entries; consumed by WaveTheorem.Campaign.StrataR9700 and
        cited in README.md)

Run from anywhere:
    python3 derive_resource_record.py <inventory.json> [out.json]

Both input hashes are pinned below: a changed inventory, or an inventory
whose embedded code_object_sha256 no longer matches the shipped object, is a
different record, and this script refuses it with a named error instead of
writing a plausible summary from the wrong input.

Recorded field paths (per kernel entry):
    registers.sgpr, registers.vgpr, shared_bytes, private_bytes
    demangled_name  (the human-readable kernel name)
`registers.agpr` and `registers.physical` are null in every entry: the
inventory carries no AGPR or physical-register counts, so the record says
nothing about the AGPR file (on RDNA4 the VGPR and AGPR files are distinct).
"""

import hashlib
import json
import sys

INVENTORY_SHA256 = "0225b6af22e05aad3b85bc79c05b722156e4c482765e8e2b03dfe13e69e5cd3b"
CODE_OBJECT_SHA256 = "63b8bf45b3014753a0c8bb19cbebcc7e4377427946ac402339f93f3e57b9c247"
FIELDS = ("sgpr", "vgpr", "shared_bytes", "private_bytes")


def fail(msg: str) -> None:
    print(f"ERROR: {msg}", file=sys.stderr)
    sys.exit(1)


def main() -> None:
    if len(sys.argv) < 2:
        fail("usage: derive_resource_record.py <inventory.json> [out.json]")
    inv_path = sys.argv[1]
    out_path = sys.argv[2] if len(sys.argv) > 2 else "resource-record-summary.json"

    raw = open(inv_path, "rb").read()
    sha = hashlib.sha256(raw).hexdigest()
    if sha != INVENTORY_SHA256:
        fail(f"inventory sha256 mismatch: got {sha}, pinned {INVENTORY_SHA256}")

    inv = json.loads(raw)
    if inv.get("code_object_sha256") != CODE_OBJECT_SHA256:
        fail("embedded code_object_sha256 does not match the pinned code object")

    kernels = inv["kernels"]
    if not kernels:
        fail("inventory has no kernels")
    for k in kernels:
        for f in ("sgpr", "vgpr"):
            v = k.get("registers", {}).get(f)
            if not isinstance(v, int) or v < 0:
                fail(f"kernel {k.get('demangled_name')}: registers.{f} = {v!r} is not a non-negative int")
        for f in ("shared_bytes", "private_bytes"):
            v = k.get(f)
            if not isinstance(v, int) or v < 0:
                fail(f"kernel {k.get('demangled_name')}: {f} = {v!r} is not a non-negative int")
        if not k.get("demangled_name") and not k.get("mangled"):
            fail("kernel entry without a demangled_name or mangled name")

    # Nine entries (anonymous-namespace `ink::_GLOBAL__N_1` symbols) carry
    # demangled_name = null; the mangled name is the identity for those.
    names = {k.get("demangled_name") or k.get("mangled") for k in kernels}
    counts = {f: [] for f in FIELDS}
    for k in kernels:
        counts["sgpr"].append(k["registers"]["sgpr"])
        counts["vgpr"].append(k["registers"]["vgpr"])
        counts["shared_bytes"].append(k["shared_bytes"])
        counts["private_bytes"].append(k["private_bytes"])

    def dist(vals):
        v = sorted(vals)
        n = len(v)

        def q(p):  # rank-based percentile
            return v[min(n - 1, int(round(p / 100.0 * (n - 1))))]

        return {
            "min": v[0], "max": v[-1], "median": q(50),
            "p90": q(90), "p95": q(95), "p99": q(99),
            "zero_count": sum(1 for x in v if x == 0),
            "above_128": sum(1 for x in v if x > 128),
            "above_224": sum(1 for x in v if x > 224),
            "at_256": sum(1 for x in v if x == 256),
        }

    summary = {
        "derived_utc": "2026-11-28",
        "code_object": {
            "file": "evidence/strata-inkling-0.1.70-gfx1201.co",
            "sha256": CODE_OBJECT_SHA256,
            "note": "the record is bound to the object this inventory was dumped from",
        },
        "inventory_sha256": INVENTORY_SHA256,
        "target": inv.get("target"),
        "kernel_count": len(kernels),
        "distinct_name_count": len(names),
        "per_field": {f: dist(counts[f]) for f in FIELDS},
        "not_recorded": {
            "registers.agpr": "null in every entry; no AGPR figure in the record",
            "registers.physical": "null in every entry; no physical-register figure",
        },
        "evidence_class": (
            "TESTED_EMPIRICAL: compiler metadata read from the shipped code "
            "object's .note section. This is the compiler's claim about its "
            "own code, not a device measurement; no occupancy claim in the "
            "package or the Lean module is stronger than that."
        ),
    }
    with open(out_path, "w") as f:
        json.dump(summary, f, indent=1)
        f.write("\n")
    print(f"wrote {out_path}: {len(kernels)} kernels, "
          f"vgpr max {summary['per_field']['vgpr']['max']}, "
          f"shared max {summary['per_field']['shared_bytes']['max']}")


if __name__ == "__main__":
    main()
