import WaveTheorem.Campaign.KvBias
import WaveTheorem.Campaign.KvRound

/-!
# WaveTheorem.Campaign.KvRoundBias

The **composition** the rdna4 global-KV kernel actually performs, put together
from the two existing models.

## Source semantics (exact)

From `[user-home]/research/rdna4-amd-infer/engine/kernels/ie_inkling_glob_q4kv.inc`
(Inkling-2-Mini Round 14 "Packed 4-Bit (Q4_0) Global-Only" KV record), the store
path quantises one element in three steps and nothing else:

```
  int qi = (s != 0.0f) ? (int)__builtin_roundf(x / s) : 0;   // line 191
  if (qi > 7) qi = 7;                                          // line 192
  if (qi < -8) qi = -8;                                        // line 193
  const u32 q4 = (u32)(qi + 8);                                // line 194
```
and the loader (lines 124-127) reconstructs the value as
`s * (float)((int)q - 8)` for the stored nibble `q`.

So the order is: **round half away from zero** (`__builtin_roundf`, modelled by
`KvRound.quantizeHalfAway`), **clamp the signed code to `[-8, 7]`**, **add the
zero point 8** to obtain the nibble, and **dequantise as `(q - 8) * s`**
(`KvBias.dequant4`).

## The gap this module closes

`KvBias` composes the **floor** rounder (`KvQuantError.quantize`) with the bias,
and `KvRound` models the **half-away** rounder but never composes it with
anything: it has no clamp and no zero point. Neither module therefore describes
what the kernel computes. `quantize4R`/`dequant4R` here are that composition —
the `R` spelling marks the *roundf* variant, so it can coexist with
`KvBias.quantize4` (the floor variant) rather than overwrite it:

    quantize4R x s := clamp 0 15 (quantizeHalfAway x s + 8)
    dequant4R q s  := dequant4 q s          -- (q - 8) * s

## What is claimed

* `quantize4R_mem`: the code is always a nibble in `[0, 15]`;
* `quantize4R_eq_of_inRange`: on the band `-17 * s < 2 * x < 15 * s` (with
  `0 < s`) the clamp is a no-op, so `quantize4R x s = quantizeHalfAway x s + 8`.
  Both bounds are **strict** here, unlike `KvBias.quantize4_eq_iff`, whose floor
  band is `-17 * s ≤ 2 * x` — closed below. The reason is the tie rule, not the
  clamp: at `2 * x = -17 * s` (possible exactly when `s` is even) the half-away
  rule rounds `x / s = -8.5` to `-9`, which clamps to `-1`+8 = `7 ≠ -1 + 8`; the
  floor rule rounds the same value to `-8` and does not clamp. `halfAway_range_of_band`
  proves `-8 ≤ quantizeHalfAway x s ≤ 7` from the band, which is the whole
  content of the equality;
* `quantize4R_error_of_inRange`: `|dequant4R (quantize4R x s) s - x| ≤ s / 2`
  under the same hypotheses, obtained by pushing the `+8` through `dequant4R`
  (the zero point cancels) and citing `KvRound.quantizeHalfAway_error`;
* `quantize4R_tie_witness`: the code the kernel really stores at the negative
  half-tie `(-1, 2)` — `quantize4R (-1) 2 = 7`, reconstructing `-2` with error
  `1 = s/2` — beside the code the floor model stores, `quantize4 (-1) 2 = 8`,
  reconstructing `0` with the same error. Two models, two stored nibbles, one
  input value;
* `quantize4R_eq_of_not_neg_tie`: the two quantisers agree at every `(x, s)`
  that is not a negative half-tie. The hypothesis
  `¬ ∃ k ≤ 0, 2 * x = (2 * k - 1) * s` is *exact*, not a sufficient
  approximation: `neg_tie_of_emod_zero` proves that for `x < 0 < s` such a `k`
  exists exactly when `(2 * x + s) % (2 * s) = 0`, i.e. exactly when
  `quantizeHalfAway x s ≠ quantize x s`.

