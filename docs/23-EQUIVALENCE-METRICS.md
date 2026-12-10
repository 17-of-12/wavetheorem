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
(192.168.6.143, `loom-serve-apu.service`, model `inkling-apu-pool64`, Inkling-attnv2 program)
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
