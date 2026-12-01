#!/usr/bin/env python3
"""storage-geometry.py — answer "what does this package declare for its cache
geometry?" from a package's program/storage.loom, without grepping C and Loom
by hand (missing tooling, fp8 issue lane; the 2048-vs-1024 B/position question
that cost the fp8 issue draft manual greps).

Per cache region it prints: block size (positions per page), plane count,
plane stride (bytes per position per plane), block_bytes, the derived
bytes-per-position (per plane and across all planes), the derived page bytes,
and the derived pool footprint for a supplied context length and session count.
It also prints the geometry record's slot layout (which slot is which, from
the SSA names the program itself stores) and asserts internal consistency —
block_bytes == block_size x stride / planes (stride = position_bytes x planes,
i.e. block_bytes == block_size x position_bytes) — with a named refusal when
it is not.

Named refusals (exit 1):
  SOURCE_UNREADABLE         the input file cannot be read
  NOT_A_STORAGE_PROGRAM     no public storage entry point found
  GEOMETRY_RECORD_NOT_FOUND no geometry record (Nxi64 view over the geometry
                            buffer with view.store slots) found
  UNPARSEABLE_IR            the record is present but a line it needs does not
                            parse (a renamed op or a re-shaped record)
  INCONSISTENT_GEOMETRY     a derivable consistency relation fails; the
                            expected and actual values are printed
  [gpu-host]_UNREADABLE         (--selftest only) a package's storage.loom could
                            not be read from its local copy or from [gpu-host]

Usage:
  storage-geometry.py STORAGE.loom [--context N] [--sessions N] [--json]
  storage-geometry.py --selftest

--selftest uses the two real packages — the F16 published package
(Inkling-2-Mini, 2048 B/position) and the fp8 fork (Inkling-2-Mini-fp8kv,
1024 B/position) — from tmp/storage-geometry/ when a local copy exists, else
read-only from /opt/loom on [gpu-host] over ssh (bounded), and asserts the two
bytes-per-position values. A deliberately inconsistent geometry (block_bytes
mutated in a copy of the published source) must be refused with
INCONSISTENT_GEOMETRY, and a source with the record's stores removed must be
refused with GEOMETRY_RECORD_NOT_FOUND. Exit 0 = all assertions passed.

No network outside the bounded read-only [gpu-host] read in --selftest. No `find /`.
"""
import argparse
import hashlib
import json
import math
import os
import re
import subprocess
import sys
import tempfile

# The 13-slot main geometry record and the 5-slot draft region: the stored
# SSA names are what the program itself calls the values; the notes are this
# tool's reading of them (slots 8 and 9 are unnamed constants in the program).
MAIN_SLOT_NOTES = {
    0: "block size: positions per page",
    1: "page-map table origin (named %map_origin)",
    2: "drafter carry stride (0 when not drafting)",
    3: "drafter feedback split stride (0/4 when not drafting)",
    4: "recurrent-state origin within the row",
    5: "row stride (private per-session region)",
    6: "recurrent bytes per slot",
    7: "slot count (rows, doubled+pins when pinned)",
    8: "constant, semantics not documented in storage.loom",
    9: "constant, semantics not documented in storage.loom",
    10: "plane count (K and V per attention layer)",
    11: "plane bytes: pool x position bytes (runtime)",
    12: "block bytes: one page of one plane",
}
DRAFT_SLOT_NOTES = {
    0: "allocation index of the region's K/V (9)",
    1: "constant, semantics not documented in storage.loom",
    2: "plane count",
    3: "plane bytes: pool x position bytes (runtime)",
    4: "block bytes: one page of one plane",
}

