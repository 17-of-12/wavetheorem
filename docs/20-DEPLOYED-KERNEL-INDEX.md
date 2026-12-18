---
status: reference
owner: engine
---

# Deployed kernel index — [gpu-host] live program (sha256 `534f6e7353c0544fc96d3b1200fc232909f9dd7820dfca15aacb51800d251bbb`)

> **Scope (added 2026-12-07): this doc indexes [gpu-host]'s program only.** The structure is
> one index per host + program: the APU ([strix-host]) runs a different program, arm B
> `c8ab834b…` (docs/34 row 17, deployed 2026-12-07 10:51 UTC; since promoted to
> `bad80905…`, row 19), and has its own index:
> **`docs/51-DEPLOYED-KERNEL-INDEX-APU.md`** (248 defs / 199 launched / 9,093 launch sites,
> vs this doc's 166 / 155 / 7,863). Do not merge tables across hosts: this table's
> `launches` column is a live denominator parsed by `docs/43` §7.1's awk and by
> `scripts/refusal-census.py --docs20`, and line numbers here are invalid for the APU
> program.

Regenerated 2026-12-15 from the deployed program `534f6e73…` (gemv group fusion + FK1-lite +
FK3-sound on `113c95b7…`, docs/34 row 20, deployed 2026-12-15 20:47 UTC), via
`scripts/kernel-index.sh` on the sha-verified installed copy
(`loom-optimized:tools/c2/refbase-20261215/w8a-combined/build/[gpu-host]-deployed.w8a-combined.loom`,
sha256 `534f6e7353c0544fc96d3b1200fc232909f9dd7820dfca15aacb51800d251bbb` = [gpu-host]'s
`/opt/loom/Inkling-2-Mini-fp8kv/program/llm.loom`, re-read the same day). **Deployment history
and every deployment hash: `docs/34-DEPLOYMENT-LEDGER.md`** — the only place a deployment hash
is written down. Verify the live hash before trusting anything in this file:

```bash
ssh -o BatchMode=yes [user]@[ip] 'sha256sum /opt/loom/Inkling-2-Mini-fp8kv/program/llm.loom'
```

Line numbers below are valid **for this program only**. Regenerate, do not hand-edit:

```bash
scripts/kernel-index.sh PROGRAM.loom            # PROGRAM = the deployed llm.loom (sha-check first)
scripts/kernel-index.sh PROGRAM.loom 'attn'     # filter by name
```

"launches" counts `kernel.launch @name` sites; "refs" counts every `@name` reference including
`template.apply` and forward references. The previous index (generated for `113c95b7…`,
normquant) is superseded; kernels absent or new relative to it reflect the row-20 deployment
(gemv group fusion + FK1-lite + FK3-sound: 8,239 -> 7,863 launch sites, 164 -> 166 defs).

| kernel | def line | launches | refs | first ref |
|---|---:|---:|---:|---:|
| `g_quant_q8` | 708 | 114 | 114 | 51928 |
| `g_mv_q8_0_k2304_q8_r1` | 768 | 480 | 480 | 51727 |
| `g_mv_q8_0_k2304_t4_q8_r1` | 965 | 240 | 240 | 67989 |
| `g_mv_q8_0_k2304_q8` | 1277 | 15 | 15 | 82811 |
| `g_mv_q8_0_k2304_t4_q8` | 1474 | 15 | 15 | 82818 |
| `g_mv_q8_0_k2304_t8_q8` | 1786 | 223 | 223 | 51806 |
| `g_mv_q8_0_k2304_t16_q8` | 2253 | 223 | 223 | 51808 |
| `g_mv_q8_0_k2304_swiglu_q8` | 3031 | 3 | 3 | 83273 |
| `g_mv_q8_0_k2304_swiglu_t4_q8` | 3282 | 3 | 3 | 83280 |
| `g_mv_q8_0_k2304_swiglu_t8_q8` | 3716 | 3 | 3 | 83283 |
| `g_mv_q8_0_k2304_swiglu_t16_q8` | 4388 | 3 | 3 | 83285 |
| `g_mv_q8_0_k2304_pair_t8_q8` | 5545 | 136 | 136 | 51737 |
| `g_mv_q8_0_k2304_pair_t16_q8` | 6218 | 136 | 136 | 51739 |
| `g_mv_q8_0_k3072_q8_r1` | 7376 | 99 | 99 | 51868 |
| `g_mv_q8_0_k3072_t4_q8_r1` | 7573 | 99 | 99 | 51875 |
| `g_mv_q8_0_k3072_t8_q8` | 7885 | 99 | 99 | 51878 |
| `g_mv_q8_0_k3072_t16_q8` | 8352 | 99 | 99 | 51880 |
| `g_mv_q8_0_k9216_q8_r2` | 9130 | 3 | 3 | 83307 |
| `g_mv_q8_0_k9216_t4_q8_r2` | 9327 | 3 | 3 | 83314 |
| `g_mv_q8_0_k9216_t8_q8` | 9639 | 3 | 3 | 83317 |
| `g_mv_q8_0_k9216_t16_q8_r32` | 10106 | 3 | 3 | 83319 |
| `g_head_mv_q8` | 10884 | 0 | 0 | - |
| `g_head_mv_t4_q8` | 11139 | 0 | 0 | - |
| `g_head_mv_t8_q8` | 11581 | 0 | 0 | - |
| `g_head_mv_t16_q8` | 12274 | 0 | 0 | - |
| `g_head_mv_q8_p40` | 13874 | 3 | 3 | 67682 |
| `g_head_mv_t4_q8_p40` | 14131 | 3 | 3 | 67685 |
| `g_head_mv_t8_q8_p40` | 14581 | 3 | 3 | 67690 |
| `g_head_mv_t16_q8_p40` | 15290 | 3 | 3 | 67692 |
| `g_mv_f32_k2304_r1` | 16932 | 96 | 96 | 51922 |
| `g_mv_f32_k2304_t4_r1` | 17041 | 96 | 96 | 51924 |
| `g_mv_f32_k4608_r1` | 17201 | 192 | 192 | 56569 |
| `g_mv_f32_k4608_t4_r1` | 17310 | 192 | 192 | 56571 |
| `g_token_info` | 17470 | 4 | 4 | 51662 |
| `g_embed` | 17522 | 2 | 2 | 51670 |
| `g_row_scale_f16` | 17589 | 159 | 159 | 68085 |
| `g_head_select` | 17655 | 3 | 3 | 67696 |
| `g_attention_fallback_list` | 17876 | 2 | 2 | 51665 |
| `g_ink_copy_buf` | 18079 | 6 | 6 | 51674 |
| `g_ink_copy_slot` | 18107 | 18 | 18 | 51889 |
| `g_ink_slot_to_slot` | 18136 | 4 | 4 | 56537 |
| `g_ink_slot_to_buf` | 18165 | 4 | 4 | 56547 |
| `g_ink_add` | 18194 | 0 | 0 | - |
| `g_ink_mix2` | 18227 | 124 | 124 | 51899 |
| `g_ink_mix3` | 18331 | 72 | 72 | 53521 |
| `g_ink_mix4` | 18489 | 68 | 68 | 55136 |
| `g_ink_mix5` | 18682 | 24 | 24 | 66279 |
| `g_ink_rms_norm_plane_f16` | 18912 | 152 | 152 | 67944 |
| `g_ink_concat_rms` | 19032 | 192 | 192 | 56560 |
| `g_ink_ctrl_apply` | 19088 | 192 | 192 | 56577 |
| `g_ink_ctrl_apply_pre` | 19144 | 192 | 192 | 56575 |
| `g_ink_rms_norm_q8` | 19218 | 304 | 304 | 51687 |
| `g_ink_rms_norm_plane` | 19315 | 2 | 2 | 67668 |
| `g_ink_bf16_proj` | 19360 | 128 | 128 | 51821 |
| `g_ink_attngrp8_t4_q8_r1` | 19425 | 48 | 48 | 51731 |
| `g_ink_moe_topk` | 19862 | 96 | 96 | 51926 |
| `g_ink_sconv_stat_c1024` | 19933 | 160 | 160 | 51830 |
| `g_ink_sconv_commit_c1024` | 20081 | 80 | 80 | 51831 |
| `g_ink_sconv_commit_cap_c1024` | 20183 | 176 | 176 | 68076 |
| `g_ink_sconv_dyn_c1024` | 20315 | 0 | 0 | - |
| `g_ink_sconv_stat_c2304` | 20476 | 8 | 8 | 51894 |
| `g_ink_sconv_commit_c2304` | 20624 | 96 | 96 | 51895 |
| `g_ink_sconv_commit_cap_c2304` | 20726 | 96 | 96 | 68139 |
| `g_ink_sconv_stat_add_c2304_t4` | 20857 | 96 | 96 | 68138 |
| `g_ink_sconv1_stat_c2304` | 21038 | 16 | 16 | 51892 |
| `g_ink_sconv1_stat_add_c2304` | 21110 | 176 | 176 | 51933 |
| `g_ink_sconv1_swa_kv_prep_store` | 21185 | 80 | 80 | 51843 |
| `g_ink_sconv1_dyn_kv_prep_store` | 21358 | 16 | 16 | 53185 |
| `g_ink_sconv_replay_all` | 21545 | 1 | 1 | 82732 |
| `g_ink_swa_fork_copy_all` | 21688 | 2 | 2 | 51663 |
| `g_ink_kv_prep_store_swa_ring` | 21757 | 0 | 0 | - |
| `g_ink_kv_prep_store_swa_cur` | 21829 | 40 | 40 | 68079 |
| `g_ink_swa_commit` | 21883 | 80 | 80 | 51839 |
| `g_ink_sconvt_swa_kv_prep_store` | 21944 | 80 | 80 | 51845 |
| `g_ink_sconv_commit_kv_c1024` | 22242 | 48 | 48 | 51846 |
| `g_ink_sconvt_dyn_kv_prep_store` | 22431 | 16 | 16 | 53187 |
| `g_ink_sconvt_stat_add_c2304` | 22746 | 88 | 88 | 51938 |
| `g_ink_sconvt_stat_add_c2304_lv` | 22900 | 88 | 88 | 51936 |
| `g_ink_attn_split_swa` | 23047 | 80 | 80 | 51849 |
| `g_ink_moe_gu_nvfp4_w1_k2304_r4` | 23174 | 88 | 88 | 51927 |
| `g_ink_moe_dn_nvfp4_w1_k1152_r4` | 23643 | 88 | 88 | 51929 |
| `g_ink_qr_prep` | 23872 | 96 | 96 | 51826 |
| `g_ink_kv_prep_store` | 23961 | 0 | 0 | - |
| `g_ink_attn_split` | 24032 | 16 | 16 | 53198 |
| `g_ink_attn_combine` | 24228 | 0 | 0 | - |
| `g_ink_attn_combine_l1` | 24370 | 96 | 96 | 51853 |
| `g_ink_attn_combine_l1_merge` | 24483 | 96 | 96 | 51854 |
| `g_ink_attn_split_span` | 24600 | 16 | 16 | 53204 |
| `g_ink_attn_split_span_l1` | 25054 | 16 | 16 | 53202 |
| `g_ink_attn_split_swa_span` | 25356 | 80 | 80 | 51851 |
| `g_ink_attention_flash2_ts2` | 25722 | 1 | 1 | 42835 |
| `g_ink_attention_flash2_ts2_rdna4` | 26765 | 1 | 1 | 42839 |
| `g_ink_attention_flash2_partial` | 27779 | 1 | 1 | 42844 |
| `g_ink_attention_flash2_partial_rdna4` | 30016 | 1 | 1 | 42848 |
| `g16_ink_attn_split_listed` | 32186 | 16 | 16 | 53193 |
| `g16_ink_attn_combine_listed` | 32326 | 96 | 96 | 51838 |
| `g_ink_attention_flash2_swa` | 32413 | 1 | 1 | 42853 |
| `g_ink_attention_flash2_swa_rdna4` | 34291 | 1 | 1 | 42857 |
| `g_ink_attention_flash2_partial_swa` | 36100 | 1 | 1 | 42862 |
| `g_ink_attention_flash2_partial_swa_rdna4` | 38410 | 1 | 1 | 42866 |
| `g16_ink_attn_split_listed_swa` | 40653 | 80 | 80 | 51837 |
| `g_logits_export` | 40812 | 1 | 1 | 67701 |
| `g_spec_rows` | 40879 | 1 | 1 | 82704 |
| `g_spec_accept` | 40951 | 1 | 1 | 82729 |
| `g_dfl_tap` | 41104 | 8 | 8 | 52999 |
| `g_dsp_fuse_norm` | 41129 | 3 | 3 | 82793 |
| `g_dsp_save_frnn` | 41212 | 1 | 1 | 82787 |
| `g_dsp_kv_store_paged` | 41321 | 1 | 1 | 82928 |
| `g_dsp_kv_store_swa` | 41450 | 2 | 2 | 82858 |
| `g_dsp_prepare` | 41579 | 1 | 1 | 83111 |
| `g_dsp_embed` | 41668 | 1 | 1 | 83113 |
| `g_dsp_qk_rope` | 41765 | 3 | 3 | 83217 |
| `g_dsp_attn_split_swa` | 41936 | 2 | 2 | 83219 |
| `g_dsp_attn_split_full` | 42160 | 1 | 1 | 83430 |
| `g_dsp_attn_combine` | 42382 | 3 | 3 | 83220 |
| `g_dsp_add_norm` | 42445 | 6 | 6 | 83255 |
| `g_dsp_zero_state` | 42494 | 1 | 1 | 83754 |
| `g_dsp_markov_joint` | 42511 | 1 | 1 | 83756 |
| `g_dsp_markov_state` | 42625 | 1 | 1 | 83757 |
| `g_dsp_markov_out` | 42663 | 1 | 1 | 83758 |
| `g_dsp_step_commit` | 42715 | 1 | 1 | 83783 |
| `g_prep_q8_0_q4_0` | 42764 | 1 | 1 | 42874 |
| `g_moe_route_tr_live` | 42881 | 96 | 96 | 51913 |
| `g_moe_wscale` | 43383 | 44 | 44 | 68158 |
| `g_moe_bucket` | 43416 | 96 | 96 | 51915 |
| `g_row_scale_f16_tiles` | 43540 | 96 | 96 | 51917 |
| `g_moe_combine` | 43624 | 96 | 96 | 51930 |
| `g_moe_combine_sorted` | 43677 | 48 | 48 | 68163 |
| `g_moe_gdn_nvfp4_k1152` | 43792 | 1 | 1 | 51152 |
| `g_moe_gdn_nvfp4_k1152_rdna4` | 44050 | 1 | 1 | 51156 |
| `g_moe_dn_q8_0_q8_k1152_r4` | 44313 | 8 | 8 | 66832 |
| `g_moe_gdn_q8_0_k1152` | 44448 | 1 | 1 | 51179 |
| `g_moe_gdn_q8_0_k1152_rdna4` | 44661 | 1 | 1 | 51183 |
| `g_moe_ggu_nvfp4_fused_sc_k2304` | 44879 | 1 | 1 | 51143 |
| `g_moe_ggu_nvfp4_fused_sc_k2304_rdna4` | 45317 | 1 | 1 | 51147 |
| `g_moe_gu_q8_0_fused_q8_k2304_r4` | 45762 | 8 | 8 | 66830 |
| `g_moe_ggu_q8_0_fused_k2304` | 45963 | 1 | 1 | 51170 |
| `g_moe_ggu_q8_0_fused_k2304_rdna4` | 46304 | 1 | 1 | 51174 |
| `g_gemm_f32_store` | 46653 | 1 | 1 | 51161 |
| `g_gemm_f32_store_rdna4` | 46816 | 1 | 1 | 51165 |
| `g_gemm_q8_0_store` | 46985 | 4 | 4 | 51080 |
| `g_gemm_q8_0_store_rdna4` | 47157 | 4 | 4 | 51084 |
| `g_gemm_q8_0_store_m128` | 47333 | 4 | 4 | 51071 |
| `g_gemm_q8_0_store_m128_rdna4` | 47725 | 4 | 4 | 51075 |
| `g_gemm_q8_0_store_m256` | 48121 | 4 | 4 | 51062 |
| `g_gemm_q8_0_store_m256_rdna4` | 48559 | 4 | 4 | 51066 |
| `g_gemm_q8_0_swiglu` | 49001 | 1 | 1 | 51206 |
| `g_gemm_q8_0_swiglu_rdna4` | 49222 | 1 | 1 | 51210 |
| `g_gemm_q8_0_swiglu_m128` | 49449 | 1 | 1 | 51197 |
| `g_gemm_q8_0_swiglu_m128_rdna4` | 49831 | 1 | 1 | 51201 |
| `g_gemm_q8_0_swiglu_m256` | 50219 | 1 | 1 | 51188 |
| `g_gemm_q8_0_swiglu_m256_rdna4` | 50638 | 1 | 1 | 51192 |
| `g_ink_copy_buf_lv` | 83788 | 3 | 3 | 51672 |
| `g_ink_rms_norm_plane_f16_lv` | 83823 | 152 | 152 | 51685 |
| `g_ink_qr_prep_lv` | 83960 | 48 | 48 | 51824 |
| `g_ink_kv_prep_store_swa_cur_lv` | 84055 | 40 | 40 | 51834 |
| `g_row_scale_f16_live_lv` | 84115 | 144 | 144 | 51840 |
| `g_ink_copy_slot_lv` | 84207 | 9 | 9 | 51887 |
| `g_moe_wscale_lv` | 84243 | 44 | 44 | 51914 |
| `g_moe_combine_sorted_lv` | 84282 | 48 | 48 | 51919 |
| `g_ink_add_lv` | 84403 | 0 | 0 | - |
| `g_ink_kv_prep_store_lv` | 84441 | 0 | 0 | - |
| `g_ink_slot_to_slot_lv` | 84517 | 2 | 2 | 56535 |
| `g_ink_slot_to_buf_lv` | 84553 | 2 | 2 | 56545 |
| `g_ink_concat_rms_lv` | 84589 | 96 | 96 | 56558 |
| `g_ink_rms_norm_plane_lv` | 84652 | 1 | 1 | 67666 |
