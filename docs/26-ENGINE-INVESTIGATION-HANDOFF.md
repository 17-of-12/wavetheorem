---
status: superseded
owner: engine
superseded_by: docs/46-PROGRAMME-DIRECTION.md
---

# Engine-investigation handoff — start here

**[Deployment-state note, added 2026-11-28:]** the "Deployed program" below
(`9bcdfe18…`) is the state at this handoff's writing (2026-11-26). Current
deployment: `docs/34-DEPLOYMENT-LEDGER.md` (live as of 2026-11-28: `113c95b7…`, since 12:47 UTC).

You are picking up the **engine lane**. We run two lanes in parallel: this one (what other inference engines know
that we do not) and the **kernel/Lean lane** (kernel rewrites, card windows, proofs), which is handled elsewhere and
which you must not disturb. Your job is research, probes, and written findings — not production changes.

Read, in this order:

1. `[project-home]/AGENTS.md` — the hard rules, the host policy, the traps. It is the floor; this
   document only adds what is specific to the engine lane.
2. `[user-home]/Downloads/inkling-r9700-engine-evaluation-handoff.md` — the external landscape, the constraints,
   and the claims we would need to reproduce.
3. `[project-home]/docs/24-ENGINE-IDEAS.md` — the serving-stack survey already done: 16 repos
   cloned and licence-checked, three adoptable ideas, and an explicit "checked and ruled out" list.
4. `[project-home]/docs/25-KERNEL-TECHNIQUES.md` — the kernel-level survey, for context on what the
   other lane is building; do not duplicate its work.
5. `[project-home]/projects/inkling/kernel-autotune/RESULTS.md` §20-§38 — what is actually measured, and
   `[project-home]/docs/15-KERNEL-QUEUE.md` — the live queue, including a table of what the §29-§38
   summary leaves out.

## The system you are reasoning about

One AMD Radeon AI PRO R9700 (gfx1201, 32 GB) on `[gpu-host]`, running Loom — our own engine — as the production service
`loom-serve-gfx12` on port 8402. Four independent agent sessions, 196,608-token ceiling each, FP8 E4M3 KV at
1024 B/position, elastic pool of 28 GiB, weights ~17.6 GB reserved.

- Deployed program: `9bcdfe186111f89a…` (bundle + MoE dead-store fix + the two conv-chain fusions), 5,844,674 B;
  regenerate with `./tools/c2/reproduce_program.sh <outdir> fullc2304`.
- Rollback chain: `472c4e01…` → `8d6a44e7…` → `3037bff8…`, saved on [gpu-host] under `[user-home]/deploy/`.
- Measured today: 4 × 124,436 tokens at 102-105 aggregate decode tok/s after the fusion deploy, wall ~197 s, page faults flat at 50.
- Model-level equivalence of the deployed bundle against its predecessor: **KL exactly 0.0** over 184,000 tokens of
  hard text (`tools/c2/ablation/bundle/kl-arm-2026-11-26/`). That is the bar any future change has to meet.

**The card is shared with the kernel lane.** One GPU-heavy process at a time. A window is requested from the owner,
not assumed; production is stopped for the window through the drop-in mechanism and restored before you report. If
you are unsure whether you hold the card, you do not.

## The rules that bite

- **[gpu-host] is production.** Read-only inspection anywhere. The only things you may do are (a) a paired measurement
  through a scratch package via `bin/serve-variant.sh`, and (b) nothing else. No installs, no builds, no containers,
  nothing on GPU 0 or `[gpu-host]-gpu-api`.
- **Never `find /`.** Name your root. Two agents have burned 20 minutes on this.
- **Scratch lives under `[user-home]/`.** `/tmp` is a 31 GB tmpfs and it has already killed a dispatch with
  `EDQUOT`.
