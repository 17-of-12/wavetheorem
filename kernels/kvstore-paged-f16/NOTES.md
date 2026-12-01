# WP-062 preflight and binding notes

Recorded for `docs/14` §6 (P1-P6). This is a `source-extraction` package, so
the Reader rules below are recorded, not closed; the binding kind is the
declared alternative.

## P1 - construct inventory

`python3 scripts/bindability-preflight.py kernels/kvstore-paged-f16/src/kernel.loom kernels/kvstore-paged-f16/task.json`
reports `reader.outcome = refused`, `loom-field: token 0: expected
'kernel.def', got 'func.def'` for the verbatim slice. With the kernel first
the refusal is `loom-op: unknown operation 'kernel.subgroup.id'`. The full
refusal history is in `README.md`. The package therefore declares
`binding.kind = source-extraction`; the Reader did not translate it.

## P2 - index provenance (recorded red flags)

The slice has, by line:

- two `func.def` helpers (`@g_kv_offset`, `@g_kv_offset8`) and no `func.call`
  in the extracted helper bodies (the entry inlines them);
- eight `index.cast` sites, including two from the loaded page-table entry
  (`view.load %map[%page] : i32` then `index.cast %bounded_physical : i32 to
  index`) - the memory-indexed index the Reader's structural model lacks;
- ten `buffer.view` sites, including `origins[%record_offset]` and
  `origins[%map_origin]` with computed offsets (the Reader requires offset 0);
- one `view<5xi64>` record, outside the Reader's dtype set;
- `kernel.subgroup.id` / `kernel.subgroup.lane.id` in the entry.

These are the P2 hard stops for the Reader path. They are not claimed to be
closed by the digest binding.

## P3 - geometry/profile

The draft `task.json` pins grid 1 / block 256 (256 threads) and a 4,096-cell
arena; the production arena at `pool = 256` and context 1M is far larger. The
`Nat` model is unbounded; the certificate, if one existed, would be for a
bounded instance, not the production geometry.

## P4 - hypothesis provenance

| Lean hypothesis | source |
|---|---|
| row map injective on `[0, blocks)` | host block-pool invariant: `acquire` never hands out an owned id, `retain` only increments; per-row map is a copy of an injective source (investigation 2026-11-27) |
| `table k * 16 + 16 <= pool` | host pool allocation / row capacity |
| `position < blocks * 16` | kernel `index.assume` on the page (`page < blocks`), helper lines 23-24 |
| `plane < planes` | launch argument / contract `planes = 2` |
| transcription of the slice into `kvSlot`/`kvBytes` | review-trusted, named in the manifest assumptions |

The position-free injectivity form is false; `kvBytes_inj_unbounded_refuted`
is the counterexample and `kvBytes_inj` carries the bound.

## P5 - patch/trust impact

None: no Reader change, no `tmp/lark` or `third_party/lark-patch` edit. The
binding gate lives in `python/wavetheorem/intake.py`.

## P6 - artifact identity

`certificates/kernel.gfx1201.hsaco` is stored and hashed
(`e3c86d3e...`, 9,192 B), reproduced with
`loom-compile 0.3.0 --root=@g_dsp_kv_store_paged --target=amdgpu:gfx1201
--format=amdgpu-hsaco`. It is compiled from `9bcdfe18...` (the fp8kv package),
not from the running gfx12 unit `10d92c99...`; both share the origins layout.
This is a source/layout claim, not a claim that the artifact equals any
deployed binary.

## Live program comparison (2026-11-27, read-only)

The running gfx12 unit's program is `10d92c99...`; the package binds the fp8kv
program `9bcdfe18...`. On [gpu-host]:

| check | result |
|---|---|
| `sed -n '10,35p'` of both programs | both `7c2886c0c092e98744cfd6e7580b78219a55c37d565e944bf5b69fc3dad0a1a9` - the 2048-byte `@g_kv_offset` is byte-identical |
| `grep -c g_kv_offset8` on the live program | `0` - the 1024-byte helper is absent |
| `sha256sum` of the whole programs | `9bcdfe18...` (fp8kv) vs `10d92c99...` (gfx12) |

So the 2048-byte arithmetic is the same on the live unit; the B=1024 claim is
fp8kv-only. This is a source comparison, not a binary claim.
