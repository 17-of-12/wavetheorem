---
status: normative
owner: programme
---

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

## ADR-018 — Loom-target extension stops at the structural layer; the KV read side is the work

**Context.** On 2026-12-07 ten reader constructs landed in `tmp/lark`
(`index.scale`, `index.madd`, `index.min`, `index.max`, the z axis,
`kernel.subgroup.id`, `kernel.subgroup.lane.id`, `vector.splatf`,
`vector.splati`, `defarg:buffer`), three of them at zero Lean cost because
the op is expressible in the existing `Index` algebra. The stated goal was
to get the verifier's reader to accept the deployed kernels. Measured at
the end of the day, the accepted set had not moved: 7 kernels / 56 launch
sites of 248 / 9,093.

**The measurement that decides it.** `loom-optimized:tools/c2/kv-path-gates-20261207`
walks the union of the 9 `@g_kv_offset8` callers and the 13 kernels on the
fp8 KV surface (the callers are a subset of the 13). The union is
13 kernels / 168 sites over **62 distinct refused constructs**; per-kernel
refusal stacks are 14-46 deep; **no construct unblocks any kernel alone**
(0 of 62, computed per kernel, not summed). Every one of the 13 carries at
least one construct that is impossible without an extension the tree does
not have: `kernel.subgroup.reduce` (7), shuffle/vote/broadcast (6),
`vector.mma`/fragments (3), `view-dtype:i64` (4), a loaded-value grid (1).
Reachable count excluding those: **0 of 13**.

The addresser itself was peeled in six steps (`work/probes/` P0-P6). The
plane/slot arithmetic `(plane * pool + slot) * 1024` is entirely existing
`Index` algebra: with the two loaded values replaced by constants the
reader accepts the body (P6 ACCEPTED). The wall is one step earlier and it
is by name: `Index` has no load constructor, and the reader refuses it —
"v0 indices are structural ... and cannot carry a loaded or launched
value".

**Decision.** The objective "extend LARK so the reader accepts our deployed
kernels" is **closed by measurement**, not by opinion. Cross-lane semantics
bind 13 of 13 before the address path is reached, and the four extensions
that would lift it (cross-lane, MMA/fragments, 64-bit views, loaded-value
indices) together are a different verifier, not an extension of this one.
Further reader acceptances are worth landing only when they are
upstream-shaped and cheap — they are not worth landing as a route to these
kernels.

**What survives, and is the work.** `Lark.Indirect` covers the paged-KV
addresser's **store** side, axiom-clean, and is the reason the f16 arena
split could be refused by arithmetic before any card time. The **read**
side has no statement-level development. That gap is where this programme's
production failure lived: readers and writers disagreeing about row size,
invisible to every static check. It also does not need a load in `Index` —
an address function applied to a page table is statable as a function, and
agreement between the reader's and the writer's is a theorem about two
functions, not about a kernel body.

**Bound.** Nothing here says the f16/store-side results are diminished:
they are the narrow layer working as designed. It says the layer's scope is
the two address functions and their agreement, and that spending reader
budget on kernel acceptance is not how the layer grows.

**Amendment 2, 2026-12-08 (architectural review; the impossibility clause is struck).**

The clause "the four extensions would together be a different verifier, not an extension of this
one" is **wrong as an architectural claim and is withdrawn**. It rested on insufficiency and cost,
which is what the evidence showed; it asserted impossibility, which was never tested. A read-only
architectural review (`master-architect`, the same day) found **no fundamental barrier**: values
are abstract (`Ops (α : Type)`, `Model.lean:11-17`), offsets are unbounded `Nat`
(`Location.offset:26`), registers are thread-indexed (`:118`) which is exactly what makes a
cross-lane read statable — and `Lark.Collective` already states and proves one. The tree's own
extension mechanism *is* a new pinned model (`Nonlinear`, `Collective`, `MFMA` are three), so a
fourth is its normal mode, not its rupture.

**The corrected coverage number.** The 62 "constructs" are **nine families**, and with
`scalar.`/`vector.` twins normalised they cover **236 of 248 kernels — 8,817 of 9,093 launch sites,
96.96 %** of the full construct stack. The residual is 12 kernels / 276 sites: atomics,
`table.lookup`, `dot4i`/`dotf`, `global.load`, and the y/z workitem ids. **2.46 % was what the
named four islands bought under the reader's per-construct clearance, not a ceiling on the
architecture.** The review's own words: "well above 2.46 %, bounded below 100 %, exact number one
census re-run away" — that re-run has now been made, and it is 96.96 %.

