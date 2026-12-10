---
status: reference
owner: programme
---

# What "done with LARK/Loom integration" would cost — the four islands, priced

Written 2026-12-08 at the request of the programme, after ADR-018 closed the
kernel-acceptance route by measurement and the 2026-12-08 census correction moved the
fix-class split to machine-model 72.39 % / reader-only 27.00 %. This document does not
propose reopening that decision. It prices the option, so that "we could always extend
the verifier" has a number attached to it instead of a shrug.

Every measurement below is cited from an artifact that already exists; every number
labelled **estimate** is an engineer's guess on a stated basis. The two are never mixed
in the same column.

## 0. The position this document starts from (cited, not re-derived)

| fact | value | where |
|---|---|---|
| KV kernel union | 13 kernels / 168 launch sites | `loom-optimized:tools/c2/kv-path-gates-20261207/NOTES.md` §0.1, recomputed fail-closed by `loom-optimized:tools/c2/kv-path-gates-20261207/work/union_analysis.py` |
| distinct refused constructs | 62; per-kernel stacks 14–46 deep | same, §0.2, `loom-optimized:tools/c2/kv-path-gates-20261207/work/union-analysis.txt` §1 |
| constructs that unblock a kernel alone | 0 of 62, computed per kernel | same, §2 |
| current acceptance | 7 kernels / 56 sites of 248 / 9,093 = **0.62 %** | `tmp/lark` census, reproduced 2026-12-08: `already binds (task authoring only) 7 kernels 56 sites 0.62%` |
| island carriers (any position) | cross-lane 13, i64 4, MMA 3, loaded-value 1 | `loom-optimized:tools/c2/kv-path-gates-20261207/work/union-analysis.txt` §5 exclusion view, re-derived per kernel for §1 below |
| reachable excluding the islands | 0 of 13 | ADR-018 (`docs/04-DECISIONS.md:408-417`) |

The 13, with the islands each one carries (derived from `loom-optimized:tools/c2/kv-path-gates-20261207/work/compact-table.txt`, one
line per kernel; def lines are the APU program `c8ab834b…`):

| kernel | def@ | sites | cross-lane | MMA | i64 | loaded-value |
|---|---:|---:|:-:|:-:|:-:|:-:|
| `g_ink_attn_split_span_q1` | 45273 | 32 | shuffle+vote | | ✓ | |
| `g_ink_attn_split_span_q2` | 45937 | 16 | shuffle+vote | | ✓ | |
| `g_ink_attn_split_span_q4` | 47016 | 16 | shuffle+vote | | ✓ | |
| `g_ink_attention_flash2_far` | 1031 | 16 | shuffle+bcast+vote | ✓ | ✓ | |
| `g_ink_attention_flash2_partial` | 52785 | 16 | shuffle+bcast | ✓ | | |
| `g_ink_attention_flash2_ts2` | 1622 | 16 | shuffle+bcast | ✓ | | |
| `g16_ink_attn_split_listed` | 55115 | 16 | reduce | | | ✓ |
| `g_ink_kv_prep_store` | 44294 | 16 | reduce | | | |
| `g_ink_kv_prep_store_lv` | 107136 | 8 | reduce | | | |
| `g_ink_sconv1_dyn_kv_prep_store` | 42289 | 16 | reduce | | | |
| `g_ink_attn_direct` | 44703 | 0 | reduce | | | |
| `g_ink_attn_split` | 44365 | 0 | reduce | | | |
| `g_ink_attn_split_span` | 44819 | 0 | reduce | | | |

One structural fact falls out of that column and it drives §7: **the cross-lane island
splits into two disjoint halves.** `kernel.subgroup.reduce` is carried by 7 kernels (the
six kv-prep/split kernels plus `g16_listed`); `shuffle`/`broadcast`/`vote.any` by the
other 6 (the attention kernels). No kernel carries both.

---

## 1. Island 1 — cross-lane (`kernel.subgroup.reduce`, `shuffle`, `vote.any`, `broadcast`)

### (a) Declarations and modules to touch

