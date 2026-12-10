---
status: research
owner: kernel-programme
date: 2026-12-10
---

# Kernel research B — AMD-specific mechanisms on gfx1201 (R9700) and gfx1151 (Strix Halo), untried

Lane B, RESEARCH, read-only: no card, no service, no kernel/program change. Scratch and all
verification artifacts under `[user-home]/wt/researchB/` (HSACO, listings, web captures).
"Already tried" checked against: `inkling/kernel-autotune/RESULTS.md` §40-53,
`loom-optimized/docs/FEATURE-MATRIX-20261206.md`, `loom-optimized/tools/isa-decode.py` (+
`tools/c2/apu-ggu-instr-20261209/FINDINGS.md`), `lean-kernel/docs/50-OPEN-ITEMS.md` rows 60-103,
`lean-kernel/docs/25-KERNEL-TECHNIQUES.md`, `lean-kernel/docs/45-PROFILING-STACK.md`.

Static facts compiled **today** from the deployed program `113c95b7…` (local copy
`inkling/tmp/reproduce/live/llm.loom`), loom-compile 0.3.0, `--target=amdgpu:gfx1201`:

| kernel | SGPR/VGPR | occupancy | limiting | loads in listing |
|---|---|---|---|---|
| `g_ink_moe_gu_nvfp4_w1_k2304_r4` | 24/87 | 100 % | max_waves | `global_load_*` (flat), `v_dot4_i32_iu8` ×40, VOPD ×10 |
| `g_ink_moe_dn_nvfp4_w1_k1152_r4` | 20/51 | 100 % | max_waves | `global_load_*`, `v_dot4_i32_iu8` ×12 |
| `g_ink_attn_split_span_l1` | 35/66 | 100 % | max_waves | `global_load_*`, VOPD ×49, no dot ops |
| `g_head_mv_t4_q8_p40` | 40/66 | 100 % | max_waves | `global_load_*`, `v_dot4_i32_iu8` ×32, `ds_swizzle_b32` ×2 |

No `buffer_load`, no cache modifiers, no prefetch in any of the four. The APU (gfx1151) prefill
gu mix (`apu-ggu-instr-20261209`, emulator dispatch 9): `v_wmma_f32_16x16x16_f16` ×32/iter,
`ds_load_b128` ×48/iter, 16 VOPD pairs (= `v_pk_mul_f16` by slot accounting), `s_delay_alu`
×12.3/iter; LDS addresses loop-invariant yet recomputed every iteration (FINDINGS §2).

## 1. Mechanism table

