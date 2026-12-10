---
status: historical
owner: proofs
---

# 11 — What is missing from the instruction set, and what "finished" would mean

**Produced by:** `master-architect` (qwen4-max, remote — used at Shawn's request).
**Verified by the parent before acceptance:**

| Architect claim | Check |
|---|---|
| the working tree was stale (v0 Reader, no `tests/test_loom.py`, HEAD at base) | **true** — `git log` showed `0911ad6`, `loom.py` 669 lines with the v0 vector refusal, `tests/test_loom.py` absent. Restored from `BASE_COMMIT` + patch; 38 tests then passed |
| hard-coded `FIXTURES = [project-home]/projects/…` blocks the upstream PR | **true** — fixed (`LARK_LOOM_FIXTURES`, skip when absent) |
| `fixtures/loom/g_dsp_zero_state.raw.loom` holds a second `kernel.def` | **true** — trimmed to one |
| upstream already ships a seeded-inout pattern (`InOut*.lean`, `native_rope_certificate.py`) so barrier 2 needs no machine change | plausible from file names; not yet read line-by-line — **treat as the first task of the next session** |
| both `DEFAULT_PROOFS` slots close by `decide` | **true** — `lark_kernels/certificate.py:25-37` |
| fuel default is `[256,64,64,64]`, not `[128,16,16,16]` | **true** — `lark_kernels/ir.py:98` |

---

## 1. Instruction-set gap, ranked by (frequency x necessity)

Modelled today: `index.constant/add/sub/mul/div/cmp(ult)/assume`, `scalar.constant`,
`scalar.assume`, `buffer.view`, `view.load/store`, `vector.load/store` (scalar
lowering with proved contiguity/alignment), `kernel.workgroup.id<x,y>`,
`kernel.workitem.id<x>`, `scf.if` (no else), single-kernel modules.

| # | Missing capability | Freq | Cost class | Needed for |
|---|---|---|---|---|
| 1 | in-branch `index.assume` narrowing (guard-dominated intersection) | part of 2,842 | **Reader only** | every real masked kernel — blocking |
| 2 | non-grid launch-arg specialization (task-supplied pin) | — | **Reader only** | slot copies — blocking |
| 3 | partial / in-place writes | — | **new Lean file, no machine change** (upstream `InOut*.lean` pattern) | slot copies — blocking |
| 4 | constant-fill reference in the spec DSL | — | Reader/spec only | `g_dsp_zero_state` |
| 5 | `index.cast` (1,183) | high | Reader only | KV path |
| 6 | `index.scale` (580) | high | Reader only (semantics to confirm from Loom docs) | KV path |
| 7 | `index.rem` (488) | med | Reader only (machine has `mod`) | page arithmetic |
| 8 | `index.min` (224) | med | small machine extension | attention helpers |
| 9 | `scalar.addf/mulf` (675/876) | high | Reader only → existing abstract `Ops α` | elementwise (no numerics claim) |
| 10 | `scf.select` (1,484) | high | Reader only (branch + merge) | KV prep |
| 11 | `scalar.andi` (885) | high | Reader only **iff** lowered as `mod 2^k` with proof; else machine extension | `g_kv_offset` masking |
| 12 | `scf.if else` | — | Reader only | copy variants |
| 13 | `vector.slice/extract/splat/select/cmpi/mulf` (2,510/1,114/804/…) | very high | Reader only, medium in aggregate | past copies |
| 14 | FP8 E4M3 as a **storage** dtype | — | dtype-table entry; values stay abstract | FP8 KV copies (structural only) |
| 15 | `scf.for` (317) | med | constant trip count: unroll; symbolic: **research** | attention/GEMM |
| 16 | `buffer.alloca` (341) + barriers | med | Reader only, pulls in scheduling caveat | attention |
| 17 | `func.call` of pure index helpers (400) | med | Reader inlining — cheap. **Data-dependent page-table loads feeding addresses = new machine semantics + new proof method** | paged KV store (the wall) |
| 18 | `scalar.sitofp` (291), `vector.bitcast` (236) | low | new semantics; refuse | conversion — decline |
| 19 | `vector.dot4i/dotf` (2,151/418) | high | upstream has expression-tree lowering; real sizes need loops | GEMM |
| 20 | `vector.mma` / `fragment` / `fragment.load` (1,408/526/1,130) | very high | **new mathematics** — RDNA4 WMMA layouts have no public formal model; upstream `MFMA.lean` is CDNA 16x16 and does not transfer | GEMM/MoE — **do not start** |

Read the table by cluster: rows 1–8 and 10–14 are *plumbing* (days each). Row 15
and 17 are *research*. Row 20 is *out of scope*, and it is also where nearly all
of the runtime sits.

## 2. The finish line, defined

**Done = structural certificates for the shipped scalar KV/copy family**, five
kernels (`g_dsp_zero_state`, `g_ink_slot_to_slot`, `g_ink_slot_to_buf`,
`g_ink_copy_slot`, `g_ink_copy_buf`), at deployment geometry or explicitly
enumerated specializations, each proving for every input and every initial memory:

1. launch success (address bounds) within declared fuel,
2. race freedom over the phase-fold trace, discharged **structurally**,
3. exactly-once writes on the written region (`uniqueWriter` + coverage),
4. preservation outside that region (`preserves_outside`),
5. equality to an independent reference,

under the axiom gate, bound to `llm.loom` by IR-dump hash, with the standing
caveats printed in every report. Attention, GEMM/MoE and FP8 conversion are
**measured, never proved** — and that is a success state.

Dependency chain:

| ID | Item | Class |
|---|---|---|
| D0 | restore the tree from base + patch (done — the artifact is the patch) | mechanical |
| D1 | Reader: task-pinned launch args + guard-sensitive narrowing (rows 1–2) | days |
| D2 | seeded-inout on the scalar machine (row 3) — **port upstream's `InOut*.lean`**, do not invent | days |
| D2b | `preserves_outside` (finish-line obligation 4, and logically prior to D3 — see `docs/10`) | days |
| D3 | `uniqueWriter` (docs/10 §A) | days |
| D4 | constant-fill spec support (row 4) | ~1 day |
| D5 | structural coverage **and** structural race-freedom (both slots are `decide` today). The race-freedom half has no design yet — front-load it in the first week | **research, 2-week timebox** |
| D6 | raise the capacity profile — only after D5 | mechanical |
| D7 | full-shape certificates, hashes, reports | days |

## 3. Realism verdict

| Lane | 2 weeks | 2 months | 1 quarter |
|---|---|---|---|
| Scalar KV/copy/elementwise | reduced-shape certificates with inout + preservation (D0–D4) — **realistic, tight** | full-shape for the five-kernel family **iff D5 closes** | comfortable, incl. parametric grid and FP8-storage copies |
| Attention kernels | no | no | whole kernel: **no** (2,243 lines, LDS, barriers, symbolic loops; upstream spent ~90 files on a *hand-written* wave64 analogue). Address-helper decomposition: realistic |
| GEMM/MoE twins | no | no | **no at any horizon here** (33,402 lines, WMMA layouts unmodelled). Measure only |
| FP8 numerics | not a goal (policy) | — | — |

The asymmetry that decides everything: D1–D5 are **family-amortised** — one
investment, five certificates. Attention/GEMM would be per-kernel campaigns at the
published ~2 h / 5.5M-token rate *after* building capabilities that do not exist.

## 4. Cheapest credible win

**D0 + D2**: certify the existing reduced `g_ink_slot_to_slot` as a seeded-inout
kernel — the exact specialization that refuses today with
`uninitialized-output: output dst[0] was not written`. It proves, for pinned slots
and the reduced bank, for every input including the bank's initial contents: the
launch succeeds, is race-free, dst equals src, and everything outside dst is
preserved. No machine change, no research; it kills barrier 2. 3–5 days.

## 5. Kill criteria

1. D5: if the `rowMajor_inj` + `evalIndex` bridge cannot close the real store
   arithmetic within **2 weeks**, stop the full-shape lane and degrade to
   reduced-shape + config-level theorems + measurement.
2. Any fix that would touch `Ops α` or the frozen model semantics: change the
   approach (wrapper file), not the machine.
3. Guard narrowing: if soundness needs path-sensitive analysis beyond dominating
   `ult`/`range` guards, refuse those kernels by name after 1 week.
4. Data-dependent page-table addressing: do not start without a bounded-table
   proof method on paper; otherwise `g_dsp_kv_store_paged` stays config-level
   permanently.
5. Attention whole-kernel and WMMA: already killed. Reopening needs a public RDNA4
   fragment-layout spec — never infer layouts empirically into a proof.
6. A target-shape certificate still needing >300 s of `decide` after D5 means D5
   did not close; do not raise the budget to hide it.
7. FP8 conversion proofs: never.

## 6. Deliberately not planned

Attention bodies, WMMA/GEMM, FP8 conversion, `vector.bitcast`, `scalar.sitofp`,
data-dependent page-table addressing. Open external gaps: exact Loom semantics of
`index.scale`/`index.cast`, and any public RDNA4 WMMA fragment-layout specification.

## 9. Proof cost: what the machine actually does, measured

A generated certificate once ran 12+ minutes at 9.4 GB RSS on one core and never finished. The
cause was not the kernel and not the machine model; it was the emitted file materialising the
reference as a single 47,934-character list literal and then closing its obligations with
`decide` over the trace, with `set_option maxHeartbeats 100000000` hiding the cost. Three facts
that follow, all checked rather than assumed:

- **`LEAN_NUM_THREADS` is not a Lean variable.** It appears zero times in both toolchain binaries
  (4.19.0 and 4.36.0). The real knobs are `lean --threads=N` (the elaborator's task pool) and
  Lake's own module scheduler. Lake 5.0.0 has no `-j` flag; it parallelises across modules by
  default. **A single certificate file is effectively one core** — that is the "one 100% thread"
  anyone watching a long verify will see, and more cores will not shorten it.
- **Raising `maxHeartbeats` is a symptom, not a fix.** Upstream's own generators already raise it
  (20M in `certificate.py`, 200M in the collective/MFMA generators), which is why the pattern
  was easy to copy. A certificate that needs more than ~1M is telling you its obligations are
  exhaustive when they should be structural.
- **The structural path exists now.** `LarkIndexEval.slotCopy_exactly_once`,
  `LarkUniqueWriter.UniqueWriter_of_writes_eq_map`, `LarkIndexInj.rowMajorRect_nodup` and
  `LarkPreserve.preserves_outside_seeded` let a generator *cite* a lemma instead of enumerating.
  Until the generator emits those, the enumerated path remains the expensive default.

`scripts/check-proof-cost.sh <Main.lean ...>` gates the class: it fails on a heartbeat ceiling above
1M, on more than 20 bare `decide` proofs, and on a longest line over 20k characters. Run it on any
generated certificate before it is committed.

### What the prototype run actually established

The hung run was not wasted: before it stalled it produced five generations in `tmp/lark/tmp/` and a
prototype generator, now archived as `tools/loom_structural_prototype.py` in the patch. The measured
before/after on the reduced slot-copy task is the number this project needed:

| rendering | lines | bare `decide` | `maxHeartbeats` | result |
|---|---:|---:|---:|---|
| exhaustive (decide over trace) | 2375 | 6 | 1e8 | did not finish in 12 min, 9.4 GB RSS |
| structural (cites the lemmas) | 2221 | 0 | 2e7 | **62 s, 5.7 GB RSS**, axioms `{propext, Quot.sound}` |

So citing the structural lemmas is roughly an order of magnitude cheaper, and the proof is honest —
no `decide` masking the arithmetic. Two costs remain before this can be adopted, both recorded in the
prototype's header: the heartbeat ceiling is still 100x Lean's default, and the reference is still one
47,934-character `spec` literal, which is where the 5.7 GB goes. Emitting `spec` as a function of the
index rather than an enumeration is the next cut.

`scripts/check-proof-cost.sh` fails both generations today, which is correct: they are better than what
came before, not yet good.

## 10. Where the generator actually got to (2026-11-24, measured)

The Loom certificate generator now emits a **decide-free** rendering for the slot-copy shape. That is a
real cost win and it is not a claim win, and the distinction is the whole point of this section.

| rendering | bare `decide` | `maxHeartbeats` | longest line | wall | RSS |
|---|---:|---:|---:|---:|---:|
| exhaustive (before) | 6 | 20,000,000 | 47,934 | >12 min, did not finish | 9.4 GB |
| decide-free (now) | 0 | **610,000** (measured minimum) | 1,991 | **58 s** | 5.4 GB |

What that rendering proves: `htrace_unit`, by `rfl` over the whole launch — Lean evaluates the execution
and compares it with the recorded `traceData`. Mode **computed**, not structural. What it does **not**
prove: `raceFree traceData = true`, and `extract layout final = some (spec …)`. The structural lemmas
(`UniqueWriter`, `slotCopy_exactly_once`, `preserves_outside_seeded`) are inlined in the artifact so a
later rendering can cite them, but nothing in the file derives the two slots from them.

That correction matters because the first version of the report said `race_free` and `segment_equivalence`
were "structural", with no theorem name and a prose explanation. A report that names a lemma it did not
use is worse than a report that names no lemma: it removes the reader's reason to check. The obligations
list now carries four entries — `loom-structural-shape` (structural), `trace_equality` (computed),
`race_free` (skipped, with the precise reason: `UniqueWriter` covers write/write only), and
`segment_equivalence` (skipped: extraction-equality is not proved here).

Next increments, in order: (1) derive `race_free` from the trace plus the structural lemmas — the
write/write half exists, the read/write half does not, so this needs a new lemma before it can be claimed;
(2) prove extraction equals the compact spec; (3) only then does the certificate stop being about a
computed trace.

> Correction (2026-11-27): increment (1) is done. The shipped slot-copy certificate
> (`kernels/slot-copy-reduced/certificates/lark/Main.lean`, WP-063 upgrade) proves
> `race_free := raceFree_of_uniqueWriter_splits …` — the read/write half is killed by the
> `BufferSplit`/`BufferReadOnly` buffer-disjointness mechanism, not by a new write/write lemma.

## 11. Zero-state: measured cost profile and the precise blocker (2026-11-27)

WP-036b's zero-state half was recorded as blocked on (a) "the verifier-tree single writer" and
(b) "a zero-fill reference". Both are resolved, and the record is corrected (backlog line,
`docs/09` §8):

- (a) `Lark/UniqueWriter.lean` (WP-035b) provides the single-writer statement slot. The scratch
  mirror `tmp/wp036b-zero/probe.lean` (`zeroAddr_eval`, `zeroOffset_inj`, `zeroAddr_inj`,
  `zeroState_exactly_once`, `zeroOffset_surjective`) compiles against the current tree and its
  axiom set is ⊆ {propext, Classical.choice, Quot.sound} (`#print axioms`, re-verified 2026-11-27).
- (b) a zero-fill tensor **is** expressible in the reference DSL as a 256-element literal stack:
  `torch.stack([0.0, … ×256], dim=0).reshape(1, 256)`. The pinned verifier's preflight
  `equivalence` check passes for it: `lark verify fixtures/loom/g_dsp_zero_state.raw.loom
  --reference reference.py --task task.json` (grid 1, block 256, warp 32, fuel ⟨4,2,2,2⟩)
  reaches Lean elaboration — report `status: unproved`, 256 accesses — instead of refusing
  `equivalence` (run dir `tmp/wp036b-zero/run1/out/`). Only the `src * 0.0` / `src - src`
  forms are refused, as the memo already recorded: their spec nodes differ from the kernel's
  literal store, while the literal stack matches the machine's `lit 0 1` value at every cell.

The real blocker is the rendering path in the pinned generator, and its cost is now measured,
not estimated. All numbers are wall time on this box, one core, pinned toolchain, `timeout 300`,
from the generated certificate above (scratch variants `V1.lean`…`V3_struct.lean`):

| component (zero-state, 256 accesses, fuel ⟨4,2,2,2⟩) | wall |
|---|---:|
| inlined model + data + segmentation theorems (baseline) | 1.7 s |
| `htrace_unit` — `rfl` over the full launch, `.trace` projection only | 16.5 s |
| structural witnesses — `decide` of `UniqueWriter` / `BufferSplit 0` / `BufferReadOnly 0` plus the `raceFree_of_uniqueWriter_splits` citation (18.9 s **including** elaboration of the imported model, which the real certificate inlines at the 1.7 s baseline) | ≈ few s |
| `decide` over `raceFree` at the 256-access trace (default rendering) | ≈45 s |
| rendered `race_free` — `refine ⟨finalState …, rfl, ?_⟩` full-state equality + htrace `rfl` + `decide` | 200 s |
| full default rendering | **>300 s — measured timeout, no certificate issued** |

Two things the profile shows. First, the timeout is **not** the `decide`: the 65,536-pair
`raceFree` decide costs ≈45 s. The dominant cost is the full-state equality `rfl` the rendered
proof emits — `Option (State α)` equality forces the functional state fields (`memory`, `pc`,
`epochs`) to reduce over all 256 threads, and the `getD`-based `finalState` forces a second
full reduction. The structural rendering emits no such equality: its only full-launch cost is
the `.trace` projection `rfl` (16.5 s). Second, the structural race path closes with the
existing tree lemma — no new lemma: `UniqueWriter` holds by a single-pass Nodup over the 256
written locations, `BufferSplit 0` holds because every write lands in buffer 0, and
`BufferReadOnly 0` is vacuous (the trace has no reads). `tmp/wp036b-zero/run1/V3_struct.lean`
is the working tail (witnesses + citation, `race_free` proved, 18.9 s with imports).

So the structural zero-state certificate is estimated at **≈30–40 s total** — inside the 300 s
rule, and far inside kill criterion 6's decide budget (every individual `decide` is a few
seconds). Kill criterion 1 stands (2-week window from `IndexEval`, 2026-11-24, closes
**2026-12-08**). What unblocks WP-036b is a verifier-tree edit, which this lane's boundary does
not permit: (1) a constant-fill shape branch in `tmp/lark/lark_kernels/certificate.py` — shape
detection (single buffer, all-write trace, constant store value) plus emission of the tail
above, modelled on the seeded slot-copy branch; (2) `probe.lean`'s five lemmas registered in
`tmp/lark/lean/Lark/` and in the axiom audit. Estimate: **0.5–1 day**, inside the window.
As with the slot-copy precedent, the first rendering claims `race_freedom` + coverage
(exactly-once = `UniqueWriter`'s at-most-once plus the surjective half of `zeroOffset`) +
bounds; `extract = spec` (the value half — "the cell holds 0.0") is the next increment, in the
order of §10.

> Correction (2026-11-28): the two verifier-tree edits landed and the zero-state certificate is
> in. (1) `Lark/ZeroState.lean` registers the five lemmas (plus `writers_reverse` /
> `nodup_reverse` the tail needs), axioms ⊆ {propext, Classical.choice, Quot.sound};
> (2) `loom_structural.py` gained `zero_state_shape` (narrow detection: single output buffer,
> all-write trace, one literal store at `add (mul bid (const cols)) tid` then halt, pinned
> launch) and `render_zero_state`, dispatched from `certificate.py` before the seeded
> slot-copy branch. The certificate for `kernels/g_dsp_zero_state` (demo shape: 1x256 state,
> grid 1, block 256, wave 32) is **verified in 18.6 s wall, single attempt, `timeout 300`** —
> inside the 300 s rule and the ≈30–40 s estimate above. Axiom audit (`#print axioms`, in the
> certificate's own log): `htrace_unit` and `bounds_in_allocation` depend on no axioms;
> `coverage_exactly_once` and `race_free` on {propext, Classical.choice, Quot.sound}.
> The value half (`extract = spec`) remains the next increment, as planned; the package
> records it under `preserves_outside` as `not_attempted`.
>
> Correction (2026-11-28, value half landed): the value half is in, per the design in
> `docs/35` (fill invariant over `consecFrom`, level by level, no fuel induction, no
> direct-evaluation route). `Lark/ZeroStateValue.lean` registers the lemmas (lane → warp →
> block → grid, plus `extract_fill`), axioms ⊆ {propext, Quot.sound}; `render_zero_state`
> now emits the value theorem (`zeroState_runFill` → `Option.getD` → `extract_fill`, every
> premise `decide`/`simp`/`rfl`) and the spec as `List.replicate size (ops.literal n d)`.
> The regenerated certificate for `kernels/g_dsp_zero_state` is **verified in 18.3 s wall,
> single attempt** — the value theorem adds ≈0 s, exactly as `docs/35` predicted: the cost
> stays dominated by `htrace_unit`. Axiom audit: `value_matches_spec` on {propext,
> Quot.sound}. The manifest claim flips to `proved_concrete` (`preserves_outside` stays
> `not_attempted`, out of scope for the value half); the pinned patch regenerates to 37
> files and re-verifies from a pristine base (`scripts/verify-patch.sh`).
>
> Correction (2026-11-28, preserves_outside closed): the last open
> obligation is in. `LarkPreserve.untouched_of_writers` (untouched follows
> from the writer list alone - reads play no part) plus the new
> `LarkZeroStatePreserve.zeroLoc_seededCell` (a `zeroLoc` cell within the
> buffer size is a `seededCell` of the one-buffer layout) let
> `render_zero_state` emit `LarkCertificate.preserves_outside_unit`: the
> general `LarkPreserve.preserves_outside` chain, discharged from the
> structural writer characterisation, no fill-state characterisation.
> Axioms: {propext, Quot.sound}, no sorryAx. The regenerated certificate is
> **verified in 21.1 s wall, single attempt** (the cost stays dominated by
> `htrace_unit`); the manifest claim flips to `proved_concrete`, the
> challenge file gains the sixth twin (`Challenge.lean`, exact `#check`
> type), and the CPU gate's comparator matches 6/6. The zero-state package
> is now the only fully certified package with no open obligation.
