---
status: reference
owner: engine
---

# Parameter-space sweep — the deployed program's own legal space, decided point by point

`scripts/parameter-space.py` replaces the hand-picked (program, storage, deck) triples in
`scripts/arena-pairs.json` with an enumeration of the program's **own** legal parameter space and
a static gate run over every point of it. The registry asks "is the served configuration in
bounds?" at one deck point. This asks the question the space raises: **which points of the
program's own contract space does the arena arithmetic refuse, and by what name?**

Everything below is `tested` (computed by the script on the pinned artifacts, re-runnable), not
`proved_symbolic`: the interval arithmetic is the registered gate's arithmetic
(`scripts/arena-geometry-check.py`), re-used unmodified except for two width corrections called
out in §7.

## 0. Pins

| artifact | sha256 | path |
|---|---|---|
| program | `c8ab834bde52a74fa30ee90ec4d8853adad66c04d46d9f026081bb10e9e8d6e3` | `[project-home]/projects/inkling/tmp/reproduce/apu/llm.loom` |
| storage | `5133094f7abd220a5daab1f4a352942af1086791ba7e51dea578b151e1fd173f` | `[project-home]/projects/loom-optimized/tools/c2/apu-rebase-20261206/out/loom-optimized:tools/c2/apu-rebase-20261206/out/storage.rebase-fp8.loom` |
| deck | registry entry `apu-rebase-fp8-assume-honest` (rows 4, context 196608, memory 68,719,476,736) | `scripts/arena-pairs.json` |

The program sha matches **two** registry entries (the fp8 storage and the f4e2m1 one); the sweep
matches by sha, takes the first, and records the ambiguity in the output
(`registry_ambiguous: true`). Both files at those paths are byte-identical (verified with
`sha256sum`), so the "honest" entry is the deployed program itself.

Reproduce:

```bash
cd [user-home]/wt/sweep
python3 scripts/parameter-space.py extract --json /tmp/space.json   # the parameter space
python3 scripts/parameter-space.py sweep   --json /tmp/sweep.json   # the sweep + disagreements
python3 scripts/parameter-space.py --selftest                        # negative controls
```

## 1. The three kinds of number (never mixed)

* **contract** — the program's own `index.assume` / `scalar.assume` ranges. What the program
  promises to tolerate. Enumerated per site with file:line. **893 subjects, 4,571 sites.**
* **geometry** — the storage's declared region constants (`pos_bytes`, `planes`, `block_bytes`)
  and the arena they imply at a given pool. **2 regions** (kv 1,024 B/plane ×16, draft
  2,048 B/plane ×2), declared at `loom-optimized:tools/c2/apu-rebase-20261206/out/storage.rebase-fp8.loom:20`.
* **policy** — the deck's values (rows, context, memory_bytes, per-region pools). What the service
  actually passes. A deck value outside a contract range is `DECK_OUTSIDE_ASSUME`; a contract
  range wider than the geometry is `ASSUME_ADMITS_ARENA_REFUSES`. Neither is silently corrected.

A deck value is a **policy**; an `assume` is a **contract**. The extract record tags every
parameter with which it is (`contract_or_policy`).

## 2. The space

| kind | count | where recorded |
|---|---|---|
| `index.assume` / `scalar.assume` subjects | 893 (685 with a literal interval, 208 symbolic-only) | `parameters.assume`, per-site file:line + clauses |
| launch-shape pins (`kernel.launch.config`) | 248 sites, across 232 distinct kernels | `parameters.launch_shapes` (keyed by kernel; 248 sites total) |
| bare `kernel.launch` sites (no shape pin) | 9,093 | not shape-pinned; 9,341 `kernel.launch` − 248 `.config` |
| storage regions | 2 | `parameters.storage_geometry` |
| deck policy values | rows/context/memory/pools | `parameters.deck_policy` |

The launch parameters that enter an arena address carry these contract ranges (first site shown;
the full per-site list is in the JSON):

| parameter | assume interval | contract site |
|---|---|---|
| `pool_arg` | `[16, 4194304]` (kv), `[1, 16777216]` (draft), `[1, 4194304]` | `llm.loom:1042` et al. (16 sites, 3 distinct intervals) |
| `physical32` | `[0, 134217727]` (= 2^27−1) | `llm.loom:27`, `llm.loom:54` (`g_kv_offset`) |
| `position` | `[0, 1048575]` (= 2^20−1) | `llm.loom:16` (`g_kv_offset`) |
| `layer_arg` | `[0, 7]` (arena plane/layer) and `[0, 47]` (visit index) | `llm.loom:1040` et al. (43 sites, 2 distinct intervals) |
| `kv_slot_arg` | `[0, 7]` | `llm.loom:42298` |

