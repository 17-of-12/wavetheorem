# WaveTheorem

**Proof-guided GPU kernel engineering.** Lean 4 proofs of AMD RDNA kernel properties over Loom IR, a
pinned and recheckable verifier patch, and a CPU-only gate — every claim labelled, every number reproducible
from this tree.

A research project by **[17 of 12](https://github.com/17-of-12)**.

![Status](https://img.shields.io/badge/status-research%20release-blue)
![Architecture](https://img.shields.io/badge/architecture-RDNA4%20%7C%20gfx1201-ED1C24)
![Toolchain](https://img.shields.io/badge/lean-4.36.0%20outer%20%7C%204.19.0%20verifier-555)
![Code license](https://img.shields.io/badge/code-MIT-green)
![Prose license](https://img.shields.io/badge/prose-CC%20BY%204.0-green)

## What this is

The Lean/verification half of the wavetheorem kernel programme, as a
self-contained release:

- **The library.** `WaveTheorem/` plus `WaveTheorem.lean` (27 files, 256
  theorems) — core-only Lean 4: pure 64-bit address/layout arithmetic for
  RDNA4 (`gfx1201`) GPU kernels written in Loom IR. Paged KV offset models
  (f16, int8, fp8), indirect (page-table) addressing with unique-writer
  proofs, the split/combine decode family, zero-state preservation, slot
  copy. No mathlib. `sorry` fails the build; a theorem that reaches
  `native_decide` is rejected by the audit (it would move trust into the
  compiler/runtime).
- **The kernel packages.** `kernels/` — one directory per kernel: the
  `.loom` source (extracted from a program of a separate model project),
  the `contract.json` launch ABI being modelled, fixtures, and
  `certificates/` — the certificate record, and where present a Lark
  verifier report that rechecks offline with `make verify`.
- **The pinned verifier patch.** `third_party/lark-patch/` — a *patch, not
  a fork*, against `harsh-nod/lark` (MIT) pinned at
  `0911ad6ec09aea6bc9dd37ae4526165a531e62c1` (`BASE_COMMIT`). It gives that
  verifier a Loom IR front end and adds thirteen Lean modules. `make deps`
  clones the pristine base and applies the patch; the patched checkout is
  not distributed with this tree.
- **The gates.** `scripts/cpu-only-check.sh` (the CPU-only gate) and the
  generated `THEOREMS.md` index, wired so a stale index fails the gate
  (regenerate-and-cmp, the same trick as `kernel-index.sh` in the Loom
  repo).

## Proved, modelled, out of scope

- **Proved (PROVED_KERNEL).** 256 theorems, each with its transitive axiom
  footprint listed in `THEOREMS.md`. The audited axiom set is
  `{propext, Classical.choice, Quot.sound}`: a build-time audit
  (`WaveTheorem/Checks/AxiomAudit.lean`, run as a `lakefile.toml`
  `run_cmd`) fails the build on any new axiom, on `sorry`, and on
  `native_decide` theorems. The same surface is rechecked by an
  **independent kernel**: the gate exports the audited declarations and
  their transitive closure with `leanexport` and checks them with `nanoda`
  (bundled in the pinned toolchain; a different trust root from Lean's own
  kernel), with a sabotage control (a substituted proof term) that must be
  refused.
- **Modelled.** The Expr model has no memory, flags, EXEC mask, floating
  point, or concurrency (`docs/02-TRUST.md` §3). The certificate
  directories under `kernels/*/certificates/` are **derived
  representations** of bounded instances of the extracted kernels (reduced
  geometries where the package states so), produced by the pinned verifier
  patch. Nothing here is a claim about a compiled binary while the Loom IR
  importer is deterministic only at source level.
- **Out of scope.** The fail-closed list (`docs/02-TRUST.md` §4): wave size
  and the EXEC mask, SGPR/VGPR uniformity, LDS banks and conflicts, atomics
  and cross-workgroup synchronisation, WMMA/matrix-instruction layouts, and
  all floating-point semantics. A statement that needs any of these is
  `unsupported`, not `proved`.

## First five minutes

```bash
git clone <this repo> && cd wavetheorem
make deps     # elan (if missing) + BOTH Lean toolchains + pinned LARK
              # clone at BASE_COMMIT + patch applied + lark-CLI venv
make          # = make build + make gate
make verify   # pinned patch from a pristine base + 3 certificate rechecks
```

That is the whole entry point: four commands, then everything in
"What you can verify offline" is reproducible on a machine with no ROCm
device and no further network.

### The two-toolchain trap

Two toolchains are involved, and `lean-toolchain` cannot express both:

| tree | pins | why |
|---|---|---|
| this tree (library + kernel specs) | `leanprover/lean4:v4.36.0` (`lean-toolchain`) | the library builds and the axiom audit runs under 4.36.0 |
| `third_party/lark` (pinned verifier) | `leanprover/lean4:v4.19.0` (its own `lean-toolchain`) | the verifier tree does not build under 4.36.0 |

So `make deps` installs elan (if missing) and **both** toolchains up front;
every recipe that touches either tree puts `$HOME/.elan/bin` first on
`PATH`, and `lake` then selects the right toolchain per tree from the local
`lean-toolchain` file. `make verify` additionally exports `LARK_LEAN` (the
4.19 `lean` binary) for the certificate rechecks, exactly the way
`scripts/verify-patch.sh` already does. A single-toolchain setup will fail
`make verify` with a 4.19-vs-4.36 elaboration error — that is the trap
firing, not a bug.

## What you can verify offline

| command | what it proves |
|---|---|
| `make build` | the library elaborates under 4.36.0; the axiom audit ran as part of the build (fails on a new axiom, `sorry`, or a `native_decide` theorem); the two exes build |
| `make gate` | the CPU-only gate, in order: toolchain hash pin; clean build (audit included); campaign KV port on 4.19 (SKIP in this tree — the port lives in the parent project); the selftests; the challenge comparator (a weakened statement is a named `TYPE_MISMATCH`, not a pass); fixture schema validity; the pytest suite; the doc-staleness gate (self-test first, then the docs — backticked paths must exist, deployed-program hashes must be in the ledger when one ships, "not installed" claims re-verified, pin claims checked); the `THEOREMS.md` regenerate-and-cmp check; the zero-residual redaction gate; the independent-kernel (`nanoda`) recheck with sabotage control; the Loom reader tests + slot-copy certificate recheck (when `make deps` produced the checkout/venv); the patch-completeness check (the pinned checkout is pristine at `BASE_COMMIT` + exactly this patch, and every Lean module it changed vs base is inside the patch); Q1 split-mutation confinement (synthetic selftest when the source model tree is absent) |
| `make verify` | the pinned patch applied to a **pristine** base passes its loom tests, the upstream suite, and builds the Lean modules it adds; then a content-addressed recheck of the three Lark certificate reports (`slot-copy-reduced`, `kvstore-paged-indirect`, `g_dsp_zero_state`) under 4.19 |

No network after `make deps` (elan, toolchains, the pinned LARK clone, the
lark-CLI venv). No ROCm device anywhere.

## Layout

```
WaveTheorem/            the trusted library (27 files, 256 theorems)
WaveTheorem.lean        root import
kernels/<name>/         one directory per kernel: .loom source, contract.json,
                        fixtures, README.md, provenance.json, certificates/
kernels/_template/      the package template
fixtures/               shared fixtures
schemas/                JSON schemas for contracts and certificates
python/wavetheorem/     the CLI: rules, challenge comparator, intake, selftest
tests/                  pytest suite (incl. the challenge comparator's
                        sabotage test)
rules/                  the purity rule registry (rules --check enforces it)
scripts/                the gates (cpu-only-check.sh, theorem-index.sh,
                        check-redacted.sh, verify-patch.sh, cert-check.sh, ...)
third_party/lark-patch/ the pinned verifier patch + BASE_COMMIT + APPLY.md
third_party/lark/       the pinned checkout (gitignored; `make deps`)
docs/                   proof / trust / backlog / decision docs
THEOREMS.md             generated theorem + certificate index (make gate)
Makefile                deps / build / gate / verify
```

## The docs

| want | read |
|---|---|
| the trust model: what is proved, what is modelled, what is out of scope | `docs/02-TRUST.md` |
| the proof workflow | `docs/18-PROOF-WORKFLOW.md` |
| the challenge files and the comparator | `docs/32-CHALLENGE-FILES.md` |
| the verifier patch: what it is, how it is applied, its hazards | `docs/07-LARK-PORT-MEMO.md`, `third_party/lark-patch/APPLY.md` |
| the Loom reader specification | `docs/09-LOOM-READER-SPEC.md` |
| why a decision was made | `docs/04-DECISIONS.md` |
| what previous agents found confusing | `docs/21-AGENT-FEEDBACK.md` |
| the per-theorem inventory (file, line, axiom footprint) | `THEOREMS.md` |
| the agent floor (hard rules, traps) | `AGENTS.md` |

## Claim vocabulary

`proved_symbolic` / `proved_concrete` / `tested` / `refuted` /
`unsupported` / `timeout` / `not_attempted` — always with scope and
artifact hash. Never an unqualified "verified" (this README included).

## Provenance and redaction

This tree is a redacted copy of a larger internal project: machine
hostnames, private IPs, GPU PCI serials and BDFs, absolute home paths and
agent-config paths are bracketed placeholders, and
`scripts/check-redacted.sh` fails the gate if any original form is
reintroduced. No model weights are distributed here; the `.loom` kernel
sources are extracted kernel sources of a separate model project. The
license split (MIT code / CC BY 4.0 prose), the third-party verifier
notice, and what the certificates are and are not: `NOTICE`.
