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

    <!-- LEDGER-SERVING dropin=10-variant.conf model=[user-home]/draft195/arm-docs/deploy-fp8-4x192k-big.draft2.json sha=061b6f95468ff5f2bc62fd3ac11f53f2d541c8af36ee2f776b8cfa57754c1a2d -->

| what | value at 2026-11-30 13:00 UTC |
|---|---|
| unit | `loom-serve-gfx12.service`, active |
| drop-in | `/etc/systemd/system/loom-serve-gfx12.service.d/10-variant.conf` (the only drop-in), sha `a5ec832a0f11e1…` |
| ExecStart | `--pool_backing=elastic --memory_bytes=28gib --parameter_idle_ms=15000 --listen=0.0.0.0:8402 --model=[user-home]/draft195/arm-docs/deploy-fp8-4x192k-big.draft2.json` |
| serving config | `[user-home]/draft195/arm-docs/deploy-fp8-4x192k-big.draft2.json`, sha256 `061b6f95468ff5f2…` — `draft_depth 2`, `continuation_epochs 1` (draft195b shipped arm C; rollback to production = the row-10 rollback command) |
| health | `/v1/status` idle/open/0 active; a chat completion returns 200 on model id `inkling-fp8-4x192k` (231-token reply, post-deploy runs 97.52/97.10 tok/s); qwen unit (GPU 0) active and untouched |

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

`docs/20-DEPLOYED-KERNEL-INDEX.md` (generated, line numbers) must be regenerated against the new
program with `scripts/kernel-index.sh` when a deployment lands.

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
