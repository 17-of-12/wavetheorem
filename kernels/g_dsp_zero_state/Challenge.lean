/-
Challenge file for kernel package `g_dsp_zero_state` (docs/32).

The package claims, for the pinned demo shape (1x256 `state` buffer, grid 1,
block 256, wave 32; `task.json`), a Lark certificate at `certificates/lark/`
(Lean 4.19, structural zero-state rendering, rechecked by `lark check` via
`scripts/cert-check.sh`). Its obligations, as recorded in
`certificates/lark/report.json`, are discharged by five theorems of the
certificate module `Main`:

* `trace_equality` (`LarkCertificate.htrace_unit`): the machine's full
  execution trace over every input interpretation equals the recorded trace
  (computed by `rfl` over the inlined model).
* `bounds_in_allocation` (`LarkCertificate.bounds_in_allocation`): every
  recorded access offset lies inside the 256-cell allocation (exhaustive
  `decide` over the concrete trace).
* `coverage_exactly_once` (`LarkCertificate.coverage_exactly_once`): each
  cell is written exactly once (Lark.ZeroState + LarkUniqueWriter).
* `race_free` (`LarkCertificate.race_free`): no write/write conflict
  (Lark.RaceFree.raceFree_of_uniqueWriter_splits; the buffer is single).
* `value_matches_spec` (`LarkCertificate.value_matches_spec`): the value half
  (`extract = spec` - the buffer holds the spec's constant; docs/35)
  (Lark.ZeroStateValue.zeroState_runFill + foldStoreFill + extract_fill).
* `preserves_outside` (`LarkCertificate.preserves_outside_unit`): memory
  outside the single output buffer survives the launch unchanged
  (LarkPreserve.preserves_outside + LarkPreserve.untouched_of_writers +
  LarkZeroStatePreserve.zeroLoc_seededCell - the written set is exactly the
  buffer's seeded cells; docs/35).

One axiom per obligation theorem, in report order, each with the type exactly
as printed by Lean's own `#check` on the proven module. No proof, no
definition, no opening - the axioms are the statements, and the `#check`
lines bind them to the types.
-/
import Main
set_option autoImplicit false

namespace Challenge.g_dsp_zero_state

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

#check Challenge.g_dsp_zero_state.htrace_unit
#check Challenge.g_dsp_zero_state.bounds_in_allocation
#check Challenge.g_dsp_zero_state.coverage_exactly_once
#check Challenge.g_dsp_zero_state.race_free
#check Challenge.g_dsp_zero_state.value_matches_spec
#check Challenge.g_dsp_zero_state.preserves_outside_unit

end Challenge.g_dsp_zero_state