- **Do not run four sessions at ~84,000 depth.** It takes the pool down on any program (empty `/v1/models`, 503
  "model residency is waiting for capacity", 251,776 resident tokens still accounted, VRAM 29.62 GB of 32.6). Use
  32k or 124k. This is an SDK bug we have not yet reported upstream; an issue with the reproduction is on the queue.
- **Paiton is closed source — skip it.** No kernels, nothing to learn at the level we work at.
- **Licences**: every project already cloned is Apache-2.0 or MIT and safe to read closely and to reimplement ideas
  from. Two repos (`rdna4-amd-infer`, `hanw/amd.c`) have **no licence at all** — ideas only, never code. Do not paste
  code bodies into our tree.
- **A pre-registered rule must be computed by a script that was written before the run**, and the report pastes its
  output. Never a mean of means; never a threshold adjusted after seeing data.

## Your first three probes, in this order

These come from `docs/24` and each is cheap and decisive. Write the rule before you run it.

1. **Prefix reuse across sessions** (~10 card minutes). Two sessions, a shared long prefix, ask each for a
   completion, read `cached_tokens`. Our capture is whole-submission with two warm endpoints; SGLang's radix cache
   does longest-prefix match at page granularity with refcount pinning
   (`sglang:python/sglang/srt/mem_cache/radix_cache.py`). Question: does the SDK already share a prefix between two
   independent sessions? If not, that is a scheduling win measured in TTFT, not in kernels.
2. **Chunked prefill / decode fairness** (~20 card minutes). Three decode requests plus one 124k prefill: does the
   prefill starve the decodes? vLLM caps a long prefill's token budget when others wait
   (`vllm:vllm/v1/core/sched/scheduler.py`); our prefill is ~100 s and nothing has measured whether decode is
   interleaved.
3. **KV admission accounting** (script, no card). Preflight the arithmetic: 4 × 196,608 × 16,384 B + weights +
   concurrency-dependent workspace against `memory_bytes`, and refuse an under-reserved deployment *before* the
   service starts instead of dying at 84k. vLLM's profile-then-carve sizing and free-block watermark are the
   reference mechanisms (`vllm:vllm/v1/worker/gpu_worker.py`, `vllm/v1/core/kv_cache_manager.py`). **Done**
   (2026-11-26): `inkling/tools/c2/engine-probes/preflight_kv.py` — the deployed fp8 pool is **16,384 B per
   position** (16 planes × 1,024 B; the 32,768 in this line was the f16 figure, 2x too high), the 4 x 192K
   deployment verdicts are computed, and the measured capacity (1,835,008 tokens at 28 GiB) agrees exactly.

After those, the queue in `docs/24` takes over: ExLlamaV3's content-hash paging and CPU tier, llama.cpp's graph
allocator, and whatever the survey's "medium payoff" list says is worth a second look.

## What "done" looks like for a probe

A record per probe: question, pre-registered rule and its script, the commands, the raw numbers, the verdict, what it
does **not** cover, and a `## Friction` section (unclear directions, surprising defaults, missing tooling). Findings
land in `docs/24` (or a new numbered doc if they outgrow it), not in a scratch file and not in a chat message.

## What you must not do

- Do not deploy anything, change the service's flags, or edit `/opt/loom`.
- Do not touch the kernel lane's in-flight work: `tools/c2/ablation/fullfuse/`, `c2304fuse/`, `moe_pad/`, the bundle
  composition, or `docs/15`'s queue order. If a finding bears on those, write it in `docs/24` and say so.
- Do not re-run a measurement that `RESULTS.md` already records as void, unresolved or deployed. Read the verdict
  column first.

## Where the two lanes meet

The kernel lane is working the `docs/25` top three (intra-block split merge; a 4-bit grouped-scale KV layout; wave32
WMMA in decode) and the two untimed conv fusions. If a serving-stack idea turns out to need a kernel change, hand it
over in writing rather than starting it: the kernel lane owns patchers, the reproduce chain, the emulator gates and
the proof surface, and you will not have those in cache.