CONST_RE = re.compile(r"^\s*%([A-Za-z0-9_]+)\s*=\s*scalar\.constant\s+(-?\d+)\s*:\s*(i64|offset)\s*$")
MULI_RE = re.compile(r"^\s*%([A-Za-z0-9_]+)\s*=\s*scalar\.muli\s+%([A-Za-z0-9_]+),\s*%([A-Za-z0-9_]+)\s*:\s*i64\s*$")
STORE_RE = re.compile(r"^\s*view\.store\s+([%A-Za-z0-9_]+),\s*([%A-Za-z0-9_]+)\[(\d+)\]\s*:\s*i64,\s*view<")
VIEW_RE = re.compile(r"^\s*([%A-Za-z0-9_]+)\s*=\s*buffer\.view\s+([%A-Za-z0-9_]+)\[[^\]]*\]\s*:\s*buffer\s*->\s*view<(\d+)xi64>")
PUBLIC_RE = re.compile(r"^func\.def\s+public\s+@([A-Za-z0-9_]+)\s*\(")


class Refusal(Exception):
    def __init__(self, code, detail):
        super().__init__(f"{code}: {detail}")
        self.code = code
        self.detail = detail


def refuse(code, detail):
    raise Refusal(code, detail)


def storage_entry(lines):
    """Return (name, body_start, body_end) of the public storage entry."""
    for i, line in enumerate(lines):
        m = PUBLIC_RE.match(line)
        if m:
            # body runs to the matching closing brace at column 0
            for j in range(i + 1, len(lines)):
                if lines[j].rstrip() == "}":
                    return m.group(1), i, j
    refuse("NOT_A_STORAGE_PROGRAM",
           "no 'func.def public @…(' entry point found; this is not a package storage.loom")


def parse_region(view_var, n_slots, lines, start, end):
    """Return {slot_index: ssa_name} for stores into view_var, in [start, end]."""
    slots = {}
    for i in range(start, min(end, len(lines))):
        m = STORE_RE.match(lines[i])
        if m and m.group(2) == view_var:
            idx = int(m.group(3))
            if idx >= n_slots:
                refuse("UNPARSEABLE_IR",
                       f"view.store into slot {idx} of a {n_slots}-slot view `{view_var}`")
            if idx in slots:
                refuse("UNPARSEABLE_IR", f"slot {idx} of `{view_var}` stored twice")
            slots[idx] = m.group(1).lstrip("%")
    return slots


def pool_stride(derived, consts, draft=False):
    """The (ssa, bytes) of the constant a plane is sized with: the scalar.muli
    with %pool whose other factor is a constant named like position bytes.
    draft=True selects the drafter's, draft=False selects the KV pool's."""
    for ssa, (a, b) in derived.items():
        if a != "pool" or b not in consts:
            continue
        is_draft = ssa.startswith("draft") or b.startswith("draft")
        if is_draft != draft:
            continue
        if "position" in b or "pos_bytes" in b or "position" in ssa or "pos_bytes" in ssa:
            return ssa, consts[b]
    return None, None


