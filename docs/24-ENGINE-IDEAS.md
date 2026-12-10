---
status: reference
owner: engine
---

# 24 — Engine ideas worth borrowing (open-source serving stacks, 2026-11-27)

Survey of 16 pinned engines for concepts applicable to Loom on one R9700: 4 sessions × 196,608 ceiling, FP8 E4M3 KV, elastic 28 GiB pool, own compiler. Receipts (clone commits, licence sha256) in `[user-home]/research/eng-survey/NOTES.md`. Paiton skipped (closed source). Citations are `repo:path:line`; Loom facts cite `RESULTS.md` (§).
Which of these exist as inspectable gfx1201 kernels, and which proof artifact
each one feeds, is `docs/27-R9700-KERNEL-SOURCES.md`.

## Ranked table

| # | Project | Mechanism — how it works | Licence | Applicability | Experiment (card min) | Payoff |
|---|---|---|---|---|---|---|
| 1 | SGLang radix + vLLM prefix cache | KV pages keyed by token content in a trie; longest-prefix match at admission; leaf eviction by policy; refcounts pin live prefixes | Apache-2.0 | **Already present**: a global content-keyed cache with exact-boundary matching; verified 24,576/24,576 tokens recovered across two independent sessions (probe 1). Gap is endpoint count (2) and capture granularity, not the mechanism | 2 sessions, shared 24k prefix; read `cached_tokens` (done, ~13 s of model work) | Medium |
| 2 | vLLM chunked prefill | Prefill split into token-budget chunks interleaved with decode; long prefills capped when others wait | Apache-2.0 | **Partly present**: packed epochs interleave every ready row, but the long prefill takes the whole 4,096-token budget and decoders get exactly 1 token/epoch; there is no cap-when-others-wait (probe 2). The remaining lever is `prefill_capacity`, a config trade, not a mechanism | 3×decode + 1×124k prefill (done, 48 s prefill) | Medium |
| 3 | vLLM pool sizing + admission watermark | Profile peak non-KV memory, then KV pool = budget − weights − activations; keep a watermark of free blocks at admission | Apache-2.0 | **Real gap**: Loom admits exact demand against a hard limit and reclaims parameters when short; no watermark is kept for re-admitting them (`memory.c:586-650`). The KV preflight tool now refuses under-reserved deployments before start | no card (static + live telemetry) | High |
| 4 | ExLlamaV3 page table | Content-hash pages, refcounts, evict-to-CPU tier with hash dedup | MIT | Useful, needs host-RAM tier | none on card; host-side design | Medium |
| 5 | llama.cpp allocator + slot model | Measure-graph-then-reserve, realloc only when graph changes; unified per-slot KV with reclaim; prompt cache by longest common prefix | MIT | Useful, needs AOT mapping | workspace-vs-concurrency (already §8) | Medium |
| 6 | MLC-LLM | Compile-time model+device specialisation pass pipeline | Apache-2.0 | Already have equivalent | none | Low |
| 7 | LMCache | Tiered KV offload to CPU/disk; lazy offload on scheduler events | Apache-2.0 | Irrelevant: one card, VRAM-resident pool | — | — |
| 8 | Mooncake | RDMA transfer engine, cross-instance KV pooling | Apache-2.0 | Irrelevant: multi-instance | — | — |
| 9 | MInference | Per-head static sparse patterns computed offline, applied at prefill | MIT | Needs X: dense full-attention models only; unproven for SWA+GDN | profile prefill kernel mix first | Speculative |

## The three to take

**1. Prefix reuse at page granularity (SGLang radix).** SGLang stores KV pages in a trie keyed by token ids and looks up the longest cached prefix per request (`sglang:python/sglang/srt/mem_cache/radix_cache.py:369`); eviction takes the lowest-priority leaves (`:559`) while refcounts pin live rows (`:589`). vLLM does the same per hash block, extending the hit one block at a time (`vllm:vllm/v1/core/kv_cache_manager.py:197,276`). Loom already captures reuse, but in whole `prefill_capacity` submissions, keeping 2 endpoints warm (RESULTS.md §6: 85% of history served from cache, 5.3× per-turn latency). Sketch: hash each captured submission; at admission, longest-prefix match against warm endpoints **and** the other live sessions' histories; pin live histories; evict whole submissions LRU. Pure pool-side bookkeeping, no kernel change. With 4 sessions and 2 warm endpoints, half the fleet may currently pay full prefill per turn (inference — probe decides). The one unknown: whether cross-session sharing already exists in SDK 0.3.0 — the probe answers it.

