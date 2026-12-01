# Applying the Loom input language to the pinned LARK verifier

`lark-loom-v0.patch` adds a Loom IR front end to `harsh-nod/lark` at the pinned
commit in `BASE_COMMIT`. It is a patch against a pristine checkout, not a fork:
we do not own upstream's tree, and re-syncing upstream means re-basing this patch,
not merging a branch.

## Recipe (verified end to end on 2026-11-24)

```sh
BASE=$(cat third_party/lark-patch/BASE_COMMIT)          # 0911ad6ec09aea6bc9dd37ae4526165a531e62c1
git clone https://github.com/harsh-nod/lark lark
cd lark
git reset --hard "$BASE"
git apply /path/to/lark-loom-v0.patch

export PATH="$HOME/.elan/bin:$PATH"
export LARK_LEAN="$HOME/.elan/bin/lean"
PYTHONPATH=. pytest tests/test_loom.py -q        # 16 passed
PYTHONPATH=. pytest tests/test_lark.py -q        # 22 passed (upstream, unchanged)

lark verify examples/loom_zero_state/kernel.loom \
  --reference examples/loom_zero_state/reference.py \
  --task      examples/loom_zero_state/task.json \
  --output    /tmp/out --lean "$LARK_LEAN"       # VERIFIED
lark check /tmp/out                              # rechecks source binding, model, proofs, axioms
```

Two Lean toolchains coexist and elan dispatches per directory: upstream pins
`leanprover/lean4:v4.19.0`, this project pins `v4.36.0`. Never run `lean` from an
ambient PATH against a certificate directory — let elan resolve it from the
directory's own `lean-toolchain`.

## What the patch contains

40 files, 11,313 lines (counts from the committed patch; regenerate and re-check, do not trust prose):

| Path | What it is |
|---|---|
| `lark_kernels/loom.py` | the Reader: fail-closed Loom text IR → `ir.py` statements (the file is larger than the original front end; read the dispatch tables, not a line count) |
| `lark_kernels/ir.py`, `frontend.py`, `certificate.py` | `language: "loom"` dispatch, `warp := 32`, `kernel.loom` filename |
| `tests/test_loom.py` | the Loom tests: one positive certificate plus the named refusals/guards (count in the pinned tree, not here) |
| `tests/fixtures/loom/` | real kernels extracted from a shipped program, one `kernel.def` each |
| `examples/loom_zero_state/` | the one example that certifies end to end |
| `lean/Lark/*.lean` | thirteen new modules: InOutModel, InOutModelScalar, IndexEval, IndexInj, Indirect, IndirectPreserve, Preserve, RaceFree, SwaSpanPartition, UniqueWriter, ZeroState, ZeroStatePreserve, ZeroStateValue |

Fixtures resolve relative to `tests/` and are overridable with
`LARK_LOOM_FIXTURES`; fixture-dependent tests skip (not fail) when the directory
is absent. No existing upstream `lean/` file is edited: the modules above
are new files, and `machine.py`, `spec.py`, `certificate.py` and four
`native_*.py` files get minimal edits for mutable seeding. The patch is a
verifier extension as well as a front end; review the new Lean modules as part
of it. The earlier claim that the patch adds no Lean is no longer true.

## Two hazards this patch has already hit

1. **Regenerating it can silently drop the Reader.** `git diff <base>` in a tree
   whose new files are untracked produces a patch containing only tracked edits.
   That happened once: the committed artifact was 62 lines of plumbing with no
   `loom.py` in it, and it looked fine until someone applied it. Generate from
   committed state (`git diff "$BASE" HEAD`) and run
   `scripts/cpu-only-check.sh`, which now asserts the Reader, the refusal codes,
   the tests, the fixtures and the example are all present in the patch.
2. **Extraction from a shipped program is a source transformation.** A fixture cut
   from a larger `llm.loom` is only meaningful if it is bound to the source: keep
   the line range and the digest of the extracted range alongside the fixture, or
   a certificate over the fixture says nothing about the shipped binary.

## Submitting it upstream

Reasonable as a front end, but the patch is no longer "no new Lean": it adds
thirteen Lean modules and edits the certificate path. Submit the front end and the
new modules as separate series, or expect upstream to review the Lean as part
of the same change. Expect upstream to ask for (a) their own fixture instead
of ours, (b) a test for a malformed `kernel.def`, and (c) a statement of the
subset's limits — which is exactly what `docs/09-LOOM-READER-SPEC.md` is.
