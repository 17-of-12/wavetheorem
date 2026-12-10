---
status: reference
owner: engine
---

# 36 — Deployment proof path: from certified shapes to a deployed kernel

2026-11-28. Design + measurement, no proofs, no Reader change.
Deployed program: `[project-home]/projects/inkling/tmp/reproduce/live/llm.loom`,
sha256 `113c95b7adade76d30b68366caa995cc6cb3f1c80c0caeb0553ffc9cc4238224` (verified same day,
`docs/34`). Reader: the pinned verifier tree at `tmp/lark` (rebuilt patch, 26 files / 36 Loom tests,
`docs/09` §12). Scratch for this doc: `tmp/deploy-proof-path/` (probes, tasks, curve outputs) and
`tmp/lark-cap/` (a **copy** of `lark_kernels` with only the two capacity gates lifted, for the §3
measurement; the pinned tree is untouched).

---

## 1. The honest state — with two corrections to the "toy" framing

**Correction 1: the zero-fill certificate is about a deployed kernel.** The certified
`kernels/g_dsp_zero_state/src/kernel.loom` is byte-identical (modulo comments) to the deployed
`g_dsp_zero_state` at line 41881 of `113c95b7…`. The deployed launch (line 82635) is
`@g_dsp_zero_state[%spans](%spans, %rnn_state)` — the certificate covers the `spans = 1` instance
(grid 1, block 256, 256 cells). The gap for this kernel is *parametricity* (all `spans ≥ 1`), not
kernel identity.

**Correction 2: the slot-copy certificate is a bounded specialization, not a different kernel.**
`kernels/slot-copy-reduced` keeps the deployed `g_ink_slot_to_slot`'s (line 18136) constructs —
3D launch `workgroups(%tokens, 3, 1)`, y workgroup id, masked `scf.if`, `vector<4xf32>` load/store —
and scales to the profile: 256→64 lanes, 576→96 channels, slots pinned `ss=0, ds=1`, and two named
buffers where the deployed kernel indexes in-place slots of one `bank` view
(`%bv[%ss, %tok, %ch, %c0]`). The in-place slot is a *view index*, not a buffer offset — it needs no
new model; the two-buffer form was a capacity fit, not a model constraint.

The third certified family (hand-transcribed KV row layout) is a pure data shape with no deployed
kernel behind it. Everything that *computes* — quant, norm, GEMV/MoE, sconv recurrence, attention —
is outside the profile.

## 2. The gap pinned, claim by claim

Refusal names from the current Reader (`tmp/lark/lark_kernels/loom.py`, `ir.py`). "Measured" =
refusal observed by running the Reader on a byte-exact slice of the deployed kernel with a minimal
task (probes under `tmp/deploy-proof-path/`); the rest are static, from the cited lines.