**So what is actually out of reach.** Not acceptance. Acceptance is **~80-125 engineer-days** across
six mechanisms, with **zero re-proof of landed theorems** (a new pinned model is additive; old
certificates inline the old model text). What is out of reach is **behavioural verification**, and
the reason is the certificate method, not the model: `DEFAULT_PROOFS` (`certificate.py:24-31`)
discharges `race_free` and `segment_equivalence` by `rfl`+`decide` over a trace computed at
`unitOps`. The first loaded-value index or input-dependent branch makes the trace input-dependent,
`decide` stops closing the goal, and every kernel then needs a hand-built symbolic development at
the tree's own per-kernel scale — **60-100 modules each**, which for the 13-kernel KV union is
800-1,300 modules, roughly 1.2-2x the entire existing 597-development tree, i.e. multiple
person-years.

**Decision, restated honestly.** The programme's verification ambition is shelved for resource
reasons, not impossibility: accepting the kernels is affordable and provably sound where the
desugars are structural, and verifying what they compute is not affordable with this fleet. What
stays live is the layer that maps to our actual failures — the ADR-019 claim obligation, the arena
gate, the parameter sweep, and the chain harnesses — because those cover the read/write-agreement
class for every position and plane without accepting a single kernel.

**Live defect this review exposed.** `Model.lean:66-68` has `Index.min`/`max`; `Nonlinear.lean:63-73`
does not, and `certificate.py:94-104` switches to Nonlinear on any `un`/`div` node. A translation
carrying both `index.min` and `scalar.expf` therefore selects a model that lacks the constructor it
then emits. The forks have already drifted; nothing syncs them. This is why any funded route must
be **one** unified pinned model, not a fourth fork.

**Amendment, 2026-12-08 (same day, after two lanes priced and swept the space).**

`docs/55-ISLAND-COSTS.md` prices the four islands and puts a number on the decision
above: a verifier with all four fully landed binds **20 of 248 kernels / 224 of 9,093
sites — 2.46 %**. Cross-lane is the only island that moves the total alone (7 -> 13
kernels, 0.62 -> 1.06 %), MMA is already modelled (1,082 lines, 72 theorems, wave-64
and unreferenced), i64 is a one-line dtype row that hands the work to the loaded-value
island, and loaded-value costs the most for one kernel. That does not weaken ADR-018;
it strengthens it: the route is not merely unattainable with this fleet, it is not
worth having if it were attained.

`docs/54-PARAMETER-SPACE.md` is the substitute, and it is what "test the full range of
kernel parameters" actually means here: the program's own legal space — 7,311 points
over 893 `index.assume` subjects and 248 launch shapes — decided whole rather than
sampled, in 1.8 s, with 1,459 legal and 36 contract disagreements. The informative one
is that the program's `physical32` assume admits up to 2^27-1 while the 68.7 GB arena
refuses anything at or above 3,932,160: the APU (product target) is safe at 12,288, but the contract
over-promises by ~34x with no diagnostic.

**Also load-bearing for this ADR:** the arena gate this decision leans on was
miscalibrated until 2026-12-08 (commit `59f5d05`) — `type_bytes` matched one `Nx`
prefix, so `8x128xf16` (3,479 occurrences) and every `f8E4M3` KV view measured at
1 byte. The seven registered verdicts did not change, because they turn on stride
arithmetic; what was wrong was the offset arithmetic under them. A gate whose width
table silently falls back is the same defect class as a gate whose parsing silently
fails (ADR-021), and it went unnoticed through two weeks of use.

**Measured cost of the day, for the next estimate.** Ten constructs:
three `Index` constructors' worth of model change (one pair, ~0.3 %
elaboration), four reader-only desugars (zero Lean), one reader arm pair
(the subgroup ids), one def-argument rule, and one format certificate
(`Lark.NumericFormats`, e2m1->e4m3fn exact over all 16 codes). Acceptance
of the target kernels: 0.


## ADR-019 — The read-side KV agreement is a claim obligation: a verifier-tree claim, bound by a per-claim proof override

**Decision (2026-12-08).** `Lark.KvReadAgree.kv_agree_iff` (the writer's and the
reader's address functions over a page table agree at every `(plane, position)`
**iff** the two row-byte constants are equal, with a constructive mismatch
witness, `writerAddr_eq_store_base` tying the writer's form to `Lark.Indirect`'s
store form, and the deployed-constant instances) is bound as a **claim** in
`kernels/kvstore-paged-f16/certificates/manifest.json` and its live twin
(`kv_read_agreement`, `proved_symbolic`), not as its own package and not as a
landed module with a smoke test. The claim carries a per-claim `proof` override
(`schemas/kernel-package.schema.json:208-214`, `tree` fixed to the constant
`lark-verifier`) naming the theorem's home: the pinned verifier tree, module
`Lark.KvReadAgree`, source pinned by sha256. The substance is checked by
`scripts/kvread-agree-check.py` (gate section `kvread-agree`): pin, declaration,
module build + elaboration, axiom bar (`propext` / `Quot.sound` — the module's
standard set), and the claim's scope strings against the module's own `## Scope`
section. The challenge comparator routes the claim out of the main-tree twin set
after validating shape, pin and declaration. Negative controls and a `--selftest`
ship with the checker: pin drift, undeclared theorem, scope overreach, dropped
exclusion, axiom breach, malformed override — each must fire with its named code.