| # | mechanism | source | what it does | our kernel | lever | already tried? |
|---|---|---|---|---|---|---|
| 1 | RDNA4 temporal hints (TH) + scope on loads/stores: NT/HT/LU/NT_RT/RT_NT/NT_HT/BYPASS, SCOPE_CU/SE/DEV/SYS | RDNA4 ISA PDF §4.1 tbl 13-15 (gpuopen.com/download/rdna4-instruction-set-architecture.pdf); chipsandcheese.com/p/examining-amds-rdna-4-changes-in-llvm; SDK `loom/dialect/cache.py`, `target/arch/amdgpu/target_info.py` | retention priority so read-once traffic does not evict reused lines | NVFP4 weight streams (decode gu/dn, prefill tile family); KV streams | L2/L1 residency for the reused stream | **NO.** 0 `cache_temporal`/`cache_scope` sites in any `.loom` in either tree. Lowering **verified today**: attr → `th:TH_LOAD_NT scope:SCOPE_DEV` (HSACO `6e8f2a32…`→`bc038657…`). gfx1201-only: gfx1151 encoding admits `regular` only |
| 2 | RDNA3.5 stream/NT hints (SLC/DLC "stream": hit keeps line, no LRU update) | chipsandcheese (RDNA3 ISA GLC/SLC/DLC tables) | same as #1 on the APU | same streams, gfx1151 | L2 residency | **N/A via IR**: Loom gfx1151 encoding supports `regular` only; attr accepted but **byte-identical HSACO** (`72fae709…` both ways, verified today). Needs SDK change |
| 3 | Data-side software prefetch (`s_prefetch_data`, `s_buffer_prefetch_data`, `s_prefetch_data_pc_rel`, ISA opcodes 38-40; C&C: "RDNA 4 … introduce software prefetch instructions") | RDNA4 ISA PDF; chipsandcheese | hide DRAM latency for the next weight/KV chunk | decode MoE weight stream (no k-loop to pipeline); span KV | latency hiding where bandwidth headroom exists | **NO, and currently impossible**: IR op `view.prefetch {intent, locality}` exists, 0 sites in deployed program, and 0.3.0 lowers it to **nothing** on gfx1201 and gfx1151 (verified today: HSACO identical). k-loop prefetch *depth* separately closed for APU prefill (§50) — that closure does not cover this |
| 4 | Instruction prefetch (initial 256×128 B = 32 KB vs RDNA3 8 KB; `s_prefetch_inst` branch targets) | chipsandcheese; ISA S_PREFETCH opcodes | I-cache warmup for large shaders | all | I-cache | **N/A**: our kernels are small (decode gu listing 887 lines); low lever |
| 5 | VOPD dual-issue: 2 VALU ops/8 B; rules: wave32-only, no DPP, ≤2 VGPR/op, SRC0/SRC1 must differ in VGPR bank (bank = SRC%4), dst even+odd, X⊥Y, ≤1 literal; opcode set includes `V_DUAL_DOT2ACC_F32_F16/BF16` | RDNA4 ISA PDF §7.8 | doubles VALU throughput on pairable ops | every VALU-heavy kernel | issue slots | **YES, automatically**: compiler emits VOPD everywhere measured (APU gu: 16 `v_pk_mul_f16` pairs; span_l1: 28 `v_dual_mul_f32` + 8 `v_dual_fmac_f32` + 5 sub + 4 mov + 3 max; decode gu: 8 mul + 1 fmaak). *Steering* which pairs (e.g. dot2acc pairs in QK) untried but not IR-exposed — HRX backend territory |
| 6 | `v_dot2_f32_f16/bf16`: f32-out dot2 = all RDNA; f16/bf16-out and bf16→f32 = RDNA3/3.5/4 only | rocm-handbook.amd.com dot-float-builtins availability matrix | 2-wide fused dot replaces mul+add chains | span QK inner loop (today: `v_dual_fmac_f32` + DPP reduce) | ALU→issue relief | **class tried**: E1 `v_dot4_f32_fp8_fp8` variant (6 sites in variant compile, verified today) — KL bit-exact, perf-positive identity-only (−12..−14 %), paged −4.3..−5.5 % < 5 % bar → not deployed (§43/§45). f16-dot2 variant untried but dominated: production Q is e4m3-exact, dot4-fp8 is its exact inverse |
| 7 | `v_dot4_i32_iu8` (in use) / `V_DOT8_I32_IU4`, `V_DOT8_U32_U4` (RDNA4-only 4-bit integer dot8) | ISA opcode tables (PDF lines 4339, 4746) | int dot products | decode MoE + head | — | dot4-iu8 **in use** (40/32 sites, today). dot8-iu4: nvfp4 e2m1 codes are not int4-linear → unusable without a numerics programme (docs/25 already rejected Marlin/dp4a class for this reason) |
| 8 | FP8/BF8 WMMA on gfx1201: `V_WMMA_F32_16X16X16_FP8_FP8` (+BF8 mixes); 2048 FLOPS/clk/CU = 2× fp16 (IU8 2048, IU4 4096; sparse 2×) | ISA PDF 5303-5313; gpuopen.com/learn/accelerating_generative_ai_on_amd_radeon_gpus (rate table); LLVM PR #77892 | QK/MMA at 2× rate | span QK (Q,K both e4m3-exact, §43); MoE prefill (needs exact nvfp4→e4m3, generally **not** exact) | MMA rate | **NO.** IR path exists (`vector.fragment.load` from `f8E4M3` views, `vector.mma`; WMMA_GFX12 profile). Ceiling bounded by E1: span is DRAM-bound at 81-85 % of 640 GB/s (§45); ALU removal only lifted fill to 97 % on identity layout |
| 9 | WMMA load-transpose: `GLOBAL_LOAD_TR_B128` (16-bit) / `GLOBAL_LOAD_TR_B64` (8-bit) — hardware row↔col-major transpose into fragments | ISA PDF §11.6; gpuopen genAI ("transpose matrix load instructions") | removes manual/layout transposes for WMMA operands | prefill gu/dn B-operand staging (64×72 f16 stages, `ds_load_b128` ×48/iter) | LDS/ALU relief in prefill tile | **NO**; gfx1201-only (RDNA3.5 has no TR loads); not exposed in Loom IR — SDK gap |
| 10 | SWMMAC 2:4 structured sparsity (2× dense WMMA) | ISA opcode 80; chipsandcheese; gpuopen sparse table | skip zero elements | — | — | **N/A**: weights dense NVFP4 |
| 11 | LDS bank-conflict-free staging: RDNA4 LDS = 128 KB/WGP, 64 DWORD banks in two 32-bank sets, each set affiliated with a pair of SIMD32; 512×32 two-port RAM | ISA PDF §12.1 | conflict-free stage/replay-free LDS | gu/dn prefill stages (27,648/18,432 B), span stages | LDS cycles | **class tried and closed**: unpadded −50.6 % (24/24 pairs p~6e-8), W=68 reshape null, XOR swizzle +56 VGPR → tier 7, −0.74 % (docs/50 rows 63-66; compile report has **no bank-conflict term**, row 63). Open remainder per row 66: lower-register permutation, or hoisting the recomputed loop-invariant LDS address (FINDINGS §2) |
| 12 | Occupancy limits (VGPR/SGPR/LDS/wave slots; 16 wf slots/SIMD) | gpuopen.com/learn/occupancy-explained; today's static reports above | more waves = more latency hiding | decode path; APU prefill gu | — | **decode: exhausted** (100 %, max_waves-limited, all four kernels, today). APU prefill gu LDS-limited at 2 WG/CU = 50 % (§50); the LDS-quantity lever is closed by row 11 |
| 13 | Scalar uniform path: `s_buffer_load_b32..b256/b512`, RDNA4 adds 8/16-bit scalar loads | ISA PDF 5698-5718; chipsandcheese | uniform addresses off the vector path, fewer VGPRs | all kernels | VGPR/scalar-cache | **partly in use**: every decode kernel emits `s_load_b32/b64/b256` (today). i8/i16 scalar-load increment untried, minor |
| 14 | Finer-grained waitcnt categories (RDNA4 splits the GCN wait scheme; LLVM `AMDGPUBaseInfo.cpp`); HRX scheduling bits (rdna4: DELAY_ALU, VALU_SGPR_READ_DEPCTR, FLAT_COUNTERS_IN_ORDER; rdna3_5: VOPD_INTERLOCK_HAZARD) | chipsandcheese; SDK `target_info.py` | less false dependency stalls → more ILP | all | issue efficiency | **compiler-side**; kernel-side analogue (unroll/hoist for independent loads) tried on APU span §51: clean-box −6.7/−11.5 % but 2.6-3.1× contended-regime regression at 127K → blocked. Scheduler-stall evidence: `s_delay_alu` 12.3/iter (APU gu) |
| 15 | Buffer-descriptor hardware swizzle addressing (descriptor "swizzle Enable", element_size 4/16 B; §9.4.2) | ISA PDF buffer-resource fields | hardware AOS→SOA on packed records | KV planes (1024 B/pos, 8 planes), fp4 pair-records (1104 B) | coalescing | **NO**; not exposed in Loom IR; speculative until SDK says otherwise |
| 16 | Buffer compression fields (write-compression enable, compression access mode) | ISA PDF buffer descriptor 120-123 | less DRAM traffic if data compresses | weight/KV streams | bandwidth | **NO**; SDK-gated; compressibility of fp8/NVFP4 unmeasured |
| 17 | Cluster / workgroup-launch state | SDK: `CLUSTER_LAUNCH_STATE` flag on gfx1250/1251 rows only | CU-level work distribution | — | — | **not available on gfx1201/gfx1151** — recorded so no future brief proposes it |
| 18 | MoE decode GEMV design: inter-CTA split-K + intra-CTA K-slice + multi-stage LDS pipeline + single-launch split-K sync | rocm.blogs.amd.com low-latency-GEMMs (FlyDSL: 1.64× mean vs hipBLASLt/aiter-Triton/aiter-ASM on K=7168 decode grid — CDNA numbers); github.com/AMD-AGI/GEAK fused_moe tuning.md (ksplit/block_m/align&sort; quant path = dominant lever) | more in-flight work when M is small and K long | decode gu/dn: small M (live rows), K=2304/1152, grid over live (token,slot) pairs (AGENTS §4) | latency/underfill at low M | **NO** — M16 row-tiling (§44/§46, NEUTRAL) bounds the *tile-shape* class, not K-splitting. Caveat: bytes unchanged; §46 says gu/dn not wave-issue-bound, so the win can only be latency/underfill |
| 19 | Persistent kernel / megakernel | amd.c megakernel grid (docs/25, "noted"); sconv fusion already amortises dispatch (§31) | removes dispatch gaps | MoE chain | dispatch overhead (~3 µs/visit + no-op tails, §49) | **NO**; low lever post-fusion |
| 20 | APU unified-memory system tuning (GTT-backed allocations preferred for AI frameworks; TTM `pages_limit`; `amd-ttm`) | rocm.docs.amd.com Strix Halo system-optimization page | system-level placement on 128 GB LPDDR5X-8000 | whole service | — | **out of kernel scope**; the kernel-side APU lever already taken: span_l1 LDS staging, DEPLOYED (§52: 189.294→143.398 ms/token/row, 16/16 paired, p=1.5e-5) |
| 21 | Emulator dot/WMMA arithmetic fidelity vs gfx1151 silicon | github.com/ROCm/rocm-systems/issues/12056 + #12120 (`fa5f9839a6`, 2026-09-23): dot2/WMMA accumulator was a sign-magnitude adder missing end-around carry; corrected model bitwise-matches silicon on 12M cases | validity of L1 verdicts for dot/WMMA kernels | every dot/WMMA experiment | measurement trust | **our pinned build includes the fix** — `fa5f9839a6` is an ancestor of emulator HEAD `a439f3bf` (`git merge-base`, `tested`). Pre-fix L1 verdicts on dot/WMMA would be inadmissible |

