#!/usr/bin/env python3
"""Read-side KV agreement as a claim obligation (ADR-019, docs/32).

The theorem Lark.KvReadAgree.kv_agree_iff (writer/reader address agreement iff
the row-byte constants are equal, with a constructive mismatch witness) is a
landed module nothing checks unless the gate enforces it. This suite checks the
obligation, not the theorem:

* both bound packages (kvstore-paged-f16, kvstore-paged-f16-live) carry the
  kv_read_agreement claim with a proof override naming the verifier tree, and
  the checker discovers exactly those two;
* the override validator refuses an override that names any other tree (a
  claim cannot launder a main-tree statement through the verifier route);
* the challenge comparator routes the claim out of the main-tree twin set with
  a pin-verified note (the CLI's own verdicts carry it);
* the recorded invocations produce the verdicts the scope strings promise:
  COVERED at the package-convention shape, NOT_COVERED on an e4m3 dtype --
  the refusal is the evidence the exclusions bite;
* the checker's --selftest passes: every negative control (pin drift,
  undeclared theorem, scope overreach, dropped exclusion, axiom breach,
  malformed override) fires with its named code. A gate that cannot fail is
  not a gate (the fail-closed rule scripts/patch-drift.py cites as ADR-021).

The Lean legs (module build, elaboration, axiom bar, full source pin) run in
the gate section `kvread-agree`; the one test here that touches Lean is
skipped where lean is not on PATH, so the suite stays usable off-venv.
"""

from __future__ import annotations

import importlib.util
import json
import os
import shutil
import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CHECKER = ROOT / "scripts" / "kvread-agree-check.py"
F16_PKG = ROOT / "kernels" / "kvstore-paged-f16"
LIVE_PKG = ROOT / "kernels" / "kvstore-paged-f16-live"
COVERED_INVOCATION = ROOT / "fixtures" / "invocations" / "kvstore-paged-f16.kvread-agree.json"
E4M3_INVOCATION = ROOT / "fixtures" / "invocations" / "kvstore-paged-f16.kvread-agree.e4m3.json"


def _load_checker():
    spec = importlib.util.spec_from_file_location("kvread_agree_check", CHECKER)
    assert spec and spec.loader
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def _lean_on_path() -> bool:
    env = dict(os.environ)
    elan = Path.home() / ".elan" / "bin"
    if elan.is_dir():
        env["PATH"] = f"{elan}:{env.get('PATH', '')}"
    return shutil.which("lean", path=env["PATH"]) is not None


class TestDiscovery(unittest.TestCase):
    def setUp(self):
        self.mod = _load_checker()

    def test_both_bound_packages_carry_the_claim(self):
        claims = self.mod.bound_claims()
        rels = sorted(rel for rel, _ in claims)
        self.assertEqual(rels, [
            "kernels/kvstore-paged-f16-live/certificates/manifest.json",
            "kernels/kvstore-paged-f16/certificates/manifest.json",
        ])
        for rel, claim in claims:
            self.assertEqual(claim["property"], "kv_read_agreement")
            self.assertEqual(claim["theorem"], "kv_agree_iff")
            self.assertEqual(claim["proof"]["tree"], "lark-verifier")

    def test_override_validator_refuses_any_other_tree(self):
        good = {"tree": "lark-verifier", "module": "Lark.KvReadAgree",
                "source": "lean/Lark/KvReadAgree.lean", "sha256": "0" * 64}
        self.mod.validate_override("kv_read_agreement", good)  # must not raise
        for bad in (
            dict(good, tree="lean-kernel"),          # main-tree laundering attempt
            dict(good, tree="main-tree"),
            {"module": "Lark.KvReadAgree"},           # tree missing
            "not-a-dict",
        ):
            with self.assertRaises(self.mod.Failure):
                self.mod.validate_override("kv_read_agreement", bad)


    def test_intake_routes_a_well_formed_override_and_refuses_a_malformed_one(self):
        # ADR-019 routing at the source-extraction binding stage: a well-formed
        # verifier override routes the claim out of the allowlist check (its
        # substance is carried by the comparator + kvread-agree-check), and a
        # malformed override is a named refusal, never a silent exclusion.
        sys.path.insert(0, str(ROOT / "python"))
        import wavetheorem.intake as intake
        good = {"tree": "lark-verifier", "module": "Lark.KvReadAgree",
                "source": "lean/Lark/KvReadAgree.lean", "sha256": "0" * 64}
        self.assertIsNone(intake._verifier_override_defect("kv_read_agreement", good))
        for proof, want in (
            (dict(good, tree="main-tree"), "lark-verifier"),
            ({k: v for k, v in good.items() if k != "sha256"}, "missing"),
            (dict(good, extra=1), "unknown key"),
            ("not-a-dict", "must be an object"),
            (dict(good, sha256="XYZ"), "64 hex"),
        ):
            got = intake._verifier_override_defect("kv_read_agreement", proof)
            self.assertIsNotNone(got, f"{proof!r} routed instead of refused")
            self.assertIn(want, got)


