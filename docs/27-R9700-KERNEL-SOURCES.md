---
status: reference
owner: engine
---

# 27 — R9700 kernel sources on this box, and the proof artifacts they feed

Written 2026-11-27 by the engine lane. Companion to `docs/24` (what other
serving stacks do) and `docs/25` (which kernel techniques are adoptable). This
file answers a narrower question: **which of those techniques exist here as
actual gfx1201 kernel code we can read, what is the evidence class, and which
proof artifact does each one justify?**

It is a provenance and reading index, not a new survey. Claims about a kernel
below are only as strong as its column: source, binary, or published
measurement.

## What is on the box

| Material | Path | Form | Evidence | Licence |
|---|---|---|---|---|
| **Our deployed kernels** | `inkling/tmp/reproduce/fullc2304/llm.fullc2304.loom` (`9bcdfe18…`, 5,844,674 B, deployed 2026-11-26 18:21 UTC — the backup timestamp; this row originally said 2026-11-27; predecessor `moe_pad/llm.moe_pad.loom` `472c4e01…`). The program this row describes is **superseded** — current deployment: `docs/34-DEPLOYMENT-LEDGER.md`. Extracted attention bodies in `inkling/work/kernels/*.loom`; HSACOs in `inkling/work/fp8/gate-logs/step24-artifacts/` | Loom IR + gfx1201 code objects | source, ours | ours |
| **Paiton** | `[user-home]/projects/paiton-kernels/codeobj/{attn,moe,ops,vision,dflash2,dspark}__gfx1201.co`; table in `kernels.csv` | 6 code objects, 281 kernels, wave32 WMMA | **binary** (no source) | **no grant** — ideas only |
| **aiter gfx1201 FMHA** | `[user-home]/research/aiter/aiter/ops/flydsl/kernels/fmha_gfx1201/{flash_attn_func.py,flash_attn_func_fp8.py}` | source, wave32 WMMA, FP8 scale folding | source | Apache-2.0 |
| **composable_kernel** | `include/ck_tile/ops/fmha/pipeline/block_fmha_fwd_splitkv_pipeline_nwarp_sshuffle_qr_ks_vs.hpp`; `block/page_block_navigator.hpp`; `kernel/fmha_fwd_splitkv_combine_kernel.hpp` | source, generic gfx12 | source | MIT |
| **llama.cpp** | `ggml/src/ggml-cuda/{fattn-common.cuh,vecdotq.cuh,mmq.cuh,mmq-config-rdna4.cuh}` | source, HIP backend to gfx1201 | source | MIT |
| **Marlin** | `[user-home]/research/marlin/marlin/marlin_cuda_kernel.cu` | source, 4-bit LUT dequant | source | Apache-2.0 |
| **ExLlamaV3** | `exllamav3_ext/cache/q_cache.cu`, `cache/quant.py`, `generator/pagetable.py` | source, paged quant cache | source | MIT |
| **rdna4-amd-infer** | `engine/kernels/ie_inkling_glob_q4kv.inc` and 100 more `.inc` files | source, 101 kernel files (README claims 310 kernels) | source | **none** — ideas only |
| **hanw/amd.c** | `kernels/ie_kernels.c`, `kernels/ie_mk.c` | source, base gfx1201 kernels + megakernel | source | **none** — ideas only |
| **Radiance** | [gpu-host] `~/radiance-src/arch/inkling2/inkling2.cpp`, `docs/OPS.md` (PR 586) | source, int8 KV, gfx1201 build | source, unmerged | Radiance source |
| **Not usable** | FA2/FA3, AWQ/GPTQ, vLLM, SGLang, MLC | CUDA/CDNA or serving-only | — | — |
| **Strata** | source: `[project-home]/projects/kernel-rea/src/Strata-0.2.23/` (tag `v0.2.23` = `4560d037…`); gfx1201 code object: `[project-home]/projects/kernel-rea/artifacts/strata-inkling-0.1.70-gfx1201.co` (`63b8bf45…`) | source + binary, Inkling-2 RDNA4 backend, 252 distinct kernel names all resolving into `engine/src/inkling2/hip/` | source **and** binary | MIT |
| **No source here** | vLLM-Redshift | containers/reports only | — | — |

