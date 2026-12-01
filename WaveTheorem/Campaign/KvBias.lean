import WaveTheorem.Campaign.KvQuantError

/-!
# WaveTheorem.Campaign.KvBias

The zero-point half of the quantised-KV specification: the **biased** 4-bit
code that the rdna4 global-KV record actually stores.

## Source semantics (exact)

From `[user-home]/research/rdna4-amd-infer/engine/kernels/ie_inkling_glob_q4kv.inc` (Inkling-2-Mini
Round 14 "Packed 4-Bit (Q4_0) Global-Only" KV record):

* each 32-element block stores 64 packed **unsigned** 4-bit nibbles `q` in
  `[0, 15]`, and the value of a nibble is `s * (q - 8)` — exact zero at
  `q = 8` (record-format header, lines 14-24);
* each block carries one f16 scale, `s = amax / 7.0f` with `amax` the block
  maximum absolute value (same header); the code computes
  `sh = (f16)(amax * (1.0f / 7.0f))` and widens it to f32 (lines 186-188);
* the quantiser (lines 184-196) rounds `x / s` to the signed integer `qi`,
  clamps the **signed** code to `[-8, 7]`
  (`if (qi > 7) qi = 7; if (qi < -8) qi = -8;`), and only then stores the
  unsigned nibble `qi + 8`.

## The gap this module closes

`KvQuantError` models the **unbiased** signed code: `quantize` plus
`dequantize q s = q * s`. That model cannot be composed with the record: the
record's value function is `(q - 8) * s`, not `q * s`, so `dequantize` applied
to a stored nibble is `8 * s` too high, and a value stored through `quantize`
without the bias shift does not come back from the same nibble. This module
carries the bias: `dequant4 q s = (q - 8) * s` is the record's value function,
and `quantize4` clamps the **biased** code to `[0, 15]`. That equals the
kernel's order (clamp the signed code to `[-8, 7]`, then add 8): clamping
commutes with the `+8` shift, and `clamp_shift` / `quantize4_eq_signed` below
prove it.

## What the hypotheses mean

`quantize4_eq` proves `-8 * s ≤ x ≤ 7 * s` is a **sufficient** no-clamp range.
`quantize4_eq_iff` proves the band is **exact**, not merely sufficient: for
`s > 0`

    quantize4 x s = quantize x s + 8  ↔  -17 * s ≤ 2 * x ∧ 2 * x < 15 * s

i.e. `-8.5 * s ≤ x < 7.5 * s` written in doubled integers, so the half-scale
offset is not rounded away. The lower bound is attained exactly at even `s`
(`s / 2` is exact there) and the upper bound is never attained, which is why the
band is closed below and open above. Inside it the kernel's clamp is a no-op,
`quantize4 x s = quantize x s + 8`, and the round trip
`dequant4 (quantize4 x s) s - x` satisfies the same half-scale bound
`KvQuantError` proves for the unbiased code. Outside it the clamp fires and
no half-scale bound holds (`bias_is_necessary` exhibits this: at scale 1,
`x = -100` stores nibble 0, value -8, error 92).

## What is not claimed

As in `KvQuantError`, the scale is an **integer** in this model and the round
is "add `s / 2`, floor-divide." The kernel's scale is the f16 number
`(f16)(amax * (1.0f / 7.0f))` and its round is `__builtin_roundf`, which clang
lowers to `llvm.round.f32` (half away from zero), on f32. **No fp16/f32 arithmetic is claimed here**; the gap between that
arithmetic and the integer model is a separate, named obligation.
-/

namespace WaveTheorem.Campaign

/-! ## The biased 4-bit code -/

/-- Quantise `x` against a positive integer scale `s` to the biased 4-bit
code: the unbiased round-to-nearest `quantize x s`, shifted by the zero point
`+8`, clamped to the unsigned nibble range `[0, 15]`. This is the kernel's
order — clamp the signed code to `[-8, 7]`, then add 8 — since clamping
commutes with the shift. -/
def quantize4 (x s : Int) : Int := clamp 0 15 (quantize x s + 8)

/-- The record's value function: the unsigned nibble `q` represents
`(q - 8) * s`, exact zero at `q = 8`. -/
def dequant4 (q s : Int) : Int := (q - 8) * s

