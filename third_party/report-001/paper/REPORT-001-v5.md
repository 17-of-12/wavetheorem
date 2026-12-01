# Beyond Model Scale: Friction-Driven Environmental Improvement and Long-Horizon Local-First Autonomous Engineering

**An Empirical Case Study in Formal GPU Kernel Verification**

**17 of 12 Research — Technical Report 001, revision 5**

**Shawn Austin** — 17 of 12 Research — [user]@17of12.com — 28 November 2026

---

## Abstract

Discussions of machine intelligence are dominated by one axis: model scale. This report examines a second axis — the environment in which a fixed model operates — through a fully instrumented case of autonomous engineering.

A locally hosted 27-billion-parameter model, weights hashed and unchanged, executed a five-step formal verification assignment over 9 h 15 min and 1,577 assistant turns, across 31 automatic context compactions, with one human message and no remote inference. It produced 54 machine-checked Lean 4 theorems in a new 1,975-line module, integrated them into a certificate that we independently re-verified on a separate machine from the shipped artifacts, and left the certificate discharging its segment-equivalence obligation through its own theorem. No proof in the module uses `sorry`, `admit`, `axiom` or `native_decide`; the integrated theorem depends on two axioms, `propext` and `Quot.sound`.

We report the environment that made the session possible and then test the claims made for it. Three findings survive. Friction reporting can be induced by instruction (0 of 43 dispatched sessions before the instruction carried a friction section, 33 of 73 after) and then failed completely in the nine-hour session, which repaired a broken verification tool in passing instead. Fixes appear to stick: two tool-path defects with one pre-fix occurrence each do not recur, and a documented trap was violated once in 69 subsequent sessions. And a formal verifier found a defect — a shipped index bound that is false for the deployed tile configuration — that no agent report, monitor or test in the record produced.

Three claims do not survive. Agents did not repeat less work as the environment matured; the within-session re-read rate rose from 13.9 % to 44.0 %. Early task engagement did not predict endurance; the one robust correlation runs the other way and is most plausibly task scale. And nothing in this project demonstrates that environmental improvement raised capability, because no comparison against an unimproved environment was ever run.

We argue that the value of the environment is real but is spent elsewhere: on the cost of iteration, on the persistence of operational knowledge across sessions, and on the ability to verify an agent's work independently of its own assessment.

## 1. Introduction

### 1.1 The axis that is not model scale

The cost of an engineering assignment falls into two parts. There is the cost of deciding what to do — paid once, and worth the strongest reasoning available. And there is the cost of doing it — paid thousands of times, in failed builds, re-read files, retried commands and compacted context — which benefits from being free at the margin.

One session in this project made 1,591 tool calls and 31 compactions. Of its tool results, 351 carried a Lean or shell failure diagnostic; each had to be observed, diagnosed and retried. On a metered API, twenty-three failed builds before a lemma lands is a decision an engineer hesitates over, and hesitation inside an iterative loop is expensive in a way that never appears on an invoice. On a local fleet it is free at the margin and expensive only in electricity and wall-clock.

That is the local-first argument this report takes seriously: not that tokens are cheaper, but that iteration is the unit of engineering work and local inference makes iteration cheap.

### 1.2 What the case shows

A fixed-weight 27 B model, given an assignment that specified a design and required a certificate to be completed, integrated, re-proved and gated, completed all five steps unsupervised. The proofs it wrote verify. The integration was re-verified here, on this machine, from the shipped artifacts, and the certificate discharges its segment-equivalence obligation with the theorem the session produced.

The same session did not produce the friction report its assignment required, and the environment it worked in had been built by sixty previous dispatched sessions, sixteen of whose friction reports became changes on disk.

### 1.3 The three research questions

**RQ1 — Local execution capability.** Can a fixed-weight, locally hosted model sustain a complex formal engineering assignment through thousands of interactions and repeated context compactions? §9 answers with one documented instance and a precise scope.

**RQ2 — Environmental capability accumulation.** How do agents identify deficiencies in their environment, and are those discoveries converted into improvements that later work inherits? §4 and §7 report the mechanism and the measurements; §8 tests the stronger claim that accumulated improvement compounds through earlier task anchoring, and reports a null.

**RQ3 — Intelligence allocation.** How should local and external models be combined? §13 gives the allocation policy this project actually used, its cost structure, and the conditions under which it would stop being the right policy. No alternative allocation was run.

### 1.4 Contribution and honesty about it

The report contributes: a fully documented instance with its full transcript; an independent re-verification of the formal result; a friction dataset with a natural before-and-after and a measured failure; and three negative results that constrain the usual story about self-improving agents.

It does not contribute a demonstration that environments raise capability. That claim is published with stronger evidence than this project could add [1], and §2 says so before §7 can imply otherwise.

## 2. Related work

### 2.1 Environmental improvement is established

Agentic Harness Engineering runs a closed improver loop and lifts Terminal-Bench 2 pass@1 from 69.7 % to 77.0 % in ten iterations, above a human-designed harness at 71.9 %, with gains transferring to three other model families (+5.1 to +10.1 pp) and SWE-bench token use down 12 %; ablations attribute the gain to tools, middleware and long-term memory [1]. Their design includes decision observability: each edit carries a prediction, verified against the next round's outcomes.

How Do Coding-Agent Harnesses Self-Evolve asks agents to review completed sessions and propose harness changes: 125 proposals from 30 sessions, 24 implemented, 12 evaluated with and without, of which two eliminated the targeted action, one reduced it, four showed no reduction, and some added work [2]. That is the efficacy measurement this report lacks, and §7.6 says so where it matters.

Agentic Context Engineering treats context as an evolving artifact accumulated through execution and curation [3]; Darwin Gödel Machine searches over self-modifications [4]. Both differ from this setting in where discovery happens; the distinction is not claimed as novel.

### 2.2 What is specific to friction reporting

The mechanism here differs from reflection and from skill accumulation in one respect that the literature does not centre: **the agent reports a deficiency in its environment, not in its own reasoning.** A reflection loop asks a model what it did wrong; a friction section asks it what the *world* did wrong, and routes the answer to an orchestrator that can change the world rather than the prompt.

Whether that distinction matters empirically is unresolved. The closest evidence is the stale-instruction study [8], where agents recovered from bad guidance in 732 trajectories and repaired the underlying file in none of them. Routing the report to a party that can act on it is precisely the difference between that study's setting and this one.

### 2.3 Compaction, memory and instruction files

