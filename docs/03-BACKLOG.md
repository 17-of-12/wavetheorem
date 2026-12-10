---
status: reference
owner: programme
---

# 03 — Backlog

Ordered. Each item states what "done" means and what blocks it. Items marked
**[GPU]** need the R9700 host; everything else runs on a CPU-only box.

Status legend: `DONE` (in this repository, verified), `NEXT`, `BLOCKED`.

## K-series — kernel-side discovery (needs the R9700 host)

| ID | Task | Done means | Status |
|---|---|---|---|
| K-1 | Reachability and boundary check | the R9700 host is reachable, a CPU-only checkout of this repo builds there, and the commands plus host identity are recorded in `docs/` | NEXT |
| K-2 | Kernel inventory, read-only | for each kernel: symbol, code-object hash, `gfx1201` target confirmed, wave size, VGPR/SGPR/LDS/scratch metadata, launch geometry, selected-by conditions; plus measured time share under the protected workload (2 and 4 concurrent long-context sessions) | BLOCKED on K-1 |
| K-3 | Compiler-identity gate on the real kernel | the `mul → shl` rewrite is applied to a real kernel slice and the emitted ISA is diffed before/after; the result (identical or changed) is recorded with hashes | BLOCKED on K-2 |
| K-4 | Freeze one contract | `schemas/contract.schema.json` instance: support domain, allocation bound, numerical contract, mandatory obligations, code-object + symbol binding for the chosen slice | BLOCKED on K-2 |
| K-5 | IRPF / profiling reality check | the installed `loom-benchmark` flag surface and IRPF bundle format are documented from an actual bundle, and it is stated whether the bundle contains final machine ISA (the design brief says not to assume it does) | BLOCKED on K-1 |
| K-6 | Benchmark harness viability | baseline noise measured over ≥5 independent ABBA blocks on an idle-lease device; a documented lease procedure; explicit refusal to stop or reset production | BLOCKED on K-1 |
| K-7 | Profiler capability probe | `rocprofv3 --version`, `rocprofv3-avail`, and one known memory-heavy control kernel to test whether counters are real on this installation. A zero L2/GL2C counter is recorded as *unknown*, never as zero traffic | BLOCKED on K-1 |
| K-8 | External gfx1201 kernel inventory | every external engine on the box classified by form (Loom IR / source / binary), evidence class and licence, with the kernel each proof artifact cites; recorded in `docs/27` | DONE — `docs/27-R9700-KERNEL-SOURCES.md` |

## WP-series — CPU-side (this repository)

