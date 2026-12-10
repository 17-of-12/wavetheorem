---
status: normative
owner: proofs
---

# 18 — Proof-work loop: what actually costs time, measured

Written 2026-11-24 after a review of our Lean workflow (LSP, snapshot caching, proof-state reuse,
Pantograph, parallel workers). The suggestions were sound in general and mostly **not** our bottleneck.
This file records the measurements that decide it, so the next agent does not re-litigate them from
theory.

## Measured on this box (Lean 4.36.0 unless stated, 16-core)

| what | time | note |
|---|---:|---|
| `lake build` with nothing changed (43 modules) | **0.14 s** | Lake is content-addressed; `touch` alone does not trigger a rebuild |
| header/import cost, trivial file `import WaveTheorem` | **0.66 s**, 1.5 GB RSS | the floor for any fresh `lean` invocation |
| same file with `--incr-load` of a saved header (68 MB snapshot) | **0.39 s** | saves ~0.3 s per iteration |
| generating a header snapshot | 3.17 s | one-off |
| `--profile` on one small module | import 177 ms, elaboration 58 ms | per-declaration attribution available |
| **one emitted certificate, structural rendering** | **58 s** (now 102 s with the race-free witnesses), 5.4 GB | **the entire cost is elaboration of the proof terms**, imports are 0.66 s of it |
| same certificate, decide-heavy rendering | >12 min, unfinished, 9.4 GB | superseded |

## Certificate recheck cache (measured 2026-11-27)

`scripts/cert-check.sh` caches the Lark re-elaboration by content. The key covers
the certificate inputs (the certificate, task, reference and package files) plus
the `lark` and `lean` binaries, so a cache hit is only possible when the bytes in
play are the same bytes that produced the cached result.

| run | wall |
|---|---:|
| cold, cache miss | 126 s |
| warm, cache hit | 0.08 s |

Use `CERT_CHECK_CACHE=0 ./scripts/cert-check.sh` for a final, uncached recheck;
the cache is a development-speed device, not a trust claim. It does not make the
first certificate generation cheap: the 58-102 s proof-term elaboration is still
paid once per new certificate.

`schemas/certificate.schema.json` is **version 2**: every `claim` block carries
`status` and `scope`, and a version-1 certificate is refused at schema validation.
The vocabulary is `proved_symbolic`, `proved_concrete`, `tested`, `refuted`,
`unsupported`, `timeout`, `not_attempted` (WP-045).

## Verdict on each suggestion

**Persistent LSP session / `lean-lsp-mcp`** — not our bottleneck. The interactive-session pitch assumes
many small edits against a large imported environment. Our loop edits a *generated* certificate and
elaborates one big proof: 0.66 s of import against 58-102 s of elaboration. A persistent server would
save the 0.66 s and nothing else. Where it would genuinely help is hand-development of a new lemma
(e.g. the `Owned` port), so it stays on the list for that, as an option, not as the fix.

**Snapshot caching (`--incr-save` / `--incr-load`)** — measured above: ~0.3 s per cycle. Lean 4.36 has
it, our verifier tree is pinned at 4.19 which does not. Not worth upgrading a pinned toolchain for
0.3 s. Revisit if a task does hundreds of small iterations.

**Proof-state reuse across branches (Pantograph, LeanInteract, the "Keep the Proof State Live" paper)** —
real for tactic search over *alternative* proofs of one goal. Our failures are not "which tactic"; they
are "this proof term is 610k heartbeats because it evaluates the whole launch". Reusing a proof state
would not make `rfl` cheaper. Worth adopting if we move to search over proof strategies.

**Distributed workers / proof farm** — premature, and the paper's own numbers say why: 60 s import per
branch plus 18-735 s of context reconstruction. We have no unsolved-proof backlog that would parallelise;
we have two proofs to make cheaper. Build this only when several independent lemmas are in flight.

**Custom linters** — **adopted, already done, differently.** `scripts/check-proof-cost.sh` fails on a
heartbeat ceiling above 1M, more than 20 bare `decide` proofs, or a longest line over 20k chars, and
refuses to pass when it checked zero files. That is the L0 layer for this project. What is missing is a
Lean-native linter for the same rules so it fires inside `lake build`; the shell gate covers it for now.

**Profile before changing hardware** — **adopted.** We already attribute cost by heartbeat
(`htrace_unit` = 610k, measured by bisection) and now by wall time and RSS. `--profile` gives
per-declaration elaboration time when a module is ambiguous; `#print axioms` gives the trust footprint.

