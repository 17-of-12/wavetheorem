---
status: normative
owner: ops
---

# 34 — Deployment ledger (the single source of truth for what is deployed)

**Rule:** this file is the *only* place a deployment hash is written down. Any other document
that needs "the deployed program" points here. A document that restates a hash it cannot check
is a trap; the class of stale-deployment-record errors ends at this file.

Machine-readable anchor (parsed by `scripts/deploy-ledger-check.sh`; keep the format):

```
<!-- LEDGER-LIVE program=113c95b7adade76d30b68366caa995cc6cb3f1c80c0caeb0553ffc9cc4238224 prepare=3a111c8a5efd8251e3546dd8dddf53d927873cef95058952f89bd7c6502e4d54 -->
```

**Reproduce the check (one line, read-only on [gpu-host]):**

```bash
ssh -o BatchMode=yes [user]@[ip] 'sha256sum /opt/loom/Inkling-2-Mini-fp8kv/program/llm.loom /opt/loom/Inkling-2-Mini-fp8kv/program/prepare.loom'
```

Ground truth established 2026-11-28 (~23:34 UTC) from the machine, read-only (after the cap8 deploy-doc change):

- `/opt/loom/Inkling-2-Mini-fp8kv/program/llm.loom` — `113c95b7adade76d…`, 5,849,037 B (untouched)
- `/opt/loom/Inkling-2-Mini-fp8kv/program/prepare.loom` — `3a111c8a5efd8251…`, 16,165 B (untouched)
- `loom-serve-gfx12` — **active (running)**; deploy doc `/opt/loom/deploy-fp8-4x192k-big.json` sha
  `2521af2f0835bd2d…` (`prefix_cache_capacity: 8`, deployed 2026-11-28 23:24 UTC, verdict KEEP —
  row 1); drop-in `1648d4f9c15e2f…` sha-verified untouched
- live pool telemetry: `prefix_cache.capacity = 8` (was 2 pre-deploy)
- rollback file on [gpu-host] `deploy-fp8-4x192k-big.json.pre-cap8.20261128T231921Z` (sha `dbf2947d…`,
  sha256 sidecar) — restoring it and restarting returns the pre-deploy state (capacity 2)

