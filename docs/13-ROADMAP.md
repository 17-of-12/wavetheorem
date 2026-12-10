---
status: superseded
owner: programme
superseded_by: docs/46-PROGRAMME-DIRECTION.md
---

# 13 — Roadmap: dual-target, upstream backends, public release

Source: `~/Downloads/waveproof-dual-architecture-open-source-handoff.md` (2026-11-24),
read in full and folded into this plan. That document extends `docs/00-HANDOFF.md`; where
the two disagree this one wins, and where this one disagrees with what the repository
actually does, the repository wins and this file gets corrected.

The short version: the project's *subject* is no longer one card and one model. It is a
reusable library of machine-checked GPU knowledge plus a CPU-first pipeline, with gfx1201
(R9700) and gfx1151 (Strix Halo) as two instantiations and Loom/Inkling as two consumers.
Everything currently built stays; nothing is restarted to match somebody's directory layout.

## 0. What is actually new in that handoff

Three things, in order of consequence.

1. **Rocjitsu exists.** AMD ships an emulation toolkit under `ROCm/rocm-systems`
   (`emulation/rocjitsu`) with documented standalone topologies `gfx1151.json` (RDNA3.5)
   and `gfx1201_r9700.json` (RDNA4), a `functional` execution mode (default) and a
   `clocked` one, plus a race detector whose documented scope is within-workgroup hazards
   only. **Verified 2026-11-24**: the overview and configuration pages return HTTP 200, the
   preset filenames appear verbatim in the configuration docs, and the monorepo lists
   `emulation/rocjitsu`. This is the first credible CPU-side *executable-artifact* oracle
   for our two targets, and it changes the shape of the "how do we validate without a card"
   question in `docs/06-TOOLING-CRITIQUE.md`.
2. **A dual target is mandatory, not a later port.** gfx1151 and gfx1201 differ in memory
   system, not just in ISA: unified memory with CPU contention versus dedicated VRAM with
   transfers. A rule proven once and instantiated twice is the strongest portability claim
   available to us, and it is only available if the capability record is a parameter from
   day one.
3. **Public release is part of the design, not an afterthought.** Release ladder, licensing,
   provenance, secret scanning, CPU-only CI, kernel packages with claim manifests, and
   honest per-claim status vocabulary.

Two claims in that handoff need correcting or verifying before anyone builds on them:

- It states FP8 E4M3 KV is operational on the R9700 with **four sessions at 196,608
  context**. Our own record is **21K populated depth** with two streams at 140.6 tok/s.
  These are not in conflict — configured capacity versus measured populated depth — but the
  difference matters and must be stated as such, never as agreement.
- It says "do not make FP8 support a new implementation task". Agreed, and our policy
  already forbids *proving* FP8 numerics (`docs/02` §4). Verifying that the existing FP8
  path behaves as claimed is a work item; implementing it is not.

## 1. Where we actually stand

Honest inventory against the handoff's WP-00..WP-13. "Have" means it exists and is
verified in this repository, not that it is finished.

| ID | Handoff task | Our status | Evidence |
|---|---|---|---|
| WP-00 | Existing-state audit | **Have** (continuous) | `docs/01`, `docs/07`, `docs/12`, git history |
| WP-01 | Rocjitsu qualification | **Not started** — new WP-038 | presets verified to exist; never run |
| WP-02 | Backend abstraction | **Partial, wrong shape**: we have `loom-run`/`loom-test` CPU execution, no adapter interface | `docs/09`, WP-032 |
| WP-03 | Shared semantics + two providers | **One provider (gfx12 only), capability record present** | `WaveTheorem/AMD/Gfx1201.lean`, ADR-011 |
| WP-04 | Compiler artifact capture | **Partial**: IR reader exists, IR-dump hash binding specified, not yet wired (D7) | `docs/09`, `docs/11` |
| WP-05 | First reusable proof | **Have** | 8 registry rules, replay soundness, mutation suite |
| WP-06 | Differential fixture corpus | **Not started** — WP-039 | — |
| WP-07 | Strix Halo calibration | **Not started** | — |
| WP-08 | R9700 calibration | **Blocked**: no idle card (both gfx1201 nodes serve production) | `docs/13` §7 |
| WP-09 | Search runner + evidence ledger | **Partial**: deterministic search + TSV bundle; no content-addressed ledger | WP-025 |
| WP-10 | Standalone dual-target kernel | **Not started** (needs WP-07/08) | — |
| WP-11 | Loom bridge | **Have, informal**: the kernel shortlist and the Reader are that bridge | `docs/08` |
| WP-12 | Ablation study | **Not started** — WP-041 | — |
| WP-13 | Release readiness | **Not started** — WP-042 | — |