## The rule that follows

**The cost of a certificate is the cost of the proof term, not the cost of the toolchain.** So:

1. Prove less per certificate. Cite a lemma instead of evaluating the machine.
2. When an `rfl`/`decide` must evaluate a concrete structure, keep the structure small — a 768-element
   trace is already at the edge; 10k elements is not a matter of patience, it is the wrong proof.
3. Never raise `maxHeartbeats` to make a proof pass. Measure the minimum, and if the minimum is large,
   the statement is wrong for the purpose. (The current certificate sets 610,000 because that is the
   measured minimum for `htrace_unit`; the gate refuses anything above 1,000,000.)
4. `lake build` is incremental and fast; run it freely. Do not run `lean` directly unless you have to —
   it skips Lake's caching.
5. Bound every Lean invocation in an agent loop: `timeout 300`, one attempt, no polling. An agent that
   sleeps in a loop waiting for an elaboration has already failed.

## Mathlib scratchpad (measured 2026-11-27)

A separate Lean 4.19 package (`tmp/mathlib-lab`, gitignored, Mathlib
`c44e0c8e…`) exists for derivations that are painful in core; it is never
imported by `WaveTheorem` and never a dependency of the main lakefile.

| what | wall | RSS |
|---|---:|---:|
| `lake build`, nothing changed | 5.8 s | 0.5 GB |
| trivial file, `import Mathlib` | 8.3 s | 5.0 GB |
| one edit, rebuild | 13.5 s | 5.1 GB |
| first fetch (5.6 GB on disk) | ~4 min | — |

Against 0.13 s no-op / 0.72 s import / 3.0 s cold in the core tree, that is the
price of the workshop: ~6 s floor and 5 GB RSS. Use it to derive a proof, then
port it; never import it. The f16-scale result and the port path are in
`docs/28-MATHLIB-SCRATCHPAD.md`.

## Verification ladder for this project