`layer_arg` is **not** uniform: `[0,7]` is an arena plane/layer index, `[0,47]` a layer-visit
index in non-arena kernels. The sweep uses each kernel's **own** assume as that kernel's contract;
it does not merge the two.

## 3. The reduction (the product is astronomical; this is how it is decided, not sampled)

One point = one value per assume-bounded leaf that enters one kernel's address expression. The
box for `g_ink_kv_prep_store` alone is 4.7×10^21 points. The sweep does **not** enumerate it; it
decides it completely and then enumerates witnesses:

1. **Box sup (complete for the bounds verdict).** Every assume-bounded leaf pinned at its interval
   maximum, offset evaluated by the gate's interval arithmetic. The ops in the address expressions
   (`+ − × / rem madd scale cast`) are interval-exact under SSA, so `box sup < arena` proves
   **every** point of the box legal, and `box sup ≥ arena` proves the refused set non-empty. No
   sampling is needed for the yes/no question.
2. **Witnesses (on refusal).** The all-max corner, plus per-axis refusal thresholds at two bases —
   the **deck** basis (service values for every other axis) and the **top** basis (all other axes
   at their assume max). Each verified by exact point evaluation. Monotonicity is probed per axis;
   a non-monotone axis gets a stratified interior sample and its threshold is marked `HEURISTIC`.
3. **Deck point.** One exact evaluation per kernel at the values the service passes. This is the
   point the registered pair's verdict is about; recomputed here as a cross-check of the gate.
4. **Launch shapes.** Every pinned `workgroup_size` run through a mirror of `ConfigSearch.legal`
   (§5).

**What this leaves unexercised** (stated, per the task):

* Individual interior points of a box proven legal — the sup proves them without visiting them;
  that is a proof, not a gap, but no per-point record exists for them.
* Launch-level consistency **across** kernels: a point is an assignment to the SSA leaves of one
  kernel's address expression, not a joint configuration.
* Page-map fixture contents beyond their assumed range (AGENTS.md trap 34 — the page map is an
  input; the sweep cannot know what a fixture actually contains).
* Symbolic assume bounds (`lt(%x, %blocks)` where `%blocks` is an unresolvable launch parameter)
  are recorded as symbolic, never guessed; 208 subjects are symbolic-only and are not enumerated.

## 4. Coverage

| metric | value |
|---|---|
| kernels arena-addressing | 11 |
| — boxes decided whole (sup in bounds) | 0 |
| — kernels with refused points | 9 |
| — kernels with an unbounded leaf | 2 |
| points checked | 7,311 |
| points legal | 1,459 |
| wall time | 1.81 s |

Refused by rule:

| rule | count | meaning |
|---|---|---|
| `OUT_OF_BOUNDS` | 52 | witness points (corner + per-axis thresholds) the arena refuses |
| `BOUNDS_UNBOUNDED` | 2 | an arena-address leaf carries no assume (§6.2) |
| `outside_proved_model:lane count does not divide a row's accesses (tail mask needed)` | 10 | launch-shape mirror (§5) |
| `outside_proved_model:vector width outside {4,8,16} bytes` | 11 | launch-shape mirror (§5) |

`stride_agreement: pass` — the program addresses only the strides the storage declares (1,024 and
2,048 B/plane); no `STRIDE_MISMATCH`, no `LAYOUT_SPLIT`.

## 5. Launch-shape legality (mirror of `ConfigSearch.legal`)

`ConfigSearch.lean`'s `legal`/`refusalReason` are mirrored exactly (same check order, same refusal
strings). The program pins `laneCount` (workgroup_size) and, for an arena-addressing kernel, the
row geometry; it does **not** pin `elemBytes`, `vecElems` or `rowsPerTile`, so those are swept over
ConfigSearch's own `enumerate` ranges (`elem_bytes ∈ {1,2}`, `vec_elems ∈ {1,2,4,8,16}`,
`rows_per_tile ∈ {1,2,4,8}`); a shape is legal iff **some** completion satisfies `legal`. The
deployed stride is `pos_bytes` (no padding); ConfigSearch's padded-stride axis is a tuning axis the
deployed program does not take, so it is not swept.

