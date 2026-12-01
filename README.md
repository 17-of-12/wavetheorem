# WaveTheorem

**Proof-guided GPU kernel engineering.** Open-source GPU kernel library and
optimization framework featuring machine-checked Lean 4 proofs, AMD RDNA execution
semantics, and reproducible hardware benchmarks.

Lean 4 is the proof authority for a deliberately narrow, explicitly modelled
property class; real hardware remains the only authority on speed.

> Status: the *verification* library exists and is verified, and three kernel
> packages are strict-admitted: `kernels/slot-copy-reduced` (the first
> Reader-translated package with a Lark certificate), `kernels/kvstore-paged-f16`
> (the first source-extraction package) and `kernels/kvstore-paged-f16-live`
> (the same proof bound to the production program `13762314…`, live 2026-11-27 →
> 2026-11-28; deployment history in `docs/34-DEPLOYMENT-LEDGER.md`; Reader v0
> cannot express its memory-indexed page table, `docs/14` §1b). The distributable **kernel
> library** the description promises does not exist yet - see
> `docs/13-ROADMAP.md` (Track A closes first, WP-043 is the first kernel
> package). The Lean package and namespace are `WaveTheorem` (renamed
> 2026-11-24; ADR-012).

**This is a scaffold with a working core, not a working optimiser.** What exists
is real and verified; what does not exist is listed as backlog, not faked.

Source design brief: `~/Downloads/rdna4-lean-kernel-optimizer-handoff.md` (2026-11-23).
Read `docs/00-HANDOFF.md` first if you are picking this up, then
`docs/13-ROADMAP.md` for where the project is going (dual target, upstream
emulator backend, public release), `docs/15-KERNEL-QUEUE.md` for what is live and
what proving it would take, and `docs/03-BACKLOG.md` for the queue.

## Quick start

```bash
export PATH="$HOME/.elan/bin:$PATH"     # Lean 4.36.0 via elan (pinned in lean-toolchain)
lake build                              # ~3 s; ends with an axiom audit; no Mathlib
./.lake/build/bin/wavetheorem-selftest    # 31 fixtures, including refusals and no-op guards
./scripts/probe-compiler-identity.sh    # does a rewrite survive -O2?
python3 python/wavetheorem/cli.py rules --check
python3 python/wavetheorem/cli.py check-cert fixtures/address-slice.cert.json
```

## What it does today

* `WaveTheorem/Core/Expr.lean` — pure 64-bit expression domain with an executable
  denotation and semantic equivalence.
* `WaveTheorem/Core/Layout.lean` — tile/lane indexing: bounds, injectivity, tile
  disjointness, owner uniqueness, and **exact-once coverage** over a full grid.
* `WaveTheorem/Core/Address.lean` — the `Nat` → machine-address bridge, with the
  no-wrap obligation stated as a hypothesis rather than assumed.
* `WaveTheorem/Rules/Pure.lean` — six rule families (eight registry entries: the
  power-of-two rule is instantiated at three shift amounts). Each rule is a **value carrying
  its own soundness theorem**, so a rule cannot exist unproved.
* `WaveTheorem/Certificates/Replay.lean` — certificates are ordered citations of
  pinned rule versions at positions; replay composes stored theorems, so checking
  a candidate costs no re-proof. Includes `replay_sound` and a reconstruction
  check (`replay_matches_sound`) so a certificate cannot prove something the build
  does not compile.
* `WaveTheorem/Checks/AxiomAudit.lean` — structural axiom audit run **as part of
  `lake build`**. A `sorry`, a `native_decide` or a foreign axiom fails the build.

* `WaveTheorem/AMD/Gfx1201.lean` — the R9700 device record, every constant carrying a
  source and a confidence label; unverified ones are listed rather than assumed.
* `WaveTheorem/AMD/Occupancy.lean` — residency arithmetic with the LDS cliff proved and
  the per-SIMD VGPR budget kept **symbolic**, because no RDNA4 figure could be
  verified from the sources checked.
* `WaveTheorem/Campaign/KvConfig.lean` — paged-KV tiling parameters (vector width,
  workgroup size, stride, rows per tile) with proved row disjointness, exact-once
  access ownership, exact row coverage and last-row bounds.
* `ConfigSearch.lean` — enumerates the parameter space, keeps only candidates whose
  obligations are discharged, orders them by a **stated priority list** (not a
  magic score) and emits a test plan for the GPU session.

## What it does not do

No GPU execution, no ROCm, no Loom integration, no disassembly importer, no timing
model, no registry, no production changes. The candidate bundle is a plan, never a
result. See `docs/03-BACKLOG.md` and `docs/05-GPU-SESSION-BRIEF.md`.

## The one measured result that should shape the next campaign

`lane * 16` and `lane << 4` compile to **identical instruction streams** for
`gfx1201` at `-O2` (`scripts/probe-compiler-identity.sh`). The rewrite rule
families in this repository are therefore fixtures that demonstrate the machinery,
**not** optimisations. Spending GPU time on rewrites LLVM already performs is the
most likely way to make this project worthless; measure identity before spending
hardware time, every time.

## Layout

```
lean-toolchain lakefile.toml         pinned toolchain, no external Lean deps
WaveTheorem/                           the trusted library (proofs)
Selftest.lean                        positive + refusal fixtures
schemas/                             contract, KIR, certificate, report (JSON Schema)
rules/pure.toml                      registry mirror for non-Lean tooling
python/wavetheorem/cli.py              structure/provenance checks (not soundness)
scripts/                             bootstrap, probe, cpu-only check
ConfigSearch.lean                    parameter-space enumeration (CPU only)
docs/                                numbered docs; `docs/29-READING-MAP.md`
                                     maps task -> doc. Start at 00 (handoff).
third_party/lark-patch/              upstream patch: Loom IR input language (MIT)
fixtures/                            illustrative KIR + certificate (schema-valid)
```

## Conventions

* Verdicts: `PASS`, `REFUTED`, `UNKNOWN`, `ERROR`, `NOT_RUN`, `UNSUPPORTED`.
  `UNKNOWN` is never a pass.
* Evidence levels: `PROVED_KERNEL`, `PROVED_EXTENDED_TCB`, `CHECKED_FINITE`,
  `TESTED_EMPIRICAL`, `ESTIMATED`.
* A claim states what it covers *and what it does not*. No `verified: true`.