## What is not claimed

* floating point. Exactly as in `KvRound` and `KvBias` the scale is an integer;
  the kernel's `f16` scale and the `f32` quotient of `__builtin_roundf` are a
  separate, named obligation (`KvScale` covers the f16 *scale*, not the f32
  division and rounding);
* that any compiled kernel computes it — the binding to a code object is still
  the missing importer (`docs/02-TRUST.md` §3);
* a value outside the band: as in `KvBias.bias_is_necessary`, a clamped code
  leaves the half-scale bound, so `quantize4R_error_of_inRange` carries the
  range hypothesis instead of citing the clamp.

No Mathlib: `omega`, the `Int` division API and the `KvRound`/`KvBias` lemmas are
enough, and the axiom audit stays at the core set.
-/

namespace WaveTheorem.Campaign

/-! ## Absolute value without an `Abs` class -/

/-- Absolute value as an `Int`. Core Lean has only `Int.natAbs : Int → Nat`; the
`Abs` class that provides the `|x|` notation lives in Std/Mathlib, which this
project does not import, so `KvQuantError` and `KvScale` state their bounds
without an absolute value. This file needs the bound in the shape the kernel
contract quotes (`|dequant(quant x) - x| ≤ s/2`), so the function is defined
here rather than restating the two-sided form again. -/
def iabs (x : Int) : Int := if 0 ≤ x then x else -x

/-- The two-sided form implies the absolute-value form. -/
theorem iabs_le {e s : Int} (hlo : -(s / 2) ≤ e) (hhi : e ≤ s / 2) : iabs e ≤ s / 2 := by
  unfold iabs
  by_cases h : 0 ≤ e
  · rw [ite_eq_left h]
    exact hhi
  · rw [ite_eq_right h]
    omega

/-! ## The composition: `KvRound`'s round with `KvBias`'s zero point -/

/-- The 4-bit code the rdna4 kernel stores: `__builtin_roundf (x / s)` as modelled
by `KvRound.quantizeHalfAway`, clamped to the signed range `[-8, 7]` and shifted
by the zero point — written, as in `KvBias.quantize4`, as the clamp of the
**biased** code to `[0, 15]`, which `KvBias.clamp_shift` shows is the same order.
The `R` suffix marks the roundf (half-away) variant, so it coexists with
`KvBias.quantize4`, the floor variant, instead of replacing it. -/
def quantize4R (x s : Int) : Int := clamp 0 15 (quantizeHalfAway x s + 8)

/-- The record's value function for a code produced by `quantize4R`: `KvBias.dequant4`,
i.e. `(q - 8) * s`, exact zero at `q = 8`. -/
def dequant4R (q s : Int) : Int := dequant4 q s

/-! ## 1. The code is always a nibble -/

/-- Any input produces a storable nibble: `0 ≤ quantize4R x s ≤ 15` for every `x`
and every `s`, with no hypothesis on `s` at all — this is `clamp_nibble_range`
applied to the half-away code. -/
theorem quantize4R_mem (x s : Int) : 0 ≤ quantize4R x s ∧ quantize4R x s ≤ 15 :=
  clamp_nibble_range (quantizeHalfAway x s + 8)

/-! ## 2. The no-clamp band -/

/-- The band inside which the half-away code stays in `[-8, 7]`. Both sides are
strict, and both need the *doubling* of `s`: `-17 * s < 2 * x` bounds `-x` above by
`(17 * s - 1) / 2` — not by `-(-17 * s / 2)`, because `s / 2` is `s` rounded down —
and `2 * x < 15 * s` bounds `x` below `15 * s / 2` for the same reason.

* `x ≥ 0`: the rule is `quantize x s`; `0 ≤ x` and `0 ≤ s / 2` give `0 ≤` the code,
  and `2 * x < 15 * s` with `2 * (s/2) ≤ s` gives the code `< 8`, i.e. `≤ 7`.
