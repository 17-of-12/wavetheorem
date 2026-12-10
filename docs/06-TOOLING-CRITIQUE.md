---
status: historical
owner: programme
---

# 06 — The research narrative, audited

The narrative that produced the design brief (ChatGPT research summary, 2026-11-23)
lists verification projects and a methodology. This file checks each claim against
the source and against measurement. Verdicts: **holds**, **partly holds**,
**wrong**, **unverifiable**.

The purpose is not to discredit the brief — much of it is sound and the repo
implements it. The purpose is to stop a local agent from spending weeks on the
parts that do not survive contact.

---

## 1. The tool list, item by item

### LARK — arXiv 2611.02028 (verified real, 2026-11-23)

Abstract claims, quoted: proves equivalence "under exact arithmetic"; "formalizes
the GPU machine model and the semantics of each operation in Lean 4 once per
target language"; an agent "decomposes the whole kernel semantics into smaller
segments and Lean 4 verifies this segmentation"; results GLM 5.3 10/12 Level-1
KernelCraft, Opus 5.5 5/5 Level-2, 9/10 production kernels verified, and "a new
data race bug in the tenth".

| Narrative claim | Verdict |
|---|---|
| Lean 4 semantics for AMD HIP exist | **holds** (per abstract) |
| Agent-driven segmentation then per-segment equivalence proofs | **holds** (per abstract) |
| Gives you FP8/BF16 correctness | **wrong** — "exact arithmetic" only. The narrative repeats the caveat but places it under a results table that invites the opposite reading |
| Public implementation by the authors | **wrong** — no code link on the abstract page; third-party summaries state the paper "does not report a public code release" |
| No implementation exists at all | **wrong** — see the independent implementation below |

#### The independent implementation: `harsh-nod/lark`

Read directly from the repository (2026-11-23): **15,662 files, 1,444 `.lean`
files, 655 modules under `lean/`, 15,681 files under `reproduction/`.** It states
plainly that it is "not the authors' code or a full reproduction of their
KernelCraft results".

What it actually contains, in its own words:

* A Lean machine with registers and **snapshot register transport** (HIP shuffle
  profile), memory traces, and whole-launch proofs of execution, actual-trace race
  freedom, output extraction and equality to an independent reference.
* **AMD work**: five 64-lane kernels with whole-launch certificates on two MI350X
  hosts; a native MFMA profile covering one 64-lane 16×16 tile; wave64 butterfly
  reduction against a real sum; native RMSNorm / FlashInfer RMSNorm / SGLang
  RMSNorm / fused RMSNorm / RoPE / QK-norm+RoPE / AWQ GEMM / softmax profiles.
* Certificate export + recheck commands (`verify-native-*`), **axiom audits**
  ("782 axiom-audit occurrences over 88 modules"), and explicit negative controls
  ("fourteen false Lean rejections", nine numerical rejection controls).
* An optional Mathlib **real interpretation** layer, with the paper's exact-real
  scope retained and IEEE/rounding guarantees explicitly excluded.

Two facts decide whether it is a starting point or a reference:

1. **Its HIP machine is wave64.** The repository's AMD profiles are 64-lane
   (MI350X / CDNA4), with "logical32 reductions inside physical wave64". The lane
   count is a per-profile parameter, not a hard-coded assumption, but **there is no
   wave32 RDNA4 profile**, and every lane-mapping proof is quantified over the
   profile's lanes.
2. **Its front end is CUDA/HIP source.** Loom programs are Loom IR executed by a
   Loom runtime, so the front end does not apply; a Loom→Lean translation would
   have to be written, which is the same binding problem in another costume.

#### Cost evidence, which the narrative omits

Profile versions run to `v24`; the README "retains the failed development history";
one profile reports fourteen false Lean rejections before acceptance. That is what a
single production kernel profile costs. Budget **weeks per profile**, not days, and
do not extrapolate from the paper's pass rates.

