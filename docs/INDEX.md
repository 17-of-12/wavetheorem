# INDEX — every doc in this tree

**Generated artefact — do not edit by hand.** Regenerate with
`python3 scripts/docs-index.py`; the `docs-index` section of
`scripts/cpu-only-check.sh` regenerates to a temp file and diffs
against this file, so it cannot drift. Each row's source of truth is the
doc's own front matter (`status`, `owner`, `superseded_by`) and its git
history (last-modified). The `modified` column is the committer date of the
last commit that touched the file; every doc received its front matter in
that same migration commit, so rows show 2026-12-06 until a doc next changes
— the column tracks commits, not prose. The `docs/29-READING-MAP.md` index
was deleted 2026-12-06: its job is this file plus `AGENTS.md` section 6.

## Reading paths

The three programme reading paths (census 2026-12-07):

- **New agent:** `AGENTS.md`, `docs/46-PROGRAMME-DIRECTION.md`, `docs/48-PROJECT-MAP.md` (§1, §3, §5), `docs/34-DEPLOYMENT-LEDGER.md`, `docs/42-OPERATING-MODEL.md`, `docs/21-AGENT-FEEDBACK.md`.
- **Proof worker:** `docs/18-PROOF-WORKFLOW.md`, `docs/02-TRUST.md`, `docs/32-CHALLENGE-FILES.md`, `docs/41-CLAIM-SCOPE.md`, `docs/14-KERNEL-INTAKE.md`, `docs/47-CHANGE-PROPAGATION.md`.
- **Engine worker:** `docs/46-PROGRAMME-DIRECTION.md`, `docs/34-DEPLOYMENT-LEDGER.md`, `docs/47-CHANGE-PROPAGATION.md`, `docs/20-DEPLOYED-KERNEL-INDEX.md`, `docs/44-DEF-GRID-GRAMMAR.md`, `docs/45-PROFILING-STACK.md`.

## Docs