/-! ## The clamp -/

/-- Clamping commutes with the `+8` bias: the biased code clamped to `[0,15]`
is the signed code clamped to `[-8,7]`, then shifted. This is the bridge between
the record's unsigned nibble and the kernel's signed clamp. -/
theorem clamp_shift (c : Int) : clamp 0 15 (c + 8) = clamp (-8) 7 c + 8 := by
  unfold clamp
  by_cases h1 : c < -8
  · have h2 : c + 8 ≤ 0 := by omega
    have h3 : c + 8 ≤ 15 := by omega
    have h4 : c ≤ 7 := by omega
    have h5 : c ≤ -8 := by omega
    rw [Int.min_eq_right h3, Int.max_eq_left h2,
        Int.min_eq_right h4, Int.max_eq_left h5]
    omega
  · by_cases h2 : 7 < c
    · have h3 : 15 ≤ c + 8 := by omega
      have h5 : 7 ≤ c := by omega
      rw [Int.min_eq_left h3, Int.max_eq_right (by decide : (0:Int) ≤ 15),
          Int.min_eq_left h5, Int.max_eq_right (by decide : (-8:Int) ≤ 7)]
      omega
    · have h3 : 0 ≤ c + 8 := by omega
      have h4 : c + 8 ≤ 15 := by omega
      have h5 : c ≤ 7 := by omega
      have h6 : (-8 : Int) ≤ c := by omega
      rw [Int.min_eq_right h4, Int.max_eq_right h3,
          Int.min_eq_right h5, Int.max_eq_right h6]

/-- `quantize4` is the kernel's order: clamp the signed code, then add the
zero point. -/
theorem quantize4_eq_signed (x s : Int) :
    quantize4 x s = clamp (-8) 7 (quantize x s) + 8 := by
  unfold quantize4
  rw [clamp_shift]

/-- A clamped value that was already inside `[lo, hi]` is unchanged. -/
theorem clamp_of_in_range {lo hi x : Int} (hlo : lo ≤ x) (hhi : x ≤ hi) :
    clamp lo hi x = x := by
  unfold clamp
  rw [Int.min_eq_right hhi, Int.max_eq_right hlo]

/-! ## The no-clamp range -/

/-- Inside the no-clamp range `-8 * s ≤ x ≤ 7 * s` the biased code is exactly
the unbiased round shifted by 8: the clamp to `[0, 15]` fires on neither side.
Lower side: `-8 ≤ (x + s/2) / s` from `-8 * s ≤ x` and `0 ≤ s / 2`; upper
side: `(x + s/2) / s < 8` from `x ≤ 7 * s` and `s / 2 < s`. -/
theorem quantize4_eq (x s : Int) (hs : 0 < s) (hlo : -8 * s ≤ x) (hhi : x ≤ 7 * s) :
    quantize4 x s = quantize x s + 8 := by
  unfold quantize4
  have hz : 0 ≤ s / 2 := by
    rw [Int.le_ediv_iff_mul_le (c := 2) (by decide)]
    omega
  have hlo2 : -8 ≤ (x + s / 2) / s := by
    rw [Int.le_ediv_iff_mul_le hs]
    omega
  have hhi2 : (x + s / 2) / s < 8 := by
    have hs2 : s / 2 < s := by
      have h := two_mul_div_two_le s
      omega
    rw [Int.ediv_lt_iff_lt_mul hs]
    omega
  have h0 : 0 ≤ quantize x s + 8 := by
    unfold quantize
    omega
  have h15 : quantize x s + 8 ≤ 15 := by
    unfold quantize
    omega
  exact clamp_of_in_range h0 h15

/-- The no-clamp band is **exact**, not merely sufficient: for `s > 0`

    quantize4 x s = quantize x s + 8  ↔  -17 * s ≤ 2 * x ∧ 2 * x < 15 * s

which is `-8.5 * s ≤ x < 7.5 * s` in doubled integers. `quantize4_eq` proves the
narrower `-8 * s ≤ x ≤ 7 * s` is sufficient; this is the converse — no `x` outside
the band escapes the clamp either.