| file | lines | what it is | carries 64 in how many declarations |
|---|---:|---|---:|
| `lean/Lark/Collective.lean` | 217 | the wave collective: `sourceLane`, `shuffleValues`, `shuffleUpdates`, `runShuffle`, and the whole `runLane → runWarp → runBlock → runGrid → runLaunch` ladder | **3 of 25** (`:39` `sourceLane`, `:52` `shuffleValues`, `:172` `runLaunch`) |
| `lean/Lark/ShuffleTransfer.lean` | 490 | the end-to-end shuffle transfer at wave 64 | **26 of 49** |
| `lean/Lark/CollectiveGather.lean` | 35 | register-read decomposition | 1 of 2 (`:21` guard) |
| `lean/Lark/DownReduction.lean` | 82 | the guarded shuffle-down reduction (RMSNorm) | **2 of 8** |
| `lean/Lark/Model.lean` | 394 | **the model every Loom certificate embeds** (`certificate.py:63` `model_text(extended=False)`) | `Instr` `:92-100` has no collective case; `Cut` `:89` already has `.warp` |
| `lark_kernels/loom.py` | — | reader dispatch: `kernel.subgroup.reduce/shuffle/vote.any/broadcast` fall to `raise Refusal("loom-op", "unknown operation …")` at `:1832` | — |
| `lark_kernels/ir.py` | — | `warp != 32` refused for loom at `:178-179` | — |
| `lark_kernels/certificate.py` | — | `SCOPE` `:51` says in as many words "No PTX, tensor-core collectives, async operations, atomics, data-dependent control" — a landed collective contradicts the certificate's declared scope, so this string is part of the work | — |

### (b) The shape of the statement that would have to be proved

For `reduce`: `LarkDownReduction.reduced add width valid values n lane` at `width = 32`
with the guarded-source recurrence, plus the identification
`sourceLane .down 32 lane distance = some (if lane + distance < 32 then lane + distance else lane)`.
For the other six op spellings: `shuffleValues` at `ts.length = 32` and `g.block % 32 = 0`,
i.e. the statement LarkCollective already has (`Collective.lean:52-70`) with the guard
rewritten. `vote.any` additionally needs a **cross-lane predicate**: `Predicate`
(`Model.lean:70-75`) is `lt/le/eq/ne` over `Index` *of the current thread*, so a vote is
not expressible as a `Predicate` at all — it is a new predicate former, which is why it
is not simply "a shuffle plus a fold".

### (c) Model change or soundness argument

**Model change**, and the interesting part is *which* of the three obstacles named in the
briefing is the work:

1. **Wave 64 hardcoded in the statements** (`Collective.lean:40,50,54,174`) — the
   *smallest* of the three. The machine machinery is already parametric in `g.warp`:
   `warpThreads` (`Model.lean:290-291`), `runWarp`/`runBlock` (`Collective.lean:136,149`),
   `runBlock`'s workgroup count (`Collective.lean:153`, `(g.block + g.warp - 1) / g.warp`). Only the
   lane arithmetic and the guards carry 64, and `DownReduction.source_down` already
   admits `width = 32`: `:25` `hb : width ≤ 64` and `:26` `supported : [1,2,4,8,16,32,64].contains width = true`.
   The re-proof is 3 declarations in `Collective.lean` plus 26 in `ShuffleTransfer.lean`,
   and most of those 26 are *instances* (`t < 64`, `List.range 64`) whose proofs are
   structural induction over `List.range n` — rewrites, with the `by decide` steps
   (`ShuffleTransfer.lean:193,386`) recomputed.