**2. Chunked prefill / prefill fairness (vLLM).** vLLM defaults chunked prefill on (`vllm:vllm/config/scheduler.py:165`) and caps a long prefill's token budget when other requests are waiting (`vllm:vllm/v1/core/sched/scheduler.py:788-800`). Our TTFT carries ~100 s of prefill (RESULTS.md §21); whether loom-serve interleaves other sessions' decode during a 124k prefill is unmeasured. Sketch: if the SDK exposes prefill splitting, bound each session's chunk and round-robin with decode; otherwise cap `prefill_capacity` per session and lean on capture (§6) for continuation. Probe first — it decides between a config change and an SDK feature request.

**3. KV accounting with an admission watermark (vLLM).** vLLM sizes the KV pool after a profile run as requested − non-KV − CUDA-graph memory (`vllm:vllm/v1/worker/gpu_worker.py:840-844`) and keeps a watermark of free blocks at admission (`vllm:vllm/v1/core/kv_cache_manager.py:206`). Our pool admits exact demand against a hard limit and reclaims parameters when short, with no reserve for re-admitting them (`memory.c:586-650`); under pressure it evicts model weights to satisfy residency, then dies (`waiting for capacity`, §8); the 84k×4 shape reproduces a silent 200 + dead route table (§36). Sketch: a preflight script that sums rows × `ceil(context/block)` × **16,384 B/position** + `weights_reserved` + concurrency-dependent `workspace_committed_bytes` against `memory_bytes`, refuses under-reserved deployments with a named error, and demands an explicit 503 (not silent truncation) at admission failure. `tools/c2/engine-probes/preflight_kv.py` is that script; it refuses to invent a workspace curve and requires a measured sample.

## Probe results (2026-11-27)

Pre-registration and analyzers committed **before** the first run
(`inkling/tools/c2/engine-probes/`, commit `984be5b`; harness correction for
probe 2 in `c9239ce`). Run records live on [gpu-host] under
`[user-home]/c2/engine-probes/`; every verdict below is the output of
`<script> --analyze <run>.json`, not hand arithmetic. Remote facts were read
from `/tmp/hrx` (SDK 0.3.0 source) and the live service; nothing was deployed
and no program was changed.

### P1 — prefix reuse across independent sessions: already shared (`SHARED`)

Two named sessions, each a 24,592-token document with the same head and a
different two-word tail, plus a control session with a different document:

| request | prompt tokens | `cached_tokens` | TTFT |
|---|---:|---:|---:|
| A (populates) | 24,621 | 0 | 6.331 s |
| B (different session name, same prefix) | 24,621 | **24,576** | **0.174 s** |
| C (control, different document) | 24,622 | 0 | 6.319 s |

99.9 % of the shared prefix was reused across session names, and TTFT fell
36.4×. The mechanism is source-verified: `prefix_cache_find` matches on
`(media identity, token array)` only, with `entry->count < request count`
(`prefix_cache.c:46-64`), and capture happens at prefill epoch boundaries
(`service.c:627-665`). **The survey's premise that half the fleet may be
paying full prefill for an identical prefix is false** — the SDK does the
share. What limits it is capacity: automatic resolution gives **2** prefix
endpoints (`cache_policy.c:46-58`) and 3 session-cache entries (observed in
`text_memory`), so four sessions with four *distinct* deep histories cannot
all stay warm. The win is for shared system prompts, tool schemas and repo
context — not for different conversations.

