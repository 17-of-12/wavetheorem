#!/usr/bin/env python3
"""Regression tests for the `l1-dataflow` gate section (scripts/cpu-only-check.sh).

What it guards, in one line: on 2026-12-12 the C1 arm-B program
(loom-optimized tools/c2/c1-fixtures-20261212/programs/variant-l1.loom, e47eac5e...) passed
the L1 equivalence gate 12/12 bit-identically while its producer kernel
`@g_ink_attn_rel_slab` had zero launch sites and the reader read past a 65,536-byte weight
view -- a defect no gate in either repo could see. The section added for it
(`scripts/cpu-only-check.sh`, section `l1-dataflow`) runs
loom-optimized's tools/c2/l1-dataflow-20261212/l1-dataflow-check.py, and these tests are its
anti-vacuous half: every one of them fails if the tool stops reading, stops comparing against
its registry, or starts agreeing.

The tool lives in the loom-optimized tree (that is where its programs live); this repo is its
consumer. Resolution order matches the shell helper `l1_dataflow_check_path` in
scripts/cpu-only-check.sh: $L1_DATAFLOW_CHECK, then $LOOM_OPTIMIZED_DIR, then the sibling
checkout. The tests skip (loudly, via unittest) only when no checkout of that tool exists at
all -- on a tree that has it they really run the checks.
"""

from __future__ import annotations

import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

LK_ROOT = Path(__file__).resolve().parents[1]


def find_check() -> Path | None:
    """Same resolution order as the gate section's l1_dataflow_check_path()."""
    cands = []
    if os.environ.get("L1_DATAFLOW_CHECK"):
        cands.append(Path(os.environ["L1_DATAFLOW_CHECK"]))
    if os.environ.get("LOOM_OPTIMIZED_DIR"):
        cands.append(Path(os.environ["LOOM_OPTIMIZED_DIR"])
                     / "tools/c2/l1-dataflow-20261212/l1-dataflow-check.py")
    cands.append(Path("[project-home]/projects/loom-optimized"
                      "/tools/c2/l1-dataflow-20261212/l1-dataflow-check.py"))
    cands.append(LK_ROOT.parent / "loom-optimized"
                 / "tools/c2/l1-dataflow-20261212/l1-dataflow-check.py")
    for c in cands:
        if c.is_file():
            return c
    return None


CHECK = find_check()


@unittest.skipIf(CHECK is None,
                 "l1-dataflow-check.py not present (set L1_DATAFLOW_CHECK or "
                 "LOOM_OPTIMIZED_DIR): the gate section skips too, so nothing to test here")
