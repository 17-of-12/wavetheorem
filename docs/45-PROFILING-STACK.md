---
status: reference
owner: engine
---

# The profiling stack: what we actually have, verified 2026-12-03

## Why this exists

Every measurement this project has taken of Loom's own service has been taken from
outside the dispatch: HTTP wall clock, a 32-row instrument cap in `loom-benchmark`, or the
rocjitsu emulator, which gives instruction and wave counts but no cycles. That is why the
2026-12-03 scaling window could measure that four rows produce no more throughput than one,
but could not say where inside the 45.9 ms step the time goes.

The HAL dispatch-timestamp recipe itself is already documented in the `loom-optimize` kit (topic
`optimize-loop`, "Profiling"). What this tree had no record of is **which external tools can see a
Loom dispatch at all**, and the verified mechanics on this box — the flag the CLI hides, the
one-server-per-device rule, and the occupancy check that costs ten minutes and answers a question
we had been theorising about.

The reason the survey matters is stated plainly by the ROCprofGUI project
(`pwilkin/ROCprofGUI`, its "HRX profiling" documentation page):

> "Tracer `hrx` for HRX/Loom applications on the native AMD driver, which dispatch PM4 on their
> own KFD user queues and are **invisible to rocprofv3 in every mode**"

`rocprofv3`, `rocprof-compute`, AMD IntelliKit's Metrix/Nexus/Kerncap and any other
rocprofiler-based tool see nothing of a Loom dispatch. That is not a configuration problem; it is
the dispatch path.

## Verified on [strix-host], SDK 0.3.0 (commit e2c41a7), gfx1151

### 1. Static facts from the compile report — works today, no card, no ROCm

```bash
loom-compile PROGRAM.loom --target=amdgpu:gfx1151 --format=amdgpu-hsaco \
  --root=@g_ink_attn_split --output=/tmp/k.hsaco \
  --compile-report=details --compile-report-output=/tmp/k.report.json
```

`target_resources` in the report carries what the residency question needs: final SGPR/VGPR
counts, `occupancy_percent`, `limiting_resource`, spill counts, and the residency tiers.

Measured for `g_ink_attn_split` on gfx1151 (from the deployed attnv2 program):

| field | value |
|---|---|
| SGPR / VGPR final | 70 / **88** |
| occupancy | **100 %** |
| limiting resource | **max_waves** (not registers) |
| spills | 0 |
| residency | required tier 1, best 16, current 16, launchable |

**This refutes the occupancy hypothesis for the 65 GB/s KV rate.** The kernel is at full
occupancy with no spills; the limiter is the hardware wave-slot count. Whatever caps the KV read
path, it is not register pressure and it is not occupancy.

## Two profiling routes, and the cheap one is not the one we built

### Route A — `--print_device_statistics` (per-kernel shares, no reader needed)

The upstream `loom-skills` kit uses this, and the flag is in our `libiree.so` too:

```bash
loom-serve … --print_device_statistics \
             --device_profiling_mode=dispatch-events \
             --device_profiling_flush_interval_ms=100
# --print_device_statistics cannot be combined with --device_profiling_output
```

**Both extra flags are mandatory, and neither is in the kit's docs.** Measured 2026-12-06: without
`--device_profiling_mode=dispatch-events` the server runs the lightweight mode and emits queue rows
only; without a flush interval the profiling ring is **one-shot at exactly 4,096 records**, which
silently yields a table covering 167 ms of a 27-second workload (`far` and `ts2` absent entirely). With
both, the same window reported 15,733 dispatches and 5,924 ms busy. The symptom is a table that looks
complete and is 1 % of the truth — check the dispatch total against the request's token count before
believing any share.

The HAL prints, at shutdown, per dispatched function: count, total and average device time
(`IREE HAL device statistics:`). The kit's `scripts/profile_requests.py` drives the workload
(scenarios `probe`, `pf2k`, `pf8k`, `dec`) and `scripts/profile_stats.py SERVE_LOG REQUESTS_JSON`
renders the table with a family grouping and `ms/token`, excluding host overhead using the
script's own device-busy total. That is the right tool for **share of the step by kernel**, and it
needs no IRPF reader, no flush interval and no ring accounting.

### Route B — IRPF dispatch bundles (per-dispatch timeline)


