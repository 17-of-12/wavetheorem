---
status: reference
owner: proofs
---

# 15 — Kernel queue: what is actually live, and what proving it would take

Read 2026-11-24 from the Inkling working tree (`[project-home]/projects/inkling/`) and the R9700 host.
This is the proof queue, ordered by how close each item is to a certificate — not by how much speed
it is worth. Speed claims are from the campaign handoff and are not re-measured here.

## The state that decides everything: the winning program is not in any repository

**Current deployment state: `docs/34-DEPLOYMENT-LEDGER.md`** — the only place a deployment hash
is written down. The table below is the **2026-11-24 snapshot** (historical): as of that date the
deployed program was `3037bff8d13c…` (ledger row 8); it was since superseded by `8d6a44e7…`,
`472c4e01…`, `9bcdfe18…`, `13762314…`, `648c2f3c…`, `9a074ca9…` and `113c95b7…` (live as of 2026-11-28).

| artifact | sha256 | where it exists |
|---|---|---|
| base program (`llm.fp8.loom`) | `d30ae3eba6cc…` | working tree `work/fp8/llm.fp8.loom`; host `llm.loom.bak-c256` |
| deployed, u4_guarded | `3037bff8d13c…` | **host only** (`/opt/loom/Inkling-2-Mini-fp8kv/program/llm.loom`) |
| u4_guardoff control | `39fb7886…` | produced for the control experiment, not retained |
| earlier deploy | `8adfbef1a4a2…` | host only (`llm.loom.bak-c256base`) |

The program that is actually serving (121.12 tok/s, `3037bff8…`) has no copy in the working tree, and
its predecessor is name-mangled into a `.bak-` file. Any certificate about "the deployed kernel" has
to be bound to a hash nobody can currently check out. **Fixing this is WP-047 and it blocks Q2.**

## Q1 — C=256 split geometry (closest to provable)

`tools/c2/make_splits.py` re-parameterizes five kernels and two scratch constants; it states its own
safety property: *no kernel body is modified, every constant is a literal, so geometry patches are
text-exact*. Measured effect: 29.4 → 32.8 tok/s at 195,424 (`+11.5%`), −0.8…−3.3% at 4K–18K.

**Finding (2026-11-24, `scripts/check-split-mutation.py`):** the generator's own safety statement is
incomplete. It says the variant differs only in the geometry of *five* attention kernels; run against the
post-splice program it changes **six** — the five plus `g_ink_attn_split_span_l1`, the spliced U4 kernel,
at 13 sites (`%cS` 64→256 ×2, `%sp_id` range 0..63→0..255, `%s_eff`, six `pm_view`, three `po_view`). All
thirteen are declared *shapes* applied to an undeclared *kernel*, so the mutation is geometry-only and the
kind is benign — but the scope statement is wrong, and the deployed program therefore re-parameterized a
kernel nobody listed.

The checker refuses on this contract rather than widening its declared set to match, which is the right
behaviour: a checker that grows its allow-list to fit the artifact proves nothing. On the raw base
(`d30ae3eb`) → C=256 pair it passes with 97 sites across exactly the five declared kernels, so the two
results together locate the gap precisely.

Obligations, in the order our machinery can take them:

1. **Text-exactness** — the variant differs from the base only at the declared constant sites. Cheap to
   prove mechanically (a diff against the mutation list), and it is what makes the remaining proofs
   about *the same* kernels rather than new ones.
2. **Partition coverage** — for `C = 256` the split index assigns every key in the context exactly one
   partial, and partials are contiguous and non-overlapping (`IndexInj.rowMajorRect_nodup`,
   `srcDst_disjoint`, `KvConfig.rows_disjoint` already exist for the analogous shape).
3. **Combine reads what the producers wrote** — the combine kernel's live-row count and partial
   addresses agree with the split's writes for every live-row count 1..16
   (`UniqueWriter_of_writes_eq_map` supplies the "written once" half; the "read exactly those" half is
   new).

What is missing: a Reader path for `scf.for`-free straight-line attention kernels and `vector.mma`
handling for the reductions. Q1's kernels are large (the split kernel is not tiny), so this starts as a
same-shape reduced specialization, exactly as `g_ink_slot_to_slot` did.

## Q2 — U4 four-key unrolling (the decisive win, and the hardest precondition)

The control is what makes this worth proving: **u4_guardoff `39fb7886…` 96.97 tok/s** versus
**u4_guarded `3037bff8…` 121.12 tok/s** — identical program text, the fast body present but never
selected, indistinguishable from base C=256 (97.29). So the 1.25× is real and it is the *guard*, not a
measurement artifact.

Obligations:

1. **Guard equivalence** — for every token position the guard selects the U4 body exactly where the
   scalar body was selected. Arithmetic, and cheap.
2. **Loop unrolling equivalence** — the four-key within-page loop, kept in the original softmax order,
   produces the same values as the scalar loop for a full page, and the partial-page path (`scf.if` on
   `n_in_pg == 16`) falls back to the scalar loop for the remainder. This is symbolic-loop reasoning,
   which `docs/11` lists as research (row 15), and it is the honest blocker.
3. **Bit-exactness, not tolerance** — the campaign kept the softmax order unchanged on purpose; the
   proof should state equality, not `atol/rtol 0.005`. If the proof needs reassociation, the claim
   drops to the oracle's tolerance class and must say so.

**Correction (2026-11-24, after searching properly).** An earlier version of this section claimed the
U4 source was absent. That was wrong — it was in a nested evidence directory I had not looked in:

| artefact | path | hash / size |
|---|---|---|
| U4 kernel body | `tools/c2/results-p0p1-u4-20261123/evidence/L1_U4.body.loom` | `11456243…920d`, 18,946 B |
| U4 generator | `tools/c2/ablation/make_unroll.py` | — |
| length-1 guard wrapper | `tools/c2/ablation/mk_guarded.py` | — |
| C=256 re-parameterizer | `tools/c2/make_splits.py` | — |

Everything needed to build the winning program is in the Inkling tree. What is missing is the *result*:
no in-tree program reproduces the deployed hash, and nothing records the chain.

Measured today against the host program (`3037bff8…`, 6,054,850 B):

