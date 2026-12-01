import WaveTheorem.Core.Layout

/-!
# WaveTheorem.Core.Tail

Tail-tile masking for a tile grid over `n` outputs (`Nat`, logical
indexing).

This module is a **logical predicate mask**, not a statement about hardware
behaviour: the predicate is `tileIndex t width l < n` — a plain `Nat`
inequality over the logical indexing of `WaveTheorem.Core.Layout` — and it
decides which lanes of a ceiling-rounded tile grid are *active* (i.e. own an
output index below `n`). It does not say anything about an EXEC mask, an
execution mask, or any other hardware behaviour: per `docs/02-TRUST.md` §4
(the fail-closed list), tail/masked tiles stay `UNSUPPORTED`, and the bridge
from this predicate to a compiled kernel's masked execution is exactly the
obligation a future certificate must discharge. Nothing in this file
substitutes for it.

The grid rounds up: `tailTiles n width` tiles cover all `n` outputs and, when
`n` is not a multiple of `width`, over-cover by one partial last tile
(`tailTiles n width - 1`). The mask deactivates exactly the over-covered
lanes (`tail_active_iff`), and `unmasked_tail_out_of_bounds` records the
"mutation that removes the mask": without it, every deactivated tail lane
writes at or past `n`.

Core Lean only: `omega` and core `Nat` lemmas; no Mathlib, no
`native_decide`, no `sorry`.
-/

namespace WaveTheorem.Layout

/-- Number of logical outputs of a `tiles` × `width` grid. -/
def grid (tiles width : Nat) : Nat := tiles * width

/-- Number of tiles needed to cover `n` outputs with tiles of `width` lanes:
    the ceiling of `n / width` (for `0 < width`). When `n % width = 0` this
    is `n / width` and every tile is full; otherwise the last tile
    (`tailTiles n width - 1`) is the partial tail tile. -/
def tailTiles (n width : Nat) : Nat := (n + width - 1) / width

/-- **Ceiling cover.** Rounding the grid up covers all of `n`: the covered
    grid has at least `n` logical outputs, so a masked lane predicate
    `tileIndex t width l < n` never has to refer to an output the grid
    cannot address. -/
theorem tailTiles_cover (n width : Nat) (hw : 0 < width) : n <= tailTiles n width * width := by
  let q := tailTiles n width
  have hqdiv : (n + width - 1) / width = q := by
    unfold tailTiles at q
    rfl
  have hlo : q * width <= n + width - 1 := by
    rw [← hqdiv]
    exact Nat.div_mul_le_self (n + width - 1) width
  have hdivlt : (n + width - 1) / width < q + 1 := by
    rw [hqdiv]
    exact Nat.lt_succ_self q
  have hhi0 : n + width - 1 < (q + 1) * width :=
    (@Nat.div_lt_iff_lt_mul width (n + width - 1) (q + 1) hw).mp hdivlt
  have hsucc : (q + 1) * width = q * width + width := Nat.succ_mul q width
  have hhi : n + width - 1 < q * width + width := by
    rw [hsucc] at hhi0
    exact hhi0
  have hstep : n + width <= q * width + width := by
    omega
  have hfinal : n <= q * width := by
    omega
  exact hfinal

/-- **Exact-once coverage with the tail masked.** Under the covering
    condition `n <= tiles * width`, every output `i < n` is owned by exactly
    one `(tile, lane)` pair of the `tiles` × `width` grid, and that pair is
    the in-range one `(i / width, i % width)`. Same div/mod argument as
    `cover_exactly_once`; the tile bound comes from `i < n` instead of
    `i < tiles * width`. -/
theorem cover_exactly_once_masked (tiles width n : Nat) (hw : 0 < width)
    (hcover : n <= tiles * width) (i : Nat) (hi : i < n) :
    ∃ tl : Nat × Nat,
      (tl.1 < tiles ∧ tl.2 < width ∧ tileIndex tl.1 width tl.2 = i ∧ tileIndex tl.1 width tl.2 < n) ∧
      ∀ tl', (tl'.1 < tiles ∧ tl'.2 < width ∧ tileIndex tl'.1 width tl'.2 = i) → tl' = tl := by
  refine ⟨(i / width, i % width), ⟨?_, ?_, ?_, ?_⟩, ?_⟩
  · have hgt : i < tiles * width := by omega
    exact Nat.div_lt_of_lt_mul (by rwa [Nat.mul_comm] at hgt)
  · exact Nat.mod_lt _ hw
  · unfold tileIndex
    rw [Nat.mul_comm]
    exact Nat.div_add_mod i width
  · have hidx : tileIndex (i / width) width (i % width) = i := by
      unfold tileIndex
      rw [Nat.mul_comm]
      exact Nat.div_add_mod i width
    rwa [hidx]
  · rintro ⟨t, l⟩ ⟨_, hl, htl⟩
    have h1 : i / width = t := by
      rw [← htl]
      exact div_tileIndex width t l hw hl
    have h2 : i % width = l := by
      rw [← htl]
      exact mod_tileIndex width t l hw hl
    rw [h1, h2]