| # | doc | title | status | owner | purpose | modified |
|---|---|---|---|---|---|---|
| 00 | `docs/00-HANDOFF.md` | WaveTheorem handoff | superseded | programme | Start at `[project-home]/AGENTS.md`. | 2026-12-06 |
| 01 | `docs/01-ENVIRONMENT.md` | Environment inventory (measured) | reference | ops | All facts below were measured on 2026-11-23 on the CPU workstation. | 2026-12-06 |
| 02 | `docs/02-TRUST.md` | Trust policy | normative | proofs | The project's value depends on its claims being honestly labelled. | 2026-12-06 |
| 03 | `docs/03-BACKLOG.md` | Backlog | reference | programme | Each item states what "done" means and what blocks it. | 2026-12-06 |
| 04 | `docs/04-DECISIONS.md` | Decisions | normative | programme | Short records of choices that are expensive to reverse. | 2026-12-09 |
| 05 | `docs/05-GPU-SESSION-BRIEF.md` | GPU session brief (the session that has the card) | superseded | engine | You are the session with access to the R9700 host. | 2026-12-06 |
| 06 | `docs/06-TOOLING-CRITIQUE.md` | The research narrative, audited | historical | programme | The narrative that produced the design brief (ChatGPT research summary, 2026-11-23) lists verification projects and a methodology. | 2026-12-06 |
| 07 | `docs/07-LARK-PORT-MEMO.md` | LARK port memo (adoption decision, with evidence) | historical | proofs | Question this answers: can we reuse the upstream verified-kernel project (`harsh-nod/lark`, MIT) instead of writing a verifier from scratch, and what exactly… | 2026-12-06 |
| 08 | `docs/08-KERNEL-SHORTLIST.md` | Kernels to try tomorrow (morning shortlist) | historical | engine | Source of truth: the shipped program at `[gpu-host]:/opt/loom/Inkling-2-Mini-fp8kv/program/llm.loom` (86,351 lines, 174 `kernel.def`, 48 `template.def`, 29… | 2026-12-06 |
| 09 | `docs/09-LOOM-READER-SPEC.md` | Loom Reader spec (v0) for the pinned LARK implementation | reference | proofs | Do not redesign; implement, or refuse with a reason. | 2026-12-06 |
| 10 | `docs/10-LEAN-OBLIGATIONS-DESIGN.md` | Design: the three Lean additions (uniqueWriter, preserves_outside, structural coverage) | historical | proofs | Nothing here has been compiled. | 2026-12-06 |
| 11 | `docs/11-FINISH-LINE.md` | What is missing from the instruction set, and what "finished" would mean | historical | proofs | Modelled today: `index.constant/add/sub/mul/div/cmp(ult)/assume`, `scalar.constant`, `scalar.assume`, `buffer.view`, `view.load/store`, `vector.load/store`… | 2026-12-06 |
| 12 | `docs/12-EXTERNAL-EVIDENCE.md` | External evidence gathered 2026-11-24 (web), for agents to work from | historical | programme | Collected because three of this project's decisions were made on "no public information exists". | 2026-12-06 |
| 13 | `docs/13-ROADMAP.md` | Roadmap: dual-target, upstream backends, public release | superseded | programme | Source: `~/Downloads/waveproof-dual-architecture-open-source-handoff.md` (2026-11-24), read in full and folded into this plan. | 2026-12-06 |
| 14 | `docs/14-KERNEL-INTAKE.md` | Kernel intake: the pipeline a manually written kernel must pass | normative | proofs | What this is: the gate between "a kernel someone wrote" and "a proof attempt is worth scheduling". | 2026-12-06 |
| 15 | `docs/15-KERNEL-QUEUE.md` | Kernel queue: what is actually live, and what proving it would take | reference | proofs | Read 2026-11-24 from the Inkling working tree (`[project-home]/projects/inkling/`) and the R9700 host. | 2026-12-06 |
| 16 | `docs/16-SPLIT-MUTATION.md` | Split-mutation confinement checker (Q1 obligation 1) | reference | engine | `scripts/check-split-mutation.py` decides, mechanically, whether a C-variant produced by inkling's `tools/c2/make_splits.py` differs from its base only at the… | 2026-12-06 |
| 17 | `docs/17-AGENT-AB.md` | Agent A/B: DeepSeek V4.1 Flash vs Qwen 3.6 27B, same investigation | historical | programme | Both agents got the identical prompt (read-only): *what is missing to prove `raceFree` for the Loom slot-copy certificate, and is there a cheaper route than a… | 2026-12-06 |
| 18 | `docs/18-PROOF-WORKFLOW.md` | Proof-work loop: what actually costs time, measured | normative | proofs | The suggestions were sound in general and mostly not our bottleneck. | 2026-12-06 |
| 19 | `docs/19-ROCJITSU-QUALIFICATION.md` | Rocjitsu Qualification (WP-038) | reference | engine | Sections, top to bottom: qualification on [gpu-host] (what the emulator is and is not) -> host policy correction -> the Loom->HSACO->Rocjitsu bridge -> the… | 2026-12-06 |
| 20 | `docs/20-DEPLOYED-KERNEL-INDEX.md` | Deployed kernel index — [gpu-host] live program | reference | engine | Scope (added 2026-12-07): this doc indexes [gpu-host]'s program only. | 2026-12-07 |
| 21 | `docs/21-AGENT-FEEDBACK.md` | Agent friction ledger | reference | programme | Every dispatch returns a `## Friction` section (AGENTS.md §9). | 2026-12-06 |
| 23 | `docs/23-EQUIVALENCE-METRICS.md` | Equivalence metrics: kernel oracle, KL, perplexity | normative | engine | Answers "should we measure perplexity?" and fixes where each level sits in the promotion pipeline. | 2026-12-06 |
| 24 | `docs/24-ENGINE-IDEAS.md` | Engine ideas worth borrowing (open-source serving stacks, 2026-11-27) | reference | engine | Survey of 16 pinned engines for concepts applicable to Loom on one R9700: 4 sessions × 196,608 ceiling, FP8 E4M3 KV, elastic 28 GiB pool, own compiler. | 2026-12-08 |
| 25 | `docs/25-KERNEL-TECHNIQUES.md` | Kernel techniques from external projects, and which to adopt on gfx1201 | reference | engine | Survey of 14 external kernel projects, 2026-11-27. | 2026-12-06 |
| 26 | `docs/26-ENGINE-INVESTIGATION-HANDOFF.md` | Engine-investigation handoff — start here | superseded | engine | [Deployment-state note, added 2026-11-28:] the "Deployed program" below (`9bcdfe18…`) is the state at this handoff's writing (2026-11-26). | 2026-12-06 |
| 27 | `docs/27-R9700-KERNEL-SOURCES.md` | R9700 kernel sources on this box, and the proof artifacts they feed | reference | engine | Companion to `docs/24` (what other serving stacks do) and `docs/25` (which kernel techniques are adoptable). | 2026-12-06 |
| 28 | `docs/28-MATHLIB-SCRATCHPAD.md` | Mathlib scratchpad: measured, and the rule | reference | proofs | Not part of the trusted build. | 2026-12-06 |
| 30 | `docs/30-REMAINING-LEDGER.md` | REMAINING-LEDGER.md — what is left on the decode step, with provenance | historical | engine | It was the deployed program on 2026-11-27 and is superseded — two deployments old as of 2026-11-28 (`648c2f3c…` 4-bit head, then `9a074ca9…` SWA s32, then… | 2026-12-06 |
| 31 | `docs/31-NEW-MATHS-ACTIONS.md` | What the November 2026 mathematics wave changes for us — and what it does not | reference | programme | Source: `[project-home]/projects/new-maths` (created 2026-11-27), read in full: README, TODO, HANDOFF, the scout report, and `docs/01`-`docs/07`. | 2026-12-06 |
| 32 | `docs/32-CHALLENGE-FILES.md` | Challenge files and the comparator | normative | proofs | This discipline is adopted from the certified GRH stack's Comparator pass — the transferable part is the discipline, not their code. | 2026-12-08 |
| 34 | `docs/34-DEPLOYMENT-LEDGER.md` | Deployment ledger (the single source of truth for what is deployed) | normative | ops | Rule: this file is the *only* place a deployment hash is written down. | 2026-12-09 |
| 35 | `docs/35-ZERO-STATE-VALUE-DESIGN.md` | Zero-state value half — the proof structure, worked out | reference | proofs | The structural half of `kernels/g_dsp_zero_state` is done (bounds, coverage, race freedom; certificate 18.6 s, axioms within the allowed set). | 2026-12-06 |
| 36 | `docs/36-DEPLOYMENT-PROOF-PATH.md` | Deployment proof path: from certified shapes to a deployed kernel | reference | engine | Design + measurement, no proofs, no Reader change. | 2026-12-06 |
| 37 | `docs/37-VERIFIER-ASSET-INVENTORY.md` | Verifier asset inventory: what is already proved, and what is not connected | reference | proofs | It exists because `docs/26` and `docs/36` describe the proof ceiling as if the formal machinery had to be built; it does not. | 2026-12-06 |
| 38 | `docs/38-UPSTREAM-PROCEDURE.md` | Upstream procedure | normative | ops | How work gets from this working tree to `github.com/17-of-12/wavetheorem`. | 2026-12-06 |
| 39 | `docs/39-THEOREM-CLASSIFICATION.md` | Theorem classification and campaign-1 feasibility | reference | proofs | Read-only classification of the 256 theorems in `THEOREMS.md`, done to answer one question: can the existing library support a proof-guided engineering… | 2026-12-06 |
| 40 | `docs/40-SUBAGENT-FIT.md` | Subagent fit — which model for which job, measured | reference | programme | A note for whoever dispatches the next agent. | 2026-12-09 |
| 41 | `docs/41-CLAIM-SCOPE.md` | Claim scope: a machine-checkable vocabulary (and what "covered" means) | normative | proofs | Docs/39 ranks the library by one property: whether a statement can *reject a candidate* — `wavesPerCu_eq_zero_of_lds_over_budget` is decidable, an `ESTIMATED`… | 2026-12-06 |
| 42 | `docs/42-OPERATING-MODEL.md` | Operating model — what WaveTheorem is for, and what it is not | normative | programme | This document is the thing to read before proposing work here, because most wasted effort in this project has been work that did not know which layer it… | 2026-12-06 |
| 43 | `docs/43-READER-REFUSAL-INVENTORY.md` | Reader refusal inventory, dispatch-weighted | reference | proofs | Question answered: which Loom Reader refusals actually block which deployed kernels, weighted by how much they matter. | 2026-12-09 |
| 44 | `docs/44-DEF-GRID-GRAMMAR.md` | The `kernel.def` grid grammar (what a pinned grid is allowed to contain) | reference | proofs | Question answered: how much arithmetic may a pinned grid expression contain before it should be refused, and what exactly does the Reader accept, resolve, and… | 2026-12-06 |
| 45 | `docs/45-PROFILING-STACK.md` | The profiling stack: what we actually have, verified 2026-12-03 | reference | engine | Every measurement this project has taken of Loom's own service has been taken from outside the dispatch: HTTP wall clock, a 32-row instrument cap in… | 2026-12-06 |
| 46 | `docs/46-PROGRAMME-DIRECTION.md` | Direction: the programme is the prover, the engine is a frozen substrate | normative | programme | This document exists because the inversion below recurred and was argued about twice rather than fixed once. | 2026-12-08 |
| 47 | `docs/47-CHANGE-PROPAGATION.md` | Change propagation: the premise, the part that was underspecified, and what now exists | reference | proofs | The premise is attainable and it is now partly built; the plan that was endorsed twice was too coarse to be wrong, which is why two weeks went past it. | 2026-12-06 |
| 48 | `docs/48-PROJECT-MAP.md` | Project map: where the truth lives | reference | programme | Audience: a fresh session that has to pick a copy of a kernel, a hash or a number and knows that several copies exist. | 2026-12-07 |
| 49 | `docs/49-FORMAL-PAPERS-INTAKE.md` | Intake: Google DeepMind `formal-papers` / PaperLib (borrow the governance, not the code) | reference | proofs | One item is a policy decision for Shawn (B), one is a small engineering task the proof lane can do (A), one is a "read before copying" (C). | 2026-12-06 |
| 50 | `docs/50-OPEN-ITEMS.md` | Open items: things left on the counter | normative | programme | One line per thing a run saw and did not fix. | 2026-12-09 |
| 51 | `docs/51-DEPLOYED-KERNEL-INDEX-APU.md` | Deployed kernel index — APU live program | reference | engine | Structure: one index per host + program. | 2026-12-07 |
| 52 | `docs/52-POOL-ACCOUNTING-MODEL.md` | Pool accounting model: committed / cached / limit / trim, from the recorded d3 windows | reference | engine | Purpose: a single page that answers three questions from the committed records only — what the pool does as fresh tokens accumulate on the d3 deck (4×192K… | 2026-12-09 |
| 54 | `docs/54-PARAMETER-SPACE.md` | Parameter-space sweep — the deployed program's own legal space, decided point by point | reference | engine | `scripts/parameter-space.py` replaces the hand-picked (program, storage, deck) triples in `scripts/arena-pairs.json` with an enumeration of the program's own… | 2026-12-09 |
| 55 | `docs/55-ISLAND-COSTS.md` | What "done with LARK/Loom integration" would cost — the four islands, priced | reference | programme | This document does not propose reopening that decision. | 2026-12-09 |
| — | `docs/REVIEW-20261202.md` | REVIEW-20261202 — static-review concerns, reproduced and triaged | historical | programme | An external static review raised seven concerns. | 2026-12-06 |

## Superseded

Docs whose work now lives elsewhere — `status: superseded`, or carrying a
`superseded_by` target. Read the target, not the doc.

| # | doc | status | superseded by |
|---|---|---|---|
| 00 | `docs/00-HANDOFF.md` | superseded | `AGENTS.md` |
| 05 | `docs/05-GPU-SESSION-BRIEF.md` | superseded | `AGENTS.md` |
| 13 | `docs/13-ROADMAP.md` | superseded | `docs/46-PROGRAMME-DIRECTION.md` |
| 26 | `docs/26-ENGINE-INVESTIGATION-HANDOFF.md` | superseded | `docs/46-PROGRAMME-DIRECTION.md` |
| 30 | `docs/30-REMAINING-LEDGER.md` | historical | `docs/34-DEPLOYMENT-LEDGER.md` |

## Vocabulary

- `status`: **normative** (rules other work must follow) · **reference**
  (describes or records) · **historical** (dated snapshot, kept for the
  trail) · **superseded** (replaced; see the section above)
- `owner`: **programme** (direction, dispatch, policy) · **engine**
  (kernels, serving, measurement) · **proofs** (Lean, certificates,
  verifier) · **ops** (hosts, deployment)
