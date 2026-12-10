---
status: historical
owner: proofs
---

# 10 — Design: the three Lean additions (uniqueWriter, preserves_outside, structural coverage)

**Produced by:** `qwen-architect` (Qwen3.6-27B on [llm-host], 4 slots), 2026-11-24.
**Status:** design for review, not implemented. Nothing here has been compiled.

**Parent-agent verification of the load-bearing claims** (each checked against the
source, because a design that cites the wrong lines is worth nothing):

| Claim in the design | Verified |
|---|---|
| `raceFree` is O(n²) — `trace.all` inside `trace.all` | yes, `lean/Lark/Model.lean:333-334` |
| `Access` carries no stored value, so memory cannot be rebuilt from the trace | yes, `Model.lean:106-111` (`thread/location/write/epoch` only) |
| The trace is reverse-chronological (`record` prepends) | yes, `Model.lean:191-192` (`⟨…⟩ :: s.trace`) |
| The generic certificate has exactly three proof slots, so new statements need a new profile generator | yes, `lark_kernels/certificate.py:21-30` |
| Certificates pin the model bytes and refuse a different model | yes, `certificate.py:420`, `:562-563` |
| The Reader computes tight per-index intervals and discards them | yes, `lark_kernels/loom.py` returns `Translation(entry, tokens, trailing, code, [])` |

**Order recommended by the design:** `preserves_outside` → `uniqueWriter` →
structural coverage. The reasoning that matters: `Correct` gives "every output cell
is written at least once" only via a preservation argument, so B is a logical
prerequisite of A's exactly-once claim, not an independent nicety.

The full design follows verbatim.

---

## A. `uniqueWriter`

New file `tmp/lark/lean/Lark/UniqueWriter.lean`, namespace `LarkOwnership`, imports
`Lark.Model` only.

```lean
def writeCount (trace : List Access) (l : Location) : Nat :=
  trace.count (fun a => a.write && sameLocation a.location l)

def uniqueWriter (trace : List Access) : Bool :=
  trace.all (fun a => !a.write || writeCount trace a.location ≤ 1)

def uniqueWriterEvents (trace : List Access) : Prop :=
  ∀ a b, a ∈ trace → b ∈ trace → a.write → b.write →
    a.location = b.location → a = b

theorem uniqueWriter_of_events (trace : List Access)
    (h : uniqueWriterEvents trace) : uniqueWriter trace = true

theorem uniqueWriterEvents_of_ownership (trace : List Access)
    (L : Nat → Nat → Location) (owner : Nat → Nat → Nat)
    (hown : ∀ a ∈ trace, a.write → ∃ r c, a.location = L r c ∧ owner r c = a.thread)
    (hsame : ∀ r c r' c', L r c = L r' c' → owner r c = owner r' c')
    (honce : ∀ a b, a ∈ trace → b ∈ trace → a.write → b.write →
        a.thread = b.thread → a.location = b.location → a = b) :
    uniqueWriterEvents trace
```

Proof: unfold + a `sameLocation`↔equality correspondence lemma; then two cases. Same
thread → `honce` (each lane executes each store site 0 or 1 times; v0 Loom is
straight-line, `scf.if` only branches). Different threads → `hown` gives
`a.thread = owner r c`, `hsame` forces `owner r c = owner r' c'`, contradiction.
`hsame` is closed over the *address function* (`rowMajor_inj`, deliverable C), so
proof size is O(store sites), not O(accesses).

Front-end needs: per store site, the index decomposition (already built by
`fold_indices`), tight per-dimension intervals (computed and discarded today), the
enclosing guard, and a concrete duplicate-write preflight. Refusals:
`loom-duplicate-write`, `loom-coverage-form`, existing `loom-symbolic-launch`.

Cannot prove: lowering correctness, phase→interleaving reduction, or anything about
*values*. Composition: `Correct` ⇒ every output cell written ≥1 (needs B);
`uniqueWriter` ⇒ ≤1; together exactly once. `KvConfig.access_cover_exactly_once`
stays the config-level twin; the front end's per-field fact table is the join point.

Effort: 3–5 days.

## B. `preserves_outside`

New file `tmp/lark/lean/Lark/Preserve.lean`, namespace `LarkPreserve`.

