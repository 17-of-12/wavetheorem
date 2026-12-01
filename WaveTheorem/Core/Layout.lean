/-!
# WaveTheorem.Core.Layout

Logical indexing (`Nat`) and the exact-once coverage obligation.

This layer answers *which logical output does a lane own*. It reasons in `Nat`,
where `omega` is sound and complete enough for the supported obligations. It is
deliberately **not** statements about machine integers: the bridge to wrapping
64-bit machine arithmetic is `WaveTheorem.Core.Address`, and a `Nat` identity here
only transfers to a machine address once the no-wrap condition there is
discharged.

Two things this file does *not* say:
* it does not say the compiler emits this mapping (`docs/02-TRUST.md` §binding);
* it does not say anything about masked tail tiles, which are a separate
  obligation with a separate theorem.
-/

namespace WaveTheorem.Layout

/-- Logical index owned by `lane` within `tile`, for a tile of `width` lanes. -/
def tileIndex (tile width lane : Nat) : Nat := tile * width + lane

/-- Quotient of a tile index is its tile. -/
theorem div_tileIndex (width tile lane : Nat) (hw : 0 < width) (hl : lane < width) :
    (tile * width + lane) / width = tile := by
  rw [Nat.add_comm, Nat.add_mul_div_right lane tile hw, Nat.div_eq_of_lt hl, Nat.zero_add]

/-- Remainder of a tile index is its lane. -/
theorem mod_tileIndex (width tile lane : Nat) (_hw : 0 < width) (hl : lane < width) :
    (tile * width + lane) % width = lane := by
  rw [Nat.add_comm, Nat.mul_comm tile width,
    Nat.add_mul_mod_self_left lane width tile, Nat.mod_eq_of_lt hl]

/-- A lane inside a fully covered tile addresses an in-range output. -/
theorem tileIndex_lt_of_full (tile width lane n : Nat)
    (hlane : lane < width) (hfull : (tile + 1) * width ≤ n) :
    tileIndex tile width lane < n := by
  unfold tileIndex
  have h : (tile + 1) * width = tile * width + width := Nat.succ_mul tile width
  omega

/-- Distinct lanes within one tile own distinct outputs. -/
theorem tileIndex_inj (tile width a b : Nat)
    (h : tileIndex tile width a = tileIndex tile width b) : a = b := by
  unfold tileIndex at h
  omega

/-- Distinct tiles of the same nonempty width cover disjoint ranges. -/
theorem tileIndex_tile_disjoint (t₁ t₂ width a b : Nat)
    (_hw : 0 < width) (ha : a < width) (_hb : b < width) (ht : t₁ < t₂)
    (h : tileIndex t₁ width a = tileIndex t₂ width b) : False := by
  unfold tileIndex at h
  have hstep : (t₁ + 1) * width ≤ t₂ * width :=
    Nat.mul_le_mul_right width (by omega)
  rw [Nat.succ_mul] at hstep
  omega

/-- Distinct grid positions (tile, lane) are distinct owners. -/
theorem tileIndex_owner_inj (width : Nat) (hw : 0 < width)
    (t₁ t₂ a b : Nat) (ha : a < width) (hb : b < width)
    (h : tileIndex t₁ width a = tileIndex t₂ width b) : t₁ = t₂ ∧ a = b := by
  by_cases ht : t₁ = t₂
  · exact ⟨ht, by subst ht; exact tileIndex_inj _ _ _ _ h⟩
  · exfalso
    rcases Nat.lt_trichotomy t₁ t₂ with hlt | heq | hgt
    · exact tileIndex_tile_disjoint _ _ _ _ _ hw ha hb hlt h
    · exact ht heq
    · exact tileIndex_tile_disjoint _ _ _ _ _ hw hb ha hgt h.symm

/-- **Exact-once coverage.** Every logical output of a fully covered grid of
`tiles` tiles of `width` lanes is owned by exactly one `(tile, lane)` pair,
where each lane is active.

This is the reusable core of the "no duplicate writes, no missing writes"
obligation for a plain-store kernel, for full tiles. -/
theorem cover_exactly_once (tiles width : Nat) (hw : 0 < width) (i : Nat)
    (hi : i < tiles * width) :
    ∃ tl : Nat × Nat, (tl.1 < tiles ∧ tl.2 < width ∧ tileIndex tl.1 width tl.2 = i) ∧
      ∀ tl', (tl'.1 < tiles ∧ tl'.2 < width ∧ tileIndex tl'.1 width tl'.2 = i) → tl' = tl := by
  refine ⟨(i / width, i % width), ⟨?_, ?_, ?_⟩, ?_⟩
  · exact Nat.div_lt_of_lt_mul (by rwa [Nat.mul_comm] at hi)
  · exact Nat.mod_lt _ hw
  · unfold tileIndex
    rw [Nat.mul_comm]
    exact Nat.div_add_mod i width
  · rintro ⟨t, l⟩ ⟨_, hl, htl⟩
    have h1 : i / width = t := by
      rw [← htl]
      exact div_tileIndex width t l hw hl
    have h2 : i % width = l := by
      rw [← htl]
      exact mod_tileIndex width t l hw hl
    rw [h1, h2]

end WaveTheorem.Layout
