---
status: reference
owner: proofs
---

# 28 — Mathlib scratchpad: measured, and the rule

Status: tested 2026-11-27. **Not part of the trusted build.**

## What it is, and the rule

`tmp/mathlib-lab` is a separate Lake package with its own toolchain
(Lean 4.19.0) and Mathlib pinned to `c44e0c8ee63ca166450922a373c7409c5d26b00b`
(the same rev `tmp/lark/lean-real` uses). It is gitignored and lives under
`tmp/`, so it cannot be committed by accident and cannot collide with the other
lane's tree.

The 4.19 pin is a deliberate choice, not a constraint that was discovered: it
reuses the one Mathlib/Lean pair already vetted in this repo, so the first
experiment could not fail on setup, and the version mismatch makes an accidental
`import Mathlib` from the 4.36 tree fail loudly. A Mathlib revision compatible
with 4.36 was **not** checked; whether one exists is unknown, and a 4.36 lab
would be a different tool (it could import `WaveTheorem`, and would need the
trust-policy decision that this scratchpad avoids).

**The rule:** the main `lakefile.toml` does not require it, `WaveTheorem` never
imports it, and no result from it is `PROVED_KERNEL`. A proof found here is a
derivation aid. The port is re-proved in core and must pass the axiom audit.
The scratchpad is a workshop, not a dependency.

## Setup (reproducible)

```bash
cd [project-home]/tmp/mathlib-lab
printf 'leanprover/lean4:v4.19.0' > lean-toolchain
# lakefile.toml: require mathlib at rev c44e0c8e…
MATHLIB_NO_CACHE_ON_UPDATE=1 lake update
lake exe cache get          # 6,641 files, 5.6 GB, ~4 min on this network
lake build
```

Disk after setup: 5.6 GB in `.lake`. `[project-home]` had 55 GB free; the fetch was
not put in `/tmp`, whose tmpfs had only 12 GB free.

## Measured on this box (2026-11-27, 16 cores)

| what | wall | RSS |
|---|---:|---:|
| first fetch (clone + cache download + 159 s decompress) | ~4 min | — |
| `lake build`, nothing changed | **5.8 s** | 0.5 GB |
| trivial file, `import Mathlib` only | **8.3 s** | 5.0 GB |
| one edit, rebuild | **13.5 s** | 5.1 GB |

Core tree for comparison: `lake build` no-op 0.13 s, `import WaveTheorem` 0.72 s,
one-module rebuild 0.33 s, cold build 3.0 s.

So the scratchpad's floor is about 6 s and 5 GB of RSS per worker, even when
nothing changed. That is the real price; the earlier "10-40 s" estimate was not
measured and should not be quoted.

## What it proved

The obligation `KvQuantError` deliberately leaves open: a real f16 scale is an
exact dyadic rational `m / 2^k`, not an integer. The scratchpad proves the
round-to-nearest bound in `ℚ` for that scale:

```lean
noncomputable def quantizeQ (x s : ℚ) : ℤ := ⌊x / s + 1 / 2⌋

theorem quantizeQ_error (x s : ℚ) (hs : 0 < s) :
    |(quantizeQ x s : ℚ) * s - x| ≤ s / 2 := by
  obtain ⟨hlo, hhi⟩ := quantizeQ_rounds x s hs
  rw [abs_le]
  constructor <;> linarith

theorem dyadic_quantize_error (x : ℚ) (m : ℤ) (k : ℕ) (hm : 0 < m) :
    |(quantizeQ x ((m : ℚ) / 2 ^ k) : ℚ) * ((m : ℚ) / 2 ^ k) - x| ≤
      ((m : ℚ) / 2 ^ k) / 2 := by
  apply quantizeQ_error
  positivity
```

The bracket lemma `quantizeQ_rounds` is the same shape as the core
`quantize_rounds`: `Int.floor_le` gives the lower side, `Int.lt_floor_add_one`
the upper, and the proof avoids `field_simp` on the goal by proving
`(x/s + 1/2) * s = x + s/2` once and using `calc`.

## Port path to core

The scratchpad proves the statement, not the port. Core has no `ℚ`, so the port
is one of:

1. **Scale invariance (preferred).** Prove
   `quantize (a / 2^n) (m / 2^k) = quantize (a * 2^k) m` for the integer
   quantiser, then apply `quantize_dequantize_error` and divide the bound by
   `2^k`. This keeps the core proof in `Int` and needs one dyadic
   representation lemma, not a rational library.
2. **Stay integer and state the f16 step as an assumption.** Honest but leaves
   the gap; the current module already says so.

Option 1 is queued as WP-054. Until it lands, `KvQuantError`'s integer-scale
statement stands and the f16 conversion is a named assumption, not a claim.

## When to use it

Use it for statements that need an ordered field: rational or real scales,
error bounds with division, asymptotics, anything where core `omega` has no
vocabulary. Do not use it for `Nat`/`Int` arithmetic, layout bijections or
finite case checks — the core tree does those in under a second, and the
scratchpad's 6 s floor and 5 GB RSS are pure overhead there.

The workflow is: derive in the lab, copy the *proof shape* (not the proof term)
into a core module, re-prove with core lemmas, register the theorem in
`WaveTheorem/Checks/AxiomAudit.lean`, and run the normal build. The lab proof
itself is never cited.

## Sharing it with another agent

- **One lab per host.** `tmp/mathlib-lab/.lake` is 5.6 GB and is not duplicated
  per agent. Share this one and serialize builds the same way as the main tree:
  `flock /tmp/lean-kernel-build.lock lake build`.
- **It cannot import the project.** The lab is Lean 4.19; the outer tree is
  4.36. `import WaveTheorem` does not work there. The lab is for standalone
  statements (scales, error bounds, real algebra), not for proving things about
  project definitions; those have to be restated in the lab first. This is a
  boundary of the tool, not a blocker on the workflow: the application to the
  real definitions is a separate core theorem, and that is the one audited.
- **It is gitignored.** The other agent will not see it in `git status`; the
  path, the pin and the rule are here, and the owner map in
  `tmp/agents/README.md` names it.
- **Nothing from it is cited.** The port is re-proved in core and audited; the
  lab proof is a derivation aid, never evidence.

What it has and has not established: it proved one statement (the dyadic f16
round-trip) on the first use, and it measured its own cost. It has not found a
bug — the core module was already honest that its scale is an integer; the lab
showed the real f16 shape is provable, which is a gap that can now be closed,
not a defect. One use is not a validated process; the rule above is a judgment
based on that one measurement.
