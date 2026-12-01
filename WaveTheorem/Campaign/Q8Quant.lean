import WaveTheorem.Campaign.KvRoundBias

/-!
# WaveTheorem.Campaign.Q8Quant

The `g_quant_q8` kernel (`llm.bundle.loom:708`, and 418 launches in the live
program `llm.13762314.loom`) quantises one 32-value group of an activation or
KV row:

```
  %a    = vector.absf %v                           -- |v_i|
  %amax = vector.reduce<maxnumf> %a, 0.0           -- amax = max_i |v_i|
  %d    = scalar.divf %amax, 127.0                 -- d = amax / 127        (f32)
  %nz   = scalar.cmpf one %amax, %zero_f           -- amax != 0
  %sc   = vector.divf %v, splat %d                 -- sc_i = v_i / d
  %rd   = vector.roundf %sc                        -- round half away from zero
  %rs   = vector.select %nzv, %rd, %zero32         -- if amax == 0 then 0
  %q    = vector.fptosi %rs to vector<32xi8>       -- the 32 stored i8 codes
  %qs   = vector.dot4i<s8s8> %q, ones8             -- qsum, stored as f32
  %dh   = scalar.fptrunc %d to f16                 -- the stored scale
```

So the code of a value `v` in a group of absolute maximum `amax` is `0` when
`amax = 0`, and `round_half_away (127 * v / amax)` otherwise. `KvRound` already
models `__builtin_roundf` for an integer scale and `KvScale` models the f16
scale, but no module modelled this kernel's *quantiser*: `KvQuantError.quantize`
is the floor rule with a 4-bit/biased range and `KvBias.quantize4`/`KvRoundBias
.quantize4R` are the 4-bit compositions. `quantizeQ8` is the symmetric int8 rule
the program actually runs 418 times, together with the two obligations that only
show up in the int8 case: the `amax = 0` select, and the `fptosi ... to i8`
range, which is defined only because the code provably fits `[-127, 127]`.

## What is claimed

* `quantizeQ8` — `if amax = 0 then 0 else quantizeHalfAway (127 * v) amax`: the
  exact-rational model of `v / (amax / 127)` rounded half away from zero;
* `quantizeQ8_zero` — the all-zero group corner (`v` arbitrary, `amax = 0`);
* `quantizeQ8_mem` — for `0 < amax` and `|v| ≤ amax`, `-127 ≤ code ≤ 127`
  (the `fptosi` store obligation), via the general `quantizeHalfAway_range`;
* `quantizeQ8_error_two_sided` / `quantizeQ8_error` — the half-scale bound
  `|quantizeQ8 v amax * amax - 127 * v| ≤ amax / 2`, i.e.
  `KvRound.quantizeHalfAway_error` instantiated at `x := 127 * v`, `s := amax`;
* `quantizeQ8_fixtures` / `quantizeQ8_neg_tie` — the values brute force checks,
  checked in Lean by `decide`, including the negative half-tie where the
  half-away rule and the floor rule disagree (`quantizeQ8 (-1) 2 = -64` while
  `KvQuantError.quantize (-127) 2 = -63`);
* `quantizeQ8_dequant_error` — the cleared-denominator reconstruction
  rational `q * amax / 127` (a `KvScale.Dyadic`) and the statement that it is
  within `amax / (2 * 127)` of `v`, written with the denominators cleared, which
  is the same content as `KvScale.roundsTo` for the pair `(v, amax / 127)`;
* `le_iabs`, `quantizeQ8_of_ne`, `quantizeHalfAway_range` — the pieces the above
  need. `le_iabs` is the converse shape of `KvRoundBias.iabs_le`, and
  `quantizeHalfAway_range` bounds the magnitude of a half-away code by any `k`
  with `|x| ≤ k * s`; both live here because `KvRound`/`KvRoundBias` are frozen.

## What is *not* claimed

