/-!
# WaveTheorem.Core.Address

The `Nat` → `BitVec 64` bridge. Nothing in this file is optional decoration:
without a discharged no-wrap obligation, a `Nat` identity carries no
information about what the machine computes, because machine addition wraps.

The intended use is:

1. the contract supplies `base + maxIndex * elemSize + accessBytes ≤ allocEnd`
   and `allocEnd ≤ 2^64` (the allocation lives in a 64-bit address space);
2. `addr_no_wrap` turns the machine expression into the `Nat` value;
3. `Layout` lemmas reason about that value;
4. the result is transported back with `eq_of_toNat`.

Step 2 is where candidates usually fail. A candidate whose contract omits the
bound is `UNSUPPORTED`, never `PASS`.
-/

namespace WaveTheorem.Address

/-- `ofNat` round-trips below the modulus. -/
theorem toNat_ofNat_lt (n : Nat) (h : n < 2 ^ 64) :
    (BitVec.ofNat 64 n).toNat = n := by
  rw [BitVec.toNat_ofNat]
  exact Nat.mod_eq_of_lt h

/-- **The no-wrap bridge.** Machine addition agrees with `Nat` addition when
both operands are in range and their sum does not wrap. -/
theorem addr_no_wrap (base off : Nat)
    (hb : base < 2 ^ 64) (ho : off < 2 ^ 64) (h : base + off < 2 ^ 64) :
    (BitVec.ofNat 64 base + BitVec.ofNat 64 off).toNat = base + off := by
  rw [BitVec.toNat_add, toNat_ofNat_lt base hb, toNat_ofNat_lt off ho,
    Nat.mod_eq_of_lt h]

/-- A byte access is in bounds when its last byte lies strictly below the end of
the allocation. Note the `accessBytes - 1`: a 16-byte vector access starting at
the final valid byte is *not* safe, which is exactly the mutation the fixture
suite must reject. -/
def accessInBounds (addr accessBytes allocEnd : Nat) : Prop :=
  addr + (accessBytes - 1) < allocEnd

theorem accessInBounds.start_lt {addr bytes end_ : Nat} (_hbytes : 0 < bytes)
    (h : accessInBounds addr bytes end_) : addr < end_ := by
  unfold accessInBounds at h
  omega

/-- Non-overlap of two byte intervals, in the half-open form used by the event
checker. Stated as an inequality over `Nat`; the caller has already discharged
no-wrap. -/
def disjointBytes (a₁ n₁ a₂ n₂ : Nat) : Prop := a₁ + n₁ ≤ a₂ ∨ a₂ + n₂ ≤ a₁

theorem disjointBytes.symm {a₁ n₁ a₂ n₂ : Nat} (h : disjointBytes a₁ n₁ a₂ n₂) :
    disjointBytes a₂ n₂ a₁ n₁ := by
  unfold disjointBytes at *
  omega

end WaveTheorem.Address
