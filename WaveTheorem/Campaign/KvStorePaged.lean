import WaveTheorem.Campaign.KvPage
import WaveTheorem.Core.Layout

/-!
# WaveTheorem.Campaign.KvStorePaged

Address arithmetic of the deployed paged f16 KV store, modelled on the two
inline offset helpers in the deployed program
(`[project-home]/projects/inkling/tmp/reproduce/fullc2304/llm.fullc2304.loom`):
`@g_kv_offset` (lines 10-35) and `@g_kv_offset8` (lines 37-62). For a token
`position`, a plane index `plane`, a physical pool size `pool` and a physical
page table `table`, the program computes

* `page      = position / 16`               (`%page_value = index.div %bounded_position, %c16`)
* `physical  = table page`                  (`%physical32 = view.load %map[%page]`)
* `slot      = physical * 16 + position % 16` (`%slot = index.add %page_base, %within`)
* `plane_slot = plane * pool + slot`        (`%plane_slot = index.madd %plane, %pool, %slot`)
* `bytes      = plane_slot * B`             (`%bytes = index.scale %plane_slot, %position_bytes`),

with `B = 2048` in `g_kv_offset` (`%position_bytes = index.constant 2048`) and
`B = 1024` in `g_kv_offset8`. The kernel requires the position with
`%bounded_position = index.assume %position [range(%position, 0, 1048575)]` and
the page with `lt(%page_value, %blocks)`; the page table is read from the
`origins` record (`view<5xi64>`, field 4, an i32 map).

This module is the `Nat` reading of those expressions: `kvSlot` is the slot
under the page table, `kvBytes` is the byte offset. The lemmas say that
`kvSlot` is exactly the `KvPage` page address with stride 16 and zero fixed
offset, that an in-range position with pages ending below the pool stays in the
pool, that an injective page table makes the slot and the byte offset
determine `(plane, position)`, that the plane scaling is exact, and that the two
deployed constants produce the expected offsets.

The store-row section proves the structural reading of the entry kernel's
bitwise f16 copy: the store's element addressing (`kh * 128 + lane + 32 * j`,
`kh < 8, lane < 32, j < 4`) covers the 1024-element row exactly once
(`f16Store_cover`), and the 1024 two-byte element ranges tile the 2048-byte
row exactly once (`f16Store_bytes`) — since the element index is the one the
kernel reads from the source row, the row's stored bytes are its loaded bytes,
element type abstract.

## The WP-062 injectivity statement, corrected

The WP-062 spec asked for injectivity of `kvBytes` with the slot bounds
`kvSlot table pos < pool` but **without** `pos < blocks * 16`. That statement is
false, and `kvBytes_inj_unbounded_refuted` below is the machine-checked
counterexample: with `table = fun _ => 0`, `blocks = 1`, `pool = 32`,
`planes = 1`, `B = 2048`, `plane1 = plane2 = 0`, `pos1 = 0`, `pos2 = 16`,
every hypothesis holds while `pos1 ≠ pos2`. The table is injective on the only
block it must be (`{0}`), but `pos2 = 16` addresses page 1, about which the
hypothesis says nothing; nothing in the spec bounds a position by `blocks * 16`.

The kernel does bound it: `%page_value` is assumed below `%blocks`, which is
`pos / 16 < blocks`, and that is what `hpos1`/`hpos2` add. With them,
`kvBytes_inj` is the same proof the spec described: cancel `B`, take div/mod
`pool` to recover the plane and the slot, then `kvSlot_inj`. The spec's
instruction "do not weaken the statements" is why the unprovable form is
recorded as refuted rather than silently restated.

Evidence level (`docs/02-TRUST.md` §1): `PROVED_KERNEL`-shaped proofs - core
`Nat` lemmas only, no `sorry`, no `admit`, no `native_decide`, no new axiom, no
`maxHeartbeats` override. The declarations are registered in
`WaveTheorem/Checks/AxiomAudit.lean` (audit 120).

What is **not** modelled here: the `i32`/`offset` widths (everything is
unbounded `Nat`, so no wraparound), the `buffer` and `view` loads, the
`origins` record layout, the page-table contents and the invariant that the
host keeps them in the pool, and anything about the kernels that consume the
returned offsets. An address layout that satisfies these lemmas is
arithmetically consistent, not fast. The package `kernels/kvstore-paged-f16`
binds it to the slice and to code object `e3c86d3e...` with a
source-extraction binding; that is a digest-bound source claim, not a claim
about the deployed binary (`docs/02` §3.2).