Record: `[user-home]/c2/engine-probes/probe1-run1.json` (salt
`ee1e48fcd75c`, 13.3 s of model work). The deployed program file
`/opt/loom/Inkling-2-Mini-fp8kv/program/llm.loom` was `472c4e01…`, mtime
2026-11-26 06:48, unchanged before and after; the script's own sha guard read
`null` because the API does not publish `program_sha256`, so identity was
verified externally. (Run date: **2026-11-26 14:43 UTC** per the record —
the 11-27 dates in this doc are analysis dates.)

### P1b — same probe at 60k on `113c95b7`: `PARTIAL`, steady state is 4,096

Re-run 2026-11-28 against the live program `113c95b7…` at 61,440-token
shared depth, interleaved (A1/B1/A2/B2) plus exact-repeat D and two controls
(pre-registered: `probe_prefix_reuse_60k.py`, commits `8ed5524`/`f1385aa`):

| request | prompt | `cached_tokens` | TTFT |
|---|---:|---:|---:|
| A1 (populates) | 61,480 | 0 | 15.549 s |
| B1 (different session) | 61,480 | **4,096 (6.6 %)** | 14.871 s |
| D (exact repeat, new session) | 61,480 | 4,096 | 15.018 s |
| C1/C2 (controls) | 61,485 | 0 | 15.85 s |

The 24,576-depth control shows the same 4,096. Root cause (source-traced,
`v0.3.0`): the prefix cache is a flat LRU of whole-submission checkpoints,
auto capacity hard-capped at **2** (`cache_select` `maximum = iree_min(2, …)`),
and the near-end entry is inserted only when a prefix slot is *free* at the
prompt's last prefill epoch (the `prefix_cache_submit` ancestor condition).
P1's 24,576 hit happened because its cache was cold; in steady state a new
long submission recovers only the first 4,096 tokens of a previously seen
prefix (~1 s of a 15.5 s TTFT at 60k). The fix is a page-granular radix/block
cache with refcounts — an SDK change (`hrx-loom` text service; we do not own
the wheel), no program change. First experiment: explicit
`definition.prefix_cache_capacity` on a scratch service, hit-rate-vs-capacity
curve (see `inkling/tools/c2/engine-probes/probe1b-NOTES.md`). Records:
`inkling/tools/c2/engine-probes/runs/probe1b-r{1,2}.json`.

### P1c — capacity 8 (config-only): `HEAD_RECOVERED`, steady state is the whole head

The config-only experiment P1b called for, run 2026-11-28 22:17–22:44 UTC
(window `inkling/tools/c2/engine-probes/probe1c-NOTES.md`, pre-registration
commit `e915998`). Four distinct 61,480-token prompts sharing one 61,440 head
plus two disjoint setups and two interleaved disjoint controls, at the
explicit `definition.prefix_cache_capacity: 8` (scratch deploy doc, production
program file — the explicit field bypasses the `iree_min(2, …)` auto cap,
`configuration.c:449`; effective capacity verified from the service's own
telemetry before the probe) and at the production doc (auto, 2):

| request | cap8 `cached` | cap8 TTFT | cap2 `cached` | cap2 TTFT |
|---|---:|---:|---:|---:|
| P1 (populates) | 0 | 15.83 s | 0 | 15.78 s |
| P2 (shared head) | **61,440 (99.98 %)** | **0.190 s** | 4,096 (6.6 %) | 15.02 s |
| P3 / P4 | 61,440 | 0.188–0.190 s | 4,096 | 15.05–15.06 s |
| P1r / P2r (repeats) | 61,440 | 0.188 s | 4,096 | 15.06–0.165 s |
| P0a / P0b (controls) | 0 | 15.86/15.88 s | 0 | 15.84/15.89 s |

