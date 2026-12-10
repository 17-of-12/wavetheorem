---
status: historical
owner: engine
---

# 08 — Kernels to try tomorrow (morning shortlist)

**For:** the agent working the kernel/perf side with ChatGPT. **Date:** 2026-11-24.
**Source of truth:** the shipped program at
`[gpu-host]:/opt/loom/Inkling-2-Mini-fp8kv/program/llm.loom` (86,351 lines, 174
`kernel.def`, 48 `template.def`, 29 `func.def`). Everything below was read from
that file, not remembered.

Read §0 first: it says which of these kernels can be *verified* today and which
can only be *measured*. Those are different lists and confusing them wastes a day.

---

## 0. Two lists, do not mix them

| List | What it means | Who can act on it |
|---|---|---|
| **A. Verifiable now-ish** (small, scalar, address/index arithmetic) | the Lean path can prove bounds/ownership/race freedom/preservation for these, at reduced shapes today | this project (`docs/07`, `docs/09`) |
| **B. Measurable now** (anything, on the card) | needs a GPU lease and the existing Loom benchmark harness; no proof dependency | the kernel agent |

A kernel appearing in B but not A is normal. Do not wait for a proof to measure.

---

## 1. List A — kernels the verifier can reach, in order

Ranked by (tractability of the address arithmetic) × (how much a verified claim is
worth). Sizes are physical lines in `llm.loom`.

| # | Kernel (Loom symbol) | Where | Size | Why this one | Blockers today |
|---|---|---|---|---|---|
| A1 | `g_dsp_zero_state` | L152 | 17 lines | Purely scalar: one masked `view.store` of `0.0f32` into `view<[blocks]x256xf32>` at `[blk, t]` with `blk < blocks`. Exactly the four obligations we can state. | ~~constant-fill reference not expressible~~ — **expressible** as a 256-literal stack (preflight `equivalence` passes, 2026-11-27, `docs/09` correction); remaining step is the structural constant-fill branch in the pinned generator (`docs/11` §11 cost profile; WP-036b) |
| A2 | `g_ink_slot_to_slot` | L18938 | 29 lines | Pure slot→slot copy inside a bank, masked by `c_raw < 576`, 3 workgroups in y. Ownership + preservation are the whole kernel. | `vector<4xf32>` load/store → needs scalar lowering (M1.5) |
| A3 | `g_ink_slot_to_buf` | L18967 | 29 lines | Same shape, slot→contiguous buffer. Pair with A2: two different output address formulas, same proof skeleton. | same vector lowering |
| A4 | `g_ink_copy_slot` / `g_ink_copy_buf` | L18909 / L18881 | 29 / 28 | Copy variants with different views; good for proving the Reader generalises rather than overfits. | same vector lowering |
| A5 | `g_dsp_kv_store_paged` | L40286 | ~130 lines | The paged KV store. Real target for the FP8 KV cache work: page lookup + store. | needs `g_kv_offset` inlined; page-table load is data-dependent (currently outside the model) |
| A6 | `g_ink_kv_prep_store` | L23299 | ~70 lines | The main KV prep+store path. | same, plus conversion arithmetic |
| A7 | `g_ink_kv_prep_store_swa_cur`, `_swa_ring`, `_lv`, `_swa_cur_lv` | L22272, L22200, L86091, L85705 | ~70 each | Sliding-window / live variants of A6; verify once, reuse the proof pattern | same |

**Helper worth reading first, whoever touches the KV path:**
`func.def @g_kv_offset` (L9) — 26 lines, pure index arithmetic, no memory
traffic except two table loads. Layout is documented in the file itself:

```
// Paged KV: 2 planes per layer (layer-major, K then V); one position holds the
// KV heads x 128 F16 values in 16-position pages mapped per session row.
```

Constants it encodes: record stride 40, 16 positions/page, 2048 bytes per
position, page-table entries `view<[blocks]xi32>`, origin table `view<5xi64>`.
**These are exactly the numbers our `KvConfig` model needs** (see §4).

## 2. List B — kernels worth measuring tomorrow (no proof dependency)

### B1. The 17 gfx1201 twins — highest immediate value

`llm.loom` carries `_rdna4` twins for 17 kernels. The earlier port work
established these compile at 33.8/46.1 KB. Their sizes:

