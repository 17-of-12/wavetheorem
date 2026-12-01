# AGENTS.md — read this first

## 0. Two hard rules before you touch a tool

**Never run `find /`.** Not `find / -name …`, not `find / -iname '*x*' 2>/dev/null`, not a `grep -r` from `/`.
An unbounded walk crosses `/proc`, `/sys`, network and fuse mounts and model-weight directories, takes tens of
minutes, saturates the box, and produces nothing. An agent did exactly this today and had to be killed after 20
minutes. Name your root: `rg --files <dir>`, `rg -l <pattern> <dir>`, or probe the two or three plausible
directories by name. If a search is still running after 30 seconds, the root is wrong — stop and narrow it.

**Every path you pass to a tool is absolute.** The project trees have similar-looking subtrees; a relative path
lands in whichever cwd the harness chose. If a file is missing, check the other tree before widening the search.


Everything below was paid for by turns an agent spent looking for it. If you are about to grep for a
path, a hash, a line number or a command, check here first.

## 0b. The three trees

| tree | path | what lives there |
|---|---|---|
| **WaveTheorem**, the outer repo | `[project-home]` | Lean proofs (`WaveTheorem/`, `Lark/`), the CPU gate (`scripts/cpu-only-check.sh`), docs, the pinned verifier patch, the emulator bridge |
| **Inkling**, the GPU program | `[project-home]/projects/inkling` | the model's Loom sources and programs, ablation tooling (`tools/c2/`), campaign evidence (`kernel-autotune/`) |
| **verifier tree** | `[project-home]/tmp/lark` | **harsh-nod/lark** — an *independent implementation* of the LARK method, not the paper authors' code (`README.md:5-11`) — at base `0911ad6` plus **our 45 commits**; its own `lean-toolchain` (4.19). It ships 597 `Native*` + 14 `Ptx*` family developments that nobody here wrote: read `docs/37` before writing a new lemma |

**Rule: pass absolute paths to every tool.** The two project trees have similar-looking subtrees and the
names `tools/c2`, `tmp/reproduce`, `docs/` exist in different repos; a bare relative path gets resolved
against whichever cwd the harness happens to use. If a file is missing, check the other tree before
widening the search — and never `find /` or a `find` across `[project-home]/projects`.

## 1. [gpu-host]: the one card we test on, and how to reach it

```bash
ssh -o BatchMode=yes [user]@[ip]      # key auth, verified; passwordless sudo available
```

[gpu-host] has **three** GPUs. Only one of them is ours; the rest of the host is read-only.

| GPU | BDF | serial | what | ours? |
|---|---|---|---|---|
| 0 | `[bdf]` | `0x[serial]` | R9700 32 GB, runs **loom-serve-qwen35** (`:8081`) | **no** — someone else's workload, leave it alone |
| 1 | `[bdf]` | `0xDF296AE94FA9916A` | R9700 32 GB, runs **Inkling** | **yes — this is the test card** |
| 2 | `[bdf]` | `0x[serial]…` | Strix Halo iGPU (gfx1151, Radeon 8050S/8060S) | no — not an R9700, never a test target |

Our card, verified 2026-11-25: R9700, `gfx1201`, 64 CUs, 32,624 MB VRAM with 24,627 MB resident and ~8 GB free
at idle-ish load. It runs the Inkling model and is the only GPU on which any measurement may be taken.

| what | value |
|---|---|
| systemd unit | `loom-serve-gfx12` (active, `User=[user]`, `ExecMainPID` stable) |
| binary | `/opt/loom/venv03/bin/loom-serve` — **SDK `hrx_loom 0.3.0`**, not 0.2.0 |
| device | `--device=amdgpu://GPU-[serial]` |
| model | `--model=/opt/loom/deploy-fp8-4x192k-big.json` → `/opt/loom/Inkling-2-Mini-fp8kv/model.json` |
| program | `/opt/loom/Inkling-2-Mini-fp8kv/program/llm.loom`, sha256 `113c95b7adade76d30b68366caa995cc6cb3f1c80c0caeb0553ffc9cc4238224`, 5,849,037 B, 83,582 lines; verified from the card 2026-11-28 15:00 UTC. The ledger (`docs/34`) remains the only write-down — if this row disagrees with the card, this row is wrong |
| listen | `0.0.0.0:8402` |
| pool | `--pool_backing=elastic --memory_bytes=28gib` |

Also on the host, and equally not ours: `loom-serve-qwen35` (`:8081`, GPU 0) and `[gpu-host]-gpu-api` (`:5000`,
monitoring). `/opt/loom/venv` (SDK 0.2.0) is a **stale second venv**; nothing we do may use it as evidence of what
production runs.

**[gpu-host] has two R9700s. Exactly one is ours — the Inkling card. Nothing else on that host is touched.**

Allowed: read-only inspection anywhere on the host. Acting on the Inkling card only, and only in two forms:

1. **A paired measurement.** Stop `loom-serve-gfx12`, start it against a scratch copy of the package with the
   program under test, measure, restore, verify the hash is back.
2. **A deployment**, and only when all four hold: the candidate has a **SHIP verdict from a pre-registered window**;
   its program bundle passed `docs/23`'s L1 and L2 (and L3 if the window was a batch); the current program file is
   backed up with its sha256 recorded; and the deploy script restores the backup automatically on any verification
   failure. A deployment writes `/opt/loom/Inkling-2-Mini-fp8kv/program/llm.loom` (via `.new` + `mv`), restarts the
   unit, and verifies program hash, `/v1/models`, a real completion and a throughput sanity run before reporting.
   Rollback is the backup file plus a restart; both are stated in the report.

`sudo -n` works for both.

Not allowed, at all: builds, compilers, containers, benchmarks or config changes on the host; anything involving
GPU 0 (`loom-serve-qwen35`) or `[gpu-host]-gpu-api`; writing into `/opt/loom`; leaving the service on anything but the
program named in `docs/34-DEPLOYMENT-LEDGER.md` (verify with the command in §2), or leaving it stopped. A measurement that does not restore the service is an outage, and an
outage on someone else's production host is not a trade you get to make.

**Compile fidelity**: production compiles with SDK **0.3.0**. Venus carries 0.2.0 — install 0.3.0
(`install_loom.sh ~/loom-0.3.0 0.3.0`) before claiming an emulator count describes the shipped code object.

## 2. Pinned artifacts

| artifact | identity | where |
|---|---|---|
| **deployed program (since 2026-11-28 12:47 UTC)** | `113c95b7adade76d30b68366caa995cc6cb3f1c80c0caeb0553ffc9cc4238224`, 5,849,037 B — bundle + moe_pad + conv fusions + T1 combine + 4-bit head + SWA s32 + normquant | `/opt/loom/Inkling-2-Mini-fp8kv/program/llm.loom` on [gpu-host] |
| **deployed prepare (since 2026-11-27 20:28 UTC)** | `3a111c8a5efd8251e3546dd8dddf53d927873cef95058952f89bd7c6502e4d54`, 16,165 B — root `@policy` retargeted to `head_weights.loom` | `/opt/loom/Inkling-2-Mini-fp8kv/program/prepare.loom` |
| **deployment history — the only place a deployment hash is written down** | `docs/34-DEPLOYMENT-LEDGER.md` — every deployment since the bundle, newest first, with evidence + rollback file | the two rows above are a convenience pin and go stale; the ledger is updated at deploy time |
| superseded programs | `648c2f3c…` (4-bit head), `13762314…` (T1 combine), `9bcdfe18…` (conv fusions), `472c4e01…` (moe_pad), `8d6a44e7…` (bundle), `3037bff8…` (guarded U4) — full table in `docs/34` | rollback files under `[user-home]/deploy/` on [gpu-host] |
| **verify with this command, do not trust the rows above** | `ssh -o BatchMode=yes [user]@[ip] 'sha256sum /opt/loom/Inkling-2-Mini-fp8kv/program/llm.loom /opt/loom/Inkling-2-Mini-fp8kv/program/prepare.loom'` | a stale pin has cost agents detours; automation: `scripts/deploy-ledger-check.sh` (runs in `scripts/cpu-only-check.sh`; fails loudly on mismatch, skips loudly if [gpu-host] is unreachable) |
| rollback #1 | `8d6a44e77e1c1f16fb4aebf8e1d78e9eec2a9aa2d1bce39fc3a0a0b6ff6b5478`, 5,812,011 B — the SHIP bundle (`docs/15`) | `[user-home]/deploy/llm.loom.pre-moepad.20261126T114817Z` on [gpu-host] (sha256 sidecar alongside); local copy `[project-home]/projects/inkling/tmp/reproduce/bundle/llm.bundle.loom` |
| rollback #2 | `3037bff8d13c88a22bb882b91592175bb2f7818f0b3ed5f2efdeb0ff38cf66d2`, 6,054,850 B — guarded U4 | `[user-home]/deploy/llm.loom.pre-soak.20261126T090425Z` on [gpu-host]; `[project-home]/projects/inkling/tmp/reproduce/guarded.loom` here |
| C=256 base build (`s256`) | `cc5fabc1…` — the base most counter records were taken from; its HSACOs for both SWA kernels are **bit-identical** to `guarded.loom`'s (verified under 0.3.0), so counts transfer | `[project-home]/projects/inkling/tmp/reproduce/s256/llm.s256.loom` |
| SWA span variant (z 256→128) | `55269bd2917953341cd58358a379e15cb484337bd546de991ee08ddc5a0c2f22` | regenerate, do not store |
| SWA both-kernel variant (span + t==1) | `d837b610a044bde5552ac7a6f4a221dcfdf0128c897c73cba839f6b2db6a1d73` | regenerate |
| Loom SDK — **production** | `hrx_loom 0.3.0` (what `/opt/loom/venv03` runs) | `[user-home]/loom-0.3.0/.venv/bin` (`loom-compile`, `loom-copy-ticks`…); 0.3.0 compiles the same kernels to byte-identical HSACOs as 0.2.0 — verified |
| Loom SDK — older | `hrx_loom 0.2.0` | `[user-home]/loom/.venv/bin`; fine for exploration, **not** evidence about the shipped code object |
| emulator build | commit `021b351de612ab7c0c5c05f9f417306a04d39128` | `[user-home]/rocjitsu-[emulator-host]/build/tools/rocjitsu/rocjitsu` |
| emulator plugin config | preset `gfx1201_r9700` | `[user-home]/rocjitsu-[emulator-host]/guest/config-gfx1201_r9700-plugins.json` |
| ROCm user-space (guest) | `rocm/dev-ubuntu-24.04:7.2.3`, `sha256:8ab378c7…`, extracted, not installed | `[user-home]/rocjitsu-[emulator-host]/rocm-prefix` |

