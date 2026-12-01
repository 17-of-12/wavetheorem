# strata-r9700 — harvest NOTES

WP-070 (2026-11-28). What was recorded, what was refuted, what stays open.
Vocabulary: the claim classes of `docs/02-TRUST.md` (`PROVED_KERNEL`,
`TESTED_EMPIRICAL`, `CHECKED_FINITE`, `ESTIMATED`) and its verdicts
(`PASS`, `REFUTED`, `UNKNOWN`, `NOT_RUN`).

## 1. What this package is

A **harvest record**, not a proof. The R9700 (gfx1201) code object Strata
v0.2.23 ships as `strata-inkling 0.1.70` (sha256 `63b8bf45…`, 3,691,136 B,
378 kernel entries) is HIP C++ compiled to AMDGPU — the Reader refuses it
(`cuda_or_hip`), so **every machine obligation in the manifest stays
`not_attempted`** and no claim in this package is about the correctness of
any Strata kernel. The port is explicitly out of scope (docs/27: harvest, do
not port); a hand translation would be `hand_reconstructed` at best and a
claim about a reconstruction is not a claim about their build.

## 2. The resource record (TESTED_EMPIRICAL)

Derived by `evidence/derive_resource_record.py` from the hash-bound inventory
`evidence/gfx1201-kernel-inventory.json` (sha256 `0225b6af…`, 378 entries,
261 distinct names) into `evidence/resource-record-summary.json`
(sha256 `8ccbad25…`). The record is **compiler metadata** read from the
shipped object's `amdhsa_kernel_code` notes — the compiler's claim about its
own code, not a device fact. Nothing here is a measurement on the card.

| field | min | max | median | notes |
|---|---|---|---|---|
| sgpr | 0 | 107 | 20 | 75 zeros; none above 128 |
| vgpr | 0 | 256 | 21 | 75 zeros; 4 at 256, 14 > 224, 43 > 128 |
| shared_bytes | 0 | 43,520 | 0 | 217 zeros; 12 above 32,768 |
| private_bytes | 0 | 1,184 | 0 | 370 zeros |
| agpr | — | — | — | **null in every entry; no AGPR figure in the record** |

The machine-checked implications in the trusted tree
(`WaveTheorem.Campaign.StrataR9700.Resource`, all `axioms=[]`,
`PROVED_KERNEL` over the TESTED_EMPIRICAL inputs):

- `ldsMax_granule_dvd` — the worst LDS request (43,520 B) is a multiple of
  r9700's allocation granule (16,384 B).
- `ldsNoCliff` — the per-CU pessimistic budget (65,536 B) is not below the
  aligned worst request, so no kernel in the record is refused zero
  residency on LDS grounds.
- `ldsWorstBlocksOne` — 65,536 / 43,520 = 1: the LDS budget *does* bind the
  record's largest kernels to one workgroup per CU; it only never binds to
  zero.
- `vgprBudgetBelowMax_refuted` / `vgprBudgetAtMax_keepsOneWave` — under the
  assumption that the compiler metadata is true and the object runs on the
  target, any symbolic per-SIMD VGPR budget below the recorded maximum (256)
  is **REFUTED** by the record (the worst kernel would get zero resident
  waves); any budget ≥ 256 keeps ≥ 1 resident wave per SIMD. The budget
  stays the symbolic `vgprBudgetPerSimd` argument of
  `Device.wavesPerCuWithVgpr` — this is **not** a verification that the
  device budget is 256 or 512.

## 3. The geometry verdict (CHECKED_FINITE over the tag)

Recorded in `WaveTheorem.Campaign.StrataR9700.Shapes` / `InklingMini`, all
five shipped geometry headers from the v0.2.23 tag
(`evidence/geometries.json`, `evidence/geometry.hpp`,
`evidence/flash_next.hpp`):

| shape | n_embd | n_head | head_dim | qsa_width = n_head·head_dim | ssm_value_dim = 128·v_heads |
|---|---|---|---|---|---|
| flash_next | 2,560 | 24 | 256 | 6,144 | 6,144 |
| q4_big | 4,096 | 32 | 256 | 8,192 | 8,192 |
| q4_deep | 2,560 | 24 | 256 | 6,144 | 6,144 |
| q4_lite | 2,048 | 16 | 256 | 4,096 | 4,096 |
| q4_mid | 3,072 | 32 | 256 | 8,192 | 8,192 |

- The "failing geometry check" from the handoff is a true statement, not a
  bug: in `flash_next`, `n_head · head_dim` = 6,144 ≠ 2,560 = `n_embd`
  (`flashNext_qsaWidth_ne_nEmbD`, `shippedHeaders_qsaWidth_ne_nEmbD`).
- The relation that *does* hold, in all five shipped shapes: **qsa_width =
  ssm_value_dim** (`shippedHeaders_qsaWidth_eq_ssmValueDim`). The
  full-attention stream width matches the GDN value width; `n_embd` is the
  residual-stream width the projections map through. Strata's own
  `geometry_checks.hpp` asserts every field relation *except* this product —
  consistent with the "deliberate" reading.
