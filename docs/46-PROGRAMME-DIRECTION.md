---
status: normative
owner: programme
---

# Direction: the programme is the prover, the engine is a frozen substrate

Written 2026-12-06 after two weeks in which the engine consumed the programme. This document exists
because the inversion below recurred and was argued about twice rather than fixed once. Read it before
choosing any work; `AGENTS.md` section 6 routes here first for "what should I work on".

## 1. The inversion, stated plainly

WaveTheorem exists to **make kernels faster and prove properties of them mathematically**. The engine
(the Inkling Loom program we serve) exists to be the substrate those proofs are about.

What actually happened:

- the engine became the definition of done, so every Loom defect (a pool bound, a layout split, a
  fused twin, 154 kernels we do not have) became an emergency;
- those emergencies chose the proof targets, so proofs went to whatever the engine had just broken;
- the engine then changed underneath the proofs — fork, then rebase — which invalidates them again.

Two symptoms, both checked, not remembered:

| symptom | evidence |
|---|---|
| the legality predicate has never adjudicated anything | `ConfigSearch.legal` appears in docs, tests and `theorem-cone.py`; **zero** call sites in any kernel, deck, deploy or intake path |
| the kernels that carry the time are the ones with no claim | 166 kernels deployed, 8 claim packages. `q3-flash2-ts2-rdna4` and `strata-r9700` are `not_attempted`; the two `proved_concrete` packages (`g_dsp_zero_state`, `slot-copy-reduced`) are not on the hot path |

So the foundation problem is not "Loom is hard". It is that **there is no boundary between the thing
being proved and the thing doing the proving**, and every week that boundary is missing, Loom defects
leak into the programme and programme goals leak into the engine.

## 1b. Platform priority (operator, 2026-12-06)

Recorded verbatim in intent so it is not re-derived: **the Strix Halo APU is the product target** — a
possible all-in-one system for customers. **Inkling on [gpu-host] (the R9700) is production for now and
assists**; its speed is currently acceptable, and kernel work on that platform resumes later. So:
APU decisions lead, [gpu-host] decisions need a reason, and "the R9700 is faster" is not a reason to move
work there. This supersedes the earlier reading of `docs/34`'s 2026-12-02 note that [gpu-host] was not
production; the ledger row below now carries the correction.

## 2. Three boundaries, and what each one makes impossible

**B1. The engine is vendored and frozen.** One program, pinned by sha256, updated only by taking an
upstream release — never by our own optimization work. The rebase in progress is the last engine
change. Why this is not merely a time-saver: a proof is about *a* geometry. Every kernel we edit
invalidates the constants some theorem was checked against. Engine churn is proof-destroying, and a
prover with a moving target cannot produce claims that stay true for a month.

**B2. The contract is the interface, not the IR.** Proof work targets a *kernel package contract*
(`schemas/contract.schema.json`: kernel, support_domain, obligations, numerical_contract,
allocation). The IR is one *implementation* of a contract, and it may be replaced — by the rebase, by
a future upstream release, by a different engine entirely — as long as the contract holds. This is
the layer that survives an engine swap, and it is why the contract, not `llm.loom`, is where our
claims live.

**B3. A decision, before the card.** Every proof target is chosen because a *configuration decision*
depends on it, and the theorem's verdict is recorded before any measurement: legal or illegal, with
the obligation that decided it. A theorem that no decision consults is a paper, not a tool.

The loop those three boundaries produce:

```
  candidate config  ->  contract legality (proved, CPU, seconds)  ->  [illegal: stop, record why]
                                                                 ->  [legal: card window, measured]
                                                                 ->  decision log: theorem verdict + measured result
```

## 3. Priority order, from what is already built

Not a wish list — each row names an artifact that exists today.

**P0 — close the loop once, on the thing we already have both halves of.** Arena geometry.
`KvFp8Row.fp8Row_cover` and friends exist; the empirical gate (`scripts/arena-geometry-check.py`) exists;
and the failure it would have prevented is on the record — the f16 variant that wedged the box had
readers at 2,048 B/plane and writers at 1,024, all in bounds, invisible to every stride check we then
had. Deliverable: stride agreement as a theorem over the deployed constants, the theorem and the gate
required to agree case for case, and the variant shown refused **by the theorem, on CPU**, with the
gate as corroboration. This is the first adjudicated decision, and it is close.

