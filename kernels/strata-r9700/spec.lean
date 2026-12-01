import WaveTheorem.AMD.Occupancy
import WaveTheorem.Campaign.KvFp8Row

/-!
# WaveTheorem.Campaign.StrataR9700

WP-070 (Strata intake): a second engine's numbers as checks against our model.

The resource record is bound to the gfx1201 code object Strata v0.2.23 ships as
`strata-inkling` 0.1.70 for the R9700:
sha256 `63b8bf45b3014753a0c8bb19cbebcc7e4377427946ac402339f93f3e57b9c247`
(copy: `kernels/strata-r9700/evidence/strata-inkling-0.1.70-gfx1201.co`), from
which the RE lane dumped the compiler resource metadata of all 378 kernel
entries (inventory sha256
`0225b6af22e05aad3b85bc79c05b722156e4c482765e8e2b03dfe13e69e5cd3b`,
copy: `kernels/strata-r9700/evidence/gfx1201-kernel-inventory.json`;
derivation: `kernels/strata-r9700/evidence/derive_resource_record.py`).

**Evidence classes (docs/02 §1), per section.** The recorded constants
(`Resource.*`) are `TESTED_EMPIRICAL`: compiler metadata read from the
`amdhsa_kernel_code` notes of a shipped binary. That is the *compiler's*
claim about its own code, not a device fact, and not evidence that the object
runs on a real R9700. The theorems that consume those constants are
machine-checked arithmetic over the recorded `Nat`s: the Lean part of each
result is a proof about the model given the recorded inputs. The geometry
results (`Shapes`, `InklingMini`) are `CHECKED_FINITE` over the recorded
header values of the v0.2.23 tag.

No statement in this module is a claim about the correctness of any Strata
kernel, and no statement assigns a value to the `vgprBudgetPerSimd` argument
of `WaveTheorem.AMD.Device.wavesPerCuWithVgpr`. The per-SIMD VGPR budget
remains symbolic (`WaveTheorem.AMD.Gfx1201`): the record is evidence that can
*falsify* a wrong budget under its stated assumptions, not evidence that
verifies any particular one.
-/

namespace WaveTheorem.Campaign

open WaveTheorem.AMD

namespace StrataR9700

/-! ## 1. The recorded resource record (TESTED_EMPIRICAL constants) -/

namespace Resource

/-- Number of kernel entries in the gfx1201 code object. Source: the
hash-bound inventory in `kernels/strata-r9700/evidence/`; derivation and the
full distribution: `resource-record-summary.json`. -/
def kernelCount : Nat := 378

/-- Maximum SGPR count over the 378 entries (range 0..107). -/
def maxSgpr : Nat := 107

/-- Maximum VGPR count over the 378 entries (range 0..256; four kernels
report 256, 14 report more than 224, 43 more than 128). -/
def maxVgpr : Nat := 256

/-- Maximum static shared-memory (LDS) request over the 378 entries (range
0..43,520 B; 161 kernels request a non-zero amount, 12 more than 32,768 B). -/
def maxSharedBytes : Nat := 43520

/-- Maximum private-memory footprint over the 378 entries (8 kernels have a
non-zero footprint, up to 1,184 B). RDNA private memory is not modelled in
`WaveTheorem.AMD.Occupancy`, so this constant is for the record only. -/
def maxPrivateBytes : Nat := 1184

/-- Count of kernels reporting more than 128 VGPR. -/
def kernelsAbove128Vgpr : Nat := 43

/-- Count of kernels requesting more than half of r9700's pessimistic per-CU
LDS budget (32,768 B). -/
def kernelsAboveHalfLds : Nat := 12

/- Not recorded, stated rather than omitted: `registers.agpr` and
   `registers.physical` are null in every one of the 378 entries, so the record
   carries no AGPR figure at all. On RDNA4 the VGPR and AGPR files are distinct,
   and nothing in this module is a claim about the AGPR file. -/

end Resource

/-! ## 2. What the occupancy model implies over the record -/

/-- The worst LDS request in the record is a multiple of r9700's allocation
granule, so `alignUp` is the identity on it. -/
theorem ldsMax_granule_dvd :
    r9700.ldsAllocGranuleBytes ∣ Resource.maxSharedBytes := by
  decide

