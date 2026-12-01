import WaveTheorem.Campaign.KvHeadRow

/-!
# WaveTheorem.Campaign.KvBlockRow

Block-strided token/head addressing for the int8 KV layout, as verified on
[gpu-host] from the Radiance source (HEAD 1cf294f, `core/runtime/kvbind.cpp:41-44`,
`ctx.h:140-142`): the cache tensor is

    [pool_blocks, n_head_kv, block_size, 2 * headDim + 4]

so each `(block, head)` owns `block_size` consecutive `Int8Row`s — one per
position inside the block — the stride between heads is `block_size * rowBytes`,
the stride between positions inside a block is `rowBytes`, and the layer is a
separate cache (operand offset), not part of the row stride:

    blockOffset heads blockSize r b h p = ((b * heads + h) * blockSize + p) * r.rowBytes

is the byte offset of the row for block `b`, head `h`, position `p` inside the
block, with `heads` heads per block and `blockSize` positions per head. The K
and V scale addresses are the block offset plus the in-row offsets
`Int8Row.kScaleOffset` / `Int8Row.vScaleOffset`.

Why this module exists: `KvHeadRow.rowOffset` models a flat
`(token * heads + h) * rowBytes`, which is only the special case
`blockSize = 1`. In the real layout head 1 of block 0 starts at
`blockSize * rowBytes`, not at `rowBytes` — `flat_mismatch` records the
witness for Inkling's row (`128 * 260` vs `260`).

What is proved: the three-way mixed-radix index does not alias — two in-range
`(block, head, position)` triples with the same block offset are the same
triple; a whole row (codes plus both scales) of any in-range triple ends no
later than the end of the `blocks * heads * blockSize` rows of buffer; the two
scales of one row do not overlap; and the V scale of any in-range row ends no
later than the end of buffer.

As in `KvHeadRow` and `KvGroup` this is `Nat`-arithmetic layout
specification: no machine-integer wrap, no floating point, and no claim that
any kernel emits this layout — that binding is the kernel package's contract
to make.
-/

namespace WaveTheorem.Campaign

/-! ## Row addressing over (block, head, position) -/

/-- Byte offset of the row for block `b`, head `h`, position `p` inside the
block, in a layout with `heads` heads per block and `blockSize` positions per
head. -/
def blockOffset (heads blockSize : Nat) (r : Int8Row) (b h p : Nat) : Nat :=
  ((b * heads + h) * blockSize + p) * r.rowBytes

/-- Absolute byte address of the K scale of the row for `(b, h, p)`. -/
def kScaleAddrBlock (heads blockSize : Nat) (r : Int8Row) (b h p : Nat) : Nat :=
  blockOffset heads blockSize r b h p + r.kScaleOffset

/-- Absolute byte address of the V scale of the row for `(b, h, p)`. -/
def vScaleAddrBlock (heads blockSize : Nat) (r : Int8Row) (b h p : Nat) : Nat :=
  blockOffset heads blockSize r b h p + r.vScaleOffset

/-! ### No aliasing: the block-strided flat index recovers (block, head, position) -/