`libiree.so` (in `$HOME/loom03/bin/`) contains the whole IREE HAL device-profiling subsystem:

```
--device_profiling_mode=…            families include `executable-traces`, `counters`, `counter-ranges`
--device_profiling_output=<path>     the IRPF bundle
--device_profiling_counter, --device_profiling_flush_interval_ms, --device_profiling_filter_*
"AQL dispatch profiling requires GPU extension v5"
```

and `loom-serve` **accepts** the flag although `--help` does not list it:

```bash
loom-serve --device=task --device_profiling_mode=executable-traces \
  --device_profiling_output=/tmp/p.irpf --listen=127.0.0.1:18099
# starts normally; no "unknown flag" refusal
```

The Python package has no reference to it (`grep -r device_profiling site-packages` → 0 hits), so a
grep of the venv is misleading; the flag lives in the C++ runtime.

### 3. One server per device — capture has to happen in a window

Starting a second `loom-serve` against the same `amdgpu://` device while production holds it exits
**1, silently**, after logging the device creation. Reproduced with the production deck unchanged,
so it is not a deck problem:

```
RESOURCE_EXHAUSTED; buffer clone probe failed: Cannot allocate memory; creating device 'amdgpu://…'
exit 1        (no further diagnostic, no bundle created)
```

Consequence: a profiling capture is a **window**, using the same discipline as every other card
window — stop production, start the profiled instance, run the workload, restore, verify the hash.

```bash
# inside a window, after prod is stopped
loom-serve --device=amdgpu://id/… --model=DECK --pool_backing=elastic --memory_bytes=64gib \
  --listen=127.0.0.1:8402 \
  --device_profiling_mode=executable-traces --device_profiling_output=/tmp/step.irpf
```

### 4. Readers

| tool | status | what it gives |
|---|---|---|
| **ROCprofGUI** `pwilkin/ROCprofGUI` | the right reader; needs a Rust 1.93+/Node 22 build, no ROCm | IRPF v2.0 bundles (dispatch timing), loom `*.compile-report.json`, ISA, waves, occupancy, hidden-latency analysis; headless CLI (`cargo run -p profile-core -- <bundle>`) and an MCP server with 31 tools |
| **IntelliKit** `AMDResearch/intellikit` | not applicable to Loom | Kerncap/Metrix/Nexus ride rocprofiler/HSA, which cannot see native driver queues; also needs ROCm, which [strix-host] does not have (`/opt/rocm` absent; the SDK ships only `libiree.so` + `libloomc.so`) |
| **Magpie** `AMD-AGI/Magpie` | not applicable | vLLM/SGLang/Triton evaluation harness, MI300-verified; its one gfx1151 row is bounded to serving qualification with custom ROCm builds |

Hardware **counters** (as opposed to dispatch timing) additionally need a libhrx built from the
non-upstream branches `profiling/executable-traces` and `profiling/counters`. Not available in
0.3.0 from PyPI. Until that build exists, the counter columns have no source and must not be
estimated from other numbers.

## Verified on [gpu-host], SDK 0.3.0 (2026-12-14): `dispatch-events` works, `executable-traces` does not

A window restart of `loom-serve-gfx12` with
`--device_profiling_mode=executable-traces --device_profiling_output=...irpf` exits 1 on [gpu-host]:
`runtime/src/iree/hal/driver/amd/gpu/profile.c:633: UNIMPLEMENTED; unsupported GPU profiling data
families 0x40` (0x40 = the executable-traces family bit). The `Restart=on-failure` unit then
restarted 59 times in 10 minutes before the driver's wait gave up. The working mode is
`--device_profiling_mode=dispatch-events --device_profiling_output=<path>
--device_profiling_flush_interval_ms=100`: per-dispatch device timestamps and durations, which is
what the first [gpu-host] capture used (`loom-optimized:tools/c2/[gpu-host]-profwin-20261214/REPORT.md`).

