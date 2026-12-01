# 09 — Loom Reader spec (v0) for the pinned LARK implementation

**Owner of this task:** the `implement` subagent. **Reviewer:** `qwen-reviewer`.
**Status:** spec written 2026-11-24 after the parent agent verified the pipeline
end-to-end on this box (see §1). Do not redesign; implement, or refuse with a
reason.

---

## 1. Verified starting state (do not re-verify from scratch, but do confirm with commands)

| Fact | How it was verified |
|---|---|
| The upstream verifier runs on this CPU-only box | `lark verify examples/vector_add/... --output tmp/cert-vector-add` → `VERIFIED` in **2.7 s** |
| Its certificate re-checks | `lark check tmp/cert-vector-add` → `VERIFIED: source binding, model, proofs, and axiom audit rechecked` |
| It already runs **wave32** | `report.json` task geometry shows `"warp": 32`; axioms are `propext, Quot.sound` (`race_free` depends on none) |
| Dual toolchains coexist | upstream is pinned to Lean `v4.19.0` (`tmp/lark/lean-toolchain`); our repo is `v4.36.0`. Both installed via elan |
| Working checkout | `[project-home]/projects/lean-kernel/tmp/lark` (git, pinned commit `0911ad6`) |
| Python env | `[project-home]/projects/lean-kernel/tmp/venv-lark/bin/lark` (editable install of that checkout) |

Real Loom kernels already extracted as fixtures:
`[project-home]/projects/lean-kernel/fixtures/loom/`
- `g_dsp_zero_state.raw.loom` — **17 lines, purely scalar**, masked store. First target.
- `g_ink_slot_to_slot.raw.loom` — 29 lines, uses `vector<4xf32>` → **refusal** in v0.
- `g_ink_slot_to_buf-and-add.raw.loom`, `g_kv_offset.raw.loom` — more shapes, later.

---

## 2. Objective

Add a third input language to the pinned verifier: `language: "loom"`, so a Loom
kernel (text IR, as emitted in `/opt/loom/Inkling-2-Mini-fp8kv/program/*.loom`)
can be translated into the existing machine IR, preflighted, and certified by the
existing Lean proof path.

**Non-goal:** do not extend the Lean machine, do not add FP8 arithmetic, do not
touch `lean/Lark/Model.lean`, do not alter the CUDA/HIP/PTX readers.

## 3. The Loom subset supported in v0 (fail closed on everything else)

A kernel is:

```
kernel.def export("<sym>") @<sym>(%arg: index) {
  %c1 = index.constant 1 : index
  %c256 = index.constant 256 : index
  kernel.launch.config workgroups(<x>, <y>, <z>) workgroup_size(<x>, <y>, <z>) : index
} launch(%arg_arg: index, %buf: buffer, ...) {
  ... statements ...
  kernel.return
}
```

Supported in v0 — nothing else:

| Loom construct | Meaning | Mapping |
|---|---|---|
| `index.constant N : index` / `: offset` | constant | `Index.const N` (offset = byte offset, keep as integer) |
| `index.assume %v [range(%v, LO, HI)] : index` | range bound | contract precondition `LO ≤ v < HI` |
| `index.assume %v [lt(%v, HI)] : index` | upper bound | precondition `v < HI` |
| `index.add / sub / mul / div` | integer arithmetic | `Index` add/sub/mul/div |
| `index.cmp ult, a, b : index` | comparison | comparison node |
| `index.cast %v : i64 to offset` | widening | refuse in v0 unless both sides are Nat-width |
| `kernel.workgroup.id<x\|y\|z>` | workgroup id | `bid` (flat: `x + y*GNX + z*GNX*GNY`, refuse if y/z used in v0) |
| `kernel.workitem.id<x\|y\|z>` | work-item id | `tid` (refuse if y/z used in v0) |
| `scalar.constant 0.0 : f32` | scalar literal | `Ops.literal`-driven constant |
| `buffer.view %b[%off] : buffer -> view<[d1]x[d2]x...xT>` | typed view | buffer + shape; **dims must be constant in v0** (`%blocks` is symbolically bound by `index.assume`; accept only if it is an `assume`-bound argument, else refuse) |
| `view.store %s, %v[i1, i2, ...] : T, view<...>` | scalar store | store statement, address = row-major flattening |
| `view.load %v[i1, i2, ...] : view<...> -> T` | scalar load | load statement |
| `scf.if %cond { ... }` | masked region | if statement; **no `else` in v0** (refuse) |
| `kernel.return` | halt | halt |

