---
status: normative
owner: proofs
---

# 32 — Challenge files and the comparator

**Status:** active
**Date:** 2026-12-08
**Related:** `docs/18-PROOF-WORKFLOW.md` (L0–L3, the 300 s rule), `docs/02-TRUST.md`,
`docs/14-KERNEL-INTAKE.md` (claim vocabulary), `docs/31-NEW-MATHS-ACTIONS.md` (item 1, the
source). This discipline is adopted from the certified GRH stack's Comparator pass — the
transferable part is the discipline, not their code.

## 1. The exposure this controls

The sharpest exposure in the proof workflow is that a **single process writes both the
specification and the proof**. In the wild that produces formalisations that prove strictly
weaker statements than the prose claims: a dropped precondition, a widened bound, a `<=` read
as `<`. Two independent instances were found in the October 2026 sweep. Nothing in the L0–L3
ladder catches this — the proof is valid for the statement it was given; the statement is just
not the one the contract promised. No amount of proof-side hygiene fixes it, because the
drift happens at the boundary the proof cannot see.

The control is to make the boundary **data**: a file that states the obligation as an
*unproved* claim, in a form a second reader can compare against the proved theorem and the
prose contract. And a comparator that refuses, by name, any package whose proved statement
and its challenge statement do not match exactly.

## 2. The discipline: `Challenge.lean`

For every kernel package under `kernels/` with a **proved claim** (claim status
`proved_symbolic`, `proved_concrete`, `tested`, or `refuted`), the package root carries a
`Challenge.lean`:

* The file **imports the proof module** (the module the certificate names — nothing else),
  sets `set_option autoImplicit false`, and declares, inside one namespace
  `Challenge.<kernel_id>`, one **`axiom` per proved theorem** restating the proved theorem's
  type, followed by one `#check Challenge.<kernel_id>.<base>` per axiom.
* **No proof, no machinery.** The purity scan (comparator source check, §4) refuses
  `theorem`, `lemma`, `example`, `def`, `constant`, `variable`, `open`, `section`,
  `sorry`, `admit`, `native_decide`, and every other declaration keyword. A challenge is a
  *statement*, not a proof; anything that can carry a proof is a purity failure.
* **Why `axiom`, not an unfilled `theorem`/`sorry`** (docs/31 item 1 offered either):
  `sorry`/`admit` are forbidden repo-wide by the Lean gates (docs/18 §3), and an unfilled
  theorem body is precisely the construct those gates exist to catch — a challenge file
  must not trip the gate it documents. `axiom` is the honest primitive: the file is *data
  about what must be true*, and the axiom audit (which counts declarations and records the
  axiom footprint) sees it as a declared, auditable axiom. It parses cleanly and it
  elaborates to exactly the type it states.
* **`autoImplicit false` is load-bearing.** With it on, Lean silently coerces a mistyped or
  unknown identifier into a fresh implicit variable and prints a *plausible-looking* type —
  the exact failure mode this discipline exists to prevent, now inside the challenge file
  itself. With it off, the file elaborates to an error, and the comparator treats any
  elaboration error as a parse failure.
* **One namespace, fixed by the package identity** (`Challenge.<kernel_id>`, `kernel_id`
  from the certificate manifest, `-` sanitised to `_`). The second reader computes the
  expected names without reading the proof; a renamable or missing namespace is a failure.
  `open` is refused for the same reason: name decoration that drifts from the proved side.
* **The type is written out in full** — binders, implicit/explicit, arrows, constants
  spelled fully qualified — so that what a second reader compares is the text in the file
  against the text in the contract, not a memory of either.

A package with a proved claim and no `Challenge.lean` is a **gate failure**
(`CHALLENGE_FILE_MISSING`), not a warning.

## 3. The comparator: `python3 python/wavetheorem/cli.py challenge`

Per package, the comparator:

1. **Resolves the proved theorems.** A `source-extraction` binding contributes
   `claims[].theorem` base names; a Lark-certificate package contributes
   `obligations[].theorem` from `certificates/lark/report.json`. An asserting claim that
   names no theorem is a failure (`CLAIM_NO_THEOREM`) — a proved claim without a name
   cannot be compared, and that is the point.
2. **Resolves base names to fully-qualified names** by scanning the *byte-pinned* proof
   source's `namespace`/`end` structure (the file the certificate manifest pins by sha256,
   not a re-derivation from the prose). Ambiguous or absent declarations fail
   (`PROVEN_SOURCE_MISMATCH`).