| ID | Task | Done means | Status |
|---|---|---|---|
| WP-001 | Pinned Lean toolchain, no Mathlib | `lean-toolchain` + clean `lake build` in seconds | DONE |
| WP-002 | Typed pure expression domain with executable denotation | `WaveTheorem/Core/Expr.lean`, equivalence + congruence lemmas | DONE |
| WP-003 | Tile/lane layout theory | bounds, injectivity, tile disjointness, owner uniqueness, **exact-once coverage** for full grids | DONE |
| WP-004 | `Nat` → machine-address bridge | no-wrap theorem, `ofNat` round-trip, byte-access bound, interval disjointness | DONE |
| WP-005 | Rules as values carrying proofs | six rule families, each with a general soundness theorem | DONE |
| WP-006 | Certificate replay + reconstruction + pinned versions | `replay_sound`, `replay_matches_sound`, version refusal at replay | DONE |
| WP-007 | Structural axiom audit as a build gate | audited declarations grow with the library (207 today), build fails on `sorry`/`native_decide`/foreign axiom | DONE |
| WP-008 | Mutation suite | 31 fixtures: positive controls, refusals and no-op guards | DONE |
| WP-009 | Compiler-identity probe | `scripts/probe-compiler-identity.sh`, measured for `mul → shl` | DONE |
| WP-010 | JSON schemas for contract / KIR / certificate / report | `schemas/`, validated by the CLI | DONE (structural) |
| WP-011 | Rule registry mirror for non-Lean consumers | `rules/pure.toml` + `cli.py rules` agreement check | DONE |
| WP-012 | Deterministic KIR loader that emits `Expr` | JSON → `Expr` with unknown-field and unknown-op refusal, input-set validation, and a refusal for anything outside the supported spine | NEXT |
| WP-013 | Disassembly importer for the pilot vocabulary | a real `gfx1201` code object → typed slice with source mapping; refuse unknown opcodes instead of dropping them | BLOCKED on K-2 |
| WP-014 | Tail/masked-tile obligation | a theorem for masked tails plus the mutation that removes the mask | DONE — `WaveTheorem/Core/Tail.lean`: `tailTiles_cover`, `cover_exactly_once_masked`, `tail_active_iff`, `unmasked_tail_out_of_bounds`, the 5/4 and q8 witnesses; audit 207. Logical predicate only: the EXEC-mask bridge stays `UNSUPPORTED` per docs/02 §4 |
| WP-015 | Finite memory/coverage checker over a concrete launch configuration | positive fixtures plus tail, wrap, byte-range, duplicate-owner and alias mutations | NEXT |
| WP-016 | Wider spine (`sub`, `and`, `or`, `shr`) in `applyAt` | the narrowing in `Certificates/Replay.lean` is lifted, with refusal fixtures per new case | DONE — seven congruence lemmas, `applyAt`/`applyAt_sound`, Selftest positives/negatives, `pure.toml`/schema description; audit 207 |
| WP-017 | Static feature extraction from code objects | VGPR/SGPR/LDS/scratch, instruction mix, dynamic estimate inputs; missing values propagate as missing, never zero | BLOCKED on K-2 |
| WP-018 | V0 ranking + random control | a population ranked by transparent features, with a deterministic random baseline for comparison | BLOCKED on WP-017 |
| WP-019 | Content-addressed registry (SQLite + files) | idempotent jobs, expired-lease reclaim, atomic artifact writes, resume after interruption | NEXT |
| WP-020 | Report generator that cannot say `verified: true` | per-claim verdicts, evidence levels, axiom lists, unmodelled parts, artifact hashes | NEXT |
| WP-021 | Prove the checker cannot be widened by a candidate | a fixture where a certificate tries a stronger theorem name / weaker precondition and is refused by contract comparison | DONE — `replayAt_resolves`, `replay_resolves`, `trustErrors_nil`/`replay_trusts_registry`; `tests/test_cert_widening.py` (8 cases) |
| WP-022 | gfx1201 device record with provenance | `WaveTheorem/AMD/Gfx1201.lean`: every constant carries source and confidence; unverified ones are listed | DONE |
| WP-023 | Occupancy residency arithmetic | `WaveTheorem/AMD/Occupancy.lean`: slot bound, LDS cliff (proved), VGPR budget kept symbolic | DONE |
| WP-024 | Paged KV layout obligations | `WaveTheorem/Campaign/KvConfig.lean`: row disjointness, exact-once access ownership, exact row coverage, last-row-in-bounds | DONE |
| WP-025 | Deterministic parameter search + bundle | `wavetheorem-config-search` → TSV → CLI-validated JSON; ordering is a stated priority list, not a score | DONE |
| WP-026 | Device-record verification from the host | the KFD read-back in `docs/05-GPU-SESSION-BRIEF.md` §1 returns the expected values, or `r9700` is corrected | BLOCKED on K-1 |
| WP-027 | Dynamic instruction-count feature | count instructions actually executed for a candidate (loop trip counts from the frozen contract), not static disassembly length | NEXT |
| WP-028 | Memory-transaction and LDS bank-conflict model | deterministic model of the access pattern; validated against the card later | NEXT |
| WP-029 | Functional pre-flight via PantheonSim | candidate HIP binaries run under a `gfx1201` profile and produce correct output before the card is occupied | NEXT |
| WP-030 | LARK spike (1 day, read-only) | read `harsh-nod/lark` `docs/paper.md` plus one AMD reproduction (silu or rmsnorm); answer three questions: is lane count truly per-profile, what does a certificate look like on disk, what did the profile cost in files and false rejections. Output: a one-page adoption memo, no code from them vendored | DONE (output: `docs/07-LARK-PORT-MEMO.md`) |
| WP-031 | Loom IR slice extraction (the binding step) | `loom-compile --dump-ir-after-all --dump-ir-format=jsonl` on one kernel → a KIR instance conforming to `schemas/kir.schema.json`, with per-pass hashes; unknown ops refused, not dropped | NEXT |
| WP-032 | lavapipe functional gate | the same kernel executed through `loom-run --device=vulkan` with `--expected-kernel-buffer`, on CPU, before any card time; record what the Vulkan lowering does and does not validate (FP8 expected absent) | NEXT |
| WP-033 | Loom Reader for the pinned verifier | `language: "loom"` added; 11 tests (1 positive certificate, 10 named refusals); upstream patch at `third_party/lark-patch/` | DONE |
| WP-034 | Scalar vector lowering in the Reader | `vector<NxT>` load/store decomposed to scalar accesses when contiguous+aligned, refused otherwise; unblocks `g_ink_slot_to_slot`/`_to_buf`/`copy_*` | DONE — 884-line Reader in the patch; `g_ink_slot_to_slot` translates once slots are pinned |
| WP-035a | `preserves_outside` statement slot | memory outside an untouched region survives a launch; exported with the same axiom gate | DONE — `Lark/Preserve.lean`, 645 lines, seven theorems at `{propext, Quot.sound}`, proved execute → runLane → runWarp → runBlock → runGrid → runLaunch |
| WP-035b | `uniqueWriter` statement slot | exactly-once writes as a named obligation rather than a `decide`-over-trace side effect | DONE — `Lark/UniqueWriter.lean`, bridge `UniqueWriter_of_injective`, machine corollary, write-conflict link |
| WP-035c | Seeded-inout plumbing end to end | a partial-write kernel certifies instead of refusing `uninitialized-output` | DONE — `Task.mutable`, `loom-mutable` refusals, `LarkModelInOut`/`LarkModelInOutScalar`, byte-identical emission when unused |
| WP-036a | Structural indexing core (`IndexInj`) | row-major injectivity, exact-once coverage, nodeup rectangle enumeration, src/dst disjointness - pure Nat, no machine change | DONE — `Lark/IndexInj.lean` |
| WP-036b | `evalIndex` bridge: connect `IndexInj` to the machine's arithmetic | the side conditions of the real store arithmetic (slot copy, zero-state) closed by `rowMajor` lemmas rather than enumeration | PARTIAL — slot-copy half proved in `Lark/IndexEval.lean`; zero-state: both former blockers are resolved (single writer = `Lark/UniqueWriter.lean` from WP-035b; the zero-fill reference **is** expressible as a 256-literal stack — preflight `equivalence` passes on the pinned verifier, 2026-11-27; the `docs/09` §8 "inexpressible" premise was stale, corrected there). Scratch mirror `tmp/wp036b-zero/probe.lean` (`zeroAddr_eval`, `zeroOffset_inj`, `zeroAddr_inj`, `zeroState_exactly_once`, `zeroOffset_surjective`) compiles against the current tree, axioms ⊆ {propext, Classical.choice, Quot.sound}, re-verified 2026-11-27. What remains, precisely: (1) a structural constant-fill branch in the pinned generator `tmp/lark/lark_kernels/certificate.py` (its shape check refuses every non-seeded-slot-copy task; the working tail exists as scratch `tmp/wp036b-zero/run1/V3_struct.lean`); (2) registering the probe lemmas in the verifier tree + audit. Both are verifier-tree edits. Measured cost (docs/11 §11): default rendering >300 s (timeout), structural path ≈30–40 s — kill criterion 6 does not fire under it. Kill criterion 1's 2-week window (from `IndexEval`, 2026-11-24) closes **2026-12-08**; the unblock is ~0.5–1 day, inside the window |
| WP-037 | Kernel shortlist for the card session | `docs/08-KERNEL-SHORTLIST.md`: 174-kernel inventory, 17 gfx1201 twins, KV store path, dispatch-anomaly sweep | DONE |