The stride-agreement section at the end of this module is the adjudicated
answer to the 2026-12-06 f16 arena defect (AGENTS trap 46):
`kvRowAddr` is the addressing form every program-wide addresser of the KV
region shares (`kvBytes` is its paged-slot instance), `strideCoherent` says
the reader reads back at the byte the writer wrote for every addressable
row, and `stride_agreement_necessary` proves that over a nondegenerate
region coherence forces the two per-position strides to be equal - so the
variant's split (writers 1,024 B/plane, readers 2,048 B/plane) is
unsatisfiable as a coherent layout: `f16_arena_split_refuted` is the
Lean-checked REFUTED record, `deployed_stride_pair_consistent` the matching
CONSISTENT record for the deployed (1024, 1024) pair. The general lemma is
parametric - the only arithmetic is cancellation of a positive common
factor - and the constant clash (2048 vs 1024) is closed by `omega`, not by
a computation on concrete constants. What is not modelled: the storage
declaration's own stride agreement (the static gate
`scripts/arena-geometry-check.py`, whose `stride_agreement` check reads the
program and the storage declarations), the program-level site counts of the
variant, and every region but the deployed one at concrete constants.
-/

namespace WaveTheorem.Campaign

/-! ## Definitions -/

/-- The physical slot of token `pos` under page table `table`: the physical
page owning `pos` (page size 16), scaled by 16, plus the in-page offset.
Mirrors `%slot = index.add (index.mul physical 16) (index.rem position 16)`. -/
def kvSlot (table : Nat -> Nat) (pos : Nat) : Nat := table (pos / 16) * 16 + pos % 16

/-- The byte offset of token `pos` in plane `plane` of a pool of `pool`
physical slots, with per-slot stride `B` bytes. Mirrors
`%bytes = index.scale (index.madd plane pool slot) position_bytes`. -/
def kvBytes (table : Nat -> Nat) (plane pool pos B : Nat) : Nat :=
  (plane * pool + kvSlot table pos) * B

/-! ## Slot/page-table correspondence -/

/-- `kvSlot` is the `KvPage` page address with stride 16, zero fixed offset,
block `pos / 16` and in-block offset `pos % 16`. -/
theorem kvSlot_eq_pageAddress (table : Nat -> Nat) (pos : Nat) :
    kvSlot table pos = pageAddress table 16 0 (pos / 16) (pos % 16) := by
  unfold kvSlot pageAddress
  rfl

/-! ## In-pool bounds -/

/-- An in-range position stays in the pool: if `pos < blocks * 16` and every
page below `blocks` ends at or before `pool` (i.e. `table k * 16 + 16 <= pool`),
then the slot of `pos` is below `pool`. -/
theorem kvSlot_lt {table : Nat -> Nat} {blocks pool pos : Nat}
    (hp : pos < blocks * 16)
    (ht : forall k, k < blocks -> table k * 16 + 16 <= pool) :
    kvSlot table pos < pool := by
  unfold kvSlot
  have hdiv : pos / 16 < blocks :=
    Nat.div_lt_of_lt_mul (by simpa [Nat.mul_comm] using hp)
  have hmod : pos % 16 < 16 := Nat.mod_lt pos (by decide)
  have hstep : table (pos / 16) * 16 + pos % 16 < table (pos / 16) * 16 + 16 :=
    Nat.add_lt_add_left hmod (table (pos / 16) * 16)
  have hbound : table (pos / 16) * 16 + 16 <= pool := ht (pos / 16) hdiv
  exact Nat.lt_of_lt_of_le hstep hbound

/-! ## Injectivity -/

/-- With a page table injective on the addressed pages, a slot determines the
position. Composes `KvPage.pageAddress_inj` (stride 16, zero fixed offset) and
the page round trip `pageOrigin_pageIndex` to recombine
`p = (p / 16) * 16 + p % 16`. -/
theorem kvSlot_inj {table : Nat -> Nat} {blocks : Nat}
    (ht : forall a b, a < blocks -> b < blocks -> table a = table b -> a = b)
    {p1 p2 : Nat} (h1 : p1 < blocks * 16) (h2 : p2 < blocks * 16)
    (heq : kvSlot table p1 = kvSlot table p2) : p1 = p2 := by
  have hdiv1 : p1 / 16 < blocks :=
    Nat.div_lt_of_lt_mul (by simpa [Nat.mul_comm] using h1)
  have hdiv2 : p2 / 16 < blocks :=
    Nat.div_lt_of_lt_mul (by simpa [Nat.mul_comm] using h2)
  have hmod1 : p1 % 16 < 16 := Nat.mod_lt p1 (by decide)
  have hmod2 : p2 % 16 < 16 := Nat.mod_lt p2 (by decide)
  have heq' : pageAddress table 16 0 (p1 / 16) (p1 % 16) =
      pageAddress table 16 0 (p2 / 16) (p2 % 16) := by
    rw [<- kvSlot_eq_pageAddress table p1, <- kvSlot_eq_pageAddress table p2]
    exact heq
  have hpair : p1 / 16 = p2 / 16 /\ p1 % 16 = p2 % 16 :=
    pageAddress_inj (by decide) ht hdiv1 hdiv2 hmod1 hmod2 heq'
  have hre1 : p1 = pageOrigin (pageIndex p1 16) 16 (pageLocal p1 16) :=
    (pageOrigin_pageIndex (by decide) p1).symm
  have hre2 : p2 = pageOrigin (pageIndex p2 16) 16 (pageLocal p2 16) :=
    (pageOrigin_pageIndex (by decide) p2).symm
  rw [hre1, hre2]
  show p1 / 16 * 16 + p1 % 16 = p2 / 16 * 16 + p2 % 16
  rw [hpair.1, hpair.2]

