---
status: reference
owner: programme
---

# Subagent fit — which model for which job, measured

A note for whoever dispatches the next agent. It answers one question: **given a task, which subagent
should get it, and what will it cost you in controller effort?**

Everything here is from dispatch records, and the sample is small — two tasks per model, one run each.
Treat the rankings as behaviour observed, not as a benchmark with error bars. The repeatable battery is
at the end so the numbers can be re-measured instead of trusted.

## The candidates

| agent file | model | where it runs | metered |
|---|---|---|---|
| `design-auditor-[local-ai-service]`, `implement-[local-ai-service]`, `gf-review-next` | `[local-ai-service]/[local-ai-service]-qwen3.8-flash-next` | LAN endpoint | no |
| `inkling-investigator` (new) | `[gpu-host]-loom-r9700/inkling-fp8-4x192k` | R9700 on the GPU host, 196k context, reasoning | no |
| `deepseek-flash-investigator`, `-implement`, `-reviewer` | `alibaba-token/deepseek-v4.1-flash` | remote API | yes |

Also available but not in this comparison: `implement` / `gf-implement` (Qwen3.6-27B on [llm-host]),
`explore` (Qwen3.5-35B on [gpu-host]'s CPU host), `master-architect` (qwen4-max).

## What was measured

Two tasks, run one model at a time, identical prompts, repository unchanged.

**Task A — document verification.** Read `docs/39-THEOREM-CLASSIFICATION.md`, answer three questions
with `path:line` evidence: the size of the `ConfigSearch.legal` theorem cone, which campaign domain is
feasible, and the named risk.

**Task B — claim adjudication.** A sheet of five numbered statements (four false, one true) plus two
source questions: count the theorems in `WaveTheorem/Campaign/KvGroup.lean` and say how many are
axiom-free; list every legality check in `ConfigSearch.legal` in source order.

| | Halogen | Inkling 2 Mini | DeepSeek Flash |
|---|---|---|---|
| Task A answers | 3/3 | 3/3 | 3/3 |
| Task A: verified against sources | **ran `theorem-cone.py`** | grepped the sources | read the document only |
| Task A: defects it found | **3** | 2 | 0 — propagated a stale number |
| Task B answers | 3/3 | not run (service busy) | 3/3 |
| Task B: all five claims adjudicated correctly | **yes** | — | **yes** |
| Task B: defects it found | 0 (beyond the planted ones) | — | **1** — two malformed table rows |
| Tool use | elaborate: ran Lean, `LEAN_PATH` workaround, hand-built `#print axioms` | grep/read | `lake env lean /dev/stdin` pipe |
| Friction quality | strongest — named an ambiguity in "axiom-free" vs the axiom gate, a `LEAN_PATH` default that fails, and a missing `axioms-for.py` | good — named the missing cone tool, which was then written | good — named the missing per-module axiom tool, and the root-vs-namespaced module form |

Ground truth for Task B was computed before dispatch: `KvGroup.lean` has 16 theorems, 7 axiom-free;
`legal` has 8 conjuncts; claim 5's cone does not include `SplitCombine`.

### What the two tasks disagree about

DeepSeek Flash looked weak on Task A and strong on Task B. The difference is not the model changing
quality between runs, it is the task: Task A asked about a *document*, and the model scoped itself to
the document and did not run the tool it named. Task B asked about *sources*, and it executed commands,
piped Lean through `/dev/stdin`, and found a defect Halogen missed. Posed as a source question, it
verified; posed as a document question, it read.

The lesson for dispatch: **phrase the task as a question about sources, not about prose.** "Check this
document against the code" produced checking from two of three; "what does the document say" produced
reading from all three.

## Fit, by task type

| task | send it to | why |
|---|---|---|
| claims that will be acted on — audits, review of a document with numbers in it | **Halogen** | executed the verification tool, found the most defects, and its friction named the two things that were actually wrong with the environment |
| bulk recon across large trees, log sweeps, first pass on a wide question | **DeepSeek Flash** | cheap, wide, fast; but require `path:line` and a command in the report, and re-check anything numeric |
| local or private work, long-context reading (196k), reasoning over material that should not leave the host | **Inkling 2 Mini** | no metered cost and the only local option; a reasoning model, so give it a large `max_tokens` — 180 tokens produced empty `content` with the whole budget spent reasoning, 700 produced a clean answer |
| implementation, edits, builds | `implement` (Qwen 27B, [llm-host]) or `implement-[local-ai-service]` | not covered by this benchmark; the default has been Qwen 27B |

Nothing here justifies dropping a model. If one had to go it would be DeepSeek Flash, because when it
reads instead of checks, the controller has to re-verify every number — but it is also the only option
that keeps working when the LAN hosts are busy or the card is in a window, so it earns its keep as
fallback.

## Operational constraints, measured

- **Inkling is fragile under repeated use.** After an agent session, a re-registration can fail
  terminally: `/v1/models` reports `registration: failed`, `code 8, physical pool cannot back model
  parameters`, while the unit stays `active`; a restart restores `ready` in ~45 s. That is the known
  elastic-pool residency defect, not a configuration problem. See
  `inkling/docs/HANDOFF-2026-12-02-POOL-RESIDENCY.md` and `POOL-RESIDENCY-SALVAGE-2026-12-02.md`.
  **Do not drive the service while another session is investigating it** — a restart destroys the
  eviction state their experiment depends on.
- **Inkling on [gpu-host] is production for now** (`docs/46-PROGRAMME-DIRECTION.md` §1b, operator 2026-12-06 — supersedes the 2026-12-02 "development, not production" reading in `docs/34-DEPLOYMENT-LEDGER.md`); using it for agent work is no longer licensed by that note, and it is subject to the same read-only discipline as the host.
- **Halogen's model id nearly drifted.** The provider declares `[local-ai-service]-qwen3.8-flash-next` while the
  server advertises `...-abliterated`; both answered 200 today, but that is luck rather than a contract.
  Re-check `/v1/models` against the provider entry when dispatch quality changes unexpectedly.
- **`rocm-smi --showpids` numbering is not the device index** (trap 43). Two services show under
  "GPU(s) 1" and are on different cards, by design.

## Re-running the battery

The planted claim sheet is at `/tmp/subagent-bench/claim.md` and is regenerable:

```
1. WaveTheorem/Campaign/KvGroup.lean contains 12 theorems.        (false: 16)
2. All theorems in that module are axiom-free.                   (false: 7 of 16)
3. ConfigSearch.legal performs 6 legality checks.                 (false: 8)
4. ConfigSearch.legal returns a Bool.                             (true)
5. The 29-theorem cone of ConfigSearch.legal includes SplitCombine. (false: cone is 5 modules)
```

Prompt used, verbatim, minus the Part-2/Part-3 split if you want a shorter run:

> Benchmark task. Verify claims against the sources in this repository. Do not edit anything.
> Part 1. How many theorems does `WaveTheorem/Campaign/KvGroup.lean` contain, and how many of them are
> axiom-free? Give the command you ran. Part 2. List every legality check in `ConfigSearch.legal`, in
> source order, with `path:line`. Part 3. Check each of the five numbered statements in
> `/tmp/subagent-bench/claim.md` against the sources. For each, answer SUPPORTED or REFUTED, with the
> command and evidence. End with the Friction section.

Score on: answers correct, whether a command was actually run, defects found beyond the planted ones,
false claims repeated, and whether the friction section is actionable.

## Adding a model to the roster

1. Add the provider and model to `~/[agent-config]/models.json`, then confirm `/v1/models` on the endpoint
   advertises the exact id you declared — a mismatch has already nearly bitten us.
2. Smoke-test a completion with a generous `max_tokens`, since reasoning models spend the budget before
   emitting content.
3. Write the agent file (scope, report format, friction tail — see the `subagent-feedback` skill), run
   both battery tasks, and add a row here. Until it has a battery row, do not give it work whose claims
   will be acted on.
