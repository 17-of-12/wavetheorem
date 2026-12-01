# WaveTheorem handoff

**Start at `[project-home]/AGENTS.md`.** It carries the tree map, the host policy, the pinned
artifact hashes, the command chains, the facts worth not re-grepping (layer counts, window constants, kernel
index) and the list of traps that have already cost someone turns. This file keeps the narrative behind the
work; `AGENTS.md` keeps the operational facts.

**Audience:** the agent (or human) picking up the kernel-optimisation work.
**Status of this repository:** scaffolded and green. It builds, its self-test
passes, and its axiom audit runs as part of the build. It contains **no GPU code
of its own and no performance results**; it has a pinned Loom IR Reader and two
strict-admitted kernel packages, and it does not claim more than that.

> **Current state (2026-11-27).** The audit is **207 declarations**.
> `kernels/slot-copy-reduced` is the first Reader-translated, strict-admitted
> package with a Lark certificate; `kernels/kvstore-paged-f16` is the first
> source-extraction package and `kernels/kvstore-paged-f16-live` binds the
> production program `13762314…` (live at this snapshot's date; superseded 2026-11-28 —
> `docs/34-DEPLOYMENT-LEDGER.md`; Reader v0 cannot express the memory-indexed
> page table; `docs/14` §1b). The
> measured "18 declarations" block in §4 is the 2026-11-23 snapshot and is
> historical.
**Read this file, then `01-ENVIRONMENT.md`, then `03-BACKLOG.md`.**

---

## 1. Why this repository exists

The design brief (`~/Downloads/rdna4-lean-kernel-optimizer-handoff.md`, 2026-11-23)
proposes a proof-guided kernel optimiser: cheap CPU filters first, Lean-checked
certificates for explicitly modelled properties, compilation and a small
calibrated model next, and real gfx1201 hardware last. The goal is to find faster
kernels while spending fewer GPU experiments, and to accumulate reusable,
checked knowledge about RDNA4.

That brief is a design document, not an implementation. This repository is the
first implementation slice: the piece that can be built and checked **without a
GPU**, so that the GPU-attached work later has something honest to plug into.

## 2. Two hosts, one boundary

| Host | What it has | What may run there |
|---|---|---|
| CPU workstation (where this repo lives, `[user]-Venus-series`, Phoenix1 APU — a gfx1103-class device, not the target) | Lean 4.36.0 via elan, clang 21.1.8 with an `amdgcn` target, python3, no ROCm userland, no Loom tree, no IRPF bundles | everything in this repo: proofs, replay, schemas, registry, CPU-side static analysis, offline AMDGPU compilation via `clang -nogpulib` |
| R9700 host (per the earlier `inkling2_r9700_*` handoff: one Radeon AI PRO R9700, gfx1201, eGPU at PCI `64:00.0`, alongside an unchanged gfx1151 deployment) | Loom, ROCm, `loom-benchmark`, IRPF profiles, live `loom-serve-gfx12.service` on `127.0.0.1:8402` | read-only inspection, isolated benchmark work under an approved lease, staged artifacts |

**The boundary is not negotiable.** Nothing in this repository touches the live
service, the installed ROCm/toolchain or the model files. The CPU side must stay
useful with no usable ROCm device, and it is: `lake build`, the self-test and the
compiler-identity probe need no device and no ROCm userland.

**This is the first thing the next agent must confirm** — that the R9700 host is
reachable from wherever the work will actually run, and that a CPU-only checkout
of this repo builds there too. If it is not reachable, everything below that
depends on real artifacts is blocked and must be reported as blocked, not
substituted with assumptions.

## 3. What is implemented, and how to verify it

```bash
cd [project-home]
export PATH="$HOME/.elan/bin:$PATH"

lake build                  # ~3 s cold, pinned toolchain, no Mathlib
./.lake/build/bin/wavetheorem-selftest
./scripts/probe-compiler-identity.sh
```

Expected, and measured on 2026-11-23:

* `lake build` ends with one `axiom audit: 207 declarations, all within
  [propext, Classical.choice, Quot.sound]`, then `Build completed successfully`.
  A `sorry`, a `native_decide`, or a foreign axiom anywhere in the audited list
  turns this into a **build failure** (`WaveTheorem/Checks/AxiomAudit.lean`). The
  18-declaration block is the 2026-11-23 snapshot; the count grows with the library.
* `wavetheorem-selftest` prints `31 passed, 0 failed`: positive controls, refusal
  fixtures, and no-op guards (unknown rule, wrong path, position outside the
  supported spine, reconstruction mismatch, stale rule version, non-power-of-two
  constant, wrong shift amount, …).
