# 29 — Reading map: read this if you are doing that

`AGENTS.md` is the floor. This is the index: if you know the task and not the
file, start here. Keep it one line per doc, and update it when a doc is added.

## If you are doing ... read ...

| task | read, in order |
|---|---|
| first session, picking this up | `AGENTS.md`, `docs/00`, `docs/13`, `docs/03` |
| writing or fixing Lean proofs | `docs/18`, `docs/02`, the `wavetheorem-lean-loop` skill |
| a statement that needs rationals or reals | `docs/28` (scratchpad), then `docs/18` |
| changing the trust policy or axioms | `docs/02`, `docs/04` (ADR-006), `docs/18` |
| bringing in a new kernel | `docs/14`, `docs/25`, `docs/27`, `python/wavetheorem/intake.py` |
| what kernel is live, and proving it | `docs/15`, `docs/20`, `docs/16` |
| deploying or rolling back a program | `AGENTS.md` card rules, `docs/15`, the inkling tree |
| engine / serving-stack investigation | `docs/24`, `docs/26`, `inkling/tools/c2/engine-probes/README.md` |
| R9700 kernel sources and proof targets | `docs/27`, `docs/25`, `docs/28` |
| equivalence, KL, benchmarking | `docs/23`, `docs/05`, `inkling/kernel-autotune/RESULTS.md` |
| ROCm, rocjitsu, emulator | `docs/19`, `scripts/rocjitsu-qual/loom-bridge/README.md` |
| Loom reader, IR binding | `docs/09`, `docs/10`, `docs/14` |
| roadmap, what is unfinished | `docs/13`, `docs/11`, `docs/03` |
| why a decision was made | `docs/04`, `docs/06`, `docs/12` |
| agent friction, workflow | `docs/21`, `docs/18`, `docs/28` |
| environment, hosts, toolchain | `docs/01`, `AGENTS.md` |

## Docs by number

| # | what it is |
|---|---|
| 00 | handoff: boundary, state, what to do first |
| 01 | environment inventory, measured |
| 02 | trust policy: evidence levels, allowed axioms, fail-closed list |
| 03 | backlog and work packages (WP-nnn) |
| 04 | decisions (ADRs) and why |
| 05 | GPU session brief: the session that holds the card |
| 06 | tooling critique: what the named projects actually are |
| 07 | LARK port memo: adoption decision with evidence |
| 08 | kernel shortlist: candidates to try |
| 09 | Loom reader spec v0 |
| 10 | Lean obligations design: uniqueWriter, preserves_outside, coverage |
| 11 | finish line: what is missing from the instruction set |
| 12 | external evidence gathered 2026-11-24 |
| 13 | roadmap: dual target, upstream backends, release |
| 14 | kernel intake pipeline |
| 15 | kernel queue: live work and proof cost |
| 16 | split-mutation confinement checker |
| 17 | agent A/B: DeepSeek vs Qwen, same investigation |
| 18 | proof loop: measured costs and tool verdicts |
| 19 | rocjitsu qualification (WP-038) |
| 20 | deployed kernel index (generated) |
| 21 | agent friction ledger |
| 22 | (absent) |
| 23 | equivalence metrics: kernel oracle, KL, perplexity |
| 24 | engine ideas from open-source serving stacks |
| 25 | kernel techniques and which to adopt on gfx1201 |
| 26 | engine-investigation handoff |
| 27 | R9700 kernel sources on this box |
| 28 | Mathlib scratchpad: measured, rule, f16 result |
| 29 | this map |

## Where things live

| path | what |
|---|---|
| `WaveTheorem/` | outer Lean tree (4.36), audited proofs |
| `tmp/lark/` | verifier tree (4.19), `lark` CLI, certificates |
| `tmp/mathlib-lab/` | Mathlib scratchpad (4.19, gitignored, never imported) |
| `third_party/lark-patch/` | pinned upstream patch (single writer) |
| `kernels/`, `schemas/`, `rules/` | KIR contracts, certificate schema, rule registry |
| `scripts/` | bootstrap, cpu-only check, proof-cost gate, patch verify |
