#!/usr/bin/env python3
"""Patch drift: does the committed patch still reproduce the source tree?

`scripts/check-patch.sh` answers a different question and answers it well: it
compares the *patch file* against the *vendored checkout* it is applied to, so
it catches a patch that is internally incomplete (a module the checkout changes
but the patch omits).  It cannot catch the failure that actually recurs, because
it never looks at `tmp/lark` at all:

    the patch and the checkout both agree, and both are behind the source tree.

That is not hypothetical.  On 2026-12-07 the patch was missing
`Lark.NumericFormats`; on 2026-12-08, in the very next dispatch, it was missing
`Lark.KvReadAgree`.  Both passed `check-patch.sh`.  The recipe that regenerates
the patch is only as current as its last run, and nothing compared it to
`tmp/lark` HEAD.  That is this script's only job.

Three facts, each independently reported:

  FILES    every file the source tree changed since BASE_COMMIT (tracked diff
           UNION untracked, the same enumeration check-patch.sh uses because a
           BASE..HEAD diff is empty in the vendored checkout) appears in the
           patch.  A missing file is the drift above.
  CONTENT  for every file the patch touches that also exists in the source tree,
           the vendored checkout's bytes equal the source tree's bytes.  This is
           the leg that notices a patch regenerated before the last edit landed.
  STRAY    no file is in the patch that the source tree does not change.  A
           stray file means the patch carries something the tree does not, so
           re-applying it would resurrect deleted work.

Exit 0 only when all three hold.  Every failure names the file and the leg.

    scripts/patch-drift.py                 # check
    scripts/patch-drift.py --selftest      # positive control plus one negative
                                           # control per leg, in a scratch tree

The selftest is not decoration: each leg is exercised by breaking exactly one
thing and requiring the named failure, because a leg whose parsing silently
fails reports PASS (ADR-021's rule, learned the expensive way twice).
"""

from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_PATCH = ROOT / "third_party/lark-patch/lark-loom-v0.patch"
BASE_FILE = ROOT / "third_party/lark-patch/BASE_COMMIT"
SRC = ROOT / "tmp/lark"
VENDORED = ROOT / "third_party/lark"


class Failures(list):
    def note(self, leg: str, path: str, message: str) -> None:
        self.append(f"[{leg}] {path}: {message}")


def run(args: list[str], cwd: Path) -> str:
    out = subprocess.run(args, cwd=cwd, capture_output=True, text=True)
    if out.returncode != 0:
        raise SystemExit(f"patch-drift: {' '.join(args)} failed in {cwd}:\n{out.stderr}")
    return out.stdout


def patch_files(patch: Path) -> list[str]:
    """Paths the patch touches, as git writes them (b/<path>)."""
    files = []
    for line in patch.read_text(errors="replace").splitlines():
        if line.startswith("diff --git "):
            parts = line.split()
            if len(parts) >= 4 and parts[3].startswith("b/"):
                files.append(parts[3][2:])
    return files


def source_files(base: str) -> list[str]:
    """Every file the source tree changed since BASE: tracked diff UNION untracked.

    The union matters for the same reason check-patch.sh documents it: new
    modules land as untracked files in the vendored checkout, and a tracked-only
    enumeration reports PASS over zero files.
    """
    tracked = run(["git", "diff", "--name-only", f"{base}..HEAD"], SRC).split()
    untracked = run(["git", "ls-files", "--others", "--exclude-standard"], SRC).split()
    return tracked + [f for f in untracked if f not in tracked]


def digest(path: Path) -> str:
    import hashlib

    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def check(patch: Path, base: str, src: Path, vendored: Path) -> Failures:
    fails = Failures()
    in_patch = patch_files(patch)
    in_tree = source_files(base)

    if not in_patch:
        # A patch with no diff headers is not a clean tree, it is an unparsed
        # file.  Report it rather than passing over zero files.
        fails.note("FILES", str(patch.relative_to(ROOT)), "no `diff --git` headers parsed")
        return fails

    for f in in_tree:
        if f not in in_patch:
            fails.note("FILES", f, "changed in the source tree but absent from the patch")

    for f in in_patch:
        if f not in in_tree:
            fails.note("STRAY", f, "in the patch but not changed in the source tree")
            continue
        s, v = src / f, vendored / f
        if not s.is_file():
            fails.note("CONTENT", f, "patch names it but the source tree has no such file")
            continue
        if not v.is_file():
            fails.note("CONTENT", f, "patch names it but the vendored checkout has no such file")
            continue
        if digest(s) != digest(v):
            fails.note("CONTENT", f, "vendored bytes differ from the source tree")
    return fails