/-- The WP-062 item 4 statement, **without** the position bounds, is false. The
counterexample: a table that is constant zero is injective on `{0}`, `blocks = 1`
puts no page below 1 except page 0, and `pos = 0` and `pos = 16` both have
`kvSlot = 0`, so both fit in `pool = 32` and address the same bytes, while
`pos` differs. This is why `kvBytes_inj` below carries `pos < blocks * 16`. -/
theorem kvBytes_inj_unbounded_refuted :
    exists (table : Nat -> Nat) (blocks pool planes B : Nat),
      (0 < B) /\
      (forall a b, a < blocks -> b < blocks -> table a = table b -> a = b) /\
      (exists (plane1 plane2 pos1 pos2 : Nat),
        plane1 < planes /\ plane2 < planes /\
        kvSlot table pos1 < pool /\ kvSlot table pos2 < pool /\
        kvBytes table plane1 pool pos1 B = kvBytes table plane2 pool pos2 B /\
        ¬ (plane1 = plane2 /\ pos1 = pos2)) := by
  refine ⟨(fun _ => 0), 1, 32, 1, 2048, by decide, ?_, ?_⟩
  · intro a b ha hb _
    omega
  · refine ⟨0, 0, 0, 16, by decide, by decide, by decide, by decide, by decide, ?_⟩
    intro h
    exact (by decide : (0 : Nat) ≠ 16) h.2