/-- Two in-range `(block, head, position)` triples with the same block offset
are the same triple: the flat index is divided twice —
`p = index % blockSize`, `h = (index / blockSize) % heads`,
`b = (index / blockSize) / heads`. -/
theorem blockOffset_inj (r : Int8Row) (hr : 0 < r.rowBytes)
    {blocks heads blockSize : Nat} (hh : 0 < heads) (hp : 0 < blockSize)
    {b1 h1 p1 b2 h2 p2 : Nat}
    (_hb1 : b1 < blocks) (_hb2 : b2 < blocks)
    (hh1 : h1 < heads) (hh2 : h2 < heads)
    (hp1 : p1 < blockSize) (hp2 : p2 < blockSize)
    (heq : blockOffset heads blockSize r b1 h1 p1 = blockOffset heads blockSize r b2 h2 p2) :
    b1 = b2 /\ h1 = h2 /\ p1 = p2 := by
  unfold blockOffset at heq
  -- cancel the positive row size, then work on the flat index
  have heq' : (b1 * heads + h1) * blockSize + p1 = (b2 * heads + h2) * blockSize + p2 :=
    Nat.mul_right_cancel hr heq
  -- the position is the flat index modulo blockSize
  have hm1 : ((b1 * heads + h1) * blockSize + p1) % blockSize = p1 := by
    rw [Nat.add_comm, Nat.mul_comm, Nat.add_mul_mod_self_left, Nat.mod_eq_of_lt hp1]
  have hm2 : ((b2 * heads + h2) * blockSize + p2) % blockSize = p2 := by
    rw [Nat.add_comm, Nat.mul_comm, Nat.add_mul_mod_self_left, Nat.mod_eq_of_lt hp2]
  have hp_eq : p1 = p2 := by rw [← hm1, ← hm2, heq']
  -- the quotient by blockSize recovers b * heads + h
  have hq1 : ((b1 * heads + h1) * blockSize + p1) / blockSize = b1 * heads + h1 := by
    rw [Nat.add_comm, Nat.mul_comm, Nat.add_mul_div_left (H := hp), Nat.div_eq_of_lt hp1, Nat.zero_add]
  have hq2 : ((b2 * heads + h2) * blockSize + p2) / blockSize = b2 * heads + h2 := by
    rw [Nat.add_comm, Nat.mul_comm, Nat.add_mul_div_left (H := hp), Nat.div_eq_of_lt hp2, Nat.zero_add]
  have hneq : b1 * heads + h1 = b2 * heads + h2 := by
    have hq : ((b1 * heads + h1) * blockSize + p1) / blockSize =
        ((b2 * heads + h2) * blockSize + p2) / blockSize := by
      rw [heq']
    rw [hq1, hq2] at hq
    exact hq
  -- the head is (b * heads + h) modulo heads
  have hm3 : (b1 * heads + h1) % heads = h1 := by
    rw [Nat.add_comm, Nat.mul_comm, Nat.add_mul_mod_self_left, Nat.mod_eq_of_lt hh1]
  have hm4 : (b2 * heads + h2) % heads = h2 := by
    rw [Nat.add_comm, Nat.mul_comm, Nat.add_mul_mod_self_left, Nat.mod_eq_of_lt hh2]
  have hh_eq : h1 = h2 := by rw [← hm3, ← hm4, hneq]
  -- the block is (b * heads + h) divided by heads
  have hd1 : (b1 * heads + h1) / heads = b1 := by
    rw [Nat.add_comm, Nat.mul_comm, Nat.add_mul_div_left (H := hh), Nat.div_eq_of_lt hh1, Nat.zero_add]
  have hd2 : (b2 * heads + h2) / heads = b2 := by
    rw [Nat.add_comm, Nat.mul_comm, Nat.add_mul_div_left (H := hh), Nat.div_eq_of_lt hh2, Nat.zero_add]
  have hb_eq : b1 = b2 := by rw [← hd1, ← hd2, hneq]
  exact ⟨hb_eq, hh_eq, hp_eq⟩

/-! ### The buffer bound: every in-range row ends inside the buffer -/

/-- The row for any in-range `(b, h, p)` — codes plus both scales — ends no
later than the end of the `blocks * heads * blockSize` rows of buffer. -/
theorem blockOffset_lt {blocks heads blockSize : Nat} (r : Int8Row) {b h p : Nat}
    (hb : b < blocks) (hh : h < heads) (hp : p < blockSize) :
    blockOffset heads blockSize r b h p + r.rowBytes <= blocks * heads * blockSize * r.rowBytes := by
  unfold blockOffset
  -- the flat index of the next row is at most (b * heads + h) * blockSize + blockSize
  have hB : (b * heads + h) * blockSize + p + 1 ≤ (b * heads + h) * blockSize + blockSize := by
    rw [Nat.add_assoc]
    exact Nat.add_le_add_left (Nat.succ_le_of_lt hp) ((b * heads + h) * blockSize)
  -- ... and (b * heads + h) * blockSize + blockSize ≤ (b + 1) * heads * blockSize,
  -- because h + 1 ≤ heads
  have hM : (b * heads + h) * blockSize + blockSize ≤ (b + 1) * heads * blockSize := by
    have hM0 : (b * heads + h) * blockSize + blockSize ≤ (b * heads + heads) * blockSize := by
      rw [Nat.add_mul, Nat.add_mul, Nat.add_assoc, ← Nat.succ_mul]
      exact Nat.add_le_add_left (Nat.mul_le_mul_right blockSize (Nat.succ_le_of_lt hh)) (b * heads * blockSize)
    have hE : b * heads + heads = (b + 1) * heads := by rw [Nat.succ_mul]
    rw [hE] at hM0
    exact hM0
  -- ... and (b + 1) * heads * blockSize ≤ blocks * heads * blockSize
  have hG : (b + 1) * heads * blockSize ≤ blocks * heads * blockSize :=
    Nat.mul_le_mul_right blockSize (Nat.mul_le_mul_right heads (Nat.succ_le_of_lt hb))
  -- so the flat index of the next row is at most blocks * heads * blockSize
  have hH : (b * heads + h) * blockSize + p + 1 ≤ blocks * heads * blockSize :=
    Nat.le_trans (Nat.le_trans hB hM) hG
  -- ((... + p) * rowBytes) + rowBytes = (... + p + 1) * rowBytes
  have hS : ((b * heads + h) * blockSize + p) * r.rowBytes + r.rowBytes =
      ((b * heads + h) * blockSize + p + 1) * r.rowBytes := by
    rw [← Nat.succ_mul]
  rw [hS]
  exact Nat.mul_le_mul_right r.rowBytes hH

/-! ### The scales inside one row -/

/-- Within one row, the K scale (with its `scaleBytes`) ends no later than
where the V scale starts: the two scales of a row do not overlap. -/
theorem scaleAddrBlock_disjoint (r : Int8Row) (_hs : 0 < r.scaleBytes) (heads blockSize b h p : Nat) :
    kScaleAddrBlock heads blockSize r b h p + r.scaleBytes <= vScaleAddrBlock heads blockSize r b h p := by
  unfold kScaleAddrBlock vScaleAddrBlock blockOffset Int8Row.kScaleOffset Int8Row.vScaleOffset
  omega

/-- The V scale of any in-range row ends no later than the end of the
`blocks * heads * blockSize` rows of buffer. -/
theorem scaleAddrBlock_lt {blocks heads blockSize : Nat} (r : Int8Row) {b h p : Nat}
    (hb : b < blocks) (hh : h < heads) (hp : p < blockSize) :
    vScaleAddrBlock heads blockSize r b h p + r.scaleBytes <= blocks * heads * blockSize * r.rowBytes := by
  unfold vScaleAddrBlock blockOffset
  -- the two scales occupy exactly the tail of the row (Int8Row.rowBytes_eq)
  have hA : ((b * heads + h) * blockSize + p) * r.rowBytes + r.vScaleOffset + r.scaleBytes ≤
      ((b * heads + h) * blockSize + p) * r.rowBytes + r.rowBytes := by
    rw [← Int8Row.rowBytes_eq, Nat.add_assoc]
    omega
  -- and the row itself ends inside the buffer
  exact Nat.le_trans hA (blockOffset_lt r hb hh hp)

/-! ### The old flat model is wrong for block_size > 1 -/

/-- The witness that the old flat model and the block-strided layout disagree:
with Inkling's row (260 bytes), 8 heads and a block of 128 positions, head 1
of block 0 starts at `128 * 260` in the Radiance layout, while
`KvHeadRow.rowOffset` puts it at `260`. -/
theorem flat_mismatch : blockOffset 8 128 Int8Row.inklingRow 0 1 0 = 128 * 260 /\ rowOffset 8 Int8Row.inklingRow 0 1 = 260 := by decide

end WaveTheorem.Campaign
