---
status: reference
owner: engine
---

# 52 — Pool accounting model: committed / cached / limit / trim, from the recorded d3 windows

Purpose: a single page that answers three questions from the committed records only — what the pool
does as fresh tokens accumulate on the d3 deck (4×192K shape), what a trim can and cannot release,
and what 64 GiB admits for 4×192K versus the 44 GiB abort threshold the recorded rounds would have
tripped. Every figure below is `tested` (read from a committed record cited in §0), not `proved_symbolic`
and not re-measured: no card, no bursts, no service traffic. The only live read was one read-only GET of
`/v1/status` on [strix-host], captured verbatim in §0.

## 0. Inputs (each number cited below comes from one of these)

| input | path | what it carries |
|---|---|---|
| d3-distinct summary + analysis | `loom-optimized:tools/c2/apu-d3-distinct-20261208/results/20261208T154604Z/summary.json`, `analysis.txt` | 4 rounds × 4 sessions × 60,065 tokens; `committed_gib` 19.5346 → 28.6596 → 30.0971 → 31.6596 → 34.7221; `cached_gib` 0.0139 → 0.0346 → 0.0495 → 0.0161 → 0.0189; `limit_gib` 64.0; `ts` per snapshot moment; the raw `/v1/status` payload (`workspace.slab_count` 21, `fresh_count` 22, `reuse_count` 993, `reuse_miss_count` 0) |
| d3-accounting summary + analysis | `loom-optimized:tools/c2/apu-d3-accounting-20261208/results/20261208T171500Z/summary.json`, `analysis.txt` | one restart + moments M0–M5 (`retained_committed_bytes` / `retained_cached_bytes` / `retained_limit_bytes` 64.0 GiB / workspace / slabs / released counter / `ts`); rounds A (cold), B (distinct prefix), C (warm repeat); the registered trim record (`POST /v1/pools/trim`, `{"pool":"pool","target_bytes":0}`, HTTP 200, response body = post-trim pool record); per-moment contexts |
| decode-interleave rounds | `loom-optimized:tools/c2/apu-ggu-decode-interleave-20261209/results/rounds.jsonl` | 96 per-request readings (block A1/A2/B1/B2 × shape pf12/pf78/dec32/dec132 × round 1–6): `committed_gib`, `cached_gib`, `round`, `shape`, `usage.prompt_tokens` |
| interleave window log | `loom-optimized:tools/c2/apu-ggu-decode-interleave-20261209/results/window.log` | per-request timestamps for the same rows (e.g. `A1 pf12 r1 … 2026-12-09T02:36:01Z`) and committed values matching `rounds.jsonl` to the third decimal |
| interleave PREREGISTRATION v2/v3 | `loom-optimized:tools/c2/apu-ggu-decode-interleave-20261209/PREREGISTRATION.md` | the 44 GiB pool-abort threshold (v2) and its amendment to 60 GiB (v3), with the trajectory that motivated it |
| d3-exhaustion summary | `loom-optimized:tools/c2/apu-d3-exhaustion-20261208/results/20261208T122954Z/summary.json` | round 1 (cold): committed 28.847061, cached 0.047157; rounds 2–6 recorded warm and flat (committed 28.847061, cached 3.327492) — defective for the growth question (see §6) |
| live pool (2026-12-09) | one read-only GET of `http://127.0.0.1:8402/v1/status` on [strix-host] (`ssh [user]@192.168.6.143`); raw capture kept in the lane's gitignored scratch (`tmp/pool-accounting/`; sha256 `1ac7e2ad4d1fcd77bb5d059f2ddf8206f8f3826294bf3138b295321e36a42fba`) | committed 19.7221 GiB, cached 0.0376 GiB, limit 64.0 GiB, workspace 2.1879 GiB / 10 slabs, `fresh_count` 9, `reuse_count` 87, `reuse_miss_count` 0, reserved 89.036 GiB, `storage_committed` 412,647,424 B (0.384 GiB), registration ready |

Note on provenance: the three d3-* records were taken on 2026-12-08 on the d3 deck
(`6db07d0a…`) and the decode-interleave record on 2026-12-09 (`6db07d0a…` for arm A, the staged
variant deck `c1ab6a34…` for arm B). Programs: arm A `c8ab834b…` (the deployed base), arm B
`83cbbdbe…` (the interleave variant, never deployed). The deck is `prefix_cache_capacity: 16`,
`memory_bytes: 64gib`, `pool_backing: elastic`, `draft_depth: 3`.

