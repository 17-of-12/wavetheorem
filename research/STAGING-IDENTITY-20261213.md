# SCOPING — q1 LDS staging identity (2026-12-13)

Program `bad80905` (ledger row 19), kernel `g_ink_attn_split_span_q1`, patch `loom-optimized:tools/c2/s52-restore-20261212/patch_q1_lds.py`. No card touched.

## Verdict

Condition (a) of the staging-identity claim — the staging map `(lane, si, plane, byte) -> cell` of the 4 KiB view `2x8x2x16x8xf8E4M3` is a bijection from the 4,096 staging units onto exactly the cells the consumers read — is **provable here, and is proved**: `Lark.StagingIndex` builds green (Lean 4.19, core only, no `native_decide`, no new axioms beyond `propext`/`Quot.sound`/`Classical.choice`, the same footprint as `Lark.IndexInj`). The claim is **not a re-spelling**: the peel machinery and the two-condition vocabulary are prior art; the index arithmetic of this view is new, and it closes with `omega` + three `rowMajor_inj` peels — no 512-cell decidability, no `Finset.prod`.

## 1. Prior art (by name and file, in `lean-kernel:tmp/lark/lean/Lark/`)

| lemma / definition | file | what it is |
|---|---|---|
| `LarkIndexInj.rowMajor_inj` | `IndexInj.lean` | row-major addressing on a rectangle is injective — the peel |
| `LarkIndexInj.rowMajor_exactly_once` | `IndexInj.lean` | every address in the rectangle is named exactly once — the image half |
| `LarkIndexInj.rowMajor_in_range` | `IndexInj.lean` | digit bounds imply range |
| `Lark.UniqueWriter`, `UniqueWriter_of_injective` | `UniqueWriter.lean` | condition-(a) obligation stated over an access trace |
| `Lark.RaceFree.BufferSplit`, `BufferReadOnly`, `raceFree_of_uniqueWriter_splits` | `RaceFree.lean` | condition-(b) vocabulary (read-only region, disjoint from written buffers) |
| `Lark.Model` `.barrier : Cut -> Instr` | `Model.lean:98` | the machine model has the barrier constructor; **no visibility lemma** |

So "unique writer + read-only region + barrier + row-major bijection" exists as vocabulary; what did not exist is the concrete arithmetic of the q1 staging view — that is the content of the draft lemma.

## 2. The claim, stated (in the tree's vocabulary)

**Staging identity.** Let a read-only region `R` of `S` cells be staged by a map `idx : I -> Fin S` from the staging lanes, followed by a workgroup barrier, after which each consumer cell is served from the buffer. If (a) `idx` is a bijection onto the consumed set, and (b) `R` is read-only for the duration and does not alias a written buffer, then the staged read equals the direct read for every cell — independent of lane order, subgroup membership, or consumer count.

Instantiation (q1): `R` = the 4,096 B page slice (e4m3); `I` = `(lane, si, plane, byte)`, `lane < 32`, `si < 8`, `plane < 2`, `byte < 8`; `S = 4,096`; `idx(lane, si, plane, byte) = plane*2048 + si*256 + 8*lane + byte` (collapsed form of `viewCell plane si (lane/16) (lane%16) byte`; the collapse is `stageCell_eq_flat`).

**Claim scope** (validated against `schemas/claim-scope.schema.json`; file `claim-scope.json`): `grid` unknown (per-cell, workgroup-count-independent); `block` 96; `warp` 32; `dtypes` [e4m3fn]; `aliasing` [none]; `in_place` [false]; `parametric` []. `aliasing=none`/`in_place=[false]` state condition (b) as a **coverage premise** of the claim, not as something the lemma establishes.

Status: **proved_concrete** for (a) at the exact view geometry of this program. The observational-equality wrapper (staged read = direct read) is not yet stated — it needs the barrier-visibility lemma (docs/50 row 126) and (b) as a trace-level premise.

## 3. Feasibility (measured, not estimated)

Shape used: one `omega` close for the collapse (`Nat.div_add_mod` as the semantic content, after `rw` of the view constants); injectivity = three `rowMajor_inj` peels at strides (2, 2048), (8, 256), (16, 8) plus `laneHfC_inj`; exact image = the same peels plus a div/mod witness constructing the preimage of an arbitrary cell; bounds = `mul_le_mul_right` + `omega`; closed small inequalities (`2047 < 2048`, `255 < 256`, …) by `decide`. Not needed: `Fin`-bijection over 512 cells, decidability checks, `Finset.prod`, or a general decomposition lemma.

Build cost measured in the scratch tree: full module elaboration **0.43 s** (with the `Lark.IndexInj` replay), no-op build **0.14 s**. Module is ~190 lines, six theorems, sorry-free.

## 4. What the certificate replaces, and what it does not

**Replaces (the indexing half of the 12/12 L1 equivalence).** The 12 fixture shapes guarded the content "each buffer cell is written exactly once, and the store serving cell `(plane, si, hf, c, byte)` is at the same global address the direct load would read" — a wrong lane/hf/c or si/plane computation is the only way this patch breaks, and that is now a theorem for **every** cell, not a property sampled on 12 shapes. The shape *count* of the sweep was covering arithmetic; the sweep can drop to the remainder below.

**Does not replace (still needs a check or a stated premise):**
1. **(b) read-only-ness and aliasing** — that no other writer touches the page slice between stage and consume, and that the 4 KiB LDS slab does not alias a written buffer: an allocation/ABI property. Keep the static allocation check (shape-independent) and state (b) as a premise.
2. **Barrier semantics** — that `kernel.barrier<workgroup>` makes the 32 staging lanes' stores visible to the 96 consumer lanes: a machine-model lemma that does not exist yet (docs/50 row 126). The claim takes it as given.
3. **The value path through real memory** — that e4m3 bytes round-trip unchanged through physical LDS at the vector width of the view: the index proof is address-level identity. One L1 value shape still bounds it.

**Net:** 12 shape fixtures -> 1 value shape + the static allocation/ABI check + two stated premises ((b), the barrier).

## 5. Artefacts

- `lark/Lark/StagingIndex.lean` — the draft, six theorems, sorry-free (`laneHfC_surj`, `laneHfC_inj`, `stageCell_eq_flat`, `stageCell_in_range`, `stageCell_inj`, `stageCell_exactly_once`).
- `claim-scope.json` — schema-validated.
- `lake build Lark.StagingIndex` — green (output in the report); axiom footprint via `#print axioms` on all six theorems: `propext`/`Quot.sound`/`Classical.choice` only, identical to `Lark.IndexInj`'s; no `native_decide`, no axioms introduced.
