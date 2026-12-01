import WaveTheorem.Core.Expr
import WaveTheorem.Rules.Registry

/-!
# WaveTheorem.Certificates.Replay

Certificate replay: a certificate is a *list of rule citations with positions*,
never a proof term and never Lean source. The checker walks the list, applies the
named trusted rule at the named position, and the soundness theorem composes the
stored proofs into an equivalence between the baseline expression and the final
expression.

Three separate things are checked, and only the first is a theorem:

1. **Soundness** — `replay_sound`: if replay succeeds, the result is equivalent
   to the input. Proved here, by induction, once.
2. **Provenance** — every cited rule id resolves in the *trusted* registry, at
   the version the registry pins (`CheckedStep`). This is a policy check, not a
   proof; it is what stops a certificate from inventing rules. The theorem-side
   half of it is `replay_resolves`: a successful replay can only have cited rules
   the registry resolves at the cited version.
3. **Reconstruction** — the final expression equals the candidate that the
   build will compile. Checked by `replay_matches`: the checker compares the
   replayed expression against the candidate's own expression, so a certificate
   cannot claim a rewrite it did not perform.

Supported rewrite positions are deliberately narrow: inside an `add`, `mul`,
`sub`, `and`, `or`, `shl` or `shr` spine — both children of the binary
constructors and the operand of the shift constructors. `xor` is the binary
constructor left out on purpose, and a shift has no right position. A path
anywhere else is `UNSUPPORTED` rather than silently ignored. Widening this set
is a trusted-core change.
-/

namespace WaveTheorem

open WaveTheorem (Expr Equiv Rule findRule isTrusted)

/-- Position inside an expression spine: descend into the left or right child. -/
inductive Dir where
  | l
  | r
  deriving Repr, DecidableEq

/-- Apply `f` at a position. Returns `none` when the position does not exist or
lies outside the supported spine (`add`, `mul`, `sub`, `and`, `or` both sides;
`shl`, `shr` left side only; `xor` nowhere). -/
def applyAt (f : Expr → Option Expr) : List Dir → Expr → Option Expr
  | [], e => f e
  | d :: p, e =>
    match e, d with
    | .add a b, .l =>
        match applyAt f p a with
        | none => none
        | some a' => some (.add a' b)
    | .add a b, .r =>
        match applyAt f p b with
        | none => none
        | some b' => some (.add a b')
    | .sub a b, .l =>
        match applyAt f p a with
        | none => none
        | some a' => some (.sub a' b)
    | .sub a b, .r =>
        match applyAt f p b with
        | none => none
        | some b' => some (.sub a b')
    | .mul a b, .l =>
        match applyAt f p a with
        | none => none
        | some a' => some (.mul a' b)
    | .mul a b, .r =>
        match applyAt f p b with
        | none => none
        | some b' => some (.mul a b')
    | .and a b, .l =>
        match applyAt f p a with
        | none => none
        | some a' => some (.and a' b)
    | .and a b, .r =>
        match applyAt f p b with
        | none => none
        | some b' => some (.and a b')
    | .or a b, .l =>
        match applyAt f p a with
        | none => none
        | some a' => some (.or a' b)
    | .or a b, .r =>
        match applyAt f p b with
        | none => none
        | some b' => some (.or a b')
    | .shl a k, .l =>
        match applyAt f p a with
        | none => none
        | some a' => some (.shl a' k)
    | .shr a k, .l =>
        match applyAt f p a with
        | none => none
        | some a' => some (.shr a' k)
    | _, _ => none

