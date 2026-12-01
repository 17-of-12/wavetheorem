import WaveTheorem.Campaign.KvConfig

/-!
# wavetheorem-config-search

Enumerate the KvConfig parameter space, keep only configurations whose legality
obligations are discharged, rank the survivors with a transparent ESTIMATED score,
and write a bundle for a GPU session.

What the output means, stated once so no reader has to guess:

* `LEGAL (proved)` — the listed theorems apply to this configuration. They are
  statements about the model in `WaveTheorem/Campaign/KvConfig.lean`: no duplicate
  owner inside a row, rows disjoint, last row inside the allocation, workgroup
  shape within the device limits.
* `score` — an `ESTIMATED` ranking number, not a time. Its formula is printed.
* `occupancy` — waves per CU under the pessimistic per-CU LDS split, with LDS
  assumed unused (a streaming KV access path stages nothing through LDS). If the
  real kernel uses LDS, this number is invalid and the GPU session must recompute
  it from the kernel descriptor.

The bundle is a *test plan*, not a result.
-/

namespace WaveTheorem.Search

open WaveTheorem.Campaign WaveTheorem.AMD
open WaveTheorem.Campaign.KvConfig

/-- Insertion sort, descending by key. Deterministic, no library surprises. -/
def insertDesc (key : α → Nat) (a : α) : List α → List α
  | [] => [a]
  | b :: bs => if key a ≥ key b then a :: b :: bs else b :: insertDesc key a bs

/-- Divisibility as a decidable predicate, for the filter. -/
def divides (d n : Nat) : Bool := n % d == 0

/-- All legality checks the campaign can decide without hardware. -/
def legal (d : Device) (c : KvConfig) : Bool :=
  vectorLegal c
  && divides c.vecElems c.rowElems
  && (c.rowBytes ≤ c.strideBytes)
  && (0 < c.laneCount)
  && divides d.waveSize c.laneCount
  && divides c.laneCount c.accessCount
  && (c.laneCount ≤ d.maxWorkgroupItems)
  && (0 < c.rowsPerTile)

/-- One-line reason a configuration was refused. Order matches `legal` so the first
false check names the cause. -/
def refusalReason (d : Device) (c : KvConfig) : String :=
  if !vectorLegal c then "vector width outside {4,8,16} bytes"
  else if !divides c.vecElems c.rowElems then "vector width does not divide the row"
  else if !(c.rowBytes ≤ c.strideBytes) then "row does not fit in the stride"
  else if !(0 < c.laneCount) then "empty workgroup"
  else if !divides d.waveSize c.laneCount then "workgroup is not a whole number of waves"
  else if !divides c.laneCount c.accessCount then "lane count does not divide a row's accesses (tail mask needed)"
  else if !(c.laneCount ≤ d.maxWorkgroupItems) then "workgroup exceeds the device limit"
  else if !(0 < c.rowsPerTile) then "empty tile"
  else "legal"

/-- Access slots each lane owns in one row. Legality requires this to be exact:
a remainder would need a tail mask, which this model does not support. -/
def accessesPerLane (c : KvConfig) : Nat :=
  if c.laneCount = 0 then 0 else c.accessCount / c.laneCount

/-- Stated priority order, lexicographic, no magic weights:
wide vectors first, then one access per lane, then no padding, then more lanes per
workgroup (fewer workgroups for the same row). -/
def ranksBefore (a b : KvConfig) : Bool :=
  if a.vectorBytes ≠ b.vectorBytes then a.vectorBytes > b.vectorBytes
  else if accessesPerLane a ≠ accessesPerLane b then accessesPerLane a < accessesPerLane b
  else if a.padCost ≠ b.padCost then a.padCost < b.padCost
  else a.laneCount > b.laneCount

def insertBefore (before : α → α → Bool) (a : α) : List α → List α
  | [] => [a]
  | b :: bs => if before a b then a :: b :: bs else b :: insertBefore before a bs

def sortByRank (xs : List KvConfig) : List KvConfig :=
  xs.foldr (fun a acc => insertBefore ranksBefore a acc) []

def mkConfig (rowElems elemBytes vecElems laneCount stride rowsPerTile : Nat) : KvConfig :=
  { rowElems := rowElems, elemBytes := elemBytes, vecElems := vecElems
  , laneCount := laneCount, strideBytes := stride, rowsPerTile := rowsPerTile }

/-- Stride choices: the tight row, the row rounded up to common granules, and the
row padded by fixed amounts. Padding is a real tuning axis (it shifts which cache
sets and DRAM banks consecutive rows land in), so it must be in the space even
though this model cannot predict its effect. -/
def strideChoices (rowBytes : Nat) : List Nat :=
  let granules := [64, 128, 256, 512, 1024]
  let pads := [64, 128, 256, 512]
  rowBytes :: (granules.map (fun g => alignUp g rowBytes) ++ pads.map (fun p => rowBytes + p))

def enumerate (rowElems : Nat) : List KvConfig :=
  let elemByteses := [1, 2]
  let vecElemss := [1, 2, 4, 8, 16]
  let laneCounts := [64, 128, 256, 512, 1024]
  let rowsPerTiles := [1, 2, 4, 8]
  elemByteses.flatMap fun eb =>
    let rowBytes := rowElems * eb
    let strides := (strideChoices rowBytes).eraseDups
    vecElemss.flatMap fun v =>
      laneCounts.flatMap fun lc =>
        strides.flatMap fun st =>
          rowsPerTiles.map fun rpt => mkConfig rowElems eb v lc st rpt