Verdicts per the pre-registered rule: **cap8 `HEAD_RECOVERED`**, cap2
`PARTIAL`. The 36× figure from P1 was the cold-cache effect; the durable
steady-state payoff at capacity 8 is 99.98 % / 15.6 s saved **per request**,
not just the first requests after a restart — the head stays LRU-retained
(hit-refreshed) and each additional sharing session adds 0 pinned bytes
(measured: group hits delta = 0). Cost side (measured, 16,384 B/token pool of
1,835,008 tokens = 28 GiB): a pinned 60k near-end entry holds 57,344 tokens
≈ 0.874 GiB per distinct head (full head incl. its 4k entry ≈ 0.94 GiB);
capacity 8 at four 60k sessions measured 245,952 resident tokens ≈ 4.0 GiB
(13.4 % of pool, still converging; all-entries bound 262,144 ≈ 4.3 GiB,
14.3 %); worst case four *concurrent* 60k rows + full cache ≈ 8.3 GiB
(27.7 %). **No refusals; one benign LRU eviction** of a stale control head on
the 9th insert. Capacity 8 does not evict or refuse under our pool at this
workload. Records: `inkling/tools/c2/engine-probes/runs/` on [gpu-host]
(`probe1c-cap8-cap8b.json`, `probe1c-cap2-cap2a.json`); the trap was proven by
SIGTERM-killing a dry run (restore verified in 16 s) before the real run.

### P2 — chunked prefill / decode fairness: interleaved at the minimum, no cap

Three 32k-token decoders at steady state, then a 124,016-token prefill joined
(clean run 2; run 1 was a pilot whose control window sat inside the decoders'
own prefill and is recorded as such):

| quantity | value |
|---|---|
| prefill wall (request start -> first token) | 48.253 s (2,570 tok/s) |
| prefill epochs at 4,096 tok/epoch | 31 |
| decode tokens delivered per stream during the prefill | 34 / 33 / 34 |
| same, per epoch | 1.10 / 1.07 / 1.10 |
| control decode rate, 10 s before the prefill | 27.2 tok/s per stream |
| decode rate during the prefill | 0.68-0.71 tok/s per stream |
| longest inter-token gap | 2.198 s |
| aggregate decode tokens deferred | 3,836 |
| verdict (`probe_prefill_fairness.py --analyze`) | `INTERLEAVED_MINIMUM` |

No decoder was starved — every ready row gets its one token before the long
prefill expands into the rest of the epoch budget (`packing.c:9-64`,
`epoch.c:122-140`) — but decode collapses to ~1/40th of its steady rate while
the prefill keeps ~99.9 % of the budget. vLLM's cap-the-prefill-when-others-wait
is **not** implemented; the only lever is `prefill_capacity`. A 48 s prefill
costs ~3,800 decode tokens across three streams.

Records: `[user-home]/c2/engine-probes/probe2-run2.json` (salt
`833652760aa9`, program sha `472c4e01…` before and after) and `probe2-run1.json`
(pilot, same window numbers; control VOID). Run 2 also measured
`workspace_committed_bytes` peak = 4,784,730,112 B (4.46 GiB) and
`retained_committed_bytes` peak = 27,482,783,744 B (25.59 GiB) for one long
prefill plus three decoders.

### P3 — KV admission preflight: the 4×196,608 ceiling is not physically resident

KV geometry is **16,384 B per pooled position**, not 32,768:
`storage.loom` declares `%kv_position_bytes = 1024` and `%plane_count = 16`
(8 attention visits × K,V; `storage.loom:51-52,191`), live telemetry reports
`capacity_tokens 1,835,008` at `limit_bytes 30,064,771,072` (exactly 16,384 B),
and the 124k soak's VRAM delta (7.72 GB) matches 4 × 124,433 × 16,384 =
8.15 GB within 5 %. docs/24 and the engine handoff both carried 32,768 — that
counted K and V twice inside the 2,048 B store.

`preflight_kv.py` on the deployed config (rows 4, context 196,608, block 16,
16,384 B/position, weights 17,617,807,736 B, workspace = RESULTS §8's measured
6.147 GiB, 5 % margin):

| quantity | value |
|---|---:|
| full-context positions | 786,432 |
| KV | 12.0 GiB |
| weights | 16.41 GiB |
| raw required | 34.55 GiB |
| with 5 % margin | 35.96 GiB |
| budget | 28.0 GiB |
| verdict | **UNDER_RESERVED** (exit 2) |
| max feasible context per session | **66,272 tokens** |

