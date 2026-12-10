#!/usr/bin/env python3
"""Regression tests for the loom-bridge check_split_diff.py gate.

Regression (2026-12-03, arm-C L1 pair): when base and variant outputs
are bitwise identical (zero differing elements), percentile() returns
None and the summary print formatted act['p99_abs'] with :.3e, raising
"TypeError: unsupported format string passed to NoneType.__format__"
AFTER the JSON was written (the JSON itself correctly says pass:true),
so the pair run exited non-zero and a gate or scripted window treated
the pass as a failed check. Fix: the summary line formats percentiles
through the None-safe f3e() helper, which prints 'n/a'.

These tests are pure CPU (synthetic .raw inputs, subprocess run of the
gate); they need no QUAL environment, emulator, or built harness.
"""

from __future__ import annotations

import importlib.util
import json
import re
import struct
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = (ROOT / "scripts" / "rocjitsu-qual" / "loom-bridge"
          / "check_split_diff.py")

# The script under test lives in the bridge tree, which the published export excludes
# (.publish/exclude.txt: the 193-file rocjitsu tree). Collection must skip, not explode:
# a published tree is a deliberate subset, and the first publish died on this import.
if not SCRIPT.is_file():
    import pytest
    pytest.skip("scripts/rocjitsu-qual/loom-bridge is not part of this tree "
                "(excluded from the published export)", allow_module_level=True)

_spec = importlib.util.spec_from_file_location("check_split_diff", SCRIPT)
csd = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(csd)

FILL = b"\x5a\x5a\x5a\x5a"
P99_NUM = re.compile(r"p99=\d\.\d{3}e[+-]\d+")


def f32(x: float) -> bytes:
    return struct.pack("<f", x)


def live_value(tok: int, h: int, sp: int) -> float:
    # finite, never the 0x5A fill float
    return 1.0 + ((tok * 97 + h * 7 + sp) % 251) * 0.001


def cell_bytes(kind: str, sh: dict, own, tok: int, h: int, sp: int) -> bytes:
    """Value of one (tok,h,sp) cell in a synthetic workdir."""
    if kind == "split":
        return f32(live_value(tok, h, sp)) if sp < sh["s_eff"] else FILL
    owner = own.get(tok)
    if owner is None:
        return FILL  # fill class: no span owns this row
    if sp < owner[1]:
        return f32(live_value(tok, h, sp))  # live class
    return f32(0.0)  # zeroed class: written, bitwise-equal, not FILL


def build_workdir(outdir: Path, shape: str, mutate: bool = False):
    """Write pm/pl/po .raw for `shape` under outdir.

    mutate=True perturbs one live pm element (variant vs base).
    """
    sh = csd.SHAPES[shape]
    kind = sh["kind"]
    n_h, n_sp = 24, 256
    tokens = 1 if kind == "split" else sh["tokens"]
    own = None if kind == "split" else csd.owner_map(sh["spans_spec"],
                                                     tokens)
    outdir.mkdir(parents=True, exist_ok=True)
    for name, po in (("pm", False), ("pl", False), ("po", True)):
        n_tail = 32 * 4 if po else 1
        with open(outdir / (name + ".raw"), "wb") as f:
            for tok in range(tokens):
                for h in range(n_h):
                    for sp in range(n_sp):
                        for t in range(n_tail):
                            if mutate and name == "pm" and not po \
                                    and tok == h == sp == t == 0:
                                f.write(f32(live_value(tok, h, sp) + 0.5))
                            else:
                                f.write(
                                    cell_bytes(kind, sh, own, tok, h, sp))


def run_gate(base: Path, variant: Path, out: Path, shape: str):
    return subprocess.run(
        [sys.executable, str(SCRIPT), shape,
         "--base", str(base), "--variant", str(variant), "--out", str(out)],
        capture_output=True, text=True)


class F3eTest(unittest.TestCase):
    def test_none_and_value(self):
        self.assertEqual(csd.f3e(None), "n/a")
        self.assertEqual(csd.f3e(0.0), "0.000e+00")
        self.assertEqual(csd.f3e(1.5), "1.500e+00")


class IdenticalOutputsTest(unittest.TestCase):
    """Base and variant bitwise identical: must print n/a and exit 0."""

    def _identical(self, shape: str):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            base, variant, out = root / "base", root / "variant", \
                root / "diff.json"
            build_workdir(base, shape)
            build_workdir(variant, shape)  # byte-identical
            r = run_gate(base, variant, out, shape)
            self.assertEqual(r.returncode, 0,
                             f"rc={r.returncode}\nstdout:{r.stdout}"
                             f"\nstderr:{r.stderr}")
            self.assertIn("pass=True", r.stdout)
            self.assertIn("p99=n/a", r.stdout)
            report = json.loads(out.read_text())
            self.assertTrue(report["pass"])
            for a in report["arrays"]:
                act = a["active"]
                self.assertEqual(act["differing"], 0)
                self.assertIsNone(act["p99_abs"])
                self.assertTrue(a["ok"])

    def test_l1_4sess(self):
        # the incident shape (arm-C L1 pair, 2026-12-03)
        self._identical("l1-4sess")

    def test_split_p128(self):
        # split shape: untouched region is the FILL path
        self._identical("split-p128")


class DifferingOutputsTest(unittest.TestCase):
    """One live pm element differs: p99 prints a number, still passes."""

    def test_l1_4sess(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            base, variant, out = root / "base", root / "variant", \
                root / "diff.json"
            build_workdir(base, "l1-4sess")
            build_workdir(variant, "l1-4sess", mutate=True)
            r = run_gate(base, variant, out, "l1-4sess")
            self.assertEqual(r.returncode, 0,
                             f"rc={r.returncode}\nstdout:{r.stdout}"
                             f"\nstderr:{r.stderr}")
            self.assertIn("pass=True", r.stdout)
            # only pm was mutated: its line carries a numeric p99, while
            # the still-identical pl/po lines correctly print n/a
            pm_line = next(l for l in r.stdout.splitlines()
                           if l.strip().startswith("pm:"))
            self.assertNotIn("p99=n/a", pm_line)
            self.assertRegex(pm_line, P99_NUM)
            report = json.loads(out.read_text())
            pm = report["arrays"][0]
            self.assertEqual(pm["active"]["differing"], 1)
            self.assertAlmostEqual(pm["active"]["max_abs"], 0.5, places=6)


if __name__ == "__main__":
    unittest.main()
