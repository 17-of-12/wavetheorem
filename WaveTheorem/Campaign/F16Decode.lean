import WaveTheorem.Campaign.KvScale

/-!
# WaveTheorem.Campaign.F16Decode

Bit-level decoding of a 16-bit IEEE binary16 (f16) bit pattern into an exact
dyadic integer pair.  No IEEE float arithmetic, no rounding, no NaN payloads:
`f16Decode bits` reads the 1 sign bit, 5 exponent bits and 10 mantissa bits of
`bits` and returns the represented value as a reduced pair `(num, den)` with
`den` a power of two; the `exp = 31` patterns (infinity and NaN) decode to
`none`. The intended domain is `bits < 2^16`; larger inputs are truncated by the
field extraction. Negative zero (`0x8000`) decodes to `(0, 1)`, the same pair as
`0x0000`: the pair representation has one zero, so the sign of zero is not
preserved.

This is what the Q4_0 KV scale needs (WP-059): the engine stores each group
scale as a 2-byte f16 (a `u32` bit-cast to `f16` in
`ie_inkling_glob_q4kv.inc`). A reduced integer pair with a power-of-two
denominator is a `Dyadic`, but the scale-positivity side condition is the
caller's: `f16Decode 0x0000 = (0, 1)` and `f16Decode 0xBC00 = (-1, 1)`, so this
module does not prove `0 < s.num` for an arbitrary pattern. The engine's scale
is nonnegative by construction (a nonnegative `amax`); `KvScale.roundsTo_quantize`
takes `0 < s.num` as its hypothesis.
-/

namespace WaveTheorem.Campaign

/-- Sign bit (bit 15) of the 16-bit f16 pattern. -/
def f16Sign (bits : Nat) : Nat := bits / 32768

/-- 5-bit exponent field (bits 10..14) of the 16-bit f16 pattern. -/
def f16Exp (bits : Nat) : Nat := bits / 1024 % 32

/-- 10-bit mantissa field (bits 0..9) of the 16-bit f16 pattern. -/
def f16Mant (bits : Nat) : Nat := bits % 1024

/-- `m` if the sign bit is 0, else `-m`. -/
private def f16Signed (bits m : Nat) : Int :=
  if f16Sign bits = 1 then -(m : Int) else (m : Int)

/-- Reduce the pair `(n, d)` by `gcd |n| d`, returning lowest terms.  The
denominator stays a power of two, because every divisor of a power of two is
again a power of two (`f16Reduce_den_pow2`). -/
private def f16Reduce (n : Int) (d : Nat) : Int × Nat :=
  let g := n.natAbs.gcd d
  (n / (g : Int), d / g)

/-- Exact dyadic decode of a 16-bit IEEE binary16 pattern.
  * `exp = 31`: infinity/NaN, `none`.
  * `exp = 0` (subnormal): `signed mant / 2^24`, reduced.
  * `exp > 0`: `signed (1024 + mant) * 2^(exp - 15) / 1024`, reduced
    (for `exp < 15` the factor becomes the denominator `1024 * 2^(15 - exp)`).
-/
def f16Decode (bits : Nat) : Option (Int × Nat) :=
  let e := f16Exp bits
  let m := f16Mant bits
  let n := 1024 + m
  if e = 31 then
    none
  else if e = 0 then
    some (f16Reduce (f16Signed bits m) (2 ^ 24))
  else if 15 ≤ e then
    some (f16Reduce ((f16Signed bits n) * ((2 : Int) ^ (e - 15))) 1024)
  else
    some (f16Reduce (f16Signed bits n) (1024 * 2 ^ (15 - e)))

