---
status: reference
owner: engine
---

# 25 — Kernel techniques from external projects, and which to adopt on gfx1201

Survey of 14 external kernel projects, 2026-11-27. Pinned shallow clones under
`[user-home]/research/` (commit = clone HEAD). Licence-file sha256 recorded per repo.
Scope: decode hot path (split/combine attention, FP8 E4M3 KV, 16 pos/page, wave32) and
prefill (nvfp4 MoE, flash2 twins).

## Pinned sources

| repo | commit | licence | licence sha256 |
|---|---|---|---|
| ROCm/aiter | `b49b9c20…` | MIT | `0baca809…5bcd` |
| ROCm/hipBLASLt | `3a609b06…` | MIT | `4f91f2ba…59b` |
| ROCm/composable_kernel | `39483cc9…` | MIT | `20f3b83d…36bf` |
| Dao-AILab/flash-attention | `2676a7be…` | BSD-3 | `8c9ccb96…6d73` |
| HazyResearch/ThunderKittens | `67845f5f…` | MIT | `e705a107…ddae` |
| IST-DASLab/marlin | `1f25790b…` | Apache-2.0 | `c71d239d…0ab4` |
| IST-DASLab/gptq | `2d65066e…` | Apache-2.0 | `c71d239d…0ab4` |
| mit-han-lab/llm-awq | `d6e797a4…` | MIT | `2af485d2…57bd` |
| turboderp-org/exllamav2 | `7dc12af3…` | MIT | `1847e0e0…59d7` |
| turboderp-org/exllamav3 | `8c593e4e…` | MIT | `27a32b62…9bff` |
| ggml-org/llama.cpp | `a866b4ad…` | MIT | `94f29bbe…010d` |
| triton-lang/triton | `116ce1aa…` | MIT | `92640fb9…f946` |
| hanw/amd.c | `0afb7baf…` | **none — default copyright** | — |
| SaloQT/rdna4-amd-infer | `e92314f2…` | none over upstream code (README:235) | — |

## Techniques we do not use

**aiter flydsl fmha_gfx1201** (MIT). Wave32 16×16×16 WMMA attention, online softmax
(`aiter/ops/flydsl/kernels/fmha_gfx1201/flash_attn_func.py:6-7,59-61`). FP8 variant: per-tensor
q/k/v scales folded — q_scale·k_scale into softmax scale, v_scale into the 1/l normaliser — no
per-element dequant multiply in the loop (`flash_attn_func_fp8.py:6-10`); log2-domain softmax via
`sm_scale_log2e`+`exp2` with a `probability_log2_scale` range lift (`:124,138-142`);
`waves_per_eu=2` occupancy knob (`flash_attn_func.py:45`). Paged decode walks a block table per
token (`csrc/cpp_itfs/pa/pa_kernels.cuh:143`).

**hipBLASLt / composable_kernel** (MIT). TensileLite WaveSplitK reduces K-splits inside the dot2
pipeline (`hipBLASLt/tensilelite/Tensile/KernelWriter.py:3265-3266`); gfx1201 FP8 GEMM logic yaml:
WavefrontSize 32, WorkGroup [32,4,1], MacroTile 128×128, MaxOccupancy 40
(`library/…/Logic/asm_full/gfx1201/GridBased/*_F8F8S_*_UserArgs.yaml:340-341,190`). CK-tile:
block-level split-KV + separate LSE combine (`example/ck_tile/01_fmha/fmha_fwd.hpp:439,1248`); an
sshuffle variant merges split partials intra-block, never round-tripping them
(`…/block_fmha_fwd_splitkv_pipeline_nwarp_sshuffle_qr_ks_vs.hpp`); paged-KV navigator
(`…/block/page_block_navigator.hpp:98-118`); wave32 grid = kBlockSize/2
(`…/kernel/fmha_fwd_splitkv_kernel.hpp:632-636`); TDM non-temporal KV hints are `__gfx125__`-only
(`:93`).