3. **Elaborates both sides with Lean's own pretty-printer.** The proved side: a driver
   `import <module>; #check <fqn>` run through `lake env lean` in the context that owns the
   module (the repo root for `WaveTheorem.*` under the repo toolchain; the cert directory
   for `Main` under the certificate's pinned 4.19 toolchain — each context's
   `lean-toolchain` decides, exactly as the certificates run). The challenge side: the
   package's `Challenge.lean`, run the same way. Every Lean invocation is bounded by
   `timeout 300`, one attempt (docs/18 rule 5); a timeout or missing toolchain is a
   named infrastructure failure, never a pass.
4. **Compares structurally.** From each `#check` block it takes the printed name (first
   token — the FQN has no spaces) and the printed type (the rest, whitespace-collapsed).
   The challenge block's name must be exactly `Challenge.<kernel_id>.<base>` and its type
   must equal the proved block's type **as printed by Lean** — same FQN, same elaborated
   type, same hypotheses, in the normal form Lean's pretty-printer chooses. Not
   textual-equal-whitespace (the two files are written by different hands); not a string
   diff of sources. Dropped hypothesis, widened bound, flipped connective: the printed
   types differ, and the failure names the theorem and prints both sides.

## 4. Failure codes

All failures are fail-closed and named. The gate (`scripts/cpu-only-check.sh`) and the CLI
exit non-zero on any.

| code | meaning |
|---|---|
| `CHALLENGE_FILE_MISSING` | proved claims exist, no `Challenge.lean` |
| `CHALLENGE_PARSE` | the file does not elaborate (any `error:`, non-zero exit) |
| `CHALLENGE_NOT_PURE` | a forbidden word, command, or namespace in the file (source scan, pre-Lean) |
| `CHALLENGE_OPTION_MISSING` | `set_option autoImplicit false` absent or not unique |
| `CHALLENGE_TWIN_MISMATCH` / `_TWIN_MISSING` / `_TWIN_EXTRA` | the axioms are not exactly the proved theorems |
| `TYPE_MISMATCH` | a matched twin's elaborated type differs from the proved theorem's |
| `NO_PROOF_CONTEXT` | asserting claims but neither a binding nor a certificate identifies the theorems |
| `CLAIM_NO_THEOREM` | an asserting claim names no theorem |
| `CLAIM_PROOF_MALFORMED` / `CLAIM_PROOF_PIN_DRIFT` | a verifier-tree claim's `proof` override is malformed, or the pinned source's sha256 no longer matches (§9) |
| `LARK_TREE_MISSING` | a verifier-tree claim exists but the verifier tree is absent — infrastructure, exit 3 (§9) |
| `PROVEN_SOURCE_MISMATCH` / `_SOURCE_MISSING` / `_SOURCE_SCAN` / `_RUN_FAILED` | the pinned proof source does not declare the named theorems (or the scan is ambiguous) |
| `LEAN_MISSING` / `LEAN_TIMEOUT` / `BUILD_FAILED` | infrastructure, exit 3 — a comparator that cannot run its Lean is not green |

Packages whose claims are all `not_attempted` record **`NOT_PROVED` — "not proved, nothing
to compare"** — and do not fail. That is a record, not a pass; the vocabulary in docs/14 §6
is unchanged. (Today that is `kernels/q3-flash2-ts2-rdna4`.)

## 5. The FQN is authoritative

The comparator compares what Lean elaborates, not what the prose says the name is. The
first real instance of why: the slot-copy Lark certificate records its obligations as
`LarkCertificate.htrace_unit` / `LarkCertificate.race_free`, but the `namespace LarkPreserve`
in `Main.lean:1663` is **never closed**, so the actual fully-qualified names are
`LarkPreserve.LarkCertificate.*`. The namespace scan catches the unclosed `end` situation
(unclosed namespaces are legal Lean); the `#check` of the recorded short name fails; the
FQN is the ground truth and the report's name is a record-keeping bug worth fixing, not a
comparator failure. (A comparator that trusted the recorded names would either have failed
a valid certificate or had to special-case it.)

## 6. The sabotage test — the acceptance criterion

