---
status: reference
owner: engine
---

# 19 — Rocjitsu Qualification (WP-038)

> **Read order.** Sections, top to bottom: qualification on [gpu-host] (what the emulator is and is not) ->
> host policy correction -> the Loom->HSACO->Rocjitsu bridge -> **the correction at the end, which supersedes
> the "dead workgroup costs ~11 instructions" reasoning for the shipped SWA kernel.** The superseded paragraph
> is marked in place rather than deleted, so the trail stays visible.

**Date:** 2026-11-25. **Machine:** [gpu-host] ([ip]). **Status:** all five
WP-038 acceptance items passed. Scripts: `scripts/rocjitsu-qual/`. Artifacts:
`scripts/rocjitsu-qual/artifacts/` (banner, plugin logs, strace, run records,
preset copy).

Rocjitsu (`emulation/rocjitsu` in `ROCm/rocm-systems`) is a CPU-side GPU
emulation toolkit: full ISA **simulation** (LD_PRELOAD KFD interposition, no
physical GPU or kernel module), dynamic binary **translation**, and plugin-based
**instrumentation**. Both gfx1201 cards being in production makes the
simulator our only instrument for instruction/wave-level evidence — this
document records exactly what it can and cannot tell us.

## 1. Pinned commit and isolated build

- **Commit:** `021b351de612ab7c0c5c05f9f417306a04d39128` (repo HEAD, 2026-11-25,
  "fix(rccl): keep DDA under NCCL_LAUNCH_ORDER_IMPLICIT=1 by ordering addon
  launches"). Sparse checkout of `emulation/rocjitsu` + `runtimes/api-headers`.
  `rocjitsu --version` prints the same revision.
- **Prefix:** `[user-home]/rocjitsu-qual` ([gpu-host], home disk). No system
  prefix touched, no `/opt/loom` access, no service changes, `nice -n 19`,
  `-j8` on a 32-core box running production models.
- **Build command:**
  ```
  cmake -S src/rocm-systems/emulation/rocjitsu -B build -G "Unix Makefiles" \
        -DCMAKE_BUILD_TYPE=Release \
        -DRJ_RUNTIME_API_HEADERS_SOURCE_DIR=.../runtimes/api-headers \
        -DCMAKE_CXX_FLAGS="-Wno-error=array-bounds"
  nice -n 19 make -C build -j8     # TMPDIR on the NVMe home
  ```
- **Warnings that matter (both environment-driven, recorded, no source edits):**
  1. [gpu-host] `/tmp` is a 60 G tmpfs shared with other tenants; 8-way GCC
     exhausted it (`error writing to /tmp/cc*.s: Disk quota exceeded`). Fix:
     `TMPDIR=[user-home]/rocjitsu-qual/tmp`.
  2. GCC 15.2 false positive: `-Werror=array-bounds` inside
     `libstdc++ bits/stl_uninitialized.h` while compiling
     `tests/cdna5_instruction_test.cpp` (upstream CI uses GCC 13/Clang). Fix:
     demote only that warning. Everything else still builds warning-clean.
- **Guest toolchain:** the emulator build itself needs no ROCm. The guest
  kernel was compiled with hipcc 7.2 (ROCm 7.2.3) from the *local* docker
  image `capicua25x/vllm-rocm-rdna4:0.28.0-rdna4-rc13` (Ubuntu 22.04 /
  glibc 2.35; host glibc 2.40 runs the binary). `/opt/rocm` was extracted
  read-only into the prefix (`rocm-prefix/`); nothing installed system-wide.
  Note: [gpu-host] has **no** `/opt/rocm` (contrary to the task brief); a system
  `rocminfo` exists but the HSA runtime library does not.

## 2. Kernel and deterministic oracle

Kernel `g_ink_slot_copy` — minimal hand-written equivalent of the fixture
`fixtures/loom/g_ink_slot_to_slot` (task.json launch: grid 3, block 64, wave
32): `dst[i] = bank[i % 384]`, 3072 f32 elements, pure scalar copy, no
arithmetic, so the oracle is bit-exact. `slot_copy.hip` reads `bank.raw`,
launches, writes `dst.raw`, and prints a device banner.

Oracle `oracle.py` is pure Python and independent of the emulator: it
generates the input (seeded Mersenne, distinct non-zero f32s, bank's slots 1–7
are distractor data the kernel must not read), computes the expected bytes from
the raw input, and byte-compares. Expected bytes are never copied from
emulator output.

## 3. Acceptance results (pasted)

**Main run — independent oracle matches bit-exactly:**

```
main check: {
  "got_sha256": "4f75b1f6e2f28817e031c4927ab23bf580c0ee6ffb17eb435e91dc81dc12d9b4",
  "expected_sha256": "4f75b1f6e2f28817e031c4927ab23bf580c0ee6ffb17eb435e91dc81dc12d9b4",
  "n_bytes": 12288, "match": true }
```

**Negative control A — perturb one oracle byte → check rejects:**
`verdict: reject` (byte 512 of `expected.raw` flipped to `0x7f`; `match: False`).

**Negative control B — perturb one input byte → output changes:**
`verdict: changed` (byte 512 of `bank.raw` flipped; re-run rc=0; `dst.raw`
differs from baseline). A run failure or identical output would be recorded as
`fail` / `control-broken`, not `changed`.

**Not on real hardware.** Device banner from the HIP runtime's point of view:

```
DEVICE name=AMD Radeon AI PRO R9700 arch=gfx1201 cus=32 wave=32 lds_kb=64 global_mem_gi=29.9 uuid=36393934626638323538363632633030
```

The uuid decodes to ASCII `6994bf8258662c00` = `hex(7607916237085355008)`,
which is exactly `unique_id` from `configs/gfx1201_r9700.json` — the runtime
is echoing our config, not hardware. Corroborating: `strace -f -e openat` over
the whole run (1402 openats, `artifacts/strace.log`) shows **zero** opens of
`/dev/kfd` or `/dev/dri` (only `/dev/null`, `/dev/random`, `/dev/urandom`,
`/dev/accel`). The interposer's real-`/dev/kfd` path
(`kmd/linux/guest_kfd.cpp:616`) exists only for DBT-guest configs, which we do
not use.

**Per-run records** (`lean-kernel.rocjitsu-qual-run.v1`, one JSON per run, in
`artifacts/records/`): `schema, kind, kernel_id, input_sha256, oracle_sha256,
emulator_commit, preset, verdict` — e.g.

```json
{ "schema": "lean-kernel.rocjitsu-qual-run.v1", "kind": "main",
  "kernel_id": "g_ink_slot_copy",
  "input_sha256": "e60de11b…", "oracle_sha256": "4f75b1f6…",
  "emulator_commit": "021b351de612ab7c0c5c05f9f417306a04d39128",
  "preset": "gfx1201_r9700", "verdict": "pass" }
```

`qual_run.sh` re-runs the whole qualification (main + both controls + strace)
and is the canonical way to reproduce this document.

## 4. Instrumentation: what rocjitsu reports per launch

Answer: **yes, per launch — workgroup counts, waves per workgroup, executed
wave instructions with per-family and per-mnemonic breakdowns — attributable
by `dispatch_id`. No per-launch simulated cycles.**

Enabled via the config `plugins`/`sinks` sections (`docs/plugins.md`); our run
enabled `logging`, `throughput`, `instruction-mix`. Output, `artifacts/plugin-out-main/`:

- **`logging`** — per dispatch: `entry_pc, grid, wg dims, wgs, wfs/wg,
  sgprs, vgprs, kernel name`. Our kernel:
  `[rocjitsu] Kernel #3 dispatch  entry_pc=0x7e6621857500… grid=[192,1,1]
  wg=[64,1,1]  wgs=3  wfs/wg=2  sgprs=128  vgprs=8`.
- **`throughput`** (`rocjitsu.throughput.v2` JSONL) — per completed dispatch:
  `dispatch_id, kernel_name/symbol, grid, workgroup, workgroups,
  waves_per_workgroup, wall_seconds, wave_instructions, mips` plus an
  exclusive 7-family breakdown (`scalar/vector/matrix/lds/global/control/
  other`) each with `instructions, execution_seconds, execution_mips,
  dispatch_mips`. Our kernel: `wave_instructions: 2742` over
  3 wg × 2 waves (≈457 inst/wave — matches the hand count of the unrolled
  16-iteration copy loop).
- **`instruction-mix`** (`rocjitsu.instruction_mix.v1`) — per-dispatch
  mnemonic histogram (e.g. `global_load_b128: 24`, `global_store_b128: 24`),
  plus an aggregate; `complete: true` on clean runs means absence proves
  non-execution.
- **`race`** — data-race detection with disassembly traces (not used here).

Source paths (pinned tree): `lib/rocjitsu/src/rocjitsu/vm/plugins/
kernel_dispatch_info.h` (the per-dispatch struct), `…/logging/plugin.cpp`,
`…/throughput/plugin.cpp` (`emit_record`), `…/instruction_mix/`, and
`…/execution_plugin.h` — the full callback surface: dispatch begin/end,
`onAmdgpuWorkgroupDispatched/Completed(dispatch_id, wg_id)`,
`onAmdgpuWavefrontDispatched/Halted`, per-instruction before/after, memory
routing, barriers, register accesses. Everything is tagged with
`dispatch_id`, so per-kernel and per-launch attribution is first-class;
dead-workgroup cost (workgroups dispatched but contributing no unique output)
is measurable as `workgroups × waves_per_workgroup × wave_instructions`
deltas per launch.

**Not reported:** simulated cycles per launch. The engine has a tick clock
(`simdojo`, `max_ticks`; `exec_mode: "clocked"` per `docs/configuration.md`),
but no plugin record carries a per-dispatch tick span — throughput's
`wall_seconds` is host `std::chrono::steady_clock`
(`throughput/plugin.cpp:56`), i.e. how long the *simulation* took on this
CPU, not how long the kernel would take on silicon. Per-launch simulated
cycles would need a custom plugin (dispatch begin/end hooks are public) or the
gfx1250-only external Perfsim adapter. So: **correctness + instruction-level
activity per launch, yes; timing/cycle attribution, no.**

Two caveats for the dead-workgroup question:
1. **CU count is not silicon-true.** The preset's device struct says
   `simd_count: 128` (64 CUs at 2 SIMD/CU), the topology instantiates
   4 SE × 16 CU = 64, but the runtime banner reports `cus=32` (simulated
   sysfs publishes `simd_count`; the ROCm runtime's CU derivation divides
   differently). None of these equals the physical R9700. Occupancy- and
   wave-scheduling-sensitive conclusions need cross-checking against the
   real cards before being treated as hardware evidence.
2. **`hipMemcpy` is a GPU dispatch in this stack.** The runtime's
   `__amd_rocclr_copyBuffer` kernels show up as dispatches #1/#2/#4 alongside
   our #3 — per-launch counts include runtime-generated work. Filter by
   `kernel_name` when attributing.

## 5. Upstream test sanity (bounded)

The full upstream suite is 18,778 tests (not run — hours on a production
box). The targeted subset covering everything this qualification touches:

```
ctest -R "ExecutionPluginTest|R9700|ThroughputPlugin|InstructionMix|KernelLogging|PluginLoaderTest|ConfigLoaderTest" -j8
→ 100% tests passed, 0 tests failed out of 245   (5 skipped: need device kernels)
```

including `SysfsTopologyTest.R9700PublishesComputeIpDiscoveryVersions`.

## 6. What is left before WP-038 can be marked done

1. Backlog status flip (docs/03, docs/13) — acceptance criteria 1–5 are met.
2. WP-038b: same kernel + controls on `configs/gfx1151.json`.
3. Adapter integration behind our runner (launch contract, record ingestion).
4. If cycle-level evidence becomes necessary: custom plugin on
   `onAmdgpuDispatchExecutionBegin/End` in clocked mode, or Perfsim; and
   resolve the CU-count mismatch (§4 caveat 1) against a real-card
   `rocminfo`/sysfs reading.

## Host policy, corrected (2026-11-25)

Two things in the qualification run above were wrong about the environment, and one of them was a
mistake of judgement worth recording.

**[gpu-host] has no `/opt/rocm`.** The earlier note that it did was wrong; the run found none. That did not
block the build (the emulator needs no ROCm) but it is now stated correctly rather than inherited.

**The build should not have been done on [gpu-host] at all.** [gpu-host] is a production inference host: 119 GB of
RAM, most of it committed to two live `loom-serve` services on one unified-memory GPU, and the only
service an agent may touch there is loom. A `-j8` C++ build plus a 25 GB tree (20 GB of extracted ROCm
user-space, 4.4 GB of build) is exactly the kind of load that must not run next to serving inference. It
completed without incident and the tree has been deleted, but the rule is now explicit:

| host | role | what is allowed |
|---|---|---|
| **[gpu-host]** ([ip]) | production: `loom-serve-gfx12` (Inkling), `loom-serve-qwen35`, `[gpu-host]-gpu-api` | read-only inspection (ssh BatchMode). No builds, no containers, no benchmarks, no service changes. The one exception is loom itself, and only as the owning workflow directs. |
| **[emulator-host]** (localhost) | development, proof work, **the emulator** | everything: builds, Rocjitsu, Lean, tests. 16 cores, 60 GB RAM (~34 GB free), 705 GB disk, no ROCm, no gfx1201 (it has a Phoenix1 iGPU at `/dev/kfd`, unused by the emulator). |

The emulator relocates cleanly because it is CPU-side: it needs the pinned source, ROCm *user-space* for
the guest (extracted from a container image, not installed), and nothing from the host GPU. That is also
why it is the right instrument while both real cards are in production.

## What Rocjitsu is and is not, for our purposes

From the [gpu-host] run, plainly:

- **Correctness oracle**: yes. Deterministic runs of real code objects, an independent byte-level oracle,
  negative controls that fail, and no possibility of falling through to silicon (the interposer's
  real-device path is DBT-guest-only, and `strace` shows zero opens of `/dev/kfd` or `/dev/dri`).
- **Per-launch activity**: yes. The `logging`, `throughput` and `instruction-mix` plugins give, keyed by
  `dispatch_id`: grid and workgroup dims, workgroup count, waves per workgroup, `wave_instructions`, a
  seven-family instruction breakdown, and a mnemonic histogram where `complete: true` makes absence an
  actual proof of non-execution. Dead-workgroup questions are answerable with this and no card.
- **Cycle timing**: no. The tick clock exists (`max_ticks`, `exec_mode: "clocked"`) but no record carries a
  tick span; `wall_seconds` is host steady-clock, i.e. simulation time. Cycles would need a custom plugin
  on the public hooks, or the gfx1250-only Perfsim adapter. **Any speedup claim still needs a real card.**
- **CU count is not silicon-true**: the config says 128 SIMDs/64 CUs, the runtime banner says 32 CUs,
  neither matches a physical R9700. Occupancy-sensitive conclusions must be cross-checked on hardware.

## 7. Venus addendum: setup and how to re-run (2026-11-25)

Per the host policy above, the emulator was stood up on **[emulator-host]** (localhost; 16 cores, 60 GB RAM,
705 GB on `/`, no ROCm, no gfx1201 — a Phoenix1 iGPU at `/dev/kfd`, unused by the emulator).
All five acceptance items were reproduced. `ssh` to [gpu-host] was not used.

**Pins.** Source: same commit `021b351de612ab7c0c5c05f9f417306a04d39128` (sparse/partial clone of
`ROCm/rocm-systems`, subtrees `emulation/rocjitsu` + `runtimes/api-headers`; `rocjitsu --version`
prints it). Guest ROCm: the [gpu-host] image `capicua25x/vllm-rocm-rdna4` is local to [gpu-host], so [emulator-host]
uses the upstream equivalent **`rocm/dev-ubuntu-24.04:7.2.3` @
`sha256:8ab378c7264c7e15496f548392c518a6b2feeb322d6233364c6c2ebc8e7ffb42`** (same ROCm 7.2.3
user-space, hipcc 7.2). `/opt/rocm` in the image is a symlink chain
(`/opt/rocm -> /etc/alternatives/rocm -> /opt/rocm-7.2.3`) that `docker cp` cannot follow; the real
directory is extracted read-only into the prefix.

**Prefix.** `[user-home]/rocjitsu-[emulator-host]` (`src/`, `rocm-prefix/rocm` 2.9 GB + `rocm-prefix/
host-libs`, `build/` 4.2 GB, `guest/`, `records/`, `tmp/` as `TMPDIR`). No system paths, no `/tmp`
(it is a 31 GB tmpfs, already 63 % used).

**Build.** [gpu-host] recipe verbatim (`Release`, `-DRJ_RUNTIME_API_HEADERS_SOURCE_DIR=…/api-headers`,
`-DCMAKE_CXX_FLAGS="-Wno-error=array-bounds"`, `-j8`, `nice`). Measured on [emulator-host]: **21 min 03 s
wall, peak RSS 3.68 GB** (GCC 15.2, same as [gpu-host]).

**Three [emulator-host]-specific findings** (all handled in `setup-[emulator-host].sh`, none of them emulator bugs):

1. **Host libs.** The extracted toolchain needs `libxml2.so.2`, `libicu{uc,data}.so.74`,
   `libpython3.12.so.1.0`; Ubuntu 26.04 ships incompatible versions, so those exact files are
   extracted from the image into `rocm-prefix/host-libs/` and prepended to `LD_LIBRARY_PATH`
   (only when the directory exists — [gpu-host] behaviour unchanged).
2. **`--offload-arch=gfx1201` is required at guest-compile time.** On a host with no detectable
   GPU, `hipcc` defaults to `gfx1103`. A `gfx1103` code object **segfaults the runtime** under the
   gfx1201 emulator (the runtime hands the guest binary's `.rodata` kernel-name string to the launch
   path as the function object; crash in `libamdhip64.so.7`). The emulator itself is fine: both
   runtime `copyBuffer` dispatches complete with the same 1832 inst/wave as [gpu-host]. [gpu-host]'s vllm
   image evidently targeted the right arch by default; here the target is explicit (parameterised
   `GFX_TARGET`, default `gfx1201`). The failed first attempt is retained at
   `[user-home]/rocjitsu-[emulator-host]/records/run-main--20261125T165329Z.json`.
3. **The `instruction-mix` `complete` summary is not emitted on this exit path.** The summary
   record (the one carrying `complete`) is written in `onShutdown`, which the KFD interposer never
   triggers: `shutdown_plugin_group` is called only from `rj_vm_load_plugins` / `rj_vm_destroy_
checked` / `rj_vm_run` (`rj_vm.cpp`), and the interposer tears the VM down with the process. The
   [gpu-host] log has no summary line either. Per-dispatch records are still final (a dispatch is
   recorded only once completed), so on a clean run absence from a dispatch's histogram is still
   proof of non-execution for that dispatch.

**Acceptance ([emulator-host], 2026-11-25).** `QUAL=[user-home]/rocjitsu-[emulator-host] bash
scripts/rocjitsu-qual/qual_run.sh` → main **pass** (`got_sha256 = expected_sha256 = 4f75b1f6…9b4`,
`n_bytes=12288`; input `e60de11b…` — identical SHAs to the [gpu-host] run), negative-oracle-perturb
**reject**, negative-input-perturb **changed**, strace **950 openat, 0 × `/dev/kfd`, 0 × `/dev/dri`**
(confirmed). Records in `artifacts/[emulator-host]/records/`. The main run's `g_ink_slot_copy` dispatch
reports **exactly the [gpu-host] counters**: `wgs=3 wfs/wg=2 vgprs=8`, `wave_instructions=2742`,
families scalar 234 / vector 1380 / global 210 / control 918 — the emulator reproduces the same
instruction stream on a different machine.

**Item 6 — per-launch counters and dead workgroups.** Three bounded runs of a grid-parameterised
variant of the kernel (`slot_copy_grid`, `… bank.raw dst.raw [grid] [live_wgs]`; `live_wgs≥0`
means workgroups `[live_wgs, grid)` return immediately, and the grid-stride step uses `live_wgs` so
the live workgroups still cover the array — all three outputs oracle-exact): baseline (grid 3),
live9 (grid 9, all live), dead6 (grid 9, 6 dead WGs). Counters for the kernel dispatch each run
(`artifacts/[emulator-host]/exp/exp-counters.json`):

| run | wgs | wfs/wg | wave_instructions | /wave | scalar | vector | global | control | wall (host sim, µs)¹ |
|---|---|---|---|---|---|---|---|---|---|
| baseline (3 live × 16 iters) | 3 | 2 | 2814 | 469.0 | 282 | 1380 | 216 | 936 | 782 |
| live9 (9 live × 6 iters) | 9 | 2 | 3258 | 181.0 | 462 | 1452 | 264 | 1080 | 888 |
| dead6 (3 live × 16 iters + 6 dead) | 9 | 2 | 2946 | 163.7 | 354 | 1380 | 228 | 984 | 977 |

¹ Wall time is host simulation time and varies run to run (scheduling);
instruction counts are bit-stable across re-runs. `logging` also reports
`sgprs=128 vgprs=8` for all three; matrix/lds/other = 0.

**Answer, plainly.** (a) Per launch, these plugins give, keyed by `dispatch_id`: grid/wg dims,
`wgs`, `wfs/wg`, `sgprs`/`vgprs`, `wave_instructions`, the 7-family breakdown, and a per-mnemonic
histogram — enough to attribute **per-dispatch** dead workgroup cost. (b) A workgroup that exits
immediately **still costs dispatch work**: the dead6 delta over a 3-live baseline is +132
`wave_instructions` (12 dead waves → **≈11 instructions per dead wave**: kernel prologue +
`S_ENDPGM`) and +195 µs of host simulation wall time. (c) The cost **is separable, but only
marginally**: the stock plugins record per-dispatch totals, never per-workgroup, so a dead workgroup's
cost is the *difference between two dispatches* with identical live-work configuration — not a field
in any single record. Per-workgroup attribution would need a small custom plugin on the public
`onAmdgpuWorkgroupDispatched/Completed(dispatch_id, wg_id)` hooks. And per the main document,
`wall_seconds` is simulation time: the instruction deltas are the silicon-meaningful part.

**What [emulator-host] cannot do that [gpu-host] could.** Nothing emulator-wise — the emulator is CPU-side and the
results above are identical. What [emulator-host] lacks is the **silicon cross-check**: [gpu-host] hosts the two
production gfx1201 cards, so the CU-count mismatch (config 64 CUs vs banner 32) and any
occupancy-sensitive conclusion can be checked there with a read-only `rocminfo`/sysfs read; [emulator-host]
has only the Phoenix1 iGPU (no ROCm, no gfx1201). Any speedup claim still needs a real card, as
before.

**Re-running everything** (idempotent; safe to re-run at any time):

```bash
# 1. stand up (skips clone/extract/build when current; ~21 min first time)
scripts/rocjitsu-qual/setup-[emulator-host].sh

# 2. qualification: main + both negative controls + strace
QUAL=[user-home]/rocjitsu-[emulator-host] bash scripts/rocjitsu-qual/qual_run.sh

# 3. run one kernel manually (plugins on; grid 9 with 6 dead workgroups).
#    Plugins/sinks come from the config JSON only - no CLI flags. The
#    config from step 2 sinks logs to $P/guest/plugin-out/, which must
#    pre-exist (the sink does not create it - it only warns).
P=[user-home]/rocjitsu-[emulator-host]
rm -rf $P/guest/plugin-out && mkdir -p $P/guest/plugin-out
cd $P/guest/work
LD_LIBRARY_PATH=$P/rocm-prefix/rocm/lib:$P/rocm-prefix/host-libs \
  timeout 300 $P/build/tools/rocjitsu/rocjitsu \
  --config $P/guest/config-gfx1201_r9700-plugins.json \
  -- $P/guest/slot_copy_grid bank.raw dst.raw 9 3
# plugin logs are now in $P/guest/plugin-out/
```

The item-6 experiment runner lives at `$P/guest/run_experiment.sh` (regenerates
`exp-counters.json`); the grid variant kernel is generated by `setup-[emulator-host].sh` from
`slot_copy.hip` (kernel gains `live_wgs` arg + early `return`; stride from `live_wgs`).

## Do we need ROCm installed on [emulator-host]? No (decision, 2026-11-25)

The [emulator-host] setup needs **no system ROCm and no GPU**: the guest toolchain (HIP/HSA runtime, headers, device
bitcode) is extracted read-only from `rocm/dev-ubuntu-24.04:7.2.3` into the prefix, and the emulator is
pure CPU. That was measured, not assumed - the whole qualification runs from a 7.7 GB prefix.

Two things we therefore do not do yet:

- **No system ROCm install.** Ubuntu 26.04 is not a ROCm-supported target; the supported path would be a
  packaging fight for a capability the container path already provides. If a host-level `hipcc`/`rocminfo`
  ever becomes convenient, add it then - the extracted prefix and the system install do not conflict.
- **No BIOS aperture change.** Our fixtures are kilobytes to a few megabytes; the Phoenix1 iGPU can reach
  them through GTT with the stock aperture. A 4-8 GB UMA carve-out buys nothing at this size, and GTT sizing
  is a kernel parameter rather than a BIOS one anyway.

What the local iGPU *could* buy, if we ever want it: a second execution backend for cross-checking the
emulator (a gfx1103 code object on real silicon versus an emulated gfx1201 run is a useful differential, and
it catches emulator bugs, not performance). Timing on gfx1103 is **not** a proxy for gfx1201 - different
architecture generation, different CU/L2 geometry - so any number from it is a relative filter at best. If
that day comes, run the same container image with `--device /dev/kfd --device /dev/dri` rather than
installing ROCm on the host.

## Measured: what a dead workgroup costs

Three runs of the copy kernel, identical output, differing only in grid shape and how many workgroups exit
immediately ([emulator-host], `artifacts/[emulator-host]/exp/exp-counters.json`):

| run | wgs | waves/wg | wave_instructions | per wave | load/store families |
|---|---:|---:|---:|---:|---|
| baseline | 3 | 2 | 2814 | 469.0 | 216 global, 1380 vector |
| 9 live | 9 | 2 | 3258 | 181.0 | 264 global, 1452 vector |
| 9 with 6 dead | 9 | 2 | 2946 | 163.7 | 228 global, 1380 vector |

Six dead workgroups (12 dead waves) add **132 wave instructions**, about **11 per dead wave** - a prologue and
`S_ENDPGM`, with the histogram confirming zero loads and zero stores. So a dead workgroup is real but cheap:
roughly 2% of a live workgroup's instruction count here.

**Consequence for the SWA span grid shrink (docs/15 item 1):** as written here, this reasoning is wrong for
that kernel - see the correction at the end of this file. The copy kernel's dead workgroups exit; the shipped
SWA kernel's out-of-range workgroups store sentinels through the whole span, so they do execute.

**Superseded paragraph, kept for the trail:** eliminating 128 dead z-workgroups per span
does not remove instruction work, because they mostly do not execute any. What changes is how many waves the
scheduler has to place - 2048 workgroups at 2.67 waves per step against 1024 at 1.33. That is a queuing
effect, and the emulator can count the waves but cannot time them. **The payoff is decidable only on
hardware**, which is exactly what the earlier "no idle card" note meant. The proof and the variant are still
worth having - they make the change legal and one measurement away from a decision - but nobody should quote
a number from them.

## Addendum: Loom -> HSACO -> Rocjitsu bridge (2026-11-25)

Until this point the emulator only ran hand-written HIP kernels, so it could
not count waves for a kernel we actually ship. The bridge
(`scripts/rocjitsu-qual/loom-bridge/`, README there) closes that gap:
`loom-compile` produces an HSACO from real Loom IR, a generic HIP harness
loads and launches it under the emulator, and the plugin counters attribute
the dispatch by kernel name.

**Working invocation** ([emulator-host]; prefix `QUAL=[user-home]/rocjitsu-[emulator-host]`;
measured costs in parentheses):

```bash
# compile (~0.1 s warm even for the 86k-line full-model modules)
[user-home]/loom/.venv/bin/loom-compile <module>.loom \
  --target=amdgpu:gfx1201 --format=amdgpu-hsaco --root=@<entry> \
  --output=<out>.hsaco --compile-report=details --compile-report-output=<out>.report.json

# build the generic harness (once)
QUAL=$QUAL bash scripts/rocjitsu-qual/loom-bridge/build_harness.sh

# run one spec under the emulator (slot_copy ~1 s wall; SWA span 12-17 s wall)
QUAL=$QUAL bash scripts/rocjitsu-qual/loom-bridge/run_bridge.sh <workdir> <spec.json> 300
```

No reader-specific pins were needed: both the reduced slot-copy fixture and
the SWA span kernel compiled first-try with the launch config unresolved
(`workgroups(%spans, …)` — the grid is supplied at launch by the harness).
The compile report's `status` is `{"code": 0, "name": "OK"}` for all three.

**What the harness does.** `harness.cpp` (generic; kernel name, grid, block,
and every argument come from a JSON spec — a new kernel needs a new spec
file, not new C++): `hipInit`/`hipSetDevice`/`hipGetDeviceProperties` (the
banner under the emulator), `hipModuleLoadData` on the HSACO bytes,
`hipModuleGetFunction`, pack the argument slots (loom/IREE amdgpu ABI: one
slot per argument, i64 scalars and device pointers), allocate device memory
per buffer arg, `hipMalloc`/`hipMemcpyHtoD` inputs, `hipLaunchKernelGPFn`,
`hipMemcpyDtoH` output-role buffers, write raw bytes. Named errors on
stderr (`error=<name>`), exit codes 2/3/4/5 for missing symbol / missing
HSACO / spec error / HIP error.

**Counter fields.** Per dispatch, keyed by `kernel_name`/`dispatch_id`
(`plugin-out/` JSONL): `logging` — `entry_pc`, `grid`, `wg`, `wgs`,
`wfs/wg`, `sgprs`, `vgprs`. `throughput.v2` — `workgroups`,
`waves_per_workgroup`, `wave_instructions`, `wall_seconds` (host
simulation time, not silicon), `mips`, and the 7-family
`scalar/vector/matrix/lds/global/control/other` breakdown (each with
`instructions`, `execution_seconds`, `execution_mips`, `dispatch_mips`).
`instruction-mix.v1` — per-mnemonic execution counts +
`unique_mnemonics`. Observed quirk: the recorded `grid` field is
`[block_x, grid_y, grid_z]` (x holds the *block* x) in both `logging` and
`throughput` — the `wgs`/`workgroups` and instruction fields are unaffected.

**Slot-copy sanity (shipped fixture, not the hand-written one).** The
reduced `g_ink_slot_copy` from `fixtures/loom/g_ink_slot_to_slot.reduced.loom`
(sha256 `69929c56…db375`) compiles to a 9,184-byte HSACO (entry
`g_ink_slot_copy`) and runs byte-exact through the emulator: the written
region (dst slot 1 — this is the specialized ss=0/ds=1 kernel; it writes a
strict subset of dst, see the fixture's reference.py) equals the oracle's
bank slot 0, `sha256 92a9a452…`, and one perturbed input byte propagates to
the output. Counters: 3 wg × 2 waves, `wave_instructions=129`
(~21/wave), families scalar 48 / vector 15 / global 18 / control 48, 21
unique mnemonics. `test_loom_bridge.py` reproduces all of this (compile +
run + oracle + counters + perturbation) in ~0.3 s and is the test for the
bridge.

**SWA span: base vs variant, measured.** The grid-shrink question from the
dead-workgroup section ("2048 workgroups at 2.67 waves per step against 1024
at 1.33 … nobody should quote a number from them") is now answerable with
the *actual* kernel. `g_ink_attn_split_swa_span` from the two full-model
modules — base `llm.s256.loom` (sha256 `cc5fabc1…451218c`) and variant
`llm.swaz128.loom` (sha256 `55269bd2…0c2f22`) — differ in exactly one
line of the kernel (launch config `z: 256 -> 128`; bodies byte-identical)
plus host-driver L1 launches, so any counter delta is attributable to the
removed workgroups. Both compiled first-try (13,296-byte HSACOs, identical
code size — the body is the same). Run through the bridge at
`tokens=256, spans=1, swa_off=0` (a full 256-token span: length=256,
start=0, `s_eff` maxes at 33, so every z-workgroup above sp=32 is
sentinel-only in both variants), 9 deterministic input buffers sized from
the kernel's `buffer.view` declarations (~820 MB, dominated by `po`'s
`[256]x24x256x32x4xf32`):

| | base (z=256) | variant (z=128) | delta (base − variant) |
|---|---:|---:|---:|
| workgroups | 2048 | 1024 | 1024 |
| waves/workgroup | 3 | 3 | — |
| total waves | 6144 | 3072 | 3072 |
| `wave_instructions` | 202,807,296 | 146,390,016 | **56,417,280** |
| per wave | 33,009 | 47,653 | — |
| scalar | 76,986,624 | 45,646,080 | 31,340,544 |
| vector | 53,717,760 | 47,195,904 | 6,521,856 |
| global | 16,201,728 | 9,879,552 | 6,322,176 |
| control | 55,901,184 | 43,668,480 | 12,232,704 |
| matrix / lds / other | 0 | 0 | 0 |
| wall (host sim, s)¹ | 14.57 | 10.04 | 4.53 |

`logging`: `sgprs=128 vgprs=144` for both; `unique_mnemonics=61`;
`dispatch_id=3` in both runs (dispatches 1/2 are the runtime's
`copyBuffer`). ¹ host simulation time — the instruction deltas are the
silicon-meaningful part.

**Reading.** The base's extra 1024 workgroups (sp 128..255) do no key work
in this workload; each still pays the full 64-quad outer loop: liveness
check, the four unconditional q/r loads per quad, and the sentinel stores
to `pm/pl/po`. That costs **56,417,280 wave instructions total — 54,704 per
dead workgroup (18,365 per dead wave)**, i.e. the base spends **38.5% more
wave instructions** than the variant on work that writes only sentinel
values. Per dead *workgroup* this dwarfs the 11 inst/wave of the
hand-written copy-kernel experiment, because here "dead" means
sentinel-storing through the whole span, not an early `return`. Two
caveats carry over from the main document: `wall_seconds` is simulation
time (31% lower for the variant here, same direction, not a silicon claim),
and the figure is for one workload shape — a 256-token span with
start=0; the per-dead-workgroup cost scales with span length (the outer
loop is `length/4` quads). What changes with the variant is also the number
of waves the scheduler must place (6144 vs 3072), which is the part the
emulator counts but cannot time.

**Artifacts** (`scripts/rocjitsu-qual/artifacts/loom-bridge/`): both SWA
HSACOs, both runs' plugin logs, `swa-counters.json`
(`lean-kernel.rocjitsu-qual-loom-bridge.v1`), and the slot-copy HSACO.
Re-running: the commands above; the bridge test is
`QUAL=$QUAL python3 scripts/rocjitsu-qual/loom-bridge/test_loom_bridge.py`.

## Correction: the SWA grid shrink does remove instruction work (2026-11-25)

The section above generalised from a hand-written copy kernel whose dead workgroups exit immediately (~11
wave-instructions each). The shipped kernel does not behave that way, and the Loom->HSACO bridge measured it
on the real body, base versus variant, one line different (`%cS` 256 -> 128):

| | base (z=256) | variant (z=128) | delta |
|---|---:|---:|---:|
| workgroups | 2048 | 1024 | -1024 |
| waves | 6144 | 3072 | -3072 |
| wave_instructions | 202,807,296 | 146,390,016 | **-56,417,280 (-28%)** |
| scalar / vector / global / control | 77.0M / 53.7M / 16.2M / 55.9M | 45.6M / 47.2M / 9.9M / 43.7M | -31.3M / -6.5M / -6.3M / -12.2M |

The extra 1024 z-workgroups at `sp >= s_eff` are not idle: they run the body and store sentinels across the
span, about 54,700 wave-instructions per workgroup, and `g_ink_attn_combine` never reads those stores (it
loops `[0, s_eff)`). So the shrink removes **28% of this kernel's wave instructions**, not just queuing.

What this does and does not settle: it is instruction-count evidence, which is real work removed. It is not a
timing. The paired hardware run in the measurement plan is still what decides - and the prior should now be
that the change wins, not that it might.

**Fidelity of the local compile - corrected 2026-11-25.** [gpu-host]'s production `loom-serve` runs
`/opt/loom/venv03/bin/loom-serve`, i.e. **`hrx_loom 0.3.0`**. The `0.2.0` I quoted earlier came from
`/opt/loom/venv`, a stale second venv that no service uses. Venus has 0.2.0 installed, so **every emulator count
so far describes a 0.2.0 code object, not the shipped one**; install 0.3.0 on [emulator-host] and re-count before quoting
a number as production. What still holds: same `llm.loom` hash, same `amdgpu:gfx1201` target. That does not prove the local HSACO is
bit-identical to the shipped one, but it rules out the obvious ways it could differ. A per-kernel build bundle
exported from the serving host would close that gap exactly; nothing on [gpu-host] currently stores one - the
`~/.cache/loom` there holds only document/publication metadata (24 KB, no `.hsaco`), and the model package has
no compiled artifacts either, so the production side compiles in memory at startup.

## The t==1 sibling kernel and the differential gates (2026-11-25)

The span-path shrink was measured above, but the deployed program's `t==1`
sibling `g_ink_attn_split_swa` (single decode token, around line 22385 of
the deployed program) carries the **identical** `%cS = 256` dead-group
structure and was left out of the original patch (flagged as follow-up in
`inkling/tools/c2/ablation/swa_z128/NOTES.md`). It is now patched and
measured through the same bridge, and both kernels passed a base-vs-variant
differential gate under the emulator.

**Shape verification (before patching).** From the sibling's body in the
deployed program: same `%cS = 256` config z-extent with
`kernel.launch.config workgroups(%tokens, %cKH, %cS)`; same window
constants (`%cWIN1 = 1023`, `%cWIN = 1024` in place of the span kernel's
`%cEXT`, `%cRING = 1040`, ring view `1040x8x32x4xf16`, rel-bias
`1024x16xf32`); same `s_eff = min((n_keys+7)/8, 256)` with `n_keys`
assumed in `[1, 1024]`, so the same bound `s_eff <= 128` applies
(spanNeed_bound, tight at 1024). One structural difference: its dead
workgroups (`sp >= s_eff`) take an early `scf.return` and store
**nothing** - the span kernel stores neutral sentinels instead. The
`Lark.SwaSpanPartition` proof (commit 5161dc6) covers both: workgroups at
`sp >= s_eff` own no key in either kernel, so removing them removes no
computed key and no store the combine kernel reads.

**The patch.** `inkling/tools/c2/ablation/make_swa_zext.py` now takes
targets (`span`, `t1`, or both) and keeps every fail-closed property
(deployed-sha pin, exactly-one probes per kernel section, golden global
counts 11-N/0+N, decoy kernel untouched, `--selftest`). The span-only
output is byte-identical to the pinned `55269bd2...` variant. New variant
from the deployed base `3037bff8...`: `llm.swaz128-both.loom`,
sha256 `d837b610a044bde5552ac7a6f4a221dcfdf0128c897c73cba839f6b2db6a1d73`
(6,054,850 bytes, 2 lines changed: the two config `%cS` constants).
Reproducible via `./tools/c2/reproduce_program.sh <outdir> swa-z128-both`.

**Counters** (emulator, same shapes as the span table unless noted):

| | base (z=256) | variant (z=128) | delta |
|---|---:|---:|---:|
| kernel | `g_ink_attn_split_swa` | same | |
| launch | tokens=1, pos=1023 (n_keys=1024, s_eff=128) | same | |
| workgroups | 2048 | 1024 | 1024 |
| waves/workgroup | 3 | 3 | - |
| `wave_instructions` | 3,406,848 | 3,287,040 | **119,808 (3.5%)** |
| scalar | 669,696 | 626,688 | 43,008 |
| vector | 1,449,984 | 1,434,624 | 15,360 |
| global | 221,184 | 199,680 | 21,504 |
| control | 1,065,984 | 1,026,048 | 39,936 |
| wall (host sim, s) | 0.303 | 0.263 | 0.040 |

The t1 delta is small because its dead workgroups exit at the top of the
body (39 wave-instructions per dead wave) - the span kernel's dead
workgroups instead pay the full 64-quad outer loop plus sentinel stores
(18,365 per dead wave). Same mechanism, different dead path. At the
maximal shape (pos=1023) *every* `sp < 128` workgroup is live, so the
removed half is entirely dead; at shorter positions `s_eff < 128` and the
variant keeps more workgroups live than the base - the bound always holds.

**Differential gates (emulator correctness, both kernels).** The harness
gained an optional per-buffer `init` fill (0x5A) so regions the kernel
never touches are deterministic. For each kernel, base and variant ran
under the interposer on identical deterministic inputs
(`loom-bridge/gen_swa_inputs.py`): span at tokens=256/spans=1/length=256
(same shape as the counter runs), t1 at tokens=1/pos=1023 (maximal).
`loom-bridge/check_swa_diff.py` then checks, per output buffer:

- **span**: `sp < 128` byte-identical base vs variant and written;
  `sp >= 128` base == the exact sentinel pattern (`pm=-FLT_MAX`, `pl=+0.0`,
  `po=+0.0`) and variant == the init fill (never written). PASS.
- **t1**: `pm/pl/po` byte-identical base vs variant in full; the
  `sp >= 128` half is the init fill in both (never written at s_eff=128).
  PASS.

The HSACOs are byte-identical between base and variant for both kernels
(the config z-extent is host-side; the span pair also matches the
committed `swa_base/variant.hsaco`, `e05ce345...`). Records:
`swa_span_diff.json`, `swa_t1_diff.json`, `swa_t1_diff.hsaco`, and the
`swa_{span,t1}_diff_{base,variant}-logs/` plugin logs in
`scripts/rocjitsu-qual/artifacts/loom-bridge/`; `swa-counters.json` now
covers both kernels (`span` and `t1` sections).

Re-running either pair:

```bash
QUAL=[user-home]/rocjitsu-[emulator-host] \
  scripts/rocjitsu-qual/loom-bridge/run_swa_pair.sh <span|t1> \
    <base_program.loom> <variant_program.loom> <artifact_prefix>
# span:  llm.s256.loom  vs llm.swaz128.loom        (prefix swa_span)
# t1:    llm.s256.loom  vs llm.swaz128-both.loom   (prefix swa_t1)
```
then `check_swa_diff.py` as printed at the end of the run. The span
counter numbers above are reconfirmed by these fresh runs
(202,807,296 / 146,390,016 wave instructions, host-sim wall
16.0 s / 13.1 s - wall is host timing noise; instruction counts are
exact).

## Re-count under the production SDK 0.3.0 (2026-11-25)

The fidelity note above said every emulator count so far described a
0.2.0 code object, not the shipped one (production runs
`hrx_loom 0.3.0`). 0.3.0 is now installed on [emulator-host] at
`[user-home]/loom-0.3.0/.venv/bin` alongside 0.2.0, and both SWA
kernels were re-compiled and re-counted under it.

**Method, unchanged.** `run_swa_pair.sh` already takes the compiler from
`LOOM` (default 0.2.0); the re-count is the identical flow with
`LOOM=[user-home]/loom-0.3.0/.venv/bin/loom-compile` and fresh artifact
prefixes `swa_span_030` / `swa_t1_030` (the 0.2.0 logs and diff records are
untouched). Same programs (base `llm.s256.loom` `cc5fabc1…`, span variant
`llm.swaz128.loom` `55269bd2…`, t1 variant `llm.swaz128-both.loom`
`d837b610…`), same launch shapes, same deterministic inputs. The
0.2.0 records were taken from `llm.s256.loom`; the deployed base
program `guarded.loom` (`3037bff8…`) carries the same kernels - its
span and t1 roots compile under 0.3.0 to the very same `e05ce345…` /
`0a64f552…` HSACOs. Both
differential gates re-PASS under 0.3.0 (`swa_span_030_diff.json`,
`swa_t1_030_diff.json`).

**Flags and format names: no change, no refusals.** `loom-compile --help`
is byte-identical between the two venvs; `--format=amdgpu-hsaco`,
`--target=amdgpu:gfx1201` and `--root=@<kernel>` are accepted verbatim (the
exact `run_swa_pair.sh` invocation, no report flags, and the full docs/
README invocation with `--compile-report=details`), all eight compiles
return status `{"code": 0, "name": "OK"}` in ~0.1 s. Nothing was refused or
renamed.

**HSACO bytes: identical across SDK versions.**

| kernel | SDK | size (B) | sha256 |
|---|---|---:|---|
| `g_ink_attn_split_swa_span` (base and variant) | 0.2.0 | 13,296 | `e05ce3452958…de7becbc0` |
| | 0.3.0 | 13,296 | `e05ce3452958…de7becbc0` |
| `g_ink_attn_split_swa` (base and variant) | 0.2.0 | 9,192 | `0a64f5526c4e…4da402cac69f` |
| | 0.3.0 | 9,192 | `0a64f5526c4e…4da402cac69f` |

Fresh 0.2.0 recompiles match the committed artifacts
(`swa_base.hsaco` / `swa_variant.hsaco` / `swa_t1_diff.hsaco`), so the whole
chain - committed 0.2.0 artifacts, fresh 0.2.0, fresh 0.3.0 - is one
byte sequence per kernel. The base-vs-variant identity (config z-extent is
host-side) holds under 0.3.0 as well.

**Counters: identical.** `wgs`, `wfs/wg`, `wave_instructions` and the
7-family split are bit-for-bit the same under 0.3.0 (`wall_seconds` is host
simulation time and moves with scheduling noise):

| kernel (base / variant) | metric | 0.2.0 | 0.3.0 |
|---|---|---:|---:|
| `g_ink_attn_split_swa_span` | workgroups | 2048 / 1024 | 2048 / 1024 |
| | waves/workgroup | 3 / 3 | 3 / 3 |
| | `wave_instructions` | 202,807,296 / 146,390,016 | 202,807,296 / 146,390,016 |
| | scalar / vector / global / control | 76,986,624 / 53,717,760 / 16,201,728 / 55,901,184 | same |
| `g_ink_attn_split_swa` | workgroups | 2048 / 1024 | 2048 / 1024 |
| | `wave_instructions` | 3,406,848 / 3,287,040 | 3,406,848 / 3,287,040 |
| | scalar / vector / global / control | 669,696 / 1,449,984 / 221,184 / 1,065,984 | same |

`logging`: span `sgprs=128 vgprs=144`, t1 `sgprs=128 vgprs=56`, both
variants, both SDKs; `unique_mnemonics` 61 (span) / 57 (t1).

**Verdict.** The production compiler changes nothing: the code objects are
bit-identical, so the **-28% (span) and -3.5% (t1) wave-instruction deltas
survive the production SDK exactly**. The earlier 0.2.0 table now stands as
decribing the shipped code object.

**Artifacts.** `swa-counters.json` gained a `sdk030` section (top-level
`span`/`t1` are the untouched 0.2.0 records; a top-level `note` says so);
`sdk030/` holds the four 0.3.0 HSACOs; plugin logs and diff records under
`swa_{span,t1}_030_diff*`. Counter extraction: `extract_counters.py <logdir>
<kernel>` (new; matches by kernel name in `throughput.log`, sgprs/vgprs by
grid/wg/wgs shape in `logging.log`).

## The emulator's prediction, checked on hardware

The pair the emulator ranked (SWA span z-extent 256 -> 128, -28% wave instructions) was taken to the real card on
2026-11-25: **-2.98% mean paired per-launch time**, all six pair-statistics negative, an untouched control kernel
moving <= 0.37%, and the A-side reproducing the campaign baseline within 0.8%. Full table and provenance in
`inkling/kernel-autotune/RESULTS.md` section 29.

Two things that matter about the comparison itself:

- **The oracle rejected the variant at exactly the predicted offset** - flat index 128 = (tok 0, hd 0, sp 128) - with
  everything below `sp < 128` identical. That is a hardware confirmation of the emulator's differential gate rather
  than a separate argument.
- **Instruction share is not time share.** -28% of the kernel's instructions bought -3% of its time, because those
  dead workgroups were cheap per wave. Use the emulator to rank and to prove work is removed; do not convert its
  percentages into time without a card.

## The tick clock, measured (2026-11-26)

Task: measure the emulator's simulated tick as a time proxy and answer whether it predicts the measured hardware
ratio (-2.98%) for the SWA span pair better than `wave_instructions` (-27.8%) does. Built a `tick-span` plugin
(pinned copy in `scripts/rocjitsu-qual/tick-span-plugin/` — sources, CMakeLists patch, record schema; live build in
the [emulator-host] checkout, target `rocjitsu_plugin_tick-span_so`) and wired it into the bridge config (`run_bridge.sh`),
so every bridge run emits `tick-span.log`. New probe: `run_copy_ticks.sh` (copy kernel, grid 3/9/512, work fixed,
byte-exact oracle gate per run).

**The clock model** (from the code, checked against the data): in functional mode a CU that ran `iterations` steps
of a quantum reschedules at `now + max(1, iterations, retry_delay)`
(`vm/amdgpu/compute_unit.h`, `FunctionalQuantumResult::next_tick_delay()`); one step issues one instruction per
resident wave, and a CU stalled on memory still burns the full 1024-step quantum. The global tick therefore
advances ~1 per CU step — work-proportional, not a fixed-rate clock.

**Measured:**

| run | wgs | wave_instructions | simulated_ticks | host wall |
|---|---:|---:|---:|---:|
| copy grid 3 (all live) | 3 | 2,814 | **1** | 0.9 ms |
| copy grid 9 (all live) | 9 | 3,258 | **1** | 1.0 ms |
| copy grid 512 (all live) | 512 | 23,776 | **1** | 12 ms |
| SWA span base (z=256) | 2048 | 202,807,296 | **245,761** | 16.9 s |
| SWA span variant (z=128) | 1024 | 146,390,016 | **245,761** | 12.7 s |
| SWA t1 base (z=256) | 2048 | 3,406,848 | **2,050** | 0.36 s |
| SWA t1 variant (z=128) | 1024 | 3,287,040 | **2,050** | 0.26 s |
| hardware (SWA span, R9700) | — | — | — | **-2.98%** mean |

Fill kernels in the same run: 6 MB -> 1,025 ticks, 805 MB -> 172,033 ticks (roughly linear in bytes).

1. **Below the 1024-step quantum per CU, the tick is 1 at any grid size.** Copy work (max ~469 steps per CU) is 1
   tick at grid 3, 9 and 512 — 173x the workgroups, 8.4x the instructions, same tick. The tick clock does not
   respond to grid size below the quantum.
2. **Above the quantum, the dispatch span is the model's critical path, not total work.** SWA span is 245,761
   ticks in base *and* variant. Per-WG lines show why: the critical path is the first-placed live workgroups (WG
   ids 0-7, head 0 sp 0-7) at 245,761 ticks in both runs; every workgroup the variant removes (sp >= 128) finishes
   by tick 392,200 — 27,648 ticks before the dispatch ends — in both runs. Off the critical path: removing them
   does not change the span.
3. **Deterministic to the tick.** Two independent runs (before/after a plugin rebuild) reproduce the begin/end
   ticks and the entire per-WG table bit-for-bit.
4. **The per-WG span is linear in placement order, not in work.** Span ≈ 245,761 - 896 x wg_id, floor 17,409:
   WG 0 245,761; WG 128 131,073; WG 256 17,409; flat after ~260 WGs. Work-identical dead workgroups
   (18,365 inst/wave) show the full staircase (131,073 in round 1, 17,409 in round 2+), so the staircase is not
   work. Consistent story: cold-L2 load misses on the first-placed workgroups each break a quantum on the
   critical CUs (~1 reschedule ≈ 1024 ticks ≈ the observed 896/WG; ~260 WGs x 896 ≈ 233,000 = the WG-0 penalty),
   draining to zero as the shared per-XCD L2->VRAM path warms. The floor itself is ~issue time: dead WG
   18,365 inst/wave -> 17,409-tick span; tail live waves (~132k inst/wave on average) reach 245,761 ticks,
   ~1.9x issue time. The exact L2 event ordering was not instrumented — flagged, not asserted.

**Verdict: does the tick predict the measured ratio?** The tick ratio is **0.0%** (245,761 -> 245,761) versus
**-2.98%** measured on the card and **-27.8%** in `wave_instructions`. The tick is within 2x of the measured delta
and directionally non-contradicting (it predicts no change, not a slowdown); the instruction count is ~9x off.
Mechanically the tick model has the *right reason* — the removed work is off the critical path and is absorbed by
the parallel CUs — and misses only the residual 3%, which on silicon comes from off-critical work still loading
the shared fabric; the functional model carries no such contention cost. Usage: tick span = critical-path work
proxy (quantized at 1024 ticks; 1 tick below that), instruction count = proof of removed work, the card = time.

Consolidated record (all numbers above, pasted from the runs): 
`scripts/rocjitsu-qual/artifacts/loom-bridge/tick-counters.json`; per-run logs under 
`scripts/rocjitsu-qual/artifacts/loom-bridge/swa_{span,t1}_ticks_diff_{base,variant}-logs/` and 
`scripts/rocjitsu-qual/artifacts/copy-ticks/`.