* `x < 0`: the rule is `-quantize (-x) s`; `-x ≥ 1` gives `-7 ≤` the code, and
  `-17 * s < 2 * x` gives `2 * (-x) ≤ 17 * s - 1`, hence `quantize (-x) s ≤ 8`,
  i.e. `-8 ≤` the code. -/
theorem halfAway_range_of_band (x s : Int) (hs : 0 < s) (hlo : -17 * s < 2 * x)
    (hhi : 2 * x < 15 * s) : -8 ≤ quantizeHalfAway x s ∧ quantizeHalfAway x s ≤ 7 := by
  have hhalf : (0 : Int) ≤ s / 2 := by
    rw [Int.le_ediv_iff_mul_le (c := 2) (by decide)]
    omega
  have hA : 2 * (s / 2) ≤ s := two_mul_div_two_le s
  by_cases hx : 0 ≤ x
  · rw [quantizeHalfAway_of_nonneg x s hx]
    have hge : (0 : Int) ≤ quantize x s := by
      unfold quantize
      rw [Int.le_ediv_iff_mul_le hs]
      omega
    have hlt : quantize x s < 8 := by
      unfold quantize
      rw [Int.ediv_lt_iff_lt_mul hs]
      omega
    exact ⟨by omega, by omega⟩
  · have hnx : x < 0 := by omega
    rw [quantizeHalfAway_of_neg x s hnx]
    have hge : (0 : Int) ≤ quantize (-x) s := by
      unfold quantize
      rw [Int.le_ediv_iff_mul_le hs]
      omega
    have hle : quantize (-x) s ≤ 8 := by
      unfold quantize
      rw [Int.ediv_le_iff_le_mul (k := s) hs]
      have h1 : (2 : Int) * (-x) ≤ 17 * s - 1 := by omega
      omega
    exact ⟨by omega, by omega⟩

/-- On the band the clamp fires on neither side, so the composed code is the
half-away round plus the zero point. -/
theorem quantize4R_eq_of_inRange (x s : Int) (hs : 0 < s) (hlo : -17 * s < 2 * x)
    (hhi : 2 * x < 15 * s) : quantize4R x s = quantizeHalfAway x s + 8 := by
  have hr : -8 ≤ quantizeHalfAway x s ∧ quantizeHalfAway x s ≤ 7 :=
    halfAway_range_of_band x s hs hlo hhi
  unfold quantize4R
  exact clamp_of_in_range (by omega) (by omega)

/-! ## 3. The round-trip error -/

/-- Inside the band the round trip meets the half-scale obligation:
`|dequant4R (quantize4R x s) s - x| ≤ s / 2`. The `+8` in the code and the `-8`
in the value function cancel before the scale is applied, so the reconstruction
is `quantizeHalfAway x s * s` and the bound is `KvRound.quantizeHalfAway_error`
verbatim. -/
theorem quantize4R_error_of_inRange (x s : Int) (hs : 0 < s) (hlo : -17 * s < 2 * x)
    (hhi : 2 * x < 15 * s) : iabs (dequant4R (quantize4R x s) s - x) ≤ s / 2 := by
  obtain ⟨h1, h2⟩ := quantizeHalfAway_error x s hs
  have he : quantize4R x s = quantizeHalfAway x s + 8 := quantize4R_eq_of_inRange x s hs hlo hhi
  have h3 : dequant4R (quantize4R x s) s = dequantizeHalfAway (quantizeHalfAway x s) s := by
    unfold dequant4R dequant4 dequantizeHalfAway
    rw [he, Int.add_sub_cancel]
  exact iabs_le (by rw [h3]; exact h1) (by rw [h3]; exact h2)

/-! ## 4. The negative half-tie, in both models -/

/-- `(-1, 2)` — half of a scale `2` below zero — is the input where the two
quantisers disagree, and this is the pair of nibbles the two models would store
for the same byte:

* the kernel's rule (`quantize4R`) rounds `-1/2` away from zero to `-1`, stores
  the nibble `7`, and reconstructs `-2`;
* the floor rule (`KvBias.quantize4`) rounds it toward `+∞` to `0`, stores the
  nibble `8`, and reconstructs `0`.

