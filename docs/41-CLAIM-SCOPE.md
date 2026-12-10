---
status: normative
owner: proofs
---

# Claim scope: a machine-checkable vocabulary (and what "covered" means)

Docs/39 ranks the library by one property: whether a statement can *reject a
candidate* — `wavesPerCu_eq_zero_of_lds_over_budget` is decidable, an
`ESTIMATED` score is not. The same property was never applied to the other half
of a certificate. Every claim in `kernels/*/certificates/manifest.json` carries
a `scope`, and until now that field was prose: `"demo shape (task.json)"`,
`"same model; table k*16+16 <= pool for k < blocks; plane < planes"`,
`"FILL-IN: the shape and geometry the claim would cover"`. Prose cannot be
checked against a real launch, so the answer to "does this certificate cover
that invocation?" lived in a human's head — and when a human did answer it, the
answer was wrong often enough to be recorded
([inkling `CERTIFICATION.md`, "Scope, which is the remaining gap"]).

This document is the vocabulary, `schemas/claim-scope.schema.json` is its
schema, `scripts/check-claim-scope.py` is its checker, and
`scripts/cpu-only-check.sh` runs the schema half as a core gate section.

## The one idea

A scope is a **set of invocations**, written down. A claim covers an invocation
when the invocation's every dimension lies inside the set the claim states.
Three answers, not two:

| verdict | meaning |
|---|---|
| `COVERED` | every dimension is stated on both sides and the claim's set contains the invocation's value |
| `NOT_COVERED` | some dimension is provably outside the claim's set |
| `UNKNOWN` | nothing is provably outside, but at least one dimension cannot be read — by the claim, by the record, or both |

`UNKNOWN` exists because **"the manifest does not say" is not evidence of
coverage**. The old field could not express it: a blank in prose silently read as
"the claim is general", and `proved_concrete` at a demo shape then got quoted as
though it covered the deployed launch. Here, a dimension the claim does not state
is written `{"known": false}` and yields `UNKNOWN`, and a scope made only of
unknowns yields `UNKNOWN` for that claim — never `COVERED`.

Precedence is `NOT_COVERED > UNKNOWN > COVERED`: one provably-outside dimension
decides the claim even if two others are unreadable (the report still names all
of them). Rationale: an unfalsifiable dimension cannot rescue a falsified one.

## The vocabulary

A scope object has exactly these seven fields plus a `note`:

```json
{
  "grid":       <dimension>,          // workgroup count
  "block":      <dimension>,          // workgroup size (threads/lanes)
  "warp":       <dimension>,          // wave size
  "dtypes":     <value set>,          // element types covered: ["float32", "e4m3fn", ...]
  "aliasing":   <value set>,          // none | page_table_injective | prefix_shared | unbounded
  "in_place":   <value set>,          // [true] / [false] / [true, false] — does the kernel write a buffer it also reads
  "parametric": [ <declaration> ],    // every symbolic parameter the claim quantifies over
  "note":       "free text, for humans"
}
```

**`<dimension>`** — a numeric dimension is one of three forms, and only three:

| form | example | reading |
|---|---|---|
| unknown | `{"known": false}` | the side does not state it. No other key is legal alongside `known: false` — a half-written dimension is a schema error, not a silent default |
| interval | `{"known": true, "parametric": false, "min": 256, "max": 256}` | the value set `[min, max]`; `min == max` is a constant |
| parameter | `{"known": true, "parametric": true, "min": 1, "max": 1024}` | the value set of a *declared symbolic parameter* — the machine-checkable form of `index.assume ... range(%blocks_arg, 1, 1024)` |
| value set | `{"known": true, "parametric": true, "one_of": [1024, 2048]}` | a parameter whose values are a set, not an interval (e.g. `B in {2048, 1024}`). Over-covering is the failure mode: an interval `[1024, 2048]` would claim to cover `B = 1536`, which was never proved |

There is deliberately **no `unspecified`** value and **no default** anywhere in
the vocabulary: if a field cannot be expressed it is written `{"known": false}`,
which the checker refuses to read as covered.

