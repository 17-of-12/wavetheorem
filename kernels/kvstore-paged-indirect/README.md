# kvstore-paged-indirect

Third package with a machine-checked certificate on the Reader path. It is
the first package whose certificate **uses the indirect bridge**: it
carries a proof, stated over the deployed KV store's address form, that the
page-table addressing of a paged KV store is safe — one writer per page,
exactly-once coverage of the block range, and no write outside the
declared output region. The certificate at
`certificates/lark/` (Lean 4.19, structural zero-state rendering) inlines
the `Lark.Indirect` and `Lark.IndirectPreserve` bridges and cites three of
their theorems.

## What this is

The vehicle kernel is the zero-state demo shape — the same deployed-program
slice as `kernels/g_dsp_zero_state` (one `1x256` `state` buffer, grid 1,
block 256, `0.0` to every cell). That shape is the only one the structural
renderer can render, and it is the only shape that inlines `Lark.Indirect`;
the package's claims are about the **declared page geometry**, not about
the vehicle's writes.

The geometry is the package's `indirect_addresses` declaration in
`task.json`, in the deployed store's address form (the two inline offset
helpers of the deployed program, `@g_kv_offset` / `@g_kv_offset8`):

- page size `16`: a position `pos` sits in page `pos / 16` at in-page
  offset `pos % 16`;
- physical slot `table (pos / 16) * 16 + pos % 16` — exactly
  `%slot = index.add (index.mul %physical %c16) (index.rem %position %c16)`;
- byte address `(plane * pool + slot) * B` with `B = 2048` (the f16 1024-
  element row of `kernels/kvstore-paged-f16`), i.e. the one-level page
  address `table p * (16 * 2048) + off` at page `p = pos / 16`;
- pinned demo scale: 4 pages, page list `[0, 1, 2, 3]`, byte stride
  `32768 = 16 * 2048`, offset `0`.

