---
status: reference
owner: programme
---

# What the November 2026 mathematics wave changes for us — and what it does not

Source: `[project-home]/projects/new-maths` (created 2026-11-27), read in full: README, TODO, HANDOFF, the scout report,
and `docs/01`-`docs/07`. This note is the extraction for our two repos: `lean-kernel` (Lean, the Reader, certificates)
and `inkling` (Loom kernels, the R9700 engine).

Preface on evidence: the wave splits three ways and the split matters. The GRH result is **certified** — 175,187 Lean
modules, 17.4M lines, a sandboxed byte-identical rebuild, kernel replay of every module, an independent Rust kernel
(nanoda), two checkers carrying machine-checked proofs that they cannot accept a false proof (con-leche, con-ron),
lean4lean, and a full Comparator pass, with axioms limited to `propext`, `Classical.choice`, `Quot.sound`. The
complexity results (9/4 matrix exponent, the FFT exponent, VP != VNP, strongly polynomial LP) are
**published-but-unrefereed** in `openai/math`, self-checked in Lean with no independent rebuild, and that repository
has withdrawn results before. P = BQP is **rumour only**: no artifact.

## What to adopt

**1. The Comparator challenge-file discipline, with a sabotage gate. Highest value, ~1 day.**
Per kernel package: a `Challenge.lean` stating the obligations as *unproved* claims, and a script that structurally
compares the challenge statement against the package's actual theorem statement. Acceptance is not "it passes" — it is
that a **sabotaged copy with one weakened hypothesis is rejected**. This is the control for the failure mode our
workflow is most exposed to: the same process writing both the spec and the proof, which in the wild produces Lean
formalizations that prove strictly weaker statements than the prose claims (two independent instances in the October
2026 sweep). It is the only layer of the GRH stack whose cost does not scale with artifact size — it reads statements,
not proof terms, so 60 kernels cost what 175,187 modules cost nothing.

**2. nanoda as an independent kernel in the CPU gate, ~1 day.**
Our exports are megabytes and seconds; the RH export was 61.6 GB and 27 minutes, so an independent checker is cheap
for us in absolute terms. Wire `export && nanoda` into `scripts/cpu-only-check.sh` beside the existing axiom audit.
The point is independence: our axiom audit and our own kernel share a trust root, and a second implementation does
not. Version compatibility of nanoda with our pinned toolchain is unverified and is the first thing to check.

**3. Toolchain hash pin for Lean core and `Std.Tactic.BVDecide`, ~1 hour.**
The `lean-toolchain` file pins a ref, not a hash, so a silent upstream move changes what our certificates mean. Cheap
insurance.

**4. The crossover-table formulation in perf docs — paste it, do not re-measure it.**
`docs/02-kernel-implications.md` gives the honest form of the "is the new algorithm relevant" question: the crossover
size `n > κ^(1/(3-s))` above which an algorithm with exponent `s` beats the practical one at condition number `κ`. At
κ = 10^3 that is n ≈ 10^4, which is above our 2304-wide gemms and orders of magnitude above our 128-wide attention
heads. Use the table to close future "should we adopt algorithm X" questions in a paragraph.

## What to test, and what not to

**Stable rank is not a cheaper KV4 pre-screen.** It bounds the cost of *sampling* a matrix, not the reconstruction
error of quantising one with per-group scales. Our KV quantisation is a value-distribution question. The existing
falsifier stands unchanged: KL against f16 within the accepted scale of 0.0028, with tail limits, against a measured
zero-noise floor of 0.0.

If a cheaper-than-KL gate is wanted, the honest one is an **offline error norm on captured KV arenas quantised to
4 bits** — it reuses the `kl-arm` capture path, needs no card, and is a day's work. It answers a different question
from stable rank and should never be called a stable-rank test.

If anyone wants to test whether `sr/min(dim)` predicts per-tensor quantisation error, do it on our f16 weight packages
off the serving hosts. Note that the new-maths TODO is internally stale here: it assumes a Nemotron model that does
not exist in our trees, and its audit script is not safe to run on a live host as written.

## What to ignore, one line each

- **omega = 9/4**: no algorithm is attached to the claim, and crossover starts above n ≈ 10^4 even at κ = 10^3, above
  our tiles; our decode gemms are bandwidth-bound, not FLOP-bound.