class TestComparatorRouting(unittest.TestCase):
    def test_cli_routes_the_claim_with_a_pin_note(self):
        manifest = json.loads((F16_PKG / "certificates" / "manifest.json").read_text())
        pin = [c for c in manifest["claims"] if c["property"] == "kv_read_agreement"][0][
            "proof"]["sha256"]
        proc = subprocess.run(
            [sys.executable, str(ROOT / "python" / "wavetheorem" / "cli.py"), "challenge"],
            capture_output=True, text=True, timeout=600, cwd=str(ROOT))
        self.assertEqual(proc.returncode, 0, proc.stdout[-2000:] + proc.stderr[-2000:])
        self.assertIn("kv_read_agreement: kv_agree_iff -> LarkKvReadAgree.kv_agree_iff",
                      proc.stdout)
        self.assertIn(f"pin {pin[:12]}", proc.stdout)
        self.assertIn("routed to scripts/kvread-agree-check.py", proc.stdout)


class TestInvocationVerdicts(unittest.TestCase):
    def _verdicts(self, invocation: Path) -> dict:
        proc = subprocess.run(
            [sys.executable, str(ROOT / "scripts" / "check-claim-scope.py"),
             "--manifest", str(F16_PKG / "certificates" / "manifest.json"),
             "--invocation", str(invocation)],
            capture_output=True, text=True, timeout=120, cwd=str(ROOT))
        self.assertEqual(proc.returncode, 0, proc.stdout[-2000:] + proc.stderr[-2000:])
        report = json.loads(proc.stdout)
        bound = [r for r in report["results"] if r["property"] == "kv_read_agreement"]
        self.assertEqual(len(bound), 1)
        return bound[0]

    def test_convention_shape_is_covered(self):
        row = self._verdicts(COVERED_INVOCATION)
        self.assertEqual(row["verdict"], "COVERED")
        for dim, verdict in row["dimensions"].items():
            self.assertEqual(verdict, "COVERED", f"{dim}: {verdict}")

    def test_e4m3_dtype_is_not_covered(self):
        row = self._verdicts(E4M3_INVOCATION)
        self.assertEqual(row["verdict"], "NOT_COVERED")
        dims = [reason["dimension"] for reason in row["reasons"]]
        self.assertIn("dtypes", dims)


def _verifier_tree():
    """The pinned verifier checkout, or None. Both legs of this file need it: the checker
    skips on its absence (exit 3, by design) and the selftest's module-backed controls
    cannot fire without it. A published export and a fresh `git worktree` both lack it --
    tmp/lark and third_party/lark are not in the index -- so the tests skip by name instead
    of failing a tree that was never asked to carry it (docs/50 row 91)."""
    for rel in ("third_party/lark", "tmp/lark"):
        p = ROOT / rel
        if p.is_dir():
            return p
    return None


_VERIFIER = _verifier_tree()


@unittest.skipUnless(_VERIFIER, "no pinned verifier checkout (third_party/lark, tmp/lark)")
class TestCheckerSelftest(unittest.TestCase):
    def test_selftest_passes_and_every_control_fires(self):
        proc = subprocess.run(
            [sys.executable, str(CHECKER), "--selftest"],
            capture_output=True, text=True, timeout=300, cwd=str(ROOT))
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        self.assertIn("all controls fired as required", proc.stdout)
        for code in ("CLAIM_PROOF_PIN_DRIFT", "THEOREM_NOT_DECLARED", "SCOPE_STRING",
                     "CLAIM_PROOF_MALFORMED", "axiom_bar", "discovery"):
            self.assertIn(code, proc.stdout, f"control {code} did not fire")


@unittest.skipUnless(_lean_on_path() and _VERIFIER,
                     "lean not on PATH, or no pinned verifier checkout")
class TestLeanLegs(unittest.TestCase):
    def test_full_check_passes_on_both_claims(self):
        proc = subprocess.run(
            [sys.executable, str(CHECKER)],
            capture_output=True, text=True, timeout=300, cwd=str(ROOT),
            env={**os.environ, "PATH": f"{Path.home() / '.elan' / 'bin'}:{os.environ.get('PATH', '')}"})
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        self.assertIn("all agreed", proc.stdout)
        self.assertIn("2 bound claim(s) checked", proc.stdout)


if __name__ == "__main__":
    unittest.main()