The machine model cannot express the store (its `Index` has no load
constructor, so `table[page] * stride + off` is unrepresentable — the Loom
reader refuses the data-dependent index by name). The certificate therefore
carries the page table as a **parameter of the stated theorems**, and the
page-table injectivity is a **package-supplied hypothesis** named
`kvPageTableInj` in the declaration — the premise a KV kernel owes
(docs/37), supplied by the package declaration (the `indirect_addresses`
mechanism, commit 85bb42b) rather than discharged by hand. The
trace-to-page link `hw` (the writes the trace records are exactly the
stores at the declared page list's locations) is the same kind of premise
for every obligation the bridge states.

## What it claims

For the declared page geometry (the pinned demo scale of the deployed
address form), three obligations are proved, and the rest remain open.
Proved: `unique_writer` — the store sequence over the declared pages is a
`LarkUniqueWriter.UniqueWriter`: `LarkCertificate.indirect_unique_writer`
cites `LarkIndirect.UniqueWriter_of_pageTable` (which itself calls the
existing `LarkUniqueWriter.UniqueWriter_of_injective`, not a re-proof),
given `kvPageTableInj` and the trace-to-page link `hw`; and
`coverage_exactly_once` — every position below `4 * 16` is the slot of
exactly one store of the declared page list: `LarkCertificate.page_table_coverage`
cites `LarkIndirect.pageStore_covers`, the obligation that makes a paged KV
store safe. And `preserves_outside` — the store's writes touch nothing
outside the declared output region: `LarkCertificate.preserves_outside_paged`
cites `LarkIndirectPreserve.untouched_of_pageWrites` (the write-set half,
in the new `Lark.IndirectPreserve` bridge): given the trace-to-page link
`hw`, the trace leaves untouched every region that avoids the page list's
locations, and the declared output region is defined as exactly that set of
locations. All three are `proved_symbolic`: they hold for every page table
(the first two subject to the package-supplied injectivity hypothesis, and
they are cited theorems of the inlined bridges, not re-proved in this
certificate. The preservation obligation needs **no** injectivity premise:
an aliasing table only collides stores *within* the declared region — the
region is the image of the page list, so a write cannot leave it. The
memory-preservation consequence is the general `LarkPreserve.preserves_outside`
(inlined; proved for every launch), and the bridge's full form,
`LarkIndirectPreserve.preserves_outside_pageTable`, composes the two: a
launch whose final trace satisfies `hw` leaves every cell outside the
declared output region unchanged. Remaining open (`not_attempted`):
`bounds_in_allocation`, `race_freedom` and `value_matches_spec` **for the
paged store's own trace** — the certificate's trace is the zero-state
vehicle's trace, and those three obligations are about facts only the
store's own data-dependent trace carries: its write bounds depend on the
host invariant that keeps the table entries inside the pool, its race
freedom on the trace's page-table loads, and its value half has no
machine-level semantics — none of which the machine model can express (no
load constructor), so they await a machine-model extension or a Nat-level
bridge at the deployed scale. The Nat-level layout facts live in
`kernels/kvstore-paged-f16` (`WaveTheorem.Campaign.KvStorePaged`), and
`preserves_outside` there is itself open. The vehicle trace's six
obligations are recorded in `certificates/lark/report.json` for what they
are: a proof of the pinned demo shape, not of the page geometry.

| claim | status | certificate content |
|---|---|---|
| `unique_writer` [declared page geometry] | `proved_symbolic` | `LarkCertificate.indirect_unique_writer` — cites `LarkIndirect.UniqueWriter_of_pageTable`; premises `kvPageTableInj` (package) + `hw` (trace-to-page link) |
| `coverage_exactly_once` [block range `[0, 4*16)`] | `proved_symbolic` | `LarkCertificate.page_table_coverage` — cites `LarkIndirect.pageStore_covers`; premise `kvPageTableInj` (package) |
| `preserves_outside` [paged store writes vs the declared output region] | `proved_symbolic` | `LarkCertificate.preserves_outside_paged` — cites `LarkIndirectPreserve.untouched_of_pageWrites`; premise `hw` (trace-to-page link) only, no injectivity; the declared output region is the image of the declared page list under the declared addressing form |
| `bounds_in_allocation` [paged store writes] | `not_attempted` | open: no load constructor in the machine model (Nat-level counterpart: `kvstore-paged-f16`) |
| `race_freedom` [paged store trace] | `not_attempted` | open: the paged store's trace is not the vehicle trace; `hw` is a premise, not discharged |
| `value_matches_spec` [paged store] | `not_attempted` | open: no value semantics for the paged store |

The certificate is `certificates/lark/report.json` (`status: verified`),
with the generated Lean in `certificates/lark/Main.lean` and the
task/kernel/reference/translation it was generated from. Axiom audit
(`#print axioms` in `certificates/lark/lean-1.log`): `htrace_unit` and
`bounds_in_allocation` depend on no axioms; `coverage_exactly_once`,
`race_free`, `page_table_coverage` on `propext, Classical.choice,
Quot.sound`; `value_matches_spec`, `preserves_outside_unit`,
`indirect_unique_writer`, `preserves_outside_paged` on `propext,
Quot.sound` — the tree's allowed set, no new axiom.

## The artifact

No code object is captured: `contract.kernel.code_object_sha256` and
`targets[].artifact_sha256` are placeholders, as in the intake ledger. The
package proves the Lean model of the kernel text plus the declared page
geometry, not a compiled binary.

## Verify and admit

```sh
export PATH="$HOME/.elan/bin:$PATH"
LARK_LEAN="$HOME/.elan/bin/lean" tmp/venv-lark/bin/lark check \
  kernels/kvstore-paged-indirect/certificates/lark

python3 python/wavetheorem/cli.py intake admit kernels/kvstore-paged-indirect --strict \
  --out out/intake/kvstore-paged-indirect.json

python3 python/wavetheorem/challenge.py kvstore-paged-indirect
```

`lark check` re-renders from the digested inputs and re-runs Lean (pinned
4.19) against the recorded report. The challenge comparator
(`Challenge.lean`) restates all nine obligation theorems as unproved
axioms and requires the same `#check`-printed types; the sabotage cases
that keep this honest are in `tests/test_challenge.py`
(`LarkIndirectChallengeTest`).
