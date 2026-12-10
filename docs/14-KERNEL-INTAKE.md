---
status: normative
owner: proofs
---

# 14 — Kernel intake: the pipeline a manually written kernel must pass

**What this is:** the gate between "a kernel someone wrote" and "a proof
attempt is worth scheduling". It is built to **refuse clearly and report
accurately**, not to accept more. Intake never marks a claim proved, and a
claim moves only on evidence with a hash (`docs/13` §4 vocabulary:
`proved_symbolic`, `proved_concrete`, `tested`, `refuted`, `unsupported`,
`timeout`, `not_attempted`).

**Tool:** `python3 python/wavetheorem/cli.py intake {classify|admit|ledger}`
(implementation: `python/wavetheorem/intake.py`; manifest schema:
`schemas/kernel-package.schema.json`; package skeleton:
`kernels/_template/`).

## 1. The stages, and what each can and cannot prove

| Stage | Checks | Can prove | Cannot prove |
|---|---|---|---|
| 1. **classify** | file content, from evidence: `kernel.def`/`kernel.launch.config` at line start (Loom IR), `__global__` (HIP/CUDA), `.version` header (PTX), LLVM `ModuleID`/`target datalayout`, else `unknown` | what the file *is* | nothing about correctness; a `func.def` helper is Loom text but not a certifiable kernel |
| 2. **contract** | `contract.json` parses, validates against `schemas/contract.schema.json`, and its sha256 matches the manifest's content-addressed pointer | that the claims bind to a specific, unaltered contract | that the contract is the right one (it is trusted input; intake does not second-guess it) |
| 3. **reference** | `reference.py` exists and is readable | that an independent oracle file is present | that the reference is correct — intake never runs it; a stub that raises is still "present" |
| 3b. **binding** | the manifest's optional `binding` block: `reader` (default) or `source-extraction` (see §1b). For source-extraction: program hash, line ranges, slice hash, byte-exact extraction, a proof file that is a byte copy of the named canonical module, a theorem name on every asserted claim, and hash-backed artifact evidence | that the kernel file is a digest-bound slice of a named program, that the cited proof is the audited module, and that the named theorem occurs in it | that the transcription from that slice into the Lean model is faithful — that step is review-trusted |
| 4. **Reader** | the pinned Loom Reader (`tmp/lark`, `docs/09`) parses `task.json` and translates the kernel, or refuses with a named code | that the kernel is inside the Reader's supported subset *for this task* | any obligation — translation is parsing plus geometry, not a proof; if the pinned checkout/venv is absent the stage fails closed (exit 3), never "assume fine" |
| 5. **obligations** | claim statuses against the evidence list (paths + sha256, hash-verified); which `not_attempted` claims exist and what blocks each | that a non-`not_attempted` claim actually cites hash-verified files | that the cited evidence is a real proof — a certificate must still replay in Lean (`WaveTheorem.Certificates.replay_matches`); intake does not read Lean |

**The rule:** a claim moves off `not_attempted` only on evidence with a
hash. `proved_concrete` means a finite case, never "all shapes"; `tested`
means a named test set, never a theorem; a timeout is `timeout`, never
"false". There is deliberately no status meaning "probably fine".

### 1b. Binding kinds

The manifest may carry one optional `binding` object (`schemas/kernel-package.schema.json`).
Absent or `"kind": "reader"` means the Reader path above; existing packages
are unchanged.

`"kind": "source-extraction"` is for a kernel the Reader v0 cannot express
(for example, a page table is a memory-indexed index, which the Reader's
structural `Index` model does not have). It binds the package to a **named
program** and a **byte-exact slice** of it:

```json
"binding": {
  "kind": "source-extraction",
  "source": {
    "program_path": "/absolute/path/to/llm.loom",
    "program_sha256": "<64 hex>",
    "line_ranges": [[10, 62], [40379, 40506]],
    "slice_sha256": "<64 hex>"
  },
  "proof": {
    "path": "spec.lean",
    "sha256": "<64 hex>",
    "module": "WaveTheorem.Campaign.KvStorePaged"
  }
}
```

Intake then, in order and fail-closed:

1. requires `program_path` to be absolute and readable, and its sha256 to
   match `program_sha256`;
2. hashes `src/kernel.loom` against `slice_sha256`;
3. validates every range (`1 <= a <= b <= lines`, no overlap), re-extracts
   the ranges from the program, and requires the byte concatenation to equal
   `src/kernel.loom` exactly (no header, no trailing-newline guess);
4. requires `proof.path` to exist and hash-match `proof.sha256`; requires
   `proof.module` on every path and requires `spec.lean` to be a byte copy of
   `WaveTheorem/...lean` (same sha256); the proof file must also be listed in
   `evidence` with the same hash;
5. allows an asserted claim only when its `property` is in the address/layout
   allowlist `address_equivalence`, `bounds_in_allocation`,
   `byte_range_valid`, `no_address_wrap`, plus `numerical_bitwise` in its
   **byte-level reading** (ADR-017): for a copy kernel, "the store's bytes
   are the load's bytes" is address/layout arithmetic on the element index
   map with the element type opaque. A value-preservation reading of
   `numerical_bitwise` (f16/fp value semantics) is still a machine property
   and still needs a Reader/certificate - the claim's `scope` field must say
   which reading it is. The allowlist also carries the three
   **stride-agreement records** (added 2026-12-07, the first adjudicated
   decision against the f16 layout split, AGENTS trap 46):
   `stride_agreement`, `stride_agreement_deployed_pair`,
   `stride_agreement_split_refuted_f16_arena`. They are static address
   arithmetic - reader/writer per-position stride agreement is the necessary
   condition for a coherent layout - proved in the byte-identical proof file,
   each with a Challenge twin and a theorem name in that file; the refuted
   record is a Lean-checked statement, adjudicated by
   `scripts/stride-agreement-check.py`. Every other obligation is a machine
   property
   (`race_freedom`, `preserves_outside`, `unique_writer`, `coverage_exactly_once`,
   `barrier_convergence`, `tail_mask_correct`, `numerical_error_bound`) and
   needs a Reader/certificate. The allowlist is deliberate: `property` is
   free text, so a denylist is evadable by spelling;
6. requires a `theorem` name on every asserted claim (`proved_*`, `tested`,
   `refuted`) and checks that the name occurs in the byte-identical proof file;
7. requires every non-null `targets[].artifact_sha256` and the contract's
   `kernel.code_object_sha256` to be backed by a hash-verified `evidence`
   entry, so "the certified thing is the claimed thing" has a file behind it;
8. confines `evidence[].path`, `contract.path` and `proof.path` to the
   package: absolute paths, `..`, and symlinks that escape are refused, and
   the program path must be a regular file below a 256 MB cap.

On success the report says `"reader": {"outcome": "source-bound", ...}` with
the program hash, slice hash and ranges, and the Reader is **not run**.
`task.json` may remain as an inert draft; the report labels it so. Exit 0
under `--strict` means the digest binding and the package skeleton hold — it
does **not** mean the transcription is machine-checked. The trusted step is
named in the manifest's `assumptions` and must be cited by reports.

The Reader remains the stronger binding: it machine-checks the translation.
Source-extraction is the honest lower level for kernels outside its subset,
not a way to claim machine obligations (docs/02 §3). Two residual limits are
deliberate: a claim is not cross-checked against `contract.obligations` (the
manifest may cover a subset), and the theorem check is textual — the name must
be a declaration in the file, but namespace scoping is not resolved. A
source-extraction package is also only re-admittable on a host that still has
the absolute `program_path`.

## 2. The package

```
kernels/<kernel_id>/
  README.md                     what this kernel is; human-facing
  task.json                     the Reader's task: entry, buffers, launch, pins, mutable (docs/09 §4)
  contract.json                 the trusted contract (schemas/contract.schema.json)
  spec.lean                     Lean spec/proof — a stub must never be quoted as a proof
  reference.py                  independent CPU reference
  src/kernel.loom               the kernel, Loom IR — the only admissible source format
  provenance.json               origin, author, license
  Challenge.lean                the unproved statement record (docs/32) — required once any
                                claim is proved; checked by the challenge comparator
  certificates/manifest.json    the claim manifest (schemas/kernel-package.schema.json)
```

