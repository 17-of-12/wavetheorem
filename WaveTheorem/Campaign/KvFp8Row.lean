import WaveTheorem.Campaign.KvStorePaged
import WaveTheorem.Core.Layout

/-!
# WaveTheorem.Campaign.KvFp8Row

Address arithmetic of the FP8 E4M3 KV store rows of the live production program
(`[project-home]/projects/inkling/tmp/reproduce/live/llm.13762314.loom`,
83,779 lines, sha256 `13762314b8c0…`).

The three live FP8 KV writers are `g_ink_kv_prep_store` (line 23251),
`g_ink_sconv1_dyn_kv_prep_store` (line 20648) and
`g_ink_sconvt_dyn_kv_prep_store` (line 21721); a fourth definition,
`g_ink_kv_prep_store_lv` (line 83519), is never launched. Each one

* computes `%k_plane = index.mul %fslot %c2` (K plane = `2 * s`, V plane =
  `2 * s + 1`; the V row base is `%vo = index.add %ko (index.scale %pool %pos_bytes)`),
* gets its row base from `@g_kv_offset8` (lines 37-62,
  `%position_bytes = index.constant 1024`) — the same origins record and page
  table as the proved paged f16 store,
* stores `vector<4xf8E4M3>` into `view<8x32x4xf8E4M3>` at that base, indexed
  `[%kh, %lane, %c0]`, vector width 4. The view type is the source of the
  in-range bounds `kh < 8`, `lane < 32`, `c < 4`. The writers' own
  `index.assume` bounds differ: the two `kv_prep` writers use
  `range(0,7)`/`range(0,31)`, while `g_ink_sconvt_dyn_kv_prep_store` uses
  `range(0,8)`/`range(0,32)`, which under Loom's inclusive range admits one
  past the row. The theorems take the view bounds as hypotheses; they are not
  read off that assume.

So each row is `8 * 32 * 4 = 1024` bytes; the in-row element index is
`(kh * 32 + lane) * 4 + c`; the row base is `kvBytes table plane pool pos 1024`
of `WaveTheorem.Campaign.KvStorePaged`. The 16-plane set (8 fslots times
`{K, V}`) is a **call-site invariant** of the deployed launches (fslot
constants 0..7); no kernel `index.assume` enforces `plane < 16`, and
`fp8ElemAddr_lt` takes it as a hypothesis.

This module is the `Nat` reading of that: `fp8RowBytes`, `fp8Elem`,
`fp8ElemAddr`, `kPlane`, `vPlane`, and the lemmas

* `fp8Elem_eq_tileIndex` / `fp8Elem_lt` / `fp8Elem_inj`: the in-row index is the
  nested `tileIndex` layout (8 tiles of 128, 32 tiles of 4), stays in the row,
  and determines the `(kh, lane, c)` triple;
* `fp8Row_cover`: every byte of the 1024-byte row is owned by exactly one
  triple (two `Layout.cover_exactly_once` applications, widths 128 and 4);
* `kPlane_inj`, `vPlane_inj`, `kPlane_ne_vPlane`, `planes_cover`: the plane set
  is exactly the even/odd split below 16;
* `kPlane_vPlane_disjoint`: for `pool >= 1` the whole K row ends before the V
  row of the same fslot begins (plane distance `pool * 1024`, via
  `kvBytes_plane_succ`);
* `fp8ElemAddr_lt`: an in-range position on a plane below 16 stays inside
  `16 * pool * 1024` bytes (via `kvBytes_lt`);
* `fp8PageAdvance`: within one page (`pos % 16 + j < 16`) the row base advances
  by `j * 1024` with no injectivity hypothesis;
* `fp8PageAdvance_refuted`: the same identity is false across a page boundary,
  with a concrete witness;
* `fp8ElemAddr_fixture` / `fp8RowBytes_fixture`: decide-level concrete values.

Evidence level (`docs/02-TRUST.md` §1): `PROVED_KERNEL`-shaped proofs — core
`Nat` lemmas only, no `sorry`, no `admit`, no `native_decide`, no new axiom, no
`maxHeartbeats` override.

What is **not** modelled here: the `i32`/`offset` widths (everything is
unbounded `Nat`, so no wraparound), the `buffer`/`view` loads, the FP8
conversion and rescaling, the `origins` record, the page-table contents and the
invariant that the host keeps them in the pool, and the kernels that consume
the returned offsets. A row layout that satisfies these lemmas is
arithmetically consistent, not fast.
-/

namespace WaveTheorem.Campaign

/-! ## Definitions -/