class TestL1DataflowCheck(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.check = CHECK
        cls.campaign = CHECK.parent
        spec = importlib.util.spec_from_file_location("l1_dataflow_check", CHECK)
        cls.mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(cls.mod)

    def run_check(self, *argv: str) -> subprocess.CompletedProcess:
        return subprocess.run([sys.executable, str(self.check), *argv],
                              capture_output=True, text=True, timeout=1800)

    def write_registry(self, tmp: Path, entries: list[dict]) -> Path:
        reg = tmp / "programs.json"
        reg.write_text(json.dumps({"schema": "l1-dataflow/programs/1",
                                   "campaign": "test", "programs": entries}))
        return reg

    def tiny_program_entry(self, tmp: Path, text: str, expect: str = "PASS") -> dict:
        """Register the tool's own BASE control as a program in `tmp`, hashed as written."""
        import hashlib
        prog = tmp / "tiny.loom"
        prog.write_text(text)
        return {"role": "tiny", "path": str(prog),
                "sha256": hashlib.sha256(prog.read_bytes()).hexdigest(),
                "description": "test fixture", "expect": {"result": expect}}

    # -- 1 -------------------------------------------------------------------
    def test_selftest_passes(self):
        """The built-in controls must pass: base PASS, the C1 shape in miniature FAIL
        (both codes), orphan PASS, static/dynamic/template overruns FAIL, and every
        registered program's verdict re-derived. A parser regression that made the tool
        read nothing would fail here -- `--all` alone would still print a plausible table."""
        r = self.run_check("--selftest")
        self.assertEqual(r.returncode, 0, msg=r.stdout + r.stderr)
        self.assertIn("SELFTEST PASS", r.stdout)
        self.assertIn("C1 shape in miniature", r.stdout)

    # -- 2 -------------------------------------------------------------------
    def test_registered_verdicts_are_reproduced(self):
        """--all must reproduce every registered verdict, so the deployed program is
        asserted green and the C1 arm-B program is asserted BROKEN: an unbroken tool that
        quietly stopped reporting the C1 defect fails this test by name."""
        r = self.run_check("--all")
        self.assertEqual(r.returncode, 0, msg=r.stdout + r.stderr)
        self.assertIn("deployed-apu: PASS", r.stdout)
        self.assertIn("c1-arm-b: FAIL", r.stdout)
        for code in ("DEAD_PRODUCER", "BINDING_TOO_SMALL"):
            self.assertIn(code, r.stdout)

    # -- 3 -------------------------------------------------------------------
    def test_sha256_drift_is_a_named_failure(self):
        """A registered file whose bytes moved must fail with the named message, never
        silently re-register itself (the arena-pairs.json doctrine)."""
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td)
            entry = self.tiny_program_entry(tmp, self.mod.BASE, "PASS")
            entry["sha256"] = "0" * 64
            reg = self.write_registry(tmp, [entry])
            r = self.run_check("--all", "--registry", str(reg))
            self.assertNotEqual(r.returncode, 0, msg=r.stdout + r.stderr)
            self.assertIn("is not the registered", r.stdout)

    # -- 4 -------------------------------------------------------------------
    def test_verdict_move_is_a_named_failure(self):
        """If a registered expectation stops matching the derived result, the section
        fails: the C1 arm-B entry being registered as FAIL is an assertion, not a default."""
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td)
            reg = self.write_registry(tmp, [self.tiny_program_entry(tmp, self.mod.BASE,
                                                                    "FAIL")])
            r = self.run_check("--all", "--registry", str(reg))
            self.assertNotEqual(r.returncode, 0, msg=r.stdout + r.stderr)
            self.assertIn("result PASS, registered FAIL", r.stdout)

    # -- 5 -------------------------------------------------------------------
    def test_missing_registered_path_is_a_failure_not_a_skip(self):
        """A registered path that vanished is a named failure (the same class the audit
        called defect 1: a section that disappears from the receipt instead of failing)."""
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td)
            reg = self.write_registry(tmp, [{"role": "ghost", "path": str(tmp / "gone.loom"),
                                             "sha256": "0" * 64, "description": "absent",
                                             "expect": {"result": "PASS"}}])
            r = self.run_check("--all", "--registry", str(reg))
            self.assertNotEqual(r.returncode, 0, msg=r.stdout + r.stderr)
            self.assertIn("does not exist", r.stdout)

    # -- 6 -------------------------------------------------------------------
    def test_gate_section_actually_invokes_the_tool(self):
        """The dispatch site and the section body must exist and must call the resolver and
        the tool -- test_gate_shape.py proves names pair up; this proves the section is not
        an empty body that green-lights whatever it likes."""
        sh = (LK_ROOT / "scripts" / "cpu-only-check.sh").read_text()
        self.assertIn('run_section "l1-dataflow"     core      sec_l1_dataflow', sh)
        body = sh.split("sec_l1_dataflow()", 1)[1]
        self.assertIn("l1_dataflow_check_path", body)
        self.assertIn('python3 "$check" --selftest', body)
        self.assertIn('python3 "$check" --all', body)
        # absent tool must be a loud skip, not a pass: exit 3 with a SKIP marker.
        self.assertIn("return 3", body)


if __name__ == "__main__":
    unittest.main()