**What to take:** segmentation as the tractability device; the operator-semantics-
once trust boundary (this repo implements it as `Rule` values carrying proofs);
snapshot register transport for cross-lane work; and the negative-control
discipline that separates "proved" from "not yet refuted".

**What not to take:** the source-level front end (wrong artifact for Loom), the
exact-arithmetic core as a correctness claim for FP8 work, and the scale of the
per-obligation file explosion.

### lean_kernel_verify / LKV — github.com/facebookresearch/lean_kernel_verify

README, read directly: converts compiler-generated PTX/IR into a small KIR by a
mechanical frontend, and decides every check in Lean "with no GPU and no
hand-written model"; verdicts cover "the inputs of the case file, not every shape";
it does **not** check numerics, performance, CUDA C++, or race/deadlock freedom in
general. `scripts/lkv.py check` runs anywhere with Lean 4.34 and Python 3.10+;
`run` and `export` need the internal monorepo build.

| Narrative claim | Verdict |
|---|---|
| Converts compiler IR into a Lean-evaluable form, checks bounds/sync/output coverage | **holds** |
| Checks complete in about half a second | **holds** (reported), and it is a problem — see §2.4 |
| NVIDIA-only today | **holds** (Blackwell, `sm_100`/`sm_103`) |
| Useful reference for an AMD port | **holds**, and it is the single most useful one |

**What to take:** the frontend/engine separation, the four-verdict discipline
(PASS/FAIL/ERROR/UNDECIDED) that this repo copies as
PASS/REFUTED/UNKNOWN/ERROR/UNSUPPORTED, and the honesty that a case file is not a
universal claim. **What not to take:** its `native_decide`-based trust model, whose
axiom cost this repo's audit rejects.

### VeriTile — github.com/VeriInfra-Lab/VeriTile (verified real)

Embeds a typed **Triton-style DSL** in Lean 4 (`triton { ... }` syntax) with an
operational semantics over typed `Op` terms, contracts, and agent-assisted proof
generation. Ships VeriTileBench: 184 extracted repairs, 65 bug-detection
challenges, 269 pretraining kernels.

| Narrative claim | Verdict |
|---|---|
| Formal verification of Triton-style kernels | **holds** |
| Applicable to gfx1201 | **wrong** — Triton/PTX-shaped semantics; the AMD path is not there |
| "Verification at the GPU assembly level" | **wrong for VeriTile** — it is DSL-level. That description fits TensorLean (PTX) |

**What to take:** it is the closest published analogue to this project's design
(a typed kernel language with proved transforms and a negative-test corpus). Its
benchmark structure — separate bug-detection challenges from correctness proofs —
is a better shape than a single pass rate, and this repo should grow the same
separation (`Selftest.lean` fixtures are the seed of it).

### RESOLVE — arXiv 2610.05683 (verified real)

Language-agnostic validation by testing, then reduction of the concurrency, then a
proof of bitwise equivalence in F*/Pulse with no numeric tolerances. Secondary
reporting puts the proof step at roughly **2 hours and 5.5M tokens per kernel**,
and notes it cannot yet handle approximations such as a Taylor-series `exp`.

| Narrative claim | Verdict |
|---|---|
| Hybrid testing + formal verification for kernels | **holds** |
| Provides a cheap path | **wrong** — 2 h/kernel is the opposite of cheap |
| Useful here | **partly** — the *shape* (test → reduce → prove) is right; the F*/Pulse stack is not reusable with Lean |

**What to take:** the strongest argument in the whole narrative, arriving by
accident. Two hours per kernel means **per-candidate proof is dead on arrival**;
only rules proved once and replayed cheaply can survive. This repo's `Rule` record
carrying its own soundness theorem, and `replay_sound` composing stored proofs, is
the only design in the brief that survives that number.

### GPUVerify — real, old

Race and barrier-divergence analysis for OpenCL/CUDA subsets, tied to old compiler
versions. **Verdict on its use:** prior art for the *property*, not a tool to run.
No AMD path.

### TensorLean — github.com/TensorLean/TensorLean (resolves)

Instruction-level concurrency semantics at the **PTX** level. **Verdict:** study the
formalization approach; not portable to AMD ISA without a new model.

