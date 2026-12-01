# TODO

## Engine-lane handoff (2026-11-27) — `tmp/agents/engine-lane-handoff-20261127.md`

Queued 2026-11-28. Three items, all in our lane:

1. **[DONE 2026-11-30]** **The `%chunk1` assume is a C=64 residual in the live program.** `make_splits.py` emits `n_max + C - 1` with
   `C = 64` (`2097216`) on a path that runs at `C = 256`, so the assume is refuted for `n_keys` in
   `2096962..2097152`. Latent — the deployed context is 196,608 and it becomes reachable only past ~2.09M — but an
   `index.assume` the compiler is told falsely is a defect in our own proof premise, and `SplitCombine.lean` already
   carries both refutation theorems. Fix the generator to derive the bound from the actual `C`, regenerate, and prove
   the corrected bound.
   The 2026-11-28 mark covered the generator fix only; the regeneration through the fixed patcher landed 2026-11-30
   (inkling `c0cabe0`): the reproduce chain now carries `n_max + C` (regenerated base `d9e1dd…`); its normquant variant
   `0cd71559…` differs from the deployed `113c95b7` in exactly the five assume literals, and the deployed program
   still carries the residual until the next deployment.
2. **Stale production records** — `AGENTS.md` (fixed), `docs/20-DEPLOYED-KERNEL-INDEX.md`, `docs/15-KERNEL-QUEUE.md`,
   and the engine-lane packages bind `13762314…`. Live is now `9a074ca9…` + prepare `3a111c8a…`. Consolidate into one
   deployment ledger that is the single source of truth, and make the other documents point at it instead of restating
   a hash. **DONE 2026-11-28** — `docs/34-DEPLOYMENT-LEDGER.md` is the ledger (7 rows, machine-verified against
   [gpu-host]); `AGENTS.md` §1/§2, `docs/15`, `docs/20` (regenerated against the live program), `docs/26`, `docs/27`,
   `docs/30`, `README.md`, `docs/00`, `docs/03` (WP-069), `kernels/kvstore-paged-f16/README.md` and
   `inkling/AGENTS.md` now point at it or are labeled historical. Gate: `scripts/deploy-ledger-check.sh`
   (wired into `scripts/cpu-only-check.sh`; fails loudly on mismatch when [gpu-host] is reachable, skips loudly
   when it is not).
3. **WP-036b is translated but not certified.** The zero-fill reference and the verifier-tree single writer are what
   remain; measured today at ~30-40 s of certificate time once they land, inside the 300 s rule.

## Strata R9700 intake — `[project-home]/projects/kernel-rea/HANDOFF-TO-KERNEL-LANE.md` (queued 2026-11-28)

The package is the **directory**, not just the handoff: `R9700-FINDINGS.md` is the full write-up, `artifacts/` holds
`gfx1201-kernel-inventory.json` (378 entries: mangled/demangled names, parameter counts, sgpr/vgpr, shared/private
bytes, source file), `name-reconciliation.json`, `geometries.json`, `source-manifest.json`, and the two carved code
objects (`gfx1201` `63b8bf45…`, `gfx1200` `b24e8599…`); `src/Strata-0.2.23/` is the MIT source tree (8,592 files) and
`pkg/strata-inkling` is the shipped host ELF with a `source:` stamp of `f-0221-rc1 d8d4c2d16f6e`.

Done on receipt: the `docs/27` row (Strata moved from "No source here" to a real row with source, code object, licence
and the two caveats).

Queued as **WP-070** ("Strata R9700 source intake"): bind `63b8bf45…`, harvest the `k_r9700_*` resource record and the
geometry constants, and record the doc-vs-code default-on contradiction. Six candidate obligations are ranked in the
handoff; the two that matter most are:

1. **A per-kernel resource record for `WaveTheorem/AMD/Occupancy.lean`.** Our VGPR budget is *symbolic* because no
   verified RDNA4 figure existed. The code object carries real per-kernel sgpr/vgpr/shared/private for 378 kernels —
   enough to falsify a budget model empirically, while remembering that compiler metadata is the compiler's claim.
