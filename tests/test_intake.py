#!/usr/bin/env python3
"""Intake pipeline tests (docs/14).

Covers the refusal path first, because intake's job is to refuse clearly:
Loom fixture admitted, HIP refused, missing manifest fields refused,
proved-without-evidence refused under --strict, unknown formats classified
unknown, out-of-range task pins surfacing the exact Reader refusal code,
ledger aggregation, and the template package (which must fail as shipped
and admit cleanly once its stubs are filled).

Reader-dependent tests skip when the pinned Lark checkout/venv is absent,
mirroring scripts/cpu-only-check.sh.
"""

from __future__ import annotations

import hashlib
import json
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "python"))

import wavetheorem.intake as intake  # noqa: E402
from wavetheorem.intake import (  # noqa: E402
    LARK_CHECKOUT,
    LARK_VENV_PYTHON,
    admit_package,
    classify_path,
)

FIX = ROOT / "fixtures" / "loom"
TEMPLATE = ROOT / "kernels" / "_template"
REDUCED_KERNEL = FIX / "g_ink_slot_to_slot.reduced.loom"
REDUCED_TASK = FIX / "g_ink_slot_to_slot.reduced.task.json"
REDUCED_REF = FIX / "g_ink_slot_to_slot.reduced.reference.py"
LOOM_FIXTURE = FIX / "g_dsp_zero_state.raw.loom"
KVSTORE_MODULE = ROOT / "WaveTheorem" / "Campaign" / "KvStorePaged.lean"

NEEDS_READER = unittest.skipUnless(
    LARK_VENV_PYTHON.is_file() and LARK_CHECKOUT.is_dir(),
    "pinned Lark checkout/venv absent (see docs/07)",
)


def sha256(p: Path) -> str:
    return hashlib.sha256(p.read_bytes()).hexdigest()


def write_package(base: Path, name: str = "pkg") -> Path:
    """A package directory skeleton with the files populated by the test."""
    pkg = base / name
    (pkg / "src").mkdir(parents=True)
    (pkg / "certificates").mkdir(parents=True)
    (pkg / "README.md").write_text("# test package\n")
    (pkg / "spec.lean").write_text("/- test package: no proof attempted -/\n")
    return pkg


def contract_doc(symbol: str, code_object_sha256: str = "0" * 64, source_revision: str | None = None) -> dict:
    kernel = {
        "symbol": symbol,
        "target": "gfx1201",
        "code_object_sha256": code_object_sha256,
        "notes": "test package: artifact not captured" if code_object_sha256 == "0" * 64 else "test artifact",
    }
    if source_revision is not None:
        kernel["source_revision"] = source_revision
    return {
        "schema_version": 1,
        "contract_id": symbol,
        "kernel": kernel,
        "support_domain": {"shapes": [{"name": "test", "constraints": {}}]},
        "obligations": ["bounds_in_allocation", "race_freedom", "coverage_exactly_once"],
        "numerical_contract": {"kind": "exact_bitwise"},
    }


