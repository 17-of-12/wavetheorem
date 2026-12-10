---
status: historical
owner: proofs
---

# 07 — LARK port memo (adoption decision, with evidence)

**Question this answers:** can we reuse the upstream verified-kernel project
(`harsh-nod/lark`, MIT) instead of writing a verifier from scratch, and what
exactly did we get working?

**Answer:** yes — additive reuse, not a fork. It is running on this box now, with
a new input language (Loom IR) and a green certificate. The patch is 848 added
lines and is submittable upstream as-is.

---

## 1. Verified before any design work

| Claim | Evidence |
|---|---|
| Upstream runs CPU-only here | `lark verify examples/vector_add/...` → `VERIFIED` in **2.7 s** |
| Certificate re-checks | `lark check` → `VERIFIED: source binding, model, proofs, and axiom audit rechecked` |
| It already runs **wave32** | `report.json` geometry `"warp": 32` (Loom/RDNA4 default is 32; upstream's *AMD* campaign work is wave64/CDNA, but the machine takes warp as data) |
| Axiom set matches ours exactly | upstream `race_free` depends on **no** axioms; the rest on `propext, Quot.sound`; their `certificate.py` gates on the same set ours does (`propext, Classical.choice, Quot.sound`) |
| Dual toolchains coexist | upstream pinned to Lean `v4.19.0`; our repo `v4.36.0`; elan dispatches per directory |
| The machine is small | `lean/Lark/Model.lean` = 379 lines, `import Std` only, arithmetic abstract via `Ops α` |

## 2. What was built (this session)

New input language `language: "loom"` for the pinned verifier:

| File | Lines | Purpose |
|---|---|---|
| `lark_kernels/loom.py` | 648 | fail-closed Reader for Loom text IR → the existing machine IR |
| `lark_kernels/ir.py`, `frontend.py`, `certificate.py` | +16 net | accept `loom`, warp default 32, dispatch, source-filename branch |
| `examples/loom_zero_state/` | 3 files | end-to-end example at reduced shape |
| `tests/test_loom.py` | 133 | 11 tests: 1 positive certificate + 10 refusals |

Patch: `[project-home]/third_party/lark-patch/lark-loom-v0.patch`
(930 lines), base commit in `third_party/lark-patch/BASE_COMMIT`
(`0911ad6ec09aea6bc9dd37ae4526165a531e62c1`). Working tree:
`[project-home]/tmp/lark` (4 GB checkout; the patch is the
artifact, not the tree).

**Status of the example:** `lark verify` → `VERIFIED` (3.4 s), `lark check` →
rechecked, `report.json` shows `"warp": 32`, `source_readback: true`, axioms ⊆
`{propext, Quot.sound}`. Tests: **11/11 pass**; upstream's `tests/test_lark.py`
(22 tests) unchanged and passing.

## 3. The bug that had to be fixed, and why it matters

The first implementation modelled Loom's `range(%v, lo, hi)` as half-open.
Loom's own documentation says otherwise:

```
[user-home]/build/hrx-system/loom/docs/src/guide/facts-and-specialization.md:88
"range(%value, lo, hi) is inclusive."
```

and Loom's decision predicate evaluates it as `lo ≤ v ≤ hi`
(`src/loom/decision/predicate.c`). Consequences of the wrong reading: the real
256-lane `g_dsp_zero_state` kernel was refused with a fabricated "contract 0..255
is violated by range 0..256" error, and the implementing agent concluded — wrongly
— that the Loom export had an off-by-one bug. It did not.

The fix is two sites (`index_assume`, `grid_pin`): a source `range` upper bound
maps to the model's exclusive `hi + 1`. `lt` stays half-open. Reviewed and
independently confirmed against Loom's C evaluator; documented in the patch
comments so the next reader does not repeat it.

**Lesson worth carrying:** an agent with correct-looking evidence and a wrong
axiom produces a confident, wrong diagnosis. The daemon for that is source-quoting,
which is why the patch cites the doc path and line.

## 4. What the upstream machine gives us, mapped to our obligations

| Our obligation | Upstream mechanism | Status |
|---|---|---|
| address bounds inside an allocation | `location` returns `none` on OOB; `Correct` requires the launch to succeed for every input | usable now |
| race freedom under the modelled schedule | `ordered` / `conflict` / `raceFree` exported as a certificate theorem | usable now (with the phase-reduction caveat) |
| exact-once output ownership | **not** a named predicate upstream (ordered duplicate writes are race-free) | new predicate + statement slot needed |
| preservation outside the written region | `Correct` quantifies `outside`; pointwise memory update | expressible, needs a named lemma |
| equality to an independent reference | `spec`/`segment_equivalence`/`kernel_eq_spec` | usable, but the reference DSL is static (no data-dependent gather) |

## 5. Honest gaps (do not paper over these)

0. **The wall, named precisely.** Three barriers stand between us and a
   certificate on a *real* kernel, in the order they fire:

   | # | Barrier | Exact message / limit | Sound way past it |
   |---|---|---|---|
   | 1 | bounded profile capacity | `capacity: bounded certificate profile: <=256 threads, <=4096 cells/buffer` | raise the profile limit **with** new refusal fixtures, or certify a reduced tile (what we do today) |
   | 2 | single-role buffers | `uninitialized-output: output dst[0] was not written` — the model requires every output cell written exactly once, so partial or in-place writes are inexpressible | extend the task model with scratch/inout roles + a preserve-semantics statement |
   | 3 | `decide`-over-trace proof cost | measured 12 accesses → 2.7 s, 16 → 3.4 s, 512 → > 300 s budget | a structural/inductive coverage proof instead of enumeration |

   Barrier 1 was hit on the real `g_ink_slot_to_slot` at 3×256; barrier 2 on the
   reduced but faithful specialization (it writes slot `ds` only). Barrier 3 is
   what makes full-shape kernels unaffordable even after 1 and 2 are solved.
   None of these were guessed; each has a verbatim refusal in the test run.

1. **Vector accesses — SOLVED (WP-034).** `vector<NxT>` load/store now lower to
   N scalar accesses when the lowering is *proved* from the parsed terms:
   scalar element type, innermost index a plain constant whose run fits the
   dimension, and element 0's offset provably a multiple of the vector width.
   Four named refusals guard the rest: `loom-vector-elem`, `loom-vector-stride`,
   `loom-vector-align`, `loom-launch-arg`. The frozen Lean machine needed **no
   change** — its `.div`/`.mod` index model already covers 3D launch flattening.
2b. **In-branch index narrowing.** The Reader's interval discipline is
   path-independent, so Loom's common pattern of narrowing an index inside a
   mask (`index.assume` on a value already bounded by the guard) is refused as
   `loom-symbolic-launch`. Sound and fail-closed, but it means real kernels need
   a mask-only workaround or a guard-sensitive interval analysis. Documented in
   the reduced example's header.

2. **Constant-fill references.** `g_dsp_zero_state` writes zeros. The reference
   DSL cannot express a constant-filled tensor, so the working example is the
   sanctioned shape-identical **copy** variant. A verified copy is a real result;
   a faked zero-fill would not be.
3. **Proof cost grows with access count.** Measured: 12 accesses → 2.7 s,
   16 → 3.4 s, 512 → beyond a 300 s budget (the pinned `decide`-based slots).
   The real 256-lane kernel is ~512 accesses. Certification at full shape needs
   either a larger decision budget or a structural (inductive) proof — that is a
   real research increment, not a flag.
4. **Scheduling model.** Upstream's race freedom is over a specific phase-fold
   trace; transfer to arbitrary GPU interleavings is declared external metatheory
   in their own `docs/trust.md`. Every report must repeat that caveat.
5. **FP8.** Out of scope by policy. Structural claims only; conversion is
   measured, never proved.

## 6. Where this leaves the two stacks

```
our repo (Lean 4.36.0, no Mathlib, build-time axiom audit, 27 declarations)
  └─ candidate funnel: compiled legality over parameterised configs (µs)
     rules-as-values + certificate replay (ms)

pinned upstream (Lean 4.19.0, per-directory toolchain)
  └─ per-frozen-kernel execution certificate: bounds, races, ownership,
     preservation, reference equality (seconds at small shapes)
     joined to our KIR by the IR-dump hash
```

They are complementary, not duplicates: ours filters thousands of candidates
cheaply, theirs certifies one frozen kernel deeply. The interchange is a hash of
the IR dump (`loom-compile --dump-ir-after-all --dump-ir-format=jsonl`), which we
already capture as `binding: compiler_derived` in `schemas/kir.schema.json`.

## 7. Next three things, in order

1. **Task model: scratch/inout roles + preserve semantics** (barrier 2). This is
   now the cheapest real win: it makes the actual KV copy/store shapes
   expressible instead of forcing a fully-covered rewrite.
2. **`uniqueWriter` + `preserves_outside` statement slots** → the two obligations
   upstream does not name, exported with the same axiom gate.
3. **Structural proof for coverage instead of `decide`-over-trace** (barrier 3) →
   makes full-shape kernels affordable. If it does not close quickly, the claim
   degrades honestly to config-level (`KvConfig` theorems) plus measurement.

Revised estimate for a real-kernel certificate: barrier 2 is ~1 day, barrier 3 is
research (days to weeks, uncertain), barrier 1 is a policy change with fixtures.
**Two of the three are not blocked on the GPU at all.**

## 8. If we submit upstream

The patch is a clean addition: one new Reader module (884 lines), three small
dispatch hunks, one example, one test file plus its fixtures, nothing under
`lean/` touched, no reformatting. Two things to call out in the PR description
because they are policy, not mechanics: (a) Loom's `range` is inclusive — the
comment in `loom.py` cites the doc line; (b) the scalar-only restriction is
deliberate and refuses vectors by name.

**Artifact status, corrected 2026-11-24.** An earlier version of this section
claimed the patch was submittable as-is. It was not: the committed patch carried
only the three plumbing files (62 lines) because it was regenerated with a diff
that omitted untracked new files, so it contained no Reader at all. The artifact
was rebuilt from a verified checkout and re-proved from a pristine `BASE_COMMIT`
clone: apply → 16 loom tests pass, 22 upstream tests pass, the example certifies
and rechecks with axiom set `{propext, Quot.sound}`. It is now 17 files / 1553
lines, ships its own fixtures, resolves them relatively, and
`scripts/cpu-only-check.sh` fails if any of those pieces goes missing again.
`third_party/lark-patch/APPLY.md` holds the recipe and the two hazards.