Compact-Bench measures what compaction costs: LLM summaries retain at most 16.0 % of recurring details against 79.1 % for mechanical extraction, and first-boundary production summaries retain 15.7 % [5]. CompAct-Bench evaluates compaction through downstream task completion with controlled retention ratios [6]. A third study finds 1 M-context models insensitive to compaction threshold, and no method beating default self-summarisation [7] — which is why our regime-specific result does not generalise upward.

Two 2026 studies disagree about repository instruction files: one finds no general success gain at over 20 % higher inference cost, with benefit confined to non-standard practices [9]; the other finds −28.64 % median runtime and −16.58 % output tokens with comparable completion [10]. Our floor file grew fourfold during the window (§7.2), and our traps are almost entirely non-standard practice, so the first result predicts our file helps exactly where those practices are required. We did not run that test.

### 2.4 Silent failures and verified kernels

A longitudinal taxonomy of silent failures in a production agent runtime documents failures whose error signal never reaches a human in actionable form, and finds roughly 70 % of them caught by human observation rather than by tests or audits [11]. Our §4.4 instance belongs to that class; their finding is a reason not to claim instrumentation would have caught it.

LARK establishes automated formal verification of LLM-generated GPU kernels against PyTorch references [13]; Browne, Lee and Salvi verify equivalence, thread safety and race freedom for generated CUDA kernels in Lean and VerCors [14]. An LLM producing Lean proofs about GPU kernels is therefore not novel. What differs here is the target — AMD RDNA4 semantics over a Loom IR kernel set — and the setting, in which the checker is part of the agent's environment rather than a post-hoc validation step.

One observation is offered as such: among mechanisms that improve an agent's environment, a **proof checker** is a distinct signal type, because it can dispute the specification rather than the implementation. §10.8 states how far our evidence for that extends.

## 3. Research framework

### 3.1 The conceptual model

The framework is a composition, not a theory:

```text
fixed model capabilities
        + persistent operational knowledge
        + agent-reported environmental friction
        + reusable tooling improvements
        + improved task specification
        + long-horizon context management
        + independent correctness verification
        = potential system-level capability
```

Each term is a component we built or inherited; the summing sign is the hypothesis. Nothing in this report demonstrates that the sum exceeds its largest term, and §8 reports an attempt to measure whether the terms compound.

### 3.2 Four improvement mechanisms

| mechanism | origin of improvement | evidence in this project |
|---|---|---|
| E1 explicit feedback | agent reports friction; orchestrator adjudicates | 33 of 73 dispatched sessions after the instruction; 0 of 43 before |
| E2 emergent remediation | agent discovers and repairs an obstacle mid-task | one instance: a missing `__main__` guard in a verification tool |
| E3 instrumented detection | a deterministic check flags an anomaly | mechanisms exist; **no recorded case** of catching something a human had not already noticed |
| E4 formal verification | a proof exposes a false assumption | one instance: a shipped `index.assume` bound proved false |

The mechanisms are not disjoint. An agent reading its tooling can find what a monitor would find; E2 did, once.

### 3.3 What would falsify the framework

Three observations would each damage it, and two were found: that a mature environment does not reduce repeated work (§7.5 — it did not), that early engagement does not predict endurance (§8 — it did not), and that a verifier finds nothing the other mechanisms cannot (§10.6 — it did find something, once).

The framework therefore survives in weakened form. The environment's value in this record is not demonstrated as capability amplification; it is demonstrated as (i) recursion cost, (ii) cross-session persistence of operational knowledge, and (iii) an independent check on the agent's own claims.

## 4. Friction-driven improvement

### 4.1 The protocol

Seventeen hours into the project, the floor file gained a section requiring every agent to end its report with a friction section: unclear or contradictory directions, tool defaults that surprised it, tooling it needed and did not have. The orchestrator adjudicated each item, recorded the decision in a ledger, and folded accepted items into the environment before the next dispatch. A friction line was a required deliverable, not a complaint box.

### 4.2 What the instruction did

| window | dispatched sessions | with a friction section |
|---|---:|---:|
| before the instruction | 43 | 0 (0 %) |
| after | 73 | 33 (45 %) |

Counting rule: 116 dispatched sessions belong to this project, from an event set of 118; one belongs to a different project and one is a research dispatch from the evidence collection, both excluded. This is an **uncontrolled observational before-and-after comparison** — the instruction was never withheld from a comparison set, no arm was randomised, and the dispatches differ in task, model and length. It establishes compliance, not efficacy.

Sixty-nine items were collected; agents classified 35 themselves (16 missing tooling, 8 misleading default, 6 unclear direction, 5 prompt defect), and 34 arrived as prose. Sixteen are traceable to a specific change on disk: a counter-extraction tool, three generations of a kernel line index, a fixture-provenance gate that refuses an out-of-bounds case before the card is touched, deploy-script refusal paths, and a measurement-methodology repair that invalidated a class of earlier benchmark numbers.

### 4.3 Where it failed

The nine-hour session's assignment required a friction section at the end of its report. It produced none.

Two explanations are consistent with the transcript and neither is established. Structural: the mechanism assumes a reporting boundary per dispatch, and a nine-hour single-assignment session has one, at the end, after 31 compactions. Priority: at the close of a long task, finishing the deliverable may outrank housekeeping. Separating them requires an intervention this project did not run.

The absence was verified mechanically: the section header appears in the transcript only in the system prompt, the assignment text, and compaction records carrying the instruction's wording. No assistant message contains a friction report.

The practical implication is concrete. A reporting requirement placed at the end of a long assignment may be a poor design; reporting at milestones — each verification failure, each restore — is a plausible alternative that remains untested.

### 4.4 What happened instead

In the final hour the session noticed, while reading its own tooling, that `python/wavetheorem/challenge.py` had no `__main__` guard. The invocation documented in the package README imported the module and exited 0 having done nothing: a silent no-op believed for weeks. The agent fixed it and mentioned it in passing; later agents inherit the repair.

Against a documented base rate of zero repairs in 732 trajectories [8], one instance is a counterexample rather than an anecdote, and it obliges us to say what differed. Their agents were routing around a stale instruction, where leaving the file alone is correct. Our agent hit a broken tool on which its own acceptance check depended. The two observations are consistent with a common account — agents repair what lies inside their declared scope and route around what does not — which is a hypothesis here, not a finding.

### 4.5 Did the fixes stick?

The cleanest available test of whether friction reporting produced benefit: a defect with a datable fix and a signature that recurs if unfixed.

