# Kernel package: kvstore-paged-f16

The address arithmetic of the deployed paged f16 KV store, extracted from
`@g_kv_offset` / `@g_kv_offset8` in the deployed program
`9bcdfe186111f89a68fa7e1a3755c7cdf0b08e0f4d1bbab1292a0c729d7672fb`
(`[project-home]/projects/inkling/tmp/reproduce/fullc2304/llm.fullc2304.loom`,
lines 10-62) plus the entry kernel `g_dsp_kv_store_paged` (lines 40379-40506).

| | |
|---|---|
| Contract | `contract.json` (schema `schemas/contract.schema.json`) |
| Proof | `spec.lean`, a byte copy of `WaveTheorem.Campaign.KvStorePaged` |
| Kernel source | `src/kernel.loom`, the byte-exact slice of the two line ranges |
| Code object | `certificates/kernel.gfx1201.hsaco`, `e3c86d3e9619c5622a489ae118f9afa4f9a4c6402aa42e5295f33a6046189fa7` (9,192 B), reproduced 2026-11-27 with `loom-compile 0.3.0` |
| Binding | `source-extraction` (`certificates/manifest.json`) |
| Reference | `reference.py` (independent CPU mirror) |

## What is claimed

`address_equivalence` (`kvSlot_eq_pageAddress`), `bounds_in_allocation`
(`kvSlot_lt`), and `byte_range_valid` (`kvBytes_lt`) for the `Nat` model of
the helper arithmetic, under the stated assumptions: the row's page map is
injective on `[0, blocks)`, every page ends at or before `pool`
(`table k * 16 + 16 <= pool`), and `position < blocks * 16` (the kernel's
`page < blocks` requirement).

`numerical_bitwise` in its **byte-level reading** (ADR-017),
`f16Store_bytes`: the f16 store row's 1024 two-byte element ranges tile the
2048-byte row exactly once and the store's element index
(`kh * 128 + lane + 32 * j`, `kh < 8, lane < 32, j < 4`) is the load's
element index, so the row's stored bytes are its loaded bytes, element type
opaque. The value-preservation reading (f16 value semantics) is not claimed.

The page-map assumption is **per row**. Distinct rows may share physical
pages through the prefix cache, fork, or checkpoint continuation; the host
block pool's refcounts protect that sharing, and cross-row aliasing is outside
this model. A global "the whole origins table is injective" reading would be
false.

Not claimed: the RMSnorm/RoPE/f16 store body, the stores, race freedom,
`preserves_outside`, `unique_writer`, the value-preservation reading of
`numerical_bitwise` (f16 value semantics; ADR-017 keeps the element type
opaque), any binary-level claim (the deterministic Loom importer does not
exist; docs/02 §3.2), i32 wraparound.

## The binding, and what it does not prove

Reader v0 cannot translate this kernel: no `func.def`/`func.call`, no
`kernel.subgroup.*`, no i64 storage, and a page-table entry is a
memory-indexed index, which the Reader's structural `Index` model does not
have. The package therefore uses `binding.kind = "source-extraction"`:

- `program_sha256` binds the program, and the contract's `source_revision`
  must equal it;
- `line_ranges = [[10, 62], [40379, 40506]]` plus `slice_sha256` bind the
  source file byte-for-byte; the program cannot be the kernel file itself;
- `proof` binds `spec.lean` to the canonical module, and intake refuses if the
  two files differ; every asserted claim names a theorem that must occur in
  that file;
- every non-null artifact hash has a hash-verified evidence entry (the code
  object is in `certificates/`).

The transcription from the slice into `kvSlot` / `kvBytes` is
**review-trusted**, not machine-checked by the Reader; that assumption is named
in the manifest. The gate is separate and fail-closed: bad hash, shifted
range, missing proof, a machine obligation outside the address/layout
allowlist, or an unbacked artifact hash all refuse.

## The corrected injectivity statement

The original WP-062 item 4 omitted `position < blocks * 16`; that form is
false and `kvBytes_inj_unbounded_refuted` in `spec.lean` is the machine-checked
counterexample. `kvBytes_inj` is the corrected statement.

## Admission status: ADMITTED (source-bound, strict)

```bash
python3 python/wavetheorem/cli.py intake admit kernels/kvstore-paged-f16 --strict \
  --out out/intake/kvstore-paged-f16.json
```

Exit 0, zero findings; `reader.outcome = "source-bound"` and
`binding.outcome = "source-bound"`, with `program_sha256`, `slice_sha256` and
the line ranges in the report. The `task.json` is an inert Reader draft and is
labelled as such; the Reader is not run. The ledger shows a separate
`binding = source-bound` column, so this is not confused with a
machine-checked `translated`.

## Program identity

`9bcdfe18...` is the 2026-11-26 composite (conv-chain fusions; this row once said
2026-11-27). The production program was `13762314...` at the time of writing (the
fp8kv package, 4 rows x 196,608; it contains T1; deployed 2026-11-27, superseded
2026-11-28 — current deployment: `docs/34-DEPLOYMENT-LEDGER.md`, live `9a074ca9…`).
`kernels/kvstore-paged-f16-live` binds that program; its
helper/entry slice and compiled object are byte-identical to this package's,
so the proof and artifact apply to both. The 1024-byte helper is absent from
the gfx12 package `10d92c99...`; it is present in both fp8kv programs. The
stored code object is not a claim that the artifact equals a deployed binary.

## Why not the Reader (history)

| attempt | refusal |
|---|---|
| verbatim (helpers first) | `loom-field: token 0: expected 'kernel.def', got 'func.def'` |
| kernel first, helpers after | `loom-op: unknown operation 'kernel.subgroup.id'` |
| i64 `origins` in task.json | `dtype: only named, contiguous float32/float16/int32/f8e4m3 buffers are supported` |
| i32 port of the helper, kernel first | `loom-op: unknown operation 'kernel.subgroup.id'` |

Reader v0's limits are structural: no functions, no subgroup ops, no i64, and
no memory-indexed index. Extending it is a verifier-lane project (ADR-014),
not a prerequisite for this package's digest-bound source claim.