## 3. Command chains — copy these, do not rediscover them

```bash
# a) rebuild the deployed program from pinned inputs (verifies every intermediate hash)
cd [project-home]/projects/inkling && ./tools/c2/reproduce_program.sh <outdir>            # -> <outdir>/guarded.loom
./tools/c2/reproduce_program.sh <outdir> swa-z128          # span variant
./tools/c2/reproduce_program.sh <outdir> swa-z128-both     # span + t==1 siblings

# b) compile ONE kernel out of a program to a code object (no ROCm, no card, ~0.1 s)
[user-home]/loom/.venv/bin/loom-compile PROGRAM.loom --target=amdgpu:gfx1201 \
  --format=amdgpu-hsaco --root=@KERNEL_NAME --output=out.hsaco --compile-report=details \
  --compile-report-output=out.report.json

# c) run it under the emulator and read the counters
QUAL=[user-home]/rocjitsu-[emulator-host] bash [project-home]/scripts/rocjitsu-qual/loom-bridge/run_bridge.sh <absolute-spec.json>
#    bridge self-test: python3 scripts/rocjitsu-qual/loom-bridge/test_loom_bridge.py
#    paired A/B:      bash scripts/rocjitsu-qual/loom-bridge/run_swa_pair.sh {span|t1} BASE.loom VARIANT.loom

# d) CPU gate (proofs, axioms, fixtures, patch completeness)
cd [project-home] && ./scripts/cpu-only-check.sh

# e) one Lean module, with its axiom footprint
cd [project-home]/tmp/lark/lean && lake build Lark.<Module>
```

## 4. Facts you would otherwise spend turns grepping for

- Model geometry: **24 physical layers, 12-12 looped ×3 = 48 layer visits** (`kernel-autotune/MODEL-GEOMETRY.md:14`);
  **40 sliding-window visits** of those (`:38`). 128 experts, top-8.
- SWA kernels: `%cWIN1 = 1023`, `%cEXT`/`%cWIN = 1024`, `%cRING = 1040` (span kernel ~24583, t==1 ~22410/22411/22471
  of `guarded.loom`). Window is structurally 1024 — the launch ABI carries no window argument.
- KV pool addressing (`g_kv_offset8`/`g_kv_offset8s` in the deployed program): byte offset =
  `(plane * pool + slot) * 1024` for K/V planes and `pool * 16384 + (plane * pool + slot) * 64`
  for the int8 K scale sidecar, where `slot = physical_page * 16 + position % 16` (page map in the
  origins record) and `pool` is a **launch argument = slots per K/V half-plane** (K half = slots
  `[0, pool)`, V half = `[pool, 2*pool)`). There is **no bounds check tying `slot` to `pool`** — if a
  test launches with `pool` smaller than the max slot + 1, the K half silently overwrites the V half
  (no fault, no diagnostic), and an e4m3 reader then decodes int8 K codes as e4m3 (`0x7F` → NaN,
  `0x81` → tiny subnormal). Size `pool >= max_slot + 1`; the store, the reader, and every oracle
  offset must use the same value. See `inkling/work/kvint8v2/dispatch-check/NOTES.md`.
  (Cost one agent a full NaN-chasing loop on 2026-12-01: a 2-page / 32-position test launched with
  `pool=16`, so pos-16 K clobbered V slot 0, and the oracle reproduced the identical collision
  formula and "passed" — a check consistent with a bad launch argument is still a bad check.)
- Decode (t < 64) runs only the split/combine family; the four `flash2_*` twins are prefill, behind
  `scf.if %gemm` (`%gemm = t >= 64`, guard ~53183/54876).
- MoE `gu`/`dn` grid is over live `(token, slot)` pairs, not over experts: there are **no dead slots** to mask
  (the "120 dead slots" line is a plan note, not a measurement). The real waste is expert duplication, already
  bounded for t ≥ 64 by bucketing.