| defect | signature | before the fix | after |
|---|---|---:|---:|
| Lean toolchain not on `PATH` | `lake: command not found` | 1 session (25 Nov) | **0** |
| `lean` not on `PATH` | `lean: command not found` | 1 session (24 Nov) | **0** |
| unbounded `find /` (documented trap) | an executed `find / …` command | — | **1**, on 27 November, in 69 sessions |

Two signatures were measured and discarded as contaminated: `AUDIT FAIL` and fixture-stamp strings appear in 22 and 5 sessions, but most hits come from agents grepping the source that defines those strings. A signature a `grep` can trigger is not a signature.

**Verdict.** The evidence is consistent with fixes sticking, and equally consistent with the defects being rare. The trap violation is the useful case: documentation prevented recurrence in 69 sessions and failed in one, which is what a documentation-based control looks like — high yield, not a guarantee.

### 4.6 What the ledger cannot tell us

Forty-one ledger rows record what changed and why. None records what the change was expected to do, or whether it did. This project therefore cannot say that any of its sixteen attributable improvements improved anything.

That is a defect in our own instrumentation, and a companion study supplies the number to read it against: 3 of 7 changes efficacious, 1 partially, 4 with no effect [2]. Our sixteen unattributed rows should be read against that figure rather than against optimism.

## 5. System architecture

FIGURE:figs/fig1-architecture.pdf|The executed path and its feedback loops. Solid arrows are the execution path for the session of §9; dashed arrows are the feedback loops that produced environmental change over the six-day project.

### 5.1 Platform and division of labour

WaveTheorem is an application of a larger engineering platform. The distinction matters: the environment described here was assembled for this project, and not every platform capability was involved in the reported session.

| platform component | purpose | used in §9 |
|---|---|---|
| orchestration and dispatch | assignment formulation, delegation, host-aware queuing | yes, for tasking |
| local inference fleet | sustained execution at zero marginal API cost | yes |
| context management and compaction | sessions beyond the native context window | yes, 31 times |
| observational memory | operational knowledge across sessions | yes, as a compaction input |
| friction reporting and ledger | identification and adjudication of environmental limits | instruction present, no report produced |
| verification tooling | independent assessment of artifacts | yes |
| retrieval and reranking over history | selection of relevant prior work | not used |
| job-type classification | routing assignments by kind | not used |

We call the resulting arrangement **externally tasked, locally executed autonomous engineering**. Provenance matters, so:

| component | source |
|---|---|
| research objectives | human |
| assignment construction | human-directed, remotely hosted orchestrator |
| engineering execution | local 27 B model |
| context management | local compaction model |
| in-execution decisions | local agent |
| tool execution | local infrastructure |
| proof checking | Lean, offline |
| human intervention during execution | none |
| remote model calls during execution | none |

A human engineering organisation works this way when a principal scopes an assignment and staff execute it. The evidence supports execution autonomy, and the report uses the word in that sense only.

### 5.2 The three trees, one card, and the rules of engagement

Engineering ran across a proof tree (Lean 4, core-only: `ring`, `norm_num`, `by_contra` unavailable), a GPU-program tree, and a pinned third-party verifier checkout with its own toolchain. One GPU on a shared production host was ours — an R9700 with a device serial, running a serving unit we were permitted to stop, re-point at a scratch program, and restore. The rules governing that host are in the floor file, and they are why a six-day project did not become an outage on someone else's machine.

### 5.3 The floor file

`AGENTS.md` is read every session: tree layout, pinned artifact identities, command chains, facts an agent would otherwise grep for, the numbered traps that have already cost someone a day, and the rules of engagement. It began at 8,853 bytes with 10 numbered items and ended the window at 33,146 bytes with 36. The literature is divided on whether such files help (§2.3).

### 5.4 Gates versus reports

The CPU-only verification gate builds proofs, runs the axiom audit, performs the independent `nanoda` check with its sabotage control, re-checks one specific certificate when the pinned checkout is present, compares the live deployment hash against the ledger, and verifies patch completeness.

A gate stops work; a report becomes a line in a document. Most durable improvements in this record are former reports promoted to gates.

Scope note, used again in §10: the zero-state value certificate is **not** among the certificates the gate re-checks. Its verification is a separate invocation, and the two results are reported separately.

### 5.5 The fleet and its share of the work

Execution ran on local servers: a 27 B model on two R9700s with several batched slots, a 62 GB single-file model on a unified-memory APU, a 35 B mixture-of-experts on a second APU, and a small model used only for compaction. Dispatch was host-aware, with queuing rather than contention.

Of the 5,533 assistant turns in the engineering record, 4,057 (73.3 %) ran on local models and 1,476 (26.7 %) on remote. All compaction and observational-memory work ran locally at zero marginal cost.

Counting rule: the frozen archive holds 6,110 assistant turns across three top-level and 73 dispatched sessions. Of those, 577 belong to the research and evidence collection that produced this report; only the 5,533 engineering turns are cited as engineering results.

## 6. Experimental methodology

### 6.1 What kind of study this is

An exploratory, single-case, observational study with one complete long-horizon session, a natural before-and-after in an instruction, and one artifact set that can be verified independently of the agent that produced it. It contains no randomisation, no control arm and no inferential statistics.

### 6.2 Data

| source | what it provides |
|---|---|
| full session transcript (3,236 JSONL records) | turns, tool calls, timings, token usage, compaction records |
| verification logs | certificate verdict, axiom audit, comparator, gate |
| git history in both trees | what changed, when, by which commit |
| friction dataset | 118 dispatched sessions, 69 items, categorisation |
| per-session classification | discovery, task-read, edit, verify, failure diagnostics |

### 6.3 Measurement rules

Counts are computed by scripts shipped with the package, never read from a display. Tool calls are classified mechanically into discovery, task-read, edit and verification actions; a failure is a tool result containing a Lean or shell diagnostic under a stated pattern, not the harness's `isError` flag, which marked only 36 of the 351 failing results. Token and turn counts come from the harness's usage records, extracted from the transcript and recomputed.

### 6.4 Claim vocabulary

Every assertion in this report carries one of: reproduced here (the certificate verdict), measured from the transcript (all counts), recorded evidence (timings and gate results we did not re-run), hypothesis (anchoring, the scoping account), or not established (efficacy of environmental improvement). §10.5 lists exactly which verification claims fall in the recorded category.

### 6.5 Reproduction

The certificate was re-verified on a second machine from the shipped artifacts: exit 0, `"status": "verified"`, one accepted attempt, six obligations. That single reproduction moves the central formal claim from *reported* to *verified here*, and it is the only verification claim in this report that was re-executed.

