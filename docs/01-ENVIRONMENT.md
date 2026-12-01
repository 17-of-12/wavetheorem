# 01 — Environment inventory (measured)

All facts below were measured on 2026-11-23 on the CPU workstation. Anything not
measured is marked **not inspected** and must be verified on the host where the
work actually runs.

## 1. CPU workstation (`hostnamectl --static` → `[user]-Venus-series`)

| Item | Value |
|---|---|
| CPU | 16 threads visible (`nproc`) |
| RAM | 60 GiB |
| Free disk on `/` | 713 GiB |
| GPU | AMD Phoenix1 APU (rev c1) — **not** RDNA4, not the target device |
| `/dev/dri`, `/dev/kfd` | `card1`, `renderD128` and `/dev/kfd` are present — the **Phoenix APU** exposes a compute node. This is not the target device and has no ROCm userland. |
| Users | `[user]` (uid 1000), passwordless sudo |
| ROCm userland | **absent** — no `/opt/rocm*`, no `rocminfo`, `amd-smi`, `rocprofv3`, `hipcc`. (The kernel driver and KFD node exist; the userspace stack the GPU work needs does not.) |
| Loom | **absent** — no Loom source tree, no `loom-benchmark`, no IRPF bundle, no installed kernel package |

## 2. Toolchain actually used

| Tool | Version / path | How installed |
|---|---|---|
| elan | 4.4.0 | `elan-init.sh -y --default-toolchain none` |
| Lean | 4.36.0, commit `611c117bfaf7b7ae1cfcf246ce6fba31e8f509e9` | pinned in `lean-toolchain` |
| Lake | 5.0.0-src+611c117 | ships with the toolchain |
| clang | 21.1.8 (Ubuntu), includes an `amdgcn` target | system |
| python3 | system 3.x | system |

The Lean toolchain is pinned by `lean-toolchain`; `lake-manifest.json` records the
resolved package set (there are no external Lean dependencies).

**Cold build cost:** 2.6 s wall for the whole library and the self-test executable,
including the build-time axiom audit. There is no Mathlib dependency, deliberately
(see `04-DECISIONS.md` ADR-001).

## 3. Measured axiom behaviour of the pinned toolchain

This is the input to the trust policy in `02-TRUST.md`. Measured with
`#print axioms` on trivial instances; the numbers are properties of the pinned
version, not of this project.

| Proof method | Axioms recorded by the kernel |
|---|---|
| `omega` | `propext`, `Quot.sound` |
| `decide` | *none* |
| `bv_decide` (after `import Std.Tactic.BVDecide`) | `propext`, `Classical.choice`, `Quot.sound` — **no** `ofReduceBool`, **no** per-theorem native axiom |
| `native_decide` | a fresh per-theorem axiom, e.g. `closed_nat._native.native_decide.ax_1_1` |

Consequence: `bv_decide` is usable for machine-width equalities in the trusted
library, and `native_decide` is not, and that conclusion is enforced structurally
rather than by convention.

Note that `bv_decide` is not available without `import Std.Tactic.BVDecide`; the
bare import-less form fails with *"please include `import Std.Tactic.BVDecide`"*.

## 4. Offline AMDGPU compilation works on this box

`clang -x cl -cl-std=CL2.0 -target amdgcn-amd-amdhsa -mcpu=gfx1201 -nogpulib -O2 -S`
emits gfx1201 assembly with no ROCm installation, no GPU and no device library.
The emitted header is `.amdgcn_target "amdgcn-amd-amdhsa--gfx1201"` and
`.amdhsa_code_object_version 6`.

**Compiler-identity probe result** (`scripts/probe-compiler-identity.sh`):

```
mul by 16 : s_lshl_b64 s[6:7], s[4:5], 4 ; s_add_nc_u64 ...
shl by 4  : s_lshl_b64 s[6:7], s[4:5], 4 ; s_add_nc_u64 ...
VERDICT: identical instruction streams.
```