## 2. Top 5 untried, ranked by lever per unit of work

**Status 2026-12-10, after the six-lane round: item 1 (NT/TH cache hints) is REFUTED on the R9700 —
16 adjacent pairs, pooled paired median ratio 0.94217 (-5.78 %), sign test 2/16, production rolled
back (`tools/c2/nt-hint-20261210/records/RESULT.md`). Item 2 (the `gu` loop-invariant LDS address
hoist) is a NO-OP: the compile is byte-identical because the compiler already CSEs the row bases
(`tools/c2/apu-ggu-addr-20261210/`); what remains of that row is the 72-wide padding question, whose
static prediction is 8.00x bank conflicts at W=64 with tier gains competing, settlement card-only.
Do not re-propose either. Items 3-5 stand.**

**1. NT/TH cache hints on the NVFP4 weight stream (R9700 only).** Mechanism: weights are read
once per expert sweep (25.2 GB/visit-set, §49) and their L2 lines evict the reused KV/activation
lines; `cache_temporal = non_temporal, cache_scope = device` marks them NT. Lowering to
`TH_LOAD_NT`/`TH_STORE_NT` is **verified today** (table row 1); the IR attribute pair is
mandatory together (verifier `STRUCTURE/014` if scope omitted). Experiment: (a) patch the weight
`vector.load` sites of decode `g_ink_moe_gu_nvfp4_w1_k2304_r4` / `…dn…` in a scratch program —
zero numerics risk, values must be byte-identical (L1 emulator, functional mode proves values
only, not cache behaviour); (b) paired card window per trap 21/29 discipline: ≥16 adjacent pairs,
decode-heavy workload, `--print_device_statistics` per-kernel shares. Falsifier: paired delta
< +2 % over ≥16 pairs closes the lever; any L1 value change is a hard stop (hint must not alter
values — if it does, the attribute is not a hint and the row is retracted).