The decisive identity needs no workspace at all: 12.0 GiB KV + 16.41 GiB
weights = **28.41 GiB > 28.0 GiB**. Four simultaneous 196,608-token contexts
are a logical address bound, not a residency promise, under FP8 KV and a
28 GiB budget.

**Measured 2026-12-02 — the identity holds, and the ceiling is the budget, not the
card.** Charge does not depend on pool size, so these numbers transfer:

| agents | context | `draft_depth 0` | `draft_depth 2` | drafting cost |
|---|---:|---:|---:|---:|
| 4 | 60,000 | 25.50 GiB | 26.55 GiB | +1.05 |
| 4 | 193,001 | 28.19 GiB | 30.43 GiB | +2.24 |
| 2 | 349,990 | 28.07 GiB | 30.18 GiB | +2.11 |

At 28 GiB only the 4 x 60K shape fits either way; 4 x 193K is short by 0.19 GiB
without drafting and 2.43 GiB with it, and 2 x 350K by 0.07 / 2.18 GiB. At 31.5 GiB
(`32256mib`) all three fit, with 1.07 GiB margin for the shipped 4 x 193K drafting
deck. The card is 31.86 GiB, not 32 GiB, and sampling it during that burst shows
0.22 GiB of VRAM used outside the pool (driver page tables, command buffers, slab
rounding) — that, not policy, is why the limit cannot be the whole card. The
workspace term this file used (6.147 GiB) is larger than what the current package
actually charges (~1.9 GiB at 4 x 193K with drafting).

Measured workspace differs by what is *prefilling*, not just by row count:

| shape | `workspace_committed_bytes` peak | feasible depth at 28 GiB, 5 % margin |
|---|---:|---:|
| 1 x 124k prefill + 3 decoders (probe 2 run 2) | 4,784,730,112 B = 4.46 GiB | 93,968 tok/session (`FIT`) |
| 3 concurrent 32k prefills + 1 decode (probe 2 run 1) | 6,342,369,280 B = 5.91 GiB | 70,208 tok/session (`NO_HEADROOM`) |
| 2 sessions resident (RESULTS §8) | 6.15 GiB | 66,272 tok/session (`NO_HEADROOM`) |

Running `preflight_kv.py` at 4 x 84,000 with those three workspace figures
prints `FIT` (0.61 GiB headroom), `NO_HEADROOM` (-0.84 GiB) and
`NO_HEADROOM` (-1.08 GiB) respectively. **That is the knife edge §36
localised**: 84k x 4 is not over the KV budget, it is the depth at which the
fit no longer leaves room for one more epoch of workspace, and the pool starts
evicting parameters to satisfy residency instead of refusing. The preflight
does not predict which depth trips it; it refuses the under-reserved
configuration and reports the feasible depth.

The 124k soak's two-wave TTFT (96/96/195/195 s in
`deployfail-20261127/runs/B124r1.context.json`) is consistent with reservations
being serialised once four full 124k extents cannot fit at once — an inference
from the recorded TTFTs, not a measured admission trace. It also explains the
non-monotonic depth profile: more depth forces fewer concurrent reservations,
which can be *safer* than a shape that just fits. A 84k x 4 admission trace
(pool reservations in arrival order) is the next thing to measure if the SDK
fix is to be specified precisely.

### What this changes in the ranked table

- Row 1 drops from High to Medium: the mechanism is already there; the open
  item is endpoint capacity (2) and whether a shared-prefix policy is worth
  its pinned KV for the operator's four agents. **P1c closed it**: capacity 8
  (one deploy-doc field) recovers the whole 60k head at steady state (99.98 %,
  0.19 s TTFT vs 15.8 s) at 4.0–4.3 GiB (13–14 %) of the 28 GiB pool with no
  refusals — recommend the config change; the SDK page-granular radix is now
  the *cheap-byte* upgrade (same payoff at 1/4 the entry count), not the only
  path.
