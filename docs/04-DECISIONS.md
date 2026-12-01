# 04 — Decisions

Short records of choices that are expensive to reverse. Each entry: the decision,
the reason, and what it costs.

## ADR-001 — No Mathlib dependency

**Decision.** The Lean library imports nothing but core Lean and, where needed,
`Std.Tactic.BVDecide`.

**Reason.** The pilot obligations are integer and bitvector arithmetic. Core
`omega` handles them, and a measurement showed `omega` produces only
`propext`/`Quot.sound`. Mathlib would add a multi-gigabyte dependency, a long build
and a larger trusted surface for no obligation in `docs/03-BACKLOG.md`.

**Cost.** Some convenience lemmas are missing (`∃!` notation, `Finset`); theorems
are phrased with explicit quantifiers over `Nat × Nat` instead. If a future
obligation genuinely needs algebra, add a *pinned* dependency then, with its cost
measured, rather than now.

**Measured.** Cold build of the whole library plus the self-test: 2.6 s.

## ADR-002 — The supported expression domain is pure 64-bit arithmetic

**Decision.** `Expr` models constants, inputs, and `add/sub/mul/shl/shr/and/or/xor`
at width 64. No memory, no flags, no lanes, no floating point.

**Reason.** Address arithmetic is the largest reusable, cheap-to-prove slice. It
is also the slice where the design brief's first target lives (KV-cache
store/read indexing). A model with flags and masks would be unproveable by one
person before the machinery is demonstrated.

**Cost.** Claims about tails, races, LDS, FP8 numerics and matrix layouts are all
`UNSUPPORTED` for now, and must be reported that way. Widening the domain is a
trusted-library change (WP-014 onwards).

## ADR-003 — Replay descends only through `add`, `mul` and `shl` (superseded for `sub`/`and`/`or`/`shr` by ADR-015)

**Status.** ADR-015 widened the spine on 2026-11-27; `xor` remains refused. The
reason and cost below are the original 2026-11-24 record.

**Decision.** `Certificates/Replay.applyAt` returns `none` for any other
constructor.

**Reason.** A narrow spine keeps `applyAt_sound` auditable in one screen, and a
`none` is a *refusal*, which is the safe direction. Silently descending into
`shr`/`and` would put rewrites in positions whose side conditions were never
stated.

**Cost.** Certificates cannot rewrite inside `sub`/`and`/`or`/`shr` yet (WP-016),
and the refusal is reported as `rule ... did not apply at path ...` rather than
"unsupported position" — the message is honest but less specific than a dedicated
`UNSUPPORTED` code would be.

## ADR-004 — Certificates cite a rule *version*, and a stale version is refused

**Decision.** `Step` carries `ruleId`, `ruleVersion` and `path`. Replay refuses a
citation whose version does not match the registry entry, before applying
anything.

**Reason.** Without it, redefining a rule changes what an old certificate proves,
silently. With it, a rule change invalidates the certificates that depended on it —
which is the intended behaviour for a proof cache.

**Cost.** Any rule edit requires bumping the version and rewriting the affected
fixtures. That is the point.

## ADR-005 — A rule is a value carrying its own soundness theorem

**Decision.** `Rule` bundles `apply : Expr → Option Expr` with
`sound : ∀ {a b}, apply a = some b → Equiv a b`.

**Reason.** Replay then needs no arithmetic reasoning and no SMT: it composes
stored theorems. This is the amortisation mechanism the whole project depends on,
and making it a data structure means a rule cannot be added without a proof —
there is no way to express an unproved rule.

**Cost.** Rules cannot be looked up by name alone without also getting the proof;
the policy layer therefore compares ids and versions separately
(`trustErrors`), which is a deliberate split: soundness is a theorem, provenance
is policy.

## ADR-006 — The axiom audit runs as part of `lake build`

**Decision.** `WaveTheorem/Checks/AxiomAudit.lean` ends with `run_cmd`, so a clean
build is itself the audit.

**Reason.** An audit that is a separate command gets skipped. Making it a build
step means a `sorry` or a `native_decide` in the trusted tree cannot reach a
green build, and the evidence is a build log rather than a claim.

**Cost.** The audited declaration list is manual, so a new trusted theorem that is
not added to it is unaudited; `02-TRUST.md` §5 step 2 makes that a review
requirement. An automated "every declaration in `WaveTheorem.Rules` must be
audited" check would be better and is not yet written.

