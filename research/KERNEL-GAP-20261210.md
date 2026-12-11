---
status: research
owner: kernel-programme
date: 2026-12-10
task: L5 — per-kernel differential of our APU program against the two upstream implementations of Inkling 2
---

# Kernel gap — `c8ab834b…` (APU live program) vs llama.cpp `ggml-cuda/inkling2.*` and vLLM `vllm/models/inkling2/**` + `csrc/inkling2/*.cu`

RESEARCH lane L5, read-only: no card, no service, no kernel or program change, no upstream edit, no code
copied into our tree (mechanisms only, AGENTS trap 28). This file is the only write in our tree.

## Provenance — everything read (nothing is cited that was not opened)

| side | ref | how it was read |
|---|---|---|
| ours | `c8ab834bde52a74fa30ee90ec4d8853adad66c04d46d9f026081bb10e9e8d6e3` | `sha256sum [project-home]/projects/inkling/tmp/reproduce/apu/llm.loom` → exact match with the task's sha and `docs/51`'s header (8,017,381 B, 110,226 lines). `docs/51` header: `rows=248 launches=9093 refs=9093 launched=199 unreferenced=49`; re-parsing its table reproduces 248 rows / 9,093 launches. `python3 scripts/loom-kernel-diff.py --selftest` → `selftest: PASS`, rc 0. |
| llama.cpp | tree `9aeaa889c6f6b1bb8073a4788c76b139de9229eb` | recursive tree dump (`.json`, not truncated) → every `inkling2` file fetched (1,241 lines: `inkling2.cuh` 62, `inkling2.cu` 549, `inkling2.cpp` 488, `inkling2-loop.cpp` 123) plus `ggml-hrx.h` 19. Mirror: `[user-home]/wt/researchL5/llama/`. |
| vLLM | tree `124981bc1ae466dbabdb07939f7f4141ed2c04d8` | recursive tree dump (`vllm_main_tree.json`, 3.68 MB — the lesson from lane A: a `contents/` listing caps at 100 entries and *looks* complete) → all 62 files under `vllm/models/inkling2/` (876 KB) **including** `csrc/inkling2/{allreduce_conv_mix.cu 32 KB, conv_mix.cu 40 KB, seq_parallel.cu 5 KB}`. Mirror: `[user-home]/wt/researchL5/vllm/`. |