The manifest's nullable fields (`contract`, `targets`, `evidence`,
`provenance`) **must be non-null exactly when some claim is
`proved_*` or `tested`** — that direction is a schema constraint
(`if`/`then`/`contains` in the manifest schema). JSON Schema cannot check
files, so the rest is enforced in code and documented here: every `evidence`
entry and the contract pointer must name an existing file whose sha256
matches; a claim in `proved_*`/`tested`/`refuted` status requires a
non-empty, hash-verified `evidence` list (the `refuted` case is code-only,
because the schema rule is scoped, per the vocabulary policy, to
`proved_*`/`tested`).

**`admit` exit codes** (same contract as the rest of the CLI): `0` admitted
(strict: zero findings at all), `1` not admitted, or strict findings,
`2` package dir missing, `3` Reader infrastructure unavailable. A
source-extraction package does not need the Reader venv and never returns 3.
**`--strict`** (the batch gate) additionally requires the full skeleton:
`contract.json`, `README.md`, `spec.lean`, `provenance.json` present, and
manifest `contract`/`targets`/`provenance` non-null — even when every claim
is still `not_attempted`; a source-extraction binding also needs
`source`, `proof`, `proof.module`, and a contract `kernel.source_revision`
equal to the program hash. A claim marked proved without
evidence, a missing required field, or an unreadable file fails the whole
admit. A package with a proved claim also owes a `Challenge.lean` matching
its proved theorems (docs/32): the comparator is fail-closed, and its
sabotage test — a weakened hypothesis must be rejected — is in
`tests/test_challenge.py`.

## 3. Refusal table

Intake-level (before the Reader):

| Refusal | When | What to do |
|---|---|---|
| `format:cuda_or_hip` | kernel has `__global__` | compile to Loom IR with `loom-compile`, or hand-port to the Reader's subset (`docs/09` §3) |
| `format:ptx` / `format:llvm_ir` / `format:unknown` | no Loom markers | same: the Reader reads Loom IR text only |
| `manifest: schema-invalid` | missing required field, bad status vocabulary, null where non-null is required | fix the manifest; copy the fields that are null into real content |
| `contract: sha256 mismatch` / `invalid` | contract file not what the manifest points at | re-hash; a stale pointer means the contract changed without the claims |
| `evidence: ...` | listed evidence file missing, unreadable, or hash mismatch; asserting claim with empty evidence | re-hash or remove the claim |
| `source-binding: program sha256 mismatch` / `program file unreadable` / `program_path must be absolute` | the named program is missing, relative, or not the one hashed | fix `binding.source.program_path`/`program_sha256`; never proceed on a near match |
| `source-binding: slice sha256 mismatch` / `extraction mismatch` | `src/kernel.loom` is not the exact slice of the named ranges | re-extract the ranges; do not add a header or a trailing newline |
| `source-binding: line_ranges[...] ...` | range out of bounds, reversed, or overlapping | fix the ranges |
| `source-binding: obligation ... can only support ...` | an asserted claim is outside the address/layout allowlist | remove the claim; it needs a Reader/certificate, not a hash |
| `source-binding: claim ... has no theorem name` / `theorem ... does not occur` | an asserted claim is not tied to a declaration in the proof file | add the declaration name and make it appear in the byte-copied module |
| `source-binding: ... artifact_sha256 is not backed by an evidence entry` | a target or contract artifact hash has no hashed file | add the code object to `evidence` (and the package) or drop the artifact claim |
| `source-binding: program is byte-identical to the kernel slice` | the named program is a copy of the kernel | bind a real program; a digest is not a source if it is the same file |
| `source-binding: contract kernel.source_revision is required ...` / `does not equal ...` | the contract does not name the program digest | add `kernel.source_revision` equal to `program_sha256` |
| `source-extraction requires a real kernel.code_object_sha256; the zero placeholder is refused` | a source-extraction contract carries the zero sentinel | compile and store the code object, or drop the artifact claim |
| `binding-proof: ...` | proof file missing/hash mismatch, `proof.module` missing, or the proof is not listed in `evidence` | name the canonical module, make `spec.lean` a byte copy, and list it in evidence |
| `strict: ...` | skeleton file or required manifest field missing/null under `--strict` | fill the package; strict is a gate, not a triage |