/-- Occupancy waves per CU for a streaming kernel (no LDS). -/
def occupancy (d : Device) (c : KvConfig) : Nat := d.wavesPerCu c.laneCount 0

/-- Tab-separated candidate table. Lean writes plain TSV; `python/wavetheorem/cli.py
bundle` validates and turns it into JSON. Keeping string quoting out of the Lean
side removes a whole class of escaping mistakes and keeps the two halves of the
toolchain honest about who owns the data format. -/
def renderTsv (_rowElems : Nat) (legal : List KvConfig) : String :=
  let header := "row_elems\telem_bytes\tvec_elems\tvector_bytes\tlane_count\tstride_bytes\trows_per_tile\tpad_bytes\taccesses_per_row\taccesses_per_lane\twaves_per_cu\tevidence\tranking\n"
  let row := fun c =>
    s!"{c.rowElems}\t{c.elemBytes}\t{c.vecElems}\t{c.vectorBytes}\t{c.laneCount}\t{c.strideBytes}\t{c.rowsPerTile}\t{c.padCost}\t{c.accessCount}\t{accessesPerLane c}\t{occupancy r9700 c}\tLEGAL_PROVED\tESTIMATED\n"
  header ++ String.join (legal.map row)

def renderMarkdown (rowElems : Nat) (legal : List KvConfig) (refused : List KvConfig) : String :=
  let hdr := "| # | vec bytes | lane count | rows/tile | stride | pad bytes | accesses/row | accesses/lane | waves/CU |\n" ++
             "|---|-----------|------------|-----------|--------|-----------|--------------|---------------|----------|\n"
  let rows := legal.zipIdx.map fun p =>
    let c := p.1
    let i := p.2
    s!"| {i + 1} | {c.vectorBytes} | {c.laneCount} | {c.rowsPerTile} | {c.strideBytes} | {c.padCost} | {c.accessCount} | {accessesPerLane c} | {occupancy r9700 c} |\n"
  "# KV layout search — test plan\n\n" ++
  s!"Device record: {r9700.name}\n\n" ++
  s!"Assumed row length: {rowElems} elements. **Change this to the kernel's real page\nsize before trusting anything below.**\n\n" ++
  s!"Enumerated: {legal.length + refused.length} configurations. Legal (obligations proved): {legal.length}. Refused: {refused.length}.\n\n" ++
  "## What is proved per retained candidate\n\n" ++
  "* `WaveTheorem.Campaign.rows_disjoint` — rows inside a tile do not overlap.\n" ++
  "* `WaveTheorem.Campaign.access_cover_exactly_once` — every access slot in a row has exactly one owner.\n" ++
  "* `WaveTheorem.Campaign.covered_elems` — a row's accesses cover it exactly (no remainder).\n" ++
  "* `WaveTheorem.Campaign.last_row_in_bounds` — the last row ends inside the allocation.\n\n" ++
  "These are statements about the model. They say nothing about the compiled kernel,\nits dispatch, or its speed.\n\n" ++
  "## Ranked candidates\n\nOrdering is a stated priority list, not a predicted speed:\nwide vectors first, then exactly one access per lane, then least padding, then more lanes per workgroup.\n\n" ++ hdr ++
  String.join rows ++
  "\n## What the GPU session must do with this\n\n" ++
  "1. Bind `row_elems`, `elem_bytes`, `lane_count`, `stride_bytes` to the real kernel's\n   symbols; if the binding is not exact, the bundle is void.\n" ++
  "2. Confirm the device record on the host:\n   `grep -E \"^(simd_count|max_waves_per_simd|lds_size_in_kb|gfx_target_version)\" /sys/class/kfd/kfd/topology/nodes/*/properties`\n" ++
  "3. Run the compiler-identity check per candidate family before timing.\n" ++
  "4. Benchmark the top candidates plus one random legal control, ABBA, at least 5 blocks.\n" ++
  "5. Report medians and intervals, not single runs.\n"

def report (rowElems : Nat) : IO Unit := do
  let all := enumerate rowElems
  let legalCs := all.filter (legal r9700)
  let refusedCs := all.filter (fun c => !legal r9700 c)
  let ranked := sortByRank legalCs
  let top := ranked.take 12
  IO.FS.createDirAll "out"
  IO.FS.writeFile "out/candidates.tsv" (renderTsv rowElems top)
  IO.FS.writeFile "out/candidates.md" (renderMarkdown rowElems top refusedCs)
  IO.println s!"enumerated {all.length}: {legalCs.length} legal, {refusedCs.length} refused"
  IO.println s!"top {top.length} written to out/candidates.tsv and out/candidates.md"
  IO.println "convert to validated JSON: python3 python/wavetheorem/cli.py bundle out/candidates.tsv"
  IO.println "ranking is ESTIMATED; legality is proved; nothing here is measured."

end WaveTheorem.Search

open WaveTheorem.Search

def main (args : List String) : IO UInt32 := do
  let rowElems :=
    match args with
    | [s] => (s.toNat?.getD 4096)
    | _ => 4096
  if rowElems == 0 then
    IO.eprintln "usage: wavetheorem-config-search [rowElems]"
    return 2
  report rowElems
  return 0
