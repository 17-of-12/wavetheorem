import Lean
import WaveTheorem.Core.Expr
import WaveTheorem.Core.Layout
import WaveTheorem.Core.Address
import WaveTheorem.Rules.Pure
import WaveTheorem.Certificates.Replay
import WaveTheorem.AMD.Occupancy
import WaveTheorem.Campaign.KvConfig
import WaveTheorem.Campaign.KvGroup
import WaveTheorem.Campaign.KvQuantError
import WaveTheorem.Campaign.KvPage
import WaveTheorem.Campaign.KvScale
import WaveTheorem.Campaign.KvHeadRow
import WaveTheorem.Campaign.KvBias
import WaveTheorem.Campaign.F16Decode
import WaveTheorem.Campaign.KvRound
import WaveTheorem.Campaign.KvRoundBias
import WaveTheorem.Campaign.Q8Quant
import WaveTheorem.Campaign.KvFp8Row
import WaveTheorem.Campaign.SplitCombine
import WaveTheorem.Campaign.StrataR9700
import WaveTheorem.Core.Tail
import WaveTheorem.Campaign.KvBlockRow
import WaveTheorem.Campaign.KvStorePaged
import WaveTheorem.Campaign.SpanGuard

/-!
# WaveTheorem.Checks.AxiomAudit

A structural audit of the trusted library, run as part of `lake build`.

Motivation (handoff §6.2): `#print axioms` is a diagnostic, not a policy. Grepping
user text for `sorry` catches nothing that matters. This file walks every
declaration in the trusted list, collects its transitive axiom dependencies with
Lean's own `collectAxioms`, and *fails the build* if anything outside the allowed
foundational set appears.

The allowed set is `propext`, `Classical.choice`, `Quot.sound` — the axioms every
Lean 4 mathlib-free development already depends on. Measured behaviour of the
pinned toolchain (see `docs/02-TRUST.md`):

* `omega` proofs depend on `propext`, `Quot.sound`.
* `bv_decide` (via `Std.Tactic.BVDecide`) depends on `propext`,
  `Classical.choice`, `Quot.sound` — it does **not** introduce a native axiom.
* `decide` introduces no axioms at all.
* `native_decide` introduces a per-theorem axiom named
  `<theorem>._native.native_decide.ax_<n>_<n>`, which is rejected here.

That last line is the whole point: the audit does not ask whether a tactic *looks*
trustworthy, it inspects what the kernel actually recorded.
-/

namespace WaveTheorem.Audit

open Lean Elab Command

/-- Axioms a kernel-checked theorem in this project may depend on. -/
def allowedAxioms : List Name := [``propext, ``Classical.choice, ``Quot.sound]

/-- Result of inspecting one declaration. -/
structure Verdict where
  decl : Name
  axioms : Array Name
  /-- Axioms outside `allowedAxioms`. -/
  offending : Array Name
  deriving Inhabited

def auditName (n : Name) : CoreM Verdict := do
  unless (← getEnv).contains n do
    throwError "audit target does not exist: {n}"
  let axs ← Lean.collectAxioms n
  return { decl := n, axioms := axs, offending := axs.filter (fun a => !allowedAxioms.contains a) }

/-- Describe an offending axiom in the vocabulary the policy uses. -/
def describe (n : Name) : String :=
  let s := n.toString
  if n == ``sorryAx then "SORRY (declaration is incomplete)"
  else if s.contains "native_decide" then "NATIVE_DECISION (expands trust to the Lean compiler/runtime)"
  else if s.contains "ofReduceBool" then "NATIVE_DECISION (ofReduceBool)"
  else "FOREIGN (not in the allowed foundational set)"