- **Kernel line numbers: use `docs/20-DEPLOYED-KERNEL-INDEX.md`** (generated by `scripts/kernel-index.sh`).
  Never reconstruct a kernel's extent with `awk` over line ranges.
- Deadline facts for the emulator: it gives per-dispatch `wgs`, waves/workgroup, `wave_instructions` and an
  instruction mix; it does **not** give cycles. `wall_seconds` is host simulation time. Any speedup claim
  still needs a real card.

## 5. Traps that have already cost someone turns

Traps 1-12 are below; 13-41 are further down, after §10 (a structural artefact of appending). Grep for
`^[0-9]+\\. \\*\\*` to enumerate them rather than trusting a section reference.

1. `main` inside an anonymous namespace is **silently dropped** by the AMD clang 22 HIP host pass — no
   diagnostic, only `undefined symbol: main` at link time.
2. `hipcc` on a host with no GPU defaults to `--offload-arch=gfx1103`; a gfx1103 object **segfaults** the
   gfx1201 emulator. Always pass `GFX_TARGET=gfx1201`.
3. The `logging` plugin's `grid=` field is `[block_x, grid_y, grid_z]`, not `[grid_x, …]` — and its `Kernel #N`
   ordinal is **not** the `dispatch_id` (runtime dispatches it does not log shift it). Match runs by grid/workgroup
   shape, not by ordinal.
4. Plugin sinks do not create their output directory; pre-create it or the plugin only warns.
5. `run_bridge.sh` resolves a bare relative spec path against the CWD — pass absolute paths.
6. The emulator's config lives in `guest/`, not the prefix root — `--config [user-home]/rocjitsu-[emulator-host]/guest/…`.
7. Two scripts in this project have been bitten by counting `..` levels wrong and writing logs into a nested
   `scripts/scripts/…`; check where your outputs actually land.
8. Lean: this tree is **core only** — `ring`, `norm_num`, `by_contra`, `push_neg` are unavailable. Use
   `omega` and core `Nat` lemmas. `Nat.mod_lt`'s second argument is implicit.
9. `lake build` is content-addressed: `touch` does not trigger a rebuild, and a no-op build is 0.14 s. A slow
   build means a real change, not a cache miss you should work around.
10. An 86,733-line program will not compile as one unit in your head — compile `--root=@kernel` only.
11. The bridge spec has no `i32` argument type. A Loom kernel taking an `i32` launch argument is driven by
    passing it in an `index` slot (the low dword is honoured); this is verified, not documented upstream.
12. `kernel-index.sh` was wrong twice (forward references, targeted definitions). If a kernel shows zero
    launches and you have reason to think otherwise, check `grep -c "@name" program.loom` before believing it.

## 6. Which doc for which task

| task | read, in order |
|---|---|
| proof / certificate / Lean | `docs/18-PROOF-WORKFLOW.md`, the `wavetheorem-lean-loop` skill, `docs/02-TRUST.md` |
| a proved statement record, the challenge file, the comparator | `docs/32-CHALLENGE-FILES.md`, `python/wavetheorem/challenge.py`, `tests/test_challenge.py` |
| kernel variant, ablation, patching | `tools/c2/ablation/swa_z128/NOTES.md`, `docs/15-KERNEL-QUEUE.md`, `docs/20-DEPLOYED-KERNEL-INDEX.md` |
| emulator, counters, code objects | `docs/19-ROCJITSU-QUALIFICATION.md` (read to the end — the last section corrects an earlier claim), `scripts/rocjitsu-qual/loom-bridge/README.md` |
| a new kernel entering the pipeline | `docs/14-KERNEL-INTAKE.md`, `python/wavetheorem/intake.py` |
| why a decision was made | `docs/04-DECISIONS.md`, `docs/13-ROADMAP.md`, `docs/00-HANDOFF.md` |
| what previous agents found confusing | `docs/21-AGENT-FEEDBACK.md` — check it before repeating a workaround |
| does a change alter model behaviour, not just speed | `docs/23-EQUIVALENCE-METRICS.md` — the L1/L2/L3 ladder, and why loom-serve has no logprob channel |
| what another engine does in its kernels | `inkling/PAITON-KERNEL-SURVEY.md`, `PAITON-STEP-ABI.md`, `PAITON-VS-LOOM-ACTIONABLE.md` — static analysis of a closed-source engine's code objects, with five numbered experiments |

## 7. Rules for every agent

- **Never `find /`**, and never `find` across a whole home directory. Name the root; narrow it if it is slow.
- **Bound anything that can hang**: `timeout`, one attempt, no sleep-and-poll. If a command hangs twice on the
  same thing, report it verbatim instead of trying variations.
- **Fail closed**: a substitution that does not hit exactly the expected sites, a missing input, a hash that
  does not match — stop with a named error. Never produce a plausible-looking artifact from the wrong input.
