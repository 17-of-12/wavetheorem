import WaveTheorem.Campaign.KvScale

/-!
# WaveTheorem.Campaign.KvRound

The kernel's quantiser rounds with `__builtin_roundf`, i.e. **half away from
zero**. `KvQuantError.quantize` is `floor(x / s + 1/2)`, i.e. **half toward
`+∞`**. Those two rules disagree in exactly one place — a negative half-tie —
and agree everywhere else. This module models the kernel's rule and proves it
carries the same half-scale error bound, so the difference between the two
models is located instead of being argued about.

`quantizeHalfAway x s` is the integer model of `round(x / s)` for an integer
scale: for `x ≥ 0` it is the same quotient `KvQuantError` computes, and for
`x < 0` it is that quotient for `-x`, negated. The rounding of `x / s` at a
half therefore goes to `-((|x| + s/2)/s)·s`, away from zero, while
`quantize` sends the same value up.

What is claimed:

* `quantizeHalfAway_of_nonneg` / `quantizeHalfAway_of_neg`: the two branches of
  the kernel rule, related to `quantize`;
* `quantizeHalfAway_error`: the same half-scale bound
  `-(s/2) ≤ dequantizeHalfAway (quantizeHalfAway x s) s - x ≤ s/2` for every
  integer `x` and every positive integer scale `s`;
* `tie_differs` (and its general form `tie_differs_general`): `(-1, 2)` is a
  negative half-tie — the kernel rule gives `-1`, `quantize` gives `0`. That
  single code is a real difference between the two rules, not a proof error in
  either model;
* `ediv_double`: the algebra needed for the two bullets above, namely the
  doubled-scale identity `(2X + S) / (2S) = (X + S/2) / S` for *every* scale,
  including the non-positive scales `KvScale.quantize_eq_scaled` excludes.

What is **not** claimed:

* floating point. `s` is an integer scale here, exactly as in `KvQuantError`;
  the f16 scale of the record is handled by `KvScale`, and `__builtin_roundf`
  on an `f32`/`f16` quotient is not modelled — only the integer rule it
  implements;
* clamping. As in `KvQuantError`, a clamped code leaves the bound, so a contract
  citing this theorem must also cite `clamp_bounds`;
* that any compiled kernel computes it: the binding to a code object is still
  the missing importer (`docs/02-TRUST.md` §3).

No Mathlib: `omega`, the `Int` division API and the `KvQuantError`/`KvScale`
lemmas are enough, and the axiom audit stays at the core set.
-/

namespace WaveTheorem.Campaign

/-! ## The kernel's rounding rule -/

