---
status: reference
owner: proofs
---

# Change propagation: the premise, the part that was underspecified, and what now exists

Written 2026-12-06, in answer to "is this attainable, or was it smoke". Both. The premise is
attainable and it is now partly built; the plan that was endorsed twice was too coarse to be wrong,
which is why two weeks went past it. This document records the difference so it is not re-argued.

## 1. The premise, in the words it was meant

A kernel's obligations are proved *for a set of named values*. When one of those values changes — a
stride, a plane count, a pool bound, a tile shape — the proofs that mention it are **stale**, and the
proofs that do not mention it are untouched. The GPU exists to tell us how fast; the prover exists to
tell us whether the thing that got faster is still the thing we proved.

This is a well-posed goal. It is also **not** "prove the model correct", and the difference is the
whole of section 4.

## 2. What was underspecified, and why that produced the mess

Five things were never nailed down. Each one is a decision that costs minutes, and each one being
absent meant the work defaulted to the engine, which is what we then spent two weeks on.

| missing decision | what happened instead |
|---|---|
| **What is a variable?** A deck field, a program constant, a kernel body, a tile size? | no name space, so no dependency graph, so every change looked like "rebuild, redeploy, re-measure" — an engine task |
| **What does "verify its output" mean per hop?** Proved invariant, oracle-tested numerics, or measured timing? | "verify" silently meant "run it and look", which needs the card, which is the backlog |
| **What is the chain, as data?** Which kernel consumes what which kernel produced | we knew `kv_prep_store → far → ts2` inside one harness, ad hoc, and nowhere else |
| **Is the engine a variable?** | it was. Fork, then rebase. Every engine change invalidates the constants a theorem was checked against |
| **What does adjudication cost?** | never measured. A proof system slower than re-running the benchmark is dead on arrival, and we would not have noticed |

An endorsement of the premise ("yes, this is coherent, here is the three-layer architecture") is not
an endorsement of a buildable plan. That endorsement was given too cheaply, twice, and it is the
honest answer to why we are here.

## 3. What exists now, and it is derived not declared

`scripts/change-impact.py` joins three things that were already in the tree but never connected:

- every `kernels/<pkg>/contract.json` declares `support_domain.shapes[].constraints` — the real
  change surface, 16 variables today (`position_bytes` 1024/2048, `planes`, `page_positions`,
  `pool_max`, `position_max`, `block_threads`, `fp8_format`, …);
- every `kernels/<pkg>/certificates/manifest.json` records a claim per obligation with a status;
- the artifact itself supplies the values a contract is checked against (`storage.loom`'s
  `kv_position_bytes`; whether the program is fp8; whether it has `@g_kv_offset8`).

Three verdicts, and no fourth:

```
COMPATIBLE  the value satisfies every constraint that mentions it
STALE       it violates one; the named obligations must be re-proved before the claim is reused
UNKNOWN     the constraint is not a decidable comparison, or the value is not derivable -> never "fine"
```

Demonstrated on the question that wedged the box:

```
$ scripts/change-impact.py --changed position_bytes=2048
  COMPATIBLE kvstore-paged-f16        paged_kv_f16       == 2048
  STALE      kvstore-paged-f16        paged_kv_f16_b1024 declared 1024, now 2048
     obligations: address_equivalence:proved_symbolic, bounds_in_allocation:proved_symbolic, …
  2 compatible, 3 stale, 0 unknown            (exit 1)

$ scripts/change-impact.py --program <deployed>.loom --storage <its storage>.loom
  actual: position_bytes=1024  fp8=yes  kv_offset8=yes
  COMPATIBLE kvstore-paged-f16        == 1024
  STALE      kvstore-paged-f16        declared 2048, now 1024
```

A STALE package is not wrong. It describes a different geometry. What it cannot do is **lend its
proof to this program** — and that sentence, mechanically enforced, is the f16-arena wedge caught
before a card was touched.

Wired into the CPU gate (`sec_contract_propagation`): the tool's selftest, template validity, and a
negative control that a violating value is refused. Mutation-tested both ways — a broken template
fails the checker, a violating value fails the section.

### A defect found while building it

`kernels/_template/contract.json` shipped as the five-byte file `null`, and `provenance.json` too,
while `docs/14` tells every agent to create a package by copying `kernels/_template`. Every package
born that way was invalid, discovered at intake after the work. Both files are now valid skeletons
(schema-checked in the gate), so a copy starts valid and says PLACEHOLDER where it must be edited.

### Worked case: the gate's refusal is a bound, not a finding

`arena-geometry-check.py` refuses the **deployed** APU program with `OUT_OF_BOUNDS`: 24 launched
kernels assume `%layer_arg [range(..., 0, 47)]` and compute `plane = layer * 2`, so the program's own
text admits plane 94 against a 16-plane declaration (max offset 408 GB, arena 68.7 GB). That reads
alarming and is not an outage risk, because the bound is taken from the **assume** while every call
site passes a constant:

```
53273:  %fslot_5 = index.constant 0 : index          # the argument the reader actually receives
53286:  kernel.launch @g_ink_attention_flash2_far[%t](%t, %fslot_5, ...)
```

The writer in the same program assumes `0..7`, the storage declares 16 planes, and the readers' `0..47`
is inherited text from the reference. Two conclusions, both usable: the refusal is a **conservative
statement about the program's stated contract** and should not be silenced by weakening the comparison;
and the program's contract is **wrong** (over-broad), which the rebase should fix by narrowing the
assume to match its writer and its storage. A gate that bounded from call-site constants where they are
all literal would report this pair as PASS — that change is worth making only with a negative control
that a call site passing 47 still refuses.

## 4. What this can and cannot reach — the line, drawn once

**Reachable now, arithmetic and bookkeeping.** Stride and plane agreement, bounds against the
declared arena, page/offset injectivity, partition and window arithmetic, tile and occupancy legality
(the `ConfigSearch` cone), zero-state and disjointness. These are the properties whose violation
produces the failures we have actually paid for: a wedge, an out-of-bounds read, a silent overlap.
Verdicts are cheap (milliseconds to seconds) and they are the ones a configuration decision needs.

**Not reachable now, and not made reachable by more effort of the same kind.** Numerical equivalence
of a flash-attention or MoE body. The verifier machine's `Index` has no `load` constructor and no z
axis, and the paged-store trace recorded `bounds_in_allocation`, `race_freedom`,
`value_matches_spec` as `not_attempted` for exactly that reason (`docs/37`). Until that machine-model
extension exists — a research track with its own scope — the honest claim for those kernels is
`tested` against an oracle at a tolerance, not `proved`.

So the system is real, and its edge is where the arithmetic stops. A claim that crosses that edge uses
the word `tested`; `check-claim-scope.py` and the claim vocabulary already enforce the distinction.

## 5. The next two things

1. **The chain, as data.** Contracts name their variables; they do not yet name `produces` /
   `consumes`, so the tool can say "this claim is stale" but not "and therefore the two hops
   downstream are unverified". That is a small schema addition plus the hop graph for the KV family
   we already know, and it is what makes "verify how it goes down the chain" literal rather than
   aspirational.
2. **A decision log.** One row per configuration decision: the config, the tool's verdict and the
   constraint that decided it, the measured outcome. A week with a refused config in that log is a
   week of progress; a week with a beautiful lemma and no row is not.
