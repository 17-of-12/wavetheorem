import WaveTheorem.Campaign.KvConfig

/-!
# WaveTheorem.Campaign.KvGroup

Layout arithmetic for a grouped-scale quantised KV row. Two families, one model:

* **4-bit nibble records** — the rdna4-amd-infer record: `rowElems` elements
  are packed two per byte, the f16 scales trail the payload, and every
  `groupElems` elements share one scale. ExLlamaV3 shares the 32-element
  grouping but keeps its scales in a separate tensor, so it is not the source
  for the trailing-scale byte layout. With 128 elements, 32 per group and f16 scales the record is
  64 + 4*2 = 72 bytes, which is the record T2 has to specify.
* **int8 rows** — the Radiance pattern: `2 * headDim` one-byte codes followed by
  one f16 scale for K and one for V, so `2*headDim + 4` bytes per head per plane.

What is proved here is the *layout*: the element -> (byte, nibble) map is
injective, the element -> group map is injective, every element lands inside its
group and inside the record, and the concrete record/row sizes reduce to the
numbers the kernel ABI uses. These are `Nat` identities, like
`WaveTheorem.Core.Layout`: no machine-integer wrap, no floating point.

What is deliberately **not** here:

* the quantiser's arithmetic and its error bound (`|dequant (quant x) - x| ≤ s/2`);
  that is a statement about `Int`/rational arithmetic and belongs in its own
  module, not in a layout lemma;
* the LUT contents (nibble -> value); that is a finite table and a `decide`-sized
  obligation once the format is fixed;
* any claim that the kernel emits this layout. This is the specification the
  kernel package's contract must bind to.
-/

namespace WaveTheorem.Campaign

/-! ## 4-bit grouped-scale records -/

/-- One quantised row: `rowElems` elements, one scale per `groupElems`, each
scale `scaleBytes` wide. Elements are nibbles, two per byte. -/
structure GroupedRow where
  /-- Elements in the row (e.g. 128 for one head of one plane). -/
  rowElems : Nat
  /-- Elements sharing one scale (e.g. 32). -/
  groupElems : Nat
  /-- Bytes per scale (2 for f16). -/
  scaleBytes : Nat
  deriving Repr, DecidableEq

namespace GroupedRow

/-- Bytes of packed nibbles: two elements per byte, rounded up. -/
def nibbleBytes (r : GroupedRow) : Nat := (r.rowElems + 1) / 2

/-- Number of scale groups: ceiling division. -/
def groupCount (r : GroupedRow) : Nat :=
  (r.rowElems + r.groupElems - 1) / r.groupElems

/-- Total record size in bytes. -/
def recordBytes (r : GroupedRow) : Nat :=
  r.nibbleBytes + r.groupCount * r.scaleBytes

/-- Group index of element `i`. -/
def groupOf (r : GroupedRow) (i : Nat) : Nat := i / r.groupElems

/-- Position of element `i` inside its group. -/
def groupOffset (r : GroupedRow) (i : Nat) : Nat := i % r.groupElems

/-- Byte holding element `i`. -/
def byteOf (_r : GroupedRow) (i : Nat) : Nat := i / 2

/-- Which nibble of that byte: 0 low, 1 high. -/
def halfOf (_r : GroupedRow) (i : Nat) : Nat := i % 2

/-- Byte offset of the scale for element `i`, after the nibble array. -/
def scaleOffset (r : GroupedRow) (i : Nat) : Nat :=
  r.nibbleBytes + r.groupOf i * r.scaleBytes

/-! ### The ceiling-division facts the bounds need -/

/-- The group count multiplied by the group size covers the row. This is the
fact that makes every element index land in a real group. -/
theorem groupCount_mul_ge (r : GroupedRow) (hge : 0 < r.groupElems) :
    r.rowElems ≤ r.groupCount * r.groupElems := by
  unfold groupCount
  generalize hn : r.rowElems + r.groupElems - 1 = n
  have hmod := Nat.mod_lt n hge
  have hdiv := Nat.div_add_mod n r.groupElems
  -- rotate the product to the order the goal uses
  have hdiv' : n / r.groupElems * r.groupElems + n % r.groupElems = n := by
    rw [Nat.mul_comm] at hdiv
    exact hdiv
  omega

/-- Bytes of packed nibbles cover the row: every element index below `rowElems`
has a real byte. -/
theorem nibbleBytes_mul_two_ge (r : GroupedRow) :
    r.rowElems ≤ r.nibbleBytes * 2 := by
  unfold nibbleBytes
  generalize hn : r.rowElems + 1 = n
  have hmod := Nat.mod_lt n (by decide : 0 < 2)
  have hdiv := Nat.div_add_mod n 2
  have hdiv' : n / 2 * 2 + n % 2 = n := by
    rw [Nat.mul_comm] at hdiv
    exact hdiv
  omega

/-! ### Injectivity: the layout does not alias two elements -/

/-- Two elements with the same group and the same offset in that group are the
same element. -/
theorem groupOf_groupOffset_inj (r : GroupedRow) {i j : Nat}
    (_hi : i < r.rowElems) (_hj : j < r.rowElems)
    (hg : r.groupOf i = r.groupOf j) (ho : r.groupOffset i = r.groupOffset j) :
    i = j := by
  simp only [groupOf] at hg
  simp only [groupOffset] at ho
  have hdi := Nat.div_add_mod i r.groupElems
  have hdj := Nat.div_add_mod j r.groupElems
  have hdi' : i / r.groupElems * r.groupElems + i % r.groupElems = i := by
    rw [Nat.mul_comm] at hdi; exact hdi
  have hdj' : j / r.groupElems * r.groupElems + j % r.groupElems = j := by
    rw [Nat.mul_comm] at hdj; exact hdj
  -- both decompositions agree componentwise, so the numbers agree
  have : i / r.groupElems * r.groupElems + i % r.groupElems =
         j / r.groupElems * r.groupElems + j % r.groupElems := by
    rw [hg, ho]
  omega