**Refusal codes (each needs a test):**
`loom-vector` (any `vector<NxT>` type), `loom-else`, `loom-symbolic-launch`
(non-constant launch config), `loom-yz` (y/z workgroup or workitem id),
`loom-op` (unknown operation), `loom-field` (malformed/extra/missing field),
`loom-buffer` (buffer not declared in task.json), `loom-entry` (entry mismatch),
`loom-dtype` (dtype outside what the task declares), `loom-mutable` (a name in
the task's `mutable` list that is not a declared output buffer; the list is
also refused on non-loom tasks and for duplicate names).

A kernel containing **any** unsupported construct must fail the whole translation.
Never drop an op, never approximate one.

## 4. Geometry mapping

- `block` = product of `workgroup_size(x,y,z)` (integer constants required).
- `grid` = product of `workgroups(...)`, which in the fixtures is symbolic
  (`%tokens`, `%blocks`). v0 rule: require the task's `grid` to be given
  explicitly in `task.json` and refuse if the launch config disagrees; a symbolic
  grid that the task does not pin is `loom-symbolic-launch`.
- `warp` = 32 for Loom (RDNA4 wave32). Do not accept a different default.
- `fuel` = from task.json as today.

## 5. Files to create / modify (all under `[project-home]/projects/lean-kernel/tmp/lark`)

**New**
- `lark_kernels/loom.py` — the Reader. Mirror the shape of `lark_kernels/ptx.py`
  (`Reader(source, task).read() -> Translation`) and store the raw source lines so
  the existing `readback()` byte-compare in `frontend.py` keeps working.
- `examples/loom_zero_state/kernel.loom`, `task.json`, `reference.py`
- `tests/test_loom.py` — unittest, same style as `tests/test_lark.py`.

**Modify (minimal hunks; the diff becomes the upstream patch)**
- `lark_kernels/ir.py` — accept `language == "loom"`; warp default 32 for loom.
- `lark_kernels/frontend.py` — dispatch `loom` to `loom.Reader` next to the
  `ptx` branch.
- `lark_kernels/certificate.py` — if and only if it hard-codes `kernel.cu` or
  `kernel.ptx` as the source filename, add the loom branch so `check()`'s file
  set is consistent.

Do **not** modify: `lean/Lark/*`, `machine.py`, `spec.py` unless the run below
fails for a reason you can show in a log (if so, stop and report instead).

## 6. Tests (all CPU-only, must run in under ~5 minutes total)

1. **Positive:** `lark verify examples/loom_zero_state/kernel.loom --reference examples/loom_zero_state/reference.py --task examples/loom_zero_state/task.json --output tmp/cert-loom-zero` → `VERIFIED`; then `lark check tmp/cert-loom-zero` → rechecked. Report `task.warp` must be 32.
2. **Refusal `loom-vector`:** translate `fixtures/loom/g_ink_slot_to_slot.raw.loom` (needs a `task.json`) → refusal, and **no output directory created**.
3. **Refusal `loom-else`:** fixture with an `else` block.
4. **Refusal `loom-symbolic-launch`:** launch config with a symbolic workgroup count and no pinned grid.
5. **Refusal `loom-op`:** one unknown op (e.g. `vector.fma`).
6. **Refusal `loom-field`:** record with a missing field, and one with an extra field.
7. **Refusal `loom-buffer`:** store to a buffer not in `task.json`.
8. **Refusal `loom-entry`:** entry name mismatch.
9. **Readback integrity:** a source with a trailing-newline difference must be refused by the existing readback compare (proves the Reader stores raw bytes).
10. **Regression:** `tests/test_lark.py` still passes unchanged.

## 7. Acceptance criteria (the parent agent will verify these, not you)

- [ ] Criterion 1 above passes on this box, with the certificate directory
      containing `report.json` whose `axiom_audit` is a subset of
      `{propext, Classical.choice, Quot.sound}` and whose task geometry shows `warp: 32`.
- [ ] Refusal scenarios 2–9 each fail with the named code and create no
      certificate directory.