- **Never weaken a statement to make it pass**, and never raise a heartbeat or a capacity limit to force a
  result. Report the measured cost: wall time, peak RSS, elapsed commands.
- **No fabricated receipts**: if you claim a file, commit, hash or record exists, paste the read-back.
- **Claim vocabulary**: `proved_symbolic` / `proved_concrete` / `tested` / `refuted` / `unsupported` / `timeout`
  / `not_attempted`, always with scope and artifact hash. Never an unqualified "verified".

## 8. If you are an orchestrator writing a dispatch prompt

**Detailed handoffs, always.** Context is cheap; an agent that has to discover a path, a hash, a line number or a
command has already cost more than the tokens you saved. `AGENTS.md` is a floor, not a substitute — the prompt
must carry everything this task needs that the agent would otherwise grep for.

A handoff has these sections, all of them filled in:

```
## Facts you are given (do not re-derive)
    the deployed program hash + local path, the variant hashes that exist, the exact
    file:line of every structure the task touches, the constants and their values,
    the numbers already measured and where they are recorded

## Command chains for this task
    copy-paste invocations with absolute paths: reproduce, patch, compile to HSACO,
    run under the emulator, gate, build a Lean module - whichever apply

## Task
    one paragraph of intent, then numbered steps. Each step says what to produce and
    how it is checked.

## Acceptance
    the commands that decide it, and the evidence to paste rather than describe

## Boundaries
    hosts (no builds on [gpu-host], no service changes), files not to touch, what to do
    when a claim in the prompt turns out to be false (stop and retract - that is a result),
    and always: no `find /`, absolute paths only

## Report
    length, the sections, and the rule: paste the diff, the hash, the theorem, the
    command output - do not describe them
```

A prompt carries **task-specific** detail plus a pointer here. Do not paste this file into the prompt: restating
the global facts means they drift in two places. What must be spelled out is the local kind - which files this
task touches, the structures and line numbers in them, the numbers already measured for this question, the
acceptance criteria, and what counts as a legitimate retraction. When you learn something durable while writing
a prompt, add it here too, so the next handoff starts from a better floor.

## 9. Every report ends with Friction

The last section of any report you return is `## Friction`, and it is a required part of the deliverable, not a
complaint box. Three lists, one line each, no blame:

```
## Friction
Unclear directions:   quote the phrase, say what you did instead and why
Surprising defaults:  the command, the default it used, what that cost you
Missing tooling:      the job, what you used instead, what it cost (turns, minutes, or a
                      workaround that weakened the result)
```

Answer `none` explicitly in a list that had nothing, because a missing section reads as "this agent did not
report", not as "nothing happened". Examples of the kind of thing that belongs there, from real dispatches: a
program whose documented token contract disagreed with its declared `index.assume`; a harness that rejected the
one launch shape the experiment needed; a line number in the prompt that pointed at the wrong kernel; a claimed
kernel tiling rule that the program contradicted.

The orchestrator folds valid items back into `AGENTS.md`, this project's docs, or the tooling, before continuing -
so a friction line is not just a complaint, it is how the next agent's run gets shorter. Two agents hitting the
same wall means a tool is missing, not that the workaround needs documenting again.
13. **Cross-day absolute timings drift by up to 5%** on the Inkling card; within-session stability is excellent.
    Only interleaved A/B ratios are trustworthy — never compare today's absolute number with last week's.
14. `loom-benchmark` writes `check.file.write.npy` dumps to `/tmp/iree-loom-benchmark/module.loom_<hash>/`, not to
    the run's output directory. Copy them into the results dir before the next run overwrites them.
15. The deployed `g_ink_sconv1_swa_stat_c1024` / `_commit_c1024` kernels **do not compile standalone** under
    hrx_loom 0.2.0 or 0.3.0 (raw `%chan_off_arg` cast, TARGET/005) — the shipped binary predates the check. Any
    re-compile of that path needs a reduced program with the t==1 kernel's `[0,1048576)` assume added.
16. A `kernel.subgroup.reduce` in a kernel defeats `index.assume`-bounded dynamic-origin `vector.load` proofs
    (SUBRANGE/011). Work around it with an implied-true guard rather than a wider assume.
17. `bin/serve-variant.sh restore` used to **not** restore production: it deleted the drop-in and started the unit's own
    `ExecStart`, which is the f16 2x192K deployment. PATCHED 2026-11-27: `restore` now refuses
    (`NO_SAVED_PRODUCTION_DROPIN`) unless given `--from PATH` or a backup made by the new `backup`
    subcommand, verifies the backup sha, prints exactly what it installs and the program hash, and verifies
    program sha + a real completion after the restart; `selftest` exercises every refusal path offline.
