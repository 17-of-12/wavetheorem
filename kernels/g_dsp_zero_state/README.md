# g_dsp_zero_state (WP-036b zero-state half)

Second package with a machine-checked certificate on the **Reader** path,
and the first on the **zero-state (constant-fill) structural rendering**
(docs/11 §11). The kernel in `src/kernel.loom` (the `g_dsp_zero_state`
zero-fill slice of the deployed Inkling program) writes `0.0` to every cell
of one `1x256` `state` buffer; `certificates/lark/` is the verified
certificate, rechecked by `lark check`.

## What this is

The kernel launches `grid 1, block 256, wave 32` over the pinned `task.json`
shape and stores the literal `0.0 : f32` at the row-major address
`add (mul bid (const 256)) tid` — one cell per thread, all writes, no
barriers. The structural renderer detects exactly this shape (single output
buffer, all-write trace, one constant store then halt, pinned launch) and
closes the address/layout obligations with the `Lark.ZeroState` lemmas
instead of the >300 s full-state rendering (docs/11 §11 cost table). The
value half (`extract = spec`) is closed by the `Lark.ZeroStateValue` lemmas
(docs/35): `zeroState_runFill` characterises the final state as the
`storeUpdate` fold, and `extract_fill` reads every cell of the buffer under
the fill invariant.

`reference.py` is the zero-fill as a 256-element literal stack
(`torch.stack([0.0, … ×256]).reshape(1, 256)`) — the form the spec DSL
accepts; the earlier `torch.zeros(1, 256)` stub is refused by the Reader
(tensor operation on a Python scalar).

## What it claims

For the pinned demo shape only:

| claim | status | certificate content |
|---|---|---|
| `bounds_in_allocation` | `proved_concrete` | exhaustive `decide` over the concrete 256-access trace |
| `race_freedom` | `proved_concrete` | `Lark.RaceFree.raceFree_of_uniqueWriter_splits` (unique writer + single buffer + no reads) |
| `coverage_exactly_once` | `proved_concrete` | `Lark.ZeroState.zeroState_exactly_once` + `zeroOffset_surjective` |
| `value_matches_spec` | `proved_concrete` | `Lark.ZeroStateValue.zeroState_runFill` + `foldStoreFill` + `extract_fill` (docs/35) |
| `preserves_outside` | `proved_concrete` | `LarkPreserve.preserves_outside` + `untouched_of_writers` + `LarkZeroStatePreserve.zeroLoc_seededCell` (the written set is exactly the buffer's seeded cells) |

The certificate is `certificates/lark/report.json` (`status: verified`),
with the generated Lean in `certificates/lark/Main.lean` and the
task/kernel/reference/translation it was generated from. Axiom audit
(`#print axioms` in `certificates/lark/lean-1.log`): `htrace_unit` and
`bounds_in_allocation` depend on no axioms; `coverage_exactly_once` and
`race_free` on `propext, Classical.choice, Quot.sound`; `value_matches_spec`
and `preserves_outside_unit` on `propext, Quot.sound` — the tree's allowed
set. It is a proof of the pinned demo shape, not of any deployment geometry.

## The artifact

No code object is captured: `contract.kernel.code_object_sha256` and
`targets[].artifact_sha256` are placeholders (`null`), as in the intake
ledger. The package proves the Lean model of the kernel text, not a compiled
binary.

## Verify and admit

```sh
export PATH="$HOME/.elan/bin:$PATH"
LARK_LEAN="$HOME/.elan/bin/lean" tmp/venv-lark/bin/lark check \
  kernels/g_dsp_zero_state/certificates/lark

python3 python/wavetheorem/cli.py intake admit kernels/g_dsp_zero_state --strict \
  --out out/intake/g-dsp-zero-state.json
```

`lark check` re-renders from the digested inputs and re-runs Lean (pinned
4.19) against the recorded report. The challenge comparator
(`python3 python/wavetheorem/challenge.py g_dsp_zero_state`) checks
`Challenge.lean` against the certificate's `#check`-printed types.
