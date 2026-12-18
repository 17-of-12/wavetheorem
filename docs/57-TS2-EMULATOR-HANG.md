---
status: reference
owner: programme
---

# 57 — ts2 at t8192: the emulator hang (the record that lived untracked in the repo root)

Provenance. The text in §2 is verbatim the file that sat **untracked at the repository root** as
`NOTES.md` (1,208 B, written 2026-12-14), the file `docs/50-OPEN-ITEMS.md` row 257 records as
"untracked in the lean-kernel root (not any lane's file)" and row 202 as the cause of a past
`check-docs-index` failure. Lane W32-B moved it into `docs/` on 2026-12-17 so it is a real,
indexed artefact instead of a working-tree leftover; nothing in the file was edited, only wrapped
in front matter and annotated. The root `NOTES.md` no longer exists.

What the file is. A probe record from the prefill-attribution campaign: three attempted
emulator runs of the `ts2` (full-context attention) kernel at `t8192`, all stalled, plus the
measurement consequence — `t8192` at `C=4096`/`C=133248` is not obtainable from the emulator, so
those per-token numbers are *estimates* derived from the measured `t512` C-scaling law. The same
campaign's canonical record is `inkling:tools/c2/prefill-attr-20261213/REPORT.md`; §3 states the
exact relationship, because the two documents quote the same run and only one of them is the
header for the published numbers.

Claim vocabulary (§1 and §3): `timeout` for the emulator measurement at `t8192` (a 3 h bounded
probe that produced no result), `tested` for the `t512` C-curve, and the `t8192` per-token figures
are `unsupported` as measurements — they are derived, and §2 says so in the original's own words
("ESTIMATED via the t512 C-scaling law"). This document never upgrades one to the other.

## 1. What this record establishes

| question | answer | status |
|---|---|---|
| is `ts2` measurable at `t8192` on the rocjitsu emulator (`gfx1201_r9700` preset)? | no — the host stalls at 414/4096 workgroups with the harness pegged at 872 % CPU; three attempts, identical state | `timeout` (bounded probe, 3 h) |
| is `ts2` per-token cost `t`-independent at `t8192`? | established by the `C=1024` **pair** at `t8192`, not by the `C=4096`/`C=133248` runs | `tested` for `C=1024`; derived for the rest |
| where do the `t8192` per-token numbers in the campaign come from? | the `t512` C-scaling law (`48.20 insn/(token × key) + 49,250` fixed), not from a `t8192` run | `unsupported` as a measurement, admissible as a derivation |
| is the mechanism proven? | no — §2 labels it "inferred, not proven" and this file keeps that label | hypothesis |

## 2. The original file, verbatim

```text

## 2026-12-14 05:10 - ts2 t8192 c4096: EMULATOR HANG (3rd failure, mechanism identified)
Probe v3 (3h timeout, started 03:55:45) killed at 05:10 after 63 min stalled. State:
- harness 872% CPU (10 threads), but tick-span.log frozen at 03:56:30 since 03:56:30.
- WGs completed: 414/4096 = y(kv-chunk) 0: 385/512, y=1: 29/512, y>=2: 0/3072.
- Per-WG ticks up to 189,441 (mean 34.5K) for the completed ones.
- The 3h-old probe (killed 03:46 during batch2 deadlock debugging) had the identical
  state: mix log 4549 bytes (single copyBuffer dispatch), same stall point.
Mechanism (inferred, not proven): host-side memory-dependency resolution over the
402MB q / 100MB out / 8MB arena shared-partial graph collapses ~quadratically once
enough WGs have written shared partials; completions stop while CPU stays pegged.
Consequence: ts2 t8192 at C=4096/133248 is NOT measurable in this emulator.
t-independence at t8192 established by the C=1024 pair (queue: run_ts2c.sh); the
c4096 t8192 overnight re-run was dropped from the queue (would have hung 12.5h).
Per-token @t8192 for c4096/c133248 = ESTIMATED via the t512 C-scaling law
(48.20 insn/(token x key) + 49,250 fixed, fits c4096/c16384/c133248 within 0.6%).
```

## 3. Relationship to the campaign record, and what cites this file

* `inkling:tools/c2/prefill-attr-20261213/REPORT.md`:37 and `:129` record the **same** stall
  ("stalls the emulator at 414/4096 WGs completed (4 attempts, identical signature, 06:3x–06:5x)")
  and publish the derived `t8192` figures (`EST 246,677 / 6,472,207 per token at C<=4096 /
  C=133248`) from the law quoted in §2. That REPORT is the header for the published numbers; this
  file is the probe log behind it. The two disagree on one count — §2 says "3rd failure", the
  REPORT says 4 attempts — because the REPORT counts a kill this note predates. Neither number is
  load-bearing for any measurement; the stall itself is the finding.
* `AGENTS.md` §3 lists "the ts2 t8192 emulator stall" among the friction no MCP server answers.
  That mention is the only place in this repository that points at the content of §2, and it now
  points here rather than at an untracked root file.
* `docs/50-OPEN-ITEMS.md` row 257 (the untracked-file finding) and row 202 (a `check-docs-index`
  failure attributed to `lean-kernel:NOTES.md`) are the two rows that cite the old path. Both
  belong to the docs/50 maintainer lane to close; this file is the replacement artefact.
* No gate derives a number from this file: `loom-optimized:gate/derive.py` registers the
  prefill-attribution numbers through their own record, and the `t512` law constants live in the
  inkling tree, so nothing published reads the text in §2.