- [ ] `git -C [project-home]/projects/lean-kernel/tmp/lark diff --stat` touches only
      the files listed in §5.
- [ ] No `sorry`, no `native_decide`, no edits under `lean/`.
- [ ] `tests/test_lark.py` unchanged and passing.

## 8. If the reference cannot be expressed

`g_dsp_zero_state` writes a constant zero into every cell. If the reference
formalization cannot express a constant-filled tensor, do **not** fake it:
fall back to a shape-identical scalar **copy** variant in your example directory
(output = input permutation) so the Reader is still exercised end to end, and
report the gap as a finding. A verified copy is a real result; a faked zero-fill
is not.

## 9. Reporting

Report: files changed (`git diff --stat`), the command lines you ran, the tail of
each run's output, the refusal codes you observed, and anything you had to refuse
to model. Do not claim a scenario passes without its command output pasted.

## 10. Mutable buffers (seeded in-place outputs)

A loom task may declare which output buffers arrive initialized with an
optional `mutable` list of output buffer names in `task.json`. This is the
Loom-side counterpart of the upstream NVIDIA profiles' seeded in-out interface
(`LarkModelInOut*`, see `lean/Lark/InOutModel.lean` and
`lean/Lark/InOutModelScalar.lean`): a kernel that writes only part of a
declared buffer certifies instead of refusing `uninitialized-output`.

- **Machine seeding:** in preflight, the cells of every buffer named in
  `mutable` start from the reference input (`input b i`) instead of outside
  memory, exactly mirroring `LarkModelInOut.initial layout mutableBuffers
  input outside`. Undeclared partial writes keep refusing with
  `uninitialized-output`.
- **Reference:** the reference function's arguments are the input buffers
  followed by the mutable output buffers, in task order; the reference reads
  the initial contents of a mutable buffer where the kernel does not write it.
- **Emission:** a loom certificate with a non-empty `mutable` list emits the
  seeded interface instead of the plain one, mirroring
  `native_rope_certificate.py` line for line: a
  `def mutableBuffers : List Nat := [...]`, an `interface_data` theorem for
  `LarkModelInOut.Valid layout mutableBuffers`, `segment_equivalence` stated
  for every input/outside over the seeded initial state, `kernel_eq_spec`
  proved as `LarkModelInOutScalar.Correct ops layout mutableBuffers geometry
  fuel program (spec ops)` (carrying `interface_data` as its `valid` field),
  and `kernel_eq_spec_pre` typed with `LarkModelInOut.StdPre layout
  mutableBuffers input s` via `LarkModelInOutScalar.correct_from_pre`. An
  empty `mutable` list keeps the historical byte-for-byte emission.
- **Report:** `report.json` gains `seeded_inout` (true when the certificate
  was proven on the seeded machine) and `mutable_buffers`, plus a trusted
  assumption that declared mutable output buffers are host-initialized and
  unwritten cells retain that initialization. `lark check` re-verifies both
  fields against the task and the stored status.

---

## 11. Extended acceptance surface (2026-11-25)

The v0 surface in §3 was binding-refusing every real kernel in the queue
before examining a single op (`g_ink_attention_flash2_ts2_rdna4`, 64,430
bytes: 15 launch arguments, layout-parameterised views, symbolic launch
config). The following extensions were added to the pinned implementation in
`[project-home]/projects/lean-kernel/tmp/lark`, each fail-closed as before; §3
stays the baseline, this section extends it.

### 11.1 `i32` scalar launch arguments (2026-11-25)

- A launch argument of type `i32` binds as an **abstract scalar value**
  (value unknown until pinned or constant). Any use in an index, address,
  operand, `index.assume` operand, or condition position is refused by name
  with `loom-scalar-as-index`. Storing the launch argument's value is refused
  with `loom-symbolic` (the value is not nameable in the machine).
- `scalar.constant N : i32` binds the integer literal; `scalar.constant
  true|false : i1` binds the boolean.
- `index.cast %src : i32 to index` binds only a **constant** i32 (a launched
  or loaded i32 is refused by name with `loom-symbolic` — v0 indices are
  structural: constants, geometry, pinned launch arguments).
