---
status: reference
owner: proofs
---

# 37 — Verifier asset inventory: what is already proved, and what is not connected

Written 2026-11-29 from a full read of the verifier tree plus a cold build of every family. It exists because
`docs/26` and `docs/36` describe the proof ceiling as if the formal machinery had to be built; it does not. Most of
it ships in the upstream base commit, and the next session must not rebuild it.

## Provenance: what the tree actually is

`tmp/lark` is **harsh-nod/lark**, whose own `README.md:5-11` calls it *"an independent implementation of the
verification workflow"* in the LARK paper — **not the authors' code**, and not a reproduction of the paper's
KernelCraft results. `AGENTS.md` §0b described it as "upstream LARK at its pinned base" and both halves of that
were wrong: it is not upstream, and it is no longer at the base.

| | |
|---|---|
| base commit | `0911ad6` (2026-11-14), = `origin/main` |
| local HEAD | `797fa5e`, **45 commits ahead** — our structural layer |
| modules | 665 under `lean/Lark/`; `Lark.lean` imports 28 generic ones and **zero `Native*`** |
| module split | **597 `Native*` + 14 `Ptx*` ship in the base** (upstream, 2026-11-09…13); the structural layer is ours |

## What the base already proves

Every family has the same skeleton: whole launch (`runLaunch = some final`), race freedom of the actual trace
(`raceFree g final.trace = true`), and `extract layout final = some spec`. Values are universally quantified over
`Ops α` — abstract scalar algebra, **not IEEE**. Race freedom is structural (per-access `Good` classification plus a
`collision` case analysis), never `decide` over the trace.

| family (modules) | top theorem | geometry | cold build |
|---|---|---|---|
| `NativeAttention` (79) | `source_order_correct`, `grid_extract`, `grid_race_free` | 4 tiles × 256, `⟨groups,32,64⟩`, `groups ≤ 65535` | 30.5 s |
| `NativeSoftmax` (128) | `source_order_correct`; plus **a refutation**: `original_single_row_not_correct` | width 50257, block 1024 | 109 s |
| `NativeRmsNorm` (55) | `correct`, `final_extract` | rows < 256, width 16384, 1024 thr | 65 s |
| `NativeFusedRmsNorm` (56) | `correct` | rows < 256, 16384, mutable `[0,1]` | 78 s |
| `NativeFlashInferRmsNorm` (56) | `correct` | rows ≤ 131072, 16384 | 69 s |
| `NativeSglangRmsNorm` (74) | `correct` (guarded repair) | rows ≤ 131072, shuffles `[16,16,16]` | 180 s |
| `NativeQKNormRope` (58) | `split_source_correct`, `interleaved_source_correct` | rows < 65536, **256 thr**, 5120/6144 | 41 / 32 s |
| `NativeRope` (19) | `correct` over an independent `denseResult` reference | rows < 65536, 512 thr | 20 s |
| `NativeAwqGemm` (72) | `source_correct`, `initialized_whole_grid_race_free` | **generic** in m,k,n (`k%32=0`, `n%64=0`) | 39 s |
| `Ptx*` (14) | `Gemm.kernel_correct`, `PtxDot/Gemv/Rotary/Batched/Linear` | own instruction machine, fixed `⟨32768,1,32⟩` | 0.1–17 s |

All ten build clean; every top theorem's axioms are `[propext, Classical.choice, Quot.sound]`, no `sorryAx`. Each is
generic in its `Shape` field but **instantiated at one hardware geometry** — none is generic in threads, warp or tile
count. Each proves a *hand-lowered* listing (`NativeAttentionProgram.lean:23`), not a Loom program.

## What we added (the structural layer)

| module | what it gives |
|---|---|
| `UniqueWriter`, `IndexInj` | `UniqueWriter_of_injective` — generic over **an arbitrary address function** `f : ι → Location` — plus `writes_eq_map`, `rowMajor_exactly_once` |
| `IndexEval` | `slotCopy_exactly_once`, `slotAddr_inj` |
| `RaceFree` | `raceFree_of_uniqueWriter_splits` |
| `ZeroState` + `ZeroStateValue` + `ZeroStatePreserve` | fill coverage, `extract_eq_spec`, `preserves_outside` — the only complete deployed-kernel certificate |
| `SwaSpanPartition` | `spanNeed_bound`, `spanPartition` (exactly-once, dead spans empty) — licensed two shipped optimisations |

## The structural finding: two islands, no bridge

- **Island A (trace level)**: upstream's whole-launch proofs. `Index` (`Model.lean:57`) carries only
  const/tid/bid/bdim/ivar with `+ - * div mod` — **no load**. So `table[page]*stride+off` is unrepresentable, and the
  Loom reader refuses a data-dependent index by name (`loom.py:39-40`, `:499-520`). There is also **no z axis**:
  `.bdim => g.block`, `.bid => t/g.block` (`IndexEval.lean:61-62`).
