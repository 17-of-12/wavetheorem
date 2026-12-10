#!/usr/bin/env python3
"""Claim-scope tests (docs/41, scripts/check-claim-scope.py).

The point of this suite is that the scope of a claim stops being prose and
becomes a checkable object, so the three verdicts have to be exercised, not
described:

* NOT_COVERED -- the hand-found mismatch, reproduced mechanically. The
  deployed g_dsp_zero_state invocation (grid parametric in %blocks over
  [1, 1024], block 256 -- the shape recorded in the inkling
  CERTIFICATION.md "Scope, which is the remaining gap" section) is
  NOT_COVERED by all five of that kernel's `demo shape (task.json)`
  proved_concrete claims. Before the vocabulary existed this was a paragraph
  a human had to remember; now it is an assertion.
* COVERED -- the same manifest against the invocation the certificate was
  actually produced at (grid 1, block 256, wave 32, float32): COVERED.
* UNKNOWN -- a dimension either side does not state. The claim is not
  silently marked covered; the report says which dimension it could not read.
  Covered twice: an invocation record with an unstated block, and the
  q3-flash2-ts2-rdna4 intake manifest whose claims declare no shape at all.

Plus the schema half: every kernels/*/certificates/manifest.json must still
validate (the gate section), the migration must have preserved every claim's
status, and the negative controls in the script's own self-test must still be
refused.
"""

from __future__ import annotations

import importlib.util
import json
import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CHECKER = ROOT / "scripts" / "check-claim-scope.py"
INVOCATION_DIR = ROOT / "fixtures" / "invocations"

_spec = importlib.util.spec_from_file_location("check_claim_scope", CHECKER)
ccs = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(ccs)

# Every claim in the tree, exactly as it stood before the structured-scope
# migration. The migration was allowed to restructure `scope` and nothing
# else: a status that moves without a new certificate is the failure this
# catches. Claims ADDED after the migration are allowed - the 2026-12-07
# stride-agreement records added three - but an added asserting claim must
# name its theorem, checked by test_migration_preserved_every_status below.
CLAIMS_BEFORE_MIGRATION = {
    "kernels/_template/certificates/manifest.json": [
        ["bounds_in_allocation", "not_attempted"],
        ["race_freedom", "not_attempted"],
        ["coverage_exactly_once", "not_attempted"],
        ["preserves_outside", "not_attempted"],
    ],
    "kernels/g_dsp_zero_state/certificates/manifest.json": [
        ["bounds_in_allocation", "proved_concrete"],
        ["race_freedom", "proved_concrete"],
        ["coverage_exactly_once", "proved_concrete"],
        ["value_matches_spec", "proved_concrete"],
        ["preserves_outside", "proved_concrete"],
    ],
    "kernels/kvstore-paged-f16/certificates/manifest.json": [
        ["address_equivalence", "proved_symbolic"],
        ["bounds_in_allocation", "proved_symbolic"],
        ["byte_range_valid", "proved_symbolic"],
        ["race_freedom", "unsupported"],
        ["numerical_bitwise", "proved_symbolic"],
    ],
    "kernels/kvstore-paged-f16-live/certificates/manifest.json": [
        ["address_equivalence", "proved_symbolic"],
        ["bounds_in_allocation", "proved_symbolic"],
        ["byte_range_valid", "proved_symbolic"],
        ["race_freedom", "unsupported"],
        ["numerical_bitwise", "proved_symbolic"],
    ],
    "kernels/kvstore-paged-indirect/certificates/manifest.json": [
        ["unique_writer", "proved_symbolic"],
        ["coverage_exactly_once", "proved_symbolic"],
        ["bounds_in_allocation", "not_attempted"],
        ["race_freedom", "not_attempted"],
        ["value_matches_spec", "not_attempted"],
        ["preserves_outside", "proved_symbolic"],
    ],
    "kernels/q3-flash2-ts2-rdna4/certificates/manifest.json": [
        ["bounds_in_allocation", "not_attempted"],
        ["race_freedom", "not_attempted"],
        ["coverage_exactly_once", "not_attempted"],
        ["preserves_outside", "not_attempted"],
    ],
    "kernels/slot-copy-reduced/certificates/manifest.json": [
        ["bounds_in_allocation", "proved_concrete"],
        ["coverage_exactly_once", "proved_concrete"],
        ["race_freedom", "proved_concrete"],
    ],
    "kernels/strata-r9700/certificates/manifest.json": [
        ["bounds_in_allocation", "not_attempted"],
        ["numerical_error_bound", "not_attempted"],
        ["race_freedom", "not_attempted"],
        ["coverage_exactly_once", "not_attempted"],
    ],
}