- **The FFT exponent**: an exact-arithmetic model no FP machine implements, and no kernel of ours runs an FFT.
- **Integer multiplication**: the constants are astronomically large; nothing we run multiplies big integers.
- **Strongly polynomial LP**: we solve no LPs.
- **VP != VNP**: an algebraic-circuit separation with no bearing on a gfx1201 kernel.
- **Fewer-multiplication schemes (flip graphs, arXiv:2612.03901)**: ruled out as a *runtime* lever and
  adopted as a *verification corpus*. The arithmetic argument is now shape-level, not share-level:
  every multiply-heavy operator we run is a **diagonal bilinear form** — `vector.dot4i` in the MoE
  q8 GEMMs, `vector.dotf` 4-wide plus a lane reduce in the attention score, scalar-times-vector in
  PV — and a diagonal form has rank equal to its multiply count, so it is *already minimal*. No
  scheme can improve an operator whose rank equals its multiplication count. The corpus cannot help
  even in principle: its smallest stated order is 4, i.e. every scheme multiplies **at least three
  inputs**, and we have no such operator. Baselines, stated exactly (they differ): the `abc mod x^4`
  scheme is 14 terms against a **naive one-step 20** (the file's own header) and against **16 for the
  best two-input-at-a-time method** (the abstract) — so the saving is 30 % or 12.5 % depending on the
  baseline, which is why the share argument never mattered. For scale, our step at 191,996 tokens
  measures 45.9 ms with 68.5 GB/s of KV movement and 126.7 GB/s of total step movement against a
  256 GB/s LPDDR5X-8000 spec and a 205–230 GB/s measured band
  (`loom-optimized:tools/c2/apu-scaling-20261203/REPORT.md`), and concurrency efficiency 0.87–0.99 —
  so the step is not multiply-bound and not bandwidth-saturated. What transfers is the corpus: 66
  machine-checkable schemes (their checker passes 66/66 here; it checks correctness, **not** term-count
  minimality — the "4 proven optimal" figure is a paper claim with no optimality field in the files),
  which are fixtures for stating and checking algebraic identities in Lean, a shape our kernel proofs
  do not exercise.
- **Constant-multiplier search (arXiv:2612.02080)**: ruled out of the compiler by theorem, not by
  measurement. CMM, MCM, PMCM, PCMM and fixed-topology MCM are all NP-complete, with hardness
  already at three non-zero targets, while the two-non-zero fragment is polynomial. So: do not build
  a shift-add/constant-matrix optimiser and expect it to complete; if a constant-multiplier question
  ever becomes binding, the decidable fragment is the two-non-zero case and everything else needs a
  heuristic with a stated bound. (Its transferable asset is that boundary, not an implementation.)
  This is the right paper for our short convolutions, not the flip-graph one: `y = x + Σ w_j·x_{t-j}`
  is linear in one variable with launch-time constant weights, i.e. a constant-multiplier problem.
  Its size is small — the whole norm/conv family's only measured figure is a family-level fusion
  delta of 0.24 ms/step (`inkling:kernel-autotune/RESULTS.md` §31), and the K/V store path
  (`g_ink_sconv1_dyn_kv_prep_store`) means 76.45 ms across a 9,032-launch run, which is a store, not
  a convolution.
- **The dequantisation algorithms themselves**: the transferable asset is the bound, not the code.
- **`docs/05` ops exposure**: nothing weakens a key or a cipher; the Dirichlet-GRH-versus-ERH question behind Bach's
  bound is unresolved and nothing we run depends on it.
- **The HGN profile in exp03**: it is [local-ai-service]'s container, not Loom's, and we already practise its table-only-read
  pattern through fixture stamps.

## Where the new-maths project overreaches

Its HANDOFF claims "the verification bar has moved, and ours is below it". That is wrong in our favour: our
`allowedAxioms` already equals the GRH set exactly, and we additionally carry refusal fixtures and self-soundness
rules (`replay_sound`, `replay_matches_sound`) that the GRH stack does not. The GRH stack guards a 17-million-line
model-authored artifact against tampering; our actual delta against it is exactly two layers — the challenge
comparison and the independent kernel. Its README also overstates the dequantisation section: stable rank is a
necessary condition with a cost model, not a compression guarantee, and the doc itself flags the 89% headroom as
unreachable.

## Order of work

1. The challenge comparison with its sabotage test — it closes the failure mode we are actually exposed to.
2. nanoda in the CPU gate — independence, cheap at our scale.
3. The toolchain hash pin — an hour, prevents a class of silent drift.
4. Only if a cheaper KV gate is still wanted: the offline 4-bit reconstruction error on captured arenas.
