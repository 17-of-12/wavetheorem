---
status: normative
owner: programme
---

# Operating model — what WaveTheorem is for, and what it is not

Written 2026-12-02, after the theorem classification (`docs/39`), the scope work (`docs/41`) and the
subagent benchmark (`docs/40`). This document is the thing to read before proposing work here, because
most wasted effort in this project has been work that did not know which layer it belonged to.

## The four layers

| project | owns | does not own |
|---|---|---|
| **WaveTheorem** (this tree) | contracts, address schemes, generator proofs, constructive configuration spaces | kernel performance data, the deployed program, the engines |
| **RDNA4 Kernel Fieldbook** | what performs on hardware, pre-registered windows, measurements and corrections | proofs, deployment |
| **Loom-optimized** | the applied kernels that ship | mathematical claims |
| **Research Gate** | whether a claim is supported by its recorded evidence | producing the evidence |

A change that belongs to two layers is a smell. The boundary that matters in practice: a *claim about
correctness* is WaveTheorem's; a *number about performance* is the Fieldbook's; a *kernel that ships* is
Loom's.

## Trust boundary

We do not control the inflow of kernels, and from now on least of all: upstream Loom and other engines
will supply more kernels than this project can ever prove bodies for.

| we own, and prove | we accept, and test |
|---|---|
| contracts per family (address sets, coverage, bounds) | upstream kernel bodies |
| address schemes: injectivity, exactly-once, unique writer | their schedules and optimisations |
| our generator and the invariants it emits | the SDK's numerics |
| composition: a fused chain writes the same set as the unfused | model weights and tokeniser behaviour |
| in-place and destruction properties | anything not expressible in the IR subset |

The right-hand column is covered by differential and reference testing, the identity check
(`tools/check_kernel_identity.py` in `inkling`) and falsification. It is labelled **tested**, never
**proved**. Conflating the columns is the failure mode this project exists to avoid.

## Engines and frontends are different layers

Engines (Loom, vLLM, llama.cpp, Strata) *discover* kernels, capture launch parameters and artifacts.
Verification frontends (Loom IR, LLVM IR, PTX, Triton IR, SPIR-V) *decide* properties. Do not write one
adapter per engine; write one frontend per IR and one discovery adapter per engine.

The reference implementation to copy is `facebookresearch/lean_kernel_verify`: lower the **real
compiler's** output into a small kernel IR and evaluate properties on concrete case inputs. Its verdicts
are per-case, not universal — that limitation is acceptable and must be stated wherever we use the same
trick.

## Maturity levels, and where we are

| level | capability | current |
|---|---|---|
| 1 | **validation** — decide whether a candidate satisfies a property | available for the KV config space, per-claim, via `ConfigSearch.legal` and `check-claim-scope.py` |
| 2 | **filtering** — remove candidates that violate known constraints | available for KV config (29 theorems); not for attention tiles (no `TileConfig` predicate) |
| 3 | **construction** — generate candidates satisfying constraints | `ConfigSearch` enumerates and emits a bundle; **never yet consumed** by any run |
| 4 | **transformation** — generate alternative implementations preserving semantics | aspiration only |
| 5 | **guided discovery** — proven transformations plus measured hardware knowledge | aspiration only |

**The clause that keeps level 4 honest:** a transformation counts only when the target runtime can
express it. The one transformation this project attempted — removing the U4 span-guard fast path via a
command-stream guard — was rejected by the runtime (`view.load` is not representable in a portable
command schedule), and the fix had to move into the kernel. Proving a transformation the runtime cannot
execute is theory, not engineering.

## Metrics

Three primary, and no more until something depends on them:

1. **GPU hours per accepted optimisation**, with and without the proof filter. This is the number that
   justifies the project to anyone outside it.
2. **Defects caught before deployment.** Currently 2 (U4 span guard, `%chunk1` bound), of which 1
   shipped. Track the class, not the count.
3. **Contract coverage**: claims whose structured scope covers a deployed invocation. Today: 0 of 164
   deployed kernels; 1 text-identical, 5 not covered, the rest unlisted.

Secondary, recorded when a run is happening anyway: CPU seconds, agent turns, rejected-candidate
classification (illegal-because-proved vs ranked-low-by-estimate), newly required mathematics.

Coverage is reported as a share of **static launch sites** (8,239 across 164 kernels), because the
deployed index carries no runtime dispatch data. It is moderately concentrated, not flat: the top kernel
holds 5.83 % and the top ten hold 33 %, and by family GEMM/matvec/quant is the largest at 34.74 %,
followed by convolution 16.62 %, norm/mix 14.52 %, MoE 9.32 %, attention 7.36 % and copy/gather 3.23 %
(`docs/43`).

## Cadence

| frequency | activity | cost |
|---|---|---|
| every change | equivalence run plus falsification on the touched guard or bound | minutes |
| per family, once | write the contract from intent at deployed geometry | one session |
| per change that touches an invariant | preservation lemma | hours |
| weekly, unattended | full certificate suite with the content-addressed cache | hours |
| per release | instantiate parametric proofs at the frozen geometry | hours |

## Rules

- **Spec first.** No optimisation work on a family until its contract exists at deployed geometry. A
  contract written afterwards describes the optimised code and proves nothing.
- **A deploy cites its invariant.** A ledger row names the claim ids it preserves; a row that cannot
  name one is a change nobody reasoned about.
- **Scope is data.** `docs/41`: free text is gone, `unknown` never means covered, and `NOT_COVERED` beats
  `UNKNOWN`.
- **Do not add per-kernel concrete certificates.** They are retired by the next geometry change; the
  8 that exist are templates to be replaced by parametric versions, not a pattern to replicate 160 times.
- **Machine-model expansion happens when a contract cannot be checked without it**, never speculatively.
  Currently blocked-on-nothing for KV; the attention family needs a z-axis and a load index, and that
  work starts when a contract requires it.

## Kill criterion

If by **2026-12-23** the programme has neither (i) found a defect in a family carrying more than 5 % of
dispatch sites, nor (ii) gated a shipped change with an invariant, then wind the verification lane back
to falsification only and move the agents to measurement and kernel work. Record the outcome in this
file either way.

## What this model explicitly does not claim

- That formal verification will ever cover the majority of deployed kernels. The ceiling is set by the
  machine model, and the family shares do not favour us: GEMM/matvec/quant is **34.74 %** of launch sites
  and `vector.mma` itself is only **0.58 %** — the exclusion is cheap to honour, but the family that
  carries the most launches is the one we cannot prove. The construct walls that matter are `scf.for`
  69.97 %, subgroup 51.77 %, `index.rem` 50.14 %, `scalar.cmpi` 40.70 % and `index.cast` 39.24 % of
  launch sites (`docs/43`).
- That proofs improve performance directly. They make changes *safe to attempt*; measurement decides
  whether the attempt was worth making.
- That the current machine model is adequate for the kernels that matter most. It is not, and the
  classification says exactly which constructors are missing.
