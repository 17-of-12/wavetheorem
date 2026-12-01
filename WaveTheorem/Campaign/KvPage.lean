import WaveTheorem.Campaign.KvConfig

/-!
# WaveTheorem.Campaign.KvPage

Paged block-table arithmetic, modelled on the CK tile FMHA page navigator
(`composable_kernel/include/ck_tile/ops/fmha/block/page_block_navigator.hpp`,
`TrivialPageBlockNavigator`, lines 260-330). The C++ computes, for a page of size
`page_block_size` and a physical block table `physical_block_indices`:

* `get_block_index(origin)        = integer_divide_floor(origin, page_block_size)`
* `to_local_window_origin(origin) = origin - page_block_size * floor(origin / page_block_size)`
* `to_global_window_origin(b,l)   = b * page_block_size + l`
* `get_block_ptr(b) = physical_blocks + physical_block_indices[b] * block_stride + fixed_offset`
  (the C++ returns `nullptr` when `b >= num_blocks`; this module models only the
  in-range address)
* `is_last_block(b)               = (b + 1 == num_blocks)`

This module is the `Nat` reading of those index expressions on one
`VirtualDim` axis (the C++ selects the axis; the two-axis tensor shape is not
modelled), plus the round-trip facts the navigator relies on: the in-page offset is below the page size, the index
of a page's global origin is its block, its local offset is the requested one, and
`index`/`local` of an arbitrary offset recombine to that offset. Plus the addressing
injectivity a block table must provide for a page to be addressable at all: with an
injective table and `offset < stride`, an address determines `(block, offset)`.
Injectivity is a sufficient condition, not a requirement of paged KV: two logical
blocks may legitimately share one physical block, and that case needs a different
ownership/refcount obligation which this module does not model.

Evidence level (`docs/02-TRUST.md` §1): these are `PROVED_KERNEL`-shaped proofs —
core `Nat` lemmas only, no `sorry`, no `admit`, no `native_decide`, no new axiom, no
`maxHeartbeats` override. They are registered in
`WaveTheorem/Checks/AxiomAudit.lean` (commit 135610a), so the build-time audit
covers them.

A naming note: the campaign spec spells the in-page offset `local`. `local` is a
reserved keyword in the pinned toolchain (`leanprover/lean4:v4.36.0`) and cannot be a
binder name — `def f (local : Nat)` is a parse error — so the binders are named `loc`
and `l1`/`l2`. The definitions and statements are otherwise exactly as specified, and
nothing but the identifier spelling changed.

What is **not** modelled here: the `int32_t`/`index_t` widths of the C++ (everything
here is unbounded `Nat`, so no wraparound), the `VirtualDim` two-axis tensor shape,
the `complete_view`/`last_view` descriptor swap that `is_last_block` selects, tensor
bounds, and anything about the kernel that reads those pointers. A page layout that
satisfies these lemmas is arithmetically consistent, not fast, and not yet bound to
a code object.
-/

namespace WaveTheorem.Campaign

/-! ## The five expressions of the navigator -/

/-- `get_block_index`: which page owns the global offset `g`, for page size `P`. -/
def pageIndex (g P : Nat) : Nat := g / P

/-- `to_local_window_origin`: the offset inside the owning page. The C++ writes this
as `origin - page_block_size * floor(origin / page_block_size)`, which is `Nat.mod`. -/
def pageLocal (g P : Nat) : Nat := g % P