/-- No kernel in the record trips the occupancy cliff.
`Device.wavesPerCu_eq_zero_of_lds_over_budget` fires when the per-CU budget is
*below* the aligned request; the record's worst request, aligned (43,520 B),
fits under r9700's pessimistic per-CU budget (65,536 B), so none of the 378
kernels is refused zero residency on LDS grounds. A `TESTED_EMPIRICAL` input
consuming a machine-checked property of the model. -/
theorem ldsNoCliff :
    r9700.ldsBytesPerCu ≥
      alignUp r9700.ldsAllocGranuleBytes Resource.maxSharedBytes := by
  decide

/-- The worst kernel in the record is LDS-limited to exactly one workgroup per
CU under the pessimistic split (65,536 / 43,520 = 1), while the wave slots
allow 32 workgroups per CU. The per-CU LDS budget therefore *does* bind for
the record's largest kernels — it only never binds to zero residency. -/
theorem ldsWorstBlocksOne :
    r9700.ldsBytesPerCu /
      alignUp r9700.ldsAllocGranuleBytes Resource.maxSharedBytes = 1 := by
  decide

/-- The falsification half for the symbolic per-SIMD VGPR budget `b` (the
`vgprBudgetPerSimd` argument of `Device.wavesPerCuWithVgpr`): the VGPR part
of that residency expression is `b / granulatedVgprs`, and the worst kernel in
the record reports `granulatedVgprs = 256`. If the compiler metadata is true
and the object runs on the target, a budget below the recorded maximum is
refuted: the record's worst kernel would get zero resident waves. -/
theorem vgprBudgetBelowMax_refuted (b : Nat) (hb : b < Resource.maxVgpr) :
    b / Resource.maxVgpr = 0 := by
  unfold Resource.maxVgpr
  exact Nat.div_eq_of_lt hb

/-- The positive half: any budget at or above the recorded maximum keeps at
least one resident wave per SIMD for every kernel in the record, so far as the
VGPR file is concerned. What this is *not*: a verification that the budget is
256 or 512. The record has no AGPR figures (null in every entry) and RDNA4's
VGPR and AGPR files are distinct, so the budget stays symbolic; this theorem
fixes only the lower bound the record implies under its assumptions. -/
theorem vgprBudgetAtMax_keepsOneWave (b : Nat) (hb : Resource.maxVgpr ≤ b) :
    1 ≤ b / Resource.maxVgpr := by
  unfold Resource.maxVgpr at *
  rw [Nat.le_div_iff_mul_le (by decide : 0 < 256)]
  omega

/-! ## 3. The geometry: the QSA width is not `n_embd` (CHECKED_FINITE) -/

/-- One compiled shape of the Strata engine: the `ModelGeometry` fields the
kernels `static_assert` against (tag v0.2.23, `engine/include/strata/core/geometry.hpp`
and the five headers under `geometries/`). Only the fields this section uses
are recorded, each beside its GGUF key in the source. -/
structure GeoHeader where
  name : String
  nEmbD : Nat         -- embedding_length
  nHead : Nat         -- attention.head_count (QSA query heads)
  nHeadKv : Nat       -- attention.head_count_kv
  headDim : Nat       -- attention.key_length (= attention.value_length)
  ssmStateSize : Nat  -- ssm.state_size (GDN key head width)
  ssmVHeads : Nat     -- ssm.time_step_rank (GDN value head count)

namespace Shapes

def flashNext : GeoHeader :=
  { name := "flash_next", nEmbD := 2560, nHead := 24, nHeadKv := 2,
    headDim := 256, ssmStateSize := 128, ssmVHeads := 48 }

def q4Big : GeoHeader :=
  { name := "q4_big", nEmbD := 4096, nHead := 32, nHeadKv := 2,
    headDim := 256, ssmStateSize := 128, ssmVHeads := 64 }

def q4Deep : GeoHeader :=
  { name := "q4_deep", nEmbD := 2560, nHead := 24, nHeadKv := 2,
    headDim := 256, ssmStateSize := 128, ssmVHeads := 48 }

def q4Lite : GeoHeader :=
  { name := "q4_lite", nEmbD := 2048, nHead := 16, nHeadKv := 2,
    headDim := 256, ssmStateSize := 128, ssmVHeads := 32 }

def q4Mid : GeoHeader :=
  { name := "q4_mid", nEmbD := 3072, nHead := 32, nHeadKv := 2,
    headDim := 256, ssmStateSize := 128, ssmVHeads := 64 }

end Shapes

def shippedHeaders : List GeoHeader :=
  [Shapes.flashNext, Shapes.q4Big, Shapes.q4Deep, Shapes.q4Lite, Shapes.q4Mid]