That capture (4 x 33,390-token prompts, deployed program `113c95b7…`, deck `ab5de9d3…`,
draft_depth 2): 86,837 dispatch records retained with **13,478 dropped** (`IRPF dispatch-events
chunk is TRUNCATED`; the 100 ms flush did not prevent it in the prefill), 91 distinct kernels,
30.73 s of device busy in a 31.26 s span. A clean decode iteration is **1,982 dispatches,
21.43 ms device busy** (span 23.19 ms, 92.4 % busy, median inter-dispatch gap 680 ns):
attention 35.8 %, MoE 31.1 %, dense/mv 20.2 %, norm/other 12.4 %, kv-store 0.5 % of device time.
`g_ink_attn_split_span_l1` alone is 24.3 % (8 calls, 652 µs each). The tail alternates with a
2,114-dispatch drafted iteration whose device busy is 22.56 ms but whose span is 69.7-91.4 ms
(a 45-67 ms device-idle gap inside the step). Prefill (startup + prefill, 30.56 s busy):
MoE 41.0 %, attention 25.8 %, norm/other 23.0 %, dense 9.8 %. Still not available in 0.3.0:
waves/ISA/counters (need the non-upstream libhrx builds).

## The upstream gate suite, and the gap our measurement found

`loom-skills` ships `loom-benchmark/scripts/gates.sh`, whose gates are: `consistency` (prompts run
concurrently must equal the same prompts run alone, **and** repeated greedy runs must be identical),
`agent` (multi-turn tool loop), `golden`/`compare` (vs llama.cpp, near-ties allowed), `sampling`
(temperature 0 == greedy, seeds reproduce), `spec` (drafting preserves undrafted output), `vision`.

Two things about `consistency.py` matter here and are not obvious from its name:

1. **It has a near-tie rule with a documented precedent.** A divergence between two runs that took
   *different paths* (a prefix-cache hit vs a miss, visible as differing `cached_tokens`) is judged
   as a near-tie rather than a failure — the comment cites Bolt-E4B issue #39, "alone miss vs again
   hit on 357 of 361 tokens, gap 0.141". A divergence between two runs on the **same** path is a
   failure.
2. **Its prompts are short** — body slices of ~700-1,600 characters, `max_tokens: 40`. That is the
   scope gap: our own measurement found that at temperature 0 with the prefix cache **disabled**
   (three runs, `cached_tokens = 0`, therefore the same path) the service returns three different
   outputs at 32k while 2k is byte-identical, and the flip lands exactly at the second 4096-token
   prefill epoch. That is precisely case 1's failure mode, and the default gate never reaches the
   depth where it happens.

Consequence for us: `consistency.py` pointed at this service with a long document is a *pre-existing,
upstream-endorsed* form of the test we had to invent, and it should be run before any claim that a
kernel variant is behaviour-preserving. Its short-context default is not evidence of determinism at
depth.

### The trap in Route A: `dropped_records`

Measured 2026-12-06: a `dec` scenario reported **58.9 % device busy** from the statistics table while the
same shape's IRPF bundle showed **95.3-97.8 %**. The histogram had dropped 258,345 of 654,555 dispatches;
retained + dropped equalled the bundle total exactly, and scaling the busy time for the drop reconciled to
within 0.7 %. **Shares (ratios within the retained set) survive; absolute busy fractions do not.** Rule:
if `dropped_records > 0`, reconcile against a bundle before quoting any busy percentage.

## What this unlocks, and what it does not

Unlocks: the per-dispatch split of a 192K decode step, with four rows resident — the measurement that
separates "the KV read path is slow" from "the service serialises its launches".

Does not unlock: cycles per dispatch, TCC/L2 hit rates, or per-wave stalls, without the libhrx
counter build. Do not claim any of those from an `executable-traces` bundle.

## Open items

1. Build ROCprofGUI headless on [strix-host] (Rust + Node, ~1 day) and read a bundle captured in a
   window at 4 × 192K.
2. Add `--device_profiling_mode` support to the window driver so a profiled run is one flag, and the
   restore path is unchanged (it already restores from a trap).
3. Decide whether the libhrx counter build is worth a day: it is the only route to achieved DRAM
   bandwidth per kernel on this platform.

## Friction

- `loom-serve --help` omits `--device_profiling_mode` while the binary accepts it; only `strings
  libiree.so` revealed the subsystem. Cost: two probes and a false-negative conclusion from
  `grep` over the Python package.
- A second instance on a held device exits 1 with no diagnostic beyond a benign-looking
  `RESOURCE_EXHAUSTED` probe warning. Cost: three attempts before a control run isolated it.
- `--compile-report` writes a 2.9 MB JSON for one kernel; read it with a key-filtered script, not
  by eye.
