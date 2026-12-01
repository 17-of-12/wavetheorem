import WaveTheorem.Core.Layout
import WaveTheorem.Core.Address
import WaveTheorem.AMD.Occupancy

/-!
# WaveTheorem.Campaign.KvConfig

The parameter space the CPU side can decide, for a paged KV-cache style access
path: a lane owns `vecElems` consecutive elements inside a row (page), rows are
spaced `strideBytes` apart, a workgroup covers `rowsPerTile` rows.

Three kinds of statement live here, and they are labelled differently on purpose:

* **Proved** — coverage, disjointness, in-bounds, alignment. These are theorems
  about the stated arithmetic. A configuration that satisfies them cannot have a
  duplicate-owner or an out-of-row bug *in this model*.
* **Computed** — padding bytes, vectors per row, waves per CU. Deterministic,
  no hardware claim.
* **Estimated** — the ranking score. It encodes opinions about what usually helps
  and it is *not* a measurement. See `docs/02-TRUST.md` §1.

What this model does **not** contain: the actual kernel, its dispatch, masked
tails, FP8 conversion, LDS use, or any memory system behaviour. A configuration
that passes here is legal, not fast, and not yet bound to any real artifact.
-/

namespace WaveTheorem.Campaign

open WaveTheorem.AMD

/-- One candidate: a tiling/vectorisation choice for a paged KV access path. -/
structure KvConfig where
  /-- Elements in one row (one page of the cache). -/
  rowElems : Nat
  /-- Bytes per element: 1 for FP8 E4M3, 2 for FP16/BF16. -/
  elemBytes : Nat
  /-- Elements a single lane touches in one access (the vector width). -/
  vecElems : Nat
  /-- Work-items per workgroup. -/
  laneCount : Nat
  /-- Bytes between the starts of consecutive rows. -/
  strideBytes : Nat
  /-- Rows one workgroup is responsible for. -/
  rowsPerTile : Nat
  deriving Repr, DecidableEq

namespace KvConfig

def rowBytes (c : KvConfig) : Nat := c.rowElems * c.elemBytes
def vectorBytes (c : KvConfig) : Nat := c.vecElems * c.elemBytes
def accessesPerRow (c : KvConfig) : Nat :=
  if c.vecElems = 0 then 0 else c.rowElems / c.vecElems
/-- Bytes between the end of a row and the start of the next one.

Only meaningful under `rowsFit`: `Nat` subtraction, so when `rowBytes > strideBytes`
(overlapping rows, an illegal configuration) it silently returns `0` rather than
reporting the overlap. `efficiencyScore` therefore refuses such a config outright
instead of reading a zero padding cost off it. See `efficiencyScore_eq_zero_of_not_rowsFit`
and `efficiencyScore_eq_of_rowsFit`. -/
def paddingBytes (c : KvConfig) : Nat := c.strideBytes - c.rowBytes
def vectorsPerRow (c : KvConfig) : Nat := c.accessesPerRow
def gridItems (c : KvConfig) : Nat := c.rowsPerTile * c.laneCount

end KvConfig

/-! ## Legal vector widths

Superset of the hardware's legal global-access widths is a safety question, not a
performance one. The campaign only offers widths that are powers of two from 4 to
16 bytes, which is the range the AMDGPU backend will emit as a single access. -/

def legalVectorBytes : List Nat := [4, 8, 16]

def vectorLegal (c : KvConfig) : Bool := legalVectorBytes.contains c.vectorBytes

/-! ## Obligations, each with its proof -/

/-- The row must fit inside the stride, otherwise consecutive rows overlap and two
owners write the same bytes. -/
def rowsFit (c : KvConfig) : Prop := c.rowBytes ≤ c.strideBytes

theorem rows_disjoint {c : KvConfig} (h : rowsFit c) {r₁ r₂ : Nat} (hlt : r₁ < r₂) :
    r₁ * c.strideBytes + c.rowBytes ≤ r₂ * c.strideBytes := by
  unfold rowsFit at h
  have hmono : (r₁ + 1) * c.strideBytes ≤ r₂ * c.strideBytes :=
    Nat.mul_le_mul_right _ (by omega)
  rw [Nat.succ_mul] at hmono
  omega

/-- The vector width must divide the row, otherwise the last lane's access runs
past the row into the next one. -/
def vecDividesRow (c : KvConfig) : Prop := c.vecElems ∣ c.rowElems

