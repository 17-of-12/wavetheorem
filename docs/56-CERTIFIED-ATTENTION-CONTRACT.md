---
status: reference
owner: programme
---

# Certified adaptive attention — what the bound is, what it is not, and the one measurement that decides it

Written 2026-12-13, after a proposal to apply "geometric KV indexing with a certified
skipped-attention mass" to Inkling on the R9700, motivated by a new integer-programming
paper. The architect pass adjudicated it; this file is the record of that adjudication and
the contract, BEFORE any kernel is written.

## 1. The paper is not load-bearing

The paper (`hexagon: 2612.01564v1`, "Integer Programming in Single-Exponential Time",
Reis / Letwin / Rothvoss, 2026-12-13; the site flags it "primarily AI-generated text,
human understanding: some parts") gives randomized algorithms for finding a lattice point
in a convex body in time `2^{O(n)}`. Our page-selection problem has `n` = number of blocks:
129 at 256-token blocks, 2,064 at 16-token blocks, 12,288 at 16-token physical pages. An
exponential-in-n per token is not a cost, it is a sentence.

No small-n rescue exists either. Per-head budget allocation is 8 continuous variables, and
the single-constraint case the proposal itself admits is a sort by upper bound. The multi-
head shared-page case is a covering problem whose greedy-by-union-bound answer is
acceptable because `E_h` is a soft budget with a dense fallback, not a hard certificate.
The paper's regime (separation oracle over a convex body, lattice points) also does not
match 0/1 selection under log-sum-exp constraints.

What survives worth citing is the prior art: QUEST (per-page min/max key components, top-k
page selection, 7.03x self-attention speedup on its own evaluation) and the TV-distance
top-k theory. **Cite those; drop the integer program.**

## 2. The decode-gap motivation is refuted by arithmetic

Measured 2026-12-13: attention is ~5.4 ms of the 24.4 ms decode step at 4 streams x 33k
(span_l1 scaled from 1.7729 ms at 124k; SWA twin 40,640 ns/layer x 40 visits); attention
runs at 89.4% of the DRAM floor. Deleting attention entirely gives 24.4 - 5.4 = 19.0 ms,
i.e. 210.5 tok/s, still below the reference's 235.1. **Attention is not the 1.43x gap.**
That gap is the ~19 ms of non-attention weight/MoE traffic.

> **Superseded in part — 2026-12-15 (lane W3-B, records correction pass).** The `1.43x` this
> section divides by is a cross-harness ratio: `loom-optimized:research/[gpu-host]-KERNEL-ACCOUNTING-20261213.md`
> derived it from our **164.36** (a 4x33,390-token window) over the reference's **235.1** (the
> short-prompt `c4_steady.py` figure). Measured with the *same* script on 2026-12-15, ours is
> **218.8** against the reference's **229.8** — ratio **0.952**
> (`loom-optimized:tools/c2/refbase-20261215/c4-steady-ours-20261215.json`), and at 4x33K/256 the
> reference's **201.97** aggregate is 3 concurrent streams at 40.69 plus one serialized solo
> session at 80.08 while our **164.36** is 4 genuinely concurrent streams at ~40.97, i.e. a
> per-stream tie (`loom-optimized:tools/c2/refbase-20261215/w2a-ref256-window/REPORT.md`). The
> conclusion of this section survives intact — with attention at 5.4 ms of a 24.4 ms step there was
> never a 1.43x to be found in attention — but the *ratio* quoted here is not a gap between the two
> engines; see `lean-kernel:docs/50-OPEN-ITEMS.md` row 133 and the correction notes on the
> `loom-optimized:research/` documents it came from.

Where certified skipping could pay is **prefill** at long context: FULL-context attention
is 73% of prefill wave-instructions per token at 33k (6.47M/token/visit across the 8
global visits), and grows linearly in C above ~4,613 keys while everything else is flat.

## 3. The bound, and the error in the proposed one

For a block `b` of `n_b` keys with centre `mu_b` and enclosing radius `r_b`, in **final
score units** (divide by sqrt(d_k), apply the qk clip, the relative-position bias maximum
over the block, and the log-scaling above its floor):

    U_b(q) = (q^T mu_b + ||q|| r_b) / sqrt(d_k) + max_{i in b} bias(q, i)

The omitted softmax mass bound is

    P_omitted <= (sum_b n_b exp(U_b)) / (Z_obs + sum_b n_b exp(U_b))