| Kernel | Lines |
|---|---|
| `g_gemm_q8_0_swiglu_m256_rdna4` | **33,402** |
| `g_ink_attention_flash2_partial_swa_rdna4` | 2,243 |
| `g_ink_attention_flash2_partial_rdna4` | 2,170 |
| `g_ink_attention_flash2_swa_rdna4` | 1,809 |
| `g_ink_attention_flash2_ts2_rdna4` | 1,014 |
| `g_moe_ggu_nvfp4_fused_sc_k2304_rdna4` | 443 |
| `g_gemm_q8_0_store_m256_rdna4` | 442 |
| `g_gemm_f32_store_m256_rdna4` | 402 |
| `g_gemm_q8_0_store_m128_rdna4` | 396 |
| `g_gemm_q8_0_swiglu_m128_rdna4` | 388 |
| `g_gemm_f32_store_m128_rdna4` | 356 |
| `g_moe_ggu_q8_0_fused_k2304_rdna4` | 347 |
| `g_moe_gdn_nvfp4_k1152_rdna4` | 261 |
| `g_gemm_q8_0_swiglu_rdna4` | 227 |
| `g_moe_gdn_q8_0_k1152_rdna4` | 216 |
| `g_gemm_q8_0_store_rdna4` | 176 |
| `g_gemm_f32_store_rdna4` | 167 |

Ask of these, in this order: (1) are both twins actually dispatched at runtime for
this deployment, or does one win? (2) do the `_rdna4` twins emit better or worse
ISA than the RDNA3 lowering (instruction count, VGPR count, LDS bytes from the
kernel descriptor)? (3) which one dominates wall time under the protected
workload. That answers "is there anything to tune here" before any tuning starts.

### B2. The gfx1201 dispatch-size anomaly — cheap and already reproducible