The formal core is in better shape than that table suggests and the *systems* work is in
worse shape: we can prove preservation and coverage on a real machine model, and we cannot
yet execute a compiled artifact without a card or rank candidates against measurements.

## 2. Track order (what we do next, and why in that order)

**Track A — finish the first certificates (in flight, unchanged).** D1/D2/D3/D4/D5/D7 from
`docs/11`. The finish line stands: five shipped scalar KV/copy kernels, structural
certificates, bound to `llm.loom` by IR-dump hash. This track is why the project has a
theorem at all, and it is close enough that abandoning it for a new architecture would be
the mistake the handoff itself warns about ("do not restart to match a directory layout").

**Track B — gfx1151 as a first-class instantiation (new, WP-040).** Extract the capability
record type from `Gfx1201.lean` into `WaveTheorem/AMD/Capability.lean`; add
`WaveTheorem/AMD/Gfx1151.lean` with the APU's own values (wave slots, LDS, no VGPR budget
claim). Port the *proofs that are already generic* — layout coverage, `preserves_outside`,
occupancy arithmetic — and refuse the ones that are not (anything quantified over gfx12 lane
mapping). Deliverable: one shared theorem, two instantiations, two capability records, and a
table of which obligations instantiate cleanly and which do not. That table is the real
research result; a kernel that merely compiles twice is not.

**Track C — execution backends (new, WP-038).** Qualify Rocjitsu behind an adapter, keep
`loom-run`/`lavapipe` as the local backend, and treat both as oracles rather than truth.
Gate: the qualification matrix in `docs/06` §Rocjitsu, with negative controls (off-by-one
store, wrap, missing barrier, wrong inactive-lane behaviour) — a backend that passes a
correct kernel and also passes a broken one has told us nothing.

**Public identity (settled 2026-11-24, ADR-012).** WaveTheorem, repo `wavetheorem`,
described as "Open-source GPU kernel library and optimization framework featuring
machine-checked Lean 4 proofs, AMD RDNA execution semantics, and reproducible
hardware benchmarks." Name checked: no repository, package or paper uses it. The
Lean/Python namespace still says `WaveTheorem`; `scripts/rename-project.sh` migrates
it and is verified in a clone (build, 14/14 selftest, registry check). Do not
rewrite historical docs during that migration.

**Track D — release ladder (new, WP-042).** Start with 0.1: the formal core, the rules, the
capability records and the standalone examples, replayable on CPU from a clean checkout,
with limitations stated. Do not wait for a dual-target kernel package to publish something
true. Every artifact gets a claim status from §4, and no artifact gets an unqualified
"verified" badge.

Release 0.1 remains blocked on two owner decisions, not on engineering: the license
(Apache-2.0 for patent terms versus MIT for simplicity, against an MIT-licensed upstream
patch) and the copyright holder line. `CITATION.cff`, `SECURITY.md` and the secret scan
follow from those.

Dependency order: A and B share the certificate plumbing; C is independent and small; D
publishes whatever A/B/C have produced. Nothing in B/C/D is allowed to change Track A's
trusted definitions — that is what "frozen `Ops α`" and the axiom gate are for.

## 3. Rocjitsu: what we verified, what we must measure