| starting point | what I did | result |
|---|---|---|
| `work/fp8/llm.fp8.loom` (`d30ae3eb…`, the base) | diff directly against deployed | **576 differing lines** — the changes are 25 `scf.if` + 18 `index.cmp eq` (guards) and `index.constant 256/64` (the split re-parameterization) |
| `work/llm.new.loom` | `make_splits.py … 256` | `c60c687f…`, 747 differing lines |
| `work/llm.spliced.loom` | `make_splits.py … 256` | `bff83860…`, 1,176 differing lines |

And the guard fingerprint settles direction: the deployed program contains **32** `one_per_span_`/`t ==
spans` sites; the base and both spliced candidates contain **0**. So the deployed program is
base-plus-guard-plus-C=256, and the in-tree candidates are all pre-guard.

So the gap was a documented, hash-asserted chain — and as of 2026-11-24 it exists:
`[project-home]/projects/inkling/tools/c2/reproduce_program.sh`. It was run here and reproduces the deployed
artifact exactly, asserting every intermediate:

| step | command | output hash | bytes |
|---|---|---|---|
| base | `dist/pkg/inkling-kernel-handoff/programs/llm.fp8.loom` | `d30ae3eba6cc` | — |
| 0 | `make_unroll.py body <L1 body> 4` | `11456243920d` | 18,946 |
| 1 | `make_unroll.py prog <base> <body>` | `0822c935ecae` | — |
| 2 | `make_splits.py <out> <spliced> 256` | `cc5fabc150d7` | — |
| 3 | retarget 16 span sites to `_l1` | `3567ad8fbc31` | — |
| 4 | `mk_guarded.py` | **`3037bff8d13c`** | **6,054,850** |

Order is load-bearing and the script says so: applying the split geometry before the body splice gives
`36e7106e…`, not the deployed artifact. The pre-guard retargeted program is `3567ad8fbc31`, which is
*not* the `u4_guardoff` control (`39fb7886…`) — that one is still unaccounted for, so the control's exact
provenance is the only remaining hole in the chain.

Two provenance notes this settles: the campaign handoff labels `0822c935` the "U4 body" when it is the
spliced **program** (the body is `11456243`), and its §9 "Included" list does not mention
`reproduce_program.sh` at all — the script that makes the whole artifact chain checkable.

**Consequence for the queue:** Q2 is unblocked on the binding question. A certificate can now name
`3037bff8…` and anyone can rebuild it from the base plus three transforms and check the hash. What
remains is the proof itself (guard equivalence, then unrolling equivalence).


## Q3 — the eight gfx1201 attention twins (queued, not soon)

`work/kernels/*.loom` — four families (`ts2`, `partial`, `swa`, `partial_swa`) each in a gfx11 and a
gfx1201 twin, plus `twin-manifest.json` carrying per-kernel sha256 and structural counts
(`v8f16`, `v16f16`, `interleave`, `lane_h8_i32_defs`). This manifest is the right provenance shape and
Q1/Q2 should adopt it.

These are attention kernels: `vector.mma`, fragments, `scf.for` with symbolic bounds. Per `docs/08` §3
they are on the do-not-spend list, and the published RDNA4 fragment layout (one instruction shape) does
not change that. Queue them for intake and obligation *reporting* (which is cheap and tells us what the
Reader would need), not for proof.

| body | sha256 (12) | bytes |
|---|---|---|
| `g_ink_attention_flash2_ts2` | `cfa97b8e93ab` | 67,287 |
| `g_ink_attention_flash2_ts2_rdna4` | `e7ce63eff482` | 64,430 |
| `g_ink_attention_flash2_partial` | `2f253c96bf5d` | 149,216 |
| `g_ink_attention_flash2_partial_rdna4` | `db84d7927010` | 142,618 |
| `g_ink_attention_flash2_swa` | `4c9941c012e2` | 128,681 |
| `g_ink_attention_flash2_swa_rdna4` | `9f5c540d4623` | 122,090 |
| `g_ink_attention_flash2_partial_swa` | `9617985abd7a` | 154,805 |
| `g_ink_attention_flash2_partial_swa_rdna4` | `a8f8bd9a1cc1` | 148,207 |

## Order

1. **WP-047** — get `3037bff8…` and `39fb7886…` into a repository under content-addressed names, with
   the manifest described in `ARTIFACT-NAMING.md`. Without this, Q2 is a proof about a file that
   exists only on one host.
2. **Q1** — mechanical, maps onto existing lemmas, and its output (text-exactness + partition coverage)
   is directly reusable by Q2's guard proof.
3. **Q2** — needs Q1's partition machinery plus a decision on symbolic-loop proofs. Kill criterion from
   `docs/11` applies: if unrolling equivalence cannot be stated without a loop model, it stays measured.
4. **Q3** — intake reports only.

## What the intake actually says about a twin (measured)

`kernels/q3-flash2-ts2-rdna4/` is packaged and admitted for real: body copied (`sha256 e7ce63eff482`,
64,430 bytes) with the origin path recorded, a placeholder reference that raises rather than guesses, and
a manifest whose four claims are all `not_attempted`. The verdict:

```
admitted: false
reader:   refused - "dtype: only named, contiguous float32/float16 buffers are supported"
earlier:  "signature: unknown task fields"   (my first task carried a stray
          'note' key - the task parser is strict, which is the right behaviour)
```

So an attention twin does not fail at proofs; it fails at **binding**. The Reader needs a shape/dtype
contract it can express: 15 launch arguments of mixed kind (`index`, `i32`, ten `buffer`), views with
layout parameters (`view<128x16xf32, %out_layout>`, `view<128x40xf16>`), and a symbolic launch config
(`workgroups(%tiles_count, %ckv, 1)`, `workgroup_size(192, …)`). That is the honest work item for Q3,
and it is not the same item as "model WMMA".

## The control is recovered too (2026-11-24)

`39fb7886…` was the one program the reproduction chain did not produce, and it is the program the whole
attribution rests on. It is now recovered by hash search — 304 candidates generated deterministically,
found at attempt 173 — and the transform is smaller than anyone guessed: **two tokens per predicate
line, sixteen lines.**

```
%one_per_span_N = index.cmp eq, %t, %spans : index      (deployed, 3037bff8)
%one_per_span_N = index.cmp ne, %t, %t     : index      (control,   39fb7886)
```