* **f32 division and rounding.** The kernel computes `d = f32(amax) / f32(127)`,
  then `f32(v) / d`, then rounds an `f32`. Here the arithmetic is exact rational.
  The brute force in `tmp/q8_bruteforce.py` shows the gap is real: for 20 of the
  16 383 `(v, amax)` pairs a faithful float32 divide rounds to a different code
  (e.g. `(v, amax) = (9, 18)`: f32 gives `63`, the exact rule `64`). An earlier
  probe that divided in double precision reported 56; the 20 is the f32 number.
  So this module proves the integer/rational semantics, **not** a bit-exact
  account of the kernel's float arithmetic; no module in the project models an
  f32 division (`KvScale` models the f16 *stored* scale only).
* **f16 truncation of the scale.** The kernel stores `fptrunc d to f16`, so what
  comes back on load is `f16(amax / 127)`, not `amax / 127`. As in `KvScale`, the
  f16 format itself (5-bit exponent, subnormals, rounding onto the f16 grid) is a
  separate obligation; the theorem below is the exact-rational reconstruction.
* **the group reduction.** `amax = max_i |v_i|` over the 32 lanes is taken as the
  hypothesis `|v| ≤ amax`; the `maxnumf` reduction (and its NaN semantics) is not
  modelled, and neither is the `dot4i`/`reduce<addi>` code sum or its `i32 → f32`
  conversion.
* **that this kernel computes it.** The binding from Loom source to code object is
  still the missing importer (`docs/02-TRUST.md` §3).
-/

namespace WaveTheorem.Campaign

/-! ## The kernel's rule -/

/-- The code `g_quant_q8` stores for the value `v` in a group whose absolute
maximum is `amax`: `0` in an all-zero group (the kernel's `scalar.cmpf one`
select), and otherwise the half-away-from-zero rounding of
`v / (amax / 127) = (127 * v) / amax`, i.e. `KvRound.quantizeHalfAway (127 * v)
amax`. Both arguments are integers: this is the exact-rational model of the
kernel's f32 arithmetic, not a model of f32. -/
def quantizeQ8 (v amax : Int) : Int :=
  if amax = 0 then 0 else quantizeHalfAway (127 * v) amax

/-! ## Absolute-value facts `KvRoundBias` does not already provide -/

/-- Every value is bounded on both sides by its absolute value — the converse
shape of `KvRoundBias.iabs_le`, needed to turn the contract's `|v| ≤ amax` into
the two one-sided bounds the two branches of `quantizeHalfAway` consume. -/
theorem le_iabs (x : Int) : x ≤ iabs x ∧ -x ≤ iabs x := by
  unfold iabs
  by_cases h : 0 ≤ x
  · rw [ite_eq_left h]
    omega
  · rw [ite_eq_right h]
    omega

/-! ## 1. The `amax = 0` corner -/

/-- An all-zero group codes every value to `0` — the kernel's
`scalar.cmpf one %amax, %zero_f` + `vector.select` branch, stated as its own
theorem because a contract for `g_quant_q8` owes it separately from the
rounding. -/
theorem quantizeQ8_zero (v : Int) : quantizeQ8 v 0 = 0 := by
  unfold quantizeQ8
  exact ite_eq_left rfl

/-- For a non-zero amax the `if` takes the `quantizeHalfAway` branch; every other
theorem here rewrites through this instead of opening the `if`. -/
theorem quantizeQ8_of_ne (v amax : Int) (h : amax ≠ 0) :
    quantizeQ8 v amax = quantizeHalfAway (127 * v) amax := by
  unfold quantizeQ8
  exact ite_eq_right h

/-! ## 2. The i8 range (the `fptosi` obligation) -/

/-- Magnitude bound on the half-away rule: for `0 < s`, `0 ≤ k` and `-x ≤ k * s`
**and** `x ≤ k * s`, the code lands in `[-k, k]`. Both branches are the
doubled-scale quotient `(2x + s) / (2s)` of `KvRound.ediv_double`:

* `x ≥ 0`: the rule *is* that quotient; `x ≤ k·s` and `2·(s/2) ≤ s` give
  `2x + s ≤ 2(k·s) + s < k·(2s) + 2s`, so the quotient is `≤ k`, and
  `0 ≤ x + s/2` gives `0 ≤` it, hence `≤ k` and `≥ -k` together;
* `x < 0`: the rule is `-quantize (-x) s`; now `-x ≤ k·s` is the hypothesis that
  bounds the quotient `((-x) + s/2)/s ≤ k` — which is what `-k ≤ code` needs —
  while `0 ≤ quantize (-x) s` (from `-x ≥ 1`) is what `code ≤ k` needs.