## 7. Environmental evolution

### 7.1 What accumulated, over six days

| artifact | start | end |
|---|---:|---:|
| floor file | 8,853 B, 10 numbered items | 33,146 B, 36 numbered items |
| design and operational documents | — | 34 documents, 68,415 words |
| ledger rows recording adjudicated friction | 0 | 41 |
| mechanical gates | build, audit | build, audit, nanoda, ledger check, patch completeness, fixture stamps, selftest |

### 7.2 Why the floor file grew

Every one of the 36 numbered traps corresponds to an incident that cost an agent a working day. The file is where that cost is paid once instead of repeatedly, and §4.5 measures the payoff and its limit.

### 7.3 The sixteen attributable changes

Sixteen friction items are traceable to a change on disk (§4.2). They vary in kind: one is a measurement-methodology repair that retroactively invalidated benchmark numbers, several are gates promoted from reports, and three are successive generations of the same index tool — which is itself a finding, since each generation fixed the previous one's defect and the project never established, until a later window, that the index was correct.

### 7.4 The environment as a working surface

The environment that the nine-hour session inherited included: a design note specifying the lemma ladder, the route that times out and the two approaches that do not work; a structural certificate that verified in 18.6 s; a fixture-stamp gate that refuses a mismatched case before the card is touched; and a floor file that names the toolchain-path trap that had cost an earlier agent a session.

That list is the honest content of "accumulated improvement". None of it is capability in the model; all of it is work that the model did not have to do again.

### 7.5 The counter-example: agents did not repeat less work

If the environment absorbed friction, agents should presuppose more and re-read less. Measured as the share of file reads that hit a path already read in the same session:

| window | sessions | re-read share |
|---|---:|---:|
| 24–25 November (early environment) | 19 | **13.9 %** |
| 27–28 November (mature environment) | 31 | **44.0 %** |

The rate more than tripled. The later sessions were longer and handled larger assignments, and re-reading after a compaction is often correct, so this is not simply waste. But it contradicts the natural reading of "the environment means agents repeat less", and the report records it rather than explaining it away.

### 7.6 What the environment did not buy

No environmental change in this record has been shown to improve an outcome, because none was ever evaluated with and without (§4.6). The measurable benefits are narrower: work not repeated across sessions, defects that stopped recurring (§4.5), and a specification that a verifier could check (§10).

## 8. Early task anchoring

### 8.1 The hypothesis

If an agent reaches substantive task material sooner, a larger share of the history the compactor later reads concerns the task itself, and the compacted state may carry objectives, constraints and reasoning strategies with higher fidelity. On that account the benefit of a mature environment is not the ten or twenty turns of discovery it saves, but the shape of the trajectory it makes possible.

The hypothesis is attractive and it is close to what the operator observed. It is also untestable as stated, and where it can be tested in this corpus it fails.

### 8.2 What the operator observed

An impression, formed during the campaign: agents in the mature environment began substantive proof work around the fourth assistant turn, against 15–30 turns early in the project — a 73–87 % reduction.

### 8.3 The measurement

Mechanical definitions (`METRICS.md`), 70 engineering sessions, call-level classification:

| question | measurement | verdict |
|---|---|---|
| does time to first task-specific read fall? | 21 calls in the first session; 1–2 in every dispatched session after 25 November | yes, for a documentary reason: handoffs began naming the design document in their first instruction |
| is the opening spent fighting the environment? | startup failure ratio 0.0 in the median session, never above 0.2, across 70 sessions | no — the opening was spent reading, not failing |
| does time to first implementation fall? | medians by day 34, 38, 10, 25, 44.5 calls; range 6–99, median 25; the nine-hour session is 56 | no |
| does early implementation predict endurance? | Spearman rho (first-edit latency, session length) = **+0.55**, n = 73; startup discovery vs length **+0.49** | it predicts in the wrong direction |

Both positive correlations are most plausibly task scale: a larger assignment needs more setup and produces a longer session. Assignment prompt length, the only scale measure available for every session, does not explain them (rho +0.10, +0.11), which is a weak test since prompt length is a poor measure of what a task demands.

### 8.4 The one positive observation

The nine-hour session's first compaction fired seven minutes in and produced a 4,629-character summary. Hand-checked against that text: the objective, the design reference and the instruction not to rediscover it, the prohibition on substituting the route known to time out, the rule against weakening a statement to make it pass, and the axiom constraint were all present.

The mechanism is visible in the summary itself: it carries the **assignment message verbatim** under a user heading. The constraints survived because the handoff stated them, not because the agent began work early.

### 8.5 Does mathematical strategy survive compaction?

Eight sessions compacted at least twice. Test: does the summary name the session's mathematical target at the first boundary and at the last?

| session start | compactions | named in first | in last |
|---|---:|---|---|
| 24 Nov (main session) | 3 | yes | **no** |
| 25 Nov | 2 | no | no |
| 25 Nov | 2 | no | no |
| 26 Nov | 2 | no | no |
| 27 Nov | 2 | yes | yes |
| 28 Nov 03:36 | 4 | yes | yes |
| 28 Nov 10:48 | 5 | yes | yes |
| 28 Nov 11:51 (nine-hour) | 30 | yes | yes |

Four of four late sessions keep the target through every boundary; one of four early sessions does. That is the pattern the hypothesis predicts — and with n = 8, differing tasks and no control, it is a suggestion, not a test.

### 8.6 The reformulation worth carrying

The proposition the evidence supports is narrower and better specified: **an environment helps long-horizon retention by making constraints prominent in the handoff, not by shortening the path to work.** That is testable in an afternoon with two handoffs differing by one sentence, and it is the version future work should carry.

## 9. Long-horizon local execution

FIGURE:figs/fig2-timeline.pdf|Tool activity in ten-minute buckets across the nine-hour session. Grey lines mark compaction boundaries, green labels mark commits by stage, and the lower row shows the distribution of the 31 compactions.

### 9.1 The assignment

The session began at 2026-11-28T11:51:42.435Z with one human message: complete the value half of a zero-state certificate by defining the extraction function and proving it equal to the specification for the pinned demonstration shape; render the theorem into the certificate generator; update the claim manifest so only what is proved is claimed, marking outside-preservation as not attempted; regenerate the release patch and re-prove it from a pristine base; run the full gate. The report was to end with a friction section.

### 9.2 Results

