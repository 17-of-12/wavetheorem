import WaveTheorem.Campaign.KvGroup

/-!
# WaveTheorem.Campaign.KvHeadRow

Token × head index composition for the int8 KV layout.

`KvGroup.Int8Row` fixes one row — `2 * headDim` one-byte codes followed by one
f16 scale for K and one for V (`260` bytes for Inkling). This module fixes the
address of a row when every `(token, head)` pair owns its own row: the rows are
laid out row-major over `t * heads + h`, and

    rowOffset heads r t h = (t * heads + h) * r.rowBytes

is the byte offset of the row for token `t`, head `h`. The K and V scale
addresses are the row offset plus the in-row offsets
`Int8Row.kScaleOffset` / `Int8Row.vScaleOffset`.

What is proved: the row-major flat index does not alias — two in-range
`(token, head)` pairs have the same row offset only if they are the same pair;
a whole row (codes plus both scales) of any in-range pair ends no later than
the end of the `tokens * heads` rows of buffer; and the two scales of one row
do not overlap.

As in `KvGroup` this is `Nat`-arithmetic layout specification: no
machine-integer wrap, no floating point, and no claim that any kernel emits
this layout — that binding is the kernel package's contract to make.
-/

/-! **Superseded for the Radiance cache.** This module models a flat token-major
layout, `(token * heads + head) * rowBytes`. The Radiance int8 cache is
`[pool_blocks, n_head_kv, block_size, 260]`, so the real head stride is
`block_size * rowBytes`, not `rowBytes`; `KvBlockRow` models that layout and
`flat_mismatch` witnesses the difference (head 1 sits at `128 * 260`, not
`260`). Keep this module only as the flat strawman the block-strided module
refutes. -/

namespace WaveTheorem.Campaign

/-! ## Row addressing over (token, head) -/

/-- Byte offset of the row for token `t`, head `h`, in a layout with `heads`
heads per token. -/
def rowOffset (heads : Nat) (r : Int8Row) (t h : Nat) : Nat :=
  (t * heads + h) * r.rowBytes

/-- Absolute byte address of the K scale of the row for `(t, h)`. -/
def kScaleAddr (heads : Nat) (r : Int8Row) (t h : Nat) : Nat :=
  rowOffset heads r t h + r.kScaleOffset

/-- Absolute byte address of the V scale of the row for `(t, h)`. -/
def vScaleAddr (heads : Nat) (r : Int8Row) (t h : Nat) : Nat :=
  rowOffset heads r t h + r.vScaleOffset

/-! ### No aliasing: the flat index recovers (token, head) -/

/-- Equal row offsets of two in-range `(token, head)` pairs mean the same
token and the same head: the row-major flat index does not alias. -/
theorem rowOffset_inj (r : Int8Row) (hr : 0 < r.rowBytes) {heads : Nat} (hh : 0 < heads)
    {t1 h1 t2 h2 : Nat} (hh1 : h1 < heads) (hh2 : h2 < heads)
    (heq : rowOffset heads r t1 h1 = rowOffset heads r t2 h2) : t1 = t2 ∧ h1 = h2 := by
  unfold rowOffset at heq
  -- cancel the positive row size, then recover the pair from the mixed-radix
  -- decomposition of the flat index
  have heq' : t1 * heads + h1 = t2 * heads + h2 := Nat.mul_right_cancel hr heq
  -- the quotient by `heads` recovers the token (the remainder is `< heads`)
  have hd1 : (t1 * heads + h1) / heads = t1 := by
    rw [Nat.add_comm, Nat.mul_comm, Nat.add_mul_div_left (H := hh), Nat.div_eq_of_lt hh1, Nat.zero_add]
  have hd2 : (t2 * heads + h2) / heads = t2 := by
    rw [Nat.add_comm, Nat.mul_comm, Nat.add_mul_div_left (H := hh), Nat.div_eq_of_lt hh2, Nat.zero_add]
  have heqdiv : (t1 * heads + h1) / heads = (t2 * heads + h2) / heads := by rw [heq']
  have hteq : t1 = t2 := by rw [← hd1, heqdiv, hd2]
  -- the remainder modulo `heads` recovers the head
  have hm1 : (t1 * heads + h1) % heads = h1 := by
    rw [Nat.add_comm, Nat.mul_comm, Nat.add_mul_mod_self_left, Nat.mod_eq_of_lt hh1]
  have hm2 : (t2 * heads + h2) % heads = h2 := by
    rw [Nat.add_comm, Nat.mul_comm, Nat.add_mul_mod_self_left, Nat.mod_eq_of_lt hh2]
  have hheq : h1 = h2 := by rw [← hm1, ← hm2, heq']
  exact ⟨hteq, hheq⟩

/-- The row for any in-range `(t, h)` — codes plus both scales — ends no later
than the end of the `tokens * heads` rows of buffer. -/
theorem rowOffset_lt {tokens heads : Nat} (r : Int8Row) {t h : Nat}
    (ht : t < tokens) (hh : h < heads) :
    rowOffset heads r t h + r.rowBytes ≤ tokens * heads * r.rowBytes := by
  unfold rowOffset
  -- the flat index of the next row is at most tokens * heads
  have hB : (t * heads + h) + 1 ≤ t * heads + heads := by
    rw [Nat.add_assoc]
    exact Nat.add_le_add_left (Nat.succ_le_of_lt hh) (t * heads)
  have hC : t * heads + heads ≤ tokens * heads := by
    rw [← Nat.succ_mul]
    exact Nat.mul_le_mul_right heads (Nat.succ_le_of_lt ht)
  have hA : (t * heads + h) + 1 ≤ tokens * heads := Nat.le_trans hB hC
  have hD : (t * heads + h) * r.rowBytes + r.rowBytes = ((t * heads + h) + 1) * r.rowBytes := by
    rw [← Nat.succ_mul]
  rw [hD]
  exact Nat.mul_le_mul_right r.rowBytes hA

/-- Within one row, the K scale (with its `scaleBytes`) ends no later than
where the V scale starts: the two scales of a row do not overlap. -/
theorem scaleAddr_disjoint (r : Int8Row) (_hs : 0 < r.scaleBytes) (heads t h : Nat) :
    kScaleAddr heads r t h + r.scaleBytes ≤ vScaleAddr heads r t h := by
  unfold kScaleAddr vScaleAddr rowOffset Int8Row.kScaleOffset Int8Row.vScaleOffset
  omega

/-- The V scale of any in-range row ends no later than the end of the
`tokens * heads` rows of buffer. -/
theorem scaleAddr_lt {tokens heads : Nat} (r : Int8Row) {t h : Nat}
    (ht : t < tokens) (hh : h < heads) :
    vScaleAddr heads r t h + r.scaleBytes ≤ tokens * heads * r.rowBytes := by
  unfold vScaleAddr rowOffset
  -- the two scales occupy exactly the tail of the row (Int8Row.rowBytes_eq)
  have hA : (t * heads + h) * r.rowBytes + r.vScaleOffset + r.scaleBytes ≤
      (t * heads + h) * r.rowBytes + r.rowBytes := by
    rw [← Int8Row.rowBytes_eq, Nat.add_assoc]
    omega
  -- and the row itself ends inside the buffer
  exact Nat.le_trans hA (rowOffset_lt r ht hh)

end WaveTheorem.Campaign