**`grid` is one dimension, not three.** A launch record writes `grid: 1` or
`grid: 3x1x1`; the verifier has no z axis at all (docs/39 lists "no z axis" as a
structural precondition that blocks the attention campaign). Modelling grid as
one number matches every source we have and avoids inventing an axis the proofs
do not have.

**`aliasing`** is enumerated rather than free text, because "does this kernel's
output alias its input" is exactly the question that silently widens a claim:

| value | meaning |
|---|---|
| `none` | every write target is distinct (structurally disjoint, or injectivity is a stated premise) |
| `page_table_injective` | writes alias exactly as a named injective page table says — the kvstore packages state this premise and explicitly exclude cross-row sharing |
| `prefix_shared` | rows share physical pages under a host refcount |
| `unbounded` | arbitrary aliasing is covered (a `preserves_outside` claim that needs no injectivity) |

**`in_place`** is a value set of booleans so that "it depends" is expressible:
`[true]`, `[false]`, or `[true, false]` for a kernel certified both in-place and
out-of-place.

**`parametric`** lists the parameters the claim quantifies over
(`{"name": "blocks", "axis": "grid", "min": 1, "max": 1024}`). `axis` is one of
`grid`, `block`, `warp`, `other`. A concrete instantiation carries `[]`. This is
the field that makes the g_dsp_zero_state mismatch mechanical: the claim's
`parametric` is `[]`, the deployed invocation's is `[{"name": "blocks", ...}]`.

## Which side is which

* The **claim side** is `claims[].scope` in a manifest (see "Migration" below).
* The **invocation record** is the thing a claim is checked against — a launch
  that happened, or a launch shape a program declares:

  ```json
  {"kernel_id": "...", "source": "where this was read from",
   "target": "gfx1201", "scope": { ...same shape as a claim scope... }}
  ```

  Reusing the same object on both sides is the point: a claim is a scope that was
  proved, an invocation is a scope that was run, and comparing two different
  schemas would hide half the bugs. The envelope (`kernel_id`, `source`,
  `target`, `scope`) is validated in code — `invocation_errors` — because a
  second schema file with a cross-file `$ref` breaks every plain
  `Draft7Validator(schema)` call in the tree.
* **Target coverage comes from the manifest's `targets[]`**, not from `scope`:
  `targets` is already structured and schema-bound, so duplicating it into the
  scope would create a second place to lie. The rule: no `targets` → `UNKNOWN`
  (a manifest that names no target cannot cover anything); a target the manifest
  does not name → `NOT_COVERED`; a named target whose `wave_size` contradicts
  the invocation's `warp` → `NOT_COVERED`.
* `kernel_id` must match between manifest and record. A mismatch is an **error**,
  not a verdict: checking a zero-state claim against a flash-attention launch is
  a wrong question, not a "no".

## Rules JSON Schema cannot check (enforced in code, named in the schema)

Same split `schemas/kernel-package.schema.json` already uses for file hashes:

1. `min <= max` for every dimension and declaration;
2. a dimension marked `parametric` has **exactly one** matching `parametric`
   entry with the same bounds, and every entry whose `axis` is `grid`/`block`/
   `warp` must match such a dimension (this is what stops the name being spelled
   one way in the geometry and another in the parameter list);
3. a claim whose status asserts a result (`proved_symbolic`, `proved_concrete`,
   `tested`) may not leave `grid`, `block` and `warp` all unknown — a proved
   claim always names the shape it was proved at. `not_attempted`, `unsupported`
   and `timeout` claims may be shape-less, and the two placeholder manifests
   depend on that.

## The three verdicts, exercised

`scripts/check-claim-scope.py --selftest` (and `tests/test_claim_scope.py`,
which runs it and adds per-case assertions) carries five recorded cases:

