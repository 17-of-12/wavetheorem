import WaveKv.AMD.Gfx1201

/-!
# WaveTheorem.AMD.Occupancy

Residency arithmetic, with the parts that can be proved proved and the one part
that cannot be supplied off-host left as a parameter.

Purpose: **refuse** configurations that cannot be resident at all, and state the
residency a configuration would achieve as a function of the kernel's granulated
VGPR count.

Not a performance model. Occupancy is a feasibility ceiling; AMD's own guidance
says higher occupancy is not automatically faster.

Modelling choices, stated because they change the numbers:

* Accounting is per **CU**, in waves. A CU has `simdPerCu` SIMD units, each with
  `maxWavesPerSimd` wave slots.
* The LDS budget per CU is taken as **half** the WGP LDS, even though one workgroup
  may request up to the full runtime limit. That is pessimistic on purpose: it
  yields a **lower bound** on residency that holds whichever way the scheduler
  packs workgroups onto the two CUs of a WGP. A feasibility filter wants a lower
  bound; an upper bound could reject a good configuration for the wrong reason.
* The VGPR budget per SIMD is a **parameter**. The sources checked for this
  project do not agree on an RDNA4 figure, and a guessed constant would silently
  corrupt every verdict that depends on it (`docs/01-ENVIRONMENT.md`).
-/


/- Port note: `Nat.div_le_div_right` is a 4.36 core lemma, absent from the 4.19
   Init library. Backported verbatim from lean4 v4.36.0
   `Init/Data/Nat/Lemmas.lean:947`. -/
private theorem div_le_div_right_port {a b c : Nat} (h : a ≤ b) : a / c ≤ b / c :=
  (c.eq_zero_or_pos.elim fun hc => by simp [hc]) fun hc =>
    (Nat.le_div_iff_mul_le hc).2 <| Nat.le_trans (Nat.div_mul_le_self _ _) h

namespace WaveTheorem.AMD

/-! ## Rounding -/

/-- Round `n` up to a multiple of `granule`. -/
def alignUp (granule n : Nat) : Nat := ((n + granule - 1) / granule) * granule

theorem alignUp_ge (granule n : Nat) (hg : 0 < granule) : n ≤ alignUp granule n := by
  unfold alignUp
  have hstep : n + granule - 1 = n + (granule - 1) := by omega
  rw [hstep]
  have hd : granule * ((n + (granule - 1)) / granule) + (n + (granule - 1)) % granule
      = n + (granule - 1) := Nat.div_add_mod _ _
  have hmod : (n + (granule - 1)) % granule ≤ granule - 1 := by
    have := Nat.mod_lt (n + (granule - 1)) hg
    omega
  have hcomm : (n + (granule - 1)) / granule * granule
      = granule * ((n + (granule - 1)) / granule) := Nat.mul_comm _ _
  rw [hcomm]
  omega

theorem alignUp_mono (granule a b : Nat) (h : a ≤ b) : alignUp granule a ≤ alignUp granule b := by
  unfold alignUp
  have hle : a + granule - 1 ≤ b + granule - 1 := by omega
  exact Nat.mul_le_mul_right granule (div_le_div_right_port hle)

theorem alignUp_dvd (granule n : Nat) : granule ∣ alignUp granule n := by
  unfold alignUp
  exact Nat.dvd_mul_left granule _

theorem alignUp_zero (granule : Nat) : alignUp granule 0 = 0 := by
  unfold alignUp
  cases granule with
  | zero => simp
  | succ k => simp [Nat.div_eq_of_lt (by omega : k < k + 1)]

/-! ## Resource limits -/

/-- LDS bytes per CU under the pessimistic split of the WGP allocation. -/
def Device.ldsBytesPerCu (d : Device) : Nat := d.ldsBytesPerWgp / 2

/-- Waves in one workgroup of `items` work-items. `0` items gives `0` waves, which
makes the dependent definitions below total without special cases. -/
def Device.wavesPerWorkgroup (d : Device) (items : Nat) : Nat :=
  (items + d.waveSize - 1) / d.waveSize