/-- The QSA attention width: query heads times head dimension. It is the
width of the Q tensor and the input width of the attention output
projection. -/
def qsaWidth (g : GeoHeader) : Nat := g.nHead * g.headDim

/-- The GDN value dimension: state size times value head count. -/
def ssmValueDim (g : GeoHeader) : Nat := g.ssmStateSize * g.ssmVHeads

/-- The "failing geometry check" from the handoff, recorded as a true
statement: for the default `flash_next` shape, 24 · 256 = 6,144 and that is
*not* 2,560 = `n_embd`. The header is not wrong and the product is not an
invariant — see `shippedHeaders_qsaWidth_eq_ssmValueDim` for the relation
that holds. -/
theorem flashNext_qsaWidth_ne_nEmbD :
    qsaWidth Shapes.flashNext ≠ Shapes.flashNext.nEmbD := by
  decide

/-- The correct relation, and the one to encode if any: in **all five**
shipped shapes the QSA width equals the GDN value dimension (for
`flash_next`: 24 · 256 = 128 · 48 = 6,144). A full-attention layer's stream
width matches a GDN layer's; `n_embd` is the residual-stream width, which the
QKV projection maps out of and the output projection maps back to. Do *not*
encode `nHead · headDim = nEmbD`; the Strata project's own build-time checks
(`geometry_checks.hpp`) assert every other field relation and do not assert
this product, which is consistent with this reading. -/
theorem shippedHeaders_qsaWidth_eq_ssmValueDim :
    qsaWidth Shapes.flashNext = ssmValueDim Shapes.flashNext ∧
      qsaWidth Shapes.q4Big = ssmValueDim Shapes.q4Big ∧
      qsaWidth Shapes.q4Deep = ssmValueDim Shapes.q4Deep ∧
      qsaWidth Shapes.q4Lite = ssmValueDim Shapes.q4Lite ∧
      qsaWidth Shapes.q4Mid = ssmValueDim Shapes.q4Mid := by
  decide

/-- And in no shipped shape is the QSA width `n_embd`. -/
theorem shippedHeaders_qsaWidth_ne_nEmbD :
    qsaWidth Shapes.flashNext ≠ Shapes.flashNext.nEmbD ∧
      qsaWidth Shapes.q4Big ≠ Shapes.q4Big.nEmbD ∧
      qsaWidth Shapes.q4Deep ≠ Shapes.q4Deep.nEmbD ∧
      qsaWidth Shapes.q4Lite ≠ Shapes.q4Lite.nEmbD ∧
      qsaWidth Shapes.q4Mid ≠ Shapes.q4Mid.nEmbD := by
  decide

/-! ## 4. The same pattern in our own model (Inkling-2-Mini) -/

namespace InklingMini

/-- The geometry of the model the deployed program serves
(`inkling/kernel-autotune/MODEL-GEOMETRY.md`: hidden 2,304; 24 query heads,
8 KV heads; head_dim 128). -/
def nEmbD : Nat := 2304
def nHead : Nat := 24
def nHeadKv : Nat := 8
def headDim : Nat := 128

/-- The attention output width: 24 · 128 = 3,072. -/
def qsaWidth : Nat := nHead * headDim

/-- Our model's QSA width is not `n_embd` either: 3,072 ≠ 2,304. Two
independently written engines for the same model family show the same
pattern, which is what makes the "deliberate, not a header bug" reading of
the Strata numbers the honest one. -/
theorem qsaWidth_ne_nEmbD : qsaWidth ≠ nEmbD := by
  decide

/-- The deployed fp8 program's attention output projection: the matvecs
`g_mv_q8_0_k3072_*` take the attention output (3,072 dims) and produce the
residual stream (2,304). Their q8_0 weight is 34 bytes per 32-element row, so
(3,072 · 2,304 / 32) · 34 = 7,520,256 bytes — exactly the `view<7520256xi8>`
the deployed program (sha256 `113c95b7…`) passes as the weight buffer at the
`g_mv_q8_0_k3072_t16_q8` launch sites. The width mismatch is live in our own
shipped code object, not just in a header. -/
def oProjWeightBytes : Nat := 7520256

theorem oProjWeightBytes_check :
    (qsaWidth * nEmbD) / 32 * 34 = oProjWeightBytes := by
  decide

end InklingMini

/-! ## 5. The SWA ring: their 1024-entry ring against our 1024 B/row -/

namespace SwaRing

/-- Strata's paged-KV page size in tokens, `kKvPageTokens`
(`engine/src/inkling2/ink_batch.h:14`). -/
def kvPageTokens : Nat := 64

