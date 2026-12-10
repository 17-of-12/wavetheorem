---
status: historical
owner: engine
superseded_by: docs/34-DEPLOYMENT-LEDGER.md
---

# 30-REMAINING-LEDGER.md — what is left on the decode step, with provenance

Date: 2026-11-27 (historical snapshot). Program: `13762314b8c0693dc5ee09068a180e6a808c9515a5972096dc2211fccfeaa3e6`
(5,872,118 B, combl1 generation; local sha-verified copy `inkling/tmp/reproduce/live/llm.13762314.loom`).
It was the deployed program on 2026-11-27 and is **superseded — two deployments old** as of
2026-11-28 (`648c2f3c…` 4-bit head, then `9a074ca9…` SWA s32, then `113c95b7…` normquant, live). Deployment history and every
deployment hash: `docs/34-DEPLOYMENT-LEDGER.md` (rows 2 and 4).
Companion rollback at the time `3037bff8…` (guarded). Cited as `inkling/kernel-autotune/RESULTS.md` §N below.

**Numbering note:** this ledger was assigned `docs/27` (collision: `27-R9700-KERNEL-SOURCES.md` exists),
re-assigned `docs/28` in the dispatch (also taken: `28-MATHLIB-SCRATCHPAD.md`, committed 2026-11-26), and
lands here at the next free number, `docs/30`. `docs/INDEX.md` is the task→document map; add a
row for this file when it is useful there.

**Verification policy (per dispatch):** every figure below was re-checked against the cited line on
2026-11-27. Figures the dispatch attributed to "the analysis already done" that I could **not** reproduce
from a cited line are marked **unverified-as-stated**, with the closest verified anchor. Nothing is
repeated as fact without a line to point at.

---


## ERRATUM (2026-11-28) — the attention figure was a different kernel

This doc's §2/§3/§4/§5 attribute a **2.459 ms, 153 GB/s (24% of peak), 66.4% KV-load** dispatch to the deployed attention
kernel. That is wrong, and it inverted the priority order. The numbers belong to the **retired 16-token tile kernel**
(14-arg ABI, `workgroups(spans,8,64)`, 148 VGPR, 512 workgroups = 40% of machine capacity, 12x L2 re-streaming) as
recorded at `RESULTS.md` §18:646 and §19 A1.

The deployed `g_ink_attn_split_span_l1` (the L1 + U4 kernel, 66 VGPR, 100% occupancy, 8,192 workgroups at the
operating shape) measures **1,772,920 ns** on a fixed fixture and reads its KV at **575 GB/s = 89.4% of the card's
643 GB/s** — the same band as the gemm (563, 88%) and the head (596, 93%). Its KV load path is line-efficient by
construction (32 lanes x 4 B = exactly one 128 B line per `global_load_b32`), the `g_kv_offset8` mapping is amortised
over 16 keys (one 4 B map load per 16 keys, with the page base held in a 64-bit register pair), and there are 4,096
resident waves against the ~0.32 MB that Little's law needs, so it is not latency-bound either.

**Consequences for this doc's conclusions:**

- "Attention is 3.2x and 45x off its byte bound" is true of the retired kernel. For the deployed kernel the residual
  against the DRAM floor (1,585.5 µs) is **10.6%**, worth at most ~1.5 ms/step across 8 full-attention visits. There
  is no 7.6 ms load-path lever, and a load-path redesign should not be attempted: the arithmetic tripwire is that any
  claimed gain above 0.188 ms per dispatch at this shape falsifies the hypothesis.
- The rank order below still holds for the *other* families, but the attention lane is now a byte-reduction question,
  not a code-efficiency one. The remaining levers, in order: **KV byte reduction** (halving the 1,019 MB a full-attention
  visit reads would take ~14.2 ms of attention to ~7.1 ms — the single largest remaining item, and it is the T2 KV4
  grouped-scale layout with a KL falsifier at 0.0028), **the SWA twin** (40.6 µs x 40 visits = 1.6 ms/step, an
  L2-resident regime that has never been analysed as its own problem), and **tail alignment** s_eff 256 -> 240
  (<= 0.5 ms/step, and it ripples through the pm/pl/po and combine geometry, which is why nobody has done it).
- The 32.1 ms step only closes with attention at ~89%: a 24% dispatch would cost 6.66 ms per layer, or 53 ms of
  attention, which is more than the whole step. That internal inconsistency was the tell, and it was in the doc.

Record: `inkling/kernel-autotune/ATTN-153-EXPLAINED.md`.

## 1. Dispatch census by family (live program, static)