/-- The declarations the trusted library is expected to expose, with the
obligation each one carries. Keep this list in step with the modules: a theorem
that is trusted but unlisted is not audited. -/
def auditedDecls : List (Name × String) :=
  [ (``WaveTheorem.Layout.tileIndex_lt_of_full, "bounds: lane in full tile is in range")
  , (``WaveTheorem.Campaign.length_le_sum_of_one_le, "guard: n positive counts sum to at least n")
  , (``WaveTheorem.Campaign.span_guard_sound, "guard: t == spans implies one token per span when no span is empty")
  , (``WaveTheorem.Campaign.span_guard_unsound, "guard: the t == spans proxy is unsound with an empty span")
  , (``WaveTheorem.Layout.tileIndex_inj, "layout: distinct lanes, distinct outputs")
  , (``WaveTheorem.Layout.tileIndex_tile_disjoint, "layout: distinct tiles, disjoint ranges")
  , (``WaveTheorem.Layout.tileIndex_owner_inj, "layout: owner is unique")
  , (``WaveTheorem.Layout.cover_exactly_once, "coverage: exact-once ownership over a full grid")
  , (``WaveTheorem.Address.toNat_ofNat_lt, "address: ofNat round-trip below modulus")
  , (``WaveTheorem.Address.addr_no_wrap, "address: machine add == Nat add under no-wrap")
  , (``WaveTheorem.Address.accessInBounds.start_lt, "bounds: access start below allocation end")
  , (``WaveTheorem.addZero?_sound, "rule: x + 0")
  , (``WaveTheorem.mulOne?_sound, "rule: x * 1")
  , (``WaveTheorem.andSelf?_sound, "rule: x &&& x")
  , (``WaveTheorem.mulPow2?_sound, "rule: x * 2^k")
  , (``WaveTheorem.shlShl?_sound, "rule: shift folding")
  , (``WaveTheorem.addAssoc?_sound, "rule: add reassociation")
  , (``WaveTheorem.applyAt_sound, "replay: single rewrite preserves denotation")
  , (``WaveTheorem.replayAt_sound, "replay: one certificate step")
  , (``WaveTheorem.replay_sound, "replay: full certificate")
  , (``WaveTheorem.replay_matches_sound, "replay: result equals the built candidate")
  , (``WaveTheorem.AMD.alignUp_ge, "alignment: rounding up never loses bytes")
  , (``WaveTheorem.AMD.Device.wavesPerCu_le_slots, "occupancy: residency bounded by wave slots")
  , (``WaveTheorem.AMD.Device.wavesPerCuWithVgpr_le, "occupancy: the VGPR limit can only lower residency")
  , (``WaveTheorem.AMD.Device.wavesPerCu_eq_zero_of_lds_over_budget, "occupancy: LDS over-budget means zero residency")
  , (``WaveTheorem.Campaign.rows_disjoint, "layout: rows inside a tile do not overlap")
  , (``WaveTheorem.Campaign.access_cover_exactly_once, "layout: every access slot has exactly one owner")
  , (``WaveTheorem.Campaign.covered_elems, "layout: a row's accesses cover it exactly")
  , (``WaveTheorem.Campaign.last_row_in_bounds, "bounds: the last row ends inside the allocation")
  , (``WaveTheorem.AMD.r9700_waveCapacity, "device: the R9700 record's wave capacity arithmetic")
  , (``WaveTheorem.Campaign.GroupedRow.groupCount_mul_ge, "KV layout: group count covers the row")
  , (``WaveTheorem.Campaign.GroupedRow.nibbleBytes_mul_two_ge, "KV layout: nibble bytes cover the row")
  , (``WaveTheorem.Campaign.GroupedRow.groupOf_groupOffset_inj, "KV layout: (group, offset) identifies an element")
  , (``WaveTheorem.Campaign.GroupedRow.byteOf_halfOf_inj, "KV layout: (byte, nibble) identifies an element")
  , (``WaveTheorem.Campaign.GroupedRow.groupOf_lt_groupCount, "KV layout: every element has a real group")
  , (``WaveTheorem.Campaign.GroupedRow.groupOffset_lt, "KV layout: group offset is inside the group")
  , (``WaveTheorem.Campaign.GroupedRow.byteOf_lt_nibbleBytes, "KV layout: every element has a real byte")
  , (``WaveTheorem.Campaign.GroupedRow.scaleOffset_lt_recordBytes, "KV bounds: a selected scale stays inside the record")
  , (``WaveTheorem.Campaign.GroupedRow.rdna4Record_groups, "KV record: 128 elements are four groups of 32")
  , (``WaveTheorem.Campaign.GroupedRow.rdna4Record_bytes, "KV record: the 4-bit record is 72 bytes")
  , (``WaveTheorem.Campaign.GroupedRow.rdna4Record_last_scale_fits, "KV record: the last scale ends at byte 72")
  , (``WaveTheorem.Campaign.Int8Row.scales_disjoint, "KV layout: K and V scales do not overlap")
  , (``WaveTheorem.Campaign.Int8Row.rowBytes_eq, "KV layout: the scales end at the row size")
  , (``WaveTheorem.Campaign.Int8Row.inklingRow_bytes, "KV row: an int8 Inkling head row is 260 bytes")
  , (``WaveTheorem.Campaign.Int8Row.inklingRow_k_scale, "KV row: the K scale starts at 256")
  , (``WaveTheorem.Campaign.Int8Row.inklingRow_v_scale, "KV row: the V scale starts at 258")
  , (``WaveTheorem.Campaign.two_mul_div_two_le, "KV quant: floor division by 2 never exceeds the value")
  , (``WaveTheorem.Campaign.quantize_rounds, "KV quant: the rounded code brackets the input")
  , (``WaveTheorem.Campaign.quantize_dequantize_error, "KV quant: round trip is within half a scale")
  , (``WaveTheorem.Campaign.clamp_bounds, "KV quant: a clamped code is inside the format range")
  , (``WaveTheorem.Campaign.clamp_int8_range, "KV quant: int8 codes span [-127,127]")
  , (``WaveTheorem.Campaign.clamp_nibble_range, "KV quant: 4-bit codes span [0,15]")
  , (``WaveTheorem.Campaign.clamp_can_break_lower_bound, "KV quant: clamping breaks the half-scale bound")
  , (``WaveTheorem.Campaign.pageLocal_lt, "KV page: the in-page offset is below the page size")
  , (``WaveTheorem.Campaign.pageIndex_pageOrigin, "KV page: a page origin maps back to its block")
  , (``WaveTheorem.Campaign.pageLocal_pageOrigin, "KV page: a page origin maps back to its offset")
  , (``WaveTheorem.Campaign.pageOrigin_pageIndex, "KV page: block and offset recombine into the origin")
  , (``WaveTheorem.Campaign.pageAddress_inj, "KV page: an injective block table cannot alias two positions")
  , (``WaveTheorem.Campaign.isLast_iff, "KV page: the last block is the final one")
  , (``WaveTheorem.Campaign.add_fixed_cancel, "KV page: the fixed offset cancels in an address equality")
  , (``WaveTheorem.Campaign.commonScale_pos, "KV scale: the common-denominator scale is positive")
  , (``WaveTheorem.Campaign.roundsTo_quantize, "KV scale: the dyadic round trip is within half a scale")
  , (``WaveTheorem.Campaign.rowOffset_inj, "KV head row: distinct token/head pairs have distinct rows")
  , (``WaveTheorem.Campaign.rowOffset_lt, "KV head row: a row ends inside the token/head tensor")
  , (``WaveTheorem.Campaign.scaleAddr_disjoint, "KV head row: the K and V scales do not overlap")
  , (``WaveTheorem.Campaign.scaleAddr_lt, "KV head row: the V scale ends inside the tensor")
  , (``WaveTheorem.Campaign.quantize_eq_scaled, "KV scale: the integer formula is the rational floor for odd scales")
  , (``WaveTheorem.Campaign.clamp_shift, "KV bias: clamping commutes with the +8 zero point")
  , (``WaveTheorem.Campaign.quantize4_eq_signed, "KV bias: the biased code is the signed clamp plus 8")
  , (``WaveTheorem.Campaign.clamp_of_in_range, "KV bias: an in-range code is unchanged by the clamp")
  , (``WaveTheorem.Campaign.quantize4_eq, "KV bias: in range, the biased code is the unbiased code plus 8")
  , (``WaveTheorem.Campaign.quantize4_dequant4_error, "KV bias: the biased round trip is within half a scale in range")
  , (``WaveTheorem.Campaign.bias_is_necessary, "KV bias: outside the range the clamp breaks the bound")
  , (``WaveTheorem.Campaign.f16Decode_den_pos, "KV f16: a decoded denominator is positive")
  , (``WaveTheorem.Campaign.f16Decode_den_pow2, "KV f16: a decoded denominator is a power of two, at most 2^24")
  , (``WaveTheorem.Campaign.f16Decode_zero, "KV f16: 0x0000 decodes to 0/1")
  , (``WaveTheorem.Campaign.f16Decode_one, "KV f16: 0x3C00 decodes to 1/1")
  , (``WaveTheorem.Campaign.f16Decode_neg_one, "KV f16: 0xBC00 decodes to -1/1")
  , (``WaveTheorem.Campaign.f16Decode_two, "KV f16: 0x4000 decodes to 2/1")
  , (``WaveTheorem.Campaign.f16Decode_subnormal_one, "KV f16: 0x0001 decodes to 1/2^24")
  , (``WaveTheorem.Campaign.f16Decode_max, "KV f16: 0x7BFF decodes to 65504/1")
  , (``WaveTheorem.Campaign.f16Decode_none, "KV f16: 0x7C00 is Inf/NaN")
  , (``WaveTheorem.Campaign.f16Decode_subnormal, "KV f16: a subnormal denominator is a power of two at most 2^24")
  , (``WaveTheorem.Campaign.f16Decode_subnormal_counterexample, "KV f16: 0x0002 reduces to 1/2^23, so a blanket 2^24 claim is false")
  , (``WaveTheorem.Campaign.f16ToDyadic_one, "KV f16: the Dyadic wrapper preserves 1.0")
  , (``WaveTheorem.Campaign.ediv_double, "KV round: the doubled-division identity for all integer scales")
  , (``WaveTheorem.Campaign.quantizeHalfAway_of_nonneg, "KV round: half-away equals floor-half-up on nonnegative values")
  , (``WaveTheorem.Campaign.quantizeHalfAway_of_neg, "KV round: half-away is the negated round of the magnitude")
  , (``WaveTheorem.Campaign.quantizeHalfAway_error, "KV round: half-away keeps the half-scale bound")
  , (``WaveTheorem.Campaign.tie_differs, "KV round: the two tie rules differ at x=-1, s=2")
  , (``WaveTheorem.Campaign.tie_differs_general, "KV round: every negative half-tie differs by one code")
  , (``WaveTheorem.Campaign.iabs_le, "KV round/bias: a two-sided error bound gives the iabs bound")
  , (``WaveTheorem.Campaign.quantize4R_mem, "KV round/bias: the roundf+bias code is a nibble in [0,15]")
  , (``WaveTheorem.Campaign.halfAway_range_of_band, "KV round/bias: the half-away unclamped band gives -8 <= round <= 7")
  , (``WaveTheorem.Campaign.quantize4R_eq_of_inRange, "KV round/bias: in the strict band the clamp is a no-op")
  , (``WaveTheorem.Campaign.quantize4R_error_of_inRange, "KV round/bias: the roundf round trip is within half a scale in the strict band")
  , (``WaveTheorem.Campaign.quantize4R_tie_witness, "KV round/bias: the kernel stores 7 at (-1,2), not the floor model's 8")
  , (``WaveTheorem.Campaign.ediv_mul_of_emod_zero, "KV round/bias: exact division multiplies back")
  , (``WaveTheorem.Campaign.halfTie_num, "KV round/bias: the negative half-tie numerator identity")
  , (``WaveTheorem.Campaign.ediv_sub_self_of_ne, "KV round/bias: a nonzero remainder drops the quotient by one")
  , (``WaveTheorem.Campaign.neg_tie_of_emod_zero, "KV round/bias: the negative half-tie condition is exact")
  , (``WaveTheorem.Campaign.halfAway_eq_quantize_of_not_neg_tie, "KV round/bias: half-away equals floor-half-up away from negative ties")
  , (``WaveTheorem.Campaign.quantize4R_eq_of_not_neg_tie, "KV round/bias: the two biased quantisers agree away from negative half-ties")
  , (``WaveTheorem.Campaign.quantizeQ8_zero, "Q8 quant: an all-zero group codes every value to zero")
  , (``WaveTheorem.Campaign.quantizeQ8_of_ne, "Q8 quant: the non-zero branch is the half-away rule at scale amax")
  , (``WaveTheorem.Campaign.quantizeHalfAway_range, "Q8 quant: a magnitude bound on the half-away code")
  , (``WaveTheorem.Campaign.quantizeQ8_mem, "Q8 quant: the code fits the i8 store range [-127,127]")
  , (``WaveTheorem.Campaign.quantizeQ8_error_two_sided, "Q8 quant: the two-sided half-scale error bound")
  , (``WaveTheorem.Campaign.quantizeQ8_error, "Q8 quant: the absolute half-scale error bound")
  , (``WaveTheorem.Campaign.quantizeQ8_fixtures, "Q8 quant: the concrete codes including the 63.5 half tie")
  , (``WaveTheorem.Campaign.quantizeQ8_neg_tie, "Q8 quant: the negative half tie differs from the floor rule")
  , (``WaveTheorem.Campaign.quantizeQ8_dequant_error, "Q8 quant: the cleared-denominator reconstruction bound")
  , (``WaveTheorem.Campaign.le_iabs, "Q8 quant: the two one-sided absolute-value bounds")
  , (``WaveTheorem.Campaign.KvConfig.efficiencyScore_eq_zero_of_not_rowsFit, "KV config: an illegal config scores zero")
  , (``WaveTheorem.Campaign.KvConfig.efficiencyScore_eq_of_rowsFit, "KV config: a legal config keeps its score")
  , (``WaveTheorem.Campaign.quantize4_eq_iff, "KV bias: the exact no-clamp band in doubled integers")
  , (``WaveTheorem.Campaign.blockOffset_inj, "KV block row: distinct (block, head, position) triples do not alias")
  , (``WaveTheorem.Campaign.blockOffset_lt, "KV block row: a row ends inside the block/head/position tensor")
  , (``WaveTheorem.Campaign.scaleAddrBlock_disjoint, "KV block row: the K and V scales do not overlap")
  , (``WaveTheorem.Campaign.scaleAddrBlock_lt, "KV block row: the V scale ends inside the tensor")
  , (``WaveTheorem.Campaign.flat_mismatch, "KV block row: the flat token-major model is wrong when block_size > 1")
  , (``WaveTheorem.Campaign.kvSlot_eq_pageAddress, "KV store paged: the slot is the page address with stride 16")
  , (``WaveTheorem.Campaign.kvSlot_lt, "KV store paged: an in-range position stays in the pool")
  , (``WaveTheorem.Campaign.kvSlot_inj, "KV store paged: an injective table makes the slot determine the position")
  , (``WaveTheorem.Campaign.kvBytes_inj_unbounded_refuted, "KV store paged: the position-free injectivity statement is false")
  , (``WaveTheorem.Campaign.kvBytes_inj, "KV store paged: a byte offset determines plane and position in range")
  , (``WaveTheorem.Campaign.kvBytes_plane_succ, "KV store paged: the next plane adds exactly one plane stride")
  , (``WaveTheorem.Campaign.kvBytes_lt, "KV store paged: a plane's bytes stay inside the plane count")
  , (``WaveTheorem.Campaign.kvBytes_fixture_g_kv_offset, "KV store paged: the 2048-byte fixture matches g_kv_offset")
  , (``WaveTheorem.Campaign.kvBytes_fixture_g_kv_offset8, "KV store paged: the 1024-byte fixture matches g_kv_offset8")
  , (``WaveTheorem.Campaign.f16StoreElem_eq_tileIndex, "KV f16 store row: the element map is the nested tile index")
  , (``WaveTheorem.Campaign.f16Store_cover, "KV f16 store row: the element addressing covers the row exactly once")
  , (``WaveTheorem.Campaign.f16Store_bytes, "KV f16 store row: the store's bytes are exactly the row's bytes")
  , (``WaveTheorem.Campaign.stride_agreement_necessary, "KV stride agreement: coherence over a nondegenerate region forces equal reader/writer strides")
  , (``WaveTheorem.Campaign.stride_split_incoherent, "KV stride agreement: unequal strides are incompatible with coherence")
  , (``WaveTheorem.Campaign.stride_agreement_consistent, "KV stride agreement: equal strides are coherent")
  , (``WaveTheorem.Campaign.kvDeployedRegion_nondegenerate, "KV stride agreement: the deployed region (16 planes, pool 4,194,304) is nondegenerate")
  , (``WaveTheorem.Campaign.deployed_stride_pair_consistent, "KV stride agreement: the deployed (1024, 1024) pair is consistent at the deployed region")
  , (``WaveTheorem.Campaign.f16_arena_split_refuted, "KV stride agreement: the 2026-12-06 f16 arena (1024, 2048) split is unsatisfiable as a coherent layout")
  , (``WaveTheorem.Campaign.kvPairRegion_nondegenerate, "KV stride agreement: the fp4 pair region (8 planes, pool 4,194,304, 1,104 B records) is nondegenerate")
  , (``WaveTheorem.Campaign.fp4_pair_stride_consistent, "KV stride agreement: the fp4 pair (1104, 1104) is consistent at the fp4 pair region")
  , (``WaveTheorem.Campaign.kvBytes_coherence_forces_agreement, "KV stride agreement: coherence in the kvBytes form forces equal strides, for every page table")
  , (``WaveTheorem.Campaign.kvBytes_f16_split_refuted, "KV stride agreement: the (1024, 2048) split is refuted in the kvBytes form, for every page table")
  , (``WaveTheorem.Campaign.fp8Elem_eq_tileIndex, "FP8 KV row: the 8x32x4 element map is the nested tile index")
  , (``WaveTheorem.Campaign.fp8Elem_lt, "FP8 KV row: an element stays inside the 1024-byte row")
  , (``WaveTheorem.Campaign.fp8Elem_inj, "FP8 KV row: equal element offsets determine the (head,lane,channel) triple")
  , (``WaveTheorem.Campaign.fp8Row_cover, "FP8 KV row: every one of the 1024 bytes is owned exactly once")
  , (``WaveTheorem.Campaign.kPlane_inj, "FP8 KV row: K planes are injective in the fslot")
  , (``WaveTheorem.Campaign.vPlane_inj, "FP8 KV row: V planes are injective in the fslot")
  , (``WaveTheorem.Campaign.kPlane_ne_vPlane, "FP8 KV row: no K plane is a V plane")
  , (``WaveTheorem.Campaign.planes_cover, "FP8 KV row: the 16 planes are exactly the K/V pairs for fslot < 8")
  , (``WaveTheorem.Campaign.kPlane_vPlane_disjoint, "FP8 KV row: a K row ends before its V row starts")
  , (``WaveTheorem.Campaign.fp8ElemAddr_lt, "FP8 KV row: the element address stays inside 16 planes")
  , (``WaveTheorem.Campaign.fp8PageAdvance, "FP8 KV row: an in-page advance adds j rows")
  , (``WaveTheorem.Campaign.fp8PageAdvance_refuted, "FP8 KV row: the in-page advance fails across a page boundary")
  , (``WaveTheorem.Campaign.fp8ElemAddr_fixture, "FP8 KV row: the concrete 37*1024+414 address")
  , (``WaveTheorem.Campaign.fp8RowBytes_fixture, "FP8 KV row: 1024 = 8*32*4")
  , (``WaveTheorem.Layout.tailTiles_cover, "masked tail: the ceiling tile count covers n")
  , (``WaveTheorem.Layout.cover_exactly_once_masked, "masked tail: every i<n has exactly one owner under the mask")
  , (``WaveTheorem.Layout.tail_active_iff, "masked tail: the last tile is active exactly below n%width")
  , (``WaveTheorem.Layout.unmasked_tail_out_of_bounds, "masked tail: removing the mask writes at or past n")
  , (``WaveTheorem.Layout.unmasked_witness_5_4, "masked tail: the 5/4 unmasked witness")
  , (``WaveTheorem.Layout.q8_grid_witness, "masked tail: the q8 72/32 grid witness")
  , (``WaveTheorem.equiv_sub_left, "replay spine: sub congruence on the left")
  , (``WaveTheorem.equiv_sub_right, "replay spine: sub congruence on the right")
  , (``WaveTheorem.equiv_and_left, "replay spine: and congruence on the left")
  , (``WaveTheorem.equiv_and_right, "replay spine: and congruence on the right")
  , (``WaveTheorem.equiv_or_left, "replay spine: or congruence on the left")
  , (``WaveTheorem.equiv_or_right, "replay spine: or congruence on the right")
  , (``WaveTheorem.equiv_shr, "replay spine: shr congruence on the left")
  , (``WaveTheorem.replayAt_resolves, "replay closure: one step resolves in the registry at the pinned version")
  , (``WaveTheorem.replay_resolves, "replay closure: every successful step resolves in the registry")
  , (``WaveTheorem.trustErrorFor_none, "replay closure: a resolved step has no trust error")
  , (``WaveTheorem.trustErrors_nil, "replay closure: a successful replay has no trust errors")
  , (``WaveTheorem.replay_trusts_registry, "replay closure: successful replay trusts only the registry")
  , (``WaveTheorem.Campaign.splitS_eq_combineS, "split/combine: extracted C=256 formula")
  , (``WaveTheorem.Campaign.splitWin1_eq_combineWin1, "split/combine: extracted C=256 formula")
  , (``WaveTheorem.Campaign.splitWinLow_below, "split/combine: extracted C=256 formula")
  , (``WaveTheorem.Campaign.splitWinLow_above, "split/combine: extracted C=256 formula")
  , (``WaveTheorem.Campaign.splitWinLow_off, "split/combine: extracted C=256 formula")
  , (``WaveTheorem.Campaign.splitSEff_pos, "split/combine: s_eff and chunk bounds")
  , (``WaveTheorem.Campaign.splitSEff_le_C, "split/combine: s_eff and chunk bounds")
  , (``WaveTheorem.Campaign.splitChunk_mul_ge, "split/combine: s_eff and chunk bounds")
  , (``WaveTheorem.Campaign.splitPartition, "split/combine: the C=256 split partition is exact-once and contiguous")
  , (``WaveTheorem.Campaign.splitOwns_unique, "split/combine: the C=256 split partition is exact-once and contiguous")
  , (``WaveTheorem.Campaign.splitEnd_eq_splitStart_succ, "split/combine: the C=256 split partition is exact-once and contiguous")
  , (``WaveTheorem.Campaign.splitOwns_disjoint, "split/combine: the C=256 split partition is exact-once and contiguous")
  , (``WaveTheorem.Campaign.splitSEff_eq_sNeed_of_le_2048, "split/combine: s_eff and chunk bounds")
  , (``WaveTheorem.Campaign.splitSEff_eq_C_of_ge_2049, "split/combine: s_eff and chunk bounds")
  , (``WaveTheorem.Campaign.splitSEff_2048, "split/combine: s_eff and chunk bounds")
  , (``WaveTheorem.Campaign.splitSEff_2049, "split/combine: s_eff and chunk bounds")
  , (``WaveTheorem.Campaign.splitChunk_le_8_of_n_le_2048, "split/combine: s_eff and chunk bounds")
  , (``WaveTheorem.Campaign.splitChunk_at_2048, "split/combine: s_eff and chunk bounds")
  , (``WaveTheorem.Campaign.splitOwns_2047_by_255, "split/combine: extracted C=256 formula")
  , (``WaveTheorem.Campaign.splitWinLow_eq_combineWinLow, "split/combine: the combine reads exactly what the splits wrote")
  , (``WaveTheorem.Campaign.splitNKeys_eq_combineNKeys, "split/combine: the combine reads exactly what the splits wrote")
  , (``WaveTheorem.Campaign.splitSEff_eq_combineSEff, "split/combine: the combine reads exactly what the splits wrote")
  , (``WaveTheorem.Campaign.rowReadEqWrite, "split/combine: the combine reads exactly what the splits wrote")
  , (``WaveTheorem.Campaign.rowReadEqWrite_sets, "split/combine: the combine reads exactly what the splits wrote")
  , (``WaveTheorem.Campaign.readSet_eq_writeSet, "split/combine: the combine reads exactly what the splits wrote")
  , (``WaveTheorem.Campaign.readSet_eq_writeSet_L1, "split/combine: the combine reads exactly what the splits wrote")
  , (``WaveTheorem.Campaign.readSet_eq_writeSet_L2, "split/combine: the combine reads exactly what the splits wrote")
  , (``WaveTheorem.Campaign.readSet_eq_writeSet_L3, "split/combine: the combine reads exactly what the splits wrote")
  , (``WaveTheorem.Campaign.readSet_eq_writeSet_L4, "split/combine: the combine reads exactly what the splits wrote")
  , (``WaveTheorem.Campaign.readSet_eq_writeSet_L5, "split/combine: the combine reads exactly what the splits wrote")
  , (``WaveTheorem.Campaign.readSet_eq_writeSet_L6, "split/combine: the combine reads exactly what the splits wrote")
  , (``WaveTheorem.Campaign.readSet_eq_writeSet_L7, "split/combine: the combine reads exactly what the splits wrote")
  , (``WaveTheorem.Campaign.readSet_eq_writeSet_L8, "split/combine: the combine reads exactly what the splits wrote")
  , (``WaveTheorem.Campaign.readSet_eq_writeSet_L9, "split/combine: the combine reads exactly what the splits wrote")
  , (``WaveTheorem.Campaign.readSet_eq_writeSet_L10, "split/combine: the combine reads exactly what the splits wrote")
  , (``WaveTheorem.Campaign.readSet_eq_writeSet_L11, "split/combine: the combine reads exactly what the splits wrote")
  , (``WaveTheorem.Campaign.readSet_eq_writeSet_L12, "split/combine: the combine reads exactly what the splits wrote")
  , (``WaveTheorem.Campaign.readSet_eq_writeSet_L13, "split/combine: the combine reads exactly what the splits wrote")
  , (``WaveTheorem.Campaign.readSet_eq_writeSet_L14, "split/combine: the combine reads exactly what the splits wrote")
  , (``WaveTheorem.Campaign.readSet_eq_writeSet_L15, "split/combine: the combine reads exactly what the splits wrote")
  , (``WaveTheorem.Campaign.readSet_eq_writeSet_L16, "split/combine: the combine reads exactly what the splits wrote")
  , (``WaveTheorem.Campaign.readSetStep_eq_writeSetStep, "split/combine: the combine reads exactly what the splits wrote")
  , (``WaveTheorem.Campaign.chunk1_assume_bound_refuted, "split/combine: the deployed C=64 chunk bound is stale for C=256")
  , (``WaveTheorem.Campaign.chunk1_bound_violated, "split/combine: the deployed C=64 chunk bound is stale for C=256")
  , (``WaveTheorem.Campaign.chunk1_bound_tight_at_c64, "split/combine: extracted C=256 formula")
  , (``WaveTheorem.Campaign.chunk1_bound_general, "split/combine: corrected chunk1 bound n_max + C, general tile count")
  , (``WaveTheorem.Campaign.chunk1_bound_corrected, "split/combine: corrected chunk1 bound covers the deployed C=256 range")
  , (``WaveTheorem.Campaign.chunk1_max_deployed, "split/combine: corrected chunk1 bound covers the deployed C=256 range")
  , (``WaveTheorem.Campaign.chunk1_at_max_deployed, "split/combine: corrected chunk1 bound covers the deployed C=256 range")
  , (``WaveTheorem.Campaign.chunk1_bound_corrected_not_tight, "split/combine: corrected chunk1 bound is sound, one of slack")
  , (``WaveTheorem.Campaign.chunk1_swa_bound_refuted, "split/combine: the stale 1088 SWA chunk bound is the same C=64 residual")
  , (``WaveTheorem.Campaign.splitSEff_le_128_of_n_le_1024, "split/combine: corrected chunk1 bound on the SWA path")
  , (``WaveTheorem.Campaign.chunk1_bound_corrected_swa, "split/combine: corrected chunk1 bound on the SWA path")
  , (``WaveTheorem.Campaign.chunk1_max_swa_deployed, "split/combine: corrected chunk1 bound on the SWA path")
  , (``WaveTheorem.Campaign.chunk1_max_swa, "split/combine: corrected chunk1 bound on the SWA path")
  , (``WaveTheorem.Campaign.StrataR9700.ldsMax_granule_dvd, "strata: worst LDS request is a multiple of the allocation granule")
  , (``WaveTheorem.Campaign.StrataR9700.ldsNoCliff, "strata: no kernel in the record trips the LDS occupancy cliff")
  , (``WaveTheorem.Campaign.StrataR9700.ldsWorstBlocksOne, "strata: the record's worst kernel is LDS-limited to one workgroup per CU, not zero")
  , (``WaveTheorem.Campaign.StrataR9700.vgprBudgetBelowMax_refuted, "strata: a VGPR budget below the recorded max is refuted by the record")
  , (``WaveTheorem.Campaign.StrataR9700.vgprBudgetAtMax_keepsOneWave, "strata: a VGPR budget at or above the recorded max keeps one resident wave per SIMD")
  , (``WaveTheorem.Campaign.StrataR9700.flashNext_qsaWidth_ne_nEmbD, "strata geometry: the QSA width is not n_embd (6144 != 2560)")
  , (``WaveTheorem.Campaign.StrataR9700.shippedHeaders_qsaWidth_eq_ssmValueDim, "strata geometry: in all five shipped shapes the QSA width equals the GDN value dimension")
  , (``WaveTheorem.Campaign.StrataR9700.shippedHeaders_qsaWidth_ne_nEmbD, "strata geometry: in no shipped shape is the QSA width n_embd")
  , (``WaveTheorem.Campaign.StrataR9700.InklingMini.qsaWidth_ne_nEmbD, "our model: the QSA width is not n_embd either (3072 != 2304)")
  , (``WaveTheorem.Campaign.StrataR9700.InklingMini.oProjWeightBytes_check, "our model: the o_proj weight byte count matches the deployed program's view")
  , (``WaveTheorem.Campaign.StrataR9700.SwaRing.strataSwaRing_fixed, "strata: the fixed R9700 SWA ring is the 1024 window rounded to 64-token pages")
  , (``WaveTheorem.Campaign.StrataR9700.SwaRing.strataSwaMaxPages_16, "strata: 16 pages per SWA visit for the default window")
  , (``WaveTheorem.Campaign.StrataR9700.SwaRing.window_eq_fp8RowBytes, "cross-engine: the 1024 window equals the 1024-byte FP8 row (different quantities, same value)")
  , (``WaveTheorem.Campaign.StrataR9700.SwaRing.window_eq_strataSwaRing, "cross-engine: the 1024-token window equals Strata's 1024-entry ring (weak corroboration)")
  , (``WaveTheorem.Campaign.StrataR9700.DocVsCode.documented_default_refuted, "strata docs: the header's default-off claim is refuted by kDefaultOn = true")
  ]

/-- Audit every trusted declaration and fail the build on any violation. -/
def auditAll : CommandElabM Unit := do
  let mut bad : Nat := 0
  for (n, obligation) in auditedDecls do
    let v ← liftCoreM <| auditName n
    if v.offending.isEmpty then
      logInfo m!"AUDIT PASS  {n}  [{obligation}]  axioms={v.axioms.toList}"
    else
      bad := bad + 1
      for a in v.offending do
        logError m!"AUDIT FAIL  {n}  [{obligation}]  axiom {a}: {describe a}"
  if bad > 0 then
    throwError "axiom audit failed for {bad} declaration(s); the trusted library is not clean"
  else
    logInfo m!"axiom audit: {auditedDecls.length} declarations, all within {allowedAxioms}"

end WaveTheorem.Audit

/- Run as part of the build. A `sorry`, a `native_decide`, or a candidate-supplied
axiom anywhere in the trusted list turns this into a build failure. -/
run_cmd WaveTheorem.Audit.auditAll
