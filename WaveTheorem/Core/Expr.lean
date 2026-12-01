/-!
# WaveTheorem.Core.Expr

The single expression domain the first milestone supports: **pure 64-bit
address arithmetic**. This is deliberately narrower than the KIR sketch in the
handoff brief.

Why 64-bit only: an address expression in the pilot kernels is `base + idx *
sizeof` computed in machine width. Proving rewrites at exactly one width keeps
the theorem statements short enough to audit by eye and keeps `bv_decide`
usable, which in this pinned toolchain produces kernel-checkable proofs with
only foundational axioms (see `docs/02-TRUST.md`, measured).

Multi-width programs, floating point, memory events and control flow are *not*
modeled here and must not be claimed. Anything outside this domain is
`UNSUPPORTED`, which is a first-class verdict, not a failure.

No free Lean source is ever parsed from input. Candidates arrive as typed JSON
(see `schemas/kir.schema.json`) and are emitted into `Expr` by the trusted
loader in `WaveTheorem.Core.Loader`.
-/

namespace WaveTheorem

/-- A pure, side-effect free, 64-bit expression tree.

`inp i` reads input `i` from the environment. There is no notion of a machine
register, flag, execution mask or memory access in this tree, so no rewrite
over it can be justified for statements that involve those. -/
inductive Expr where
  | cst (v : BitVec 64)
  | inp (i : Nat)
  | add (a b : Expr)
  | sub (a b : Expr)
  | mul (a b : Expr)
  | shl (a : Expr) (k : Nat)
  | shr (a : Expr) (k : Nat)
  | and (a b : Expr)
  | or  (a b : Expr)
  | xor (a b : Expr)
  deriving DecidableEq, Repr

/-- The environment assigns a value to every declared input id. -/
abbrev Env := Nat → BitVec 64

/-- Denotation. Total, executable, and the only definition of meaning that the
rule proofs are allowed to use. -/
def Expr.eval (env : Env) : Expr → BitVec 64
  | .cst v    => v
  | .inp i    => env i
  | .add a b  => a.eval env + b.eval env
  | .sub a b  => a.eval env - b.eval env
  | .mul a b  => a.eval env * b.eval env
  | .shl a k  => a.eval env <<< k
  | .shr a k  => a.eval env >>> k
  | .and a b  => a.eval env &&& b.eval env
  | .or  a b  => a.eval env ||| b.eval env
  | .xor a b  => a.eval env ^^^ b.eval env

/-- Node count. Used only as a transparent static feature; it is not a cost
model and must never be reported as a predicted speedup. -/
def Expr.size : Expr → Nat
  | .cst _ | .inp _ => 1
  | .add a b | .sub a b | .mul a b | .and a b | .or a b | .xor a b =>
      a.size + b.size + 1
  | .shl a _ | .shr a _ => a.size + 1

/-- Inputs referenced by an expression. The loader rejects a candidate that
mentions an input the contract does not declare, and rejects a contract input
that the baseline never reads. -/
def Expr.inputs : Expr → List Nat
  | .cst _   => []
  | .inp i   => [i]
  | .add a b | .sub a b | .mul a b | .and a b | .or a b | .xor a b =>
      (a.inputs ++ b.inputs).eraseDups
  | .shl a _ | .shr a _ => a.inputs

/-- Semantic equivalence of two expressions over every environment. This is the
only property any rule may establish. -/
def Equiv (a b : Expr) : Prop := ∀ env, a.eval env = b.eval env

theorem Equiv.refl (a : Expr) : Equiv a a := fun _ => rfl

theorem Equiv.symm {a b : Expr} (h : Equiv a b) : Equiv b a :=
  fun env => (h env).symm

theorem Equiv.trans {a b c : Expr} (h₁ : Equiv a b) (h₂ : Equiv b c) : Equiv a c :=
  fun env => (h₁ env).trans (h₂ env)

/-! ### Congruence

Replay rewrites one subexpression at a time, so it needs to lift an equivalence
on a child to the parent. These lemmas are the only place child-level facts are
composed, which keeps `Replay` proofs short.

There is exactly one lemma per supported spine position (see
`WaveTheorem.Certificates.Replay.applyAt`): `add`, `mul` and `sub` left and
right, `and` and `or` left and right, and the operand of `shl` and `shr` (the
shift amount is not a position).
`xor` deliberately has no congruence lemma: it is not part of the supported
spine, so a certificate cannot rewrite inside it, and the missing lemma is what
keeps that refusal enforced rather than merely documented. -/

theorem equiv_add_left {a a' b : Expr} (h : Equiv a a') : Equiv (.add a b) (.add a' b) :=
  fun env => by simp [Expr.eval, h env]

theorem equiv_add_right {a b b' : Expr} (h : Equiv b b') : Equiv (.add a b) (.add a b') :=
  fun env => by simp [Expr.eval, h env]

theorem equiv_mul_left {a a' b : Expr} (h : Equiv a a') : Equiv (.mul a b) (.mul a' b) :=
  fun env => by simp [Expr.eval, h env]

theorem equiv_mul_right {a b b' : Expr} (h : Equiv b b') : Equiv (.mul a b) (.mul a b') :=
  fun env => by simp [Expr.eval, h env]

theorem equiv_shl {a a' : Expr} (k : Nat) (h : Equiv a a') : Equiv (.shl a k) (.shl a' k) :=
  fun env => by simp [Expr.eval, h env]

theorem equiv_sub_left {a a' b : Expr} (h : Equiv a a') : Equiv (.sub a b) (.sub a' b) :=
  fun env => by simp [Expr.eval, h env]

theorem equiv_sub_right {a b b' : Expr} (h : Equiv b b') : Equiv (.sub a b) (.sub a b') :=
  fun env => by simp [Expr.eval, h env]

theorem equiv_and_left {a a' b : Expr} (h : Equiv a a') : Equiv (.and a b) (.and a' b) :=
  fun env => by simp [Expr.eval, h env]

theorem equiv_and_right {a b b' : Expr} (h : Equiv b b') : Equiv (.and a b) (.and a b') :=
  fun env => by simp [Expr.eval, h env]

theorem equiv_or_left {a a' b : Expr} (h : Equiv a a') : Equiv (.or a b) (.or a' b) :=
  fun env => by simp [Expr.eval, h env]

theorem equiv_or_right {a b b' : Expr} (h : Equiv b b') : Equiv (.or a b) (.or a b') :=
  fun env => by simp [Expr.eval, h env]

theorem equiv_shr {a a' : Expr} (k : Nat) (h : Equiv a a') : Equiv (.shr a k) (.shr a' k) :=
  fun env => by simp [Expr.eval, h env]

end WaveTheorem