| stage | outcome | evidence |
|---|---|---|
| value module | 1,975 lines, 46 public theorems (+8 private lemmas), zero `sorry`, 12 commits | clean build, axiom audit |
| ladder to `extract = spec` | proved for the pinned shape | `#print axioms` |
| rendering theorem `value_matches_spec` | landed in the generator | commit `079e1c0` |
| obligation bound to the theorem | manifest claim discharged | commit `034d07a` |
| certificate regenerated | patch re-proved | commit `03683fe` |
| final | `lark verify` VERIFIED; comparator 5/5; gate exit 0 | commit `0f008a8` |

The design note required the value half to add O(1) kernel work rather than evaluate the state directly, and the agent took that route.

### 9.3 Measurements

| metric | value |
|---|---|
| runtime | 33,308.475 s = **9 h 15 min 08 s** |
| assistant turns | 1,577 |
| messages | 3,170 |
| input / output / cached-read tokens | 7,445,162 / 2,242,005 / 145,668,416 |
| aggregate processed tokens | 155,355,583 |
| reasoning tokens | 1,773,868 (79.1 % of output) |
| peak context | 144,686 tokens |
| compactions | 31 |
| tool calls | 1,591 (1,383 shell, 142 read, 51 edit, 9 write, 5 ls, 1 recall) |
| tool results carrying a failure diagnostic | 351 (22.1 %) |
| human messages | 1; zero steering |
| subagent invocations, remote calls, model switches | 0 / 0 / 0 |
| metered inference cost | **$0** |

Model: Qwen 3.8 27B, IQ8R (`w8a8_fwht128`), weights 30,876,340,224 B with SHA-256 recorded, served by `radiance` 2.2.0 at a pinned container digest, tensor-parallel over two R9700s, six slots, 200 k context, int8 KV cache. The endpoint alias historically read Qwen 3.6; the weight hash is the authority.

### 9.4 Where it struggled

Nine builds failed before the ladder's fourth lemma landed. A `simp` made no progress and was replaced by an explicit rewrite. A coercion defaulted to `Nat` where `Int` was needed. A line break before a `.foldl` changed the parse. And one environment fact, that the toolchain is not on `PATH`, was established, used, then re-established after a compaction boundary (§9.5).

One failure in five is normal for this work, and it is part of the RQ1 answer: what a local model needs is not the absence of failure but failures that are cheap to detect and cheap to correct.

### 9.5 One boundary crossing, documented

The whole of our evidence for knowledge loss is one event, not a rate.

The absolute toolchain path was established at 15:06:31Z, three seconds after a bare `lake` invocation failed, and was in use at 15:06:38Z and 15:06:42Z. Compaction 13 fired at 15:17:01.915Z. The bare invocation returned at 15:17:56Z and again at 15:18:00Z; the path was re-derived at 15:18:09Z by a `which lake` probe.

One boundary, two failed calls four seconds apart, 68 seconds of recovery. The recovery was cheap because a cheap probe existed, which is a property of the environment as much as of the compactor.

### 9.6 The retention asymmetry