| verdict | shapes | meaning |
|---|---|---|
| `device_ok_no_kv_model` | 237 | non-arena kernel: the KV model has no row to tile; only the two device workgroup facts (non-empty, ≤ maxWorkgroupItems) apply, and they pass |
| `legal_in_model` | 5 | arena kernel with a legal completion (lane 32/256 store paths) |
| `outside_proved_model` | 6 | arena kernel, launchable, but no legal completion (lane 96/192 attention reads) |

The 6 `outside_proved_model` shapes (`g_ink_attn_split`, `g_ink_attn_split_span`,
`g_ink_attn_direct`, `g_ink_attention_flash2_partial`, `g_ink_attention_flash2_ts2`,
`g16_ink_attn_split_listed`) use lane 96/192, which does not divide a 1,024-element row's accesses
for **any** legal vector width. This is honest scope, not a defect: the proved model covers the
simple paged-KV store/load path, not the flash-attention tiling those kernels use. The scope label
`outside_proved_model` says exactly that — the device launches these shapes fine; the theorems do
not cover them (docs/41 claim scope).

**Scope correction made during the build:** an earlier draft labelled "workgroup is not a whole
number of waves" a *device* fact and flagged the five `lane=1` kernels (`g_dsp_prepare`,
`g_dsp_step_commit`, `g_spec_accept`, `g_spec_rows`, `g_token_info`) `device_refused`. That is
wrong: AMD launches a workgroup of any size ≥ 1 and pads the partial wave, so whole-waves is a
**model assumption**, not a hardware limit. The only true device facts are non-empty and
≤ maxWorkgroupItems. Those five kernels are now `device_ok_no_kv_model`.

## 6. The failure that matters — contract disagreements (36)

### 6.1 `ASSUME_ADMITS_ARENA_REFUSES` (34) — the program over-promises

The program's own `assume` admits points the arena arithmetic refuses. The load-bearing one is
`physical32`:

* **contract side:** `physical32 ∈ [0, 134217727]` at `llm.loom:27` and `llm.loom:54`
  (`g_kv_offset`); the same wide range is repeated at every arena-addressing kernel.
* **geometry side:** the kv region at `loom-optimized:tools/c2/apu-rebase-20261206/out/storage.rebase-fp8.loom:20` (1,024 B/plane × 16 planes,
  pool 4,194,304 → arena 68,719,476,736 B) refuses `physical32 ≥ 3,932,160` at the deck basis
  (witness last byte 68,719,477,759, i.e. 1,023 B past the arena); the draft region refuses
  `physical32 ≥ 1,048,576`.

So the program's `physical32` contract is ~34× wider than the geometry admits. **The APU (product target) is safe** — the deck passes `physical32 = 12,288` (in bounds, deck point last byte 64,625,837,055 <
arena), which is why the registered gate PASSes — but the contract over-promises: a page map
carrying a physical page ≥ 3,932,160 would address out of bounds with no diagnostic. The gate does
not catch this because it evaluates at the deck point **and** silently drops unbounded addresses
from `max_offset` (it reports the max of the evaluable ones). `position ∈ [0, 1048575]` is the same
shape of over-promise. The remaining 34 rows are the per-kernel restatements of `physical32` /
`position` / `pool_arg` / `layer_arg` / `kv_slot_arg` thresholds; the JSON lists each with both
sides' file:line.

The `layer_arg` / `pool_arg` / `position` rows reported at the **top** basis with threshold = the
axis's lo are weak: at the top basis every other axis is already at its max, so the joint point is
out of bounds regardless. The deck-basis `physical32` rows are the informative ones.

**Closed for the fp4 pair layout (§11, decision 2026-12-09-fp4-parameter-space):** the pair
program's two `physical32` assumes are narrowed to the arena's measured honest bound (kv 262,142,
draft 1,048,575); the deployed program's assumes are unchanged and this section still describes
them.

### 6.2 `BOUNDS_UNBOUNDED` (2) — an arena-address leaf with no assume

