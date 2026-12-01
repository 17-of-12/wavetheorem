/-
  WaveTheorem.Campaign.SpanGuard

  What the deployed L1/U4 attention guard actually establishes.

  The guard is `t == spans` (`mk_guarded.py`): the fast U4 body is selected
  whenever the number of tokens equals the number of spans. The body's
  precondition is stronger than that: every span must hold exactly one token.

  This file states the gap precisely. With `n` spans holding `tᵢ` tokens each
  (`Σ tᵢ = t`), `t = n` implies `∀ i, tᵢ = 1` **only if no span is empty**.
  Without that hypothesis the proxy is unsound, and the counterexample is not
  exotic: two spans, one holding both tokens.

  Written 2026-11-24 against `tools/c2/ablation/mk_guarded.py` in the Inkling
  tree and item O4 of its TODO. The promotion checklist requires the guard to
  test the metadata span length; the deployed artifact tests the total.

  Mathlib-free: `List.length_le_sum_of_one_le` is the only nontrivial fact used,
  and it is proved here so this file compiles against core Lean alone.
-/
namespace WaveTheorem.Campaign

/-! ## A helper we need and Mathlib would otherwise supply -/

/-- A list of positive naturals is at least as long as its length. This is the
    pigeonhole half: `n` positive counts sum to at least `n`. -/
theorem length_le_sum_of_one_le (l : List Nat) (h : ∀ x ∈ l, 1 ≤ x) :
    l.length ≤ l.sum := by
  induction l with
  | nil => simp
  | cons a as ih =>
    have ha : 1 ≤ a := h a (List.mem_cons_self ..)
    have has : ∀ x ∈ as, 1 ≤ x := fun x hx => h x (List.mem_cons_of_mem _ hx)
    have := ih has
    simp only [List.length_cons, List.sum_cons]
    omega

/-! ## The guard's soundness condition -/

/-- **The `t == spans` proxy is sound when no span is empty.** If `n` spans hold
    `tᵢ ≥ 1` tokens each and the totals agree (`Σ tᵢ = n`), then every span holds
    exactly one token — which is the precondition the unrolled body assumes. -/
theorem span_guard_sound (ts : List Nat)
    (hpos : ∀ x ∈ ts, 0 < x) (hsum : ts.sum = ts.length) :
    ∀ x ∈ ts, x = 1 := by
  induction ts with
  | nil => simp
  | cons a as ih =>
    have ha : 0 < a := hpos a (List.mem_cons_self ..)
    have has : ∀ x ∈ as, 0 < x := fun x hx => hpos x (List.mem_cons_of_mem _ hx)
    have hlen : as.length ≤ as.sum :=
      length_le_sum_of_one_le as (fun x hx => has x hx)
    have htail : as.sum = as.length := by
      simp only [List.length_cons, List.sum_cons] at hsum
      omega
    have ha1 : a = 1 := by
      simp only [List.length_cons, List.sum_cons] at hsum
      omega
    intro x hx
    rcases List.mem_cons.mp hx with rfl | hx'
    · exact ha1
    · exact ih has htail x hx'

/-- **Without the "no empty span" hypothesis the proxy is unsound.** Two spans
    holding `[2, 0]` tokens have `Σ = 2 = n`, so `t == spans` selects the fast
    body, while one span holds two tokens and the other none — exactly the
    configuration the unrolled body is not written for. -/
theorem span_guard_unsound :
    ∃ ts : List Nat, ts.sum = ts.length ∧ ∃ x ∈ ts, x ≠ 1 := by
  refine ⟨[2, 0], by decide, 2, ?_, by decide⟩
  exact List.mem_cons_self ..

/-- The arithmetic fact the guard's predicate reduces to when `spans = 2` and
    `t = 2`: it holds. This theorem alone says nothing about the distribution;
    the counterexample that makes the proxy unsound is `span_guard_unsound`
    above. -/
theorem span_guard_proxy_selects_mixed (spans t : Nat) (hspan : spans = 2) (ht : t = 2) :
    t = spans := by omega

end WaveTheorem.Campaign