/-- Bytes per KV row in the FP8 E4M3 path: `8 x 32 x 4` elements of 1 byte,
the `%position_bytes = index.constant 1024` of `@g_kv_offset8`. -/
def fp8RowBytes : Nat := 1024

/-- In-row element index owned by head `kh`, lane `lane` and vector element
`c`, for the store row `view<8x32x4xf8E4M3>` (row-major, vector width 4). -/
def fp8Elem (kh lane c : Nat) : Nat := (kh * 32 + lane) * 4 + c

/-- Byte address of element `(kh, lane, c)`: the paged row base
(`kvBytes ... fp8RowBytes`, the `@g_kv_offset8` path) plus the in-row index. -/
def fp8ElemAddr (table : Nat -> Nat) (plane pool pos kh lane c : Nat) : Nat :=
  kvBytes table plane pool pos fp8RowBytes + fp8Elem kh lane c

/-- K plane of fslot `s` (`%k_plane = index.mul %fslot %c2`). -/
def kPlane (s : Nat) : Nat := 2 * s

/-- V plane of fslot `s` (the K plane plus one; `%vo = %ko + pool * 1024`). -/
def vPlane (s : Nat) : Nat := 2 * s + 1

/-! ## The in-row element index -/

/-- The in-row index is the nested tile layout: 8 head tiles of width 128,
each a 32-lane tile of width 4. -/
theorem fp8Elem_eq_tileIndex (kh lane c : Nat) :
    fp8Elem kh lane c = Layout.tileIndex kh 128 (Layout.tileIndex lane 4 c) := by
  unfold fp8Elem Layout.tileIndex
  rw [Nat.add_mul (kh * 32) lane 4, Nat.mul_assoc kh 32 4,
      show (32 : Nat) * 4 = 128 by decide, Nat.add_assoc]

/-- A legal `(kh, lane, c)` stays inside the 1024-byte row. -/
theorem fp8Elem_lt (kh lane c : Nat) (hk : kh < 8) (hl : lane < 32) (hc : c < 4) :
    fp8Elem kh lane c < fp8RowBytes := by
  unfold fp8Elem fp8RowBytes
  omega

/-- The in-row index determines the `(kh, lane, c)` triple: two triples with
`kh < 8`, `lane < 32`, `c < 4` that address the same element are equal. -/
theorem fp8Elem_inj (kh1 lane1 c1 kh2 lane2 c2 : Nat)
    (_hk1 : kh1 < 8) (_hl1 : lane1 < 32) (_hc1 : c1 < 4)
    (_hk2 : kh2 < 8) (_hl2 : lane2 < 32) (_hc2 : c2 < 4)
    (h : fp8Elem kh1 lane1 c1 = fp8Elem kh2 lane2 c2) :
    (kh1, lane1, c1) = (kh2, lane2, c2) := by
  unfold fp8Elem at h
  have hk : kh1 = kh2 := by omega
  have hl : lane1 = lane2 := by omega
  have hc : c1 = c2 := by omega
  rw [hk, hl, hc]

/-! ## Exact-once row coverage -/