18. `tools/c2/c4_ladder.py` used to set `temperature: 0.0` (which `BENCHMARK-METHOD.md` forbids) and not read
    `cached_tokens`; `tools/throughput_ladder.py:89` recorded the program hash from `/opt/loom`, which is always the
    deployed arm even when a scratch package is running. PATCHED 2026-11-27: `c4_ladder.py` takes an explicit
    `--temperature` (default 1.0, `0` refused), salts every run's prompts, records and refuses non-zero
    `cached_tokens`; `throughput_ladder.py` requires `--arm-program` and records its sha plus the deploy-doc sha
    on every row. Pre-2026-11-27 c4 numbers are greedy-regime and not comparable to post-patch ones.
19. A fixture directory is only valid against the program it was generated for (that cost a dropped timing stage
    and a GPU page fault — RESULTS.md §31). Every fixture dir carries `PROGRAM.sha256` inside it; readers
    (`measure_span.py` gate 1b, `run_c2.sh` preflight) refuse a missing/`UNKNOWN`/mismatched stamp with a named
    error before the card is touched. Gate: `inkling/tools/c2/fixture_program.py` (+ `--selftest`). Unstamped
    [gpu-host] fixture dirs will be refused until backfilled — that refusal is correct, not a regression.
## 10. Where findings go: this project, not the systems tracker

`pi-dispatch` and `strix-investigate` belong to the **host**, not to this project. Nothing from the kernel
programme is filed there: not a fixture mismatch, not a benchmark anomaly, not a kernel that will not compile, not
a stale document. Those are project artefacts and their durable home is here:

| finding | where it goes |
|---|---|
| a measurement result | `inkling/kernel-autotune/RESULTS.md`, numbered section, with provenance |
| a variant, a patcher, a workaround | `inkling/tools/c2/ablation/<name>/NOTES.md` |
| a trap that cost turns | `AGENTS.md` §5 and `docs/21-AGENT-FEEDBACK.md` |
| a decision and its reason | `docs/04-DECISIONS.md`, `docs/15-KERNEL-QUEUE.md` |
| an open item | `docs/03-BACKLOG.md` or `docs/15` |

**File to `pi-dispatch` only when both are true:**

1. **something is broken** — a service down or crash-looping, a failing disk, a driver or firmware error, a broken
   package, a dead network path, a host that will not boot. Not "this looks off", not "this is slow", not "I would
   have configured it differently" (production infrastructure is never ours to reconfigure), and not anything that
   is merely inconvenient for the task in hand; and
2. **it is unrelated to this project** — it is the host's own defect, not something our code, our fixtures, our
   programs or our measurements caused or are affected by in a way we can fix here.

If either test fails, the finding belongs in one of the rows above. A kernel that will not compile, a fixture that
does not match a deployment, a benchmark that contradicts a document: all ours, all recorded here. If an agent has
already filed a project finding in the tracker, move it here and say so in the report.
20. **A pre-registered rule must be computed by script, not by hand.** The batch window ran 20 clean runs and then
    reported "+3.3%" from a ratio of per-arm means across a session that drifted 6%; the pre-registered per-round
    statistic said the window was void. Any window's protocol ships with the analyzer that computes the decision,
    and the report must paste that analyzer's output. Never a mean of means.
21. **Within-session repeatability is ~2.5%, not 0.5%.** Measured on the four-session workload: two null runs of the
    same arm differed by 2.5% and the same arm drifted 6% across a session. A 1-3% change needs >=16 adjacent pairs,
    and decode-only timing (TTFT carries a ~100 s prefill that dominates the variance).
22. **`/tmp` on [emulator-host] is a 31 GB tmpfs shared with everything else** and it fills: a dispatch died mid-run with
    `EDQUOT` because four agents had 25 GB of fixtures there. Put scratch under `[user-home]/<task>/` (687 GB
    free) unless a tool hardcodes `/tmp`, and clean up what you create.
23. **A deployment needs a soak, not just a health check.** Swapping the production program and getting one
    successful completion is not enough: on 2026-11-26 the SHIP-verified bundle passed its own deploy checks and
    then degraded on the second consecutive deep four-session run (503s, empty model list, "waiting for capacity"),
    and was rolled back. Post-deploy checks are now: two consecutive workload runs, `/v1/models` non-empty and a real
    completion after **each**, VRAM and page-fault count, then either keep or roll back immediately.
24. **Deploy only from the window that proved it**, using that window's driver and deploy doc. An ad-hoc swap that
    passes its own checks is how a validated bundle still takes production down.
25. **Selftests must not inherit the caller's environment.** `serve-variant.sh selftest` leaked a driver's exported
    `SV_DROPIN_DIR` into its case-10 sub-invocation, which then ran against the real production drop-in and failed
    `BACKUP_EXISTS` instead of the `AMBIGUOUS_DROPIN_DIR` path (caught by the deployfail window preflight, 2026-11-26).
    `selftest()` now unsets all `SV_*` overrides at entry. Rule: any hermetic selftest unsets the namespace it
    simulates before launching sub-invocations.