`t != t` is constant-false, so the fast kernel stays compiled and defined and is never selected — exactly
"same program text, fast kernel present but never selected". Verified independently here:
`sed` of those sixteen lines over the deployed program gives
`sha256 39fb7886ce97ed4b2e21469560c0fa13ad9990547a565481c9ddb57dc124d868`, 6,054,786 bytes, 16 differing
lines (64 bytes smaller: two extra characters per line, four bytes fewer per rewrite — the arithmetic
works out).

The near miss is instructive: plain `eq`→`ne` keeping `%spans` *inverts* the guard (`dc12f15e…`), which
would have selected the fast kernel when the batch was *not* length 1 — the opposite of a control. The
real transform also swaps the operand. A search that stopped at the obvious inversion would have reported
a false reconstruction.

Reproduction script: `[project-home]/projects/inkling/tmp/hashsearch/find_guardoff.py` (deterministic,
regenerates and asserts the baseline first, stops at the first hash hit).

## The guard's actual property, stated (2026-11-24)

The reproduction settles the artifact. It does not settle the property the fast path needs, and the
campaign's own `TODO.md` item O4 says so: the deployed guard is `t == spans`, while the promotion
checklist wants the **metadata span length**, and *"the proxy is unsound if a span is empty."*

That is now a theorem rather than a worry, in `WaveTheorem/Campaign/SpanGuard.lean` (audited, axiom set
`{propext, Classical.choice, Quot.sound}`):

| theorem | statement |
|---|---|
| `span_guard_sound` | if every span holds `tᵢ ≥ 1` tokens and `Σ tᵢ = n`, then every `tᵢ = 1` — the U4 precondition |
| `span_guard_unsound` | without that hypothesis the proxy fails: `[2, 0]` has `Σ = 2 = n` and selects the fast body with one span holding two tokens and one empty |
| `span_guard_proxy_selects_mixed` | the exact shape: `spans = 2, t = 2` satisfies `t == spans` while the distribution is `[2, 0]` |
| `length_le_sum_of_one_le` | the pigeonhole half, proved here so the library stays Mathlib-free |

So the honest claim available to the campaign is **conditional**: *the fast path is sound for the inputs
a balanced scheduler produces, and silently wrong for unbalanced ones*. The certificate binds the
artifact `3037bff8…`; the property it does not yet bind is O4's, and the fix is the metadata-length
guard the checklist already asks for.

This is the first place in the project where the proof layer found something the benchmark could not:
every timing in the campaign is consistent with an unsound guard, because the fixtures were balanced.

## Recon: what is actually loaded, and where the fruit is (2026-11-24)

A read-only inventory of the live program (`llm.loom`, `3037bff8…`, 175 `kernel.def`, 157 distinct names
reachable from launch sites) against both trees. The point of the exercise was separating *in use* from
*present in a tree* — the gap is bigger than expected.

**Dead weight already in the shipped program.** 18 defs have zero launch sites, including
`g_gemm_f32_store_m256(_rdna4)` — the kernel `PROFILE-STATIC.md` ranks as its #3 optimisation target. 17
`@rdna3` defs are dead on gfx1201. Nothing is orphaned (every launched name has a body in-source), so this
is inert mass rather than risk, but it invalidates any ranking that reads the file rather than the
dispatch sites.

**Decode runs only the split/combine family**; the four `flash2_*` twins are prefill-only, behind
`scf.if %gemm` (`llm.loom:54876`, `%gemm = t >= 64`). Any claim about "attention optimisation" has to say
which of the two it means.

Low-hanging items, ranked by payoff/effort, with the ones our proof layer can *check* marked:

| # | item | why cheap | proof-checkable |
|---|---|---|---|
**Measured since (docs/19):** a dead workgroup costs ~11 wave-instructions (a prologue and `S_ENDPGM`, no loads or stores), about 2% of a live workgroup. **Corrected by the Loom->HSACO bridge (docs/19):** that reading came from a copy kernel whose dead workgroups exit. In the shipped kernel the out-of-range workgroups store sentinels across the whole span - the shrink removes 56.4M of 202.8M wave instructions (28%). It is instruction work, not just queuing; the hardware run still decides, but the prior is now that it wins. So this item is a *queuing* change, not an instruction-work change - 2048 workgroups / 2.67 waves against 1024 / 1.33 - and its payoff can only be settled on hardware. The Lean partition proof exists (`tmp/lark/lean/Lark/SwaSpanPartition.lean`, `spanPartition`, `spanNeed_bound`); the variant is one text-exact patch away.

| 1 | **MEASURED WIN, 2026-11-25** — `-2.98%` mean paired per-launch (all six pair-stats negative, control ≤ 0.37%), i.e. ~0.16 ms of a 30.5 ms step (~0.5%). Ship it in a batch; do not re-open the grid. Provenance: `inkling/kernel-autotune/RESULTS.md` §29 | `g_ink_attn_split_swa_span` launches C=256 z-workgroups but `s_need ≤ 128` in a 1024 window — half the z-grid is structurally dead | its own kernel, and `make_splits.py` patches are text-exact literals | **yes** — `IndexInj` partition coverage: every key in the window owned exactly once, `sp ≥ s_eff` assigned nothing |
| 2 | MoE `gu`/`dn` have no dead-slot masking; 120 dead slots still read expert weights (`RESULTS.md:438`) | a guard on `slot < count` | partly — needs a routing predicate in the ABI |
| 3 | combine does two traversals over 12.58 MB (39 µs floor vs 75.8 µs measured) | online merge removes one pass | no (reassociation → tolerance class) |
| 4 | `flash2_ts2` VGPR 207→192 buys a resident subgroup (`PROFILE-STATIC.md:59`) | a register budget, not an algorithm | no (compiler) |
| 5 | retire the 18 never-launched defs and the 17 dead `@rdna3` twins | deletion | n/a — but it is what makes rankings honest |
| 6 | `g16_ink_attn_*_listed[%fallback_count]` dispatches 192 times per prefill pass (96 static sites x 2 command defs) even at `%fallback_count = 0` | zero-extent guard | **yes** — arithmetic on the launch condition |

**Two stale premises found while looking, both worth fixing before they are quoted again:**

- `tools/c2/make_splits.py:41-42` says its `PROD` row is "the production program … as deployed (no `_l1`
  kernel)". The deployed `3037bff8` *does* contain `g_ink_attn_split_span_l1`, and `make_splits` does
  re-parameterize it (13 sites — the finding recorded above). The pin and the docstring both need
  re-deriving.