Across 29 successful resumptions, strategic knowledge survived: objective, plan, position in the design table, progress through the proof, permitted axiom set. Tactical knowledge was re-derived: the toolchain path once, the renderer source location repeatedly (`docs/35` appears 104 times in the session's tool calls), constants already checked.

Documented traps were not re-derived; they were re-read. `AGENTS.md` was referenced 202 times and the ledger `docs/21` 66 times. That is correct behaviour for a file-resident fact, and it also means trap retention cannot be measured here: a fact that is re-read cannot be observed to be lost.

### 9.7 Restart cost

Sessions producing no edit and no verification: 24 of 70 (34 %), consuming 950 of 6,701 tool calls (14 %). Inspection of assignment prompts shows **20 of 68 dispatched sessions (29 %) were read-only by instruction** — reviews and audits where producing no artifact is correct. The no-artifact population is therefore mostly deliberate. What remains after that correction is four sessions expected to produce changes that did not: restart cost, in the sense of abandoned work, is not a significant term in this corpus.

## 10. Formal verification results

### 10.1 What was reproduced, by us, today

Not read from a log — executed on a second machine from the shipped artifacts:

| field | value |
|---|---|
| command | `lark verify kernel.loom --reference … --task … --output …` |
| exit status | 0 |
| verdict | **`"status": "verified"`** |
| attempts | `[{"attempt": 1, "accepted": true}]` |
| obligations | 6 |
| model profile | `scalar-v1`, model sha256 `3e36db60…` |
| mutable buffers | none |

**Verdict: the integration claim is `proved_concrete`, independently reproduced.** The paper's central formal claim therefore rests on execution rather than on a report.

### 10.2 What the six obligations discharge

The generator records each obligation's mode, and where the mode is weaker than "structural", a refusal note:

| obligation | mode | theorem | refusal recorded by the checker |
|---|---|---|---|
| `loom-structural-shape` | structural | — | none |
| `trace_equality` | computed | `htrace_unit` | "proved by `rfl` over the full launch … **not a structural derivation**" |
| `bounds_in_allocation` | **exhaustive** | `bounds_in_allocation` | "decided in a single pass over the 256 concrete accesses … **no structural bounds lemma is cited**" |
| `coverage_exactly_once` | structural | `coverage_exactly_once` | none |
| `race_free` | structural | `race_free` | none |
| `segment_equivalence` | structural | **`value_matches_spec`** | none |

Two consequences, neither in earlier revisions of this report.

**Bounds is exhaustive, not structural.** `bounds_in_allocation` enumerates the 256 concrete accesses of this launch shape. It is a real proof about this shape and nothing more; it does not carry to another tile geometry. A reader taking "bounds proved" to mean "proved for the kernel family" is over-reading it, and the checker says so itself.

**`trace_equality` is a computation.** Lean evaluates the 256-thread execution and compares it with a recorded trace. That is `rfl` over a closed term, not a derivation.

The honest summary: three structural obligations, one enumeration over a concrete shape, one computation, and one structural obligation discharged by the session's theorem.

### 10.3 Axiom dependencies

From our own run's audit, 43 declarations in this certificate, three distinct axiom sets: `[propext, Quot.sound]`, which includes `value_matches_spec`; `[propext]` for a few list lemmas; and `[propext, Classical.choice, Quot.sound]` for index lemmas using classical reasoning.

The session's theorem uses exactly two axioms. That is verified by execution rather than read from a report.

The **allowlist** is `[propext, Classical.choice, Quot.sound]` in `WaveTheorem/Checks/AxiomAudit.lean`, which fails the build on anything else; its teeth are aimed at `native_decide`, which introduces a per-theorem axiom. `nanoda-check.sh` independently permits a fourth name, `Lean.trustCompiler`.

An audit-coverage boundary worth stating: the project's audit trusted list holds **236 declarations, none of them a certificate theorem**. The session's theorem is audited by the certificate generator's own audit (the 43 above), not by the project's list. Two audit surfaces exist and they do not overlap.

### 10.4 Created in the session, inherited from before

| created in-session | inherited |
|---|---|
| `Lark/ZeroStateValue.lean` — 1,975 lines, 54 declarations, 12 commits, all inside the 9 h 15 min window | the design note specifying the ladder, the route that times out and the two that do not work |
| 107 lines in the structural renderer, 23 in the certificate generator | the structural certificate half that verified in 18.6 s beforehand |
| | the entire verification toolchain |

**Attribution, stated plainly: the session implemented a specified design end to end and produced 54 proofs on a route it did not choose.** The intellectual scaffolding was human and prior; the formalisation was the session's. That is the distinction a reviewer will test.

### 10.4.1 What the agent actually read

A transcript audit of the nine-hour session, matching every tool call's path and command arguments against the kernel-derived paths, and attributing each call's returned bytes:

| material accessed | tool calls | returned bytes | largest single result |
|---|---:|---:|---:|
| generated Lean certificate (`certificates/lark/Main.lean`) | 29 | 203,119 | 55,410 |
| task specification | 4 | 12,539 | 8,038 |
| kernel source directory (`src/`, listing only) | 9 | 1,933 | 599 |
| direct reads of the kernel source file | **0** | **0** | — |

**Method and its limits.** The audit covers the complete transcript (3,236 JSONL records, 1,577 assistant turns, 1,591 tool calls). Every assistant tool call was matched on its `path` or `command` argument; each match was attributed the JSON length of its immediately following tool result. Two limits apply and are stated rather than glossed: a source read performed through an indirection that does not name the path in the arguments would not be matched, and counted bytes include JSON escaping overhead. The finding is therefore *no named reads of the kernel source in this transcript*, not *the source was never in the agent's context by any route*.

**The agent's working interface was a formal specification, not the implementation.** It reasoned against 203 KB of generated Lean and 12.5 KB of task description, with directory listings as its only contact with the source tree. This is a statement about where the reasoning happened. It is **not** a causal claim: no comparison arm worked from the implementation instead, so the report cannot say that reasoning against a specification caused the outcome, only that this is the mode in which it occurred.

**What that architecture implies, stated as a design principle rather than a finding.** A specialised toolchain can transform an engineering problem into a representation a smaller model can reason about: here, a 4,191-line Lean certificate in place of a kernel source file. Whether that transformation is what made a 27 B model sufficient is untested; that it is the shape of the arrangement is visible in the transcripts.

### 10.5 What reproduction covers, and what it does not

Standalone proof verification and end-to-end pipeline reproducibility are different accomplishments, and the second is not implied by the first.

| level | what it establishes | vendor artifact required |
|---|---|---|
| rechecking the generated Lean proofs | the certificates verify as written | **no** |
| replaying the agent's formal workflow | the session's reasoning is inspectable end to end | no |
| regenerating the certificate from the kernel | the translation step reproduces | **yes** |
| independently validating the kernel-to-specification translation | the formal statement means what the kernel does | **yes** |
| establishing correctness of the deployed GPU binary | the machine code is correct | no — it requires device-level evidence the ladder supplies, and this report contains none for this kernel |

This report establishes the first two. The third and fourth are the pipeline's claims, made by the renderer's authors and not independently assessed here. The fifth is outside the scope of a certificate over a modelled machine (§10.6).

### 10.6 Recorded evidence only

| claim | status |
|---|---|
| certificate verifies in 18.272 s | not reproduced: our run was not instrumented for duration |
| comparator 5/5 | not reproduced: separate script, log recorded |
| patch re-proves from a pristine base | not reproduced: would need a clean clone and full build |
| regression gate exit 0 | not reproduced: gate inputs include out-of-tree state |
| 92 + 22 + 58 tests pass | not reproduced: recorded |
| `nanoda` re-check with sabotage control | not reproduced: recorded in the gate log |

### 10.7 Boundaries of the result

**The certificate is a derived representation.** `Main.lean` is generated from the kernel and encodes its modelled semantics in Lean; it is not the vendor's source text, and it is not independent of it. What licensing status attaches to a generated representation of that kind is not adjudicated here. The record supports three distinct statements and conflates none of them: the session contains no verbatim vendor source; the artifacts it worked on are derived representations of that source; and the proofs in `ZeroStateValue.lean` are independently authored. Only the third is unambiguously ours.

From the checker's own scope and assumption lists: bounded concrete shapes and one-dimensional launches only; float32 buffers, scalar `+ - * max`; no PTX or tensor-core collectives; trusted beyond the kernel are Lean 4.19.0 and its kernel, the pinned scalar GPU machine model, the Python CUDA/HIP parser and lowering, the token read-back formatter, and the PyTorch AST formalisation of the reference. `preserves_outside` is `not_attempted`. Nothing here is a statement about compiled machine code.

### 10.8 The defect the checker found

A deployed kernel's `index.assume` bound was `2097216`. For the shipped tile configuration the correct bound is `2097407`, and the violation is a 191-wide band: `chunk1_assume_bound_refuted` proves the deployed value false. The kernel was correct with respect to its stated assumption, and the assumption was wrong. The pipeline saw nothing inconsistent: every dispatch succeeded, every test passed, every artifact hash matched the ledger.

Two qualifications. It is a statement about arithmetic — that the assumed quantity is not an upper bound for the launch configuration — and whether the false bound produces an out-of-bounds access on the device is a separate empirical question this project did not demonstrate. And it is one instance: among the four mechanisms of §3.2, the verifier is the one that found a defect of this class, in this project. Sixteen verified works were searched and no antecedent was found for a proof checker used as an environmental improvement signal; that is a search, not a literature review, and the observation is offered as a question.

## 11. Computational economics

### 11.1 Direct costs

The nine-hour session cost **$0** in metered inference. The six-day study cost **$3.9504**, reported as $3.95. Components, from per-model token counts against published prices: a flash-tier model at $0.30 / $1.20 / $0.006 per million input / output / cached-read tokens gives $0.3555 + $0.8844 + $0.9945 = $2.2344 for 738 turns; a pro-tier model at $1.32 / $3.96 / $0.044 gives $0.4237 + $0.6059 + $0.6864 = $1.7160 for 165 turns. The components round to $2.24 and $1.72, whose sum is $3.96 — rounding in presentation, not arithmetic. Electricity for local inference is approximately 13.6 kWh, about $1.63.

### 11.2 What is excluded

Hardware: two R9700-class accelerators and two unified-memory APUs are capital, and at any realistic amortisation the hourly cost of the local fleet exceeds zero by a wide margin. Operator time is not priced: 91 human turns in the main engineering session, 159 across all sessions if dispatched prompts are counted. Compaction workers are local and therefore $0 in the same sense as the main session — no marginal charge, full capital cost.

### 11.3 The denominator we do not have

The right measure is cost per verified artifact. Our record does not contain it. A comparable experience report found that delegation to a local worker did not consistently reduce frontier-model cost per verified outcome [12], which is exactly the caution this section needs. We can state the metered cost of one successful nine-hour session and the completion behaviour of autonomous assignments; we cannot state a cost per verified outcome across a comparable task distribution.

### 11.4 What the economics do support

The marginal API cost of iteration is zero, and iteration is the unit of this work. Iteration still consumes electricity, hardware time, and capacity other work on a shared host cannot use. And a fixed-weight model plus a mature environment is a capital-good arrangement rather than a per-token one: environment and weights are reusable, and the recurring cost is power and depreciation. Both are properties of this deployment; a team with a generous API budget and no local hardware is not obviously worse off, and this report does not argue that it is.

## 12. Limitations and threats to validity

**n = 1 for the headline session.** The failure modes may be specific to this assignment's shape.

**No control arm anywhere.** The friction before-and-after has no comparison set, no randomisation, and dispatches differing in task, model and length. It establishes compliance, not efficacy.

**Environmental benefit is not demonstrated.** No change was ever evaluated with and without (§4.6). The measurable benefits are narrower: work not repeated across sessions, defects that stopped recurring, and a checkable specification.

**Two measured claims failed.** Agents did not repeat less work (§7.5), and early engagement predicted endurance with the wrong sign (§8.3). Both are reported rather than explained away.

**The anchoring evidence is thin.** Its strong form is unsupported; its weak form rests on one hand-checked compaction summary and an n = 8 retention pattern (§8.5).

**Reproduction is partial.** One verification claim was re-executed (§10.1); six are recorded evidence (§10.5). The report labels them per claim rather than as a block.

**Verification scope.** Modelled properties of a pinned kernel set; bounds established by enumeration over one concrete shape; `preserves_outside` not attempted; two live binary properties (ring-buffer modulo, endianness) unproved.

**Self-reported operational data.** Counts come from the harness's accounting, extracted by our scripts. Both are ours.

**Tasking provenance.** Execution was local; assignment construction was not (§5.1).

**Transcript-audit coverage.** The source-access finding in §10.4.1 rests on matching tool-call arguments. It would miss a read performed through an indirection, and it counts JSON bytes rather than file bytes. It is evidence of absence in the named-call record, not proof that the implementation was never in context.

**Licensing of derived representations.** Not resolved, and not resolvable by a transcript audit (§10.7).

**Reference checking.** All fourteen works were verified by identifier against the arXiv API — title, authors, date, abstract — but their bibliographies were not surveyed, so a relevant paper we did not find may exist.

## 13. Enterprise adoption framework

### 13.1 The allocation policy this project used

| work | property | allocated to |
|---|---|---|
| objectives, acceptance, adjudication | decided once, high consequence | human |
| assignment construction, decomposition | per task, wide context | remotely hosted frontier model |
| proof construction, build repair, patch regeneration | thousands of narrow iterations | local 27 B model |
| context management | continuous, cheap, high frequency | local small models |
| verification | deterministic | Lean, offline |

The rule this suggests: **allocate to the local tier any work whose value is denominated in iterations, and to the external tier any work whose value is denominated in judgement.** Iterations are cheap locally and expensive remotely; judgement is the reverse, because one wrong decision propagates through thousands of iterations. The rule predicted where this project's failures landed: the strategic misjudgement came from the orchestrator, the many tactical failures from the executor, where they were also fixed.

### 13.2 What an organisation should expect to spend

Not tokens. The recurring costs of this pattern are: hardware capital, power, and engineering time on the environment. The last is the largest and the least obvious. The floor file, the gates, the ledger and the fixture stamps in this project represent days of human and agent time, and they pay back by being inherited rather than by being clever.

### 13.3 The three conditions under which this is the right choice

1. **The work is iterative and the iterations are individually cheap to verify.** Proofs, tests, fixtures and gates are the enabling condition. Without verification, cheap iteration is cheap guessing.
2. **The operational knowledge is reusable across assignments.** A one-off task does not accumulate enough environment to matter.
3. **Latency and data locality matter more than peak capability per token.** Everything here ran on hardware the project owned.

Where any of the three fails, the allocation rule should be revisited — in particular where per-verified-outcome cost is measured and delegation turns out not to pay [12].

### 13.4 What would change the recommendation

A demonstration that a frontier model in the executor role completes these assignments at materially lower cost per verified artifact; a verification regime that cannot be checked offline; or a regulatory constraint on local model deployment. None was tested here.

## 14. Future research

Six questions are carried forward in `BACKLOG.md`, none blocking this publication. Three are cheap because the apparatus exists.

**R-1. Does a proof checker surface defects that reports and monitors miss?** Needs a defect population with channel attribution; our 36 traps and 69 friction items are the seed. The judgement call is whether a single-project population can be representative — probably not, which is why this is a backlog item.

**R-2. Does repair follow declared scope?** Two observations, one hypothesis, one afternoon of work: a 2×2 over defect kind and scope statement.

**R-3. Message-resident versus file-resident operational facts.** Compact-Bench's paired method [5] is the right instrument; the open part is the population — a 27 B local model at a 143 k trigger on proof-checked work.

**R-4. Does the floor file help, and on which task class?** The two 2026 studies disagree [9, 10]; our traps are non-standard practice, which yields a two-cell pre-registered prediction.

**R-5. Prediction-verified ledger.** Add `predicted_effect` and `verified_effect` to the ledger and let the next ten adjudicated items form a pilot sample at zero cost.

**R-6. Cost per verified outcome.** Needs an amortisation schedule, measured wall-clock per accepted artifact, and operator turns per artifact. The policy assumption must be stated, not measured.

## 15. Conclusion

A locally hosted 27 B model, with weights that never changed, executed a nine-hour formal engineering assignment end to end and left behind 54 machine-checked Lean theorems in a new module, a certificate that we re-verified independently from the shipped artifacts, a patch that reproduces from a pristine base, and a gate that exits zero. It did so with one human message, no remote inference and no metered cost.

Around that result this report has tried to be exact about what the environment contributed. Concentrated improvement is real: friction reporting can be induced by instruction, fixes appear to stick, and a documented trap held for 69 sessions before failing once. But three claims the environment story would like are not supported by the record: agents did not repeat less work, early engagement did not predict endurance, and no environmental change was ever shown to improve an outcome.

What is left is less exciting and more useful. The environment's value here is recursion cost, cross-session persistence of operational knowledge, and an independent check on the agent's work. The nine-hour session is a demonstration that the architecture can hold for a working day; the interesting question, which this report cannot answer and does not pretend to, is how to make that day repeatable.

## Appendix A. Reproduction

1. Extract the sanitized package: `tar -xzf 17of12-report-001-*.tar.gz`.
2. Recompute every count: `python3 scripts/session_metrics.py`, `scripts/tokens_by_model.py`, `scripts/enrich_friction.py`, `scripts/tte.py`.
3. Regenerate both figures: `python3 figures/make_figs.py` against `figures/timeline-data.json`.
4. Recompute the source-access audit: for each assistant tool call, match `path` and `command` against the kernel-derived path patterns, and attribute the JSON length of the following tool result. Expected: 29 calls / 203,119 bytes against the certificate, 4 / 12,539 against the task specification, 9 / 1,933 against the source directory, and no call whose argument names the source file itself.
5. Re-verify the certificate: clone LARK at `provenance/BASE_COMMIT`, apply `provenance/lark-loom-v0.patch`, then `lark verify` with `--reference`, `--task` and `--lean` as in `provenance/REPRODUCE-PROOFS.md`. Expected: exit 0, `"status": "verified"`, one accepted attempt, six obligations.
6. Rebuild the manuscript: `python3 md2tex.py REPORT-001-v4.md REPORT-001-v4.tex && tectonic REPORT-001-v4.tex`.

## Appendix B. Metric definitions

Six quantities are defined precisely enough to be recomputed, in `METRICS.md`: time to task engagement, time to first implementation, time to first verification, startup failure ratio, discovery-prefix length, and compaction retention. Per-session values are in `task-engagement.json` (70 sessions). "Task context density" appears in earlier drafts and is **not** measured; it should not be quoted until someone defines it.

## Appendix C. References

All fourteen works were verified by identifier against the arXiv API on 28 November 2026.

1. J. Lin, S. Liu, C. Pan, L. Lin, et al. Agentic Harness Engineering: Observability-Driven Automatic Evolution of Coding-Agent Harnesses. arXiv:2604.25850, 2026. https://arxiv.org/abs/2604.25850
2. C. Treude and S. Baltes. How Do Coding-Agent Harnesses Self-Evolve? An Empirical Study of Retrospective Adaptation. arXiv:2610.34938, 2026. https://arxiv.org/abs/2610.34938
3. Q. Zhang, C. Hu, S. Upasani, B. Ma, et al. Agentic Context Engineering: Evolving Contexts for Self-Improving Language Models. arXiv:2510.04618, 2025. https://arxiv.org/abs/2510.04618
4. J. Zhang, S. Hu, C. Lu, R. Lange, et al. Darwin Gödel Machine: Open-Ended Evolution of Self-Improving Agents. arXiv:2505.22954, 2025. https://arxiv.org/abs/2505.22954
5. R. Sun, J. Cai, K. Zhao, W. Zhou, et al. Compact-Bench: Measuring What Context Compaction Costs Long-Horizon Coding Agents. arXiv:2610.31710, 2026. https://arxiv.org/abs/2610.31710
6. J. Chen, L. Chen, Y. Chen, S. Dou, et al. CompAct-Bench: A Benchmark for Working-Context Compaction in Long-Horizon Agent Tasks. arXiv:2611.25673, 2026. https://arxiv.org/abs/2611.25673
7. J. Salle, H. Bhatnagar, M. Bethge, S. Abdelnabi, et al. Benchmarks Are Surprisingly Compaction-Friendly. arXiv:2610.31778, 2026. https://arxiv.org/abs/2610.31778
8. T. Mehtiyev, B. Tadesse, L. Arkoh, W. Assunção. When Instruction Files Go Stale: Documentation Debt and Hidden Cost in Coding Agents. arXiv:2611.09802, 2026. https://arxiv.org/abs/2611.09802
9. T. Gloaguen, N. Mündler-Sasahara, M. N. Müller, V. Raychev, et al. Evaluating AGENTS.md: Are Repository-Level Context Files Helpful for Coding Agents? arXiv:2602.11988, 2026. https://arxiv.org/abs/2602.11988
10. J. L. Lulla, S. Mohsenimofidi, M. Galster, J. M. Zhang, et al. On the Impact of AGENTS.md Files on the Efficiency of AI Coding Agents. arXiv:2601.20404, 2026. https://arxiv.org/abs/2601.20404
11. W. Wu. When Errors Become Narratives: A Longitudinal Taxonomy of Silent Failures in a Production LLM Agent Runtime. arXiv:2606.14589, 2026. https://arxiv.org/abs/2606.14589
12. V. Jain. Beyond Benchmarks: Can Small Open-Weight Models Get Real Coding Work Done? arXiv:2610.34241, 2026. https://arxiv.org/abs/2610.34241
13. Z. Zhang, J. Nie, H. Wu, et al. LARK: Lean-Assisted Reasoning for LLM-Generated GPU Kernels. arXiv:2611.02028, 2026. https://arxiv.org/abs/2611.02028
14. A. Browne, E. Lee, C. Salvi. Proving LLM-Generated GPU Kernels Correct and Safe: Floating-Point Verification in Lean and VerCors. arXiv:2610.24548, 2026. https://arxiv.org/abs/2610.24548

## Appendix D. Revision history

| revision | change |
|---|---|
| 1 | case study of one session, eight sections |
| 2 | three research questions; axioms and friction counts corrected after external review |
| 3 | early task anchoring added as a hypothesis with its measurement |
| 4 | restructured to fifteen sections; independent Lean review integrated (§10); behaviour analyses added (§4.5, §7.5, §8.5, §9.7); adoption framework (§13); the two failed claims promoted to §12 |
| 5 | source-access audit added (§10.4.1) with its coverage limits; reproduction split into five levels (§10.5); derived-representation and licensing distinction stated (§10.7); the audit's limits added to §12. No new material beyond the transcript. |

The engineering work was not repeated, extended or re-measured for any revision. Every correction is a statement about the existing record.
