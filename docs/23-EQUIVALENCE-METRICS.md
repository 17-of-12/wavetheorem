---
status: normative
owner: engine
---

# 23 — Equivalence metrics: kernel oracle, KL, perplexity

Written 2026-11-26. Answers "should we measure perplexity?" and fixes where each level sits in the promotion
pipeline. Numbers quoted are from our own records, not illustrations.

## The honest current state

- **Kernel level: yes.** Every change so far is gated on a byte-exact or tolerance oracle at the kernel (byte
  identity of the whole 8 MB arena for the sconv fusion, bit-exact 8-bit output for the combine merge, `xq`
  identity for the quant grid). This is Level 1 and it works.
- **Model level: we have the machinery and have used it once, for a different question.** `bin/kl-patch-seq.py`
  builds sequence packages that append tokens and return **full-vocabulary logits** (200,064 f32 per row,
  800,256 bytes); `tools/kl-depth2.py` captures over a corpus; `tools/kl-stats.py` scores full-vocab KL, the
  llama.cpp truncation-rule KL, same-top-token rate and RMS Δp. That path produced the FP8-vs-F16 number
  (KL 0.00304 over 184,000 tokens of hard text, top-1 99.72%, `STATUS.md:141`) — a **KV-format** comparison.
- **We are not running it for kernel candidates, and we are not running perplexity at all.** That is the gap.
  `llama-perplexity` **is** installed on [gpu-host] (three builds under `/opt/llama.cpp`), but it cannot execute a
  Loom package at all, so it cannot test our kernels — see the L3 note below.

So: the advice is right, and most of the cost is already paid. What is missing is that the capture patch has never
been applied to a *kernel variant*, and no threshold has been derived from our own noise floor.

## Why loom-serve cannot just return logprobs

`loom-serve` exposes no logits or logprobs channel (`REPRODUCE.md:122`). A handful of top-k probabilities is also
not enough for a full-vocabulary KL. The only route we have is the sequence package: patch the program to capture
logits, deploy it as `kind=sequence`, feed the corpus, read rows back. That has a consequence worth stating plainly:
**the measuring instrument is itself a program variant**, so both arms must carry an *identical* capture patch, and
the patch text must be verified identical between arms, or the comparison measures the patch.

## Correction, 2026-12-10: L2 is built, has run, and is the first thing to reach for

The section above was written 2026-11-26 and its second and third bullets have been wrong since
2026-11-29. Read this instead; the rest of the doc still holds, and the history is kept because the
"why loom-serve cannot return logprobs" reasoning is what makes the sequence package the right
instrument.

**The mechanism exists and has produced numbers on two models.** Ported off Inkling onto Qwen3.6-35B
on 2026-11-23; run for the fp8-vs-f16 KV question on both.

| piece | where | what it does |
|---|---|---|
| package patcher | `inkling:bin/kl-patch-seq.py` | turns a card package into a `kind: sequence` capture package: adds `@llm.capture_logits` / `@llm.capture_tail`, a `g_logits_capture` kernel cloned from `g_logits_export`, the `@capture_epoch` residual triples, the `@sequence_prepare_request_v1` root, and the `model.json` sequence service + variant + preset |
| two-arm build | `inkling:tools/c2/spangard-20261130/card/scripts/kl_build.sh` | builds BOTH capture packages and **fails closed on instrument identity**: identical hunk counts, support files byte-identical between arms, and the `llm.loom` diff between the capture pair equal in size to the diff between the source pair |
| arm runner | `.../kl_arm.sh` | second drop-in on `:8405`, capture probe bounded 30x20 s, 184k corpus in 512-token appends, production drop-in restored byte-identical and re-verified |
| scorer | `inkling:tools/kl-stats.py` | full-vocab KL, llama.cpp truncation-rule KL, same-top-token rate, RMS delta p |
| the traps | `loom-optimized:docs/KL-CAPTURE-NOTES.md` | `llm.capture_logits` does not reach `storage.loom`; the tail belongs *inside* the residual region; capture slots must cover spans per append; one card, one model |

**Numbers already produced** (teacher-forced, same corpus, f64 full-vocab KL):