## ADR-007 — Compiler-identity gate before any GPU budget

**Decision.** No rule family may consume GPU experiment budget until it has been
shown to change the emitted code for the target kernel.

**Reason.** Measured: `lane * 16` and `lane << 4` emit identical instruction
streams at `-O2` for `gfx1201`. A proof of a rewrite the optimiser already
performs has zero performance value no matter how elegant the certificate is.

**Cost.** The `WaveTheorem/Rules/Pure.lean` rules are therefore fixtures, not
candidates. Any campaign that reports them as optimisation work is misreporting.

## ADR-008 — Research work never touches the production deployment

**Decision.** The repository has no path that modifies the live Loom service, the
installed kernel package, ROCm, or model files. The CPU side requires no device.

**Reason.** The GPU is the same card a working inference deployment runs on. A
wedged kernel dispatch can take the driver, and sometimes the host, with it.

**Cost.** Some experimentation is slower (needs a lease, or an approved window).
That is cheaper than an outage, and CPU-side work continues during any window in
which the GPU is busy.

## ADR-009 — Reuse the upstream verifier as a pinned patch, not a fork and not a dependency

**Decision.** The independent LARK implementation (`harsh-nod/lark`, MIT) is pinned
by commit `0911ad6` and consumed as (a) a sparse snapshot plus (b) a patch that
adds a `loom` input language. Our repo keeps its own Lean stack (4.36.0, no
Mathlib, build-time axiom audit) and does not import upstream declarations.

**Reason.** Contract-level filtering (thousands of candidates, microseconds) and
per-kernel execution certificates (one frozen kernel, seconds) are different jobs
with different cost structures. Vendoring upstream into our lake build would drag
in a second toolchain, ~50+ unlisted declarations, and their campaign churn;
forking would lose clean upstream submittability. A pinned patch keeps both: our
audit stays one-person-sized, and the diff (930 lines) is a legitimate PR.

**Cost.** Two Lean toolchains on the box (4.19.0 upstream, 4.36.0 ours), dispatched
per directory by elan. Certificate directories carry their own `lean-toolchain`,
so no ambient-toolchain surprises. Their axiom set was verified identical to ours
(`propext, Classical.choice, Quot.sound`; `race_free` uses none).

## ADR-010 — Loom's `range(lo, hi)` is inclusive, and the model must translate it

**Decision.** A Loom `index.assume %v [range(%v, LO, HI)]` means `LO ≤ v ≤ HI`. The
Reader maps the upper bound to the model's exclusive `HI + 1`. `lt(%v, HI)` stays
`< HI`.

**Reason.** Loom's own guide says so
(`docs/src/guide/facts-and-specialization.md:88`) and Loom's decision predicate
implements it that way. Reading it as half-open silently refused every real kernel
whose predicate was written at the boundary (`range(tid, 0, 255)` on 256 lanes),
and produced a confident but wrong "the export has an off-by-one" diagnosis.

**Cost.** Every future Reader (PTX, SASS, WMMA) has to make the same
inclusive/exclusive decision explicitly and cite its source. That is the point.

## ADR-011 — The gfx1201 device record is a capability record, not constants

**Decision.** Hardware facts live in `WaveTheorem/AMD/Gfx1201.lean` behind a
confidence label (`.documented`, `.mustVerify`, `.measured`). A fact enters
`.documented` only with a host read-back or a vendor document; `.mustVerify`
means a secondary source; `.measured` means we ran it. Nothing in the proof path
reads a number without its label.

**Reason.** Two of the three numbers the occupancy model needs are still
unsettled (per-SIMD VGPR budget: one secondary source; wave mode: compiler
default, not descriptor). A model that cannot say which of its inputs are
verified will silently launder a blog into a theorem.

## ADR-012 — Public identity is WaveTheorem; the internal namespace migrates by script

**Decision.** The project is **WaveTheorem**, repo `wavetheorem`, described as:

> Open-source GPU kernel library and optimization framework featuring
> machine-checked Lean 4 proofs, AMD RDNA execution semantics, and reproducible
> hardware benchmarks.

