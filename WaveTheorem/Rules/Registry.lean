import WaveTheorem.Core.Expr

/-!
# WaveTheorem.Rules.Registry

A rule is a *value that carries its own proof*. The proof field is what makes
replay cheap: a certificate only has to say which rule fired where, and the
kernel type-checks the composed equivalence from stored theorems instead of
re-proving arithmetic.

Two independent obligations follow, and they must not be conflated:

* **Soundness** — carried in `Rule.sound`, checked by the Lean kernel. A
  certificate cannot create a rule; it can only name one.
* **Provenance** — whether the named rule is in the trusted registry
  (`Registry.trusted`) at the pinned version. That is a *policy* check performed
  by the certificate checker, not a proof obligation. `findRule` returning a
  rule from an arbitrary list is sound but not necessarily trusted, so the
  checker compares against `trusted` and rejects unknown ids.

A rule may only rewrite expressions it fully models. A rule about pure
bitvector arithmetic licenses nothing about machine flags, EXEC masks, or
memory effects; those live outside `Expr` and are therefore outside every
theorem in this file.
-/

namespace WaveTheorem

open WaveTheorem (Expr Equiv)

/-- A named, parameterised rewrite over the pure expression domain. -/
structure Rule where
  /-- Stable identifier, e.g. `pure.mul_pow2_to_shl`. Referenced by certificates. -/
  id : String
  /-- Bumped whenever the rewrite or its side conditions change. -/
  version : Nat
  /-- Human-readable description of the pattern; documentation only. -/
  doc : String
  /-- The rewrite. `none` means "does not apply at this node". -/
  apply : Expr → Option Expr
  /-- Soundness for every environment. This field *is* the licence. -/
  sound : ∀ {a b : Expr}, apply a = some b → Equiv a b

namespace Rule

/-- A rule application preserves denotation. -/
theorem applied_equiv (r : Rule) {a b : Expr} (h : r.apply a = some b) : Equiv a b :=
  r.sound h

end Rule

/-- Minimal list lookup by identifier. -/
def findRule (rs : List Rule) (id : String) : Option Rule :=
  rs.find? (fun r => r.id == id)

theorem findRule_mem {rs : List Rule} {id : String} {r : Rule}
    (h : findRule rs id = some r) : r ∈ rs := by
  unfold findRule at h
  exact List.mem_of_find?_eq_some h

/-- A rule is trusted only if its id *and* version match the pinned registry. -/
def isTrusted (rs : List Rule) (r : Rule) : Bool :=
  match findRule rs r.id with
  | some t => t.version == r.version
  | none => false

end WaveTheorem