## T-series — dual target, upstream backends, public release (`docs/13-ROADMAP.md`)

These come from the 2026-11-24 dual-architecture handoff. Track A of that roadmap (the
certificate finish line) is the WP-03x series above and stays first.

| ID | Task | Done means | Status |
|---|---|---|---|
| WP-038 | Rocjitsu qualification (backend, not belief) | pinned commit, isolated build, `gfx1201_r9700.json` runs a scalar copy kernel with a deterministic oracle; negative controls fail; target metadata proves it did not fall through to real hardware; per-run record format fixed | DONE — `docs/19-ROCJITSU-QUALIFICATION.md` negative controls, record format, no fall-through |
| WP-038b | Rocjitsu gfx1151 preset | the same kernel on `gfx1151.json`, with the same negative controls | BLOCKED on WP-038 |
| WP-039b | Kernel intake pipeline | a package is classified (Loom admissible, everything else refused with a next step), schema-checked, run through the Reader, and reported with blocked obligations per claim; `--strict` refuses claimed-but-unevidenced results | DONE — `python/wavetheorem/intake.py`, `schemas/kernel-package.schema.json`, `kernels/_template/`, `docs/14-KERNEL-INTAKE.md`, 44 tests |
| WP-039 | Differential fixture corpus | nine fixtures from `docs/06` §Rocjitsu (copy, addressing, wave masks, reduction, LDS/barrier, matrix, FP conversion, control flow, unsupported opcode) with expected outputs and independent oracles, run against every backend we have | NEXT |
| WP-040 | gfx1151 as a first-class instantiation | `WaveTheorem/AMD/Capability.lean` extracted as a record type; `Gfx1151.lean` filled from the APU; the shared theorems (layout coverage, `preserves_outside`, occupancy arithmetic) instantiate for both; a table says exactly which obligations do not | NEXT |
| WP-041 | Ablation: is the proof layer worth its cost? | five arms (deterministic+hardware, LLM+hardware, +static model, +Lean, +Lean+emulator) on identical workloads, seeds and correctness gates; report best valid speed, invalid candidates caught, GPU/CPU minutes, proof timeouts, simulator mismatch rate, and the cases where the proof layer cost more than it saved | BLOCKED on a card lease |
| WP-042 | Release 0.1 (formal core only) | clean-checkout CPU replay, axiom audit, schemas, capability records, three standalone examples, limitations stated, license and provenance decided, secret scan clean; no GPU needed | NEXT |
| WP-043 | Kernel package format | the handoff's per-kernel directory (`contract.json`, `spec.lean`, `reference.py`, per-target proofs, `certificates/manifest.json`, claim statuses from `docs/13` §4) instantiated for one kernel we have actually certified | DONE — `kernels/slot-copy-reduced` (Reader + Lark certificate, three `proved_concrete` claims); `tests/test_intake.py` shipped-package test |
| WP-044 | Evidence ledger | content-addressed experiment records (candidate, parent, rule ids, launch contract, seed, generator version, flags, proof/simulation outcome, estimate, measured timing, failure reason), idempotent jobs, resumable checkpoints | NEXT — extends WP-025 |
| WP-045 | Claim-status vocabulary in reports | every certificate and manifest carries `proved_symbolic`/`proved_concrete`/`tested`/`refuted`/`unsupported`/`timeout`/`not_attempted` with scope and artifact hash; no unqualified "verified" | DONE — manifests already enforced the enum; the certificate `claim` block now requires `status` and `scope`; `tests/test_cert_widening.py` case 7 |
| WP-046 | Fact settlement pass | the four rows of `docs/13` §6 answered by read-back, not by citation: 4-session context depth, wave mode from the descriptor, VGPR budget by flip test, card occupancy | BLOCKED on K-1 |