- `DECODE-ATTN-BOTTLENECK.md:69` computes "512/768 = 66.7%, not saturated" from C=64. Deployed C=256 gives
  2048 workgroups = 2.67 waves, which its own §2 predicts will *increase* queuing. Never re-derived after
  the split change.
### Correction from the bucketing investigation (2026-11-25)

`kernel-autotune/MODEL-GEOMETRY.md:3` says submission tokens are `multiple_of 16, range 16..8192`. The program
disagrees: `@llm.tokens` is declared `range(1,8192)` with no `multiple_of`, and the decode attention kernels accept
1..8192. The `multiple_of 16` assumption belongs to the *prefill* kernels (`range(16,8192)`, e.g.
`g_attention_fallback_list`), not to the model's token contract. Also: the q8 MoE visits have tiled twins too
(`sel13_g_moe_ggu_q8_0_fused_k2304` at 68563/68565), so "only the nvfp4 pair is tiled" is false, and
`RESULTS.md:404`'s "48 layer evaluations" over-counts the nvfp4 pair (44 visits use it).

The t < 64 dedup question itself is answered in the same investigation: the bucketed path is **in-contract** at
t=16 but does not become a one-line threshold change, because `%h16`/`%s_h` — the f16 activations the tiled gu
consumes — are written only by a kernel launched under the same `%gemm` guard. The honest minimum is 96 predicate
substitutions plus a producer launch per visit; the saving at t=16 is 573 MB -> 362 MB of weight traffic per
layer (36.8%), which only pays if the kernel is traffic-bound there. Verdict: medium project, not cheap fruit.
### Scout sweep, 2026-11-25: ranked candidates and one closed lane

A systematic pass for the waste class we just found (writes nobody reads, over-wide grids, duplicate work,
round trips, dead code) over the deployed program. Ranked by (payoff x confidence) / effort:

| # | candidate | evidence | scale | confidence |
|---|---|---|---|---|
| 1 | SWA conv path pays **5 launches for 1** at t in [2,63] | `:53525-53529` (stat, commit, stat, commit, ring store) vs `:53523` single fused kernel at t==1 | 40 visits x 3 removed = **120 dispatches/step**, measured later at 0.24 ms/step | implemented, byte-identical on the emulator, unmeasured on the card |
| 2 | full-attention split z-grid is a constant where the live bound is a formula | `:23827` `%cS=256`, `:23829` grid, `:23945-23948` `s_eff`; combine reads `[0,s_eff)` | **zero at our operating depth** (s_need = 23,001 > 256 at 184k); 50% waste at 1k context, 75% at 512 | proved, but not at the operating point |
| 3 | combine: one pass instead of two | see below | 1.2-1.4 ms/step expected | implemented, unmeasured |
| 4 | dead `scf.if %gemm` nested in its own else, x96 | `:53607` | 0 dispatches; it is the only launch site of `g_mv_f32_k2304_t4`, so deleting it makes that kernel dead too | proved; implemented, HSACO-identical (see below) |
| 5 | `g_ink_swa_fork_copy_all` copies 1040 slots, 1024 in window | `:22187` loop vs `:22216` modulus | 1.5% of a 170 MB/span copy, fork-time only | proved |
| 6 | `g_quant_q8` runs 128 lanes where 72 groups need them | `:716` grid, `:735` lane assume | 44% idle lanes, 418 launch sites | proved arithmetic; implemented, byte-identical output (see below) |
| 7 | 18 kernels with no launch and no reference | `docs/20` | none; hygiene and honest rankings | proved; implemented, 18 + 1 orphaned (see below) |

**Sconvt t-in-[2,63] fusion implemented** (`tools/c2/ablation/make_sconvt_fuse.py`, variant
`97c2704d…`): the five launches become two — `g_ink_sconvt_swa_kv_prep_store` (per-token conv + norm +
f16 ring-window store, k and v) and `g_ink_sconv_commit_kv_c1024` (per-span ring-row commit, k and v),
mirroring the deployed t==1 kernel. Text-exact patcher pinned to `3037bff8…`, 40 sites, fail-closed
selftest. Equivalence under the rocjitsu bridge (deterministic metadata/info/origins/arena, three cases
pop/fresh/t1): the fused 2-launch arena is **byte-identical** to the base 5-launch chain in every case,
and the t1 case reproduces the deployed t==1 kernel byte-for-byte as a harness control. Two Loom verifier
limits found on the way (both SDKs): an `index.assume`-bounded dynamic-origin `vector.load` fails
`SUBRANGE/011` once any `kernel.subgroup.reduce` exists in the kernel (the ring taps use an implied-true
`scf.if (rel < back)` guard instead), and the deployed stat/commit kernels don't compile standalone at
all (raw `%chan_off_arg` cast with no assume; `TARGET/005`) — the bridge base chain uses a reduced
program with the t==1 kernel's `[0, 1048576)` assume inserted. Also flagged: the deployed commit's
ring-index assumes (`[range(·,0,2)]` on `c+length`) are mis-stated for short non-fresh continuations
(rows still correct and in-bounds). Card A/B timing and the 5→1 variant (span-end row rewrite moved
into A, as t==1 does) remain. Provenance: `tools/c2/ablation/sconvt16/NOTES.md` (inkling tree).

**Combine merge implemented** (`tools/c2/ablation/make_cmb_merge.py`, variant `d4b98b13…`): the two `pm`
traversals become one online merge carrying `(m, l, a)`. Global-memory instructions **397,056 → 298,752
(−24.8%)**, which is exactly the removed second pass; wave instructions only −1.5%. Numerics: not bit-exact
(max abs 1.19e-7, worst 11 ulp, passes atol/rtol 0.005 by four orders; the shipped 8-bit output is bit-exact at
`s_eff=256` and within `max_distance 1` at 128). Decision rule pre-registered: WIN at mean paired A/B >= 1.30
with >=4/6 pairs >= 1.25 and the control within 2%.

### MoE dedup at t<64: closed, with a reason

The bucketed path is not numerically interchangeable with the flat one, and not merely because of reassociation:

- flat **quantises activations to int8** (block-32) and does exact integer dot products; the tiled twins
  **truncate to f16** and use `vector.mma`. Relative error ~7e-3 (int8) vs ~3e-4 (f16), i.e. the same order as
  the project's 0.005 oracle gate, with bucketed the *more* accurate side;