/-- Every divisor of a power of two is itself a power of two, with exponent at
most the original one. -/
private theorem powTwoDvdIsPowTwo (m : Nat) : ∀ t, t ∣ 2 ^ m → ∃ k, t = 2 ^ k ∧ k ≤ m := by
  induction m with
  | zero =>
    intro t h
    obtain ⟨x, hx⟩ := h
    have h1x : t * x = 1 := by simpa [Nat.pow_zero] using hx.symm
    have ht : t = 1 := Nat.eq_one_of_mul_eq_one_right h1x
    exact ⟨0, by rw [ht], Nat.le_refl _⟩
  | succ m ih =>
    intro t h
    have hpar : t % 2 = 0 ∨ t % 2 = 1 := by
      have hm : t % 2 < 2 := Nat.mod_lt t (by decide : 0 < 2)
      omega
    cases hpar with
    | inl ht0 =>
      have h2 : t = 2 * (t / 2) := by simpa [ht0] using (Nat.div_add_mod t 2).symm
      obtain ⟨y, hy⟩ := h
      rw [Nat.pow_succ', h2, Nat.mul_assoc] at hy
      have hih : t / 2 ∣ 2 ^ m := ⟨y, Nat.mul_left_cancel (by decide : 0 < 2) hy⟩
      obtain ⟨k, hk, hk2⟩ := ih (t / 2) hih
      refine ⟨k + 1, ?_, Nat.add_le_add_right hk2 1⟩
      rw [h2, hk, Nat.pow_succ']
    | inr ht1 =>
      obtain ⟨x, hx⟩ := h
      have hpx0 : (t * x) % 2 = 0 := by
        rw [← hx, Nat.pow_succ', Nat.mul_mod]
        have h2m : (2 : Nat) % 2 = 0 := by decide
        rw [h2m]
        simp
      rw [Nat.mul_mod, ht1] at hpx0
      have hxm : (x % 2) % 2 = 0 := by simpa [Nat.one_mul] using hpx0
      have hxlt : x % 2 < 2 := Nat.mod_lt x (by decide : 0 < 2)
      have hx0 : x % 2 = 0 := by
        have hme : (x % 2) % 2 = x % 2 := Nat.mod_eq_of_lt hxlt
        simpa [hme] using hxm
      have h2x : x = 2 * (x / 2) := by simpa [hx0] using (Nat.div_add_mod x 2).symm
      rw [h2x, ← Nat.mul_assoc, Nat.pow_succ'] at hx
      rw [Nat.mul_comm t 2, Nat.mul_assoc] at hx
      have ht2m : t * (x / 2) = 2 ^ m := (Nat.mul_left_cancel (by decide : 0 < 2) hx).symm
      obtain ⟨k, hk, hk2⟩ := ih t ⟨x / 2, ht2m.symm⟩
      exact ⟨k, hk, Nat.le_trans hk2 (Nat.le_succ m)⟩

/-- In the reduced pair, the denominator stays positive: it is `d` divided by
a divisor of `d`, and `d` is positive. -/
private theorem f16Reduce_den_pos (n : Int) (d : Nat) (hd : 0 < d) : 0 < (f16Reduce n d).2 := by
  dsimp only [f16Reduce]
  have hgp : 0 < n.natAbs.gcd d := Nat.gcd_pos_of_pos_right (n.natAbs) (n := d) hd
  exact Nat.div_pos (Nat.gcd_le_right (n.natAbs) hd) hgp

/-- In the reduced pair, the denominator stays a power of two: dividing `2^m`
by the gcd (a divisor of `2^m`) leaves a power of two with exponent at most
`m`. -/
private theorem f16Reduce_den_pow2 (n : Int) (d : Nat) (hd : d = 2 ^ m) :
    ∃ k, (f16Reduce n d).2 = 2 ^ k ∧ k ≤ m := by
  dsimp only [f16Reduce]
  have hg : n.natAbs.gcd d ∣ d := Nat.gcd_dvd_right (n.natAbs) d
  have hdiv : d / n.natAbs.gcd d ∣ d :=
    ⟨n.natAbs.gcd d, by simpa [Nat.mul_comm] using (Nat.mul_div_cancel' hg).symm⟩
  have hpow : d / n.natAbs.gcd d ∣ 2 ^ m := by simpa [hd] using hdiv
  obtain ⟨k, hk, hk2⟩ := powTwoDvdIsPowTwo m _ hpow
  exact ⟨k, hk, hk2⟩

/-- The denominator of a decoded f16 value is positive. -/
theorem f16Decode_den_pos {bits : Nat} {v : Int × Nat} (h : f16Decode bits = some v) : 0 < v.2 := by
  by_cases h31 : f16Exp bits = 31
  · exfalso
    dsimp only [f16Decode] at h
    rw [ite_eq_left h31] at h
    exact Option.some_ne_none v h.symm
  · by_cases h0 : f16Exp bits = 0
    · dsimp only [f16Decode] at h
      rw [ite_eq_right h31, ite_eq_left h0] at h
      rw [Option.some_inj] at h
      dsimp only [f16Reduce] at h
      rcases v with ⟨v1, v2⟩
      injection h with h1 h2
      rw [← h2]
      exact f16Reduce_den_pos (f16Signed bits (f16Mant bits)) (2 ^ 24) (by decide)
    · by_cases h15 : 15 ≤ f16Exp bits
      · dsimp only [f16Decode] at h
        rw [ite_eq_right h31, ite_eq_right h0, ite_eq_left h15] at h
        rw [Option.some_inj] at h
        dsimp only [f16Reduce] at h
        rcases v with ⟨v1, v2⟩
        injection h with h1 h2
        rw [← h2]
        exact f16Reduce_den_pos ((f16Signed bits (1024 + f16Mant bits)) * ((2 : Int) ^ (f16Exp bits - 15))) 1024 (by decide)
      · dsimp only [f16Decode] at h
        rw [ite_eq_right h31, ite_eq_right h0, ite_eq_right h15] at h
        rw [Option.some_inj] at h
        dsimp only [f16Reduce] at h
        rcases v with ⟨v1, v2⟩
        injection h with h1 h2
        rw [← h2]
        exact f16Reduce_den_pos (f16Signed bits (1024 + f16Mant bits)) (1024 * 2 ^ (15 - f16Exp bits)) (by
          exact Nat.mul_pos (by decide : 0 < 1024) ((Nat.pow_pos_iff (a := (2 : Nat))).mpr (Or.inl (by decide : 0 < 2))))

/-- The denominator of a decoded f16 value is a power of two with exponent at
most 24. -/
theorem f16Decode_den_pow2 {bits : Nat} {v : Int × Nat} (h : f16Decode bits = some v) :
    ∃ k, v.2 = 2 ^ k ∧ k ≤ 24 := by
  by_cases h31 : f16Exp bits = 31
  · exfalso
    dsimp only [f16Decode] at h
    rw [ite_eq_left h31] at h
    exact Option.some_ne_none v h.symm
  · by_cases h0 : f16Exp bits = 0
    · dsimp only [f16Decode] at h
      rw [ite_eq_right h31, ite_eq_left h0] at h
      rw [Option.some_inj] at h
      dsimp only [f16Reduce] at h
      rcases v with ⟨v1, v2⟩
      injection h with h1 h2
      rw [← h2]
      obtain ⟨k, hk, hk2⟩ := f16Reduce_den_pow2 (f16Signed bits (f16Mant bits)) (2 ^ 24) rfl
      exact ⟨k, hk, hk2⟩
    · by_cases h15 : 15 ≤ f16Exp bits
      · dsimp only [f16Decode] at h
        rw [ite_eq_right h31, ite_eq_right h0, ite_eq_left h15] at h
        rw [Option.some_inj] at h
        dsimp only [f16Reduce] at h
        rcases v with ⟨v1, v2⟩
        injection h with h1 h2
        rw [← h2]
        have h1024 : (1024 : Nat) = 2 ^ 10 := by decide
        obtain ⟨k, hk, hk2⟩ := f16Reduce_den_pow2 ((f16Signed bits (1024 + f16Mant bits)) * ((2 : Int) ^ (f16Exp bits - 15))) 1024 h1024
        exact ⟨k, hk, by omega⟩
      · dsimp only [f16Decode] at h
        rw [ite_eq_right h31, ite_eq_right h0, ite_eq_right h15] at h
        rw [Option.some_inj] at h
        dsimp only [f16Reduce] at h
        rcases v with ⟨v1, v2⟩
        injection h with h1 h2
        rw [← h2]
        have h1024 : (1024 : Nat) = 2 ^ 10 := by decide
        have hd : 1024 * 2 ^ (15 - f16Exp bits) = 2 ^ (10 + (15 - f16Exp bits)) := by
          rw [h1024, Nat.pow_add]
        obtain ⟨k, hk, hk2⟩ := f16Reduce_den_pow2 (f16Signed bits (1024 + f16Mant bits)) (1024 * 2 ^ (15 - f16Exp bits)) hd
        exact ⟨k, hk, by omega⟩

/-- `0x0000` is +0. -/
theorem f16Decode_zero : f16Decode 0x0000 = some (0, 1) := by decide
/-- `0x3C00` is +1. -/
theorem f16Decode_one : f16Decode 0x3C00 = some (1, 1) := by decide
/-- `0xBC00` is -1. -/
theorem f16Decode_neg_one : f16Decode 0xBC00 = some (-1, 1) := by decide
/-- `0x4000` is +2. -/
theorem f16Decode_two : f16Decode 0x4000 = some (2, 1) := by decide
/-- `0x0001` is the smallest positive subnormal, `2^-24`. -/
theorem f16Decode_subnormal_one : f16Decode 0x0001 = some (1, 2 ^ 24) := by decide
/-- `0x7BFF` is the largest finite f16 value, 65504. -/
theorem f16Decode_max : f16Decode 0x7BFF = some (65504, 1) := by decide
/-- `0x7C00` is +infinity, so it decodes to `none`. -/
theorem f16Decode_none : f16Decode 0x7C00 = none := by decide

/-- A subnormal f16 pattern (exponent field 0) always decodes to `some`, and
its denominator is a power of two with exponent at most 24: the subnormal
value `mant / 2^24` in lowest terms.  The unreduced denominator is exactly
`2^24`; after reduction it is `2^24 / 2^j` where `2^j` is the largest power
of two dividing the mantissa (e.g. `0x0002` decodes to `(1, 2^23)` and `0x0000`
to `(0, 1)`), so a blanket `v.2 = 2^24` statement is false (see
`f16Decode_subnormal_counterexample`). -/
theorem f16Decode_subnormal (bits : Nat) (h : f16Exp bits = 0) :
    ∃ v, f16Decode bits = some v ∧ ∃ k, v.2 = 2 ^ k ∧ k ≤ 24 := by
  have h31n : f16Exp bits ≠ 31 := by omega
  have hdec : f16Decode bits = some (f16Reduce (f16Signed bits (f16Mant bits)) (2 ^ 24)) := by
    dsimp only [f16Decode]
    rw [ite_eq_right h31n, ite_eq_left h]
  refine ⟨(f16Reduce (f16Signed bits (f16Mant bits)) (2 ^ 24)), hdec, ?_⟩
  obtain ⟨k, hk, hk2⟩ := f16Reduce_den_pow2 (f16Signed bits (f16Mant bits)) (2 ^ 24) rfl
  exact ⟨k, hk, hk2⟩

/-- Counterexample to the unreduced-denominator reading: `0x0002` is subnormal
(`f16Exp 0x0002 = 0`) but its reduced denominator is `2^23`, not `2^24`. -/
theorem f16Decode_subnormal_counterexample :
    f16Exp 0x0002 = 0 ∧ f16Decode 0x0002 = some (1, 2 ^ 23) := by decide

private def f16ToDyadic' (bits : Nat) (o : Option (Int × Nat)) (he : o = f16Decode bits) : Option Dyadic :=
  match o with
  | none => none
  | some p =>
    some { num := p.1, den := p.2, den_pos := (by
      have heq : f16Decode bits = some p := by simp [he]
      exact f16Decode_den_pos heq) }

/-- Lift a decoded f16 pattern to a `Dyadic`: the exact integer pair, with the
power-of-two denominator certified positive (`f16Decode_den_pos`). -/
def f16ToDyadic (bits : Nat) : Option Dyadic :=
  f16ToDyadic' bits (f16Decode bits) rfl

/-- `f16ToDyadic 0x3C00` is the unit dyadic (kernel proof irrelevance makes
the `den_pos` proof field compare definitionally). -/
theorem f16ToDyadic_one : f16ToDyadic 0x3C00 = some { num := 1, den := 1, den_pos := by decide } := by
  rfl

end WaveTheorem.Campaign