Both reconstructions are exactly `1 = s / 2` away from `-1`, which is the
half-scale bound being attained. `KvRound.tie_differs` proves the underlying
`-1` versus `0`; this is what the record stores as a consequence. -/
theorem quantize4R_tie_witness :
    quantize4R (-1) 2 = 7 ∧ quantize4 (-1) 2 = 8 ∧
    dequant4R 7 2 = -2 ∧ dequant4R 8 2 = 0 ∧
    iabs (dequant4R (quantize4R (-1) 2) 2 - (-1)) = 2 / 2 ∧
    iabs (dequant4R (quantize4 (-1) 2) 2 - (-1)) = 2 / 2 := by
  decide

/-! ## 5. Agreement everywhere except a negative half-tie -/

/-- `a % n = 0` says exactly that `n * (a / n) = a`; this is the
`Int.ediv_emod_unique` characterisation with the remainder pinned to `0`, and it
is what lets a divisibility hypothesis be turned into a multiplication the
`ediv_cancel` lemmas consume. -/
theorem ediv_mul_of_emod_zero (a n : Int) (hn : 0 < n) (h : a % n = 0) :
    n * (a / n) = a := by
  have h1 : (0 : Int) + n * (a / n) = a ∧ (0 : Int) ≤ 0 ∧ (0 : Int) < n :=
    (Int.ediv_emod_unique (a := a) (b := n) (r := 0) (q := a / n) hn).mp ⟨rfl, h⟩
  omega

/-- `(2 * k - 1) * s + s = (2 * s) * k`: the doubled numerator of a half-tie,
arranged so `Int.mul_ediv_cancel_left` consumes it. -/
theorem halfTie_num (k s : Int) : (2 * k - 1) * s + s = (2 * s) * k := by
  rw [Int.sub_mul, Int.one_mul, Int.mul_right_comm]
  omega

/-- The quotient of `n - a` by a positive `n` when `a` is **not** a multiple of
`n`: the remainder `n - (a % n)` is a valid non-negative remainder below `n`, so
the quotient is exactly `-(a / n)`. This is the one place where the two rounding
rules can differ at all — when `a` *is* a multiple of `n` the quotient is
`-(a / n) + 1` instead, which is the half-tie. -/
theorem ediv_sub_self_of_ne (a n : Int) (hn : 0 < n) (h : a % n ≠ 0) :
    (n - a) / n = -(a / n) := by
  have hpr : (a % n) + n * (a / n) = a ∧ 0 ≤ a % n ∧ a % n < n :=
    (Int.ediv_emod_unique (a := a) (b := n) (r := a % n) (q := a / n) hn).mp ⟨rfl, rfl⟩
  have hnm : n * (-(a / n)) = -(n * (a / n)) := Int.mul_neg n (a / n)
  have h1 : (n - a) / n = -(a / n) ∧ (n - a) % n = n - a % n :=
    (Int.ediv_emod_unique (a := n - a) (b := n) (r := n - a % n) (q := -(a / n)) hn).mpr
      ⟨by rw [hnm]; omega, by omega, by omega⟩
  exact h1.1