- K association differs (5-term fma chain + tree reduce vs 144 serial mma);
- for dead tokens the flat combine writes `y` and the bucketed combine skips it, and the downstream
  `g_ink_add` is unguarded while `g_ink_add_lv` is guarded;
- the routers differ (`dotf<reassoc|contract>` vs `g_mv_f32_k2304_t4_r1` + `g_ink_moe_topk`), so top-8 can flip
  on near-ties.

So dedup by expert is a **tolerance-class change plus a router change**, not a threshold flip. The 36.8% traffic
saving is real and still the largest identified number, but the work is a numerics programme, not a patch.
### Card window 2 (combine merge): NEUTRAL against its gate, but 0.37 ms/step real

`g_ink_attn_combine` single-pass variant `d4b98b13…`, three interleaved pairs at 184,000 depth, t=16, L=4:
**mean A/B 1.1993** (s_eff=256: 77.6→64.2 µs; s_eff=128: 40.5→34.1 µs), control within 0.8%. The variant drops
exactly one of five static global loads (HSACOs differ, 23/22 VGPR, no spills), and the 8-bit output is bit-exact
at s_eff=256 on the card.

The pre-registered gate was **>=1.30**, taken from the audit's 39 µs bandwidth roof. That roof was wrong: pass 1
reads only `pm` (98 KB at L=4) and the 12.58 MB `po` set is read once in both versions, so the saving is a removed
*serial* second traversal on a latency-bound launch, not a bandwidth win. Measured saving 13.3 µs/launch →
**~0.37 ms/step (1.2%)**, half the 1.2-1.4 ms prediction and **2.3x larger than the SWA z-extent win in absolute
terms**.

Decision recorded as NEUTRAL because the gate was fixed before the data. The gate, not the change, was
mis-derived; re-gating is a *new* decision and must be pre-registered against a model fitted to these numbers,
before any redeploy attempt. Do not quietly move the threshold.

### SWA sconv fusion: 5 launches become 2, byte-identical (unmeasured on the card)

Variant `97c2704d…` (`tools/c2/ablation/make_sconvt_fuse.py`, 40 launch sites, fail-closed, selftest):
`stat k → commit k → stat v → commit v → ring store` becomes `g_ink_sconvt_swa_kv_prep_store` (per-token conv +
QK-norm + ring window store) plus `g_ink_sconv_commit_kv_c1024` (per-span row commit). **120 fewer dispatches per
step** (3 of 5 per SWA visit x 40). Equivalence: full 8,093,696-byte arena compare across continuation, fresh and
t==1 cases — **byte-identical in all three**, with the deployed t==1 kernel reproducing the base chain as a
control. Next: card timing of the chain sum versus the fused pair.

### Candidates 4 + 6 + 7: q8 32-lane grid + dead-code removal, emulator-equivalent (unmeasured on the card)

One package, three variants (`tools/c2/ablation/make_quant_dead.py`, pinned to `3037bff8…`, fail-closed
selftest; reproducible via `reproduce_program.sh <outdir> {qgrid32,deadcode,quantdead}`):

- **6 — q8 grid:** `g_quant_q8` workgroup 64 → 32 lanes (one gfx1201 wavefront), `wgs =
  ceil(groups/32)`. The per-lane group map `gi = wg·32 + lane` and the `gi < groups` store guard are
  unchanged, so the set of stored bytes is identical; the partial workgroup just moves from a masked
  second wave to a masked 32-lane workgroup.
- **4 — dead blocks:** the 96 nested `scf.if %gemm` branches (unreachable inside the `else` of the same
  predicate) flatten to their one-line `_r1` launches; that removes the only launch sites of
  `g_mv_f32_k2304_t4`, orphaning it.
- **7 — dead defs:** the 18 zero-reference kernels (`docs/20`) plus `g_mv_f32_k2304_t4` = 19 defs
  removed (4,144 lines; 6,054,850 → 5,809,112 B). One removed def (`g_f32_values`) was referenced only
  by other removed defs — accounted per-name.

Equivalence (Rocjitsu bridge, `scripts/rocjitsu-qual/loom-bridge/run_quant_dead.sh`, four shapes
8×2304 / 4×1024 / 8×1152 / 2×2048, identical splitmix64 inputs incl. the `amax==0` NaN-select group,
tiny/single-element/negative amax): `xq` **byte-identical** base 64-lane vs dead 64-lane vs new 32-lane
vs combined, in every shape; `HSACO(deadcode) == HSACO(base)` and `HSACO(quantdead) ==
HSACO(qgrid32)` byte-identical; and all 153 launched kernels compiled from both programs — 139/152
common kernels HSACO-identical, 13 fail standalone on both sides with the same error code (single-root
`SUBRANGE/009` / `TARGET/005` artifacts), launch-set difference exactly the orphaned kernel. Waves at the
deployed shape: 32 → 24 (−25%), idle lanes 43.75% → 25%; wave_instructions −0.4% (the 32-lane workgroup
retires more per wave) — the emulator has no latency model, so no timing claim. Provenance:
`inkling/tools/c2/ablation/quant_dead/NOTES.md`.
### Model-level equivalence, first measurement (2026-11-26)

The KL harness has now been pointed at a kernel variant (`bin/kl-arm.py`, evidence in
`inkling/tools/c2/ablation/bundle/kl-arm-2026-11-26/`). Three numbers, in the order they were taken:

| comparison | mean KL | top-1 | RMS Δp | what it establishes |
|---|---:|---:|---:|---|
| A vs A, two cold deployments | **0.0 exactly** | 100% | 0 | the instrument is deterministic; there is no noise floor to subtract |
| A vs f16 reference package | 0.00280 | 99.72% | 1.709% | scale of a change we already accepted (recorded 0.00304 on the Nov-22 arm) |
| **A vs the bundle** | **0.0 exactly** | 100% | 0 | the bundle is logit-bit-identical over 184,000 tokens of hard text, shallow to deep |

Two consequences worth keeping:

- **The threshold convention changes** with a zero floor: "multiples of the noise" is degenerate. Use the f16 delta
  (0.0028) as the reference magnitude — a candidate must sit well below it, and 0.0 is below everything.
- **Zero-noise means KL=0 implies PPL is identical** for that corpus, so a separate perplexity run per candidate
  would measure nothing. Perplexity stays for the cross-format question (fp8 vs f16) and for the cross-engine
  check, not for gating a kernel change that KL already shows is exact.