25b. **`/v1/models` carries no `capacity_tokens`** in this SDK; capacity has to be read from the `logz` stream. A
    restore check written against `/v1/models` for capacity will report `null` and look like a failure.
26. **A four-session load at ~84,000 depth kills the pool on both arms** (empty `/v1/models`, `503 model residency is
    waiting for capacity`, pool still accounting 251,776 resident tokens, VRAM 29.62 GB of 32.6). At 32k three
    consecutive runs are clean; at 124k a single run is clean and two consecutive soaked runs are clean. It is not
    our program and not our kernels — it is the elastic pool's fourth-session allocation. Do not measure or soak at
    that depth band until it is fixed, and do not mistake it for a regression in a candidate.
27. **`~/Downloads` is `[user-home]/Downloads`, not `[project-home]/Downloads`.** Two agents lost a turn to a
    handoff path that started `[project-home]/...`; the repos live under `[project-home]`, the home directory is
    `[user-home]`, and a path that disagrees with `echo $HOME` is wrong.
28. **Paiton's artifacts are for study, not for use.** The survey in `inkling/PAITON-*.md` was done by static
    analysis of code objects on this box: metadata, disassembly, decompiled sequencer. That is legitimate and the
    *mechanisms* are free to reimplement — but nothing from those binaries goes into our build, no code objects are
    copied, and no Paiton library is loaded. Our kernels are written in Loom IR from their behaviour, which is what
    makes them ours to prove.
29. **Every card invocation carries a timeout, and every window restores production from a trap.** A combinel1 window
    hung for **6 hours 22 minutes** on one case because `measure_span.py` had no per-case timeout, and left
    `loom-serve-gfx12` **stopped** with a variant drop-in installed — both now patched (`C25_CASE_TIMEOUT`, an EXIT
    trap in the window driver that restores and verifies, proven by an abort test). A card run that can hang is not a
    measurement, and a window that can leave production down is not a window.
30. **The hang was a bounds bug in the harness, not in the kernel.** The generated `cmb_a` scratch for the level-1
    case was declared at 196,608 B while the kernel indexes a 786,432 B span (four groups), so the dispatch walked
    589,824 B past its buffer into the mapped input ring and stalled. The emulator had the right size, so the bridge
    was clean and the card hung: **when the emulator and the card disagree about a kernel, diff the case declaration
    first** — the fixture, not the kernel, was wrong.
31. **The deepseek investigators are read-only by design — "commit" is not a verb they can perform.** When a
    dispatch task says "commit", the investigator cannot do it (it has no write/commit grant on the trees it reads),
    and the text it produced has to be committed by whoever dispatched it. **Do not put "commit" in a dispatch
    template aimed at a deepseek investigator** — it costs a turn and an empty promise. The orchestrator (or a
    write-capable agent) commits the investigator's returned text, and the report should say so. If a task handed
    to an investigator names a commit as a deliverable, the deliverable is the *text*, and the commit is the
    dispatcher's follow-up action.
32. **`loom-benchmark` does not run the service's machine code — buffer base addresses are folded into immediates,
    per process.** Every kernel folds four buffer-base VAs into 32-bit immediates at compile time; the service folds
    its live high VAs, the benchmark folds its own sub-4 GiB case placements. For some kernels that is byte-identical
    (`g_head_mv_t4_q8`, `g_moe_gu_q8_0_fused_q8_k2304_r4` matched exactly) and for others it is *different code*
    (`g_ink_attn_split_span_l1`: 746 instructions in the instrument against 812 in the service, 0.807 normalized
    similarity; `g_ink_attn_split_swa_span` had six distinct service versions). Consequences, all load-bearing:
    per-launch absolute times are for an **instrument specialization**, not for what production runs; a verdict that
    compares an instrument arm against a *service* baseline is invalid; and a fault that appears only under the
    instrument may be a property of the folded address width rather than of the kernel. Every window compares arms
    compiled by the same path, and `tools/c2/results-fulladv-t4-20261127/CODEID.md` is the reference record.
33. **A card measurement window is only as good as its arm provenance.** The T1, fusion, moe_pad and moe16 windows
    compiled both arms through the same tool, so their *relative* verdicts stand; their absolute µs do not transfer to
    production. State the provenance in the window record, and treat "instrument µs" and "service µs" as different
    units until a code-identity gate exists.