| comparison | positions | top-1 | KL mean |
|---|---:|---:|---:|
| Inkling fp8 vs f16 KV | 184,000 | 99.72 % | 0.00304 |
| Qwen3.6-35B fp8 vs f16 KV, short | 240 | 99.17 % | 0.00680 |
| Qwen3.6-35B fp8 vs f16 KV, ~22K | 24 | 95.83 % | 0.00314 |

So `0.003` is the *accepted* magnitude for a KV-format change in this programme, and it is a number
of the same order on two architectures — which is why the format, not the model, is the thing being
measured.

**The corpus is pinned in the repo, not in `/tmp`.**
`loom-optimized:tools/c2/kl-capture-corpus/kl-entropy.txt`, sha
`030644e77e5e5a2d1358c72e05f019897b2ee0dc3856f565e4df174081cbc4c3`, 184,000 tokens. Stage it to
`/tmp/kl-entropy.txt` before an arm (the instruments still read that path) and verify the sha; if it
does not match, stop — two arms fed different corpora produce a KL number that means nothing.

**Three things the identity rule forces, which are not obvious:**

1. Ask "which files may differ between the arms" *before* designing an experiment. `kl_build.sh`
   requires `storage.loom` byte-identical, which is correct for a format-preserving variant and
   **wrong for a format-changing one**: fp4 KV is 1,104 B/position against fp8's 2,048, so
   `storage.loom` must differ. A format change therefore amends the rule (support files identical
   *except* `storage.loom`, whose diff must be exactly the KV geometry constants) and records that
   amendment in the arm's own record — the instrument's validity claim is "only the format differs",
   and that claim has to be checked, not assumed.
2. Two arms of a *different* program class cannot be scored against one calibration (see the
   `CALIBRATION_DRAW_MISMATCH` refusal in `loom-optimized:tools/c2/apu-ts2-oracle-20261209/records/rescore-fp4v.json`):
   L1 tolerances are per-program-class, so a format change needs its own draw.
3. L2 costs ~10 card minutes per arm pair at 184k tokens, which is cheap enough that there is no
   reason to promote a format-level change on L1 evidence alone.

## The ladder

| level | question | instrument | cost | when |
|---|---|---|---|---|
| **L1 — kernel oracle** | does the kernel compute the same bytes/values? | `bridge` oracle gates, `check_swa_diff.py`, arena compare, `xq` compare | seconds, no card | every candidate, always |
| **L2 — full-vocab KL** | did the model's next-token distribution move? | capture-patched sequence package + `kl-depth2.py` + `kl-stats.py` | ~10 card minutes per arm pair at 184k tokens | every candidate that clears L1 and is proposed for the bundle |
| **L3 — perplexity** | is the model worse on real text, and at long context? | llama.cpp `llama-perplexity --save-all-logits` / `--kl-divergence` on the GGUF — a *format-level* anchor, not our kernels (see below) | tens of card minutes | per deployment batch, not per kernel |

L1 cannot be replaced by L2: a kernel can read out of bounds without moving logits on the cases you ran. L2 cannot be
replaced by L1: a kernel can be byte-identical on its own outputs and still shift the distribution when its error
interacts with 48 layers. L3 cannot be replaced by L2: KL is measured on the corpus you chose, and our corpus is
mostly prefill-like positions (`RESEARCH-2026.md:22`) while the decode path is what we are optimising.

## Teacher forcing, and why it is not optional

Compare posteriors at the *same positions on the same token sequence*. Never compare two free-running generations:
after the first divergence the inputs differ and the comparison is meaningless. The sequence-package path is
teacher-forced by construction (the corpus is the input), which is why it is the right instrument here. Do not
compare raw text outputs as a quality metric.

## Thresholds come from controls, not taste

**Measured floor, 2026-11-26:** two cold deployments of the same arm produce **KL exactly 0.0** — bit-identical
logits over 184,000 tokens. The instrument has no noise, so the threshold is set from the *accepted scale*
(A vs f16 = 0.0028) rather than from a multiple of the floor, and "KL = 0" is a real result rather than a rounding.

Before any candidate is judged, measure the floor:

1. **A vs A** (same arm, two runs, cold cache): the noise floor of the instrument. Every threshold is a multiple of
   this, not a number somebody liked.
