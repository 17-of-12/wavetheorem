# Kernel package: kvstore-paged-f16-live

The address arithmetic of the paged f16 KV store as it exists in the **live
production program** `13762314b8c0693dc5ee09068a180e6a808c9515a5972096dc2211fccfeaa3e6`
(5,872,118 B, mtime 2026-11-26 22:51), binding the byte-exact slice of
`@g_kv_offset`/`@g_kv_offset8` (lines 10-62) and `g_dsp_kv_store_paged`
(lines 40601-40728).

| | |
|---|---|
| Contract | `contract.json` |
| Proof | `spec.lean`, a byte copy of `WaveTheorem.Campaign.KvStorePaged` |
| Kernel source | `src/kernel.loom`, the byte-exact slice of the live program |
| Code object | `certificates/kernel.gfx1201.hsaco`, `e3c86d3e…` (9,192 B) |
| Binding | `source-extraction`, program `13762314…` |
| Reference | `reference.py` |

## Why this package exists

The earlier `kvstore-paged-f16` package binds `9bcdfe18…` (the 2026-11-27
composite). The live unit is now `loom-serve-gfx12.service`, whose `ExecStart`
uses `/opt/loom/deploy-fp8-4x192k-big.json` -> `/opt/loom/Inkling-2-Mini-fp8kv`,
and that package's program is `13762314…`. The helper and entry text are
**byte-identical** between `9bcdfe18…` and `13762314…`:

- helper lines 10-62: `71913e698c6ea278a84f0937fb5e5baba2f6a9e87e2a7c712963a3f675eaa5d9`
- entry lines 40601-40728: `ac0b75dfba3934c56f5171c4f1cc714e808e2bcb58b4b5e430a4a2a65f924ee2`
- combined slice: `122398d51ba8daa1ea58a61918b4d2bb05a49cded1bfbd12b6dfe4f4d8a2d9a1`
- compiled object from the live program: `e3c86d3e9619c5622a489ae118f9afa4f9a4c6402aa42e5295f33a6046189fa7`

So the `KvStorePaged` proof and the stored artifact apply to the live program
as well as to `9bcdfe18…`. This is still a source/layout claim, not a binary
claim; the transcription is review-trusted, and the Reader cannot translate
the kernel (no `func.def`, i64 records, page-table load as an index, subgroup
ops).

## What is claimed

`address_equivalence` (`kvSlot_eq_pageAddress`), `bounds_in_allocation`
(`kvSlot_lt`) and `byte_range_valid` (`kvBytes_lt`) for the `Nat` model under
the stated assumptions: the row's page map is injective on `[0, blocks)`,
`table k * 16 + 16 <= pool`, and `position < blocks * 16`. Distinct rows may
share physical pages through the prefix cache/fork/checkpoint; the host
refcount protects that sharing.

`numerical_bitwise` in its **byte-level reading** (ADR-017),
`f16Store_bytes`: the f16 store row's 1024 two-byte element ranges tile the
2048-byte row exactly once and the store's element index is the load's
element index, element type opaque (the slice is byte-identical, so the proof
transfers unchanged). The value-preservation reading (f16 value semantics) is
not claimed.

Not claimed: the FP RMSnorm/RoPE/f16 store body, the stores, race freedom, any
binary-level claim, i32 wraparound.

## The live program is not the hash in every document

As of 2026-11-27 the live program is `13762314…`. `AGENTS.md` still names
`9bcdfe18…`, and `docs/20` names `8d6a44e7…` as production; both are stale
relative to the unit. The live program contains `g_ink_attn_combine_l1`
(194 references), so the T1 tiled combine **is in production** even though
`docs/15` still says "not deployed yet". This package records the live hash;
the older package remains the `9bcdfe18…` binding.

## Admit

```sh
python3 python/wavetheorem/cli.py intake admit kernels/kvstore-paged-f16-live --strict \
  --out out/intake/kvstore-paged-f16-live.json
```

Exit 0, zero findings; `binding.outcome = source-bound`, `reader.outcome =
source-bound`.