with `Z_obs` the **exact** observed sum of exponentials. The proposal's denominator
`m * exp(s_max)` is wrong: only the maximum key attains `s_max`, so `m exp(s_max)`
over-estimates the observed mass and makes the bound anti-conservative. Compute in
log-space; the output error is `<= 2 M P_omitted` where `M` bounds the value-vector norms.

Validity conditions that must be stated, not assumed:
- the clip is a projection onto a ball and therefore 1-Lipschitz, so clipping preserves
  enclosure — but the summary must be computed on the clipped, dequantized stored keys;
- the bias term must be the maximum over the block's distance buckets, or the bound is
  invalid at exactly the positions that matter;
- block summaries must be merged by an enclosing-ball operation, never by averaging,
  which breaks enclosure;
- the KV is fp8 e4m3: NaN codes (0x7F) must be rejected, not decoded.

## 4. What the contract does NOT claim

The certificate is **one-step conditional on the cache being identical to dense**. The
first skipped token produces a perturbed hidden state, hence perturbed K/V appended to
the cache; from step 1 onward the adaptive cache is not the dense cache and the premise of
the bound is gone. Across 48 layer visits (12 layers looped x3) with top-8 MoE routing
discontinuous and the drafter tapping visits [5, 23, 41, 48] — the outer global layers —
a symbolic end-to-end generation bound is not something this programme can state. The
honest ladder is: per-visit certificate (Lean-able), plus L2 KL on the pinned corpus for
the end-to-end behaviour, plus re-measured drafter acceptance. That is the same
vocabulary as docs/41: scope every claim, and UNKNOWN is never covered.

## 5. The one measurement that decides

Two statistics from one capture of real Q/K/V at the 4 global layers (5, 11, 17, 23), at
context >= 33k, on a real corpus:

1. **Oracle sparsity** (no bounds involved): per query, the fraction of KV mass outside the
   top blocks when the kept mass must reach 1 - eps. If the oracle cannot skip >= 50% at
   eps = 1e-2, the workload is not sparse and no bound engineering saves it.
2. **Bound slack**: `Delta = U_b - max_{k in b} s(q,k)` quantiles, and `f_cert(eps)` for
   eps in {1e-2, 1e-3, 1e-4} and block sizes {16, 64, 256}, for the enclosing ball and
   for a per-dimension min/max box (QUEST-style); the better of the two. Also the value
   norm quantiles M.

Pre-registered kill: `f_cert(1e-2) < 0.5` at 33k for the best bound/block size -> stop.
If the box dominates the ball, the geometric framing dies and QUEST-style page selection
stands alone. There is no real KV in the tree (trap 35), so this needs one paired-measurement
[gpu-host] window with a tap on the attention inputs, and offline NumPy on the dump.

## 6. Measured outcome (2026-12-14) — KILL, on both gates

One capture at 33,792 keys (ctx 36,864, one decode step, four global visits 5/11/17/23),
dumped from the deployed program with a package-only instrument and analysed offline in
float64. Artifacts: `inkling/tmp/attn-cert-capture/{REPORT.md,results.json,capture.bin}`.

| quantity, best over bound x block-size x visit, eps = 1e-2 | value | threshold | fires |
|---|---|---|---|
| `f_cert` (ball or box certified skip) | **0.0** | < 0.5 -> stop | yes |
| `f_oracle` (ideal block-sparse skip, K1) | **0.0195** | < 0.5 -> not sparse | yes |

The oracle is the load-bearing number: even with full knowledge of every score and a 99 %
kept-mass target, only ~2 % of blocks can be skipped. Per-head score sigma is ~0.58; the
softmax mass sits on an effective 3,400-3,800 of 33,792 keys with no block carrying enough
to omit the rest. The bounds themselves are valid (0 violated blocks) and far too loose to
certify: at B=64 the median slack is ~79 score-units for the ball and ~8.1 for the box, i.e.
~14 sigma for the box.

Caveat recorded rather than hidden: the instrument's device-score cross-check region is
all-zero on both targets, so the bit-for-bit device formula check never landed. The verdict
does not rest on it - the analysis is an independent float64 recomputation over the dumped
q, K, r and rel_bias.

**Direction closed.** Certified adaptive attention is refuted for Inkling at this context on
this evidence; no bound engineering can rescue a distribution with f_oracle = 0.02. This
agrees with the published prior art (`loom-optimized:research/hexagon-attention/PRIOR-ART-SPARSITY.md`).