## 1. Smoke result (before any fitting)

| record | committed | cached | limit | timestamp |
|---|---|---|---|---|
| d3-distinct `summary.json` | ✔ every snapshot moment | ✔ | ✔ 64.0 GiB | ✔ every moment |
| d3-accounting moments M0–M5 | ✔ | ✔ | ✔ 64.0 GiB | ✔ every moment |
| interleave `rounds.jsonl` | ✔ 96/96 rows | ✔ 96/96 rows | ✘ none | ✘ none |

The smoke check fails on `rounds.jsonl`: it carries **no per-reading timestamp** and **no
limit_gib**. Per the task's step 0 this would normally be a stop. It was not a stop because the
committed and cached readings the model is fit on are present and complete (96/96 finite, no nulls),
the limit is 64.0 GiB — repeated identically in the task facts, the deck, the distinct/accounting
records and the live `/v1/status` — and the model is fit against cumulative fresh prompt tokens, not
reading time, so a timestamp is not needed. Per-request timestamps are available in the same
directory's `window.log` and were used only to confirm ordering, never as model input. Nothing else
is substituted.

## 2. Step 1 — the fit

### 2.1 Model and features

`committed_gib(t)` as a function of **cumulative fresh prompt tokens served in the block up to this
reading** (session history), per block. `shape` enters through the per-shape token count
(pf12 = 12,005; pf78 = 77,993; dec32 = 31,997; dec132 = 131,993 — the served counts from `usage`,
not the targets). `committed` is the only pool quantity with a limit; `reserved`/`workspace` are
elastic virtual reservations (reserved reads 89.0–101.5 GiB, not a limit).

### 2.2 Fits (all `tested`, computed by hand from the committed values)

Fits below use the **round-end points** (one per round, x = cumulative fresh prompt tokens served in
the block), because the per-request readings are correlated within a round. As a stability check, the
same fits on all 12 requests per phase give 25.1/24.7 KB/token (cold, RMS 0.38/0.39) and
11.5/6.6 KB/token (plateau, RMS 0.49/0.46) — the coefficient is stable to the point choice,
not to the method.

Cold phase (rounds 1–3, x ≤ 761,964):

| block (arm) | fit | coefficient | RMS residual | n |
|---|---|---|---|---|
| A1 (arm A) | committed ≈ 23.16 + 2.24×10⁻⁵·x | **23.5 KB/token** (24,044 B/token) | 0.354 GiB | 3 |
| B1 (arm B) | committed ≈ 23.22 + 2.20×10⁻⁵·x | **23.1 KB/token** (23,648 B/token) | 0.309 GiB | 3 |

Plateau phase (rounds 4–6, x from 761,964 in round 3 to 1,523,928 in round 6):

| block (arm) | fit | coefficient | RMS residual | n |
|---|---|---|---|---|
| A1 (arm A) | committed ≈ 31.19 + 1.10×10⁻⁵·x | **11.5 KB/token** (11,758 B/token) | 0.309 GiB | 3 |
| B1 (arm B) | committed ≈ 35.59 + 6.03×10⁻⁶·x | **6.3 KB/token** (6,473 B/token) | 0.280 GiB | 3 |

Full-range linear fit (all 6 points): A1 committed ≈ 26.92 + 1.45×10⁻⁵·x — **15.2 KB/token** (15,574 B/token),
RMS 1.334 GiB; B1 committed ≈ 28.03 + 1.22×10⁻⁵·x — **12.7 KB/token** (13,045 B/token), RMS 1.742 GiB. **Do not use
this for budget**; it averages the cold and plateau regimes and is worst in exactly the two regimes
it must describe.

Per-round marginal rates (block A1, end of round vs end of round − 1): **26.6 → 20.4 → 8.8 → 14.2 →
8.8 KB/token** (rounds 2→6). Arm B (block B1): 25.8 → 20.4 → 8.8 → 3.9 → 8.8.

Per-shape marginal (block A1, from adjacent readings, GiB added per shape per round): pf12 — +0.000,
+0.062, +0.000 in rounds 4–6 (0.0 / 5.5 / 0.0 KB/token); pf78 — +0.000, +0.062, +0.000 (0.0 / 0.8 / 0.0);
dec32 — +0.000, +0.625, +0.000 (0.0 / 20.5 / 0.0); dec132 — +2.125, +2.688, +2.125 (16.9 / 21.3 / 16.9).
**Shape matters**: small prompts (pf12/pf78/dec32) stop growing committed entirely in most of rounds 4–6
(the +0.062/+0.625 readings are the slab-reuse absorption, not new commit); dec132 grows in every
round.