Tool: `lean-kernel/scripts/launch-graph.py` (committed 2026-11-27, `--selftest` passes), `--json`,
aggregated over the on-path sites (`on_path` under each predicate). Static launch sites, not a runtime
trace: counts how many times each kernel is wired into each command definition on that path.

| family | decode path (`single=1,gemm=0`) | prefill path (`gemm=1`) |
|---|---:|---:|
| conv/norm/quant (`sconv*`, `mix*`, `rms_norm*`, `row_scale*`, `quant`, `concat_rms`, `bf16_proj`, `qr_prep`) | 1,726 | 2,470 |
| mv/proj (`g_mv_*` decode projections) | 1,160 | 0 |
| gemm (`sel*_g_gemm_*` tiles) | 0 | 1,992 |
| moe (`g_moe_*`, `g_ink_moe_*`) | 384 | 568 |
| attention (`*attn*`, `flash2_*`) | 294 | 392 |
| control/spec (`ctrl_apply*`, `dsp_*`, `markov*`, `spec_*`, `dfl_tap`) | 216 | 216 |
| kv/copy/slot (`kv_prep*`, `copy_*`, `slot_to_*`, `swa_commit`) | 37 | 205 |
| embed/head/logits | 19 | 19 |
| prep | 1 | 1 |
| **total** | **3,837** (3,279 unconditional, 558 conditional) | **5,863** (3,313 unconditional, 2,550 conditional) |

Per-definition on the decode path: `@llm_advance` 1,879 sites, `@llm_verify` 1,881, `@llm_dflash_propose`
59, `@llm_dflash_warm` 17, `@llm_prep_q8_0_q4_0` 1. Prefill is template-heavy (2,550 `template.apply` on
the path vs 0 on decode; the flash2 family dispatches through `template.apply`).

The dispatch-era docs/15 census ("1,831 / 2,244, 576 template dispatches") reproduces exactly for the
`9bcdfe18` generation (`tmp/reproduce/fullc2304/llm.fullc2304.loom`): `@llm_advance` decode = 1,831;
`@llm_verify` prefill ≤8K-depth = 2,246 with 576 `template.apply` (the doc's 2,244 differs by 2 sites,
consistent with the fullc2304 tail-fusion landing after the docs/15 measurement).

## 2. Measured device time per family (cited, not re-derived)

All per-launch numbers below are `loom-benchmark --measure=dispatch_complete` (serialized) unless
labelled in-situ. **Per-launch numbers cannot be summed into a step budget** (`RESULTS.md` §14:407):
48 × (0.37 gu + 0.26 dn) = 30 ms of MoE "against a measured 14.8 ms shallow step" — both real; the
production command processor pipelines dependent launches.

| family | per-launch (f16, 2026-11-22/23, §14:394-400) | production fp8 program |
|---|---|---|
| `g_ink_attn_split_span` (16-token tile) | 0.87 / 5.86 / **17.0 ms** @ 8K / 54K / 184K | l16 @184K **16.573 ms** (§18:647); l1 @184K **2.455 ms** (§18:646) |
| `g_ink_attn_split_swa_span` (window 1,024) | **0.155 ms flat** any depth | not re-swept in fp8 |
| `g_ink_attn_combine` | 0.029 ms | gated, not in the timing sweep (§18:673) |
| `g_ink_moe_gu` / `g_moe_dn` (128 slots, 1 expert, t=128) | 0.37–0.39 / 0.23–0.26 ms | no fp8 per-launch re-measurement |
| `g_head_mv` (vocab 200,058) | 0.87 ms = 563 GB/s, **88% of peak** (oracle fails, timing usable) | — |
| projections (q/k/v) | 1.5–40 µs each | — |
| norm/conv family (`mix2`, `rms_norm_plane`, `sconv*`, `add`) | **unmeasured** (§14) | **unmeasured** |

In-situ (end-to-end, not sum of launches): shallow decode 14.8 ms/step; ~29 ms/step at 184K (f16 era,
§14:416) → depth delta ~14 ms. On the production fp8 program, `8 × (2.455 − 0.106) = 18.8 ms` for the
eight full-attention layers at length 1, "slightly more than the end-to-end delta reports" — attention
is the whole depth-dependent cost (§18:667).

Current per-stream step: **32.1 ms** at the same-night live control, 124.46 tok/s aggregate over
`4 × 124,434`-depth sessions (= 31.1 tok/s/stream; §42:2883, 2906).

## 3. Bytes, bounds, and where the span kernel's time goes (the fp8 l1 dispatch)

The span kernel at 184,000 depth, length 1, fp8, device p50 2.4593 ms, five-sample medians, A1/A2
baseline bracket +0.04% (§19):

