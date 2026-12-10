---
status: reference
owner: proofs
---

# 43 — Reader refusal inventory, dispatch-weighted

Written 2026-12-02. Question answered: **which Loom Reader refusals actually block which deployed
kernels, weighted by how much they matter.**

Scope: the Reader in `tmp/lark/lark_kernels/loom.py` (1354 lines, 14 `loom-*` codes). Not in scope:
certificate-side codes, the CUDA/PTX readers, the Lean machine model itself (cited only where a
refusal's fix lands there).

Provenance of the program analysed:

| item | value |
|---|---|
| program | `/tmp/llm.loom`, sha256 `113c95b7adade76d30b68366caa995cc6cb3f1c80c0caeb0553ffc9cc4238224`, 5,849,037 B, 83,583 lines |
| identity | **byte-identical** to the local copy `[project-home]/projects/inkling/tmp/reproduce/live/llm.loom` (`sha256sum` on both, one line each: same digest) |
| deployment | matches the pin in `AGENTS.md` §2 and the header of `docs/20`; this is the normquant deployment since 2026-11-28 12:47 UTC |
| kernels | 164 `kernel.def` blocks, 157 of them launched, **8,239 `kernel.launch` sites** |
| cross-check | `docs/20`'s `launches` column sums to **8,239** as well (`awk` over that table) — the doc and the program agree |

> **Dated note (2026-12-07, scope — no number in this document was recomputed):** every
> total here (164 defs / 157 launched / 8,239 launch sites, and the 5,150,787 figure the
> amendment's note attributes to `docs/20`) describes **[gpu-host]'s** program `113c95b7…` and
> stands for it. The APU ([strix-host]) is the product target (`docs/46-PROGRAMME-DIRECTION.md` §1b, operator 2026-12-06) and runs a **different** program since 2026-12-07 10:51 UTC (docs/34 row 17) — arm B `c8ab834b…`, 248 defs / 199 launched /
> 9,093 `kernel.launch` sites, indexed at `docs/51-DEPLOYED-KERNEL-INDEX-APU.md`. Nothing
> below has been re-derived against the APU program; any future APU analysis starts from
> `docs/51`, not from this file's numbers.

No host was contacted, `tmp/lark` was not modified (`git -C tmp/lark status --porcelain` empty,
`git status --porcelain` empty in the outer tree), nothing was committed.

---

## 1. Method, and what "first gate" means here

Two numbers per refusal are reported, because they answer different questions:

- **any-occurrence** — kernels whose source contains a construct the Reader has no branch for. This is
  the set of kernels that must clear *this* gate before they can certify, whatever else is true.
- **first gate** — for each kernel, the earliest construct in the Reader's *visit order* that it
  refuses. This is what you would hit first, i.e. the only thing that is blocking the kernel today.
  Visit order is fixed by `read()` (`loom.py:1289-1354`): header/entry → `kernel.def` signature →
  def body → launch argument list → launch body statements in textual order → `finish()`. Confirmed
  by reading that function, not inferred from behaviour.

The census is static: for each of the 164 blocks (brace-matched, `def` line to the close of the
`launch` body) every statement is classified against the dispatch tables in `assignment()`
(`loom.py:1057-1078`), `statement()` (`loom.py:1084-1097`) and `def_constant()`
(`loom.py:1099-1148`). The code each construct produces was then **verified by running the Reader**
on a synthetic one-kernel source per construct (§6). What was *not* run is the Reader against the
deployed kernels — that needs a `task.json` per launch (buffers, shapes, dtypes, grid, pins) and none
exists; every task-dependent refusal is therefore reported separately in §5 and never counted as a
gate. Reproduce with the script in §7 and paste §7.1's counts.

Every percentage below is a share of the **8,239 launch sites**, because dispatch is flat (the top
kernel is 5.83 %) and a kernel count would weight a 480-site matvec and a 1-site attention kernel
equally.

---

## 2. The ranking, by refusal code

### 2.1 Any occurrence (kernels containing a triggering construct)

| code | kernels | dispatch sites | share |
|---|---:|---:|---:|
| `loom-op` | 158 | 8,198 | 99.50 % |
| `loom-field` | 138 | 7,582 | 92.03 % |
| `loom-else` | 111 | 6,053 | 73.47 % |
| `loom-yz` | 11 | 404 | 4.90 % |
| `loom-dtype` | 27 | 347 | 4.21 % |
| `loom-symbolic-launch`, `loom-launch-arg`, `loom-buffer`, `loom-entry`, `loom-mutable`, `loom-indirect` | not counted | — | task-dependent, §3 |
| `loom-vector-elem`, `loom-vector-stride`, `loom-vector-align`, `loom-scalar-as-index`, `loom-symbolic` | 0 | 0 | 0 % |

### 2.2 First gate (what is actually blocking, kernel by kernel)

| code | kernels | dispatch sites | share |
|---|---:|---:|---:|
| `loom-op` | 104 | 4,399 | 53.39 % |
| `loom-field` | 45 | 3,491 | 42.37 % |
| `loom-yz` | 9 | 308 | 3.74 % |
| *no gate* (binds at op level) | 6 | 41 | 0.50 % |

### 2.3 First gate by construct — the actionable ranking

| code | construct | where | kernels | sites | share |
|---|---|---|---:|---:|---:|
| `loom-field` | `index.add` | def body | 37 | 3,247 | 39.41 % |
| `loom-op` | `scalar.cmpi` | statement | 26 | 1,419 | 17.22 % |
| `loom-op` | `vector.splatf` | statement | 13 | 854 | 10.37 % |
| `loom-op` | `func.call` | statement | 5 | 496 | 6.02 % |
| `loom-op` | `kernel.subgroup.id` | statement | 16 | 431 | 5.23 % |
| `loom-op` | `scf.for` (value form) | statement | 3 | 353 | 4.28 % |
| `loom-yz` | `kernel.workgroup.id<z>` | statement | 9 | 308 | 3.74 % |
| `loom-op` | `vector.splati` | statement | 24 | 216 | 2.62 % |
| `loom-op` | `vector.dotf` | statement | 1 | 192 | 2.33 % |
| `loom-field` | buffer-typed `kernel.def` argument | signature | 3 | 192 | 2.33 % |
| `loom-op` | `buffer.alloca` | statement | 2 | 98 | 1.19 % |
| `loom-op` | `scalar.logisticf` | statement | 1 | 96 | 1.17 % |
| `loom-op` | `scalar.fmaf` | statement | 1 | 96 | 1.17 % |
| `loom-op` | `vector.addf` | statement | 1 | 88 | 1.07 % |
| `loom-field` | `scf.for` (statement form) | statement | 1 | 48 | 0.58 % |
| `loom-op` | `scalar.maxsi` | statement | 2 | 46 | 0.56 % |
| `loom-op` | `scalar.assume` | statement | 4 | 9 | 0.11 % |
| `loom-op` | `kernel.subgroup.broadcast` | statement | 4 | 4 | 0.05 % |
| `loom-field` | `index.mul` | def body | 4 | 4 | 0.05 % |
| `loom-op` | `scalar.negf` | statement | 1 | 1 | 0.01 % |

### 2.4 First gate grouped by the cheapest change that clears it

| class of fix (defined in §3.0) | kernels | dispatch sites | share |
|---|---:|---:|---:|
| reader-only | 108 | 5,932 | 72.00 % |
| machine-model addition | 50 | 2,266 | 27.50 % |
| already binds (task authoring only) | 6 | 41 | 0.50 % |

The single largest lever is **not** an op: it is that the Reader's `kernel.def` body accepts only
`index.constant` and one `index.div %arg, %const` (`loom.py:1099-1148`), while the deployed grid
expressions are 2-3 term expressions such as
`%tg_pad = index.add %tokens, %tg_less : index` (`/tmp/llm.loom:775`, in
`g_mv_q8_0_k2304_q8_r1`, 480 sites). That one grammar rule accounts for **39.41 % of dispatch
sites** as the first gate.

---

## 3. Per refusal code

### 3.0 Class definitions

- **reader-only** — the construct lowers to instructions/cells/exhibits that already exist in the
  pinned machine (`lean/Lark/Model.lean`: `Ops` at `:11-16`, `Index` at `:57-66` incl. `mod`,
  `Predicate` at `:68-73`, `Binary` at `:75-77`, `Expr` at `:79-84`, `Instr` at `:90-101` incl.
  `barrier`, `Space.shared` at `:18-20`, `Layout.shared` at `:40`, `location`'s shared branch at
  `:186`) and to node ops the Python emitter already writes (`lark_kernels/ir.py:286-323`). No
  Lean-side semantics change; the certificate statement is unchanged.
- **machine-model addition** — needs a new constructor or new Lean semantics, named in the row.
- **out of scope** — no plausible model in this project's trust boundary, with the reason.

### `loom-field` — 138 kernels (92.03 %), first gate for 45 (42.37 %)

What it refuses: any record whose *field* the Reader cannot parse — 73 raise sites. Two of them are
load-bearing here and one of them is a vocabulary defect:

| site | what it refuses | deployed use |
|---|---|---|
| `loom.py:1148` | a `kernel.def` body statement other than `index.constant` / `index.div %arg,%const` | **37 kernels, 39.41 %** (`index.add`); 4 more with `index.mul` |
| `loom.py:1097` | a statement token that is not `scf.if`/`view.store`/`vector.store`/`kernel.return` | `kernel.barrier` (68 kernels), `template.apply` (0 in kernel bodies) |
| `loom.py:1326` | a `kernel.def` argument that is not `index` | 3 kernels, 192 sites (`%count_buffer: buffer`) |

Cheapest change: **reader-only, two functions.** (a) `def_constant` accepts `index.add/sub/mul` over
def symbols and constants with constant folding; (b) `grid_pin` (`loom.py:301-375`) currently
demands the grid expression be *one argument divided by one constant* and reads the divisor as
`gx[1].args[1].args[0]`; it needs to accept an affine expression in exactly one def argument with a
constant divisor. Caveat that must be stated before anyone claims the 39.41 % is one elif: the
matvec grids are `workgroups(%token_groups, %row_groups, %c1)` where `%tg`/`%tg_less` fold to 1/0
(`/tmp/llm.loom:772-776`), so folding plus affine inversion is the *real* work item, and a grid axis
that is a non-invertible function of an argument (e.g. `(%width/32+31)/32`) would still refuse
`loom-symbolic-launch` afterwards — see §5.

The `kernel.barrier` half of the same code is worth separating: `Instr.barrier` already exists
(`Model.lean:90-101`, executed as a cut at `:241`), so barriers are reader-only, but they report
as `loom-field` (verified, §6) — a caller ranking refusals by code will attribute 36 % of dispatch to
"malformed record" when it is really "unknown statement".

### `loom-op` — 158 kernels (99.50 %), first gate for 104 (53.39 %)

What it refuses: an SSA assignment whose operation is not one of the 14 the Reader knows
(`loom.py:1057-1078`), plus an unknown `index.assume` predicate (`:205`) and an unknown kernel id op
(`:542`). 4 raise sites, but the deployed program hides the whole vector ISA behind this one code, so
it is where nearly all the work is. Ranked by any-occurrence sites:

| construct | kernels | sites | share | cheapest clearing change |
|---|---:|---:|---:|---|
| `scalar.mulf` / `scalar.addf` / `scalar.subf` / `scalar.fmaf` / `scalar.maxnumf` / `scalar.minnumf` / `scalar.absf` / `scalar.negf` | 93 / 99 / 42 / 24 / 30 / 12 / 14 / 2 | ≤5,847 | ≤70.97 % | **reader-only** — `Binary.add/sub/mul/max` and `Ops` are universally quantified over `α` (`Model.lean:11-16`, `:194-198`), so `bin .mul` *is* f32 multiplication in this model |
| `vector.splatf` / `vector.splati` / `vector.splat` | 98 / 59 / 76 | ≤4,770 | ≤57.90 % | **reader-only** — a splat is N copies of one element node; the Reader already carries vectors as element lists (`vector_load`, `loom.py:896-922`) |
| `func.call` | 83 | 4,732 | 57.43 % | **reader-only** — inline the 29 `func.def`s (`/tmp/llm.loom:9-706`); their bodies then gate on `index.rem`/`index.scale`/`vector.extract`, all in this table |
| `index.scale` / `index.madd` | 106 / 32 | 5,046 / 144 | 61.25 % / 1.75 % | **ACCEPTED 2026-12-07** (addendum, fourth; verifier commit `b07577b`): reader-only desugars, no new constructor — `index.scale` → `Index.mul` (`index_scale`, `loom.py:789`), `index.madd` → `add(mul(a,b),c)` (`index_madd`, `loom.py:826`); profile-guarded, launch-body only |
| `index.rem` | 83 | 4,131 | 50.14 % | **ACCEPTED 2026-12-02** (addendum, second; commit `47f8c2c`) — this row was stale: it read as pending ("Cheapest single change in the inventory") although `INDEX_OPS`/`index_binary` had landed it. `Index.mod` exists and is evaluated (`Model.lean:57-66`, `:155-172`) |
| `index.min` / `index.max` | 79 / 4 | 3,799 / 128 | 46.11 % / 1.55 % | **machine-model addition** — `Index` has no min/max; add two constructors + `evalIndex` cases (+ the index-eval lemmas) |
| `scalar.cmpi` / `scalar.cmpf` / `scalar.assume` | 85 / 31 / 78 | 3,353 / 757 / 2,216 | 40.70 % / 9.19 % / 26.90 % | **machine-model addition** — `Predicate` compares `Index` only (`Model.lean:68-73`, `:173-177`), and a *loaded* i32 has no `Index` node at all (`Index` has no load constructor). This is the "load index" item `docs/42` names |
| `kernel.subgroup.id` / `lane.id` | 89 / 89 | 3,683 | 44.70 % | **reader-only** — lane = `tid mod warp`, wave = `tid div warp`, and `Geometry.warp` exists (`Model.lean:44-48`). The *consumers* below are the expensive part |
| `kernel.subgroup.shuffle` / `reduce` / `broadcast`, `kernel.workgroup.reduce` / `scan` | 39 / 34 / 8 / 37 / 1 | ≤2,548 | ≤30.93 % | **machine-model addition** — cross-lane data movement (the model has per-thread `regs` only, `Model.lean:113-119`) |
| `vector.dot4i` / `vector.table.lookup` | 36 / 6 | 2,846 / 180 | 34.54 % / 2.18 % | **machine-model addition** — 4-way int8 dot with saturation, and a table gather |
| `buffer.alloca` | 68 | 2,977 | 36.13 % | **reader-only + one task field** — `Space.shared` and `Layout.shared` already exist (`Model.lean:18-20`, `:40`, `:186`), but `Task` has no `shared` field (`ir.py:111-134`) and the alloca size is symbolic in most kernels (needs a pin) |
| `scalar.andi` / `xori` / `ori` / `shli` / `shrui` | 73 / 38 / 6 / 5 / 8 | ≤5,083 | ≤61.69 % | **machine-model addition** — bit-level i32 arithmetic; `Index` is non-negative `Int`, so masking cannot be expressed there |
| `scalar.sitofp` / `uitofp` / `extf` / `fptrunc` / `bitcast` / `extui` | 41 / 4 / 7 / 7 / 14 / 1 | ≤2,996 | ≤36.36 % | **machine-model addition** (one opaque `Ops` conversion field). This buys address/race claims only — no value claim, consistent with `docs/02` §4 |
| `scalar.expf` / `logf` / `logisticf` / `rsqrtf` / `sinf` / `cosf` / `tanhf` / `sqrtf` / `siluf` / `divf` | 33 / 2 / 5 / 28 / 3 / 3 / 3 / 11 / 4 / 39 | ≤1,478 | ≤17.94 % | same as above (opaque op). Real float semantics: **out of scope** |
| `vector.mulf` / `addf` / `absf` / `fmaf` / `bitcast` / `extract` / `slice` / `from_elements` / `select` / `reduce` | 75 / 23 / 9 / 22 / 40 / 43 / 33 / 23 / 12 / 27 | ≤2,850 | ≤34.59 % | **reader-only** for the element-wise and structural ones (element-list operations over existing `bin` nodes); `bitcast` needs the opaque conversion |
| `scf.for` (value form) / `scf.select` | 110 / 74 | 5,765 / 2,594 | 69.97 % / 31.48 % | **reader-only** — a countable loop and a select are `index`/`branch`/`jump` (`Model.lean:90-101`); fuel (`:50-55`) grows, which is a cost, not a wall |
| `vector.dotf<reassoc\|contract>` | 47 | 3,102 | 37.65 % | **machine-model addition** — the reduction order is the compiler's, so a proof needs an associativity/commutativity assumption on `Ops` (a new conditional-guarantee class, per `docs/39`'s three classes) |
| `vector.fragment` / `fragment.load` / `fragment.store` / `vector.mma` | 30 / 30 / 26 / 30 | 48 / 48 / 44 / 48 | 0.58 % each | **out of scope** — `docs/42`: "GEMM/WMMA bodies are out of scope for want of a public fragment model" |
| `view.atomic.rmw` | 2 | 98 | 1.19 % | **out of scope** — atomics need an interleaving semantics; the machine's race-free split is built on a unique-writer argument (`Model.lean:317`) |
| `template.apply` | 0 in kernel bodies | 0 | 0 % | not a gate today: all 2,376 `template.apply` sites sit in `template.def` bodies outside `kernel.def` blocks (`/tmp/llm.loom:51091` ff.) |

### `loom-else` — 111 kernels (73.47 %), first gate for 0

What it refuses: an `else` on an `scf.if` (`loom.py:1039`, raised after the true branch is parsed).
Cheapest change: **reader-only, small** — emit the true branch, `jump` over the false branch; the
machine has both (`Model.lean:90-101`). It never *is* the first gate (something earlier in the branch
always refuses first), but it blocks 73.47 % of sites absolutely, so it belongs in the same change as
`scf.for`/value-form `scf.if`.

### `loom-yz` — 11 kernels (4.90 %), first gate for 9 (3.74 %)

What it refuses: `kernel.workitem.id<y|z>` (`loom.py:549`) and `kernel.workgroup.id<z>`
(`loom.py:559`). Deployed use: `workgroup.id<y>` 116 sites (supported: the reader decomposes flat
`bid` by the pinned x count), `workgroup.id<z>` 11 sites, `workitem.id<y|z>` 0.
Cheapest change: **machine-model addition** — `Geometry` has `grid, block, warp` only
(`Model.lean:44-48`) and `Index.bid` is the flat id, so a grid z needs a third factor in `Geometry`,
in `evalIndex` (`:155-172`) and in the reader's decomposition. Small in Lean, but it touches every
consumer of `bid`. Note `docs/42` already names this: "the attention family needs a z-axis and a load
index, and that work starts when a contract requires it".

### `loom-dtype` — 27 kernels (4.21 %), first gate for 0

What it refuses: a view dtype outside `DTYPES = {f32, f16, i32, f8E4M3}` (`loom.py:60`, `:651`).
Deployed: `view<...xi8>` in 23 kernels (215 sites), `bf16` in 3 (130), `i64` in 1 (2).
Cheapest change: **reader-only** — add `i8`/`bf16`/`i64` to `DTYPES` and `DTYPE_BYTES`
(`ir.py:57`) as **storage widths only**, exactly the precedent already set for `f8E4M3` in
`docs/09` §11.3 ("a stored width is not a semantics"). It is never the first gate, but it is an
absolute wall for those 27 kernels once the op surface clears.

### Codes that never fire on the deployed program

| code | why it never fires here |
|---|---|
| `loom-vector-elem` (`:840`, `:843`) | requires a supported `vector.load`/`vector.store` annotation with an element type outside `DTYPES`; every kernel that carries `i8`/`bf16` vectors also refuses earlier on the *op* (`vector.andi`, `vector.bitcast`, …) or on the view dtype (inferred) |
| `loom-vector-stride` (`:861`, `:867`) | requires a symbolic innermost vector index; the 6 bindable kernels all index `[row, g, %c0]` |
| `loom-vector-align` (`:882`, `:887`) | requires an unprovable element-0 alignment; not reached (inferred from `vector_run`, `:847-895`, on the six bindable kernels — not run) |
| `loom-scalar-as-index` (`:145`, `:196`, `:1005`) | requires an i32/i1 in index position; the kernels containing the shape refuse earlier on the i32 *op* (inferred from the first-gate table, not probed task by task) |
| `loom-symbolic` (`:516`, `:528`, `:794`) | data-dependent `index.cast`/store of a loaded or launched i32; in the 3 kernels that contain the shape (`g16_*`), the buffer-typed `kernel.def` argument refuses first |
| `loom-entry` (`:1309`, `:1318`) | task-vs-source identity; satisfied by any task naming the kernel |
| `loom-buffer` (`:684`) | satisfied by declaring the buffers in `task.json` |
| `loom-mutable`, `loom-indirect` (`ir.py:209-256`) | task-file validation, not kernel content |
| `loom-structural-shape` (certificate side) | not a Reader code |

### Task-dependent codes: `loom-symbolic-launch` (27 raise sites in `loom.py`) and `loom-launch-arg` (15)

These are *the* surface gates and they are **not** blocks on the deployed program, because they
describe what a `task.json` must say, and Loom specialization means a concrete value exists at every
launch. Specifically, per kernel, a task must supply: `grid`, `block`, `warp` 32, `fuel`, the buffer
list in kernel argument order with shapes **equal to the view shapes**, and one `pins` entry per
non-grid index launch argument (`ir.py:121-124`). Two of these are mechanical but not free:

- a symbolic view dimension must resolve to a single value (`loom.py:659-662`); the grid pin
  (`grid_pin`, `:301-375`) does that for the def argument, and a `pins` entry does it for the others;
- the grid expression must be exactly one argument divided by one constant, and the value it fixes
  must satisfy every `index.assume` on that argument (`:361-375`). **This is a real expressiveness
  limit, not an authoring detail**: `g_quant_q8`'s grid x is `((%width/32)+31)/32`
  (`/tmp/llm.loom:713-715`), a non-invertible function of `%width` while y is `%rows`; no pin makes
  that invertible, so 114 sites (1.38 %) stay on `loom-symbolic-launch` even after the def-body
  grammar opens. Affected class: matvec kernels whose grid packs tokens — `g_quant_q8` (114 sites),
  and the `_r1` variants where `%tg`/`%tg_less` are 1/0 and folding makes it inverse again.

---

## 4. Which refusals block nothing that matters — do not spend effort here

1. **`loom-vector-elem`, `loom-vector-stride`, `loom-vector-align`** — zero deployed kernels. They are
   second-order gates on a path only 6 kernels reach. Nothing to gain.
2. **`loom-entry`, `loom-buffer`, `loom-mutable`, `loom-indirect`, `loom-launch-arg`** — task-file
   consistency checks. Zero kernels blocked. Work here buys diagnostics, not coverage.
3. **`loom-else` as a *priority*** — it blocks 73.47 % of sites, but it is never the first gate;
   fixing it alone moves zero kernels. Bundle it with `scf.for` / value-form `scf.if` / `scf.select`,
   which are the same CFG lowering.
4. **The fragment/MMA/atomic wall** — `vector.mma`, `vector.fragment*`, `view.atomic.rmw` block **32
   kernels but only 146 sites (1.77 %)**. Declaring them out of scope costs 1.77 % of dispatch, not
   the ~50 % ceiling `docs/42` worries about. The ceiling is set by the *machine-model* ops in §3
   (`scalar.cmpi`, subgroup reduce/shuffle, `dot4i`, bit-level i32), not by MMA.
5. **`loom-dtype` for `i64`** — 1 kernel, 2 sites. Cheap to include, worth nothing on its own.

## 5. What the numbers say about reachability

`docs/39`'s question is "can the library support a campaign without new mathematics?" and its answer
is yes **for the KV layout space, because that campaign is configuration, not kernel-body
verification** ("Is anything blocked on the machine model? no"). Read strictly, then: **no refusal
blocks the one campaign `docs/39` calls reachable**, because that campaign consumes `ConfigSearch`
and `check-claim-scope.py`, never a kernel body. This inventory is therefore about the *second*
question — what would body-level claims about a deployed family cost — and there the dead end is
visible:

- **The KV / state family is not blocked by anything exotic.** Of the 34 kernels whose names carry
  `kv_prep`, `slot`, `copy`, `sconv`, `qr_prep` or `swa_commit` (1,771 sites, **21.50 %**), 4 bind at
  the op level today (32 sites: `g_ink_copy_buf`, `g_ink_copy_slot`, `g_ink_slot_to_slot`,
  `g_ink_slot_to_buf`), and the rest are first-gated by `scalar.cmpi` (832 sites), `func.call`
  (496 sites), `kernel.subgroup.id` (410 sites) and one `workgroup.id<z>` (1 site). Those are the
  *cheapest* class in the inventory. This is the family `docs/39`'s KV campaign is about, so if
  body-level claims are ever wanted for it, the entry price is `index.rem`, `scalar.cmpi`, subgroup
  ids and task pinning — not fragments. (Independently, the 6 kernels that bind at the op level are
  `g_ink_copy_buf`, `g_ink_copy_slot`, `g_ink_slot_to_slot`, `g_ink_slot_to_buf`, `g_dfl_tap`,
  `g_dsp_zero_state` — 41 sites, 0.50 % — the two outside the name filter are the drafter's tap and
  the zero-state initialiser.)
- **Attention split/combine** (11 kernels, 592 sites, 7.19 %) is first-gated by `workgroup.id<z>`
  (304) and buffer-typed def arguments (192) — i.e. by the z-axis and the load index, exactly what
  `docs/42` lists as the attention family's prerequisites. Nothing new is learned here; the cost is
  now quantified.
- **GEMM/MoE-via-MMA** is 32 kernels at 1.77 %: `docs/42`'s exclusion is cheap to honour.
- The `_lv` (live-variant) kernels are not a separate family: they are the same shapes with the same
  first gates, so they double the kernel count but not the work.

Dispatch-weighted form of the same statement: **72.00 % of launch sites are first-blocked by a
reader-only change, 27.50 % by a machine-model addition, 0.50 % by nothing at all.** The two changes
that buy the most per line edited are the def-body grid grammar (39.41 %) and `index.rem` → `Index.mod`
(50.14 % of sites contain it, though never first).

## 6. Constructs → codes, verified by running the Reader

Eight synthetic single-kernel sources, read with the pinned Reader
(`[project-home]/tmp/venv-lark/bin/python`), no task buffers:

```
kernel.barrier       -> loom-field     unsupported statement 'kernel.barrier'
scf.if-else          -> loom-else      scf.if else blocks are outside the v0 profile
kernel.subgroup.id   -> loom-op        unknown operation 'kernel.subgroup.id'
buffer.alloca        -> loom-op        unknown operation 'buffer.alloca'
index.rem            -> loom-op        unknown operation 'index.rem'
scf.for-value        -> loom-op        unknown operation 'scf.for'
vector.splatf        -> loom-op        unknown operation 'vector.splatf'
binds-today          -> READ OK (no refusal)
```

and the def-body case on the deployed shape (`%gp = index.add %tokens, %c0 : index`):

```
defbody-index.add: code='loom-field' detail="unsupported kernel.def statement 'index.add'"
```

Two of these are worth flagging: `kernel.barrier` (run above) and `template.apply` (same code path,
by reading `statement()`; it appears in no kernel body) report as `loom-field`
("malformed field"), not `loom-op` ("unknown operation"), because they arrive through `statement()`
rather than `assignment()`. Any count "by refusal code" therefore under-attributes `loom-op` by 36.13
% of dispatch (barriers) — this document reports constructs alongside codes for that reason.

## 7. Commands

### 7.1 Census (all tables in §2, §3, §5, Appendix A)

```bash
sha256sum /tmp/llm.loom [project-home]/projects/inkling/tmp/reproduce/live/llm.loom
awk -F'|' '/^\| `/{gsub(/ /,"",$4); s+=$4} END{print s}' docs/20-DEPLOYED-KERNEL-INDEX.md   # 8239
grep -c '^kernel.def' /tmp/llm.loom                                                          # 164
```

The census script is reproduced in §7.2 verbatim as run: it brace-matches each `kernel.def` block,
classifies every statement against the Reader's three dispatch tables, orders gates by line and joins
to launch counts from the same file, leaving `rows[name] = {def, launches, gates}`. The tables above
are `collections.Counter` loops over that dict — three of them, one line of selection each:

```python
first = collections.Counter((r['gates'][0][3], r['gates'][0][1]) for r in rows.values() if r['gates'])
any_g = collections.Counter({g[3] for g in r['gates']} for r in rows.values())   # then sum sites
by_op = collections.Counter(op for r in rows.values() for op in {g[1] for g in r['gates']})
```

plus two filters quoted in the prose: the KV-family name filter
`re.search(r'kv_prep|slot|copy|sconv|qr_prep|swa_commit', name)`, and the out-of-scope set
`{'vector.mma','vector.fragment','vector.fragment.load','vector.fragment.store','view.atomic.rmw'}`
intersected with each kernel's whole-block op set.

### 7.2 The script as run

```python
import re, collections, json
lines = open('/tmp/llm.loom', encoding='utf-8', errors='replace').read().split('\n')
N = len(lines)
defs = [(i, re.search(r'export\("([^"]+)"\)', l).group(1))
        for i, l in enumerate(lines) if l.startswith('kernel.def')]
launch = collections.Counter()
for l in lines:
    m = re.match(r'\s*kernel\.launch\s+@([A-Za-z0-9_]+)', l)
    if m: launch[m.group(1)] += 1
def block_end(i):
    depth = 0; started = False
    for j in range(i, N):
        for ch in lines[j]:
            if ch == '{': depth += 1; started = True
            elif ch == '}': depth -= 1
        if started and depth == 0: return j
    return N - 1
ASSIGN_OK = {'index.constant','index.assume','index.cast','index.add','index.sub','index.mul',
             'index.div','index.cmp','kernel.workgroup.id','kernel.workitem.id','scalar.constant',
             'buffer.view','view.load','vector.load'}                     # loom.py:1057-1077
STMT_OK = {'scf.if','view.store','vector.store','kernel.return'}          # loom.py:1084-1093
DEFBODY_OK = {'index.constant','index.div'}                              # loom.py:1099-1148
DTYPES = {'f32','f16','i32','f8E4M3'}                                    # loom.py:60
assignre = re.compile(r'^\s*(%[A-Za-z0-9_]+(?:\s*,\s*%[A-Za-z0-9_]+)*)\s*=\s*([A-Za-z_][\w.]*)')
leadre   = re.compile(r'^\s*([A-Za-z_][\w.]*)')
divre    = re.compile(r'^%[A-Za-z0-9_]+ = index\.div %[A-Za-z0-9_]+, (%[A-Za-z0-9_]+|\d+) : index$')
rows = {}
for i, name in defs:
    end = block_end(i)
    gates = []
    for m in re.finditer(r'%[A-Za-z0-9_]+:\s*(\w+)', lines[i]):      # read(): index args only
        if m.group(1) != 'index':
            gates.append((i + 1, f'defarg:{m.group(1)}', 'signature', 'loom-field')); break
    lb = next((j for j in range(i, end + 1) if re.match(r'\}\s*launch\(', lines[j])), None)
    for j in range(i + 1, lb if lb else end + 1):                     # def body
        s = lines[j].strip()
        if not s or s.startswith('//') or s.startswith('kernel.launch.config'): continue
        m = assignre.match(s)
        if not m:
            gates.append((j + 1, s.split()[0], 'defbody-raw', 'loom-field')); continue
        op = m.group(2)
        if op not in DEFBODY_OK: gates.append((j + 1, op, 'defbody', 'loom-field'))
        elif op == 'index.div' and not divre.match(s):
            gates.append((j + 1, 'index.div', 'defbody-shape', 'loom-field'))
    for j in (range(lb + 1, end + 1) if lb else range(i + 1, end + 1)):   # launch body
        s = lines[j].strip()
        if not s or s.startswith('//'): continue
        if s.startswith('} else'): gates.append((j + 1,'scf.if-else','else','loom-else')); continue
        if s.startswith('}'): continue
        m = assignre.match(s)
        if m:
            op = m.group(2)
            if op == 'kernel.workgroup.id' and 'id<z>' in s:
                gates.append((j + 1,'kernel.workgroup.id<z>','axis','loom-yz'))
            elif op == 'kernel.workitem.id' and ('id<y>' in s or 'id<z>' in s):
                gates.append((j + 1,'kernel.workitem.id<y|z>','axis','loom-yz'))
            elif op not in ASSIGN_OK: gates.append((j + 1, op, 'assign', 'loom-op'))
        else:
            m2 = leadre.match(s)
            if m2 and '.' in m2.group(1) and m2.group(1) not in STMT_OK:
                gates.append((j + 1, m2.group(1), 'stmt', 'loom-field'))
        for dt in re.findall(r'view<[^>]*?(x[a-z][a-z0-9]*)>', s):      # loom.py:651
            if dt[1:] not in DTYPES: gates.append((j + 1, f'view-dtype:{dt[1:]}', 'dtype', 'loom-dtype'))
    gates.sort()
    rows[name] = {'def': i + 1, 'launches': launch.get(name, 0), 'gates': gates}
```

(Line-number resolution of each raise site: `grep -n 'raise Refusal' tmp/lark/lark_kernels/loom.py`.)

### 7.3 Construct → code check (§6)

```bash
cd [project-home]/tmp/lark && [project-home]/tmp/venv-lark/bin/python - <<'PY'
import sys; sys.path.insert(0,'.')
from lark_kernels.ir import Task, Refusal
from lark_kernels import loom
HEAD = '''kernel.def export("k") @k(%a: index) {
  %c1 = index.constant 1 : index
  %c8 = index.constant 8 : index
  %c32 = index.constant 32 : index
  kernel.launch.config workgroups(%c8, %c1, %c1) workgroup_size(%c32, %c1, %c1) : index
} launch(%a_arg: index) {
  %tid = kernel.workitem.id<x> : index
  %e = index.constant 8 : index
  %ok = index.cmp ult, %tid, %e : index
'''
for name, body in [('kernel.barrier','  kernel.barrier<workgroup> scope(workgroup) ordering(acq_rel)\n'),
                   ('scf.if-else','  scf.if %ok {\n    %p = index.constant 1 : offset\n  } else {\n    %q = index.constant 2 : offset\n  }\n'),
                   ('index.rem','  %r = index.rem %tid, %e : index\n'),
                   ('vector.splatf','  %v = vector.splatf 0.0 : vector<4xf32>\n')]:
    t = Task(name='t', entry='k', language='loom', buffers=(), grid=8, block=32, warp=32, fuel=(4,2,2,2))
    try: loom.Reader(HEAD + body + '  kernel.return\n}', t).read(); print(name, 'READ OK')
    except Refusal as e: print(f"{name:20s} {e.code:14s} {e.detail}")
PY
```

## 8. Unknowns

- **The task-dependent gate set is not measured.** No `task.json` exists for any of the 164 kernels,
  so `loom-symbolic-launch` / `loom-launch-arg` / `loom-buffer` / `loom-entry` counts for realistic
  tasks are UNKNOWN. Settling it means authoring one task for one launch (buffers + shapes + dtypes +
  grid + pins) and reading the refusal — the six bindable kernels are the starting point.
- **`loom-vector-*` absence is inferred, not run.** I read `vector_run` (`loom.py:847-895`) and
  concluded the six bindable kernels' `[row, g, %c0]` accesses prove alignment; a run would settle it.
- **Fuel cost of loop lowering is unmeasured.** `scf.for` at 110 kernels means longer traces; whether
  the existing `fuel` budgets and the `decide`-based preflight can carry them is a measurement, not a
  reading (`docs/09` §12 records a 300 s wall on a 256-cell case already).
- **Kernel extents were computed by brace matching**, not taken from `docs/20`'s def lines (`docs/20`
  gives only the def line, and `AGENTS.md` §4 forbids reconstructing extents from line ranges). The
  two agree on dispatch totals (8,239) but I did not diff per-kernel extents against any other source.
- **`template.def`/`command.def` bodies were not audited.** The 30 `target(...)` markers (15 `@rdna3`, 15 `@rdna4`) are
  accepted as opaque (`loom.py:1294-1303`); the templates that *generate* the `_rdna4` kernels are a
  separate input path this census does not classify.

## Appendix A — all 164 kernels

All 164 kernels, sorted by dispatch share. "First gate" is the earliest construct in the Reader's
visit order; "other gate codes" are further refusals the same kernel would hit once that one clears.
`g_head_mv_q8`, `g_head_mv_t4_q8`, `g_head_mv_t8_q8`, `g_head_mv_t16_q8`, `g_ink_attn_combine`,
`g_ink_add_lv`, `g_ink_kv_prep_store_lv` are defined but never launched (0 sites each); they are
listed anyway, because a source-level claim about them is still a claim about the program.

| kernel | def | launches | % sites | first gate (code) | first gate (construct) | other gate codes |
| `g_mv_q8_0_k2304_q8_r1` | 768 | 480 | 5.83 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_mv_q8_0_k2304_t4_q8_r1` | 965 | 480 | 5.83 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_ink_rms_norm_q8` | 19218 | 304 | 3.69 | `loom-op` | `vector.splatf` (assign) | `loom-field` |
| `g_ink_sconv_stat_c1024` | 19498 | 240 | 2.91 | `loom-op` | `scalar.cmpi` (assign) | `loom-else`, `loom-field` |
| `g_mv_q8_0_k2304_t16_q8` | 2253 | 223 | 2.71 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_mv_q8_0_k2304_t8_q8` | 1786 | 223 | 2.71 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_ink_concat_rms` | 19032 | 192 | 2.33 | `loom-op` | `scf.for` (assign) | `loom-field` |
| `g_ink_ctrl_apply` | 19088 | 192 | 2.33 | `loom-op` | `vector.dotf` (assign) | — |
| `g_ink_ctrl_apply_pre` | 19144 | 192 | 2.33 | `loom-field` | `index.add` (defbody) | `loom-op` |
| `g_mv_f32_k4608_r1` | 17201 | 192 | 2.33 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_mv_f32_k4608_t4_r1` | 17310 | 192 | 2.33 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_ink_sconv1_stat_add_c2304` | 20497 | 176 | 2.14 | `loom-op` | `scalar.cmpi` (assign) | `loom-else`, `loom-field` |
| `g_ink_sconv_commit_cap_c1024` | 19748 | 176 | 2.14 | `loom-op` | `func.call` (assign) | `loom-else`, `loom-field` |
| `g_row_scale_f16` | 17589 | 159 | 1.93 | `loom-op` | `scf.for` (assign) | `loom-field` |
| `g_ink_rms_norm_plane_f16` | 18912 | 152 | 1.84 | `loom-op` | `vector.splatf` (assign) | `loom-else`, `loom-field` |
| `g_ink_rms_norm_plane_f16_lv` | 82704 | 152 | 1.84 | `loom-op` | `scalar.cmpi` (assign) | `loom-else`, `loom-field` |
| `g_row_scale_f16_live_lv` | 82996 | 144 | 1.75 | `loom-op` | `scalar.cmpi` (assign) | `loom-else`, `loom-field` |
| `g_mv_q8_0_k2304_pair_t16_q8` | 6218 | 136 | 1.65 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_mv_q8_0_k2304_pair_t8_q8` | 5545 | 136 | 1.65 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_ink_bf16_proj` | 19360 | 128 | 1.55 | `loom-field` | `index.add` (defbody) | `loom-dtype`, `loom-else`, `loom-op` |
| `g_ink_mix2` | 18227 | 124 | 1.51 | `loom-op` | `vector.splatf` (assign) | `loom-else`, `loom-field` |
| `g_quant_q8` | 708 | 114 | 1.38 | `loom-field` | `index.add` (defbody) | `loom-op` |
| `g_ink_sconv_stat_c2304` | 20041 | 104 | 1.26 | `loom-op` | `scalar.cmpi` (assign) | `loom-else`, `loom-field` |
| `g_mv_q8_0_k3072_q8_r1` | 7376 | 99 | 1.20 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_mv_q8_0_k3072_t16_q8` | 8352 | 99 | 1.20 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_mv_q8_0_k3072_t4_q8_r1` | 7573 | 99 | 1.20 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_mv_q8_0_k3072_t8_q8` | 7885 | 99 | 1.20 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g16_ink_attn_combine_listed` | 31713 | 96 | 1.17 | `loom-field` | `defarg:buffer` (signature) | `loom-else`, `loom-op` |
| `g_ink_attn_combine_l1` | 23757 | 96 | 1.17 | `loom-yz` | `kernel.workgroup.id<z>` (axis) | `loom-else`, `loom-field`, `loom-op` |
| `g_ink_attn_combine_l1_merge` | 23870 | 96 | 1.17 | `loom-op` | `vector.splatf` (assign) | `loom-else`, `loom-field` |
| `g_ink_concat_rms_lv` | 83470 | 96 | 1.17 | `loom-op` | `scalar.cmpi` (assign) | `loom-field` |
| `g_ink_moe_topk` | 19427 | 96 | 1.17 | `loom-op` | `scalar.logisticf` (assign) | `loom-else`, `loom-field` |
| `g_ink_qr_prep` | 23259 | 96 | 1.17 | `loom-op` | `kernel.subgroup.id` (assign) | `loom-else`, `loom-field` |
| `g_ink_sconv_commit_c2304` | 20189 | 96 | 1.17 | `loom-op` | `func.call` (assign) | `loom-else`, `loom-field` |
| `g_ink_sconv_commit_cap_c2304` | 20291 | 96 | 1.17 | `loom-op` | `func.call` (assign) | `loom-else`, `loom-field` |
| `g_moe_bucket` | 42803 | 96 | 1.17 | `loom-op` | `buffer.alloca` (assign) | `loom-else`, `loom-field` |
| `g_moe_combine` | 43011 | 96 | 1.17 | `loom-op` | `scalar.fmaf` (assign) | — |
| `g_moe_route_tr_live` | 42268 | 96 | 1.17 | `loom-field` | `index.add` (defbody) | `loom-op` |
| `g_mv_f32_k2304_r1` | 16932 | 96 | 1.17 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_mv_f32_k2304_t4_r1` | 17041 | 96 | 1.17 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_row_scale_f16_tiles` | 42927 | 96 | 1.17 | `loom-op` | `scalar.cmpi` (assign) | `loom-field` |
| `g_ink_add` | 18194 | 88 | 1.07 | `loom-op` | `vector.addf` (assign) | — |
| `g_ink_moe_dn_nvfp4_w1_k1152_r4` | 23030 | 88 | 1.07 | `loom-op` | `vector.splati` (assign) | `loom-dtype`, `loom-else`, `loom-field` |
| `g_ink_moe_gu_nvfp4_w1_k2304_r4` | 22561 | 88 | 1.07 | `loom-op` | `vector.splati` (assign) | `loom-dtype`, `loom-else`, `loom-field` |
| `g_ink_sconvt_stat_add_c2304` | 22133 | 88 | 1.07 | `loom-op` | `scalar.cmpi` (assign) | `loom-else`, `loom-field` |
| `g_ink_sconvt_stat_add_c2304_lv` | 22287 | 88 | 1.07 | `loom-op` | `scalar.cmpi` (assign) | `loom-else`, `loom-field` |
| `g16_ink_attn_split_listed_swa` | 40040 | 80 | 0.97 | `loom-field` | `defarg:buffer` (signature) | `loom-else`, `loom-op`, `loom-yz` |
| `g_ink_attn_split_swa` | 22434 | 80 | 0.97 | `loom-yz` | `kernel.workgroup.id<z>` (axis) | `loom-field`, `loom-op` |
| `g_ink_attn_split_swa_span` | 24743 | 80 | 0.97 | `loom-yz` | `kernel.workgroup.id<z>` (axis) | `loom-else`, `loom-field`, `loom-op` |
| `g_ink_sconv1_swa_kv_prep_store` | 20572 | 80 | 0.97 | `loom-op` | `kernel.subgroup.id` (assign) | `loom-else`, `loom-field` |
| `g_ink_sconv_commit_c1024` | 19646 | 80 | 0.97 | `loom-op` | `func.call` (assign) | `loom-else`, `loom-field` |
| `g_ink_swa_commit` | 21270 | 80 | 0.97 | `loom-op` | `kernel.subgroup.id` (assign) | `loom-field` |
| `g_ink_mix3` | 18331 | 72 | 0.87 | `loom-op` | `vector.splatf` (assign) | `loom-else`, `loom-field` |
| `g_ink_mix4` | 18489 | 68 | 0.83 | `loom-op` | `vector.splatf` (assign) | `loom-else`, `loom-field` |
| `g_ink_qr_prep_lv` | 82841 | 48 | 0.58 | `loom-op` | `scalar.cmpi` (assign) | `loom-else`, `loom-field` |
| `g_ink_sconv_commit_kv_c1024` | 21629 | 48 | 0.58 | `loom-op` | `func.call` (assign) | `loom-else`, `loom-field` |
| `g_moe_combine_sorted` | 43064 | 48 | 0.58 | `loom-field` | `scf.for` (stmt) | `loom-op` |
| `g_moe_combine_sorted_lv` | 83163 | 48 | 0.58 | `loom-op` | `scalar.cmpi` (assign) | `loom-field` |
| `g_moe_wscale` | 42770 | 44 | 0.53 | `loom-op` | `scalar.maxsi` (assign) | — |
| `g_moe_wscale_lv` | 83124 | 44 | 0.53 | `loom-op` | `scalar.cmpi` (assign) | — |
| `g_ink_kv_prep_store_swa_cur` | 21216 | 40 | 0.49 | `loom-op` | `kernel.subgroup.id` (assign) | — |
| `g_ink_kv_prep_store_swa_cur_lv` | 82936 | 40 | 0.49 | `loom-op` | `scalar.cmpi` (assign) | — |
| `g_ink_kv_prep_store_swa_ring` | 21144 | 40 | 0.49 | `loom-op` | `kernel.subgroup.id` (assign) | — |
| `g_ink_sconvt_swa_kv_prep_store` | 21331 | 40 | 0.49 | `loom-op` | `kernel.subgroup.id` (assign) | `loom-else`, `loom-field` |
| `g_ink_mix5` | 18682 | 24 | 0.29 | `loom-op` | `vector.splatf` (assign) | `loom-else`, `loom-field` |
| `g_ink_copy_slot` | 18107 | 18 | 0.22 | — | binds at op level | — |
| `g16_ink_attn_split_listed` | 31573 | 16 | 0.19 | `loom-field` | `defarg:buffer` (signature) | `loom-else`, `loom-op`, `loom-yz` |
| `g_ink_attn_split` | 23419 | 16 | 0.19 | `loom-yz` | `kernel.workgroup.id<z>` (axis) | `loom-else`, `loom-field`, `loom-op` |
| `g_ink_attn_split_span` | 23987 | 16 | 0.19 | `loom-yz` | `kernel.workgroup.id<z>` (axis) | `loom-else`, `loom-field`, `loom-op` |
| `g_ink_attn_split_span_l1` | 24441 | 16 | 0.19 | `loom-yz` | `kernel.workgroup.id<z>` (axis) | `loom-else`, `loom-field`, `loom-op` |
| `g_ink_sconv1_dyn_kv_prep_store` | 20745 | 16 | 0.19 | `loom-op` | `kernel.subgroup.id` (assign) | `loom-else`, `loom-field` |
| `g_ink_sconv1_stat_c2304` | 20425 | 16 | 0.19 | `loom-op` | `scalar.cmpi` (assign) | `loom-else`, `loom-field` |
| `g_ink_sconv_dyn_c1024` | 19880 | 16 | 0.19 | `loom-op` | `scalar.cmpi` (assign) | `loom-else`, `loom-field` |
| `g_mv_q8_0_k2304_q8` | 1277 | 15 | 0.18 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_mv_q8_0_k2304_t4_q8` | 1474 | 15 | 0.18 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_ink_copy_slot_lv` | 83088 | 9 | 0.11 | `loom-op` | `scalar.cmpi` (assign) | — |
| `g_dfl_tap` | 40491 | 8 | 0.10 | — | binds at op level | — |
| `g_ink_kv_prep_store` | 23348 | 8 | 0.10 | `loom-op` | `kernel.subgroup.id` (assign) | — |
| `g_ink_sconvt_dyn_kv_prep_store` | 21818 | 8 | 0.10 | `loom-op` | `kernel.subgroup.id` (assign) | `loom-else`, `loom-field` |
| `g_moe_dn_q8_0_q8_k1152_r4` | 43700 | 8 | 0.10 | `loom-op` | `kernel.subgroup.id` (assign) | `loom-else`, `loom-field` |
| `g_moe_gu_q8_0_fused_q8_k2304_r4` | 45149 | 8 | 0.10 | `loom-op` | `kernel.subgroup.id` (assign) | `loom-else`, `loom-field` |
| `g_dsp_add_norm` | 41832 | 6 | 0.07 | `loom-op` | `vector.splatf` (assign) | `loom-else`, `loom-field` |
| `g_ink_copy_buf` | 18079 | 6 | 0.07 | — | binds at op level | — |
| `g_gemm_q8_0_store` | 46372 | 4 | 0.05 | `loom-op` | `vector.splati` (assign) | `loom-dtype`, `loom-field` |
| `g_gemm_q8_0_store_m128` | 46720 | 4 | 0.05 | `loom-op` | `vector.splati` (assign) | `loom-dtype`, `loom-else`, `loom-field` |
| `g_gemm_q8_0_store_m128_rdna4` | 47112 | 4 | 0.05 | `loom-op` | `vector.splati` (assign) | `loom-dtype`, `loom-else`, `loom-field` |
| `g_gemm_q8_0_store_m256` | 47508 | 4 | 0.05 | `loom-op` | `vector.splati` (assign) | `loom-dtype`, `loom-else`, `loom-field` |
| `g_gemm_q8_0_store_m256_rdna4` | 47946 | 4 | 0.05 | `loom-op` | `vector.splati` (assign) | `loom-dtype`, `loom-else`, `loom-field` |
| `g_gemm_q8_0_store_rdna4` | 46544 | 4 | 0.05 | `loom-op` | `vector.splati` (assign) | `loom-dtype`, `loom-field` |
| `g_ink_slot_to_buf` | 18165 | 4 | 0.05 | — | binds at op level | — |
| `g_ink_slot_to_slot` | 18136 | 4 | 0.05 | — | binds at op level | — |
| `g_token_info` | 17470 | 4 | 0.05 | `loom-op` | `scalar.assume` (assign) | `loom-field` |
| `g_dsp_attn_combine` | 41769 | 3 | 0.04 | `loom-op` | `vector.splatf` (assign) | `loom-else`, `loom-field` |
| `g_dsp_fuse_norm` | 40516 | 3 | 0.04 | `loom-op` | `vector.splatf` (assign) | `loom-else`, `loom-field` |
| `g_dsp_qk_rope` | 41152 | 3 | 0.04 | `loom-op` | `scalar.cmpi` (assign) | `loom-else` |
| `g_head_mv_q8_p40` | 13874 | 3 | 0.04 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_head_mv_t16_q8_p40` | 15290 | 3 | 0.04 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_head_mv_t4_q8_p40` | 14131 | 3 | 0.04 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_head_mv_t8_q8_p40` | 14581 | 3 | 0.04 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_head_select` | 17655 | 3 | 0.04 | `loom-op` | `scalar.assume` (assign) | `loom-else`, `loom-field` |
| `g_ink_copy_buf_lv` | 82669 | 3 | 0.04 | `loom-op` | `scalar.cmpi` (assign) | — |
| `g_mv_q8_0_k2304_swiglu_q8` | 3031 | 3 | 0.04 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_mv_q8_0_k2304_swiglu_t16_q8` | 4388 | 3 | 0.04 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_mv_q8_0_k2304_swiglu_t4_q8` | 3282 | 3 | 0.04 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_mv_q8_0_k2304_swiglu_t8_q8` | 3716 | 3 | 0.04 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_mv_q8_0_k9216_q8_r2` | 9130 | 3 | 0.04 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_mv_q8_0_k9216_t16_q8_r32` | 10106 | 3 | 0.04 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_mv_q8_0_k9216_t4_q8_r2` | 9327 | 3 | 0.04 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_mv_q8_0_k9216_t8_q8` | 9639 | 3 | 0.04 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_attention_fallback_list` | 17876 | 2 | 0.02 | `loom-op` | `buffer.alloca` (assign) | `loom-else`, `loom-field` |
| `g_dsp_attn_split_swa` | 41323 | 2 | 0.02 | `loom-yz` | `kernel.workgroup.id<z>` (axis) | `loom-else`, `loom-field`, `loom-op` |
| `g_dsp_kv_store_swa` | 40837 | 2 | 0.02 | `loom-op` | `kernel.subgroup.id` (assign) | — |
| `g_embed` | 17522 | 2 | 0.02 | `loom-op` | `scalar.maxsi` (assign) | `loom-else`, `loom-field` |
| `g_ink_rms_norm_plane` | 19315 | 2 | 0.02 | `loom-op` | `scf.for` (assign) | `loom-field` |
| `g_ink_slot_to_buf_lv` | 83434 | 2 | 0.02 | `loom-op` | `scalar.cmpi` (assign) | — |
| `g_ink_slot_to_slot_lv` | 83398 | 2 | 0.02 | `loom-op` | `scalar.cmpi` (assign) | — |
| `g_ink_swa_fork_copy_all` | 21075 | 2 | 0.02 | `loom-op` | `kernel.subgroup.id` (assign) | `loom-dtype`, `loom-field` |
| `g_dsp_attn_split_full` | 41547 | 1 | 0.01 | `loom-yz` | `kernel.workgroup.id<z>` (axis) | `loom-else`, `loom-field`, `loom-op` |
| `g_dsp_embed` | 41055 | 1 | 0.01 | `loom-op` | `vector.splatf` (assign) | `loom-else`, `loom-field` |
| `g_dsp_kv_store_paged` | 40708 | 1 | 0.01 | `loom-op` | `kernel.subgroup.id` (assign) | — |
| `g_dsp_markov_joint` | 41898 | 1 | 0.01 | `loom-op` | `kernel.subgroup.id` (assign) | `loom-dtype`, `loom-field` |
| `g_dsp_markov_out` | 42050 | 1 | 0.01 | `loom-op` | `kernel.subgroup.id` (assign) | `loom-dtype`, `loom-field` |
| `g_dsp_markov_state` | 42012 | 1 | 0.01 | `loom-op` | `scalar.negf` (assign) | — |
| `g_dsp_prepare` | 40966 | 1 | 0.01 | `loom-op` | `scalar.cmpi` (assign) | `loom-field` |
| `g_dsp_save_frnn` | 40599 | 1 | 0.01 | `loom-op` | `vector.splatf` (assign) | `loom-else`, `loom-field` |
| `g_dsp_step_commit` | 42102 | 1 | 0.01 | `loom-op` | `scalar.cmpi` (assign) | `loom-field` |
| `g_dsp_zero_state` | 41881 | 1 | 0.01 | — | binds at op level | — |
| `g_gemm_f32_store` | 46040 | 1 | 0.01 | `loom-op` | `vector.splati` (assign) | `loom-field` |
| `g_gemm_f32_store_rdna4` | 46203 | 1 | 0.01 | `loom-op` | `vector.splati` (assign) | `loom-field` |
| `g_gemm_q8_0_swiglu` | 48388 | 1 | 0.01 | `loom-op` | `vector.splati` (assign) | `loom-dtype`, `loom-field` |
| `g_gemm_q8_0_swiglu_m128` | 48836 | 1 | 0.01 | `loom-op` | `vector.splati` (assign) | `loom-dtype`, `loom-else`, `loom-field` |
| `g_gemm_q8_0_swiglu_m128_rdna4` | 49218 | 1 | 0.01 | `loom-op` | `vector.splati` (assign) | `loom-dtype`, `loom-else`, `loom-field` |
| `g_gemm_q8_0_swiglu_m256` | 49606 | 1 | 0.01 | `loom-op` | `vector.splati` (assign) | `loom-dtype`, `loom-else`, `loom-field` |
| `g_gemm_q8_0_swiglu_m256_rdna4` | 50025 | 1 | 0.01 | `loom-op` | `vector.splati` (assign) | `loom-dtype`, `loom-else`, `loom-field` |
| `g_gemm_q8_0_swiglu_rdna4` | 48609 | 1 | 0.01 | `loom-op` | `vector.splati` (assign) | `loom-dtype`, `loom-field` |
| `g_ink_attention_flash2_partial` | 27166 | 1 | 0.01 | `loom-field` | `index.mul` (defbody) | `loom-else`, `loom-op` |
| `g_ink_attention_flash2_partial_rdna4` | 29403 | 1 | 0.01 | `loom-field` | `index.mul` (defbody) | `loom-else`, `loom-op` |
| `g_ink_attention_flash2_partial_swa` | 35487 | 1 | 0.01 | `loom-field` | `index.mul` (defbody) | `loom-else`, `loom-op` |
| `g_ink_attention_flash2_partial_swa_rdna4` | 37797 | 1 | 0.01 | `loom-field` | `index.mul` (defbody) | `loom-else`, `loom-op` |
| `g_ink_attention_flash2_swa` | 31800 | 1 | 0.01 | `loom-op` | `kernel.subgroup.broadcast` (assign) | `loom-else`, `loom-field` |
| `g_ink_attention_flash2_swa_rdna4` | 33678 | 1 | 0.01 | `loom-op` | `kernel.subgroup.broadcast` (assign) | `loom-else`, `loom-field` |
| `g_ink_attention_flash2_ts2` | 25109 | 1 | 0.01 | `loom-op` | `kernel.subgroup.broadcast` (assign) | `loom-else`, `loom-field` |
| `g_ink_attention_flash2_ts2_rdna4` | 26152 | 1 | 0.01 | `loom-op` | `kernel.subgroup.broadcast` (assign) | `loom-else`, `loom-field` |
| `g_ink_rms_norm_plane_lv` | 83533 | 1 | 0.01 | `loom-op` | `scalar.cmpi` (assign) | `loom-field` |
| `g_ink_sconv_replay_all` | 20932 | 1 | 0.01 | `loom-yz` | `kernel.workgroup.id<z>` (axis) | `loom-else`, `loom-field`, `loom-op` |
| `g_logits_export` | 40199 | 1 | 0.01 | `loom-op` | `scalar.assume` (assign) | — |
| `g_moe_gdn_nvfp4_k1152` | 43179 | 1 | 0.01 | `loom-op` | `vector.splati` (assign) | `loom-dtype`, `loom-else`, `loom-field` |
| `g_moe_gdn_nvfp4_k1152_rdna4` | 43437 | 1 | 0.01 | `loom-op` | `vector.splati` (assign) | `loom-dtype`, `loom-else`, `loom-field` |
| `g_moe_gdn_q8_0_k1152` | 43835 | 1 | 0.01 | `loom-op` | `vector.splati` (assign) | `loom-dtype`, `loom-else`, `loom-field` |
| `g_moe_gdn_q8_0_k1152_rdna4` | 44048 | 1 | 0.01 | `loom-op` | `vector.splati` (assign) | `loom-dtype`, `loom-else`, `loom-field` |
| `g_moe_ggu_nvfp4_fused_sc_k2304` | 44266 | 1 | 0.01 | `loom-op` | `vector.splati` (assign) | `loom-dtype`, `loom-else`, `loom-field` |
| `g_moe_ggu_nvfp4_fused_sc_k2304_rdna4` | 44704 | 1 | 0.01 | `loom-op` | `vector.splati` (assign) | `loom-dtype`, `loom-else`, `loom-field` |
| `g_moe_ggu_q8_0_fused_k2304` | 45350 | 1 | 0.01 | `loom-op` | `vector.splati` (assign) | `loom-dtype`, `loom-else`, `loom-field` |
| `g_moe_ggu_q8_0_fused_k2304_rdna4` | 45691 | 1 | 0.01 | `loom-op` | `vector.splati` (assign) | `loom-dtype`, `loom-else`, `loom-field` |
| `g_prep_q8_0_q4_0` | 42151 | 1 | 0.01 | `loom-field` | `index.add` (defbody) | `loom-dtype`, `loom-op` |
| `g_spec_accept` | 40338 | 1 | 0.01 | `loom-op` | `scalar.cmpi` (assign) | `loom-else`, `loom-field` |
| `g_spec_rows` | 40266 | 1 | 0.01 | `loom-op` | `scalar.assume` (assign) | `loom-field` |
| `g_head_mv_q8` | 10884 | 0 | 0.00 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_head_mv_t16_q8` | 12274 | 0 | 0.00 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_head_mv_t4_q8` | 11139 | 0 | 0.00 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_head_mv_t8_q8` | 11581 | 0 | 0.00 | `loom-field` | `index.add` (defbody) | `loom-else`, `loom-op` |
| `g_ink_add_lv` | 83284 | 0 | 0.00 | `loom-op` | `scalar.cmpi` (assign) | — |
| `g_ink_attn_combine` | 23615 | 0 | 0.00 | `loom-op` | `vector.splatf` (assign) | `loom-else`, `loom-field` |
| `g_ink_kv_prep_store_lv` | 83322 | 0 | 0.00 | `loom-op` | `scalar.cmpi` (assign) | — |

## Friction

**Unclear directions**
- "docs/39 … framing: which families are reachable and why" — `docs/39` is a theorem classification
  and says nothing about families of kernels; the reachability statements I could actually use are in
  `docs/42` ("GEMM/WMMA bodies are out of scope", "the attention family needs a z-axis and a load
  index", "the ceiling is roughly 50 % of dispatch sites") and in `docs/39`'s one line "Is anything
  blocked on the machine model? no — this campaign is configuration". I cited both and said so; a
  prompt that named the file that actually carries the claim would have saved a read.
- "which refusals block nothing that matters today" has no defined meaning of *matter*. I used
  dispatch share as the metric and said so in §1; if the intended metric was "blocks a campaign that
  is actually scheduled", the answer changes completely (§5: none blocks `docs/39`'s campaign,
  because it does not consume kernel bodies).

**Surprising defaults**
- `docs/09` §3's refusal vocabulary is stale: it lists `loom-vector` (any `vector<NxT>`), which no
  longer exists — the reader now accepts vector loads/stores and refuses with `loom-vector-elem` /
  `-stride` / `-align`. It also lists `loom-mutable` as a Reader code; it lives in `ir.py:209-256`.
  Reading the spec first and the code second costs a re-read; the spec's §11 is where the truth is.
- `kernel.barrier` and `template.apply` return `loom-field`, not `loom-op`. Any analysis that joins
  "code → kernel" (as the task asked) silently attributes 36.13 % of dispatch to a malformed-record
  code. I had to re-cut the ranking by construct to get a usable answer.
- `index.rem` refuses as `loom-op` even though `Index.mod` is already in the Lean model
  (`Model.lean:57-67`) and already emitted by `ir.py`. The cheapest 50 % of dispatch sits behind a
  missing `elif`.

**Missing tooling**
- There is no way to ask the Reader "would you accept kernel K of program P?" without hand-authoring
  a `task.json` with exact buffer shapes and one pin per launch argument. That is why this inventory
  is static and why every task-dependent code is UNKNOWN. A `loom-intake --probe PROGRAM --kernel K`
  that synthesises a task from the kernel's own views/assumes and reports the first refusal would
  have replaced the whole census script and removed the UNKNOWNs; the pieces exist (`Task`,
  `view_type`, `grid_pin`) and nothing joins them.
- No per-kernel "which ops does it use" report exists in the tree; `scripts/kernel-index.sh` gives
  lines and dispatch only. The census script in §7.2 is the missing tool, and it lived in `/tmp`
  because this task was read-only.

### Denominator, stated once

Two totals appear in this document and they are not interchangeable:

- **8,239 static launch sites** — `kernel.launch` occurrences in the program text. Used by §2.3 and the
  addendum, because a *refusal* happens per parse, so a static count is the honest denominator for
  "what will not parse".
- **5,150,787 dispatch sites** — the `launches` column of `docs/20`, i.e. how often each kernel actually
  runs. Used by the amendment's occurrence table, because that is the number that matters for "how much
  of a decode step is affected".

They differ: `index.rem` occurs in **50.14 %** of static launch sites and in **42.48 %** of
dispatch-weighted sites. Neither is wrong; a share without its denominator is. Every future table in this
file must say which one it uses, and `scripts/refusal-census.py` prints both.

## Amendment (2026-12-02, controller check): first gate is not the ceiling

The ranking above is by **first gate** — the earliest construct the Reader refuses. That is the right
measure for "what blocks parsing today", and the wrong one for "what will block tomorrow". Two numbers
per construct are therefore needed, and the difference matters enough to have been nearly missed.

Occurrence, measured independently on the same program (kernels containing the op, joined to the
`launches` column of `docs/20`; 5,150,787 sites total):

| construct | kernels | sites | share |
|---|---:|---:|---:|
| `index.cast` | 102 | 3,252,576 | **63.15 %** |
| `scf.for` | 110 | 3,225,643 | 62.62 % |
| `scalar.cmpi` | 85 | 3,201,614 | 62.16 % |
| `index.scale` | 106 | 2,780,398 | 53.98 % |
| `kernel.subgroup` | 97 | 2,734,998 | 53.10 % |
| `vector.splatf` | 98 | 2,618,678 | 50.84 % |
| `index.rem` | 83 | 2,187,970 | 42.48 % |
| `index.min` | 79 | 1,976,415 | 38.37 % |
| `kernel.barrier` | 68 | 1,756,009 | 34.09 % |
| `buffer.alloca` | 68 | 1,756,009 | 34.09 % |
| `func.call` | 83 | 1,745,436 | 33.89 % |
| `vector.mma` / `fragment.load` | 30 | 1,270,229 | **24.66 %** |

**The correction that matters:** this document reports `vector.mma` at 1.77 % because only 146 dispatch
sites are *first-gated* by it — every MMA kernel currently fails earlier on `index.cast` or `index.rem`.
That is true today and false after the cheap fixes: clearing `index.rem` and `index.cast` exposes the
fragment wall to **24.66 %** of dispatch sites, not 1.77 %.

Consequences:

1. `docs/42`'s "the ceiling is roughly 50 % of dispatch sites, GEMM/WMMA out of scope" must carry both
   numbers: MMA is 1.77 % now and 24.66 % once the bookkeeping refusals clear. A ceiling computed from
   first gates alone is an artefact of the gate ordering.
2. Fix order is unaffected — the cheapest-first ranking is still right, since a later gate cannot be
   reached until the earlier ones clear.
3. Every future inventory must state which of the two it is reporting. Reporting only "first gate" earned
   a 1.77 % figure for a construct that touches a quarter of the program.

Reproduce with:

```bash
python3 - <<'PY'
import re
prog = open('/tmp/llm.loom', errors='surrogateescape').read()
# (brace-match kernel.def blocks, join to docs/20 launches column; script in §7.2)
PY
```

---

## Addendum (2026-12-02, second): `index.rem` is accepted — measured effect

The cheapest item in §3 ("**reader-only, one elif** … Cheapest single change in the
inventory") is now done. `tmp/lark/lark_kernels/loom.py` gains `INDEX_OPS`, the
explicit map from each Loom index spelling to the `Index` constructor it lowers
to — `{"index.add": "add", "index.sub": "sub", "index.mul": "mul", "index.div":
"div", "index.rem": "mod"}` — and `index_binary(name, src_op, op)` takes the
spelling *and* the constructor instead of deriving one from the other, so every
existing refusal string is byte-identical and `index.rem` now names
`Index.mod` (`lean/Lark/Model.lean:62`, evaluated at `:168-172`). Committed in
the verifier tree as `47f8c2c43d0c185d96a2b3881cbbb160858e8a2c`; the pinned
patch `third_party/lark-patch/lark-loom-v0.patch` was regenerated from it and

```
$ ./scripts/check-patch.sh
patch completeness OK: 40 files, 13 lean/Lark modules, all carried in the patch
```

Reader-side behaviour, re-running the §7.3 probe (same synthetic heads, same
venv):

```
kernel.barrier                   loom-field     unsupported statement 'kernel.barrier'
scf.if-else                      loom-else      scf.if else blocks are outside the v0 profile
index.rem                        READ OK                         <-- was: loom-op unknown operation
index.mod (not a Loom spelling)  loom-op        unknown operation 'index.mod'
vector.splatf                    loom-op        unknown operation 'vector.splatf'
```

`index.rem` is accepted; `index.mod` — which Loom does not spell — still
refuses, and a `kernel.def` body still refuses `index.rem` with `loom-field`
(`def_constant()` accepts `index.constant` / `index.div` only, unchanged).
Reader tests: `tmp/lark/tests/test_loom.py::test_index_rem_lowers_to_index_mod`
asserts the bound term is exactly `(.mod .tid (.const (8)))` — the Lean
`Index.mod` application — and evaluates it through the machine;
`::test_index_rem_operand_and_type_checks_are_kept` keeps `8.5` and an unknown
name refusing `loom-field` and `: offset` refusing `loom-dtype`. The suite is
now **99 tests** (was 97), `OK`.

### What it unlocked, and what it did not

Method §7.2, run twice against the same program (`sha256 113c95b7…`,
164 `kernel.def`, 8,239 launch sites) — once with the documented
`ASSIGN_OK`, once with `index.rem` added. The script is now in the tree as
`scripts/refusal-census.py`, so this is reproducible:

```
$ sha256sum /tmp/llm.loom
113c95b7adade76d30b68366caa995cc6cb3f1c80c0caeb0553ffc9cc4238224  /tmp/llm.loom
$ python3 scripts/refusal-census.py --without index.rem --json /tmp/census-out
program=/tmp/llm.loom kernel.def=164 launch_sites=8239
```

The `before (-index.rem)` column reproduces §2.3 line for line (37 kernels /
3,247 sites / 39.41 % on `index.add`, 26 / 1,419 / 17.22 % on `scalar.cmpi`,
… , 6 / 41 / 0.50 % binding at the op level), which is the check that the
script is the same method and not a new one.

**The answer is 0.** The first-gate table is *identical* before and after: 21
buckets, every count unchanged, from `loom-field / index.add` (37, 3,247) down
to `loom-op / scalar.negf` (1, 1) and `(none)` (6, 41). No kernel's first gate
was `index.rem`, so no construct became anyone's next first gate. What did
change is only visible in the second measure the amendment asks for:

| measure | before | after |
|---|---|---|
| first gate = `index.rem` (kernels / sites) | 0 / 0 | 0 / 0 |
| occurrence of `index.rem` (kernels / sites / share) | 83 / 4,131 / 50.14 % | 0 / 0 / 0.00 % |
| `index.rem` gate entries removed | — | 455 |
| any-occurrence `loom-op` (kernels / sites) | 158 / 8,198 | 158 / 8,198 |
| kernels with no remaining gate at all | 6 | 6 |

Every `index.rem`-carrying kernel carries at least one *other* `loom-op` or
`loom-field` gate earlier in visit order, so removing its 455 `index.rem`
entries removes no kernel from the `loom-op` count. The one kernel whose gate
*sequence* changes rank is `g_dsp_embed` (1 site, `loom-op` 41,055): its second
gate moves from `index.rem` to `scf.for` at line 41080. The 83 carriers are
still blocked by:

| their actual first gate (code / construct) | carriers | sites | share |
|---|---:|---:|---:|
| `loom-field` / `index.add` (def body) | 33 | 2,812 | 34.13 % |
| `loom-op` / `vector.splati` | 24 | 216 | 2.62 % |
| `loom-op` / `kernel.subgroup.id` | 7 | 258 | 3.13 % |
| `loom-op` / `vector.splatf` | 4 | 401 | 4.87 % |
| `loom-field` / `index.mul` (def body) | 4 | 4 | 0.05 % |
| `loom-op` / `kernel.subgroup.broadcast` | 4 | 4 | 0.05 % |
| `loom-yz` / `kernel.workgroup.id<z>` | 3 | 162 | 1.97 % |
| `loom-op` / `buffer.alloca` | 1 | 96 | 1.17 % |
| `loom-op` / `scalar.cmpi` | 1 | 96 | 1.17 % |
| `loom-field` / `defarg:buffer` | 1 | 80 | 0.97 % |
| `loom-op` / `scalar.maxsi` | 1 | 2 | 0.02 % |

Consequences, in the wording the amendment demands (state which measure you are
reporting):

1. **§5's sentence "the entry price is `index.rem`, `scalar.cmpi`, subgroup ids
   and task pinning" is now half-paid and buys nothing on its own.** Paying the
   `index.rem` half moves 0 kernels; the KV family's first gate remains
   `scalar.cmpi` (832 sites, §5) and, for 33 of the 83 carriers, the def-body
   grammar (§2.4's largest lever, 39.41 %).
2. **A one-elif change cannot move a first-gate ranking when the op never ranks
   first.** This is the same trap as the MMA 1.77 %/24.66 % pair above, seen
   from the other side: the value of clearing an op is `occurrence −
   first-gate`, and for `index.rem` that gap is the whole 50.14 %.
3. **Fix order is unchanged** — as the amendment says, a later gate cannot be
   reached until the earlier ones clear. `index.rem` was worth doing because it
   is cheap and unblocks the *83* carriers once their earlier gates clear, not
   because it unblocks any kernel today.

Not measured, unchanged from §8: no `task.json` exists for any of the 164
kernels, so the task-dependent codes stay UNKNOWN, and `index.rem` accepted at
the parse level does not mean those 83 kernels now pass `grid_pin` /
`loom-launch-arg`; the reader tests prove the lowering, not the launches.

---

## Addendum (2026-12-02, third): the `kernel.def` grid grammar is widened — measured effect

Answering the "next action" the second addendum named (*"the `kernel.def` grammar (its §3
`index.add`, 37 kernels / 3,247 sites) before a single moveable kernel exists"*). The
grammar, the resolution rule and the exclusion reasons are **not** in this addendum —
they have their own document now, `docs/44-DEF-GRID-GRAMMAR.md`; this section is the
**before/after measurement** and the gate evidence, and `AGENTS.md` §6 routes
"def grid grammar" there.

| item | value |
|---|---|
| lark commit | `789f279163d660d648f37cd0ff2115ad5390e168` — `loom reader: widen the kernel.def grid grammar (docs/44)` (parent `47f8c2c`, the `index.rem` fix) |
| reader diff | `tmp/lark/lark_kernels/loom.py` +379/−50 (new `Grid` record, `grid_form()`, `resolve_grid()`, `def_constant()` rewritten onto them); `tmp/lark/tests/test_loom.py` +311/−0 (new `LoomDefGridGrammarTests`, 18 tests) |
| patch | `third_party/lark-patch/lark-loom-v0.patch` regenerated from the committed tree, sha256 `7b97ec7d9b79d284d5cd2f316c00f213608c711a723784f13d4a0a248f8bbfd4` (replaces `35320a0f0998aa2b3daef4b9bee63acb4be2856b5deb28d0ad61c900e46f8e6c`) |
| tests | `cd tmp/lark && PATH="$HOME/.elan/bin:$PATH" python3 -m unittest discover -s tests -p test_loom.py` → `Ran 117 tests in 110.3s … OK` (99 at 47f8c2c; +18). Elan must be on PATH: 8 of the 117 shell out to `lean` (AGENTS.md §5.37), and without it they error for that reason alone |

```
$ ./scripts/check-patch.sh          # the gate docs/43 §7.2 named as missing
patch completeness OK: 40 files, 13 lean/Lark modules, all carried in the patch
```

(exit 0. The same check runs as a section of `./scripts/cpu-only-check.sh`, which now
exits 0: `GATE: PASS_PUBLIC`, receipt `tmp/gate-receipt.json`.)

### The grammar, one line

Accept `const | add | sub | mul | div` over **exactly one** `kernel.def` argument plus
integer constants, fold it to `(m·arg + b)/d`, and **solve for that argument at pin time**
(`docs/44` §3–§5). Anything the fold cannot represent — a second argument, a `rem`, a
product of the argument with itself, a workgroup id, a value whose solution is not an
integer — still refuses, now mostly with `loom-def-grid` (the code `docs/43` §3 already
listed) instead of `loom-field`. **No symbolic grid is reintroduced**: `grid_pin`'s v0
"one concrete divisor, exact division, empty else" rules are untouched and the two forms
v0 accepted resolve to bit-for-bit the same value (`test_division_by_a_constant_still_pins_to_the_product`).

### Measure 1 — first gate (docs/43 §2.3 shape), def-body grammar v0 vs current

```
$ python3 scripts/refusal-census.py --program /tmp/llm.loom --def-grammar v0   # before
program=/tmp/llm.loom kernel.def=164 launch_sites=8239

=== any-occurrence by code, def-grammar=v0 (docs/43 §2.1 shape) ===
loom-op              158 kernels    8198 sites  99.50%
loom-field           138 kernels    7582 sites  92.03%
loom-else            111 kernels    6053 sites  73.47%
loom-yz               11 kernels     404 sites   4.90%
loom-dtype            27 kernels     347 sites   4.21%

$ python3 scripts/refusal-census.py --program /tmp/llm.loom                     # after
program=/tmp/llm.loom kernel.def=164 launch_sites=8239

=== any-occurrence by code, def-grammar=current (docs/43 §2.1 shape) ===
loom-op              158 kernels    8198 sites  99.50%
loom-field           136 kernels    7467 sites  90.63%
loom-else            111 kernels    6053 sites  73.47%
loom-yz               11 kernels     404 sites   4.90%
loom-dtype            27 kernels     347 sites   4.21%

=== first gate: def-body v0 vs def-body current (docs/44) ===
code         construct                           def-body v0 def-body current (docs/44)
loom-field   index.add                       37   3247 39.41%      0      0  0.00%
loom-op      scalar.cmpi                     26   1419 17.22%     26   1419 17.22%
loom-op      vector.splatf                   13    854 10.37%     14    982 11.92%
loom-op      func.call                        5    496  6.02%      5    496  6.02%
loom-op      kernel.subgroup.id              16    431  5.23%     49   3243 39.36%
loom-op      scf.for                          3    353  4.28%      3    353  4.28%
loom-yz      kernel.workgroup.id<z>           9    308  3.74%      9    308  3.74%
loom-op      vector.splati                   24    216  2.62%     25    330  4.01%
loom-field   defarg:buffer                    3    192  2.33%      3    192  2.33%
loom-op      vector.dotf                      1    192  2.33%      1    192  2.33%
loom-op      buffer.alloca                    2     98  1.19%      2     98  1.19%
loom-op      scalar.logisticf                 1     96  1.17%      1     96  1.17%
loom-op      scalar.fmaf                      1     96  1.17%      1     96  1.17%
loom-op      vector.addf                      1     88  1.07%      1     88  1.07%
loom-field   scf.for                          1     48  0.58%      2    240  2.91%
loom-op      scalar.maxsi                     2     46  0.56%      2     46  0.56%
(none)       binds at first                   6     41  0.50%      6     41  0.50%
loom-op      scalar.assume                    4      9  0.11%      5     10  0.12%
loom-op      kernel.subgroup.broadcast        4      4  0.05%      4      4  0.05%
loom-field   index.mul                        4      4  0.05%      0      0  0.00%
loom-op      scalar.negf                      1      1  0.01%      1      1  0.01%
loom-op      index.min                        0      0  0.00%      4      4  0.05%
```

(The `v0` column reproduces `docs/43` §2.3 exactly — `index.add` 37 / 3,247 / 39.41 %,
`scalar.cmpi` 26 / 1,419, `vector.splatf` 13 / 854 — which is the control that the
census still measures what the doc measured. `--def-grammar current` asks the **Reader's
own tables** (`DEF_BINOPS`, `grid_form`) instead of a second copy of the grammar inside
the script, which is the one way to stop §3 and `loom.py` drifting again.)

### What the change moved, kernel by kernel

41 kernels (3,251 sites) were first-gated by a def-body refusal under v0 — 37 `index.add`
+ 4 `index.mul`, i.e. every def-body refusal the doc counted. **All 41 moved.** Nothing
started to bind; the wall moved into the launch body, exactly as §2.4 predicts:

```
kernels whose first gate was a v0 def-body refusal: 41 (3251 sites); first gate moved for 41 of them
  g_mv_q8_0_k2304_q8_r1                          480 sites -> now loom-op/kernel.subgroup.id @line 785
  g_mv_q8_0_k2304_t4_q8_r1                       480 sites -> now loom-op/kernel.subgroup.id @line 982
  g_mv_q8_0_k2304_t8_q8                          223 sites -> now loom-op/kernel.subgroup.id @line 1803
  g_mv_q8_0_k2304_t16_q8                         223 sites -> now loom-op/kernel.subgroup.id @line 2270
  g_mv_f32_k4608_r1                              192 sites -> now loom-op/kernel.subgroup.id @line 17218
  g_mv_f32_k4608_t4_r1                           192 sites -> now loom-op/kernel.subgroup.id @line 17327
  g_ink_ctrl_apply_pre                           192 sites -> now loom-field/scf.for @line 19188
  g_mv_q8_0_k2304_pair_t8_q8                     136 sites -> now loom-op/kernel.subgroup.id @line 5562
  g_mv_q8_0_k2304_pair_t16_q8                    136 sites -> now loom-op/kernel.subgroup.id @line 6235
  g_ink_bf16_proj                                128 sites -> now loom-op/vector.splatf @line 19383
  g_quant_q8                                     114 sites -> now loom-op/vector.splati @line 725
  g_mv_q8_0_k3072_q8_r1                           99 sites -> now loom-op/kernel.subgroup.id @line 7393
  g_mv_q8_0_k3072_t4_q8_r1                        99 sites -> now loom-op/kernel.subgroup.id @line 7590
  g_mv_q8_0_k3072_t8_q8                           99 sites -> now loom-op/kernel.subgroup.id @line 7902
  g_mv_q8_0_k3072_t16_q8                          99 sites -> now loom-op/kernel.subgroup.id @line 8369
  g_mv_f32_k2304_r1                               96 sites -> now loom-op/kernel.subgroup.id @line 16949
  g_mv_f32_k2304_t4_r1                            96 sites -> now loom-op/kernel.subgroup.id @line 17058
  g_moe_route_tr_live                             96 sites -> now loom-op/kernel.subgroup.id @line 42279
  g_mv_q8_0_k2304_q8                              15 sites -> now loom-op/kernel.subgroup.id @line 1294
  g_mv_q8_0_k2304_t4_q8                           15 sites -> now loom-op/kernel.subgroup.id @line 1491
  g_mv_q8_0_k2304_swiglu_q8                        3 sites -> now loom-op/kernel.subgroup.id @line 3048
  g_mv_q8_0_k2304_swiglu_t4_q8                     3 sites -> now loom-op/kernel.subgroup.id @line 3299
  g_mv_q8_0_k2304_swiglu_t8_q8                     3 sites -> now loom-op/kernel.subgroup.id @line 3733
  g_mv_q8_0_k2304_swiglu_t16_q8                    3 sites -> now loom-op/kernel.subgroup.id @line 4405
  g_mv_q8_0_k9216_q8_r2                            3 sites -> now loom-op/kernel.subgroup.id @line 9147
  g_mv_q8_0_k9216_t4_q8_r2                         3 sites -> now loom-op/kernel.subgroup.id @line 9344
  g_mv_q8_0_k9216_t8_q8                            3 sites -> now loom-op/kernel.subgroup.id @line 9656
  g_mv_q8_0_k9216_t16_q8_r32                       3 sites -> now loom-op/kernel.subgroup.id @line 10123
  g_head_mv_q8_p40                                 3 sites -> now loom-op/kernel.subgroup.id @line 13891
  g_head_mv_t4_q8_p40                              3 sites -> now loom-op/kernel.subgroup.id @line 14148
  g_head_mv_t8_q8_p40                              3 sites -> now loom-op/kernel.subgroup.id @line 14598
  g_head_mv_t16_q8_p40                             3 sites -> now loom-op/kernel.subgroup.id @line 15307
  g_ink_attention_flash2_partial                   1 sites -> now loom-op/index.min @line 27244
  g_ink_attention_flash2_partial_rdna4             1 sites -> now loom-op/index.min @line 29481
  g_ink_attention_flash2_partial_swa               1 sites -> now loom-op/index.min @line 35565
  g_ink_attention_flash2_partial_swa_rdna4         1 sites -> now loom-op/index.min @line 37875
  g_prep_q8_0_q4_0                                 1 sites -> now loom-op/scalar.assume @line 42160
  g_head_mv_q8                                     0 sites -> now loom-op/kernel.subgroup.id @line 10901
  g_head_mv_t4_q8                                  0 sites -> now loom-op/kernel.subgroup.id @line 11156
  g_head_mv_t8_q8                                  0 sites -> now loom-op/kernel.subgroup.id @line 11598
  g_head_mv_t16_q8                                 0 sites -> now loom-op/kernel.subgroup.id @line 12291
```

33 of the 41 now first-gate on `kernel.subgroup.id`, 4 on `vector.splatf`/`vector.splati`,
4 on `index.min`, 1 on `scf.for` — all **machine-model additions** (§3.0), not grammar.
The global first-gate table's `loom-op / kernel.subgroup.id` row goes 16 kernels / 431
sites → 49 / 3,243 (5.23 % → 39.36 %): that construct is the new item #1, and it is the
next task, not this one.

### Measure 2 — occurrence (docs/43 §2.2 shape), the code that changed

| code | v0 | current | moved |
|---|---|---|---|
| `loom-field` | 138 kernels · 7,582 sites · 92.03 % | 136 kernels · 7,467 sites · 90.63 % | −2 kernels · −115 sites |

Two measures, both reported, per the first amendment's rule ("An inventory that changes
one measure and not the other is misleading"): the **first gate** moved for 41 kernels
(3,251 sites) and the **occurrence** measure moved for 2 kernels (115 sites) — the
asymmetry is the honest result. Only two of the 37 `index.add` kernels had `loom-field`
as their *only* code family once the def body stopped refusing; the rest carry launch-body
`loom-op` refusals, which the grammar change cannot touch. A section that quoted only the
occurrence table would read as "the change did almost nothing"; one that quoted only the
first-gate table would read as "the change unblocked 39 % of dispatch". Neither is true.

### Denominator — and a correction to the note's second total

The table above is computed on the **static** denominator: **8,239** `kernel.launch`
sites, from `docs/20`'s `launches` column (`awk -F'|' '/^\| `/{gsub(/ /,"",$4); s+=$4} END{print s}'`
→ 8,239, the figure §7.1 itself prints). Every percentage in the before/after tables uses
that denominator, and only that one, as §6.4 requires ("a share without its denominator is
not a claim, it is a rumour").

The note's "Denominator, stated once" table attributes a second total — **5,150,787
dispatch sites** — to *the same* `launches` column. It is not that column: 5,150,787 is
the sum of `docs/20`'s **`def line`** column (same `awk`, `$3`), i.e. source line numbers
added up. The `refs` column also sums to 8,239. So for this change the dispatch-weighted
share cannot be computed independently, and the tables above do not claim one — the
amendment's per-construct site counts (`index.cast` 3,252,576 etc.) are the same
line-number weighting, and inherit the same caveat. Recorded here rather than silently
adopted; `docs/44` carries the same note in its Friction.

### Consequences

1. `docs/43` §3's `index.add` row is closed: the def-body no longer refuses it (37 → 0
   first-gated kernels).
2. The claim "the Reader can already bind 6 kernels / 41 sites" is **unchanged** — widening
   a grammar moved the wall but bound nothing. A pinned grid is necessary, not sufficient:
   every one of those 41 kernels now stops on a launch-body op the Reader knows how to
   spell but `Lark.Index` cannot build. That is the honest limit of a grammar-only change
   and it is the reason `docs/44` §1 makes "can the Reader name the one value this
   expression takes" the deciding property instead of "is this legal Loom".
3. `scripts/refusal-census.py` gained `--def-grammar {v0,current}` (docs/43 §7.2 method)
   and now emits the §2.4 fix-class split (`machine-model addition` 99 kernels / 5,276
   sites / 64.04 %, `reader-only` 57 / 2,876 / 34.91 %, `unclassified` 2 / 46,
   `already binds` 6 / 41) — the §7.2 "Add the fix-class column" item is done.

---

## Addendum (2026-12-07, fourth): `index.scale` and `index.madd` are accepted — reader-only desugars

Steps 1–2 of the Loom-extension plan are done: the §3 `index.scale` / `index.madd`
row ("**reader-only** — `scale` is multiply-by-constant typed as `offset` …
`madd` is `add(mul(a,b),c)`") is implemented, and the §3 `index.rem` row is
corrected — it still read as pending ("Cheapest single change in the
inventory") although the second addendum had landed it on 2026-12-02
(commit `47f8c2c`). Both corrections are in the §3 table; no measurement in
this file was recomputed.

### What landed

`tmp/lark/lark_kernels/loom.py`, committed in the verifier tree as
`b07577beb6ad93a0827f63d49166e20dba8be29e` (parent `789f279`, the def-grammar
widen):

| item | where |
|---|---|
| `int32_profile()` — the nonnegative-int32 guard, moved verbatim out of `index_binary` (its refusal string there is byte-identical; the two desugars pass their Loom spelling, so a refusal names what the source said) | `loom.py:769-787` |
| `index_scale()` — two `index_value()` operands, the suffix `: index , offset -> offset` (the short `: index` is the same operation), interval = product of the operand intervals, guard, emits `node("mul", a, b)` | `loom.py:789-824` |
| `index_madd()` — three operands, emits `node("add", node("mul", a, b), c)`, interval = product plus the third, guard | `loom.py:826-856` |
| dispatch arms in `assignment()` | `loom.py:1452-1455` |

Neither op joins `INDEX_OPS` (different arity/suffix grammar) or `DEF_BINOPS`:
a `kernel.def` body still refuses both with `loom-field` (the docs/44 grammar
is untouched) — checked: `index.scale` in a def body gives
`loom-field: "unsupported kernel.def statement 'index.scale'"`. No
`Model.lean`, no `IndexEval.lean`, no new Lean module: the desugars emit the
existing `Index.mul` / `Index.add` constructors, which the machine already
interprets (`machine.py`), so there is nothing new for Lean to prove.

### The open question: does the profile guard fire above 2^31?

**Yes.** The product interval goes through the same guard as `index.mul`
(`int32_profile`), and the refusal is named — with 65536 and 65537 as the
operands, verbatim:

```
%ovf = index.scale %big1, %big2 : index, offset -> offset
  loom-symbolic-launch: "%ovf: index.scale result 4295032832..4295163906 leaves the nonnegative int32 profile"
%ovf = index.madd %big1, %big2, %big1 : index
  loom-symbolic-launch: "%ovf: index.madd result 4295098368..4295229443 leaves the nonnegative int32 profile"
```

The guard is the reader's stand-in for the offset carrier width, which the
Python SDK does not expose: what is checked is the **static interval**, not a
hardware carrier. **What this does not prove:** soundness of the desugars
beyond the int32 profile. The Lean model's exhaustive-induction guard does
not apply to a desugar (there is no new constructor to induct over); the
semantics were reviewed — `index.scale` is Loom's multiply-by-stride and
`index.madd` is `a*b+c`, both total on the nonnegative profile — not
machine-proved. A claim that the desugars preserve Loom's intended meaning at
widths outside the profile is `unsupported` here.

### Tests

`tmp/lark/tests/test_loom.py`, six new tests; suite now **123** (was 117),
`123 passed, 17 subtests passed in 123.90s` (Lean 4.19 via elan on PATH):

- `test_index_scale_lowers_to_index_mul` — readback `(.mul .tid (.const (8)))`,
  interval `[0, 72)` (`%t` ∈ [0,8), `%c8i` = [8,9); sound over-approximation —
  the greatest actual value is 56); both suffix spellings lower identically;
  machine evaluation 0 / 24 at threads 0 / 3.
- `test_index_madd_lowers_to_add_of_mul` — readback
  `(.add (.mul .tid (.const (8))) .tid)`, interval `[0, 80)`; machine
evaluation 0 / 27.
- `test_index_scale_and_madd_type_suffix_checks` — six wrong-suffix refusals,
  all `loom-dtype` (madd's scale-style suffix is refused, not misparsed).
- `test_index_scale_overflow_refused_by_profile_guard` — the two refusals above.
- `test_slot_copy_scale_stride_still_certifies_structurally` — the reduced
  slot-copy fixture with its stride rewritten to `index.scale`: node-identical
  program, identical trace, `slot-copy` shape context unchanged, and the
  rendered certificate **byte-identical** to the unmodified fixture's.
- `test_zero_state_scale_stride_recognised` — a zero-state kernel whose row
  stride is computed by `index.scale` presents exactly `add (mul bid (const
  256)) tid`, the pattern `loom_structural.py:194-200` recognises, and
  `zero_state_shape` accepts.

### What it did not move

No census was re-run, and none is needed for the first-gate table: neither op
appears in §2.3 — no kernel's first gate was `index.scale`/`index.madd` (the
§3 shares 61.25 % / 1.75 % are any-occurrence shares; the carriers sit behind
earlier gates, as with `index.rem`). One staleness note for the next census
run: `scripts/refusal-census.py` still lists both ops in `MACHINE_OPS` and not
in `ASSIGN_OPS`, so its fix-class split will under-report acceptance until its
tables are updated; the numbers in this addendum are the Reader's, not the
census's.

---

## Addendum (2026-12-07, fifth): the APU census after scale/madd/min/max — acceptance scoreboard

The fourth addendum left a staleness note (`scripts/refusal-census.py` still listed
`index.scale`/`index.madd` in `MACHINE_OPS` and not in `ASSIGN_OPS`). The Reader has
since accepted all four new ops — `index.scale`/`index.madd` as reader-only desugars
(verifier commit `b07577b`), `index.min`/`index.max` as a machine-model addition, new
`Index` constructors (verifier commit `2cef4ec`). This addendum fixes the census's
classification, adds a `--selftest`, and re-runs the census against the **deployed APU
program**. No number above this line was recomputed; the [gpu-host]-program tables stand
for [gpu-host]'s program `113c95b7…` as the dated note at the top says.

### The tool fix, and its selftest

`scripts/refusal-census.py`:

- `ASSIGN_OPS` gains `index.min`, `index.max`, `index.scale`, `index.madd` — the
  Reader's `assignment()` accepts all four in the launch body (`INDEX_OPS` now carries
  min/max; scale/madd have their own desugar arms).
- `index.scale`/`index.madd` move `MACHINE_OPS` → `READER_ONLY_OPS`: they landed as
  desugars onto the existing `Index.mul`/`Index.add` constructors, and listing them as
  machine-model under-reported acceptance (the fourth addendum's note).
  `index.min`/`index.max` stay in `MACHINE_OPS` as the class of change that landed them
  (`2cef4ec`), but since they are in `ASSIGN_OPS` they can no longer be a first gate.
- New `--selftest`: one desugared-op fixture (a kernel whose launch body uses
  `index.scale`, `index.madd`, `index.min`, `index.max` — the census must report no
  gate, and the real Reader must read it OK) and one still-refused-op fixture
  (`scalar.cmpi` — the census must report `loom-op`, and the Reader must refuse it).
  Fixture syntax is copied from the deployed program (`index.scale` at `:17`,
  `index.madd` at `:32`, `index.min` at `:899`, `scalar.cmpi` at `:311` of `c8ab834b…`).
  The Reader cross-checks run whenever the lark checkout is present and must pass; with
  no checkout they are named skips.

```
$ python3 scripts/refusal-census.py --selftest
--selftest: reader refusal census (op classification)
  [pass] ASSIGN_OPS accepts the four new ops
  [pass] index.scale/index.madd classified reader-only (b07577b desugars)
  [pass] scalar.cmpi still classified machine-model addition
  [pass] census: k_scale (desugared ops) has no gate
  [pass] census: k_cmpi (still-refused op) first gate is loom-op/scalar.cmpi -- first gate: (24, 'scalar.cmpi', 'assign', 'loom-op')
  [pass] reader cross-check: the Reader's INDEX_OPS are all in ASSIGN_OPS -- INDEX_OPS not covered: []
  [pass] reader cross-check: k_scale (accept) -- got accept
  [pass] reader cross-check: k_cmpi (refuse) -- got refuse loom-op: unknown operation 'scalar.cmpi'
selftest: 8/8 pass
```

### Program, Reader, and the two denominators

| item | value |
|---|---|
| program | `[project-home]/projects/inkling/tmp/reproduce/apu/llm.loom`, sha256 `c8ab834bde52a74fa30ee90ec4d8853adad66c04d46d9f026081bb10e9e8d6e3`, 8,017,381 B — the APU live program; the local copy was re-checked against [strix-host] by read-only `ssh … sha256sum` on 2026-12-07 21:10 UTC (same digest) |
| Reader | `tmp/lark` at `2cef4ec` (HEAD, `git status --porcelain` empty), `--def-grammar current` |
| kernels | 248 `kernel.def` (all carry `export(...)`), 199 launched, 49 with 0 sites (docs/51) |
| static launch sites | **9,093** — `grep -c 'kernel\.launch @' PROGRAM` |
| dispatch-weighted denominator | **9,093** — docs/51's `launches` column summed, and equal to the static count per kernel (the census's two launch-count sources were compared and agree exactly). This program has no measured dispatch frequency — docs/51: "`launches` is a static count in the program text, not a measured dispatch frequency" — and the historical second denominator (5,150,787) was refuted as a sum of def line numbers by the third addendum. No third denominator is invented here; for this program the two denominators coincide, so every share below is a share of 9,093. |

### Scoreboard

| state | program / reader | kernels accepted | kernels refused | sites accepted | sites refused | accepted share |
|---|---|---:|---:|---:|---:|---:|
| BEFORE — committed §2.2/§2.4 numbers (2026-12-02) | **[gpu-host]** `113c95b7…`, 164 defs / 8,239 sites, Reader before `47f8c2c`/`789f279`/`b07577b`/`2cef4ec` | 6 | 158 | 41 | 8,198 | 0.50 % |
| BEFORE — same-program control (4 ops removed from the accepted set; a counterfactual state the Reader never held) | **APU** `c8ab834b…`, Reader `2cef4ec`, def-grammar current | 6 | 242 | 40 | 9,053 | 0.44 % |
| AFTER — current (4 ops accepted) | **APU** `c8ab834b…`, Reader `2cef4ec`, def-grammar current | **7** | **241** | **56** | **9,037** | **0.62 %** |

The BEFORE row is the committed docs/43 number, labelled as such: it is a **different
program** ([gpu-host]) under an **older Reader**, so it is a historical baseline, not a
same-program control — the same-program control is the middle row. Kernels counted over
all 248 defs; over the 199 launched only, refused = 192.

What the four ops moved, measured on the deployed program (same-program control vs
current; the driver is a 10-line call of the census's own `census()` with `ASSIGN_OPS`
minus the four ops, def-grammar held at current — scratch copy at
`[user-home]/apu-refusal-census-20261207/analyze.py`):

- **First gate: 3 kernels / 112 sites.** `g_ink_attention_flash2_partial_swa` (80 sites,
  `index.min` → now `kernel.subgroup.broadcast`), `g_ink_attention_flash2_partial`
  (16 sites, `index.min` → now `kernel.subgroup.broadcast`), and `g_ink_far_zero`
  (16 sites, `index.madd` → **binds**). Net: +1 kernel / +16 sites bind.
- **Occurrence: 161 kernels / 7,057 sites (77.61 % of static sites) carried at least one
  of the four ops as a gate → 0 after.** Per-op carrier kernels before: `index.scale` 148,
  `index.min` 104, `index.madd` 37, `index.max` 6. This is the second addendum's gap
  again — first-gate movement 112 sites against occurrence clearance 7,057: the carriers
  sat behind earlier gates, exactly as with `index.rem`.
- `g_ink_far_zero` needed **both** changes to bind: its def body is
  `(index.div (index.add %tokens, 255)), 256)` (the docs/44 grammar) and its launch body
  is `index.madd`. Under either single change it stays gated (6 kernels / 40 sites bind
  in both one-change states; 7 / 56 only with both).

Fix-class split, APU program, current Reader (the §2.4 shape; the committed §2.4 row
describes [gpu-host] and is not comparable across the program change):

| class | kernels | sites | share |
|---|---:|---:|---:|
| machine-model addition | 143 | 6,231 | 68.53 % |
| reader-only | 97 | 2,806 | 30.86 % |
| already binds (task authoring only) | 7 | 56 | 0.62 % |
| unclassified | 1 | 0 | 0.00 % |

(The one unclassified kernel is `g_moe_wscale`, 0 launch sites, first gate `scalar.maxsi`
— an op in neither fix-class table; left unclassified rather than guessed, per §3.0.)

### Top 10 remaining first refusals, by dispatch-weighted share

| # | code | construct | kernels | sites | share | what it would take |
|---|---|---|---:|---:|---:|---|
| 1 | `loom-op` | `kernel.subgroup.id` | 64 | 4,375 | 48.11 % | tool says **machine-model**; §3's prose says reader-only (lane = `tid mod warp`, wave = `tid div warp`, `Geometry.warp` exists) — the disagreement is unresolved and filed below; its consumers (#9) are machine-model either way |
| 2 | `loom-op` | `scalar.cmpi` | 44 | 1,073 | 11.80 % | **machine-model** — `Predicate` compares `Index` only; a loaded i32 has no `Index` node (docs/42's "load index") |
| 3 | `loom-op` | `vector.splatf` | 39 | 721 | 7.93 % | **reader-only** — a splat is N copies of one element node; the Reader already carries vectors as element lists |
| 4 | `loom-field` | `defarg:buffer` | 11 | 576 | 6.33 % | **reader-only** — buffer-typed `kernel.def` arguments; the signature parser takes `index` only |
| 5 | `loom-op` | `func.call` | 4 | 384 | 4.22 % | **reader-only** in the §3 sense (inline the `func.def` bodies) — but the four first-gated kernels are all `g_ink_sconv_commit*`, and the address functions' bodies hit the walls in the KV section below once inlined |
| 6 | `loom-op` | `vector.splati` | 22 | 332 | 3.65 % | **reader-only** — as #3 |
| 7 | `loom-yz` | `kernel.workgroup.id<z>` | 11 | 228 | 2.51 % | **machine-model** — `Geometry` has `grid, block, warp` only; a grid z needs a third factor (docs/42) |
| 8 | `loom-op` | `scf.for` | 3 | 209 | 2.30 % | **reader-only** — a countable loop is `index`/`branch`/`jump`; fuel grows, a cost not a wall |
| 9 | `loom-op` | `kernel.subgroup.broadcast` | 5 | 208 | 2.29 % | **machine-model** — cross-lane movement; the model has per-thread `regs` only |
| 10 | `loom-dtype` | `view-dtype:bf16` | 1 | 192 | 2.11 % | **reader-only** — add `bf16` (and `i8`/`i64`) to `DTYPES` as storage widths only, the `f8E4M3` precedent |

### The KV address path, end to end: not accepted

**No — the Reader does not accept the KV address path end to end.**

- The address computation is `func.def inline @g_kv_offset8` (APU program `:37`; the APU
  program carries **no** `g_kv_offset8s` — the pair AGENTS.md §4 names is [gpu-host]'s
  program). The Reader parses exactly one `kernel.def` per invocation (`read()`:
  "expected exactly one kernel and no trailing declarations") — `func.def` bodies are
  not an input at all. The path enters kernel bodies as `func.call @g_kv_offset8`, which
  `assignment()` refuses (`loom-op`, unknown operation).
- Measured: 9 kernels call `g_kv_offset8` (88 static sites). **None first-gates on the
  call** — each refuses earlier: `g16_ink_attn_split_listed` (`defarg:buffer`),
  `g_ink_sconv1_dyn_kv_prep_store` + `g_ink_kv_prep_store` + `g_ink_attn_direct`
  (`kernel.subgroup.id`), `g_ink_attention_flash2_partial` + `g_ink_attention_flash2_ts2`
  (`kernel.subgroup.broadcast`), `g_ink_kv_prep_store_lv` (`scalar.cmpi`),
  `g_ink_attn_split_span` + `g_ink_attn_split` (`kernel.workgroup.id<z>`). The four
  kernels that DO first-gate on `func.call` are all `g_ink_sconv_commit*` (row #5).
- Even under §3's inlining fix (`func.call` reader-only), the `g_kv_offset8` body itself
  is not yet accepted, in visit order: `buffer.view %origins[…] : buffer -> view<5xi64>`
  refuses `loom-dtype` (`i64 ∉ DTYPES`; reader-only to fix, a storage width), then
  `scalar.assume %map64 … : i64` and `scalar.assume %physical32 … : i32` on **loaded**
  values refuse as machine-model (a loaded scalar has no `Index` node — docs/42's "load
  index" item), and the `index.cast`s of those loaded values are the data-dependent
  `loom-symbolic` family (§3's never-fires table). The four new ops are **not** the
  blocker on this path: `index.scale` (`:17`) and `index.madd` (`:32`) of the address
  function are now accepted; what stands between the path and acceptance is the i64 view
  dtype, the load-index item, and the signature/z-axis gates above.
- The 4 KV-family kernels that bind today (`g_ink_copy_buf`, `g_ink_copy_slot`,
  `g_ink_slot_to_slot`, `g_ink_slot_to_buf`, 32 sites) are slot copies, not the
  page-map address path.

### Commands

```bash
P=[project-home]/projects/inkling/tmp/reproduce/apu/llm.loom
sha256sum $P                                                                    # c8ab834b… (matches the pin above)
timeout 60 ssh -o BatchMode=yes [user]@192.168.6.143 \
  'sha256sum [user-home]/models/Inkling-attnv2-pool64/program/llm.loom'      # same digest, 2026-12-07 21:10 UTC
python3 scripts/refusal-census.py --selftest
# denominator 1 -- docs/51's launches column (the APU index):
python3 scripts/refusal-census.py --program $P \
  --docs20 [project-home]/docs/51-DEPLOYED-KERNEL-INDEX-APU.md \
  --json [user-home]/apu-refusal-census-20261207/after-index
#   -> program=… kernel.def=248 launch_sites=9093
# denominator 2 -- the program's own kernel.launch sites (docs20 absent -> static fallback):
python3 scripts/refusal-census.py --program $P --docs20 /nonexistent-force-static-fallback
#   -> program=… kernel.def=248 launch_sites=9093   (the two sources agree per kernel)
```

The same-program control (BEFORE row 2) is `census()` with `ASSIGN_OPS` minus
`{index.scale, index.madd, index.min, index.max}`, def-grammar held at current; the
driver is `[user-home]/apu-refusal-census-20261207/analyze.py` (scratch, outside the
tree — it imports this repo's `scripts/refusal-census.py` and re-implements nothing).

---

## Addendum (2026-12-07, sixth): `kernel.subgroup.id` is reader-only — class settled, op landed; `broadcast` stays refused (the cross-lane case)

The fifth addendum filed an unresolved disagreement: `scripts/refusal-census.py`
listed `kernel.subgroup.id` in its machine-model class while §3's prose called
it reader-only. **The prose is right; the census table was wrong, and it is
fixed here** (`scripts/refusal-census.py`, this commit: `kernel.subgroup.id`
moves `MACHINE_OPS` → `READER_ONLY_OPS` + `ASSIGN_OPS`, selftest extended). The
op itself is landed in the verifier tree (commit `0c4e5e9`, reader arm
`subgroup_id` at `lark_kernels/loom.py:1064`, dispatch at `:1602`) with the
evidence below. `kernel.subgroup.broadcast` is **not** landed: the upstream
shuffle precedent exists but is wave64/HIP-hardcoded in its theorem
statements; the one-paragraph case for what a cross-lane model would need is
the last section.

### The class verdict, with the evidence

`kernel.subgroup.id` is a **pure coordinate read**, not a collective:

- the SDK op definition is "Read the current subgroup coordinate within the
  workgroup" with the `PURE` + kernel-execution-context traits
  (`hrx_loom 0.3.0`, `loom/dialect/kernel/defs.py:891-902`,
  `kernel_subgroup_id`), and the C++ renderer lowers it inline to
  `loom::kernel::subgroup::id()` in the same statement family as
  `kernel.workitem.id` (`loom/format/cxx/renderer.py:759-779`);
- the pinned machine model already names the value: wave membership is
  `(t % g.block) / g.warp` in `Model.lean` itself — `warpThreads` at
  `:290-291` (`t / g.warp == w` over `range g.block`) and `ordered` at `:337`
  (`(a.thread % g.block) / g.warp`) — and `Index.tid` IS `t % g.block`
  (`Model.lean:159`, mirrored at `machine.py:51-52`);
- `Index.div` exists (`Model.lean:64`) and is interpreted by both machines
  (`evalIndex` `Model.lean:166-169`; `machine.py:62-80`).

So the lowering is `(.div .tid (.const 32))` — the existing `Index` algebra,
no new constructor, no new `evalIndex` case, no Lean change, no elaboration
cost: the z-axis pattern (verifier `25061c0`), not the min/max pattern
(`2cef4ec`). The census's machine-model class had no construct behind it.

**Where the wave size comes from** (the question §3 left implicit): not from
the program — no Loom spelling of the wave width exists in the program text —
and not as a free geometry parameter either. `Task.warp` (`ir.py:118`) is
validated — CUDA/PTX/Loom require `warp = 32` (`ir.py:178-179`, refusal code
`geometry`, pinned by `test_loom_tasks_pin_warp_to_32`) — and the certificate
renders that value into the geometry the machine evaluates under
(`certificate.py:660`, `geometry := <grid, block, warp>`). The constant the
reader emits is therefore exactly the geometry parameter of the certificate
that will carry the kernel; `Geometry.warp` reaches the reader through the
task. The interval is the range bound `[0, ceil(block / warp))` — the partial
final wave is why it is ceil and not floor (the model's `warpThreads` puts
threads 32..47 of a 48-thread block in wave 1) — behind the same
`int32_profile` guard every index binding passes; under the bounded profile
(block ≤ 256, `ir.py:279`) that guard cannot fire on this op, and the
reachable refusals are the result type (`index` only) and the kernel's own
`index.assume` range contract, which must cover `[0, ceil(block / warp))`.

### What landed, and the tests

Verifier tree commit `0c4e5e9` ("loom reader: accept kernel.subgroup.id as
tid / warp (reader-only)"), patch regenerated with the same recipe
(`git diff 0911ad6 HEAD`, confirmed byte-identical at `25061c0` before
re-running): 42 files, sha256 `d0549a0de475608450ee9dd97cd07e811ad0e677a17d3a9cbb1941903f4f8c59`.
`kernel.subgroup.lane.id` stays refused (`loom-op` in a launch body,
`loom-def-grid` in a def body) — its `tid mod warp` lowering onto `Index.mod`
is equally expressible and is deliberately **not** landed by this change.

Five new tests (`tests/test_loom.py`, suite 136 passed / 17 subtests, was
131): `test_subgroup_id_lowers_to_tid_div_warp` — the per-wave slot table:
every thread loads `table[t / 32]` and writes it to `dst[t]`, readback term
`(.div .tid (.const (32)))`, binding `[(div .tid (.const (32))), 0, 2)`,
race-free machine run, `dst[i] == table[i / 32]`;
`test_subgroup_id_partial_final_wave_uses_ceil` (48 threads / 2 waves);
`test_subgroup_id_range_bound_is_refused_when_the_contract_is_narrower`
(4-wave geometry, assume covering `[0, 2)` → `loom-symbolic-launch`,
"geometry domain [0, 4) is not covered by the source range predicate 0..1");
`test_subgroup_id_result_type_check`; `test_loom_tasks_pin_warp_to_32`.
No Lean changed, so there is no `#print axioms` for anything new and no
heartbeat-budget measurement to make; the certificate recheck
(`scripts/cert-check.sh kernels/slot-copy-reduced/certificates/lark`) passes
with the model digest unmoved — the checker's cache key covers the checker
source, so it re-elaborated rather than serving a hit.

The two other Lark certificates in the tree — `g_dsp_zero_state` and
`kvstore-paged-indirect` — were **already stale before this dispatch**: their
`report.json` model digests (`ee30e671…`, `965156f9…`) were recorded Nov
29-30, and `2cef4ec` (15:41 today, the min/max lane) moved the inlined model
text (`Model.lean` +15, `IndexEval.lean` +40 — both embedded by
`zero_state_model_text`, `loom_structural.py:136-160`). That lane re-rendered
slot-copy (`3e44431`) but left these two; the checker refused them
(`integrity: certificate was produced with a different model version`,
exit 2 — the design working, not a defect). Both are re-rendered here through
`lark verify` with their own committed proposals: 55-line `Main.lean` delta
each, exactly the min/max inlined text (one removed line: the `evalIndex`
div docstring 2cef4ec rewrote), inputs byte-identical, new digests
`5a8ea7a3…` / `16560d20…`, status verified, uncached cert-check re-passes
with the standard axiom set (propext / Classical.choice / Quot.sound, nothing
new). My own change moves neither digest: the Model.lean content at `25061c0`
and at `0c4e5e9` is identical (`9e35e3e9…`).

### Census before/after (APU program `c8ab834b…`, 9,093 launch sites)

| first gate | before | after |
|---|---|---|
| `kernel.subgroup.id` | 64 kernels / 4,375 sites / **48.11 %** | 0 / 0 / 0.00 % |
| `kernel.subgroup.lane.id` | 0 / 0 / 0.00 % | **64 / 4,375 / 48.11 %** |
| `kernel.subgroup.broadcast` | 5 / 208 / 2.29 % | 5 / 208 / 2.29 % (untouched) |

The move is per-kernel verified, not aggregated: all 64 carriers moved to
`lane.id`, zero other kernels changed first gate, and the occurrence measure
clears completely — 112 `kernel.subgroup.id` gate entries before, 0 after.
The scoreboard does not move: 7 kernels / 56 sites bind before and after
(no carrier lost its last gate), and the fix-class split is unchanged
(machine-model 143 / 6,231 / 68.53 %, reader-only 97 / 2,806 / 30.86 %),
because the 64 carriers simply changed which machine-model op gates them.
**The honest reading: the op is cleared, but the dispatch-weighted first
refusal transferred whole to its sibling** — the deployed kernels read
`subgroup.id` and `lane.id` adjacently (e.g. `:816-818` of `c8ab834b…`), so
`lane.id` at `tid mod warp` is the next lever, with the same 48.11 % share
and the same zero-Lean evidence (`Index.mod`, `Model.lean:65`, evaluated
`:170-173`). It is not landed here because this dispatch's scope is
`kernel.subgroup.id`; the number is the handoff.

### `kernel.subgroup.broadcast`: the precedent exists, the wire does not

Upstream does model cross-lane movement — `lean/Lark/Collective.lean`
(`LarkCollective`: `ShuffleKind` index/xor/up/down, `Cut.shuffle`,
`shuffleValues` snapshot semantics), `ShuffleTransfer.lean`,
`CollectiveGather.lean`, and the opt-in Python profile
`lark_kernels/collective.py` ("wave-shuffle-v13"). It cannot be wired to
Loom's `kernel.subgroup.broadcast` without a machine-model change, and
inventing semantics for the op is out of bounds, so it stays refused
(`loom-op`, 5 kernels / 208 sites / 2.29 % first-gated). **The case, in one
paragraph, for what a cross-lane model would need:** the pinned machine has
per-thread registers only (`State.regs : Nat → Nat → Option α`,
`Model.lean:118`) — a value read from another lane is not an `Index` or
an `Expr` the machine can evaluate, it is a second thread's register, so the
op needs an instruction class that snapshots a converged wave's registers and
distributes them (exactly what `LarkCollective.shuffleValues` does), plus a
convergence contract that defines the participating set — and the existing
implementation supplies neither at Loom's geometry: `Collective.lean` hardcodes
wave 64 in its *statements* (`:40` `64 ≤ lane`, `:50` `selected < 64`, `:54`
`g.warp ≠ 64 ∨ g.block % 64 ≠ 0 ∨ ts.length ≠ 64`, `:174` the launch guard;
`ShuffleTransfer.lean` is written over `Fin 64`), so generalizing to wave 32
re-proves the family rather than reusing it; the task boundary does not
intersect it (loom requires `warp = 32`, `ir.py:178-179`; the collective
profile requires HIP wave64 and float32, `collective.py:35-38`); and Loom's
surface adds cases the wave64 model has no answer for — `kernel.subgroup.size`
"includes inactive lanes and may exceed the workgroup's invocation count"
(`loom/dialect/kernel/defs.py:917-928`), so partial waves and the `valid`
result of `shuffle` (defs.py:948-987, `valid` at `:965`) need a
lane-participation model the bounded profile does not have. A Loom-facing
collective is therefore a new
`Instr`/`Cut` family with its own race-free and convergence proofs at
`g.warp = 32`, not an extension of `LarkCollective`; until a contract demands
it (docs/42's pattern: the work starts when a contract requires it), the 2.29 %
stays refused.

### Commands

```bash
P=[project-home]/projects/inkling/tmp/reproduce/apu/llm.loom          # c8ab834b…
python3 scripts/refusal-census.py --selftest                       # 12/12 pass
# before (committed tables) and after (this commit), same program:
python3 scripts/refusal-census.py --program $P \
  --docs20 docs/51-DEPLOYED-KERNEL-INDEX-APU.md --json <dir>
cd tmp/lark && export PATH="$HOME/.elan/bin:$PATH" TMPDIR=[user-home]/tmp
python3 -m pytest tests/test_loom.py -q                            # 136 passed
./scripts/check-patch.sh && ./scripts/check-patch.sh --selftest    # 42 files, 14 modules
./scripts/cert-check.sh kernels/slot-copy-reduced/certificates/lark
```

## Addendum (2026-12-07, seventh): the vector-literal cluster lands, and the `kernel.def` argument rule stops being duplicated

Dispatch: triage and land the remaining reader-only cluster — `vector.splatf`
(39 kernels / 721 sites / 7.93 %), `vector.splati` (22 / 332 / 3.65 %) and
`defarg:buffer` (11 / 576 / 6.33 %), ~18 % of the APU program's first
refusals. The dispatch asked each class to be decided from the SDK rather than
read off a row, because a row had been wrong the same day (sixth addendum:
`kernel.subgroup.id`). Here every row was right — all three were already
classified reader-only in both places that carry a class — so nothing was
relabelled. What was stale is the *acceptance* data: `ASSIGN_OPS` (the ops the
Reader-side script treats as parseable) listed neither vector op, and the
`index`-only def-argument rule existed as a second copy of a rule the Reader
owns. The fix is to accept the ops and to make the census ask, not to edit a label.

### The class verdicts, with the evidence

| construct | label in the sources (docs/43 §3 · `classify()`) | verdict here | deciding evidence |
|---|---|---|---|
| `vector.splatf` | reader-only (`:180` · `READER_ONLY_OPS:119`) — right | confirmed | value is an *attribute*, not a computation: `loom/dialect/vector/defs.py:514-536` (`format=[Attr("value"), COLON, ResultType("result")]`, `is_pure`, `is_constant_like → OpTrait.Constant`, `has_folder`), rendered as `loom::vector::splat<f32>({ }, 0.4472135954999579)` (`loom/format/cxx/expressions.py:1414-1440`) — N copies of one literal, no operand, no memory read |
| `vector.splati` | reader-only (`:180` · `READER_ONLY_OPS:119`) — right | confirmed | same file, `:542-564` (integer `value` attribute, same traits, same `gen_splat` path) |
| `defarg:buffer` | reader-only (`:1271` · `classify()`'s `startswith("defarg:")`) — right | confirmed | the list after `@name(...)` is `BlockArgs("config")` (`loom/dialect/kernel/defs.py:278-281`), a region whose docs allow buffer workload arguments (`:336-347`, `buffer_arg_memory_space="global"`); v0's "arguments are index only" was a scoping choice, not an SDK rule |

The pairing rules come from the same place, which is why the landing is a table
and not a guess: `dialect/vector/predicate_type.cpp:6-20` `isValidElementType`
= {i8, f8E4M3, bf16, f16, f32, i32, i64}; `vector.splatf` requires
`HasFloatElement("result")` and `vector.splati` requires
`AttrMatchesElementType("value", "result")`. So the element type — not the
literal's spelling — decides which value the vector carries.

Measured on the program itself (`apu/llm.loom` = `c8ab834b…`; the command is in
§Commands). Three different numbers describe this population and only two of
them were quoted in the dispatch: `:95` counts 13 kernels / 854 sites
*anywhere*, the fifth addendum counts 39 / 721 as a *first* gate, and the raw
source has 277 *lines*:

| op | lines | element types | distinct (literal, vector-type) pairs |
|---|---|---|---|
| `vector.splatf` | 277 | `f32` 261, `f16` 16 | 16 |
| `vector.splati` | 182 | `i32` 111, `i8` 71 | 19 |

Zero lines spell either op in a form the new grammar does not parse. Two
consequences, both priced in the tests: the `f8E4M3` vector the SDK admits is
**refused** here (0 of 277 lines, but the class boundary has to be explicit — an
f8 *value* is on the module's fail-closed list, same as `scalar.constant 1.0 :
f8E4M3`), and the 71 `vector<...xi8>` `splati` lines are **not** bought by this
change — `i8` is not in the scalar profile, so they move to
`loom-vector-elem`, i.e. to §3 row 10 (bf16/i8/i64 dtypes), a separate fix.

### What landed, and the tests

Verifier tree commits `3ef1727` (the two ops + the buffer-typed def argument)
and `c72c960` (export the accepted def-argument types so the census asks instead
of copying); patch regenerated with the standing recipe
(`git diff 0911ad6 HEAD`): 42 files, sha256
`e7ac0139d5c91b7574fc45e71ecd5a67b2a1ec3c8bde9904f8807b1981ee539c`,
`git apply --check` clean against `BASE_COMMIT` and the applied
`third_party/lark/lark_kernels/loom.py` byte-identical to `tmp/lark`'s.

**No Lean changed.** `vector.splatf`/`vector.splati` lower to
`literal(value)` — the `(.lit num den)` node the reader already builds for
`scalar.constant`, named once per lane — which is the z-axis precedent
(`25061c0`, zero Lean change) rather than the `index.min`/`index.max` precedent
(`2cef4ec`, two `Index` constructors, +0.3 % elaboration, heartbeat
610000→612000). So there is no `#print axioms` to record and no heartbeat
budget to raise; the certificate recheck
(`scripts/cert-check.sh kernels/slot-copy-reduced/certificates/lark`) passes
with the model digest unmoved.

`lark_kernels/loom.py` gains `VECTOR_LITERAL_OPS` — the explicit map
op → (literal-token grammar, element dtypes this reader may produce, the word
the SDK uses for that value domain) — one `vector_splat()` that both ops share,
and `scalar_value()`, the single lookup that replaces the `scalar_vars`-only
read `vector_store` used to do (an i32-valued vector was unrepresentable there).
`DEF_ARG_TYPES = ("index", "buffer")` now *is* the signature rule, used to build
the refusal message (byte-identical string) and read by the census. Fifteen new
tests (suite 151 passed, was 136): three acceptances whose assertions are the
machine output (`outputs() == [literal] * n` for `vector<4xf32>`,
`vector<16xf16>`, `vector<8xi32>`), six refusals (f32-typed `splatf`, f8-typed
`splatf`, non-literal `splatf` value, f32-typed `splati`, i8-typed `splati`,
`splati 4294967296` — out of the i32 range the element type supplies), and six
on the def argument (binds to the task buffer and stays out of `def_args`;
`i32`/`f64` still refuse; a mixed-type duplicate refuses; pinning a buffer
refuses; the verbatim `g16_ink_attn_combine_listed` head (`:55255-55265`) now
parses its signature and stops at the documented def-body grammar; and the same
head with a task that omits the count buffer refuses by name).

### Census before/after (APU program `c8ab834b…`, 248 defs / 9,093 launch sites)

`before` = `scripts/refusal-census.py` as committed (`b1fa161`; that file last
changed in `5c46c4b`) with the Reader at `0c4e5e9`; `after` = the working-tree
script with the Reader at `c72c960`. The two runs differ only by this change, and
the before-run output is byte-identical (same md5) to the pre-dispatch row dump
kept in the run directory
(`[user-home]/tmp/rdr-cluster-20261207/base07/current.json`).

| first gate | before | after |
|---|---|---|
| `vector.splatf` | 39 / 721 / **7.93 %** | 0 / 0 / 0.00 % (occurrence 164 / 6,736 / 74.08 % → 0) |
| `vector.splati` | 22 / 332 / **3.65 %** | 0 / 0 / 0.00 % (occurrence 73 / 3,219 / 35.40 % → 0) |
| `defarg:buffer` | 11 / 576 / **6.33 %** | 0 / 0 / 0.00 % → 11 / 576 now `loom-field/buffer.view` |
| `scalar.cmpi` | 44 / 1,073 / 11.80 % | 67 / 1,551 / 17.06 % |
| `kernel.subgroup.lane.id` | 64 / 4,375 / 48.11 % | 83 / 4,603 / 50.62 % |
| `scf.select` | 0 / 0 / 0.00 % | 1 / 218 / 2.40 % |
| `(none)` binds at first | 7 / 56 / 0.62 % | 7 / 56 / 0.62 % |

Per-kernel, not aggregated: 168 kernels changed their gate list and all 168 are
carriers of a construct this change landed (zero unexpected movers); every one
of the 39 + 22 + 11 first-gated carriers moved, and none still shows its landed
op. The 17.91 points of first-refusal share did not disappear — they moved
forward, and the scoreboard is the honest part: **the same 7 kernels bind before
and after** (`g_dfl_tap`, `g_dsp_zero_state`, `g_ink_copy_buf`,
`g_ink_copy_slot`, `g_ink_far_zero`, `g_ink_slot_to_buf`, `g_ink_slot_to_slot`).
The fix-class split moves `machine-model 68.53 % → 76.30 %`, `reader-only
30.86 % → 23.06 %`: with the reader-only ops cleared, what is left is
increasingly the class that needs Lean, which is the point of clearing this
class first. Two sites (`vector.negf`, 1 kernel) now report `unclassified` — the
census's own way of declining to guess a class it has no row for.

### The residual gate the `defarg:buffer` fix exposes, and does not remove

All 11 carriers move to `loom-field/buffer.view`, and the reason is structural:
`finish()` requires the *launch* signature's buffers to be exactly the task's
buffers in task order, while these kernels declare their buffer in the **config**
argument list and not in the launch list (`@g16_ink_attn_combine_listed(%count_buffer:
buffer) … launch(%tokens_arg: index, %list: buffer, …)` — verified for all 11:
8 `@g_moe_*` at `:3251, :3710, :4134, :4540, :4911, :5478, :5978, :6484` and 3
`@g16_ink_attn_*` at `:55115, :55255, :57745`). So a task that declares the config
buffer satisfies the signature and then fails `finish()`; a task that omits it
is refused by name at the signature. Landings that widen the def *body*
(docs/44) must decide whether config-region buffer arguments belong to that
correspondence; until then these 11 kernels are one gate deeper, not accepted.

### Commands

```bash
P=[project-home]/projects/inkling/tmp/reproduce/apu/llm.loom                # c8ab834b…
R=[user-home]/tmp/rdr-cluster-20261207                                # this dispatch's outputs
python3 scripts/refusal-census.py --selftest                             # 18/18 pass
git show 5c46c4b:scripts/refusal-census.py > tmp/census-head.py      # the before tables
python3 tmp/census-head.py  --program $P --docs20 docs/51-DEPLOYED-KERNEL-INDEX-APU.md --json $R/before-head
python3 scripts/refusal-census.py --program $P --docs20 docs/51-DEPLOYED-KERNEL-INDEX-APU.md --json $R/after
# the op/class line counts quoted above, re-runnable:
python3 - <<'EOF'
import re, collections
txt = open("[project-home]/projects/inkling/tmp/reproduce/apu/llm.loom", encoding="utf-8", errors="replace").read().split("\n")
for op in ("vector.splatf", "vector.splati"):
    rx = re.compile(rf"^\s*%\w+ = {op} (\S+) : vector<(\d+)([A-Za-z0-9]+)>")
    hits = [(m.group(1), m.group(2), m.group(3)) for l in txt if (m := rx.match(l))]
    print(op, len(hits), "lines", dict(collections.Counter(e for _, _, e in hits)), len(set(hits)), "pairs")
EOF
cd tmp/lark && git log --oneline -3        # c72c960, 3ef1727, 0c4e5e9
cd tmp/lark && export PATH="$HOME/.elan/bin:$PATH" TMPDIR=[user-home]/tmp
python3 -m unittest tests.test_loom                                     # 151 passed
./scripts/check-patch.sh                                                # 42 files, 14 modules
./scripts/cpu-only-check.sh                                             # GATE: PASS_PUBLIC
```

## Addendum (2026-12-08, eighth): `kernel.subgroup.lane.id` is reader-only — the 48 % handoff lands; the wall moves to `scalar.cmpi`

The sixth addendum landed `kernel.subgroup.id` and the dispatch-weighted first refusal
transferred whole to its sibling: `kernel.subgroup.lane.id`, "equally expressible … the
number is the handoff" (`Index.mod`, `Model.lean:65`, evaluated `:170-173`). That handoff
is landed here — verifier tree commit `2867838`, reader arm `subgroup_lane_id`, dispatch
`loom.py` assignment chain — with **zero Lean change**, the same class and the same
evidence:

- the SDK op is a pure coordinate read — "Read the current invocation coordinate within
  its subgroup", `PURE` + kernel-execution-context traits (`hrx_loom 0.3.0`,
  `loom/dialect/kernel/defs.py:930-941`, `kernel_subgroup_lane_id`), and the C++ renderer
  lowers it inline to `loom::kernel::subgroup::lane_id()` in the same statement family as
  `kernel.workitem.id` and `kernel.subgroup.id` (`loom/format/cxx/renderer.py:759-779`);
- the pinned model already names the value: `Index.tid` IS `t % g.block`
  (`Model.lean:159`, mirrored `machine.py:51-52`), `Index.mod` exists (`:65`) and is
  interpreted by both machines (`evalIndex` `:170-173` — none on a zero divisor or a
  negative operand; `machine.py:62`, residue `:71` mirror it), and wave membership is
  `t / g.warp` over `range g.block` (`warpThreads` `:290-291`), so the lane is the residue
  inside the wave: `t % g.warp`;
- the wave width reaches the reader through the task, the same channel as `subgroup.id`:
  `Task.warp` is validated to 32 for loom (`ir.py:178-179`) and the certificate renders it
  into the geometry (`certificate.py:660`, `geometry := <grid, block, warp>`).

The term is `(.mod .tid (.const 32))` — the existing `Index` algebra, no new constructor,
no new `evalIndex` case, no Lean change: the z-axis pattern (`25061c0`) / `subgroup.id`
pattern (`0c4e5e9`). The interval is the geometry-exact residue range `[0, min(block,
warp))`: `tid` ranges over `[0, block)`, so `tid % warp` takes every value below `warp`
when `block >= warp` and exactly `[0, block)` on a workgroup narrower than a wave. All
112 deployed carriers have `block >= 64` (block sizes 64/96/128/160/192/256/288/768,
resolved from each carrier's own `workgroup_size` constant), where the two readings
coincide at `[0, warp)`; the geometry-exact form is the convention the other id bindings
already follow (`workitem.id` → `[0, block)`, `subgroup.id` → `[0, ceil(block / warp))`).
The guard is the same `int32_profile`; under the bounded profile (`grid * block <= 256`,
`ir.py:277-279`) `hi <= 32` and it cannot fire. The reachable refusals are the result
type (`index` only) and the kernel's own `index.assume` range contract.

### What landed, and the tests

Verifier tree commit `2867838` ("loom reader: accept kernel.subgroup.lane.id as tid mod
warp (reader-only)"); patch regenerated with the pinned recipe (`git diff 0911ad6 HEAD`;
the recipe was re-verified byte-identical against the committed patch at `c72c960` before
re-running): **44 files, sha256 `f6feb23f4dfb9e540623d207f56752fda916c07a73df8bccc9cc9383892bba18`**.
The committed patch was stale before this lane — `865bb76` (NumericFormats, 2 files) landed
after the seventh addendum's regeneration — and this regeneration carries it:
check-patch reports 44 files / 15 lean/Lark modules (was 42 / 14), selftest rejects a
dropped module by name. `third_party/lark` re-applied from BASE; all 44 files verified
byte-identical to `tmp/lark` HEAD.

Four new tests (`tests/test_loom.py`, suite **156 passed / 17 subtests**, was 152):
`test_subgroup_lane_id_lowers_to_tid_mod_warp` — the per-lane slot table: every thread
loads `table[t % 32]` and writes it to `dst[t]`, readback term
`(.mod .tid (.const (32)))`, binding `[(mod .tid .const (32)), 0, 32)`, race-free machine
run, `dst[i] == table[i % 32]`; `test_subgroup_lane_id_partial_final_wave_wraps` (48
threads: wave 1 holds threads 32..47 at lanes 0..15 — the second wave shares the wave but
not the lane index; the bound is `min(48, 32) = 32`);
`test_subgroup_lane_id_range_bound_is_refused_when_the_contract_is_narrower` (128-thread
geometry, assume covering `[0, 16)` → `loom-symbolic-launch`, "geometry domain [0, 32)");
`test_subgroup_lane_id_result_type_check`. No Lean changed, so there is no new
`#print axioms`; the certificate recheck (`scripts/cert-check.sh
kernels/slot-copy-reduced/certificates/lark`, cache key `19e12a46…` — a true miss, the
patch moved) re-elaborated and passed, model digest unmoved, standard axiom set
(propext / Quot.sound / Classical.choice, nothing new).

### Census before/after (APU program `c8ab834b…`, 9,093 launch sites)

The sixth addendum's before-table read `lane.id` at 64 kernels / 4,375 sites / 48.11 % —
that was the state *before* the seventh addendum. Re-measured on the current tree (the
splatf/splati/defarg:buffer acceptances moved their own first-gate carriers onto
`lane.id`):

| first gate | before (current tree) | after |
|---|---|---|
| `kernel.subgroup.lane.id` | 83 kernels / 4,603 sites / **50.62 %** | 0 / 0 / 0.00 % |
| `scalar.cmpi` | 67 / 1,551 / 17.06 % | **75 / 1,818 / 19.99 %** |
| `scf.select` | 1 / 218 / 2.40 % | 31 / 1,776 / 19.53 % |
| `scalar.andi` | 10 / 192 / 2.11 % | 16 / 1,488 / 16.36 % |

Per-kernel verified, the sixth addendum's discipline: all 83 carriers moved (30 →
`scf.select`, 10 → `scalar.assume`, 8 → `scalar.cmpi`, 6 → `encoding.layout.strided`,
6 → `scalar.andi`, 5 → `scalar.xori`, 18 to other gates), zero non-carrier kernels
changed first gate, the occurrence measure cleared completely (112 `lane.id` gate entries
before, 0 after), and the scoreboard does not move (7 kernels / 56 sites bind before and
after — no carrier lost its last gate).

**The honest reading: the wall moved again, and the next first gate is `scalar.cmpi`** —
75 kernels / 1,818 sites / 19.99 %, a machine-model-class op (i32 comparison producing
i1; the sixth addendum's `broadcast` analysis is the family's precedent). The fix-class
split of first-gated sites moved with it: machine-model 186 / 6,938 (76.30 %) → 136 /
5,022 (55.23 %), reader-only 53 / 2,097 (23.06 %) → 93 / 3,985 (43.82 %), unclassified
2 / 2 → 12 / 30 (`encoding.layout.strided` among them). The remaining wall is now
majority machine-model, and the largest single reader-only-class gate left is `scf.select`
(1,776 sites, 19.53 %).

### The three documentation defects this lane also fixed

1. **Negative-zero policy divergence** (found by the fp4 lane): the widening certificate
   (`NumericFormats.widen_neg_zero : widen 8 = 0x80`, `865bb76`) and the deployed
   descriptor table (`@g_nvfp4_deq16_low`, `llm.loom:63944-63990`, independent sign OR)
   preserve the sign byte; the deployed arithmetic codebook (`llm.loom:401`, ninth entry
   reuses `%k0`) and the L1 oracle (`loom-optimized:tools/c2/apu-l1-harness-20261206/work/gen_inputs.py:201`,
   sign OR gated on `a > 0`)
   normalise to `+0`; all decode to numerical zero. Documented in the chain-gate oracle's
   own notes (`loom-optimized:tools/c2/apu-l1-harness-20261206/work/chain-gate.py`
   docstring, next to the writer's byte-exact verdict it qualifies), naming which policy
   each writer uses. No encoder or oracle behaviour changed — a change would silently
   move every existing L1 baseline.
2. **`flash2_swa` reads the GDN ring, not the fp8 KV arena** — now AGENTS.md trap 49,
   with the evidence (`llm.loom:2446-3249`: one `@g_gdn_slots` call, zero
   `@g_kv_offset8`/`@g_kv_offset`, zero `f8E4M3` views, 56 f16 views).
3. **The fp8-KV surface is 13 kernels over 3 view shapes plus far's rows** — full table
   with the record hash appended to
   `loom-optimized:tools/c2/apu-kv-fp4-20261207/NOTES.md` §7. The two docs said to state
   "2 or 3" were **not found in any tree searched** (loom-optimized docs + tools/c2,
   inkling docs + kernel-autotune + tools, lean-kernel docs + AGENTS.md); the only
   in-tree trace of the wrong number is the brief quotation §7 itself corrects, and the
   "2 kernels" sentence in §7 is a correct sub-claim about one view shape, not a surface
   claim. Recorded here rather than "corrected" against a doc that does not exist.

### Commands

```bash
P=[project-home]/projects/inkling/tmp/reproduce/apu/llm.loom                # c8ab834b…
python3 scripts/refusal-census.py --selftest                            # 22/22 pass (k_lane added)
git show HEAD:scripts/refusal-census.py > [user-home]/tmp/rc-head.py # the before tables
python3 [user-home]/tmp/rc-head.py --program $P \
  --docs20 docs/51-DEPLOYED-KERNEL-INDEX-APU.md --json [user-home]/tmp/census-lane-before
python3 scripts/refusal-census.py --program $P \
  --docs20 docs/51-DEPLOYED-KERNEL-INDEX-APU.md --json [user-home]/tmp/census-lane-after
cd tmp/lark && export PATH="$HOME/.elan/bin:$PATH" TMPDIR=[user-home]/tmp
python3 -m pytest tests/test_loom.py -q                                 # 156 passed
./scripts/check-patch.sh && ./scripts/check-patch.sh --selftest         # 44 files, 15 modules
./scripts/cert-check.sh kernels/slot-copy-reduced/certificates/lark     # VERIFIED, digest unmoved
./scripts/cpu-only-check.sh                                             # GATE: PASS_PUBLIC
```

## Addendum (2026-12-08, ninth): the census matches the reader that exists — z axis, four wrong reader-only rows, and 37 unclassified constructs

Dispatch: three defects reported by lanes, none fixed. (1) `scripts/refusal-census.py`
still gated `kernel.workgroup.id<z>` as `loom-yz` although the Reader has read the z axis
since verifier `25061c0`; (2) `READER_ONLY_OPS` carried `scalar.divf`,
`scalar.minnumf`, `scf.select`, `vector.select` with no model node behind them; (3) 37
refused constructs sat in neither class table.  **No number above this line is changed**;
where this addendum disagrees with an earlier one it says so and supersedes in place.

Tool: `--compare A.json B.json` (two `--json` dumps in, one diff out), `--classes`
(the class table with the `file:line` behind every row), `--json` rows now carry
`first_class`, and the fix-class split prints on every run instead of only under
`--without`.  `--selftest`: 86/86 (was 22/22; one class check per construct this lane
classified, plus negative controls — reverting either fix fails five named checks,
verified by re-applying both reverts to a scratch copy).

### 1. The z workgroup axis is not a gate — and it never was a machine-model op

| evidence | line |
|---|---|
| the Reader accepts `kernel.workgroup.id<z>`: the only axis check left is `axis not in {"x", "y", "z"}` | `tmp/lark/lark_kernels/loom.py:1139` |
| the z projection is `bid / (gnx*gny)` on the existing `Index.div` — no `Geometry` field, no new constructor | `loom.py:1109-1118` (`workgroup_axis()`), `lean/Lark/Model.lean:64` |
| it landed in that form | verifier commit `25061c0` ("land the z workgroup axis by decomposing the flat bid") |
| a workITEM id is still x-only, refusing `loom-yz` | `loom.py:1130` |
| Reader cross-check (paste): k_zaxis → `accept`; k_workitem_z → `loom-yz: workitem id axis must be x in v0, got z` | `--selftest` |

So the gate was removed from `scan_kernel()`, **and `kernel.workgroup.id<z>` moved
`MACHINE_OPS` → `READER_ONLY_OPS`**: §3.0's row ("a grid z needs a third factor", which the
gate was read from) was wrong.  Effect on `c8ab834b…`: **11 kernels / 228 sites / 2.51 %**
changed first gate — 10 to `loom-op/vector.splat` (80 + 80 + 32 + 16 + 16 + 2 + 1 + 0 + 0
+ 0 sites), 1 to `loom-op/func.call` (`g_ink_sconv_replay_all`).  The dispatch said "six
union kernels"; the measurement says **11 first-gate on it and 13 carry it** (`g_ink_attn_split_span_q*`,
`g_dsp_attn_split_*` and `g_ink_sconv_replay_all` are the ones a count of six misses).
Their plane counts are constants (`workgroups(%spans, %cKH, %cS)` with `%cKH = 8`,
`%cS = 64`, e.g. `llm.loom:44823`), so the Reader's remaining z exclusions — a non-constant
y/z count or an unpinned symbolic x (`loom.py:1133-1146`, `loom-symbolic-launch`) — do not
fire on any of the 11.

### 2. Four reader-only rows had no model node behind them

| construct | was | now | deciding evidence |
|---|---|---|---|
| `scalar.divf` | reader-only | machine-model | no `Binary.div` in `Model.lean:77-79`; `LarkNonlinear.Binary.div` **does** exist (`Nonlinear.lean:82-83`) and `certificate.py:94-104` already selects that model for a `bin` `div` — so no new Lean, but the certificate's model family changes, which is a decision, not a table row |
| `scalar.minnumf` | reader-only | machine-model | no `min` in either `Binary` (`Model.lean:77-79`, `Nonlinear.lean:82-83`); `0 - max(0-a, 0-b)` is exact for Int and not for floats (minnum vs min on NaN) |
| `scf.select` | reader-only | machine-model | 0 hits for `select` in `Model.lean`, `machine.py`, `ir.py`; `Expr` (`:81-86`) cannot name it, `Instr` (`:92-100`) has no phi; SDK `loom/dialect/scf/defs.py:187-216`; the Reader refuses it `loom-op` at `loom.py:1832` |
| `vector.select` | reader-only | machine-model | same missing node, per-lane; `loom/dialect/vector/defs.py` (lanewise mask, distinct from `scf.select` per `scf/defs.py:191-205`) |

**This supersedes one sentence of the eighth addendum:** "the largest single
reader-only-class gate left is `scf.select` (1,776 sites, 19.53 %)".  `scf.select` was
never reader-only — it was already the largest *machine-model* gate, and its 31 kernels /
1,776 sites changed class without changing gate.  What the eighth addendum should have
said: after `lane.id` lands, the wall is majority machine-model (72.39 % below) and the
largest reader-only gate left is `buffer.view` (11 kernels / 576 sites / 6.33 %).

### 3. The 37 unclassified constructs

The dispatch listed 16 constructs as "in neither table", of which `vector.dotf` was
already in `MACHINE_OPS`; the census's own run found **37**.  36 are now classified, 1 stays
explicitly unclassified with its reason (printed by `--classes`, and by the fix-class view
when it is a first gate).  The rule is stated once in the script header: *reader-only* =
a composition of `Model.lean`'s nodes (`Binary` add/sub/mul/max, `Index`, element lists),
*machine-model* = a value with no node there.

| class | constructs | why (short) |
|---|---|---|
| reader-only (10) | `scalar.addi/subi/muli/maxsi`, `vector.addi/subf/negf`, `vector.iota/interleave/concat` | `Binary.add/sub/mul/max` is type-generic (`Model.lean:77-79`), so an i32 op is the same node as its f32 twin; vectors are element lists, so a per-lane op is its scalar class; iota/interleave/concat are `start+i*step` and list reassembly |
| machine-model (26) | `scalar.minsi/trunci/fptosi/roundf/exp2f`, `vector.minnumf/cmpi/andi/ori/shrui/shli/divf/fptosi/roundf/sitofp/extf/fptrunc/expf/exp2f/logisticf/tanhf/siluf`, `scf.yield`, `encoding.layout.strided`, `kernel.subgroup.vote.any`, `low.invoke` | no `Binary.min`, no conversion/rounding/bitwise/transcendental node (`Model.lean:81-86` has no `un`); `scf.yield` forwards ≥1 value on all 2,232 lines (needs phi/select); `encoding.layout.strided` is a stride the flat `Location` (`:22-27`) has no place for; `vote.any` is cross-lane (`State.regs` is per-thread, `:118`); `low.invoke`'s callee is a target-pinned inline-asm body (`llm.loom:63944-63990`, `v_perm_b32`/vgprs) |
| **unclassified (1)** | `global.load` | the global (`@dsp_head_map`, `llm.loom:58294/:63801/:63871`) is declared in **no** def of the program (248 `kernel.def` + 29 `func.def` + 36 `template.def` + 1 `low.func.def`, no `global.def`), so "task buffer = reader-only" vs "new memory space" cannot be decided from the program text |

`scalar.expf`, `scalar.tanhf`, `scalar.rsqrtf` are the same shape as `vector.expf` below:
`LarkNonlinear.Unary` already carries exp/tanh/rsqrt (`Nonlinear.lean:86-87`) and
`certificate.py:94-104` already switches model on an `un` node, so their machine-model rows
are "route the lowering into a model that exists", not "add a constructor".  Their rows are
left as they are (no historical number moves); the cost note is the new information.

### Census before/after (`c8ab834b…`, Reader `802bbf7`, 248 defs / 9,093 launch sites)

Same program, same Reader, same `--def-grammar current`; only the script's tables and the
one gate changed.  Before = `git show HEAD:scripts/refusal-census.py`.

| first gate | before (head tables) | after |
|---|---|---|
| `loom-yz/kernel.workgroup.id<z>` | 11 / 228 / 2.51 % | **0 / 0 / 0.00 %** |
| `loom-op/vector.splat` | 4 / 80 / 0.88 % | 14 / 307 / 3.38 % |
| `loom-op/func.call` | 6 / 466 / 5.12 % | 7 / 467 / 5.14 % |
| every other row | unchanged | unchanged |

`--compare` pastes the per-kernel move (11 rows, no other kernel changed, no kernel
appears or disappears).  Fix-class split, same program and Reader:

| class | before | after | reconciliation |
|---|---|---|---|
| machine-model addition | 136 / 5,022 / 55.23 % | **162 / 6,582 / 72.39 %** | +31 `scf.select`, +6 `encoding.layout.strided`, −11 `workgroup.id<z>` |
| reader-only | 93 / 3,985 / 43.82 % | **79 / 2,455 / 27.00 %** | −31 `scf.select`, +11 `workgroup.id<z>`, +5 `scalar.maxsi`, +1 `vector.negf` |
| already binds | 7 / 56 / 0.62 % | 7 / 56 / 0.62 % | — |
| unclassified | 12 / 30 / 0.33 % | **0** | 6 → machine-model (`encoding.layout.strided`), 5 → reader-only (`scalar.maxsi`), 1 → reader-only (`vector.negf`) |

**The honest reading: the reader-only wall is 27.00 %, not 43.82 %.**  16.8 points of what
was counted as "reader-only" was a classification error, not work to do — the largest
single correction is `scf.select` (1,776 sites) and it needs Lean.  The z-axis correction
is the opposite direction: 228 sites of machine-model class were already reader-only.  Net:
the program's first-refusal surface is *more* machine-model than the eighth addendum said,
and the next reader-only lever is `buffer.view` at 6.33 %, not 19.53 %.

### Limitation, stated

`--compare` reports a pure reclassification only when both dumps record `first_class`; a
dump written before this change has none, so its classes are recomputed from the current
tables and the note says so.  The per-revision class split above is therefore taken from
each revision's own fix-class view, not from `--compare`.

### Commands

```bash
W=[user-home]/wt/census                                  # this lane's worktree
P=[project-home]/projects/inkling/tmp/reproduce/apu/llm.loom    # c8ab834b…
D=[user-home]/census-lane-20261208
python3 $W/scripts/refusal-census.py --selftest                             # 86/86 pass
python3 $W/scripts/refusal-census.py --classes                              # the class table + evidence
git -C $W show HEAD:scripts/refusal-census.py > $W/tmp/rc-head.py           # before tables
python3 $W/tmp/rc-head.py --program $P --docs20 $W/docs/51-DEPLOYED-KERNEL-INDEX-APU.md \
  --without index.madd --json $D/before-head                                # head revision
python3 $W/scripts/refusal-census.py --program $P --docs20 $W/docs/51-DEPLOYED-KERNEL-INDEX-APU.md \
  --without index.madd --json $D/without-madd                               # new tables
python3 $W/scripts/refusal-census.py --compare $D/before-head/current.json $D/without-madd/current.json
python3 $W/scripts/refusal-census.py --compare $D/without-madd/before-index.madd.json \
  $D/without-madd/current.json                     # --without workflow: 64 kernels move
```