| WP-047 | Assert the build chain, then commit the deployed programs | `tools/c2/reproduce_program.sh` runs base -> unroll -> splice -> splits(256) -> retarget -> guard and asserts every intermediate; **run here, reproduces `3037bff8…` (6,054,850 B) exactly**. Remaining: commit the script's inputs to a repository and account for the `39fb7886…` guardoff control, which the chain does not produce | DONE (except the guardoff control) |
| WP-048 | Q1: C=256 split geometry certificate | text-exactness of the re-parameterization (diff against the declared constant sites), partition coverage for C=256, and combine-reads-what-was-written for live rows 1..16; reduced specialization first, per `docs/15` | DONE (config-level) — `SplitCombine` (45 theorems): exact-once split partition, combine read = split write for L=1..16, C=2048/2049 boundary; **refutation finding**: deployed `%chunk1` assume is a C=64 residual (`2097216`), violated for `n_keys` 2096962..2097152 at C=256 (`chunk1_assume_bound_refuted`); fix the generator before relying on that assume |
| WP-049 | Q2: U4 unrolling equivalence | guard equivalence (cheap) then four-key unrolling equivalence stated **bitwise**, with the partial-page fallback. Body + generators are in-tree (`docs/15` correction); blocked on WP-047's hash assertion and on a decision about symbolic-loop proofs | BLOCKED — WP-047 + `docs/11` row 15 |
| WP-050 | Q3: attention twin intake reports | `intake admit` over the eight `work/kernels/*.loom` bodies producing per-kernel blocked-obligation lists; no proof attempted (do-not-spend list) | NEXT |
| WP-051 | Grouped-scale KV layout lemmas | `WaveTheorem/Campaign/KvGroup.lean`: coverage, no-aliasing and in-record bounds for the 4-bit 72-byte record and the int8 260-byte row; registered in the axiom audit | DONE — 16 theorems, audit 46 declarations |
| WP-052 | Quantiser round-trip error bound | `quantize_dequantize_error`: round-to-nearest against an integer scale is within `±s/2`; clamp range for int8 and 4-bit; a witness that clamping breaks the bound. The f16-scale (rational) gap is stated, not claimed | DONE — `WaveTheorem/Campaign/KvQuantError.lean` |
| WP-053 | Bind the KV layout to a kernel package contract | a `kernels/<kv4>/contract.json` whose layout claims cite `WP-051` and whose `src/kernel.loom` is the actual quantiser; requires the KV4 kernel (T2) to exist in Loom form | BLOCKED on T2 |
| WP-054 | Port the dyadic f16 scale bound to core | `KvScale.roundsTo_quantize` states the half-scale bound in the common denominator, and `quantize_eq_scaled` proves the core formula is the rational floor for odd scales. The f16 bit decode remains a named gap (WP-059) | DONE — `83ac46b`, `26f1692` |
| WP-055 | Biased 4-bit quantiser (the zero-point gap) | `KvBias`: `quantize4 = clamp 0 15 (quantize x s + 8)`, `dequant4 q s = (q-8)*s`, the sufficient no-clamp bound, the clamp/shift bridge (`clamp_shift`, `quantize4_eq_signed`), and a witness that the bias is necessary | DONE — `09a4c0e` |
| WP-056 | Paged block-table index arithmetic | `WaveTheorem/Campaign/KvPage.lean`: page index/offset round trips and the no-alias theorem for an injective block table; matches CK `page_block_navigator.hpp` | DONE — `5fdf576` |
| WP-057 | Token × head int8 KV rows | `KvHeadRow`: distinct (token, head) pairs map to distinct 260-byte rows. The flat token-major model is **not** the Radiance layout; superseded by WP-061 | DONE, CORRECTED by WP-061 — `35da3a9` |
| WP-058 | Dyadic quantiser tie lemma | `KvScale.quantize_eq_scaled` proves `quantize X S = (2*X+S)/(2*S)`, so the core formula is the rational floor for odd scales | DONE — `26f1692` |
| WP-059 | f16 bit decode to Dyadic | `F16Decode`: sign/exponent/mantissa decode to a reduced integer pair in lowest terms; denominator is a power of two ≤ 2^24 (subnormals reduce: `0x0002` is `1/2^23`); Inf/NaN rejected; seven concrete patterns proved. Scale positivity is the caller's side condition | DONE — `0c5cd4d` |
| WP-060 | `KvConfig` estimator honesty | `efficiencyScore` is gated on `rowsFit`; an illegal config scores 0 and the legal formula is unchanged (`efficiencyScore_eq_zero_of_not_rowsFit`, `efficiencyScore_eq_of_rowsFit`) | DONE — `04230a8` |
| WP-061 | Block-strided token/head layout | the Radiance int8 cache is `[pool_blocks, n_head_kv, block_size, 260]` (verified on [gpu-host], `~/radiance-src` HEAD `1cf294f`), so the head stride is `block_size * 260`, not `260`. `KvBlockRow` models the real strides, proves no aliasing, and witnesses that the flat model puts head 1 at 260 while the real layout puts it at 128*260 | DONE — `f07ab5e` |
| WP-062 | Bind the paged f16 KV store to a kernel package | `KvStorePaged` proves the address arithmetic of the deployed `@g_kv_offset`/`@g_kv_offset8` (page 16, physical slot, plane stride, injectivity with the `pos < blocks*16` bound; the position-free form is refuted by `kvBytes_inj_unbounded_refuted`). Contract and code object (`e3c86d3e…`, from `9bcdfe18…`) are complete; `kernels/kvstore-paged-f16` uses a `source-extraction` binding (program + line ranges + slice digest, proof byte-copied from the audited module) | ADMITTED (source-bound, strict) — `0e61459` + binding gate; hardened allowlist/theorem/artifact/path checks and `certificates/kernel.gfx1201.hsaco` stored; report `out/intake/kvstore-paged-f16.json`; Reader v0 cannot translate it |
| WP-063 | First Reader-translated package | assemble `kernels/slot-copy-reduced` from `fixtures/loom/g_ink_slot_to_slot.reduced.*`; contract/provenance/README/manifest; `intake admit --strict` reports `reader.outcome = translated`; **certified**: `mutable: ["dst"]` seeded in-out task + `lark verify`/`lark check` certificate (`certificates/lark/`), all three claims `proved_concrete` | DONE + CERTIFIED — `5b77332` + certificate upgrade |
| WP-066 | Bind the live production program | `kvstore-paged-f16-live`: live program `13762314…`, helper/entry slice byte-identical to `9bcdfe18…`, same artifact `e3c86d3e…`; T1 combine present in the live program | DONE — strict source-bound, report `out/intake/kvstore-paged-f16-live.json` |
| WP-068 | FP8 KV row/layout | `KvFp8Row`: 1024-byte row = 8 heads x 128 elems, `fp8Elem` map, exact cover, K/V planes `2s`/`2s+1`, plane disjointness, in-plane advance, and the cross-page refutation; matches the live fp8 writers | DONE — audit 207 |
| WP-067 | q8 quantiser proof | `Q8Quant`: `quantizeQ8 = if amax=0 then 0 else quantizeHalfAway (127*v) amax`; zero group, i8 range `[-127,127]`, two-sided half-scale error, `(±1,2)` half-tie vs the floor rule, cleared-denominator reconstruction; f32 division/round and f16 scale named gaps | DONE — audit 207; brute force 16,383 integer pairs |
| WP-065 | Roundf + bias composition | `KvRoundBias`: `quantize4R = clamp 0 15 (quantizeHalfAway + 8)`, the strict unclamped band `-17s < 2x < 15s`, the half-scale bound there, the `(-1,2)` tie witness (kernel stores 7, floor model 8), and agreement away from negative half-ties | DONE — `70097f9`; audit 120 at the time, 207 now |
| WP-069 | Split-generator assume bound | the `%chunk1` assume must be `n_max + C - 1` for the actual C; a C=64 residual must not survive a C=256 path | DONE (regenerated 2026-11-30, inkling `c0cabe0`) — the generator fix landed 2026-11-28 but the artifact was never regenerated (the backlog was right, `TODO.md`'s DONE mark was premature); the reproduce chain now carries `n_max + C` (regenerated base `d9e1dd…`; its normquant variant `0cd71559…` differs from the deployed `113c95b7` in exactly the five assume literals); the deployed `113c95b7` still carries the residual until the next deployment; see `chunk1_assume_bound_refuted` |
| WP-064 | Reader v1 decision | reopen only when ≥3 queued kernels need memory-indexed indices; minimum scope: `Index.load`, i64, dynamic views, `func.call` inlining, subgroup ids (never FP/reduce semantics), new patch version, own lane. ADR-014 | BLOCKED (trigger not met) |

## Non-negotiables carried into every work item

Production targets are read-only: no kernel-package, service, model-file, ROCm or
boot-configuration change on either the R9700 or Strix Halo deployments. A proof or a
simulator pass never authorises a deployment. No unsupported instruction, mask or
asynchronous effect is ever treated as a no-op. Formal proof, bounded verification,
simulation, differential test, timing estimate and measurement stay distinct in every
artifact.

## Why WP-012 comes before more theorems

The library is currently a proof engine with no input path. Until a validated
loader exists, every "candidate" is hand-written Lean, which is exactly the
workflow that does not scale and that the design brief forbids for candidates. The
loader is small, testable, and it is what makes the refusal tests meaningful for
inputs that arrive as data.

## Milestone mapping

| Milestone (design brief) | Covered by |
|---|---|
| M0 discovery | K-1, K-2, K-5, K-7 |
| M1 CPU proof pilot | WP-001 … WP-009, WP-021 |
| M2 real artifact extraction | WP-013, K-3 |
| M3 finite layout/memory safety | WP-014, WP-015 |
| M4 baseline + ranking | WP-017, WP-018, K-6 |
| M5 closed-loop pilot | WP-019, WP-020, K-4 |
| M6 Loom workload validation | K-4 plus the isolated-instance procedure from the earlier `inkling2_r9700_*` handoff |
| M7 deeper semantics (LDS, cross-lane, FP8 bits, WMMA) | not started; each needs its own model and refusal set |

## Standing risks

| Risk | Mitigation in place |
|---|---|
| Proving the wrong program | binding fields in `kir.schema.json`; `replay_matches_sound`; no claim without a code-object hash |
| Vacuous or weakened proof | pinned theorem statement list in `AxiomAudit.auditedDecls`; contract is data, not candidate-supplied |
| Unsupported construct modelled as no-op | `UNSUPPORTED` verdict; narrow `Expr` domain; explicit fail-closed list in `02-TRUST.md` §4 |
| Spending GPU time on compiler-erased rewrites | WP-009 gate, measured negative for `mul → shl` |
| Candidate executing code in the verifier | candidates are JSON data; no Lean source path exists |
| Losing reproducibility | toolchain pin, no external Lean deps, hashes in every report |

## V-series — verification gaps (CPU-only unless stated)

| ID | Task | Done means | Status |
|---|---|---|---|
| V-1 | **Ordering obligations, not just bounds.** LARK proves index/bounds statements over Loom IR; it has no notion of *happens-before*, so async copies, `kernel.subgroup.shuffle` (471 sites in the deployed program) and resource-reuse ordering are tested, never proved. Read arXiv:2611.33817 (SentryWard, verified 2026-12-01) and decide whether a schedule-independent happens-before graph is expressible over gfx1201 wavefronts and the Loom subgroup primitives we actually use. | a written verdict: expressible (with the obligation set it implies and where it plugs into L1/L2) or not expressible (with the reason), plus the smallest kernel that would demonstrate it | NEXT |
| V-2 | **Emit an unsupported-construct census.** Every `UNSUPPORTED`/fail-closed path taken over the deployed program, counted, so the coverage boundary of `02-TRUST.md` §4 is a number rather than a list. | a generated table, regenerated by a script, naming each construct and the kernels that hit it | NEXT |

Source of V-1: `[project-home]/projects/loom-optimized/docs/RESEARCH-WATCH.md` §5, screened 2026-12-01.