Also recorded: every pre-2026-11-27 `c4` throughput number was taken at `temperature: 0.0`, which the benchmark
method forbids; the tool now defaults to 1.0 and refuses 0. An A/B crossing that date is not comparable and must
say so.
### Deployment candidate status (2026-11-27)

Two end-to-end windows, both against pre-registered rules, neither decisive:

| window | design | result | verdict |
|---|---|---|---|
| 1 (§33) | 3 rounds x 4 arms | per-round rho_B 0.9691, null gates fail 5-6x | VOID — the reported "+3.3%" was a mean of means |
| 2 (§34) | 16 adjacent pairs + 4 interspersed nulls | **decode-only rho 1.0383, 16/16 pairs favour the bundle**, but null SD 0.0338 against a 0.025 gate | UNRESOLVED by the rule |

The 16/16 sign is the part worth keeping: if pairs were independent that is p ~ 1.5e-5 in favour of the bundle. It
is not decisive because the null design is wrong — `An_j vs A_j` compares runs separated by a whole B run, so
ordinary within-session drift (~5%) lands in the null distribution and one outlier kills the gate. The gate was
protecting against exactly that, so the result is *not* a licence to ignore it.

Next window's design (pre-registered before it runs): **8 null pairs interleaved with 8 real pairs**, both measured
the same way, and a rank test (one-sided Mann-Whitney) rather than a threshold on the null SD. Ship only if
`p < 0.01` and `median(rho_real) > median(rho_null) + 0.01`.

`docs/21` carries the friction this produced: pre-registered rules must be computed by script (trap 20) and
within-session repeatability is ~2.5-5%, not 0.5% (trap 21).
### Deployment attempt 2026-11-26: SHIP verdict, deployed, degraded, rolled back

Followed the pre-registered result (window 3: SHIP, p = 0.000078) and deployed `8d6a44e7…` by swapping
`/opt/loom/Inkling-2-Mini-fp8kv/program/llm.loom` (backup first, verify, restart, verify). The deploy's own checks
passed: program hash right, model listed, completion returned.

Then, within minutes and under load, the service degraded:

- first 4-session run at depth 83,849: three sessions returned (decode 20.97 tok/s each), one returned nothing;
- a second consecutive run: **HTTP 503 on every session**, `/v1/models` returned an empty list, and a plain
  completion answered `model residency is waiting for capacity`;
- rollback (`3037bff8…` restored, restart): model listed within 5 s, completion fine, 336 MB VRAM used.

No kernel-name references to the removed defs appear in `model.json` or `llm_config.json`, so the "pruned a kernel
the server needs" hypothesis is unconfirmed. No page-fault evidence is reachable (`dmesg` is restricted on that
host and the journal query needs a privilege we did not use). What is established is narrower and sufficient: **the
bundle is not deployable as-is; the window's 32 runs did not cover this path.**

What the window did that the deploy did not: every window run was preceded by a service restart and verified as a
single run, and the window never ran two consecutive deep four-session loads without a restart. The failure appeared
on the *second* consecutive run. That is the hypothesis to test, not a conclusion.

Process changes, recorded because the deploy was mine:

1. A deployment's post-checks now include a **soak**: two consecutive workload runs with a health check after each
   (`/v1/models` non-empty, a real completion, VRAM, page-fault count). Any degradation is an immediate rollback.
2. A deployment is only attempted from the window that validated it, using that window's driver and deploy doc —
   not ad-hoc by hand.
3. The rollback file and its hash are part of the report, and the restored program is verified by hash, model list,
   completion and capacity.

Current state (at the time of writing; the current program is `docs/34-DEPLOYMENT-LEDGER.md`): production ran `3037bff8…`; rollback file `[user-home]/deploy/llm.loom.3037bff8.20261126T083403Z`
on [gpu-host].
### DEPLOYED 2026-11-26: the bundle is in production, and the earlier degradation was not ours

Rolled back first, then reproduced in a card window, and the reproduction cleared the bundle: **at 83,849 depth a
four-session load kills the pool on the deployed program too** (empty `/v1/models`, `503 model residency is waiting
for capacity`, pool accounting 251,776 resident tokens, VRAM 29.62 GB of 32.6). At 32k, three consecutive runs are
clean; at 124k, a single run is clean. The failure is the elastic pool's fourth-session allocation, in the SDK, at a
depth band — not a kernel, not the bundle. The window's 32 single runs never entered it because they ran at 124k.

So the deployment was re-attempted with a **soak** (two consecutive four-session runs at the operating depth with a
health check after each), and passed:

| soak run | depth | sessions | aggregate decode | after-run health |
|---|---|---:|---:|---|
| 1 | 124,436 | 4/4 | 101.94 tok/s | models=1, completion ok, VRAM 24.75 GB |
| 2 | 124,437 | 4/4 | 101.30 tok/s | models=1, completion ok, VRAM 24.75 GB |

Production ran `8d6a44e7…` (5,812,011 B) at the time of writing (superseded 2026-11-26 11:48 UTC —
`docs/34-DEPLOYMENT-LEDGER.md`). Rollback is `3037bff8…`, saved on [gpu-host] at
`[user-home]/deploy/llm.loom.pre-soak.20261126T090425Z` and locally as `tmp/reproduce/guarded.loom`. The window's
pre-deploy numbers were A 98.45 vs B 102.71 tok/s; the post-deploy soak sits at 101.3-101.9, consistent with B.

Operational hazard recorded for the owner: **four sessions at ~84k depth will take the Inkling service down** on
either program. That is worth reporting upstream to hrx-loom; the next tests are in `RESULTS.md` §36.

Shipped in the bundle: SWA span+t1 z-extent (-2.98% per launch, measured), combine single-pass merge (1.199x per
launch, measured), SWA sconv 5->2 launches (-59.6% on the visit chain, measured), quant 32-lane grid (byte-identical,
count-only), dead code (96 unreachable blocks + 19 defs, HSACOs identical). Model-level equivalence: **KL exactly 0.0**
over 184,000 hard-text tokens against the previous program.
### MoE padding stores killed (2026-11-27, implemented; card-measured 2026-11-26)

Variant `472c4e01…` over the deployed bundle: 15 pure insertions guarding the epilogue and store with the kernels'
**existing** per-wave live predicate, plus a per-row guard in `row_scale`. Nothing else moved — no MMA change, no
layout change, no tile rewiring.

