/-
Challenge file for kernel package `kvstore-paged-f16-live` (WP-066, docs/32).

The package claims, for the paged f16 KV store address arithmetic modelled by
`WaveTheorem.Campaign.KvStorePaged` (bound to the live program `13762314...`,
whose helper/entry slice is byte-identical to the one from `9bcdfe18...`; see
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

Each axiom below restates one of those proved theorems as an UNPROVED
obligation, under the challenge name `Challenge.kvstore_paged_f16_live.<base>`.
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

namespace Challenge.kvstore_paged_f16_live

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

end Challenge.kvstore_paged_f16_live

#check Challenge.kvstore_paged_f16_live.kvSlot_eq_pageAddress
#check Challenge.kvstore_paged_f16_live.kvSlot_lt
#check Challenge.kvstore_paged_f16_live.kvBytes_lt
#check Challenge.kvstore_paged_f16_live.f16Store_bytes
