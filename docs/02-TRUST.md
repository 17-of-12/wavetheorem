---
status: normative
owner: proofs
---

# 02 — Trust policy

The project's value depends on its claims being honestly labelled. This file is
the policy; `WaveTheorem/Checks/AxiomAudit.lean` is the part of it that a machine
enforces on every build.

## 1. Evidence levels

Every result names exactly one of these. A test never upgrades a proof, and a
proof never upgrades a performance estimate.

| Level | Meaning | Enforced by |
|---|---|---|
| `PROVED_KERNEL` | Lean-checked theorem whose transitive axioms are all in `{propext, Classical.choice, Quot.sound}` | build-time axiom audit |
| `PROVED_EXTENDED_TCB` | Lean-checked, but depends on additional trust (e.g. a native computation axiom) | stated explicitly; currently unused |
| `CHECKED_FINITE` | exhaustive evaluation of a stated finite domain, e.g. all 256 FP8 byte patterns | the checker's own domain record; not currently implemented |
| `TESTED_EMPIRICAL` | fixture or hardware test results with declared tolerances | fixture ids in the report |
| `ESTIMATED` | static features or a fitted model; a ranking, never a measurement | model version in the report |

Verdicts are `PASS`, `REFUTED`, `UNKNOWN`, `ERROR`, `NOT_RUN`. `UNKNOWN` is not a
pass, and "the tool exited 0" is not a verdict.

## 2. Allowed axioms, and why this is structural

`allowedAxioms := [propext, Classical.choice, Quot.sound]`.

The audit calls Lean's own `Lean.collectAxioms` on each trusted declaration and
fails the build on anything else. It does not grep source text for `sorry`: a
grep catches nothing that matters (a `sorry` can hide behind a macro, a tactic
can introduce a native axiom, a candidate can supply a constant). What the kernel
recorded is the fact; the policy is a filter over that fact.

Measured behaviour of the pinned toolchain (see `01-ENVIRONMENT.md` §3):

* `omega` and `bv_decide` land inside the allowed set, so both are usable.
* `native_decide` introduces `<decl>._native.native_decide.ax_<n>_<n>`, which the
  audit rejects and names as `NATIVE_DECISION`.
* `decide` introduces nothing, so exhaustive case checks over small finite
  domains are `PROVED_KERNEL` when they are phrased with `decide`.

## 3. What remains trusted (and is therefore not claimed)

Even a `PROVED_KERNEL` result here rests on all of the following. Reports must
list them rather than bury them:

1. **The model.** `Expr` has no memory, no flags, no EXEC mask, no floating point,
   no concurrency. Every theorem is about pure 64-bit arithmetic over that model.
2. **The binding.** A theorem about an `Expr` says nothing about the compiled
   object unless the `Expr` is derived from that object deterministically and the
   object hash is recorded. Today the importer does not exist, so no claim may be
   labelled as being about a production binary.
3. **The compiler.** Nothing here proves LLVM preserves the expression, or that
   lowering to gfx1201 is faithful.
4. **The hardware.** No timing model, no proof of silicon behaviour.
5. **The measurement.** Timers, profilers, leases and interference flags are
   trusted when a benchmark result is reported.
6. **The binding kind.** A Reader translation machine-checks the Loom source
   against the machine model. A source-extraction binding only proves that the
   kernel file is a digest-bound slice of a named program; the transcription
   from that slice into the Lean model is review-trusted. Neither is a claim
   about the compiled binary while the deterministic importer (§3.2) is absent.
   A source-extraction binding may assert only address/layout obligations
   (`address_equivalence`, `bounds_in_allocation`, `byte_range_valid`,
   `no_address_wrap`); every machine obligation needs a Reader/certificate.

A claim's report entry therefore has the shape: property, verdict, evidence level,
scope, contract id, theorem name, axioms, assumptions, unmodelled parts, artifact
hashes.

## 4. Fail-closed list

The following are `UNSUPPORTED` for the affected claim until a model exists. They
must never be silently treated as identity or as a no-op:

wave size or EXEC-mask behaviour, SGPR/VGPR uniformity, LDS bank semantics and
barrier epochs, cross-lane/DPP permutations, memory ordering and fences, atomics,
matrix (WMMA) fragment layouts, any floating-point semantics including FP8
conversion and accumulation order, tail/masked tiles, cross-workgroup
synchronisation, and instructions whose implicit flag or mask effects are not
modelled.

That list is long on purpose. The supported domain is deliberately small enough
to be auditable by one person in an afternoon.

## 5. Changing the trusted library

Applies to `WaveTheorem/Core/*`, `WaveTheorem/Rules/*`, `WaveTheorem/Certificates/*`, and
`rules/pure.toml`.

1. Add the theorem with a general statement; no `sorry`, no `native_decide`, no
   new axiom.
2. Add the declaration to `WaveTheorem/Checks/AxiomAudit.auditedDecls` with its
   obligation text — an audited-but-unlisted theorem is not audited.
3. `lake build` must print `AUDIT PASS` for it.
4. Add at least one **refusal** fixture in `Selftest.lean` that the new rule must
   not accept (wrong constant, wrong width, wrong path, wrong version).
5. Bump the rule `version` if semantics or side conditions changed, mirror the
   change in `rules/pure.toml`, and record the change in `04-DECISIONS.md`.
6. Run `scripts/probe-compiler-identity.sh` style evidence for the rule family if
   it is intended for perf work: a rule whose rewrite the compiler already
   performs can be kept as a fixture, but must not consume a campaign budget.

Step 4 is the one that gets skipped. A positive test alone proves nothing about
a checker's willingness to refuse.

## 6. Candidate isolation

Candidates supply *data*: JSON conforming to `schemas/kir.schema.json` and
`schemas/certificate.schema.json`. They never supply Lean source, tactic scripts,
compiler flags, paths, shell strings or environment overrides. The checker emits
Lean expressions from validated data through trusted code only. This is why
`Expr` is a Lean inductive with a fixed constructor set rather than a parsed
syntax tree.

Lean command elaboration executes code; a candidate that could submit Lean source
would be executing arbitrary code with the verifier's authority. Replay
certificates are deliberately a data format for this reason.