Strata moved out of the "no source here" row on 2026-11-28: it is now the only gfx1201 kernel set on this box that is
simultaneously source-complete, licence-granted (MIT), and carrying an extractable code object to bind a hash to. Two
caveats travel with it and both are recorded in `[project-home]/projects/kernel-rea/HANDOFF-TO-KERNEL-LANE.md`: the shipped
binary comes from `f-0221-rc1 d8d4c2d16f6e`, a commit **not** in the public repository, so the tag is close but not
identical — 15 tag-declared kernels are absent from the gfx1201 object, all unguarded `__global__` definitions, so
"arch-gated" does not explain them; and a Strata kernel translated by hand is `hand_reconstructed` at best, because
their certificates come from Loom IR and Strata is C++ HIP. Harvest, do not port.

WP-070 (2026-11-28) harvested without porting: `kernels/strata-r9700/` binds the `63b8bf45…`
code object and the compiler resource record of its 378 kernel entries (TESTED_EMPIRICAL —
the compiler's claim about its own code, not a device fact), and
`WaveTheorem/Campaign/StrataR9700.lean` checks what that record implies for
`WaveTheorem/AMD/Occupancy`: no kernel in the set trips the LDS cliff (worst request
43,520 B against the 65,536 B pessimistic per-CU budget; the worst is limited to one
workgroup per CU, never to zero), and the record refutes any per-SIMD VGPR budget below 256
under its assumptions while the budget itself stays symbolic. The geometry verdict:
`n_head · head_dim` (6,144 in `flash_next`) is deliberately *not* `n_embd` (2,560) — in all
five shipped shapes it equals the GDN value dimension, and our own model shows the same
pattern (3,072 ≠ 2,304, o_proj weight bytes matching the deployed program). Their fixed
1024-entry R9700 SWA ring (the opt-in `fixed_swa_ring` path — off by default, whose default
ring is window + chunk) is the 1024-token window rounded to 64-token pages, and equals
our 1,024 B FP8 row only as a value coincidence: the window is the agreement, and it is
weak corroboration. The package also records one doc-vs-code contradiction in our own
vocabulary: the R9700 config header's line 3 ("ALL switches are strictly OFF by default")
is REFUTED by line 57 (`kDefaultOn = true`, the master switch's default) — the code fact is
CHECKED_FINITE, and the refutation is machine-checked in the trusted tree
(`WaveTheorem.Campaign.StrataR9700.DocVsCode.documented_default_refuted`).

## What each one feeds

| Technique | Kernel reference | Proof artifact |
|---|---|---|
| Intra-block split merge (T1) | CK sshuffle pipeline, FA2 in-kernel combine | `Lark/RaceFree` writer map + merge-order lemma (docs/25) |
| 4-bit grouped KV (T2) | rdna4 72-byte record, ExLlamaV3 `quant.py`, Marlin LUT | **`WaveTheorem/Campaign/KvGroup.lean`** (done) + error bound (open) |
| int8 KV, per-token-head scales | Radiance `inkling2.cpp`, `docs/OPS.md` | same layout module, int8 section (done) |
| FP8 WMMA + scale folding | aiter FP8 FMHA, Paiton `attention8<1,false>` | fragment/index lemmas + tolerance class (open) |
| MoE epilogue fusion | Paiton `gu_situ`, `down_combine` | existing `SwiGLU`/`DownReduction` surface |
| Kernels-per-step instrumentation | Paiton `PaitonInkling2StepCalls` four counters | not a Lean artifact |
| Paged KV navigation | CK `page_block_navigator.hpp`, vLLM block tables | `WaveTheorem/Campaign/KvConfig.lean` + `IndexInj` |

## The artifact this produced

`WaveTheorem/Campaign/KvGroup.lean` (commit `36da8af`) models a grouped-scale
quantised row and proves, in `Nat` only:

* coverage: `groupCount_mul_ge`, `nibbleBytes_mul_two_ge`;
* no aliasing: `groupOf_groupOffset_inj`, `byteOf_halfOf_inj`;
* bounds: `groupOf_lt_groupCount`, `groupOffset_lt`, `byteOf_lt_nibbleBytes`,
  `scaleOffset_lt_recordBytes`;
* concrete records: `rdna4Record_*` (128 elements, 32/group, f16 scales, 72 B,
  last scale ends at byte 72) and `Int8Row.*` (Inkling row 260 B, K scale at
  256, V at 258).

`WaveTheorem/Campaign/KvQuantError.lean` adds the arithmetic half: round-to-
nearest against an integer scale, the symmetric `±s/2` round-trip bound
(`quantize_dequantize_error`), the int8 and 4-bit clamp ranges, and a concrete
witness that clamping breaks the bound (`clamp_can_break_lower_bound`).
`WaveTheorem/Campaign/SplitCombine.lean` proves the C=256 split/combine config arithmetic: exact-once ownership of every key by one partial, combine-read = split-write for live rows 1..16, and the C=2048/2049 s_eff boundary. It also records a deployed-bound finding: the `%chunk1` assume is a C=64 residual and is violated for `n_keys` 2096962..2097152 at C=256. This is config arithmetic, not a claim the Loom kernels implement it.

`WaveTheorem/Campaign/KvFp8Row.lean` models the FP8 E4M3 KV row the live fp8 writers use: 1024 B/row, the `8x32x4` element map, exact cover, K/V planes `2s`/`2s+1` for `s<8`, K-before-V disjointness, the in-page advance, and a refutation of the same identity across a page boundary. The value conversion (E4M3 `fptrunc`, f32 scales) stays fail-closed.

`WaveTheorem/Campaign/Q8Quant.lean` models the production q8_0 weight quantiser (`g_quant_q8`, 418 launches): `quantizeQ8 = if amax = 0 then 0 else quantizeHalfAway (127*v) amax`, the `[-127,127]` i8 range that makes the `fptosi` store defined, the two-sided half-scale error, and the `(±1,2)` half-tie against the floor rule. The f32 division/rounding and f16 scale truncation are named gaps.

`WaveTheorem/Campaign/KvRoundBias.lean` composes what the kernel actually
computes: `quantize4R = clamp 0 15 (quantizeHalfAway + 8)` (roundf, not the
floor rule), the strict no-clamp band `-17s < 2x < 15s`, the half-scale bound
there, the `(-1,2)` tie witness (the kernel stores 7, the floor model 8), and
agreement with the floor model away from negative half-ties.

`WaveTheorem/Campaign/StrataR9700.lean` (WP-070) turns the Strata gfx1201 record into
checks against our occupancy model and geometry: `ldsNoCliff` / `ldsWorstBlocksOne` (the
per-CU LDS budget binds the record's largest kernels — 65,536 / 43,520 = 1 workgroup — but
never to zero residency), `vgprBudgetBelowMax_refuted` / `vgprBudgetAtMax_keepsOneWave`
(a budget below the recorded maximum of 256 is refuted by the record; any budget at or
above it keeps one resident wave per SIMD — the budget itself remains the symbolic
`vgprBudgetPerSimd` argument of `Device.wavesPerCuWithVgpr`), the geometry verdict
(`flashNext_qsaWidth_ne_nEmbD`, `shippedHeaders_qsaWidth_eq_ssmValueDim`,
`shippedHeaders_qsaWidth_ne_nEmbD`), the Inkling-2-Mini analogue
(`InklingMini.qsaWidth_ne_nEmbD`, `InklingMini.oProjWeightBytes_check`), and the SWA ring
checks (`SwaRing.*`). The input constants are TESTED_EMPIRICAL — compiler metadata from
the shipped object, hash-bound in `kernels/strata-r9700/`; the Lean part is
machine-checked arithmetic over those constants.

All campaign modules are registered in the build's axiom audit; the count is
updated with each module (currently 232 declarations), all within `propext`,
`Classical.choice`, `Quot.sound`.

## What it does not cover, and what comes next

* **The f16 scale gap** — `KvQuantError` takes the scale as an integer. The step
  from an f16 scale to that integer is a named obligation, not yet proved.
* **LUT contents** — nibble → value is a finite table; it is a `decide`-sized
  obligation once the format is fixed, not a layout lemma.
* **Kernel binding** — the deployed paged f16 store's address arithmetic is
  bound in `kernels/kvstore-paged-f16` (source-extraction; Reader v0 cannot
  express the page-table load), and `kernels/kvstore-paged-f16-live` binds the
  production program `13762314…` (deployed 2026-11-27, since superseded — current
  deployment: `docs/34-DEPLOYMENT-LEDGER.md`; helper/entry slice and artifact
  byte-identical to `9bcdfe18…`). The **4-bit KV** layout is still not bound to
  a kernel: WP-053 is blocked on the T2 kernel existing in Loom form, and a
  Reader binding would need v1 (memory-indexed indices).
* **Float order** — reassociation and accumulation order are a tolerance class,
  never `Preserve`.

Porting a `WaveTheorem` module into `tmp/lark/lean/Lark/` (so a certificate can
cite it) requires regenerating `third_party/lark-patch/lark-loom-v0.patch`.
That is a single-writer step for whoever owns `tmp/lark` on the day, not a
concurrent edit by two agents.