- `index.cast %src : index to offset` binds only a single index value, for
  view offsets (a pinned argument cast to offset 0 binds; a non-zero offset
  keeps the existing `loom-symbolic-launch` refusal).
- `index.assume` accepts the `multiple_of(%x, d)` predicate: against a
  single-valued domain (a pin, or a width-1 range) the divisibility is
  checked and a violating value is `loom-launch-arg`; against a wider domain
  the multiples are not an interval, so the existing `loom-launch-arg`
  non-single-value refusal applies (the contract does not silently pick a
  value).
- task.json pins are defined for `index` launch arguments only; a pin naming
  an `i32` argument is refused with `loom-launch-arg`.
- task.json may declare `int32` buffers on loom tasks. An `int32` buffer is a
  **width for index and bounds arithmetic only**: an `i32` view load stores
  a node naming the memory cell (so a store of it is sound in the race-free
  split) with its numeric value abstract — no numerical claim is made.

### 11.2 Layout-parameterised views (2026-11-25)

A view may carry a layout parameter on both sides of `->`:
`%v = buffer.view %b[%off] : buffer[%L] -> view<D...xT, %L>`. The layout
parameter is an **opaque value in the model**: the Reader binds it and
records its name (view name → parameter, on the translation and in
`translation.json`'s optional `layouts` key) without examining its content —
a proof that needs the content names it in the task. Rules:

- the parameter must appear on both sides of `->` with the same name
  (asymmetric or disagreeing layouts are `loom-field`);
- it must be an `index` or `i32` **launch argument** (a constant, a buffer
  argument, or any other value is `loom-field`);
- `view.load`/`view.store` annotations on that view must repeat the same
  layout parameter (a mismatch is `loom-field`);
- the view's model is otherwise unchanged: the declared `D...xT` shape and
  dtype are what bounds and alignment arithmetic use, and the row-major
  interpretation of the buffer is part of the task contract.

### 11.3 `f8E4M3` storage dtype (2026-11-25)

An `f8E4M3` buffer or view dtype is accepted as **storage only**:

- the buffer's `elemBytes` is `1`; that width is the only thing the model
  uses, in bounds and alignment arithmetic (the `Buffer` records
  `elem_bytes` per dtype: f32/i32 4, f16 2, f8e4m3 1);
- the values are **abstract values of the machine's `Ops alpha`** — the
  reader, the machine, and the certificate make no numerical claim about
  any f8 (or f16) value. This is the policy position in `docs/02` §4 of
  the outer repo (fail-closed list): a stored width is not a semantics;
- an `f8E4M3` view dtype must match the task buffer dtype (a mismatch is
  `loom-dtype`), and a `view.load`/`view.store` of that view must annotate
  `f8E4M3` on both sides (annotating it `f32` is `loom-dtype`);
- `scalar.constant N : f8E4M3` is **refused** with `loom-dtype`: a
  constant names a value, and the model does not claim f8 values.

### 11.4 Task-pinned symbolic launch config (2026-11-25)

The launch configuration's x axis may be symbolic, and the task's
`grid`/`block` supply the numbers. Two forms bind:

- the grid x axis is the `kernel.def` argument itself (`workgroups(%n, …)`),
  as in the v0 symbolic-grid rule;
- the grid x axis is a **bounded expression in the def argument**: one
  argument divided by one constant in the def body, as in the attention
  kernels' `%tiles_count = index.div %tokens, %c16` and
  `workgroups(%tiles_count, %ckv, %c1)`.  The def body accepts
  `index.constant` (as before) and `index.div %defarg, %const`; any other
  def-body statement is `loom-field` (a non-argument left operand, a
  non-constant right operand, or a non-positive divisor is `loom-field`).

When the body's `%name = index.assume %arg [predicates]` binds the def
argument the grid expression depends on, the pin is established:

- the task's grid fixes x = `task.grid // (gy * gz)` by **exact division**
  (a task grid that is not a multiple of the fixed y·z workgroup count is
  `loom-symbolic-launch`);
- the def argument's value is fixed by the expression (identity for a bare
  argument, x·divisor for the division) and must satisfy **every** contract
  the kernel states for the launch argument: `range(lo, hi)` inclusive,
  `lt(hi)`, and `multiple_of(d)` (a violation is `loom-symbolic-launch`);