/-- A byte offset determines `(plane, position)`, provided the position is in
range (`pos < blocks * 16`, the kernel's `page < blocks` bound) and the page
table is injective on the addressed pages. Cancel `B`, take div/mod `pool` to
recover the plane and the slot, then `kvSlot_inj`. -/
theorem kvBytes_inj {table : Nat -> Nat} {blocks pool planes B : Nat} (hB : 0 < B)
    (ht : forall a b, a < blocks -> b < blocks -> table a = table b -> a = b)
    {plane1 plane2 pos1 pos2 : Nat} (_hp1 : plane1 < planes) (_hp2 : plane2 < planes)
    (hpos1 : pos1 < blocks * 16) (hpos2 : pos2 < blocks * 16)
    (hs1 : kvSlot table pos1 < pool) (hs2 : kvSlot table pos2 < pool)
    (heq : kvBytes table plane1 pool pos1 B = kvBytes table plane2 pool pos2 B) :
    plane1 = plane2 /\ pos1 = pos2 := by
  have hcancel : plane1 * pool + kvSlot table pos1 =
      plane2 * pool + kvSlot table pos2 := by
    unfold kvBytes at heq
    exact Nat.eq_of_mul_eq_mul_right hB heq
  have hpool : 0 < pool :=
    Nat.lt_of_le_of_lt (Nat.zero_le (kvSlot table pos1)) hs1
  have hdiv1 : (plane1 * pool + kvSlot table pos1) / pool = plane1 := by
    rw [Nat.add_comm (plane1 * pool) (kvSlot table pos1),
        Nat.add_mul_div_right (kvSlot table pos1) plane1 hpool,
        Nat.div_eq_of_lt hs1, Nat.zero_add]
  have hdiv2 : (plane2 * pool + kvSlot table pos2) / pool = plane2 := by
    rw [Nat.add_comm (plane2 * pool) (kvSlot table pos2),
        Nat.add_mul_div_right (kvSlot table pos2) plane2 hpool,
        Nat.div_eq_of_lt hs2, Nat.zero_add]
  have hplane : plane1 = plane2 := by
    have h := congrArg (fun x => x / pool) hcancel
    rw [hdiv1, hdiv2] at h
    exact h
  have hmod1 : (plane1 * pool + kvSlot table pos1) % pool = kvSlot table pos1 := by
    rw [Nat.add_comm (plane1 * pool) (kvSlot table pos1),
        Nat.add_mul_mod_self_right (kvSlot table pos1) plane1 pool,
        Nat.mod_eq_of_lt hs1]
  have hmod2 : (plane2 * pool + kvSlot table pos2) % pool = kvSlot table pos2 := by
    rw [Nat.add_comm (plane2 * pool) (kvSlot table pos2),
        Nat.add_mul_mod_self_right (kvSlot table pos2) plane2 pool,
        Nat.mod_eq_of_lt hs2]
  have hslot : kvSlot table pos1 = kvSlot table pos2 := by
    have h := congrArg (fun x => x % pool) hcancel
    rw [hmod1, hmod2] at h
    exact h
  exact ⟨hplane, kvSlot_inj ht hpos1 hpos2 hslot⟩

/-! ## Plane scaling and instantiated constants -/

/-- The plane addend is exactly one plane stride: the `%vo = %ko + plane_stride`
identity at the call site, `plane_stride = pool * position_bytes`. -/
theorem kvBytes_plane_succ (table : Nat -> Nat) (plane pool pos B : Nat) :
    kvBytes table (plane + 1) pool pos B = kvBytes table plane pool pos B + pool * B := by
  unfold kvBytes
  rw [Nat.succ_mul plane pool,
      Nat.add_assoc, Nat.add_comm pool (kvSlot table pos), <- Nat.add_assoc,
      Nat.add_mul (plane * pool + kvSlot table pos) pool B]

/-- A byte range stays inside the plane count: with `pos < blocks * 16`, an
injective-enough page table (pages end below `pool`) and `plane < planes`, one
plane's bytes plus one more slot stride do not exceed `planes * pool * B`. -/
theorem kvBytes_lt {table : Nat -> Nat} {blocks pool planes B : Nat} (_hB : 0 < B)
    {plane pos : Nat} (hp : plane < planes) (hpos : pos < blocks * 16)
    (ht : forall k, k < blocks -> table k * 16 + 16 <= pool) :
    kvBytes table plane pool pos B + B <= planes * pool * B := by
  have hslot : kvSlot table pos < pool := kvSlot_lt hpos ht
  have hS : plane * pool + kvSlot table pos < planes * pool := by
    have h1 : plane * pool + kvSlot table pos < plane * pool + pool :=
      Nat.add_lt_add_left hslot (plane * pool)
    have hbase : plane * pool + pool = (plane + 1) * pool :=
      (Nat.succ_mul plane pool).symm
    have h2 : (plane + 1) * pool <= planes * pool :=
      Nat.mul_le_mul_right pool (Nat.succ_le_of_lt hp)
    rw [hbase] at h1
    exact Nat.lt_of_lt_of_le h1 h2
  have hS1 : plane * pool + kvSlot table pos + 1 <= planes * pool :=
    Nat.succ_le_of_lt hS
  unfold kvBytes
  rw [(Nat.succ_mul (plane * pool + kvSlot table pos) B).symm]
  exact Nat.mul_le_mul_right B hS1

/-- `g_kv_offset`: `position_bytes = 2048` (8 KV heads x 128 dims x 2 bytes of
f16), plane 0, pool 16, position 5 lands at byte `5 * 2048`. -/
theorem kvBytes_fixture_g_kv_offset :
    kvBytes (fun p => p) 0 16 5 2048 = 5 * 2048 := by
  decide

/-- `g_kv_offset8`: `position_bytes = 1024` (8 KV heads x 128 dims x 1 byte),
plane 1 of pool 16 puts position 5 at slot `16 + 5`, i.e. `(16 + 5) * 1024`. -/
theorem kvBytes_fixture_g_kv_offset8 :
    kvBytes (fun p => p) 1 16 5 1024 = (16 + 5) * 1024 := by
  decide

/-! ## The f16 store row (the bitwise-copy reading) -/

/-- Elements of the f16 KV row: `view<8x128xf16>` — 8 heads x 128 dims. -/
def f16RowElems : Nat := 8 * 128

/-- Bytes per f16 element of the store row. -/
def f16ElemBytes : Nat := 2

/-- Byte width of the f16 row: 1024 elements x 2 bytes = 2048, the
`%position_bytes = index.constant 2048` of `@g_kv_offset` (slice line 14). -/
def f16RowBytes : Nat := f16RowElems * f16ElemBytes

/-- The row element index written by the store's head `kh`, lane `lane`,
quarter `j`. The kernel's four per-lane offsets `%i0 = lane`, `%i1 = lane + 32`,
`%i0h = lane + 64`, `%i1h = lane + 96` (slice lines 96-102) are
`lane + 32 * j` with `j < 4`; each value is stored at `[%kh, %i]` of
`view<8x128xf16>` at `%ko`/`%vo` (slice lines 162-165 and 175-178), so the
in-row element index is `kh * 128 + (lane + 32 * j)`. It is the same `(kh, i)`
index the kernel reads from the source row `view<[_]x8x128xf32>` at
`[%tok, %kh, %i]` (slice lines 104-107 and 166-169). -/
def f16StoreElem (kh lane j : Nat) : Nat := kh * 128 + 32 * j + lane

/-- The store element map is the nested tile layout: 8 head tiles of width
128, each a 4-quarter tile of width 32 (the kernel's lane-first order). -/
theorem f16StoreElem_eq_tileIndex (kh lane j : Nat) :
    f16StoreElem kh lane j = Layout.tileIndex kh 128 (Layout.tileIndex j 32 lane) := by
  unfold f16StoreElem
  unfold Layout.tileIndex
  rw [Nat.add_assoc, Nat.add_comm (32 * j) lane, Nat.mul_comm 32 j,
      Nat.add_comm lane (j * 32)]

/-- The store's element addressing covers the f16 row exactly once: every
element index of `view<8x128xf16>` (8 heads x 128 dims) is written by exactly
one (head, lane, quarter) triple `kh < 8, lane < 32, j < 4` (the kernel's
`%kh`/`%lane` bounds, slice lines 64-67). Two `Layout.cover_exactly_once`
applications: the row is 8 head tiles of width 128, each a 4-quarter tile
of width 32. -/
theorem f16Store_cover (e : Nat) (he : e < f16RowElems) :
    ∃ (kh lane j : Nat),
      (kh < 8 ∧ lane < 32 ∧ j < 4 ∧ f16StoreElem kh lane j = e) ∧
      ∀ (kh' lane' j' : Nat),
        (kh' < 8 ∧ lane' < 32 ∧ j' < 4 ∧ f16StoreElem kh' lane' j' = e) ->
        (kh', lane', j') = (kh, lane, j) := by
  have hsize : f16RowElems = 8 * 128 := by decide
  rcases (Layout.cover_exactly_once 8 128 (by decide) e (by rwa [hsize] at he))
    with ⟨⟨kh, r⟩, hkhr, huniq⟩
  rcases hkhr with ⟨hkh, hr, hkr⟩
  have hr2 : r < 4 * 32 := by rwa [(by decide : 4 * 32 = 128).symm] at hr
  rcases (Layout.cover_exactly_once 4 32 (by decide) r hr2)
    with ⟨⟨j, lane⟩, hjlane, huniq2⟩
  rcases hjlane with ⟨hj, hlane, hjl⟩
  refine ⟨kh, lane, j, ⟨hkh, hlane, hj, ?witness⟩, ?uniq⟩
  · rw [f16StoreElem_eq_tileIndex, hjl]
    exact hkr
  · rintro kh' lane' j' hbounds
    rcases hbounds with ⟨hkh', hlane', hj', hf'⟩
    rw [f16StoreElem_eq_tileIndex] at hf'
    have hr' : Layout.tileIndex j' 32 lane' < 128 := by
      unfold Layout.tileIndex
      omega
    have hpair : (kh', Layout.tileIndex j' 32 lane') = (kh, r) :=
      huniq (kh', Layout.tileIndex j' 32 lane') ⟨hkh', hr', hf'⟩
    injection hpair with hkh2 htr
    have hpair2 : (j', lane') = (j, lane) :=
      huniq2 (j', lane') ⟨hj', hlane', htr⟩
    injection hpair2 with hj2 hl2
    rw [hkh2, hl2, hj2]

/-- The f16 store's bytes are exactly the row's bytes, bit for bit: every
byte of the 2048-byte row `[kvBytes, kvBytes + 2048)` is the byte `c < 2`
of exactly one store element `(kh, lane, j)`, at
`kvBytes + (kh * 128 + 32 * j + lane) * 2 + c`. The 1024 two-byte element
ranges are pairwise disjoint and tile the row; since the element index is the
one the kernel reads from the source row, the row's stored bytes are its
loaded bytes, element type abstract. Three `Layout.cover_exactly_once`
applications: 8 x 256 head tiles, 4 x 64 quarter tiles, 32 x 2 lanes. -/
theorem f16Store_bytes {table : Nat → Nat} {plane pool pos : Nat} (b : Nat)
    (hb : kvBytes table plane pool pos f16RowBytes <= b)
    (hb' : b < kvBytes table plane pool pos f16RowBytes + f16RowBytes) :
  ∃ (kh lane j c : Nat),
    kh < 8 ∧ lane < 32 ∧ j < 4 ∧ c < f16ElemBytes ∧
    b = kvBytes table plane pool pos f16RowBytes + f16StoreElem kh lane j * f16ElemBytes + c ∧
    ∀ (kh' lane' j' c' : Nat),
      (kh' < 8 ∧ lane' < 32 ∧ j' < 4 ∧ c' < f16ElemBytes ∧
       b = kvBytes table plane pool pos f16RowBytes + f16StoreElem kh' lane' j' * f16ElemBytes + c') ->
      (kh', lane', j', c') = (kh, lane, j, c) := by
  let base := kvBytes table plane pool pos f16RowBytes
  have hrow : f16RowBytes = 8 * 256 := by decide
  have h1base : b < base + f16RowBytes := hb'
  have hbrel : b - base < f16RowBytes := by
    have h2 : b - base < base + f16RowBytes - base :=
      Nat.sub_lt_sub_right hb h1base
    rwa [Nat.add_sub_self_left base f16RowBytes] at h2
  have hbrel8 : b - base < 8 * 256 := by rwa [hrow] at hbrel
  rcases (Layout.cover_exactly_once 8 256 (by decide) (b - base) hbrel8)
    with ⟨⟨kh, r1⟩, hk1, huniq1⟩
  rcases hk1 with ⟨hkh, hr1, hkr1⟩
  have hr1' : r1 < 4 * 64 := by rwa [(by decide : 4 * 64 = 256).symm] at hr1
  rcases (Layout.cover_exactly_once 4 64 (by decide) r1 hr1')
    with ⟨⟨j, r2⟩, hj2, huniq2⟩
  rcases hj2 with ⟨hj, hr2, hjr2⟩
  have hr2' : r2 < 32 * 2 := by rwa [(by decide : 32 * 2 = 64).symm] at hr2
  rcases (Layout.cover_exactly_once 32 2 (by decide) r2 hr2')
    with ⟨⟨lane, c⟩, hlane, huniq3⟩
  rcases hlane with ⟨hl, hc, hlc⟩
  unfold Layout.tileIndex at hkr1 hjr2 hlc
  have hb2 : (b - base) + base = b := by omega
  have h1 : b - base = f16StoreElem kh lane j * f16ElemBytes + c := by
    unfold f16ElemBytes f16StoreElem
    rw [← hkr1, ← hjr2, ← hlc]
    rw [Nat.add_mul (kh * 128 + 32 * j) lane 2, Nat.add_mul (kh * 128) (32 * j) 2]
    rw [show (kh * 128) * 2 = kh * 256 by omega,
        show (32 * j) * 2 = j * 64 by omega,
        <- Nat.add_assoc, <- Nat.add_assoc]
  refine ⟨kh, lane, j, c, ⟨hkh, hl, hj, hc, ?witness, ?uniq⟩⟩
  · rw [← hb2, Nat.add_comm (b - base) base, h1, ← Nat.add_assoc]
  · rintro kh' lane' j' c' hbounds
    rcases hbounds with ⟨hkh', hlane', hj', hc', hf'⟩
    let X' := f16StoreElem kh' lane' j' * f16ElemBytes + c'
    have hX : b - base = X' := by
      rw [hf', Nat.add_assoc]
      exact Nat.add_sub_self_left base X'
    have he : f16StoreElem kh lane j * f16ElemBytes + c = X' := by
      rw [← h1, hX]
    unfold f16ElemBytes at he
    have hc2 : c < 2 := by
      rw [show 2 = f16ElemBytes by decide]
      exact hc
    have hc'2 : c' < 2 := by
      rw [show 2 = f16ElemBytes by decide]
      exact hc'
    have hp : (f16StoreElem kh lane j * 2 + c) % 2 = c := by
      rw [Nat.add_mod (f16StoreElem kh lane j * 2) c 2,
          Nat.mul_mod (f16StoreElem kh lane j) 2 2,
          show 2 % 2 = 0 by decide,
          Nat.mul_zero (f16StoreElem kh lane j % 2),
          show 0 % 2 = 0 by decide,
          Nat.zero_add (c % 2),
          Nat.mod_mod c 2,
          Nat.mod_eq_of_lt hc2]
    have hp' : (f16StoreElem kh' lane' j' * 2 + c') % 2 = c' := by
      rw [Nat.add_mod (f16StoreElem kh' lane' j' * 2) c' 2,
          Nat.mul_mod (f16StoreElem kh' lane' j') 2 2,
          show 2 % 2 = 0 by decide,
          Nat.mul_zero (f16StoreElem kh' lane' j' % 2),
          show 0 % 2 = 0 by decide,
          Nat.zero_add (c' % 2),
          Nat.mod_mod c' 2,
          Nat.mod_eq_of_lt hc'2]
    have hmod : (f16StoreElem kh lane j * 2 + c) % 2 =
                (f16StoreElem kh' lane' j' * 2 + c') % 2 :=
      congrArg (fun x => x % 2) he
    rw [hp, hp'] at hmod
    have hcc : c = c' := hmod
    have htripl : f16StoreElem kh lane j = f16StoreElem kh' lane' j' := by
      rw [hcc] at he
      exact Nat.eq_of_mul_eq_mul_right (by decide) (Nat.add_right_cancel he)
    have helem : f16StoreElem kh lane j < f16RowElems := by
      unfold f16StoreElem f16RowElems
      omega
    rcases (f16Store_cover (f16StoreElem kh lane j) helem) with ⟨a, l, q, hmem, hunique⟩
    have hA : (kh, lane, j) = (a, l, q) :=
      hunique kh lane j ⟨hkh, hl, hj, rfl⟩
    have hB : (kh', lane', j') = (a, l, q) :=
      hunique kh' lane' j' ⟨hkh', hlane', hj', htripl.symm⟩
    rw [← hA] at hB
    have hfa : kh' = kh := congrArg Prod.fst hB
    have hfb : lane' = lane := congrArg (fun p : Nat × (Nat × Nat) => p.snd.fst) hB
    have hfc : j' = j := congrArg (fun p : Nat × (Nat × Nat) => p.snd.snd) hB
    exact Prod.ext hfa (Prod.ext hfb (Prod.ext hfc hcc.symm))

/-! ## Stride agreement: the f16 layout-split refutation (AGENTS trap 46) -/

/-- The byte address of the row at (plane, slot) under per-position stride
`P`, with intra-row offset `intra`:
`(plane * pool + slot) * P + intra`. This is the addressing form shared by
`@g_kv_offset` and `@g_kv_offset8` (`kvBytes` is the paged-slot instance,
`slot := kvSlot table pos`) and by every program-wide addresser of the KV
region; it is the form the 2026-12-06 f16 arena variant split. -/
def kvRowAddr (pool P plane slot intra : Nat) : Nat :=
  (plane * pool + slot) * P + intra

/-- Reader-writer stride coherence over a region of `planes` planes and
`pool` slots per plane: for every addressable row and every intra-row
offset, the reader's byte address equals the writer's byte address. This is
what "the reader reads the row the writer wrote" means at the address
level; the intra offset cancels, so coherence is a statement about row
bases alone. The three-way agreement (reader, writer, storage declaration)
decomposes into this reader-writer agreement plus the storage declaration's
own agreement with the program, which the static gate
(`scripts/arena-geometry-check.py`, check `stride_agreement`) reads off the
program and the storage file. -/
def strideCoherent (pool planes P_w P_r : Nat) : Prop :=
  ∀ (plane slot intra : Nat), plane < planes → slot < pool →
    kvRowAddr pool P_r plane slot intra = kvRowAddr pool P_w plane slot intra

/-- A region is nondegenerate when it has an addressable row beyond the
origin: some (plane, slot) with `plane < planes`, `slot < pool` and a
strictly positive row index `plane * pool + slot`. Every deployed KV region
is (16 planes x pool >= 16); the refutation's witness is (0, 1). -/
def strideRegionNondegenerate (planes pool : Nat) : Prop :=
  ∃ (plane slot : Nat), plane < planes ∧ slot < pool ∧ 0 < plane * pool + slot

/-- **Stride agreement is necessary for coherence.** Over a nondegenerate
region, if every addressable row reads back at the byte the writer wrote
(`strideCoherent`), the reader's and the writer's per-position strides are
equal. Parametric in the strides and in the region: the only arithmetic is
cancellation of a positive common factor (`Nat.eq_of_mul_eq_mul_left`), not
a computation on concrete constants - the constant clash is closed by
`omega` in the concrete records below. -/
theorem stride_agreement_necessary {planes pool P_w P_r : Nat}
    (hnd : strideRegionNondegenerate planes pool)
    (hcoh : strideCoherent pool planes P_w P_r) :
    P_w = P_r := by
  obtain ⟨plane, slot, hplane, hslot, hpos⟩ := hnd
  have h := hcoh plane slot 0 hplane hslot
  unfold kvRowAddr at h
  rw [Nat.add_zero] at h
  exact (Nat.eq_of_mul_eq_mul_left hpos h).symm

/-- The contrapositive, in the adjudication form: over a nondegenerate
region, unequal per-position strides are incompatible with coherence. This
is the theorem the checker (`scripts/stride-agreement-check.py`) cites for
a refuted pair. -/
theorem stride_split_incoherent {planes pool P_w P_r : Nat}
    (hnd : strideRegionNondegenerate planes pool)
    (hne : P_w ≠ P_r) :
    ¬ strideCoherent pool planes P_w P_r :=
  fun hcoh => hne (stride_agreement_necessary hnd hcoh)

/-- Equal strides are coherent: the consistency witness for an agreed pair.
This is the theorem the checker cites for a proved-consistent pair. -/
theorem stride_agreement_consistent (pool planes P : Nat) :
    strideCoherent pool planes P P := by
  intro plane slot intra _ _
  rfl

/-- The deployed region geometry - 16 planes, pool 4,194,304 (`storage.loom`
and the deployed launch) - is nondegenerate, witness (0, 1). -/
theorem kvDeployedRegion_nondegenerate :
    strideRegionNondegenerate 16 4194304 :=
  ⟨0, 1, by decide, by decide, by decide⟩

/-- **The deployed pair (1024, 1024) is consistent**: the witness the
checker emits for an agreed stride pair at the deployed region. -/
theorem deployed_stride_pair_consistent :
    ∃ (P_w P_r : Nat),
      P_w = 1024 ∧ P_r = 1024 ∧ strideCoherent 4194304 16 P_w P_r :=
  ⟨1024, 1024, rfl, rfl, stride_agreement_consistent 4194304 16 1024⟩

/-- **The f16 arena layout split is refuted.** The 2026-12-06 variant
(AGENTS trap 46; `loom-optimized:tools/c2/apu-f16-arena-20261206`)
addressed the deployed region (16 planes, pool 4,194,304) with writers at
1,024 B/plane and readers at 2,048 B/plane. The conjunction of those two
constants with reader-writer coherence over the deployed region is
unsatisfiable: coherence at the addressable row (0, 1) forces
`1 * P_r = 1 * P_w`, i.e. 2048 = 1024, which `omega` refutes. This is the
Lean-checked REFUTED record; the static gate's `LAYOUT_SPLIT` verdict is
the program-level detection, this is the arithmetic refusal. -/
theorem f16_arena_split_refuted :
    ¬ (∃ (P_w P_r : Nat),
        P_w = 1024 ∧ P_r = 2048 ∧ strideCoherent 4194304 16 P_w P_r) := by
  rintro ⟨P_w, P_r, hW, hR, hcoh⟩
  have h := hcoh 0 1 0 (by decide) (by decide)
  rw [hW, hR] at h
  unfold kvRowAddr at h
  omega

/-- The same agreement in the deployed helpers' own addressing form
(`kvBytes`, the paged-slot instance of `kvRowAddr`): if every plane and
every position reads back at the byte the writer wrote, the strides agree.
The witness is position 1, whose slot `kvSlot table 1 = table 0 * 16 + 1`
is positive for **every** page table - no injectivity or page hypothesis is
needed. -/
theorem kvBytes_coherence_forces_agreement {table : Nat -> Nat}
    {pool planes P_w P_r : Nat} (hplanes : 0 < planes)
    (hcoh : ∀ (plane pos intra : Nat), plane < planes →
      kvBytes table plane pool pos P_r + intra = kvBytes table plane pool pos P_w + intra) :
    P_w = P_r := by
  have hslot : kvSlot table 1 = table 0 * 16 + 1 := by
    unfold kvSlot
    have hd : 1 / 16 = 0 := by decide
    have hm : 1 % 16 = 1 := by decide
    rw [hd, hm]
  have h := hcoh 0 1 0 hplanes
  rw [Nat.add_zero] at h
  unfold kvBytes at h
  rw [hslot] at h
  have hpos : 0 < 0 * pool + (table 0 * 16 + 1) := by omega
  exact (Nat.eq_of_mul_eq_mul_left hpos h).symm

/-- The split refutation in the deployed helpers' form, for **every** page
table: no page table, plane assignment or position rescues the (1024, 2048)
split, because position 1 always has slot >= 1. -/
theorem kvBytes_f16_split_refuted (table : Nat -> Nat) :
    ¬ (∀ (plane pos intra : Nat), plane < 16 →
        kvBytes table plane 4194304 pos 2048 + intra =
        kvBytes table plane 4194304 pos 1024 + intra) := by
  intro hcoh
  have hslot : kvSlot table 1 = table 0 * 16 + 1 := by
    unfold kvSlot
    have hd : 1 / 16 = 0 := by decide
    have hm : 1 % 16 = 1 := by decide
    rw [hd, hm]
  have h := hcoh 0 1 0 (by decide)
  rw [Nat.add_zero] at h
  unfold kvBytes at h
  rw [hslot] at h
  -- h : (0 * 4194304 + (table 0 * 16 + 1)) * 2048 = (0 * 4194304 + (table 0 * 16 + 1)) * 1024,
  -- linear in the atom `table 0`: omega refutes it (16384 * table 0 + 1024 = 0 over Nat).
  -- (An explicit `Nat.eq_of_mul_eq_mul_left` cancellation elaborates into a
  -- maximum-recursion-depth failure on this shape - measured, not guessed - so
  -- the cancellation is left to omega, which is kernel-checked either way.)
  omega

/-- The fp4 pair region geometry - 8 plane regions of pool 4,194,304 slots each,
1,104 B per record (`storage.f4e2m1-pair.loom`, apu-kv-fp4b-patch-20261208; each
record carries one layer's K half at +0 (528 B) and V half at +528 (576 B)) -
is nondegenerate, witness (0, 1). The pair layout halves the deployed plane
count (16 -> 8) so the same 64 GiB deck holds the record arena at
8 x 4,194,304 x 1,104 = 37,044,092,928 B. -/
theorem kvPairRegion_nondegenerate :
    strideRegionNondegenerate 8 4194304 :=
  ⟨0, 1, by decide, by decide, by decide⟩

/-- **The fp4 pair (1104, 1104) is consistent**: the record the checker
(`scripts/stride-agreement-check.py`) emits for an agreed stride pair over the
fp4 pair region. Writer and reader both address the 1,104 B record stride, so
the pair is reader-writer coherent at the pair region's constants; the witness
is `stride_agreement_consistent` instantiated at (4194304, 8, 1104). Subject:
the 2026-12-09 pair layout (decision 2026-12-09-fp4-parameter-space), a
program-level layout property. -/
theorem fp4_pair_stride_consistent :
    ∃ (P_w P_r : Nat),
      P_w = 1104 ∧ P_r = 1104 ∧ strideCoherent 4194304 8 P_w P_r :=
  ⟨1104, 1104, rfl, rfl, stride_agreement_consistent 4194304 8 1104⟩

end WaveTheorem.Campaign