Reader-level (exact codes from the pinned Reader, `docs/09` §3 — the report
carries the code and detail verbatim):

| Code | Meaning |
|---|---|
| `loom-vector` / `loom-vector-elem` | `vector<NxT>` use the lowering cannot prove contiguous/aligned |
| `loom-else` | `scf.if` with an `else` |
| `loom-symbolic-launch` | launch config not pinned by the task/kernel |
| `loom-launch-arg` | a task pin leaves the kernel's stated range, or disagrees with the grid |
| `loom-yz` | y/z workgroup or workitem id outside the supported mapping |
| `loom-op` | unknown operation |
| `loom-field` | malformed/extra/missing field |
| `loom-buffer` | buffer not declared in the task |
| `loom-entry` | entry name mismatch |
| `loom-dtype` | dtype outside what the task declares |
| `loom-mutable` | mutable-list entry that is not a declared output buffer |
| `capacity` | task geometry outside the bounded certificate profile (≤256 threads, ≤4096 cells/buffer) |
| `readback` | token stream does not reconstruct the source bytes |

A kernel containing any unsupported construct fails the whole translation.
Nothing is dropped, nothing is approximated.

## 4. What intake refuses that an author might expect to work

* **HIP/CUDA/PTX/LLVM-IR kernels.** They compile and they run on the card;
  they still cannot get a certificate today, because the Reader's input is
  Loom IR text. The author should compile to Loom IR with `loom-compile` or
  hand-port to the Reader's subset (`docs/09` §3) and resubmit — measuring
  the kernel on hardware is unaffected and needs no proof (`docs/08` §0).
* **Kernels at deployment geometry that exceed the bounded profile.**
  E.g. the raw `g_ink_slot_to_slot` refuses with `capacity`; the reduced
  specialization translates. The refusal is a profile limit, not a verdict
  on the kernel.
* **`proved_*` claims arriving with the package.** Intake does not inherit
  proofs from outside: a claim marked `proved_*`/`tested` without a
  hash-verified evidence file in the package is refused, even if the author
  has a certificate elsewhere. Bring the certificate *and* the files it
  covers, with matching hashes.
* **A machine obligation on a source-extraction binding.** A digest-bound
  slice can support `address_equivalence`, `bounds_in_allocation`,
  `byte_range_valid`, `no_address_wrap` and the `stride_agreement*` records
  (2026-12-07); every other obligation — including
  `race_freedom`, `preserves_outside`, `unique_writer`, `numerical_bitwise`,
  `coverage_exactly_once`, `barrier_convergence`, `tail_mask_correct` and
  `numerical_error_bound` — needs a Reader/certificate. The gate refuses an
  asserted claim outside the allowlist, whatever its spelling.
* **A stub anywhere.** The template (`kernels/_template/`) is deliberately
  not admittable: its kernel stub classifies as `unknown`, its contract and
  provenance are `null`. Filling it (kernel, task, reference, contract,
  provenance, manifest hashes — the `spec.lean` stub may stay, because
  admission requires no proof, only that none be claimed) yields a package
  that admits cleanly under `--strict` with every claim `not_attempted`.

## 5. Ledger

`intake admit <pkg> --out out/intake/<id>.json` writes the report;
`intake ledger out/intake` aggregates every report in the directory into a
table: kernel, admitted, format, binding (`reader` / `source-bound` /
`refused`), reader outcome (`translated` / `refused:<code>` / `skipped` /
`unavailable`), blocked obligations, next step. The separate `binding` column
keeps a review-trusted digest binding distinct from a machine-checked Reader
translation. The batch runs in `--strict` and reads the table; a
kernel that does not appear as `translated` or `source-bound` has no proof
attempt scheduled, and the table says why. (Claims already `unsupported` or
`timeout` are not repeated in the `blocked` list; read the manifest for them.)

## 6. Bindability preflight (run before scheduling a proof attempt)

