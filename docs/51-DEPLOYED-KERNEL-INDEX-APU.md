---
status: reference
owner: engine
---

# Deployed kernel index — APU live program (sha256 `7f5aefe6f9d12452a7ee3ad2cf6f07650485a17487f8ae56edf5d7eb7f3a1dbe`)

**Structure: one index per host + program.** This doc covers only the program the APU
([strix-host], `loom-serve-apu`) runs today — the scale_out int8-KV program (S52 q1-LDS staging + int8 K/V with per-32 f16 block scales + q1/q2/q4
optimization, with the q1/q2/q4 block scales pushed out of the vector dequant), deployed 2026-12-18
10:27 UTC (`docs/34-DEPLOYMENT-LEDGER.md` row 25, superseding row 24 `5ade575f…` and row 19
`bad80905…`). [gpu-host]'s live program
`113c95b7…` has its own index: `docs/20-DEPLOYED-KERNEL-INDEX.md`. The two programs share
125 kernel names (`LC_ALL=C comm` over the `export("…")` sets: 125 shared / 123 APU-only /
39 [gpu-host]-only), but every line number and launch count differs per program, so one merged
table would mislead — and the tools that parse the `launches` column (`docs/43` §7.1's awk,
`scripts/refusal-census.py --docs20` default) would sum across hosts.

Regenerated 2026-12-18 from the shipped program (`loom-optimized:tools/c2/kvint8-apu-port-20261217/out/llm.int8so.loom`), read back from the live package on [strix-host]:

```bash
# committed copy of the live program (the prior live copy loom-optimized:tools/c2/kvint8-apu-port-20261217/out/llm.int8.loom is kept for reference)
sha256sum [project-home]/projects/loom-optimized/tools/c2/kvint8-apu-port-20261217/out/llm.int8so.loom
# 7f5aefe6f9d12452a7ee3ad2cf6f07650485a17487f8ae56edf5d7eb7f3a1dbe  (8,077,502 B, 111,234 lines)
```


Verify the live hash before trusting anything in this file (read-only):

```bash
ssh -o BatchMode=yes [user]@[ip] 'sha256sum [user-home]/models/Inkling-attnv2-pool64/program/llm.loom'
```

Line numbers below are valid **for this program only**. Regenerate, do not hand-edit:

```bash
scripts/kernel-index.sh [project-home]/projects/loom-optimized/tools/c2/kvint8-apu-port-20261217/out/llm.int8so.loom   # re-verify that copy's sha256 first
scripts/kernel-index.sh PROGRAM.loom 'attn'      # filter by name
```

"launches" counts `kernel.launch @name` sites; "refs" counts every `@name` reference
including forward references. Census for this program, with the commands that produce them:

```bash
P=[project-home]/projects/loom-optimized/tools/c2/kvint8-apu-port-20261217/out/llm.int8so.loom
grep -c '^kernel\.def' $P                                    # 248  (all carry export(...); no duplicate names)
grep -c 'kernel\.launch @' $P                                # 9093 (static launch sites in the program text)
scripts/kernel-index.sh $P > /tmp/idx.md
awk -F'|' '/^\| `/{n++; gsub(/ /,"",$4); s+=$4; gsub(/ /,"",$5); r+=$5; if($4>0) l++; if($5==0) u++}
     END{print "rows="n, "launches="s, "refs="r, "launched="l, "unreferenced="u}' /tmp/idx.md