`tests/test_challenge.py` (run by the gate's pytest stage). Without it the comparator is
decoration: a comparator that accepts a weakened statement has failed at its only job, and
nothing else in the repo would say so.

* **Control:** an unmodified copy of the real `kvstore-paged-f16` package → `PASS`.
* **`sab-drop-hyp`:** the copy's `kvSlot_lt` loses its `(hp : pos < blocks * 16)`
  precondition → must be rejected `TYPE_MISMATCH`, naming the theorem, with both sides
  printed.
* **`sab-widen-bound`:** the page-table hypothesis `… + 16 <= pool` read as `… + 16 < pool`
  → rejected.
* **`sab-flip-concl`:** the conclusion `kvSlot table pos < pool` widened to `… <= pool` →
  rejected.
* **`sab-wrong-const`:** `kvSlot` replaced by `kvBytes` in the twin → does not elaborate →
  rejected `CHALLENGE_PARSE`.
* **`no-challenge`:** the file deleted → rejected `CHALLENGE_FILE_MISSING`.
* **`impure`:** an `axiom` turned into a `theorem` → rejected `CHALLENGE_NOT_PURE` at the
  source scan, before Lean runs.
* **Lark arm:** the 4.19-certificate package passes unmodified, and a `race_free` twin with
  its conclusion `= true` flipped to `= false` is rejected — the toolchain is the
  certificate's own, via the cert dir's `lean-toolchain`.
* **`NOT_PROVED` arm:** `q3-flash2-ts2-rdna4` records, does not fail.

The scratch packages keep the real manifest, so the `Challenge.<kernel_id>` namespace
requirement holds in the scratch directory as well — the namespace is a function of the
package identity, deliberately, so a copy cannot escape it by living elsewhere.

## 7. Cost (measured, 2026-12-08)

* Full comparator over the four current packages (three proved, one not-proved;
  8 `#check` elaborations total): **~2.8 s** warm (the Lark context's `lake build` is a
  no-op on its committed `.lake`; a cold 4.19 build of the Lark certificate is ~3 min,
  paid once, the same cost `cert-check.sh` already pays).
* Sabotage suite (one shared proved-side elaboration + 7 challenge elaborations,
  including the copied 8.9 M Lark build state): **~6.5 s** inside the pytest stage.
* Both sides of the `kvSlot_lt` comparison print in 0.18–0.31 s per run — the 300 s bound
  is three orders of magnitude above practice; it is there for the rule, not the number.

## 8. What the comparator does not do

* It does not prove anything, and it does not check that the proof discharges the
  statement — that is the Lark check / Lean replay (docs/18 L1/L2). It checks that the
  statement the proof discharges is the statement the challenge records.
* It does not compare the prose contract to the Lean statement — that is the second
  reader's job, and the file exists to make that job a diff of two texts instead of a
  memory test. The file's header states which contract claim each axiom answers; keep it
  true when either side moves.
* It compares **statements**, structurally, through Lean's pretty-printer. Alpha-equivalent
  but differently-named binders print identically (both sides are elaborated in the same
  module's context); genuinely different statements print differently. That is the right
  granularity for this exposure.

## 9. Verifier-tree claims: routing, and where the substance lives (ADR-019)

A claim's theorem may live in the **pinned verifier tree** rather than the package's
own proof context: `kv_read_agreement` (bound in `kernels/kvstore-paged-f16` and its
live twin, ADR-019) names `Lark.KvReadAgree.kv_agree_iff`, which is elaborated under
the verifier tree's own 4.19 toolchain and cannot be twin-set by the package's
`Challenge.lean` (which elaborates in the package context, §2). The comparator
routes such claims out of the twin comparison after validating, in order:

1. the override's shape — `proof` must be an object with `tree == "lark-verifier"`,
   `module`, `source`, `sha256` (`CLAIM_PROOF_MALFORMED`);
2. the tree exists (`LARK_TREE_MISSING`, exit 3 — infrastructure, not a verdict);
3. the source exists and its sha256 matches the pin (`PROVEN_SOURCE_MISSING`,
   `CLAIM_PROOF_PIN_DRIFT`);
4. the theorem is declared in the pinned source, resolved to its FQN
   (`PROVEN_SOURCE_MISMATCH` when undeclared or ambiguous, `PROVEN_SOURCE_SCAN`
   when the namespace scan is).

What the comparator does **not** do for these claims is the axiom bar, the module
build or the scope grounding: that is `scripts/kvread-agree-check.py` (gate section
`kvread-agree`), which re-checks the pin, resolves the FQN by building and
elaborating the module, audits the axioms against `propext` / `Quot.sound`, and
grounds the claim's scope strings against the module's own `## Scope` section.
The comparator's note on a routed claim carries the verified pin
(`kv_agree_iff -> LarkKvReadAgree.kv_agree_iff (pin 104fc2beb9a2... verified ...)`)
so the routing is visible in the CLI's output, not silent. The negative controls
— pin drift, undeclared theorem, malformed override — are in the checker's
`--selftest` and `tests/test_kvread_agree.py`; a routed claim whose validator
cannot fail would be the §8 exposure re-introduced through the routing hole.