| case | expected | why |
|---|---|---|
| `deployed_invocation_is_not_covered` | `NOT_COVERED` | the hand-found finding: the deployed invocation (grid parametric in `%blocks` over `[1, 1024]`, block 256) against the five `demo shape (task.json)` claims |
| `certified_demo_invocation_is_covered` | `COVERED` | the same manifest against the invocation the certificate was produced at (grid 1, block 256, wave 32) |
| `unstated_invocation_dimension_is_unknown` | `UNKNOWN` | grid matches, block was never recorded — `UNKNOWN`, and the reason names `block` |
| `unproven_placeholder_scope_is_unknown` | `UNKNOWN` | the q3-flash2 intake manifest: claims declare no shape, no targets → nothing can be decided |
| `wrong_target_is_not_covered` | `NOT_COVERED` | the same demo shape recorded on `gfx1151`, which the manifest does not target |

plus six negative schema controls (min > max, `known: false` with a stray key, a
parametric dimension with no declaration, a value set on a non-parametric
dimension, an out-of-vocabulary aliasing value, and a proved claim with no
geometry) and a malformed-invocation control.

```
$ python3 scripts/check-claim-scope.py --manifest kernels/g_dsp_zero_state/certificates/manifest.json \
      --invocation fixtures/invocations/g_dsp_zero_state.deployed.json | head -14
{
  "schema": "claim-scope-check/1",
  "manifest": "kernels/g_dsp_zero_state/certificates/manifest.json",
  "kernel_id": "g_dsp_zero_state",
  "invocation": {
    "kernel_id": "g_dsp_zero_state",
    "target": "gfx1201",
    "source": "[gpu-host]:/opt/loom/Inkling-2-Mini-fp8kv/program/llm.loom (llm.loom listing; the kernel's launch is parametric: index.assume ... range(%blocks_arg, 1, 1024). Recorded in inkling CERTIFICATION.md, 'Scope, which is the remaining gap')"
  },
  "summary": { "COVERED": 0, "NOT_COVERED": 5, "UNKNOWN": 0 },
  ...
        "property": "bounds_in_allocation",
        "status": "proved_concrete",
        "verdict": "NOT_COVERED",
        "scope_note": "demo shape (task.json)",
```

A `proved_concrete` claim that is `NOT_COVERED` is not a contradiction: the
verdict answers "does this invocation lie inside the scope that was proved", and
the answer for the deployed launch is no. The two ways to change it are the two
the inkling document names — lift the proof over the declared `blocks` range, or
show the deployed invocation uses grid 1.

## What this vocabulary does *not* express

Stating the limits is part of the design; a vocabulary that hides them gets
worked around.

