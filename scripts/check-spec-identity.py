#!/usr/bin/env python3
"""spec.lean identity: every package spec.lean that is a byte copy of a library
module must BE that module, byte for byte (docs/50 row 87).

kernels/*/spec.lean files come in two kinds (docs/14; the package READMEs):

  * a module COPY -- the file opens with `import` lines and carries a
    `# <Module>` header naming a trusted-library module (e.g.
    WaveTheorem.Campaign.KvStorePaged); its README says "a byte copy of
    <module>". Its theorems carry the same fully-qualified names as the library
    module, so scripts/theorem-index.sh lists them once, from the library.
  * a standalone certificate spec -- the file opens with a `/- ... -/` doc
    comment describing the package's own certificate obligations; it copies no
    module and is not compared to anything.

The copy kind is the one that drifts: the library module is edited, the package
copy is not, and nothing notices until a certificate is replayed against the
copy. No script compared them before this one (row 87: "a stale copy is
invisible until a certificate is replayed"). This script compares every
copy-kind spec.lean to the module its header names and fails, naming the package
and both sha256, on any byte difference.

The kind is decided by the file's own first line, so a copy cannot quietly stop
being a copy:

  * first non-empty line starts with `import`  -> module copy;
  * first non-empty line starts with `/-`      -> standalone certificate spec;
  * anything else                              -> UNCLASSIFIED, a named failure.

Fail-closed rules for a copy:
  * no `# <Module>` header                -> FAIL (a copy must say what it copies;
                                             a header-less copy is a stale copy
                                             waiting to happen);
  * the header names a module that does not exist under the tree -> FAIL;
  * the bytes differ from the module      -> FAIL, naming package + both sha256.

    scripts/check-spec-identity.py            # check the real tree
    scripts/check-spec-identity.py --selftest # negative controls in a scratch tree

Exit codes: 0 = every copy byte-identical (standalone specs named and skipped)
            1 = a named failure (drift, missing module, header-less copy,
                unclassified spec, or a selftest control that did not fire).
"""

from __future__ import annotations

import argparse
import hashlib
import re
import shutil
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
KERNELS = ROOT / "kernels"

HEADER_RE = re.compile(r"^#\s+([A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)*)\s*$")


def sha256_bytes(b: bytes) -> str:
    return hashlib.sha256(b).hexdigest()


def fqn_to_path(fqn: str) -> str:
    """WaveTheorem.Campaign.KvStorePaged -> WaveTheorem/Campaign/KvStorePaged.lean"""
    return fqn.replace(".", "/") + ".lean"


def classify(first_line: str) -> str:
    s = first_line.lstrip()
    if s.startswith("import"):
        return "copy"
    if s.startswith("/-"):
        return "standalone"
    return "unclassified"


