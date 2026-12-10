---
status: historical
owner: programme
---

# 12 — External evidence gathered 2026-11-24 (web), for agents to work from

Collected because three of this project's decisions were made on "no public
information exists". Two of those now have public information, one still does not.
Read §0 first: it says which of our decisions these results change.

## 0. What these results change

| Our standing position | New evidence | Action |
|---|---|---|
| "RDNA4 WMMA fragment layouts have no public formal model — do not start" (`docs/11` §1 row 20, kill criterion 5) | **changed**: an RDNA4 wave32 lane→element layout for `v_wmma_f32_16x16x16_f16` is published, and AMD's ROCm blog points at the fragment/accumulator layouts | the lane is *no longer unspecified*; it is still unformalised and community-sourced. Do not delete the kill criterion, re-aim it at "vendor-authoritative spec" |
| "per-SIMD VGPR budget unknown, keep it symbolic" (`docs/01` §2, `WaveTheorem/AMD/Gfx1201.lean`) | **changed**: a secondary source states gfx1100 / gfx1151 / gfx1201 all have **1536 VGPRs per SIMD** | record as `mustVerify`; there is **no confirmation path** on this hardware (counters unimplemented, no device query) - see §2 |
| "no formal RDNA4 memory model exists" | **unchanged** — nothing found | barriers/fences stay fail-closed |

## 1. WMMA lane mapping for RDNA4 (gfx12), wave32

- `github.com/JohnTDI-cpu/rdna4-wmma-guide` — "WMMA lane mapping for AMD RDNA4
  (gfx12) + fused …". Presents a **column-distributed** fragment layout for wave32
  with a worked 16×16 tile: lanes 0–15 and 16–31 form two sub-groups, 8 rows per
  sub-group, threads run along N (columns), and the guide explicitly names "the
  common mistake" (assuming a row-distributed layout).
- `github.com/ROCm/legacy-rocm-build/issues/6025` — titled **"ROCm Documentation
  Gap: WMMA Output Lane Mapping for gfx12"**. Important: this is AMD's own tracker
  acknowledging the documentation gap, i.e. the layout is not in the vendor docs.
- `rocm.blogs.amd.com/software-tools-optimization/rdna-fp16-gemm/README.html` —
  AMD's own FP16 GEMM walkthrough for RDNA3/RDNA4. Read directly (2026-11-24): it
  **states the RDNA4 layout itself** — lane L holds column L mod 16, accumulator
  element g holds row 8·(L/16)+g, K offset 8·(lane/16) — and its kernel is
  cross-checked against hipBLASLt on a real RX 9070 XT (gfx1201). So this is not a
  community-transcribed table: it is an AMD-platform statement with an empirical
  validation, for **one instruction shape** (`v_wmma_f32_16x16x16_f16`, wave32).
  It is still not `documented`: AMD's own tracker says the mapping is missing from
  vendor documentation, and one shape is not the 20+ shapes the twins use.
- `hipfire` RDNA/WMMA distil — same column-distributed layout claim; also the
  source of the VGPR figure in §2.

**How to use it:** as a *specification candidate* for a formal `WmmaFragment`
model, not as ground truth. Any proof built on it inherits a trust label
(`mustVerify`), and the model must be validated against a real kernel's output
before any claim leans on it. The honest consequence: the GEMM lane moves from
"impossible" to "expensive and externally-sourced", not to "open".

## 2. Per-SIMD VGPR budget

- Secondary source (`hipfire` distil, above) states gfx1100, gfx1151 and gfx1201
  all have **1536 VGPRs per SIMD**.
- Consistent with AMD's GPUOpen occupancy article, which gives 1536 VGPRs per SIMD
  for the RX 7900 XTX (RDNA3).

**How to use it — and two corrections to earlier drafts of this file.** `Device`
has no `vgprBudgetPerSimd` field; the budget is a *parameter* of
`wavesPerCuWithVgpr` (`WaveTheorem/AMD/Occupancy.lean`), and no host query exposes
it — the KFD read-back used in `docs/01` gives gfx target, SIMD count, wave slots
and LDS size, not the VGPR file. Record 1536 as a `Fact` with `mustVerify`.

The behavioural confirmation plan from the previous draft (two kernels at 96 and
104 granulated VGPRs/wave, residency dropping from 16 to <=14 waves/SIMD) **is not
executable on this hardware.** The 2026-11-24 campaign (see
`[project-home]/projects/inkling/kernel-autotune/HANDOFF-KERNEL-CAMPAIGN-2026-11-24.md` and its
audit) reports that gfx1201 hardware counters return
`UNIMPLEMENTED ... families 0x400`, so residency cannot be measured at all —
occupancy is modelled from the compile report. What the compile report *does* give
is the per-kernel granulated VGPR count, which is the input to the model, not a
check on the budget.

Consequence: 1536 stays `mustVerify` with no available confirmation path, and every
occupancy verdict in `Campaign/` must be presented as conditional on it. Do not
promote it because two secondary sources agree.

## 3. Prior art that reframes the plan

- **Verigrad** (NeurIPS 2026): "Verification-Driven Multi-Agent GPU Kernel
  Generation for High-Order MLIP Derivatives" — a different domain (molecular
  potentials) but the same architecture (agents + verifier in the loop).
- **ProofWright** (Chatterjee et al., 2026): LLM agents annotate CUDA kernels for
  the VerCors deductive verifier; proves memory and thread safety, and equivalence
  **only for element-wise kernels with one output per thread**, with manual
  preprocessing and hand-checked annotations. That is the honest baseline our work
  should be compared against, and it is a lower bar than LARK's.
- **AMDKernelVault** (2026): "Large-Scale Datasets and Agentic Training for AMD GPU
  Kernel Optimization" — a dataset for AMD kernel optimisation. Relevant to the
  measurement/tuning agent, not to the proof work.
- **FloatSpec** (Beneficial AI Foundation, 2026): formally verified floating-point
  library for Lean 4. Noted only: it is the first plausible route to FP8/FP16
  *numerical* claims in Lean. Policy still keeps numerics out of our proof claims
  (`docs/02` §4) — this is a future dependency to evaluate, not to adopt now.

## 4. Searched and not found (record as negative results, do not re-search weekly)

- No AMD-authored memory consistency model for RDNA4 suitable for formalisation.
- No public formal model of gfx12 WMMA/WMMA-like instructions in any proof assistant.
- No published replication of LARK's KernelCraft numbers by a third party.
- No AMD-official documentation of the Loom IR op semantics beyond the local SDK
  docs (`[user-home]/build/hrx-system/loom/docs/`, which are authoritative for
  us because they ship with the compiler).

## 5. Standing instruction to agents

Cite the URL with the claim. If a result is community-derived, say so in the same
sentence. Do not upgrade a `mustVerify` fact to `documented` because two blogs
agree — two blogs are one source, and the write-up must survive the R9700
read-back or the host check.