| level | what | target | how |
|---|---|---|---|
| L0 | policy: no `sorry`, no `native_decide`, no new `axiom`, cost gate | <1 s | `scripts/check-proof-cost.sh`, the axiom audit |
| L1 | the module builds and its axiom footprint is within the gate | seconds | `lake build <Module>` |
| L2 | the certificate's obligations are the ones it claims (modes and theorem names) | seconds | `lark check`, the `obligations` report |
| L3 | the whole certificate elaborates and the reported trust set is right | 1-2 min | one bounded `lake env lean` / `lean` run |
| L4 | the trusted surface is accepted by an independent kernel (not Lean's) | ~7 s | `scripts/nanoda-check.sh` (export + nanoda + sabotage control) |

Agents develop at L0-L1, use L2 to check the claim, and L3 only for a finished candidate. L4 runs on every
CPU gate. Never quote a number from a run that did not finish.

## Toolchain hash pin

`lean-toolchain` pins a git **ref** (`leanprover/lean4:v4.36.0`), not a hash. A silent upstream move of that
tag — or a rebuild of the same commit that changes bytes — would change what our certificates mean without any
diff in this repository. `third_party/lean-toolchain-pin.json` records what the ref resolves to, and
`scripts/toolchain-pin-check.sh` (first section of `scripts/cpu-only-check.sh`) fails the gate unless the
installed toolchain is exactly the pinned one.

What the pin records (resolved 2026-11-27):

| field | value |
|---|---|
| ref | `leanprover/lean4:v4.36.0` (lightweight tag: points directly at a commit, no tag object) |
| commit | `611c117bfaf7b7ae1cfcf246ce6fba31e8f509e9` |
| release artifact | `lean-4.36.0-linux.tar.zst`, sha256 `2b7ab1ed8b92d2e6abfaf41344823b510064dbc9c0260cac73eb496ab2dea6eb`, published 2026-11-16 |
| binaries | sha256 of `lean`, `nanoda_bin`, `leanexport`, `lean4lean`, `con-leche`, `con-ron`, each verified **byte-identical** between the release tarball and the elan-installed toolchain |

The gate checks two things, both fail-closed: (1) `lean --version` reports the pinned commit; (2) every pinned
binary's sha256 matches. The binary hashes are the operative protection — a moved tag that happens to still
report an old-looking version, a different build of the same commit, or a tampered toolchain tree is all caught
at the byte level, including the independent checkers themselves (pinning the checker binaries is what stops a
"toolchain update" that quietly ships a neutered nanoda).

**What the pin protects, and what it does not.** A toolchain move that changes *elaboration* is not the same as
one that changes the *kernel*. Elaboration drift (tactics, macros, metaprogramming, the olean layout) changes
which proofs can be *written*; the kernel decides whether a given proof *term* is valid. Our certificates are
checked terms, so the pin's job is narrower than it looks: it guarantees that the kernel which accepted a proof
is the kernel we recorded, and that the independent checker which re-checked it is the one we pinned. A move
that changes only elaboration would at worst make a new certificate harder to write — it cannot silently turn a
rejected term into an accepted one, because that is a kernel fact, and the kernel's bytes are pinned. The pin
does **not** protect the oleans of our own modules (rebuilt under whatever toolchain is installed), the
`tmp/lark` verifier tree (pins its own ref, `v4.19.0`), or a deliberate upgrade: pinning stops silent drift of
the ref we use, it does not stop us moving it — a move is a decision that goes through a new pin record and a
gate run, not a surprise.

## Independent kernel check (nanoda)

Our axiom audit calls Lean's `collectAxioms` inside the same Lean binary that elaborated the proofs: the audit
and the kernel share a trust root. A second implementation does not. `nanoda` is a Lean kernel written in Rust
and is **bundled in the Lean 4.36.0 toolchain** (with `leanexport`, `lean4lean`, `con-leche`, `con-ron`), so no
separate toolchain or Rust install is needed. This closes docs/31 item 2.

Compatibility, verified: our toolchain is `v4.36.0`; `leanexport` is `v3.1.0` emitting export **format 3.1.0**
with `lean.githash = 611c117b…`; the bundled nanoda accepts exactly format `[3.1.0, 3.2.0)`. It checks our
export natively. No downgrade, no shim, no blocked state.

What the gate (`scripts/nanoda-check.sh`, runs on every CPU gate) does, in order:

1. **Scope** — extracts exactly `WaveTheorem.Audit.auditedDecls` (the 207 declarations the axiom audit covers)
   from `AxiomAudit.lean`. The checked surface is the trusted surface, nothing more. Refuses to run if fewer
   than 100 names are extracted (a shrunken surface would be a false green).
2. **Export** — `lake env leanexport WaveTheorem -- <the 207 names>`. leanexport emits the named declarations
   plus their **transitive closure** (types + values, so the definitions the proofs compute with are in the file
   and get independently re-checked too). ~16 MB, ~2 s. `leanexport` panics per missing constant but still exits
   0, so the gate greps the export log for `PANIC`/`not found in environment` and fails closed: a renamed
   audited declaration must not silently shrink the checked surface.
3. **Check** — nanoda with `permitted_axioms = {propext, Classical.choice, Quot.sound, Lean.trustCompiler}`
   (the docs/02 allowed set plus the prelude axiom the prelude itself references) and
   `unpermitted_axiom_hard_error = false`: an unpermitted axiom is skipped from the environment but is still a
   hard error if any exported declaration actually *uses* it — so a `sorry` or a native axiom in the trusted
   surface is refused, the same policy the Lean-side audit enforces. Measured: **4133 declarations, no
   typechecker errors, ~1 s**, exit 0.
4. **Sabotage control** — a copy of the export with `replay_matches_sound`'s proof term replaced by
   `replay_sound`'s must be **refused**. It is: the bundled (debug) nanoda aborts on an internal kernel
   invariant (`assertion failed: self.def_eq(u, v)`, exit 101); a byte-corrupted export is refused at the parser
   (`expected ',' or '}'`, exit 1). The gate fails if the corrupted export comes back exit 0. A checker that has
   never been shown to reject something is not evidence, so this control is part of the gate, not a one-off.

Notes for the reviewer: the bundled nanoda is a **debug build** — its rejections of semantically corrupted
exports surface as `assert!` panics (exit 101), not clean type errors. That is a refusal, not an acceptance, so
the gate's pass/fail semantics (exit 0 iff the export is clean) are sound; if a future toolchain ships a release
build that prints a type error instead, the gate keeps working unchanged. The "1 pretty printer errors: Unable
to print axioms" line in the success output is the pretty-printer, not the type checker; the gate keys on
`no typechecker errors`.