2. **The one failing geometry check**: `n_head * head_dim` = 24 x 256 = 6,144 against `n_embd` = 2,560 for
   `flash_next`. Either QSA attention width deliberately is not `n_embd`, or the header is wrong — do not encode the
   product as an invariant until that is answered.

Boundaries that come with the material: no Lark certificate from Strata source (C++ HIP, not Loom IR — a hand
translation is `hand_reconstructed`, which may only back a claim about the reconstruction); no ISA disassembly from
REA (use `readelf`/`objdump` on the `.co`); no reproduction of the vendor's 150 tok/s claims; MIT-clean porting from the
tag, but the binary is from an unpublished commit.

## Verification lane, queued 2026-11-29 (after docs/37)

Read `docs/37-VERIFIER-ASSET-INVENTORY.md` first. It records what is already proved so nobody rebuilds it.

- [x] Inventory of the verifier tree (10 inherited families, our structural layer, the two islands) — `bc1aef9`.
- [x] The indirect bridge: `Lark/Indirect.lean`, `UniqueWriter_of_pageTable` calls the existing injectivity lemma,
      axioms `[propext, Quot.sound]` — `b412a9f` (verifier tree), `e1a66ff` (patch regenerated, 39 files).
- [x] Documentation staleness gate: four claim classes, negative self-test, wired into the CPU gate — `b16a408`.
- [x] **Port the bridge into the repo.** — `verifier-port/` + `scripts/campaign-419-check.sh` (`6c76ee6`) It currently lives in `[user-home]/bridge/`, so nothing reproduces it.
      Target: a checked-in port project that builds on *both* 4.19 and 4.36, plus `scripts/campaign-419-check.sh` in
      the CPU gate. The three mechanical gaps are known: `ite_eq_left/right` (4.36 core), `Nat.div_le_div_right`
      (4.36-added), and 4.19's `rw` not matching through the `(fun x => x/pool)` beta-redex.
- [x] **Let a certificate cite the bridge.** — `indirect_addresses` declaration, `kernels/kvstore-paged-indirect` (`b604a98`) `loom_structural.py:119-120` inlines five `Lark` libraries; `Indirect`
      and the `Kv*` Nat-level facts are not among them, so a rendered certificate cannot yet carry an indirect claim.
- [x] **KL in-window negative control.** — CONTROL_PASSED, floor exactly 0.0, bad arm 17.68x the anchor (`inkling 8c55f88..3dfbee5`) The instrument's sensitivity is established only historically (4-bit KV failed
      at 3.2x to 3314x). A control scored in the same window as the floor proves it still detects, now.
- [x] **Fix the gate's patch-completeness check.** — Lean-layer module check + negative test (`5d3c0c6`) It greps the Reader, refusals, fixtures and example, but not the
      Lean layer — which is why a patch predating `ZeroStatePreserve` passed the gate.
- [ ] **File the fp8-KV gap upstream.** Draft ready at `[user-home]/fp8kv-issue.md` (20.9 KB, five known gaps listed at its end); needs an operator decision, not an agent. Loom has no KV element-size knob; we fork 11 kernels to get one. A
      `kv_element_bytes` in the storage geometry would make it a config line.
- [x] **Run-scoped gate logs** + `bin/gate-detached` (trap 36/40) — `2ce2b3c`.
- [x] **Storage-geometry printer** `tools/storage-geometry.py`, selftest 9/9, published 2048 vs fork 1024 B/position — `65cc700`.
- [x] **Production-package junk recorded** (`.bak-nqprobe`), deliberately not deleted — `51485ea`.
- [x] **Challenge scratch race** process-scoped, 8/8 back to back — the class that made a green suite expire.
- [ ] **`preserves_outside` for the kvstore packages** remains open and is now the largest honest gap: the paged
      store's own trace is unexpressible in the model (page-table loads), so the claim stays `not_attempted`.
- [ ] **Engine probe 2** (chunked-prefill fairness) — needs a card window; production is live and was just used by the
      KL control, so schedule it deliberately rather than alongside.