def parse(path):
    try:
        text = open(path, encoding="utf-8").read()
    except OSError as e:
        refuse("SOURCE_UNREADABLE", f"{path}: {e}")
    lines = text.split("\n")
    name, fstart, fend = storage_entry(lines)
    body = lines[fstart:fend + 1]

    consts = {}      # ssa -> int value (scalar.constant)
    derived = {}     # ssa -> ("muli", a, b)
    views = {}       # ssa -> (buffer_ssa, n_slots)
    for line in body:
        m = CONST_RE.match(line)
        if m:
            consts[m.group(1)] = int(m.group(2))
            continue
        m = MULI_RE.match(line)
        if m:
            derived[m.group(1)] = (m.group(2), m.group(3))
            continue
        m = VIEW_RE.match(line)
        if m:
            views[m.group(1)] = (m.group(2), int(m.group(3)))

    geometry_views = [v for v, (buf, n) in views.items() if "geometry" in buf]
    if not geometry_views:
        refuse("GEOMETRY_RECORD_NOT_FOUND",
               "no buffer.view over the geometry buffer found in @%s" % name)
    # main record = the widest geometry view; region records are the rest
    main_view = max(geometry_views, key=lambda v: views[v][1])
    main_n = views[main_view][1]
    region_views = [v for v in geometry_views if v != main_view]

    def val(ssa):
        if ssa in consts:
            return consts[ssa]
        if ssa in derived:
            a, b = derived[ssa]
            if a in consts and b in consts:
                return consts[a] * consts[b]
        return None

    def resolve(ssa):
        """(value_or_None, display) for an SSA name."""
        v = val(ssa)
        if v is not None:
            return v, str(v)
        if ssa in consts:
            return consts[ssa], str(consts[ssa])
        if ssa in derived:
            a, b = derived[ssa]
            return None, f"{ssa} = {a} x {b} (runtime)"
        return None, f"{ssa} (runtime)"

    main_slots = parse_region(main_view, main_n, lines, fstart, fend + 1)
    missing = [i for i in range(main_n) if i not in main_slots]
    if missing:
        refuse("UNPARSEABLE_IR",
               f"geometry view `{main_view}` declares {main_n} slots but stores are missing for: {missing}")

    layout = []
    for i in range(main_n):
        ssa = main_slots[i]
        v, display = resolve(ssa)
        layout.append({"slot": i, "stored": ssa, "value": v,
                       "display": display, "note": MAIN_SLOT_NOTES.get(i, "")})

    regions = []
    # --- main region -----------------------------------------------------
    pos_ssa, pos = pool_stride(derived, consts, draft=False)
    if pos is None:  # fallback: a constant literally named *_position_bytes
        for ssa, v in consts.items():
            if "position_bytes" in ssa:
                pos_ssa, pos = ssa, v
                break
    block = block_size = planes = None
    block_ssa = block_size_ssa = planes_ssa = None
    for row in layout:
        if row["slot"] == 12:
            block, block_ssa = row["value"], row["stored"]
        elif row["slot"] == 10 and row["value"] is not None:
            planes, planes_ssa = row["value"], row["stored"]
        elif row["slot"] == 0 and row["value"] is not None:
            block_size, block_size_ssa = row["value"], row["stored"]
    if planes is None:
        for ssa, v in consts.items():
            if ssa == "plane_count":
                planes, planes_ssa = v, ssa

    # consistency, each check named with expected vs actual
    if block is not None and pos is not None and block % pos != 0:
        refuse("INCONSISTENT_GEOMETRY",
               f"block_bytes {block} is not a whole number of position strides ({pos} B): "
               f"a page cannot end mid-position")
    if block is not None and pos is not None and block_size is not None and planes is not None:
        stride = pos * planes
        want = block_size * stride // planes  # == block_size x pos
        if want != block:
            refuse("INCONSISTENT_GEOMETRY",
                   f"block_bytes {block} != block_size {block_size} x stride/planes "
                   f"({stride // planes} B) = {want}")
    if block is not None and pos is not None and block_size is None:
        block_size = block // pos
        block_size_ssa = "derived (block_bytes / position_bytes)"

    region0 = {
        "name": "KV pool (allocation 1)",
        "block_size": block_size,
        "plane_count": planes,
        "plane_stride": pos,
        "block_bytes": block,
        "bytes_per_position_plane": pos,
        "bytes_per_position_all_planes": (pos * planes) if (pos and planes) else None,
        "page_bytes": block,
        "provenance": {
            "block_bytes": block_ssa, "plane_count": planes_ssa,
            "position_bytes": pos_ssa, "block_size": block_size_ssa,
        },
    }
    regions.append(region0)

    # --- draft region (present only in drafting-capable packages) --------
    for rv in region_views:
        rbuf, rn = views[rv]
        rs = parse_region(rv, rn, lines, fstart, fend + 1)
        missing = [i for i in range(rn) if i not in rs]
        if missing:
            refuse("UNPARSEABLE_IR",
                   f"region view `{rv}` declares {rn} slots but stores are missing for: {missing}")
        rlayout = []
        rv_ = {}
        for i in range(rn):
            ssa = rs[i]
            v, display = resolve(ssa)
            rlayout.append({"slot": i, "stored": ssa, "value": v,
                            "display": display, "note": DRAFT_SLOT_NOTES.get(i, "")})
            rv_[i] = v
        rpos_ssa, rpos = pool_stride(derived, consts, draft=True)
        rblock = rv_.get(4)
        rplanes = rv_.get(2)
        rsize = None
        if rblock is not None and rpos and rblock % rpos == 0:
            rsize = rblock // rpos
        if rblock is not None and rpos and rsize is not None and rplanes:
            if rsize * rpos != rblock:
                refuse("INCONSISTENT_GEOMETRY",
                       f"draft block_bytes {rblock} != draft block_size {rsize} x position {rpos}")
        if region0["block_size"] is not None and rsize is not None and rsize != region0["block_size"]:
            rlayout.append({"slot": None, "stored": "NOTE", "value": None,
                            "display": f"draft block size {rsize} != target block size "
                                       f"{region0['block_size']} (program comment claims same page geometry)"})
        regions.append({
            "name": f"draft K/V (allocation {rv_.get(0, '?')}, drafter only)",
            "block_size": rsize,
            "plane_count": rplanes,
            "plane_stride": rpos,
            "block_bytes": rblock,
            "bytes_per_position_plane": rpos,
            "bytes_per_position_all_planes": (rpos * rplanes) if (rpos and rplanes) else None,
            "page_bytes": rblock,
            "slot_layout": rlayout,
        })

    return {
        "source": os.path.abspath(path),
        "sha256": sha256_of(path),
        "entry": name,
        "geometry_slots": main_n,
        "slot_layout": layout,
        "regions": regions,
    }


