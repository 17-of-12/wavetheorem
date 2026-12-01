import WaveTheorem.Campaign.KvQuantError

/-!
# WaveTheorem.Campaign.KvScale

WP-054: making the integer round-trip theorem of `KvQuantError` usable for a
scale that is not an integer.

`KvQuantError` quantises an integer `x` against an integer scale `s`. A real KV
scale is an f16 number, i.e. a dyadic rational. So the scale in the theorem and
the scale in the record are different objects, and `KvQuantError` names that gap
as an obligation it does not discharge. This module discharges the arithmetic
part of it.

A dyadic value is `num / den` with a positive denominator (`num : Int`,
`den : Nat`). Two of them — the value `x` and the scale `s` — are put over the
common denominator `x.den * s.den`:

    value  x.num / x.den  =  x.num * s.den  / (x.den * s.den)   → commonValue
    scale  s.num / s.den  =  s.num * x.den  / (x.den * s.den)   → commonScale

Quantising `x` against `s` is then *exactly* quantising the integer
`x.num * s.den` against the integer scale `s.num * x.den`: the numerator and the
scale of a rational number whose denominator is `x.den * s.den`. `roundsTo`
restates the half-scale bound in that common integer scale, and
`roundsTo_quantize` proves the `KvQuantError` round trip implies it.

What is claimed:

* for a positive integer scale the half-scale bound `|dequant (quant v) - v| ≤ s/2`
  holds in the common scale, i.e. `2 * |q * commonScale - commonValue| ≤
  commonScale` written without an absolute value, for every value and every
  positive integer scale;
* a positive f16-valued scale keeps that hypothesis: `commonScale x s` is positive
  whenever the scale's numerator is, because `x.den` is positive by the structure;
* `quantize X S = (2 * X + S) / (2 * S)` for every integer `X` and positive integer
  `S` (`quantize_eq_scaled`): the core integer formula and the rational
  `floor(X / S + 1/2)` are the same function, odd scales included.

What is **not** claimed:

* the f16 bit pattern itself. `Dyadic` is a numerator and a positive denominator;
  it does not model the 5-bit exponent, subnormals, rounding of `s.num / s.den`
  onto the f16 grid, or the two-byte encoding. "Every f16 number is a dyadic" is
  a separate obligation about the format, not something proved here;
* the quantisation of an f16 *value*: `x` here is a dyadic, so the input to
  `quantize` is the exact integer numerator `x.num * s.den`, not a value rounded
  into fp16 first;
* clamping (see `KvQuantError`: a clamped code leaves the bound) and any claim
  that a kernel computes this; the binding to a compiled program is still the
  missing importer.

No Mathlib: `Dyadic`, `omega` and the `KvQuantError` lemmas are enough, and the
axiom audit stays at the core set.
-/

namespace WaveTheorem.Campaign

/-! ## A dyadic number -/

/-- A dyadic rational as a numerator with a positive denominator. Every f16
number is of this shape with `den` a power of two, but this type does not model
the f16 format — only the exact rational value it denotes. -/
structure Dyadic where
  /-- Numerator, signed: an f16 mantissa times a power of two. -/
  num : Int
  /-- Denominator: `1` for an integer scale, a power of two for a real f16. -/
  den : Nat
  /-- Denominators are positive, so the fraction is well-formed. -/
  den_pos : 0 < den

/-! ## Putting a value and its scale over a common denominator -/

/-- The value `x.num / x.den` written with denominator `x.den * s.den`: its
numerator over that common denominator. -/
def commonValue (x s : Dyadic) : Int := x.num * (s.den : Int)

/-- The scale `s.num / s.den` written with denominator `x.den * s.den`: its
numerator over that common denominator. Positive whenever the scale is. -/
def commonScale (x s : Dyadic) : Int := s.num * (x.den : Int)

/-- `q` rounds `x` against the scale `s` iff `q` is a nearest code to `x` in the
common integer scale `commonScale x s`: the reconstruction `q * commonScale x s`
is at most half a common scale below and above the value `commonValue x s`,
written twice to avoid a division (and so avoid a rounding of the half scale). -/
def roundsTo (x s : Dyadic) (q : Int) : Prop :=
  2 * (q * commonScale x s - commonValue x s) <= commonScale x s /\
  2 * (commonValue x s - q * commonScale x s) <= commonScale x s

/-! ## The scale hypothesis survives the change of denominator -/

/-- An f16-valued scale stays a positive scale after moving to the common
denominator: `s.num * x.den` is positive because the scale's numerator is and
`x.den` is positive by the shape of `Dyadic`. This is the hypothesis
`quantize_dequantize_error` needs, which is the whole reason the two modules
could not be joined before. -/
theorem commonScale_pos (x s : Dyadic) (hs : 0 < s.num) : 0 < commonScale x s := by
  unfold commonScale
  exact Int.mul_pos hs (Int.natCast_pos.mpr x.den_pos)

/-! ## The integer round trip *is* the dyadic round trip -/

