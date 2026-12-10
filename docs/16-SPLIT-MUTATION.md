---
status: reference
owner: engine
---

# 16 — Split-mutation confinement checker (Q1 obligation 1)

`scripts/check-split-mutation.py` decides, mechanically, whether a C-variant
produced by inkling's `tools/c2/make_splits.py` differs from its base **only at
the declared mutation set** — Q1 obligation 1 (text-exactness) from
`docs/15-KERNEL-QUEUE.md`.

## What the checker proves

Given `(base, variant, C)`, it parses both files as text, line by line, and

1. requires equal line counts — a `make_splits` mutation never adds or removes
   lines, so a splice (e.g. the 302-line `_l1` kernel) is refused outright;
2. classifies every differing line: admissible only if it is exactly one base
   line with one of the eight declared literal patterns replaced by its C-form,
   in the matching context —
   - six patterns inside one of the **five declared kernels**
     (`g_ink_attn_split`, `g_ink_attn_split_swa`, `g_ink_attn_combine`,
     `g_ink_attn_split_span`, `g_ink_attn_split_swa_span`): the `%cS` grid
     constant, the `range(%sp_id, 0, 63)` / `range(%s_eff0, 1, 64)` /
     `range(%s, 0, 63)` assume bounds, and the `x24x64xf32` /
     `x24x64x32x4xf32` view types;
   - the two **scratch allocation constants** `%pm_bytes = 6144` and
     `%po_bytes = 786432` (24×C×4 and 24×C×128×4), in the `@llm_advance` and
     `@llm_verify` command bodies;
3. refuses (exit 1) on any line that is anything else, naming the line number
   and the neighbouring `kernel.def`/`command.def` context;
4. refuses if an old-pattern occurrence survives in an *unchanged* line
   (the generator must replace every occurrence), for C ≠ 64.

It emits a JSON report
`{base_sha256, variant_sha256, c, kernels_touched, sites: [{line, kernel,
before, after, …}], undeclared: […], verdict}`.

**It does not prove semantic equivalence.** Confinement says the variant is
the *same text modulo the declared constants*; it says nothing about whether
the five kernels compute the same attention for C=256 as for C=64. That is Q1
obligations 2 (partition coverage: every key gets exactly one contiguous
partial) and 3 (combine reads exactly what the producers wrote), which need
the Lean Reader path for straight-line attention kernels. Do not cite this
checker for any claim about computed values.

## How to run it

```sh
# The C=256 variant from the committed base (deterministic; 97 lines changed):
python3 [project-home]/projects/inkling/tools/c2/make_splits.py \
    tmp/q1/s256-prod \
    [project-home]/projects/inkling/dist/pkg/inkling-kernel-handoff/programs/llm.fp8.loom \
    256
# -> tmp/q1/s256-prod/llm.s256.loom, sha256 8adfbef1a4a2f55c…

# The confinement check (JSON on stdout, summary on stderr, exit 0/1):
python3 scripts/check-split-mutation.py \
    [project-home]/projects/inkling/dist/pkg/inkling-kernel-handoff/programs/llm.fp8.loom \
    tmp/q1/s256-prod/llm.s256.loom 256
```

Verified result: **pass**, 97 sites — 93 in the five declared kernels
(`cS_grid` 9, `sp_id` 4, `s_eff` 5, `s_range` 2, `pm_view` 49, `po_view` 24)
and 4 scratch lines (the two allocations, each in `@llm_advance` at
52940/52944 and in `@llm_verify` at 69216/69220). Zero undeclared lines.

Selftest (positive control + two mandatory negative controls, ~0.3 s):

```sh
python3 scripts/check-split-mutation.py --selftest [BASE]
```

With the real base it passes 97 sites, then mutates a kernel-body op line
(`line 22392`, `index.assume → indexX.assume`, not a constant) and a constant
in a non-declared kernel (`line 709`, `g_quant_q8`, `1 → 2`) in temp copies
and asserts the checker refuses each at exactly that line. A synthetic
fixture stands in when the inkling base is absent.

## The two real pairs, and one finding

`make_splits.py` pins two bases. The pair above is the **prod** base — the
committed `dist/pkg/inkling-kernel-handoff/programs/llm.fp8.loom`
(`d30ae3eba6cc…`); its C=256 variant is `8adfbef1a4a2…`, which is also the
"earlier deploy" hash from the host (`llm.loom.bak-c256base`) in the
`docs/15` state table — an independent cross-check.

The chain's step-2 output (`reproduce_program.sh`, the hash the deployment
lineage records, `cc5fabc150d7…`) is **not** the variant of the committed
base: it is `make_splits` applied to the *spliced* u4 program
(`0822c935ecae…` = committed base + the 302-line `g_ink_attn_split_span_l1`
splice). The checker is plugged in after that step with the step-2 input as
its base. On that pair it **refuses with 13 undeclared lines — all in
`g_ink_attn_split_span_l1`**: the tool also re-parameterizes the spliced U4
kernel (2 `cS`, 1 `sp_id` range, 1 `s_eff` assume, 6 `pm_view`, 3 `po_view`),
which is a sixth kernel *outside the declared five*. Per the task rule the
declared set is not widened to make it pass; the finding is recorded here.
Note the 13 lines are all the same literal geometry shapes (no body
arithmetic or control flow), so the finding is about the kernel set, not the
mutation shapes. (And the cross pair committed-base vs `cc5fabc150d7` is
refused on line count, 86351 vs 86653: the splice is not part of the
mutation.)

## Wiring

`scripts/cpu-only-check.sh` regenerates the C=256 variant from the pinned
base (asserting base sha `d30ae3eba6cc…` and variant sha
`8adfbef1a4a2…`), runs the real-pair check (must pass) and the selftest.
Runtime of the added section is ~1 s.