/-- Strata's sliding-window default in positions, `swa_win`
(`ink_batch.h:210`); the model file may override it. -/
def strataSwaWin : Nat := 1024

/-- The R9700 fixed-SWA-ring value, as derived in `ink_hip_backend.hip.cpp`
lines 908–911 (the `r9700_ && cfg.fixed_swa_ring && !STRATA_INK_SWA_RING`
path): `swa_ring_ = (swa_win + kKvPageTokens - 1) / kKvPageTokens *
kKvPageTokens` — the window rounded up to whole 64-token pages; the member's
initial value (line 9991) is 1024. This is `WaveTheorem.AMD.alignUp`.

**Not the default configuration.** In FAST mode `fixed_swa_ring` defaults to
`false` (`STRATA_INK_R9700_FIXED_SWA`, cfg line 159; the cfg comment records
a measured quality regression without the margin) and the default ring is
`win + max(chunk, 64)` rounded (backend line 916; `1024 + 8192 = 9216` at
the default chunk, cfg line 165); in EXACT mode it activates automatically
for chunks > 512 (cfg line 176). A sibling halo path uses `win + 64`
(backend line 896). This theorem records one code path's value, flagged as
such: it is a statement about the fixed-ring path, not about what Strata
ships by default. -/
def strataSwaRing : Nat := alignUp kvPageTokens strataSwaWin

/-- Strata's per-visit page count for the default window (`max_swa_pages`). -/
def strataSwaMaxPages : Nat := strataSwaWin / kvPageTokens

theorem strataSwaRing_fixed : strataSwaRing = 1024 := by
  decide

theorem strataSwaMaxPages_16 : strataSwaMaxPages = 16 := by
  decide

/-- The deployed Inkling-2-Mini program's sliding window in tokens
(`%cWIN = 1024` in the deployed program; the 1,024 window in
MODEL-GEOMETRY.md). -/
def inklingSwaWindow : Nat := 1024

/-- Inside our own model: the 1,024-token window numerically equals the FP8
KV row width (1,024 B = 8 KV heads · 128 dims · 1 B). The two are different
quantities that happen to share a value. -/
theorem window_eq_fp8RowBytes : inklingSwaWindow = fp8RowBytes := by
  decide

/-- The cross-engine identity: Strata's fixed R9700 ring (1,024 *positions*)
equals the FP8 KV row width of the deployed program (1,024 *bytes*). The units
differ — a window constant against a byte width — so what the two engines
agree on is the 1,024 window, and the row-bytes = window equality is an
internal fact of our model, not a shared design decision. Note the fixed ring
is an opt-in configuration (`fixed_swa_ring`, off by default; see
`strataSwaRing`), so the corroboration is against one of Strata's ring paths,
not its default ring (1,024 + chunk). Strength: weak corroboration; two
independently written engines, one shape constant. -/
theorem window_eq_strataSwaRing : inklingSwaWindow = strataSwaRing := by
  decide

end SwaRing

/-! ## 6. Doc vs code: the header's default-off claim (CHECKED_FINITE) -/

namespace DocVsCode

/-- The documented default, as claimed in the header comment at line 3 of
`ink_hip_r9700_cfg.hpp` (tag v0.2.23; hash-bound copy in
`kernels/strata-r9700/evidence/`): "ALL switches are strictly OFF by default
(zero HIP calls, zero behavior change when STRATA_INK_R9700 is unset/0)". All
off, as a `Bool`: `false`. -/
def documentedDefaultOn : Bool := false

/-- The actual default, as the code says: `kDefaultOn = true` at line 57 of
the same file, used as the master switch's default by `master_env_on()`
(`parse_env_truthy("STRATA_INK_R9700", kDefaultOn)`), so that on a verified
R9700 with the environment unset the FAST subset (fp8_trunk, fp8_moe,
fused_rel_attn, spec_opt, cand_rows, prefill_chunk 8192) is on. -/
def codeDefaultOn : Bool := true

/-- The documented claim is REFUTED by the source: the two defaults are
different. Each encoded fact is `CHECKED_FINITE` — a direct reading of a
hash-bound finite file (lines 3 and 57 of `ink_hip_r9700_cfg.hpp`); the
inequality is machine-checked. The package manifest records the kernel-level
claims as not attempted; this refutation is about the documentation, not
about a kernel's behaviour. -/
theorem documented_default_refuted : documentedDefaultOn ≠ codeDefaultOn := by
  decide

end DocVsCode

end StrataR9700

end WaveTheorem.Campaign
