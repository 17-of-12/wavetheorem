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
<!-- LEDGER-LIVE program=534f6e7353c0544fc96d3b1200fc232909f9dd7820dfca15aacb51800d251bbb prepare=3a111c8a5efd8251e3546dd8dddf53d927873cef95058952f89bd7c6502e4d54 -->
```

**Correction 2026-12-13 (read back from the host):** the ground-truth paragraphs below still describe
the 2026-11-28 configuration — `deploy-fp8-4x192k-big.json` and `--memory_bytes=28gib`. Both were
superseded by rows 13-14: the live deck is
`[user-home]/draft195/arm-docs/deploy-inkling-4x192k-agent.json` (sha `ab5de9d35b12f06e…`,
`draft_depth 2`, `max_tokens 8192`, `admission_overtakes 0`) and the pool is
`--memory_bytes=32256mib`. *(Deck half superseded again by row 21, 2026-12-16: same path, sha
`7581042b…`, `draft_depth 0` — see the `LEDGER-SERVING` anchor.)* **Checked again 2026-12-17 by
lane W31-B (`ssh [user]@[ip] systemctl show loom-serve-gfx12`): `ExecMainPID=2845150`,
`ActiveEnterTimestamp=2026-12-17 01:04:35 EST` — `ExecMainPID` is not a ledger value, it changes on
every restart, which is why `2024147` above is now historical; the check that now watches this class
is `loom-optimized:tools/c2/refbase-20261215/w31b-docpins/check_doc_pins.py`, wired into
`scripts/cpu-only-check.sh.** Verified 2026-12-13: `ExecMainPID=2024147` started 06:25:21 EST, live
cmdline and deck sha as above, `loom-pool-guard.service` active. The same read-back found **no
`--parameter_idle_ms` on the live cmdline** (default 0, "disables automatic deactivation"), which
contradicts the ExecStart line at §391 and the drop-in notes below; the trade is measured in this file
(15,000 ms costs 6.25 s re-activation after 15 s idle; 0 ms keeps interactive warm and forfeits the
idle-release recovery path). Also found: the live deck's `prefix_cache_capacity` is **2**, while that
deck's own `options.notes` argue for 8 — the cap8 deployment of row 1 is therefore not in effect. Both
are open config questions, not settled states. The program and prepare hashes are
unchanged, so the `LEDGER-LIVE` anchor above still passes — which is exactly why the stale prose never
failed a check.

