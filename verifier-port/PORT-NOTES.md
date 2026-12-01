# verifier-port — the campaign KV chain on the verifier's 4.19 toolchain

The campaign KV chain (`Core/Layout`, `Core/Address`, `AMD/Gfx1201`, `AMD/Occupancy`,
`Campaign/KvConfig`, `KvPage`, `KvStorePaged`, `KvFp8Row`) plus the trace-level bridge
(`WaveKv/Bridge.lean`) and the axiom-audit file (`WaveKv/Audit.lean`), as a standalone
Lake project pinned to `leanprover/lean4:v4.19.0` — the toolchain of the verifier tree
(`tmp/lark`), where the certificate pipeline lives.

**This is a second project, not a toolchain bump.** The main tree keeps its 4.36 pin and
`WaveTheorem/*` modules unchanged; the verifier tree keeps its 4.19 pin and its import
list unchanged. The port exists so the 4.19-side result (the campaign Nat-level theorems
`docs/37` calls "Island B", and the bridge that connects them to the trace model)
reproduces in this repo instead of living only in scratch (`[user-home]/bridge/`,
2026-11-29).

## Provenance

- Moved from the scratch port `[user-home]/bridge/verify419` (2026-11-29). Every
  `.lean` source file is byte-identical to the scratch's `verify436` copy: the three
  mechanical edits below were made once, and the resulting files build on **both**
  toolchains (4.19 here; 4.36 is covered by the main tree building the original
  `WaveTheorem/*` sources of which these are the re-rooted copies).
- `Lark/Model.lean` and `Lark/UniqueWriter.lean` are **verbatim copies** of
  `tmp/lark/lean/Lark/Model.lean` / `UniqueWriter.lean` (verified `diff`-identical at
  move time; they needed zero edits under either toolchain, `docs/37`). They are the
  model + writer-bridge half of the certificate's inlined libraries, included here so
  the bridge compiles against the same sources the verifier tree ships.
- The ported modules keep their original `WaveTheorem.*` namespaces; only the import
  paths are re-rooted to `WaveKv.*` (a namespace collision with the `Lark.*` imports
  is avoided, and the audit names in `WaveKv/Audit.lean` stay unambiguous).
- No Mathlib: `lake-manifest.json` lists no packages and the lakefile requires none.
  4.19 core only.

## The three mechanical gaps (4.36 → 4.19)

By file:line, original source (main tree, 4.36) → port (this project, 4.19):

1. **`ite_eq_left` / `ite_eq_right`** — 4.36 core lemmas
   (`Init/Core.lean:1172,1181` of lean4 v4.36.0), absent from the 4.19 Init library.
   Used at `WaveTheorem/Campaign/KvConfig.lean:168` (`ite_eq_right`) and `:175`
   (`ite_eq_left`).
   **Handled**: replaced with `if_neg` / `if_pos` — the 4.19 names for the same
   `Bool.ite` simp lemmas — at `WaveKv/Campaign/KvConfig.lean:168` and `:175`.
   (The port's 4.19 build is the evidence the names resolve there.)

2. **`Nat.div_le_div_right`** — 4.36-added
   (`Init/Data/Nat/Lemmas.lean:947` of lean4 v4.36.0), absent from 4.19.
   Used at `WaveTheorem/AMD/Occupancy.lean:54` (in `alignUp_mono`).
   **Handled**: private backport `div_le_div_right_port` at
   `WaveKv/AMD/Occupancy.lean:30-37`, verbatim from the 4.36 Init lemma
   (the `c.eq_zero_or_pos` elimination + `Nat.le_div_iff_mul_le` +
   `Nat.div_mul_le_self` one-liner); the use site is now `:62`.

3. **4.19's `rw` does not match through the beta-redex `(fun x => x / pool)` that
   `congrArg` leaves** — `WaveTheorem/Campaign/KvStorePaged.lean:195` and `:207`
   (`rw [hdiv1, hdiv2] at h` / `rw [hmod1, hmod2] at h`, where `h` is
   `(fun x => x / pool) a = (fun x => x / pool) b`; 4.36's `rw` beta-reduces the
   redex, 4.19's does not).
   **Handled**: an explicit `change (plane1 * pool + kvSlot table pos1) / pool
   = (plane2 * pool + kvSlot table pos2) / pool at h` (and the `% pool` variant)
   inserted before each `rw` — `WaveKv/Campaign/KvStorePaged.lean:196-198` and
   `:211-213`. `change` behaves the same on both toolchains, so the same files
   build on 4.36 unchanged.

## Audit

`WaveKv/Audit.lean` carries the `#print axioms` lines for the campaign theorems
(`pageAddress_inj`, `kvBytes_inj`, `fp8Row_cover`) and the bridge theorems
(`uniqueWriter_pageLoc`, `uniqueWriter_of_trace`). The gate
(`scripts/campaign-419-check.sh`) runs it, plus the verifier tree's
`LarkIndirect.UniqueWriter_of_pageTable`, and fails if any axiom is outside
`[propext, Classical.choice, Quot.sound]` or if `sorryAx` appears.

## What did not survive the move

- The scratch's `.lake/` build directories (regenerated on demand; gitignored).
- The scratch's `lakefile.lean` (converted to `lakefile.toml` here) and package name
  (`verify419` → `verifier-port`).
- The duplicate `verify436` scratch tree (same sources, 4.36 toolchain — 4.36
  buildability of these sources is already carried by the main tree's own build).
- The `probe19`/`probe36` scratch projects and the build logs — they were
  investigation scratch, not the port.