**Executed 2026-11-24.** The Lean package, namespace, lake exe names and Python
package are now `WaveTheorem` / `wavetheorem`. The migration ran through
`scripts/rename-project.sh --apply` (dry run verified in a throwaway clone first):
`lake build` is green with 27 audited declarations, the selftest passes 14/14, the
registry check agrees on 8 rules, and the stale `waveproof-*` binaries were removed
so nothing can run the old build by accident.

**Reason.** The identity was settled on 2026-11-24 and the name is unclaimed in
the GPU/Lean space (search for "wavetheorem": no repository, package or paper).
The migration itself is mechanical but touches ~20 files including
`Checks/AxiomAudit.lean` and the import spine; doing it during an active proof
track buys nothing and risks the build for cosmetics. A tested script makes the
migration a one-command decision rather than a project.

**Consequence to keep honest.** The description above says *kernel library*. The
repository currently ships a *verification* library and one certified kernel
family; there are no distributable kernel packages yet (`docs/13` §2, Track A).
The README states that gap explicitly and must keep doing so until WP-043 lands.
Historical documents keep the name they were written under; rewriting `docs/00`
or `docs/04` would falsify the record.

## ADR-013 — Bind the deployed paged f16 KV store first; KV4 waits for T2

**Decision (2026-11-27).** The first kernel package is
`kernels/kvstore-paged-f16`, the address arithmetic of the deployed
`g_dsp_kv_store_paged` (`@g_kv_offset`/`@g_kv_offset8`, program `9bcdfe18…`),
proved in `WaveTheorem.Campaign.KvStorePaged`. WP-053 (the KV4 layout contract)
stays blocked on the KV4 kernel existing in Loom form.

**Reason.** The KV4 kernel does not exist; the deployed paged f16 store does,
its address arithmetic is pure integer arithmetic (the supported domain,
`docs/02` §4), and the proof is small. Binding it exercises the
contract/code-object/intake path without kernel-lane work. A reference KV4
kernel nobody deploys would bind the proofs to an artifact with no production
future, which is worse than binding a smaller true claim.

**Result and blocker.** The contract is complete: code object `e3c86d3e…`
(9,192 B) compiled from `9bcdfe18…` with `loom-compile 0.3.0
--root=@g_dsp_kv_store_paged --target=amdgpu:gfx1201 --format=amdgpu-hsaco`.
The Lean bridge is audited (108 declarations at the time; 120 after WP-065; 207 today). Admission is refused by Reader
v0: no `func.def`/`func.call` (token 0), no `kernel.subgroup.*`, and no i64
storage. The package is a draft pending Reader support (WP-033/034) or an
explicit address-only hand-port, which would be a different artifact and is not
silently substituted.

**Consequence.** Do not report WP-062 as admitted, and do not weaken the KV4
proof statements to fit the Reader. The next binding step is a Reader
capability decision, not more proof work. The WP-062 injectivity statement as
originally written was false; `kvBytes_inj_unbounded_refuted` records the
counterexample and `kvBytes_inj` carries the kernel's `pos < blocks * 16` bound.


## ADR-014 — Source-extraction binding: a digest-bound slice is a binding kind

**Decision (2026-11-27).** `kernels/kvstore-paged-f16` is admitted under a new
manifest binding kind, `source-extraction`: `program_sha256` + absolute
`program_path` + `line_ranges` + `slice_sha256` bind `src/kernel.loom` to a
byte-exact slice, and `proof` binds `spec.lean` to the audited module
`WaveTheorem.Campaign.KvStorePaged` (byte-identical). The Reader is not run.
The transcription from the slice into `kvSlot`/`kvBytes` is review-trusted and
named in the manifest's `assumptions`. The gate allows an asserted claim only
in the address/layout allowlist (`address_equivalence`, `bounds_in_allocation`,
`byte_range_valid`, `no_address_wrap`), requires a theorem name that occurs in
the byte-copied proof, requires every artifact hash to have a hash-verified
evidence entry, and confines evidence/contract/proof paths to the package.

**Why.** WP-062's proof is sound and audited, but Reader v0 cannot translate
the deployed kernel: no `func.def`/`func.call`, no `kernel.subgroup.*`, no i64
storage, and the page-table entry is a memory-indexed index, which the
Reader's structural `Index` model deliberately lacks (`loom.py:518`,
`loom.py:698`; `lean/Lark/Model.lean`'s `Index` has no load constructor). The
planning failure was ordering: the one-second `intake admit` feasibility check
should have run before seven proof obligations were dispatched, and the
position-free `kvBytes_inj` should have been checked against the kernel's
`pos < blocks*16` assume before dispatch. `docs/14` §6 is the resulting
bindability preflight.