def check_spec(root: Path) -> tuple[list[str], int]:
    """Check every kernels/*/spec.lean under `root`. Returns (lines, n_fail).

    Every line is printed by the caller; a copy that differs, a copy with no
    header, a copy whose module is missing, and an unclassified spec are each a
    named failure. A standalone spec is a named skip (it copies nothing)."""
    lines: list[str] = []
    fails = 0
    kernels = root / "kernels"
    if not kernels.is_dir():
        return [f"SPEC-IDENTITY FAIL: no kernels/ under {root} (the publication "
                f"payload is missing; this check cannot run)"], 1
    specs = sorted(kernels.glob("*/spec.lean"))
    if not specs:
        return [f"SPEC-IDENTITY FAIL: no kernels/*/spec.lean under {kernels}"], 1
    n_copy = n_standalone = 0
    for spec in specs:
        pkg = spec.parent.name
        try:
            text = spec.read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError) as exc:
            lines.append(f"SPEC-IDENTITY FAIL {pkg}: spec.lean unreadable: {exc}")
            fails += 1
            continue
        first = next((l for l in text.splitlines() if l.strip()), "")
        kind = classify(first)
        if kind == "standalone":
            n_standalone += 1
            lines.append(f"SPEC-IDENTITY SKIP {pkg}: standalone certificate spec "
                         f"(copies no module)")
            continue
        if kind == "unclassified":
            lines.append(f"SPEC-IDENTITY FAIL {pkg}: spec.lean is neither a module "
                         f"copy (opens with `import`) nor a standalone certificate "
                         f"spec (opens with `/->`); first line: {first[:60]!r}")
            fails += 1
            continue
        # kind == "copy": it must name its module and be byte-identical to it.
        header = next((m.group(1) for l in text.splitlines()
                       if (m := HEADER_RE.match(l))), None)
        if header is None:
            lines.append(f"SPEC-IDENTITY FAIL {pkg}: spec.lean is a module copy "
                         f"(opens with `import`) but carries no `# <Module>` header "
                         f"naming what it copies")
            fails += 1
            continue
        rel = fqn_to_path(header)
        module = root / rel
        if not module.is_file():
            lines.append(f"SPEC-IDENTITY FAIL {pkg}: spec.lean header names module "
                         f"{header} ({rel}), which does not exist under the tree")
            fails += 1
            continue
        spec_bytes = spec.read_bytes()
        mod_bytes = module.read_bytes()
        if spec_bytes != mod_bytes:
            lines.append(f"SPEC-IDENTITY FAIL {pkg}: spec.lean is not byte-identical "
                         f"to {rel} (spec sha256 {sha256_bytes(spec_bytes)}, module "
                         f"sha256 {sha256_bytes(mod_bytes)}); the copy has drifted "
                         f"from the library module")
            fails += 1
            continue
        n_copy += 1
        lines.append(f"SPEC-IDENTITY OK   {pkg}: spec.lean byte-identical to {rel}")
    lines.append(f"spec-identity: {n_copy} module copy(ies) byte-identical, "
                 f"{n_standalone} standalone spec(s) skipped, {fails} failure(s)")
    return lines, fails