- **Island B (Nat level, our campaign modules)**: the indirect-space results — `KvPage.pageAddress_inj`,
  `KvStorePaged.kvBytes_inj`, `KvFp8Row.fp8Row_cover`. These prove exactly-once coverage over a page table, but at the
  `Nat` level, outside any trace.
- **Nothing connects them** — until 2026-11-29, when the bridge was built and proved. Searched: zero occurrences of
  "page" in the verifier's machine model at the time of the survey.

**Update, 2026-11-29: the bridge is built and proved.** `tmp/lark/lean/Lark/Indirect.lean` (291 lines, 4.19 core only,
2.4 s) carries `pageAddr`, `pageAddr_inj`, `pageAddr_pair_inj`, `pageSlot`/`pageSlot_inj` for the two-level deployed
form, `UniqueWriter_of_pageTable` — which **calls** `UniqueWriter_of_injective` rather than re-proving it — and
`pageStore_covers`, the coverage companion in the `KvFp8Row.fp8Row_cover` shape. Axioms: `pageAddr_inj` `[propext]`,
`UniqueWriter_of_pageTable` `[propext, Quot.sound]`, `pageStore_covers` and `pageSlot_inj`
`[propext, Classical.choice, Quot.sound]`; no `sorryAx`. It plugs into `raceFree_of_uniqueWriter_splits` for a
`race_free` obligation, and it stays minimal — `RaceFree` is deliberately not imported.

**The toolchain split is real but cheap, and it is not a rewrite.** The whole campaign chain behind `KvPage`
(`Core/Layout`, `Core/Address`, `AMD/Gfx1201`, `AMD/Occupancy`, `KvConfig`, `KvPage`, `KvStorePaged`, `KvFp8Row`)
was ported to a 4.19 project and builds in **2.4 s** — and the same files build on 4.36 in **2.5 s**. Three mechanical
edits were needed: `ite_eq_left`/`ite_eq_right` are 4.36 core (`Init/Core.lean:1172,1181`), `Nat.div_le_div_right` is
4.36-added (`Init/Data/Nat/Lemmas.lean:947`), and 4.19's `rw` will not match through the beta-redex `(fun x => x/pool)`
that `congrArg` leaves, so a `change … at h` is needed. `Lark/Model.lean` and `Lark/UniqueWriter.lean` needed **zero**
edits under either toolchain. So "cannot be imported" was true of this checkout's pin, not of the source.

**Update, 2026-11-29 (second): the certificate pipeline now inlines and cites `Indirect`, and a package carries it.**
The old open item 2 (the pipeline inlines five `Lark` libraries and a rendered certificate cannot cite `Indirect`) is
closed: a package's `task.json` may declare `indirect_addresses` (page list, `numPages`, `pageSize`, byte `stride`,
`off`, and the hypothesis name it supplies for the page-table injectivity), and the structural renderer then inlines
`Lark/Indirect.lean` into the certificate and states two more obligations by citation — `indirect_unique_writer`
(calling `LarkIndirect.UniqueWriter_of_pageTable`, which calls the existing `LarkUniqueWriter.UniqueWriter_of_injective`)
and, when the declared page list is complete, `page_table_coverage` (calling `LarkIndirect.pageStore_covers`: every
position below `numPages * pageSize` is the slot of exactly one store of the declared page list — the obligation that
makes a paged KV store safe). The page table stays a parameter of the stated theorems (no load constructor) and the
injectivity hypothesis is a premise the package supplies by name — stated, not discharged. The first such package is
`kernels/kvstore-paged-indirect/` (vehicle: the zero-state demo shape; geometry: 4 pages of 16, byte stride 32768 =
16 * 2048, the deployed store's address form at the pinned demo scale; `admit --strict` green, comparator PASS with
sabotage rejection, axioms within the allowed set). The old open item 1 (port in scratch) is also closed: the bridge
lives in the repo (`tmp/lark/lean/Lark/Indirect.lean`) and in the checked-in 4.19 port (`verifier-port/WaveKv/`).