* **A property is not a dimension.** "the store body is not modelled"
  (kvstore-paged-f16's `race_freedom`, status `unsupported`) constrains the
  *property*, not the launch. That half stays in `status` and `note`; the
  geometry the package was checked at still migrates, and `aliasing` becomes
  unknown because an unmodelled body states no aliasing rule.
* **Numerics vocabulary.** Scale (`am/448`), element size, and "element type
  opaque" (ADR-017) are covered only where they are a *value set* the record can
  carry (hence `one_of`). A quantisation error bound has no dimension here; it is
  `docs/23`'s ladder, not this file's.
* **Non-launch claims.** A claim about an inventory or a resource record
  (`kernels/strata-r9700`'s `coverage_exactly_once` over "the 378-entry resource
  record") has no geometry; it migrates to all-unknown and therefore to
  `UNKNOWN`, which is the honest answer rather than inheriting a stub task.json.
* **Artifact binding.** Whether the hash in `targets[].artifact_sha256` matches
  the published artifact is `scripts/cert-check.sh` and the publication gate's
  job; this checker reads the field but never re-verifies it, and it reports
  `UNKNOWN` for the target only in the one case where the manifest declares no
  `targets` at all.
* **Time.** A scope says nothing about *when* the program was built. The kvstore
  packages carry that in `assumptions` ("re-admit only while the program file
  still has this hash"); a time dimension is not invented here.

## Migration rules (how the 36 existing claims were moved)

The rules and the per-manifest result are stated below in full, and
`tests/test_claim_scope.py` pins all 36 (property, status) pairs so a status
cannot move without a test failure; nothing was invented per claim.

| rule | rule |
|---|---|
| M1 | a claim inherits the package's launch record (`contract.json`, `task.json`, `targets[].wave_size`) as its geometry, unless its own text states a different shape (then the text wins) or states no shape |
| M2 | a manifest with no contract and no targets (the intake placeholders `_template`, `q3-flash2-ts2-rdna4`) has no launch record → every dimension `{"known": false}`; filling it from `task.json` would silently upgrade a `not_attempted` placeholder into a declared shape |
| M3 | a claim whose subject is not a launch (a RE-lane resource record) is all-unknown |
| M4 | `dtypes` come from the claim text when it names them (`e4m3fn` from "per-16 E4M3FN quantisation"), otherwise from the package's buffer list |
| M5 | `aliasing` comes from the claim text or its stated premises (`page_table_injective` where injectivity is a premise, `unbounded` where the text says injectivity is not needed, `none` where writes are disjoint); unstated → unknown |
| M6 | `in_place` is `true` only when the package declares an output buffer that is also read (`mutable: ["dst"]`), `false` when every output is write-only |
| M7 | `parametric` lists the symbolic parameters the text or contract names, with their declared bounds; a set-valued parameter (`B in {1024, 2048}`) uses `one_of`; a parameter the package cannot bound is left out and said so, never defaulted |
| M8 | the original free-text scope string is preserved verbatim in `scope.note`, and `status` is untouched — `tests/test_claim_scope.py` pins all 36 (property, status) pairs against the pre-migration table |

Per-manifest result (`--check-schemas` prints the same counts):

| manifest | claims | structured | geometry source | per-claim overrides |
|---|---:|---:|---|---|
| `kernels/_template/certificates/manifest.json` | 4 | 4 | none (M2) | — |
| `kernels/g_dsp_zero_state/certificates/manifest.json` | 5 | 5 | task.json grid 1, block 256, wave 32, `float32` | — |
| `kernels/kvstore-paged-f16/certificates/manifest.json` | 5 | 5 | contract/task.json + contract parametric set | `race_freedom` aliasing unknown; `numerical_bitwise` dtypes `[float16]` |
| `kernels/kvstore-paged-f16-live/certificates/manifest.json` | 5 | 5 | as above (identical claim texts, live pin) | as above |
| `kernels/kvstore-paged-indirect/certificates/manifest.json` | 6 | 6 | task.json (vehicle launch + declared page geometry) | `preserves_outside` aliasing `unbounded`; the three `not_attempted` store obligations aliasing unknown |
| `kernels/q3-flash2-ts2-rdna4/certificates/manifest.json` | 4 | 4 | none (M2) | — |
| `kernels/slot-copy-reduced/certificates/manifest.json` | 3 | 3 | task.json grid 3, block 64, wave 32, `float32`, mutable `dst` | — |
| `kernels/strata-r9700/certificates/manifest.json` | 4 | 4 | contract `block_threads` 256, target wave 32 | `numerical_error_bound` dtypes `[e4m3fn, float32]`; `race_freedom` aliasing `none`; `coverage_exactly_once` all-unknown (M3) |

## Files

| file | role |
|---|---|
| `docs/41-CLAIM-SCOPE.md` | this document — the vocabulary and the verdict semantics |
| `schemas/claim-scope.schema.json` | the JSON Schema for a scope object (the code-only rules are listed in its description and implemented in the checker) |
| `schemas/kernel-package.schema.json` | `claims[].scope` now accepts the structured object as well as the legacy string, and delegates the object's shape to the file above rather than duplicating it |
| `scripts/check-claim-scope.py` | `--check-schemas` (the gate section), `--manifest/--invocation` (a report), `--selftest` (the recorded cases) |
| `fixtures/invocations/*.json` | the five recorded invocation records the cases run against |
| `tests/test_claim_scope.py` | the pytest half of the tests (runs the self-test, pins the 36 statuses, exercises each verdict) |
| `scripts/cpu-only-check.sh` | runs `--check-schemas` as the core `claim-scope` section |
