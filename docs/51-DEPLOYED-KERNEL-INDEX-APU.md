---
status: reference
owner: engine
---

# Deployed kernel index — APU live program (sha256 `c8ab834bde52a74fa30ee90ec4d8853adad66c04d46d9f026081bb10e9e8d6e3`)

**Structure: one index per host + program.** This doc covers only the program the APU
([strix-host], `loom-serve-apu`) runs today — arm B of the rebase-batch lane, deployed
2026-12-07 10:51 UTC (`docs/34-DEPLOYMENT-LEDGER.md` row 17). [gpu-host]'s live program
`113c95b7…` has its own index: `docs/20-DEPLOYED-KERNEL-INDEX.md`. The two programs share
125 kernel names (`LC_ALL=C comm` over the `export("…")` sets: 125 shared / 123 APU-only /
39 [gpu-host]-only), but every line number and launch count differs per program, so one merged
table would mislead — and the tools that parse the `launches` column (`docs/43` §7.1's awk,
`scripts/refusal-census.py --docs20` default) would sum across hosts.

Regenerated 2026-12-07 from a read-only fetch of the live program on [strix-host]:

```bash
scp [user]@192.168.6.143:[user-home]/models/Inkling-attnv2-pool64/program/llm.loom \
    [project-home]/projects/inkling/tmp/reproduce/apu/llm.loom
sha256sum [project-home]/projects/inkling/tmp/reproduce/apu/llm.loom
# c8ab834bde52a74fa30ee90ec4d8853adad66c04d46d9f026081bb10e9e8d6e3  (8,017,381 B, 110,226 lines)
```

Verify the live hash before trusting anything in this file (read-only):

```bash
ssh -o BatchMode=yes [user]@192.168.6.143 'sha256sum [user-home]/models/Inkling-attnv2-pool64/program/llm.loom'
```

Line numbers below are valid **for this program only**. Regenerate, do not hand-edit:

```bash
scripts/kernel-index.sh [project-home]/projects/inkling/tmp/reproduce/apu/llm.loom   # re-verify that copy's sha256 first
scripts/kernel-index.sh PROGRAM.loom 'attn'      # filter by name
```

"launches" counts `kernel.launch @name` sites; "refs" counts every `@name` reference
including forward references. Census for this program, with the commands that produce them:

```bash
P=[project-home]/projects/inkling/tmp/reproduce/apu/llm.loom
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
- **The APU's previous program** (`854354a3…`, ledger row 16, now the rollback target): never
  indexed. A local copy exists at `/tmp/feat/apu-deployed.loom` (ephemeral — regenerate from
  the [strix-host] rollback file if ever needed).
- **The rest of the package**: `prepare.loom` (`3450779e…`), `control.loom` (`ce213311…`),
  `storage.loom` (`5133094f…`), `service.loom`, `vision_*.loom`, `model.json` — kernels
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
| `g_gemm_bf16_store_m128_n64` | 779 | 192 | 192 | 73491 |
| `g_ink_attention_flash2_far` | 1031 | 16 | 16 | 69539 |
| `g_ink_attention_flash2_ts2` | 1622 | 16 | 16 | 69540 |
| `g_ink_attention_flash2_swa` | 2446 | 80 | 80 | 67943 |
| `g_moe_gdn_nvfp4_sc_f16o_k1152_m128i` | 3251 | 88 | 88 | 68068 |
| `g_moe_gdn_nvfp4_sc_f16o_k1152_s64i` | 3710 | 88 | 88 | 68069 |
| `g_moe_gdn_q8_0_f16o_k1152_m128i` | 4134 | 8 | 8 | 85954 |
| `g_moe_gdn_q8_0_f16o_k1152_s64i` | 4540 | 8 | 8 | 85955 |
| `g_moe_ggu_nvfp4_fused_sc_f16o_k2304_m128i` | 4911 | 88 | 88 | 68064 |
| `g_moe_ggu_nvfp4_fused_sc_f16o_k2304_s64i` | 5478 | 88 | 88 | 68065 |
| `g_moe_ggu_q8_0_fused_f16o_k2304_m128i` | 5978 | 8 | 8 | 85950 |
| `g_moe_ggu_q8_0_fused_f16o_k2304_s64i` | 6484 | 8 | 8 | 85951 |
| `g_gemm_bf16_store` | 6928 | 1 | 1 | 67265 |
| `g_gemm_bf16_store_rdna4` | 7091 | 1 | 1 | 67269 |
| `g_gemm_bf16_store_m128` | 7258 | 1 | 1 | 67256 |
| `g_gemm_bf16_store_m128_rdna4` | 7606 | 1 | 1 | 67260 |
| `g_gemm_bf16_store_m256` | 7958 | 1 | 1 | 67247 |
| `g_gemm_bf16_store_m256_rdna4` | 8352 | 1 | 1 | 67251 |
| `g_gemm_q8_0_store` | 8750 | 4 | 4 | 67184 |
| `g_gemm_q8_0_store_rdna4` | 8922 | 4 | 4 | 67188 |
| `g_gemm_q8_0_store_m128` | 9098 | 4 | 4 | 67175 |
| `g_gemm_q8_0_store_m128_rdna4` | 9490 | 4 | 4 | 67179 |
| `g_gemm_q8_0_store_m256` | 9886 | 4 | 4 | 67166 |
| `g_gemm_q8_0_store_m256_rdna4` | 10324 | 4 | 4 | 67170 |
| `g_gemm_q8_0_swiglu` | 10766 | 1 | 1 | 67292 |
| `g_gemm_q8_0_swiglu_rdna4` | 10987 | 1 | 1 | 67296 |
| `g_gemm_q8_0_swiglu_m128` | 11214 | 1 | 1 | 67283 |
| `g_gemm_q8_0_swiglu_m128_rdna4` | 11596 | 1 | 1 | 67287 |
| `g_gemm_q8_0_swiglu_m256` | 11984 | 1 | 1 | 67274 |
| `g_gemm_q8_0_swiglu_m256_rdna4` | 12403 | 1 | 1 | 67278 |
| `g_quant_q8` | 12825 | 16 | 16 | 85975 |
| `g_mv_q8_0_k2304_q8_r1` | 12887 | 480 | 480 | 67841 |
| `g_mv_q8_0_k2304_t4_q8_r1` | 13084 | 480 | 480 | 67844 |
| `g_mv_q8_0_k2304_q8` | 13396 | 15 | 15 | 105280 |
| `g_mv_q8_0_k2304_t4_q8` | 13593 | 15 | 15 | 105287 |
| `g_mv_q8_0_k2304_t8_q8` | 13905 | 223 | 223 | 67919 |
| `g_mv_q8_0_k2304_t16_q8` | 14372 | 223 | 223 | 67921 |
| `g_mv_q8_0_k2304_swiglu_t8_q8_r8` | 15150 | 3 | 3 | 105763 |
| `g_mv_q8_0_k2304_swiglu_q8` | 15822 | 3 | 3 | 105777 |
| `g_mv_q8_0_k2304_swiglu_t4_q8` | 16073 | 3 | 3 | 105784 |
| `g_mv_q8_0_k2304_swiglu_t8_q8` | 16507 | 3 | 3 | 105787 |
| `g_mv_q8_0_k2304_swiglu_t16_q8` | 17179 | 3 | 3 | 105789 |
| `g_mv_q8_0_k2304_pair_t8_q8` | 18336 | 136 | 136 | 67851 |
| `g_mv_q8_0_k2304_pair_t16_q8` | 19009 | 136 | 136 | 67853 |
| `g_mv_q8_0_k3072_q8_r1` | 20167 | 99 | 99 | 67992 |
| `g_mv_q8_0_k3072_t4_q8_r1` | 20364 | 99 | 99 | 67999 |
| `g_mv_q8_0_k3072_t8_q8` | 20676 | 99 | 99 | 68002 |
| `g_mv_q8_0_k3072_t16_q8` | 21143 | 99 | 99 | 68004 |
| `g_mv_q8_0_k9216_q8_r2` | 21921 | 3 | 3 | 105815 |
| `g_mv_q8_0_k9216_t4_q8_r2` | 22118 | 3 | 3 | 105822 |
| `g_mv_q8_0_k9216_t8_q8_r4` | 22430 | 3 | 3 | 105801 |
| `g_mv_q8_0_k9216_t8_q8` | 22897 | 3 | 3 | 105825 |
| `g_mv_q8_0_k9216_t16_q8_r32` | 23364 | 3 | 3 | 105827 |
| `g_pmv_q8_0_k2304_t4_q8_r1_m3` | 24142 | 56 | 56 | 69362 |
| `g_pmv_q8_0_k2304_t4_q8_r1_m5` | 24776 | 40 | 40 | 67814 |
| `g_pmv_q8_0_k2304_t4_q8_r4_m2` | 25724 | 3 | 3 | 105266 |
| `g_pmv_q8_0_k2304_t8_q8_r4_m3` | 26201 | 3 | 3 | 105628 |
| `g_head_mv_q8` | 27178 | 2 | 2 | 86968 |
| `g_head_mv_t4_q8` | 27435 | 2 | 2 | 86971 |
| `g_head_mv_t8_q8` | 27877 | 2 | 2 | 86976 |
| `g_head_mv_t16_q8` | 28570 | 2 | 2 | 86978 |
| `g_row_scale_f16_live` | 30173 | 40 | 40 | 67953 |
| `g_mv_bf16_k2304_t4` | 30248 | 96 | 96 | 68078 |
| `g_mv_bf16_k4608_t4` | 30408 | 144 | 144 | 73545 |
| `g_mv_bf16_k2304_r1` | 30568 | 192 | 192 | 68056 |
| `g_mv_bf16_k2304_t4_r1` | 30677 | 192 | 192 | 68058 |
| `g_mv_bf16_k4608_r1` | 30837 | 336 | 336 | 73497 |
| `g_mv_bf16_k4608_t4_r1` | 30946 | 336 | 336 | 73499 |
| `g_token_info` | 31106 | 4 | 4 | 67767 |
| `g_embed` | 31158 | 2 | 2 | 67775 |
| `g_post_add_norm` | 31250 | 0 | 0 | - |
| `g_row_scale_f16` | 31322 | 63 | 63 | 87411 |
| `g_head_select` | 31388 | 2 | 2 | 86982 |
| `g_head_mv` | 31678 | 0 | 0 | - |
| `g_head_mv_t4` | 31827 | 0 | 0 | - |
| `g_attention_fallback_list` | 32186 | 2 | 2 | 67770 |
| `g_ink_copy_buf` | 32326 | 6 | 6 | 67779 |
| `g_ink_copy_slot` | 32354 | 18 | 18 | 68014 |
| `g_ink_slot_to_slot` | 32383 | 4 | 4 | 73456 |
| `g_ink_slot_to_buf` | 32412 | 4 | 4 | 73467 |
| `g_ink_add` | 32441 | 0 | 0 | - |
| `g_ink_mix` | 32473 | 0 | 0 | - |
| `g_ink_mix2` | 32602 | 6 | 6 | 69318 |
| `g_ink_mix3` | 32712 | 20 | 20 | 73957 |
| `g_ink_mix4` | 32876 | 16 | 16 | 76853 |
| `g_ink_mix5` | 33075 | 2 | 2 | 86950 |
| `g_ink_mix2_norm_f16` | 33309 | 11 | 11 | 87477 |
| `g_ink_mix2_norm_q8f` | 33503 | 22 | 22 | 68034 |
| `g_ink_mix2_concat_rms_f16` | 33766 | 0 | 0 | - |
| `g_ink_mix2_concat_rms` | 33955 | 0 | 0 | - |
| `g_ink_mix3_norm_f16` | 34128 | 11 | 11 | 89259 |
| `g_ink_mix3_norm_q8f` | 34357 | 22 | 22 | 69924 |
| `g_ink_mix3_concat_rms_f16` | 34655 | 12 | 12 | 92954 |
| `g_ink_mix3_concat_rms` | 34879 | 24 | 24 | 73863 |
| `g_ink_mix4_norm_f16` | 35087 | 11 | 11 | 91038 |
| `g_ink_mix4_norm_q8f` | 35351 | 22 | 22 | 71811 |
| `g_ink_mix4_concat_rms_f16` | 35684 | 12 | 12 | 95646 |
| `g_ink_mix4_concat_rms` | 35943 | 24 | 24 | 76759 |
| `g_ink_mix5_norm_f16` | 36186 | 10 | 10 | 103593 |
| `g_ink_mix5_norm_q8f` | 36485 | 20 | 20 | 85314 |
| `g_ink_mix5_concat_rms_f16` | 36853 | 0 | 0 | - |
| `g_ink_mix5_concat_rms` | 37147 | 0 | 0 | - |
| `g_ink_rms_norm_plane_q8` | 37425 | 0 | 0 | - |
| `g_ink_rms_norm_plane_f16` | 37500 | 109 | 109 | 87251 |
| `g_ink_concat_rms_f16` | 37620 | 72 | 72 | 92610 |
| `g_ink_concat_rms` | 37728 | 144 | 144 | 73536 |
| `g_ink_ctrl_apply` | 37784 | 192 | 192 | 73573 |
| `g_ink_ctrl_apply_pre` | 37844 | 192 | 192 | 73503 |
| `g_ink_rms_norm_plane` | 38342 | 2 | 2 | 86954 |
| `g_ink_rms_norm_plane_q8f` | 38387 | 218 | 218 | 67792 |
| `g_ink_bf16_proj` | 38570 | 128 | 128 | 67931 |
| `g_ink_bf16_proj_pre` | 38616 | 128 | 128 | 67929 |
| `g_ink_moe_topk` | 38886 | 144 | 144 | 68086 |
| `g_ink_sconv_stat_c1024` | 38957 | 0 | 0 | - |
| `g_ink_sconv_add_stat_c1024` | 39139 | 0 | 0 | - |
| `g_ink_sconv_commit_c1024` | 39324 | 96 | 96 | 67939 |
| `g_ink_sconv_commit_cap_c1024` | 39426 | 96 | 96 | 87400 |
| `g_ink_sconv_dyn_c1024` | 39558 | 32 | 32 | 69526 |
| `g_ink_sconv_stat_c2304` | 39719 | 0 | 0 | - |
| `g_ink_sconv_add_stat_c2304` | 39901 | 0 | 0 | - |
| `g_ink_sconv_commit_c2304` | 40086 | 96 | 96 | 68022 |
| `g_ink_sconv_commit_cap_c2304` | 40188 | 96 | 96 | 87467 |
| `g_ink_sconv_span_c1024` | 40320 | 0 | 0 | - |
| `g_ink_sconv_spancap_c1024` | 40407 | 0 | 0 | - |
| `g_ink_sconv_span_add_c1024` | 40522 | 0 | 0 | - |
| `g_ink_sconv_spancap_add_c1024` | 40611 | 0 | 0 | - |
| `g_ink_sconv_span_c2304` | 40728 | 8 | 8 | 68025 |
| `g_ink_sconv_spancap_c2304` | 40815 | 8 | 8 | 87470 |
| `g_ink_sconv_span_add_c2304` | 40930 | 40 | 40 | 68330 |
| `g_ink_sconv_spancap_add_c2304` | 41019 | 40 | 40 | 87759 |
| `g_ink_sconv_span_kv_prep_swa_ring` | 41136 | 40 | 40 | 67966 |
| `g_ink_sconv_spancap_kv_prep_swa_ring` | 41332 | 40 | 40 | 87419 |
| `g_ink_moe_combine_sconv_span_add_c2304` | 41561 | 48 | 48 | 68093 |
| `g_ink_moe_combine_sconv_spancap_add_c2304` | 41675 | 48 | 48 | 87534 |
| `g_ink_sconv1_stat_c1024` | 41817 | 0 | 0 | - |
| `g_ink_sconv1_dyn_c1024` | 41889 | 0 | 0 | - |
| `g_ink_sconv1_stat_c2304` | 41969 | 16 | 16 | 68017 |
| `g_ink_sconv1_stat_add_c2304` | 42041 | 80 | 80 | 68322 |
| `g_ink_sconv1_swa_kv_prep_store` | 42116 | 80 | 80 | 67964 |
| `g_ink_sconv1_dyn_kv_prep_store` | 42289 | 16 | 16 | 69517 |
| `g_ink_sconv_replay_all` | 42476 | 1 | 1 | 105194 |
| `g_ink_swa_fork_copy_all` | 42619 | 2 | 2 | 67768 |
| `g_ink_kv_prep_store_swa_ring` | 42688 | 0 | 0 | - |
| `g_ink_kv_prep_store_swa_cur` | 42760 | 0 | 0 | - |
| `g_ink_swa_commit` | 42814 | 80 | 80 | 67949 |
| `g_ink_attn_split_swa` | 42873 | 80 | 80 | 67970 |
| `g_ink_moe_gu_nvfp4_w1_k2304_r4` | 43000 | 0 | 0 | - |
| `g_ink_moe_gu_nvfp4_w1_q8o_k2304_r4` | 43470 | 88 | 88 | 68088 |
| `g_ink_moe_dn_nvfp4_w1_k1152_r4` | 43975 | 88 | 88 | 68089 |
| `g_ink_qr_prep` | 44205 | 152 | 152 | 67961 |
| `g_ink_kv_prep_store` | 44294 | 16 | 16 | 69534 |
| `g_ink_attn_split` | 44365 | 0 | 0 | - |
| `g_ink_attn_combine` | 44561 | 96 | 96 | 67977 |
| `g_ink_attn_direct` | 44703 | 0 | 0 | - |
| `g_ink_attn_split_span` | 44819 | 0 | 0 | - |
| `g_ink_attn_split_span_q1` | 45273 | 32 | 32 | 69547 |
| `g_ink_attn_split_span_q2` | 45937 | 16 | 16 | 69550 |
| `g_ink_attn_split_span_q4` | 47016 | 16 | 16 | 69552 |
| `g_ink_attn_split_swa_span` | 48966 | 80 | 80 | 67972 |
| `g_ink_mix2_q4` | 49331 | 48 | 48 | 73476 |
| `g_ink_sconv_kv_swa_tiled` | 49567 | 80 | 80 | 67938 |
| `g_ink_sconv_stat_c2304_tiled` | 49792 | 16 | 16 | 68021 |
| `g_ink_sconv_add_stat_c2304_tiled` | 49993 | 80 | 80 | 68326 |
| `g_ink_moe_combine_sconv_add_tiled` | 50197 | 96 | 96 | 68071 |
| `g_ink_ctrl_apply_norm_f16_pre` | 50579 | 0 | 0 | - |
| `g_ink_mix3_q3` | 51729 | 6 | 6 | 71209 |
| `g_ink_mix4_q3` | 52008 | 6 | 6 | 73096 |
| `g_ink_mix5_q3` | 52352 | 2 | 2 | 86596 |
| `g_ink_far_zero` | 52761 | 16 | 16 | 69538 |
| `g_ink_attention_flash2_partial` | 52785 | 16 | 16 | 69541 |
| `g16_ink_attn_split_listed` | 55115 | 16 | 16 | 69542 |
| `g16_ink_attn_combine_listed` | 55255 | 96 | 96 | 67947 |
| `g_ink_attention_flash2_partial_swa` | 55342 | 80 | 80 | 67944 |
| `g16_ink_attn_split_listed_swa` | 57745 | 80 | 80 | 67945 |
| `g_logits_export` | 57904 | 1 | 1 | 86987 |
| `g_spec_rows` | 57971 | 1 | 1 | 105166 |
| `g_spec_accept` | 58043 | 1 | 1 | 105191 |
| `g_spec_rmsnorm` | 58196 | 0 | 0 | - |
| `g_head_select_g` | 58244 | 0 | 0 | - |
| `g_dfl_tap` | 58311 | 8 | 8 | 69316 |
| `g_dsp_fuse_norm` | 58336 | 3 | 3 | 105256 |
| `g_dsp_fuse_norm_q8` | 58419 | 3 | 3 | 105259 |
| `g_dsp_save_frnn` | 58529 | 1 | 1 | 105249 |
| `g_dsp_kv_store_paged` | 58638 | 1 | 1 | 105406 |
| `g_dsp_kv_store_swa` | 58767 | 2 | 2 | 105328 |
| `g_dsp_prepare` | 58896 | 1 | 1 | 105606 |
| `g_dsp_embed` | 58998 | 1 | 1 | 105611 |
| `g_dsp_embed_q8` | 59095 | 1 | 1 | 105614 |
| `g_dsp_qk_rope` | 59219 | 3 | 3 | 105718 |
| `g_dsp_attn_split_swa` | 59390 | 2 | 2 | 105720 |
| `g_dsp_attn_split_full` | 59614 | 0 | 0 | - |
| `g_dsp_attn_split_full_v2` | 59836 | 1 | 1 | 105943 |
| `g_dsp_attn_combine_full` | 61668 | 1 | 1 | 105944 |
| `g_dsp_attn_combine` | 61731 | 2 | 2 | 105721 |
| `g_dsp_add_norm` | 61794 | 6 | 6 | 105757 |
| `g_dsp_add_norm_q8` | 61843 | 5 | 5 | 105760 |
| `g_dsp_zero_state` | 61919 | 0 | 0 | - |
| `g_dsp_markov_joint` | 61936 | 0 | 0 | - |
| `g_dsp_markov_state` | 62050 | 0 | 0 | - |
| `g_dsp_markov_out` | 62088 | 0 | 0 | - |
| `g_dsp_step_commit` | 62140 | 0 | 0 | - |
| `g_dsp_markov_static` | 62184 | 1 | 1 | 106287 |
| `g_dsp_markov_dyn` | 62388 | 2 | 2 | 106293 |
| `g_dsp_markov_out_q8` | 62464 | 2 | 2 | 106294 |
| `g_dsp_head_mv_q8_p4s` | 62603 | 1 | 1 | 106299 |
| `g_dsp_head_select_commit` | 63755 | 1 | 1 | 106300 |
| `g_prep_q8_0g_q4_0s` | 63842 | 1 | 1 | 63937 |
| `g_moe_route` | 63999 | 0 | 0 | - |
| `g_moe_route_tr` | 64134 | 0 | 0 | - |
| `g_moe_route_tr_live` | 64597 | 0 | 0 | - |
| `g_moe_wscale` | 65100 | 0 | 0 | - |
| `g_moe_bucket` | 65133 | 0 | 0 | - |
| `g_moe_bucket_split` | 65257 | 0 | 0 | - |
| `g_moe_bucket_split3` | 65449 | 0 | 0 | - |
| `g_moe_bucket_split128i` | 65672 | 96 | 96 | 68062 |
| `g_moe_bucket_split256` | 65868 | 0 | 0 | - |
| `g_row_scale_f16_tiles` | 66091 | 0 | 0 | - |
| `g_moe_combine` | 66168 | 0 | 0 | - |
| `g_moe_combine_sorted` | 66221 | 0 | 0 | - |
| `g_moe_combine_sorted_f16` | 66336 | 0 | 0 | - |
| `g_moe_dn_nvfp4_q8_k1152_r2` | 66475 | 0 | 0 | - |
| `g_moe_dn_q8_0_q8_k1152_r2` | 66614 | 8 | 8 | 85976 |
| `g_moe_gu_nvfp4_fused_sc_q8_k2304_r2` | 66750 | 0 | 0 | - |
| `g_moe_gu_q8_0_fused_q8_k2304_r2` | 66962 | 8 | 8 | 85974 |
| `g_ink_copy_buf_lv` | 106305 | 3 | 3 | 67777 |
| `g_ink_rms_norm_plane_f16_lv` | 106340 | 109 | 109 | 67790 |
| `g_ink_qr_prep_lv` | 106477 | 96 | 96 | 67937 |
| `g_row_scale_f16_live_lv` | 106572 | 48 | 48 | 67951 |
| `g_ink_attn_combine_lv` | 106664 | 48 | 48 | 67975 |
| `g_ink_copy_slot_lv` | 106811 | 9 | 9 | 68012 |
| `g_ink_mix2_norm_f16_lv` | 106847 | 11 | 11 | 68032 |
| `g_ink_moe_topk_lv` | 107059 | 96 | 96 | 68061 |
| `g_ink_kv_prep_store_lv` | 107136 | 8 | 8 | 69532 |
| `g_ink_mix3_norm_f16_lv` | 107212 | 11 | 11 | 69922 |
| `g_ink_mix3_q3_lv` | 107459 | 3 | 3 | 71207 |
| `g_ink_mix4_norm_f16_lv` | 107744 | 11 | 11 | 71809 |
| `g_ink_mix4_q3_lv` | 108026 | 3 | 3 | 73094 |
| `g_ink_slot_to_slot_lv` | 108376 | 2 | 2 | 73454 |
| `g_ink_slot_to_buf_lv` | 108412 | 2 | 2 | 73465 |
| `g_ink_mix2_q4_lv` | 108448 | 24 | 24 | 73474 |
| `g_ink_concat_rms_f16_lv` | 108690 | 72 | 72 | 73489 |
| `g_ink_ctrl_apply_lv` | 108816 | 72 | 72 | 73571 |
| `g_ink_mix3_concat_rms_f16_lv` | 108882 | 12 | 12 | 73861 |
| `g_ink_mix4_concat_rms_f16_lv` | 109124 | 12 | 12 | 76757 |
| `g_ink_mix5_norm_f16_lv` | 109401 | 10 | 10 | 85312 |
| `g_ink_mix5_q3_lv` | 109718 | 1 | 1 | 86594 |
| `g_ink_rms_norm_plane_lv` | 110133 | 1 | 1 | 86952 |
| `g_prep_f32e_bf16c` | 110186 | 1 | 1 | 110224 |
