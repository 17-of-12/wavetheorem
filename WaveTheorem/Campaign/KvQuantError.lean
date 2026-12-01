import WaveTheorem.Campaign.KvGroup

/-!
# WaveTheorem.Campaign.KvQuantError

The arithmetic half of the quantised-KV specification: what a scale buys, and
what it costs.

`KvGroup` fixes *where* a code and its scale live. This module fixes *what the
code means*: round-to-nearest quantisation against a positive scale `s`, the
reconstruction `q * s`, and the half-scale error bound (ties toward `+∞`; the
attained set is `[-s/2, s/2]` for odd `s` and `(-s/2, s/2]` for even `s`)

    -(s/2) ≤ dequantize (quantize x s) s - x ≤ s/2

for every integer `x`. That is the statement `|dequant(quant x) - x| ≤ s/2`
written without an absolute-value function, so it also covers the sign and the
integer truncation exactly.

Two things are deliberately separate from it:

* **Clamping.** A code outside the format's range is clamped, and a clamped code
  no longer satisfies the bound (it can only make the error larger). The clamp
  range lemmas are here; the error theorem is stated for the unclamped round,
  which is the honest hypothesis.
* **Floating point.** `s` is an integer scale in this model. An f16 scale is a
  rational value; the gap between "the scale is an integer" and "the scale is
  the f16 number the kernel loads" is a separate, named obligation. This module
  does not claim it.

No Mathlib: `omega`, `Int.ediv_mul_le` and `Int.lt_ediv_add_one_mul_self` are
enough, and the axiom audit stays at the core set.
-/

namespace WaveTheorem.Campaign

/-! ## Round-to-nearest against an integer scale -/

/-- Round-to-nearest: add half a scale before the integer division. Euclidean
division (`Int.ediv`) makes this round-to-nearest for negative `x` as well;
ties go toward `+∞`. -/
def quantize (x s : Int) : Int := (x + s / 2) / s

/-- Reconstruct the value the code represents. -/
def dequantize (q s : Int) : Int := q * s

/-- Floor division by two never exceeds the value: `2 * (s/2) ≤ s`. -/
theorem two_mul_div_two_le (s : Int) : 2 * (s / 2) ≤ s := by
  have h := Int.ediv_mul_le (a := s) (b := 2) (by decide)
  rw [Int.mul_comm] at h
  exact h

/-- The rounded quotient lands on the correct side of the two division
bounds: the reconstruction is at most `x + s/2` and the next code is above it. -/
theorem quantize_rounds (x s : Int) (hs : 0 < s) :
    quantize x s * s ≤ x + s / 2 ∧ x + s / 2 < quantize x s * s + s := by
  unfold quantize
  constructor
  · exact Int.ediv_mul_le _ (by omega : s ≠ 0)
  · have h := Int.lt_ediv_add_one_mul_self (a := x + s / 2) (b := s) hs
    rw [Int.add_mul, Int.one_mul] at h
    exact h

/-- Round-to-nearest round trip: the reconstruction is within half a scale of
the input, up to the tie rule. This is the error bound the KV quantiser owes, stated
in integers so the floor division is included rather than hidden in a real
number. -/
theorem quantize_dequantize_error (x s : Int) (hs : 0 < s) :
    -(s / 2) ≤ dequantize (quantize x s) s - x ∧
    dequantize (quantize x s) s - x ≤ s / 2 := by
  obtain ⟨hlo, hhi⟩ := quantize_rounds x s hs
  have hA : 2 * (s / 2) ≤ s := two_mul_div_two_le s
  unfold dequantize
  constructor <;> omega

/-! ## Code clamping

The quantiser above is unbounded. A format clamps the code to its range
(`[-127, 127]` for int8, `[0, 15]` for a 4-bit nibble), and a clamped code is
outside the round-trip bound. The clamp lemmas below are what a kernel contract
has to cite; the error theorem above is what it must *not* cite once clamping
can fire.
-/

/-- Clamp `x` into `[lo, hi]`. -/
def clamp (lo hi x : Int) : Int := max lo (min hi x)

/-- A clamped value is always inside the closed interval. -/
theorem clamp_bounds (lo hi x : Int) (h : lo ≤ hi) :
    lo ≤ clamp lo hi x ∧ clamp lo hi x ≤ hi := by
  unfold clamp
  constructor
  · exact Int.le_max_left _ _
  · exact Int.max_le.mpr ⟨h, Int.min_le_left _ _⟩

/-- The int8 code range used by the Radiance-style cache. -/
theorem clamp_int8_range (x : Int) :
    -127 ≤ clamp (-127) 127 x ∧ clamp (-127) 127 x ≤ 127 :=
  clamp_bounds _ _ _ (by decide)

/-- The unsigned 4-bit code range used by the grouped nibble record. -/
theorem clamp_nibble_range (x : Int) :
    0 ≤ clamp 0 15 x ∧ clamp 0 15 x ≤ 15 :=
  clamp_bounds _ _ _ (by decide)

/-- A clamped code is outside the bound: `x = 1000` at scale 1 quantises to
1000, clamps to 127, and the reconstruction is 873 below the input. This is why
the error theorem is stated for the unclamped round and a contract must carry
the range evidence separately. -/
theorem clamp_can_break_lower_bound :
    ¬ (-(1 : Int) / 2 ≤
        dequantize (clamp (-127) 127 (quantize 1000 1)) 1 - 1000) := by
  decide

end WaveTheorem.Campaign