def good_package(base: Path, name: str = "pkg", claims=None) -> Path:
    """A complete package over the reduced slot-copy fixture: admitted once
    the Reader translates it, every claim not_attempted."""
    pkg = write_package(base, name)
    kernel = REDUCED_KERNEL.read_text()
    task = REDUCED_TASK.read_text()
    ref = REDUCED_REF.read_text()
    (pkg / "src" / "kernel.loom").write_text(kernel)
    (pkg / "task.json").write_text(task)
    (pkg / "reference.py").write_text(ref)
    ctext = json.dumps(contract_doc("g_ink_slot_copy"), indent=2) + "\n"
    (pkg / "contract.json").write_text(ctext)
    prov = {"origin": "test", "author": "intake tests", "license": "MIT"}
    (pkg / "provenance.json").write_text(json.dumps(prov) + "\n")
    if claims is None:
        claims = [
            {"property": "bounds_in_allocation", "scope": "reduced shape", "status": "not_attempted"},
            {"property": "race_freedom", "scope": "reduced shape", "status": "not_attempted"},
            {"property": "coverage_exactly_once", "scope": "reduced shape", "status": "not_attempted"},
            {"property": "preserves_outside", "scope": "reduced shape", "status": "not_attempted"},
        ]
    manifest = {
        "schema_version": 1,
        "kernel_id": "g_ink_slot_copy",
        "contract": {"path": "contract.json", "sha256": sha256(pkg / "contract.json")},
        "targets": [{"target": "gfx1201", "wave_size": 32, "artifact_sha256": None}],
        "claims": claims,
        "evidence": [{"path": "reference.py", "sha256": sha256(pkg / "reference.py")}],
        "assumptions": [],
        "known_limitations": [],
        "provenance": prov,
    }
    (pkg / "certificates" / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    return pkg



def source_bound_package(base: Path, name: str = "src-bound", claims=None) -> Path:
    """A package whose kernel is a byte-exact slice of a local program, with
    a source-extraction binding and a proof that is a byte copy of the real
    KvStorePaged module. It admits without the Reader."""
    pkg = write_package(base, name)
    lines = [
        "func.def inline @h(%n: index) -> (index) {",
        "  %c = index.constant 1 : index",
        "  func.return %c : index",
        "}",
        "",
        'kernel.def export("k") @k(%n: index) {',
        "  %c1 = index.constant 1 : index",
        "  kernel.launch.config workgroups(%n, %c1, %c1) workgroup_size(%c1, %c1, %c1) : index",
        "} launch(%n: index) {",
        "  kernel.return",
        "}",
    ]
    program = base / f"{name}.program.loom"
    program.write_bytes(b"".join(line.encode() + b"\n" for line in lines))
    ranges = [[1, 4], [6, 11]]
    plines = program.read_bytes().splitlines(keepends=True)
    kernel = b"".join(line for a, b in ranges for line in plines[a - 1 : b])
    (pkg / "src" / "kernel.loom").write_bytes(kernel)
    (pkg / "task.json").write_text(REDUCED_TASK.read_text())
    (pkg / "reference.py").write_text(REDUCED_REF.read_text())
    artifact = pkg / "certificates" / "artifact.bin"
    artifact.write_bytes(b"test artifact, not a code object\n")
    artifact_hash = sha256(artifact)
    prog_hash = sha256(program)
    ctext = json.dumps(
        contract_doc(
            "src_bound_probe",
            code_object_sha256=artifact_hash,
            source_revision=prog_hash,
        ),
        indent=2,
    ) + "\n"
    (pkg / "contract.json").write_text(ctext)
    prov = {"origin": "test program", "author": "intake tests", "license": "MIT"}
    (pkg / "provenance.json").write_text(json.dumps(prov) + "\n")
    spec = KVSTORE_MODULE.read_bytes()
    (pkg / "spec.lean").write_bytes(spec)
    if claims is None:
        claims = [
            {
                "property": "address_equivalence",
                "scope": "test slice",
                "status": "proved_symbolic",
                "theorem": "kvSlot_eq_pageAddress",
            }
        ]
    manifest = {
        "schema_version": 1,
        "kernel_id": "source-bound.probe",
        "contract": {"path": "contract.json", "sha256": sha256(pkg / "contract.json")},
        "targets": [{"target": "gfx1201", "wave_size": 32, "artifact_sha256": artifact_hash}],
        "claims": claims,
        "evidence": [
            {"path": "spec.lean", "sha256": sha256(pkg / "spec.lean")},
            {"path": "certificates/artifact.bin", "sha256": artifact_hash},
        ],
        "assumptions": [],
        "known_limitations": [],
        "provenance": prov,
        "binding": {
            "kind": "source-extraction",
            "source": {
                "program_path": str(program.resolve()),
                "program_sha256": sha256(program),
                "line_ranges": ranges,
                "slice_sha256": hashlib.sha256(kernel).hexdigest(),
            },
            "proof": {
                "path": "spec.lean",
                "sha256": sha256(pkg / "spec.lean"),
                "module": "WaveTheorem.Campaign.KvStorePaged",
            },
        },
    }
    (pkg / "certificates" / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    return pkg


def binding_findings(report):
    return [f["message"] for f in report["findings"] if f.get("stage") == "binding"]


class TestClassify(unittest.TestCase):
    def test_01_loom_fixture_admissible(self):
        """A real Loom fixture classifies as loom and is admissible."""
        rec = classify_path(LOOM_FIXTURE)
        self.assertEqual(rec["detected"], "loom")
        self.assertTrue(rec["admissible"])
        self.assertIsNone(rec["reason"])
        self.assertIn("kernel.def", rec["why"])

    def test_02_hip_source_refused_with_reason(self):
        """HIP/CUDA source is refused with the nearest supported path."""
        with tempfile.TemporaryDirectory() as td:
            f = Path(td) / "copy.hip"
            f.write_text(
                '#include <hip/hip_runtime.h>\n'
                'extern "C" __global__ void copy(const float* in, float* out, int n) {\n'
                "  int i = blockIdx.x * blockDim.x + threadIdx.x;\n"
                "  if (i < n) out[i] = in[i];\n"
                "}\n"
            )
            rec = classify_path(f)
        self.assertEqual(rec["detected"], "cuda_or_hip")
        self.assertFalse(rec["admissible"])
        self.assertIn("__global__", rec["why"])
        self.assertIsNotNone(rec["reason"])
        self.assertIn("loom-compile", rec["next_step"])
        self.assertIn("Reader's subset", rec["next_step"])

    def test_03_unknown_format_classified_unknown(self):
        """A file with no recognized structure is unknown and not admissible."""
        with tempfile.TemporaryDirectory() as td:
            f = Path(td) / "notes.txt"
            f.write_text("some notes about a kernel idea, nothing structured\n")
            rec = classify_path(f)
        self.assertEqual(rec["detected"], "unknown")
        self.assertFalse(rec["admissible"])
        self.assertIn("not Loom IR", rec["reason"])
        self.assertIn("loom-compile", rec["next_step"])

    def test_04_ptx_and_llvm_ir_detected(self):
        with tempfile.TemporaryDirectory() as td:
            ptx = Path(td) / "k.ptx"
            ptx.write_text(".version 8.3\n.target sm_90a\n.entry k()\n{\n.ret;\n}\n")
            llvm = Path(td) / "k.ll"
            llvm.write_text(
                "; ModuleID = 'k'\nsource_filename = \"k\"\ntarget datalayout = \"e\"\n"
                'define void @k() {\nret void\n}\n'
            )
            self.assertEqual(classify_path(ptx)["detected"], "ptx")
            self.assertFalse(classify_path(ptx)["admissible"])
            self.assertEqual(classify_path(llvm)["detected"], "llvm_ir")
            self.assertFalse(classify_path(llvm)["admissible"])

    def test_05_func_def_is_loom_text_but_not_a_kernel(self):
        """A Loom helper (func.def only) is Loom text, but not admissible."""
        rec = classify_path(FIX / "g_kv_offset.raw.loom")
        self.assertEqual(rec["detected"], "loom")
        self.assertFalse(rec["admissible"])
        self.assertIn("func.def", rec["why"])

    def test_06_binary_and_empty(self):
        with tempfile.TemporaryDirectory() as td:
            b = Path(td) / "a.bin"
            b.write_bytes(b"\x00\x01\x02\xff")
            e = Path(td) / "empty.loom"
            e.write_bytes(b"")
            self.assertEqual(classify_path(b)["detected"], "unknown")
            self.assertIn("binary", classify_path(b)["why"])
            self.assertEqual(classify_path(e)["detected"], "unknown")


class TestAdmit(unittest.TestCase):
    def test_07_manifest_missing_contract_refused(self):
        """A manifest without its `contract` key fails schema validation."""
        with tempfile.TemporaryDirectory() as td:
            pkg = good_package(Path(td))
            m = json.loads((pkg / "certificates" / "manifest.json").read_text())
            del m["contract"]
            (pkg / "certificates" / "manifest.json").write_text(json.dumps(m))
            report, code = admit_package(pkg, strict=False)
        self.assertNotEqual(code, 0)
        self.assertFalse(report["admitted"])
        self.assertTrue(any("contract" in e for e in report["manifest"]["schema_errors"]))

    @NEEDS_READER
    def test_08_proved_claim_without_evidence_refused_strict(self):
        """A proved_symbolic claim with null evidence fails under --strict.

        The schema's non-null rule (proved_*/tested => contract/targets/
        evidence/provenance non-null) rejects it; --strict exits non-zero.
        """
        with tempfile.TemporaryDirectory() as td:
            pkg = good_package(
                Path(td),
                claims=[
                    {
                        "property": "bounds_in_allocation",
                        "scope": "reduced shape",
                        "status": "proved_symbolic",
                    }
                ],
            )
            m = json.loads((pkg / "certificates" / "manifest.json").read_text())
            m["evidence"] = None
            (pkg / "certificates" / "manifest.json").write_text(json.dumps(m))
            report, code = admit_package(pkg, strict=True)
        self.assertNotEqual(code, 0)
        self.assertFalse(report["admitted"])
        self.assertTrue(report["manifest"]["schema_errors"])
        # nothing in the report may present the claim as proven
        self.assertEqual(report["manifest"]["claim_statuses"], {"proved_symbolic": 1})

    @NEEDS_READER
    def test_09_refuted_claim_without_evidence_refused(self):
        """`refuted` asserts a result too: it needs evidence (code-enforced,
        because the schema's non-null rule is scoped to proved_*/tested)."""
        with tempfile.TemporaryDirectory() as td:
            pkg = good_package(
                Path(td),
                claims=[
                    {"property": "race_freedom", "scope": "reduced shape", "status": "refuted"},
                    {"property": "bounds_in_allocation", "scope": "reduced shape", "status": "not_attempted"},
                ],
            )
            m = json.loads((pkg / "certificates" / "manifest.json").read_text())
            m["evidence"] = None
            (pkg / "certificates" / "manifest.json").write_text(json.dumps(m))
            report, code = admit_package(pkg, strict=True)
        self.assertNotEqual(code, 0)
        self.assertFalse(report["admitted"])
        self.assertTrue(
            any("a claim moves only on evidence with a hash" in f["message"]
                for f in report["findings"] if f["stage"] == "evidence")
        )

    @NEEDS_READER
    def test_10_evidence_hash_mismatch_refused(self):
        """A listed evidence file whose sha256 does not match is a lie."""
        with tempfile.TemporaryDirectory() as td:
            pkg = good_package(Path(td))
            m = json.loads((pkg / "certificates" / "manifest.json").read_text())
            m["evidence"][0]["sha256"] = "0" * 64
            (pkg / "certificates" / "manifest.json").write_text(json.dumps(m))
            report, code = admit_package(pkg, strict=False)
        self.assertNotEqual(code, 0)
        self.assertFalse(report["admitted"])
        self.assertTrue(any("sha256 mismatch" in e for e in report["evidence"]["errors"]))

    @NEEDS_READER
    def test_11_task_pin_out_of_range_surfaces_reader_code(self):
        """A task pin outside the kernel's stated range surfaces the Reader's
        exact refusal code (loom-launch-arg), not a generic failure."""
        with tempfile.TemporaryDirectory() as td:
            pkg = good_package(Path(td))
            task = json.loads((pkg / "task.json").read_text())
            task["pins"] = {"src_slot_arg": 5}  # kernel states range(0,0)
            (pkg / "task.json").write_text(json.dumps(task))
            report, code = admit_package(pkg, strict=True)
        self.assertNotEqual(code, 0)
        self.assertFalse(report["admitted"])
        self.assertEqual(report["reader"]["outcome"], "refused")
        self.assertEqual(report["reader"]["code"], "loom-launch-arg")
        self.assertIn("blocked_by", report["blocked"][0])
        self.assertTrue(report["blocked"][0]["blocked_by"].startswith("reader:loom-launch-arg"))
        self.assertIn("loom-launch-arg", report["next_step"])

    @NEEDS_READER
    def test_12_reader_unavailable_is_infrastructure(self):
        """No pinned checkout/venv: fail closed with the infrastructure code."""
        with tempfile.TemporaryDirectory() as td:
            pkg = good_package(Path(td))
            report, code = admit_package(pkg, strict=False, venv_python=Path("/nonexistent/python"))
        self.assertEqual(code, intake.EXIT_INFRA)
        self.assertFalse(report["admitted"])
        self.assertEqual(report["reader"]["outcome"], "unavailable")
        self.assertTrue(report["blocked"])
        self.assertTrue(report["blocked"][0]["blocked_by"].startswith("reader:unavailable"))

    def test_13_missing_package_dir_is_input_error(self):
        report, code = admit_package(Path("/nonexistent/package"), strict=True)
        self.assertEqual(code, intake.EXIT_INPUT)
        self.assertFalse(report["admitted"])


class TestTemplate(unittest.TestCase):
    def test_14_shipped_template_fails_strict_for_the_right_reason(self):
        """The shipped template is obviously empty: its kernel stub is not
        Loom IR, and strict flags the null required fields."""
        report, code = admit_package(TEMPLATE, strict=True)
        self.assertNotEqual(code, 0)
        self.assertFalse(report["admitted"])
        self.assertEqual(report["classification"]["detected"], "unknown")
        self.assertFalse(report["classification"]["admissible"])
        stages = {(f["stage"], f["message"]) for f in report["findings"]}
        self.assertTrue(
            any(s == "classify" for s, _ in stages),
            f"expected a classify-stage refusal, got: {stages}",
        )
        msgs = " | ".join(m for _, m in stages)
        self.assertIn("loom-compile", msgs or report["next_step"])
        # strict additionally flags the null required fields
        self.assertTrue(any("manifest contract pointer is null" in m for _, m in stages))
        for field in ("targets", "provenance"):
            self.assertTrue(any(f"manifest {field} is null" in m for _, m in stages))
        # every claim is still not_attempted; nothing was marked proved
        self.assertEqual(report["manifest"]["claim_statuses"], {"not_attempted": 4})
        self.assertTrue(report["blocked"])
        self.assertTrue(all(b["status"] == "not_attempted" for b in report["blocked"]))

    @NEEDS_READER
    def test_15_filled_template_admits_cleanly_all_not_attempted(self):
        """Drop the blocking test stubs (kernel, task, reference, contract,
        provenance, manifest nulls) and the same skeleton admits cleanly
        under --strict with every claim not_attempted and zero proofs."""
        with tempfile.TemporaryDirectory() as td:
            pkg = Path(td) / "template"
            shutil.copytree(TEMPLATE, pkg)
            # the stubs replaced: everything the admission sequence needs
            (pkg / "src" / "kernel.loom").write_text(REDUCED_KERNEL.read_text())
            (pkg / "task.json").write_text(REDUCED_TASK.read_text())
            (pkg / "reference.py").write_text(REDUCED_REF.read_text())
            ctext = json.dumps(contract_doc("g_ink_slot_copy"), indent=2) + "\n"
            (pkg / "contract.json").write_text(ctext)
            prov = {"origin": "fixtures/loom", "author": "intake tests", "license": "MIT"}
            (pkg / "provenance.json").write_text(json.dumps(prov) + "\n")
            # spec.lean and README.md stay as stubs: admission requires no
            # proof, it requires that none be claimed.
            manifest = {
                "schema_version": 1,
                "kernel_id": "g_ink_slot_copy",
                "contract": {"path": "contract.json", "sha256": sha256(pkg / "contract.json")},
                "targets": [{"target": "gfx1201", "wave_size": 32, "artifact_sha256": None}],
                "claims": json.loads(
                    (TEMPLATE / "certificates" / "manifest.json").read_text()
                )["claims"],
                "evidence": [{"path": "reference.py", "sha256": sha256(pkg / "reference.py")}],
                "assumptions": [],
                "known_limitations": [],
                "provenance": prov,
            }
            (pkg / "certificates" / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
            report, code = admit_package(pkg, strict=True)
        self.assertEqual(code, 0, f"findings: {report['findings']}")
        self.assertTrue(report["admitted"])
        self.assertEqual(report["findings"], [])
        self.assertEqual(report["reader"]["outcome"], "translated")
        self.assertEqual(report["manifest"]["claim_statuses"], {"not_attempted": 4})
        # zero proofs claimed: no proved_* or tested status anywhere
        self.assertNotIn("proved_symbolic", report["manifest"]["claim_statuses"])
        self.assertNotIn("proved_concrete", report["manifest"]["claim_statuses"])
        self.assertNotIn("tested", report["manifest"]["claim_statuses"])
        # and every claim reports what blocks it (the Lean path, not intake)
        self.assertEqual(len(report["blocked"]), 4)
        self.assertTrue(all(b["blocked_by"].startswith("none:") for b in report["blocked"]))


class TestSourceBinding(unittest.TestCase):
    """The source-extraction binding kind (docs/14 §1b): digest-bound slice,
    no Reader, review-trusted transcription, machine obligations refused."""

    def admit(self, pkg: Path):
        return admit_package(pkg, strict=True, venv_python=Path("/nonexistent/reader"))

    def copy(self, td: str) -> Path:
        pkg = source_bound_package(Path(td), "pkg")
        dest = Path(td) / "copy"
        shutil.copytree(pkg, dest)
        return dest

    def manifest(self, pkg: Path) -> dict:
        return json.loads((pkg / "certificates" / "manifest.json").read_text())

    def write_manifest(self, pkg: Path, doc: dict) -> None:
        (pkg / "certificates" / "manifest.json").write_text(json.dumps(doc, indent=2) + "\n")

    def test_18_source_bound_admits_without_reader(self):
        with tempfile.TemporaryDirectory() as td:
            pkg = source_bound_package(Path(td))
            report, code = self.admit(pkg)
        self.assertEqual(code, 0, report["findings"])
        self.assertTrue(report["admitted"])
        self.assertEqual(report["findings"], [])
        self.assertEqual(report["binding"]["outcome"], "source-bound")
        self.assertEqual(report["reader"]["outcome"], "source-bound")
        self.assertEqual(report["reader"]["task"], "inert draft (source-extraction binding)")
        self.assertEqual(report["reader"]["line_ranges"], [[1, 4], [6, 11]])
        self.assertTrue(report["reader"]["slice_sha256"])

    def test_19_source_bound_tampered_slice(self):
        with tempfile.TemporaryDirectory() as td:
            pkg = self.copy(td)
            (pkg / "src" / "kernel.loom").write_bytes((pkg / "src" / "kernel.loom").read_bytes() + b"x")
            report, code = self.admit(pkg)
        self.assertNotEqual(code, 0)
        self.assertFalse(report["admitted"])
        msgs = " | ".join(binding_findings(report))
        self.assertIn("slice sha256 mismatch", msgs)

    def test_20_source_bound_wrong_program_hash(self):
        with tempfile.TemporaryDirectory() as td:
            pkg = self.copy(td)
            m = self.manifest(pkg)
            m["binding"]["source"]["program_sha256"] = "0" * 64
            self.write_manifest(pkg, m)
            report, code = self.admit(pkg)
        self.assertNotEqual(code, 0)
        msgs = " | ".join(binding_findings(report))
        self.assertIn("program sha256 mismatch", msgs)

    def test_21_source_bound_missing_program(self):
        with tempfile.TemporaryDirectory() as td:
            pkg = self.copy(td)
            m = self.manifest(pkg)
            m["binding"]["source"]["program_path"] = str(Path(td) / "nope.loom")
            self.write_manifest(pkg, m)
            report, code = self.admit(pkg)
        self.assertNotEqual(code, 0)
        msgs = " | ".join(binding_findings(report))
        self.assertIn("program file unreadable", msgs)

    def test_22_source_bound_shifted_range(self):
        with tempfile.TemporaryDirectory() as td:
            pkg = self.copy(td)
            m = self.manifest(pkg)
            m["binding"]["source"]["line_ranges"] = [[2, 4], [6, 11]]
            self.write_manifest(pkg, m)
            report, code = self.admit(pkg)
        self.assertNotEqual(code, 0)
        msgs = " | ".join(binding_findings(report))
        self.assertIn("extraction mismatch", msgs)

    def test_23_source_bound_machine_obligation_refused(self):
        with tempfile.TemporaryDirectory() as td:
            claims = [
                {
                    "property": "race_freedom",
                    "scope": "test slice",
                    "status": "proved_symbolic",
                    "theorem": "kvSlot_eq_pageAddress",
                }
            ]
            pkg = source_bound_package(Path(td), claims=claims)
            report, code = self.admit(pkg)
        self.assertNotEqual(code, 0)
        msgs = " | ".join(binding_findings(report))
        self.assertIn("obligation 'race_freedom'", msgs)
        self.assertIn("can only support", msgs)

    def test_24_source_bound_proof_module_mismatch(self):
        with tempfile.TemporaryDirectory() as td:
            pkg = self.copy(td)
            spec = pkg / "spec.lean"
            spec.write_bytes(b"/- not a byte copy of the module -/\n")
            m = self.manifest(pkg)
            m["evidence"][0]["sha256"] = sha256(spec)
            m["binding"]["proof"]["sha256"] = sha256(spec)
            self.write_manifest(pkg, m)
            report, code = self.admit(pkg)
        self.assertNotEqual(code, 0)
        msgs = " | ".join(binding_findings(report))
        self.assertIn("not a byte copy", msgs)

    def test_25_source_bound_requires_absolute_program_path(self):
        with tempfile.TemporaryDirectory() as td:
            pkg = self.copy(td)
            m = self.manifest(pkg)
            m["binding"]["source"]["program_path"] = "pkg.program.loom"
            self.write_manifest(pkg, m)
            report, code = self.admit(pkg)
        self.assertNotEqual(code, 0)
        msgs = " | ".join(binding_findings(report))
        self.assertIn("must be absolute", msgs)

    def test_26_source_bound_ledger_row(self):
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            pkg = source_bound_package(base)
            report, _ = self.admit(pkg)
            reports = base / "reports"
            reports.mkdir()
            (reports / "src-bound.json").write_text(json.dumps(report, indent=2) + "\n")
            rows = intake.ledger_rows(intake.collect_reports(reports))
        self.assertEqual(len(rows), 1)
        self.assertTrue(rows[0]["admitted"])
        self.assertEqual(rows[0]["reader"], "source-bound")
        self.assertEqual(rows[0]["binding"], "source-bound")


class TestSourceBindingHardening(unittest.TestCase):
    """The defects the 2026-11-27 reviewer found: allowlist, circular source,
    contract revision, theorem name, path confinement, artifact evidence."""

    def admit(self, pkg: Path):
        return admit_package(pkg, strict=True, venv_python=Path("/nonexistent/reader"))

    def copy(self, td: str) -> Path:
        pkg = source_bound_package(Path(td), "pkg")
        dest = Path(td) / "copy"
        shutil.copytree(pkg, dest)
        return dest

    def manifest(self, pkg: Path) -> dict:
        return json.loads((pkg / "certificates" / "manifest.json").read_text())

    def write_manifest(self, pkg: Path, doc: dict) -> None:
        (pkg / "certificates" / "manifest.json").write_text(json.dumps(doc, indent=2) + "\n")

    def test_28_unlisted_obligation_refused(self):
        with tempfile.TemporaryDirectory() as td:
            claims = [{
                "property": "barrier_convergence",
                "scope": "test slice",
                "status": "proved_symbolic",
                "theorem": "kvSlot_eq_pageAddress",
            }]
            pkg = source_bound_package(Path(td), claims=claims)
            report, code = self.admit(pkg)
        self.assertNotEqual(code, 0)
        msgs = " | ".join(binding_findings(report))
        self.assertIn("'barrier_convergence'", msgs)
        self.assertIn("can only support", msgs)

    def test_29_circular_program_refused(self):
        with tempfile.TemporaryDirectory() as td:
            pkg = self.copy(td)
            kernel = pkg / "src" / "kernel.loom"
            nlines = len(kernel.read_bytes().splitlines())
            m = self.manifest(pkg)
            m["binding"]["source"]["program_path"] = str(kernel.resolve())
            m["binding"]["source"]["program_sha256"] = sha256(kernel)
            m["binding"]["source"]["slice_sha256"] = sha256(kernel)
            m["binding"]["source"]["line_ranges"] = [[1, nlines]]
            self.write_manifest(pkg, m)
            report, code = self.admit(pkg)
        self.assertNotEqual(code, 0)
        msgs = " | ".join(binding_findings(report))
        self.assertIn("byte-identical", msgs)

    def test_30_contract_revision_mismatch_refused(self):
        with tempfile.TemporaryDirectory() as td:
            pkg = self.copy(td)
            contract = json.loads((pkg / "contract.json").read_text())
            contract["kernel"]["source_revision"] = "0" * 64
            (pkg / "contract.json").write_text(json.dumps(contract, indent=2) + "\n")
            m = self.manifest(pkg)
            m["contract"]["sha256"] = sha256(pkg / "contract.json")
            self.write_manifest(pkg, m)
            report, code = self.admit(pkg)
        self.assertNotEqual(code, 0)
        msgs = " | ".join(binding_findings(report))
        self.assertIn("source_revision", msgs)

    def test_31_missing_theorem_refused(self):
        with tempfile.TemporaryDirectory() as td:
            claims = [{
                "property": "address_equivalence",
                "scope": "test slice",
                "status": "proved_symbolic",
            }]
            pkg = source_bound_package(Path(td), claims=claims)
            report, code = self.admit(pkg)
        self.assertNotEqual(code, 0)
        msgs = " | ".join(binding_findings(report))
        self.assertIn("has no theorem name", msgs)

    def test_32_theorem_not_in_proof_refused(self):
        with tempfile.TemporaryDirectory() as td:
            claims = [{
                "property": "address_equivalence",
                "scope": "test slice",
                "status": "proved_symbolic",
                "theorem": "definitely_not_a_declaration",
            }]
            pkg = source_bound_package(Path(td), claims=claims)
            report, code = self.admit(pkg)
        self.assertNotEqual(code, 0)
        msgs = " | ".join(binding_findings(report))
        self.assertIn("is not declared", msgs)

    def test_33_evidence_path_escape_refused(self):
        with tempfile.TemporaryDirectory() as td:
            pkg = self.copy(td)
            m = self.manifest(pkg)
            m["evidence"][0]["path"] = "/etc/hostname"
            self.write_manifest(pkg, m)
            report, code = self.admit(pkg)
        self.assertNotEqual(code, 0)
        msgs = " | ".join(f["message"] for f in report["findings"])
        self.assertIn("package-relative", msgs)

    def test_34_target_artifact_requires_evidence(self):
        with tempfile.TemporaryDirectory() as td:
            pkg = self.copy(td)
            m = self.manifest(pkg)
            m["targets"][0]["artifact_sha256"] = "a" * 64
            self.write_manifest(pkg, m)
            report, code = self.admit(pkg)
        self.assertNotEqual(code, 0)
        msgs = " | ".join(f["message"] for f in report["findings"])
        self.assertIn("artifact_sha256 is not backed", msgs)

    def test_35_reader_binding_with_source_refused(self):
        with tempfile.TemporaryDirectory() as td:
            pkg = self.copy(td)
            m = self.manifest(pkg)
            m["binding"]["kind"] = "reader"
            self.write_manifest(pkg, m)
            report, code = self.admit(pkg)
        self.assertNotEqual(code, 0)
        msgs = " | ".join(binding_findings(report))
        self.assertIn("reader binding may not carry", msgs)

    def test_36_missing_proof_module_refused(self):
        with tempfile.TemporaryDirectory() as td:
            pkg = self.copy(td)
            m = self.manifest(pkg)
            del m["binding"]["proof"]["module"]
            self.write_manifest(pkg, m)
            report, code = self.admit(pkg)
        self.assertNotEqual(code, 0)
        self.assertFalse(report["admitted"])
        msgs = " | ".join(binding_findings(report))
        self.assertIn("proof.module", msgs)


class TestSourceBindingResidual(unittest.TestCase):
    def admit(self, pkg: Path):
        return admit_package(pkg, strict=True, venv_python=Path("/nonexistent/reader"))

    def copy(self, td: str) -> Path:
        pkg = source_bound_package(Path(td), "pkg")
        dest = Path(td) / "copy"
        shutil.copytree(pkg, dest)
        return dest

    def manifest(self, pkg: Path) -> dict:
        return json.loads((pkg / "certificates" / "manifest.json").read_text())

    def write_manifest(self, pkg: Path, doc: dict) -> None:
        (pkg / "certificates" / "manifest.json").write_text(json.dumps(doc, indent=2) + "\n")

    def test_39_source_revision_required(self):
        with tempfile.TemporaryDirectory() as td:
            pkg = self.copy(td)
            contract = json.loads((pkg / "contract.json").read_text())
            del contract["kernel"]["source_revision"]
            (pkg / "contract.json").write_text(json.dumps(contract, indent=2) + "\n")
            m = self.manifest(pkg)
            m["contract"]["sha256"] = sha256(pkg / "contract.json")
            self.write_manifest(pkg, m)
            report, code = self.admit(pkg)
        self.assertNotEqual(code, 0)
        msgs = " | ".join(f["message"] for f in report["findings"] if f.get("stage") == "binding")
        self.assertIn("source_revision is required", msgs)

    def test_40_zero_sentinel_artifact_refused(self):
        with tempfile.TemporaryDirectory() as td:
            pkg = self.copy(td)
            contract = json.loads((pkg / "contract.json").read_text())
            contract["kernel"]["code_object_sha256"] = "0" * 64
            (pkg / "contract.json").write_text(json.dumps(contract, indent=2) + "\n")
            m = self.manifest(pkg)
            m["contract"]["sha256"] = sha256(pkg / "contract.json")
            self.write_manifest(pkg, m)
            report, code = self.admit(pkg)
        self.assertNotEqual(code, 0)
        msgs = " | ".join(f["message"] for f in report["findings"])
        self.assertIn("zero placeholder", msgs)

    def test_41_theorem_name_must_be_a_declaration(self):
        claims = [{
            "property": "address_equivalence",
            "scope": "test slice",
            "status": "proved_symbolic",
            "theorem": "sorry",
        }]
        with tempfile.TemporaryDirectory() as td:
            pkg = source_bound_package(Path(td), claims=claims)
            report, code = self.admit(pkg)
        self.assertNotEqual(code, 0)
        msgs = " | ".join(f["message"] for f in report["findings"] if f.get("stage") == "binding")
        self.assertIn("is not declared", msgs)

    def test_42_byte_copy_program_refused(self):
        with tempfile.TemporaryDirectory() as td:
            pkg = self.copy(td)
            kernel = pkg / "src" / "kernel.loom"
            copy = pkg / "src" / "program-copy.loom"
            copy.write_bytes(kernel.read_bytes())
            nlines = len(copy.read_bytes().splitlines())
            m = self.manifest(pkg)
            m["binding"]["source"]["program_path"] = str(copy.resolve())
            m["binding"]["source"]["program_sha256"] = sha256(copy)
            m["binding"]["source"]["slice_sha256"] = sha256(kernel)
            m["binding"]["source"]["line_ranges"] = [[1, nlines]]
            self.write_manifest(pkg, m)
            report, code = self.admit(pkg)
        self.assertNotEqual(code, 0)
        msgs = " | ".join(f["message"] for f in report["findings"] if f.get("stage") == "binding")
        self.assertIn("byte-identical", msgs)


class TestSourceBindingRanges(unittest.TestCase):
    def test_37_range_validation_refused(self):
        cases = {
            "overlap": [[1, 4], [4, 8]],
            "order": [[4, 8], [1, 4]],
            "zero": [[0, 0]],
            "past-end": [[1, 999]],
        }
        for name, ranges in cases.items():
            with self.subTest(name=name), tempfile.TemporaryDirectory() as td:
                pkg = source_bound_package(Path(td), "pkg")
                m = json.loads((pkg / "certificates" / "manifest.json").read_text())
                m["binding"]["source"]["line_ranges"] = ranges
                (pkg / "certificates" / "manifest.json").write_text(json.dumps(m, indent=2) + "\n")
                report, code = admit_package(pkg, strict=True, venv_python=Path("/nonexistent/reader"))
            self.assertNotEqual(code, 0)
            msgs = " | ".join(f["message"] for f in report["findings"] if f.get("stage") == "binding")
            self.assertIn("line_ranges", msgs)

    def test_38_refuted_machine_obligation_refused(self):
        claims = [{
            "property": "race_freedom",
            "scope": "test slice",
            "status": "refuted",
            "theorem": "kvSlot_eq_pageAddress",
        }]
        with tempfile.TemporaryDirectory() as td:
            pkg = source_bound_package(Path(td), claims=claims)
            report, code = admit_package(pkg, strict=True, venv_python=Path("/nonexistent/reader"))
        self.assertNotEqual(code, 0)
        msgs = " | ".join(f["message"] for f in report["findings"] if f.get("stage") == "binding")
        self.assertIn("can only support", msgs)


class TestPreflight(unittest.TestCase):
    @NEEDS_READER
    def test_27_preflight_reports_translated_reduced_fixture(self):
        """The preflight tool prints the inventory, geometry and Reader JSON;
        the reduced fixture is a translated instance."""
        import subprocess

        proc = subprocess.run(
            [
                sys.executable,
                str(ROOT / "scripts" / "bindability-preflight.py"),
                str(REDUCED_KERNEL),
                str(REDUCED_TASK),
            ],
            capture_output=True,
            text=True,
            cwd=str(ROOT),
        )
        self.assertEqual(proc.returncode, 0, proc.stderr)
        doc = json.loads(proc.stdout)
        self.assertEqual(doc["reader"]["outcome"], "translated")
        self.assertEqual(doc["reader"]["entry"], "g_ink_slot_copy")
        self.assertTrue(doc["geometry"]["capacity_ok"])
        self.assertIn("vector.load", doc["inventory"]["ops"])
        self.assertTrue(doc["inventory"]["buffer_views"])


class TestShippedPackages(unittest.TestCase):
    """The two committed packages must stay admitted: one source-bound, one
    Reader-translated with a Lark certificate."""

    def test_44_kvstore_source_bound_admits(self):
        # The published tree carries a redacted provenance path ([project-home]/...), which is
        # deliberately not absolute: the program it binds to is not published. A source-bound
        # admission is exactly the claim "the source at this path matches this package", so it
        # cannot be checked where the source is absent. Skip there, and say why -- the alternative
        # is a test that either lies (pretends to verify) or fails for the wrong reason.
        prov = (ROOT / "kernels" / "kvstore-paged-f16" / "provenance.json").read_text()
        if "[project-home]" in prov or "[user-home]" in prov:
            self.skipTest("redacted tree: the source-bound program is not published, so the "
                          "binding cannot be re-verified here")
        report, code = admit_package(
            ROOT / "kernels" / "kvstore-paged-f16",
            strict=True,
            venv_python=Path("/nonexistent/reader"),
        )
        self.assertEqual(code, 0, report["findings"])
        self.assertTrue(report["admitted"])
        self.assertEqual(report["binding"]["outcome"], "source-bound")
        self.assertEqual(report["reader"]["outcome"], "source-bound")

    @NEEDS_READER
    def test_45_slot_certified_package_admits(self):
        report, code = admit_package(ROOT / "kernels" / "slot-copy-reduced", strict=True)
        self.assertEqual(code, 0, report["findings"])
        self.assertTrue(report["admitted"])
        self.assertEqual(report["reader"]["outcome"], "translated")
        self.assertIsNone(report["binding"])
        self.assertEqual(intake.ledger_rows([report])[0]["binding"], "reader")
        self.assertEqual(report["manifest"]["claim_statuses"], {"proved_concrete": 3})
        self.assertIn("all claims are off not_attempted", report["next_step"])


class TestLedger(unittest.TestCase):
    @NEEDS_READER
    def test_16_ledger_aggregates_two_packages(self):
        """Ledger rows come from real admission reports: one admitted, one
        refused by the Reader with its exact code."""
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            good = good_package(base, "good")
            bad = good_package(base, "bad")
            # push the bad package over the bounded profile at task parse
            task = json.loads((bad / "task.json").read_text())
            task["launch"]["grid"] = 4096
            (bad / "task.json").write_text(json.dumps(task))
            m = json.loads((bad / "certificates" / "manifest.json").read_text())
            m["kernel_id"] = "g_ink_slot_copy.capacity"
            (bad / "certificates" / "manifest.json").write_text(json.dumps(m))
            reports = base / "reports"
            reports.mkdir()
            for pkg, strict in ((good, True), (bad, True)):
                report, _ = admit_package(pkg, strict=strict)
                (reports / f"{pkg.name}.json").write_text(json.dumps(report, indent=2) + "\n")
            found = intake.collect_reports(reports)
            rows = intake.ledger_rows(found)
        self.assertEqual(len(rows), 2)
        by_kernel = {r["kernel"]: r for r in rows}
        self.assertEqual(set(by_kernel), {"g_ink_slot_copy", "g_ink_slot_copy.capacity"})
        self.assertTrue(by_kernel["g_ink_slot_copy"]["admitted"])
        self.assertFalse(by_kernel["g_ink_slot_copy.capacity"]["admitted"])
        self.assertTrue(by_kernel["g_ink_slot_copy.capacity"]["reader"].startswith("refused:"))
        self.assertEqual(by_kernel["g_ink_slot_copy.capacity"]["format"], "loom")
        self.assertNotEqual(by_kernel["g_ink_slot_copy.capacity"]["blocked_obligations"], "—")
        # the text table renders the same rows
        table = intake.render_table(rows)
        self.assertIn("g_ink_slot_copy", table)

    def test_17_ledger_ignores_foreign_json(self):
        with tempfile.TemporaryDirectory() as td:
            d = Path(td)
            (d / "other.json").write_text(json.dumps({"unrelated": True}))
            self.assertEqual(intake.collect_reports(d), [])


if __name__ == "__main__":
    unittest.main(verbosity=2)