Verified facts (2026-11-24, HTTP 200 on both pages, preset names quoted from the docs, and
`emulation/rocjitsu` present in `ROCm/rocm-systems`):

- Presets `gfx1151.json` and `gfx1201_r9700.json`, described by AMD as standalone
  single-GPU simulation topologies.
- `exec_mode: "clocked"` versus the default `"functional"`.
- A documented race detector, scoped to within-workgroup hazards.

What we do **not** know and must not assume: opcode coverage on either target, whether
`clocked` mode is calibrated for these parts, whether the interposer works when the process
already has a real GPU visible, and how slow it is in practice. Every one of those is a
measurement, not a documentation read.

Qualification rules (binding, from the handoff and our own history):

1. Pin a commit. Never install nightly ROCm over a working system to get an emulator.
2. Build and run in an isolated prefix/container with environment variables scoped to the
   child process. **Never** interpose into the running inference services on either card.
3. Refuse silent fallback: a simulated run that quietly reached real hardware is a failed
   qualification, not a pass. Check target metadata and verify it.
4. Negative controls are mandatory, in both directions: a broken kernel must fail, and an
   unsupported opcode must be reported, not no-op'd.
5. Record per-run: backend commit and config digest, actual target, artifact digest, dispatch
   dimensions, wave mode, output hashes, faults, unsupported instructions, host wall-clock,
   and an explicit `simulated` / `hardware` / `unknown` tag.

Kill criteria: if Rocjitsu cannot execute a scalar copy kernel with a deterministic oracle
on either target inside a day of work, we stop qualifying it, file the minimal reproducer,
and keep `loom-run`. The formal track does not block on it.

## 4. Claim vocabulary (adopt now)

Replace ad-hoc "proved/estimated" with the handoff's per-claim status, applied to every
certificate and every manifest:

`proved_symbolic`, `proved_concrete`, `tested`, `refuted`, `unsupported`, `timeout`,
`not_attempted` — each attached to an explicit statement, scope and artifact hash.
`proved_concrete` means a finite case, never "all shapes". `tested` means a named test set,
never a theorem. A resource timeout is `timeout`, never "false". `docs/02`'s axiom gate
already enforces the proof side of this; the vocabulary extends it to reports.

## 5. What we will not do

- Touch the running services, kernel packages, model files, ROCm install or boot
  configuration of either production target. The R9700 nodes both serve traffic; a
  benchmark needs a lease, not a free card.
- Prove FP8/FP16 numerics, or treat tolerance tests as theorems (`docs/02` §4).
- Model WMMA semantics from a blog plus a community guide. The layout is now published
  (one instruction shape, empirically validated by AMD on gfx1201) — that re-aims kill
  criterion 5 to "vendor-authored spec for every shape used", it does not open the lane.
- Let a simulator result rank as a measurement, or a proof authorise a deployment.
- Publish anything — code, prompts, benchmark metadata, hostnames — without a provenance
  and secret scan first.

## 6. Facts to settle before they are quoted again

| Claim | Who says it | How it gets settled |
|---|---|---|
| FP8 E4M3 KV runs 4 × 196,608 context | both handoffs | **settled 2026-11-24 (campaign §6):** production ladder measured 195,424-token prompts end to end at 29.4/32.8 tok/s, single session per rung; four-session concurrency at that depth is still only projected from kernel sums, not measured |
| Wave32 is the deployment mode on both gfx1201 and gfx1151 | both handoffs | read the code-object descriptor, not the compiler default |
| 1536 VGPRs per SIMD on gfx1201 | one secondary source | **cannot be settled on this hardware**: gfx1201 counters are `UNIMPLEMENTED families 0x400` (campaign trap list), so residency is modelled from compile reports. Stays `mustVerify` (`docs/12` §2) |
| Both R9700 nodes are in use | our own `systemctl` read-back | already settled: `GPU-df296ae9...` (Inkling), `GPU-4797dac4...` (Qwen 35B) |