/-- Quantising the dyadic value `x` against the dyadic scale `s` — i.e.
quantising `x.num * s.den` against `s.num * x.den`, the pair over the common
denominator `x.den * s.den` — yields a code that satisfies the half-scale bound
of `roundsTo`. This is `KvQuantError.quantize_dequantize_error` applied to the
common numerator and scale, with the products left as products: the claim is the
bound in the integer scale, not an evaluation of `quantize`. -/
theorem roundsTo_quantize (x s : Dyadic) (hs : 0 < s.num) :
    roundsTo x s (quantize (commonValue x s) (commonScale x s)) := by
  have h :=
    quantize_dequantize_error (commonValue x s) (commonScale x s) (commonScale_pos x s hs)
  have hA := two_mul_div_two_le (commonScale x s)
  unfold dequantize at h
  unfold roundsTo
  omega

/-! ## The integer formula *is* the rational round-to-nearest -/

/-- The bridge from the core integer formula to the rational round-to-nearest
`floor(X / S + 1/2)`, including odd scales — the part of the f16 dyadic reduction
that is not a restatement.

`KvQuantError.quantize X S` is `(X + S/2) / S`: it adds the *integer* half of the
scale, which for an odd `S` is `(S-1)/2`, one less than the exact half. The
rational reading `floor(X / S + 1/2)` has no such rounding — `X/S + 1/2` is
`(2X + S) / (2S)` exactly — and the two agree for every `X` and every positive
`S`: this theorem rewrites the core formula as `(2X + S) / (2S)`, the same
rounding performed in the doubled scale where the half scale *is* exact.

Why the odd case is the content: `2 * (S/2)` is `S` for even `S` and `S - 1` for
odd `S`, so the bracket `q * S ≤ X + S/2 < (q+1) * S` that defines `q` and the
doubled bracket `q * (2S) ≤ 2X + S < (q+1) * (2S)` differ by exactly that one.
Both doubled bounds are proved rather than weakened (`two_mul_div_two_le` gives
`2 * (S/2) ≤ S` for the lower side, `Int.lt_ediv_mul` gives `S ≤ 2 * (S/2) + 1`
for the upper side), and `Int.le_antisymm` on the two bracketings closes it. This
is what makes the `roundsTo_quantize` reduction above faithful for a scale whose
common-denominator value is an arbitrary integer, odd ones included, instead of
repeating the same integer statement in a different denominator. -/
theorem quantize_eq_scaled (X S : Int) (hS : 0 < S) :
    quantize X S = (2 * X + S) / (2 * S) := by
  -- `q := quantize X S`, and the code the doubled scale produces, `(2X + S) / (2S)`.
  have hS2 : 0 < 2 * S := by omega
  have hS2n : (2 : Int) * S ≠ 0 := by omega
  -- the two integer halves of `S`: the floor and the ceiling of `S/2`, so the gap
  -- between them is the parity of `S` and nothing else.
  have hA : 2 * (S / 2) ≤ S := two_mul_div_two_le S
  have hB : S ≤ 2 * (S / 2) + 1 := by
    have h := Int.lt_ediv_mul (a := S) (b := 2) (by decide : (0 : Int) < 2)
    rw [Int.mul_comm] at h
    omega
  -- the bracket that defines `q` at scale `S`
  obtain ⟨hlo, hhi⟩ := quantize_rounds X S hS
  -- the same bracket at the doubled scale: `2 * (q * S)` is `q * (2S)`, and
  -- `(q + 1) * (2S)` is `2 * (q * S) + 2S`, so both sides keep the same atom.
  have hmul : quantize X S * (2 * S) = 2 * (quantize X S * S) := by
    rw [Int.mul_comm (quantize X S) (2 * S), Int.mul_assoc (2 : Int) S (quantize X S),
        Int.mul_comm S (quantize X S)]
  have h2lo : quantize X S * (2 * S) ≤ 2 * X + S := by
    rw [hmul]
    omega
  have h2hi : 2 * X + S < (quantize X S + 1) * (2 * S) := by
    rw [Int.add_mul (quantize X S) 1 (2 * S), Int.one_mul (2 * S), hmul]
    omega
  -- the doubled scale's own quotient, bracketed the same way
  have hq' : 2 * X + S < ((2 * X + S) / (2 * S) + 1) * (2 * S) :=
    Int.lt_ediv_add_one_mul_self (2 * X + S) hS2
  have hq'lo : (2 * X + S) / (2 * S) * (2 * S) ≤ 2 * X + S :=
    Int.ediv_mul_le (2 * X + S) hS2n
  -- both codes sit in the same bracket at scale `2S`, so they are equal
  apply Int.le_antisymm
  · exact Int.le_of_lt_add_one ((Int.mul_lt_mul_right hS2).mp (Int.lt_of_le_of_lt h2lo hq'))
  · exact Int.le_of_lt_add_one ((Int.mul_lt_mul_right hS2).mp (Int.lt_of_le_of_lt hq'lo h2hi))

end WaveTheorem.Campaign