/-- `to_global_window_origin`: the global offset of `loc` inside `block`
(the spec's `local`; the name is a keyword in 4.36, see the module note). -/
def pageOrigin (block P loc : Nat) : Nat := block * P + loc

/-- `get_block_ptr` plus the in-page offset: the table entry scaled by the block
stride, the table's fixed offset, and the byte offset inside the block. -/
def pageAddress (table : Nat -> Nat) (stride fixed block loc : Nat) : Nat :=
  table block * stride + fixed + loc

/-- `is_last_block`: the block whose tensor view is the short `last_view`. -/
def isLast (block numBlocks : Nat) : Prop := block + 1 = numBlocks

/-! ## Round trips -/

/-- The in-page offset is always below the page size. The C++ never states this
because `%` gives it for free; here it is `Nat.mod_lt`. -/
theorem pageLocal_lt (hP : 0 < P) (g : Nat) : pageLocal g P < P := by
  unfold pageLocal
  exact Nat.mod_lt g hP

/-- Reading a page back: the index of `block * P + loc` is `block`, provided `loc`
really is inside the page. -/
theorem pageIndex_pageOrigin (hP : 0 < P) {block loc : Nat} (hl : loc < P) :
    pageIndex (pageOrigin block P loc) P = block := by
  unfold pageIndex pageOrigin
  rw [Nat.add_comm (block * P) loc, Nat.add_mul_div_right loc block hP,
      Nat.div_eq_of_lt hl, Nat.zero_add]

/-- Reading a page back the other way: the in-page offset of `block * P + loc`
is `loc`. -/
theorem pageLocal_pageOrigin (_hP : 0 < P) {block loc : Nat} (hl : loc < P) :
    pageLocal (pageOrigin block P loc) P = loc := by
  unfold pageLocal pageOrigin
  rw [Nat.add_comm (block * P) loc, Nat.add_mul_mod_self_right loc block P,
      Nat.mod_eq_of_lt hl]

/-- The round trip the navigator performs at every step: the index and the local
offset of `g` recombine into `g`. -/
theorem pageOrigin_pageIndex (_hP : 0 < P) (g : Nat) :
    pageOrigin (pageIndex g P) P (pageLocal g P) = g := by
  show (g / P) * P + g % P = g
  rw [Nat.mul_comm, Nat.div_add_mod]

/-! ## Addressing -/

/-- Cancellation of a shared middle addend, `a + f + c = b + f + d → a + c = b + d`.
`Nat` has no subtraction to move through, so this has to be spelled out; it is the
`fixed_offset` cancellation that address injectivity needs. -/
theorem add_fixed_cancel {a b c d f : Nat} (h : a + f + c = b + f + d) : a + c = b + d := by
  have h' : f + (a + c) = f + (b + d) := by
    rw [← Nat.add_assoc f a c, Nat.add_comm f a, ← Nat.add_assoc f b d, Nat.add_comm f b]
    exact h
  exact Nat.add_left_cancel h'

/-- The block table plus the in-page offset is injective, given an injective table on
the blocks we address and offsets below the block stride. This is the property
`get_block_ptr` assumes and never checks: two distinct `(block, offset)` pairs must
not name the same address, or two logical slots alias the same bytes. -/
theorem pageAddress_inj {table : Nat -> Nat} {stride fixed numBlocks : Nat}
    (hstride : 0 < stride)
    (htable : ∀ a b, a < numBlocks → b < numBlocks → table a = table b → a = b)
    {b1 b2 l1 l2 : Nat} (hb1 : b1 < numBlocks) (hb2 : b2 < numBlocks)
    (hl1 : l1 < stride) (hl2 : l2 < stride)
    (h : pageAddress table stride fixed b1 l1 = pageAddress table stride fixed b2 l2) :
    b1 = b2 ∧ l1 = l2 := by
  -- Cancel `fixed`. Pure additive cancellation: the products stay atoms and no
  -- division is involved in this step.
  have hcancel : table b1 * stride + l1 = table b2 * stride + l2 := by
    unfold pageAddress at h
    exact add_fixed_cancel h
  -- The offset is exactly the remainder modulo the stride. `l1 < stride` and
  -- `l2 < stride` are consumed here, which is why the products alone are not
  -- enough: the bound on the offset is what makes the remainder recover it.
  have hl1' : (table b1 * stride + l1) % stride = l1 := by
    rw [Nat.add_comm (table b1 * stride) l1,
        Nat.add_mul_mod_self_right l1 (table b1) stride, Nat.mod_eq_of_lt hl1]
  have hl2' : (table b2 * stride + l2) % stride = l2 := by
    rw [Nat.add_comm (table b2 * stride) l2,
        Nat.add_mul_mod_self_right l2 (table b2) stride, Nat.mod_eq_of_lt hl2]
  have hlocal : l1 = l2 := by
    have hmod : (table b1 * stride + l1) % stride = (table b2 * stride + l2) % stride :=
      congrArg (fun x => x % stride) hcancel
    rw [hl1', hl2'] at hmod
    exact hmod
  -- The same equation read with `/ stride` recovers the block index, and the table
  -- turns that into `b1 = b2`.
  have hdb : (table b1 * stride + l1) / stride = table b1 := by
    rw [Nat.add_comm (table b1 * stride) l1, Nat.add_mul_div_right l1 (table b1) hstride,
        Nat.div_eq_of_lt hl1, Nat.zero_add]
  have hdb2 : (table b2 * stride + l2) / stride = table b2 := by
    rw [Nat.add_comm (table b2 * stride) l2, Nat.add_mul_div_right l2 (table b2) hstride,
        Nat.div_eq_of_lt hl2, Nat.zero_add]
  have htableEq : table b1 = table b2 := by
    rw [← hdb, ← hdb2, hcancel]
  exact ⟨htable b1 b2 hb1 hb2 htableEq, hlocal⟩

/-! ## Last block -/

/-- With a non-empty table, the last block is `numBlocks - 1`, and only it is. The
`0 < numBlocks` hypothesis is what makes the truncated subtraction exact. -/
theorem isLast_iff (numBlocks : Nat) (h : 0 < numBlocks) (block : Nat) :
    isLast block numBlocks ↔ block = numBlocks - 1 := by
  unfold isLast
  exact ⟨fun h1 => by omega, fun h1 => by omega⟩

end WaveTheorem.Campaign
