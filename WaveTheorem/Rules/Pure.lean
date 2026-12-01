import WaveTheorem.Core.Expr
import WaveTheorem.Rules.Registry

/-!
# WaveTheorem.Rules.Pure

The initial rewrite set, with each soundness theorem proved in full.

**Read this before adding rules.** Every rule here is a rewrite that LLVM already
performs on its own. That is deliberate: this set exists to demonstrate the
machinery — typed pattern, carried proof, cheap replay, negative fixtures — on
transformations whose correctness is easy to audit by eye. A rule that never
changes the emitted object is worthless *for performance*; `wavetheorem-selftest`
therefore reports, per rule, whether applying it survives compilation. Expect
most of this file to score zero. Documenting that honestly is the point; see
`docs/03-BACKLOG.md` for the rule families that plausibly do change code.

Each rule is instantiated at explicit `Nat` parameters (`k`, `n`, `m`). Where the
underlying library lemma is general (`shl_shl`, `add_assoc`) the theorem is
general; where a constant must be recognised, the parameter becomes a finite
registry entry (`purePow2Rules`). Rule parameters are therefore *registry
decisions*, not free variables invented by a candidate.
-/

namespace WaveTheorem

open WaveTheorem (Expr Equiv)

/-! ### `x + 0 → x` -/

def addZero? : Expr → Option Expr
  | .add a (.cst v) => if v = 0 then some a else none
  | _ => none

theorem addZero?_sound : ∀ {a b : Expr}, addZero? a = some b → Equiv a b := by
  intro a b h
  unfold addZero? at h
  repeat' split at h
  all_goals (try simp_all only [Option.some.injEq])
  all_goals (try subst_vars)
  all_goals (try intro env)
  all_goals (try simp_all [Expr.eval])

/-! ### `x * 1 → x` -/

def mulOne? : Expr → Option Expr
  | .mul a (.cst v) => if v = 1 then some a else none
  | _ => none

theorem mulOne?_sound : ∀ {a b : Expr}, mulOne? a = some b → Equiv a b := by
  intro a b h
  unfold mulOne? at h
  repeat' split at h
  all_goals (try simp_all only [Option.some.injEq])
  all_goals (try subst_vars)
  all_goals (try intro env)
  all_goals (try simp_all [Expr.eval])

/-! ### `x &&& x → x` -/

def andSelf? : Expr → Option Expr
  | .and a b => if a = b then some a else none
  | _ => none

theorem andSelf?_sound : ∀ {a b : Expr}, andSelf? a = some b → Equiv a b := by
  intro a b h
  unfold andSelf? at h
  repeat' split at h
  all_goals (try simp_all only [Option.some.injEq])
  all_goals (try subst_vars)
  all_goals (try intro env)
  all_goals (try simp_all [Expr.eval])

/-! ### `x * 2^k → x <<< k` (address scaling) -/

/-- Matches a multiply by the exact bitvector `2^k`. The comparison is on
bitvectors, so a constant that is *almost* a power of two is rejected rather
than approximated. -/
def mulPow2? (k : Nat) : Expr → Option Expr
  | .mul a (.cst v) => if v = BitVec.twoPow 64 k then some (.shl a k) else none
  | _ => none

theorem mulPow2?_sound (k : Nat) : ∀ {a b : Expr}, mulPow2? k a = some b → Equiv a b := by
  intro a b h
  unfold mulPow2? at h
  repeat' split at h
  all_goals (try simp_all only [Option.some.injEq])
  all_goals (try subst_vars)
  all_goals (try intro env)
  all_goals (try simp_all [Expr.eval])
  all_goals (try rw [← BitVec.shiftLeft_eq_mul_twoPow])

/-! ### `(x <<< n) <<< m → x <<< (n + m)` (shift folding) -/

def shlShl? : Expr → Option Expr
  | .shl (.shl a n) m => some (.shl a (n + m))
  | _ => none

theorem shlShl?_sound : ∀ {a b : Expr}, shlShl? a = some b → Equiv a b := by
  intro a b h
  unfold shlShl? at h
  repeat' split at h
  all_goals (try simp_all only [Option.some.injEq])
  all_goals (try subst_vars)
  all_goals (try intro env)
  all_goals (try simp_all [Expr.eval])
  all_goals (try rw [BitVec.shiftLeft_add])

/-! ### `(x + y) + z → x + (y + z)` (reassociation) -/

def addAssoc? : Expr → Option Expr
  | .add (.add a b) c => some (.add a (.add b c))
  | _ => none

theorem addAssoc?_sound : ∀ {a b : Expr}, addAssoc? a = some b → Equiv a b := by
  intro a b h
  unfold addAssoc? at h
  repeat' split at h
  all_goals (try simp_all only [Option.some.injEq])
  all_goals (try subst_vars)
  all_goals (try intro env)
  all_goals (try simp_all [Expr.eval])
  all_goals (try rw [BitVec.add_assoc])

/-- Rules a campaign may cite by id at the versions below.

Adding or editing an entry here is a **trusted-library change** and, per
`docs/02-TRUST.md`, requires a review recorded in `docs/decisions/`. -/
def pureRules : List Rule :=
  [ { id := "pure.add_zero", version := 1
    , doc := "x + 0 = x, 64-bit"
    , apply := addZero?, sound := addZero?_sound }
  , { id := "pure.mul_one", version := 1
    , doc := "x * 1 = x, 64-bit"
    , apply := mulOne?, sound := mulOne?_sound }
  , { id := "pure.and_self", version := 1
    , doc := "x &&& x = x"
    , apply := andSelf?, sound := andSelf?_sound }
  , { id := "pure.add_assoc", version := 1
    , doc := "(x + y) + z = x + (y + z), 64-bit wrapping"
    , apply := addAssoc?, sound := addAssoc?_sound }
  , { id := "pure.shl_shl", version := 1
    , doc := "(x <<< n) <<< m = x <<< (n + m)"
    , apply := shlShl?, sound := shlShl?_sound }
  ]

/-- Power-of-two scaling rules, instantiated only at the shift amounts the
registry authorises. `mulPow2? k` is sound for every `k`; the registry still
enumerates them, so a campaign cannot widen its own authority. -/
def purePow2Rules (ks : List Nat) : List Rule :=
  ks.map fun k =>
    { id := s!"pure.mul_pow2_to_shl.k{k}", version := 1
    , doc := s!"x * 2^{k} = x <<< {k}, 64-bit"
    , apply := mulPow2? k, sound := mulPow2?_sound k }

/-- Default registry for milestone M1. -/
def trustedRules : List Rule := pureRules ++ purePow2Rules [4, 8, 16]

end WaveTheorem