- Our own model shows the same pattern (Inkling-2-Mini: 24·128 = 3,072 ≠
  2,304, `InklingMini.qsaWidth_ne_nEmbD`), and the mismatch is live in our
  deployed code object: the o_proj weight view is exactly
  (3,072·2,304/32)·34 = 7,520,256 B (`InklingMini.oProjWeightBytes_check`),
  the `view<7520256xi8>` passed at the `g_mv_q8_0_k3072_*` launch sites of
  the deployed program (sha256 `113c95b7…`).

## 4. The SWA ring cross-check (CHECKED_FINITE, one code path)

- Strata (tag v0.2.23, `evidence/ink_batch.h`, `ink_hip_backend.hip.cpp`):
  `kKvPageTokens = 64`, `swa_win = 1024`, and on the **fixed-ring path**
  (backend lines 908–911) `swa_ring_ = ceil(swa_win / 64) · 64 = 1024`;
  `max_swa_pages = 16` (`SwaRing.strataSwaRing_fixed`,
  `SwaRing.strataSwaMaxPages_16`).
- **Caveat, stated in the module**: the fixed ring is an **opt-in
  configuration** — `STRATA_INK_R9700_FIXED_SWA` defaults to `false` in FAST
  mode (cfg line 159; the cfg comment records a measured quality regression
  without the margin), where the default ring is `win + max(chunk, 64)`
  rounded (9,216 at the default chunk 8192), and it activates automatically
  in EXACT mode for chunks > 512. The cross-engine theorem
  (`SwaRing.window_eq_strataSwaRing`) is therefore against *one of* Strata's
  ring paths, not its default.
- Our side: the deployed Inkling-2-Mini program's window is 1,024 tokens
  (`%cWIN = 1024`), which numerically equals the FP8 KV row width
  (8·128·1 B = 1,024 B) — different quantities, same value
  (`SwaRing.window_eq_fp8RowBytes`).
- Verdict: the two independently written engines agree on the **1,024
  window**; the row-bytes = window equality is internal to our model.
  Strength: **weak corroboration**, one shape constant.

## 5. Doc vs code: REFUTED (the main finding)

`evidence/ink_hip_r9700_cfg.hpp` (tag v0.2.23, sha256 `a3bbd2a9…`):

- **Line 3 (documentation):** "ALL switches are strictly OFF by default
  (zero HIP calls, zero behavior change when STRATA_INK_R9700 is unset/0)."
- **Line 57 (code):** `inline constexpr bool kDefaultOn = true;`, used by
  `master_env_on()` (line 64) as the default of
  `parse_env_truthy("STRATA_INK_R9700", kDefaultOn)`.

Verdict: the documented claim is **REFUTED** by the source (both facts
CHECKED_FINITE — direct readings of a hash-bound finite file; the
inequality machine-checked as
`WaveTheorem.Campaign.StrataR9700.DocVsCode.documented_default_refuted`,
`PROVED_KERNEL`, `axioms=[]`). Concretely, on a verified R9700 with the
environment unset the **master switch is ON**, and the FAST-mode defaults
that follow are: `spec_opt` on, `cand_rows` on, `fp8_trunk` on, `fp8_moe`
on, `fused_rel_attn` on, `prefill_chunk` 8192, `fixed_swa_ring` off,
`nt_mall` off, `async_ckpt` off, `fp8_decode` off, `tree_fp8_moe` off
(cfg lines 147–165). So the header's "zero HIP calls, zero behavior change"
claim is false for the default configuration; the EXACT mode
(`STRATA_INK_R9700_EXACT=1`) is the path that is strictly off.

The manifest cannot carry this as a `refuted` claim: a refuted status would
require a proof context (source-extraction binding or Lark certificate) that
a reader-bound HIP package cannot have, so it is recorded here and in the
trusted tree instead.

## 6. Provenance caveats (load-bearing)

1. The shipped engine binary was built from `f-0221-rc1 d8d4c2d16f6e`, a
   commit **not in the public repository** (`evidence/source-manifest.json`).
   The tag `v0.2.23` (`4560d03793482ef367294cfbd86a4df8d5679e72`) is the
   closest published source; all source-side evidence is read from the tag
   and is therefore CHECKED_FINITE over the tag, not over the binary.
2. `evidence/name-reconciliation.json`: 378/378 object kernel names resolve
   to a source declaration in the tag, but 15 tag kernels are absent from
   the object (the shipped build is not the tag's build).
3. The resource record is compiler metadata (see §2); the object's notes
   carry no AGPR or physical-register counts, and nothing in this package or
   the Lean module is a claim about the AGPR file.

## 7. Open items

- If a Loom IR rendering of the R9700 kernels ever exists (theirs or a
  faithful translation, which would be a separate, scoped task — not
  WP-070), the contract's three obligations can be asserted and the
  `not_attempted` claims moved on evidence. `Challenge.lean` already
  restates the 15 trusted-tree theorem statements for that path.
- The 15 tag-only kernels: verify against the shipped source tree if/when
  it becomes available; out of scope here (their build, not ours).
- AGPR: no tooling reads it from the object today; if that changes, record
  it as a new field of the inventory — do not fold it into the existing
  fields.