The two address forms `base + (ulong)lane * 16ul` and `base + ((ulong)lane << 4)`
compile to byte-identical instruction streams at `-O2`. Caveat, stated so the
number is not over-read: the probe passes the index as a kernel *argument*, so it
is uniform, and LLVM scalarised the whole computation. That makes the probe a
clean test of the *rewrite*, not a model of a real kernel whose index comes from
`get_global_id`. Re-running the probe against the real kernel is part of the
backlog (`03-BACKLOG.md`, K-2).

## 5. GPU simulation and simulation-adjacent options (checked 2026-11-23)

The question "can we test these kernels without the card" has a precise answer. None
of the following gives gfx1201 timing.

| Tool | What it is | Verdict for this project |
|---|---|---|
| PantheonSim (`pantheongpu/pantheonsim`, Apache-2.0, created 2026-09-01) | Functional GPU simulator; runs HIP binaries built by real `hipcc` on a CPU; carries a `gfx1201` profile | **Usable, functional only.** Its docs state plainly: no timing model, no cache model. Value: crash/wrong-answer pre-flight before occupying the card |
| NaviSim (GitLab `akita/navisim`, PACT 2022) | Cycle-level **RDNA1** (`gfx1010`) simulator, reported within 9.92 % of hardware on RX 5500 XT / Radeon Pro W6800 | Wrong architecture for gfx1201; useful only for ordering intuition about LDS/memory patterns |
| gem5 AMD GPU model | Vega (`gfx900`) and CDNA (`gfx90a`, `gfx942`) | No RDNA support |
| MGPUSim | GCN3 (`gfx803`) | No RDNA support |
| `ROCm/HIP-CPU` | Header-only HIP on CPU | **Archived (2020)**, incomplete, missing `hipLaunchKernel` |
| `llvm-mca` | Static instruction scheduling analysis | **Verified negative here**: LLVM 21 rejects `-mcpu=gfx1201` with "not a recognized processor for this target" |
| `hlky/rgp-inspect` | Decodes Radeon GPU Profiler traces, gfx1201 lane, attributes shader cycles to instructions | **Needs a real capture**, but directly relevant to the GPU session's profiling plan |

Consequence for the plan: CPU-side testing is limited to (a) proofs and refusal
fixtures, (b) exact static/dynamic instruction counts from real compiler output,
(c) deterministic access-pattern arithmetic (bytes, transactions, padding, LDS bank
conflicts) and roofline ratios from verified bandwidth, and (d) functional
pre-flight. Anything that needs a *timing* answer needs the card.

## 6. Device facts are readable without ROCm

`/sys/class/kfd/kfd/topology/nodes/*/properties` exposes the numbers the occupancy
model needs, with no userspace stack:

```
# authoring host (RDNA3 APU):
gfx_target_version 110003   simd_count 24   max_waves_per_simd 16   lds_size_in_kb 64
# expected on the R9700 (gfx1201): gfx_target_version 120001, simd_count 128,
#                                   max_waves_per_simd 16, lds_size_in_kb 64
```

The authoring host's values confirm the *shape* of the R9700 record's two `reported`
fields (wave slots per SIMD, LDS per CU) on a sibling architecture. They do not
confirm the R9700 values. The GPU session must run the same read-back
(`docs/05-GPU-SESSION-BRIEF.md` §1).

## 7. Not inspected — must be verified on the target host

* The installed Loom version, its source tree, generator, kernel definitions and
  the `loom-benchmark` flag surface, including whether `--profile-final-batch=true`
  and the IRPF bundle format are what the design brief describes.
* Any actual gfx1201 code object, symbol, resource metadata or disassembly from
  the R9700 deployment.
* The FP8 E4M3 KV-cache implementation and its operational parameters (scale
  granularity, rounding, saturation, page/slot stride).
* ROCm profiler availability on that host: `rocprofv3`, `rocprofv3-avail`, and
  whether gfx12 performance counters behave (there are public reports of L2/GL2C
  counters returning zero on gfx12; a zero counter is not evidence of zero
  traffic).
* Baseline timings under the protected workload (two and four concurrent
  long-context sessions).

None of the above may be assumed from a design document, including the one this
project came from.
