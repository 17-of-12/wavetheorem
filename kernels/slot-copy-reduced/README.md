# slot-copy-reduced (WP-063)

The first package that reaches strict admission through the **Reader** path
rather than a source-extraction `binding` block, and the first with a
machine-checked certificate for its bounded instance. The kernel in
`src/kernel.loom` is translated by the Loom Reader; `certificates/lark/` is the
verified certificate, rechecked by `lark check`.

## What this is

A WP-034 **reduced specialization** of `fixtures/loom/g_ink_slot_to_slot.raw.loom`:
the same address formula at grid `1x3x1`, block 64 lanes, 96 channels, wave32.
The raw fixture and the deployed kernel exceed the Reader's capacity profile
(`docs/09` §11), which is why the reduction exists. It is **not verbatim
deployed source**, and this package claims nothing about the deployed kernel.

`task.json` is the Reader task and is live input. It now declares
`"mutable": ["dst"]`: the kernel writes only slot 1, so the unwritten slots are
seeded from the reference and preserved rather than refused as
`uninitialized-output` (`docs/09` §10). `reference.py` is the seeded in-out
reference `(bank, dst)`, not the original fixture's fill convention.

## What it claims

For the bounded instance only, all three claims are `proved_concrete`:

| claim | certificate content |
|---|---|
| `bounds_in_allocation` | `LarkIndexInj` range/row-major lemmas in `certificates/lark/Main.lean` |
| `coverage_exactly_once` | `LarkUniqueWriter` + `LarkIndexEval.slotCopy_exactly_once` |
| `race_freedom` | `LarkUniqueWriter.UniqueWriter` over the seeded in-out interface |

The certificate is `certificates/lark/report.json` (`status: verified`,
`seeded_inout: true`, `mutable_buffers: ["dst"]`), with the generated Lean in
`certificates/lark/Main.lean` and the task/kernel/reference it was generated
from. It is a proof of the bounded task, not of the deployed geometry; the
seeded output is a trusted host assumption.

## The artifact

`certificates/kernel.gfx1201.hsaco` was compiled from `src/kernel.loom` with
hrx-loom 0.3.0, 9,184 B, sha256
`8d8da2f1b4aae8e85f40ba1b68af2f05f3b37503ae4638e4b08a3cd4baccfedb`. It is
recorded in `contract.kernel.code_object_sha256` and
`targets[].artifact_sha256` because it was produced and hashed, not as a claim
that it equals any deployed code object.

## Verify and admit

```sh
export PATH="$HOME/.elan/bin:$PATH"
LARK_LEAN="$HOME/.elan/bin/lean" tmp/venv-lark/bin/lark check \
  kernels/slot-copy-reduced/certificates/lark

python3 python/wavetheorem/cli.py intake admit kernels/slot-copy-reduced --strict \
  --out out/intake/slot-copy-reduced.json
python3 python/wavetheorem/cli.py intake ledger out/intake
```

`lark check` rechecks the source binding, model, proofs and axiom audit (the
toolchain is the pinned Lark Lean 4.19, not the outer 4.36 tree). `intake`
reports `reader.outcome: translated`, `binding: reader`, and three
`proved_concrete` claims.
