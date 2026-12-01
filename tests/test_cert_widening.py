#!/usr/bin/env python3
"""Certificate checks for the WP-016 spine widening.

WP-016 widened the *positions* a certificate may cite (`add`, `mul`, `shl` plus
now `sub`, `and`, `or`, `shr`); it did not change the certificate schema, whose
path language was already `l`/`r`. So the regressions to guard here are the ones
the widening could plausibly cause:

* the schema must stay strict — a certificate cannot smuggle in a field the
  schema does not declare, at the top level or inside a step;
* the provenance half of `check-cert` must still refuse a rule id the registry
  does not pin (`pure.mul_pow2_to_shl.k3` is a sound rule *function* that the
  registry deliberately does not authorise);
* the existing certificate must still validate, and `rules --check` must still
  agree with the Lean registry while publishing the widened spine.

Scratch lives in the repo-local, gitignored `tmp/` rather than `/tmp`: a scratch
directory that lives next to the repo is inspectable after a failure, and `/tmp`
on shared hosts is the first thing to fill up and break someone else's run.
"""

from __future__ import annotations

import json
import shutil
import subprocess
import sys
import time
import tomllib
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CLI = ROOT / "python" / "wavetheorem" / "cli.py"
FIXTURE = ROOT / "fixtures" / "address-slice.cert.json"
RULES = ROOT / "rules" / "pure.toml"
SCRATCH = ROOT / "tmp" / "test_cert_widening"


def run_cli(*args: str) -> tuple[int, str]:
    """Run the CLI and return (exit code, stdout + stderr)."""
    proc = subprocess.run(
        [sys.executable, str(CLI), *args],
        capture_output=True,
        text=True,
        cwd=str(ROOT),
    )
    return proc.returncode, proc.stdout + proc.stderr


def _settle(path: Path, size: int) -> None:
    """The scratch tree lives on NFS with a 1 s attribute cache: a file
    just created can be briefly unresolvable from a spawned process.
    Poll until it is readable at full size; name the failure if it is not.
    """
    deadline = time.time() + 5.0
    while time.time() < deadline:
        try:
            if path.exists() and path.stat().st_size == size:
                return
        except OSError:
            pass
        time.sleep(0.1)
    raise AssertionError(
        f"{path} not readable at {size} bytes within 5 s (NFS cache)"
    )


class TestCertWidening(unittest.TestCase):
    """`check-cert` on tampered copies of the shipped certificate fixture."""

    @classmethod
    def tearDownClass(cls) -> None:
        shutil.rmtree(SCRATCH, ignore_errors=True)

    def setUp(self) -> None:
        self.scratch = SCRATCH / self._testMethodName
        self.scratch.mkdir(parents=True, exist_ok=True)
        self.addCleanup(lambda: shutil.rmtree(self.scratch, ignore_errors=True))

    def copy_fixture(self) -> Path:
        dest = self.scratch / "cert.json"
        shutil.copyfile(FIXTURE, dest)
        _settle(dest, FIXTURE.stat().st_size)
        return dest

    def write(self, doc: dict) -> Path:
        dest = self.scratch / "cert.json"
        text = json.dumps(doc, indent=2) + "\n"
        dest.write_text(text)
        _settle(dest, len(text.encode()))
        return dest

    def check(self) -> tuple[int, str]:
        return run_cli("check-cert", str(self.copy_fixture()))

    # ------------------------------------------------------------------
    def test_01_pristine_copy_still_valid(self) -> None:
        """The shipped certificate is unaffected by the widening: it cites `r`
        under `add`, which was in the spine before and still is."""
        code, out = self.check()
        self.assertEqual(code, 0, out)
        self.assertIn("structurally valid", out)
        self.assertIn("Soundness requires Lean replay", out)

    def test_02_extra_top_level_field_refused(self) -> None:
        """A certificate cannot advertise a theorem name the schema has no slot
        for: `additionalProperties: false` must refuse it, not ignore it."""
        code, out = self.check()  # control first: the refusal must be about the edit
        self.assertEqual(code, 0, out)
        doc = json.loads(FIXTURE.read_text())
        doc["theorem"] = "stronger_name"
        path = self.write(doc)
        code, out = run_cli("check-cert", str(path))
        self.assertEqual(code, 1, out)
        self.assertIn("schema:", out)
        self.assertIn("theorem", out)

    def test_03_extra_step_field_refused(self) -> None:
        """A step carries exactly `rule_id`, `rule_version`, `path`. Anything
        else — here a `precondition` someone wanted to record — is refused."""
        doc = json.loads(FIXTURE.read_text())
        doc["steps"][0]["precondition"] = "lane < n"
        path = self.write(doc)
        code, out = run_cli("check-cert", str(path))
        self.assertEqual(code, 1, out)
        self.assertIn("schema:", out)
        self.assertIn("precondition", out)

    def test_04_unregistered_rule_id_refused(self) -> None:
        """`pure.mul_pow2_to_shl.k3` is sound as a rule function but the
        registry pins only k in {4, 8, 16}, so the CLI must refuse the citation
        before anything is replayed."""
        doc = json.loads(FIXTURE.read_text())
        doc["steps"][0]["rule_id"] = "pure.mul_pow2_to_shl.k3"
        path = self.write(doc)
        code, out = run_cli("check-cert", str(path))
        self.assertEqual(code, 1, out)
        self.assertIn("unknown rule id", out)
        self.assertIn("pure.mul_pow2_to_shl.k3", out)

    def test_05_wrong_version_of_a_known_rule_refused(self) -> None:
        """The other provenance half: a known id cited at a version the registry
        does not pin."""
        doc = json.loads(FIXTURE.read_text())
        doc["steps"][0]["rule_version"] = 2
        path = self.write(doc)
        code, out = run_cli("check-cert", str(path))
        self.assertEqual(code, 1, out)
        self.assertIn("registry version 1, certificate cites 2", out)

    def test_06_path_outside_the_language_refused(self) -> None:
        """The path language is `l`/`r`; the widened spine adds no new spelling,
        so anything else is a schema error rather than an unsupported position."""
        doc = json.loads(FIXTURE.read_text())
        doc["steps"][0]["path"] = ["x"]
        path = self.write(doc)
        code, out = run_cli("check-cert", str(path))
        self.assertEqual(code, 1, out)
        self.assertIn("schema:", out)

    def test_07_claim_block_requires_status_and_scope(self) -> None:
        """WP-045 residual: when a certificate carries a claim block, it must
        use the same status vocabulary and name its scope, not just a property."""
        doc = json.loads(FIXTURE.read_text())
        doc["claim"] = {"property": "address_equivalence"}
        path = self.write(doc)
        code, out = run_cli("check-cert", str(path))
        self.assertEqual(code, 1, out)
        self.assertIn("status", out)
        self.assertIn("scope", out)

    def test_08_registry_published_spine_matches_lean(self) -> None:
        """`rules --check` still agrees with the Lean registry, and the registry
        now publishes the widened spine (WP-016) rather than the old three."""
        code, out = run_cli("rules", "--check")
        self.assertEqual(code, 0, out)
        self.assertIn("8 ids match", out)
        with RULES.open("rb") as fh:
            spine = tomllib.load(fh)["registry"]["supported_spine"]
        self.assertEqual(spine, ["add", "mul", "shl", "sub", "and", "or", "shr"])


if __name__ == "__main__":
    unittest.main(verbosity=2)