def selftest() -> int:
    """One negative control per fail-closed rule, plus the positive direction, all
    in a scratch tree (the real kernels/ and WaveTheorem/ are never touched)."""
    work = Path(tempfile.mkdtemp(prefix="spec-identity-selftest."))
    fails = 0
    try:
        # A faithful scratch tree: the three real copy-kind specs and their modules,
        # plus one real standalone spec, copied under a scratch root.
        scratch = work / "tree"
        for spec in sorted(KERNELS.glob("*/spec.lean")):
            pkg = spec.parent.name
            first = next((l for l in spec.read_text(encoding="utf-8").splitlines()
                          if l.strip()), "")
            if classify(first) != "copy":
                continue
            text = spec.read_text(encoding="utf-8")
            header = next((m.group(1) for l in text.splitlines()
                           if (m := HEADER_RE.match(l))), None)
            (scratch / "kernels" / pkg).mkdir(parents=True, exist_ok=True)
            shutil.copy2(spec, scratch / "kernels" / pkg / "spec.lean")
            if header:
                mod = scratch / fqn_to_path(header)
                mod.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(ROOT / fqn_to_path(header), mod)
        # A standalone spec too, so the skip path is exercised.
        for spec in sorted(KERNELS.glob("*/spec.lean")):
            first = next((l for l in spec.read_text(encoding="utf-8").splitlines()
                          if l.strip()), "")
            if classify(first) == "standalone":
                (scratch / "kernels" / spec.parent.name).mkdir(parents=True, exist_ok=True)
                shutil.copy2(spec, scratch / "kernels" / spec.parent.name / "spec.lean")
                break

        # Positive control: a synthetic faithful pair (a module and a byte-identical
        # copy of it) in an ISOLATED root must pass. Isolated so it does not inherit
        # the real tree's current state: if the real tree is drifted, the negative
        # controls below still fire (they drift their own victim and name it), but a
        # positive control that copied the real tree would fail for the wrong reason.
        faithful = work / "faithful"
        fmod = faithful / "WaveTheorem" / "ZZFaithful.lean"
        fmod.parent.mkdir(parents=True, exist_ok=True)
        fmod.write_text("import WaveTheorem.Core.Layout\n\n"
                        "/-!\n# WaveTheorem.ZZFaithful\n-/\n"
                        "theorem zz_faithful : True := trivial\n")
        (faithful / "kernels" / "zz-faithful").mkdir(parents=True, exist_ok=True)
        (faithful / "kernels" / "zz-faithful" / "spec.lean").write_bytes(fmod.read_bytes())
        lines, f = check_spec(faithful)
        ok = f == 0 and any("SPEC-IDENTITY OK   zz-faithful" in l for l in lines)
        print(f"  {'OK ' if ok else 'BAD'} positive: a byte-identical module/copy pair "
              f"passes ({f} failure(s))")
        fails += 0 if ok else 1

        # Control 1: byte drift in one copy -> named failure naming the package.
        victim = next((p for p in (scratch / "kernels").glob("*/spec.lean")
                       if classify(next((l for l in p.read_text(encoding='utf-8')
                                        .splitlines() if l.strip()), "")) == "copy"), None)
        if victim is None:
            print("  BAD negative drift: no copy-kind spec in the scratch tree")
            fails += 1
        else:
            body = bytearray(victim.read_bytes())
            body[-1] = (body[-1] + 1) % 256
            victim.write_bytes(bytes(body))
            lines, f = check_spec(scratch)
            pkg = victim.parent.name
            hit = any(l.startswith(f"SPEC-IDENTITY FAIL {pkg}:") and "not byte-identical" in l
                      for l in lines)
            print(f"  {'OK ' if hit else 'BAD'} negative drift: one byte moved in "
                  f"{pkg}/spec.lean -> {'named' if hit else 'NOT NAMED'}")
            fails += 0 if hit else 1
            # restore exact bytes for the next control
            shutil.copy2(ROOT / "kernels" / pkg / "spec.lean", victim)

        # Control 2: header names a missing module -> named failure.
        if victim is not None:
            text = victim.read_text(encoding="utf-8")
            text = re.sub(r"^# .*$", "# WaveTheorem.Campaign.NoSuchModule", text,
                          count=1, flags=re.M)
            victim.write_text(text)
            lines, f = check_spec(scratch)
            pkg = victim.parent.name
            hit = any(l.startswith(f"SPEC-IDENTITY FAIL {pkg}:") and "does not exist" in l
                      for l in lines)
            print(f"  {'OK ' if hit else 'BAD'} negative missing-module: header -> "
                  f"NoSuchModule -> {'named' if hit else 'NOT NAMED'}")
            fails += 0 if hit else 1
            shutil.copy2(ROOT / "kernels" / pkg / "spec.lean", victim)

        # Control 3: header-less copy -> named failure.
        if victim is not None:
            text = victim.read_text(encoding="utf-8")
            text = re.sub(r"^# .*$", "", text, count=1, flags=re.M)
            victim.write_text(text)
            lines, f = check_spec(scratch)
            pkg = victim.parent.name
            hit = any(l.startswith(f"SPEC-IDENTITY FAIL {pkg}:") and "no `# <Module>` header" in l
                      for l in lines)
            print(f"  {'OK ' if hit else 'BAD'} negative header-less: header removed -> "
                  f"{'named' if hit else 'NOT NAMED'}")
            fails += 0 if hit else 1
            shutil.copy2(ROOT / "kernels" / pkg / "spec.lean", victim)

        # Control 4: unclassified spec -> named failure.
        (scratch / "kernels" / "zz-unclassified").mkdir(parents=True, exist_ok=True)
        (scratch / "kernels" / "zz-unclassified" / "spec.lean").write_text(
            "theorem foo : True := trivial\n")
        lines, f = check_spec(scratch)
        hit = any(l.startswith("SPEC-IDENTITY FAIL zz-unclassified:") for l in lines)
        print(f"  {'OK ' if hit else 'BAD'} negative unclassified: a spec opening with "
              f"`theorem` -> {'named' if hit else 'NOT NAMED'}")
        fails += 0 if hit else 1
    finally:
        shutil.rmtree(work, ignore_errors=True)
    print(f"SELFTEST: {'PASS' if fails == 0 else f'FAIL ({fails})'}")
    return 0 if fails == 0 else 1


def main() -> int:
    ap = argparse.ArgumentParser(prog="check-spec-identity.py",
                                 description=__doc__.splitlines()[0])
    ap.add_argument("--selftest", action="store_true",
                    help="run the negative controls in a scratch tree")
    ap.add_argument("--root", type=Path, default=ROOT,
                    help="tree root to check (default: this repository)")
    args = ap.parse_args()
    if args.selftest:
        return selftest()
    lines, fails = check_spec(args.root)
    for l in lines:
        print(l)
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())