| t | dead-store bytes removed (gu / dn / row_scale) | chain wall (host-sim) |
|---|---|---:|
| 64 | 28.3M / 56.6M / 17.8M = **102.7 MB** | −6.2% |
| 256 | 28.3M / 56.6M / 14.2M = **99.1 MB** | −6.7% |
| 512 | 18.9M / 37.7M / 9.5M = **66.1 MB** | −4.5% |

Equivalence at all three shapes: `tile_info`/`rowmap`/`pos` bit-exact, `y_final` bit-exact, the variant's write set
is a subset of the base's (per-row sentinel map), `act_shared` live rows bit-exact, and every base-only row is
exactly a zero-store. The one caveat — intra-wave dead rows hold stale values in `ys_sorted` at t=64 — is proven
unread (`combine` reads only at `pos` cursors, `y_final` bit-exact). Residual: wave-granularity dead rows remain;
closing them needs per-row branching inside the fragment store, which is a different job.

The M=16/32 twin was designed and **not** built: the arithmetic says it wins at t<=256 and loses above ~384 by
weight traffic, so it would need a runtime switch over two kernels — 8 defs and ~280 launch sites — to buy less
than the store guard already gets.

**Card window (2026-11-26, `inkling:kernel-autotune/RESULTS.md` §37, record
`inkling:tools/c2/moepad-win-20261127/`)** — 3 interleaved A/B pairs at t=256 + 1 at t=512, single-kernel
dispatch p50, [emulator-host] fixtures, 5 replays. Equivalence on the card is bit-exact
where it must be (incl. arm-A y_final bit-exact vs the [emulator-host] reference at both t).
Measured per-kernel (t=256 medians): row_scale 41.4→17.1 µs (**−58.7%**, steady),
dn 493.9→423.6 µs (−14%), gu 901.1→877.6 µs (−2.6%); net **~119 µs per MoE
visit at t=256** (~73 µs at t=512) on a 1.43 ms five-kernel chain. Attribution
dn > rs ≈ gu (emulator had predicted dn > gu > rs — rs's skipped work is pure
zero-fill, fully eliminable; gu's guard leaves MMA + pre-barrier writer).
Pre-registered frozen verdict is **CONTROL_DRIFT+UNDERPOWERED**: the 11 µs
untouched `bucket` control crossed the ±2% per-slot tolerance (−3.47/+2.89/
+2.14/0.00; mean +0.35% — no systematic drift; the 29–49 µs `cmb` control is
±0.41% in all slots). That is a tolerance artifact on a sub-12 µs kernel, not
a signal; reported as registered. Follow-up: per-kernel control noise floor
(±max(2%, 3×σ_replay)) pre-registered for the next window.
### Queue holes versus the §29-§38 table (2026-11-27)

The section table in the evaluation handoff covers what was *measured and decided*. These items exist and are not
in it — each is either loose in a scratch directory or measured-but-undecided:

| # | item | state | where it lives / what it needs |
|---|---|---|---|
| 1 | FULL-attention conv chain fusion, 5 launches → 2 (`f2bd0c4e…`) | **implemented, bridge byte-identical, never timed** | `inkling/tools/c2/ablation/fullfuse/`; expected ~48.6 µs/step at 8 visits; needs one card window |
| 2 | c2304 tail fusion, 3 → 2 (`1e127655…`) | **implemented, bridge byte-identical, never timed** | `inkling/tools/c2/ablation/c2304fuse/`; ~88 dispatches/step removed, ~32-70 µs/step; needs a card window |
| 3 | tiled combine, level 1 (the 4-workgroup falsifier) | design + partition proof + window plan written, **variant not committed** | scratch `[user-home]/l1fals`; the plan's kill thresholds are 30 µs @256 / 20 µs @128 |
| 4 | launch-graph tool (`scripts/launch-graph.py`) | **built and self-tested, not committed** (the agent had a read-only mandate) | `[user-home]/lg-work/`; it also showed our decode/prefill dispatch counts are 1,831 / 2,244 (with 576 template dispatches) and that `kernel-index.sh` misses `template.apply` |
| 5 | moe_pad at t=512 | **one pair only** (−4.97%), undecided | `RESULTS.md` §37/§38; needs a 3-pair window if we care, or leave it — t=512 is not our operating shape |
| 6 | bundle attribution (which of the five changes carries the +5.7%) | unmeasured | needs the C/D arms from the §33 design, at ~90 min of card |
| 7 | KL of the *deployed* program `472c4e01…` | not captured | the KL arm has only ever measured `8d6a44e7` and its predecessor; a 16-minute window closes it |
| 8 | the SDK pool bug behind the 84k × 4 failure | cleared for our program, **not reported upstream** | `RESULTS.md` §36; needs an issue with the reproduction (VRAM 29.62 GB, 251,776 resident tokens, silent 200 then 503) |
| 9 | doc drift | `inkling/AGENTS.md` still names `3037bff8…` as deployed | fix in the same pass as the next commit — **fixed**: `inkling/AGENTS.md` now names `9a074ca9…`, and the stale-record class was closed by `docs/34-DEPLOYMENT-LEDGER.md` |

Items 1, 2 and 3 are the ones with money in them; 7 and 9 are cheap hygiene; 5 and 6 are optional.
### Prefill MoE "1.6x off the weight-traffic roofline": closed by erratum (2026-11-28)

The item ("63 ms per visit-set vs a 39 ms weight-traffic floor at t=256, ~24 ms of headroom in a family
not at its bound") is **closed: the floor is wrong twice, and the chain is at its family bound.**

1. The 39 ms floor prices 25.2 GB at 100% of the 643 GB/s peak — no kernel in the program exceeds 93% — and
   counts weights only, while the chain moves a further 45–130 MB/visit of activation/bookkeeping bytes.
   Defensible floor (unique DRAM at the fleet's measured 88–93% band): **51.7–54.7 ms** (pre-moe_pad).
2. Measured 63.8 ms (44 nvfp4 visits × 1,448.9 µs, §37) = 48–55 ms of bytes at achievable bandwidth +
   9–12 ms of per-tile GEMM steady state: the weight stream at **71% (gu) / 84% (dn)** of peak (36 B weight
   chunks, 1-stage prefetch, per-step barrier, static occupancy 50%/87% — PROFILE-STATIC.md §2), a
   340 MB/visit L2 re-stream of live x/act16 (18×/36× per out-tile — structural: a 64×64 output workgroup
   must read all k of its rows, and a 128-column out-tile needs 46 KB LDS), plus 58 µs/visit bookkeeping
   (bucket 1-wg 11.4 + row_scale 17.1 + combine 29.5) and 5 dispatches. The three named suspects
   (per-tile weight re-reads, permutation breaking coalescing, `max_tiles` over-allocation) are all cleared
   with numbers in the record: **zero weight re-reads at t=256** (128 tiles ↔ 128 experts bijective), the
   permutation is line-coalesced (DRAM line waste ≈ 0), and the 20% no-op tail costs ~3 µs/visit (<0.3%).
3. The **M16 window is the bound** on the tile-shape class of fixes: it cut staged x −75%, LDS −75%, MMA
   −75%, workgroups/CU ×4, and changed none of {weight bytes, tile count, out-tile count, live re-stream
   factor, k-steps, per-CU wave count} → **NEUTRAL (−2.01% mean paired, below the −5% bar)**, and the
   t=512 data show
   the tile count is the multiplier (per-tile cost constant 10.91→10.99 µs; +3.6 µs marginal per added
   tile).

Backlog (the only untested lever; needs a card window, not a blind variant): **2–3 stage prefetch in the
gu/dn k-loop** (inner-loop rewrite, 8 twin kernels). Ceiling: gu 877.6→~709 µs, chain −14.8% (59.9→~51.0 ms
per visit-set). Prior from M16: the per-CU steady state survived 4× workgroup parallelism, so NEUTRAL is the
prior-favoured outcome. Pre-registered tripwire: proceed only if gu Δ ≤ −10% and 4-kernel sum ≤ −8% with
controls within 2%; if |gu Δ| < 2%, declare the per-tile steady state access-pattern-bound and close the
MoE-prefill lane permanently.

Full record with per-visit byte tables: `inkling/kernel-autotune/RESULTS.md` §49. Do not re-litigate the
"1.6x" framing — it was a streaming-class roofline applied to a GEMM-class chain.
### Paiton-derived experiments, first results (2026-11-27)

**E5 — are the gfx1200/gfx1201 twins necessary? No.** Our `_rdna4` twins are a **gfx11 vs gfx12 family split**, not a
per-chip one: the same kernel compiled for `amdgpu:gfx1200` and `amdgpu:gfx1201` differs in **2 bytes** — the ELF
`e_flags` target id and the last character of the target triple in `.note`. Resources and the whole instruction
stream are identical, and `--target=amdgpu:gfx12-generic` produces a byte-identical `.text`. So one emission covers
both chips; nothing in our tree generates per-chip variants, so nothing is deleted — the question is closed rather
than work saved. The gfx11↔gfx12 split is real and stays (46,064 B / 249 VGPR / 13 opcodes on gfx1151 against
33,792 B / 214 VGPR on gfx12).

**E1 — fp8 WMMA: not expressible, but the dot path is.** Three findings, one of which corrects the survey:

- `vector.mma` with fp8 operands is **rejected by loom-compile 0.3.0** (`fragment_memory.payload_layout` /
  `target_layout`) on gfx1201 and gfx1250. The ISA has `v_wmma_f32_16x16x16_fp8_fp8`; the target contract does not
  legalize it. That is a compiler-side ask, recorded and not pursued.
- The survey's premise "our dequant goes through f16" is **wrong**: `vector.extf` on `vector<4xf8E4M3>` already
  lowers to `v_cvt_pk_f32_fp8_e32`. There is no f16 round trip to remove.
- The expressible win is the QK dot: `vector.dot4f8` lowers to a real `v_dot4_f32_fp8_fp8`, replacing four `v_fmac`.
  Variant `ed3412fd73fd…` on the deployed program: span kernel **VGPR 148 → 132, occupancy 56% → 62%**, K-side
  converts halved. It pays for that with a new Q-side e4m3 quantization, so the expected KL moves from 0.00304 to
  roughly 0.005-0.007 — **above** the 0.0035 gate. It is a gate candidate expected to fail, and the card plan says
  exactly that: KL is the first arbiter, speed second.

**Both conv-chain fusions are now measured and SHIP** (`RESULTS.md` §39-§40): FULL tail 5→2 by 6,000/4,960 ns
(≈43.8 µs/step at 8 visits) and the c2304 tail 3→2 by 1,320/1,400 ns (≈119.7 µs/step at 88 tails), 10/10 oracle cases
byte-exact on the card, 36/36 host diffs identical. Neither is deployed yet.
### T1 tiled combine: measured and blessed (2026-11-27)

The level-1 split (`g_ink_attn_combine_l1`, 2 launches replacing 1) was measured on the card after the harness bug
below was fixed. 5 profiled replays x 3 interleaved pairs:

| shape | base | chain | delta | pre-registered line | verdict |
|---|---:|---:|---:|---|---|
| s_eff 256 | 54.04 µs | **20.72 µs** | 33.32 µs | bless <= 24 | **BLESS** |
| s_eff 128 | 29.80 µs | **13.48 µs** | 16.32 µs | bless <= 15 | **BLESS** |

Oracle: bit-exact at 256, 1 byte at distance 1 at 128 (pre-registered <= 1). Base-in-B control byte-identical to
base-A; `swa184000` control ratios 0.986-1.001. Plan-line step scaling (8 x 33.32 + 40 x 16.32) = **919 µs/step**, which is the largest single win in this queue. Not deployed yet at the time of
writing: it needed its own composite, composition gates and soak.
**[Updated 2026-11-28:]** deployed 2026-11-27 03:51 UTC as the combl1 generation `13762314…`
(ledger row 4; `inkling:kernel-autotune/RESULTS.md` §42, DEPLOY OK + SOAK PASSED), since
superseded by `648c2f3c…`, `9a074ca9…` and `113c95b7…` (live).

The first attempt hung 6 h 22 m on the card and left production stopped: the generated case declared the `cmb_a`
scratch at 196,608 B while the kernel indexes 786,432 B (four groups), so the dispatch ran 589,824 B past the buffer
into the mapped input ring and stalled. The emulator's case had the right size, which is why the bridge was clean.
Harness fixes: a per-case timeout, and an EXIT trap that restores production on any exit.