/-- The exactness direction for `x < 0`: if `(2 * x + s) % (2 * s) = 0` then
`2 * x = (2 * k - 1) * s` with `k := (2 * x + s) / (2 * s) ≤ 0`, i.e. `x` is a
negative half-tie in the sense of `KvRound.tie_differs_general`. Conversely every
such `k` makes that remainder `0`, so the condition is an equality test on the
doubled value, not an approximation of it. -/
theorem neg_tie_of_emod_zero (x s : Int) (hs : 0 < s) (hx : x < 0)
    (hz : (2 * x + s) % (2 * s) = 0) : ∃ k : Int, k ≤ 0 ∧ 2 * x = (2 * k - 1) * s := by
  have h2s : (0 : Int) < 2 * s := by omega
  have hmul : (2 * s) * ((2 * x + s) / (2 * s)) = 2 * x + s :=
    ediv_mul_of_emod_zero (2 * x + s) (2 * s) h2s hz
  have heq : (2 : Int) * x = (2 * ((2 * x + s) / (2 * s)) - 1) * s := by
    rw [Int.sub_mul, Int.one_mul, Int.mul_right_comm (2 : Int) ((2 * x + s) / (2 * s)) s, hmul]
    exact (Int.add_sub_cancel ((2 : Int) * x) s).symm
  have hkle : (2 * x + s) / (2 * s) ≤ 0 := by
    by_cases hk : (2 * x + s) / (2 * s) ≤ 0
    · exact hk
    · have h1 : (1 : Int) ≤ (2 * x + s) / (2 * s) := by omega
      have hpos : (0 : Int) < (2 * ((2 * x + s) / (2 * s)) - 1) * s :=
        Int.mul_pos (by omega : (0 : Int) < 2 * ((2 * x + s) / (2 * s)) - 1) hs
      have hx' : (0 : Int) < 2 * x := by rw [heq]; exact hpos
      omega
  exact ⟨(2 * x + s) / (2 * s), hkle, heq⟩

/-- Away from a negative half-tie the two rounding rules compute the **same**
integer at a negative value: `quantizeHalfAway x s = quantize x s`. Write the
two rules in their doubled forms — `quantize x s = (2x + s) / (2s)` and
`quantizeHalfAway x s = -(2·(-x) + s) / (2s)` — and note `2·(-x) + s = 2s - (2x + s)`.
If `(2x + s) % (2s) ≠ 0`, `ediv_sub_self_of_ne` gives
`(2s - (2x + s)) / (2s) = -((2x + s) / (2s))`, so the two are equal. If the
remainder **is** `0`, `neg_tie_of_emod_zero` produces the witness that the
hypothesis `h` forbids, and that branch closes by contradiction rather than by
weakening the claim. -/
theorem halfAway_eq_quantize_of_not_neg_tie (x s : Int) (hs : 0 < s) (hx : x < 0)
    (h : ¬ ∃ k : Int, k ≤ 0 ∧ 2 * x = (2 * k - 1) * s) :
    quantizeHalfAway x s = quantize x s := by
  have h2s : (0 : Int) < 2 * s := by omega
  rw [quantizeHalfAway_of_neg x s hx, quantize_eq_scaled (-x) s hs, quantize_eq_scaled x s hs]
  rw [show (2 : Int) * (-x) + s = (2 * s) - (2 * x + s) by omega]
  by_cases hz : (2 * x + s) % (2 * s) = 0
  · exact absurd (neg_tie_of_emod_zero x s hs hx hz) h
  · rw [ediv_sub_self_of_ne (2 * x + s) (2 * s) h2s hz]
    omega

/-- The two 4-bit quantisers agree exactly away from negative half-ties: for
`0 < s` and `¬ ∃ k ≤ 0, 2 * x = (2 * k - 1) * s`, `quantize4R x s = quantize4 x s`.
For `x ≥ 0` the hypothesis is vacuous — `KvRound.quantizeHalfAway_of_nonneg` makes
the two rounds identical — and for `x < 0` it is exactly what
`halfAway_eq_quantize_of_not_neg_tie` needs. Together with
`KvRound.tie_differs_general` and `quantize4R_tie_witness` this locates the
entire difference between the two models at the negative half-ties, instead of
leaving it as an argument. -/
theorem quantize4R_eq_of_not_neg_tie (x s : Int) (hs : 0 < s)
    (h : ¬ ∃ k : Int, k ≤ 0 ∧ 2 * x = (2 * k - 1) * s) : quantize4R x s = quantize4 x s := by
  by_cases hx : 0 ≤ x
  · unfold quantize4R quantize4
    rw [quantizeHalfAway_of_nonneg x s hx]
  · unfold quantize4R quantize4
    rw [halfAway_eq_quantize_of_not_neg_tie x s hs (by omega) h]

end WaveTheorem.Campaign