- Row 2 drops from High to Medium: interleaving exists at the structural
  minimum; the open item is `prefill_capacity` (a config trade), not an
  engine feature.
- Row 3 stays High and now has a tool: `preflight_kv.py`, plus the measured
  workspace figure. The watermark itself is an SDK change.

## Checked and ruled out

- **vAttention** — maps KV pages with CUDA VMM syscalls (`vattention:vattention/cudaInternal.h:53,77`). No ROCm/Loom equivalent; only the no-preallocation philosophy remains, which elastic already gives us.
- **Llumnix** — live request migration across instances (`llumnix:README.md:47`); needs ≥2 engines.
- **DistServe** — prefill/decode disaggregation (`DistServe:README.md:3-8`); needs ≥2 GPUs.
- **Mooncake** — RDMA KV transfer between instances (`Mooncake:README.md:37-38`); multi-instance.
- **Sarathi** — chunked prefill, now upstream in vLLM/SGLang; CUDA H100/A100 only (`sarathi-serve:README.md:7`).
- **LMCache** — CPU/disk KV tiers (`LMCache:lmcache/integration/vllm/lazy_offload_manager.py:175`); revisit only if a host-RAM tier is ever wanted.
- **FlexGen** — 2023 offload-for-throughput engine, no modern models (`FlexGen:README.md:1-5`).
- **TGI** — paged KV is a subset of vLLM's ideas (`tgi:router/src/lib.rs:284`).
- **ExLlamaV2** — contiguous per-session cache (`exllamav2:exllamav2/cache.py:66-69`) avoids fragmentation but is always max-allocated; its FP8 e5m2 truncation (`:306-309`) is cruder than our E4M3. Superseded by v3's pages.
- **llama.cpp RDNA4** — no hardcoded arch list; user-supplied targets, HIP backend recompiles shared CUDA sources (`llama.cpp:ggml/src/ggml-hip/CMakeLists.txt:36-66`). Reference engine only.
- **MLC-LLM** — per-model+device pass pipeline (`mlc-llm:python/mlc_llm/interface/compile.py:34-40`); we already have our own compiler doing the same, including low-batch specialisation (`python/mlc_llm/compiler_pass/low_batch_specialization.py:10`).

## Card-window order

1. Prefix-reuse probe — **done 2026-11-26: `SHARED`, 24,576/24,592 recovered,
   36.4× TTFT** (`engine-probes/probe1-run1.json`); **re-run 2026-11-28 on
   `113c95b7` at 60k: `PARTIAL` — steady state recovers 4,096/61,480; mechanism
   and fix scoped in `probe1b-NOTES.md`; next: scratch-service capacity
   experiment, then SDK radix-tree fix** (`runs/probe1b-r{1,2}.json`).
2. Concurrent-prefill decode-stall probe — **done 2026-11-27 (pilot):
   `INTERLEAVED_MINIMUM`, 1.07–1.10 decode tokens per 4,096-token epoch**;
   control-window rerun pending (`probe2-run1.json`).
3. KV preflight — **done 2026-11-27: `preflight_kv.py`, deployed config
   `UNDER_RESERVED`, feasible depth 66,272/session**; the 84k admission sweep
   is still gated on the §36 pool fix.
4. `prefill_capacity` sweep — **prepared, not run 2026-11-27**:
   `inkling/tools/c2/engine-probes/sweep/` has the pre-registered arms (2048,
   1024), a fail-closed driver (backup -> deploy -> probe -> verified restore)
   and the analyzer. It needs an exclusive window because each arm is a new
   registration and recompiles the prefill shape (~6.5 min/arm); the kernel
   lane held the GPU lock for every window after probes 1–2.

## Licence summary

Apache-2.0: vLLM, SGLang, MLC-LLM, LMCache, Mooncake, sarathi, DistServe, llumnix, lmdeploy, FlexGen, TGI (at this pin; no HFOIL residue — older forks differ). MIT: llama.cpp, ExLlamaV2, ExLlamaV3, MInference. All safe for close reading and reimplementation; code copying needs the usual attribution. Full sha256 receipts: `NOTES.md`.