/-- Two elements in the same byte at the same nibble are the same element. -/
theorem byteOf_halfOf_inj (r : GroupedRow) {i j : Nat}
    (_hi : i < r.rowElems) (_hj : j < r.rowElems)
    (hb : r.byteOf i = r.byteOf j) (hh : r.halfOf i = r.halfOf j) :
    i = j := by
  simp only [byteOf] at hb
  simp only [halfOf] at hh
  have hdi := Nat.div_add_mod i 2
  have hdj := Nat.div_add_mod j 2
  have h2 : i / 2 * 2 + i % 2 = j / 2 * 2 + j % 2 := by rw [hb, hh]
  omega

/-- Every element index lands in a real group. -/
theorem groupOf_lt_groupCount (r : GroupedRow) (hge : 0 < r.groupElems)
    {i : Nat} (hi : i < r.rowElems) : r.groupOf i < r.groupCount := by
  unfold groupOf groupCount
  rw [Nat.div_lt_iff_lt_mul hge]
  exact Nat.lt_of_lt_of_le hi (groupCount_mul_ge r hge)

/-- Every element index lands inside its group. -/
theorem groupOffset_lt (r : GroupedRow) (hge : 0 < r.groupElems) {i : Nat} :
    r.groupOffset i < r.groupElems := by
  unfold groupOffset
  exact Nat.mod_lt i hge

/-- Every element index lands in a real byte of the nibble array. -/
theorem byteOf_lt_nibbleBytes (r : GroupedRow) {i : Nat} (hi : i < r.rowElems) :
    r.byteOf i < r.nibbleBytes := by
  unfold byteOf nibbleBytes
  rw [Nat.div_lt_iff_lt_mul (by decide : 0 < 2)]
  omega

/-- The scale a row element selects is inside the record. -/
theorem scaleOffset_lt_recordBytes (r : GroupedRow) (hge : 0 < r.groupElems)
    (_hs : 0 < r.scaleBytes) {i : Nat} (hi : i < r.rowElems) :
    r.scaleOffset i + r.scaleBytes ≤ r.recordBytes := by
  unfold scaleOffset recordBytes
  have hlt := groupOf_lt_groupCount r hge hi
  have hmul : (r.groupOf i + 1) * r.scaleBytes ≤ r.groupCount * r.scaleBytes :=
    Nat.mul_le_mul_right _ (by omega)
  rw [Nat.succ_mul] at hmul
  omega

/-! ### The concrete records the kernel ABI uses -/

/-- The 4-bit record from rdna4-amd-infer: 128 elements, 32 per group, f16
scales, 64 bytes of nibbles plus 4*2 bytes of scales. -/
def rdna4Record : GroupedRow :=
  { rowElems := 128, groupElems := 32, scaleBytes := 2 }

/-- 128 elements is four groups of 32. -/
theorem rdna4Record_groups : rdna4Record.groupCount = 4 := by decide

/-- The record is 72 bytes. -/
theorem rdna4Record_bytes : rdna4Record.recordBytes = 72 := by decide

/-- The last element's scale ends exactly at byte 72: the record has no trailing
gap and no overflow. -/
theorem rdna4Record_last_scale_fits :
    rdna4Record.scaleOffset 127 + rdna4Record.scaleBytes = 72 := by decide

end GroupedRow

/-! ## int8 rows with per-token-head scales -/

/-- One int8 K+V row for one head of one plane: `2 * headDim` codes followed by
a K scale and a V scale, each `scaleBytes` wide. -/
structure Int8Row where
  /-- Head dimension (128 for Inkling). -/
  headDim : Nat
  /-- Bytes per scale (2 for f16). -/
  scaleBytes : Nat
  deriving Repr, DecidableEq

namespace Int8Row

/-- Elements in the row: K then V, one byte each. -/
def elems (r : Int8Row) : Nat := 2 * r.headDim

/-- Byte offset of the K scale. -/
def kScaleOffset (r : Int8Row) : Nat := r.elems

/-- Byte offset of the V scale. -/
def vScaleOffset (r : Int8Row) : Nat := r.elems + r.scaleBytes

/-- Total row size. -/
def rowBytes (r : Int8Row) : Nat := r.elems + 2 * r.scaleBytes

/-- K and V scales do not overlap. -/
theorem scales_disjoint (r : Int8Row) (_hs : 0 < r.scaleBytes) :
    r.kScaleOffset + r.scaleBytes ≤ r.vScaleOffset := by
  unfold kScaleOffset vScaleOffset
  omega

/-- The two scales end exactly at the row size. -/
theorem rowBytes_eq (r : Int8Row) :
    r.vScaleOffset + r.scaleBytes = r.rowBytes := by
  unfold vScaleOffset rowBytes elems
  omega

/-- Inkling's row: 128-dim head, f16 scales, 260 bytes (256 codes + 4). -/
def inklingRow : Int8Row := { headDim := 128, scaleBytes := 2 }

theorem inklingRow_bytes : inklingRow.rowBytes = 260 := by decide

theorem inklingRow_k_scale : inklingRow.kScaleOffset = 256 := by decide

theorem inklingRow_v_scale : inklingRow.vScaleOffset = 258 := by decide

end Int8Row

end WaveTheorem.Campaign