def run_checker(*args: str) -> tuple:
    proc = subprocess.run([sys.executable, str(CHECKER), *args], capture_output=True, text=True)
    return proc.returncode, proc.stdout + proc.stderr


class CheckSchemasTests(unittest.TestCase):
    """The gate section: every manifest validates, with no exemptions."""

    def test_every_manifest_validates(self):
        rc, out = run_checker("--check-schemas")
        self.assertEqual(rc, 0, out)
        self.assertEqual(len(ccs.find_manifests(ROOT)), len(CLAIMS_BEFORE_MIGRATION))
        self.assertIn(f"{len(CLAIMS_BEFORE_MIGRATION)} manifests, 0 invalid", out)

    def test_migration_preserved_every_status(self):
        # The no-movement core is exact: every pre-migration claim still stands
        # with its status - a pair that vanished or moved is the failure this
        # catches. Additions are allowed (the lock predates the 2026-12-07
        # stride-agreement records), but an added ASSERTING claim must name its
        # theorem, so an addition cannot be an unbacked status.
        asserting = {"proved_symbolic", "proved_concrete", "tested", "refuted"}
        for rel, expected in CLAIMS_BEFORE_MIGRATION.items():
            with self.subTest(manifest=rel):
                claims = json.loads((ROOT / rel).read_text())["claims"]
                actual = [[c["property"], c["status"]] for c in claims]
                for pair in expected:
                    self.assertIn(
                        pair, actual,
                        f"{rel}: pre-migration claim {pair} vanished or moved",
                    )
                historical = {tuple(p) for p in expected}
                for c in claims:
                    if ((c["property"], c["status"]) not in historical
                            and c.get("status") in asserting):
                        self.assertIsInstance(
                            c.get("theorem"), str,
                            f"{rel}: added claim {c['property']!r} names no theorem",
                        )
                        self.assertTrue(c["theorem"].strip())

    def test_every_claim_carries_a_structured_scope_with_a_note(self):
        for rel in CLAIMS_BEFORE_MIGRATION:
            with self.subTest(manifest=rel):
                for claim in json.loads((ROOT / rel).read_text())["claims"]:
                    scope = claim["scope"]
                    self.assertIsInstance(scope, dict, f"{rel}: {claim['property']} scope is not structured")
                    self.assertTrue(scope["note"].strip(), f"{rel}: {claim['property']} has an empty note")
                    self.assertEqual(ccs.scope_errors(scope), [], f"{rel}: {claim['property']} scope invalid")

    def test_legacy_string_scope_still_validates(self):
        """Un-migrated packages keep working: a string scope is still legal."""
        doc = json.loads((ROOT / "kernels" / "_template" / "certificates" / "manifest.json").read_text())
        doc["claims"][0]["scope"] = "a legacy free-text scope"
        self.assertEqual(ccs.schema_errors(doc, "kernel-package.schema.json"), [])

    def test_checker_refuses_a_bad_manifest(self):
        """The section is not vacuous: break a scope and it goes red (trap: a
        gate that always passes teaches everyone to ignore it)."""
        import tempfile, shutil, os
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            shutil.copytree(ROOT / "kernels", root / "kernels")
            shutil.copytree(ROOT / "schemas", root / "schemas")
            path = root / "kernels" / "_template" / "certificates" / "manifest.json"
            doc = json.loads(path.read_text())
            doc["claims"][0]["status"] = "proved_by_vibes"
            path.write_text(json.dumps(doc, indent=2))
            self.assertTrue(any("not in" in e for e in ccs.manifest_errors(path)),
                            "an unknown claim status must be refused")