**Update, 2026-11-29 (third): the preservation half of the indirect bridge is built and cited.**
The `preserves_outside` obligation of `kernels/kvstore-paged-indirect/` (the writes touch nothing
outside the declared output region) is closed at the level the machine can express, exactly on the
Indirect pattern: the new bridge module `tmp/lark/lean/Lark/IndirectPreserve.lean` (4.19 core only,
options within the allowed set, no new axioms) defines the declared output region as the image of
the declared page list under the declared addressing form (`LarkIndirectPreserve.pageStoreRegion`) and
states the write-set half `LarkIndirectPreserve.untouched_of_pageWrites`: a trace whose write set is
exactly the page list's locations (the trace-to-page link `hw`) leaves untouched every region that
avoids those locations. The structural renderer now inlines `IndirectPreserve.lean` behind the same
`indirect_addresses` declaration and states the third obligation by citation —
`indirect_preserves_outside` (`LarkCertificate.preserves_outside_paged`). Note the contrast with the
single-writer obligation: preservation outside carries **no** injectivity premise — an aliasing table
collides stores within the declared region, it cannot move a write outside it. The full-form
consequence is `LarkIndirectPreserve.preserves_outside_pageTable`, which composes the write-set half
with the general `LarkPreserve.preserves_outside` (a launch whose final trace satisfies `hw` leaves
every cell outside the region unchanged); the certificate states the write-set half, since its trace
is the vehicle's and the launch-result premise of the full form is not discharged there.

What remains genuinely open:

1. **Six `by decide` witnesses remain in the structural prototype, and its full rendering does not elaborate at the
   gate's heartbeat ceiling** (the zero-state shape that inlines `Indirect` does elaborate: see the package above).
2. **Unifying instead is expensive**: on a clean 4.36 tree, 11 core modules fail to elaborate and `Lark.Pointwise` sits
   in the import closure of 6 of 7 top-level family theorems (attention 85 modules, softmax 125, rmsnorm 66, rope 26,
   qk-norm+rope 56, flashinfer rmsnorm 63). The named breaks are `Option.some_bind` (removed by 4.36; 164 files, 211
   sites), `Option.bind_eq_some` → `bind_eq_some_iff`, and `Int.ofNat_*` → `Int.natCast_*` (8 files, 17 sites), plus
   nine elaboration regressions with no identifier to rename. Port, not unify.

## Two questions answered, for the record

- **Is there page-mapped exactly-once in the trace model?** No. Nothing in the verifier mentions pages; our versions
  are in the other toolchain and cannot be imported.
- **Does anything prove fp8/e4m3 semantics?** No. Every value proof is abstract over the element type; `loom.py`
  accepts `f8E4M3` as *storage width only* and refuses a `scalar.constant` of that type. `KvFp8Row` lists the fp8
  conversion and rescaling as **not modelled**. fp8 numerics stay an empirical question by policy (`docs/02` §4), and
  this document confirms the tooling cannot change that.

## What a future kernel gets for free, and what it does not

**Free**: the machine model, the grid-fold induction, the `Good`+`collision` race-freedom pattern, `UniqueWriter` and
its injectivity bridge, `RaceFree` splits, `ZeroState` fill coverage, `SwaSpan` partition — and, for attention-family
work, a complete worked development to imitate per family.

**Not free, per kernel**: the lowering to a listing (nothing lowers our programs), every `Good` classification, and
the geometry instantiation. The indirect path is no longer in this list: `Lark/Indirect.lean` supplies the address
injectivity and the writer bridge, `Lark/IndirectPreserve.lean` supplies the write-set half of
`preserves_outside` (and its full-form composition); what a KV kernel still owes is its own page-table injectivity
hypothesis (for the single-writer and coverage obligations), which
`KvPage.pageAddress_inj` and `KvFp8Row.fp8Row_cover` already discharge at the `Nat` level, and the trace-to-page
link `hw` (a premise, supplied by the package declaration, not discharged in the certificate).

## Do not rebuild

The ten families' lemmas, `UniqueWriter`/`RaceFree`/`ZeroState`/`SwaSpanPartition`, `Lark/Indirect.lean`,
`Lark/IndirectPreserve.lean`, the six
proved obligations of `g_dsp_zero_state`, the three `indirect_addresses` obligations of `kvstore-paged-indirect`
(`LarkCertificate.indirect_unique_writer`,
`LarkCertificate.preserves_outside_paged`, `LarkCertificate.page_table_coverage`), `pageAddress_inj`/`kvBytes_inj`/`fp8Row_cover`, and `SplitCombine`'s 55
theorems. Read this file before writing a new lemma in any of those areas.

## One gap found while regenerating the patch

The committed `third_party/lark-patch/lark-loom-v0.patch` had drifted: it predated the `ZeroStatePreserve` layer
`docs/36` records as shipped, and the gate's patch-completeness section (`scripts/cpu-only-check.sh`) greps only for
the Reader, the refusal markers, fixtures and the example — it does **not** check that the Lean layer is present. A
stale patch therefore passes the gate. Regenerated at `b412a9f`: 39 files, 10,698 lines (from 37 files, 10,196).