/-- Workgroups per CU limited by the wave slots alone. -/
def Device.blocksPerCuFromSize (d : Device) (items : Nat) : Nat :=
  d.waveSlotsPerCu / d.wavesPerWorkgroup items

/-- Workgroups per CU limited by LDS. `0` LDS means "not LDS-limited". -/
def Device.blocksPerCuFromLds (d : Device) (ldsPerWg : Nat) : Nat :=
  if ldsPerWg = 0 then d.waveSlotsPerCu
  else min d.waveSlotsPerCu (d.ldsBytesPerCu / alignUp d.ldsAllocGranuleBytes ldsPerWg)

def Device.blocksPerCu (d : Device) (items ldsPerWg : Nat) : Nat :=
  min (d.blocksPerCuFromSize items) (d.blocksPerCuFromLds ldsPerWg)

/-- Waves resident per CU under the wave-slot and LDS limits. -/
def Device.wavesPerCu (d : Device) (items ldsPerWg : Nat) : Nat :=
  d.blocksPerCu items ldsPerWg * d.wavesPerWorkgroup items

/-- Waves resident per CU once the kernel's granulated VGPR count is known. -/
def Device.wavesPerCuWithVgpr (d : Device) (items ldsPerWg granulatedVgprs vgprBudgetPerSimd : Nat) : Nat :=
  let fromVgpr :=
    if granulatedVgprs = 0 then d.waveSlotsPerCu
    else (vgprBudgetPerSimd / granulatedVgprs) * d.simdPerCu
  min (d.wavesPerCu items ldsPerWg) fromVgpr

/-! ## Proved properties -/

/-- Residency never exceeds the wave-slot capacity of a CU. -/
theorem Device.wavesPerCu_le_slots (d : Device) (items ldsPerWg : Nat) :
    d.wavesPerCu items ldsPerWg ≤ d.waveSlotsPerCu := by
  unfold Device.wavesPerCu Device.blocksPerCu
  have hmin : min (d.blocksPerCuFromSize items) (d.blocksPerCuFromLds ldsPerWg)
      ≤ d.blocksPerCuFromSize items := Nat.min_le_left _ _
  have h := Nat.mul_le_mul_right (d.wavesPerWorkgroup items) hmin
  unfold Device.blocksPerCuFromSize at h
  exact Nat.le_trans h (Nat.div_mul_le_self _ _)

/-- Adding the VGPR limit can only lower residency. -/
theorem Device.wavesPerCuWithVgpr_le (d : Device) (items ldsPerWg vg b : Nat) :
    d.wavesPerCuWithVgpr items ldsPerWg vg b ≤ d.wavesPerCu items ldsPerWg := by
  unfold Device.wavesPerCuWithVgpr
  exact Nat.min_le_left _ _

/-- **The occupancy cliff.** A workgroup whose LDS request exceeds the per-CU
allocation has *zero* residency: no workgroup can be placed, regardless of size or
register use.

This is the most useful refusal in the file. A tiling choice that over-requests
LDS does not degrade gracefully; it serialises. -/
theorem Device.wavesPerCu_eq_zero_of_lds_over_budget (d : Device) (items ldsPerWg : Nat)
    (hne : ldsPerWg ≠ 0) (h : d.ldsBytesPerCu < alignUp d.ldsAllocGranuleBytes ldsPerWg) :
    d.wavesPerCu items ldsPerWg = 0 := by
  unfold Device.wavesPerCu Device.blocksPerCu Device.blocksPerCuFromLds
  split
  · rename_i hzero
    exact absurd hzero hne
  · rw [Nat.div_eq_of_lt h]
    simp

/-- LDS requests are rounded up to the allocation granule before they consume
residency, so a request just over a granule boundary costs a whole block. -/
theorem Device.lds_counts_granulated (d : Device) (lds : Nat) (hg : 0 < d.ldsAllocGranuleBytes) :
    lds ≤ alignUp d.ldsAllocGranuleBytes lds := alignUp_ge _ _ hg

end WaveTheorem.AMD