class InvocationRecordTests(unittest.TestCase):
    def test_every_recorded_invocation_is_well_formed(self):
        for path in sorted(INVOCATION_DIR.glob("*.json")):
            with self.subTest(invocation=path.name):
                self.assertEqual(ccs.invocation_errors(json.loads(path.read_text())), [])

    def test_envelope_rules(self):
        good = json.loads((INVOCATION_DIR / "g_dsp_zero_state.demo.json").read_text())
        for key in ("kernel_id", "source", "target", "scope"):
            with self.subTest(missing=key):
                broken = {k: v for k, v in good.items() if k != key}
                self.assertTrue(ccs.invocation_errors(broken), f"missing {key} must be refused")

    def test_kernel_mismatch_is_an_error_not_a_verdict(self):
        manifest = json.loads((ROOT / "kernels/g_dsp_zero_state/certificates/manifest.json").read_text())
        inv = json.loads((INVOCATION_DIR / "g_ink_attention_flash2_ts2_rdna4.demo.json").read_text())
        with self.assertRaises(ValueError):
            ccs.check(manifest, inv)


class VerdictTests(unittest.TestCase):
    """The three verdicts, from the recorded cases in the script's self-test."""

    def verdict_for(self, manifest_rel, invocation_rel) -> dict:
        report = ccs.check(json.loads((ROOT / manifest_rel).read_text()),
                           json.loads((ROOT / invocation_rel).read_text()), manifest_rel)
        return {r["property"]: r for r in report["results"]}

    def test_all_selftest_cases_produce_the_recorded_answer(self):
        rc, out = run_checker("--selftest")
        self.assertEqual(rc, 0, out)
        self.assertIn("self-test OK", out)
        self.assertNotIn("FAIL", out)

    def test_deployed_invocation_not_covered_by_the_demo_shape_claims(self):
        """The hand-found finding, as a test (inkling CERTIFICATION.md)."""
        results = self.verdict_for("kernels/g_dsp_zero_state/certificates/manifest.json",
                                   "fixtures/invocations/g_dsp_zero_state.deployed.json")
        self.assertEqual(len(results), 5)
        for prop, r in results.items():
            with self.subTest(property=prop):
                self.assertEqual(r["status"], "proved_concrete")
                self.assertEqual(r["verdict"], "NOT_COVERED")
                self.assertEqual(r["scope_note"], "demo shape (task.json)")
                self.assertEqual(r["dimensions"]["grid"], "NOT_COVERED")
                self.assertEqual(r["dimensions"]["block"], "COVERED")
                self.assertIn("claim covers 1; invocation is 1..1024 (parametric)",
                              json.dumps(r["reasons"]))

    def test_the_certified_invocation_is_covered(self):
        results = self.verdict_for("kernels/g_dsp_zero_state/certificates/manifest.json",
                                   "fixtures/invocations/g_dsp_zero_state.demo.json")
        self.assertEqual({r["verdict"] for r in results.values()}, {"COVERED"})
        self.assertEqual({d: v for d, v in next(iter(results.values()))["dimensions"].items()},
                         {d: "COVERED" for d in ("target", "grid", "block", "warp", "dtypes", "aliasing", "in_place")})

    def test_unstated_dimension_is_unknown_never_covered(self):
        results = self.verdict_for("kernels/g_dsp_zero_state/certificates/manifest.json",
                                   "fixtures/invocations/g_dsp_zero_state.block_unstated.json")
        self.assertEqual({r["verdict"] for r in results.values()}, {"UNKNOWN"})
        one = next(iter(results.values()))
        self.assertEqual(one["dimensions"]["grid"], "COVERED")
        self.assertEqual(one["dimensions"]["block"], "UNKNOWN")
        self.assertIn("invocation does not state block", json.dumps(one["reasons"]))

    def test_scope_declaring_nothing_is_unknown_never_covered(self):
        """A not_attempted intake package states no shape: UNKNOWN, and the
        reason names the target it cannot resolve either."""
        results = self.verdict_for("kernels/q3-flash2-ts2-rdna4/certificates/manifest.json",
                                   "fixtures/invocations/g_ink_attention_flash2_ts2_rdna4.demo.json")
        self.assertEqual({r["verdict"] for r in results.values()}, {"UNKNOWN"})
        self.assertIn("manifest declares no targets", json.dumps(next(iter(results.values()))["reasons"]))

    def test_not_covered_beats_unknown(self):
        """Precedence: one provably-outside dimension decides the claim even
        when another dimension is unreadable -- the report still names both."""
        manifest = json.loads((ROOT / "kernels/g_dsp_zero_state/certificates/manifest.json").read_text())
        inv = json.loads((ROOT / "fixtures/invocations/g_dsp_zero_state.deployed.json").read_text())
        inv["scope"]["warp"] = {"known": False}
        report = ccs.check(manifest, inv, "kernels/g_dsp_zero_state/certificates/manifest.json")
        one = report["results"][0]
        self.assertEqual(one["verdict"], "NOT_COVERED")
        self.assertEqual(one["dimensions"]["warp"], "UNKNOWN")
        self.assertEqual(one["dimensions"]["grid"], "NOT_COVERED")

    def test_wrong_target_is_not_covered(self):
        results = self.verdict_for("kernels/g_dsp_zero_state/certificates/manifest.json",
                                   "fixtures/invocations/g_dsp_zero_state.gfx1151.json")
        self.assertEqual({r["verdict"] for r in results.values()}, {"NOT_COVERED"})
        self.assertEqual(next(iter(results.values()))["dimensions"]["target"], "NOT_COVERED")

    def test_a_claim_covering_a_range_covers_an_instantiation_inside_it(self):
        """The lift the deployed kernel actually needs: a claim covering grid
        1..1024 covers the grid-1 invocation, and one covering grid 1 does not
        cover the range."""
        wide = {"known": True, "parametric": True, "min": 1, "max": 1024}
        one = {"known": True, "parametric": False, "min": 1, "max": 1}
        eight = {"known": True, "parametric": False, "min": 8, "max": 8}
        self.assertEqual(ccs.compare_dimension("grid", wide, one)[0], "COVERED")
        self.assertEqual(ccs.compare_dimension("grid", one, eight)[0], "NOT_COVERED")
        self.assertEqual(ccs.compare_dimension("grid", one, one)[0], "COVERED")
        # a set-valued parameter does not cover a value outside the set
        b_set = {"known": True, "parametric": True, "one_of": [1024, 2048]}
        b_other = {"known": True, "parametric": True, "one_of": [1536]}
        self.assertEqual(ccs.compare_dimension("grid", b_set, b_other)[0], "NOT_COVERED")