/-- Rewriting inside the supported spine preserves denotation. Every clause
below mirrors one arm of `applyAt`; the arms that `applyAt` answers with `none`
(`.shl`/`.shr` to the right, `.xor`, and any descent into `.cst`/`.inp`) are
discharged from the impossible hypothesis. -/
theorem applyAt_sound {f : Expr → Option Expr}
    (hf : ∀ {a b : Expr}, f a = some b → Equiv a b) :
    ∀ (p : List Dir) {e e' : Expr}, applyAt f p e = some e' → Equiv e e' := by
  intro p
  induction p with
  | nil =>
      intro e e' h
      exact hf (by simpa [applyAt] using h)
  | cons d p ih =>
      intro e e' h
      cases e with
      | add a b =>
          cases d with
          | l =>
              simp only [applyAt] at h
              cases ha : applyAt f p a with
              | none => simp [ha] at h
              | some a' =>
                  simp only [ha, Option.some.injEq] at h
                  subst h
                  exact equiv_add_left (ih ha)
          | r =>
              simp only [applyAt] at h
              cases hb : applyAt f p b with
              | none => simp [hb] at h
              | some b' =>
                  simp only [hb, Option.some.injEq] at h
                  subst h
                  exact equiv_add_right (ih hb)
      | sub a b =>
          cases d with
          | l =>
              simp only [applyAt] at h
              cases ha : applyAt f p a with
              | none => simp [ha] at h
              | some a' =>
                  simp only [ha, Option.some.injEq] at h
                  subst h
                  exact equiv_sub_left (ih ha)
          | r =>
              simp only [applyAt] at h
              cases hb : applyAt f p b with
              | none => simp [hb] at h
              | some b' =>
                  simp only [hb, Option.some.injEq] at h
                  subst h
                  exact equiv_sub_right (ih hb)
      | mul a b =>
          cases d with
          | l =>
              simp only [applyAt] at h
              cases ha : applyAt f p a with
              | none => simp [ha] at h
              | some a' =>
                  simp only [ha, Option.some.injEq] at h
                  subst h
                  exact equiv_mul_left (ih ha)
          | r =>
              simp only [applyAt] at h
              cases hb : applyAt f p b with
              | none => simp [hb] at h
              | some b' =>
                  simp only [hb, Option.some.injEq] at h
                  subst h
                  exact equiv_mul_right (ih hb)
      | shl a k =>
          cases d with
          | l =>
              simp only [applyAt] at h
              cases ha : applyAt f p a with
              | none => simp [ha] at h
              | some a' =>
                  simp only [ha, Option.some.injEq] at h
                  subst h
                  exact equiv_shl k (ih ha)
          | r =>
              simp [applyAt] at h
      | shr a k =>
          cases d with
          | l =>
              simp only [applyAt] at h
              cases ha : applyAt f p a with
              | none => simp [ha] at h
              | some a' =>
                  simp only [ha, Option.some.injEq] at h
                  subst h
                  exact equiv_shr k (ih ha)
          | r =>
              simp [applyAt] at h
      | and a b =>
          cases d with
          | l =>
              simp only [applyAt] at h
              cases ha : applyAt f p a with
              | none => simp [ha] at h
              | some a' =>
                  simp only [ha, Option.some.injEq] at h
                  subst h
                  exact equiv_and_left (ih ha)
          | r =>
              simp only [applyAt] at h
              cases hb : applyAt f p b with
              | none => simp [hb] at h
              | some b' =>
                  simp only [hb, Option.some.injEq] at h
                  subst h
                  exact equiv_and_right (ih hb)
      | or a b =>
          cases d with
          | l =>
              simp only [applyAt] at h
              cases ha : applyAt f p a with
              | none => simp [ha] at h
              | some a' =>
                  simp only [ha, Option.some.injEq] at h
                  subst h
                  exact equiv_or_left (ih ha)
          | r =>
              simp only [applyAt] at h
              cases hb : applyAt f p b with
              | none => simp [hb] at h
              | some b' =>
                  simp only [hb, Option.some.injEq] at h
                  subst h
                  exact equiv_or_right (ih hb)
      | xor a b =>
          simp [applyAt] at h
      | cst v =>
          simp [applyAt] at h
      | inp i =>
          simp [applyAt] at h

/-- One certificate step: cite a trusted rule *at a pinned version* and a
position. The version is part of the citation on purpose: if the registry later
changes a rule's semantics, old certificates stop replaying instead of silently
meaning something new. -/
structure Step where
  ruleId : String
  ruleVersion : Nat
  path : List Dir
  deriving Repr, DecidableEq

/-- Replay outcome. Errors are strings because they go straight into the report;
they are never parsed back into decisions. -/
def replayAt (rs : List Rule) (s : Step) (e : Expr) : Except String Expr :=
  match findRule rs s.ruleId with
  | none => .error s!"unknown rule id: {s.ruleId}"
  | some r =>
      if r.version != s.ruleVersion then
        .error s!"rule {s.ruleId} is at version {r.version} in the registry, certificate cites {s.ruleVersion}"
      else
        match applyAt r.apply s.path e with
        | none => .error s!"rule {s.ruleId} did not apply at path {repr s.path}"
        | some e' => .ok e'

/-- Replay a whole certificate from a baseline expression. -/
def replay (rs : List Rule) : List Step → Expr → Except String Expr
  | [], e => .ok e
  | s :: rest, e =>
      match replayAt rs s e with
      | .error msg => .error msg
      | .ok e₁ => replay rs rest e₁

/-- One step, sound. -/
theorem replayAt_sound (rs : List Rule) (s : Step) {e e' : Expr}
    (h : replayAt rs s e = .ok e') : Equiv e e' := by
  unfold replayAt at h
  cases hf : findRule rs s.ruleId with
  | none => simp [hf] at h
  | some r =>
      simp only [hf] at h
      split at h
      · simp at h
      · cases ha : applyAt r.apply s.path e with
        | none => simp [ha] at h
        | some e₁ =>
            simp only [ha, Except.ok.injEq] at h
            subst h
            exact applyAt_sound r.sound s.path ha

/-- **Replay soundness.** A successful replay yields an equivalent expression.

Note what this does *not* need: no re-proof of arithmetic, no SMT call, no
inspection of the candidate's claims. That is the amortisation argument the
project rests on. -/
theorem replay_sound (rs : List Rule) :
    ∀ (steps : List Step) {e e' : Expr}, replay rs steps e = .ok e' → Equiv e e' := by
  intro steps
  induction steps with
  | nil =>
      intro e e' h
      simp only [replay, Except.ok.injEq] at h
      subst h
      exact Equiv.refl e
  | cons s rest ih =>
      intro e e' h
      simp only [replay] at h
      cases hr : replayAt rs s e with
      | error msg => simp [hr] at h
      | ok e₁ =>
          simp only [hr] at h
          exact (replayAt_sound rs s hr).trans (ih h)

/-- **Reconstruction check.** The replayed expression must be the candidate that
will actually be compiled. Without this the checker could accept a certificate
about a program nobody builds. -/
def replay_matches (rs : List Rule) (steps : List Step) (baseline candidate : Expr) : Bool :=
  match replay rs steps baseline with
  | .ok e => decide (e = candidate)
  | .error _ => false

/-- Combining replay soundness with the reconstruction check. -/
theorem replay_matches_sound (rs : List Rule) (steps : List Step) (baseline candidate : Expr)
    (h : replay_matches rs steps baseline candidate = true) : Equiv baseline candidate := by
  unfold replay_matches at h
  split at h
  · rename_i e he
    have hc : e = candidate := of_decide_eq_true h
    subst hc
    exact replay_sound rs steps he
  · simp at h

/-- **Provenance, the theorem half.** A single successful step cites a rule the
registry resolves, at exactly the version the registry pins. This is what
`trustErrors` checks with strings; here it is a kernel-checked fact, so a
certificate that replays cannot have invented a rule or restated one at a
version nobody authorised. -/
theorem replayAt_resolves (rs : List Rule) (s : Step) {e e' : Expr}
    (h : replayAt rs s e = .ok e') :
    ∃ r, findRule rs s.ruleId = some r ∧ r.version = s.ruleVersion := by
  unfold replayAt at h
  cases hf : findRule rs s.ruleId with
  | none =>
      -- `unknown rule id`: replay cannot succeed on a citation the registry
      -- does not resolve, so `h` is `.error … = .ok …`
      simp [hf] at h
  | some r =>
      by_cases hcv : r.version = s.ruleVersion
      · -- the guard passed: this is exactly the citation the registry pins
        exact ⟨r, rfl, hcv⟩
      · -- the `!=` branch returns `.error`, contradicting the `.ok` we hold
        exact absurd h (by simp [hf, hcv])

/-- **Closure.** If a certificate replays, then *every* one of its steps resolves
in the registry at the cited version — no citation is unaccounted for, and the
statement quantifies over the whole step list, not one step at a time. -/
theorem replay_resolves (rs : List Rule) :
    ∀ (steps : List Step) {e e' : Expr}, replay rs steps e = .ok e' →
      ∀ s ∈ steps, ∃ r, findRule rs s.ruleId = some r ∧ r.version = s.ruleVersion := by
  intro steps
  induction steps with
  | nil =>
      intro e e' h s hs
      exact absurd hs (List.not_mem_nil (a := s))
  | cons s rest ih =>
      intro e e' h
      simp only [replay] at h
      cases hr : replayAt rs s e with
      | error msg => simp [hr] at h
      | ok e₁ =>
          simp only [hr] at h
          intro w hw
          rw [List.mem_cons] at hw
          cases hw with
          | inl heq =>
              exact heq ▸ replayAt_resolves rs s hr
          | inr hmem =>
              exact @ih e₁ e' h w hmem

/-- The complaint about a single citation, if there is one: `none` means the
step's rule id resolves in `rs` at exactly the version `rs` pins. -/
def trustErrorFor (rs : List Rule) (s : Step) : Option String :=
  match findRule rs s.ruleId with
  | none => some s!"untrusted rule id: {s.ruleId}"
  | some r =>
      if r.version == s.ruleVersion then none
      else some s!"rule {s.ruleId}: registry version {r.version}, certificate cites {s.ruleVersion}"

/-- The provenance half: every cited rule must exist in the registry at exactly
the cited version. Returns messages (not decisions), so a report can list which
citations were refused and why. -/
def trustErrors (rs : List Rule) (steps : List Step) : List String :=
  steps.filterMap (trustErrorFor rs)

/-- A citation that resolves at the pinned version produces no complaint. -/
theorem trustErrorFor_none (rs : List Rule) (s : Step)
    (hs : ∃ r, findRule rs s.ruleId = some r ∧ r.version = s.ruleVersion) :
    trustErrorFor rs s = none := by
  obtain ⟨r, h1, h2⟩ := hs
  unfold trustErrorFor
  simp [h1, h2]

/-- `trustErrors` is empty for every step list whose citations all resolve.
Proved by walking the list, which is what lets `replay_trusts_registry` feed it
the citations a successful replay actually made. -/
theorem trustErrors_nil (rs : List Rule) :
    ∀ (steps : List Step),
      (∀ s ∈ steps, ∃ r, findRule rs s.ruleId = some r ∧ r.version = s.ruleVersion) →
      trustErrors rs steps = [] := by
  intro steps
  induction steps with
  | nil => intro _; rfl
  | cons s rest ih =>
      intro h
      have hs : ∃ r, findRule rs s.ruleId = some r ∧ r.version = s.ruleVersion :=
        h s (List.mem_cons_self (a := s) (l := rest))
      have hrest : ∀ w ∈ rest, ∃ r, findRule rs w.ruleId = some r ∧ r.version = w.ruleVersion :=
        fun w hw => h w ((List.mem_cons (a := w) (b := s) (l := rest)).mpr (Or.inr hw))
      rw [trustErrors, List.filterMap_cons, trustErrorFor_none rs s hs]
      exact ih hrest

/-- **Corollary.** A certificate that replays has no provenance complaints: the
string-side provenance check (`trustErrors`; the CLI has its own copy) agrees
with the kernel-checked one (`replayAt_resolves`/`replay_resolves`) on the
acceptance side. -/
theorem replay_trusts_registry (rs : List Rule) (steps : List Step) (e e' : Expr)
    (h : replay rs steps e = .ok e') : trustErrors rs steps = [] :=
  trustErrors_nil rs steps (@replay_resolves rs steps e e' h)
