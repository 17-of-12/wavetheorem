/-
Challenge file for kernel package `kvstore-paged-f16` (docs/32).

The package claims, for the paged f16 KV store address arithmetic modelled by
`WaveTheorem.Campaign.KvStorePaged` (the slice of program `9bcdfe18...`, see
contract.json and the module docstring):

* `address_equivalence`: the slot helper is exactly the KvPage page address
  with stride 16 and zero fixed offset (`kvSlot_eq_pageAddress`);
* `bounds_in_allocation`: an in-range position (`pos < blocks * 16`) under a
  page table whose pages end at or before the pool stays in the pool
  (`kvSlot_lt`);
* `byte_range_valid`: one plane's byte range plus one slot stride stays below
  `planes * pool * B` (`kvBytes_lt`);
* `numerical_bitwise` (byte-level reading, ADR-017): the f16 store row's
  1024 two-byte element ranges tile the 2048-byte row exactly once and the
  store's element index is the load's element index, element type opaque
  (`f16Store_bytes`).
* `stride_agreement` / `stride_agreement_deployed_pair` /
  `stride_agreement_split_refuted_f16_arena` / `stride_agreement_fp4_pair`
  (the adjudicated stride records, AGENTS trap 46): coherence over a
  nondegenerate region forces equal reader/writer strides
  (`stride_agreement_necessary`); the deployed (1024, 1024) pair is coherent at
  the deployed region (`deployed_stride_pair_consistent`); the 2026-12-06 f16
  arena split (writers 1,024 B/plane, readers 2,048 B/plane) is unsatisfiable as
  a coherent layout (`f16_arena_split_refuted`, Lean-checked REFUTED record);
  and the 2026-12-09 fp4 pair (1104, 1104) is coherent at the fp4 pair region
  (planes 8, pool 4,194,304; `fp4_pair_stride_consistent`,
  decision 2026-12-09-fp4-parameter-space).

Each axiom below restates one of those proved theorems as an UNPROVED
obligation, under the challenge name `Challenge.kvstore_paged_f16.<base>`.
The comparator (`python3 python/wavetheorem/cli.py challenge`) elaborates this
file and the proved module and requires, per theorem, identical fully-qualified
challenge name and identical elaborated type. A statement weakened relative to
the prose contract (a dropped precondition, a widened bound, a `<=` read as
`<`) is a named failure (TYPE_MISMATCH), not a pass.

Format rules (docs/32 §2): imports, one `set_option autoImplicit false`,
axioms inside `namespace Challenge.<pkg>`, and one `#check` per axiom. No
theorem, def, open, sorry or admit - a challenge is a statement, not a proof.
-/
import WaveTheorem.Campaign.KvStorePaged

set_option autoImplicit false

namespace Challenge.kvstore_paged_f16

axiom kvSlot_eq_pageAddress (table : Nat -> Nat) (pos : Nat) :
    WaveTheorem.Campaign.kvSlot table pos =
      WaveTheorem.Campaign.pageAddress table 16 0 (pos / 16) (pos % 16)

axiom kvSlot_lt {table : Nat -> Nat} {blocks pool pos : Nat}
    (hp : pos < blocks * 16)
    (ht : forall k, k < blocks -> table k * 16 + 16 <= pool) :
    WaveTheorem.Campaign.kvSlot table pos < pool

axiom kvBytes_lt {table : Nat -> Nat} {blocks pool planes B : Nat} (_hB : 0 < B)
    {plane pos : Nat} (hp : plane < planes) (hpos : pos < blocks * 16)
    (ht : forall k, k < blocks -> table k * 16 + 16 <= pool) :
    WaveTheorem.Campaign.kvBytes table plane pool pos B + B <= planes * pool * B

axiom f16Store_bytes {table : Nat -> Nat} {plane pool pos : Nat} (b : Nat)
    (hb : WaveTheorem.Campaign.kvBytes table plane pool pos
        WaveTheorem.Campaign.f16RowBytes <= b)
    (hb' : b < WaveTheorem.Campaign.kvBytes table plane pool pos
        WaveTheorem.Campaign.f16RowBytes + WaveTheorem.Campaign.f16RowBytes) :
    ∃ (kh lane j c : Nat),
      kh < 8 ∧ lane < 32 ∧ j < 4 ∧ c < WaveTheorem.Campaign.f16ElemBytes ∧
      b = WaveTheorem.Campaign.kvBytes table plane pool pos
            WaveTheorem.Campaign.f16RowBytes +
        WaveTheorem.Campaign.f16StoreElem kh lane j * WaveTheorem.Campaign.f16ElemBytes + c ∧
      ∀ (kh' lane' j' c' : Nat),
        (kh' < 8 ∧ lane' < 32 ∧ j' < 4 ∧ c' < WaveTheorem.Campaign.f16ElemBytes ∧
         b = WaveTheorem.Campaign.kvBytes table plane pool pos
               WaveTheorem.Campaign.f16RowBytes +
         WaveTheorem.Campaign.f16StoreElem kh' lane' j' * WaveTheorem.Campaign.f16ElemBytes +
         c') ->
        (kh', lane', j', c') = (kh, lane, j, c)

axiom stride_agreement_necessary {planes pool P_w P_r : Nat}
    (hnd : WaveTheorem.Campaign.strideRegionNondegenerate planes pool)
    (hcoh : WaveTheorem.Campaign.strideCoherent pool planes P_w P_r) :
    P_w = P_r

axiom deployed_stride_pair_consistent :
    ∃ (P_w P_r : Nat),
      P_w = 1024 ∧ P_r = 1024 ∧
      WaveTheorem.Campaign.strideCoherent 4194304 16 P_w P_r

axiom f16_arena_split_refuted :
    ¬ (∃ (P_w P_r : Nat),
        P_w = 1024 ∧ P_r = 2048 ∧
        WaveTheorem.Campaign.strideCoherent 4194304 16 P_w P_r)

axiom fp4_pair_stride_consistent :
    ∃ (P_w P_r : Nat),
      P_w = 1104 ∧ P_r = 1104 ∧
      WaveTheorem.Campaign.strideCoherent 4194304 8 P_w P_r

end Challenge.kvstore_paged_f16

#check Challenge.kvstore_paged_f16.kvSlot_eq_pageAddress
#check Challenge.kvstore_paged_f16.kvSlot_lt
#check Challenge.kvstore_paged_f16.kvBytes_lt
#check Challenge.kvstore_paged_f16.f16Store_bytes
#check Challenge.kvstore_paged_f16.stride_agreement_necessary
#check Challenge.kvstore_paged_f16.deployed_stride_pair_consistent
#check Challenge.kvstore_paged_f16.f16_arena_split_refuted
#check Challenge.kvstore_paged_f16.fp4_pair_stride_consistent