### Velvet / VerCors — arXiv 2610.24548 (verified real)

"Proving LLM-Generated GPU Kernels Correct and Safe: Floating-Point Verification in
Lean and VerCors". **Verdict:** the right reference for the numerical-contract
problem, which is the property LARK explicitly does not cover.

### AMD machine-readable ISA — the narrative's strongest engineering idea, overstated

Sources exist and are real: GPUOpen machine-readable ISA, the ISA specification
manager, the RDNA4 ISA reference, LLVM AMDGPUUsage.

| Narrative claim | Verdict |
|---|---|
| XML gives encodings, operands, formats, availability | **holds** |
| "An agent could develop an importer that automatically generates portions of a Lean architecture model" | **partly** — a *portion*, named correctly |
| The hard part is thereby reduced | **wrong** — the XML contains **no execution semantics**. It gives you decoder tables, operand metadata, validity rules and instruction vocabulary. It does not give you "what `v_add_co_u32` does to VCC when the carry is set" |

Concretely: `WaveTheorem/AMD/Gfx1201.lean` is exactly the generatable layer (facts
with provenance). The semantics layer is the part that must be written and audited,
and it is where the multi-month cost lives.

---

## 2. The methodology, audited

### 2.1 The three-layer split — **holds**, and this repo is that split

Formal verification on CPU, cost model on CPU, benchmarking on the card. Nothing to
argue with. The repo implements layer 1 and the deterministic part of the search,
and marks layer 2 as `ESTIMATED` everywhere it appears.

### 2.2 Superoptimisation with proved transformations — **holds**, with a cost warning

The idea is right and is the only economically viable form (see RESOLVE's 2 h per
kernel). Two things the narrative omits:

* Rules only pay for themselves above a break-even candidate count. Prove a rule,
  then replay it over N candidates; the audit must therefore make replay *cheap and
  structural* (this repo: replay is a fold over citations, no arithmetic). Track
  the break-even count explicitly in reports.
* Most proved pure-arithmetic rules never change the emitted code. **Measured
  here:** `lane * 16` and `lane << 4` produce byte-identical gfx1201 instruction
  streams at `-O2` (`scripts/probe-compiler-identity.sh`). The transformation
  table in the narrative is ordered by "potential benefit" with no such filter.

### 2.3 The candidate funnel (100 000 → 25 000 → 10 000 → 500 → 100 → 25 → 3) — **wrong in its ordering**

The narrative admits the numbers are hypothetical. The ordering is the problem:
formal checking is placed *before* ranking, and every stage is assumed cheap.

* LKV's reported ~0.5 s per check × 100 000 candidates = **14 hours** before a
  single candidate reaches a cost model. That is not a funnel, it is a stall.
* Measured here: enumerating and filtering 1 000 configurations with compiled
  boolean checks takes roughly **10 ms** in the search executable (520 legal,
  480 refused, each with a reason).
* Consequence: the cheap stage must be a **compiled decidable checker over data**,
  not a Lean elaboration per candidate. Proof-replay belongs after that filter and
  only for candidates that survive.

Correct ordering: enumerate → compiled legality (µs) → proof replay for the
surviving population (ms) → IR extraction and obligations (s) → functional
execution (s) → card.

### 2.4 The cost model — **partly holds, and the cheap bootstrap does not exist**

"Populate from AMD documentation, compiler output and empirical microbenchmarks"
is correct in principle. What the narrative does not say:

* No public **gfx1201 timing model** exists to bootstrap from (checked: gem5 stops
  at Vega/CDNA3, MGPUSim is GCN3, NaviSim is RDNA1, PantheonSim is functional-only).
* The cheapest CPU-side static bootstrap is unavailable: `llvm-mca` **rejects**
  `-mcpu=gfx1201` on LLVM 21 ("not a recognized processor for this target"),
  verified locally.
* So layer 2's first accurate version costs card time to calibrate — which is the
  resource the whole project was meant to protect. Rank correlation on a
  same-workload baseline is the only metric worth reporting; absolute error is a
  distraction.