**Why this shape, and not (b) its own package or a bare (c).** The precedent is
ADR-017 (`docs/04-DECISIONS.md:345`): `numerical_bitwise`/`f16Store_bytes` was
bound as a manifest claim with a `scope` field that says which reading it is, an
axiom audit against the module's standard set, and the comparator as the
statement check — the shape ADR-016 made mandatory. This claim follows that
shape exactly. It differs in one respect, and the difference is the decision:
the theorem's home is the **pinned verifier tree** (Lean 4.19, its own
toolchain, `tmp/lark`/`third_party/lark`), so the package's `Challenge.lean`
twin cannot span the two toolchains (ADR-016's comparator elaborates both sides
in the package's own context). A per-claim `proof` override is the minimal
schema addition that keeps the claim inside the package's claim list — where the
scope checker, the manifest validator and the gate already look — while the
verifier-tree legs live in a dedicated checker. A separate package (option b)
was refused: a package carries a `kernel_id`, a contract and a launch spec
(docs/14), and the read-side agreement is a lemma about two address functions —
launch-independent Nat arithmetic with no kernel identity to bind. Attaching the
obligation to the *existing* claims (option c alone) was refused too: the
theorem is a new statement, and a claim's theorem name is checked against the
package's proof context; overloading `f16Store_bytes`'s claim would hide the
read side inside the write side's record.

**What the gate can and cannot police (ADR-017's caveat, carried over).** The
checker verifies the pin, the declaration, the build, the axiom bar and that the
claim's scope strings are grounded by the module's own `## Scope` section (a
token the note claims as covered must appear in the module's `Covered:`
paragraph; a token the note claims as excluded must appear in its `NOT covered:`
paragraph and must not appear before the marker). It cannot check that the
theorem is *about* address agreement rather than something else with the same
name — that control is the module's docstring, the challenge comparator's
statement-as-data discipline where a twin exists, and the scope strings. The
claim's scope says exactly what it covers (two address functions over an
abstract page table, parametrically and at the deployed constants) and what it
does **not**: the e4m3/fp8 decode and every value-level claim, the kernel bodies
and their `index.assume` ranges, the page-table contents and the host invariant,
cross-lane anything, the i32/offset widths, the storage declaration's geometry
and the arena billing. The recorded invocation fixtures
(`fixtures/invocations/kvstore-paged-f16.kvread-agree.json` → COVERED,
`.e4m3.json` → NOT_COVERED on `dtypes`) are the evidence the exclusions bite.

**Bound.** The theorem is `proved_symbolic` at the scope above, artifact hash
`104fc2beb9a26979...` (module `Lark/KvReadAgree.lean`, sha256 pinned in both
manifests). What remains unproved and is not weakened into coverage: the
agreement does not extend to the deployed kernels' bodies (ADR-018: the reader
accepts neither; the load constructor does not exist in `Index`), and the
(1024,2048) split's refutation is the mismatch witness instantiated, not a
statement about the storage declaration. ADR-020/021 are cited by existing
code (`scripts/patch-drift.py:39`, this section's anti-vacuity rule) but were
never written into this file; the rule they carry — a gate that cannot fail is
not a gate — is exercised here by the checker's `--selftest` controls and by
`tests/test_kvread_agree.py`.


## ADR-022 Certified adaptive attention: proceed only to the falsifier (2026-12-13)

**Config.** Geometric KV block summaries (ball and box) with a softmax-mass bound, proposed
for Inkling full-context attention on the R9700. Recorded in docs/56.

**Decision.** The integer-programming paper the proposal came from is NOT load-bearing
(`2^{O(n)}`, n = 129..12,288 blocks; the single-head case is a sort). The stated motivation
(decode gap) is refuted by arithmetic: deleting attention entirely gives 210.5 tok/s, still
below the reference's 235.1. The direction survives only as a prefill/TTFT lever, and only
if a real-data measurement shows the bounds are tight enough to certify skipping.

**Obligation that decides it.** Two statistics from one real-Q/K capture: oracle sparsity >= 50%
at eps = 1e-2, and f_cert(1e-2) >= 0.5 for the better of the ball and the QUEST-style box.
The proposal's denominator (`m * exp(s_max)`) is anti-conservative and is corrected in
docs/56 section 3. The certificate is one-step conditional on an identical cache; no
end-to-end generation claim is made.

**Measured outcome (2026-12-14).** KILL, both gates: `f_cert(1e-2) = 0.0` and `f_oracle(1e-2) = 0.0195` at 33,792 keys (one capture, four global visits, float64 analysis over dumped q/K/r/rel_bias; per-head score sigma ~0.58, mass on ~3,400-3,800 of 33,792 keys). Even the oracle skips ~2% of blocks, so the workload is not block-sparse and no bound can certify skipping. Direction closed; agrees with published prior art. Artifacts in `inkling/tmp/attn-cert-capture/REPORT.md`.

**Record correction (2026-12-15).** The 235.1 this ADR divides by is the reference's short-prompt `c4_steady.py` number (229.8 when re-measured with that script on 2026-12-14/15), while the 24.4 ms step it scales from is our **4x33K** step — two different regimes. Same-workload, the reference's 4x33K/256 aggregate is **201.97** (`loom-optimized:tools/c2/refbase-20261215/w2a-ref256-window/REPORT.md`, and that number is 3 concurrent streams at 40.69 plus one serialized solo session at 80.08), so the ADR's "delete attention entirely" bound of 210.5 sits **above** it rather than below it — the direction of the conclusion is unchanged (attention at 5.4 ms of a 24.4 ms step was never the gap) but the numbers behind it were. Our same-script short-prompt number, for the record, is **218.8** (`loom-optimized:tools/c2/refbase-20261215/c4-steady-ours-20261215.json`, ratio 0.952 to the reference's 229.8). The decision itself rests on the measured `f_cert`/`f_oracle` gates and is unaffected; the `1.43x` framing it inherited is superseded per `docs/56-CERTIFIED-ATTENTION-CONTRACT.md` §2.