34. **Fixtures that a kernel dereferences as index/pointer tables are inputs, not decoration — validate them before
    the card is touched.** The `g_ink_attn_split_span_l1` "instrument fault" (2026-11-27) was fixture data, not
    codegen or mapping: the generator wrote the four per-row page maps starting at byte 40, overlapping records 1-3
    (records live at 40r by kernel convention), so `g_kv_offset8` read record bytes as physical indices (174227456,
    999999999) and computed 2.6-5.7 TiB offsets into the 9.29 GiB arena — GCVM fault, or a hang when the far VA
    happens to be mapped. The swa sibling survived because `g_gdn_slots` reads only the records' ring pointers. A
    timing case with a self-equality check (`expect actual(%x) expected(%x)`) can never catch a data-contract
    violation at check time; the GPU catches it at dispatch time. Rule: any window materializing a
    `check.file.read.npy` fixture that a kernel walks as a table (records, maps, pointers) runs a data-contract
    preflight first — record layout, map_ptr bounds, entry ranges vs blocks, max computed offset vs arena size —
    and refuses the case out-of-bounds. Gate: `inkling/tools/c2/results-spanfault-20261127/fixture_preflight.py`
    (wired as P0.5 of `run_spanfault.py`); repaired fixture committed, broken one kept as
    `fa_orig.broken-20261127.npy`.
35. **Most campaign fixtures carry zero or synthetic weights, so per-kernel times are bandwidth measurements and
    nothing else.** The `fulladv` policy zero-fills weights, `c25` uses `rng.uniform(-1,1)`, `spanfault` zero-fills plus
    uniform fp8; the only real captured data in the tree is **logits**, not KV. That is fine for a load-path timing and
    useless for a numerics claim, and it is why the KV4 pre-screen had to synthesise an envelope of corpora instead of
    reading a real arena. Say which of the two a fixture is for whenever a number from it is quoted.

36. **A gate that reads a fixed log path can read a previous session's log.** `/tmp/gate-final.log` left behind by an
    earlier run surfaced as a fresh Q1 failure with an impossible hash, and cost an investigation loop. Gates write
    run-scoped paths (`mktemp -d` or a timestamped name) and never trust a log they did not create in this invocation.
37. **`lake build` with a `Lark` default target builds only `Lark.lean`'s import closure — 72 of 665 modules, not the
    tree.** A "full build" number taken without naming every module is a subset; `docs/37` records the census result
    and how it was obtained. Also: `lake`/`lean` are not on the ambient PATH here — `export PATH="$HOME/.elan/bin:$PATH"`.
38. **`cp -a` into `[user-home]` exits 1 on this fuse mount** (`Operation not supported` preserving modes/ACLs)
    although the copy is complete. Use `cp -r`; a nonzero exit from `cp -a` here is not evidence of a failed copy.
39. **`git log v0.3.0..FETCH_HEAD` on the shallow SDK clone is not a change list** — it returns ~20.6k grafted IREE
    commits, most of which predate the tag. The delta is `git diff --stat v0.3.0 FETCH_HEAD`. A `--depth=1` fetch into
    `reference/hrx-system` or `prefix-src/hrx` also writes refs into a tree documented as pristine; `git status` stays
    clean, but say so rather than implying the checkout was never touched.
40. **`pkill -f "<script>"` from a script whose own command line contains that pattern kills the script.** A gate
    wrapper died at SIGTERM 143 with no output. Match on the PID, or run detached under `setsid` with a differently
    named log path.
41. **Before quoting a count from a patcher's docstring, count the deployed artefact.** The fp8 KV fork is described as
    "11 kernel definitions" in `tools/gen_fp8.py`, while the live program carries **12** — `g_ink_sconvt_dyn_kv_prep_store`
    and `g_ink_attn_split_span_l1` were born from fused twins *after* the fork and inherited the e4m3 addressing, so the
    patcher's scope and today's deployment legitimately differ. Say which of the two a number describes.

42. **A kernel's stride and element type are not evidence about which buffer it addresses.** The drafter's
    `g_dsp_kv_store_paged` stores at a 2048-byte stride, and a whole window was stopped on the inference that it was
    therefore writing into the target's 1024-byte pool. It was writing into its **own** region: `storage.loom` declares
    a second cache region (allocation 9, 2 planes, 2048 B/position, its own copy of the page table) and the warm stage
    is bound to `%draft_origins`/`%draft_cache`, while the target's stages get `%origins`/`%state`. Trace the command
    binding before concluding two regions alias. The same reasoning error produced a second, false claim that the
    deployed arena is over-allocated 2x: the deployed `storage.loom` has `%kv_position_bytes 1024` at `:51` and
    `%block_bytes 16384` at `:191`. And beware the local "reference" package copies — `reference/inkling-package/`
    holds `control.loom` (which does match the deployed sha), `prepare.loom` (which does **not**), and **no
    `storage.loom` at all**. Quote the deployed pins from the host, not a reference copy.

43. **`rocm-smi`'s KFD process table numbering is not the device index.** A quick read of
    `rocm-smi --showpids` showed two `loom-serve` processes both under "GPU(s) 1", which reads as a co-tenant on our
    card; `--showuniqueid --showmeminfo vram` said otherwise — `loom-serve-qwen35` is on GPU 0
    (`0x[serial]`, 31.94 GB of its own 34.21 GB) and our production is alone on GPU 1
    (`0x[serial]`, 20.82 GB used). The ledger had it right; the process table misled. Identify a device by its
    **unique id / PCI BDF**, never by the index two different tools happen to print.