/-- Every byte of the 1024-byte row is owned by exactly one `(kh, lane, c)`
triple with `kh < 8`, `lane < 32`, `c < 4`. Two `Layout.cover_exactly_once`
applications: the row is 8 tiles of 128 bytes, and each 128-byte tile is 32
tiles of 4 bytes. -/
theorem fp8Row_cover (i : Nat) (hi : i < fp8RowBytes) :
    ∃ (kh lane c : Nat),
      (kh < 8 ∧ lane < 32 ∧ c < 4 ∧ fp8Elem kh lane c = i) ∧
      ∀ (kh' lane' c' : Nat),
        (kh' < 8 ∧ lane' < 32 ∧ c' < 4 ∧ fp8Elem kh' lane' c' = i) →
        (kh', lane', c') = (kh, lane, c) := by
  have hsize : fp8RowBytes = 8 * 128 := by decide
  rcases (Layout.cover_exactly_once 8 128 (by decide) i (by rwa [hsize] at hi))
    with ⟨⟨kh, r⟩, hkhr, huniq⟩
  rcases hkhr with ⟨hkh, hr, hkr⟩
  have hr2 : r < 32 * 4 := by rwa [(by decide : 32 * 4 = 128).symm] at hr
  rcases (Layout.cover_exactly_once 32 4 (by decide) r hr2)
    with ⟨⟨lane, c⟩, hlcr, huniq2⟩
  rcases hlcr with ⟨hlane, hc, hlc⟩
  refine ⟨kh, lane, c, ⟨hkh, hlane, hc, ?witness⟩, ?uniq⟩
  · rw [fp8Elem_eq_tileIndex, hlc]
    exact hkr
  · rintro kh' lane' c' hbounds
    rcases hbounds with ⟨hkh', hlane', hc', hfp'⟩
    rw [fp8Elem_eq_tileIndex] at hfp'
    have hr' : Layout.tileIndex lane' 4 c' < 128 := by
      unfold Layout.tileIndex
      omega
    have hpair : (kh', Layout.tileIndex lane' 4 c') = (kh, r) :=
      huniq (kh', Layout.tileIndex lane' 4 c') ⟨hkh', hr', hfp'⟩
    injection hpair with hkh2 htr
    have hp' : (lane', c') = (lane, c) :=
      huniq2 (lane', c') ⟨hlane', hc', htr⟩
    injection hp' with hl2 hc2
    rw [hkh2, hl2, hc2]

/-! ## The plane set -/

/-- K planes are injective in the fslot. -/
theorem kPlane_inj (s1 s2 : Nat) (h : kPlane s1 = kPlane s2) : s1 = s2 := by
  unfold kPlane at h
  omega

/-- V planes are injective in the fslot. -/
theorem vPlane_inj (s1 s2 : Nat) (h : vPlane s1 = vPlane s2) : s1 = s2 := by
  unfold vPlane at h
  omega

/-- No K plane is a V plane (even/odd). -/
theorem kPlane_ne_vPlane (s1 s2 : Nat) : kPlane s1 ≠ vPlane s2 := by
  intro h
  unfold kPlane vPlane at h
  omega

/-- The 16 planes are exactly the even (K) and odd (V) numbers: every plane
below 16 is `kPlane s` or `vPlane s` for some `s < 8`, the parity of `p`
deciding which. -/
theorem planes_cover (p : Nat) (hp : p < 16) :
    ∃ s, s < 8 ∧ (p = kPlane s ∨ p = vPlane s) := by
  have hsize : 16 = 8 * 2 := by decide
  rcases (Layout.cover_exactly_once 8 2 (by decide) p (by rwa [hsize] at hp))
    with ⟨⟨s, r⟩, hs, _⟩
  rcases hs with ⟨hs8, hr, hrp⟩
  unfold Layout.tileIndex at hrp
  by_cases hr0 : r = 0
  · refine ⟨s, hs8, Or.inl ?_⟩
    rw [hr0, Nat.add_zero] at hrp
    rw [kPlane]
    omega
  · refine ⟨s, hs8, Or.inr ?_⟩
    have hr1 : r = 1 := by omega
    rw [hr1] at hrp
    rw [vPlane]
    omega

/-! ## K/V row disjointness -/

/-- For `pool >= 1` the whole K row of fslot `s` ends at or before the V row
of the same fslot begins: the plane distance is one plane stride,
`pool * fp8RowBytes`, which is at least one row. -/
theorem kPlane_vPlane_disjoint (table : Nat -> Nat) (s pool pos kh lane c : Nat)
    (hp : 0 < pool) :
    fp8ElemAddr table (kPlane s) pool pos kh lane c + fp8RowBytes <=
      fp8ElemAddr table (vPlane s) pool pos kh lane c := by
  unfold fp8ElemAddr
  have h1 : 1 <= pool := Nat.succ_le_of_lt hp
  have h2 : fp8RowBytes <= pool * fp8RowBytes := by
    have h3 : 1 * fp8RowBytes <= pool * fp8RowBytes :=
      Nat.mul_le_mul_right fp8RowBytes h1
    rw [Nat.one_mul] at h3
    exact h3
  have hstep : kvBytes table (kPlane s) pool pos fp8RowBytes + fp8RowBytes <=
      kvBytes table (vPlane s) pool pos fp8RowBytes := by
    rw [kPlane, vPlane]
    rw [kvBytes_plane_succ table (2 * s) pool pos fp8RowBytes]
    exact Nat.add_le_add_left h2 (kvBytes table (2 * s) pool pos fp8RowBytes)
  rw [Nat.add_assoc, Nat.add_comm (fp8Elem kh lane c) fp8RowBytes,
      <- Nat.add_assoc]
  exact Nat.add_le_add_right hstep (fp8Elem kh lane c)

/-! ## In-pool bound -/

/-- An in-range position on a plane below 16 keeps the whole element address
inside the 16-plane pool: `fp8ElemAddr < 16 * pool * fp8RowBytes`. -/
theorem fp8ElemAddr_lt (table : Nat -> Nat) (blocks pool pos plane kh lane c : Nat)
    (hplane : plane < 16) (hpos : pos < blocks * 16)
    (ht : forall k, k < blocks -> table k * 16 + 16 <= pool)
    (hkx : kh < 8) (hlx : lane < 32) (hcx : c < 4) :
    fp8ElemAddr table plane pool pos kh lane c < 16 * pool * fp8RowBytes := by
  unfold fp8ElemAddr
  have hstep : kvBytes table plane pool pos fp8RowBytes + fp8RowBytes <=
      16 * pool * fp8RowBytes :=
    @kvBytes_lt table blocks pool 16 fp8RowBytes (by decide) plane pos hplane hpos ht
  have hfp : fp8Elem kh lane c < fp8RowBytes :=
    fp8Elem_lt kh lane c hkx hlx hcx
  exact Nat.lt_of_lt_of_le
    (Nat.add_lt_add_left hfp (kvBytes table plane pool pos fp8RowBytes)) hstep

/-! ## Page advance -/

/-- Within one page (`pos % 16 + j < 16`, i.e. `pos + j` still in the page of
`pos`) the row base advances by exactly `j * fp8RowBytes`. No injectivity of
the page table is needed: the same physical page is used. -/
theorem fp8PageAdvance (table : Nat -> Nat) (plane pool pos j : Nat)
    (hj : pos % 16 + j < 16) :
    kvBytes table plane pool (pos + j) fp8RowBytes =
      kvBytes table plane pool pos fp8RowBytes + j * fp8RowBytes := by
  unfold kvBytes
  have hexpand : pos + j = 16 * (pos / 16) + pos % 16 + j := by
    rw [Nat.div_add_mod pos 16]
  have hq : (pos + j) / 16 = pos / 16 := by
    rw [hexpand, Nat.add_assoc,
        Nat.add_comm (16 * (pos / 16)) (pos % 16 + j),
        Nat.mul_comm 16 (pos / 16),
        Nat.add_mul_div_right (pos % 16 + j) (pos / 16) (by decide),
        Nat.div_eq_of_lt hj, Nat.zero_add]
  have hr : (pos + j) % 16 = pos % 16 + j := by
    rw [hexpand, Nat.add_assoc,
        Nat.add_comm (16 * (pos / 16)) (pos % 16 + j),
        Nat.add_mul_mod_self_left (pos % 16 + j) 16 (pos / 16),
        Nat.mod_eq_of_lt hj]
  have hslot : kvSlot table (pos + j) = kvSlot table pos + j := by
    unfold kvSlot
    rw [hq, hr, Nat.add_assoc]
  rw [hslot, <- Nat.add_assoc,
      Nat.add_mul (plane * pool + kvSlot table pos) j fp8RowBytes]

/-- The page-advance identity is **false** across a page boundary. Witness:
`table 0 = 1`, `table (p ≠ 0) = 0`, plane 0, pool 2, `pos = 15`, `j = 1`.
`pos = 15` sits in page 0 (physical slot `1 * 16 + 15 = 31`), while
`pos + j = 16` sits in page 1 (physical slot `0 * 16 + 0 = 0`); the row base
goes from `31 * 1024` to `0`, not to `31 * 1024 + 1024`. -/
theorem fp8PageAdvance_refuted :
    ¬ kvBytes (fun p => if p = 0 then 1 else 0) 0 2 (15 + 1) fp8RowBytes =
      kvBytes (fun p => if p = 0 then 1 else 0) 0 2 15 fp8RowBytes +
      1 * fp8RowBytes := by
  decide

/-! ## Concrete fixtures -/

/-- `g_kv_offset8`-shaped fixture: identity table, plane 2 (the K plane of
fslot 1, `kPlane 1 = 2`), pool 16, position 5, element `(kh, lane, c) = (3, 7, 2)`.
`kvSlot = 5`, `kvBytes = (2 * 16 + 5) * 1024 = 37 * 1024 = 37888`,
`fp8Elem = (3 * 32 + 7) * 4 + 2 = 414`, so the address is `37 * 1024 + 414 =
38302`. -/
theorem fp8ElemAddr_fixture :
    fp8ElemAddr (fun p => p) 2 16 5 3 7 2 = 37 * 1024 + 414 := by
  decide

/-- The row width is exactly the row shape of the store view:
`1024 = 8 * 32 * 4` bytes for `view<8x32x4xf8E4M3>`. -/
theorem fp8RowBytes_fixture : fp8RowBytes = 8 * 32 * 4 := by
  decide

end WaveTheorem.Campaign