It lives here rather than in `KvRound` because that module is frozen and
`KvRoundBias` only proves the 4-bit band `-8 … 7`. -/
theorem quantizeHalfAway_range (x s k : Int) (hs : 0 < s) (hk : 0 ≤ k)
    (hhi : x ≤ k * s) (hlo : -x ≤ k * s) :
    -k ≤ quantizeHalfAway x s ∧ quantizeHalfAway x s ≤ k := by
  by_cases hx : 0 ≤ x
  · have hq : quantizeHalfAway x s = quantize x s := quantizeHalfAway_of_nonneg x s hx
    have hup : quantize x s ≤ k := by
      unfold quantize
      rw [Int.ediv_le_iff_le_mul hs]
      have hA : 2 * (s / 2) ≤ s := two_mul_div_two_le s
      omega
    have hge : (0 : Int) ≤ quantize x s := by
      unfold quantize
      rw [Int.le_ediv_iff_mul_le hs]
      omega
    rw [hq]
    exact ⟨by omega, hup⟩
  · have hx' : x < 0 := by omega
    have hq : quantizeHalfAway x s = -quantize (-x) s := quantizeHalfAway_of_neg x s hx'
    have hup : quantize (-x) s ≤ k := by
      unfold quantize
      rw [Int.ediv_le_iff_le_mul hs]
      have hA : 2 * (s / 2) ≤ s := two_mul_div_two_le s
      have hnx' : -x ≤ k * s := hlo
      omega
    have hge : (0 : Int) ≤ quantize (-x) s := by
      unfold quantize
      rw [Int.le_ediv_iff_mul_le hs]
      have hA : 2 * (s / 2) ≤ s := two_mul_div_two_le s
      omega
    rw [hq]
    exact ⟨by omega, by omega⟩

/-- **The i8 range.** For `0 < amax` and `|v| ≤ amax` — exactly the invariant the
kernel's `amax` reduction establishes for each of the 32 lanes — the stored code
fits the `i8` the kernel writes: `-127 ≤ quantizeQ8 v amax ≤ 127`. This is
`quantizeHalfAway_range` at `x := 127 * v`, `s := amax`, `k := 127`; the two
hypotheses it needs are `±(127 · v) ≤ 127 · amax`, obtained by multiplying
`|v| ≤ amax` by the positive constant `127`. Without this the kernel's
`fptosi %rs : vector<32xf32> to vector<32xi8>` is an unchecked float-to-int
cast, so this is the theorem a `g_quant_q8` contract cites for store validity. -/
theorem quantizeQ8_mem (v amax : Int) (ha : 0 < amax) (hv : iabs v ≤ amax) :
    -127 ≤ quantizeQ8 v amax ∧ quantizeQ8 v amax ≤ 127 := by
  obtain ⟨hvle, hvneg⟩ := le_iabs v
  have hvle' : v ≤ amax := by omega
  have hvneg' : -v ≤ amax := by omega
  have h127 : (0 : Int) ≤ 127 := by omega
  have hpos : (127 : Int) * v ≤ 127 * amax := Int.mul_le_mul_of_nonneg_left hvle' h127
  have hneg : -(127 * v) ≤ 127 * amax := by
    rw [← Int.mul_neg (127 : Int) v]
    exact Int.mul_le_mul_of_nonneg_left hvneg' h127
  rw [quantizeQ8_of_ne v amax (by omega : (amax : Int) ≠ 0)]
  exact quantizeHalfAway_range (127 * v) amax 127 ha h127 hpos hneg

/-! ## 3. The round-trip error -/