* `probe-compiler-identity.sh` prints `VERDICT: identical instruction streams.`

Implemented, in Lean, with proofs (no `sorry`, no axioms beyond the three
foundational ones):

| Module | Obligation |
|---|---|
| `WaveTheorem/Core/Expr.lean` | 64-bit pure expression domain, executable denotation, semantic equivalence, congruence lemmas |
| `WaveTheorem/Core/Layout.lean` | tile/lane indexing: bounds, injectivity, tile disjointness, **exact-once coverage over a full grid** |
| `WaveTheorem/Core/Address.lean` | the `Nat` → machine-address bridge: no-wrap condition, `ofNat` round-trip, byte-access bounds, interval disjointness |
| `WaveTheorem/Rules/Registry.lean` | a rule is a value carrying its own soundness theorem; id + version provenance |
| `WaveTheorem/Rules/Pure.lean` | six rule families (eight registry entries), each with a general soundness theorem |
| `WaveTheorem/Certificates/Replay.lean` | path-addressable replay, `replay_sound`, reconstruction check, pinned-version citations |
| `WaveTheorem/Checks/AxiomAudit.lean` | structural axiom audit, run at build time |
| `Selftest.lean` | the mutation suite: 4 positive controls, 10 refusal / no-op guards |

## 4. What the next agent should do first

If you know the task but not the document, read the map first:
`docs/29-READING-MAP.md`.

In order. Do not start at 4.

1. **Confirm the boundary** (§2). Record the exact host, paths, hashes and the
   commands used, in `docs/` — not in chat.
2. **Produce the kernel inventory on the R9700 host** (read-only). What kernels
   exist, what their symbols and object hashes are, what the launch geometry and
   resource metadata are, and which of them dominate measured time under the
   protected workload (two and four concurrent long-context sessions). Capture
   raw `rocprofv3` kernel traces if the installed ROCm supports them; if it does
   not, record that, and use event timing.
2b. **Read `docs/06-TOOLING-CRITIQUE.md`** before adopting any upstream method. It
   records what each named project actually is, and the measured costs. In
   particular LARK has no author code release, and its independent implementation
   is wave64 CDNA work with a CUDA/HIP source front end.
3. **Pick one target slice and freeze a contract** for it (`schemas/contract.schema.json`):
   inputs, outputs, addressing formula, allocation bound, numerical
   contract, and the exact obligation set. The slice must be narrow enough to
   state the address expression in ≤ ~20 nodes. Record the code-object hash and
   the symbol. If the honest answer is "we cannot tie a source expression to the
   emitted ISA", say so — that is a finding, and it blocks step 4 for that slice.
4. **Extend the trusted library** only as the frozen contract demands, following
   `02-TRUST.md` §"Changing the trusted library". Then replays can be produced.
5. **Run the compiler-identity gate before any GPU spend.** For every rule family
   the campaign intends to use, check whether the rewrite survives `-O2` on the
   real kernel. The measurement for the `mul → shl` family is already in
   `01-ENVIRONMENT.md` and it is negative. Repeatedly paying for proofs and GPU
   time on rewrites that leave the instruction stream identical is the single
   most likely way to make this project worthless.
6. Only then: shortlist, GPU correctness, benchmark, report.

## 5. What not to do

Each of these is a real failure mode, not a style preference.

* **Do not search a dimension the compiler normalises.** Measured: `lane * 16` and
  `lane << 4` produce byte-identical instruction streams at `-O2` on
  `gfx1201` (`scripts/probe-compiler-identity.sh`). The same is true of the rest of
  `WaveTheorem/Rules/Pure.lean` by construction — that file exists to prove the
  machinery works, not because it will make a kernel faster.
* **Do not promote anything on the strength of a Lean proof.** A proof is about a
  model. It says nothing about whether the compiler emits that model, whether the
  dispatch selects it, or whether it is faster. Those are separate verdicts.
* **Do not let a candidate change its own contract.** Preconditions may not be
  strengthened, obligations may not be dropped, and a `UNKNOWN` is never a `PASS`.
* **Do not model an unsupported construct as a no-op.** `UNSUPPORTED` is a
  first-class verdict with a reason string.
* **Do not touch the live service to get a lease.** No `systemctl stop`, no GPU
  reset, no clock changes on a production host. If exclusive access is not
  available, do CPU work and queue the GPU work.
* **Do not report an artifact you did not read back.** Hashes, ids, row counts,
  file contents: paste the read-back.