Both directions go through the same two division lemmas rather than being
weakened to one side: `Int.le_ediv_iff_mul_le hs` turns `-8 ≤ (x + s/2) / s` into
`-8 * s ≤ x + s/2`, `Int.ediv_lt_iff_lt_mul` (divisor `s`, other side `8`) turns
`(x + s/2) / s < 8` into `x + s/2 < 8 * s`, and each bracket's doubled form is
`two_mul_div_two_le s` — the fact that `2 * (s/2)` is `s` for even `s` and `s - 1`
for odd `s`. That one-unit gap is exactly the asymmetry of the band: the lower
endpoint `-17 * s / 2` is attained exactly when `s` is even (for odd `s` it is not
even an integer, so `x = (-17 * s + 1) / 2` is the smallest code that escapes the
clamp), whereas the upper side is strict: at `x = 15 * s / 2` — an integer exactly
when `s` is even — the unbiased round is `8`, whose biased code `16` clamps to `15`. -/
theorem quantize4_eq_iff (x s : Int) (hs : 0 < s) :
    (quantize4 x s = quantize x s + 8) ↔ (-17 * s ≤ 2 * x ∧ 2 * x < 15 * s) := by
  constructor
  · -- the code is unbiased only if `x` sits inside the band
    intro h
    unfold quantize4 at h
    have h0 : 0 ≤ quantize x s + 8 := by
      rw [← h]
      exact Int.le_max_left _ _
    have h15 : quantize x s + 8 ≤ 15 := by
      rw [← h]
      exact Int.max_le.mpr ⟨by decide, Int.min_le_left _ _⟩
    have hA : 2 * (s / 2) ≤ s := two_mul_div_two_le s
    have hlo : -8 ≤ quantize x s := by omega
    have hhi : quantize x s < 8 := by omega
    have hlow : -8 * s ≤ x + s / 2 := by
      rw [← Int.le_ediv_iff_mul_le (a := -8) (b := x + s / 2) (c := s) hs]
      exact hlo
    have hup : x + s / 2 < 8 * s := by
      rw [← Int.ediv_lt_iff_lt_mul (a := x + s / 2) (b := 8) (c := s) hs]
      exact hhi
    exact ⟨by omega, by omega⟩
  · -- and inside the band the clamp fires on neither side
    rintro ⟨hbandL, hbandR⟩
    have hA : 2 * (s / 2) ≤ s := two_mul_div_two_le s
    have hlo2 : -8 ≤ (x + s / 2) / s := by
      rw [Int.le_ediv_iff_mul_le hs]
      omega
    have hhi2 : (x + s / 2) / s < 8 := by
      rw [Int.ediv_lt_iff_lt_mul hs]
      omega
    have h0 : 0 ≤ quantize x s + 8 := by
      unfold quantize
      omega
    have h15 : quantize x s + 8 ≤ 15 := by
      unfold quantize
      omega
    exact clamp_of_in_range h0 h15

/-- The biased round trip satisfies the same half-scale bound as the unbiased
one, on the no-clamp range: `-(s/2) ≤ dequant4 (quantize4 x s) s - x ≤ s/2`.
The `+8` shift and the `-8` zero point cancel before the scale is applied, so
this is `quantize_dequantize_error` with the bias pushed through. -/
theorem quantize4_dequant4_error (x s : Int) (hs : 0 < s) (hlo : -8 * s ≤ x) (hhi : x ≤ 7 * s) :
    -(s / 2) ≤ dequant4 (quantize4 x s) s - x ∧
    dequant4 (quantize4 x s) s - x ≤ s / 2 := by
  rw [quantize4_eq x s hs hlo hhi]
  have hb : dequant4 (quantize x s + 8) s = dequantize (quantize x s) s := by
    unfold dequant4 dequantize
    rw [Int.add_sub_cancel]
  rw [hb]
  exact quantize_dequantize_error x s hs

/-- Outside the no-clamp range the clamp fires and the bound is void: at scale
1, `x = -100` rounds to `-100`, the biased code `-92` clamps to `0`, the
record's value is `(0 - 8) * 1 = -8`, and the error is `92`, far above
`s / 2 = 0`. This is why the error theorem carries the range hypothesis
rather than citing the clamp. -/
theorem bias_is_necessary :
    not (dequant4 (quantize4 (-100) 1) 1 - (-100) ≤ 1 / 2) := by
  decide

end WaveTheorem.Campaign