| # | Refusal | Tripped by (deployed `113c95b7…`) | Construct | Admitting it requires |
|---|---|---|---|---|
| 1 | `capacity` (grid×block ≤ 256, ≤ 4096 cells/buffer) | `g_dsp_kv_store_paged` 40708 (8,192 wgs × 256 lanes = 2.1 M threads); `g_ink_slot_to_slot` 18136 (tokens×3×256); `g_ink_sconv_stat_c1024` 19498 (tokens×4×256, 240 launches); attn span family (80+16+16 launches each) | any real launch geometry | the §4 parametric renderer. Raising the gate line alone buys nothing — §3 |
| 2 | `loom-symbolic-launch: workgroup counts must be (x, y, 1)` — **measured** (probe at gz=32) | 11 kernels with z≠1: the entire attention split/combine family (22434, 23419, 23757, 23987, 24441, 24743, 31573, 40040, 41323, 41547 — z=`%cS`=32 or `%c4`) + `g_ink_sconv_replay_all` 20932 | `workgroups(%spans, %cKH, %cS)` e.g. 24748 | generalize the §11.4 x-axis pin to constant y·z axes in the workgroup-id decomposition |
| 3 | `loom-symbolic-launch` (symbolic y not pinnable in v0) | 65 kernels with symbolic y: `%row_groups` (28, incl. the whole mv/GEMV family, e.g. 768: `workgroups(%token_groups, %row_groups, %c1)`, 96-lane `%lanes`), `%row_tiles` (22), `%chunks` (9), `%q_cnt` (4), `%rows`, `%n` | y-axis launch argument | task-pinned multi-dim grid (geometry decomposition beyond x) |
| 4 | `loom-op: kernel.subgroup.*` — **measured** (kv probe) | `g_dsp_kv_store_paged` 40718/40720 (`subgroup.id`, `subgroup.lane.id`), 40765 (`subgroup.reduce<addf>`); attn span 24760/24762, 24910 | subgroup ids and reductions | subgroup-level primitives in the machine (warp/block folds exist for CUDA/HIP; the loom surface has no subgroup id) |
| 5 | `loom-op` scalar value ops — **measured** (`scalar.cmpi` at 40730, kv probe) | kv 40730 (`cmpi`), `andi`; quant 708+ (`divf`, `cmpf`, `sitofp`, `fptrunc`); rms_norm 19218+; attn softmax (`rsqrtf`-class, 24896+) | value arithmetic in the kernel body | value ops in the loom frontend. The machine's `Ops α` has only +, −, \*, max; `divf`/`rsqrtf` must be *named* abstract rounds — a semantics change, not just an op |
| 6 | `loom-op` vector value ops — **measured** (`vector.splatf` at 24780, swa probe) | attn span 24780 (`splatf`), 24909 (`vector.dotf<reassoc\|contract>`); quant 720+ (`absf`, `reduce<maxnumf>`, `divf`, `roundf`, `fptosi`, `bitcast`, `dot4i`) | vector arithmetic beyond load/store passthrough | value-level vector ops. The current scalarizer (loom.py:897) only expands `vector.load`/`vector.store` of an adjacent run into N scalar loads |
| 7 | `loom-symbolic` (i32→index cast of a *loaded* i32) | kv 40734–40737 (`%row`, `%pos` from `%info` cells); sconv (`%span` from `%info`); attention tile count from a list (`docs/09` §11.6) | data-dependent indices — **the page mapping** | the machine's indices must carry a value read from memory: an uninterpreted index function with bounds (the page table as a `Fin`-valued function of the loaded record). The deepest model change |
| 8 | `loom-symbolic-launch: the view offset must be the pinned constant 0 in v0` (loom.py `buffer_view`) | kv 40815 (`%arena[%ko]`); sconv (`%arena[%reader]`); attn ring offsets; quant 735 (`%m_view` at computed `%m_off`) | any non-zero view offset | parametric offsets: the §11.2 layout parameter (opaque value, already bound) is the right carrier for an offset, plus bounds arithmetic over it |
| 9 | `loom-op: func.call` | kv 40742 (`@g_kv_offset`); sconv 19541+ (`@g_gdn_span`, `@g_gdn_slots`); attn span 24787/24791 | helper calls | inlining: mechanical in the Reader; the trace model must absorb the helper as segment statements. Medium |
| 10 | `loom-op: scf.for` / `loom-else` / value-carrying `scf.if` / i1 conditions | attn span 24802 (outer `%cb` loop), 24896 (inner `%k` loop carrying 12 softmax states); sconv (`scf.if %has0 -> (f32)` nested); kv `%go = scalar.andi %live, %in_c : i1` (i1 branch, 40731+); the `} else {` blocks | loops, else, branching on data values | bounded unrolling (trace grows multiplicatively — collides with §3) or loop-invariant induction (full parametric step); value-branching needs branch conditions that name memory cells |
| 11 | `loom-dtype` / `loom-op` on `f8E4M3` values | `g_ink_sconv1_swa_kv_prep_store` 20855–20857 (`fptrunc` → `vector<4xf8E4M3>`, store into `view<…xf8E4M3>`) | f8 as a *value* | storage is already admitted (`docs/09` §11.3 — the task prompt's "f8E4M3 storage refusal" is superseded). What remains: name f8 rounding as an abstract op, or a storage-only policy (no numerical claim) for the prep-store kernel |
| 12 | `loom-field` (Reader bug, **new finding**) — **measured** | kv 40729 (`%iv[%tok, 2]`); sconv (`%info_view[%token, 2]`, `[%token, 3]`) | bare decimal literal in a view-index position | one-line fix, §6 |

Geometry of the deployed program (164 `kernel.launch.config` sites, scanned): z — 153× `1`, 11×
≠1; y — 48× `1`, 51× constant >1, 65× symbolic; block — 86× 256, 39× `%lanes` (96 in the mv
family, 770), 12× 32, 10× `%clanes` (192/96 per `docs/09` §11.6), the rest ≤64.

## 3. The capacity raise, measured

Method: `tmp/lark-cap` (Reader copy, both capacity gates lifted: `ir.py` task gate,
`loom_structural.py` renderer gate); `lark verify` per point, `timeout 300`, Lean 4.19.0 (pinned
toolchain via elan), this box, 2026-11-28. Outputs under `tmp/deploy-proof-path/capcurve/`.

| family | shape (task) | threads | writes | result | wall | where it dies |
|---|---|---:|---:|---|---:|---|
| zero-fill | 1×256 (certified shape) | 256 | 256 | **VERIFIED** | 19.9 s | — |
| zero-fill | 1×512 | 512 | 512 | UNPROVED | 18.3 s | `htrace_unit`: `(deterministic) timeout at whnf`, maxHeartbeats 200 000 |
| zero-fill | 1×1024 | 1024 | 1024 | UNPROVED | 5.4 s | `htrace_unit`: **stack overflow** in elaboration |
| zero-state, deployed kernel, spans=1 | 1×256, `[1,256]` | 256 | 256 | **VERIFIED** | 19.9 s | — |
| zero-state, deployed kernel, spans=2 | 2×256, `[2,256]` | 512 | 512 | UNPROVED | >120 s | structural renderer grid-1-locked (`loom_structural.py:190`) → generic exhaustive renderer → `lark verify` Lean timeout (default 120 s, `certificate.py:697`) |
| zero-state, deployed kernel, spans=3 / 4 | 3×256 / 4×256 | 768 / 1024 | 768 / 1024 | UNPROVED | >120 s each | same |
| slot-copy | 3×3×64 (measured context) | 576 | 384 | **VERIFIED** | 98 s | — (cert of record: 58 s / 610k heartbeats, `docs/18`) |
| slot-copy | 6×3×64 | 1152 | 768 | UNPROVED | >120 s | structural renderer pinned to the measured context (384 w / 768 a, `certificate.py:219`) → generic renderer → timeout |
| attention split | any real geometry | — | — | REFUSED | 0 s | Reader ops: z≠1 → subgroup → splatf → func.call → scf.for → … (measured chain, minimal geometry) |

**What the curve says.**

1. **The 300 s rule is not the binding constraint.** 512 threads dies in 18 s on the deterministic
   200 000-heartbeat ceiling inside `whnf`; 1024 threads overflows the Lean stack in 5 s. Raising
   heartbeats or the wall clock does not buy 512 — the reduction itself does not terminate within
   the ceiling.
2. **The wall is `htrace_unit`, one obligation.** It is the `trace_equality` obligation, "computed"
   mode: `have htrace : (finalState …).trace = traceData := by rfl` — Lean evaluates the entire
   launch, thread by thread, and `decide`s over the resulting trace. Every other obligation in the
   1×512 run closed: `value_matches_spec` is axiomatically clean (propext/Quot.sound only).
3. **The value side already scales.** `fillState`/`zeroState_runFill` (Main.lean:3579) are
   parametric in the geometry; docs/35's prediction (O(1) certificate work for the value half)
   holds at 512 threads.
4. **The structural renderers are shape-locked.** Zero-state requires grid 1 and cols=block;
   slot-copy is pinned to the measured (384 writes, 768 accesses) context. The parametric lemmas
   exist and are rendered, but the renderer refuses to invoke them outside the locked shapes.
5. **Thread counts the current surface permits per family** (under the 300 s rule): zero-fill
   **256**; slot-copy **576** (the one shape); attention split **0** (refused before elaboration).

## 4. What replaces `decide` at deployment scale

`decide` over 8,192 workgroups (≈2 M threads, ~65k accesses) is hopeless — the curve above is the
arithmetic. The replacement is the shape docs/35 already built for the value side: **induction over
the lane/warp/block lists, quoting parametric lemmas, never materializing the trace.**

For the zero-state family the parametric certificate looks like this:

- **Keep, already rendered and parametric in (g : Geometry, cols):**
  `LarkZeroState.zeroAddr` / `zeroOffset` / `zeroOffset_inj` / `zeroAddr_inj` /
  `zeroState_exactly_once` / `zeroOffset_surjective` (Main.lean:1585–1695);
  `zeroState_runFill` + `blocksFill` (value induction, Main.lean:3579);
  the `rowMajor_in_range` / `rowMajor_inj` / `rowMajor_exactly_once` / `rowMajorList_*` /
  `range_col_nodup` / `mem_writes` / `writers_cons` machinery (Main.lean:418–745).
- **Add (the one new piece): a trace-side induction** — a `fillTrace`-style invariant over the
  `(grid, block)` launch: after k lanes/blocks, the executed trace is exactly the first k entries
  of the parametrically-defined access list. The step cites `zeroOffset_inj` (addresses distinct)
  and `mem_writes`/`writers_cons` (trace extends by exactly one access). This is the address-side
  twin of `fillState`; same proof shape, same one-time cost class.
- **Replace, per instance:** `htrace_unit` (rfl over the launch), `bounds_in_allocation`
  (`decide` over 256 offsets), `race_free` and `segment_equivalence` (each ending in
  `have htrace … := by rfl; decide`) become instantiations: `g := ⟨spans, 256, 32⟩`,
  `bsize := spans·256`, and `simp`/`rfl` on the constants. The per-instance work is O(1) in the
  geometry; 8,192 workgroups is the same term with a different constant.
- **No machine change, no new axioms.** The machine already has `runLaunch`/`fuel`/`trace`; the
  change is in what the renderer emits and which obligation cites which lemma.

**The smallest deployed kernel that gets one: `g_dsp_zero_state` itself** (41881, byte-identical to
the certified kernel). The parametric form certifies *every* instance of the deployed launch
(`spans ≥ 1`): exactly-once zero-fill of the RNN state buffer, bounds on every offset, value = 0.0 —
a theorem about something the deployment runs, at every geometry it runs.

## 5. Ranked path

| rung | increment | theorem (operational content) | effort | what it does **not** buy |
|---|---|---|---|---|
| **1. Parametric zero-state** | the `fillTrace` address induction + renderer generalized off grid-1 (value side already parametric) | every `spans ≥ 1` instance of deployed `g_dsp_zero_state`: exactly-once + bounds + value | the one-time cost class of docs/35's fillState campaign (one inductive invariant + step lemma + renderer emission); per-instance cost drops from O(threads) to O(1) | no computing kernel; no page map; nothing that moves data |
| **2. `g_ink_slot_to_slot` at deployed geometry** (18136: 256 lanes × 3 y × tokens, 576 channels, in-place bank) | reuse rung-1 capacity fix; de-pin the slot-copy renderer's measured context (in-place slots need no model change — view index, not offset) | exactly-once slot copy of the real KV bank at the real width and geometry (4 deployed launches) | second instantiation of the same parametric machinery; smaller than rung 1 (no new invariant — `rowMajor_inj` carries the address side) | still no computation, no page map |
| **3. `g_dsp_kv_store_paged`** (40708: the page-mapped KV writer) | the first *model* changes: data-dependent index (§2.7 — page table as bounded uninterpreted function), subgroup (§2.4), i1/data-value branching (§2.10), `func.call` inlining (§2.9), parametric offset (§2.8), fp value ops incl. named rounds (§2.5) | **bounds over the 9.28 GiB arena + exactly-once over the page map** — the theorem the task names | the largest single step; each class is a separate Reader+machine change with its own tests; the page-map abstraction (§2.7) is the design risk | nothing about the attention math; the norm/quant value ops still make no numerical claim (abstract rounds) |
| **4. attention split family** | z-axis (§2.2), symbolic y (§2.3), `dotf`/fragments (§2.6), `scf.for` with carried softmax state (§2.10) | exact attention over a bounded window | beyond this program's current need; loops with carried state are the hardest rung | — |

Ordering rationale: rungs 1–2 are pure renderer/induction work on a proven surface and each
reuses the previous rung's mechanism; rung 3 pays the first model change and is where the
operational payoff (page map) lives; rung 4 is the far end.

## 6. New finding: Reader bug — bare decimal literal in view-index position

`index_value()` (loom.py, literal branch) calls `self.decimal(...)`, which **pops** the token, and
then executes `self.i += 1` — consuming one token too many. The `]` is skipped, the next token is
misread, and the kernel is refused with a spurious `loom-field: view index requires N indices`.

Reproducer (minimal, no capacity issues): `tmp/deploy-proof-path/repro_literal_idx.loom` +
`task_repro.json` — one `view.load %bv[2]`; refused. Deployed sites that trip it: kv 40729, sconv
(`%info_view[%token, 2]` / `[%token, 3]`). All certified kernels dodge it by naming `%c0`-style
constants. Fix is one line (drop the redundant `self.i += 1` on the literal branch); **not applied**
— this task is design-only. This finding belongs in the project backlog (`docs/03`), not the host
tracker.

## 7. Corrections to the task framing (measured)

- `g_dsp_kv_store_paged` is **256 lanes × tokens workgroups** (40711: `workgroup_size(%c256, 1, 1)`),
  up to 8,192 workgroups = 2,097,152 threads at the max pin — not "96 threads × 8,192 workgroups".
  The 96 belongs to the mv family's `%lanes = 96` (770) and the attention swa's `%clanes`
  (`docs/09` §11.6).
- **f8E4M3 storage is already admitted** (`docs/09` §11.3, 2026-11-25). The live refusal is f8E4M3
  as a *value* (§2.11).
- The "≤4096 cells/buffer" gate and the "≤256 threads" gate are one check (`ir.py:192`); both are
  exercised by real geometries (§2.1).