## ADR-023 MCP servers on [gpu-host] and the [strix-host] finding (2026-12-14)

**Decision (operator).** Install the AMD/IntelliKit MCP servers on [gpu-host] so the tools that need a
real ROCm stack (rocminfo, amd-smi, metrix, linex) run next to the R9700. This overrides AGENTS
section 1's "no builds, compilers or config changes on the host" for this one task: the build
happened under `[user-home]/mcp/` and `[user-home]/mcp-intellikit/`, touched no service,
no `/opt/loom`, and no GPU 0 path.

**What was built on [gpu-host].** venvs for `rocm_mcp` (amd-smi-mcp, rocminfo-mcp, hip-compiler-mcp,
hip-docs-mcp), `metrix`, `uprof_mcp` and `linex`; registered in `~/[agent-config]/mcp.json` over ssh
stdio as `[gpu-host]-rocminfo`, `[gpu-host]-amd-smi`, `[gpu-host]-metrix`, `[gpu-host]-linex`. Verified:
`get_gpu_architecture` returns gfx1201 R9700 (64 CU) and the gfx1151 iGPU; `amd-smi list_gpus`
returns all three BDFs. `kerncap`, `nexus` and `accordo` did NOT build: they fetch kerneldb from
GitHub, whose CMake requires a static `libhsakmt.a` that the distro ROCm does not ship.

**[strix-host] is not a ROCm host.** It has /dev/kfd and the amdgpu kernel driver, but no ROCm
user space: no /opt/rocm, no hipcc, no rocminfo, no amd-smi, no rocprofv3 (Gentoo masks
`dev-util/rocminfo` as ~amd64 and has no `amdsmi` package). Its inference stack runs on RADV
Vulkan, and the box's own skill notes ROCm was found slower than Vulkan there. So no
ROCm-dependent MCP server can run there without installing ROCm, which is a change the box's
playbook does not ask for. Nothing was installed on [strix-host].

**Cost.** [gpu-host]'s home directory grows by the IntelliKit venvs; nothing else changed.

**Addendum (same day): [strix-host] via podman.** Docker is not installed there, podman is. A
ROCm user space comes from the container image `localhost/mcp-intellikit`
(`[user-home]/mcp-intellikit/Containerfile`, `FROM docker.io/rocm/dev-ubuntu-24.04:7.2.3`,
IntelliKit packages pip-installed into `/opt/venv`), run with `--device /dev/kfd --device /dev/dri`.
`rocminfo` inside it reports gfx1151 Radeon 8060S 40 CU and `amd-smi list_gpus` returns BDF
[bdf]. Registered as `strix-rocminfo`, `strix-amd-smi`, `strix-metrix`, `strix-linex`,
`strix-uprof` (ssh + `podman run -i` stdio). Nothing was installed on the host itself.