- a task pin that names the launch argument must agree with the value the
  geometry fixes (a disagreement is `loom-launch-arg`); the geometry is
  what the host launches.

If the task does not pin the geometry (no such `index.assume`, or an
unpinned expression), the existing refusals stand: the workgroup id use
refuses with `loom-symbolic-launch` ("must be pinned before a workgroup id
is used"), and `finish` refuses an unpinned symbolic grid with
`loom-symbolic-launch`.  The workgroup id decomposition is unchanged: the
flat id's residue and quotient by the pinned x count.

The `kernel.def` header may carry an optional hardware target marker,
`target(@rdna4)`.  It is an **opaque provenance value** in the model (like a
layout parameter): the reader records it (translation `target` field,
`translation.json`'s optional `target` key) and the proof does not reason
about it.  A marker that is not `@name` is `loom-field`; absence is
accepted (historical kernels have no marker).

### 11.5 Signed scalar literals and the pipe separator (2026-11-25)

The real attention bodies carry signed scalar literals
(`scalar.constant -1000000 : i32`, `scalar.constant -3.0e38 : f32`) and op
templates with a pipe (`vector.dotf<reassoc|contract>`).  The number token
carries an optional sign and the punctuation class gains `|`:

- `scalar.constant` of type `i32`, `f32`, or `f16` accepts a **signed**
  decimal literal; the f32/f16 sign is within the profile's exact-f32
  surface (a `-3.0e38` softmax fill binds like any other f32 value).  The
  `f8E4M3` refusal of §11.3 is unchanged;
- the sign is **token-level only**: every other numeric position stays
  unsigned — `index.constant`, view dimensions, launch-config operands, and
  task pins all refuse a signed literal by name (`loom-field`);
- a minus that does not start a literal (and is not `->`) is still the
  tokenizer refusal `loom-field: unsupported source at character N`;
- the pipe only ever tokenizes: `vector.dotf` (and any op carrying the
  template) is refused at the **op level** — `loom-op: unknown operation
  'vector.dotf'` — which is the refusal the reader reaches for the
  attention bodies once the contract surface is bound.

### 11.6 Attention kernel verdicts and the geometry finding (2026-11-25)

With §11.1–11.5 in place, the reader binds the entire contract surface of
both queued attention kernels (header, def-body grid expression, all launch
arguments, views) and refuses on the task's geometry, not on the surface:

- `kernels/q3-flash2-ts2-rdna4` (stub task, grid 1, block 192):
  `loom-symbolic-launch: task grid 1 is not a multiple of the fixed
  workgroup count 8` — the stub's geometry disagrees with the kernel's
  fixed 8-row workgroup layout, and the reader names it;
- `tmp/q4` (the swa body, task pinning the real geometry: grid 8, block 96):
  `capacity: bounded certificate profile: <=256 threads, <=4096
  cells/buffer`.

**Finding (per §8, reported instead of forced):** the geometry contract of
both attention kernels genuinely cannot be expressed under the bounded
certificate profile.  Each kernel fixes its workgroup size in the def body
(`%clanes` = 192 for ts2, 96 for swa) and its grid is
`%tiles_count × 8 × 1`; the task must set `block` to the kernel's `%clanes`
(`loom-symbolic-launch` otherwise) and `grid` to a multiple of 8
(`loom-symbolic-launch` otherwise).  The smallest real launch is therefore
8 workgroups: 8·192 = 1536 threads (ts2) and 8·96 = 768 (swa), both above
the profile's 256-thread bound.  With the geometry pinned (white-box task
bypassing the capacity check), the reader's next named refusals on the
ts2 body are semantic, not binding: `loom-symbolic` (a data-dependent
index via `index.cast` of a loaded i32 tile count), and beyond it the
unmodelled ops (`buffer.alloca` with a symbolic byte size, `vector.load`/
`vector.store` fragments, `vector.dotf<reassoc|contract>`, `scf.for`) are
the op-level gates named in `contract.json` ("vector.mma / fragments
unmodelled, docs/08 s3").  Admitting these kernels requires extending the
bounded profile (thread/cell bounds) and the op surface — a machine and
certificate change, out of scope for the reader work.

---

## 12. Acceptance record (2026-11-24)

> **Read the counts as a snapshot.** This record was written against the `3087abd` tree: 13 Loom
> tests, an 8-file diff, `0911ad6..3087abd`. That tree was later found to be the stale v0 Reader and
> the artifact was rebuilt (see `third_party/lark-patch/APPLY.md`): the patch is now 26 files with 36
> Loom tests. The *findings* below still hold — fail-closed behaviour, geometry rules, lossless
> readback binding, refusals preceding directory creation — and were re-verified on the rebuilt tree.
> The four open items: #1 and #4 were fixed in the rebuild; #2 and #3 remain open.

Implemented and reviewed the same day. **Verdict: accept-with-findings.** All five §7 criteria were
verified by the reviewer with its own runs, not from the implementer's transcript:

| criterion | evidence |
|---|---|
| positive certification | `lark verify` → VERIFIED in 12 s; `lark check` rechecks; `task.warp: 32`; axioms `{propext, Quot.sound}` ⊆ allowed |
| refusals 2-9 | every named code reproduced at CLI, API and `verify()` level, each with **no certificate directory** created |
| diff scope | exactly the eight §5 files (`0911ad6..3087abd`) |
| no `sorry` / `native_decide` / `lean/` edits | all three absent |
| regression | `tests/test_lark.py` 22 tests OK (unchanged), `tests/test_loom.py` 13 tests OK, 105 s total |

The reader is genuinely fail-closed: no construct is accepted-but-dropped, geometry rules are enforced
(block = product of `workgroup_size`, grid pinned by `task.json` or refused, warp 32, y/z ids refused),
raw bytes are stored losslessly so the readback binding actually binds, and refusals precede any
directory creation.

**§8 fallback was legitimate at the time; the premise was later disproved (2026-11-27, correction).**
The paragraph claimed no zero-fill tensor is expressible in `spec.py`. It **is**: a
256-element literal stack — `torch.stack([0.0, … ×256], dim=0).reshape(1, 256)` — matches
the machine's `lit 0 1` store value at every cell, and the pinned verifier's preflight
`equivalence` check accepts it: `lark verify fixtures/loom/g_dsp_zero_state.raw.loom` with the
literal-stack reference, task grid 1 / block 256 / fuel ⟨4,2,2,2⟩, passes preflight and reaches
Lean elaboration (`status: unproved` at the 300 s wall — the exhaustive rendering's cost,
`docs/11` §11). The `src * 0.0` / `src - src` forms remain refused, as their spec nodes differ
from the kernel's literal store. The `examples/loom_zero_state/` copy variant stays the right
end-to-end example. The bonus finding below (the raw fixture's `range(%tid, 0, 255)` refusal)
was the half-open-`range` bug of §3, since fixed: the raw fixture now translates.

### Open, non-blocking

1. ~~`report.json` carries the generic CUDA/HIP trust text for a loom certificate (the §5 diff only
   permitted the source-filename hunk). Misleading provenance text; the proof and axiom audit are correct.~~
   Fixed 2026-11-30: the renderer rewrites the two claim lines for loom certificates (Python Loom parser,
   RDNA4 target; the Loom frontend, RDNA4) and all three loom certificates were regenerated with the new text
   (slot-copy-reduced additionally re-verified on the current model version, which the old artifact no longer
   satisfied; only the claim text and the model-version artifacts changed - see the certificate commit).
2. ~~`test_loom.py`'s `test_symbolic_launch_is_refused` uses a symbolic workgroup *size* where §6.4 words a
   symbolic workgroup *count*. The code path does refuse the latter correctly - it is a coverage gap.~~
   Fixed 2026-11-30 (the current test is `test_symbolic_grid_without_pin_is_refused`, which trips the
   workgroup-id pin check before the launch-config check ever runs): new
   `test_symbolic_count_without_pinned_grid_is_refused` refuses a symbolic count with no pinned grid and no
   workgroup-id use, pinning the `finish()` launch-config message.
3. `verify_contracts` runs after body parsing, so a pin that violates an `index.assume` contract *and* has
   an inconsistent buffer shape reports `loom-buffer` before `loom-symbolic-launch`. Fail-closed either
   way; diagnostic order is input-dependent.
4. The implementer left `tmp/lark/tmp/cert-loom-zero` in the tree; the reviewer deleted it and
   re-certified from scratch.