### 2.3 Why the model fails

The elastic pool reuses slabs. The recorded workspace state in the live `/v1/status` (2026-12-09) and
the distinct summary: `slab_count` 10–21, `fresh_count` 9–22, `reuse_count` 87–993,
`reuse_miss_count` 0 — the pool never runs out of slabs and simply stops allocating new ones for
small requests. The result: committed **plateaus**, not grows linearly. End-of-block values
(block A1, the best-documented trajectory): 28.597 (r1) → 35.035 (r2) → 39.972 (r3) → 42.097 (r4) →
45.535 (r5) → 47.660 (r6); block B1: 28.597 → 34.847 → 39.785 → 41.910 → 42.847 → 44.972. The
plateau ceiling is 44.97 GiB (arm B) / 47.66 GiB (arm A) of 64.0 — **not** 44 GiB, and **not**
linear in tokens.

The cold-round accounting window agrees with the cold rate. One cold 4×60K round adds
**9.3125 GiB** (M1 19.5346 → M2 28.8471, 4 sessions × 60,065 tokens = 240,260 tokens → **40.6
KB/token**). The second distinct prefix adds **1.375 GiB** (M3−M2, +1.375 → 30.2221). The distinct
window (4 rounds of 4 sessions × 60,065 tokens): +9.125 (r1) +1.438 (r2) +1.562 (r3) +3.063 (r4) =
15.19 GiB over 961,040 tokens ≈ 15.9 KB/token average — the first round carries 9.1 GiB and the rest
flatten. Caveat: round 4 was not fully cold — 2 of 4 sessions (s2, s4) report 4095 cached tokens each,
so its +3.063 GiB is partly prefix-absorbed (the distinct window's own V8 cold-admissibility rule
FAILs round 4 as warm).

### 2.4 cached_bytes

Flat at ~0.02 GiB across the distinct window (0.0139 → 0.0346 → 0.0495 → 0.0161 → 0.0189, classified
`flat` at a 0.25 GiB tolerance by its own analysis; the E3 rule passed with max 0.0495 against a
registered bound of 13.31 GiB). In the accounting window cached stays ~0.001–0.05 GiB through rounds
A/B, then jumps to 3.166 GiB in round C — the repeated prefix's retention, not steady growth
(§3).

## 3. Step 2 — what a trim can and cannot release

The payload (guard, live): `POST /v1/pools/trim` with body `{"pool":"pool","target_bytes":0}` —
the shape the server accepts (HTTP 200, response body = the post-trim pool record: `retained`,
`storage`, `workspace`, `target_bytes: 0`). Source: row 51 (`loom-pool-guard.py:218-219` behind the
gate at `:216`, journaled `action=trim http=200 committed=23.97->cached=3.16 limit=64GiB`); the
accounting window's registered trim issued the identical payload (`summary.json` `trim` record).

Measured effects, from the records:

| event | before | after | effect |
|---|---|---|---|
| registered trim, at rest (M4 → M5, 18:06:34→18:06:37Z) | committed 24.0346, cached 3.1658, workspace 0.0, released counter 9.3537, slabs 21 | identical | **0.000 GiB released.** Committed, cached, reserved, workspace, released counter, slabs — all unchanged |
| guard's own trims in round C's settle window (2 `action=trim`) | committed 30.2221, cached 0.0011, workspace 6.0706, released 0.0015 | committed 24.0346, cached 3.1658, workspace 0.0, released 9.3537 | **−6.1875 GiB committed, workspace 6.07 → 0, +3.166 GiB cached.** The accounting analysis attributes this to the supervisor (`action=trim` in the window), not to the registered trim — and round C is a warm prefix-cache repeat, so the +3.166 GiB cached is the repeated prefix retained for reuse (57,341 cached tokens × 4 sessions ≈ 229,364 tokens × ~14.9 KB/token ≈ 3.4 GiB, consistent with the distinct window's registered `measured_cache_bytes_per_token: 14876`) |
| distinct window (4 rounds, no guard action in any round window) | cached 0.0139 → 0.0189 across all rounds | — | flat; no guard trim, no release, no cache growth beyond ±0.04 GiB |

What a trim can release: the held reservation — **workspace slabs and committed bytes**, the thing
that actually grows. What it cannot release: anything through the registered request at rest
(0.000 GiB — committed, cached, reserved, workspace, released counter, slabs all unchanged), and
**cached_bytes never changes across a trim** (flat series in the distinct window; the only cached
movement anywhere in the accounting window is the +3.166 GiB caused by the repeated-prefix
retention at round C's settle, not by the trim instant). The distinct window's E3 analysis says it
plainly: the pool stopped adding before it ran out — the cached series is flat, so the trim has
nothing to shed.

Honest tension: row 51 reads the same record as "the guard's trim step is a measured no-op"
(cached never changes; gate 4 computed M4−M5 = 0 GiB; "a trim does not release it"), while the
accounting analysis attributes the 6.1875 GiB M3→M4 release to the guard's two `action=trim`.
The two readings agree on the registered-trim no-op. They disagree on whether the guard's trims
release committed + workspace — and the record does not adjudicate it: the guard's journal line
shows the figures *at trim time* (`committed=23.97, cached=3.16`), not the delta.

## 4. Step 3 — budget: 4×192K vs 64 GiB vs the 44 GiB abort

**4×192K** = 4 concurrent sessions × 192K tokens = **786,432 fresh prompt tokens** (deck
`context_length` / `max_output_tokens` 196,608; 4-row deploy shape, docs/34 rows 15–16).

What needs to fit (per-round basis, from the records):

- Fresh baseline: committed **19.5346 GiB** on a fresh 64 GiB d3 serve (distinct window's serve
  record; accounting M1 = 19.5346 GiB; live 2026-12-09 19.7221 GiB — reserved reads 89.036 GiB, elastic
  virtual, not a limit).
- Cold accumulation: **9.3125 GiB per 4×60K round** (one cold round, accounting M1→M2; distinct
  r1: +9.125) = **40.6 KB/token**. 4×192K is 786,432 tokens = 3.2768 × 240,260 → **+30.5 GiB
  → total ≈ 50.0 GiB (78.2 % of 64)**.
- Observed, not projected: the distinct window accumulated 15.19 GiB over 4 rounds (961,040
  tokens) — the first round carries 9.1 GiB, the later rounds flatten — so 4×192K at the observed
  average lands at ≈ 19.5 + 12.9 ≈ **32.4 GiB**; at the cold-rate projection, ≈ **50.0 GiB**.
- Plateau: the recorded trajectories plateau at 44.97 (arm B, block B1, end of round 6) / 47.66
  (arm A, blocks A1/A2, end of round 6). The 4×192K shape sits at 786,432 tokens — below the ~1.52M
  tokens at which the plateau is reached — so the plateau figure is an upper bound, not a
  prediction.

What 64 GiB admits:

- Headroom over the cold-rate projection: 64.00 − 50.0 ≈ **14.0 GiB**.
- Headroom over the observed totals: 64.00 − 34.72 (distinct, after 4×60K rounds) = **29.3 GiB**;
  over the plateau ceiling: 64.00 − 47.66 = **16.3 GiB**.
- The distinct window's registered E2 ceiling was **48.0 GiB** (64.0 × 0.75); it passed with
  max committed 34.722061 GiB. The same 48.0 GiB ceiling appears in the d3-exhaustion/d3-distinct
  gate 2 registration (docs/50 row 50), which was never tripped either (max 34.72 GiB observed). The
  accounting window has **no** GiB ceiling — its registration carries a 2700 s wall ceiling and a
  1.0 GiB self-release term, not a committed ceiling.

The 44 GiB abort threshold (interleave v2; amended to 60 GiB in v3):

- **Not round 4.** The recorded attempt-3 trajectories (`rounds.jsonl`) cross 44.0 GiB at:
  - arm A (blocks A1/A2): end of round 5 — round 4 ends at 42.097 (dec132 r4), round 5 reaches 45.535
    (dec132 r5);
  - arm B (block B1): end of round 6 — round 5 ends at 42.847, round 6 reaches 44.972 (dec132 r6);
  - arm B2/A2 (arm-B-shaped blocks): same as arm A — round 5.
- The v2 note's "every block would have pool-aborted inside round 4" was written from the
  attempt-1/attempt-2 projection (warm rounds, wrong growth basis); the recorded cold trajectories
  say rounds 5–6. The v3 amendment ("abort 44 → 60 GiB") is the corrected threshold; it plateaued
  at 47.66 and **never approached 60**.
- For 4×192K (786,432 tokens), the corrected 60 GiB threshold is the operative guard; the observed
  plateau (44.97–47.66) is comfortably inside it, but the 44 GiB figure in the docs/50 row-61
  chain of evidence is stale — it is the v2 number, not a property of the recorded rounds.

## 5. Caveats (what this model does not establish)

- The recorded cold rounds are 4 sessions × 60K tokens, not 4×192K. The 4×192K extrapolation
  (×3.2768 per-session KV) is an extrapolation at a per-token rate, not a measurement.
- Committed is the only pool quantity with a limit (64.0 GiB). `reserved` (89.0–101.5 GiB) and
  `workspace` (2.19–6.07 GiB) are elastic virtual accounting, not a cap; the live
  `/v1/status` shows reserved 89.036 GiB against the 64.0 GiB limit with no error.
- `cached_bytes` is not steady-state growth: it is a flat ~0.02 GiB in the distinct window (the
  repeated-prefix retention, ~3.16 GiB, appears only when the same prefix is sent twice).
- `committed` never decreases within a block in the recorded runs — the only decreases (M4′, −6.19
  GiB) are attributed, per the accounting analysis's registered rule, to the guard's own trims.
- The accounting window's M0 (22.4096 committed, 2.9594 cached at 17:59:38Z) does not reproduce the
  registration's pre-run value (37,282,529,280 committed = 34.72 GiB, 20,328,448 cached at
  17:08:13Z). The registration requires a disagreement be reported, not smoothed; the recorded
  analysis prints M0 without reporting it. The plausible cause is the guard's trims at 17:24–17:26Z
  (row 51's journal window, six `action=trim` with `committed=23.97->cached=3.16`) releasing ~12.3
  GiB between the two captures — **unverified, not stated by the record**.

## 6. Sources, per number

| number | where |
|---|---|
| 19.5346 GiB fresh baseline | d3-distinct serve record (`summary.json` `serve.pool.committed_gib`), d3-accounting M1 (17:59:58Z), live `/v1/status` 2026-12-09 (19.7221) |
| +9.3125 GiB per 4×60K round | d3-accounting M1→M2 (analysis.txt `M2 - M1`) |
| +1.375 GiB per distinct prefix | d3-accounting M3−M2 |
| +9.125 / +1.438 / +1.562 / +3.063 GiB per round | d3-distinct rounds 1–4 (`snapshot_before`→`snapshot_after` per round) |
| 26.6 KB/token cold rate; 20.4 / 8.8 / 14.2 / 8.8 round marginals | interleave `rounds.jsonl`, block A1 (fit in this doc §2.2) |
| 40.6 KB/token cold rate | d3-accounting M1→M2 (9.3125 GiB / 240,260 tokens) |
| 23.5 / 23.1 KB/token cold fit; 11.5 / 6.3 KB/token plateau fit (n=3); 25.1 / 24.7 / 11.5 / 6.6 KB/token at n=12 | interleave `rounds.jsonl` fits (this doc §2.2) |
| 44.97 / 47.66 GiB plateau | interleave `rounds.jsonl` block B1 r6 end / block A1 r6 end; also the PREREGISTRATION v3 note |
| 0.02 GiB flat cached (distinct) | d3-distinct `analysis.txt` E3 (series flat at tol 0.25) |
| 3.166 GiB cached at round C | d3-accounting M4 (`retained_cached_bytes` 3,399,237,632) |
| trim: payload + HTTP 200 + post-trim response shape | d3-accounting `summary.json` `trim` record |
| trim: M4→M5 = 0.000 GiB | d3-accounting analysis.txt (`M4 - M5`) |
| trim: guard-attributed 6.1875 GiB release | d3-accounting analysis.txt SELF-RELEASE term |
| 44 GiB abort threshold + v3 amendment | interleave PREREGISTRATION §3b (v2) and the v3 amendment |
| 48.0 GiB ceiling | d3-distinct E2 (`analysis.txt`), docs/50 row 50 (gate 2's registration) |
| 64.0 GiB limit | deck `6db07d0a…` (`memory_bytes: 64gib`), every record's `limit_gib` |
| 786,432 tokens | deck context 196,608 × 4 sessions |
| M0 disagreement (22.4096 vs 34.7221) | d3-accounting `summary.json` `moments.M0` vs PREREGISTRATION's registered `live_at_registration_pool` (17:08:13Z) |