/-- With the vector width dividing the row, every access slot in a row is owned by
exactly one lane index. -/
theorem access_cover_exactly_once (c : KvConfig) (hvec : 0 < c.vecElems)
    (_hdiv : vecDividesRow c) (i : Nat) (hi : i < c.accessesPerRow * c.vecElems) :
    ∃ slot : Nat × Nat,
      (slot.1 < c.accessesPerRow ∧ slot.2 < c.vecElems ∧
        WaveTheorem.Layout.tileIndex slot.1 c.vecElems slot.2 = i) ∧
      ∀ slot', (slot'.1 < c.accessesPerRow ∧ slot'.2 < c.vecElems ∧
        WaveTheorem.Layout.tileIndex slot'.1 c.vecElems slot'.2 = i) → slot' = slot := by
  exact WaveTheorem.Layout.cover_exactly_once c.accessesPerRow c.vecElems hvec i hi

/-- A row's accesses cover exactly `accessesPerRow * vecElems` elements, which is
the row minus any remainder the divisibility obligation excludes. -/
theorem covered_elems (c : KvConfig) (hvec : 0 < c.vecElems) (hdiv : vecDividesRow c) :
    c.accessesPerRow * c.vecElems = c.rowElems := by
  unfold KvConfig.accessesPerRow vecDividesRow at *
  split
  · rename_i hzero; exact absurd hzero (by omega)
  · exact Nat.div_mul_cancel hdiv

/-- Byte accesses stay inside the allocation. `slots` is the number of logical
access slots per lane in the workgroup's tile; `accessBytes` the width of one. -/
def inAllocation (c : KvConfig) (base allocEnd : Nat) : Prop :=
  base + c.rowsPerTile * c.strideBytes ≤ allocEnd

/-- The last row of a tile ends inside the allocation, given the rows fit within
the stride. This is the concrete form of the byte-range obligation the event
checker will use. -/
theorem last_row_in_bounds (c : KvConfig) {base allocEnd : Nat}
    (hrows : 0 < c.rowsPerTile) (hfit : rowsFit c) (h : inAllocation c base allocEnd) :
    base + (c.rowsPerTile - 1) * c.strideBytes + c.rowBytes ≤ allocEnd := by
  unfold inAllocation at h
  unfold rowsFit at hfit
  have hstep : (c.rowsPerTile - 1) * c.strideBytes + c.rowBytes
      ≤ (c.rowsPerTile - 1) * c.strideBytes + c.strideBytes := by omega
  have hsucc : ((c.rowsPerTile - 1) + 1) * c.strideBytes
      = (c.rowsPerTile - 1) * c.strideBytes + c.strideBytes := Nat.succ_mul _ _
  have hprev : (c.rowsPerTile - 1) + 1 = c.rowsPerTile := by omega
  rw [hprev] at hsucc
  omega

/-- Workgroup size must be positive, a whole number of waves, and within the
runtime limit. -/
def workgroupLegal (d : Device) (c : KvConfig) : Prop :=
  0 < c.laneCount ∧ d.waveSize ∣ c.laneCount ∧ c.laneCount ≤ d.maxWorkgroupItems

/-! ## Features and the estimate

Everything below is `ESTIMATED`. The formula is deliberately simple and printed in
full, so a reviewer can disagree with it. -/

namespace KvConfig

/-- Wasted bytes per row caused by padding. Costs cache footprint, not accuracy. -/
def padCost (c : KvConfig) : Nat := c.paddingBytes

/-- Accesses per row: fewer, wider accesses mean fewer instructions and address
computations for the same bytes. -/
def accessCount (c : KvConfig) : Nat := c.accessesPerRow

/-- A crude efficiency estimate in "bytes per access-slot", higher is better.
Deliberately not a time prediction: it ignores latency hiding, LDS, occupancy and
the memory system. -/
def efficiencyScore (c : KvConfig) : Nat :=
  if c.rowBytes ≤ c.strideBytes then
    c.vectorBytes * 1000 / (1 + c.padCost / 8)
  else 0

/-- An illegal configuration — one whose row does not fit its stride — scores zero.
This is the gate that stops `paddingBytes`' truncated `0` from ranking an overlapping
config at the top of the list. -/
theorem efficiencyScore_eq_zero_of_not_rowsFit (c : KvConfig) (h : ¬ rowsFit c) :
    efficiencyScore c = 0 := by
  unfold efficiencyScore
  exact ite_eq_right (show ¬ (c.rowBytes ≤ c.strideBytes) from h)

/-- A legal configuration keeps the published formula exactly: the gate never changes
the score of a config that satisfies `rowsFit`. -/
theorem efficiencyScore_eq_of_rowsFit (c : KvConfig) (h : rowsFit c) :
    efficiencyScore c = c.vectorBytes * 1000 / (1 + c.padCost / 8) := by
  unfold efficiencyScore
  exact ite_eq_left (show c.rowBytes ≤ c.strideBytes from h)

end KvConfig

end WaveTheorem.Campaign