/-- Round-half-**away-from-zero** quantiser: the integer model of
`__builtin_roundf (x / s)` for `0 < s` (the kernel's scale is positive; for a
negative divisor this is not the kernel's rule). For `x ≥ 0` this is the doubled-scale quotient
`(2x + s) / (2s)`; for `x < 0` it is the same quotient for `-x`, negated, which
is exactly what "away from zero" means at a half-tie. -/
def quantizeHalfAway (x s : Int) : Int :=
  if 0 <= x then (2 * x + s) / (2 * s) else -((2 * (-x) + s) / (2 * s))

/-- Reconstruct the value a code produced by `quantizeHalfAway` represents. -/
def dequantizeHalfAway (q s : Int) : Int := q * s

/-! ## The doubled-scale identity for every scale -/

/-- `(2 * X + S) / (2 * S) = (X + S / 2) / S` for **every** integer scale, not
only the positive ones `KvScale.quantize_eq_scaled` is stated for. The positive
case is that lemma; the excluded scales still have to be discharged before the
`if` in `quantizeHalfAway` can be removed at an arbitrary scale:

* `S = 0`: both sides are `a / 0`, i.e. `0`;
* `S < 0`: Euclidean division by a negative divisor is characterised by
  `Int.ediv_emod_unique'`. Writing `Q := (X + S/2)/S` and `r₀ := (X + S/2) % S`,
  the pair `r₀ + S·Q = X + S/2`, `0 ≤ r₀ < -S` is that characterisation. The
  candidate remainder for the doubled pair is `(2X + S) - 2·(S·Q)`, which
  equals `(S - 2·(S/2)) + 2·r₀`: non-negative because `2·(S/2) ≤ S`
  (`two_mul_div_two_le`) and `r₀ ≥ 0`, and `< -2S` because `S ≤ 2·(S/2) + 1`
  (`Int.lt_ediv_mul`) and `r₀ ≤ -S - 1`. Feeding that pair back through the same
  characterisation is what proves the two quotients equal — the parity of `S`
  moves into the remainder exactly as it does in the positive case. -/
theorem ediv_double (X S : Int) : (2 * X + S) / (2 * S) = (X + S / 2) / S := by
  by_cases hS : S < 0
  · have h2S : (2 : Int) * S < 0 := by omega
    let Q := (X + S / 2) / S
    let r0 := (X + S / 2) % S
    have hpr : r0 + S * Q = X + S / 2 ∧ 0 ≤ r0 ∧ r0 < -S :=
      (Int.ediv_emod_unique' (a := X + S / 2) (b := S) (r := r0) (q := Q) hS).mp ⟨rfl, rfl⟩
    have he0 : 2 * (S / 2) ≤ S := two_mul_div_two_le S
    have he1 : S ≤ 2 * (S / 2) + 1 := by
      have h := Int.lt_ediv_mul (a := S) (b := 2) (by decide : (0 : Int) < 2)
      rw [Int.mul_comm] at h
      omega
    have hmul : (2 * S) * Q = 2 * (S * Q) := by rw [Int.mul_assoc]
    have hz : (2 * X + S) / (2 * S) = Q ∧ (2 * X + S) % (2 * S) = (2 * X + S) - 2 * (S * Q) :=
      (Int.ediv_emod_unique' (a := 2 * X + S) (b := 2 * S) (r := (2 * X + S) - 2 * (S * Q))
        (q := Q) h2S).mpr ⟨by rw [hmul]; omega, by omega, by omega⟩
    exact hz.1
  · by_cases hS0 : S = 0
    · rw [hS0]
      simp
    · have hSp : 0 < S := by omega
      exact (quantize_eq_scaled X S hSp).symm

/-! ## The two branches, related to `quantize` -/

/-- At a non-negative value the kernel rule and `KvQuantError.quantize` are the
same integer: the `if` resolves to `(2x + s) / (2s)`, which is `quantize x s`
by the doubled-scale identity (`ediv_double`, i.e. `KvScale.quantize_eq_scaled`
at the positive scales that lemma states, plus its two missing cases). -/
theorem quantizeHalfAway_of_nonneg (x s : Int) (hx : 0 <= x) :
    quantizeHalfAway x s = quantize x s := by
  unfold quantizeHalfAway
  exact (ite_eq_left hx).trans (ediv_double x s)

/-- At a negative value the kernel rule is the *negated* rule for `-x`: the
`if` resolves to `-((2·(-x) + s) / (2s))`, and `(2·(-x) + s) / (2s)` is
`quantize (-x) s`. This is the branch where the two rules part company: the
half-tie at `-x` rounds away from zero here and toward `+∞` there. -/
theorem quantizeHalfAway_of_neg (x s : Int) (hx : x < 0) :
    quantizeHalfAway x s = - quantize (-x) s := by
  unfold quantizeHalfAway
  exact (ite_eq_right (by omega : ¬ (0 : Int) ≤ x)).trans
    (congrArg (fun z => -z) (ediv_double (-x) s))

/-! ## The same half-scale bound -/

/-- The kernel rule meets the same obligation `quantize` does: for every integer
`x` and every positive integer scale `s`,

    -(s/2) ≤ dequantizeHalfAway (quantizeHalfAway x s) s - x ≤ s/2

The non-negative branch *is* `quantize_dequantize_error` after
`quantizeHalfAway_of_nonneg`. The negative branch applies that lemma to `-x`
and negates the two inequalities: the reconstruction is `-(quantize (-x) s · s)`,
so its error against `x` is the negation of the error of `quantize (-x) s`
against `-x`, and the interval `[-s/2, s/2]` is symmetric — which is exactly
why the attainable interval of `quantize` alone, `(-s/2, s/2]`, is one-sided and
this one is not. -/
theorem quantizeHalfAway_error (x s : Int) (hs : 0 < s) :
    -(s / 2) ≤ dequantizeHalfAway (quantizeHalfAway x s) s - x ∧
    dequantizeHalfAway (quantizeHalfAway x s) s - x ≤ s / 2 := by
  by_cases hx : 0 <= x
  · have h1 : quantizeHalfAway x s = quantize x s := quantizeHalfAway_of_nonneg x s hx
    have h2 : -(s / 2) ≤ quantize x s * s - x ∧ quantize x s * s - x ≤ s / 2 :=
      quantize_dequantize_error x s hs
    unfold dequantizeHalfAway
    rw [h1]
    exact h2
  · have hnx : x < 0 := by omega
    have h1 : quantizeHalfAway x s = -quantize (-x) s := quantizeHalfAway_of_neg x s hnx
    have h2 : -(s / 2) ≤ quantize (-x) s * s - -x ∧ quantize (-x) s * s - -x ≤ s / 2 :=
      quantize_dequantize_error (-x) s hs
    unfold dequantizeHalfAway
    rw [h1, Int.neg_mul]
    exact ⟨by omega, by omega⟩

/-! ## The one place the two rules disagree -/

/-- `(-1, 2)` is a negative half-tie: `-1 / 2` is exactly halfway between the
codes `-1` and `0`. The kernel rule rounds it to `-1` (away from zero);
`quantize` rounds it to `0` (toward `+∞`). Both are correct implementations of
their own specification — this single code is the whole difference between the
two models, and neither proof is wrong because of it. -/
theorem tie_differs : quantizeHalfAway (-1) 2 = -1 ∧ quantize (-1) 2 = 0 := by decide

/-- Every negative half-tie behaves like `(-1, 2)`: for `k ≤ 0` the value
`2k - 1` is exactly half a scale of `2` below the code `k`, the kernel rule gives
`k - 1` (away from zero) and `quantize` gives `k` (toward `+∞`). `tie_differs`
is the case `k = 0`; this is the statement `decide` cannot check, so it is
proved from `quantizeHalfAway_of_neg` and `quantize_eq_scaled` instead. -/
theorem tie_differs_general (k : Int) (hk : k ≤ 0) :
    quantizeHalfAway (2 * k - 1) 2 = k - 1 ∧ quantize (2 * k - 1) 2 = k := by
  constructor
  · have hx : (2 : Int) * k - 1 < 0 := by omega
    rw [quantizeHalfAway_of_neg (2 * k - 1) 2 hx]
    have hq : quantize (-(2 * k - 1)) 2 = 1 - k := by
      rw [quantize_eq_scaled (-(2 * k - 1)) 2 (by decide : (0 : Int) < 2)]
      rw [show (2 : Int) * (-(2 * k - 1)) + 2 = 4 * (1 - k) by omega]
      exact Int.mul_ediv_cancel_left (1 - k) (by decide : (4 : Int) ≠ 0)
    rw [hq]
    omega
  · have hq : quantize (2 * k - 1) 2 = k := by
      rw [quantize_eq_scaled (2 * k - 1) 2 (by decide : (0 : Int) < 2)]
      rw [show (2 : Int) * (2 * k - 1) + 2 = 4 * k by omega]
      exact Int.mul_ediv_cancel_left k (by decide : (4 : Int) ≠ 0)
    exact hq

end WaveTheorem.Campaign