### 2.5 The missing first milestone: binding

The narrative treats "don't prove a model that isn't the kernel" as a *safeguard*
somewhere in the middle of the design. It is the first milestone. LKV solves it by
compiling the real kernel on CPU and slicing its PTX; this repo states it as
`binding ∈ {compiler_derived, generator_derived, hand_reconstructed}` and refuses
to let a hand-reconstructed slice back a claim about a build.

### 2.6 The missing methodology: negative controls

The narrative's test section is a list of "deliberately broken kernels". That is
right, but the stronger statement is the one LKV makes: *verdicts cover the inputs
of the case file, not every shape*. A checker is characterised by what it refuses.
This repo's 31 fixtures (positive controls, refusal paths and no-op guards) are the seed; the backlog keeps growing
them.

### 2.7 Simulation: what the narrative actually offers, and what exists

The narrative lists **no simulator**. Read closely, its "Layer 2" is a cost model
fed by microbenchmarks, and its only simulation-adjacent items are the ISA XML
(metadata) and IRPF profile bundles (profiling). The funnel graphic is not
simulation.

What actually exists for RDNA4 testing without the card, verified 2026-11-23:

| Tool | Kind | Usable for gfx1201? |
|---|---|---|
| `loom-run --device=vulkan` on Mesa **lavapipe** (`lvp_icd.json` present on the R9700 host, mesa 26.0.8) | Functional execution of the **real Loom program** through Loom's own front end, on CPU | **Yes — the best option**, but it is the Vulkan lowering, not AMDGPU. Validates logic, addressing, coverage, masking. Expect no FP8 path |
| `loom-test` with `check.case` / `check.scenario` records | Loom's own declared checks | Yes, needs one experiment to confirm it runs device-free |
| `loom-compile --dump-ir-after-all --dump-ir-format=jsonl` | IR at every pass boundary, hashable | Yes — this is the binding artifact |
| PantheonSim (`pantheongpu/pantheonsim`) | Functional HIP binary execution on CPU; `gfx1201` profile; **no timing model** | Yes, functional only |
| NaviSim | Cycle-level **RDNA1** (`gfx1010`), 9.92 % from hardware on RX 5500 XT / W6800 | No — wrong architecture |
| gem5 AMD GPU | Vega / CDNA3 | No |
| MGPUSim | GCN3 | No |
| `ROCm/HIP-CPU` | Header-only HIP on CPU | No — archived 2020, incomplete |
| `llvm-mca` | Static scheduling analysis | No — rejects `-mcpu=gfx1201` |
| `hlky/rgp-inspect` | Decodes RGP traces, gfx1201 lane, per-instruction cycle attribution | Needs a real capture; useful to the card session |
| `harsh-nod/lark` | Independent LARK implementation: Lean machine, AMD wave64 profiles (MI350X), certificates, axiom audits | Methodology donor and read-only reference; not a fork base for gfx1201 (see §1) |

Conclusion: the simulation story is **functional execution on CPU** (Loom's Vulkan
path via lavapipe, plus PantheonSim as a second opinion) and **analytical models**
(occupancy, byte ranges, LDS conflicts, roofline ratios). There is no timing
simulator for gfx1201, and the brief was right to exclude building one.

---

## 3. What this changes in the plan

1. Keep layer 1 narrow (pure 64-bit address/layout) and keep replay cheap.
2. Add the IR-slice path from `loom-compile` as the binding step — it is on the
   host, CPU-only, and needs no card.
3. Use lavapipe execution as a **falsification** gate for logic/addressing before
   the card. Do not call its output a performance measurement.
4. Do not attempt instruction-level AMDGPU semantics. The cost is ~hours per
   kernel and the properties are the ones the card measures anyway.
5. Report proof cost per campaign and the break-even candidate count, or the
   Lean work cannot be defended as useful.
6. Treat every funnel number as unmeasured until it appears in a report with a
   timestamp, a hash and an environment fingerprint.