def footprint(region, context, sessions):
    """Derived pool footprint for a context length and session count."""
    out = {}
    bs, bb, pl = region["block_size"], region["block_bytes"], region["plane_count"]
    if not (bs and bb and pl):
        out["note"] = "not derivable: block size / block_bytes / plane count missing"
        return out
    blocks = math.ceil(context / bs)
    raw = blocks * bb * pl
    aligned = (raw + 255) // 256 * 256  # storage.loom aligns the pool to 256 B
    out.update({
        "blocks": blocks,
        "pool_bytes_raw": raw,
        "pool_bytes_256B_aligned": aligned,
        "page_map_table_bytes": sessions * blocks * 4,   # rows x blocks x i32
        "pool_bytes_if_per_session": sessions * aligned,  # worst case; the live pool is shared
    })
    return out


def fmt(n, suffix=""):
    if n is None:
        return "n/a"
    return f"{n:,}{suffix}"


def sha256_of(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def report(d, context, sessions, as_json=False):
    if as_json:
        for r in d["regions"]:
            r["footprint"] = footprint(r, context, sessions)
        print(json.dumps(d, indent=2))
        return
    print(f"source:        {d['source']} (sha256 {d['sha256']})")
    print(f"storage entry: @{d['entry']}   (geometry record: {d['geometry_slots']} x i64)")
    for r in d["regions"]:
        print(f"\nregion: {r['name']}")
        print(f"  block size (positions per page): {fmt(r['block_size'])}")
        print(f"  plane count:                     {fmt(r['plane_count'])}")
        print(f"  plane stride (B/position/plane): {fmt(r['plane_stride'], ' B')}")
        print(f"  block_bytes (B per page/plane):  {fmt(r['block_bytes'], ' B')}")
        print(f"  derived B/position (per plane):  {fmt(r['bytes_per_position_plane'], ' B')}")
        print(f"  derived B/position (all planes): {fmt(r['bytes_per_position_all_planes'], ' B')}")
        print(f"  derived page bytes:              {fmt(r['page_bytes'], ' B')}"
              + (f"  [all planes: {fmt(r['page_bytes'] * r['plane_count'], ' B')}]"
                 if r['page_bytes'] is not None and r['plane_count'] is not None else ""))
        fp = footprint(r, context, sessions)
        if "pool_bytes_raw" in fp:
            print(f"  pool footprint @ context={context}, sessions={sessions}:")
            print(f"    blocks (ceil(ctx/block)):   {fmt(fp['blocks'])}")
            print(f"    pool bytes (shared):        {fmt(fp['pool_bytes_raw'], ' B')}"
                  f"  ({fp['pool_bytes_raw'] / 2**30:.2f} GiB)"
                  f"  [256B-aligned: {fmt(fp['pool_bytes_256B_aligned'], ' B')}]")
            print(f"    page-map table (sessions x blocks x 4): {fmt(fp['page_map_table_bytes'], ' B')}")
            print(f"    pool bytes if per-session (worst case): {fmt(fp['pool_bytes_if_per_session'], ' B')}")
        else:
            print(f"  pool footprint: {fp.get('note')}")
        layout = r.get("slot_layout")
        if layout is None:
            layout = d["slot_layout"]
            print("  geometry record slot layout (main):")
        else:
            print("  geometry record slot layout (region, at offset 104):")
        for row in layout:
            if row["slot"] is None:
                print(f"    NOTE: {row['display']}")
                continue
            v = row["display"] if row["value"] is None else f"{row['display']} (constant {row['value']})"
            note = f"  — {row['note']}" if row.get("note") else ""
            print(f"    [{row['slot']:>2}] {row['stored']:<22} = {v}{note}")
    print()


[gpu-host] = "ssh -o BatchMode=yes -o ConnectTimeout=8 [user]@[ip]"
PACKAGES = {
    "Inkling-2-Mini": 2048,   # F16 published: 16 planes x 2048 B/position
    "Inkling-2-Mini-fp8kv": 1024,  # fp8 fork: 16 planes x 1024 B/position
}


def fetch_[gpu-host](pkg, dest):
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    remote = f"timeout 10 cat /opt/loom/{pkg}/program/storage.loom"
    try:
        p = subprocess.run([gpu-host] + f" '{remote}'", shell=True, capture_output=True,
                           text=True, timeout=60)
    except (subprocess.TimeoutExpired, OSError) as e:
        refuse("[gpu-host]_UNREADABLE", f"{pkg}: {e}")
    if p.returncode != 0 or not p.stdout.strip():
        refuse("[gpu-host]_UNREADABLE",
               f"{pkg}: [gpu-host] read failed (rc={p.returncode}): {p.stderr.strip()[:200]}")
    with open(dest, "w", encoding="utf-8") as f:
        f.write(p.stdout)
    return dest


def selftest(repo_root):
    cache = os.path.join(repo_root, "tmp", "storage-geometry")
    checks = []

    def check(label, ok, detail=""):
        checks.append((label, ok))
        print(f"  {'PASS' if ok else 'FAIL'}  {label}" + (f"  [{detail}]" if detail and not ok else ""))

    pkg_data = {}
    for pkg, want_bpp in PACKAGES.items():
        local = os.path.join(cache, pkg, "program", "storage.loom")
        if os.path.isfile(local) and os.path.getsize(local) > 1000:
            path, how = local, "local copy"
        else:
            path = fetch_[gpu-host](pkg, local)
            how = "fetched from [gpu-host] (read-only)"
        d = parse(path)  # Refusal propagates: a real package must parse + be consistent
        r = d["regions"][0]
        pkg_data[pkg] = (d, r)
        print(f"package {pkg} ({how}, sha256 {d['sha256']}):")
        print(f"  B/position per plane = {r['bytes_per_position_plane']}  "
              f"block_bytes = {r['block_bytes']}  block_size = {r['block_size']}  "
              f"planes = {r['plane_count']}")
        check(f"{pkg}: bytes/position (per plane) == {want_bpp}",
              r["bytes_per_position_plane"] == want_bpp,
              f"got {r['bytes_per_position_plane']}")
        check(f"{pkg}: internally consistent (block_bytes == block_size x stride/planes)",
              r["block_bytes"] == r["block_size"] * r["plane_stride"]
              and r["bytes_per_position_all_planes"] == r["plane_stride"] * r["plane_count"],
              f"block_bytes={r['block_bytes']} block_size={r['block_size']} stride={r['plane_stride']}")

    # the two packages must differ exactly in the KV position bytes
    f16, fp8 = pkg_data["Inkling-2-Mini"][1], pkg_data["Inkling-2-Mini-fp8kv"][1]
    check("fork halves the KV: 2048 vs 1024 B/position",
          f16["bytes_per_position_plane"] == 2048 and fp8["bytes_per_position_plane"] == 1024)
    check("fork halves block_bytes: 32768 vs 16384",
          f16["block_bytes"] == 32768 and fp8["block_bytes"] == 16384,
          f"{f16['block_bytes']} vs {fp8['block_bytes']}")
    check("both keep block size 16 and 16 planes",
          f16["block_size"] == 16 and fp8["block_size"] == 16
          and f16["plane_count"] == 16 and fp8["plane_count"] == 16)

    # negative control 1: a deliberately inconsistent geometry is refused
    src = open(os.path.join(cache, "Inkling-2-Mini", "program", "storage.loom"),
               encoding="utf-8").read()
    bad = src.replace("%block_bytes = scalar.constant 32768 : i64",
                      "%block_bytes = scalar.constant 32000 : i64", 1)
    if bad == src:
        check("negative control: mutated a copy of the published geometry", False,
              "the %block_bytes line did not match; the package changed shape")
    else:
        with tempfile.NamedTemporaryFile("w", suffix=".loom", delete=False) as tf:
            tf.write(bad)
            badpath = tf.name
        try:
            try:
                parse(badpath)
                check("negative control: inconsistent geometry refused (INCONSISTENT_GEOMETRY)", False,
                      "parse() accepted block_bytes 32000 with a 16-position page of 2048 B")
            except Refusal as e:
                check("negative control: inconsistent geometry refused (INCONSISTENT_GEOMETRY)",
                      e.code == "INCONSISTENT_GEOMETRY", str(e))
        finally:
            os.unlink(badpath)

    # negative control 2: a source without the record's stores is refused
    stripped = re.sub(r"(?m)^  view\.store %[A-Za-z0-9_]+, %geometry_view\[\d+\].*$\n",
                      "", src, count=13)
    with tempfile.NamedTemporaryFile("w", suffix=".loom", delete=False) as tf:
        tf.write(stripped)
        strip_path = tf.name
    try:
        try:
            parse(strip_path)
            check("negative control: store-less record refused (GEOMETRY_RECORD_NOT_FOUND/UNPARSEABLE_IR)",
                  False, "parse() accepted a record with 13 missing stores")
        except Refusal as e:
            check("negative control: store-less record refused (GEOMETRY_RECORD_NOT_FOUND/UNPARSEABLE_IR)",
                  e.code in ("GEOMETRY_RECORD_NOT_FOUND", "UNPARSEABLE_IR"), str(e))
    finally:
        os.unlink(strip_path)

    failed = [l for l, ok in checks if not ok]
    print(f"\nselftest {'OK' if not failed else 'FAILED'}: {len(checks) - len(failed)}/{len(checks)} assertions")
    if failed:
        for l in failed:
            print(f"  failed: {l}", file=sys.stderr)
        sys.exit(1)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("source", nargs="?", help="path to program/storage.loom")
    ap.add_argument("--context", type=int, default=196608,
                    help="context length for the footprint (default 196608, the declared context_capacity)")
    ap.add_argument("--sessions", type=int, default=4,
                    help="session (row) count for the footprint (default 4, the measured production shape)")
    ap.add_argument("--json", action="store_true", help="machine-readable output")
    ap.add_argument("--selftest", action="store_true")
    a = ap.parse_args()
    if a.selftest:
        repo_root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        selftest(repo_root)
        return
    if not a.source:
        ap.error("a storage.loom path is required (or --selftest)")
    if a.context <= 0 or a.sessions <= 0:
        ap.error("--context and --sessions must be positive")
    d = parse(a.source)
    report(d, a.context, a.sessions, as_json=a.json)


if __name__ == "__main__":
    try:
        main()
    except Refusal as e:
        print(f"storage-geometry REFUSED [{e.code}]: {e.detail}", file=sys.stderr)
        sys.exit(1)