**FlashAttention 2/3** (BSD-3). In-kernel split-KV combine merges LSE partials
(`csrc/flash_attn/src/flash_fwd_kernel.h:1123,1172,1226`); online rescale `softmax_rescale_o`
(`:352-353`); block_table paging (`:596-606`). FA3: separate combine kernel over
`(seqlen, num_splits, head, batch)` LSE partials (`hopper/flash_fwd_combine_kernel.h:116-119`);
warp specialisation + TMA is SM90 machinery (`hopper/mainloop_fwd_sm90_tma_gmma_ws.hpp`); fp8
attention exists only there (`:44`).

**ThunderKittens** (MIT). Register tiles are layout-as-type with reduction layouts derived from the
tile layout; register math hardcodes warp=32 and NVIDIA MMA/SM90 types
(`include/types/register/rt_base.cuh:44-84`). Ideas only.

**Marlin / GPTQ / AWQ** (Apache-2.0, Apache-2.0, MIT). Dequant-in-register: Marlin maps a 4-bit
group + shift through a 3-input LUT to 4 fp16, scales after (`marlin/marlin_cuda_kernel.cu:116-131,154`),
overlaps dequant with MMA via an inner m-loop (`:443-452`), striped B layout (`:208-293`). GPTQ:
3-bit shift extraction + per-group scale/zero (`gptq/quant_cuda_kernel.cu:118-120`). AWQ GEMV:
128-bit per-thread packed loads, unpack in loop (`llm-awq/awq/kernels/csrc/quantization/gemv_cuda.cu:80-93`).

**llama.cpp** (MIT). Flash-attn vec path dequantises F8-E4M3 K 4-wide in the KQ loop
(`ggml/src/ggml-cuda/fattn-common.cuh:157-172`); nvfp4 vec-dot via 16-entry LUT + ue4m3 per-16
scale + dp4a (`vecdotq.cuh:334-375`); MMQ decouples tiles from physical wave size
(`mmq.cuh:112,473-474`); per-type RDNA4 tile table (`mmq-config-rdna4.cuh`); GCN wave64 paths do
not apply to gfx12 (`mmq.cuh:1312-1318`).

**ExLlamaV2/V3** (MIT). V2 Q-cache: grouped RTN on Hadamard-rotated K/V, scale per 32 elements,
inverse transform at dequant (`exllamav2/exllamav2_ext/cuda/cache_q.cuh:21-22,127-145`). V3: paged
quant cache, 2-8 bits, fp16 scale per 32, optional companding, online dequant
(`exllamav3/cache/quant.py:13-25,74`).

**rdna4-amd-infer / amd.c** (no licence — ideas only). Inkling Q4-KV record: 64 B nibbles +
4×fp16 amax/7 scales (1 per 32) = 72 B (`rdna4-amd-infer/engine/kernels/ie_inkling_glob_q4kv.inc:20,56`);
wave32, 256-thread workgroups (`amd.c/kernels/ie_kernels.c:11`); megakernel persistent grid
(`:54-56,408-417`); i32 dot4 (`:9`); ds_bpermute wave tree (`:94-118`).

**Triton AMD** (MIT). wave_size = 32 for gfx10+ (`triton/third_party/amd/backend/compiler.py:430`).

## What we already do (ours)

Split-KV with per-split (m,l,a) partials and a separate combine kernel, C=256, 96-lane workgroups
(`inkling/tmp/reproduce/bundle/llm.bundle.loom:23044-23046`); combine cost priced per split count
(RESULTS.md §26.4); FA2-style single-pass LSE merge shipped (§30, §32, §35; 1.199× measured).
Softmax scale folded into Q at load (`llm.bundle.loom:23081-23082`); fp8 E4M3 K/V 4-wide +
`vector.extf` (`:23205-23206`); dotf + `kernel.subgroup.reduce` (`:23213-23214`);
`scalar.expf<afn>` (`:23228-23229`); U4 4-key unroll (+24.5% e2e, §28); paged KV via origins/blocks
(`:23203-23204`; 1024 B/pos `:20687`, 16 pos/page `:39779`); z-extent dead-WG removal (§29); sconv 5→2
fusion (§31); dead MoE stores (§38). Already done: FA2 split-KV + online merge, paging, scale
folding. Gaps: intra-block split merge (po round trip), WMMA decode, KV4 grouped-scale layout.

## Top three adoptable