class SchemaVocabularyTests(unittest.TestCase):
    """The vocabulary refuses the shapes that would silently over-claim."""

    def test_every_negative_control_in_the_script_is_refused(self):
        self.assertTrue(ccs.NEGATIVE_SCHEMA_CASES, "no negative controls defined")
        for name, scope, substring in ccs.NEGATIVE_SCHEMA_CASES:
            with self.subTest(case=name):
                errs = ccs.claim_errors([{"property": "bounds_in_allocation", "scope": scope,
                                          "status": "proved_concrete"}], f"test[{name}]")
                self.assertTrue(any(substring in e for e in errs), json.dumps(errs)[:300])

    def test_unknown_is_the_only_way_to_leave_a_dimension_blank(self):
        """A dimension is either stated or exactly {"known": false} -- there is
        no third spelling, and no default is ever inferred."""
        self.assertEqual(ccs.numeric_dim_errors("grid", {"known": False}, "x"), [])
        self.assertEqual(ccs.numeric_dim_errors("block", {"known": False}, "x"), [])
        self.assertEqual(ccs.value_set_errors("in_place", {"known": False}, "x", bool), [])
        for bad in ({"known": False, "min": 1}, {"known": None}, {}, {"known": True}):
            with self.subTest(spec=bad):
                self.assertTrue(ccs.numeric_dim_errors("grid", bad, "x"),
                                f"{bad} must not be accepted as a dimension")


if __name__ == "__main__":
    unittest.main()
