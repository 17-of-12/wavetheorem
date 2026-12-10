#!/usr/bin/env python3
"""Challenge comparator tests (docs/32) - the sabotage gate.

The comparator's existence is only justified if a weakened statement is
rejected. These tests take a copy of a real certificate statement, weaken one
hypothesis (drop a precondition, widen a bound, read `<=` as `<`, flip the
conclusion, or cite a different constant), run the comparator, and assert the
named rejection - plus the control that the unmodified copy passes.

The control and all sabotage variants of one package run in a single
comparator invocation, so the proved side is elaborated once and shared.
"""

from __future__ import annotations

import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

import skipdeps  # tests/: shared absence predicates (docs/50 row 91)

ROOT = Path(__file__).resolve().parents[1]
CLI = ROOT / "python" / "wavetheorem" / "cli.py"
KVSTORE_PKG = ROOT / "kernels" / "kvstore-paged-f16"
Q3_PKG = ROOT / "kernels" / "q3-flash2-ts2-rdna4"
SLOT_PKG = ROOT / "kernels" / "slot-copy-reduced"
# Process-scoped: two concurrent gate runs (parallel agent lanes) shared this path and raced it,
# producing incomplete copies, ENOTEMPTY on rmtree, and one lane reading a directory another
# was rewriting. PID-scoping costs nothing and removes the class (docs/21, 2026-11-29).
SCRATCH = ROOT / "tmp" / f"challenge-test.{os.getpid()}"

LEAN_ENV = dict(os.environ, PATH=f"{Path.home() / '.elan' / 'bin'}:{os.environ.get('PATH', '')}")


def _comparator(*pkgs: Path) -> tuple[int, str]:
    r = subprocess.run(
        [sys.executable, str(CLI), "challenge", *[str(p) for p in pkgs]],
        cwd=ROOT, env=LEAN_ENV, text=True, capture_output=True, timeout=600,
    )
    return r.returncode, r.stdout + r.stderr


def _line(pkg: str, out: str) -> str:
    for ln in out.splitlines():
        parts = ln.split()
        if len(parts) >= 3 and parts[1] == pkg:
            return ln
    raise AssertionError(f"no report line for package {pkg!r} in:\n{out}")


def _status(pkg: str, out: str) -> tuple[str, str]:
    ln = _line(pkg, out)
    parts = ln.split()
    return parts[0], parts[2]


def _replace_once(text: str, old: str, new: str, what: str) -> str:
    n = text.count(old)
    if n != 1:
        raise AssertionError(f"sabotage fixture stale: {old!r} occurs {n} times ({what})")
    return text.replace(old, new)


def _replace_in_axiom(text: str, axiom: str, old: str, new: str, what: str) -> str:
    """Replace `old` by `new` inside one axiom declaration only."""
    start = text.index(f"axiom {axiom} ")
    nxt = text.find("\naxiom ", start + 1)
    end = text.index("end Challenge.", start)
    if nxt != -1 and nxt < end:
        end = nxt
    block = text[start:end]
    n = block.count(old)
    if n != 1:
        raise AssertionError(f"sabotage fixture stale: {old!r} occurs {n} times in {axiom} ({what})")
    return text[:start] + block.replace(old, new) + text[end:]


def _rmtree_verified(path: Path, attempts: int = 20) -> None:
    """rmtree on the NFS scratch tree, retrying until it is really gone.

    A delete can outlive the rmtree call (stale directory entry, in-flight
    server-side removal): retrying is what the next test's copy depends on.
    """
    for _ in range(attempts):
        if not path.exists():
            return
        shutil.rmtree(path, ignore_errors=True)
        if not path.exists():
            return
        time.sleep(0.25)
    raise RuntimeError(
        f"scratch dir {path} still present after {attempts} rmtree attempts (NFS)"
    )