Public report (`ROCm/TheRock` issue #9300, filed 2026-09-30) says one-wave32
workgroups at grid sizes **2048, 4096, 6144** cost about **8 µs extra** per
launch on gfx1201, reproducible with a trivial kernel. Our kernels use workgroups
of 256 and grids derived from token counts — so the *one-wave* case does not
directly apply, but the neighbouring grid sizes may.

Tomorrow's test: sweep `workgroups(x,1,1)` over ~1,900–2,200 and ~3,900–4,200
with a trivial kernel and with one real kernel, measure launch-to-launch, and see
whether the anomaly band is at 2048/4096/6144 exactly or scaled by waves per
workgroup. If our grid lands in a band, the fix is dispatch geometry, which is
free.

### B3. KV store path under the protected workload

Time `g_dsp_kv_store_paged` and `g_ink_kv_prep_store` in isolation at 2 and 4
concurrent sessions, long context (the protected configuration), before touching
anything. That is the baseline every later claim is paired against.

## 3. Do NOT spend tomorrow on

* **GEMM/WMMA/MoE twins.** They need RDNA4 matrix semantics (`v_wmma_*`
  layouts) that the verifier does not model and that I have not seen a public
  formal model for. Measuring them is fine (B1); proving anything about them is
  not on the table.
* **An attention kernel whole.** `partial_swa_rdna4` is 2,243 lines with LDS,
  barriers and cross-lane traffic. The verifier's scalar profile stops long
  before that. The honest decomposition is: verify the address computation, the
  tile ownership and the masking (`g_ink_attention_flash2_*_address` style
  helpers), and leave the floating-point body to measurement.
* **FP8 numerics proofs.** Out of scope by policy (`docs/02-TRUST.md` §4). The
  claim for a KV layout is structural; conversion correctness is measured.

## 4. What the KV layout numbers give the CPU-side model

From `@g_kv_offset` and the file header, the real parameters are:

| Parameter | Value | Our model name |
|---|---|---|
| positions per page | 16 | `rowsPerTile` candidate |
| bytes per position | 2048 | — |
| KV heads × head dim per position | KV heads × 128 × **F16** = 2 bytes/elem | `elemBytes = 2` |
| page-table entry | i32, `[blocks]` | — |
| origin record stride | 40 bytes, `[5]xi64` view | — |
| page index | `position / 16`, masked by `blocks - 1` | — |

**Note the dtype**: the shipped deployment is **F16 KV, not FP8**, in this
program (`128 F16 values`). The FP8 KV cache is a different model directory
(`Inkling-2-Mini-fp8kv`) whose *program* still describes F16 element width here.
Before any `elemBytes = 1` claim, confirm which kernel actually performs the
conversion and where. Our generated candidate set assumed `elemBytes ∈ {1,2}`,
which covers both — but the *binding* must say which one the kernel under test
really stores.

## 4a. ERRATUM to §4 — the KV element width is **1 byte (FP8 E4M3)**, not 2

Added 2026-11-24 by the kernel agent, after checking §4 against the very file §1 cites. **§4's headline
is wrong, and the error propagates into List A's proofs, so read this before A5-A7.**

§4 says *"the shipped deployment is F16 KV, not FP8, in this program ... 128 F16 values"*. That reading
came from `@g_kv_offset` (lines 9-16, `%position_bytes = 2048`, comment "KV heads x 128 F16 values").
That helper is real and still used — but the same file carries a **second** offset helper at line 41:

```
func.def inline @g_kv_offset8(...) {
  %record_stride = index.constant 40 : offset
  %position_bytes = index.constant 1024 : offset
```

and 150 `f8E4M3` references. Mapping every use site to its enclosing `kernel.def` in the cited file:

| KV view | bytes/position | kernels |
|---|---:|---|
| `view<8x32x4xf8E4M3>` | **1024** | `g_ink_attn_direct`, `g_ink_attn_split`, `g_ink_attn_split_span`, **`g_ink_kv_prep_store`**, `g_ink_kv_prep_store_lv`, `g_ink_sconv1_dyn_kv_prep_store`, `g16_ink_attn_split_listed` |
| `view<8x32x4xf16>` | 2048 | `g_dsp_attn_split_full`, **`g_ink_kv_prep_store_swa_ring`**, `g_ink_sconv1_swa_kv_prep_store`, `g16_ink_attn_split_listed_swa` |

Both widths genuinely coexist, and the split is principled: **full-attention KV is FP8 E4M3
(1024 B/position, `@g_kv_offset8`); the sliding-window ring stays F16 (2048 B/position,
`@g_kv_offset`)**.

### What this changes here

- §4's table: **`elemBytes = 1`** on the fp8 path, **1024 bytes per position**. The `KvConfig` binding
  for these kernels must use 1.
- **A6 `g_ink_kv_prep_store` is an FP8 store kernel.** A bounds/ownership proof that models 2048-byte
  positions proves a different kernel's arithmetic. A7 splits the same way: `_swa_ring` is the F16 one;
  the base and `_lv` are FP8.
- **A5 `g_dsp_kv_store_paged`** appears in neither set above (it resolves offsets differently); check
  which helper it inlines before picking a width.
- `/opt/loom/Inkling-2-Mini-gfx12/program/llm.loom` (86,292 lines, 174 kernels) has **zero** `f8E4M3`
  references — that is the all-F16 twin. §4's numbers describe *it*, not the fp8 deployment.

### Independent confirmation, and which program our fixtures came from

The 2026-11-24 campaign handoff (`~/projects/inkling/kernel-autotune/`) confirms §4a from the other
direction and from the deployed program: FP8 E4M3 at **1024 bytes/position** with `@g_kv_offset8` on
the seven full-attention kernels, F16 at **2048 bytes/position** with `@g_kv_offset` on the four
sliding-window ones. Two sessions, two methods, same split — treat it as settled.

Two provenance facts that matter for binding and were not in this file before:

- The campaign's base program is **`llm.fp8.loom`, sha256 `d30ae3eb…02877`**, with the deployed
  C=256 program at **`8adfbef1a4a2f55c…`** and the pre-deploy original preserved as
  `llm.loom.bak-c256`. Our fixtures were extracted from a *different* file
  (`/opt/loom/Inkling-2-Mini-fp8kv/program/llm.loom`). Before any certificate claims to be about the
  shipped binary, re-extract from the deployed program and bind that hash.
- A single-session decode step takes the `%single = (t == 1)` branch and launches
  **`g_ink_attn_split`**, not `g_ink_attn_split_span`. The span kernels only run when `t > 1`. That
  does not change our finish line (attention is on the do-not-spend list), but it does change which
  kernel is hot, and it is why "optimised the span kernel" and "measured a production step" were
  measuring different things.

### The rule this illustrates

A helper's comment describes the helper, not the deployment. "Which width does this kernel store" is
answered by the view type at the use site:

```
awk '/^kernel.def/{k=$0} /view<.*xf8E4M3>/{print k}' llm.loom | sort -u
```

## 5. Tomorrow's suggested order

1. Read `@g_kv_offset` and the `g_dsp_zero_state` / `g_ink_slot_to_*` kernels
   (four files, ~100 lines total). Confirm the layout numbers in §4 against the
   model you are working on.
2. Run B3 (baseline timing, protected workload) so every later number has a pair.
3. Run B2 (dispatch-size sweep) — it is cheap and could be free performance.
4. Run B1 (twins: dispatched? better ISA? time share?) and write down which of the
   17 matter.
5. Only then tune. Every result: code-object hash, kernel descriptor
   (VGPR/SGPR/LDS), grid, block, wave size, sessions, context length, 5+ blocks,
   median and interval.
