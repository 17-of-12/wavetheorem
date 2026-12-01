import WaveTheorem.Core.Layout

/-!
# WaveTheorem.AMD.Gfx1201

Architecture facts, each with provenance and a confidence label, plus the
occupancy arithmetic that consumes them.

**Read the confidence labels.** A fact that is `mustVerify` is *not* a licence to
compute a verdict; it is a number this project will use only after the host
reports it. The design brief's warning (§7.4) applies exactly here: architecture
facts, semantic models and empirical data are three registries, and mixing them
is how a tool starts confidently producing wrong numbers.

Two rules that keep this file honest:

1. Anything board-specific (CU count, VRAM, clocks) is a *device* property, not a
   `gfx1201` property. The ISA token does not imply a Radeon AI PRO R9700.
2. Unknown quantities are **parameters with a symbolic budget**, never guessed
   defaults. `wavesFromVgprs` takes the per-SIMD VGPR budget as an argument rather
   than inventing one; see `docs/01-ENVIRONMENT.md` for why no budget is asserted.
-/

namespace WaveTheorem.AMD

/-- How much a fact is trusted. Ordered from strongest to weakest. -/
inductive Confidence where
  /-- In a vendor specification for this exact target. -/
  | documented
  /-- Reported for this target by a secondary source that claims measurement. -/
  | reported
  /-- Plausible, unconfirmed for this target. Must be confirmed on the host before
  it influences a verdict. -/
  | mustVerify
  deriving DecidableEq, Repr

/-- A single architecture or device number, with its provenance. -/
structure Fact where
  name : String
  value : Nat
  unit : String
  source : String
  confidence : Confidence
  deriving Repr

/-- The subset of device facts the occupancy model consumes.

`simdPerCu` and `maxWavesPerSimd` are per-SIMD accounting units: on RDNA a CU has
two SIMD32 units, and residency is limited per SIMD, so multiplying or dividing by
the wrong unit is the classic way to produce a confidently wrong occupancy
number. -/
structure Device where
  /-- e.g. "AMD Radeon AI PRO R9700 (Navi 48)". -/
  name : String
  cuCount : Nat
  simdPerCu : Nat
  waveSize : Nat
  /-- Resident waves per SIMD. -/
  maxWavesPerSimd : Nat
  /-- Largest workgroup the runtime accepts, in work-items. -/
  maxWorkgroupItems : Nat
  /-- Largest dynamic+static LDS a single workgroup may request. -/
  ldsBytesPerWorkgroup : Nat
  /-- LDS physically present per workgroup processor (two CUs share it). -/
  ldsBytesPerWgp : Nat
  /-- LDS allocation granularity. -/
  ldsAllocGranuleBytes : Nat
  facts : List Fact
  deriving Repr

/-- Waves resident per CU when only the SIMD wave-slot limit applies. -/
def Device.waveSlotsPerCu (d : Device) : Nat := d.maxWavesPerSimd * d.simdPerCu

/-- Total resident waves across the device. This is a *capacity* figure; it says
nothing about achieved occupancy, which the scheduler and the kernel's own
resource use decide. -/
def Device.waveCapacity (d : Device) : Nat := d.waveSlotsPerCu * d.cuCount

/-- Number of SIMD32 units on the device. -/
def Device.simdCount (d : Device) : Nat := d.simdPerCu * d.cuCount

/-! ## The R9700 device record

Every number below is either vendor-documented for the R9700 or explicitly marked
`mustVerify`. Nothing here is inferred from "it is gfx1201". -/

def r9700 : Device where
  name := "AMD Radeon AI PRO R9700 (Navi 48, gfx1201)"
  cuCount := 64
  simdPerCu := 2
  waveSize := 32
  maxWavesPerSimd := 16
  maxWorkgroupItems := 1024
  ldsBytesPerWorkgroup := 65536
  ldsBytesPerWgp := 131072
  ldsAllocGranuleBytes := 256
  facts :=
    [ { name := "cuCount", value := 64, unit := "CU"
      , source := "AMD product page, Radeon AI PRO R9700 (4096 stream processors / 64 ALUs per CU)"
      , confidence := .documented }
    , { name := "simdPerCu", value := 2, unit := "SIMD32"
      , source := "RDNA4 ISA reference: a CU is half a WGP, two SIMD32 per CU"
      , confidence := .documented }
    , { name := "waveSize", value := 32, unit := "lanes"
      , source := "gfx1201 default wavefront size 32 (LLVM AMDGPUUsage target properties)"
      , confidence := .documented }
    , { name := "maxWavesPerSimd", value := 16, unit := "waves"
      , source := "KFD topology read-back on the R9700 host, 2026-11-23: max_waves_per_simd 16 (matches the AMD occupancy guide figure for RDNA2/RDNA3)"
      , confidence := .documented }
    , { name := "maxWorkgroupItems", value := 1024, unit := "work-items"
      , source := "HIP maxThreadsPerBlock convention for AMD GPUs; confirm with the installed runtime"
      , confidence := .mustVerify }
    , { name := "ldsBytesPerWorkgroup", value := 65536, unit := "bytes"
      , source := "KFD topology read-back on the R9700 host, 2026-11-23: lds_size_in_kb 64, per node"
      , confidence := .documented }
    , { name := "ldsBytesPerWgp", value := 131072, unit := "bytes"
      , source := "RDNA4 ISA reference: 128 kB LDS per WGP, shared by the two CUs"
      , confidence := .documented }
    , { name := "ldsAllocGranuleBytes", value := 256, unit := "bytes"
      , source := "LLVM AMDGPU LDS allocation granularity convention (256 bytes); confirm from the kernel descriptor"
      , confidence := .mustVerify }
    ]

/-- Facts that must be confirmed on the host before any verdict that depends on
them is reported as anything other than `mustVerify`-conditioned. -/
def r9700.unverifiedFacts : List Fact :=
  r9700.facts.filter (fun f => f.confidence == .mustVerify || f.confidence == .reported)

/- Read-back used to promote the fields above from `reported` to `documented`

(2026-11-23, R9700 host, no ROCm userspace needed). NOTE: the host exposes **two**
`gfx1201` nodes, each with `simd_count 128`; one of them
(`amdgpu://GPU-[serial]`) serves production traffic. A campaign must pin the
device UUID rather than assuming "the gfx1201 device".

```
node 1: gfx=110501 simd=80  waves/simd=16 lds_kb=64   # Strix Halo iGPU (gfx1151)
node 2: gfx=120001 simd=128 waves/simd=16 lds_kb=64   # R9700
node 3: gfx=120001 simd=128 waves/simd=16 lds_kb=64   # R9700
```
-/

/-- Sanity properties of the device record itself, proved rather than inspected. -/
theorem r9700_simdCount : r9700.simdCount = 128 := by decide
theorem r9700_waveSlotsPerCu : r9700.waveSlotsPerCu = 32 := by decide
theorem r9700_waveCapacity : r9700.waveCapacity = 2048 := by decide
theorem r9700_lds_wgp_holds_two_cus :
    r9700.ldsBytesPerWgp = 2 * r9700.ldsBytesPerWorkgroup := by decide

end WaveTheorem.AMD
