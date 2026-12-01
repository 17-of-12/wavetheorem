/-
Challenge file for kernel package `kvstore-paged-indirect` (docs/32).

The package claims, for the declared page geometry (the package's
`indirect_addresses` declaration in `task.json`: 4 pages of 16 positions,
byte stride 32768 = 16 * 2048, the deployed store's address form with
`page = pos / 16`, `slot = table (pos / 16) * 16 + pos % 16`,
`bytes = (plane * pool + slot) * B`, `B = 2048`), a Lark certificate at
`certificates/lark/` (Lean 4.19, structural zero-state rendering, rechecked
by `lark check`). Its obligations, as recorded in
`certificates/lark/report.json`, are discharged by nine theorems of the
certificate module `Main`:

* `trace_equality` (`LarkCertificate.htrace_unit`): the machine's full
  execution trace over every input interpretation equals the recorded trace
  (computed by `rfl` over the inlined model).
* `bounds_in_allocation` (`LarkCertificate.bounds_in_allocation`): every
  recorded access offset lies inside the 256-cell allocation (exhaustive
  `decide` over the concrete trace).
* `coverage_exactly_once` (`LarkCertificate.coverage_exactly_once`): each
  cell of the demo buffer is written exactly once (LarkZeroState +
  LarkUniqueWriter).
* `race_free` (`LarkCertificate.race_free`): no write/write conflict
  (LarkRaceFree.raceFree_of_uniqueWriter_splits; the buffer is single).
* `value_matches_spec` (`LarkCertificate.value_matches_spec`): the value
  half (`extract = spec` - the buffer holds the spec's constant; docs/35).
* `preserves_outside` (`LarkCertificate.preserves_outside_unit`): memory
  outside the single output buffer survives the launch unchanged
  (LarkPreserve + LarkZeroStatePreserve; docs/35).
* `indirect_unique_writer` (`LarkCertificate.indirect_unique_writer`): the
  page-table single-writer obligation for the declared page geometry,
  citing `LarkIndirect.UniqueWriter_of_pageTable` (which calls
  `LarkUniqueWriter.UniqueWriter_of_injective`); the page-table
  injectivity hypothesis `kvPageTableInj` is supplied by the package's
  declaration and is a premise of the cited theorem, not discharged in the
  certificate.
* `indirect_preserves_outside` (`LarkCertificate.preserves_outside_paged`):
  the preserves_outside obligation for the paged store - the store's writes
  touch nothing outside the declared output region (the complement of the
  locations the declared page list addresses), citing
  `LarkIndirectPreserve.untouched_of_pageWrites`; the page table stays a
  parameter of the statement (the machine model has no load constructor),
  and the trace-to-page link `hw` (the writes the trace records are exactly
  the stores at the page list's locations) is the premise that ties the
  claim to the store's write set. No injectivity premise: preservation
  outside depends only on `hw` - an aliasing table collides stores within
  the declared region, it cannot move a write outside it. The
  memory-preservation consequence is the general
  `LarkPreserve.preserves_outside` (inlined; proved for every launch), and
  the two compose.
* `indirect_page_coverage` (`LarkCertificate.page_table_coverage`): the
  page-geometry coverage obligation - every position below `4 * 16` is the
  slot of exactly one store of the declared (complete) page list, citing
  `LarkIndirect.pageStore_covers`; same package-supplied premise.

One axiom per obligation theorem, in report order, each with the type
exactly as printed by Lean's own `#check` on the proven module. No proof,
no definition, no opening - the axioms are the statements, and the `#check`
lines bind them to the types.
-/
import Main
set_option autoImplicit false

namespace Challenge.kvstore_paged_indirect

axiom htrace_unit :
    (LarkCertificate.finalState LarkCertificate.unitOps (fun _ _ => ()) (fun _ => some ())).trace =
      LarkCertificate.traceData
axiom bounds_in_allocation :
    ∀ a ∈ LarkCertificate.traceData, a.location.offset < 256
axiom coverage_exactly_once :
    LarkUniqueWriter.UniqueWriter LarkCertificate.traceData ∧
      ∀ (blk : Nat), blk < 1 → ∀ (t : Nat), t < 256 →
        ∃ x ∈ LarkCertificate.traceData,
          x.location = ⟨Lark.Space.global, 0, 0, blk * 256 + t⟩
axiom race_free :
    Lark.raceFree LarkCertificate.geometry LarkCertificate.traceData = true
axiom value_matches_spec :
    Lark.extract LarkCertificate.layout
      (LarkCertificate.finalState LarkCertificate.unitOps (fun _ _ => ()) (fun _ => some ())) =
      some (LarkCertificate.spec LarkCertificate.unitOps (fun _ _ => ()))
axiom preserves_outside_unit :
    LarkPreserve.AgreeOn (LarkPreserve.outsideRegion LarkCertificate.layout [0])
      (Lark.initial LarkCertificate.layout (fun _ _ => ()) (fun _ => some ())).memory
      (LarkCertificate.finalState LarkCertificate.unitOps (fun _ _ => ()) (fun _ => some ())).memory
axiom indirect_unique_writer (table : Nat → Nat)
    (kvPageTableInj : ∀ (a b : Nat), a < 4 → b < 4 → table a = table b → a = b)
    (hw : LarkUniqueWriter.writers LarkCertificate.traceData =
           LarkCertificate.indirectPages.map
             (LarkIndirect.pageLoc Lark.Space.global 0 0 table 32768 0 ·)) :
    LarkUniqueWriter.UniqueWriter LarkCertificate.traceData
axiom preserves_outside_paged (table : Nat → Nat)
    (hw :
      LarkUniqueWriter.writers LarkCertificate.traceData =
        List.map (fun x => LarkIndirect.pageLoc Lark.Space.global 0 0 table 32768 0 x) LarkCertificate.indirectPages) :
    LarkPreserve.untouched
      (fun l => ¬∃ p, p ∈ LarkCertificate.indirectPages ∧ l = LarkIndirect.pageLoc Lark.Space.global 0 0 table 32768 0 p)
      LarkCertificate.traceData
axiom page_table_coverage (table : Nat → Nat)
    (kvPageTableInj : ∀ (a b : Nat), a < 4 → b < 4 → table a = table b → a = b)
    (pos : Nat) (hpos : pos < 4 * 16) :
    ∃ p,
      p ∈ LarkCertificate.indirectPages ∧
        LarkIndirect.pageAddr table 16 (pos % 16) p =
          LarkIndirect.pageSlot table 16 pos ∧
        ∀ q, q ∈ LarkCertificate.indirectPages →
          LarkIndirect.pageAddr table 16 (pos % 16) q =
            LarkIndirect.pageSlot table 16 pos →
          q = p

#check Challenge.kvstore_paged_indirect.htrace_unit
#check Challenge.kvstore_paged_indirect.bounds_in_allocation
#check Challenge.kvstore_paged_indirect.coverage_exactly_once
#check Challenge.kvstore_paged_indirect.race_free
#check Challenge.kvstore_paged_indirect.value_matches_spec
#check Challenge.kvstore_paged_indirect.preserves_outside_unit
#check Challenge.kvstore_paged_indirect.indirect_unique_writer
#check Challenge.kvstore_paged_indirect.preserves_outside_paged
#check Challenge.kvstore_paged_indirect.page_table_coverage

end Challenge.kvstore_paged_indirect