**What this is not.** It is not a machine certificate and not a binary claim:
`docs/02` §3.2 still stands. The Reader remains the stronger binding; a
source-extraction package must say so in `known_limitations`, and reports must
cite the review-trusted transcription as an assumption.

**Hardened after review (2026-11-27).** An independent audit found that the
first gate could be satisfied by a package that named itself as its own
program, by spelling a machine obligation outside the four-name denylist, and
by citing `/etc/hostname` as evidence. The allowlist, circular-source check,
contract `source_revision` equality, theorem-name check, package-relative path
confinement and artifact-evidence check above close those; the tests in
`tests/test_intake.py` pin each one. The `kernels/kvstore-paged-f16` code
object is now stored (`certificates/kernel.gfx1201.hsaco`), and its page-map
assumption is stated per row, because the deployment's prefix cache shares
physical pages across rows (the host refcount protects that sharing; a global
injectivity reading would be false).

**Reader v1 remains deferred, not cancelled (WP-064).** Trigger: at least three
queued kernels need memory-indexed indices. Minimum scope and patch strategy
are in the WP-064 row; it requires an `Index.load` constructor and a new
`lark-loom-v1` patch, and it is the verifier lane's work, not a proof-lane
change. Do not add FP or cross-lane semantics under the current trust policy.

## ADR-015 — Replay spine widened to `sub`, `and`, `or`, `shr`

**Decision (2026-11-27).** `applyAt`/`applyAt_sound` now descend `sub`, `and`,
`or` (both sides) and `shr` (left only), with one congruence lemma per new
position; `rules/pure.toml` and the certificate path description name the same
list. `xor` stays outside the spine, deliberately, so the refusal fixture has a
live node that cannot be rewritten. No rule version is bumped: the rewrites are
unchanged, the position language widened monotonically, and existing
certificates replay identically (`fixtures/address-slice.cert.json` still
checks).

**One place, three consumers.** The Lean `applyAt`, `rules/pure.toml` and the
schema description must agree. `cli.py rules --check` compares rule ids, not the
spine, so the agreement is verified by the Selftest position fixtures and the
WP-016 refusal table; a mismatch would show up as a rejected position, not as a
silent widening.

**Checker closure (WP-021).** `replay_resolves` proves every successful step
resolves in the supplied registry at the pinned version; `replay_trusts_registry`
and `trustErrors_nil` carry it to the trust-error list. `tests/test_cert_widening.py`
adds the stronger-name, precondition and unknown-rule refusals the row asked
for.

## ADR-016 — The proved statement is data: a Challenge.lean twin, compared structurally

**Decision (2026-12-08).** Every kernel package with a proved claim carries a
`Challenge.lean` at the package root: the proved theorems restated as unproved
`axiom` declarations inside `namespace Challenge.<kernel_id>`, one `#check` per
axiom, `set_option autoImplicit false`, and nothing else (purity-scanned).
`python/wavetheorem/challenge.py` (CLI `challenge`) elaborates the challenge file
and the pinned proof module with Lean's own pretty-printer and requires, per
theorem, the same fully-qualified challenge name and the same elaborated type.
Missing file, unparseable file, missing/extra twin, or any type difference is a
named failure. Packages with only `not_attempted` claims record `NOT_PROVED` and
do not fail. Wired into `scripts/cpu-only-check.sh`; the sabotage test
(`tests/test_challenge.py`: drop a precondition, widen a bound, flip the
conclusion, cite the wrong constant, delete the file, smuggle in a `theorem` —
each must be rejected; the unmodified copy must pass) is in the pytest stage.
Adopted from the certified GRH stack's Comparator discipline (docs/31 item 1).

**Why this shape.** The exposure is a single process writing spec and proof, so
the formalisation proves strictly weaker statements than the prose claims (two
independent instances, October 2026 sweep); proof-side gates cannot see the
drift. Making the statement data and comparing it structurally is the only
control that acts at the boundary. `axiom` rather than an unfilled `theorem`:
`sorry`/`admit` are forbidden repo-wide (docs/18 §3) and a challenge file must
not trip the gate it documents; `axiom` is the honest "this is what must be
true" primitive and is axiom-auditable. `autoImplicit false` is load-bearing:
with it on, Lean silently coerces an unknown identifier into an implicit
variable and prints a plausible-looking type — the failure mode this discipline
exists to prevent, inside the file that should catch it.