`g_ink_attn_split` (`llm.loom:44365`) and `g_ink_attn_split_span` (`llm.loom:44819`) address the
kv region through `%j`, an `scf.for` induction variable (`scf.for %j = [%c0 to %n_in_pg step %c1]`)
that carries no `index.assume`. The analyzer does not track loop structure, so `%j` is unbounded in
the raw contract. The gate's `max_offset` drops such addresses and reports the max of the evaluable
ones, so a gate PASS does **not** bound them. This is loop-bounded-but-untracked, **not** a free
launch parameter (the trap-46 class); the record separates the two
(`scf_for_induction_vars` vs `free_leaves`). No free leaves were found in this program.

### 6.3 The reverse direction — none

`DECK_OUTSIDE_ASSUME` is **0**: no value the service passes lies outside the program's own assume.
The assume is never narrower than the deck's needs, so there is no "arena admits, contract
refuses, and the service needs it" finding. (A contract narrower than the arena in general is
conservatism, not a defect; only a deck value it excludes would be one, and there are none.)

## 7. Two width corrections the sweep makes to the gate's arithmetic

The gate file is **untouched**; both corrections are local to the sweep process and are stricter,
so a refusal found here is real:

1. `f8E4M3` (the deployed fp8 spelling) is registered as 1 byte; the gate's `ELEMENT_BYTES` table
   carries only `f8E4M3FN`, so a `view<8x128xf8E4M3>` would measure 0 and fall back to width 1.
2. The gate's `type_bytes` regex handles one leading count (`8xf16` → 16) and returns `None` for a
   multidim shape (`8x128xf16`), even though its docstring promises `8x128xf16` → 2048. The
   deployed arena views are multidim (`8x128xf8E4M3`, `8x32x4xf8E4M3`, `8x2x8x16x8xf8E4M3`), so the
   gate measures every real access at width 0 → fallback 1 byte (verified: the honest triple's gate
   record carries `access_bytes: 0` for all shown addresses). The sweep measures the true span.

Neither correction changes the registered verdict (the margins are gigabytes), but both matter at a
refusal boundary, which is what the sweep is for.

## 8. Selftest with negative controls

`--selftest` builds synthetic (program, storage, deck) triples and requires the detector to fire in
**both** directions, and the honest case to be silent:

| case | control variable | expected | result |
|---|---|---|---|
| `honest-exact` | assume exactly the arena-admitted range | zero disagreements; box sup = arena−1 exactly | PASS (sup = 68,719,476,735 = arena−1) |
| `control-A-wide-assume` | pool assume **widened** to 2^31 | ≥ 1 `ASSUME_ADMITS_ARENA_REFUSES` | PASS |
| `control-B-narrow-assume` | pool assume **narrowed** below the deck's pool | ≥ 1 `DECK_OUTSIDE_ASSUME` | PASS |

A selftest case producing the wrong outcome fails the run (exit 1). The `legal`/`refusalReason`
mirror is separately checked against hand-computable configs covering every refusal string and the
`legal` outcome.

## 9. What a future program change must re-run

The sweep is deterministic and takes 1.8 s. Re-run `extract` + `sweep` (and `--selftest`) whenever
any of these changes, because every verdict above is bound to the pinned shas:

* any `index.assume` / `scalar.assume` range in the program (a widened range can turn a legal box
  into a refused one; a narrowed one can push a deck value outside the contract);