The WP-062 failure was not a proof failure: seven obligations were ranked
and dispatched before a one-second feasibility check showed the source was
outside the Reader subset. Run this preflight **before** writing proof
obligations for a kernel; store its output with the package or in the
kernel-lane NOTES.

| # | Check | Evidence that closes it |
|---|---|---|
| P1 | **Construct inventory**: every op in the kernel and its transitive `func.def` closure, diffed against the Reader's dispatch tables (`tmp/lark/lark_kernels/loom.py`) and `docs/09` §3/§11 | an op→handler-or-refusal-code table plus a pasted `intake admit` report on the **exact** `src/kernel.loom` + `task.json`. "Bindable" means `reader.outcome` is `translated` or a declared source-extraction binding; nothing else |
| P2 | **Index provenance**: every index feeding an address is structural (constant, geometry, pinned launch arg). A loaded value cast to an index, a symbolic view offset, an i64 record or a subgroup op is a hard stop | line-referenced list of every `index.cast`, `buffer.view [%off]`, load-to-index path |
| P3 | **Geometry/profile**: launch and every buffer's cell count against `grid*block <= 256` and `size <= 4096` (`ir.py`); view offsets are pinned 0 and a view's shape must equal the task buffer's shape | arithmetic plus the bounded specialization that preserves the claimed formula, and what it specializes away |
| P4 | **Hypothesis provenance**: every Lean hypothesis maps to a kernel `index.assume`/`scalar.assume` line or a named trusted host assumption; an unbounded statement gets a finite counterexample search before dispatch | hypothesis↔source-line table; counterexample result (WP-062's omitted `pos < blocks*16` is the cautionary case) |
| P5 | **Patch/trust impact**: if a Reader change is needed, name the files, whether `lean/` or `machine.py`/`spec.py` is touched, the patch version and the owning lane — from `git diff --stat` of the actual tree, never from a stale APPLY.md | pasted diffstat |
| P6 | **Artifact identity**: the certified thing is the claimed thing. A hand-port or a reduced fixture is a different `kernel_id` with its own contract and provenance, never a silent substitution | package manifest binding block, and a hash-backed `evidence` entry for every non-null artifact hash |

For a declared source-extraction package these rules describe what the Reader
path would have checked: record P2's red flags, the bounded specialization and
the P1-P4 output in the package's `NOTES.md` and `known_limitations` instead of
pretending the Reader closed them. P5 (no Reader change) and P6 (binding +
hash-backed artifact evidence) still apply.

Run `python3 scripts/bindability-preflight.py <kernel.loom> <task.json>` to
collect P1-P3 in one command: it prints the operation inventory, the
index-provenance red flags, the geometry against the bounded profile, and the
pinned Reader's exact JSON outcome. It exits 0 only when the Reader says
`translated`; for a source-extraction package it is expected to exit 1, and
that refusal is the P1 evidence to store. It never edits the kernel or the
task.

**Kernel-lane rules for bindable-by-construction kernels** (T2/KV4 and any
store refactor; link from `docs/15` when that file is next edited):

- **R1** Address arithmetic lives in its own `func.def`/`kernel.def` with
  index-only arguments; memory-indexed indirection is isolated in a named
  helper whose result crosses the boundary as an index launch argument or a
  documented abstract value.
- **R2** Every `index.assume` bound in the address path is a constant or a
  pinned launch argument; a symbolic bound is flagged at design time as a
  Reader-v1 dependency.
- **R3** Prefer `add/sub/mul/div` over `rem/scale/madd`; keep view offsets
  constant 0; dynamic sub-views are a declared design-time exception.
- **R4** Every kernel ships a bounded specialization (`grid*block <= 256`,
  `<= 4096` cells/buffer) that preserves the address formula, recorded before
  proof dispatch.
- **R5** No subgroup/cross-lane ops in the address path; lane-derived indices
  use `workitem.id` arithmetic only.
- **R6** The P1-P4 preflight output is stored with the package or NOTES.
- **R7** i64 host-record layouts stay outside the address kernel's claimed
  scope, or carry an explicit i64-support dependency.