| component | Δ vs baseline | share | status |
|---|---:|---:|---|
| KV reads: arena loads + `g_kv_offset8` page-table/origin chain + e4m3→f32 decode (ablation D) | −1.633 ms | **66.4%** | dominant cost class |
| q·k dot + subgroup reduce + rel-bias (ablation C) | ≤ −1.173 ms | ≤ 47.7% | largest reducible ALU term |
| online-softmax chain (ablation B) | ≤ −0.092 ms | ≤ 3.7% | **not** a suspect |
| loop skeleton, full arithmetic, data in registers (D's floor) | 0.826 ms | 33.6% | the floor |

Deltas are upper bounds, not shares — not additive (§19). The byte floor at 184K is
8 × 128 × 2 × 1 B × 184,000 = **376,832,000 B** = **0.586 ms @ 643 GB/s** (§19 footnote; MCLK 1,258 MHz,
256-bit). Measured 2.4593 ms = **153 GB/s ≈ 24% of 643 GB/s** — not DRAM-throughput-saturated; the gap
is the load *path* (4 B per lane; per-key page-table indirection), not the load *volume* (§19, points 1-3).
fp8 vs f16 at 184K/l1: 2.455 vs 2.571 ms — half the bytes buy 3.7%, which is why halving KV bytes is a
capacity lever, not a span-throughput lever (§17/§18).

Verified multiples of the unique-byte floor: l1 @184K **4.2×** (2.455/0.586); l16 @184K **28×**
(16.573/0.586); SWA twin 0.155 ms on ~2 MB ≈ **50×** (§14:426). The dispatch's "3.2× and 45×" pair is
**unverified-as-stated** (no cited line yields 3.2×); the conclusion it carries — attention is
far off its byte bound and latency/load-path-bound — stands on the verified numbers above.

The 16-token tile at 184K (f16 per-launch 17.0 ms) was dissected separately
(`inkling/kernel-autotune/DECODE-ATTN-BOTTLENECK.md` §3): 512 WGs in one residence wave (33% of slots
idle), 12× redundant streaming (4.55 GB issued vs 377 MB unique → 7.1 ms @ 640 GB/s issued bound, 0.6 ms
unique bound), near/far key loops 456/229 static instrs, ~310 instrs/key weighted, 0 LDS, 0 wmma. The
big lever there is KV-once token-tiled split_span (wmma QK tile + LDS staging, 2–3 tiles in flight):
expected 17 ms → ~2–4 ms. That analysis predates the §19 ablations; the §19 load-path finding (66.4%)
supersedes its "ALU chain" emphasis for the l1 dispatch.

## 4. The dispatch's headline claims, checked

| claim (dispatch, 2026-11-26) | status |
|---|---|
| decode families by dispatch count, bytes, roofline, measured µs | **verified** — §1 census (live program, this tool); per-launch µs in §2; byte floors in §3. Bytes for MoE and the norm/conv family: **unverified** (no per-launch byte floor recorded; the norm/conv family is *unmeasured* per §14) |
| only gemm inside 20% of its bound | **unverified-as-stated**. Closest verified anchors: `g_head_mv` at 88% of peak (§14:399 — inside 12% of bound); projections 1.5–40 µs unattributed (§14:400); the `m256` gemm tiles are LDS-bound at 25% modelled occupancy (`inkling/kernel-autotune/PROFILE-STATIC.md` §2). No family-level "within 20%" measurement exists |
| attention 3.2× and 45× off its byte bound, hence latency-bound | conclusion **verified**, ratios **unverified-as-stated**: verified are 4.2× (l1) and 28× (l16) at 184K and ~50× for SWA (§3). The "latency-bound" reading is reinforced by §19 (24% of peak bandwidth) |
| MoE nearest its bound | **unverified-as-stated**: no MoE byte floor recorded; what is verified is the summing rule (§14:404-407) and the per-launch numbers (§14:397-398). Note the "120 dead MoE slots" plan-line is false — the gu/dn grid is over live (token, slot) pairs (`inkling/AGENTS.md`) |
| ceiling 17–25 ms against a measured 32.1 ms step | 32.1 ms **verified** (§42). The 17–25 ms ceiling is the filer's synthesis; the reconstruction from verified components: per-stream step 32.1 ms − attention depth cost. With L1 deployed (`g_ink_attn_split_span_l1` is in the live program; L1 measured −27.4%/−28.5% at 184K/l1, oracle-exact, §19 Phase 2) the l1 depth cost is `8 × (1.78 − 0.106) ≈ 13.4 ms`; driving the span kernel to its 0.826 ms skeleton floor removes `8 × (1.78 − 0.826) ≈ 7.6 ms` → **~24.5 ms**; without L1 the same math gives ~19.1 ms from 18.8 ms. The reconstruction brackets the filed 17–25 ms; label it **derived** |
| `s_clause` bounded under 1% and closed | closure **verified**: absent from the Loom backend (no descriptor; `strings libloomc.so | grep -c '^s_clause'` = 0), so it is a compiler-side ask, closed as such (`inkling/docs/E3E4-CODEGEN-VERDICT.md` E4; acceptance met per `inkling/PAITON-VS-LOOM-ACTIONABLE.md` E4). The "under 1%" bound is **unverified-as-stated** — no line bounds it; the only derivable ceiling from cited data is the scalar-fetch share of the step (up to ~5 ms of 32.1 ms ≈ 15% if the entire scalar ALU chain were fetch-bound, `DECODE-ATTN-BOTTLENECK.md` §3). A <1% claim would need a fetch-bandwidth counter run, which has not been made (counter families `UNIMPLEMENTED` on this driver) |

## 5. Remaining opportunities, ranked by verified leverage

1. **Span kernel load path (l1, 66.4% of 2.459 ms).** Widen the per-lane KV loads (4 B → wider; the
   128 B per head·position is issued as 32×4 B lane loads) and cache the `g_kv_offset8` page-table walk
   across the 16 positions of a page. First-class candidate per §19 Consequences. This is the biggest
   verified reducible term in the decode step.
2. **q·k dot chain (≤47.7%) — the wmma-tiled reader (C10).** Survives §19's narrowing: target the dot
   chain, not the softmax (3.7%). For the 16-token tile the KV-once token-tiled redesign
   (`DECODE-ATTN-BOTTLENECK.md` lever 1, 17 → ~2–4 ms expected) is the stated edit; E1's `v_dot4f8`
   packed dot is KL bit-exact but **not** perf-positive on the pre-registered rule (RESULTS.md §43) —
   the dot-chain lever needs the tile, not just the packed op.
3. **L1-style length specialisations beyond attention.** L1 is deployed and is the template: dispatch
   by length, drop inactive token groups. The l16 production draft path still runs the full kernel.
4. **The unmeasured norm/conv family.** `g_ink_mix2`, `g_ink_rms_norm_plane`, `g_ink_sconv_*`,
   `g_ink_add` have no device timing at all (§14 "Next measurements"). 1,726 decode-path sites make it
   the largest family by dispatch count; its share of the 32.1 ms step is unknown. Measuring it is
   cheap and gates any claim about where non-attention time goes.
5. **Splits 64 → 128 (cheap experiment)** and **VGPR diet 148 → 144** (`DECODE-ATTN-BOTTLENECK.md`
   levers 2-3; +11% modelled overlap at most; second-order per §18 — "the split lever is now clearly
   second-order").
6. **Prefill m256 gemm tiles at 25% modelled occupancy** (`PROFILE-STATIC.md` §2: 55,328 B LDS).
   Prefill-shaped; only matters if prefill dominates the workload being optimized.

## 6. Closed — do not re-litigate

- **fp8 KV bytes as a span-throughput lever**: 3.7% at 184K/l1 (§18). The fp8 win is capacity:
  16,384 B/token, pool = `memory_bytes / 16 KiB` exactly (1,835,008 tokens at 28 GiB; §17,
  `MODEL-GEOMETRY.md` §2 correction 2026-11-27).
- **One-stage software prefetch (E)**: +5.9% regression, numerically identical (§19 Phase 1).
- **`s_clause`**: compiler-side ask, closed (`E3E4-CODEGEN-VERDICT.md` E4).
- **b64 EXEC / `payload_layout` blocker (H-A)**: dropped; all 60 exported kernels compile clean at
  gfx1201, zero `payload_layout` (§E3).
- **The 256 GB/s spec-sheet peak**: wrong for this GDDR6 card (that is LPDDR5x-8000); the card's
  measured peak is 643 GB/s from its DPM table (§19 point 2).
- **Per-launch sums as step budgets** (§14).
- **Clock-state comparisons across days**: every stored device-time reference before 2026-11-27 is not
  cross-day comparable; `tools/c2/measure_span.py` GATE 1a now refuses a card below the 2095 MHz
  clock floor, records sclk/mclk/`power_dpm_force_performance_level` in provenance, warns on pin
  mismatch, and `--require-same-session-base` refuses a base arm from another session.

## 7. Standing measurement debts (from §19, verified open)

per-plane KV dumps for C10; int8 residual-planes (C10.3); `combine` in the timing sweep (gated, not
measured); measured wave occupancy (counter families `UNIMPLEMENTED`); the norm/conv family (§5.4);
a production routing trace (distinct experts per gu/dn launch at t=16).