def report(fails: Failures, in_patch: int, in_tree: int) -> int:
    if fails:
        for line in fails:
            print(f"PATCH DRIFT {line}")
        print(f"patch-drift: {len(fails)} failure(s) over {in_tree} source files / {in_patch} patch files")
        return 1
    print(f"patch-drift OK: {in_patch} patch files, {in_tree} source-tree files, all present and byte-identical")
    return 0


def selftest() -> int:
    """Positive control on the real tree, then one negative control per leg.

    Each case copies the patch (and only what it needs) into a scratch tree, so
    no case can touch the real one.
    """
    base = BASE_FILE.read_text().strip()
    real = check(DEFAULT_PATCH, base, SRC, VENDORED)
    if real:
        print("selftest: the real tree does not pass the check, so no control is meaningful:")
        report(real, len(patch_files(DEFAULT_PATCH)), len(source_files(base)))
        return 1
    print("selftest control 0: the real tree passes")

    tmp = Path(tempfile.mkdtemp(prefix="patch-drift-selftest-"))
    ok = True
    try:
        text = DEFAULT_PATCH.read_text(errors="replace")

        # FILES: drop one file's diff entirely; the leg must name it.
        victim = next((f for f in source_files(base) if f.startswith("lean/Lark/")), None)
        if victim:
            i = text.find(f"diff --git a/{victim} b/{victim}")
            if i >= 0:
                j = text.find("diff --git ", i + 10)
                dropped = text[:i] + (text[j:] if j > 0 else "")
                p = tmp / "files.patch"
                p.write_text(dropped)
                got = check(p, base, SRC, VENDORED)
                hit = any(line.startswith("[FILES]") and victim in line for line in got)
                print(f"selftest negative FILES: dropped {victim} -> {'named' if hit else 'NOT NAMED'}")
                ok &= hit
        else:
            print("selftest negative FILES: NO COVERAGE (no lean/Lark file in the source tree)")
            ok = False

        # CONTENT: same file set, one byte different in the vendored copy.
        scratch = tmp / "vendored"
        shutil.copytree(VENDORED, scratch, symlinks=True)
        if victim and (scratch / victim).is_file():
            body = bytearray((scratch / victim).read_bytes())
            body[-1] = (body[-1] + 1) % 256
            (scratch / victim).write_bytes(bytes(body))
            got = check(DEFAULT_PATCH, base, SRC, scratch)
            hit = any(line.startswith("[CONTENT]") and victim in line for line in got)
            print(f"selftest negative CONTENT: one byte moved in {victim} -> {'named' if hit else 'NOT NAMED'}")
            ok &= hit
        else:
            print("selftest negative CONTENT: NO COVERAGE")
            ok = False

        # STRAY: a diff header for a file the source tree does not change.
        stray = "lean/Lark/NotInTheTree.lean"
        p = tmp / "stray.patch"
        p.write_text(text + f"\ndiff --git a/{stray} b/{stray}\nnew file mode 100644\n")
        got = check(p, base, SRC, VENDORED)
        hit = any(line.startswith("[STRAY]") and stray in line for line in got)
        print(f"selftest negative STRAY: added a bogus diff header -> {'named' if hit else 'NOT NAMED'}")
        ok &= hit
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    return 0 if ok else 1


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--patch", type=Path, default=DEFAULT_PATCH)
    ap.add_argument("--base", default=None)
    ap.add_argument("--source", type=Path, default=SRC)
    ap.add_argument("--vendored", type=Path, default=VENDORED)
    ap.add_argument("--selftest", action="store_true")
    args = ap.parse_args()

    for p in (args.patch, BASE_FILE):
        if not p.is_file():
            print(f"patch-drift SKIP: {p.relative_to(ROOT)} is absent (no vendored patch here)")
            return 3
    if not args.source.is_dir() or not (args.vendored / ".git").exists():
        print("patch-drift SKIP: source tree or vendored checkout absent")
        return 3

    if args.selftest:
        return selftest()

    base = args.base or BASE_FILE.read_text().strip()
    fails = check(args.patch, base, args.source, args.vendored)
    return report(fails, len(patch_files(args.patch)), len(source_files(base)))


if __name__ == "__main__":
    sys.exit(main())