/-- **Which tail lanes are active.** With a nonempty remainder
    (`0 < n % width`), the last tile is the partial tail tile
    `tailTiles n width - 1 = n / width`, and its lane `l` is active exactly
    when `l < n % width`. The lanes `l >= n % width` of that tile are
    precisely the deactivated ones. This is the logical mask predicate; see
    the module header for what it does and does not claim about hardware. -/
theorem tail_active_iff (n width l : Nat) (hw : 0 < width) (hmod : 0 < n % width)
    (hl : l < width) :
    tileIndex (tailTiles n width - 1) width l < n <-> l < n % width := by
  let m := n / width
  let r := n % width
  have hpos : 0 < r := hmod
  have hrlt : r < width := Nat.mod_lt n hw
  have hn : n = m * width + r := by
    rw [Nat.mul_comm]
    exact (Nat.div_add_mod n width).symm
  -- Normal form of the ceiling argument: `n + width - 1 = m*width + (r-1) + width`.
  have hnorm : n + width - 1 = m * width + (r - 1) + width := by
    rw [hn, Nat.add_assoc]
    have h1w : 1 ≤ r + width := by omega
    rw [Nat.add_sub_assoc h1w]
    rw [show r + width - 1 = (r - 1) + width from by omega]
    exact (Nat.add_assoc (m * width) (r - 1) width).symm
  -- `tailTiles n width = m + 1`, squeezed between `(m+1)*width <= n+width-1`
  -- and `n+width-1 < (m+2)*width`.
  have hlast : tailTiles n width - 1 = m := by
    unfold tailTiles
    have heq : (n + width - 1) / width = m + 1 := by
      have hlo : (m + 1) * width <= n + width - 1 := by
        rw [Nat.succ_mul m width, hnorm, Nat.add_assoc]
        exact Nat.add_le_add_left (Nat.le_add_left width (r - 1)) (m * width)
      have hm2 : (m + 2) * width = (m * width + width) + width := by
        rw [show m + 2 = (m + 1) + 1 from by omega, Nat.succ_mul (m + 1) width,
            Nat.succ_mul m width]
      have hi : n + width - 1 < (m + 2) * width := by
        rw [hnorm, hm2]
        have hinner : m * width + (r - 1) < m * width + width :=
          Nat.add_lt_add_left (by omega) (m * width)
        exact (Nat.add_lt_add_right hinner width)
      have hle : (n + width - 1) / width <= m + 1 :=
        Nat.le_of_lt_succ ((Nat.div_lt_iff_lt_mul hw).mpr hi)
      exact Nat.le_antisymm hle ((Nat.le_div_iff_mul_le hw).mpr hlo)
    rw [heq]
    exact Nat.add_sub_cancel_right m 1
  rw [hlast]
  unfold tileIndex
  constructor
  · intro hlt
    rw [hn] at hlt
    rw [Nat.add_lt_add_iff_left] at hlt
    rw [show n % width = r from rfl]
    exact hlt
  · intro hlr
    rw [show n % width = r from rfl] at hlr
    rw [hn]
    exact Nat.add_lt_add_left hlr (m * width)

/-- **The mutation that removes the mask writes out of bounds.** A tail lane
    the mask deactivates (`l >= n % width`) addresses an output at or past
    `n`. Contrapositive half of `tail_active_iff`: if the lane's address were
    below `n`, the lane would be active, contradicting `n % width <= l`. -/
theorem unmasked_tail_out_of_bounds (n width l : Nat) (hw : 0 < width)
    (hmod : 0 < n % width) (hl : l < width) (hmask : n % width <= l) :
    n <= tileIndex (tailTiles n width - 1) width l := by
  have hnlt : ¬ tileIndex (tailTiles n width - 1) width l < n := by
    intro hlt
    have hlr : l < n % width := (tail_active_iff n width l hw hmod hl).mp hlt
    omega
  exact Nat.le_of_not_lt hnlt

/-- Concrete witness for the small corner: `n = 5`, `width = 4`. Two tiles
    cover 8 addresses; lane `(1, 1)` of the partial last tile sits exactly on
    `5`, the first deactivated address. Closed by `decide`. -/
theorem unmasked_witness_5_4 :
    tailTiles 5 4 = 2 ∧ 5 < grid (tailTiles 5 4) 4 ∧
      ∃ t l, t < tailTiles 5 4 ∧ l < 4 ∧ 5 <= tileIndex t 4 l :=
  ⟨by decide, by decide, ⟨1, 1, by decide, by decide, by decide⟩⟩

/-- Concrete witness for the `g_quant_q8` group arithmetic only (`n = 72`
    32-value groups, i.e. 2,304 values at width 2304): the grid has 3 tiles, the tail remainder is
    8, and lane `8` of the last tile sits exactly on `72`, past the covered
    range. This is grid arithmetic about the kernel's group shape, not a
    claim about the kernel itself. Closed by `decide`. -/
theorem q8_grid_witness :
    tailTiles 72 32 = 3 ∧ 72 % 32 = 8 ∧ tileIndex 2 32 8 = 72 ∧ ¬ (tileIndex 2 32 8 < 72) := by
  decide

end WaveTheorem.Layout
