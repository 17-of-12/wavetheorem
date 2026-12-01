# WP-066 live production binding — preflight notes

## P1 — construct inventory

The live slice is helpers `@g_kv_offset`/`@g_kv_offset8` (lines 10-62) plus
`g_dsp_kv_store_paged` (lines 40601-40728). The Reader refuses the verbatim
slice (`func.def` at token 0; `kernel.subgroup.id` when the kernel is first).
The package declares `source-extraction`; the Reader is not run.

## P2 — index provenance

The same red flags as WP-062: 8 `index.cast`, 10 `buffer.view`, an i64 record,
and subgroup ids. They are recorded, not closed; the binding kind is the
declared alternative.

## P3 — geometry/profile

Draft `task.json` pins grid 1/block 256/4,096 cells; production is 4 rows x
196,608 context, far outside the Reader profile. The `Nat` proof is unbounded.

## P4 — hypothesis provenance

| hypothesis | source |
|---|---|
| row map injective on `[0, blocks)` | host block-pool invariant (`acquire` only unowned, `retain` only increments); per-row map is a copy of an injective source |
| `table k * 16 + 16 <= pool` | host allocation/row capacity |
| `position < blocks * 16` | kernel `index.assume` on the page |
| `plane < planes` | launch argument (`planes = 2`) |
| transcription of the slice into `kvSlot`/`kvBytes` | review-trusted, named in the manifest |

## P5 — patch/trust impact

None: no Reader or patch change. The gate is `python/wavetheorem/intake.py`.

## P6 — artifact identity

`certificates/kernel.gfx1201.hsaco` (`e3c86d3e…`, 9,192 B) was compiled from
the live program with `loom-compile 0.3.0 --root=@g_dsp_kv_store_paged
--target=amdgpu:gfx1201 --format=amdgpu-hsaco`. It is the same object as the
`9bcdfe18…` package's, because the helper/entry slice is byte-identical.

## Live evidence (2026-11-27)

- live unit: `loom-serve-gfx12.service`, `ExecStart --model=/opt/loom/deploy-fp8-4x192k-big.json`
- model path: `/opt/loom/Inkling-2-Mini-fp8kv/model.json`
- program: `13762314b8c0693dc5ee09068a180e6a808c9515a5972096dc2211fccfeaa3e6`, 5,872,118 B, mtime 2026-11-26 22:51
- helper 10-62: `71913e69…` (identical to `9bcdfe18…`)
- entry 40601-40728: `ac0b75df…` (identical to `9bcdfe18…`)
- combined slice: `122398d5…` (identical)
- compiled object: `e3c86d3e…` (identical)
- `g_ink_attn_combine_l1`: 194 references in the live program (T1 is deployed)
- docs drift: `AGENTS.md` says `9bcdfe18…`; `docs/20` says `8d6a44e7…`; the unit serves `13762314…`