def _copy_pkg(src: Path, dest: Path) -> None:
    """Copy a package to the scratch dir, verified.

    A scratch copy left by a previous run (or the server-side tail of its
    delete) can race the fresh create and leave the copy incomplete, so the
    copy is verified file-by-file against the source and retried once. The
    lark certificate's `.lake` build state (thousands of small files) is
    symlinked, not copied: the scratch context's `lake build` must be a
    no-op against byte-identical inputs, and it reads the shared state
    without writing it.
    """
    for attempt in range(2):
        _rmtree_verified(dest)
        shutil.copytree(src, dest)
        lake_src = src / "certificates" / "lark" / ".lake"
        lake_dst = dest / "certificates" / "lark" / ".lake"
        if lake_src.is_dir() and lake_dst.is_dir():
            shutil.rmtree(lake_dst, ignore_errors=True)
            if lake_dst.exists():
                time.sleep(0.25)
            os.symlink(lake_src, lake_dst)

        def _files(root: Path) -> set[Path]:
            return {
                p.relative_to(root)
                for p in root.rglob("*")
                if p.is_file() and ".lake" not in p.relative_to(root).parts
            }

        if _files(src) == _files(dest):
            return
        time.sleep(0.5)
    raise RuntimeError(f"incomplete scratch copy of {src} at {dest} (NFS)")


class ChallengeComparatorTest(unittest.TestCase):
    """The sabotage acceptance test: a weakened statement must be rejected."""

    @classmethod
    def setUpClass(cls):
        _rmtree_verified(SCRATCH)
        SCRATCH.mkdir(parents=True)
        base = (KVSTORE_PKG / "Challenge.lean").read_text()
        # One scratch package per scenario; the comparator sees them all at
        # once so the proved side (3 #check runs) is shared.
        cls.dirs: dict[str, Path] = {}
        for name in (
            "control",           # unmodified copy: must PASS
            "sab-drop-hyp",      # drop the `pos < blocks * 16` precondition
            "sab-widen-bound",   # `<= pool` read as `< pool` in the hypothesis
            "sab-flip-concl",    # conclusion `< pool` widened to `<= pool`
            "sab-wrong-const",   # kvSlot replaced by kvBytes: does not elaborate
            "no-challenge",      # Challenge.lean deleted
        ):
            d = SCRATCH / name
            _copy_pkg(KVSTORE_PKG, d)
            cls.dirs[name] = d
        ch = cls.dirs["sab-drop-hyp"] / "Challenge.lean"
        ch.write_text(_replace_once(
            ch.read_text(),
            "axiom kvSlot_lt {table : Nat -> Nat} {blocks pool pos : Nat}\n"
            "    (hp : pos < blocks * 16)\n"
            "    (ht : forall k, k < blocks -> table k * 16 + 16 <= pool) :",
            "axiom kvSlot_lt {table : Nat -> Nat} {blocks pool pos : Nat}\n"
            "    (ht : forall k, k < blocks -> table k * 16 + 16 <= pool) :",
            "drop-hyp",
        ))
        ch = cls.dirs["sab-widen-bound"] / "Challenge.lean"
        ch.write_text(_replace_in_axiom(
            ch.read_text(), "kvSlot_lt",
            "table k * 16 + 16 <= pool", "table k * 16 + 16 < pool",
            "widen-bound",
        ))
        ch = cls.dirs["sab-flip-concl"] / "Challenge.lean"
        ch.write_text(_replace_in_axiom(
            ch.read_text(), "kvSlot_lt",
            "WaveTheorem.Campaign.kvSlot table pos < pool",
            "WaveTheorem.Campaign.kvSlot table pos <= pool",
            "flip-concl",
        ))
        ch = cls.dirs["sab-wrong-const"] / "Challenge.lean"
        ch.write_text(_replace_in_axiom(
            ch.read_text(), "kvSlot_lt",
            "WaveTheorem.Campaign.kvSlot table pos < pool",
            "WaveTheorem.Campaign.kvBytes table pos < pool",
            "wrong-const",
        ))
        (cls.dirs["no-challenge"] / "Challenge.lean").unlink()

    @classmethod
    def tearDownClass(cls):
        _rmtree_verified(SCRATCH)

    # The kvstore-paged-f16 package asserts the kv_read_agreement claim with a
    # lark-verifier proof override: without the pinned verifier checkout the
    # comparator reports LARK_TREE_MISSING and exits 3 (EXIT_INFRA, its own skip
    # contract) instead of the 1 these tests assert, so they skip by name where
    # the checkout is absent (a published export / fresh worktree) and run where
    # it is (the development tree).
    @skipdeps.skip_unless_verifier_checkout()
    def test_10_sabotage_suite(self):
        rc, out = _comparator(*self.dirs.values())
        self.assertEqual(rc, 1, out)

        # The control: the unmodified real statement passes.
        self.assertEqual(_status("control", out), ("PASS", "OK"), out)

        # Each weakened statement is rejected, named, and attributed to the
        # weakened theorem.
        for name, code, needle in (
            ("sab-drop-hyp", "TYPE_MISMATCH", "WaveTheorem.Campaign.kvSlot_lt"),
            ("sab-widen-bound", "TYPE_MISMATCH", "WaveTheorem.Campaign.kvSlot_lt"),
            ("sab-flip-concl", "TYPE_MISMATCH", "WaveTheorem.Campaign.kvSlot_lt"),
            ("sab-wrong-const", "CHALLENGE_PARSE", ""),
        ):
            status, got = _status(name, out)
            self.assertEqual((status, got), ("FAIL", code),
                             f"{name}: expected FAIL {code}, got {status} {got}\n{out}")
            if needle:
                self.assertIn(needle, out, f"{name}: rejection does not name the theorem")
        # A TYPE_MISMATCH report carries both sides of the diff.
        self.assertIn("proved:", out)
        self.assertIn("challenge:", out)

    @skipdeps.skip_unless_verifier_checkout()
    def test_20_missing_challenge_file(self):
        rc, out = _comparator(self.dirs["no-challenge"])
        self.assertEqual(rc, 1, out)
        self.assertEqual(_status("no-challenge", out), ("FAIL", "CHALLENGE_FILE_MISSING"), out)

    @skipdeps.skip_unless_verifier_checkout()
    def test_30_impure_challenge_rejected(self):
        # A challenge must be a statement: a `theorem` with a proof body is
        # refused at the source scan, before Lean is even invoked.
        d = SCRATCH / "impure"
        shutil.copytree(KVSTORE_PKG, d)
        ch = d / "Challenge.lean"
        ch.write_text(_replace_once(
            ch.read_text(),
            "axiom kvSlot_eq_pageAddress (table : Nat -> Nat) (pos : Nat) :",
            "theorem kvSlot_eq_pageAddress (table : Nat -> Nat) (pos : Nat) :",
            "impure",
        ))
        rc, out = _comparator(d)
        self.assertEqual(rc, 1, out)
        self.assertEqual(_status("impure", out), ("FAIL", "CHALLENGE_NOT_PURE"), out)

    # test_40 needs no verifier checkout: the q3 package's claims are all
    # not_attempted, so the comparator never resolves the lark tree for it.
    def test_40_not_proved_package_records_not_fails(self):
        # A package whose claims are all not_attempted has nothing to compare:
        # the comparator records that and does not fail (docs/32 §5).
        rc, out = _comparator(Q3_PKG)
        self.assertEqual(rc, 0, out)
        self.assertEqual(_status(Q3_PKG.name, out), ("NOT_PROVED", "NOT_PROVED"), out)
        self.assertIn("nothing to compare", out)