* any storage geometry constant (`pos_bytes`, `planes`, `block_bytes`, or the pool the deck derives);
* any deck value (rows, context, memory_bytes, per-region pools);
* any `kernel.launch.config workgroup_size` (the launch mirror's inputs).

A program whose sha no longer matches a registry entry will report `registry_entry: null` and fall
back to the CLI deck — that is a signal to register the new pair (add, do not edit), not to sweep
an unregistered triple and quote it as if registered.

## 10. Claim scope

`tested` — every number here is computed by `scripts/parameter-space.py` on the pinned artifacts
and is re-runnable; the selftest and the mirror sanity-check gate the tool itself. Nothing here is
`proved_symbolic`: the interval arithmetic is the registered gate's, and the `ConfigSearch.legal`
mirror is a faithful transcription of the Lean predicate, but neither is a machine-checked proof
about the deployed code object. A speed or correctness claim still needs a card window; this is a
static contract audit.

## 11. The fp4 pair layout (2026-12-09) — legal space, and the physical32 over-promise closed

The pair layout (program `565b74dee464…`, storage `697d1256462277…`; 8 plane regions of pool ×
1,104 B records, K half 528 B + V half 576 B per record) was swept under the same deck the pair
gate stages: rows 4, context 196,608, memory 68,719,476,736 B, pools **stated explicitly**
(kv 4,194,304 = the program's own pool-assume ceiling; draft 16,777,216). `memory_bytes` alone
derives pool 7,780,737, which the pool assume `[16, 4194304]` refuses — `POOL_NOT_ADMITTED`,
measured, so the deck must state the pool.

**Pre-patch** (`loom-optimized:tools/c2/apu-kv-fp4-parameter-space-20261209/records/sweep-pair-prepatch.json`,
`loom-optimized:tools/c2/apu-kv-fp4-parameter-space-20261209/`): 11 arena-addressing kernels,
9 with refused points, 36 disagreements — the same shape as §6, with the pair geometry's numbers:
`physical32` deck-basis threshold 2,097,152 (vs the deployed 3,932,160), top-basis threshold
262,143; draft region top-basis 1,048,576. The two `physical32` assumes (`range(%physical32, 0,
134217727)` at `@g_kv_offset8` line 62 and `@g_kv_offset` line 27) again over-promise by ~512×
against the deck basis.

**The change** (decision 2026-12-09-fp4-parameter-space): narrow the assumes — the over-promising
side — rather than move the arena, which is the pair layout's own contract. Two literals,
`scripts/fp4-pair-assume-honest.py` (sha-pinned to the pair program, structural site
identification, 5 negative-control selftest): kv → **262,142**, draft → **1,048,575**. The kv
bound is 262,142 and **not** 262,143: the e4m3 readers still move 1,024 B spans, and at the last
record the V access sits at record_base + 528 with width 1,024, overrunning the arena end by
447 B at slot = pool−1 (measured last byte arena + 975 at physical32 262,143, plane 15).

**Post-patch** (`loom-optimized:tools/c2/apu-kv-fp4-parameter-space-20261209/records/sweep-pair-postpatch.json`): 9/9 legal boxes, **0 refused points**,
disagreements 36 → 2 — the two survivors are the §6.2 `BOUNDS_UNBOUNDED` pair (unchanged class).
Box sup corners in bounds: kv physical32 262,142 → last byte 37,044,076,239 (arena 37,044,092,928,
margin 16,689 B); draft physical32 1,048,575 → last byte 68,719,476,735 (arena − 1 B). The APU's
12,288 stays admitted (deck points in_bounds, both regions). The arena gate re-derives PASS for
the patched program (registry `apu-kv-fp4b3-pair-assume-honest`; patched sha
`85b7313cf324…`).

**Newly legal / newly illegal against the deployed layout** (measured, fixed deck): the 1,104 B
record stride is newly legal (declared, matched; the 1,024 B stride is newly illegal — undeclared,
`STRIDE_MISMATCH`); `physical32 ∈ [2,097,152, 3,932,159]` at the deck basis and `physical32 =
262,143` at the top basis are newly illegal (the pair arena is 37.0 GB against the deployed
68.7 GB, so every admitted set is a subset — the density gain, 8,832 vs 16,384 B/token, is
unbanked unless the pool ceiling rises, a separate decision); launch shapes: 3 store kernels move
`legal_in_model` → `outside_proved_model` (the 1,104 B row is not divisible by lane 256 — the
device still launches them; the proved model does not cover them; a promotion obligation, not a
claim of this decision).

**The stride record**: `WaveTheorem.Campaign.fp4_pair_stride_consistent` (proved_symbolic, zero
axioms, audited) — P_w = P_r = 1104 reader-writer coherent over the pair region (planes 8, pool
4,194,304; `kvPairRegion_nondegenerate`, witness (0, 1)). `scripts/stride-agreement-check.py`
resolves (1104, 1104) to the pair region and cites the record; the decision record replays through
all five legs of `scripts/decision-replay.py`. Claim scope of this section: `tested` for the sweep
numbers (re-runnable, records pinned), `proved_symbolic` for the stride record only.

**Residual, stated**: the bounds are honest at the deck's pools; a launch with a smaller pool
still over-promises and no literal bound can track it (the sweep records `%pool` as symbolic and
does not enumerate it). The two `BOUNDS_UNBOUNDED` kernels are unchanged by this decision.