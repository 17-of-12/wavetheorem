---
status: reference
owner: engine
---

# Deployed kernel index — [gpu-host] live program (sha256 `113c95b7adade76d30b68366caa995cc6cb3f1c80c0caeb0553ffc9cc4238224`)

> **Scope (added 2026-12-07): this doc indexes [gpu-host]'s program only.** The structure is
> one index per host + program: the APU ([strix-host]) runs a different program, arm B
> `c8ab834b…` (docs/34 row 17, deployed 2026-12-07 10:51 UTC), and has its own index:
> **`docs/51-DEPLOYED-KERNEL-INDEX-APU.md`** (248 defs / 199 launched / 9,093 launch sites,
> vs this doc's 164 / 157 / 8,239). Do not merge tables across hosts: this table's
> `launches` column is a live denominator parsed by `docs/43` §7.1's awk and by
> `scripts/refusal-census.py --docs20`, and line numbers here are invalid for the APU
> program.

Regenerated 2026-11-28 from `inkling/tmp/reproduce/live/llm.loom` (local copy, sha256-verified
against [gpu-host]'s `/opt/loom/Inkling-2-Mini-fp8kv/program/llm.loom` the same day). The deployed
program is `113c95b7…` (normquant, since 2026-11-28 12:47 UTC). **Deployment history and every
deployment hash: `docs/34-DEPLOYMENT-LEDGER.md`** — the only place a deployment hash is written
down. Verify the live hash before trusting anything in this file:

```bash
ssh -o BatchMode=yes [user]@[ip] 'sha256sum /opt/loom/Inkling-2-Mini-fp8kv/program/llm.loom'
```

Line numbers below are valid **for this program only**. Regenerate, do not hand-edit:

```bash
scripts/kernel-index.sh [project-home]/projects/inkling/tmp/reproduce/live/llm.loom   # re-verify that copy's sha256 first
scripts/kernel-index.sh PROGRAM.loom 'attn'      # filter by name
```

"launches" counts `kernel.launch @name` sites; "refs" counts every `@name` reference including
`template.apply` and forward references. The previous index (generated for `9a074ca9…`, SWA s32)
is superseded; kernels absent or new relative to it reflect the deployment since
(normquant: 304 norm+quant pairs fused into `g_ink_rms_norm_q8`).

| kernel | def line | launches | refs | first ref |
|---|---:|---:|---:|---:|
| `g_quant_q8` | 708 | 114 | 114 | 51303 |
| `g_mv_q8_0_k2304_q8_r1` | 768 | 480 | 480 | 51112 |
| `g_mv_q8_0_k2304_t4_q8_r1` | 965 | 480 | 480 | 51115 |
| `g_mv_q8_0_k2304_q8` | 1277 | 15 | 15 | 81692 |
| `g_mv_q8_0_k2304_t4_q8` | 1474 | 15 | 15 | 81699 |
| `g_mv_q8_0_k2304_t8_q8` | 1786 | 223 | 223 | 51190 |
| `g_mv_q8_0_k2304_t16_q8` | 2253 | 223 | 223 | 51192 |
| `g_mv_q8_0_k2304_swiglu_q8` | 3031 | 3 | 3 | 82154 |
| `g_mv_q8_0_k2304_swiglu_t4_q8` | 3282 | 3 | 3 | 82161 |
| `g_mv_q8_0_k2304_swiglu_t8_q8` | 3716 | 3 | 3 | 82164 |
| `g_mv_q8_0_k2304_swiglu_t16_q8` | 4388 | 3 | 3 | 82166 |
| `g_mv_q8_0_k2304_pair_t8_q8` | 5545 | 136 | 136 | 51122 |
| `g_mv_q8_0_k2304_pair_t16_q8` | 6218 | 136 | 136 | 51124 |
| `g_mv_q8_0_k3072_q8_r1` | 7376 | 99 | 99 | 51243 |
| `g_mv_q8_0_k3072_t4_q8_r1` | 7573 | 99 | 99 | 51250 |
| `g_mv_q8_0_k3072_t8_q8` | 7885 | 99 | 99 | 51253 |
| `g_mv_q8_0_k3072_t16_q8` | 8352 | 99 | 99 | 51255 |
| `g_mv_q8_0_k9216_q8_r2` | 9130 | 3 | 3 | 82188 |
| `g_mv_q8_0_k9216_t4_q8_r2` | 9327 | 3 | 3 | 82195 |
| `g_mv_q8_0_k9216_t8_q8` | 9639 | 3 | 3 | 82198 |
| `g_mv_q8_0_k9216_t16_q8_r32` | 10106 | 3 | 3 | 82200 |
| `g_head_mv_q8` | 10884 | 0 | 0 | - |
| `g_head_mv_t4_q8` | 11139 | 0 | 0 | - |
| `g_head_mv_t8_q8` | 11581 | 0 | 0 | - |
| `g_head_mv_t16_q8` | 12274 | 0 | 0 | - |
| `g_head_mv_q8_p40` | 13874 | 3 | 3 | 66571 |
| `g_head_mv_t4_q8_p40` | 14131 | 3 | 3 | 66574 |
| `g_head_mv_t8_q8_p40` | 14581 | 3 | 3 | 66579 |
| `g_head_mv_t16_q8_p40` | 15290 | 3 | 3 | 66581 |
| `g_mv_f32_k2304_r1` | 16932 | 96 | 96 | 51297 |
| `g_mv_f32_k2304_t4_r1` | 17041 | 96 | 96 | 51299 |
| `g_mv_f32_k4608_r1` | 17201 | 192 | 192 | 55768 |
| `g_mv_f32_k4608_t4_r1` | 17310 | 192 | 192 | 55770 |
| `g_token_info` | 17470 | 4 | 4 | 51047 |
| `g_embed` | 17522 | 2 | 2 | 51055 |
| `g_row_scale_f16` | 17589 | 159 | 159 | 66974 |
| `g_head_select` | 17655 | 3 | 3 | 66585 |
| `g_attention_fallback_list` | 17876 | 2 | 2 | 51050 |
| `g_ink_copy_buf` | 18079 | 6 | 6 | 51059 |
| `g_ink_copy_slot` | 18107 | 18 | 18 | 51264 |
| `g_ink_slot_to_slot` | 18136 | 4 | 4 | 55736 |
| `g_ink_slot_to_buf` | 18165 | 4 | 4 | 55746 |
| `g_ink_add` | 18194 | 88 | 88 | 67070 |
| `g_ink_mix2` | 18227 | 124 | 124 | 51274 |
| `g_ink_mix3` | 18331 | 72 | 72 | 52834 |
| `g_ink_mix4` | 18489 | 68 | 68 | 54387 |
| `g_ink_mix5` | 18682 | 24 | 24 | 65220 |
| `g_ink_rms_norm_plane_f16` | 18912 | 152 | 152 | 66833 |
| `g_ink_concat_rms` | 19032 | 192 | 192 | 55759 |
| `g_ink_ctrl_apply` | 19088 | 192 | 192 | 55776 |
| `g_ink_ctrl_apply_pre` | 19144 | 192 | 192 | 55774 |
| `g_ink_rms_norm_q8` | 19218 | 304 | 304 | 51072 |
| `g_ink_rms_norm_plane` | 19315 | 2 | 2 | 66557 |
| `g_ink_bf16_proj` | 19360 | 128 | 128 | 51197 |
| `g_ink_moe_topk` | 19427 | 96 | 96 | 51301 |
| `g_ink_sconv_stat_c1024` | 19498 | 240 | 240 | 51205 |
| `g_ink_sconv_commit_c1024` | 19646 | 80 | 80 | 51206 |
| `g_ink_sconv_commit_cap_c1024` | 19748 | 176 | 176 | 66965 |
| `g_ink_sconv_dyn_c1024` | 19880 | 16 | 16 | 68233 |
| `g_ink_sconv_stat_c2304` | 20041 | 104 | 104 | 51269 |
| `g_ink_sconv_commit_c2304` | 20189 | 96 | 96 | 51270 |
| `g_ink_sconv_commit_cap_c2304` | 20291 | 96 | 96 | 67028 |
| `g_ink_sconv1_stat_c2304` | 20425 | 16 | 16 | 51267 |
| `g_ink_sconv1_stat_add_c2304` | 20497 | 176 | 176 | 51308 |
| `g_ink_sconv1_swa_kv_prep_store` | 20572 | 80 | 80 | 51218 |
| `g_ink_sconv1_dyn_kv_prep_store` | 20745 | 16 | 16 | 52508 |
| `g_ink_sconv_replay_all` | 20932 | 1 | 1 | 81613 |
| `g_ink_swa_fork_copy_all` | 21075 | 2 | 2 | 51048 |
| `g_ink_kv_prep_store_swa_ring` | 21144 | 40 | 40 | 66983 |
| `g_ink_kv_prep_store_swa_cur` | 21216 | 40 | 40 | 66968 |
| `g_ink_swa_commit` | 21270 | 80 | 80 | 51214 |
| `g_ink_sconvt_swa_kv_prep_store` | 21331 | 40 | 40 | 51220 |
| `g_ink_sconv_commit_kv_c1024` | 21629 | 48 | 48 | 51221 |
| `g_ink_sconvt_dyn_kv_prep_store` | 21818 | 8 | 8 | 52510 |
| `g_ink_sconvt_stat_add_c2304` | 22133 | 88 | 88 | 51313 |
| `g_ink_sconvt_stat_add_c2304_lv` | 22287 | 88 | 88 | 51311 |
| `g_ink_attn_split_swa` | 22434 | 80 | 80 | 51224 |
| `g_ink_moe_gu_nvfp4_w1_k2304_r4` | 22561 | 88 | 88 | 51302 |
| `g_ink_moe_dn_nvfp4_w1_k1152_r4` | 23030 | 88 | 88 | 51304 |
| `g_ink_qr_prep` | 23259 | 96 | 96 | 51201 |
| `g_ink_kv_prep_store` | 23348 | 8 | 8 | 68237 |
| `g_ink_attn_split` | 23419 | 16 | 16 | 52521 |
| `g_ink_attn_combine` | 23615 | 0 | 0 | - |
| `g_ink_attn_combine_l1` | 23757 | 96 | 96 | 51228 |
| `g_ink_attn_combine_l1_merge` | 23870 | 96 | 96 | 51229 |
| `g_ink_attn_split_span` | 23987 | 16 | 16 | 52527 |
| `g_ink_attn_split_span_l1` | 24441 | 16 | 16 | 52525 |
| `g_ink_attn_split_swa_span` | 24743 | 80 | 80 | 51226 |
| `g_ink_attention_flash2_ts2` | 25109 | 1 | 1 | 42222 |
| `g_ink_attention_flash2_ts2_rdna4` | 26152 | 1 | 1 | 42226 |
| `g_ink_attention_flash2_partial` | 27166 | 1 | 1 | 42231 |
| `g_ink_attention_flash2_partial_rdna4` | 29403 | 1 | 1 | 42235 |
| `g16_ink_attn_split_listed` | 31573 | 16 | 16 | 52516 |
| `g16_ink_attn_combine_listed` | 31713 | 96 | 96 | 51213 |
| `g_ink_attention_flash2_swa` | 31800 | 1 | 1 | 42240 |
| `g_ink_attention_flash2_swa_rdna4` | 33678 | 1 | 1 | 42244 |
| `g_ink_attention_flash2_partial_swa` | 35487 | 1 | 1 | 42249 |
| `g_ink_attention_flash2_partial_swa_rdna4` | 37797 | 1 | 1 | 42253 |
| `g16_ink_attn_split_listed_swa` | 40040 | 80 | 80 | 51212 |
| `g_logits_export` | 40199 | 1 | 1 | 66590 |
| `g_spec_rows` | 40266 | 1 | 1 | 81585 |
| `g_spec_accept` | 40338 | 1 | 1 | 81610 |
| `g_dfl_tap` | 40491 | 8 | 8 | 52334 |
| `g_dsp_fuse_norm` | 40516 | 3 | 3 | 81674 |
| `g_dsp_save_frnn` | 40599 | 1 | 1 | 81668 |
| `g_dsp_kv_store_paged` | 40708 | 1 | 1 | 81809 |
| `g_dsp_kv_store_swa` | 40837 | 2 | 2 | 81739 |
| `g_dsp_prepare` | 40966 | 1 | 1 | 81992 |
| `g_dsp_embed` | 41055 | 1 | 1 | 81994 |
| `g_dsp_qk_rope` | 41152 | 3 | 3 | 82098 |
| `g_dsp_attn_split_swa` | 41323 | 2 | 2 | 82100 |
| `g_dsp_attn_split_full` | 41547 | 1 | 1 | 82311 |
| `g_dsp_attn_combine` | 41769 | 3 | 3 | 82101 |
| `g_dsp_add_norm` | 41832 | 6 | 6 | 82136 |
| `g_dsp_zero_state` | 41881 | 1 | 1 | 82635 |
| `g_dsp_markov_joint` | 41898 | 1 | 1 | 82637 |
| `g_dsp_markov_state` | 42012 | 1 | 1 | 82638 |
| `g_dsp_markov_out` | 42050 | 1 | 1 | 82639 |
| `g_dsp_step_commit` | 42102 | 1 | 1 | 82664 |
| `g_prep_q8_0_q4_0` | 42151 | 1 | 1 | 42261 |
| `g_moe_route_tr_live` | 42268 | 96 | 96 | 51288 |
| `g_moe_wscale` | 42770 | 44 | 44 | 67047 |
| `g_moe_bucket` | 42803 | 96 | 96 | 51290 |
| `g_row_scale_f16_tiles` | 42927 | 96 | 96 | 51292 |
| `g_moe_combine` | 43011 | 96 | 96 | 51305 |
| `g_moe_combine_sorted` | 43064 | 48 | 48 | 67052 |
| `g_moe_gdn_nvfp4_k1152` | 43179 | 1 | 1 | 50539 |
| `g_moe_gdn_nvfp4_k1152_rdna4` | 43437 | 1 | 1 | 50543 |
| `g_moe_dn_q8_0_q8_k1152_r4` | 43700 | 8 | 8 | 65753 |
| `g_moe_gdn_q8_0_k1152` | 43835 | 1 | 1 | 50566 |
| `g_moe_gdn_q8_0_k1152_rdna4` | 44048 | 1 | 1 | 50570 |
| `g_moe_ggu_nvfp4_fused_sc_k2304` | 44266 | 1 | 1 | 50530 |
| `g_moe_ggu_nvfp4_fused_sc_k2304_rdna4` | 44704 | 1 | 1 | 50534 |
| `g_moe_gu_q8_0_fused_q8_k2304_r4` | 45149 | 8 | 8 | 65751 |
| `g_moe_ggu_q8_0_fused_k2304` | 45350 | 1 | 1 | 50557 |
| `g_moe_ggu_q8_0_fused_k2304_rdna4` | 45691 | 1 | 1 | 50561 |
| `g_gemm_f32_store` | 46040 | 1 | 1 | 50548 |
| `g_gemm_f32_store_rdna4` | 46203 | 1 | 1 | 50552 |
| `g_gemm_q8_0_store` | 46372 | 4 | 4 | 50467 |
| `g_gemm_q8_0_store_rdna4` | 46544 | 4 | 4 | 50471 |
| `g_gemm_q8_0_store_m128` | 46720 | 4 | 4 | 50458 |
| `g_gemm_q8_0_store_m128_rdna4` | 47112 | 4 | 4 | 50462 |
| `g_gemm_q8_0_store_m256` | 47508 | 4 | 4 | 50449 |
| `g_gemm_q8_0_store_m256_rdna4` | 47946 | 4 | 4 | 50453 |
| `g_gemm_q8_0_swiglu` | 48388 | 1 | 1 | 50593 |
| `g_gemm_q8_0_swiglu_rdna4` | 48609 | 1 | 1 | 50597 |
| `g_gemm_q8_0_swiglu_m128` | 48836 | 1 | 1 | 50584 |
| `g_gemm_q8_0_swiglu_m128_rdna4` | 49218 | 1 | 1 | 50588 |
| `g_gemm_q8_0_swiglu_m256` | 49606 | 1 | 1 | 50575 |
| `g_gemm_q8_0_swiglu_m256_rdna4` | 50025 | 1 | 1 | 50579 |
| `g_ink_copy_buf_lv` | 82669 | 3 | 3 | 51057 |
| `g_ink_rms_norm_plane_f16_lv` | 82704 | 152 | 152 | 51070 |
| `g_ink_qr_prep_lv` | 82841 | 48 | 48 | 51199 |
| `g_ink_kv_prep_store_swa_cur_lv` | 82936 | 40 | 40 | 51209 |
| `g_row_scale_f16_live_lv` | 82996 | 144 | 144 | 51215 |
| `g_ink_copy_slot_lv` | 83088 | 9 | 9 | 51262 |
| `g_moe_wscale_lv` | 83124 | 44 | 44 | 51289 |
| `g_moe_combine_sorted_lv` | 83163 | 48 | 48 | 51294 |
| `g_ink_add_lv` | 83284 | 0 | 0 | - |
| `g_ink_kv_prep_store_lv` | 83322 | 0 | 0 | - |
| `g_ink_slot_to_slot_lv` | 83398 | 2 | 2 | 55734 |
| `g_ink_slot_to_buf_lv` | 83434 | 2 | 2 | 55744 |
| `g_ink_concat_rms_lv` | 83470 | 96 | 96 | 55757 |
| `g_ink_rms_norm_plane_lv` | 83533 | 1 | 1 | 66555 |