**The FQN, not the record, is authoritative.** The slot-copy Lark report names
its obligations `LarkCertificate.*`, but `namespace LarkPreserve` (Main.lean:1663)
is never closed, so the true names are `LarkPreserve.LarkCertificate.*`; the
comparator's namespace scan plus `#check` resolves the ground truth and the
report's short names are a record-keeping bug, not a comparator failure.

**Cost.** Comparator over all four current packages: ~2.8 s warm (8 `#check`
elaborations; the Lark context builds under its own pinned 4.19 toolchain, a
no-op on the committed `.lake`). Sabotage suite: ~6.5 s, sharing one
proved-side elaboration across six scratch copies. Both far inside the 300 s
single-attempt rule, which bounds every Lean invocation in the comparator.

## ADR-017 — `numerical_bitwise` on a source-extraction binding: the byte-level reading only

**Decision (2026-11-28).** The source-extraction allowlist in
`intake.py`/`docs/14` §1b step 5 gains one obligation: `numerical_bitwise`,
admitted **only in its byte-level reading**. For a copy kernel the statement
"the copy is bitwise" is "the store's bytes are the load's bytes" — a claim
about the element index map and the byte offsets with the element type
opaque, which is address/layout arithmetic on a byte-exact slice: the same
class of statement `byte_range_valid` already supports. The claim's `scope`
field must say which reading it is. A value-preservation reading
(f16/fp value semantics: the *numbers* survive) remains a machine obligation
and still needs a Reader/certificate; ADR-014's "no FP or cross-lane
semantics under the current trust policy" is untouched, because the element
type stays an opaque two-byte quantity throughout.

**Why.** `kernels/kvstore-paged-f16` had exactly one open and provable
claim, and it was blocked by the allowlist, not by the mathematics. The f16
KV entry kernel loads `view<[_]x8x128xf32>[%tok, %kh, %i]` and stores it into
`view<8x128xf16>[%kh, %i]` at the same `(kh, i)` element index: the
"bitwise" content of the copy is carried by the addressing, and the
addressing is byte-exact slice content. `WaveTheorem.Campaign.KvStorePaged`
proves it structurally: `f16Store_cover` — the store's element map
`kh * 128 + lane + 32 * j` (`kh < 8, lane < 32, j < 4`, the kernel's
`%kh`/`%lane` bounds) covers the 1024-element row exactly once (two
`Layout.cover_exactly_once` applications, 8×128 heads of 4×32 quarters);
`f16Store_bytes` — the 1024 two-byte element ranges tile the 2048-byte row
`[kvBytes, kvBytes + 2048)` exactly once, byte `c < 2` of element `e` at
`kvBytes + e * 2 + c` (three `cover_exactly_once` applications, 8×256 / 4×64
/ 32×2). Since the element index is the one the kernel reads, the row's
stored bytes are its loaded bytes, element type abstract. Both theorems are
axiom-audited (`f16Store_bytes`: `propext`, `Classical.choice`, `Quot.sound`
— the module's standard set) and carry the package's Challenge.lean twins.

**What the gate can and cannot police.** The gate checks the property name
and that a theorem of that name is declared in the byte-identical proof
file; it cannot check that the theorem is a layout theorem rather than an
FP-semantics theorem. The controls on the reading are the claim's `scope`
field (must name the byte-level reading), the axiom audit (no axioms beyond
the module's standard set), and the comparator (the statement is data).
Extending the allowlist does not change the allowlist's design: it remains
an allowlist, `property` is still free text, and every obligation not
listed — including the value-preservation reading — is still refused.

**Bound.** `kernels/kvstore-paged-f16` and `kernels/kvstore-paged-f16-live`
bind the claim to `f16Store_bytes` (`proved_symbolic`); both packages
re-admit under `--strict` and their challenge twins match. What it would
take to make the claim the *numerical* reading: an f16 model in the verifier
(semantics of the 11-bit format, the kernel's convert op) plus a
Reader/certificate for the store body — out of scope under the current
trust policy (ADR-014), and the f16 RMSnorm/RoPE body is not modelled in
either package.