**2. APU prefill gu: hoist the loop-invariant LDS address + zero-register-cost bank permutation.**
Mechanism: FINDINGS §2 (apu-ggu-instr-20261209) proves both LDS vaddrs are loop-invariant and
recomputed every k-step; docs/50 row 66 names exactly this remainder ("lower-register permutation,
or moving the recomputation out of the K-loop") after the XOR swizzle closed at +56 VGPR / −0.74 %.
Targets the dominant weight-traffic kernel (gu 877.6 µs/visit at 71 % of peak, §49) on the
product-target host. Experiment: restructure the stage-index computation out of the `scf.for`
(IR-level hoist; no new address registers allowed), choose a stage layout that is conflict-free
against the §12.1 bank map with the existing registers. Instrument: static report (VGPR must not
grow — the row-65 falsifier), emulator dynamic mix (instruction count must fall), then interleaved
APU prefill window (§51's contended-regime regression is the caution: clean-box wins do not
transfer). Falsifier: any VGPR growth, tier regression, or paired prefill delta < +2 %.
**Not** the retired "ggu instruction reduction" class (INCONCLUSIVE, −18.07 % inst → 0.0 % wall):
this targets conflict/replay cost and residency, and its falsifier is device time, not instruction
count.

**3. Split-K / K-slice for decode MoE gu/dn.** Mechanism: the FlyDSL blog's regime is exactly ours
— small M, large K, decode — and its four components (inter-CTA split-K, intra-CTA K-slice,
multi-stage LDS pipeline, single-launch sync) are untried here; M16 bounded tile shapes, not
K-splitting. Experiment: S-way K split of the decode gu kernel (K=2304 → S slices), partials
reduced in one combine (the blog's single-launch sync pattern); card window with the standard
paired rule. Falsifier: paired delta < +2 %, or KL gate failure (f32 reassociation is a numerics
change — docs/23 ladder applies). Honest ceiling: §46 measured gu/dn not wave-issue-bound and
§49-50 put prefill at 68-84 % of DRAM peak; split-K adds no bandwidth, so the expected win is
latency/underfill at low live-pair counts only — measure the live-pair-vs-64-CU fill first
(index shows 88 launches/pass) before building.

**4. Data prefetch on the decode weight stream — SDK request first.** `view.prefetch` is in the IR
with `{intent = read, locality = l1|l2|l3}`, the ISA has `s_prefetch_data` (opcodes 38-40), but
0.3.0 **drops the op on both targets** (verified today: HSACO identical with and without). §50's
closure covers APU prefill k-loop *depth*; the decode path (no k-loop) and R9700 are untried, and
R9700 decode runs at 81-97 % of DRAM peak (§45) where prefetch has no bandwidth headroom — so the
realistic target is the APU's latency-bound large-context regime. Experiment: file the HRX request
(lower `view.prefetch` → `s_prefetch_data` on gfx1201; gfx1151 has no such opcode family — check
what RDNA3.5 offers), then annotate the decode weight stream one k-chunk ahead and run the paired
window. Falsifier: no lowering after the SDK update, or paired delta < +2 %.

**5. FP8 WMMA for span QK — conditional, bounded by E1.** Q and K are both e4m3-exact in the
production pipeline (§43), gfx1201 has `V_WMMA_F32_16X16X16_FP8_FP8` at 2× the f16 rate, and the
IR fragment path exists (`vector.fragment.load` from `f8E4M3` views). But the span kernel is
DRAM-bound at 81-85 % of peak (§45), and E1 — which removed the same per-key ALU — measured
−4.3..−5.5 % on the production-like paged layout, below the deploy bar; the identity-layout upside
(−12..−14 %) exists only if the KV pool is ever defragmented toward identity order. This is
docs/25's T3 ("WMMA decode", build cost high). Experiment **only after** a KV-layout change makes
the identity cell production-representative; otherwise the measurement that bounds it already
exists. Falsifier: paged-cell paired delta < +2 %, or KL ≠ 0 (mma reassociation).

Also recorded, not ranked: buffer-descriptor swizzle/compression (rows 15-16) and VOPD pair
steering (row 5) are real mechanisms but SDK-gated with no measured lever; clusters (row 17) do
not exist on either part; native FP4 MMA does not exist on gfx1201 (ISA has integer IU4 WMMA and
`V_DOT8_I32_IU4`, not float-FP4 MMA; scaled f8/f6/f4 WMMA is gfx1250-only per the SDK profile
table and zolotukhin.ai's FP4-vs-FP8 analysis) — three sources agree, do not propose it.

## 3. Documented AMD guidance vs what we measured on our parts

Documented (external): RDNA4 ISA PDF (TH/scope tables, VOPD rules, LDS bank map, dot/WMMA opcode
inventories, TR loads, prefetch opcodes); gpuopen genAI (WMMA rate table, transpose loads);
rocm-handbook (dot-builtin availability matrix); rocm.docs Strix Halo page (GTT/TTM); chipsandcheese
(RDNA4 LLVM: cache bits, waitcnt split, prefetch, sub-32-bit scalar loads); ROCm blog FlyDSL +
GEAK (decode GEMV design, CDNA numbers); rocjitsu #12056/#12120 (silicon-matched dot/WMMA model).

Measured (ours, with artifacts): §45 DRAM-bound regime at 81-85 % of 640 GB/s with issue-slot
sharing ( RESULTS §45); §46 gu/dn not wave-issue-bound; §49-50 weight-stream floor and prefetch
closure; §52 span_l1 LDS staging deployed; docs/50 rows 63-66 LDS/swizzle refutations; today's
static reports (decode path 100 % occupancy, max_waves-limited) and the cache-hint/prefetch
lowering verifications (HSACO hashes above).

Conflicts and corrections:

1. **"Bandwidth-bound ⇒ ALU removal ≈ 0 %"** (the card's own 0-5 % class, §43) vs measured
   −12..−14 % identity / −4.3..−5.5 % paged: on RDNA the memory pole is *fed by the same issue
   slot* the ALU occupies, so ALU relief raises DRAM fill (84→97 %). Guidance must be
   layout-conditional here; §45's corrected class supersedes it.
2. **"Raise occupancy" guidance** vs our parts: decode path is already 100 %/max_waves (today);
   the one kernel with headroom (APU prefill gu, 50 %) has load-bearing padding — removing it for
   occupancy cost −50.6 % (docs/50 row 63), and the compile report's occupancy model has **no
   bank-conflict term**, so it predicted the wrong tier. Any occupancy proposal must name the
   conflict cost, not just the tier.
3. **Instruction-count guidance** ("fewer instructions is faster") refuted on this workload:
   −18.07 % instructions moved wall time 0.0 % (tile2 window, docs/50 row 97); M16's 26 % wave
   reduction did not translate (§46).
4. **Emulator guidance vs silicon**: rocjitsu's dot2/WMMA accumulator did not match gfx1151
   silicon until 2026-09-23 (#12120). Our pinned build contains the fix (ancestry verified) — but
   any older L1 verdict on a dot/WMMA kernel is inadmissible, and the fix's existence is itself
   evidence that emulator arithmetic needs per-instruction silicon audits.
5. **SDK acceptance vs code-object reality**: `cache_temporal` is accepted on gfx1151 yet produces
   a byte-identical HSACO; `view.prefetch` is accepted on both targets and lowers to nothing.
   Verifier-green is not lowering-happened; every hint proposal must be checked at the HSACO level
   (as done for rows 1-3 above).
6. **CDNA design numbers do not transfer**: FlyDSL's 1.64× and GEAK's tuning are MI300-scale
   (304 CU, MFMA); our R9700 is 64 CU wave32 WMMA at 81-97 % of DRAM peak. Vocabulary transfers,
   magnitudes do not (trap 32/33 discipline).

## Provenance

Static compiles: loom-compile 0.3.0 (`[user-home]/loom-0.3.0/.venv/bin`), program
`113c95b7adade76d30b68366caa995cc6cb3f1c80c0caeb0553ffc9cc4238224` (local copy, sha-verified
per docs/20 header), outputs + reports under `[user-home]/wt/researchB/`. Scratch lowering
tests: `scratch_{base,nt,pf}.loom/.hsaco` (gfx1201) and `scratch_*1151` (gfx1151), SDK 0.3.0,
objdump = rocm-prefix LLVM 22.0.0git. Emulator ancestry: `[user-home]/rocjitsu-[emulator-host]/src/rocm-systems`
HEAD `a439f3bf` (2026-11-25). Web captures under `[user-home]/wt/researchB/web/` (RDNA4 ISA
PDF 707 pp., genAI article, chipsandcheese article, ROCm handbook matrix, ROCm Strix Halo page,
rocjitsu issue, FlyDSL blog, GEAK tuning). No card, no service, no tree modification.
