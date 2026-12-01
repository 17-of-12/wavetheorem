# WaveTheorem

**Proof-guided GPU kernel engineering.** Lean 4 proofs about what an AMD kernel is allowed to do, checked by a CPU-only gate you can run yourself.

[![Code license: MIT](https://img.shields.io/badge/code-MIT-blue.svg)](LICENSE)
[![Prose license: CC BY 4.0](https://img.shields.io/badge/prose-CC%20BY%204.0-lightgrey.svg)](NOTICE)
[![Proofs: Lean 4](https://img.shields.io/badge/proofs-Lean%204-orange.svg)](WaveTheorem/)
[![Gate: CPU only](https://img.shields.io/badge/gate-CPU%20only-brightgreen.svg)](Makefile)

> **The kernel either reads inside its buffer or it does not. Here is the proof, and here is the command that checks it.**

A research project by **[17 of 12](https://github.com/17-of-12)**.

---

GPU kernels get fast by being rewritten — retiled, unrolled, fused, re-addressed. Every one of those rewrites moves indices around, and an index that steps outside its buffer rarely announces itself. It produces a plausible number, or a hang, or a fault nobody can reproduce. Testing finds some of it. Tests do not go looking for the address arithmetic a compiler will actually emit.

WaveTheorem proves the arithmetic. For a set of real RDNA kernels written in Loom IR, it states what each one is allowed to read and write — an index stays inside its buffer, a page offset is unique, a zero state stays zero — and machine-checks that statement against the kernel's own instructions.

The proofs are small, boring and specific on purpose. That is what makes them worth having: a narrow claim you can check beats a broad claim you must believe.

## Why this exists

An optimized kernel and a correct kernel are usually the same file, separated by a commit. The published performance work on this hardware moved split counts, tile shapes and KV layouts dozens of times; each move re-derived an address formula, and the failures were not always loud. One shipped bound was wrong and the proof checker was what found it, not the test suite.

So the rule here is: a kernel we claim to know something about has a statement, that statement has a proof, and the proof has an axiom footprint you can read. Nothing in this repository is asserted on the strength of a benchmark.

## What is in the box

| Piece | What it is |
| --- | --- |
| **The proofs** | 256 theorems in 27 Lean 4 files, core Lean only — no mathlib, no dependencies. Address and layout arithmetic for paged KV caches (f16, int8, fp8), page-table addressing with unique-writer properties, split/combine decode, zero-state preservation, slot copy. |
| **The kernel packages** | One directory per kernel: the Loom `.loom` source, the `contract.json` launch ABI being modelled, fixtures, and a certificate where the property was checked against the verifier rather than only stated. |
| **The verifier patch** | A **patch, not a fork**, against [LARK](https://github.com/harsh-nod/lark) (MIT) pinned at `0911ad6e`. It gives that verifier a Loom IR front end and adds the modules these proofs need. `make deps` clones the pristine base and applies it; we do not redistribute their tree. |
| **The gate** | `make gate` — one command, no GPU, no network, no model weights. Builds the proofs, audits their axioms, rechecks the certificates, and fails on anything stale. |

## How it fits together

```mermaid
flowchart LR
    K[Loom kernel source] --> I[Loom IR front end<br/>in the verifier patch]
    I --> S[Statement<br/>bounds, offsets, uniqueness]
    S --> P[Lean 4 proof]
    P --> A[Axiom audit<br/>and independent kernel]
    S --> C[Certificate<br/>bounded instance, rechecked]
    A --> G{Gate}
    C --> G
    G -->|green| R[Claim you may quote]
    G -->|anything else| X[unsupported / refuted]
```

Every arrow is a step someone can rerun. Nothing in the right-hand column is produced by a benchmark, and no claim leaves the gate unqualified.

## Try it

Four commands, on any CPU-only Linux box:

```bash
make deps     # elan + the two pinned Lean toolchains + the LARK base at its pin, patched
make build    # build the proofs
make gate     # the whole gate: proofs, axioms, certificates, fixtures, staleness, redaction
make verify   # recheck the certificates through the verifier
```

The first run downloads two Lean toolchains (this tree pins Lean 4.36.0; the verifier pins 4.19.0). That is the only setup surprise, and `make deps` handles it — you do not need Lean installed beforehand.

When it is green, the last line says so, and `THEOREMS.md` lists every theorem with the axioms it depends on. If a proof were to acquire a new axiom, or use `sorry`, or smuggle in `native_decide`, the build would stop instead.

## What a proof here does and does not mean

These are the three words the project uses, and they are not interchangeable.

**Proved.** The statement holds for the kernel as modelled, with an axiom footprint you can inspect. The audited set is `{propext, Classical.choice, Quot.sound}`. The build fails on any wider axiom, on `sorry`, and on `native_decide` (which would move trust into the compiler). The same declarations are exported and rechecked by an independent kernel — `nanoda`, a different trust root — with a sabotage control that must be refused.

**Modelled.** The model is the kernel's address and layout arithmetic, not silicon. It has no memory, no flags, no EXEC mask, no floating point and no concurrency. The certificate records under `kernels/*/certificates/` are derived representations of bounded instances, produced by the pinned verifier — not statements about a compiled binary.

**Out of scope.** Wave size and the EXEC mask, SGPR/VGPR uniformity, LDS banks and conflicts, atomics and cross-workgroup synchronisation, matrix-instruction layouts, and every question about floating-point results. A claim that needs any of those is `unsupported`, not proved. The fail-closed list is in [`docs/02-TRUST.md`](docs/02-TRUST.md).

If you are looking for "this GPU kernel is correct", that is a larger claim than anything here, and this repository does not make it.

## Where the depth lives

The README is the door; the reasoning is in `docs/`.

| If you want to know | Read |
| --- | --- |
| what is trustworthy and what is modelled | [`docs/02-TRUST.md`](docs/02-TRUST.md) |
| how a kernel gets admitted to this repository | [`docs/14-KERNEL-INTAKE.md`](docs/14-KERNEL-INTAKE.md) |
| how proofs are written here, and what it costs | [`docs/18-PROOF-WORKFLOW.md`](docs/18-PROOF-WORKFLOW.md) |
| what a change must not alter, and how that is measured | [`docs/23-EQUIVALENCE-METRICS.md`](docs/23-EQUIVALENCE-METRICS.md) |
| what the verifier patch changes, and why | [`docs/07-LARK-PORT-MEMO.md`](docs/07-LARK-PORT-MEMO.md) |
| what previous agents found confusing | [`docs/21-AGENT-FEEDBACK.md`](docs/21-AGENT-FEEDBACK.md) |
| what is next, and what was decided | [`docs/03-BACKLOG.md`](docs/03-BACKLOG.md), [`docs/04-DECISIONS.md`](docs/04-DECISIONS.md) |

## Ground rules

Every claim carries a scope and an artifact hash, and the vocabulary is fixed: `proved_symbolic`, `proved_concrete`, `tested`, `refuted`, `unsupported`, `timeout`, `not_attempted`. An unqualified "verified" appears nowhere in this repository, this README included.

The tree is published with hosts, serials and deployment paths removed — the technical content and the traps are kept, the infrastructure identity is not. `scripts/check-redacted.sh` runs inside the gate, so a reintroduced identifier fails the build rather than reaching anyone.

## Licence

Code is MIT. Prose and figures are CC BY 4.0. The verifier patch is distributed under the terms of the MIT-licensed project it patches; see [`NOTICE`](NOTICE) for the exact statement, including what is derived and what is not distributed.