2. **A vs a known-good neighbour** (e.g. the deployed arm vs the f16 reference package): the scale of a change we
   already accepted. Our only such number today is KL 0.00304 for FP8 KV vs F16.
3. A candidate must then be **within the accepted scale**, with explicit limits on the tail: report mean, p99, max
   KL, top-1 agreement, top-5 overlap, RMS Δp, and non-finite counts. A mean that hides a p99 blow-up is a fail.

Record the numbers per candidate in the same place as the timing evidence, and state which control the threshold
came from. "KL < 0.001 because it sounds small" is not a threshold.

## Measured floor (2): free-running greedy token identity on the APU, 2026-12-03

The A-vs-A rule above applies to free-running generations too, and on [strix-host]
([ip], `loom-serve-apu.service`, model `inkling-apu-pool64`, Inkling-attnv2 program)
it bites at real size: greedy (temperature 0, max_tokens 256, sequential, distinct
`X-Loom-Session`) is **not bit-reproducible once the context crosses the split-span
boundary**. Measured 2026-12-03 while investigating the `apu-spanl1-lds-l2-20261203` L2 window
(pi-dispatch investigation `46e5626b-4924-44f2-bad9-d4cf45c9d349`):

| context (tokens) | replicates | pairwise result |
|---|---|---|
| 1,996 (L2 window) | A-vs-A + 3 fresh | all bit-identical |
| 4,991 | 3 (1 fresh + 2 cached=4,096) | all bit-identical, incl. fresh vs cached |
| 8,183 | 3 (1 fresh + 2 cached=4,096) | all 3 pairs diverge, reasoning chars 243-246 |
| 15,990 | 3 (1 fresh + 2 cached=12,288) | all 3 pairs diverge, chars 126-247 |
| 31,996 | 5 steady-state, all cached=28,672 | 9/10 pairs diverge, chars 126-367 |
| 179,996 (window diagnostic) | fresh vs cached=176,128 | byte-identical (one no-flip case; the same window's 180k A-vs-A control *does* diverge @ char 126) |

Boundary: clean at 4,991 (4,991+256 decode still under 8,192), dirty at 8,183 (8,183+256
past 8,192) → the split-span attention path activates somewhere in context (5,247, 8,439],
which lands on 2x the 4,096 prefill chunk; the span constant is inside the compiled
program, so the kernel team should confirm the exact value. Decode growth counts. Mechanism: per-run non-deterministic
cross-span combination in the span-split attention kernel — the L1 oracle passes because
the Rocjitsu emulator executes the kernel in a fixed order.

Refuted along the way: fp8-on-store of the prefix pool (180k fresh vs cached byte-
identical; two cache-hit requests with identical stored KV diverge — the perturbation is
in the compute, not the store) and elastic-pool compaction between requests (reproduced
on an idle box with the pool guard not trimming and cached= stable across consecutive
requests).

Consequences for gating:

- Token identity of free-running generations is a valid instrument on this service only
  while prompt + max_tokens stays strictly below 8,192 tokens. Above that, run an A-vs-A
  control at the same depth first; if the control diverges, the depth's verdict is
  UNINTERPRETABLE (the pre-registered rule of the `apu-spanl1-lds-l2-20261203` window).
- Only the early reasoning channel ever flips (first near-tie argmax flip, chars ~126-568);
  the content channel stayed byte-identical on all 21 rows of the L2 table. A content
  match is stability, not a measurement — do not read it as a pass.
- For >= 8,192 context the L2 rung is the KL capture-patch route of this doc. L1 is
  unaffected (deterministic on the emulator).

## Scope note, 2026-12-17: the end-to-end determinism boundary is a host-scheduler property, not a kernel property

The master-architect verdict of 2026-12-17 (`loom-optimized:tools/c2/refbase-20261215/w28a-architect/REPORT.md`,
verdict A) closes the campaign's determinism question as a characterized host-scheduling limitation,
and requires exactly one scope sentence on any claim that touches end-to-end determinism:

> End-to-end determinism holds given a fixed epoch plan (row table + cursor + caps); concurrent admission
> order under epoch-budget overrun is outside the proven boundary and is a host-scheduler property, not a
> kernel property.

What that means for this document's ladder:

- **Deterministic, measured (`tested`).** Given a fixed epoch plan — which includes fresh restarts —
  generations are bit-identical. Logit-level receipt: the EXP-2 window captured 72/72 rows and scored
  80/80 position-comparisons at max|Δv| = max|Δx| = 0.0, every compared column (200,058 × 80) at 0 ULP,
  0 argmax changes (`loom-optimized:tools/c2/refbase-20261215/w25a-exp2-window/records/w23b-exp2-verdict-20261217.json`;
  the record's own coverage caveat: no arm captured the known-nondeterministic overrun cell itself).
  Ordered (staggered) submission pins which session an epoch-budget overrun truncates and reproduces
  the control's truncated-family numerics bit-identically
  (`loom-optimized:tools/c2/refbase-20261215/w27b-ordered-submit/REPORT.md`, arms B1/B2).
- **Not deterministic, measured (`tested`).** Concurrent multi-session prefill whose token sum exceeds
  `prefill_capacity` (an epoch-budget overrun): host admission/accept order selects which span is
  truncated, the truncated span's continuation epoch has different numerics than a full-span epoch,
  and T=0 text fans out across restarts (`loom-optimized:tools/c2/refbase-20261215/w22a-exact-bisect/`,
  `w26a-armd/`, `w27b-ordered-submit/`, `w28b-admit-logz/`). The deployed binary assigns rows strict
  FIFO by accept order (18/18 rounds), so the variable is the client's arrival race — not a kernel or
  program property.
- **Gating consequence.** The L1/L2/L3 ladder above is unaffected: the packer and the admission layer
  are host C code outside the certified program, and every kernel claim in this programme sits below
  that boundary. But any end-to-end reproducibility claim (fingerprint sets, A-vs-A token identity,
  KL arms compared across restarts) must state that admission order was fixed — single session,
  ordered submission, or Σ active-row tokens ≤ prefill_capacity — or carry the boundary sentence.
- **Do not conflate with "Measured floor (2)" above.** That boundary ([strix-host], context ≥ 8,192) is
  a split-span attention mechanism inside the program on gfx1151; this one is host admission ordering
  on the [gpu-host] text path. Different hosts, different mechanisms; neither is evidence for the other.

Boundary document with the full mechanism chain, record citations, artifact pins and mitigations:
`loom-optimized:docs/DETERMINISM-BOUNDARY-20261217.md`.

## Promotion rule (proposed, applied from the next batch)

A kernel change may enter a deployment bundle only if:

1. L1 passes (byte-exact, or an explicitly declared tolerance class with its measured deviation);
2. the bundle's L2 KL is within the control-derived bound, with the tail limits stated; and
3. the batch has an L3 perplexity number at the deployment context lengths (32k, 128k, 196k) before it ships.

Anything that fails (1) is not a candidate. Anything that passes (1) but was never run through (2) is an
*untested* change and does not ship — which is currently true of every candidate we have.

## What is missing, concretely

- `kl-patch-seq.py` has only ever been run on the chat packages, never on a variant program. It needs a
  variant path plus a check that the patched region is text-identical between the two arms.
- No A-vs-A noise floor has been recorded for the KL instrument.
- **Correction, 2026-11-29:** `llama-perplexity` IS installed on [gpu-host], at `/opt/llama.cpp/rocm`, `/opt/llama.cpp/rocm-lemonade-1201` and `/opt/llama.cpp/rocm-lemonade-1151`. The earlier statement that it was absent was wrong.
- **The L3 gap that remains is not installation, it is scope.** llama.cpp cannot execute a Loom package, so it cannot evaluate our fp8-KV implementation, our kernels, or our patched program. It can only run the same *weights* with llama.cpp's own KV quantisation, which answers a different question: "does quantising KV to e4m3 cost perplexity at all?" That is worth one anchor run, labelled as a format-level anchor, because it is exactly the claim our KL threshold currently borrows its scale from — but it must never be cited as evidence about our kernels.
- The cross-engine path in `REPRODUCE.md:145-152` has still never been run.
  With a zero-noise Loom instrument this is a cross-engine sanity check, not a gate: KL = 0 already implies the
  perplexity of the two arms is identical on the corpus measured.
- Long-context corpora exist for 184,000 tokens of hard text but not for 32k/128k/196k with independent sessions.