2. **Loom requires warp 32** (`ir.py:178-179`) — a one-line reader guard, but it is the
   reason the whole wave-64 development is *inapplicable* rather than merely awkward: a
   Loom launch the reader admits cannot be warp 64, so no wave-64 theorem is about a Loom
   kernel. The fix is not to relax the guard (the target's native width is 32) but to
   instantiate at 32.
3. **The state model is per-thread registers** (`Model.lean:118`, `regs : Nat → Nat → Option α`)
   — **not an obstacle**. It is what makes a shuffle *statable*: `LarkCollective` reads
   another lane's register as `s.regs source src` (`Collective.lean:65-68`) and writes
   them back in `shuffleUpdates` (`:71-78`), then proves it touches nothing else
   (`shuffleUpdates_preserves`, `:86-90`: memory, trace and epochs are `rfl`). The
   per-thread file is thread-*indexed*, so the collective is a read across the index
   dimension, which the model already has.

So the work is none of the three cleanly: it is **(i)** putting a collective `Instr` into
`Lark.Model` rather than into the parallel `LarkNonlinear` namespace — `LarkCollective`
extends `LarkNonlinear.Instr` (`Collective.lean:17-20`), and `LarkNonlinear` is the
*second* pinned model, selected only when a translation carries an `un` node or
`Binary.div` (`certificate.py:94-104`); **(ii)** the reduce/vote/broadcast *semantics that
exist nowhere* — the tree models shuffle (`Collective.lean`) and shuffle-down
(`DownReduction.lean`) and nothing else, so three of the four op families are new
semantics, not ports; **(iii)** a `Predicate` former that votes, because `Predicate` is
per-thread; **(iv)** the reader arm and the certificate's scope text.

### (d) Which union kernels it unblocks, given the others are also done

All 13 (168 sites) — it is carried by every one of them. Alone, with no other island and
all non-island constructs landed, it unblocks the 6 reduce-half kernels whose island set
is `{cross-lane}` alone: `g_ink_kv_prep_store` (16), `g_ink_kv_prep_store_lv` (8),
`g_ink_sconv1_dyn_kv_prep_store` (16), `g_ink_attn_direct` (0), `g_ink_attn_split` (0),
`g_ink_attn_split_span` (0) = **40 sites**. `g16_ink_attn_split_listed` does not come
free — it also needs the loaded-value island. And the **shuffle half alone unblocks
nothing**: every shuffle carrier also carries MMA or i64.

### (e) Estimate

**12–20 engineer-days, 0 card-hours** — *estimate*, basis: (i) 3–5 d, the wave-32
re-instantiation of the **29 of 74** declarations in `Collective.lean` and
`ShuffleTransfer.lean` that carry 64 (`CollectiveGather.lean:21` and
`DownReduction.lean:25-26` need no rewrite — the latter already admits `width = 32`); (ii) 5–8 d, `Instr` into `Lark.Model` plus the `Preserve` ladder,
which is 660 lines and 18 theorems all matching on `Instr` (`lean/Lark/Preserve.lean`),
and the `Instr` constructor is matched in 56 of the tree's 669 modules; (iii) 4–6 d for
the three op families that have no semantics; (iv) 2–3 d reader arm + census re-run;
(v) 1 d the certificate's `SCOPE` text and obligation modes. The day-rate basis for (i)
and (iii) is §8. **Card-hours are 0** because the thing being bought is a reader
acceptance count, which is a static Python pass over the program text — the card is not
in the loop (see §8 for what *would* cost card time).

---

## 2. Island 2 — MMA / fragments (`vector.mma`, `vector.fragment`, `vector.fragment.load`)

### A retraction, first: the model does not have "nothing"

The briefing's question "what the model has (nothing?)" is **false as stated**, and the
tree contradicts it in two modules nobody cited:

| module | lines | declarations | what it models |
|---|---:|---:|---|
| `lean/Lark/MFMA.lean` | 256 | 35 | a wave-64 `mfma f32_16x16x16f16` instruction: lane layout (`outputRow`/`outputCol` `:36-38`, `aLane`/`bLane` `:40-41`), a left-fold dot plus C (`dot` `:43-45`), snapshot-read/mass-write register semantics (`mfmaUpdates` `:84-89`), and no memory effect at all (`runMFMA_preserves` `:108`) |
| `lean/Lark/MFMATile.lean` | 826 | 104 (72 theorems) | a full 16×16×16 tile: address bounds (`addresses_bound` `:29`), the output-lane bijection (`output_owner` `:37`, `output_inverse` `:42` over `offset < 256`), operand-source maps (`a_source` `:48`, `b_source` `:53`), int32 (`int32_nat` `:58`), program readback (`program_matrix` `:110`), and the launch ladder |

So the island is not "build an MMA model". It is "adapt a wave-64 one to a wave-32
target whose op spelling carries a type". That is a materially smaller job and it is
priced as such.

### (a) Declarations and modules to touch

`lean/Lark/MFMA.lean` (`:67` guard `g.warp ≠ 64`, `:51-52` `% 64` lane arithmetic),
`lean/Lark/MFMATile.lean` (the 72 theorems that encode the 64-lane layout),
`lean/Lark/Model.lean` (`Expr` `:81-86` — see (c)), `lark_kernels/loom.py` (three reader
arms; today all three fall to `:1832`).

### (b) The shape of the statement that would have to be proved

The arithmetic statement already exists and needs no new work: Loom's own op definition
says the permitted reference decomposition "converts each logical input to the accumulator
type and applies `scalar.fmaf` in increasing K order from the initial accumulator"
(`[user-home]/loom-0.3.0/.venv/lib/python3.14/site-packages/loom/dialect/vector/defs.py:4753-4780`), and `LarkMFMA.dot` (`:43-45`)
*is* a left fold over K — the file says in its header that it is "not an IEEE model of the
hardware's internal accumulation/rounding order", which is exactly the permission Loom's
doc grants. What does not exist is the **fragment**: `vector.fragment` yields a value whose
meaning is (role ∈ lhs/rhs/acc, logical shape `[m, k]`, packed schema, scales)
(`[user-home]/loom-0.3.0/.venv/lib/python3.14/site-packages/loom/dialect/vector/defs.py:1402-1486`), and the accumulator statement is over that logical shape, not over
a vector.

### (c) Model change or soundness argument

**Model change, and a type-system one.** `Expr` (`Model.lean:81-86`) is
`lit/reg/load/bin` — terms carry no type attribute, and the reader represents a vector as
a bare element list. A fragment needs role and logical shape *attached to a value*, so
this is not a constructor addition (the `index.min`/`index.max` class, `2cef4ec`, +0.3 %
heartbeat budget) but a change to what a term *is*. That is the expensive part, and it is
why this island costs more than its 3 kernels suggest.

The layout is a rewrite, not a port: `outputRow lane e = 4*(lane/16) + e`,
`outputCol lane = lane % 16` (`MFMA.lean:36-38`) is a 64-lane bijection onto a 256-element
tile (`output_inverse`, `MFMATile.lean:42`). At 32 lanes the same 256 accumulators are 8
per lane and the row/col maps differ, so the 72 `MFMATile` theorems that encode that
bijection are re-statements. The arithmetic survives; the layout does not.

### (d) Which union kernels it unblocks, given the others are also done

3 — `flash2_far` (16), `flash2_partial` (16), `flash2_ts2` (16) = **48 sites**. The
occurrence volume is much larger than the site count: `vector.mma` appears 169 times
across those three (32 / 102 / 35), `vector.fragment.load` 185 times, `vector.fragment`
69 times (`loom-optimized:tools/c2/kv-path-gates-20261207/work/union-analysis.txt` §1). Alone: 0.

### (e) Estimate

**25–35 engineer-days, 0 card-hours** — *estimate*, basis: 7–10 d for the wave-32 layout
rewrite (72 theorems at the §8 rate, and they are `decide`-heavy address bijections, the
slowest kind in this tree), 10–14 d for role/shape on the value domain plus the `Expr`
fan-out (`Expr` is mentioned in 26 of 669 modules, but a term-shape change also re-reaches
`Preserve`'s 18 theorems), 3–5 d reader arms, 3–4 d obligation rendering, 2 d L1/L3
validation. The comparison to island 1 is instructive: a wave-64 model already exists and
still costs more to land, because its *layout* is the part that is 64-specific, while
`Collective`'s is parametric.

---

## 3. Island 3 — 64-bit views (`view-dtype:i64`, `view<5xi64>`)

### (a) Declarations and modules to touch

`lark_kernels/loom.py:80` — `DTYPES = {"f32","f16","i32","f8E4M3"}`, the whole dtype set;
`loom.py:1022,1034` — the two cast pairs the reader models (`i32 → index`,
`index → offset`, and nothing else); `lean/Lark/Model.lean:154-155`
(`int32 n = if 0 ≤ n ∧ n < 2147483648 then some n else none`) with its ten call sites in
`evalIndex` (`:158-186`); the reader's profile guards (`loom.py:563`, `:881-911`, `:1115`).

### (b) The shape of the statement that would have to be proved

i64 is a dtype, not a proposition — it has no statement of its own. The statement that
would matter is the one the deployed addresser needs, and it is three lines of the APU
program:

```
llm.loom:45   %records     = buffer.view %origins[%record_offset] : buffer -> view<5xi64>
llm.loom:46   %map64       = view.load %records[4] : view<5xi64> -> i64
llm.loom:48   %map_origin  = index.cast %map_bound : i64 to offset
```

i.e. "a record field, loaded as i64, is an address". The reader models neither half:
`i64 → offset` is refused `loom-dtype` (peel step 8, P3, `loom-optimized:tools/c2/kv-path-gates-20261207/work/probes/peel-results.txt`),
and the source is a **loaded** value, so the cast is not a desugar.

### (c) Model change or soundness argument

**Neither, alone — it is a reader table row whose value only materialises inside island 4.**
Adding `i64` to `DTYPES` is one line and roughly zero Lean: `Ops α` is universally
quantified (`Model.lean:11-17`), so an i64 value is an abstract `α`, and
`Location.offset : Nat` (`Model.lean:26`) is *already* unbounded — the memory model can
address past 2^31 today. What refuses is the *index* domain, and that gate is named and
measured: `int32_profile` fires above 2^31, verbatim, with 65536 and 65537 as operands
(`docs/43-READER-REFUSAL-INVENTORY.md:1103-1118`).

**Why the geometry records are the ones that need it.** The origins record is
`view<5xi64>`, 5 × 8 B = 40 B = the `record_stride 40` at `llm.loom:40`, field 4 being the
page-map pointer. Those fields are host bytes in an arena of ~9.3 GiB, which is larger
than 2^31 bytes; the model's index carrier is `int32` (`Model.lean:154`). So an i32 index
profile cannot represent the address even after the cast succeeds — the arithmetic that
produced the 2.6–5.7 TiB offsets recorded in AGENTS trap 34 is exactly this arithmetic
done in the wrong width. Widening the *profile* is therefore a real model change
(`int32` → a width parameter), with 15 theorem statements in the tree naming `int32`
and 379 occurrences across 102 modules — the `IndexAsFn` mirror is already exact and
total (its module note, `IndexEval.lean:5-13`), so the `evalIndex_asFn_agrees` bridge
(`:98`) survives.

### (d) Which union kernels it unblocks, given the others are also done

4 — `flash2_far` (16), `attn_split_span_q1` (32), `_q2` (16), `_q4` (16) = **80 sites**
(8 `view-dtype:i64` occurrences in total). Alone: **0**, and not only because of ADR-018's
stack argument — it is strictly dominated by island 4, because every i64 field in these
four kernels is *loaded and cast* (`llm.loom:46-48`).

### (e) Estimate

**6–10 engineer-days, 0 card-hours** — *estimate*, basis: 2–3 d for the dtype row and the
two cast pairs; 3–5 d for the width parameter on `int32`/`evalIndex` and the 15
`int32`-naming theorem statements; 1–2 d reader guards and a census re-run that will show
what §3(d) predicts — the four kernels' first gate moves one construct and the kernel
count does not move. It is the cheapest island in this document and it buys the least.

---

## 4. Island 4 — loaded-value indices

### (a) Declarations and modules to touch

`lean/Lark/Model.lean` — `Index` (`:57-68`, no load constructor), `evalIndex` (`:157-186`),
`State` (`:115-121`, whose `memory : Location → Option α` is typed in the *value* domain,
not in `Int`); `lean/Lark/IndexEval.lean` (543 lines, 10 theorems, incl. the total
`IndexAsFn` mirror and `evalIndex_asFn_agrees` `:98`), `lean/Lark/IndexInj.lean` (292, 12),
`lean/Lark/UniqueWriter.lean` (267, 14), `lean/Lark/Preserve.lean` (660, 18);
`lark_kernels/loom.py:1027-1032`, where the reader refuses it by name: *"source … is a
data-dependent i32 value; v0 indices are structural (constants, geometry, pinned launch
arguments) and cannot carry a loaded or launched value"*.

### (b) The shape of the statement that would have to be proved

`Index` grows `| load : Nat → Index → Index`; `evalIndex` gains a case against an
`Int`-typed memory (or an `Ops.toIndex : α → Option Int` field, which keeps `Ops`
universally quantified — the `Nonlinear` precedent, `Nonlinear.lean:11-24`). Then **every
address-injectivity statement gains a premise**: the page table is injective on the
addressed set, and every entry is in bounds. That premise is not new mathematics — it is
verbatim `LarkIndirect.pageAddr_inj` (`Indirect.lean:113`) and the hypothesis of
`LarkKvReadAgree.kv_agree_iff` (`KvReadAgree.lean:205`). What is new is carrying it
through the machine.

### (c) Model change or soundness argument

**Both, and the model change alone is not worth having.** An abstract `toIndex` gives a
theorem parametric in the decode — sound, and silent about whether the device's e4m3/i64
decode does what the host thinks, which is precisely the failure that wedged the box
(AGENTS trap 46). To say anything about the deployed path you also need the invariant, and
the invariant is what `Indirect` + `KvReadAgree` already state at the `Nat` level with the
page table as a *parameter of the statement* — i.e. the read/write agreement this island
would buy is already `proved_symbolic` (ADR-019) without the constructor. The constructor
buys *kernel acceptance*, not a stronger theorem.

### (d) Which union kernels it unblocks, given the others are also done

1 — `g16_ink_attn_split_listed` (16 sites), whose def-body gates are
`buffer.view` ×10 / `view.load` ×5 / `index.cast` ×4. Alone: 0.

### (e) Estimate

**30–45 engineer-days, 0 card-hours** — *estimate*, basis: 1,762 lines and 54 theorems
across `IndexEval`/`IndexInj`/`UniqueWriter`/`Preserve` must be re-stated with an
invariant premise (∼4.5 d of writing at §8's rate, ×3–5 because threading a premise
through `simp`/`rfl` proofs that unfold `evalIndex` is not linear — the only *named*
congruence lemma that breaks is `evalIndex_congr`, `ShuffleTransfer.lean:162`, but the
unfolding proofs are pervasive), plus 4–6 d for the `Int`-typed memory and its store
instruction, 3–4 d reader arm, 3–4 d certificate obligations. **It is the most expensive
island and it buys one kernel.** That ordering is the honest answer to the briefing's
"size it honestly".

---

## 5. The table

Kernels unblocked **alone** — i.e. that construct set alone, nothing else landed — is 0
for every island, per ADR-018 §"The measurement that decides it" (`docs/04-DECISIONS.md:411-417`),
computed per kernel and not summed. "In combination" means: given the other three islands
*and* every non-island construct landed.

| island | alone | in combination: kernels (sites) for which it is the missing piece | share if it alone is funded, all non-island work landed | est. engineer-days |
|---|---:|---|---:|---:|
| cross-lane | 0 | **13 (168)** — reduce half 7 (56), shuffle half 6 (112) | 13 kernels / 96 sites / **1.06 %** | 12–20 |
| MMA / fragments | 0 | 3 (48) | 7 / 56 / 0.62 % (no change) | 25–35 |
| 64-bit views | 0 | 4 (80) | 7 / 56 / 0.62 % (no change) | 6–10 |
| loaded-value indices | 0 | 1 (16) | 7 / 56 / 0.62 % (no change) | 30–45 |
| **all four** | 0 | **13 (168), 20 of 248 kernels, 224 of 9,093 sites** | **2.46 %** | 73–110 |

The four "in combination" counts are **not additive** and must not be summed: they
overlap — `flash2_far` is the missing piece of three islands at once — and the union is 13,
not 21. Every share in this section assumes every non-island construct is landed, which is
the ADR-018 framing ("given the others are also done") and not a claim that anyone has
priced the other 58 constructs (they are the reader-only and machine-model work of
`loom-optimized:tools/c2/kv-path-gates-20261207/NOTES.md` §6 Path C, which unlocks 0 of 13
by itself).

The last row is the ceiling of this whole road: a fully landed four-island verifier binds
**2.46 %** of the deployed APU program's launch sites, up from 0.62 %. The arithmetic is
`(56 + 168) / 9,093`; the 168 is the union's, cited in §0.

Sub-rows for the combinations, because no island alone reaches the union:

| funded set | kernels | sites | share |
|---|---:|---:|---:|
| cross-lane | 13 | 96 | 1.06 % |
| cross-lane + MMA | 15 | 128 | 1.41 % |
| cross-lane + 64-bit | 16 | 160 | 1.76 % |
| cross-lane + loaded-value | 14 | 112 | 1.23 % |
| cross-lane + MMA + 64-bit | 19 | 208 | 2.29 % |
| all four | 20 | 224 | 2.46 % |

## 6. If exactly one island were funded

**Fund cross-lane.** Three reasons, in order of weight:

1. **It is necessary for all 13, and it is the only island whose removal from the full
   set leaves the union empty.** Missing MMA blocks 48 sites; missing i64 blocks 80;
   missing loaded-value blocks 16; missing cross-lane blocks all 168.
2. **It is the only island that moves the number when funded alone** — 7 → 13 kernels,
   0.62 % → 1.06 % — because 6 kernels carry nothing else. The other three each buy
   literally zero on their own, and two of them (MMA, i64) buy zero even in pairs without
   cross-lane.
3. **The expensive half of it already exists.** 824 lines of proven collective machinery
   (`Collective` 217 + `ShuffleTransfer` 490 + `CollectiveGather` 35 + `DownReduction` 82)
   and a machine whose warp/block folds are already parametric
   (`Model.lean:290-291`, `Collective.lean:136-160`). The work is the model's `Instr`, the
   three op families with no semantics, and the reader arm — not the mathematics.

**Sequence it reduce-first, and the reason is a measurement, not a preference.** The
cross-lane island is two disjoint halves (§0 table). The `reduce` half touches 7 kernels
and 40 sites and is nearly free at the theorem level — `DownReduction.source_down` already
admits `width = 32` (`:25-26`), so what is missing is `Instr` + the reader arm, and the
one 64-specific lemma is `wave64_lane_zero` (`:57`), whose 32-twin is a ten-line
instantiation. The `shuffle/vote/broadcast` half touches 6 kernels and 112 sites and
**buys nothing at all without MMA and i64** — every one of its six carriers also carries
one of those. So a funded cross-lane lane should spend its first week on `reduce` and
`vote.any`, and treat the shuffle half as a follow-on whose value depends on islands 2 and 3.

**And it should still be refused as a route to these kernels**, which is ADR-018's
finding and this document does not overturn it: the ceiling is 2.46 %. Twelve to twenty
engineer-days buy 40 launch sites and 0.44 points; the same budget applied to the
read-side agreement obligation (ADR-018 §"What survives", ADR-019) buys a theorem about
two address functions that covers *every* position and plane, not 40 launch sites of
one program, and covers the failure mode that actually took the box down (AGENTS trap 46).

## 7. Basis of the estimates, and what they are not

Day-rate anchor, measured twice on this tree: `Lark.Indirect` + `Lark.IndirectPreserve`
(291 + 129 lines, 6 theorems) landed 2026-11-29 across three commits (`b412a9f`,
`649c3a7`, `a8fde34`); `Lark.KvReadAgree` (385 lines, 9 theorems) landed 2026-12-07 in
one commit (`802bbf7`) with its checker the next day. Both are ≈ 400 Lean lines and
6–12 Nat-level theorems per engineer-day. Cross-check: our 61 commits on `tmp/lark` added
5,652 Lean lines across 16 modules — consistent to within the noise of a rate that
includes reader and tooling work. Per-iteration cost is 58–102 s and 5.4 GB for one
certificate elaboration (`docs/18-PROOF-WORKFLOW.md:22`), so the rate is dominated by
proof elaboration, not by writing.

What the estimates are **not**: they contain no allowance for a *behavioural* claim. None
of the four islands would let anyone say a deployed kernel does what the machine says —
that needs the rocjitsu bridge (no card) or a paired card window under AGENTS §1's
stop/measure/restore discipline, and the reader acceptance this document prices buys
neither. **Card-hours are 0 for every island** for that reason, and that is the estimate's
largest single optimism: it assumes the reader acceptance is the deliverable.

## 8. Pre-registered acceptance for any lane that takes one of these

A lane claiming progress must paste, in this order: `python3 scripts/refusal-census.py
--selftest` green; the census fix-class view on program `c8ab834b…` reproducing
`7 / 56 / 0.62 %` and `162 / 6,582 / 72.39 %` / `79 / 2,455 / 27.00 %`; the
`--all-constructs --json` rows for the 13 union kernels; and `lake build` of every module
touched with its `#print axioms` output. A landing whose union rows do not change must say
so in those words — that is the wall-moving case, and §5's table is where it gets scored.