```lean
def Unwritten (init s : State α) (l : Location) : Prop :=
  (∀ a ∈ s.trace, ¬(a.write ∧ a.location = l)) → s.memory l = init.memory l

theorem unwritten_initial (init : State α) (l : Location) : Unwritten init init l

theorem execute_unwritten (ops : Ops α) (layout : Layout) (g : Geometry) (t : Nat)
    (i : Instr) (init s s' : State α) (l : Location)
    (h : execute ops layout g t i s = some s') :
    Unwritten init s l → Unwritten init s' l

-- and runLane_unwritten / runWarp_unwritten / runBlock_unwritten / runGrid_unwritten

theorem preserves_outside (ops : Ops α) (layout : Layout) (g : Geometry) (f : Fuel)
    (p : List Instr) (init final : State α) (l : Location)
    (h : runLaunch ops layout g f p init = some final)
    (hn : ¬∃ a ∈ final.trace, a.write ∧ a.location = l) :
    final.memory l = init.memory l

theorem initial_outside_value (layout input outside) (l) (h : l is not an input cell) :
    (initial layout input outside).memory l = outside l

theorem correct_writes_every_output_cell (h : Correct ops layout g f p spec) ... :
    ∃ a ∈ final.trace, a.write ∧ a.location = l
```

Induction is over the *execution fold*, not the trace list — the trace cannot
reconstruct memory (verified above). One-step unfolding of `runLane` is the
technique already used in-tree (`Pointwise.lean:75-84`), and
`List.foldlM_cons`/`_nil` (Std) handle the warp/block/grid folds, with `resume`
provably memory-stable.

Front-end needs: nothing for the generic family; for a per-kernel claim, the written
set (same data as A). Refusals: none new. Cannot prove: values of written cells.

Effort: 2–4 days. **This is the cheapest real win and unblocks barrier 2.**

## C. Structural coverage

New file `tmp/lark/lean/Lark/IndexInj.lean`, namespace `LarkIndexInj`.

```lean
def rowMajor (dims is : List Nat) : Nat :=
  List.foldl (fun n (k, d) => n * d + k) (is.headD) (List.zip is.tail dims)

theorem rowMajor_inj (dims is is' : List Nat)
    (h : rowMajor dims is = rowMajor dims is')
    (hin  : inRange dims is) (hin' : inRange dims is') : is = is'

theorem rowMajor_exactly_once (dims : List Nat) (total : Nat)
    (htotal : total = prod dims...) :
    ∀ k, k < total ↔ ∃! is, inRange dims is ∧ rowMajor dims is = k

theorem evalIndex_rowMajor (g : Geometry) (t : Nat) (s : State α) ... :
    evalIndex g t s (rowMajorTerm dims terms) = some (rowMajor dims is)
```

Per store site the generator emits `site_s_inj` and `site_s_coverage`, closed from
the pure-Nat core plus the emitted intervals. The pure-Nat core is a direct
generalisation of `WaveTheorem/Core/Layout.lean` `cover_exactly_once` and upstream's
`VectorStride.reconstruct`/`coverage`, so it can start immediately and independent
of the rest.

Does upstream's fold support a 4.19/`Std`-only induction? Yes, in the form the tree
actually uses (one-equation unfolding + explicit `Nat` induction + `List.foldlM`
lemmas); the auto-generated fuel recursors are never used in-tree and the design
does not depend on them. The barrier-resumption branch is unreachable for v0 Loom
because the Reader never emits a `barrier` node.

Refusals: `loom-coverage-form` (address not the row-major form, or an interval too
loose to close the side conditions), existing `loom-symbolic-launch`, and a future
`loom-loop-form`.

Effort: 5–10 days (pure-Nat core 2, evalIndex bridge 1, front-end emission 2–3,
first full-shape certificate 2–4 with a research tail).

## Incidental findings worth acting on

1. `raceFree` itself is `decide`-closed in the current profile, so **fixing only
   the coverage slot does not make full-shape certificates affordable** — the loom
   profile must also swap `race_free` to the structural `Owned` invariant.
2. `Access` carries no stored value; any "last writer" or preservation argument
   must thread `State`. Extending the access type would be a model change.
3. The trace is reverse-chronological; "last write to `l`" is a head search.
4. The Reader computes tight intervals and throws them away — and the obvious fix
   (extend `Translation`) would break `lark check` for every existing certificate
   because `translation.json` is compared byte-for-byte. Emit them via a new
   `Reader` method instead.
5. Task fuel `[128,16,16,16]` vs the composition libraries' `⟨lane,1,1,1⟩` is
   harmless for barrier-free programs but should be pinned explicitly rather than
   relied on.
6. `LarkNonlinear` is a parallel machine, not a layer — f16 Loom kernels need a
   mechanical re-derivation (+1–2 days), out of v0 scope.

## Gaps the design could not close from code alone

Auto-generated fuel recursor forms in 4.19 (avoided, verify in 30 min at
implementation start); nothing was compile-checked (no Lean run in that session);
and the full `g_ink_slot_to_slot` store arithmetic was not read — it determines the
side conditions of the first real `site_s_inj`.