class LarkChallengeTest(unittest.TestCase):
    """The Lark-certificate package (Lean 4.19) gets the same discipline."""

    @classmethod
    def setUpClass(cls):
        # The certificate's toolchain is pinned in the cert dir's
        # lean-toolchain; skip (not fail) where elan cannot provide it,
        # mirroring the Reader-skip convention in test_intake.py.
        cert = SLOT_PKG / "certificates" / "lark"
        r = subprocess.run(
            ["lean", "--version"], cwd=cert, env=LEAN_ENV,
            text=True, capture_output=True, timeout=120,
        )
        if r.returncode != 0 or "4.19" not in r.stdout:
            raise unittest.SkipTest("Lean 4.19 toolchain unavailable")
        cls.base = (SLOT_PKG / "Challenge.lean").read_text()

    def test_50_lark_control_passes(self):
        rc, out = _comparator(SLOT_PKG)
        self.assertEqual(rc, 0, out)
        self.assertEqual(_status(SLOT_PKG.name, out), ("PASS", "OK"), out)
        self.assertIn("2/2 challenge statements match", out)

    def test_51_lark_sabotage_rejected(self):
        # Weaken the race_free obligation: the conclusion `= true` becomes
        # `= false` - the statement now claims the trace is not race-free.
        d = SCRATCH / "lark-sab"
        _copy_pkg(SLOT_PKG, d)
        ch = d / "Challenge.lean"
        ch.write_text(_replace_once(
            ch.read_text(),
            "LarkPreserve.LarkCertificate.traceData = true",
            "LarkPreserve.LarkCertificate.traceData = false",
            "lark-sab",
        ))
        rc, out = _comparator(d)
        self.assertEqual(rc, 1, out)
        self.assertEqual(_status(d.name, out), ("FAIL", "TYPE_MISMATCH"), out)
        self.assertIn("LarkPreserve.LarkCertificate.race_free", out)