**Correction 2026-12-16 (read back from the host):** the GPU 0 co-tenant `loom-serve-qwen35` (`:8081`) is
**inactive (dead) and disabled** — `systemctl is-active` → `inactive`, `is-enabled` → `disabled`, last stopped
cleanly at 2026-12-04 07:31:44 ("Consumed 54min 12.474s CPU time over 5d 9h 16min 41.946s", 17.9G memory peak).
`[gpu-host]-gpu-api` (`:5000`) is active and enabled. Prose below that calls the qwen unit resident (the 2026-12-02
service-snapshot `health` row, the 2026-11-29 sizing table) describes the state at the snapshot date; those rows
are now annotated in place. GPU 0 is not ours: we record its state, we do not restart it.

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
| 25 | **2026-12-18 10:27** ([strix-host] APU) | `5ade575ff7f7adbe…` 8,073,742 B -> **`7f5aefe6f9d12452…` 8,077,502 B** (full sha `7f5aefe6f9d12452a7ee3ad2cf6f07650485a17487f8ae56edf5d7eb7f3a1dbe`, re-read off `[user-home]/models/Inkling-attnv2-pool64/program/llm.loom` after swap) | `3450779e6f3517ed…` 19,508 B — unchanged (re-read after swap) | **scale_out int8 KV promoted to production** — q1/q2/q4 block scales pushed out of the vector dequant (int8 codes straight to f32; scalar f32 scale applied after the dot for K and folded into p for V), generated from the deployed `5ade575f…` by `loom-optimized:tools/c2/kvint8-apu-port-20261217/gen_kvint8_apu.py --opt-variant all_scaleout` + `loom-optimized:tools/c2/kvint8-apu-port-20261217/kvint8_scaleout.py`; storage `8d386b65…` 15,359 B unchanged; compile 13/13 gfx1151, protected roots HSACO-identical, q1 LDS 4352 B, q1 VGPR 88/rounded96 occ100 tier16 spill0, q2 120/occ75, q4 168/occ56/tier9 (up from 50/tier8); q1 emulator wave instructions 2,788,584 -> 2,656,560 (-4.73%); L1 q1 oracle compare PASS (pm 1.75e-8, pl 4.52e-6, po 1.67e-7; not bit-identical by construction: f16 rounding moved to f32 after dot, slightly more accurate). **The deck is unchanged** (`[user-home]/loom-decks/inkling-apu-pool64-d3-rebased.json` `6db07d0a…`, rows4/ctx196608/d3/prefix16/64gib). Deploy via `loom-optimized:tools/c2/kvint8-apu-port-20261217/work/deploy/deploy_int8so.sh` (preflight, backup `[user-home]/deploy-backups/int8so-20261218T102653Z`, `.new`+`mv`, `serve_deck.sh` restart/verify, EXIT-trap rollback; registration ready 15.1 s, commands 289 kernels 4642 errors 0, probe 17x23 -> 391, dmesg amdgpu-fault 15 -> 15). Window evidence: `loom-optimized:tools/c2/kvint8-apu-port-20261217/work/window2/RESULTS.md` + `loom-optimized:tools/c2/kvint8-apu-port-20261217/records/GATE-int8so-20261218.txt` — S1 16 adjacent pairs, single-row 127K/256tok, **VERDICT CONFIRMED**: A median 23.369 ms/tok -> B 21.482 ms/tok, **gain +8.032%**, 16/16 positive, p=1.5e-05, bar 1%; G1/G2/G4 PASS (G3 PASS by telemetry absence, row 444); restore PASS (production A 5ade575f after pairs). Amendments recorded in window2 plan: run.sh missing `--series S1`; transient ssh reset aborted pair 8 before B (orphan A archived/removed, resumed 8..16). **GATE HONESTY:** claim class `tested` (compile matrix, q1 L1 emulator oracle, service probes, throughput window, 4x192K soak); no formal docs/23 L2 equivalence suite was rerun for this arithmetic refinement; int8 KV L2 evidence remains row 24's scope, not an equivalence proof. **Not promoted:** p1 q1 pdepth=1 `71703037…` (window3 `kvint8p1-20261218` NULL: 21.381 vs 21.375 ms/tok, +0.047%, p=0.40181, 16 pairs; `loom-optimized:tools/c2/kvint8-apu-port-20261217/work/window3/RESULTS.md`) and opt5 nc `bc158bb3…` (window4 short-K10 NULL: 12.525 vs 12.476 ms/tok, +0.064%, p=0.227249, 16 pairs; `loom-optimized:tools/c2/kvint8-apu-port-20261217/work/window4/RESULTS.md`; q1 L1 PASS bit-identical, q1 wave instructions 2,656,560->2,123,744 -20.06%, but 2 extra barriers/NEAR iteration absorb the saving on card). Order counterbalance `loom-optimized:tools/c2/kvint8-apu-port-20261217/work/window_rev/RESULTS.md` (8/8 reversed-order pairs A=7f5aefe6 faster than B=5ade575f, median B/A 1.08811, p=0.003906; window2 ratio 1.08784) confirms +8.032% is program-attributable, not serve order. Production stays 7f5aefe6. | **window:** `loom-optimized:tools/c2/kvint8-apu-port-20261217/work/window2/` (`plan.json`, `records/`, `RESULTS.md`, `REPORT.md`, `probe-B.log`); compile/L1/emulator evidence `loom-optimized:tools/c2/kvint8-apu-port-20261217/work/opt2/REPORT.md`, `loom-optimized:tools/c2/kvint8-apu-port-20261217/work/opt2/records/l1-scaleout.json`, `loom-optimized:tools/c2/kvint8-apu-port-20261217/records/l1-patch.json`; deploy log `loom-optimized:tools/c2/kvint8-apu-port-20261217/work/deploy/deploy-int8so.log`; generation `loom-optimized:tools/c2/kvint8-apu-port-20261217/out/llm.int8so.loom` (sha 7f5aefe6…) reproducible from `gen_kvint8_apu.py --opt-variant all_scaleout` | [strix-host]: `[user-home]/deploy-backups/int8so-20261218T102653Z/` (`llm.loom` = `5ade575f…` 8,073,742 B, `storage.loom` = `8d386b65…` 15,359 B, `SHA256SUMS`, `serve.log`); rollback = restore `llm.loom` from that backup through `.new`+`mv` and restart via `serve_deck.sh` `[user-home]/loom-decks/inkling-apu-pool64-d3-rebased.json inkling-apu-pool64-d3-rebased 64gib rollback-int8so`; verify sha + ready + 17x23 -> 391 | **yes** — trap-23 two consecutive 4x192K rounds on 7f5aefe6 (`max_tokens 256`, 4/4 sessions each, `loom-optimized:tools/c2/kvint8-apu-port-20261217/records/soak-int8so-20261218.json`): **decode medians 117.571 / 117.605 ms/tok** (round 1 committed 43,590,762,496 B / cached 6,934,528 B; round 2 committed 61,240,393,728 B / cached 54,878,208 B of 68,719,476,736 B; vs row24 121.249/120.184 ms/tok -> -3.03%/-2.15%; vs S52 fp8 reference 141.552 -> ~17% faster at 4x192K); each round 4/4 sessions ok, MainPID 480708 unchanged, completion 17x23 -> 391, both units active, dmesg faults 15->15; post-soak read-back llm 7f5aefe6/storage 8d386b65/units active |
| 24 | **2026-12-18 08:11** ([strix-host] APU) | `bad809057596ff90…` 8,018,501 B -> **`5ade575ff7f7adbe…` 8,073,742 B** (re-read off `[user-home]/models/Inkling-attnv2-pool64/program/llm.loom` after swap: `5ade575ff7f7adbe235d2c7d117479f1b0f9f295d4a8247488b2a4ca27045a59`) | `3450779e6f3517ed…` 19,508 B — unchanged (re-read after swap; matches row 17/19) | **int8 KV promoted to the service of record** — K and V int8 with per-32 f16 block scales in a side arena at `pool*16384` (storage `5133094f…` 12,753 B -> **`8d386b65…` 15,359 B**, re-read: `8d386b65e7f3d79ace45c4b8fa3550c5db02989283d219f1ecd32075781d96ce`; code stride 1024 B/pos and 16-row page geometry unchanged; geometry record declares the side region; no new allocation id), generated from live `bad80905…` by `loom-optimized:tools/c2/kvint8-apu-port-20261217/gen_kvint8_apu.py` + `loom-optimized:tools/c2/kvint8-apu-port-20261217/kvint8_opt.py` (q1/q2/q4 optimization `all`: q1 VGPR 92/occ 100/tier16, q2 120/occ75, q4 172/occ50; compile 13/13 gfx1151, protected roots HSACO-identical, pairing PASS 156 sites). **The deck is unchanged** (`[user-home]/loom-decks/inkling-apu-pool64-d3-rebased.json` `6db07d0a…`, rows4/ctx196608/d3/prefix16/64gib). Deploy via `loom-optimized:tools/c2/kvint8-apu-port-20261217/work/deploy/deploy_int8.sh` (preflight, backup to `[user-home]/deploy-backups/kvint8-20261218T081103Z`, `.new`+`mv`, `serve_deck.sh` restart/verify, EXIT-trap rollback, dmesg fault count 15->15). L1 proof: writers `g_ink_kv_prep_store` (3 fixtures: 147,456 codes / 9,216 scales, 0 unexpected bytes) and `g_ink_sconv1_dyn_kv_prep_store` (5 runs incl. in-place/at_fork/cross-page, clamp+subnormal, negative controls) byte-exact on gfx1151 emulator (the l1-writer records under `loom-optimized:tools/c2/kvint8-apu-port-20261217/records/` (l1-writer-A/B/C.json, l1-writer-w1-int8.json)); readers `g_ink_attn_split` and `g_ink_attn_split_span_q1` match independent f64 oracles (`loom-optimized:tools/c2/kvint8-apu-port-20261217/records/l1-reader-int8.json`). **GATE HONESTY:** no formal docs/23 L1/L2 equivalence ladder or L2 content-equivalence suite was run for this program; claim class `tested` (write/read L1 emulator + service probes + needle + quality probes + throughput/soak), **not** an equivalence proof. Quality probes on arm B: 17x23 -> 391, hello, 12K smoke (reasoning output), 127K needle `GOLDEN-HERON-4471` found in reasoning at max_tokens 512; a 32K 3-rep greedy repetition gave distinct 1 on fresh service and distinct 2-3 in later repeated/cached runs (documented APU multi-epoch nondeterminism class, `loom-optimized:tools/c2/apu-determinism-defect-20261206/FINDINGS.md`; recorded for follow-up, not claimed clean). Drafter preflight on the deployed pair: `REFUSED [DRAFTER_BINDING_UNDETERMINED]` at draft_depth 3 — the same verdict row 19 recorded for `bad80905…`, no drafter regression | **window:** `loom-optimized:tools/c2/kvint8-apu-port-20261217/work/window/RESULTS.md` + `loom-optimized:tools/c2/kvint8-apu-port-20261217/work/window/records/GATE-int8-20261218.txt` — S1 16 adjacent pairs single-row 127K/256tok, **VERDICT CONFIRMED**: A median 25.465 ms/tok -> B 23.398 ms/tok, **gain +8.084%**, 16/16 positive, p=1.5e-05; G1/G2/G4 PASS, restore-check PASS. **quality evidence:** `loom-optimized:tools/c2/kvint8-apu-port-20261217/work/window/records/quality-20261218-int8.json` + `RESULTS.md`; deploy record `loom-optimized:tools/c2/kvint8-apu-port-20261217/records/deploy-int8-20261218.json`; L1/G6 records under `loom-optimized:tools/c2/kvint8-apu-port-20261217/records/` (l1-writer-A/B/C.json, l1-writer-w1-int8.json, l1-reader-int8.json, g6-instruction-mix.json) | [strix-host]: `[user-home]/deploy-backups/kvint8-20261218T081103Z/` (`llm.loom` = `bad80905…` 8,018,501 B, `storage.loom` = `5133094f…` 12,753 B, `SHA256SUMS`, `serve.log`); rollback = restore the two files from that backup through `.new`+`mv`, restart `loom-serve-apu` (e.g. `cd [user-home]/int8-smoke && PROBE_TIMEOUT=180 bash ./serve_deck.sh [user-home]/loom-decks/inkling-apu-pool64-d3-rebased.json inkling-apu-pool64-d3-rebased 64gib rollback-kvint8`), verify both shas + ready + `17 x 23 -> 391`; the row-19 rollback `llm.loom.pre-s52deploy-20261213…` and row-17 package snapshot remain | **yes** — trap 23, two consecutive 4x192K rounds (`max_tokens 256`, distinct front salts, 4/4 sessions each, `[user-home]/kvint8-deploy-soak.json` / `loom-optimized:tools/c2/kvint8-apu-port-20261217/records/soak-int8-20261218.json`): **decode medians 121.249 / 120.184 ms/tok** (vs S52 fp8 arm-B reference 141.552 ms/tok -> **~14.7% faster** at 4x192K); after each round `/v1/models` lists `inkling-apu-pool64-d3-rebased`, completion `17 x 23 -> 391`, registration ready, compile errors 0, both units active, **MainPID 395498 unchanged across both rounds**, dmesg amdgpu-fault count 15 -> 15 (delta 0 both rounds), pool committed 43,456,544,768 -> 61,240,393,728 B against 64 GiB (68,719,476,736 B) limit, cached ~0.05 GiB |
| 23 | **2026-12-17** (adjudicated on [emulator-host]; **no card window and no service contact by this row** — the evidence window W24-A ran and restored production on [gpu-host] GPU 1 at 2026-12-17 00:41:32Z–01:04:03Z) — **no deployment; the fp8-KV L2 quality closure (docs/23 L2 rung, corpus scale)** | `534f6e7353c0544fc96d…` — **unchanged** (no [gpu-host] contact by this row; last verified by W24-A's restore phases + independent [emulator-host] read-back 2026-12-17 01:04:03Z, 6/6 pins == production; full sha = the anchor above) | `3a111c8a5efd8251…` — **unchanged** (same read-backs) | **closes the corpus-scale half of row 20's GATE HONESTY deviation by reference** (row 22 closed the depth-102 n=1 smoke-check half; see the dated notes below). W24-A multi-position window (TS 20261217T004104Z, [gpu-host] GPU 1, window M COMPLETE): KL(B fp8 e4m3 global KV `534f6e73`+`d2edf75` ‖ C f16 twin `a9a9bd03`+`d2edf75`), full vocab, position-aligned, corpus 184k ids / entropy corpus 030644e7, 360 positions {512·k: k=1..359} ∪ {183999}: mean **0.0028232768** vs November band 0.0028036 (**+0.70 %**); top-1 **359/360 = 99.722 %** (divergent position 29696, 1/360); bootstrap 95 % CI **[0.0019535, 0.0038257]** (10 000 resamples, seed 20261217) contains the band value and the 0.00304 continuity threshold; p50 5.94e-5 (−0.5 %), p95 0.01344 (−5.8 %), p99 0.04182 (+1.2 %), max 0.08638 (+6.2 % vs Nov max 0.08133), reverse mean 0.003062 (+0.6 %); non-finite 0/72,023,040 per arm — **the November band is reproduced at every statistic**. **Both adjudications recorded, the original preserved:** (1) under the pre-registered W22-D PLAN §6.3 rule (frozen 2026-12-17 before any card contact, sha `9c59e708…`) verdict **FAIL_AS_WRITTEN** — mean > 0.0028036 (+0.70 %) and max > 10×mean; rule defect: the max clause is self-contradictory, the reference band itself violates it (0.081331 = 29.0× its own mean 0.0028036), and the mean clause is a point cap on a noisy statistic. (2) rule v2 pre-registered 2026-12-17 (band-relative: C1 mean ≤ 0.00304 — the PLAN's own continuity threshold; C2 top-1 ≥ 99.000 %; C3 no non-finite; C4 max ≤ 1.25 × band_max = 0.10166375; corpus-scale band-reproduction adjudications only) — re-adjudication of the **same committed records** under v2 → **PASS** (C1 7.1 % below cap; C2 +0.722 pp; C3 0; C4 15.0 % below cap). Amendment: `loom-optimized:tools/c2/refbase-20261215/w26c-consolidation/L2-RULE-V2-AMENDMENT.md`. W24-A's verdict record had written "no row added … row 23 remains the next unassigned number" per the W21-A FAIL→no-row precedent; this row supersedes that note on the master-architect's 2026-12-17 consolidation directive. Also in the window: span_l1 inert on the December stack (M2: D1 == B1 byte-identical, row sha `588ca82f…`); W21-A's n=1 FAIL value 0.004956 shown to be an n=1/scope artefact (86.7th percentile of the corpus distribution); window O (November-generation arm programs vs December support) **not executable** — terminal registration rejection, code 3 (`output.weight` policy), O1–O5 not computable, recorded. Claim class **`tested`**; **scope**: corpus 184k / entropy corpus 030644e7 / December stack (production `534f6e73`+`d2edf75` vs twin `a9a9bd03`+`d2edf75`) / one window per arm / depth-102 reproduction + corpus distribution + arm-D inertness probe; **not an L2 content-level equivalence proof**. Production fp8 e4m3 global KV is adequately evidenced for the tested regime; the f16 SWA ring is architecturally untouched — reader-side assertion recorded, not asserted: 25/25 `@g_kv_offset8` sites in the 13 fp8 global-visit defs, 0 sites and 0 f8E4M3 references in the 16 SWA/drafter defs, ring typed `1040x8x32x4xf16`, decode n_keys assumes 1024/1028 ≤ the 1040-slot ring (`loom-optimized:tools/c2/refbase-20261215/w26c-consolidation/records/w26c-swa-f16-ring-assertion-20261217.json`, sha `3a9be3a5…`, static, program `534f6e73…` only). **Stop: do not re-measure fp8 quality on this stack** (master-architect verdict 2026-12-17); a future program swap re-opens the question under a fresh pre-registration | `loom-optimized:tools/c2/refbase-20261215/w24a-fp8-multipos/` — `loom-optimized:tools/c2/refbase-20261215/w24a-fp8-multipos/records/w24a-kl-verdict-20261217.json` (sha `ba214457…`), `records/m1-distribution-full.txt` (sha `fcf4b96a…`), `records/old-band-rescore.txt` (sha `0b6d5116…`), `records/kl-stats-M1-B-vs-C-corpus.txt` (sha `4ae32425…`), `records/row-sha-gates.txt` (sha `d58e31fe…`), `…/REPORT.md`; pre-registration `loom-optimized:tools/c2/refbase-20261215/w22d-kl-followup/PLAN.md` (sha `9c59e708…`); re-adjudication `loom-optimized:tools/c2/refbase-20261215/w26c-consolidation/{L2-RULE-V2-AMENDMENT.md, bin/readjudicate.py, records/w26c-readjudication-20261217.json (sha 26c49e84…), records/w26c-swa-f16-ring-assertion-20261217.json (sha 3a9be3a5…), bin/check_swa_f16.py, REPORT.md}` | N/A — no deployment, no program change, no [gpu-host] contact by this row; the evidence window restored production from its own preflight backups and was re-verified (restore VERIFIED 2026-12-17 01:04:03Z after manual drop-in removal + unit restart — W24-A record deviation D8; the driver's `restore()` used `systemctl start`, a no-op on an active unit; the window's own stop-reason applied) | N/A — not a deployment; the evidence window is the verification (all six §6.1 gates PASS per the W24-A verdict record: reproduction, depth-102 floor, corpus floor, arm-D floor, probe, restore) |
| 22 | **2026-12-16 19:54–19:58** ([gpu-host] R9700, GPU 1) — **no deployment; the docs/23 L2 closure window** | `534f6e7353c0544fc96d…` — **unchanged** (read back before the window and at the independent post-window read-back from [emulator-host]; full sha `534f6e7353c0544fc96d3b1200fc232909f9dd7820dfca15aacb51800d251bbb`) | `3a111c8a5efd8251…` — **unchanged** (same two read-backs) | **closes row 20's named deviation — "NOT run: the formal docs/23 L1/L2 ladder; the L2 KL capture was NOT run for this candidate"** — two-arm KL capture (docs/23 L2 rung) of the deployed pair: arm A = `113c95b7adade76d…` (the previous deployed program, [gpu-host] backup `llm.loom.pre-w10acombined.20261215T204719Z`), arm B = `534f6e73…` (this candidate), both as `kl-patch-seq.py` d2edf75 capture packages (patcher sha `2a7fba05…`; all 16 anchors hit exactly once on BOTH programs; capture kernel `g_logits_capture` root-compiles from both arms to hsaco `21fb8573…`, = the kernel W15-A served; capture-pkg llm shas A `8a0dc174…`, B `9e5c760f…`; five support files byte-identical between arms: storage `5ca4b9c6…`, prepare `aa8d5185…`, control `3d9ac16a…`, service `b1c75c8e…`, model.json `ea19784b…`), served as `loom-serve-gfx12` :8402 under sequence deck `loom-optimized:tools/c2/refbase-20261215/w18d-kl-twoarm/bin/deploy-w18d-kl.json` sha `5a2d7b11…` (id `w18d-kl-seq`, rows 4, ctx 8192 — a sequence deck has **no `draft_depth` key**, drafting cannot interfere); teacher-forced depth-102 plain_qa pinned prompt `loom-optimized:tools/c2/refbase-20261215/w15a-gates-window/bin/l2-ids-103.json` sha `b43011dc…` (103 ids), chunk 102 → **one row at position 102** per capture; reps A×1 + B×2 (cold restart each). **Verdict per the pre-registered rule (`loom-optimized:tools/c2/refbase-20261215/w18d-kl-twoarm/PLAN.md` §5, frozen 2026-12-16/17 before this window ran): C1 floor PASS** — B1/B2 byte-identical rows, KL 0.000000 — **then PASS**: full-vocab KL mean **0.000000** (p95 = max = 0.000000; trunc-KL 0.000000), top-1 agreement **100.000 %**, and the strong form `row_sha(A) == row_sha(B)`: identical 800,256 B rows, sha `588ca82f5cd7a9e5a47bd71b07fe570f0d16b0301d72b6ad23e6f9fdb2eaa858` on all three reps; arm A's row is also byte-identical to W15-A's 3-rep A-vs-A floor row (same sha). Probes on both arms: 800,256 B rows, pad sentinel `0x80644000` ×6, body NaN 0 / inf 0 / finite 200058/200058. Claim class **`tested`**; **scope n = 1 position, depth 102, plain_qa, one window** — this closes the deviation only at that scope and is not a distribution-level claim at other depths (docs/23's own n-precedent applies a fortiori, PLAN §5.5). L1 rung: satisfied at the rungs this program family has — compile-identity (untouched kernels byte-identical hsaco from both source programs; the one new fused kernel proved_symbolic at declared tolerance 0, W4-B EQUIV.md) + W8-A §4 / W9-A short-context byte-exact content gates at t=1/2/4 + the W18-D compile receipts (`w18d-kl-twoarm/evidence/compile-arms-20261217.log`); **not run** (unchanged): the W4-B §4 executed buffer oracle — optional hardening, not a blocker. Production restored inside the window and re-verified by independent read-back from [emulator-host]: all six package pins, live deck `7581042b…` (draft0), drop-ins `7c5804bf…` + `4aa49897…` (dir contents exact), unit active (MainPID 2694861 → 2703292, NRestarts 0), `/v1/models` = `inkling-4x192k-agent` registration ready, needle `17 x 23` → `391` (finish stop, cold), GPU-1 page faults 85 → 85 (delta 0), `loom-serve-qwen35` untouched (inactive/disabled). Two W18-D driver defects found and fixed, both recorded in the lane's verdict record: (1) RUN-SHEET §2 staged the capture packages' support files from `tmp/w15a/pkg-base`, which carries the PRODUCTION pre-patch pins, against the driver's POST-patch support pins — fixed at staging by staging from the built capture packages `tmp/w18d-20261217/pkg-kl-{A,B}` (12 files hashed, all match); (2) `loom-optimized:tools/c2/refbase-20261215/w18d-kl-twoarm/bin/window_w18d.sh`'s service.loom support pin was one character off (`…66c74…`; the actual capture-package file, the W18-D evidence log, and the support file W15-A served all read `…66c75…`) — the driver **failed closed** on the first arm-a attempt before any serve (production package mixed for ~2.5 min, then the fixed run reinstalled idempotently); the as-run copy was corrected with byte-level evidence (sha `f3c18603…` → `3f284b65…`, fix script refuses unless the wrong token occurs exactly once); a byte-level audit of all 18 driver pins found this to be the only mismatch. Card occupancy ≈ 3.2 min of the ≤ 90 min budget | `loom-optimized:tools/c2/refbase-20261215/w19a-kl-window/` — `records/{w19a-kl-verdict-20261216.json, kl-stats-A-vs-B.txt, kl-stats-B-vs-B-floor.txt, kl-rep-shas-[emulator-host].txt, preflight-[emulator-host]-20261216.json}`, `evidence/[gpu-host]-work/{log/driver.log, records/preflight.json, records/restore-completion.json, kl-probe-A.log, kl-probe-B.log, kl-A1.log, kl-B1.log, kl-B2.log}`, `work/kl/{A1,B1,B2}.{bin,meta.json,npz}`; pre-registration `loom-optimized:tools/c2/refbase-20261215/w18d-kl-twoarm/{PLAN.md,RUN-SHEET.md}` + `evidence/{build-arms,compile-arms}-20261217.log` + `loom-optimized:tools/c2/refbase-20261215/w18d-kl-twoarm/records/w18d-inputs-20261217.json`; W15-A floor `loom-optimized:tools/c2/refbase-20261215/w15a-gates-window/records/{kl-rep-shas.txt,kl-stats-AA-floor.txt}`; instrument shas: patcher `2a7fba05…`, probe `6a743635…`, capture `b4a003df…`, ids `b43011dc…`, npz `ab319690…`, poll `06a41442…`, scorer `60448f59…` | N/A — no deployment, no program change; the window restored production from its own preflight backups ([gpu-host] `[user-home]/w18d-20261216T195444Z/backup/`, shas in the window's `loom-optimized:tools/c2/refbase-20261215/w19a-kl-window/evidence/[gpu-host]-work/records/preflight.json`) | N/A — not a deployment; the window is the verification (C1 floor + A-vs-B at depth 102, one position) |
| 21 | **2026-12-16 19:22** ([gpu-host] R9700, GPU 1) | `534f6e7353c0544fc96d…` — **unchanged** (re-read after deploy and again at the independent post-soak read-back from [emulator-host]; full sha `534f6e7353c0544fc96d3b1200fc232909f9dd7820dfca15aacb51800d251bbb`) | `3a111c8a5efd8251…` 16,165 B — **unchanged** (same two read-backs) | **the live deck's `draft_depth` moved 2 -> 0** — deck file CONTENTS at the live path `[user-home]/draft195/arm-docs/deploy-inkling-4x192k-agent.json` sha `ab5de9d35b12f06e…` (rows 13-20) -> `7581042bd1cfc139c03dc9b773ee98dfe8985bfe3833eb2d7cfc94d46987d49e` (2,002 B both; the two files differ in **exactly one line**, `"draft_depth": 2,` -> `"draft_depth": 0,` — diff pasted in the lane's pre-registered `loom-optimized:tools/c2/refbase-20261215/w18a-deck-deploy/DEPLOY.md` §1 and re-verified on [gpu-host] at P0). Drop-in `7c5804bf…`, `model.json` `00c66e64…`, program and prepare untouched; the deck is **not** embedded in the drop-in (`systemctl cat` shows `--model=<live path>`), so the file-content swap at the live path is the whole change. **Why:** at rows=4 the SDK's rows>1 draft gate — `control_state[1700]` built by `@prepare` (prepare.loom:247-271), gated slot spans {1,2,4,8,16} from the power-of-two shape catalog — turns drafting off, so `draft_depth 2` at rows=4 was pure cost: it issued 32,512 proposals and was accepted **0** times on this exact program (W17-A service counters) while every drafted epoch paid a 38.5-62.6 ms host gap, +2.7 % wall, 16/16 pairs, median rT 0.9730, rTTFT 0.9967 (**PASS_DRAFT0**, pre-registered A/B `loom-optimized:tools/c2/refbase-20261215/w17a-draft-ab/REPORT.md` + `loom-optimized:tools/c2/refbase-20261215/w17a-draft-ab/records/ANALYZER-OUTPUT.json` sha `6922776d…`); the gate is intentional design, not a defect (**W17-B**, `loom-optimized:tools/c2/refbase-20261215/w17b-gate-forensics/REPORT.md`); the drafter is alive at rows=1 (acceptance 0.7624, W17-A arm C) — the gate, not the drafter, is what rows=4 switches off; AGENTS trap 45: "`draft_depth 0` is the validated config for 4×192K". Drafter preflight at the d0 deck: **PASS (advisory)** — the documented draft_depth-0 verdict (`loom-optimized:tools/c2/refbase-20261215/w18a-deck-deploy/evidence/drafter_preflight_d0deck.json` sha `742bdb43…`, run on [emulator-host] against program `534f6e73…` + the live package's `storage.loom`/`control.loom` + the d0 config). Deploy route: `loom-optimized:tools/c2/refbase-20261215/w18a-deck-deploy/` — pre-registered `loom-optimized:tools/c2/refbase-20261215/w18a-deck-deploy/DEPLOY.md` (frozen before any [gpu-host] mutation), driver `…/w18a-deck-deploy/bin/deploy_w18a.sh` (backup + `.new` + sha verify + atomic `mv` + read-back; recovery restart stop -> reset-failed -> start; **auto-rollback armed on any verification failure**), ready in 20 s. **GATE HONESTY:** no program equivalence gate applies — the program is byte-identical to row 20; docs/23 L1/L2 bind program swaps, not serving-config changes; claim class `tested`, not `proved_symbolic`. One driver defect, recorded: the first run passed P0-P4 but its receipt write hit a `sys.argv` slice bug (ValueError, rc 1, no auto-rollback triggered — `live_changed` rollback only fires on `fail()`); receipt regenerated from that run's driver log exact values (`regenerated_from_driver_log: true`), script fixed, deploy never re-run. Post-deploy draft counters after 2,048 generated tokens: `draft_proposed_tokens` 0, `draft_accepted_inputs` 0 (drafting off at the service level; under draft2 rows=4 the same shape proposed 32,512 per 1,024 generated) | `loom-optimized:tools/c2/refbase-20261215/w18a-deck-deploy/` — `loom-optimized:tools/c2/refbase-20261215/w18a-deck-deploy/DEPLOY.md` (pre-registered plan + soak gates S1-S5), `evidence/[gpu-host]-work/{deploy-driver.log sha 3f4b82b9…, soak-driver.log d28424ee…, deploy_receipt.json cbb52052…, soak.json cd590e18…, runs/soak_r1.json, runs/soak_r2.json}`; windows `loom-optimized:tools/c2/refbase-20261215/w17a-draft-ab/REPORT.md` (PASS_DRAFT0) and `…/w17b-gate-forensics/REPORT.md` (gate semantics) | [gpu-host]: `[user-home]/deploy/deploy-inkling-4x192k-agent.json.pre-w18adraft0.20261216T192239Z` (sha `ab5de9d35b12f06e…` = rows 13-20's deck, sidecar `.sha256`, `sha256sum -c` OK at backup time and re-verified after the soak); rollback = `bash [user-home]/wt/w18a-deck-deploy/work/rollback_w18a.sh [user-home]/deploy/deploy-inkling-4x192k-agent.json.pre-w18adraft0.20261216T192239Z` (restore via `.new` + sha verify + `mv`, recovery restart, verify `ab5de9d3…` + models + completion + program/prepare/drop-in untouched; the deploy/soak drivers invoke it automatically on any failure) | **yes** — trap 23: two consecutive 4×33K/256/T=0/seed-7 rounds, **same server session** (MainPID 2694861 unchanged across both rounds, NRestarts 0), distinct derived salts at the FRONT (`e61f39b180a3`, `fa0a796c74b7`; row 19 pattern + row 18 correction — both rounds genuinely cold: `cached_tokens` 0 in all 8 sessions, harness refuses warm runs); 4/4 sessions × exactly 256 tok in both rounds; after **each** round: `/v1/models` = `inkling-4x192k-agent`, needle completion `17 x 23` -> `391` (HTTP 200), registration `ready`; decode_time_sum **22.518 / 24.862 s** against the no-regression bound 25.63 s (W17-A arm A draft2 median 25.128 + 2 %) — **no regression**; round 1 is faster than the W17-A arm-B (draft0) dsum median 24.3445 s, round 2 inside the arm-B spread [24.064, 25.001]; aggregate **181.19 / 164.10 tok/s** vs arm-A (draft2) median 162.37 (both rounds at or above it; floor 155.0) — the published gain figure remains W17-A's 16-pair median rT 0.9730 (+2.7 %); this 2-round soak confirms no-regression and direction, not the magnitude (round-to-round decode spread 5.63 vs 6.22 s/session, ~10 %, wider than either A/B arm's spread); GPU-1 page faults **85 -> 85** (delta 0, trap 46 clean); VRAM 19,948,244,992 (post-restart) -> 26,997,284,864 B post-soak; independent post-soak read-back from [emulator-host]: program `534f6e73…`, prepare `3a111c8a…`, `model.json` `00c66e64…`, deck `7581042b…` (draft_depth 0, rows 4, ctx 196608, max_tokens 8192, prefix_cache_capacity 2, admission_overtakes 0), drop-in `7c5804bf…`, unit active, no stray `.new`, registration ready |
| 20 | **2026-12-15 20:47** ([gpu-host] R9700, GPU 1) | `113c95b7adade76d…` 5,849,037 B -> **`534f6e7353c0544fc96d…` 5,904,465 B, 84,701 lines** (full sha `534f6e7353c0544fc96d3b1200fc232909f9dd7820dfca15aacb51800d251bbb`, re-read off the host after the swap: `534f6e7353c0544fc96d3b1200fc232909f9dd7820dfca15aacb51800d251bbb`) | `3a111c8a5efd8251…` 16,165 B — **unchanged** (re-read after deploy and again at the independent post-soak read-back; matches this row and the anchor) | **the combined optimization candidate promoted to the production service** — W4-B gemv group fusion + W6-D FK1-lite + W7-B FK3-sound applied to `113c95b7…` (dispatch-wiring to existing byte-identical kernels + one new fused kernel). Program-only swap: deck `ab5de9d35b12f06e…` (`draft_depth 2`), drop-in `7c5804bf…` and model id `inkling-4x192k-agent` untouched — exactly the swap W8-A/W9-A exercised per slot. Deploy route: `loom-optimized:tools/c2/refbase-20261215/w10a-deploy/` — pre-registered `loom-optimized:tools/c2/refbase-20261215/w10a-deploy/DEPLOY.md` (frozen before any [gpu-host] mutation), driver `loom-optimized:tools/c2/refbase-20261215/w10a-deploy/bin/deploy_w10a.sh` (backup + `.new` + sha verify + atomic `mv` + read-back; recovery restart stop -> reset-failed -> start; **auto-rollback armed on any verification failure**), ready in 20 s, drafter preflight **PASS** at `draft_depth 2` (`inkling:bin/drafter_preflight.py`, no advisories) run before the swap. **GATE HONESTY — what is proven vs NOT:** proven (`tested`, end-to-end on the live service): W8-A draft0 window PASS (16/16 pairs, median rT 0.9807, `…/w8a-combined/REPORT.md`); W9-A **production-deck** draft2 window PASS (14/16, median rT 0.9906, pre-registered bar met, `…/w9a-combined-proddeck/REPORT.md` + `evidence/ANALYZER-OUTPUT.txt`); short-context **content-level** equivalence gate GATE_PASS under both decks (draft2 t=1 group: 81.4 % of tokens were accepted drafts — the patched verify path exercised with the drafter feeding the stream). **NOT run: the formal docs/23 L1/L2 ladder; the L2 KL capture was NOT run for this candidate** — equivalence rests on the service-level content gates above; claim class `tested`, not `proved_symbolic`. This is a **documented deviation from AGENTS §1** (deployment condition "program bundle passed docs/23's L1 and L2"), authorized explicitly by the W10-A dispatch brief, which required this statement in the ledger row. The W9-A verdict wording is PASS (bar met), not the literal token SHIP; the brief treats it as the SHIP basis | `loom-optimized:tools/c2/refbase-20261215/w10a-deploy/` — `loom-optimized:tools/c2/refbase-20261215/w10a-deploy/DEPLOY.md` (pre-registered plan + soak gates S1-S5), `evidence/deploy-driver.log`, `evidence/soak-driver.log`, `evidence/[gpu-host]-work/{deploy_receipt.json, soak.json, runs/soak_r1.json, runs/soak_r2.json}`; windows `loom-optimized:tools/c2/refbase-20261215/w8a-combined/REPORT.md` and `…/w9a-combined-proddeck/REPORT.md` | [gpu-host]: `[user-home]/deploy/llm.loom.pre-w10acombined.20261215T204719Z` (sha `113c95b7adade76d…` = rows 2-19's program, sidecar `.sha256`, `sha256sum -c` OK at backup time and re-verified after the soak); rollback = `bash [user-home]/wt/w10a-deploy/work/rollback_w10a.sh [user-home]/deploy/llm.loom.pre-w10acombined.20261215T204719Z` (restore via `.new` + sha verify + `mv`, recovery restart, verify `113c95b7…` + models + completion; the deploy/soak drivers invoke it automatically on any failure) | **yes** — trap 23: two consecutive 4×33K/256/T=0/seed-7 rounds, **same server session** (MainPID 2492704 unchanged across both rounds, NRestarts 0), distinct derived salts at the FRONT (`a50aa49b9ac5`, `116304e10538`; row 19 pattern + row 18 correction — both rounds genuinely cold: `cached_tokens` 0 in all 8 sessions, harness refuses warm runs); 4/4 sessions × exactly 256 tok in both rounds; after **each** round: `/v1/models` = `inkling-4x192k-agent`, needle completion `17 x 23` -> `391` (HTTP 200), registration `ready`; decode_time_sum **25.440 / 24.864 s** against the no-regression bound 25.79 s (W9-A arm A `113c95b7…` draft2 median 25.28 + 2 %) — **no regression**; aggregate **160.38 / 164.09 tok/s** (arm-A median 161.4, floor 158.0); GPU-1 page faults **87 -> 87** (delta 0, trap 46 clean); VRAM 20,761,288,704 -> 28,750,135,296 B of 34,208,743,424 (card total); independent post-soak read-back from [emulator-host]: program `534f6e73…`, prepare `3a111c8a…`, unit active, no stray `.new`, `docs/20` regenerated for the new program |
| 19 | **2026-12-13 03:53** ([strix-host] APU) | `c8ab834bde52a74f…` 8,017,381 B -> **`bad809057596ff90…` 8,018,501 B** (re-read off `[user-home]/models/Inkling-attnv2-pool64/program/llm.loom` after the swap: `bad809057596ff9065e0b687d9766a8c1e580b11e45943d6c119249f12230501`) | `3450779e6f3517ed…` 19,508 B — unchanged (read twice into the deploy record — `swap.prepare_sha256_after` and `verify_now.prepare_sha256` — and the two reads are equal; matches row 17's pin) | **the S52 arm-B program promoted to the service of record** — `c8ab834b…` with the LDS staging re-derived on `g_ink_attn_split_span_q1` (5 hunks), the exact file the S52 window measured (`loom-optimized:tools/c2/s52-window-20261212/records/staging-armB-bad809057596.json`; all 26 non-program entries of the staged package byte-identical to the live package, re-verified at preflight). **The deck is unchanged** (`[user-home]/loom-decks/inkling-apu-pool64-d3-rebased.json` `6db07d0a…`: `draft_depth 3`, `prefix_cache_capacity` 16, rows 4, context 196,608, `--memory_bytes=64gib`) — the arm-B deck `[user-home]/loom-decks/inkling-apu-pool64-s52q1lds.json` (`08a0fc65…`) differs from the served deck in `name` and `model.path` only, so nothing in the served configuration moved; the program swap was done as specified through `llm.loom.new` + `mv` (the staged `.new` was hashed and verified before the move), served with the pinned route `PROBE_TIMEOUT=1200 bash [user-home]/s52-deploy-20261213/serve_deck.sh <deck> inkling-apu-pool64-d3-rebased 64gib s52deploy-20261213` (sha `77b18b7c3f4b3aa7…` = the registered serve tool; rc 0 in 14.5 s, `ready t=12s`, ctx 196,608, 289 commands / 4,642 kernels, **0 compile errors**, the tool's own probe answered `17 x 23 -> '391'`, no revert) | **measured elsewhere, not by this row:** `loom-optimized:tools/c2/s52-window-20261212/RESULTS.md` — GATE G1–G4 **PASS**, **VERDICT OUT-OF-BAND**: measured gain **3.651 %** against the pre-registered **15.0–28.0 %** band (16/16 pairs positive, p 1.5e-05; `lean-kernel:docs/50` row 125 records the same figure as sub-bar), L1 12/12 bit-identical. This row is the release of a positive-but-sub-bar staging and the band miss is its standing caveat. Deploy evidence `loom-optimized:tools/c2/s52-deploy-20261213` (branch `s52/deploy-20261213`: driver `loom-optimized:tools/c2/s52-deploy-20261213/deploy.py`, `REPORT.md`, `results/2026-12-13T03:52:46Z/{preflight,deploy,round-1,round-2,soak}.json`, `logs/serve.log`, `records.jsonl`, and both program files committed as `loom-optimized:tools/c2/s52-deploy-20261213/programs/from-c8ab834b.loom` / `loom-optimized:tools/c2/s52-deploy-20261213/programs/to-bad80905.loom`); preflight **24/24 PASS**, and the drafter preflight returns the **same verdict for the shipped and the live program — `REFUSED [DRAFTER_BINDING_UNDETERMINED]`, `draft_depth 3`** — so no drafter regression (the `docs/42` gap; row 17 held the same hazard as PASS-with-advisory at `draft_depth 0` and row 18 raised the deck to 3 without re-running it — this deploy ran it and recorded both); `docs/51` regenerated for `bad80905…` in the same change | [strix-host]: `[user-home]/deploy-backups/llm.loom.pre-s52deploy-20261213.2026-12-13T03:53:54Z` (8,017,381 B, sha `c8ab834bde52a74f…` = row 18's program, `.sha256` sidecar) **plus** the two unit files the tool itself backed up (`loom-serve-apu.service.pre-s52deploy-20261213.20261213T035354Z`, `loom-pool-guard-apu.service.pre-s52deploy-20261213.20261213T035354Z` + `shas.pre-s52deploy-20261213.20261213T035354Z`); row 17's whole-package snapshot `Inkling-attnv2-pool64.pre-armb.20261207T105049Z` is still on disk, so the row-16 restore path survives as well; rollback = `ssh -o BatchMode=yes [user]@[ip] 'cd ~/s52-deploy-20261213 && python3 deploy.py rollback --reason "…"'` (moves the backup back through `llm.loom.new` + `mv`, restarts the unit, re-hashes, re-probes; installed as an `atexit` hook, so no exit path of the deploy leaves an unverified program live) — and the repo copy `loom-optimized:tools/c2/s52-deploy-20261213/programs/from-c8ab834b.loom` means the rollback file exists even if the box copy is lost | **yes** — trap 23, two consecutive 4×192K rounds (`max_tokens 256`, the window's S1 shape) with **distinct derived salts** (`669a01652b22`, `c451c16e2045` — a repeated prompt would measure the prefix cache), 4/4 sessions served in each round; after **each** round: `/v1/models` non-empty = `inkling-apu-pool64-d3-rebased`, a real `391` completion, `registration: ready`, 0 compile errors, both units active with **`loom-serve-apu` MainPID 2422678 unchanged across both rounds** (no restart, no crash between the runs), vram 0.6898 → 0.7059 then 0.706 → 0.7292 of 1.0 GiB (the BAR aperture — docs/50 row 18), dmesg page faults **10 → 10** in both rounds, pool `committed` 19.5357 (at rest) → 39.9096 → 55.5346 GiB against the 64.0 limit (`cached` 0.013943 → 0.052601 → 0.001579 GiB), gtt 20.1251 → 40.5026 → 56.1276 GiB, MemAvailable 99,751,192 → 78,223,116 → 62,645,468 KiB (guard floor 10 GiB); **cross-check against the measurement this row releases:** the two rounds' decode medians **141.135 / 142.905 ms/tok** bracket the window's arm-B median **141.552** ms/tok to within 1 %, so the service of record serves at the measured rate |
| 18 | **2026-12-08 13:12** ([strix-host] APU) | `c8ab834bde52a74f…` 8,017,381 B — **unchanged** (deck only; re-read off the package after the swap: `c8ab834bde52a74fa30ee90ec4d8853adad66c04d46d9f026081bb10e9e8d6e3`) | `3450779e6f3517ed…` 19,508 B — unchanged (re-read 2026-12-08 13:18, matches row 17's pin) | **`draft_depth 0 → 3` — the adoption the d3-exhaustion gate's ADMIT names** (trap 45's open question closed): deck `[user-home]/loom-decks/inkling-apu-pool64.json` (sha `890fbb841b699166…`, `definition.draft_depth 0`) → `[user-home]/loom-decks/inkling-apu-pool64-d3-rebased.json` (sha `6db07d0a50da0eb1…`, `definition.draft_depth 3`; `prefix_cache_capacity` 16 and the rest of the deck unchanged — the two files differ only in `name` and `draft_depth`), applied with the pinned route `cd [user-home]/apu-rebase-l2-20261207 && PROBE_TIMEOUT=2400 ./serve_deck.sh <d3 deck> inkling-apu-pool64-d3-rebased 64gib d3exhaustion` (the tool's sha `b6e14985e128e616…` = the registered `serve_tool_sha256`; rc 0, `ready t=12s`, ctx 196,608, 4,642 kernels, **0 compile errors**, the tool's own probe answered `17 x 23 -> '391'`, no revert). Range 0..7 per `prepare.loom:95`; no program, package or inference-infrastructure change | **two registrations on this deck, both left exactly as they are**: `loom-optimized:tools/c2/apu-d3pool-residency-20261208` sha `980f414e…` — tested *retention*: does the d3 serve keep pool state past a 1.00 GiB ceiling derived for the 28 GiB [gpu-host] pool (burst 1 moved `cached` 0.025 GiB, the byte-identical burst 2 moved 3.243 GiB) — **REFUSE, stands, not amended**; `loom-optimized:tools/c2/apu-d3-exhaustion-20261208` sha `de96af24…`, attempt `20261208T125631Z` — tested *capacity and liveness*: 6 rounds × 4 sessions × 60,000 distinct-salted tokens (1,440,000 tokens) through the d3 deck, 19/19 gate checks, max committed 28.847 GiB against the registered 48.0, `cached` 0.047 → 3.327 GiB and flat across rounds 3–6 (series `jump` — the pool stopped adding before it ran out), 0 guard restarts, dmesg 0→0, MainPID unchanged, no terminal signature — **ADMIT**. The action that ADMIT registers (`soak_and_deploy`, PREREGISTRATION.md:261-266), which the gate lane itself never ran, is recorded in `loom-optimized:tools/c2/apu-d3-soak-deploy-20261208/` (`results/20261208T131125Z/`: `loom-optimized:tools/c2/apu-d3-soak-deploy-20261208/results/20261208T131125Z/preflight.json` 19/19 PASS on d0, `loom-optimized:tools/c2/apu-d3-soak-deploy-20261208/results/20261208T131125Z/deploy.json` + `logs/serve-d3.log`, `loom-optimized:tools/c2/apu-d3-soak-deploy-20261208/results/20261208T131125Z/round-1.json`, `loom-optimized:tools/c2/apu-d3-soak-deploy-20261208/results/20261208T131125Z/round-2.json`, `loom-optimized:tools/c2/apu-d3-soak-deploy-20261208/results/20261208T131125Z/soak.json`, `loom-optimized:tools/c2/apu-d3-soak-deploy-20261208/results/20261208T131125Z/live_state.json`) | [strix-host]: `[user-home]/deploy-backups/loom-serve-apu.service.pre-d3exhaustion.20261208T131204Z` and `…/loom-pool-guard-apu.service.pre-d3exhaustion.20261208T131204Z` (+ `shas.pre-d3exhaustion.20261208T131204Z`) — the tool's own sha-sidecared backups of both units it replaced; the **deck** rollback is `[user-home]/loom-decks/inkling-apu-pool64.json` (sha `890fbb84…`, untouched by the swap, still present). rollback = `ssh -o BatchMode=yes [user]@[ip] 'cd [user-home]/apu-rebase-l2-20261207 && PROBE_TIMEOUT=1200 ./serve_deck.sh [user-home]/loom-decks/inkling-apu-pool64.json inkling-apu-pool64 64gib rollback-d3'` (equivalently restore the two `pre-d3exhaustion.20261208T131204Z` unit files + `daemon-reload` + restart `loom-serve-apu`, `loom-pool-guard-apu`); row 17's program rollback is unaffected (the program file was not touched) | **yes** — trap 23, two consecutive 4×60,000-token workload rounds with a **distinct derived salt per round** (`9b4de0a656f6`, `1dac9fc5bdaf`; a repeated prompt measures the prefix cache — docs/50 row 16), 8/8 sessions served, and after **each** round: `/v1/models` non-empty = `inkling-apu-pool64-d3-rebased`, a real completion containing `391`, `registration: ready` / 0 compile errors / `error_code` null, both units active, **`loom-serve-apu` MainPID 728808 unchanged** (so no guard restart and no crash between the runs), dmesg GPU events 0 → 0, vram 0.5192 then 0.5194 of 1.0 GiB (the BAR aperture — the 64 GiB pool is swap-backed, read separately: docs/50 row 18), pool `cached` 3.318 → 3.140 GiB and `committed` 28.659561 GiB both rounds (peak 28.659561 against the registered 48.0), wall 13.76 s / 13.75 s. A third round had been executed 4 minutes earlier by the pre-fix runner (cold prefill **151.54 s**, 4/4 served, `cached` 0.037758 / committed 28.659561, needle `391`, same verdict) — preserved in `loom-optimized:tools/c2/apu-d3-soak-deploy-20261208/results/20261208T131125Z/soak.json.prior_round_records`. **Measured elsewhere, not by this row:** the decode gain this deck is bought for — D32 **+19.8 %** (ratio 1.1979), D132 **+35.4 %** (1.3542), composite **1.2737**, verdict SHIP — is `loom-optimized:tools/c2/apu-deployed-d3-decode-20261207/REPORT.md` run `20261207T180901Z` (same package, that deck against the d0 deck); this action measured pool capacity and liveness, not speed |


**Row 20 note, 2026-12-17 (W26-C consolidation; the row's original wording is unchanged).** Row 20's GATE HONESTY deviation ("NOT run: the formal docs/23 L1/L2 ladder; the L2 KL capture was NOT run for this candidate") is **closed by reference**: row 22 closed the depth-102 n=1 smoke-check half, and row 23 closes the corpus-scale fp8-vs-f16-twin quality half (W24-A multi-position 184k record; rule v1 FAIL_AS_WRITTEN preserved, rule v2 re-adjudication PASS on the same committed records; both adjudications in row 23). Production fp8 e4m3 global KV is adequately evidenced for the tested regime (claim class `tested`; **not** an equivalence proof). Stop re-measuring fp8 quality on this stack (master-architect verdict 2026-12-17).

**Row 22 note, 2026-12-17 (W26-C consolidation; the row's original wording is unchanged).** Row 22's KL=0.000000 (depth 102, n=1) compares the two programs of the deployed fp8 lineage (A = `113c95b7…`, B = `534f6e73…`; identical row sha `588ca82f…`) — it is a **program-swap smoke check, not an L2 quality measurement** against f16, and no later reader should cite it as fp8 quality evidence. The row's own scope text ("n = 1 position, depth 102, plain_qa, one window … not a distribution-level claim") already says this; the note exists so the distinction survives into row 23. The distribution-level fp8-vs-f16-twin comparison (arm C = `a9a9bd03…`) is row 23's.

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
The window is `loom-optimized:tools/c2/apu-d7-width-20261208` (its PREREGISTRATION.md,
`loom-optimized:tools/c2/apu-d7-width-20261208/PREREGISTRATION.md` sha
`1464338803b7a5cf04426be92f05f7ef36c51b875f1deb4c4c4e42c0de7f4dcf` — the sha written on
2026-12-08 was `23756d5ab82b…`, corrected 2026-12-17 by lane W31-B; that file carries the executor's own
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
| 15 | **2026-12-05 18:53** ([strix-host] APU, [ip]; first deploy 18:23 rolled back 18:50 as a harness artefact before any evidence was collected, then re-deployed per the pre-registered protocol — see evidence) | `4632583b80b36cfe…` 5,855,509 B → `bbd1589a3001d31d…` 5,855,563 B — **spanl1 LDS** | `3a111c8a5efd8251…` (unchanged, sha-verified on the box) | arm B of the spanl1 window: `span_l1` attention KV is staged once per step through LDS instead of three duplicate KV fetches (3 → 1); **no numeric change** — L1 byte-identical on the emulator (`max_abs 0.0`), decode 4x192K 189.294 → **143.398 ms/token per row** (16/16 paired, sign test p = 1.5e-5; window `loom-optimized:tools/c2/apu-spanl1-lds-20261203`). L2 content equivalence A vs B at the corrected budget 1024, stop-reps only (rule adopted from `loom-optimized:tools/c2/apu-l2-bisect-20261204/REPORT.md` §8): 270/270 requests, **0 MISMATCH**, `391`/needle present in every stop rep at 2k/32k/180k; 15 EQUAL stop-rep cells (2k: a×3; 32k: a×3 + n×3; 180k: a×3 + n×3), remaining reps truncated at the budget on both arms → excluded per the pre-registered rule | `loom-optimized:tools/c2/apu-spanl1-deploy-20261205/` (pre-registered plan commit `8a84fcd`; gate verdict KEEP; full records `loom-optimized:tools/c2/apu-spanl1-deploy-20261205/data/records.jsonl` + `…/data/GATE.txt`); decode evidence `loom-optimized:tools/c2/apu-spanl1-lds-20261203/` | **[strix-host] (the APU host, not [gpu-host])**: `[user-home]/models/Inkling-attnv2-pool64/program/llm.loom.pre-spanl1deploy.20261205T185348Z` (sha `4632583b…`, sidecar `.sha256`); rollback = restore it + restart `loom-serve-apu`; the first deploy's backup `…20261205T182319Z` was consumed by the 18:50 rollback (its sidecar remains) | **yes** — two consecutive four-session 192K rounds (plus a fresh warm round): cached 188,413–188,416, TTFT 31.4–37.0 s, wall 71.3/71.4 s per round; pool committed **34.691 GiB** at every `/v1/status` snapshot (identical to arm A in the spanl1 window — the change is pool-neutral); dmesg page faults 21 → 21; journal 0 error-class lines over the soak window; `391` probe after r2 PASS; r1/r2 content identical (temp 0); gate KEEP |
| 12 | **2026-12-02 17:10** (deck `draft0`; reverted to `draft2` 2026-12-02 16:46, anchor follows live) | `113c95b7adade76d…` 5,849,037 B — **unchanged** (drop-in + deck only; `control.loom` `ebe653e0…` / `service.loom` `a390abcfc00a5cd0…` also sha-verified pre-deploy) | `3a111c8a5efd8251…` (unchanged) | drop-in `a5ec832a0f11e1…` → `1f25787d9b226502…` — single-line change: `--model=` deck `deploy-fp8-4x192k-big.draft2.json` (sha `061b6f95468ff5f2…`, `draft_depth 2`) → `loom-optimized:deploy/deploy-fp8-4x192k-big.draft0.json` (sha `50b7453cb4e59af4…`, `draft_depth 0`, otherwise byte-identical — diff is the one line; the pre-existing the deck's probe record (draft0-probe.json on the host, on the host beside the deck) verified identical apart from depth + trailing newline). Working deck committed in `loom-optimized:deploy/deploy-fp8-4x192k-big.draft0.json` (commit 8120a62). Motivation (as recorded 2026-12-02; **2026-12-18 correction: the 21.406 GiB cached was deactivated primary weights left after the failed 0-token burst, NOT drafter state — the in-model MTP head costs ~0.36 GiB weights + ~0.7-1.7 GiB draft region/state; see `loom-optimized:docs/POSTMORTEM-DSPARK-POOL-20261202.md` corrections**): DSpark `draft_depth 2` hit a failed 4×60K burst leaving 21.406 GiB `retained.cached`, 0/4 empty completions, terminal `registration: failed` code 8 (reproduced to the decimal on the clean gfx1151 host); `draft_depth 8` is illegal (`prepare.loom:95 @require draft_depth <= 7`, error code 3). Drafter preflight (post-deploy, read-only parse of `storage.loom`/`control.loom`/`llm.loom` + this config): **PASS (advisory)** — drafting off, the two pool-addressing drafter kernels agree with the draft region | `loom-optimized:docs/POSTMORTEM-DSPARK-POOL-20261202.md` (root cause + clean-host A/B: d2 21.406 GiB cached / 0 tokens vs d0 0.010 GiB, 8/8 served); `loom-optimized:docs/dspark-draft8-verdict.md` (depth-8 illegality; d0 speed parity 18.1–18.3 tok/s at 127K vs d2) | `10-variant.conf.pre-draft0.20261202T170954Z` (sha `a5ec832a0f11e1…`, sidecar `10-variant.conf.pre-draft0.20261202T170954Z.sha256`); rollback = restore it + `daemon-reload` + restart | **yes** — 4×60K concurrent burst (59,992 tok each, temp 1.0 seed 7, per-run salt) **4/4 twice** (70.71 s, `cached_tokens` 0 per session) + deep single session 60K → 2,867 tok (76.5 s); after each run `/v1/models` non-empty `registration: ready` + real completion ("42" / "Paris"); pool while serving committed 26.816 / peak 26.816 / cached 1.21–1.22 GiB of the 28.0 limit (active cached = the four live 60K row slabs, scale-correct at 4,096 B/tok — not the tens-of-GiB draft-state retention; the ~18–19 GiB reading while idle is the 16.19 GiB weights deactivated by `parameter_idle_ms=15000`, cached by the elastic pool for reactivation — row-0 design, reactivation proven by the deep run after idle); VRAM on card `0x[serial]` 26.96 / 31.9 GiB; zero GCVM / page-fault lines since 00:00 (baseline 0); `loom-serve-qwen35` + `[gpu-host]-gpu-api` active, untouched. **Production-shape soak, 2026-12-02 17:38–17:52 UTC** (the deployed production shape, rows 4 × context_capacity 196,608 — not 60K): 4×190K concurrent burst (190,031-token fresh-salt docs, 190,058 prompt tok each, max-new 8) **4/4 twice in the same server session (no restart)** + deep single session 190,059 prompt → 256 tok (TTFT 79.1 s, wall 85.8 s) + shallow 539 → 4 tok (TTFT 0.2 s); `registration: ready` + incarnation 1 at every snapshot (no re-registration, no code 8, zero 503s); pool while serving committed **27.191** / peak **27.191** / cached **1.471** GiB of the 28.0 limit after *both* bursts — peak reproduces the validated draft-0 capacity figure 27.16 GiB (772,560 resident tokens across 4×193,140) to within 0.03 GiB; active cached 1.471 GiB = the four live 190K row slabs, same class as 1.21–1.22 GiB at 60K, no tens-of-GiB draft retention, zero drift between bursts (burst-2 before-snapshot: idle trim had re-deactivated the 16.19 GiB weights → cached 17.471, `parameters.primary.active` false; after: active true, cached 1.471 — the idle reading is the row-0 weight cache, not retention); VRAM on card `0x[serial]` (rocm-smi GPU[1] by UUID) 26.79 → 27.17 GiB of 31.9 across the soak; journal since soak start 17:38:04Z: zero `GCVM` / fault / error / cannot / pool lines (no journal entries at all); `loom-serve-qwen35` + `[gpu-host]-gpu-api` active, untouched; raw evidence `loom-optimized:evidence/prod-soak-4x190k-20261202/` (mirrored on [gpu-host] `[user-home]/poolresid-20261202/prod-soak-20261202/`) |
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

    <!-- LEDGER-SERVING dropin=10-variant.conf model=[user-home]/draft195/arm-docs/deploy-inkling-4x192k-agent.json sha=7581042bd1cfc139c03dc9b773ee98dfe8985bfe3833eb2d7cfc94d46987d49e -->

| what | value at 2026-12-02 17:10 UTC |
|---|---|
| unit | `loom-serve-gfx12.service`, active |
| drop-in | `/etc/systemd/system/loom-serve-gfx12.service.d/10-variant.conf` (the only drop-in), sha `1f25787d9b2265…` |
| ExecStart | `--pool_backing=elastic --memory_bytes=28gib --parameter_idle_ms=15000 --listen=0.0.0.0:8402 --model=[user-home]/draft195/arm-docs/deploy-fp8-4x192k-big.draft0.json` |
| serving config | `[user-home]/draft195/arm-docs/deploy-fp8-4x192k-big.draft0.json`, sha256 `50b7453cb4e59af4…` — `draft_depth 0`, `continuation_epochs 1` (the 2026-12-02 draft_depth 0 deck, row 12 — its 'DSpark pool-retention' attribution was later retracted: the 21.4 GiB cached was deactivated primary weights, not drafter state; drafter preflight PASS (advisory) against this config; rollback to draft2 = restore `10-variant.conf.pre-draft0.20261202T170954Z` + restart) |
| health | `/v1/status` idle/open/0 active; a chat completion returns 200 on model id `inkling-fp8-4x192k` (soak completions "42"/"Paris" post-deploy); qwen unit (GPU 0) active and untouched — *snapshot-time state only: that unit has been inactive (dead) and disabled since 2026-12-04 07:31:44, see the 2026-12-16 correction above* |

> **This block is a snapshot taken at 2026-12-02 17:10 UTC, when the service ran `draft_depth 0`.**
> The live [gpu-host] deck moved to `draft_depth 2` afterwards (row 13 above: 31.5 GiB pool, pool guard pinning
> weights) and **back to `draft_depth 0` at row 21 (2026-12-16, W17-A PASS_DRAFT0 + W17-B gate
> semantics — the rows>1 draft gate makes drafting pure cost at rows=4)**. Read row 21 for the current
> setting; the draft history on both hosts is indexed in
> `loom-optimized:docs/DRAFTING-RECORD-20261206.md`
>
> **Pointer added 2026-12-17 (lane W31-B, `loom-optimized:tools/c2/refbase-20261215/w31b-docpins/check_doc_pins.py`):** the table above is the 2026-12-02
> snapshot; the current record is the `LEDGER-SERVING` anchor two lines above it (model
> `[user-home]/draft195/arm-docs/deploy-inkling-4x192k-agent.json` sha `7581042bd1cfc139…`, the
> pool at `32256mib` per row 21). Re-read from [gpu-host] the same day: the service now has **two**
> drop-ins — `10-variant.conf` sha `7c5804bf71b4…` and `20-stop-timeout.conf` sha `4aa498974491…` —
> so this row's "`10-variant.conf` (the only drop-in), sha `1f25787d9b2265…`" is historical in both
> halves (the 2026-12-02 drop-in was itself replaced, and the `sha=` field of the anchor is the
> *model's* hash, not the drop-in's). Both numbers are recorded in
> `loom-optimized:tools/c2/refbase-20261215/w30c-closeout/CLOSEOUT-20261217.md` §1.2..


**Production serving is on [gpu-host] (the R9700); the Strix Halo APU ([strix-host]) is the product target**
(operator 2026-12-06, `docs/46-PROGRAMME-DIRECTION.md` §1b — this supersedes the 2026-12-02 note at the
bottom, which is kept as the record of that decision, not the current policy). `loom-serve-gfx12`
([gpu-host], R9700) is production; the Inkling product-target service is `loom-serve-apu.service` on
[strix-host] ([ip], gfx1151, 4×192K pool64 shape, elastic 64 GiB pool) — the customer-facing
target, not a production service for now. The unit has no drop-in — it starts directly from its deck —
so it is recorded with its own machine anchor (the `LEDGER-SERVING` anchor above and the
`deploy-ledger-check.sh` serving section keep describing the [gpu-host] production service, which they can
reach):

    <!-- LEDGER-SERVING-APU unit=loom-serve-apu.service model=[user-home]/loom-decks/inkling-apu-pool64-d3-rebased.json sha=6db07d0a50da0eb11da776c9f9ff99548dd6e27363bd471e9895c1c4819bef07 program=7f5aefe6f9d12452a7ee3ad2cf6f07650485a17487f8ae56edf5d7eb7f3a1dbe -->

| what | value at 2026-12-18 10:27 UTC (row 25; row 24 values survive in `[user-home]/deploy-backups/int8so-20261218T102653Z/`; row 19's `bad80905…`/`5133094f…` survive in `[user-home]/deploy-backups/kvint8-20261218T081103Z/`; row 18's serving state survives in the deployments table and its service backups) |
|---|---|
| unit | `loom-serve-apu.service` on [strix-host], active (`MainPID 395498`, `NRestarts 0` at the row-24 deploy/soak read-back); companion `loom-pool-guard-apu.service` active (`MainPID 395585`, `--model inkling-apu-pool64-d3-rebased`); both re-rendered from the deck by `serve_deck.sh`; its pre-deploy unit backups are `deploy-backups/{loom-serve-apu,loom-pool-guard-apu}.service.pre-deploy-kvint8-initial.*`; row 19's `…pre-s52deploy-20261213.20261213T035354Z`, row 18's `…pre-d3exhaustion.20261208T131204Z` and row 17's `…pre-armb.20261207T105114Z` remain on the box |
| ExecStart | `--device=amdgpu://id/[serial]00000080ae8bb2b429a187f4?completion_spin_ns=4294967295 --model=[user-home]/loom-decks/inkling-apu-pool64-d3-rebased.json --pool_backing=elastic --parameter_idle_ms=0 --memory_bytes=64gib --listen=0.0.0.0:8402` |
| model doc | `[user-home]/loom-decks/inkling-apu-pool64-d3-rebased.json`, sha256 `6db07d0a50da0eb1…` — **unchanged by row 19**: `name inkling-apu-pool64-d3-rebased`, `definition.draft_depth 3`, `prefix_cache_capacity` 16, everything else as the d0 deck. The arm-B deck the S52 window built (`[user-home]/loom-decks/inkling-apu-pool64-s52q1lds.json`, sha `08a0fc65e77b0a58…`) is **not served** — it differs from the served deck in `name` and `model.path` only (the diff is committed at `loom-optimized:tools/c2/s52-deploy-20261213/records/deck-diff-live-vs-armB.txt`). The row-17 deck `[user-home]/loom-decks/inkling-apu-pool64.json` (sha `890fbb841b699166…`, `draft_depth 0`) remains **untouched as the deck rollback**; the earlier row-16 table cell printed `40c35808…471a`, which was stale — the file on disk hashes to `890fbb84…` |
| program | `7f5aefe6f9d12452a7ee3ad2cf6f07650485a17487f8ae56edf5d7eb7f3a1dbe` 8,077,502 B — row 25 (scale_out int8 KV; q1/q2/q4 scalar block scales); storage `8d386b65e7f3d79ace45c4b8fa3550c5db02989283d219f1ecd32075781d96ce` 15,359 B; row 24 program `5ade575f…` and storage survive in `[user-home]/deploy-backups/int8so-20261218T102653Z/`; row 19's `bad80905…` and `5133094f7abd220a5daab1f4a352942af1086791ba7e51dea578b151e1fd173f` are preserved in `[user-home]/deploy-backups/kvint8-20261218T081103Z/`; `prepare.loom` `3450779e6f3517ed…` 19,508 B unchanged; compile block 0 errors, a real `17 x 23 -> '391'` completion; unit MainPID 395498 (guard 395585) at deploy/soak read-back |
| pool | `--memory_bytes=64gib` elastic; row 25 soak: round 1 committed 43,590,762,496 B / cached 6,934,528 B, round 2 committed 61,240,393,728 B / cached 54,878,208 B of the 68,719,476,736 B limit; row 24 soak was round 1 committed 43,456,544,768 B / cached 57,602,048 B, round 2 committed 61,240,393,728 B / cached 50,659,328 B; dmesg amdgpu-fault count 15 -> 15 (delta 0 in both rounds) |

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
7. Write every evidence file in a row as a **qualified path**, never a bare filename. The sibling gate
   `scripts/doc-staleness-check.sh` treats any backticked, file-shaped token in this file (`*.py`, `*.sh`,
   `*.lean`, `*.md`, `*.loom`, `*.json`, `*.c`, `*.h`) as a path claim and resolves a bare name only against the
   trees it knows — this repo, `inkling:` (`../inkling`), `tmp/lark`, the [emulator-host] rocjitsu source. A `[gpu-host]:`
   prefix skips as remote and **any other** `repo:` prefix (e.g. `loom-optimized:`) skips as an external
   reference. So the same artifact passes as `loom-optimized:tools/c2/refbase-20261215/q1-build/assembled.loom`
   and fails as assembled.loom (bare) — "not found in: …" — even though the file exists, because its tree is not one
   of the four. The fix is the prefix, not an entry in `scripts/doc-staleness-allow.txt`, which is reserved for
   paths that genuinely do not exist (found 2026-12-15 in the W10-A deploy report).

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
| co-tenant `loom-serve-qwen35` | **GPU 0** (`0x[serial]`), 29.75 GiB of *its own* card — a different physical GPU, so it does not constrain this pool. **State now (2026-12-16): inactive (dead) and disabled since 2026-12-04 07:31:44**; the 29.75 GiB is the 2026-11-29 reading taken while it ran |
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