**T1 — intra-block split merge (CK-tile sshuffle pattern).** One workgroup computes S>1 splits of a
(token,head) and merges m/l/a in registers/LDS; po holds one partial per workgroup. C_eff
256→~32: po traffic 50.3→6.3 MB, combine C-loop 8× shorter. Measured substrate: shipped combine
64.2 µs (full) / 34.1 µs (SWA) per launch → ≈1.9 ms of a 65.5 ms four-session attention step
(RESULTS.md §30, §27.4). Kernel change: split body + po re-shape (16×24×32×32×4) + combine cap.
Build cost: medium. Falsifier: VGPR >~140 (occupancy loss) or paired chain-span delta < +2%.
Card experiment: measure_span A/B at s4deepx 196,608 + c25_cmb at L=4, ~40 min.

**T2 — KV4 grouped-scale layout (ExLlamaV3 + rdna4-amd-infer pattern).** 4-bit K/V, one fp16
amax-scale per 32 elements, Marlin-style in-register dequant. Halves the dominant KV read (4 spans
× 184k × 1024 B ≈ 753 MB per launch at ~194 GB/s effective — latency-bound) and doubles pool
headroom. Kernel change: commit quantiser + split dequant. Build cost: medium. Falsifier: KL vs
f16 arm exceeds the FP8 arm's 0.0028 (§32 convention) or dequant ALU offsets the bandwidth win.
Card experiment: kl-arm (~16 min) + paired A/B at s4deepx.

**T3 — wave32 WMMA 16×16×16 in decode (aiter fmha_gfx1201 pattern).** Replace per-key
dotf+subgroup.reduce with 16-key WMMA tiles; keeps split/combine and paging. Gain class:
latency/ALU (kernel sits near 30% of DRAM bandwidth). Build cost: high (24 heads × 4-token unroll
over 16-row tiles, masks). Falsifier: paired card delta < +2% (load latency dominates) or KL ≠ 0
(mma reassociation). Card experiment: paired A/B + KL arm.

## Looks good, cannot apply here

- FA3 warp specialisation / TMA / clusters (SM90 machinery, `hopper/mainloop_fwd_sm90_tma_gmma_ws.hpp`).
- ThunderKittens: warp-32 register math + NVIDIA MMA (`rt_base.cuh:50-84`).
- Marlin LUT+dp4a for our nvfp4 MoE: switches to int8 dot — tolerance-class numerics plus
  router/top-k flips (docs/15 bucketing verdict); a numerics programme, not a kernel swap.
- CK-tile TDM KV load hints: `__gfx125__`-only (`fmha_fwd_splitkv_kernel.hpp:93`).
- llama.cpp GCN wave64 MMQ configs: wrong wave mode for gfx1201.
- amd.c / rdna4-amd-infer: no licence — megakernel/persistent-grid idea noted, but sconv fusion
  already amortises dispatch (RESULTS.md §31).

## What the proofs would need

- **T1** touches `RaceFree` (`raceFree_of_uniqueWriter_splits`, `tmp/lark/lean/Lark/RaceFree.lean:77`):
  new writer map — each po cell written by exactly one wave; `IndexInj`
  (`rowMajor_exactly_once`, `Lark/IndexInj.lean:99`) for the coarser ownership; `SwaSpanPartition`
  (`spanPartition`, `Lark/SwaSpanPartition.lean:166`) unchanged — window partition and s_eff≤128
  still hold. `Preserve` (`execute_preserves`, `Lark/Preserve.lean:294`) needs a new lemma:
  sequential in-register merge equals the combine reduction; float add order differs → strict
  ordering proof or tolerance class.
- **T2** touches `Preserve` hardest: the 4-bit round trip is not the identity and `Preserve` is
  exact-memory agreement → new error-bound lemma, else KL-gated only. `IndexEval`
  (`evalIndex_asFn_agrees`, `Lark/IndexEval.lean:93`) unchanged; new layout lemma for 72 B records.
  `RaceFree` unchanged.
- **T3** touches `Preserve` (reassociation → tolerance class); `IndexInj`, `IndexEval`,
  `RaceFree`, `SwaSpanPartition` untouched.

If only one card window existed: **T1** — largest measured remaining cost, existing proof surface,
keeps FP8 KV and the KL=0 convention.