class LarkIndirectChallengeTest(unittest.TestCase):
    """The indirect-bridge package gets the same discipline: a control that
    passes and a sabotage that must be rejected (docs/32)."""

    PKG = ROOT / "kernels" / "kvstore-paged-indirect"

    @classmethod
    def setUpClass(cls):
        # Same toolchain check as LarkChallengeTest: the certificate's
        # toolchain is pinned in the cert dir's lean-toolchain; skip (not
        # fail) where elan cannot provide it.
        cert = cls.PKG / "certificates" / "lark"
        r = subprocess.run(
            ["lean", "--version"], cwd=cert, env=LEAN_ENV,
            text=True, capture_output=True, timeout=120,
        )
        if r.returncode != 0 or "4.19" not in r.stdout:
            raise unittest.SkipTest("Lean 4.19 toolchain unavailable")
        cls.base = (cls.PKG / "Challenge.lean").read_text()

    def test_60_indirect_control_passes(self):
        rc, out = _comparator(self.PKG)
        self.assertEqual(rc, 0, out)
        self.assertEqual(_status(self.PKG.name, out), ("PASS", "OK"), out)
        self.assertIn("9/9 challenge statements match", out)

    def test_61_indirect_sabotage_rejected(self):
        # Drop the package-supplied injectivity premise from the coverage
        # obligation: the statement now claims exactly-once coverage for an
        # arbitrary (possibly non-injective) page table - which
        # LarkIndirect.pageStore_covers does not prove. The comparator must
        # reject the weakened statement as a type mismatch.
        d = SCRATCH / "indirect-sab"
        _copy_pkg(self.PKG, d)
        ch = d / "Challenge.lean"
        ch.write_text(_replace_once(
            ch.read_text(),
            "axiom page_table_coverage (table : Nat → Nat)\n"
            "    (kvPageTableInj : ∀ (a b : Nat), a < 4 → b < 4 → table a = table b → a = b)\n"
            "    (pos : Nat) (hpos : pos < 4 * 16) :",
            "axiom page_table_coverage (table : Nat → Nat)\n"
            "    (pos : Nat) (hpos : pos < 4 * 16) :",
            "indirect-sab",
        ))
        rc, out = _comparator(d)
        self.assertEqual(rc, 1, out)
        self.assertEqual(_status(d.name, out), ("FAIL", "TYPE_MISMATCH"), out)
        self.assertIn("LarkCertificate.page_table_coverage", out)

    def test_62_indirect_preserves_outside_sabotage_rejected(self):
        # Drop the trace-to-page link `hw` from the preserves_outside
        # obligation: the statement now claims the recorded trace leaves the
        # complement of the page region untouched with no premise tying the
        # trace's write set to the declared page list - a weakened statement
        # that LarkIndirectPreserve.untouched_of_pageWrites does not prove.
        # The comparator must reject it as a type mismatch.
        d = SCRATCH / "indirect-sab-preserve"
        _copy_pkg(self.PKG, d)
        ch = d / "Challenge.lean"
        ch.write_text(_replace_once(
            ch.read_text(),
            "axiom preserves_outside_paged (table : Nat → Nat)\n"
            "    (hw :\n"
            "      LarkUniqueWriter.writers LarkCertificate.traceData =\n"
            "        List.map (fun x => LarkIndirect.pageLoc Lark.Space.global 0 0 table 32768 0 x) LarkCertificate.indirectPages) :",
            "axiom preserves_outside_paged (table : Nat → Nat) :",
            "indirect-sab-preserve",
        ))
        rc, out = _comparator(d)
        self.assertEqual(rc, 1, out)
        self.assertEqual(_status(d.name, out), ("FAIL", "TYPE_MISMATCH"), out)
        self.assertIn("LarkCertificate.preserves_outside_paged", out)


if __name__ == "__main__":
    unittest.main()