**P1 — the arithmetic config space, where the prover is already strong.** `strata-r9700`
(`not_attempted`) plus the occupancy cone (`r9700_simdCount`, `waveCapacity`, `lds_wgp_holds_two_cus`,
`alignUp_ge`) compose into a legality predicate over tile/occupancy choices. No data-dependent loads
are involved — it is arithmetic — so it is reachable now. Deliverable: one real tile choice for the
MoE or attention bucket, decided on CPU before a window, with the card confirming.

**P2 — decide the attention/MoE correctness question deliberately.** `q3-flash2-ts2-rdna4` is
`not_attempted` and cannot be attempted with the current machine model: its `Index` has no `load`
constructor and no z axis, which is exactly what a flash or MoE body needs. That is a machine-model
extension and a toolchain unification, both named in `docs/37`. Fund it as a research track with a
written scope, or shelve it — but do not drift into it, and do not let it block P0 and P1.

**Not on the list, deliberately: kernel coverage.** The reference package has 154 kernels we do not.
That is not a gap to close; it is a different program's design. Our claim set covers kernels that
carry measurable device time and that a decision depends on — a number in the low tens at most, not
248. Feature parity with a vendored engine is the weed.

## 4. What stops, today

| stop | because |
|---|---|
| optimizing the Inkling program | two weeks produced a fork 1.09-2.06x behind a package we can vendor. Negative return, and it invalidates proofs |
| choosing a proof target because the engine just broke something | that is how the programmes got crossed in the first place |
| proving kernels that the rebase will replace | the rebase is the last engine change; proofs go on contracts, which survive it |
| expanding the machine model before P0 ships | a decision produced by today's prover beats a capability shelf |

## 5. How the next stretch is judged

One **adjudicated decision per week**, recorded in a decision log with three fields: the config, the
theorem verdict and the obligation that decided it, the measured outcome. A week with a beautiful
lemma and no decision is not a week of progress; a week with a refused config is.

The engine appears in this programme only as context: a pinned sha, a throughput line in a table, and
the fact that it does not move. If a decision requires an engine change, the decision is wrong or the
engine is the wrong substrate — either way it is a direction question, not a task.

## 6. What would make this the wrong direction

Say it out loud if it becomes true: if P0 and P1 both need a machine-model capability we do not have,
then "make kernels faster and prove it" is a multi-month research programme, and the honest description
of the project changes from an optimization loop to a verification research effort with the engine as
a case study. That is a legitimate project. It is not the project described in this document, and the
difference must be a decision, not a drift.

## 7. §6's condition has occurred, and this is the decision (2026-12-08)

§6 said: if P0 and P1 both need a machine-model capability we do not have, the honest description
changes, and *the difference must be a decision, not a drift*. Both conditions are now measured, not
feared:

- the four named islands (cross-lane, MMA fragments, 64-bit views, loaded-value indices) leave the
  kernel union at **2.46 %** of launch sites (docs/55);
- the corrected acceptance figure is **96.96 %** of the program's construct stack inside nine families
  (ADR-018 amendment 2), i.e. acceptance is affordable (~80-125 engineer-days) and **behavioural
  verification is not** (the certificate method changes at the first loaded index; 800-1,300 modules,
  multiple person-years);
- concrete execution certification was investigated as the cheaper alternative and is **viable but
  dominated** (docs/56): kernel-evaluated `decide` tops out near 10³ accesses against ~10⁵ per deployed
  dispatch, and it certifies the model, not the device.

**The decision:** the programme's product is **optimized, architecture-specific Loom kernels for
Inkling 2 on AMD RDNA4 (gfx1201) and RDNA3.5 (gfx1151), with correctness established by the cheapest
adequate means.** Formal verification is the strongest of those means and stays; it is not the
deliverable and it is not a prerequisite for the next optimization.

### 7.1 The inversion this section corrects, again, and the one it does not

§1 corrected the engine-over-programme inversion. This corrects its successor: the **verifier**
became the product, and the optimization work that pays for it became the side activity. The tell was
in the metrics — proof coverage and reader acceptance were being reported as progress while decode
throughput and context capacity sat still.

What does **not** get abandoned, because each of these already served an optimization decision rather
than a coverage statistic:

| instrument | the decision it served |
|---|---|
| arena-geometry gate | refused the f16 split before card time; refused the deployed program against the fp4 storage (`STRIDE_MISMATCH program [1024, 2048] vs storage [1104, 2048]`) and passed the patched one |
| parameter-space sweep (docs/54) | decided the whole legal configuration space in 1.8 s; found the `physical32` assume over-promising the arena by ~34x |
| `KvReadAgree` + ADR-019 claim obligation | agreement holds **iff** the row-byte constants are equal — the reason a stride change can be reasoned about at all; bound on both paged-KV packages with a seven-leg checker |
| L1/L2/chain harnesses | caught the inverted L1 metric; grade the whole-model content equivalence (270 records, 0 mismatches) and now the MoE and attention chains |
| `NumericFormats` | e2m1→e4m3fn exact over all 16 codes, descriptor path proved equal — the certificate the fp4 KV work stands on |

### 7.2 How work is chosen and judged from here

Three assurance layers, in the order they are cheap:

| layer | mechanism | answers |
|---|---|---|
| formal | LARK/Lean, **extended only when an optimization needs it** | is this arithmetic sound for every parameter? |
| computational | rocjitsu emulator, independent oracles, chain harnesses | do these kernels compute what they should, on this input? |
| system | L1/L2 ladder, needle probe, soaks, determinism checks | does the whole engine still behave? |

**Metrics, replacing proof coverage as the primary measure:**

| metric | priority |
|---|---|
| aggregate inference throughput (prefill, decode, 4-stream) | primary |
| concurrent independent agents at depth | primary |
| context capacity | primary |
| numerical correctness (L2 content equality, KL, needle) | mandatory gate |
| model task performance | mandatory gate |
| memory-bandwidth utilisation | optimization metric |
| energy per generated token | optimization metric |
| formal proof coverage | supporting |
| reusable LARK extensions | secondary research contribution |

**The standing rule for any LARK extension:** it must name the optimization or the correctness risk
it serves, in the dispatch that commissions it. An extension with no consumer is a shelf item, and
`docs/46` B3 already says a theorem no decision consults is a paper, not a tool.

**The remaining budget line, unchanged:** B1 holds. The engine is a vendored dependency; optimizations
are program-, kernel-, deck- and layout-level, and an engine change is a direction question.

### 7.3 Which of the built machinery serves this, and which is parked

Audited 2026-12-08 against the restored mission. "Serves" means: it is wired into a decision an
optimization actually makes, and running it costs minutes.

| machinery | serves the mission by | verdict |
|---|---|---|
| arena-geometry gate (7 registered pairs) | refusing a memory-layout change by name before card time; it caught the f16 split and the fp4 storage mismatch | **keep** — every KV/layout change runs it |
| parameter-space sweep (docs/54) | decides the whole legal config space in 1.8 s; found the `physical32` over-promise | **keep** — every deck/assume change runs it |
| `KvReadAgree` + ADR-019 obligation + `kvread-agree-check.py` | the reason a KV stride change can be reasoned about: agreement holds **iff** the row-byte constants match | **keep** — runs in the gate already |
| L1 chain, MoE chain, attention chain, needle, L2 ladder | the correctness gate for a kernel change: device vs an independent oracle, plus whole-model content equality | **keep, and extend per optimization** |
| rocjitsu bridge | per-dispatch counters and device-vs-oracle comparison with no card | **keep** |
| `NumericFormats` certificate | the fp4 KV work stands on it; e2m1→e4m3fn exact over all 16 codes | **keep** |
| gate sections: doc-staleness, docs-index, patch-drift, decision-replay, contracts | stop a 52-doc, multi-repo tree from drifting; each caught real breakage this week | **keep** |
| decision records + claim obligations | durable "why we did this", replayed by the gate | **keep, stop expanding** |
| `refusal-census.py` + docs/43 | the record of where LARK stops; finished its job with ADR-018 amendment 2 | **park** — read-only history, no further maintenance |
| LARK reader extension programme | upstream-shaped contributions, and the tool if an optimization ever needs a proof | **park** — §7.2's rule: no extension without a named consumer |
| docs/54, 55, 56 | reference analyses of the configuration space, the islands, and concrete certification | **park as reference** |

The test applied to each row: does an optimization decision change if this runs? Where the answer was
no, it is parked rather than deleted, because two of them (the census, the island pricing) are the
evidence behind decisions that will be re-argued.