/-- The half-scale bound in raw two-sided form (no absolute value):
`-(amax/2) ≤ quantizeQ8 v amax * amax - 127 * v ≤ amax / 2`. This is
`KvRound.quantizeHalfAway_error` at `x := 127 * v`, `s := amax`. The hypothesis
`hv` is not needed for the bound — the half-away rule bounds the error for every
value — but it is carried because the contract that cites this theorem carries
it, and `ha` is needed both for the error lemma and to select the
`quantizeHalfAway` branch. -/
theorem quantizeQ8_error_two_sided (v amax : Int) (ha : 0 < amax) (_hv : iabs v ≤ amax) :
    -(amax / 2) ≤ quantizeQ8 v amax * amax - 127 * v ∧
    quantizeQ8 v amax * amax - 127 * v ≤ amax / 2 := by
  rw [quantizeQ8_of_ne v amax (by omega : (amax : Int) ≠ 0)]
  exact quantizeHalfAway_error (127 * v) amax ha

/-- **The error bound.** Under `0 < amax` and `|v| ≤ amax`,
`|quantizeQ8 v amax * amax - 127 * v| ≤ amax / 2`, derived from
`KvRound.quantizeHalfAway_error` with `x := 127 * v` and `s := amax` through
`KvRoundBias.iabs_le`. -/
theorem quantizeQ8_error (v amax : Int) (ha : 0 < amax) (hv : iabs v ≤ amax) :
    iabs (quantizeQ8 v amax * amax - 127 * v) ≤ amax / 2 := by
  obtain ⟨h1, h2⟩ := quantizeQ8_error_two_sided v amax ha hv
  exact iabs_le h1 h2

/-! ## 4. Fixtures, checked in Lean -/

/-- The seven values the brute force checks (`tmp/q8_bruteforce.py`, 16 383
pairs), checked here by `decide` and not `native_decide`: the two extremes
`(±127, 127)`, the zero value at `amax = 127`, the maximal code `(64, 64)`, the
half-scale value `(64, 127)`, and both halves of the half-tie pair `(±1, 2)`
where `127 · v / amax = ±63.5` and half-away gives `64` and `-64`. -/
theorem quantizeQ8_fixtures :
    quantizeQ8 127 127 = 127 ∧ quantizeQ8 (-127) 127 = -127 ∧ quantizeQ8 0 127 = 0 ∧
    quantizeQ8 64 64 = 127 ∧ quantizeQ8 64 127 = 64 ∧ quantizeQ8 1 2 = 64 ∧
    quantizeQ8 (-1) 2 = -64 := by decide

/-- The negative half-tie consequence, as the pair of codes the two rounding
rules produce for the same value. At `(v, amax) = (-1, 2)` the scaled value
`-127 / 2 = -63.5` sits exactly between `-64` and `-63`: the kernel's rule
(`quantizeQ8`, half away from zero) gives `-64`, the floor rule
(`KvQuantError.quantize`) gives `-63`. This is the int8 analogue of
`KvRound.tie_differs` / `KvRoundBias.quantize4R_tie_witness`, and it is the
reason the int8 quantiser needs its own module instead of citing `KvQuantError`. -/
theorem quantizeQ8_neg_tie : quantizeQ8 (-1) 2 = -64 ∧ quantize (-127) 2 = -63 := by
  refine ⟨?_, ?_⟩
  · rfl
  · exact quantize_eq_scaled (-127) 2 (by decide : (0 : Int) < 2)

/-! ## 5. The dequantised value -/

/-- The scaled reconstruction `(quantizeQ8 v amax) · amax / 127` is within
`(amax/127)/2 = amax / 254` of `v`. The claim is
`quantizeQ8_error` with both sides multiplied by the positive `127`, which is how
`KvScale.roundsTo` states a half-scale bound without introducing a rounding of
its own: `2 · (q · scale − value) ≤ scale` in both directions, for the value `v`
and the scale `amax / 127`. The exact-rational reading is stated with the
denominators cleared rather than as a division, so nothing here claims the f16
`d` the kernel stores — see the header for the f32/f16 gaps. -/
theorem quantizeQ8_dequant_error (v amax : Int) (ha : 0 < amax) (hv : iabs v ≤ amax) :
    2 * (quantizeQ8 v amax * amax - 127 * v) ≤ amax ∧
    2 * (127 * v - quantizeQ8 v amax * amax) ≤ amax := by
  obtain ⟨h1, h2⟩ := quantizeQ8_error_two_sided v amax ha hv
  have hA : 2 * (amax / 2) ≤ amax := two_mul_div_two_le amax
  exact ⟨by omega, by omega⟩

end WaveTheorem.Campaign