(earlier ground truth of 2026-11-29 13:36 UTC, read-only, after the budget drop-in change — row 0:

- `/opt/loom/Inkling-2-Mini-fp8kv/program/llm.loom` — `113c95b7adade76d…`, 5,849,037 B (untouched)
- `/opt/loom/Inkling-2-Mini-fp8kv/program/prepare.loom` — `3a111c8a5efd8251…`, 16,165 B (untouched)
- `loom-serve-gfx12` — **active (running)**; drop-in `d000fe82c9a55a21…` (`--pool_backing=elastic
  --memory_bytes=28gib --parameter_idle_ms=15000`, no `--workspace_idle_ms`); deploy doc
  `/opt/loom/deploy-fp8-4x192k-big.json` sha `50b7453cb4e59af4…` (`prefix_cache_capacity: 2`, the measured budget
  arithmetic in `definition.options.notes`)
- rollback drop-in on [gpu-host] `[user-home]/budget/dropin-pre-20261129T123236Z.conf` sha `04134311…` + sidecar
- live pool telemetry after the soak: `committed 26.57 GiB / limit 28.00 GiB`, `registration: ready`

(earlier ground truth of 2026-11-28 ~12:55 UTC, read-only, after the normquant deploy:

- `/opt/loom/Inkling-2-Mini-fp8kv/program/llm.loom` — `113c95b7adade76d…`, 5,849,037 B
- `/opt/loom/Inkling-2-Mini-fp8kv/program/prepare.loom` — `3a111c8a5efd8251…`, 16,165 B (untouched by the normquant deploy)
- `loom-serve-gfx12` — **active (running)**; drop-in in force `/etc/systemd/system/loom-serve-gfx12.service.d/10-variant.conf`
  (`--model=/opt/loom/deploy-fp8-4x192k-big.json`, production copy, sha-verified untouched by the deploy)
- rollback files in `[user-home]/deploy/` on [gpu-host] — each has a `sha256sum` sidecar that reproduces its row

(earlier ground truth of 2026-11-28 ~03:00 UTC, read-only, before this deploy:
`llm.loom` `9a074ca9e0ae3b53…` 5,872,660 B, mtime Nov 27 21:47 EST; `prepare.loom` `3a111c8a5efd8251…`
16,165 B; service active since 2026-11-27 21:47:00 EST; drop-in `--model=/opt/loom/deploy-fp8-4x192k-big.json`
sha `1648d4f9c15e2f…` untouched by the swas32 deploy; `sha256sum -c *.sha256` → all OK.)

## Deployments (newest first)

Hashes are 16-hex prefixes; full hashes of the LIVE program are in the anchor above, and every
rollback file has a sha256 sidecar on [gpu-host] that reproduces its row.

| # | deployed (UTC) | program | prepare | what changed | evidence | rollback file ([gpu-host] `[user-home]/deploy/`) | soaked? |
|---|---|---|---|---|---|---|---|
| 18 | **2026-12-08 13:12** ([strix-host] APU) | `c8ab834bde52a74f…` 8,017,381 B — **unchanged** (deck only; re-read off the package after the swap: `c8ab834bde52a74fa30ee90ec4d8853adad66c04d46d9f026081bb10e9e8d6e3`) | `3450779e6f3517ed…` 19,508 B — unchanged (re-read 2026-12-08 13:18, matches row 17's pin) | **`draft_depth 0 → 3` — the adoption the d3-exhaustion gate's ADMIT names** (trap 45's open question closed): deck `[user-home]/loom-decks/inkling-apu-pool64.json` (sha `890fbb841b699166…`, `definition.draft_depth 0`) → `[user-home]/loom-decks/inkling-apu-pool64-d3-rebased.json` (sha `6db07d0a50da0eb1…`, `definition.draft_depth 3`; `prefix_cache_capacity` 16 and the rest of the deck unchanged — the two files differ only in `name` and `draft_depth`), applied with the pinned route `cd [user-home]/apu-rebase-l2-20261207 && PROBE_TIMEOUT=2400 ./serve_deck.sh <d3 deck> inkling-apu-pool64-d3-rebased 64gib d3exhaustion` (the tool's sha `b6e14985e128e616…` = the registered `serve_tool_sha256`; rc 0, `ready t=12s`, ctx 196,608, 4,642 kernels, **0 compile errors**, the tool's own probe answered `17 x 23 -> '391'`, no revert). Range 0..7 per `prepare.loom:95`; no program, package or inference-infrastructure change | **two registrations on this deck, both left exactly as they are**: `loom-optimized:tools/c2/apu-d3pool-residency-20261208` sha `980f414e…` — tested *retention*: does the d3 serve keep pool state past a 1.00 GiB ceiling derived for the 28 GiB [gpu-host] pool (burst 1 moved `cached` 0.025 GiB, the byte-identical burst 2 moved 3.243 GiB) — **REFUSE, stands, not amended**; `loom-optimized:tools/c2/apu-d3-exhaustion-20261208` sha `de96af24…`, attempt `20261208T125631Z` — tested *capacity and liveness*: 6 rounds × 4 sessions × 60,000 distinct-salted tokens (1,440,000 tokens) through the d3 deck, 19/19 gate checks, max committed 28.847 GiB against the registered 48.0, `cached` 0.047 → 3.327 GiB and flat across rounds 3–6 (series `jump` — the pool stopped adding before it ran out), 0 guard restarts, dmesg 0→0, MainPID unchanged, no terminal signature — **ADMIT**. The action that ADMIT registers (`soak_and_deploy`, PREREGISTRATION.md:261-266), which the gate lane itself never ran, is recorded in `loom-optimized:tools/c2/apu-d3-soak-deploy-20261208/` (`results/20261208T131125Z/`: `loom-optimized:tools/c2/apu-d3-soak-deploy-20261208/results/20261208T131125Z/preflight.json` 19/19 PASS on d0, `loom-optimized:tools/c2/apu-d3-soak-deploy-20261208/results/20261208T131125Z/deploy.json` + `logs/serve-d3.log`, `loom-optimized:tools/c2/apu-d3-soak-deploy-20261208/results/20261208T131125Z/round-1.json`, `loom-optimized:tools/c2/apu-d3-soak-deploy-20261208/results/20261208T131125Z/round-2.json`, `loom-optimized:tools/c2/apu-d3-soak-deploy-20261208/results/20261208T131125Z/soak.json`, `loom-optimized:tools/c2/apu-d3-soak-deploy-20261208/results/20261208T131125Z/live_state.json`) | [strix-host]: `[user-home]/deploy-backups/loom-serve-apu.service.pre-d3exhaustion.20261208T131204Z` and `…/loom-pool-guard-apu.service.pre-d3exhaustion.20261208T131204Z` (+ `shas.pre-d3exhaustion.20261208T131204Z`) — the tool's own sha-sidecared backups of both units it replaced; the **deck** rollback is `[user-home]/loom-decks/inkling-apu-pool64.json` (sha `890fbb84…`, untouched by the swap, still present). rollback = `ssh -o BatchMode=yes [user]@192.168.6.143 'cd [user-home]/apu-rebase-l2-20261207 && PROBE_TIMEOUT=1200 ./serve_deck.sh [user-home]/loom-decks/inkling-apu-pool64.json inkling-apu-pool64 64gib rollback-d3'` (equivalently restore the two `pre-d3exhaustion.20261208T131204Z` unit files + `daemon-reload` + restart `loom-serve-apu`, `loom-pool-guard-apu`); row 17's program rollback is unaffected (the program file was not touched) | **yes** — trap 23, two consecutive 4×60,000-token workload rounds with a **distinct derived salt per round** (`9b4de0a656f6`, `1dac9fc5bdaf`; a repeated prompt measures the prefix cache — docs/50 row 16), 8/8 sessions served, and after **each** round: `/v1/models` non-empty = `inkling-apu-pool64-d3-rebased`, a real completion containing `391`, `registration: ready` / 0 compile errors / `error_code` null, both units active, **`loom-serve-apu` MainPID 728808 unchanged** (so no guard restart and no crash between the runs), dmesg GPU events 0 → 0, vram 0.5192 then 0.5194 of 1.0 GiB (the BAR aperture — the 64 GiB pool is swap-backed, read separately: docs/50 row 18), pool `cached` 3.318 → 3.140 GiB and `committed` 28.659561 GiB both rounds (peak 28.659561 against the registered 48.0), wall 13.76 s / 13.75 s. A third round had been executed 4 minutes earlier by the pre-fix runner (cold prefill **151.54 s**, 4/4 served, `cached` 0.037758 / committed 28.659561, needle `391`, same verdict) — preserved in `loom-optimized:tools/c2/apu-d3-soak-deploy-20261208/results/20261208T131125Z/soak.json.prior_round_records`. **Measured elsewhere, not by this row:** the decode gain this deck is bought for — D32 **+19.8 %** (ratio 1.1979), D132 **+35.4 %** (1.3542), composite **1.2737**, verdict SHIP — is `loom-optimized:tools/c2/apu-deployed-d3-decode-20261207/REPORT.md` run `20261207T180901Z` (same package, that deck against the d0 deck); this action measured pool capacity and liveness, not speed |


**Row 18 correction, 2026-12-08 (same day, after reading the round records).** Gate 2's
"1,440,000 tokens" is the nominal sum of six rounds. Every run in that gate took
**151.7 s for round 1 and 13.8 s for rounds 2-6** (all five attempt directories agree): the
salt sits at the *end* of a 225,076-byte filler, so rounds 2-6 were prefix-cache hits on the
shared prefix, not fresh prefill. The `cached` plateau at 3.327 GiB is therefore the cache
holding **one** round's 4x60K KV, not eviction working under distinct content, and the
trap-23 soak has the same shape (13.75 s both rounds against 151.5 s cold).

What the adoption actually rests on: one cold 4x60K fill retained 3.3 GiB, `committed`
peaked at 28.847 of a 48.0 ceiling, no terminal signature, no guard restart, MainPID
unchanged, and the 391 probe correct on d3. The distinct-content exhaustion hypothesis
that gate 2 was registered to test was **not** tested; a third registration must put the
salt before the filler and void any round whose TTFT is warm. `draft_depth 3` stays live
on the evidence above and is withdrawn if that test fails.

**Row 18 note, 2026-12-08 (gate 3 executed: VOID, and the accounting behind it).** Gate 3
(`apu-d3-distinct-20261208`, registration `00a08194…`) put the salt at the front and ran four
4x60K rounds: rounds 1-3 were genuinely cold (`cached_tokens` 0, wall 151.5/152.2/153.0 s),
round 4 came back with 4,095 cached tokens on two of four sessions, so V8 voided the run and
the registered VOID action kept d3. Correct verdict, and worth more than a pass: the cold
rounds show `committed` rising monotonically 28.66 -> 30.10 -> 31.66 -> 34.72 GiB, about
1.5 GiB per 240K tokens of fresh context, with no plateau. The earlier reading of gate 2 as a
plateau was an artefact of its warm rounds.

Read from `/v1/status` after the run: the pool `limit_bytes` is **64 GiB**, not the 48.0 GiB
"ceiling" gate 2's registration assumed (a registration defect, not a deck one); committed
34.72 GiB of that, of which weights 16.79, workspace 7.71, storage 0.38; `cached_bytes`
**0.019 GiB**. So `loom-pool-guard-apu`'s trim path can reclaim essentially nothing on this
deck, and its only real protection is restart-on-registration-failure. 29 GiB of headroom
remains at 1.5 GiB per 240K fresh tokens.

d3 stays live on that basis: stable, probe-correct, guard-covered, measured +19.8 % at D32 and
+35.4 % at D132. What gates a fourth window is explaining the growth (prefix-cache reservation
versus a leak), not the decode gain, which is no longer in question.


**Row 18 note, 2026-12-08 15:56 UTC (gate 3 executed — VOID, `draft_depth 3` kept).** Gate 3 is
`loom-optimized:tools/c2/apu-d3-distinct-20261208`, registration sha `00a0819488f4768e8b63ec8f96015bb09cff1630f625effca4e377aeb7fea8ed`.
The sha is not the one filed at 13:38: `subject.d3_deck_sha256` had been filled with the **serve tool's**
hash (`6db07d0a50da0eb11da776c9f9ff99548dd6e27366b3f837d0897dc77ad4ee10`), while the d3 deck hashes
`6db07d0a50da0eb11da776c9f9ff99548dd6e27363bd471e9895c1c4819bef07` (`sha256sum` on [strix-host], re-read
after the settle) — same 8-hex prefix, so the prefix in row 18 still reads correct. The correction is in
the registration file, not in this row.

Run `20261208T154604Z`: pre-flight **PASS 20/20**, d3 served in **14.514 s** (rc 0, MainPID 742613,
NRestarts 0, `compile_errors` 0, the registered completion probe answered `391`, `/v1/models` =
`inkling-apu-pool64-d3-rebased`), pool `cached` 0.013943 GiB at the moment of the serve, total window
621 s against the registered 2700 s ceiling. Artefacts:
`loom-optimized:tools/c2/apu-d3-distinct-20261208/results/20261208T154604Z/summary.json`,
`loom-optimized:tools/c2/apu-d3-distinct-20261208/results/20261208T154604Z/analysis.txt` and the
serve.json / post_restore.json beside them, commit `5de83eb`.

| rd | salt | prompt bytes | session `prompt_tokens` | wall s | `cached_tokens` | committed after |
|---|---|---|---|---|---|---|
| 1 | `2c219e52812f` | 225,133 | 60,065 x4 | 151.517 | 0 | 28.659561 |
| 2 | `49c01acc8dad` | 225,133 | 60,064 x4 | 152.247 | 0 | 30.097061 |
| 3 | `3d12bbc9943a` | 225,133 | 60,067 x4 | 152.974 | 0 | 31.659561 |
| 4 | `4fb98f369140` | 225,133 | 60,066 x4 | 149.991 | **4,095** (s1 0, s2 4,095, s3 0, s4 4,095) | 34.722061 |

Every session's `prompt_tokens` is 60,000 plus its own salt's byte count, which is the mechanical
confirmation of the correction above: with the salt in front the server counts it (gate 2 measured
60,000 / 58). `committed` peaked at **34.722061 GiB** of the 48.0 ceiling; `cached` across the four
rounds was 0.013943 -> 0.034554 -> 0.049541 -> 0.016117 -> 0.018932 GiB, classified `flat` against the
registered prediction of 3.327492 GiB per distinct document set (13.309968 total) — two orders of
magnitude less than what registrations 1 and 2 recorded, so `measured_cache_bytes_per_token 14876`
describes those two runs and not this one. No guard restart, no trim, no dmesg event, no peer beyond the
driver's own.

**Verdict: VOID — a void is not a pass, and nothing is withdrawn.** V8 voids the run on round 4: two of
its four sessions reported 4,095 cached tokens against the registered 512-token budget, so that round was
warm; rounds 1-3 were cold (0 cached, 151-153 s). `draft_depth 3` stays live because VOID withdraws
nothing (the arm rule for VOID is `keep`), and the deck hash was re-read after the settle:
`6db07d0a…9bef07` served, both units active.

What the next attempt needs, stated as the correction requires: the warm hit is a **cross-round** prefix,
not the shared-filler reuse row 18's correction blamed. Rounds 1-3 were cold with distinct content, so the
salt-in-front fix works; by round 4 the SDK served 4,095 tokens of prefix from cache anyway (4,096 minus
one — block-granular, not a 512-token allowance). A gate that wants four cold rounds therefore has to
either restart the service between rounds (the post-restart baseline is the 0.013943 GiB this run recorded
at its own serve, which is what an empty prefix cache looks like) or register the per-session cache budget
as a derived number from the SDK's cache granularity instead of inheriting 512 from gate 2. Both are
registration changes for a fourth gate; neither is a defect in this deck.

**Row 18 note, 2026-12-08 18:06 UTC (gate 4 executed — HELD, and the growth is only half held).**
row 18 says what gates a fourth window is *explaining the growth*, not the decode gain. The fourth
registration on this deck is `loom-optimized:tools/c2/apu-d3-accounting-20261208`, registration sha
`2a39beb548ef0e421525f2f06f9d63bed30be17be975d337095e5d771cf03191` (registered 2026-12-08T17:12Z,
gates 1-3 quoted unchanged and untouched), and it asks exactly that: is the retained growth a held
reservation or live-session state that is released. Run `20261208T171500Z`, wall 421 s against the
registered 2700 s ceiling, 0 failure signatures, artefacts
`loom-optimized:tools/c2/apu-d3-accounting-20261208/results/20261208T171500Z/{summary.json,analysis.txt}`
(committed `fc8f61f` and the commits before it).

| moment | `retained.committed` | `cached` | `workspace.committed` | provenance |
|---|---|---|---|---|
| M0 | 24,062,083,072 (22.4096 GiB) | 3,177,598,976 | 0 | pre-restart, the state the previous window left (MainPID 756817; `released` 10,428,051,456 = 9.7119 GiB) |
| M1 | 20,975,075,328 (19.5346 GiB) | 14,970,880 | 2,349,285,376 | immediately after the registered restart, before any round (MainPID 758480) |
| M2 | 30,974,296,064 (28.8471 GiB) | 51,453,952 | 6,516,125,696 | after round A and its 25 s settle |
| M3 | 32,450,691,072 (30.2221 GiB) | 1,216,512 | 6,518,255,616 | after round B and its settle |
| M4 | 25,806,913,536 (24.0346 GiB) | 3,399,237,632 | **0** | after round C (the warm repeat) and its settle |
| M5 | 25,806,913,536 (24.0346 GiB) | 3,399,237,632 | 0 | after `POST /v1/pools/trim {"pool":"pool","target_bytes":0}` → HTTP 200 |

`VERDICT: HELD`, `RULE APPLIED: M2 - M1 = 9.312500 >= 1.00 (held) and M4 - M5 = 0.000000 <= 0.50 (a
trim does not release it)`. The four rounds: A 153.219 s, B 153.339 s (both cold — 4 sessions ×
60,065 prompt tokens, `cached_tokens` 0 ×4, in-flight status read `active_requests` 4.0 / committed
28,491,268,096 = 26.5313 GiB), C **12.676 s** with `cached_tokens` 57,341 ×4 (the registered warm
repeat: 57,344 minus a block, so the salt-in-front fix from gate 3 holds and the cache is
block-granular), and the in-flight reads for the three earlier rounds agree with the at-rest reads.

The one-line answer — *held* — is what the registration buys, but the series says more than the word:
`M4 - M3 = -6.1875 GiB`. Between M3 and M4 the pool released state without being asked:
`workspace.committed` went 6.070599 → 0, the pool's own `released` counter went 0.001526 → 9.35368 GiB,
`cached` went 0.001133 → 3.165787, and `parameters.primary` stayed `active=True phase=ready` — while the
explicit trim run afterwards released **nothing** (M4 = M5 to the byte). So of the 10.6875 GiB that
accumulated M1→M3, 6.19 GiB came back after the warm round - attributed by the run's own record to **two `action=trim` events in round C's settle window**, i.e. the supervisor's trim, not the pool reclaiming unprompted and 3.17 GiB now sits in `cached`,
where our trim at `target_bytes 0` will not touch it. The registered rule answers in one word because
that is all it has: `held` fires on `M2 - M1 >= 1.0` and the trim branch on `M4 - M5 <= 0.5`; telling
"released by the pool" apart from "released by a trim" needs `M4 - M3` classified too, which is exactly
what this run reports.

**Row 18 correction, 2026-12-08 (later the same evening).** The phrase "on its own" above is wrong and the run's own
record contradicts it: round C's settle window carries `2 action=trim`, so the 6.19 GiB came back because the
pool guard trimmed it, not because the pool reclaimed unprompted. `loom-pool-guard-apu`'s trim is correctly shaped
(`{"pool":"pool","target_bytes":0}` -> HTTP 200, six such 200s logged) and releases nothing while `cached` sits
at ~0.02 GiB, so the guard acted when round C's warm repeat raised `cached` to 3.4 GiB. The accounting analyzer now
prints this as a SELF-RELEASE term with its attribution, instead of leaving it in prose (docs/50 row 51 carries the
guard's structural limitation: it can only shed `cached`, which is normally near zero, so restart remains its real
protection).

Provenance of the attempt, stated because the directory contains more than one execution. Three earlier
executions of this registration failed in the driver's probe layer and are archived under
`…/results/archive-171500Z-attempts/{173400Z,174546Z,174813Z}`; the 17:48:13Z one recorded three
rounds of 8.1 s and twelve sessions with no HTTP status because `fire_round` built the remote command
and then ran it with a **local** `Popen`, so the shell's `cd` failed on the controller and the four
curls never ran — with stderr sent to DEVNULL the round looked normal. Rounds now fire through the
`ssh()` twin (`ssh_popen`), the command is a tested builder, the dispatch stderr is captured and stored,
and the response write-out is `-w '\n%{http_code}\n'` (the earlier `%{{http_code}}` was brace-escaping
left in a %-format string, so the status line read `{{http_code}` and every session failed to parse) —
both validated with a separate real round on the live service (151.62 s wall, 4 × HTTP 200,
60,065/64/57,341 tokens). `analyze.py`'s `classify` also named a direction by magnitude
(`all(|d| > tol)`), which labelled this up-up-down series `monotonic`; the live run forced the fix and
four labelled cases are now asserted. `docs/50` row 9 (every prefill record carried `trim_error: HTTP
400` from an empty-body `POST /v1/pools/trim`) is resolved by this run's capture: the endpoint wants
`{"pool":"pool","target_bytes":0}` and answers 200 with the pool record — the 400 was correct behaviour
for the empty body, and the call site in
`loom-optimized:tools/c2/apu-rebase-batch-20261206/window.py` is still unfixed.

End state, re-read by the driver after the settle: `/v1/models` = `inkling-apu-pool64-d3-rebased`
(HTTP 200), served from deck `[user-home]/loom-decks/inkling-apu-pool64-d3-rebased.json` sha
`6db07d0a50da0eb11da776c9f9ff99548dd6e27363bd471e9895c1c4819bef07` (unchanged, `post_restore.action =
keep`), `loom-serve-apu` MainPID 758480 and `loom-pool-guard-apu` 758563 — i.e. **no restart between M1
and the end**, `registration=ready`, `compile_errors` 0, `error_code` null, dmesg GPU events 0, no
listener besides the served deck. M0 does not equal the `live_at_registration` snapshot the header
carries (34.722061 GiB at 17:08:13Z): the guard had trimmed 10,428,051,456 bytes since, which is the
pool's own idle release and not a discrepancy in this run — the header's own field `released` is the
evidence.

**Row 18 note, 2026-12-08 20:28 UTC (`apu-d7-width-20261208` executed — REJECT-width, d7 not adopted).**
The window is `loom-optimized:tools/c2/apu-d7-width-20261208` (PREREGISTRATION.md sha
`23756d5ab82b4e123ad2cb8856bf3279a41284ccb466a0315065ae6c85902575`; that file carries the executor's own
hash, so it moves whenever the code does). Run `20261208T202027Z`, block plan 1=A 2=B 3=B 4=A, artefacts
`loom-optimized:tools/c2/apu-d7-width-20261208/results/20261208T202027Z/` (commit `ee2e3fa`),
`loom-optimized:gate/check.sh` rc 0. Gates run before it, all green: `analyze.py --prereg-check` OK,
`window.py --selftest` 23 PASS / 0 FAIL (the dispatch brief said 26), `mkdeck.py selftest` OK,
`loom-optimized:tools/c2/apu-d7-width-20261208/stage.sh` OK, dry-run `block plan: 1=A 2=B 3=B 4=A`.

Two attempts are on the record. `20261208T201539Z` passed preflight (both arm decks hash-verified on the
box, program `c8ab834b…`, exactly one serve process, both units active, pool gate clear) and died on the
first D32 leg with `OSError: [Errno 7] Argument list too long`: `http()` inlined the request body as
base64 **inside the shell command**, and one argument cannot exceed 128 KB — the D32 body is 144 KB
(192 KB base64) and the D132 body 660 KB, so the registered depths were unrunnable. Bodies now travel
over ssh's stdin (commit `99bca31`); the attempt is archived under `results/archive-20261208T201539Z-E2BIG/`
and its atexit restore had already put the box back on the arm-A deck and verified it (rc 0, 14.6 s,
`391`). The same file's second fix: `/metrics` schema 2 exports the draft counters as
`loom_serve_model_observation_total{…,field="draft_accepted_inputs"}`, and the parser keyed on the metric
name, so the run below recorded `tps_step=—`; the `tokens/step` column here is the labelled reconstruction
(`generated / (generated − accepted)`) recomputed from the `metrics-*.txt` files the run stored beside each
record — e.g. b1 accepted 61→167 against 248 generated — and `acceptance_delta` now returns the delta
wherever both readings exist.

| blk | arm | depth | decode_tps | salt | cached | ttft s | t/s per step [recon] | committed→after GiB | vram B | dmesg | guard pin/trim/restart |
|---|---|---|---|---|---|---|---|---|---|---|---|
| 1 | A d3 | D32 | 43.59 | `eb7fe7c7778e` | 36,864 | 18.11 | 1.746 | 23.722→24.847 | 557,527,040 | 0 | 0/0/0 |
| 1 | A d3 | D132 | 32.67 | `eb7fe7c7778e` | 131,072 | 68.47 | 1.851 | 24.847→27.285 | 559,611,904 | 0 | 0/0/0 |
| 2 | B d7 | D32 | 43.82 | `ce970ff5f0cf` | 36,864 | 18.27 | 1.771 | 19.535→23.847 | 556,400,640 | 0 | 1/0/0 |
| 2 | B d7 | D132 | 31.12 | `ce970ff5f0cf` | 131,072 | 68.71 | 1.734 | 23.847→26.285 | 558,481,408 | 0 | 0/0/0 |
| 3 | B d7 | D32 | 43.43 | `a570e00318b8` | 36,864 | 18.24 | 1.784 | 26.285→27.347 | 559,443,968 | 0 | 0/0/0 |
| 3 | B d7 | D132 | 29.56 | `a570e00318b8` | 131,072 | 68.63 | 1.632 | 27.347→29.285 | 561,504,256 | 0 | 0/0/0 |
| 4 | A d3 | D32 | 43.28 | `ba38ee248fca` | 36,864 | 18.37 | 1.699 | 19.722→23.847 | 556,347,392 | 0 | 0/0/0 |
| 4 | A d3 | D132 | 30.88 | `ba38ee248fca` | 131,072 | 68.63 | 1.710 | 23.847→26.285 | 558,432,256 | 0 | 0/0/0 |

`VERDICT: REJECT-width (rule 3: composite 0.9792 < 1.0)`. D32 r(B2,A1)=1.0053 r(B3,A4)=1.0035 median
1.0044 **IND**; D132 r(B2,A1)=0.9523 r(B3,A4)=0.9571 median 0.9547 **IND**; MDE depth 0.070 / composite
0.035; per-pair raw spread D32 0.179 %, D132 0.498 % against the registered 2.5 % sigma (trap 21). Pool
across all eight rounds: max `committed` after a round **29.2846 GiB** vs the registered abort margin
44.0 (0 breaches), max `cached` **0.0774 GiB** vs the 10.0 stop line (0 breaches), `limit` 64.0 GiB every
read, dmesg GPU events 0 at every moment, guard actions for the whole window 1 pin / 0 trim / 0 restart.
Arm B did serve — the §7 stage-6 answer: rc 0, `ready t=16s`, ctx 196,608, 4,647 kernels, 0 compile
errors, probe `17 x 23 -> '391'`.

What it says about width versus branching: doubling the span from 4 to 8 moves the reconstructed
tokens/step from 1.72 to 1.78 at D32 and *down* from 1.78 to 1.68 at D132, i.e. the extra width buys
almost nothing the drafter can actually get accepted — the 2.09x the paper reports on our row is not
reachable by width alone, so the remaining headroom is in what the drafter proposes, not in how wide the
span it proposes in is.

Rollback: **nothing to undo — d7 was never adopted.** The live deck is still row 18's d3 deck
`6db07d0a50da0eb1…9bef07` (`draft_depth 3`), served 2026-12-08 20:28:19 EST, `loom-serve-apu` MainPID
773183 NRestarts 0, `loom-pool-guard-apu` 773259 NRestarts 0, both `active`; program re-read
`c8ab834bde52a74f…`, `/v1/models` = [`inkling-apu-pool64-d3-rebased`], probe `391`, pool committed
21,176,401,920 / cached 40,415,232 of the 64 GiB limit, dmesg GPU events 0. The two unit files
`serve_deck.sh` replaced are backed up as `[user-home]/deploy-backups/loom-serve-apu.service.pre-d7window.20261208T202259Z`
and `…pre-d7window-restore.20261208T202819Z` (+ their `shas.pre-*` sidecars); the arm-B deck
`[user-home]/loom-decks/inkling-apu-pool64-d7-rebased.json` (`f1491be6…`) stays staged and unused, and
row 18's own rollback for the d3 deck is unchanged. One number in the dispatch brief does not survive the
box: it stated d3 sits at `committed` ~34.72 GiB — that is gate 3's after-four-rounds figure; the
at-rest read before and after this window is 23.972 GiB and 21.176 GiB, and the window never exceeded
29.285 GiB.

**Row 18 note, 2026-12-08 21:15 UTC (`apu-specaccept-20261208` executed — acceptance FALLS with width; d3 kept, nothing adopted).**
The window is `loom-optimized:tools/c2/apu-specaccept-20261208` (driver `run_window.py`, analyzer
`analyze.py`, run `20261208T211015Z`, commits `a4881a2` + `ef5bd96` + `f7a5b96`; `loom-optimized:gate/check.sh`
rc 0, "no blocking defect"). Deck-only window on the row-18 program `c8ab834bde52a74f…` — three serves,
three program hashes, all `c8ab834bde52a74fa30ee90ec4d8853adad66c04d46d9f026081bb10e9e8d6e3`, and the
window **ended by serving row 18's own d3 deck** (`[strix-host]:[user-home]/loom-decks/inkling-apu-pool64-d3-rebased.json`
`6db07d0a50da0eb11da776c9f9ff99548dd6e27366b3f837d0897dc77ad4ee10`, `ready t=12s`, probe `17 x 23 ->
'391'`, `error_code` null, `registered` field absent from the body and inferred, pool
`committed` 19.534561 / `cached` 0.013943 GiB of the 64 GiB limit, dmesg GPU events 0). So row 18's
deployed pair is unchanged and its rollback line still reads.

What it measured, in one line per depth (full table in
`loom-optimized:tools/c2/apu-specaccept-20261208/results/20261208T211015Z/analysis.txt`):

| deck | width | acceptance % (2 rounds) | tokens/step | basis |
|---|---|---|---|---|
| d3 (row 18's live deck) | 4 | 19.932 / 13.473 | 1.7973 / 1.5389 | derived |
| **d5** (`fd8c4dd2d66eca352096fcf87aaf16b2ae6f8b100531f17df30417081b2c99dd`, the first `draft_depth 5` deck this host has run) | 6 | 12.500 / 9.222 | 1.7500 / 1.5533 | derived |
| d7 (`f1491be605889fbb9020b3df8f6ba2f9c35297c5a18067d0b72cb38587272b15`) | 8 | 6.973 / 8.025 | 1.5578 / 1.6420 | derived |

**Verdict `FALLS`** — the d3-to-d7 drop (9.204 pp) exceeds the largest within-depth round-to-round
spread (6.459 pp), and it holds inside each content class separately (`length`-ending rounds 19.932 →
12.500 → 8.025; `stop`-ending rounds 13.473 → 9.222 → 6.973). That is the answer to the question the
row-18 d7 note left open ("the remaining headroom is in what the drafter proposes"): the wider spans are
proposed and not accepted, which is also the mechanical explanation of that window's `REJECT-width,
composite 0.9792`.

**The arithmetic the two lanes argued about is now settled and shared.** `loom-optimized:tools/c2/acceptance.py`
(sha `8dfac17b15a761220392e8020670f9f64d0404e41b06ff00ef352f221c88066b`, commit `a4881a2`) is the one
copy of `steps = generated − accepted`, `proposed = width × steps`, and its `--selftest` (71 PASS /
0 FAIL) re-derives this window's six rows from their own `metrics-*.txt` dumps plus 12 rates from
`apu-d7-width-20261208` and `apu-deployed-d3-decode-20261207` with **0 falsifications** — the
disputed reconstruction is correct, it was only unverifiable. Every rate this window printed carries
`proposed_source=derived`, because the schema-2 `/metrics` body carries no `draft_proposed_tokens` line
(row 11's fix was [gpu-host]-side) — the tool labels that instead of hiding it, which is the observation
this lane was opened on.

**Two facts this window produced that no other record holds.** (a) `draft_depth` changes the compiled
kernel set and not monotonically: `4642` kernels at d3, `4692` at d5, `4647` at d7, all off the same
`llm.loom` (the d3 and d7 counts are each confirmed by two independent windows). (b) The d5 deck is the
first depth-5 object this host has ever served; it renders from the d3 bytes with the
`loom-optimized:tools/c2/apu-d7-width-20261208/mkdeck.py` rule, serves clean (`0` compile errors, probe
`391`), and is committed at `loom-optimized:tools/c2/apu-specaccept-20261208/inkling-apu-pool64-d5-rebased.json`.
The window's abort margin (44.0 GiB `committed` / 10.0 GiB `cached`) was never approached: the whole
window sat inside 19.534561–28.347061 GiB `committed` and 0.013943–0.069454 GiB `cached` across all 14
`/v1/status` reads (preflight, before and after each of the six rounds, and the final), every one of
them `registration=ready` with `error_code` null, 0 guard actions, 0 dmesg GPU events.

| 17 | **2026-12-07 10:51** ([strix-host] APU) | `854354a3579fe000…` 5,909,119 B -> `c8ab834bde52a74f…` 8,017,381 B | `3a111c8a…` -> **`3450779e6f3517ed…`** (Swift-package prepare; the [gpu-host] `3a111c8a…` prepare ends with row 16 — the APU now carries the Swift package's own `prepare.loom`, sha-verified in the stage record and re-verified from the package after install) | **arm B of the rebase-batch lane promoted to production** — the honest program `c8ab834b…` with the Swift package (`weights.loom` `9f1aa250…`, `head_weights.loom` `746132fc…`, `control.loom` `ce213311…`, `storage.loom` `5133094f…`, `tokenizer.json` `440cd8cf…`, the three `weights/*.gguf`) installed as the whole package; **the deck is unchanged** (`inkling-apu-pool64.json` `890fbb84…`: rows 4, context 196,608, `prefix_cache_capacity` 16, `draft_depth` 0, `--memory_bytes=64gib`) — the `prepare.loom` change comes from the package, not from a deck edit | speed window **SHIP, composite 1.2797** (prefill 12K **1.4492**, 78K **1.3391**; decode 32K **1.2096**, 132K **1.1424**) and L2 content ladder **270 graded records, 0 content mismatches**, every answerable cell EQUAL, plus a **6/6** supplement at 180K/n with `max_tokens` 2048 (`loom-optimized:tools/c2/apu-rebase-batch-20261206`, `…/apu-rebase-l2-20261207`); determinism census **arm B 27/30 stable multi-epoch reasoning cells vs arm A 1/30** (`lean-kernel:docs/50` row 14); arena geometry **PASS** against `c8ab834b…` + `5133094f…` (docs/50 row L, `6878f45`); drafter preflight **PASS (advisory)** — `draft_depth 0`, and it names the F16-drafter/F16-vs-FP8-pool disagreement: **do not raise `draft_depth` on this package** (AGENTS trap 42); deploy evidence `loom-optimized:tools/c2/apu-armb-deploy-20261207/` (driver `1a201fe` + `44031eb`, `results/20261207T105049Z/`, `REPORT.md`) — gate **KEEP** (21/21 checks) | [strix-host]: `Inkling-attnv2-pool64/program/llm.loom.pre-armb.20261207T105049Z` (sha `854354a3579fe000…` = row 16's program, sidecar `.sha256`) **and** the whole-package snapshot `~/deploy-backups/Inkling-attnv2-pool64.pre-armb.20261207T105049Z` + `.sha256` (`9d0bbc3acce424ef…`, 35 MB — arm A carried no `weights/*.gguf`; its weights came via `weights.loom` + the `parameter` symlink, both preserved); plus the two unit files `serve_deck.sh` itself backed up (`loom-serve-apu.service.pre-armb.20261207T105114Z`, `loom-pool-guard-apu.service.pre-armb.20261207T105114Z`); rollback = `cd [user-home]/models && rm -rf Inkling-attnv2-pool64 && cp -a [user-home]/deploy-backups/Inkling-attnv2-pool64.pre-armb.20261207T105049Z Inkling-attnv2-pool64 && sudo -n systemctl restart loom-serve-apu` | **yes** — two consecutive 4×60K workload runs (10:53:55Z, 10:54:04Z): **4/4 sessions both**, agg 77.61 / 78.20 tok/s, `/v1/models` non-empty and a real `391` completion after **each**; GTT 16.90 → 23.31 → 23.31 GiB, MemAvailable 96.3 / 96.1 GiB (guard floor 10), dmesg page faults 0 → 0 on both runs, 0 journal error-class lines; P12 probe 12,055 tokens / 5.16 s = **2,336.2 tok/s** vs the registered 2,350.0–2,360.0 (−0.59 %, gate 5 %, `cached_tokens` 0). Stated plainly: r2's TTFT is 6.8 s against r1's 147.2 s because `concbench.py` reuses the same four sessions and `prefix_cache_capacity` 16 served them from cache — r2 proves the cached path, not a second cold workload (docs/50 row 16) |
| 16 | **2026-12-06 00:04** ([strix-host] APU) | `bbd1589a3001d31d…` 5,855,563 B -> `854354a3579fe000…` 5,909,119 B | `3a111c8a…` (unchanged) | far/near prefill port: adds `g_ink_attention_flash2_far` + `g_ink_far_zero` and moves the global-layer key range into the far kernel (768-lane tiles, 8x staging amortisation), so ts2 walks only the near band; deck `prefix_cache_capacity` 8 -> **16** because the far path's per-row prefix entry is ~3.9-4.0 GiB against ~1.6-1.9 GiB for the non-far arm, and at cap 8 only 1 of 4 rows kept its warm prefix | single-row 126k TTFT **139.2 -> 105.9 s (median ratio 0.759, gate <=0.85, content 12/12)**; at 4x192K concurrency cold TTFT **1,214-1,219 -> 909-917 s (0.75)**, repeat round wall 69.2 -> 58.0-59.1 s, pool committed **34.691 GiB identical to row 15** (the cap-8 +4.56 GiB was eviction churn, not a program cost), 4/4 rows cached at cap 16/24/32, dmesg 21->21, zero errors; window `loom-optimized:tools/c2/apu-bfcache-20261205` | rollback: `llm.loom.pre-bfcache.20261206T000443Z` + deck `.pre-bfcache` backup on [strix-host], both with sha256 sidecars | yes: two-round 192K soak on the deployed program, 4/4 cached, wall 58.0 s |
| 15 | **2026-12-05 18:53** ([strix-host] APU, 192.168.6.143; first deploy 18:23 rolled back 18:50 as a harness artefact before any evidence was collected, then re-deployed per the pre-registered protocol — see evidence) | `4632583b80b36cfe…` 5,855,509 B → `bbd1589a3001d31d…` 5,855,563 B — **spanl1 LDS** | `3a111c8a5efd8251…` (unchanged, sha-verified on the box) | arm B of the spanl1 window: `span_l1` attention KV is staged once per step through LDS instead of three duplicate KV fetches (3 → 1); **no numeric change** — L1 byte-identical on the emulator (`max_abs 0.0`), decode 4x192K 189.294 → **143.398 ms/token per row** (16/16 paired, sign test p = 1.5e-5; window `loom-optimized:tools/c2/apu-spanl1-lds-20261203`). L2 content equivalence A vs B at the corrected budget 1024, stop-reps only (rule adopted from `loom-optimized:tools/c2/apu-l2-bisect-20261204/REPORT.md` §8): 270/270 requests, **0 MISMATCH**, `391`/needle present in every stop rep at 2k/32k/180k; 15 EQUAL stop-rep cells (2k: a×3; 32k: a×3 + n×3; 180k: a×3 + n×3), remaining reps truncated at the budget on both arms → excluded per the pre-registered rule | `loom-optimized:tools/c2/apu-spanl1-deploy-20261205/` (pre-registered plan commit `8a84fcd`; gate verdict KEEP; full records `loom-optimized:tools/c2/apu-spanl1-deploy-20261205/data/records.jsonl` + `…/data/GATE.txt`); decode evidence `loom-optimized:tools/c2/apu-spanl1-lds-20261203/` | **[strix-host] (the APU host, not [gpu-host])**: `[user-home]/models/Inkling-attnv2-pool64/program/llm.loom.pre-spanl1deploy.20261205T185348Z` (sha `4632583b…`, sidecar `.sha256`); rollback = restore it + restart `loom-serve-apu`; the first deploy's backup `…20261205T182319Z` was consumed by the 18:50 rollback (its sidecar remains) | **yes** — two consecutive four-session 192K rounds (plus a fresh warm round): cached 188,413–188,416, TTFT 31.4–37.0 s, wall 71.3/71.4 s per round; pool committed **34.691 GiB** at every `/v1/status` snapshot (identical to arm A in the spanl1 window — the change is pool-neutral); dmesg page faults 21 → 21; journal 0 error-class lines over the soak window; `391` probe after r2 PASS; r1/r2 content identical (temp 0); gate KEEP |
| 12 | **2026-12-02 17:10** (deck `draft0`; reverted to `draft2` 2026-12-02 16:46, anchor follows live) | `113c95b7adade76d…` 5,849,037 B — **unchanged** (drop-in + deck only; `control.loom` `ebe653e0…` / `service.loom` `a390abcfc00a5cd0…` also sha-verified pre-deploy) | `3a111c8a5efd8251…` (unchanged) | drop-in `a5ec832a0f11e1…` → `1f25787d9b226502…` — single-line change: `--model=` deck `deploy-fp8-4x192k-big.draft2.json` (sha `061b6f95468ff5f2…`, `draft_depth 2`) → `loom-optimized:deploy/deploy-fp8-4x192k-big.draft0.json` (sha `50b7453cb4e59af4…`, `draft_depth 0`, otherwise byte-identical — diff is the one line; the pre-existing the deck's probe record (draft0-probe.json on the host, on the host beside the deck) verified identical apart from depth + trailing newline). Working deck committed in `loom-optimized:deploy/deploy-fp8-4x192k-big.draft0.json` (commit 8120a62). Motivation: DSpark `draft_depth 2` retains drafter state in the pool — 4×60K burst left 21.406 GiB `retained.cached`, 0/4 empty completions, terminal `registration: failed` code 8 (reproduced to the decimal on the clean gfx1151 host); `draft_depth 8` is illegal (`prepare.loom:95 @require draft_depth <= 7`, error code 3). Drafter preflight (post-deploy, read-only parse of `storage.loom`/`control.loom`/`llm.loom` + this config): **PASS (advisory)** — drafting off, the two pool-addressing drafter kernels agree with the draft region | `loom-optimized:docs/POSTMORTEM-DSPARK-POOL-20261202.md` (root cause + clean-host A/B: d2 21.406 GiB cached / 0 tokens vs d0 0.010 GiB, 8/8 served); `loom-optimized:docs/dspark-draft8-verdict.md` (depth-8 illegality; d0 speed parity 18.1–18.3 tok/s at 127K vs d2) | `10-variant.conf.pre-draft0.20261202T170954Z` (sha `a5ec832a0f11e1…`, sidecar `10-variant.conf.pre-draft0.20261202T170954Z.sha256`); rollback = restore it + `daemon-reload` + restart | **yes** — 4×60K concurrent burst (59,992 tok each, temp 1.0 seed 7, per-run salt) **4/4 twice** (70.71 s, `cached_tokens` 0 per session) + deep single session 60K → 2,867 tok (76.5 s); after each run `/v1/models` non-empty `registration: ready` + real completion ("42" / "Paris"); pool while serving committed 26.816 / peak 26.816 / cached 1.21–1.22 GiB of the 28.0 limit (active cached = the four live 60K row slabs, scale-correct at 4,096 B/tok — not the tens-of-GiB draft-state retention; the ~18–19 GiB reading while idle is the 16.19 GiB weights deactivated by `parameter_idle_ms=15000`, cached by the elastic pool for reactivation — row-0 design, reactivation proven by the deep run after idle); VRAM on card `0x[serial]` 26.96 / 31.9 GiB; zero GCVM / page-fault lines since 00:00 (baseline 0); `loom-serve-qwen35` + `[gpu-host]-gpu-api` active, untouched. **Production-shape soak, 2026-12-02 17:38–17:52 UTC** (the deployed production shape, rows 4 × context_capacity 196,608 — not 60K): 4×190K concurrent burst (190,031-token fresh-salt docs, 190,058 prompt tok each, max-new 8) **4/4 twice in the same server session (no restart)** + deep single session 190,059 prompt → 256 tok (TTFT 79.1 s, wall 85.8 s) + shallow 539 → 4 tok (TTFT 0.2 s); `registration: ready` + incarnation 1 at every snapshot (no re-registration, no code 8, zero 503s); pool while serving committed **27.191** / peak **27.191** / cached **1.471** GiB of the 28.0 limit after *both* bursts — peak reproduces the validated draft-0 capacity figure 27.16 GiB (772,560 resident tokens across 4×193,140) to within 0.03 GiB; active cached 1.471 GiB = the four live 190K row slabs, same class as 1.21–1.22 GiB at 60K, no tens-of-GiB draft retention, zero drift between bursts (burst-2 before-snapshot: idle trim had re-deactivated the 16.19 GiB weights → cached 17.471, `parameters.primary.active` false; after: active true, cached 1.471 — the idle reading is the row-0 weight cache, not retention); VRAM on card `0x[serial]` (rocm-smi GPU[1] by UUID) 26.79 → 27.17 GiB of 31.9 across the soak; journal since soak start 17:38:04Z: zero `GCVM` / fault / error / cannot / pool lines (no journal entries at all); `loom-serve-qwen35` + `[gpu-host]-gpu-api` active, untouched; raw evidence `loom-optimized:evidence/prod-soak-4x190k-20261202/` (mirrored on [gpu-host] `[user-home]/poolresid-20261202/prod-soak-20261202/`) |
| 14 | **2026-12-02 21:38** | `113c95b7adade76d…` 5,849,037 B — unchanged (config only) | `3a111c8a5efd8251…` (unchanged) | agent deck: `max_tokens` 32,768 -> **8192** and `admission_overtakes` 4 -> **0**, so `input + max_tokens <= 196,608` admits ~188K of agent history instead of ~164K; deck -> `deploy-inkling-4x192k-agent.json` (live copy sha `ab5de9d35b12f06e…`, repository copy `56b20a1a755aff4a…`, differing only in the `$HOME` expansion of `model.path`) | ceiling burst 4 x 188,000 input + 8,192 output: 4/4 served, one request generated the full 8,192 tokens, pool 30.68 GiB of 31.50, card peak 30.90 of 31.86 GiB, 5 admission waits, no terminal failure (`inkling:deploy/deploy-inkling-4x192k-agent.json`) | previous deck the host deck deploy-fp8-4x192k-d2-31gib.json (sha `7df541c779b6346d…`) + drop-in backup | yes: one 4-request burst at the compaction ceiling |
| 13 | **2026-12-02 18:05** | `113c95b7adade76d…` 5,849,037 B — unchanged (config only) | `3a111c8a5efd8251…` (unchanged) | pool `--memory_bytes` 28gib -> **32256mib** (31.50 GiB of the card's 31.86 GiB), `--parameter_idle_ms` 15000 -> **0** (documented default), deck -> host deck the host deck deploy-fp8-4x192k-d2-31gib.json (sha `7df541c779b6346d…`; installed outside the repositories; rows 4, context 196,608, `draft_depth 2`); new `loom-pool-guard.service` pins the primary plan, trims idle cache, and restarts on `registration: failed` | measured on the card: 4 x 193,001 concurrent admitted at **30.43 GiB** with drafting (28.19 GiB at `draft_depth 0`), 2 x 349,990 at 30.18 GiB; unpinned bursts failed 4/4 in the same shape, pinned passed 4/4 at 30.43 GiB; `inkling:docs/LOOM-SERVE-POOL-GUARD-2026-12-02.md` | `deploy-fp8-4x192k-big.draft2.json` (sha `061b6f95468ff5f2…`) + drop-in backup `c2-dropin-backup-1723.conf` | yes: 4x193,001 x2 bursts, 0 failures, registration ready |
| 10 | **2026-11-30 13:00** | `113c95b7adade76d…` 5,849,037 B — **unchanged** (drop-in + deploy-doc only) | `3a111c8a5efd8251…` (unchanged) | draft195b window SHIPPED C: drop-in `d000fe82…` → `a5ec832a0f11e1…`; deploy doc → `[user-home]/draft195/arm-docs/deploy-fp8-4x192k-big.draft2.json` sha `061b6f95468ff5f2…` (`draft_depth 2`, `continuation_epochs 1`, 2×196,608×64 shape) — dual-agent 196k speculative drafting live on the dev/test Inkling card; corrected dimensionless G5: C median ratio 1.4873 vs gate 1.0209 (B 1.3459 vs 1.0629, both PASS, higher median adopted per pre-registration); drafter preflight run per arm (G0 C: PASS, region-vs-binding) | `inkling:tools/c2/draft195b-20261130/RESULTS.md` (SHIPPED C; prior window `inkling:tools/c2/draft195-20261129/` REJECTED only by the dimensional G5 defect this window fixes) | `[user-home]/draft195/backup/10-variant.conf` (sha `d000fe82…`, sidecar `10-variant.conf.sha256`); rollback = `bash [user-home]/draft195/tools/serve-variant.sh restore --from [user-home]/draft195/backup/10-variant.conf` | **yes** — post-deploy 97.52 / 97.10 tok/s (floor 65.70 = 0.98·min(A)); final state independently re-verified after the run (unit active, idle/open, real completion 200, all five program shas at pins, qwen unit untouched) |
| 11 | **2026-11-30 ~07:50** | `113c95b7adade76d…` 5,849,037 B — **unchanged** (control + service only) | `3a111c8a5efd8251…` (unchanged) | 14-arg `@publish_epoch` (proposal-counts) fix: `control.loom` `fb363c74…` → `ebe653e0ea884177…`, `service.loom` `5dcd083b…` → `a390abcfc00a5cd0…` — the 13-arg legacy publisher made the engine read `proposal_count = UINT32_MAX` for every verified span → `proposal_counts_known=false` → permanent legacy topic v2 (schema 2, `draft_proposed_tokens` omitted) on every draft-enabled incarnation; program-side fix writes exact per-span counts (llm.loom DSpark drafter generates exactly `draft_depth` tokens per speculative span). Lint/compile-validated, live-smoke-validated on :8406 with draft_depth 1. Effect: G4 draft-acceptance measurable again — verified in window 10 (B 0.77–0.88, C 0.6364, all in pre-registered bands) | fix provenance README (concurrent agent): [gpu-host] `[user-home]/draft195-20261129-evidence/fix-proposal-counts/README.md` (archived from `[user-home]/draft195/fix-proposal-counts/`); root cause + verification in `inkling:tools/c2/draft195b-20261130/RESULTS.md` (deviation G4_METRICS_SCHEMA2) | in-place on the package, not in `[user-home]/deploy/`: `/opt/loom/Inkling-2-Mini-fp8kv/program/control.loom.bak-proposalcounts` (sha `fb363c74…`, 223,545 B) + `service.loom.bak-proposalcounts` (sha `5dcd083b…`, 26,042 B) — restore both + restart to revert | **yes** — the entire draft195b window ran on the fixed base (package-state watcher: 24 sha checks, zero drift); G4 acceptance measurable in-band on both draft arms |
| 0 | **2026-11-29 13:31** | `113c95b7adade76d…` 5,849,037 B — **unchanged** (drop-in + deploy-doc notes only) | `3a111c8a5efd8251…` (unchanged) | drop-in `--parameter_idle_ms=15000` added (the only release lever for a terminally failed registration: in the failed state `parameters.primary.committed` is 0 and 28.48 GiB sits in `retained.cached_bytes`, which `fits` never credits); **`--workspace_idle_ms` deliberately NOT set** — at 15 s it re-grows the 4.0-4.6 GiB workspace every round and makes 4×124k marginal (28.44 GiB committed of a 29 GiB limit, 3/4 sessions, then registration FAILED), with it removed the same round sits at 25.57 GiB of 28.00; `--memory_bytes` left at `28gib` (measured spare 2.43 GiB at 4×124k, 1.43 GiB at 4×190k — the limit was never the binding constraint); cost of the parameter trim, measured: the first request after ≥15 s idle pays a weight re-activation, **6.25 s** (2,000-token prompt) versus 0.18 s immediately after — `--parameter_idle_ms=600000` is the gentler setting but is **unverified**; deploy doc `definition.options.notes` records the measured budget arithmetic (doc `464e1a0d…` → `50b7453c…`) | `inkling:tools/c2/budget-20261129/NOTES.md` (3 consecutive 4×124k 4/4 + 4×190k 4/4 + the failing-config reproductions) | drop-in backup `inkling`-side and on [gpu-host] `[user-home]/budget/dropin-pre-20261129T123236Z.conf` (sha `04134311…`, sidecar); rollback = restore it + `daemon-reload` + restart | **yes** — three consecutive 4×124k rounds 124.24 / 124.80 / 130.62 tok/s, then 4×190,003 at 126.54; registration `ready` and `/v1/status` inspected between every round; completion 200 after |
| 1 | **2026-11-28 23:24** | `113c95b7adade76d…` 5,849,037 B — **unchanged** (deploy-doc only) | `3a111c8a5efd8251…` (unchanged) | deploy doc `/opt/loom/deploy-fp8-4x192k-big.json` `dbf2947d…` → `2521af2f…`: `definition.prefix_cache_capacity` 2 → 8 + `definition.options.notes` — long shared heads now retained in the prefix cache instead of evicted between requests (cap8-probe window: cap 2 PARTIAL 4,096/61,440 cached 6.6 %; cap 8 HEAD_RECOVERED 61,440/61,440, 0.19 s vs 15.8 s TTFT) | `inkling:tools/c2/cap8-deploy-20261128/RESULTS.md` (KEEP, pre-registered gate K1∧K2∧K2b∧K3); `inkling:tools/c2/cap8-probe-20261128/` (the A/B that motivated it) | `deploy-fp8-4x192k-big.json.pre-cap8.20261128T231921Z` (sha `dbf2947d…`, sidecar) | **yes** — two consecutive c4 124k×4 runs (124.78/124.31 tok/s, same PID), 0 trap-26 stall lines, page faults flat at 134, VRAM peak 28.05 GiB ≤ 32.6 GB card, K2 benefit 122,880 tok cached 38.75 s → 0.286 s TTFT, K2b churn repop+hit verified |
| 2 | **2026-11-28 12:47** | `113c95b7adade76d…` 5,849,037 B — **normquant** | `3a111c8a5efd8251…` (untouched) | 304 norm+quant pairs fused into `g_ink_rms_norm_q8` (−304 `g_quant_q8` launches; net −207 program lines); bit-exact by construction, G1-verified on card (0 differing bytes across 5,325,568 B captured); dispatch win median ratio 0.6577 on the N=256 pair chain (saving 381,800 ns ≤ 415,880 ns bound, 91.8%) | `inkling:tools/c2/normquant2-card-20261128/RESULTS.md` (WIN, card verdict); `inkling:tools/c2/normquant3-card-20261128/RESULTS.md` (fixed soak gate + DEPLOYED) | `llm.loom.pre-nq3.20261128T124711Z` (sha `9a074ca9…`, sidecar) | **yes** — new gate (4+4 interleaved, median of paired ratios): m = 1.004544 vs floor 0.9838 (IQR 2.00 % → MDE 1.62 %); G2a byte-identical cross-arm ×3 reps; sanity-32k 131.73; postsoak-1/2 134.84/129.20 (floor 121.999); page faults flat at 134; drop-in verified untouched |
| 3 | **2026-11-28 02:47** | `9a074ca9e0ae3b53…` 5,872,660 B — **SWA s32** | `3a111c8a5efd8251…` (untouched) | SWA partial-store repartition 128×8 → 32×32 (both SWA split kernels, sliding-conditional combine); q8 output bit-exact; byte set 22.3 → 17.7 MiB; verdict kernel ~5.7 % on card | `inkling:tools/c2/swas32-win-20261128/RESULTS.md` (WIN, DEPLOYED); `inkling:kernel-autotune/SWA-TWIN-1.6MS.md`; `inkling:tools/c2/ablation/swa_s32/NOTES.md` | `llm.loom.pre-swas32.20261128T024659Z` (sha `648c2f3c…`, sidecar) | **yes** — sanity-32k 131.41; postsoak-1/2 131.74/127.97 (floor 122.696); page faults flat at 104; drop-in verified untouched |
| 4 | **2026-11-27 20:28** | `648c2f3c0a88c693…` 5,872,150 B — **headp40v2** | `885e51c636ac…` → `3a111c8a5efd8251…` (16,165 B) | q8 → p40 (4-bit) head on the decode (`@llm_advance`) + verify (`@llm_verify`) paths; prepare root `@policy` retargeted to `head_weights.loom` | `inkling:kernel-autotune/RESULTS.md` §47 (lever GO); `inkling:tmp/reproduce/headp40v2/manifest.json`; **no "DEPLOY OK" section found in RESULTS.md — flagged** | `llm.loom.pre-headp40.20261127T202851Z` (sha `13762314…`) + `prepare.loom.pre-headp40.20261127T202851Z` (sha `885e51c6…`) | **not recorded** — production recorded healthy by the swas32 predeploy probe (2026-11-28 02:46 UTC) |
| 5 | **2026-11-27 03:51** | `13762314b8c0693d…` 5,872,118 B — **combl1 (T1)** | `885e51c636ac…` | T1 level-1 tiled combine (2-launch chain; 54.04 → 20.72 µs at s_eff=256, 29.80 → 13.48 at 128) | `inkling:kernel-autotune/RESULTS.md` §42 (DEPLOY OK + SOAK PASSED); `inkling:tools/c2/combl1-deploy-20261127/` | `llm.loom.pre-combl1.20261127T035125Z` (sha `9bcdfe18…`, sidecar) | **yes** — postsoak-1/2 131.34/129.48 (floor 99.96); post-t16 318.76; probes healthy; page faults flat |
| 6 | **2026-11-26 18:21** | `9bcdfe186111f89a…` 5,844,674 B — **fullc2304** | `885e51c636ac…` | conv-chain fusions: FULL c1024 tail 5→2 + c2304 tail 3→2 (−112 dispatches/decode step) | `inkling:kernel-autotune/RESULTS.md` §41 (DEPLOY OK + SOAK PASSED); `inkling:tools/c2/fullc2304-win-20261126/` | `llm.loom.pre-fullc2304.20261126T182143Z` (sha `472c4e01…`, sidecar) | **yes** — postsoak-1/2 104.96/102.16 (floor 98.98); post-t16 rc=0 |
| 7 | **2026-11-26 11:48** | `472c4e015ad0d6ef…` 5,812,454 B — **moe_pad** | `885e51c636ac…` | MoE dead-store guard: epilogue/store guarded by the kernels' existing per-wave live predicate (102.7 MB dead stores removed at t=64) | `lean-kernel:docs/15` (MoE padding stores killed); `inkling:tools/c2/moepad-win-20261127/`; **no deploy window record found — flagged** | `llm.loom.pre-moepad.20261126T114817Z` (sha `8d6a44e7…`, sidecar) | **not recorded** |
| 8 | **2026-11-26** (first deploy; re-deployed 09:04 after rollback; superseded 11:48) | `8d6a44e77e1c1f16…` 5,812,011 B — **bundle** | `885e51c636ac…` | five changes: SWA span+t1 z-extent, combine single-pass merge, SWA sconv 5→2, quant 32-lane grid, dead code (96 blocks + 19 defs); KL exactly 0.0 vs predecessor over 184,000 tokens | `lean-kernel:docs/15` (DEPLOYED 2026-11-26 + soak table); `inkling:kernel-autotune/RESULTS.md` §33-§34 | `llm.loom.pre-moepad.20261126T114817Z` and `llm.bundle.loom` (sha `8d6a44e7…`) | **yes** — two consecutive 4-session ~124k runs 101.94/101.30 tok/s |
| 9 | **by 2026-11-24** (earliest recorded; superseded 2026-11-26 09:04) | `3037bff8d13c88a2…` 6,054,850 B — **u4_guarded** | `885e51c636ac…` (in place from before 2026-11-27 20:28) | guarded U4 four-key unroll over C=256 (121.12 vs 96.97 tok/s guardoff control) | `lean-kernel:docs/15` (Q2, read 2026-11-24); local copy `inkling:tmp/reproduce/guarded.loom` | `llm.loom.pre-soak.20261126T090425Z` + `llm.loom.3037bff8.20261126T083403Z` (sha `3037bff8…`) | as rollback target (restored after the bundle degradation, verified hash + model list + completion) |

**Prepare history:** `885e51c636ac37ff…` (16,155 B) was in place from before 2026-11-27 20:28 UTC
until the headp40v2 deploy; `3a111c8a5efd8251…` (16,165 B) since. No prepare backup older than
`prepare.loom.pre-headp40.20261127T202851Z` exists in `[user-home]/deploy/`.

**Pre-ledger era (not rows):** earlier programs `d30ae3eba6cc…` (base), `8adfbef1a4a2…`
(host `llm.loom.bak-c256base`) and `llm.loom.bak-c256` predate the oldest rollback sidecar; see
`docs/15` for their provenance.

**Known untracked artefacts in the deployed package (recorded 2026-11-29, read-only):**
`/opt/loom/Inkling-2-Mini-fp8kv/` carries two `.bak-nqprobe` files at the package root (not in
`program/`): `llm_config.json.bak-nqprobe` (4,426 B, mtime Nov 28 00:53) and `model.json.bak-nqprobe`
(2,950 B, mtime Nov 28 00:54) — config backups taken during the normquant probe window. They were
examined during the crash-loop investigation and proven **not** to be the cause; they are inert (the
service loads `model.json` / `llm_config.json`, not the backups), but they are unaccounted-for
artefacts in a production package. **They are deliberately not deleted here** — removal is a separate
deliberate act with its own ledger row. Do not re-litigate them. The same root also carries the older
`.bak-tools` family (`llm_config.json.bak-tools`, 4,427 B, Nov 21; `program/control.loom.bak-tools`,
Nov 21) and the pre-ledger `llm.loom.bak-c256*` pair named above — same status: untracked, inert,
not deleted.

## Live serving configuration (machine-checked; see the `LEDGER-SERVING` anchor)

The deployment rows record **programs and deploy docs**. They do not record what the unit is *started from*, and that
gap is not theoretical: during 2026-11-29 the service was restarted twice with **different deploy docs** and no program
change at all — capacity 8 at 14:55:53, capacity 2 at 16:10:55 — so a hand-written row was stale within the hour.

The anchor below is the machine-readable record. `scripts/deploy-ledger-check.sh` compares it against the host on every
gate run (and skips loudly when [gpu-host] is unreachable):

    <!-- LEDGER-SERVING dropin=10-variant.conf model=[user-home]/draft195/arm-docs/deploy-inkling-4x192k-agent.json sha=ab5de9d35b12f06e55db515117e9be94a0a3677991d9d9b9ec20caef4efcdbed -->

| what | value at 2026-12-02 17:10 UTC |
|---|---|
| unit | `loom-serve-gfx12.service`, active |
| drop-in | `/etc/systemd/system/loom-serve-gfx12.service.d/10-variant.conf` (the only drop-in), sha `1f25787d9b2265…` |
| ExecStart | `--pool_backing=elastic --memory_bytes=28gib --parameter_idle_ms=15000 --listen=0.0.0.0:8402 --model=[user-home]/draft195/arm-docs/deploy-fp8-4x192k-big.draft0.json` |
| serving config | `[user-home]/draft195/arm-docs/deploy-fp8-4x192k-big.draft0.json`, sha256 `50b7453cb4e59af4…` — `draft_depth 0`, `continuation_epochs 1` (the verified DSpark pool-retention fix, row 12; drafter preflight PASS (advisory) against this config; rollback to draft2 = restore `10-variant.conf.pre-draft0.20261202T170954Z` + restart) |
| health | `/v1/status` idle/open/0 active; a chat completion returns 200 on model id `inkling-fp8-4x192k` (soak completions "42"/"Paris" post-deploy); qwen unit (GPU 0) active and untouched |

> **This block is a snapshot taken at 2026-12-02 17:10 UTC, when the service ran `draft_depth 0`.**
> The live [gpu-host] deck moved to `draft_depth 2` afterwards (row 13 above: 31.5 GiB pool, pool guard pinning
> weights). Read row 13 for the current setting; the draft history on both hosts is indexed in
> `loom-optimized:docs/DRAFTING-RECORD-20261206.md`.


**Production serving is on [gpu-host] (the R9700); the Strix Halo APU ([strix-host]) is the product target**
(operator 2026-12-06, `docs/46-PROGRAMME-DIRECTION.md` §1b — this supersedes the 2026-12-02 note at the
bottom, which is kept as the record of that decision, not the current policy). `loom-serve-gfx12`
([gpu-host], R9700) is production; the Inkling product-target service is `loom-serve-apu.service` on
[strix-host] (192.168.6.143, gfx1151, 4×192K pool64 shape, elastic 64 GiB pool) — the customer-facing
target, not a production service for now. The unit has no drop-in — it starts directly from its deck —
so it is recorded with its own machine anchor (the `LEDGER-SERVING` anchor above and the
`deploy-ledger-check.sh` serving section keep describing the [gpu-host] production service, which they can
reach):

    <!-- LEDGER-SERVING-APU unit=loom-serve-apu.service model=[user-home]/loom-decks/inkling-apu-pool64-d3-rebased.json sha=6db07d0a50da0eb11da776c9f9ff99548dd6e27363bd471e9895c1c4819bef07 program=c8ab834bde52a74fa30ee90ec4d8853adad66c04d46d9f026081bb10e9e8d6e3 -->

| what | value at 2026-12-08 13:12 UTC (row 18; row 17's serving state survives in the deployments table and in its `pre-armb` unit backups) |
|---|---|
| unit | `loom-serve-apu.service` on [strix-host], active (`MainPID 728808`, started 2026-12-08 08:12:04 EST, `NRestarts 0`); companion `loom-pool-guard-apu.service` active (`MainPID 728894`, `--model inkling-apu-pool64-d3-rebased`); both re-rendered from the deck by `serve_deck.sh`, their previous files are `deploy-backups/{loom-serve-apu,loom-pool-guard-apu}.service.pre-d3exhaustion.20261208T131204Z` (+ `shas.pre-d3exhaustion.20261208T131204Z`); row 17's pair `…pre-armb.20261207T105114Z` is still on the box |
| ExecStart | `--device=amdgpu://id/[serial]00000080ae8bb2b429a187f4?completion_spin_ns=4294967295 --model=[user-home]/loom-decks/inkling-apu-pool64-d3-rebased.json --pool_backing=elastic --parameter_idle_ms=0 --memory_bytes=64gib --listen=0.0.0.0:8402` |
| model doc | `[user-home]/loom-decks/inkling-apu-pool64-d3-rebased.json`, sha256 `6db07d0a50da0eb1…` — `name inkling-apu-pool64-d3-rebased`, `definition.draft_depth 3`, `prefix_cache_capacity` 16, everything else as the d0 deck. The previous live deck `[user-home]/loom-decks/inkling-apu-pool64.json` (sha `890fbb841b699166…`, `draft_depth 0`) is **untouched and is the deck rollback**; the earlier row-16 table cell printed `40c35808…471a`, which was stale — the file on disk hashes to `890fbb84…` |
| program | `c8ab834bde52a74f…` 8,017,381 B — **unchanged by this deploy** (deck only), re-read off `[user-home]/models/Inkling-attnv2-pool64/program/llm.loom` after the swap; `prepare.loom` `3450779e6f3517ed…` 19,508 B also re-read and matches row 17's pin; `compile` block 0 errors, a real `17 x 23 -> '391'` completion |
| pool | `--memory_bytes=64gib` elastic; at rest after the swap `committed 19.534561 / cached 0.013943 GiB` of the 64.0 limit, after the two soak rounds `committed 28.659561 / cached 3.14-3.32 GiB` (peak 28.659561, registered ceiling 48.0); vram sysfs 0.5194 / 1.0 GiB — the BAR aperture, not a pool proxy (docs/50 row 18); dmesg GPU events 0 → 0 |

Two standing notes:

1. **The drop-in is still named `10-variant.conf`** although its content is now the canonical deploy doc. The name is the
   one our own incident record associates with a leftover variant; renaming to `20-serving.conf` takes effect at the
   next `daemon-reload` and is **recommended, not performed** — production changes are not the agent's to make.
2. **A restart is a deployment event even when no byte of any program changes.** Any restart that swaps the deploy doc
   must refresh this anchor; the check fails loudly otherwise, which is the point.

## Updating the ledger (do this at every deployment, in the deploy report)

1. Install the program swap with the backup in `[user-home]/deploy/` (sha256 sidecar).
2. Before the swap: run the drafter preflight against the new program and the serving config —
   `python3 inkling:bin/drafter_preflight.py --storage <pkg>/program/storage.loom --program <new llm.loom> --config <deploy doc with draft_depth>`. It PARSSES the package (pool geometry from `storage.loom`, every `g_dsp_*` kernel body from `llm.loom`): with `draft_depth > 0` it REFUSES (named code, exit 1) if any drafter kernel addresses the target pool at a stride or element type that disagrees with the pool geometry; with `draft_depth 0` it passes with an advisory (drafting off, drafter path unvalidated — and it names the hazard if the drafter is mismatched). Record the verdict, advisory included, in the deploy report. `bin/serve-variant.sh` (variant arms) runs it automatically; direct program swaps must run it by hand.
3. Add a row above (newest first); move the previous live row's hash into its rollback column.
4. Update the `LEDGER-LIVE` anchor and, if `prepare.loom` changed, its hash and the prepare-history line.
5. Update `AGENTS.md` §2's current-hash rows (full hashes) and the `inkling/AGENTS.md` row.
6. Run `scripts/deploy-ledger-check.sh` and commit.

`docs/20-DEPLOYED-KERNEL-INDEX.md` ([gpu-host]) / `docs/51-DEPLOYED-KERNEL-INDEX-APU.md` (APU) — the
generated, line-number kernel index for the host the deployment landed on — must be regenerated
against the new program with `scripts/kernel-index.sh` when a deployment lands. One index per
host + program; never merge tables across hosts (2026-12-07: rows 15-17 left both indexes stale
because the rule named only the [gpu-host] doc; the APU gap is now closed by `docs/51`).

### 4× configuration budget (2026-11-29, measured — read this before tuning `--memory_bytes`)

Measured on the live service (`113c95b7…`, drop-in `28gib`, `--parameter_idle_ms=15000`), GiB = 2^30 B.
Every term is `/v1/status` unless marked.

| term | value |
|---|---|
| GPU 1 VRAM (our card, `0x[serial]`) | 34,208,743,424 B = **31.86 GiB** (`rocm-smi --showmeminfo vram --showuniqueid`) |
| co-tenant `loom-serve-qwen35` | **GPU 0** (`0x[serial]`), 29.75 GiB of *its own* card — a different physical GPU, so it does not constrain this pool |
| weights (`parameters.primary.committed`) | **16.19 GiB** |
| storage | **0.14 GiB** |
| workspace, four rows resident | **4.07 – 4.61 GiB** |
| row slabs, four 124k sessions | **4.63 GiB** (not `4 × 124,435 × 16,384 B`) |
| row slabs, four 190k sessions | **6.17 GiB** |
| incremental depth charge | **4,096 B/token** — `(26.57−25.57) GiB / (4 × 65,570 tokens)`; the widely-quoted 16,384 B/token is 4× the measured charge |
| committed after one 4×124k round | **25.57 GiB** (peak = 25.57 → **2.43 GiB spare** at 28) |
| committed after one 4×190k round | **26.57 GiB** (peak = 26.57 → **1.43 GiB spare**; VRAM in use 26.70 GiB of 31.86) |

**Largest honest four-session shape:** verified 4 × 190,003 tokens (4/4, 126.54 tok/s). For the
1.5 GiB-spare target the ceiling is ~**4 × 185,000** tokens; the doc's declared `context_capacity`
196,608 leaves ~1.0 GiB and is therefore the marginal edge, not a comfortable one. The binding
constraint is the pool charge after four deep rows (weights 16.19 + workspace 4.1-4.6 + row slabs
4.6-6.2), not the declared context ceiling — 4 × 196,608 needs ~27.0 GiB committed, which fits
28 GiB with ~1 GiB to spare but not with 1.5.

**`--parameter_idle_ms=15000` is the recovery lever, and it has a measured cost:** after ≥15 s quiet the unpinned weight slabs are released (`parameters.primary.committed` 0.00, `retained.cached_bytes` ~16.7) and the next request pays a re-activation — **6.25 s** for a 2,000-token prompt, against 0.18 s for the same request immediately after. Inside a deep round this is noise (TTFT 88-172 s); for interactive use it is a real regression. `--parameter_idle_ms=600000` would keep normal traffic warm and still recover a failed registration automatically after ten quiet minutes, but it is **unverified** — it needs the same three-consecutive-4×124k soak before anyone adopts it.

**Do not add `--workspace_idle_ms` short.** It releases the workspace after the idle window, so the
next deep round re-grows it while allocating rows: committed after the round rises 25.57 → 28.44 GiB
at a 29 GiB limit, the fourth session is refused (measured 3/4 twice, 4/4 once at 15 s; 4/4 then
3/4 at 600000), and the refusal terminally fails the registration
(`tools/c2/engine-probes/resid-20261129/SDK-BUG-REPORT.md`, D1-D3). A drop-in that is edited but not
`daemon-reload`ed + restarted is not a configuration — the file carried `--workspace_idle_ms=15000`
from 04:45 UTC while the process (04:34 UTC) ran without it.

### 2026-11-29 — capacity revert and an open residency regression

`prefix_cache_capacity` was reverted 8 → 2 in the deploy doc: with the idle `loom-serve-qwen35` co-tenant resident,
the Inkling service could not become resident at capacity 8 and returned `503 model residency is waiting for capacity`
for every request, including 4k. Reverted, verified (doc parses, capacity 2, service active, completion 200). The
cap8 benefit (0.19 s TTFT on a shared 122,880-token head) is real but it does not fit alongside the co-tenant; the
trade is recorded here rather than silently applied.

Underneath that, a second and independent failure showed up and is **open**: after a few aborted deep runs the pool's
`retained.cached_bytes` fills toward its `limit_bytes` (28 GiB, observed 22 GiB) and new model residency then waits
forever, returning 503 for every request until a restart clears it. Evidence at 2026-11-29 03:30 UTC:
`retained {limit_bytes: 30,064,771,072, committed: 28,655,484,928, cached: 23,615,344,640}`, residency wanting the
8.65 GiB arena, all requests 503, single 124k request succeeded right after a restart and 4x124k failed. Measured
concurrently 4x21.6k = 149.64 tok/s and 4x40.6k = 122.46 tok/s; 4x124k measured 134.84/129.20 earlier the same day.

Two distinct defects belong to the SDK, not to us: **aborted requests leak pool rows** (a client timeout or a service
restart mid-flight leaves the row resident), and **the retained pool does not give back enough to satisfy a new
residency** once it has filled. Neither is fixed; both are recorded so the next window starts from them instead of
rediscovering them.

## 2026-12-02 — Inkling serving on the R9700 is development, not production

> **Superseded 2026-12-06 (operator):** Inkling on [gpu-host] is **production for now**, and it assists the
> Strix Halo work, which is the customer-facing target (`docs/46-PROGRAMME-DIRECTION.md` §1b). This row
> is kept as the record of the 2026-12-02 decision, not as the current policy; `AGENTS.md` §1 stands.

Operator decision, recorded because the records above describe these pins as the live production
deployment:

- `loom-serve-gfx12` (`inkling-fp8-4x192k`, program `113c95b7…`) is **no longer a production service**.
  The pins in `LEDGER-LIVE` / `LEDGER-SERVING` remain accurate as artifacts — they describe what that
  service runs — but nothing should depend on its availability.
- It may be used freely for development and agent work, which also removes the contention constraint
  that previously made it unsuitable as a routine subagent model.

Observed failure mode, same day: after an agent session used the service, a re-registration failed with
`code 8, physical pool cannot back model parameters` and `/v1/models` reported `registration: failed`
with the service still `active`. This is the known elastic-pool residency defect (retained cache,
transient rejection escalated to terminal), not a configuration error: the drop-in and deploy doc were
unchanged, and `systemctl restart loom-serve-gfx12` restored `registration: ready` in about 45 s. Expect
it to recur; recovery is the restart, and the pool is not self-healing.

Verified after recovery: `registration: ready`, `incarnation: 1`, context 196,608, a chat completion
returning content at ~103 tok/s, VRAM 0.57 GiB idle, no errors in the unit log.