# rows=248 launches=9093 refs=9093 launched=199 unreferenced=49
```

The `launches` column sums to the program's `kernel.launch @` site count (9,093), and `refs`
sums to the same number: every reference to a defined kernel in this program text is a launch
site — the same invariant `docs/20`'s table has (8,239 there). 199 + 49 = 248.

## What this index does NOT cover

- **[gpu-host]'s live program** (`113c95b7…`, R9700, `loom-serve-gfx12`): that is
  `docs/20-DEPLOYED-KERNEL-INDEX.md`. Its line numbers and totals (164 defs / 157 launched /
  8,239 launch sites) describe *that* program. Nothing in this doc transfers to it.
- **The APU's previous program** (`c8ab834b…`, ledger row 18, now the rollback target): its
  index was this file until 2026-12-13; the program text is kept at
  `loom-optimized:tools/c2/s52-restore-20261212/programs/base.loom` (and in `inkling`
  git history as `tmp/reproduce/apu/llm.loom`). Earlier rows (row 16 `854354a3…`) were never
  indexed.
- **The rest of the package**: `prepare.loom` (`3450779e…`), `control.loom` (`ce213311…`),
  `storage.loom` (`8d386b65…`), `service.loom`, `vision_*.loom`, `model.json` — kernels
  defined there are out of scope.
- **Reachability from outside this text**: a kernel with `refs = 0` appears nowhere in this
  program text except its own def line (verified per-name by grep), but it may still be
  dispatched by name from another package file or by the service. `refs = 0` is a statement
  about this file's text, not proof of dead code.
- **`template.def`**: the program carries 36; the generator indexes `kernel.def` only, the
  same scope as `docs/20`.
- **Runtime dispatch counts**: `launches` is a static count in the program text, not a
  measured dispatch frequency; no profiler claim belongs to this table.

| kernel | def line | launches | refs | first ref |
|---|---:|---:|---:|---:|
| `g_gemm_bf16_store_m128_n64` | 806 | 192 | 192 | 74423 |
| `g_ink_attention_flash2_far` | 1058 | 16 | 16 | 70471 |
| `g_ink_attention_flash2_ts2` | 1701 | 16 | 16 | 70472 |
| `g_ink_attention_flash2_swa` | 2561 | 80 | 80 | 68875 |
| `g_moe_gdn_nvfp4_sc_f16o_k1152_m128i` | 3366 | 88 | 88 | 69000 |
| `g_moe_gdn_nvfp4_sc_f16o_k1152_s64i` | 3825 | 88 | 88 | 69001 |
| `g_moe_gdn_q8_0_f16o_k1152_m128i` | 4249 | 8 | 8 | 86886 |
| `g_moe_gdn_q8_0_f16o_k1152_s64i` | 4655 | 8 | 8 | 86887 |
| `g_moe_ggu_nvfp4_fused_sc_f16o_k2304_m128i` | 5026 | 88 | 88 | 68996 |
| `g_moe_ggu_nvfp4_fused_sc_f16o_k2304_s64i` | 5593 | 88 | 88 | 68997 |
| `g_moe_ggu_q8_0_fused_f16o_k2304_m128i` | 6093 | 8 | 8 | 86882 |
| `g_moe_ggu_q8_0_fused_f16o_k2304_s64i` | 6599 | 8 | 8 | 86883 |
| `g_gemm_bf16_store` | 7043 | 1 | 1 | 68197 |
| `g_gemm_bf16_store_rdna4` | 7206 | 1 | 1 | 68201 |
| `g_gemm_bf16_store_m128` | 7373 | 1 | 1 | 68188 |
| `g_gemm_bf16_store_m128_rdna4` | 7721 | 1 | 1 | 68192 |
| `g_gemm_bf16_store_m256` | 8073 | 1 | 1 | 68179 |
| `g_gemm_bf16_store_m256_rdna4` | 8467 | 1 | 1 | 68183 |
| `g_gemm_q8_0_store` | 8865 | 4 | 4 | 68116 |
| `g_gemm_q8_0_store_rdna4` | 9037 | 4 | 4 | 68120 |
| `g_gemm_q8_0_store_m128` | 9213 | 4 | 4 | 68107 |
| `g_gemm_q8_0_store_m128_rdna4` | 9605 | 4 | 4 | 68111 |
| `g_gemm_q8_0_store_m256` | 10001 | 4 | 4 | 68098 |
| `g_gemm_q8_0_store_m256_rdna4` | 10439 | 4 | 4 | 68102 |
| `g_gemm_q8_0_swiglu` | 10881 | 1 | 1 | 68224 |
| `g_gemm_q8_0_swiglu_rdna4` | 11102 | 1 | 1 | 68228 |
| `g_gemm_q8_0_swiglu_m128` | 11329 | 1 | 1 | 68215 |
| `g_gemm_q8_0_swiglu_m128_rdna4` | 11711 | 1 | 1 | 68219 |
| `g_gemm_q8_0_swiglu_m256` | 12099 | 1 | 1 | 68206 |
| `g_gemm_q8_0_swiglu_m256_rdna4` | 12518 | 1 | 1 | 68210 |
| `g_quant_q8` | 12940 | 16 | 16 | 86907 |
| `g_mv_q8_0_k2304_q8_r1` | 13002 | 480 | 480 | 68773 |
| `g_mv_q8_0_k2304_t4_q8_r1` | 13199 | 480 | 480 | 68776 |
| `g_mv_q8_0_k2304_q8` | 13511 | 15 | 15 | 106212 |
| `g_mv_q8_0_k2304_t4_q8` | 13708 | 15 | 15 | 106219 |
| `g_mv_q8_0_k2304_t8_q8` | 14020 | 223 | 223 | 68851 |
| `g_mv_q8_0_k2304_t16_q8` | 14487 | 223 | 223 | 68853 |
| `g_mv_q8_0_k2304_swiglu_t8_q8_r8` | 15265 | 3 | 3 | 106695 |
| `g_mv_q8_0_k2304_swiglu_q8` | 15937 | 3 | 3 | 106709 |
| `g_mv_q8_0_k2304_swiglu_t4_q8` | 16188 | 3 | 3 | 106716 |
| `g_mv_q8_0_k2304_swiglu_t8_q8` | 16622 | 3 | 3 | 106719 |
| `g_mv_q8_0_k2304_swiglu_t16_q8` | 17294 | 3 | 3 | 106721 |
| `g_mv_q8_0_k2304_pair_t8_q8` | 18451 | 136 | 136 | 68783 |
| `g_mv_q8_0_k2304_pair_t16_q8` | 19124 | 136 | 136 | 68785 |
| `g_mv_q8_0_k3072_q8_r1` | 20282 | 99 | 99 | 68924 |
| `g_mv_q8_0_k3072_t4_q8_r1` | 20479 | 99 | 99 | 68931 |
| `g_mv_q8_0_k3072_t8_q8` | 20791 | 99 | 99 | 68934 |
| `g_mv_q8_0_k3072_t16_q8` | 21258 | 99 | 99 | 68936 |
| `g_mv_q8_0_k9216_q8_r2` | 22036 | 3 | 3 | 106747 |
| `g_mv_q8_0_k9216_t4_q8_r2` | 22233 | 3 | 3 | 106754 |
| `g_mv_q8_0_k9216_t8_q8_r4` | 22545 | 3 | 3 | 106733 |
| `g_mv_q8_0_k9216_t8_q8` | 23012 | 3 | 3 | 106757 |
| `g_mv_q8_0_k9216_t16_q8_r32` | 23479 | 3 | 3 | 106759 |
| `g_pmv_q8_0_k2304_t4_q8_r1_m3` | 24257 | 56 | 56 | 70294 |
| `g_pmv_q8_0_k2304_t4_q8_r1_m5` | 24891 | 40 | 40 | 68746 |
| `g_pmv_q8_0_k2304_t4_q8_r4_m2` | 25839 | 3 | 3 | 106198 |
| `g_pmv_q8_0_k2304_t8_q8_r4_m3` | 26316 | 3 | 3 | 106560 |
| `g_head_mv_q8` | 27293 | 2 | 2 | 87900 |
| `g_head_mv_t4_q8` | 27550 | 2 | 2 | 87903 |
| `g_head_mv_t8_q8` | 27992 | 2 | 2 | 87908 |
| `g_head_mv_t16_q8` | 28685 | 2 | 2 | 87910 |
| `g_row_scale_f16_live` | 30288 | 40 | 40 | 68885 |
| `g_mv_bf16_k2304_t4` | 30363 | 96 | 96 | 69010 |
| `g_mv_bf16_k4608_t4` | 30523 | 144 | 144 | 74477 |
| `g_mv_bf16_k2304_r1` | 30683 | 192 | 192 | 68988 |
| `g_mv_bf16_k2304_t4_r1` | 30792 | 192 | 192 | 68990 |
| `g_mv_bf16_k4608_r1` | 30952 | 336 | 336 | 74429 |
| `g_mv_bf16_k4608_t4_r1` | 31061 | 336 | 336 | 74431 |
| `g_token_info` | 31221 | 4 | 4 | 68699 |
| `g_embed` | 31273 | 2 | 2 | 68707 |
| `g_post_add_norm` | 31365 | 0 | 0 | - |
| `g_row_scale_f16` | 31437 | 63 | 63 | 88343 |
| `g_head_select` | 31503 | 2 | 2 | 87914 |
| `g_head_mv` | 31793 | 0 | 0 | - |
| `g_head_mv_t4` | 31942 | 0 | 0 | - |
| `g_attention_fallback_list` | 32301 | 2 | 2 | 68702 |
| `g_ink_copy_buf` | 32441 | 6 | 6 | 68711 |
| `g_ink_copy_slot` | 32469 | 18 | 18 | 68946 |
| `g_ink_slot_to_slot` | 32498 | 4 | 4 | 74388 |
| `g_ink_slot_to_buf` | 32527 | 4 | 4 | 74399 |
| `g_ink_add` | 32556 | 0 | 0 | - |
| `g_ink_mix` | 32588 | 0 | 0 | - |
| `g_ink_mix2` | 32717 | 6 | 6 | 70250 |
| `g_ink_mix3` | 32827 | 20 | 20 | 74889 |
| `g_ink_mix4` | 32991 | 16 | 16 | 77785 |
| `g_ink_mix5` | 33190 | 2 | 2 | 87882 |
| `g_ink_mix2_norm_f16` | 33424 | 11 | 11 | 88409 |
| `g_ink_mix2_norm_q8f` | 33618 | 22 | 22 | 68966 |
| `g_ink_mix2_concat_rms_f16` | 33881 | 0 | 0 | - |
| `g_ink_mix2_concat_rms` | 34070 | 0 | 0 | - |
| `g_ink_mix3_norm_f16` | 34243 | 11 | 11 | 90191 |
| `g_ink_mix3_norm_q8f` | 34472 | 22 | 22 | 70856 |
| `g_ink_mix3_concat_rms_f16` | 34770 | 12 | 12 | 93886 |
| `g_ink_mix3_concat_rms` | 34994 | 24 | 24 | 74795 |
| `g_ink_mix4_norm_f16` | 35202 | 11 | 11 | 91970 |
| `g_ink_mix4_norm_q8f` | 35466 | 22 | 22 | 72743 |
| `g_ink_mix4_concat_rms_f16` | 35799 | 12 | 12 | 96578 |
| `g_ink_mix4_concat_rms` | 36058 | 24 | 24 | 77691 |
| `g_ink_mix5_norm_f16` | 36301 | 10 | 10 | 104525 |
| `g_ink_mix5_norm_q8f` | 36600 | 20 | 20 | 86246 |
| `g_ink_mix5_concat_rms_f16` | 36968 | 0 | 0 | - |
| `g_ink_mix5_concat_rms` | 37262 | 0 | 0 | - |
| `g_ink_rms_norm_plane_q8` | 37540 | 0 | 0 | - |
| `g_ink_rms_norm_plane_f16` | 37615 | 109 | 109 | 88183 |
| `g_ink_concat_rms_f16` | 37735 | 72 | 72 | 93542 |
| `g_ink_concat_rms` | 37843 | 144 | 144 | 74468 |
| `g_ink_ctrl_apply` | 37899 | 192 | 192 | 74505 |
| `g_ink_ctrl_apply_pre` | 37959 | 192 | 192 | 74435 |
| `g_ink_rms_norm_plane` | 38457 | 2 | 2 | 87886 |
| `g_ink_rms_norm_plane_q8f` | 38502 | 218 | 218 | 68724 |
| `g_ink_bf16_proj` | 38685 | 128 | 128 | 68863 |
| `g_ink_bf16_proj_pre` | 38731 | 128 | 128 | 68861 |
| `g_ink_moe_topk` | 39001 | 144 | 144 | 69018 |
| `g_ink_sconv_stat_c1024` | 39072 | 0 | 0 | - |
| `g_ink_sconv_add_stat_c1024` | 39254 | 0 | 0 | - |
| `g_ink_sconv_commit_c1024` | 39439 | 96 | 96 | 68871 |
| `g_ink_sconv_commit_cap_c1024` | 39541 | 96 | 96 | 88332 |
| `g_ink_sconv_dyn_c1024` | 39673 | 32 | 32 | 70458 |
| `g_ink_sconv_stat_c2304` | 39834 | 0 | 0 | - |
| `g_ink_sconv_add_stat_c2304` | 40016 | 0 | 0 | - |
| `g_ink_sconv_commit_c2304` | 40201 | 96 | 96 | 68954 |
| `g_ink_sconv_commit_cap_c2304` | 40303 | 96 | 96 | 88399 |
| `g_ink_sconv_span_c1024` | 40435 | 0 | 0 | - |
| `g_ink_sconv_spancap_c1024` | 40522 | 0 | 0 | - |
| `g_ink_sconv_span_add_c1024` | 40637 | 0 | 0 | - |
| `g_ink_sconv_spancap_add_c1024` | 40726 | 0 | 0 | - |
| `g_ink_sconv_span_c2304` | 40843 | 8 | 8 | 68957 |
| `g_ink_sconv_spancap_c2304` | 40930 | 8 | 8 | 88402 |
| `g_ink_sconv_span_add_c2304` | 41045 | 40 | 40 | 69262 |
| `g_ink_sconv_spancap_add_c2304` | 41134 | 40 | 40 | 88691 |
| `g_ink_sconv_span_kv_prep_swa_ring` | 41251 | 40 | 40 | 68898 |
| `g_ink_sconv_spancap_kv_prep_swa_ring` | 41447 | 40 | 40 | 88351 |
| `g_ink_moe_combine_sconv_span_add_c2304` | 41676 | 48 | 48 | 69025 |
| `g_ink_moe_combine_sconv_spancap_add_c2304` | 41790 | 48 | 48 | 88466 |
| `g_ink_sconv1_stat_c1024` | 41932 | 0 | 0 | - |
| `g_ink_sconv1_dyn_c1024` | 42004 | 0 | 0 | - |
| `g_ink_sconv1_stat_c2304` | 42084 | 16 | 16 | 68949 |
| `g_ink_sconv1_stat_add_c2304` | 42156 | 80 | 80 | 69254 |
| `g_ink_sconv1_swa_kv_prep_store` | 42231 | 80 | 80 | 68896 |
| `g_ink_sconv1_dyn_kv_prep_store` | 42404 | 16 | 16 | 70449 |
| `g_ink_sconv_replay_all` | 42667 | 1 | 1 | 106126 |
| `g_ink_swa_fork_copy_all` | 42810 | 2 | 2 | 68700 |
| `g_ink_kv_prep_store_swa_ring` | 42879 | 0 | 0 | - |
| `g_ink_kv_prep_store_swa_cur` | 42951 | 0 | 0 | - |
| `g_ink_swa_commit` | 43005 | 80 | 80 | 68881 |
| `g_ink_attn_split_swa` | 43064 | 80 | 80 | 68902 |
| `g_ink_moe_gu_nvfp4_w1_k2304_r4` | 43191 | 0 | 0 | - |
| `g_ink_moe_gu_nvfp4_w1_q8o_k2304_r4` | 43661 | 88 | 88 | 69020 |
| `g_ink_moe_dn_nvfp4_w1_k1152_r4` | 44166 | 88 | 88 | 69021 |
| `g_ink_qr_prep` | 44396 | 152 | 152 | 68893 |
| `g_ink_kv_prep_store` | 44485 | 16 | 16 | 70466 |
| `g_ink_attn_split` | 44632 | 0 | 0 | - |
| `g_ink_attn_combine` | 44867 | 96 | 96 | 68909 |
| `g_ink_attn_direct` | 45009 | 0 | 0 | - |
| `g_ink_attn_split_span` | 45147 | 0 | 0 | - |
| `g_ink_attn_split_span_q1` | 45640 | 32 | 32 | 70479 |
| `g_ink_attn_split_span_q2` | 46453 | 16 | 16 | 70482 |
| `g_ink_attn_split_span_q4` | 47663 | 16 | 16 | 70484 |
| `g_ink_attn_split_swa_span` | 49780 | 80 | 80 | 68904 |
| `g_ink_mix2_q4` | 50145 | 48 | 48 | 74408 |
| `g_ink_sconv_kv_swa_tiled` | 50381 | 80 | 80 | 68870 |
| `g_ink_sconv_stat_c2304_tiled` | 50606 | 16 | 16 | 68953 |
| `g_ink_sconv_add_stat_c2304_tiled` | 50807 | 80 | 80 | 69258 |
| `g_ink_moe_combine_sconv_add_tiled` | 51011 | 96 | 96 | 69003 |
| `g_ink_ctrl_apply_norm_f16_pre` | 51393 | 0 | 0 | - |
| `g_ink_mix3_q3` | 52543 | 6 | 6 | 72141 |
| `g_ink_mix4_q3` | 52822 | 6 | 6 | 74028 |
| `g_ink_mix5_q3` | 53166 | 2 | 2 | 87528 |
| `g_ink_far_zero` | 53575 | 16 | 16 | 70470 |
| `g_ink_attention_flash2_partial` | 53599 | 16 | 16 | 70473 |
| `g16_ink_attn_split_listed` | 56025 | 16 | 16 | 70474 |
| `g16_ink_attn_combine_listed` | 56187 | 96 | 96 | 68879 |
| `g_ink_attention_flash2_partial_swa` | 56274 | 80 | 80 | 68876 |
| `g16_ink_attn_split_listed_swa` | 58677 | 80 | 80 | 68877 |
| `g_logits_export` | 58836 | 1 | 1 | 87919 |
| `g_spec_rows` | 58903 | 1 | 1 | 106098 |
| `g_spec_accept` | 58975 | 1 | 1 | 106123 |
| `g_spec_rmsnorm` | 59128 | 0 | 0 | - |
| `g_head_select_g` | 59176 | 0 | 0 | - |
| `g_dfl_tap` | 59243 | 8 | 8 | 70248 |
| `g_dsp_fuse_norm` | 59268 | 3 | 3 | 106188 |
| `g_dsp_fuse_norm_q8` | 59351 | 3 | 3 | 106191 |
| `g_dsp_save_frnn` | 59461 | 1 | 1 | 106181 |
| `g_dsp_kv_store_paged` | 59570 | 1 | 1 | 106338 |
| `g_dsp_kv_store_swa` | 59699 | 2 | 2 | 106260 |
| `g_dsp_prepare` | 59828 | 1 | 1 | 106538 |
| `g_dsp_embed` | 59930 | 1 | 1 | 106543 |
| `g_dsp_embed_q8` | 60027 | 1 | 1 | 106546 |
| `g_dsp_qk_rope` | 60151 | 3 | 3 | 106650 |
| `g_dsp_attn_split_swa` | 60322 | 2 | 2 | 106652 |
| `g_dsp_attn_split_full` | 60546 | 0 | 0 | - |
| `g_dsp_attn_split_full_v2` | 60768 | 1 | 1 | 106875 |
| `g_dsp_attn_combine_full` | 62600 | 1 | 1 | 106876 |
| `g_dsp_attn_combine` | 62663 | 2 | 2 | 106653 |
| `g_dsp_add_norm` | 62726 | 6 | 6 | 106689 |
| `g_dsp_add_norm_q8` | 62775 | 5 | 5 | 106692 |
| `g_dsp_zero_state` | 62851 | 0 | 0 | - |
| `g_dsp_markov_joint` | 62868 | 0 | 0 | - |
| `g_dsp_markov_state` | 62982 | 0 | 0 | - |
| `g_dsp_markov_out` | 63020 | 0 | 0 | - |
| `g_dsp_step_commit` | 63072 | 0 | 0 | - |
| `g_dsp_markov_static` | 63116 | 1 | 1 | 107219 |
| `g_dsp_markov_dyn` | 63320 | 2 | 2 | 107225 |
| `g_dsp_markov_out_q8` | 63396 | 2 | 2 | 107226 |
| `g_dsp_head_mv_q8_p4s` | 63535 | 1 | 1 | 107231 |
| `g_dsp_head_select_commit` | 64687 | 1 | 1 | 107232 |
| `g_prep_q8_0g_q4_0s` | 64774 | 1 | 1 | 64869 |
| `g_moe_route` | 64931 | 0 | 0 | - |
| `g_moe_route_tr` | 65066 | 0 | 0 | - |
| `g_moe_route_tr_live` | 65529 | 0 | 0 | - |
| `g_moe_wscale` | 66032 | 0 | 0 | - |
| `g_moe_bucket` | 66065 | 0 | 0 | - |
| `g_moe_bucket_split` | 66189 | 0 | 0 | - |
| `g_moe_bucket_split3` | 66381 | 0 | 0 | - |
| `g_moe_bucket_split128i` | 66604 | 96 | 96 | 68994 |
| `g_moe_bucket_split256` | 66800 | 0 | 0 | - |
| `g_row_scale_f16_tiles` | 67023 | 0 | 0 | - |
| `g_moe_combine` | 67100 | 0 | 0 | - |
| `g_moe_combine_sorted` | 67153 | 0 | 0 | - |
| `g_moe_combine_sorted_f16` | 67268 | 0 | 0 | - |
| `g_moe_dn_nvfp4_q8_k1152_r2` | 67407 | 0 | 0 | - |
| `g_moe_dn_q8_0_q8_k1152_r2` | 67546 | 8 | 8 | 86908 |
| `g_moe_gu_nvfp4_fused_sc_q8_k2304_r2` | 67682 | 0 | 0 | - |
| `g_moe_gu_q8_0_fused_q8_k2304_r2` | 67894 | 8 | 8 | 86906 |
| `g_ink_copy_buf_lv` | 107237 | 3 | 3 | 68709 |
| `g_ink_rms_norm_plane_f16_lv` | 107272 | 109 | 109 | 68722 |
| `g_ink_qr_prep_lv` | 107409 | 96 | 96 | 68869 |
| `g_row_scale_f16_live_lv` | 107504 | 48 | 48 | 68883 |
| `g_ink_attn_combine_lv` | 107596 | 48 | 48 | 68907 |
| `g_ink_copy_slot_lv` | 107743 | 9 | 9 | 68944 |
| `g_ink_mix2_norm_f16_lv` | 107779 | 11 | 11 | 68964 |
| `g_ink_moe_topk_lv` | 107991 | 96 | 96 | 68993 |
| `g_ink_kv_prep_store_lv` | 108068 | 8 | 8 | 70464 |
| `g_ink_mix3_norm_f16_lv` | 108220 | 11 | 11 | 70854 |
| `g_ink_mix3_q3_lv` | 108467 | 3 | 3 | 72139 |
| `g_ink_mix4_norm_f16_lv` | 108752 | 11 | 11 | 72741 |
| `g_ink_mix4_q3_lv` | 109034 | 3 | 3 | 74026 |
| `g_ink_slot_to_slot_lv` | 109384 | 2 | 2 | 74386 |
| `g_ink_slot_to_buf_lv` | 109420 | 2 | 2 | 74397 |
| `g_ink_mix2_q4_lv` | 109456 | 24 | 24 | 74406 |
| `g_ink_concat_rms_f16_lv` | 109698 | 72 | 72 | 74421 |
| `g_ink_ctrl_apply_lv` | 109824 | 72 | 72 | 74503 |
| `g_ink_mix3_concat_rms_f16_lv` | 109890 | 12 | 12 | 74793 |
| `g_ink_mix4_concat_rms_f16_lv` | 110132 | 12 | 12 | 77689 |
| `g_ink_mix5_norm_f16_lv` | 110409 | 10 | 10 | 86244 |
| `g_ink_mix5_q3_lv` | 110726 | 1 | 1 | 87526 |
| `g_ink_rms_norm_plane_lv` | 111141 | 1 | 1 | 87884 |
| `g_prep_f32e_bf16c` | 111194 | 1 | 1 | 111232 |
