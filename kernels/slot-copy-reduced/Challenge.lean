/-
Challenge file for kernel package `slot-copy-reduced` (WP-063, docs/32).

The package claims, for the reduced slot-copy fixture (grid 3x1x1 of 64 lanes,
96 channels, mutable `dst`, seeded in-out), a Lark certificate at
`certificates/lark/` (Lean 4.19, rechecked by `lark check` via
`scripts/cert-check.sh`). Its obligations, as recorded in
`certificates/lark/report.json`, are discharged by two theorems of the
certificate module `Main`:

* `trace_equality` (`LarkPreserve.LarkCertificate.htrace_unit`): the machine's
  full execution trace over every input interpretation equals the recorded
  concrete trace `traceData`;
* `race_free` (`LarkPreserve.LarkCertificate.race_free`): the recorded trace is
  race-free for the launch geometry.

Each axiom below restates one of those proved theorems as an UNPROVED
obligation, under the challenge name `Challenge.slot_copy_reduced.<base>`.
The comparator (`python3 python/wavetheorem/cli.py challenge`) elaborates this
file and the certificate module and requires, per theorem, identical
fully-qualified challenge name and identical elaborated type. A statement
weakened relative to the prose contract is a named failure (TYPE_MISMATCH),
not a pass.

Note on the FQN: the certificate's `namespace LarkPreserve` (Main.lean:1663)
is not closed, so the certificate obligations actually live at
`LarkPreserve.LarkCertificate.*`; report.json spells them
`LarkCertificate.*`. The elaborated FQN is authoritative (docs/32 §4).

Format rules (docs/32 §2): imports, one `set_option autoImplicit false`,
axioms inside `namespace Challenge.<pkg>`, and one `#check` per axiom. No
theorem, def, open, sorry or admit - a challenge is a statement, not a proof.
-/
import Main

set_option autoImplicit false

namespace Challenge.slot_copy_reduced

axiom htrace_unit :
    (LarkPreserve.LarkCertificate.finalState LarkPreserve.LarkCertificate.unitOps
        (fun _ _ => ()) (fun _ => some ())).trace =
      LarkPreserve.LarkCertificate.traceData

axiom race_free :
    Lark.raceFree LarkPreserve.LarkCertificate.geometry
      LarkPreserve.LarkCertificate.traceData = true

end Challenge.slot_copy_reduced

#check Challenge.slot_copy_reduced.htrace_unit
#check Challenge.slot_copy_reduced.race_free