* **Do not treat a profile sum as a critical-path saving.** Overlapping work means
  the fractions do not add to wall time.

## 6. Interfaces a kernel-side agent will use

| Path | Purpose |
|---|---|
| `schemas/contract.schema.json` | what the kernel is required to do; support domain; numerical contract; mandatory obligations |
| `schemas/kir.schema.json` | the typed pure-expression slice (64-bit) plus its provenance binding |
| `schemas/certificate.schema.json` | ordered rule citations with pinned versions and positions |
| `schemas/report.schema.json` | per-claim verdicts with evidence type, scope, assumptions, unmodelled parts |
| `rules/pure.toml` | the registry mirror the Python/C++ side reads; must agree with `WaveTheorem.Rules.Pure.trustedRules` |
| `python/wavetheorem/cli.py` | `rules`, `selftest`, `check-cert` (structural only), `probe` |

Adding a rule requires **both** sides: a Lean theorem in `WaveTheorem/Rules/` and an
entry in `rules/pure.toml`, and the versions must match. A certificate citing a
rule the Lean registry does not have at that version is refused at replay
(`WaveTheorem/Certificates/Replay.lean`, `replayAt`), not silently accepted.

## 7. Reporting format

Every result carries (a) the claim, (b) the evidence type from
`02-TRUST.md` §1, (c) its scope and assumptions, (d) what it does **not** cover,
and (e) the artifact hashes it refers to. A campaign report that collapses these
into `verified: true` is a defect. When something is blocked, report the blocker
and the evidence for it; do not fill the gap with a plausible assumption.

## Proof loop: read `docs/18-PROOF-WORKFLOW.md` before writing Lean

Measured on this box: `lake build` with nothing changed is 0.14 s, importing the library is 0.66 s, and a
generated certificate's elaboration is 58-102 s. **The cost is the proof term, not the toolchain**, so
persistent Lean servers, snapshot caching and proof-state reuse do not fix our bottleneck — citing a lemma
instead of evaluating the machine does. `docs/18` records the measurements and the verdict on each tool;
the short version lives in the `wavetheorem-lean-loop` skill.

Non-negotiables for any agent touching proofs here: no `sorry`/`admit`/`native_decide`/new `axiom`; never
raise `maxHeartbeats` above 1M to make something pass (the gate refuses it); every new theorem added to
`auditedDecls` or it is not audited; every Lean invocation in an agent loop bounded by `timeout 300`, one
attempt, no polling; report the cost you measured.

If a statement needs rational or real arithmetic that core Lean cannot express
(an f16 scale, an error bound with division), derive it in the Mathlib
scratchpad first: `docs/28-MATHLIB-SCRATCHPAD.md`, a separate Lean 4.19 package
under `tmp/mathlib-lab`. It is never imported by `WaveTheorem`; the proof is
ported to core and audited. Measured cost there is 5.8 s no-op, 13.5 s per edit,
5 GB RSS, so it is for derivations only, not the normal loop.

## Hosts: where work is allowed to run

- **[gpu-host] ([ip]) is production.** Two `loom-serve` services (Inkling-2-Mini on `gfx1201`,
  Qwen3.6-35B on the other card) plus `[gpu-host]-gpu-api`, one unified-memory GPU each. Read-only ssh is
  fine; builds, containers, benchmarks and service changes are not. The only service any agent touches
  there is loom, and only as directed. There is no `/opt/rocm` on [gpu-host] (an earlier note said there was).
- **[emulator-host] (localhost) is where everything else lives**: proof work, kernel work, tests, and the
  **Rocjitsu emulator** (`docs/19`, `scripts/rocjitsu-qual/setup-[emulator-host].sh`). 16 cores, 60 GB RAM with
  ~34 GB free, 705 GB disk, clang 21 with an `amdgcn` target, docker and podman. No ROCm installed and no
  gfx1201 card - neither matters, the emulator runs on the CPU with ROCm user-space extracted from an
  image.
- A 25 GB Rocjitsu/ROCm build tree was left in `[user-home]/rocjitsu-qual` on [gpu-host] and has been
  deleted; the committed artifacts in `scripts/rocjitsu-qual/` are the record.

**What the emulator buys**: deterministic correctness on gfx1201 semantics with no card, and per-launch
activity counters (`wgs`, waves/workgroup, `wave_instructions`, instruction-mix) keyed by `dispatch_id`.
**What it does not buy**: cycle timing. `wall_seconds` is simulation wall time, not silicon. Every
speedup claim still needs a real card.