Two facts that only the full file set gives you: llama.cpp's header declares **five** fused ops but
`inkling2.cu` implements them as **six** kernels (`situ_f32`, `short_conv_f32`, `depth_mix_f32`,
`loop_ctrl_down_f32`, `loop_ctrl_up_f32`, `rel_bias_f32`) — and it hard-caps every fused shape:
`SHORT_CONV_MAX_K 8`, `DEPTH_MIX_MAX_ROWS 16`, `LOOP_CTRL_MAX_TOKENS 8` ("larger batches use the matrix
multiplications"), `REL_BIAS_MAX_K 16` (= Inkling 2's `n_relative`). vLLM does the same in code:
`kVec = 8`, `kMaxSources = 9`, `kMaxQueries = 3`, `kTaps = 4` in `allreduce_conv_mix.cu`. Neither set of
caps is a model constraint; both are kernel-engineering limits, and ours has neither (we grow variants
instead — see §4/§6).

## 1. Per-role differential

`defs`/`launches` from `docs/51` (all 248 rows classified); "their N kernels" counted from the fetched files.
Roles not named in the task but present in the program (kv/buffer, weight prep, dfl tap, other glue) are included.

| role | ours: defs / launches (0-launch) | llama.cpp | vLLM (amd / nvidia) | how ours differs structurally |
|---|---|---|---|---|
| embed | 3 / 4 (0) — `g_embed`, `g_dsp_embed`, `g_dsp_embed_q8` | `build_inp_embd` (a `get_rows`, no fused op) | `Inkling2Model.embed_input_ids`; vision `embed_tokens` → `(hidden, ln_1(hidden))` | they gather only the active rows; we materialise the embedding for every token slot (`range(tokens,1,8192)`) and keep an f32→bf16 prep twin (`g_prep_f32e_bf16c`, 2 launches) |
| norm / quant | 30 / 795 (5) — `g_ink_rms_norm_plane_q8f` 218, `…_f16` 109 + `_lv` 109, `g_row_scale_f16{,_live,_live_lv}` 151, `g_ink_mix{2..5}_norm_{q8f,f16}` 110, `g_quant_q8` 16, dsp 14 | `ggml_norm` + `ggml_cuda_op_norm`; **no** norm↔quant fusion in the fused set | `ops/norm.py`: `rms_norm`, `fused_add_rms_norm` (`residual += x; x = norm(residual)`, flashinfer-equivalent), `_l2_clip` + `qr_clip_rel_tokens`; quant lives in `mxfp8.py`/`nvfp4.py`/`activation.py` | we fuse norm→q8 at 218 sites and keep the amax/scale math in a **separate** kernel family (151 sites); they compute amax inside the quantising kernel. Their add+norm fusion is shipped and used; ours (`g_post_add_norm`) is **0-launch dead** |
| attention | 24 / 776 (4) — flash2 `far/ts2/partial/partial_swa`, `attn_split{,_swa,_span,_span_q1/q2/q4}`, `g16_*_listed` ×3, `attn_combine{,_lv}`, `attention_fallback_list`, 4 dsp | `ggml_launch_attn` + the `rel_bias` op feeding it (`dst[j,c] = w[:,j]·r[:,c] − s[c]` — the **sink is subtracted inside rel_bias**) | amd `ops/attention.py` (`_rel_attention_kernel`, `rel_attention`, `gated_rel_attention`, `rel_decode_attention`, `block_decode_attention`, `max_split_query_len`, `plan_decode_attention`, `_check_sheared_bias`); nvidia `ops/attention.py` (`plan_attention`, `Inkling2FA4RelAttentionKernel`, `_gate_sink_kernel`) + `ops/attention_sm90.py` (`_rel_attention_kernel`, `_load_fp8_kv`, `_block_m`) | they split by **query-block shape** (block_q × gqa group, `M = 64·group`); we split by **page class** — `g_ink_attn_split_span_q1` line 45408: *"Loop 1: 100 % pure FAR pages [pg0, far_hi) — zero branches, zero rel_bias, zero masks!"*. Both of them put rel_bias **outside** the softmax loop (llama.cpp: its own kernel; vLLM: the attention prologue); we recompute `dot(r16, W_row)` **inside** it. Gate+sink: parity (their `_gate_sink_kernel` ↔ our `%sinks, %gate, %out` args); LSE: parity (`%pm/%pl/%po`) |
| sconv | 29 / 961 (+3 / 192 fused with MoE), 0-launch: 10 | one op, one kernel `short_conv_f32(x=[past;cur], w, dyn taps, res, dst, state[K−1,slot,C,S], kw, run)`; `run == Ts` lets `dst` alias `cur` | amd `ops/sconv.py` (`_cached_taps`, `_tap_sum`, `_conv`, `_sconv_kernel`, `short_conv`, **`shift_rel_proj`**), `amd/sconv.py` (`Inkling2ConvState`: 4 streams K/V/attn-out/mlp-out, packed head-major); nvidia `ops/sconv.py` + `csrc/conv_mix.cu` + `csrc/allreduce_conv_mix.cu` | we cut the same job into stat / commit / commit_cap / span / spancap / tiled per stream (29 defs vs their 1 kernel + 1 state class). `kTaps = 4` ↔ our `c2304`/`c1024` widths. Their cache is paged (`[num_blocks,H,N,D]`, `slot_mapping`); ours is an arena + `origins` table |
| MoE (gate / gu / dn) | 29 / 912 (+3 sconv-fused), 14 of them 0-launch | `topk-moe.cu`, `moe-weighted-reduction.cu`; `situ` op carrying **all four scale/bias pairs**: `situ(g,u) = (s1·tanh(s0·g+b0)+b1)·σ(g)·(s3·tanh(s2·u+b2)+b3)` | nvidia `ops/moe.py` 37 KB (`_select_kernel`/`select_experts`/swiglu), `moe_sm90.py`, `moe_sm120.py`, `moe_humming.py`, `grouped_gemm.py`, `trtllm_bmm.py/.cu`, `block_scales.py`, `activation.py: swiglu_quantize` (`x` = `[M, 2N]` interleaved gate/up + `gamma` + MXFP8 quant in one kernel); amd `ops/moe.py` 25 KB + `ops/triton_bmm.py` (`ExpertPlan`, `max_ctas` **at runtime**) | ours fuses *deeper but narrower*: `g_moe_ggu_q8_0_fused_f16o_k2304_m128i` = **both** GEMMs (gate+up, two accumulator sets from `%w`/`%w2`) + the softcapped activation + the store, where they use 3 kernels (bmm → activation+quant → expert_gemm). The caps are **baked constants** in our kernel (`4.0`/`0.5`, `25.0`/`0.08` at lines 6387–6389 → `4·tanh(g/4)`, `25·tanh(u/25)`), not parameters, and the tanh is computed as `2σ(x/2)−1`. Route: 2 live kernels (144 + 96) + 8 dead variants vs their one `_fused_route_kernel` with a cached `ExpertPlan` |
| head | 11 / 13 (2) — `g_head_mv{,_t4,_t8_q8,_t16_q8,_q8}`, `g_head_select`, `g_logits_export`, dsp 2 | `mul_mat` + `upscale`/`cvector` for the gathered logits | `nvidia/model.py: Inkling2LogitsProcessor` — *"Use the low-M projection while preserving vocab gathering and softcaps"*; `ops/linear.py: linear` (FlashInfer CuTe-DSL low-M path for small batches), `ops/ll_gemm_sm120.py` (`_ll_gemm_kernel` deterministic split-K, `_qkv_bmm_kernel`, cached `_Config`) | our softcap 30.0 lives inside `g_head_select` (line 31576 `%sc_cap = 30.0`); they keep the cap in the logits processor and the low-M GEMM in a parameterised kernel family with a per-(n,k,block) cached config. We keep 5 named head GEMV variants (2 launches each) |
| ctrl (loop core) | 3 / 456 (0) — `g_ink_ctrl_apply` 192, `g_ink_ctrl_apply_pre` 192, `_lv` 72 | **two** kernels behind one op: `loop_ctrl_down_f32` (both RMSNorms + `w_down·[rms(cur);rms(msg)]`), `loop_ctrl_up_f32` (the gain/forget dots + `cur − tanh(f)·cur + tanh(g)·msg`), ≤ 8 tokens | `nvidia/ops/loop.py` — also **two**: `_pair_rms_norm_kernel`/`pair_rms_norm` → `(S,T,2D)`, then `_blend_rms_norm_kernel`/`blend_rms_norm` (gates + blend + the next sublayer's norm), the gate matmul itself being a normal `linear` | **this is the inversion the closed experiment never noticed**: our live shape (pre + apply) is *exactly* their shape, and the `.cuh`'s single-op signature is what made a 1-kernel fold look unexplored. See §4-I4 |
| attn-res mix | 26 / 521 (5) — `mix{2..5}`, `mix{N}_q3/q4`, `mix{N}_concat_rms`, `mix{N}_norm_{f16,q8f}`, `concat_rms*`, `mix` | one op `depth_mix` (`states = [stack; rms_norm(cur)]`, `p = softmax(scale·(states·query))`, `dst = p·states` as `[Q,n,T]`, `norm_cur` flag, **max 16 rows**) | `ops/attn_res.py` (`_load_source`, `_mix`, `_attn_res_kernel`, `_attn_res_row_kernel`, `attn_res`), `Inkling2RMSNorm(num_inputs>1)` stacking the per-input norm weights so *"the block AttnRes mixes apply them in the same kernel"*, `Inkling2AttnRes` queries pre-scaled by `D^-0.5` | they parameterise N in **one** kernel (1..9 sources, ≤3 queries, `num_inputs` stacked weights); we multiply kernels by N × dtype × variant-class (`_q3/_q4`, `_concat_rms`, `_norm_f16`, `_norm_q8f`, `_lv`) → 26 defs for one function |
| combine (MoE↔sconv, attention) | 3 / 192 (`moe_combine_sconv_add_tiled` 96, `_span_add_c2304` 48, `_spancap_add_c2304` 48) + 3 dead (`g_moe_combine`, `_sorted`, `_sorted_f16`) | `moe-weighted-reduction.cu`; attention gate/sink folded into `rel_bias` + attention | nvidia `ops/allreduce.py: all_reduce_conv_mix` + `csrc/allreduce_conv_mix.cu` (**TP all-reduce + short conv + AttnRes mix + RMSNorm in one kernel**, *"each thread owns 8 consecutive channels, so everything but the mix's row statistics … stays in registers"*), `ops/seq_parallel.py` + `csrc/seq_parallel.cu` (reduce-scatter pulling one shard per rank plus the conv taps' halo rows, *the same arithmetic as the two-shot all-reduce*) | we fuse 3 of the 4 roles (combine + conv + residual add) and leave the norm as its own launch; they fuse 4. Their `moe.combine/combine_push` pushes rows straight into the owner's slot — ours writes to `out` |
| kv / buffers | 17 / 173 (2) — `kv_prep_store{,_lv,_swa_ring,_swa_cur}`, `swa_commit`, `swa_fork_copy_all`, `copy_slot/buf{,_lv}`, `slot_to_buf/slot{,_lv}`, `far_zero`, 2 dsp | paged `state[K−1, slot, C, S]` inside `short_conv`; KV cache handled by `ggml-memory` | `amd/sconv.py: Inkling2ConvState` (4 streams packed head-major, K/V TP-sharded, hidden replicated `replicate_hidden`); attention KV via `InklingAttentionPassCache` (nvidia) | our `slot_to_buf`/`copy_slot`/`copy_buf` quintet + `_lv` twins is 8 defs for what theirs expresses as buffer views + a `block_table`; `g_ink_swa_fork_copy_all` is ours-only (§6-2) |
| drafter (DSpark / MTP) | 13 / 20 — 11 `g_dsp_*` (5 zero-launch) + `g_spec_rows`, `g_spec_accept` + `g_dfl_tap` 8 | none in the five ops (their MTP lives in `llama_adapter`/`models/`) | `nvidia|amd/dspark.py` (24 KB each) + `ops/dspark.py` (`_mix_rmsnorm_kernel`, `_qk_norm_rope_kernel`, `_silu_and_mul_kernel`, `_add_softcap_kernel`, `markov_gate`), `nvidia/dspark.py: all_reduce_add_rmsnorm` (FlashInfer MNNVL fused all-reduce + add + norm), `speculator.py`, `speculator_config.py` | parity on `qk_norm_rope_` (we have `g_dsp_qk_rope` 3) and on `mix_rmsnorm` (=`g_dfl_tap` + `g_dsp_fuse_norm{,_q8}`); we split the Markov head into `markov_joint/state/out/out_q8/dyn/static` + `head_mv_q8_p4s` + `head_select_commit` where they fold it into **`markov_gate`** ("the rank-r latent goes through `hidden_out` and the shared LM head, **folded once** into a `(vocab, r)` projection") |
| weight prep | 2 / 2 | offline `ggml-quantize`, `convert.cu` | `ops/block_scales.py` (`shuffle_rows`, `swizzle_block_scales`, `_scale_offsets` → R128c4 / R8c4), `ops/mxfp8.py` (round-up power-of-two ue8m0 scales), `ops/nvfp4.py` (`fouroversix_mae`: per-token global `amax/1536`, then **both** a 6.0- and a 4.0-based e4m3 block scale per 16 elements, keeping the lower reconstruction error) | ours are in-program kernels (`g_prep_f32e_bf16c`, `g_prep_q8_0g_q4_0s`) with the scale block packed into the weight layout (`row_bytes 2448`, `block_bytes 34`); we have **no counterpart for the two-candidate `fouroversix_mae` rule** and no R128c4/R8c4-style scale tiling outside the `g_gemm_*`/`g_mv_*` names |
| other | 6 / 12 (`g_token_info` 4, `g_ink_add` 0, `g_gemm_*` variants) | `unroll.cpp` auto-fusions (ADD+MUL, RMS_SUM+SUM) | — | see §6-3 |

## 2. Upstream modules with no counterpart here — model need vs runtime need

| module | what it is | needed by the **model**? | needed by **their runtime**? | verdict |
|---|---|---|---|---|
| `nvidia/ops/attention_sm90.py`, `ll_gemm_sm120.py`, `moe_sm90.py`, `moe_sm120.py`, `moe_humming.py`, `trtllm_bmm.cu`, `ops/__init__.use_sm100_kernels()` | per-arch kernel families (tcgen05/gluon, SM120 GEMMs, TRT-LLM cubins, Humming NVFP4) | no | yes — one codebase, 4 GPU archs | **their-runtime only.** We are one device; do not chase. The *mechanisms* worth taking are runtime-sized args (`max_ctas`, `plan_attention`, `_Config` cache), not the kernels |
| `nvidia/lora.py` (`Inkling2QKVRWithLoRA`, `Inkling2MoEWithLoRA`, `add_linear_lora`; NVFP4/MXFP8 experts are *not* LoRA targets) | adapter plumbing | serving feature | yes, for adapters | not needed by us today; note the design constraint it reveals (quantised experts exclude LoRA) |
| `ops/allreduce.py` + `csrc/allreduce_conv_mix.cu`, `csrc/seq_parallel.cu` | MNNVL Lamport all-reduce fused into conv+mix+norm; sequence-parallel shard ownership | no (TP > 1 feature) | yes at TP > 1 | not needed at TP=1, but the *fusion* inside it is — §4-I3 / §5-C3 |
| `vision.py` / `ops/vision.py` (PE-Lang ViT, 2×2 merge, `_gather_patches_kernel`, `_rope_inv_freq`) | the multimodal encoder | yes for the multimodal checkpoint; no for arm B (linguistic) | yes | out of scope for the APU program; no gap to close now |
| `configs.py`, `quant_config.py`, `processing.py`, `__init__.py`, `speculator_config.py` | Python plumbing, checkpoint-name maps | no | yes | ours is a program, not a registry — no gap |
| llama.cpp's 4 hard caps (`SHORT_CONV_MAX_K 8`, `DEPTH_MIX_MAX_ROWS 16`, `LOOP_CTRL_MAX_TOKENS 8`, `REL_BIAS_MAX_K 16`) | engineering limits of the fused kernels | no (`n_relative` is genuinely 16 → that one *is* the model) | yes | worth knowing before comparing shapes: their fused `loop_ctrl` only covers ≤ 8 tokens, above which they fall back to matmuls — which is exactly the regime our 4×196,608 decode runs in |

## 3. Inversions — who fuses what the other one splits, and what a card window would show

**I1 — we bake what they pass. `situ`.** llama.cpp passes `s[]`/`b[]` (all four SCALE nodes) to
`situ_f32`; vLLM passes `GATE_CAP`/`UP_CAP` constexprs plus `gamma`; our kernels hard-code `4.0`/`0.5` and
`25.0`/`0.08` and re-derive tanh as `2σ(x/2)−1` (`llm.loom` 6387–6405), which *is* `4·tanh(g/4)` and
`25·tanh(u/25)` — arithmetically the model's own softcaps, so the two agree on value. What a card window
would measure: nothing (no instruction delta — the same ops, folded differently). Expected sign: no perf
change; the exposure is **expressiveness**: a checkpoint whose four pairs don't sit on the tanh curve needs
every swiglu variant recompiled, whereas llama.cpp/vLLM take it from the tensor. Not on the closed list.

**I2 — they fuse the residual add, we ship it dead.** `fused_add_rms_norm` (amd `norm.py`, "as flashinfer's")
and `all_reduce_add_rmsnorm` (dsp) are used everywhere in vLLM; our `g_post_add_norm` and `g_ink_add` are
both 0-launch, because our live path folds the add into whichever kernel consumes it
(`g_ink_moe_combine_sconv_span_add_c2304`, `mix*_concat_rms`). Window: paired decode of the fold-vs-not
pair, L1 bit-equality first. Expected sign: **≈ 0 or negative** — this is the `loop_ctrl` result (loom-optimized
`4ecaba3`) generalised: a bit-identical fold that removes a dispatch usually loses the bytes it saves.

**I3 — they fuse 4 roles, we fuse 3.** `allreduce_conv_mix.cu` = TP all-reduce + short conv + AttnRes mix +
RMSNorm, one persistent CTA per SM, a producer warp streaming rows into an SMEM ring with bulk async copies
"so every row is read from memory once", row reductions synchronised by mbarriers instead of CTA barriers.
Our `g_ink_moe_combine_sconv_span_add_c2304` (48 sites) already fuses combine + conv + add but hands the
mixed vector back to memory for the next `…_norm_f16`. Window: paired decode at 196,608 on the MoE→next-sublayer
boundary; expected sign **small positive**, bounded by the per-dispatch cost in inkling `RESULTS.md` §49 and
by the byte saving of one 2,304-wide fp32 round-trip per token per sublayer.

**I4 — the `loop_ctrl` inversion, correctly stated.** The `.cuh` advertises one op; `inkling2.cu` ships
`loop_ctrl_down_f32` + `loop_ctrl_up_f32`, and vLLM ships `_pair_rms_norm_kernel` + `_blend_rms_norm_kernel`
(with the gate matmul as a plain `linear`). **Our live pair `g_ink_ctrl_apply_pre` + `g_ink_ctrl_apply` is the
same two-kernel shape both teams converged on**, so the closed single-kernel fusion went *past* upstream, and
the "never cheaper, one WG per token" outcome is what the two independent implementations predict. No
residual lever here — but the audit finding is worth keeping: an op declared in a header is not a kernel count.

**I5 — rel_bias inside our softmax loop, outside theirs.** llama.cpp materialises
`dst[j,c] = w[:,j]·r[:,c] − s[c]` in its own kernel (sinks folded in); vLLM's amd `qr_clip_rel_tokens`
computes r-clip **and** a `BLOCK_E` slab of `r @ rel_proj` in the attention prologue, and `shift_rel_proj`
returns an `(8, d_rel+1, extent+512)` table "so that every sheared output column block is an aligned slice
of one of 8 shifts"; `attention_sm90` does it in a tiled prologue (`_load_fp8_kv`, `TileLangKvPrologue`).
Ours (line 42973) puts `%dist = sub %pos,%kp` → `%bv = vector.load %rbv[%db,%c0]` →
`%rb = dotf<reassoc|contract> %r16, %bv` **between** `dotf(q,k)` and `maxnumf` in the online-softmax chain:
a second dependent load (dynamic index, so not pre-issuable) plus a dot on the recurrence's critical path,
64× per token. Window/expected sign: see C1.

## 4. Top 3 by lever per unit of work (nothing here is on the closed list)

**C1 — hoist the relative-bias dot out of the attention inner loop (into a per-token, per-head slab).**
~30 lines in `g_ink_attn_split{,_swa,_span,_span_q1/q2/q4}` (592 launch sites, 7.19 % of dispatch weight per
`docs/43` §5), dot order unchanged so L1 stays bit-identical; take the aligned multi-shift table form for the
load. Both upstreams did this independently. **Falsifier:** paired decode window on the split kernels plus
emulator cycle count on the paired HSACO; if cycles don't move or the added prologue launch costs more than
the inner loop saves, close it (the `loop_ctrl` pattern). Distinct from the closed `span_l1` LDS staging
(that staged K/V, not the bias) and from `prefix_splits` (a bound, not a placement).

**C2 — one route kernel + a runtime CTA count (`ExpertPlan.max_ctas`).**
Ours: `g_ink_moe_topk` 144 sites + `g_moe_bucket_split128i` 96 sites, and 14 of the group's 29 defs never
launch — route/bucket (`g_moe_route`, `_route_tr`, `_route_tr_live`, `g_moe_bucket`, `_bucket_split`,
`_split3`, `_split256`), `g_moe_wscale`, combine (`g_moe_combine`, `_combine_sorted`, `_combine_sorted_f16`)
and 3 gu/dn variants — because the shape is baked into the kernel name; theirs is
one `_fused_route_kernel` (router + top-k + tile-padded layout + activation quant) with `max_ctas` *at
runtime* — "as a constexpr, every new token count would compile new kernels" — cached per
(tokens, topk, num_experts, dtype, shapes, tile). **Falsifier:** regenerate the same `rows`/`src2dst`/`tiles`
metadata the two current kernels produce (the same agree-or-die bar loom-optimized's ablation bridges use) and
then a paired decode window; close if the merged kernel is slower than the pair, and require the dead variants
to actually disappear — a merge that leaves both is the P67 failure class, not a win.

**C3 — finish the conv-mix quartet: fold the next sublayer's RMSNorm into
`g_ink_moe_combine_sconv_span_add_c2304`.** Their `allreduce_conv_mix.cu`/`conv_mix.cu` do exactly
`combine → conv → mix → norm` with each thread owning 8 channels and every row read once; we own the first
three and round-trip the fourth. Ranked third because it is the largest lift (124 KB of CUDA to crib from, and
the register/mbarrier discipline is the hard part) for a saving bounded by one dispatch + one 9,216 B/token
round-trip. **Falsifier:** L1 bit-equality against the current two-kernel chain first (the `loop_ctrl` rule —
a fold that changes values is a different experiment), then a paired window at the §52 bar (16/16 pairs,
p = 1.5e-5), not a single run.

## 5. What we have that neither upstream does — the part worth defending

1. **Attention specialised by page class, not by tile shape.** `far` / `ts2` / `near` / `swa` / `partial` /
   `listed` (16 non-combine kernels; 24 in the group once the 3 combine and 4 drafter variants are added),
   with the payoff written in the source: *"Loop 1: 100 % pure FAR pages [pg0, far_hi) —
   zero branches, zero rel_bias, zero masks!"* Two upstreams express this as runtime branching inside one
   kernel; we pay 12 kernels to buy a branch-free inner loop.
2. **Speculation-aware conv commit.** `g_ink_sconv_commit_cap_c2304`: *"ordinary spans (flags & 4 == 0) commit
   directly to %arena; speculative spans (flags & 4 != 0) leave %arena untouched and save their length ≤ 8
   inputs into %cap[row, j, layer, ch_abs]"* — plus `g_ink_swa_fork_copy_all`. Their answer to an unaccepted
   token is a `block_table`/`slot_mapping` trick; ours keeps a per-layer capture buffer.
3. **Two GEMMs in one launch, in the hot path.** `g_moe_ggu_*` (gate **and** up, two accumulator sets, one
   kernel, `m128i`/`s64i` twins) and `g_mv_q8_0_k2304_pair_t8/t16_q8`; their qkv/gate-up packing exists only in
   the NVIDIA `qkv_bmm`/`w13` path, and llama.cpp leaves gate and up as separate `mul_mat`s.
4. **The q8 twin for almost every elementwise kernel** (norm 218, mix 86, dsp `add_norm_q8`, `markov_out_q8`) —
   vLLM's inkling2 separates norm from quant except inside `activation.py`; llama.cpp doesn't quantise
   activations at all on this model.
5. **Cost we pay and should keep visible:** 49 of 248 defs never launch, 23 are `_lv` (live-variant) twins that
   `docs/43` §5 already calls "the same shapes with the same first gates … double the kernel count but not the
   work", 9 are `_rdna4` and 3 `g16_` prefixed. Every §4-C2-style merge should be judged by whether the twins
   disappear, not by whether a new kernel appears.

## 6. Closed items honoured (checked, not re-proposed)

NT cache hints (−5.78 %, `a0184a2`) · bit-identical `loop_ctrl` fusion (`4ecaba3`; see I4) · `prefix_splits`
(zero delta at 196,608, `13c75ec`) · `gu` LDS-address hoist (compiler CSEs it) · MoE M=16 (neutral, §44/§46) ·
LDS padding (refuted) · `span_l1` LDS staging (taken, §52). C1/C2/C3 touch none of these mechanisms.

## Friction

- The task's example cites "our **27-site** normquant fusion"; `docs/51` gives 218 launches for
  `g_ink_rms_norm_plane_q8f` (and 304 pairs on the [gpu-host] program per lane A). The 27 figure matches neither —
  worth fixing wherever it came from, since the ranking of candidates changes with it.
- `docs/51`'s table columns are `kernel | def line | launches | refs | first ref`; a reader who takes column 2
  for `launches` gets 11,028,829 instead of 9,093. A one-line header note or a `--csv` mode in
  `scripts/loom-kernel-diff.py` would remove the trap.
- llama.cpp's `inkling2.*` lives in one directory but the header/source split hides the real kernel count (5 ops
  → 6 kernels). Worth recording in the *upstream* notes so future diffs count kernels, not op declarations.
