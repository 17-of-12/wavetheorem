/-
  WaveTheorem.Campaign.SplitCombine

  WP-048 obligations 2 and 3, for the C=256 split/combine geometry: the
  split's exact-once key partition and the combine's read set equaling the
  split's write set, as config-level `Nat` arithmetic over the formulas
  extracted from the deployed program.

  Source: `[project-home]/projects/inkling/tmp/reproduce/fullc2304/llm.fullc2304.loom`
  (the deployed program, sha256 `9bcdfe186111f89a…`). All line numbers below
  refer to that file; the kernel line numbers in
  `docs/20-DEPLOYED-KERNEL-INDEX.md` are for a different program
  (`8d6a44e7…`) and were not used.

  Kernels and extracted formulas:

  `@g_ink_attn_split` (lines 23322-23516), z-grid `%cS = 256` (23325):
    23338     %sp ∈ [0, 256)
    23347     %cS = 256 (body)
    23349     %cWIN1 = 1023
    23361-23362   live := info[tok, 2] != 0
    23370     %pos ∈ [0, 2097151]
    23374-23382   w_low := is_swa ? (pos > 1023 ? pos - 1023 : 0) : 0
    23383-23385   n_keys := pos - w_low + 1 ∈ [1, 2097152]
    23387-23393   s_eff := min((n_keys + 7) / 8, 256) ∈ [1, 256]
    23394     %sp_active = %sp < %s_eff
    23396-23399   chunk := (n_keys + s_eff - 1) / s_eff
        (with an `index.assume` upper bound of 2097216 at 23399 — see the
        refuted theorem `chunk1_assume_bound_refuted` below)
    23400-23403   st := min(sp * chunk, n_keys);  en := min(st + chunk, n_keys)
    23418-23507   key loop over [w_low + st, w_low + en); chunks beyond the
                  window compute neg_inf/0/zero
    23508-23512   unconditional write of pm[tok,hd,sp] (lane 0), pl[tok,hd,sp]
                  (lane 0) and po[tok,hd,sp,lane,0] (every lane) for every
                  sp with %sp_active, inside the live-token branch

  `@g_ink_attn_combine` (lines 23518-23656):
    23535     %cS = 256
    23536     %cWIN1 = 1023
    23560-23561   live (same `info` field)
    23564     %pos (same field, same range)
    23566-23574   w_low (textually identical to split's)
    23575-23577   n_keys (textually identical)
    23578-23582   s_eff (textually identical)
    23590-23594   scf.for s in [0, s_eff): reads pm[tok,hd,s], pl[tok,hd,s]
                  and po[tok,hd,s,lane,0], inside the live-token branch

  Both kernels take the same `sliding` launch argument; the program passes
  the same value at each launch pair (e.g. lines 52191/52200).

  Scope: this is config-level arithmetic about the extracted formulas. It is
  NOT a claim that the Loom kernels implement it, and nothing here models
  floating point, LDS, waves or the runtime. The obligation-2 theorems are
  stated for the actual C=256 formula `s_eff = min((n_keys + 7) / 8, 256)`;
  the obligation-3 theorems state set equalities (as `Prop`-valued
  predicates on partial indices, and as functions on `Fin L × Nat` for L
  live rows), not prose. Core Lean only: no `sorry`, no `admit`, no new
  axioms, no `maxHeartbeats` (core prelude 4.36 does not export
  `ExistsUnique` or the `∃!` notation, so a definitionally-equal local copy
  is given here).

  The refutation section at the bottom records the stale `chunk1` assume
  bound (a C=64 residual in the deployed program) and, next to it, the
  corrected bound `n_max + C` that `tools/c2/make_splits.py` now emits for
  every tile count (inkling commit `2baa677`), proved sound for the general
  `C` and for the deployed `C = 256`, and shown not tight (one of slack).
  The same C=64 residual existed in four other kernels of the patched
  family (the `1088`/`1048640`/`1092` bounds); the SWA-path theorems below
  record that the handoff's "legitimate" `1088` was refuted, not legitimate.
-/

namespace WaveTheorem.Campaign

/-! ## The source constants (one per kernel site, same values) -/

/-- `%cS` in the *split* kernel: launch z-grid 23325 and body 23347. -/
def splitS : Nat := 256

/-- `%cS` in the *combine* kernel: 23535. -/
def combineS : Nat := 256

/-- `%cWIN1` in the *split* kernel: 23349. -/
def splitWin1 : Nat := 1023

/-- `%cWIN1` in the *combine* kernel: 23536. -/
def combineWin1 : Nat := 1023

/-- The deployed live-row count range per decode step: 1..16. -/
def liveRowsMax : Nat := 16

theorem splitS_eq_combineS : splitS = combineS := rfl
theorem splitWin1_eq_combineWin1 : splitWin1 = combineWin1 := rfl

/-! ## Unique existence (absent from the core prelude) -/

/-- `∃! x, p x`, definitionally `∃ x, p x ∧ ∀ y, p y → y = x`.  The core
    4.36 prelude exports neither `ExistsUnique` nor the `∃!` notation, so
    the statement is spelled out with this definition. -/
def ExistsUnique {α : Sort u} (p : α → Prop) : Prop :=
  ∃ x, p x ∧ ∀ y, p y → y = x

/-! ## The row formulas, one def per kernel -/

/-- Window low in the *split* kernel (23374-23382):
    `w_low = pos > 1023 ? pos - 1023 : 0` when sliding is on, else 0.
    Written `pos - min pos 1023`, which is the same in both branches:
    `pos ≤ 1023` gives `0 = 0`; `pos > 1023` gives `pos - 1023 = pos - 1023`
    (see `splitWinLow_below`/`splitWinLow_above`). -/
def splitWinLow (pos : Nat) (sliding : Bool) : Nat :=
  if sliding then pos - min pos splitWin1 else 0

/-- Same formula in the *combine* kernel (23566-23574). -/
def combineWinLow (pos : Nat) (sliding : Bool) : Nat :=
  if sliding then pos - min pos combineWin1 else 0

/-- `n_keys = pos - w_low + 1` in the *split* kernel (23383-23385). -/
def splitNKeys (pos : Nat) (sliding : Bool) : Nat := pos - splitWinLow pos sliding + 1

/-- `n_keys` in the *combine* kernel (23575-23577). -/
def combineNKeys (pos : Nat) (sliding : Bool) : Nat := pos - combineWinLow pos sliding + 1

/-- `s_need = (n_keys + 7) / 8` in the *split* kernel (23388-23390). -/
def splitSNeed (n : Nat) : Nat := (n + 7) / 8

/-- `s_need` in the *combine* kernel (23579-23581). -/
def combineSNeed (n : Nat) : Nat := (n + 7) / 8

/-- `s_eff = min(s_need, 256)` in the *split* kernel (23391-23393). -/
def splitSEff (n : Nat) : Nat := min (splitSNeed n) splitS

/-- `s_eff` in the *combine* kernel (23582). -/
def combineSEff (n : Nat) : Nat := min (combineSNeed n) combineS

/-- The min form equals the kernel's select, below the window: with
    sliding on and `pos ≤ 1023`, `w_low = 0` (kernel line 23382's `0`
    branch). -/
theorem splitWinLow_below (pos : Nat) (h : pos ≤ splitWin1) :
    splitWinLow pos true = 0 := by
  dsimp only [splitWinLow]
  rw [Nat.min_eq_left h, Nat.sub_self pos]
  rfl

/-- The min form equals the kernel's select, above the window: with
    sliding on and `1023 < pos`, `w_low = pos - 1023` (kernel line 23381's
    `pos - 1023` branch). -/
theorem splitWinLow_above (pos : Nat) (h : splitWin1 < pos) :
    splitWinLow pos true = pos - splitWin1 := by
  dsimp only [splitWinLow]
  have hmin : min pos splitWin1 = splitWin1 := Nat.min_eq_right (Nat.le_of_lt h)
  rw [hmin]
  rfl

/-- Sliding off: `w_low = 0` (kernel line 23382's outer `0` branch). -/
theorem splitWinLow_off (pos : Nat) : splitWinLow pos false = 0 := by
  dsimp only [splitWinLow]
  rfl

/-! ## Obligation 2: the split geometry, exact-once coverage -/

/-- The chunk size of the split (23396-23397):
    `chunk = (n_keys + s_eff - 1) / s_eff`. -/
def splitChunk (n s : Nat) : Nat := (n + s - 1) / s

/-- `st = min(sp * chunk, n_keys)` (23400-23401). -/
def splitStart (n c sp : Nat) : Nat := min (sp * c) n

/-- `en = min(st + chunk, n_keys)` (23402-23403). -/
def splitEnd (n c sp : Nat) : Nat := min (splitStart n c sp + c) n

/-- The ownership predicate: key `k` (relative index in `[0, n_keys)`) is
    owned by partial `sp` iff `st ≤ k < en`, exactly the key-loop range
    `w_low + st ≤ kp < w_low + en` at 23418-23427 with `w_low` subtracted
    from both sides. -/
def splitOwns (n c sp k : Nat) : Prop :=
  splitStart n c sp ≤ k ∧ k < splitEnd n c sp

/-- `s_eff ≥ 1` whenever there is at least one key: `(n + 7) / 8 ≥ 1` for
    `n ≥ 1`, and the min with 256 keeps it positive.  This is what the
    kernel's `index.assume [range(%s_eff, 1, 256)]` (23392) states. -/
theorem splitSEff_pos (n : Nat) (hn : 0 < n) : 0 < splitSEff n := by
  dsimp only [splitSEff, splitSNeed, splitS]
  have hneed : 0 < (n + 7) / 8 := by
    have hne : (n + 7) / 8 ≠ 0 := by
      intro hzero
      let a := n + 7
      have hd : a = 8 * (a / 8) + a % 8 := (Nat.div_add_mod a 8).symm
      have hq : a / 8 = 0 := by
        dsimp [a] at hzero ⊢
        exact hzero
      rw [hq, Nat.mul_zero, Nat.zero_add] at hd
      have hnum : 8 ≤ a := by omega
      have ha : a < 8 := by
        rw [hd]
        exact Nat.mod_lt a (by decide)
      omega
    exact (Nat.pos_iff_ne_zero).mpr hne
  by_cases hmin256 : (n + 7) / 8 ≤ 256
  · rw [Nat.min_eq_left hmin256]
    exact hneed
  · rw [Nat.min_eq_right (Nat.le_of_lt (Nat.not_le.mp hmin256))]
    decide

/-- `s_eff ≤ 256` for every `n` (the kernel's `range(%s_eff, 1, 256)`
    upper bound, 23392). -/
theorem splitSEff_le_C (n : Nat) : splitSEff n ≤ splitS := by
  dsimp only [splitSEff, splitSNeed, splitS]
  exact Nat.min_le_right _ _

private theorem add_one_mul (n s : Nat) : (n + 1) * s = n * s + s := by
  rw [Nat.add_mul, Nat.one_mul s]

/-- **Ceiling property.**  For `0 < s`, `n ≤ splitChunk n s * s`: the `s`
    chunks of size `splitChunk` cover the whole window (including the
    degenerate `n = 0` case, where both sides are 0).  Proved by the
    quotient/remainder split of `n` over `s`. -/
theorem splitChunk_mul_ge (n s : Nat) (hs : 0 < s) : n ≤ splitChunk n s * s := by
  dsimp only [splitChunk]
  let q := n / s
  let r := n % s
  have hd : n = q * s + r := by
    simpa [q, r, Nat.mul_comm] using (Nat.div_add_mod n s).symm
  by_cases hr : r = 0
  · -- r = 0: (n + s - 1) / s = (q*s + s - 1) / s = q, since s - 1 < s
    have hq : n = q * s := by
      rw [hd, hr, Nat.add_zero]
    have hsublt : s - 1 < s := Nat.sub_lt hs (Nat.succ_pos 0)
    have hnum : q * s + s - 1 = q * s + (s - 1) :=
      Nat.add_sub_assoc (Nat.succ_le_of_lt hs) (q * s)
    have hdiv : (n + s - 1) / s = q := by
      rw [hq, hnum, Nat.add_comm (q * s) (s - 1),
          Nat.add_mul_div_right (s - 1) q hs,
          Nat.div_eq_of_lt hsublt, Nat.zero_add]
    rw [hdiv, hq]
    exact Nat.le_refl (q * s)
  · -- r > 0: (n + s - 1) / s = q + 1, so c * s = (q+1)*s > q*s + r = n
    have hpos : 0 < r := (Nat.pos_iff_ne_zero).mpr hr
    have hrem : r < s := Nat.mod_lt n hs
    have hsublt : r - 1 < s :=
      Nat.lt_trans (Nat.sub_lt hpos (Nat.succ_pos 0)) hrem
    have hdiv : (n + s - 1) / s = q + 1 := by
      -- n + s - 1 = q*s + (r + s - 1) = (q+1)*s + (r - 1), with r - 1 < s
      rw [hd, Nat.add_sub_assoc (Nat.succ_le_of_lt hs) (q * s + r)]
      have hrs : r + s - 1 = (r - 1) + s := by
        have h1 : s + r - 1 = s + (r - 1) := Nat.add_sub_assoc hpos s
        rw [← Nat.add_comm r s, Nat.add_comm s (r - 1)] at h1
        exact h1
      rw [Nat.add_assoc (q * s) r (s - 1),
          ← Nat.add_sub_assoc (Nat.succ_le_of_lt hs) r, hrs,
          ← Nat.add_assoc (q * s) (r - 1) s,
          show q * s + (r - 1) + s = (q + 1) * s + (r - 1) by
            rw [Nat.add_assoc (q * s) (r - 1) s,
                Nat.add_comm (r - 1) s,
                ← Nat.add_assoc (q * s) s (r - 1),
                add_one_mul q s],
          Nat.add_comm ((q + 1) * s) (r - 1),
          Nat.add_mul_div_right (r - 1) (q + 1) hs,
          Nat.div_eq_of_lt hsublt, Nat.zero_add]
    rw [hdiv]
    have hlt : n < (q + 1) * s := by
      calc n = q * s + r := hd
        _ < q * s + s := Nat.add_lt_add_left hrem (q * s)
        _ = (q + 1) * s := (add_one_mul q s).symm
    exact Nat.le_of_lt hlt

/-- **The C=256 partition property (obligation 2).**  For `0 < n`, let
    `s = min((n + 7) / 8, 256)` (the kernel's `s_eff`) and
    `c = (n + s - 1) / s` (the kernel's `chunk`).  Then:

  1. **Exact-once ownership.**  Every key `k < n` is owned by exactly one
     live partial, namely `k / c`: `k / c` is live (`< s`), owns `k`, and
     no other partial with `sp < s` owns it.
  2. **Nothing past the live count.**  Every partial index `sp ≥ s` is
     assigned nothing: its chunk is empty (`splitStart = splitEnd = n`),
     so it touches no key.

    This is the general `s`-parameterised form instantiated at the actual
    C=256 `s_eff`; the port is of the same quotient/remainder pattern the
    kernel's own index arithmetic uses. -/
theorem splitPartition (n : Nat) (hn : 0 < n) :
    let s := splitSEff n
    let c := splitChunk n s
    (∀ k, k < n → k / c < s ∧ splitOwns n c (k / c) k ∧
      ∀ sp, sp < s → splitOwns n c sp k → sp = k / c) ∧
    (∀ sp, sp ≥ s → splitStart n c sp = splitEnd n c sp) := by
  let s := splitSEff n
  let c := splitChunk n s
  have hs : 0 < s := splitSEff_pos n hn
  -- c = (n + s - 1) / s ≥ 1: the numerator is ≥ s (n ≥ 1), so the
  -- quotient cannot be 0
  have hc : 0 < c := by
    dsimp [c]
    have hne : (n + s - 1) / s ≠ 0 := by
      intro hzero
      let a := n + s - 1
      have hd : a = s * (a / s) + a % s := (Nat.div_add_mod a s).symm
      have hq : a / s = 0 := by
        dsimp [a] at hzero ⊢
        exact hzero
      rw [hq, Nat.mul_zero, Nat.zero_add] at hd
      have hnum : s ≤ a := by omega
      have ha : a < s := by
        rw [hd]
        exact Nat.mod_lt a hs
      omega
    exact (Nat.pos_iff_ne_zero).mpr hne
  -- ceiling: the s chunks of size c cover the window
  have hceil : n ≤ c * s := by
    simpa [c] using splitChunk_mul_ge n s hs
  refine ⟨?_, ?_⟩
  · -- exact-once ownership, witness k / c
    intro k hk
    have hkceil : k < c * s := Nat.lt_of_lt_of_le hk hceil
    constructor
    · -- the owner is live: k / c < s
      exact (Nat.not_le).mp (fun hge => by
        have hcs : c * s ≤ k := by
          have h1 : c * s ≤ c * (k / c) := Nat.mul_le_mul_left c hge
          have h2 : c * (k / c) = (k / c) * c := Nat.mul_comm c (k / c)
          have h3 : c * (k / c) ≤ k := by
            rw [h2]
            exact Nat.div_mul_le_self k c
          exact Nat.le_trans h1 h3
        exact (Nat.not_le).mpr hkceil hcs)
    · constructor
      · -- the owner covers k: splitStart ≤ k < splitEnd
        constructor
        · calc splitStart n c (k / c)
              = min ((k / c) * c) n := rfl
          _ ≤ (k / c) * c := Nat.min_le_left ((k / c) * c) n
          _ ≤ k := Nat.div_mul_le_self k c
        · by_cases han : (k / c) * c ≤ n
          · -- splitStart = A: k = A + k%c < A + c, and k < n
            have hmin : splitStart n c (k / c) = (k / c) * c :=
              Nat.min_eq_left han
            have hrem : k % c < c := Nat.mod_lt k hc
            have hdiv : k = (k / c) * c + k % c := by
              have hraw : c * (k / c) + k % c = k := Nat.div_add_mod k c
              rw [Nat.mul_comm c (k / c)] at hraw
              exact hraw.symm
            have hklt : k < (k / c) * c + c := by
              calc k = (k / c) * c + k % c := hdiv
                   _ < (k / c) * c + c := Nat.add_lt_add_left hrem ((k / c) * c)
            have hltmin : k < min ((k / c) * c + c) n := by
              by_cases h : (k / c) * c + c ≤ n
              · rw [Nat.min_eq_left h]
                exact hklt
              · rw [Nat.min_eq_right (Nat.le_of_lt (Nat.not_le.mp h))]
                exact hk
            dsimp [splitEnd]
            rw [hmin]
            exact hltmin
          · -- A > n: splitStart = n, so splitEnd = min (n + c) n = n, and k < n
            have hAgt : n < (k / c) * c := Nat.not_le.mp han
            have hmin : splitStart n c (k / c) = n :=
              Nat.min_eq_right (Nat.le_of_lt hAgt)
            dsimp [splitEnd]
            rw [hmin, Nat.min_eq_right (by omega)]
            exact hk
      · -- uniqueness: a live partial owning k is k / c
        intro sp hsp howns
        have hrem : k % c < c := Nat.mod_lt k hc
        have hdiv : k = (k / c) * c + k % c := by
          have hraw : c * (k / c) + k % c = k := Nat.div_add_mod k c
          rw [Nat.mul_comm c (k / c)] at hraw
          exact hraw.symm
        by_cases hle : sp ≤ k / c
        · by_cases hge : k / c ≤ sp
          · exact Nat.le_antisymm hle hge
          · -- sp < k / c: the partial's whole chunk ends before k
            have hspq : sp < k / c := by omega
            have hsucc : sp + 1 ≤ k / c := Nat.succ_le_of_lt hspq
            have hmul : (sp + 1) * c ≤ (k / c) * c := by
              have h1 : c * (sp + 1) ≤ c * (k / c) := Nat.mul_le_mul_left c hsucc
              have h2 : c * (sp + 1) = (sp + 1) * c := Nat.mul_comm c (sp + 1)
              have h3 : c * (k / c) = (k / c) * c := Nat.mul_comm c (k / c)
              simpa [h2, h3] using h1
            have hspanend : splitEnd n c sp ≤ (k / c) * c := by
              calc splitEnd n c sp
                  = min (splitStart n c sp + c) n := rfl
                _ ≤ splitStart n c sp + c :=
                  Nat.min_le_left (splitStart n c sp + c) n
                _ ≤ sp * c + c :=
                  Nat.add_le_add_right (Nat.min_le_left (sp * c) n) c
                _ = (sp + 1) * c := (add_one_mul sp c).symm
                _ ≤ (k / c) * c := hmul
            exact False.elim ((Nat.not_le.mpr howns.2) (Nat.le_trans hspanend (Nat.div_mul_le_self k c)))
        · -- sp > k / c: sp's chunk starts after k
          have hgt : k / c < sp := Nat.not_le.mp hle
          have hq1 : k / c + 1 ≤ sp := Nat.succ_le_of_lt hgt
          have hmul : (k / c + 1) * c ≤ sp * c := by
            have h1 : c * (k / c + 1) ≤ c * sp := Nat.mul_le_mul_left c hq1
            simpa [show c * (k / c + 1) = (k / c + 1) * c from Nat.mul_comm c (k / c + 1),
                   show c * sp = sp * c from Nat.mul_comm c sp] using h1
          have hspc : k < sp * c := by
            calc k = (k / c) * c + k % c := hdiv
              _ < (k / c) * c + c := Nat.add_lt_add_left hrem ((k / c) * c)
              _ = (k / c + 1) * c := (add_one_mul (k / c) c).symm
              _ ≤ sp * c := hmul
          have hmin : min (sp * c) n ≤ k := by
            simpa [splitStart] using howns.1
          by_cases hsn : sp * c ≤ n
          · have hsc : sp * c ≤ k := by
              simpa [Nat.min_eq_left hsn] using hmin
            exact False.elim ((Nat.not_le.mpr hspc) hsc)
          · have hnle : n ≤ k := by
              simpa [Nat.min_eq_right (Nat.le_of_lt (Nat.not_le.mp hsn))] using hmin
            exact False.elim ((Nat.not_le.mpr hk) hnle)
  · -- nothing past the live count: the chunk is empty
    intro sp hsp
    have hmul : c * s ≤ c * sp := Nat.mul_le_mul_left c hsp
    have hnle : n ≤ c * sp := Nat.le_trans hceil hmul
    have hst : splitStart n c sp = n := by
      dsimp [splitStart]
      rw [Nat.mul_comm sp c, Nat.min_eq_right hnle]
    have hen : splitEnd n c sp = n := by
      dsimp [splitEnd]
      rw [hst, Nat.min_eq_right (by omega)]
    rw [hst, hen]

/-- **Obligation 2, stated.**  For the C=256 geometry, every key
    `k < n_keys` is owned by exactly one live partial `sp < s_eff` — the
    `sp` the kernel's `%sp_active` range admits — and no other.  (Parts
    1 and 2 of `splitPartition` together: the owner is live, it owns the
    key, uniqueness among live partials, and nothing is owned past
    `s_eff`.) -/
theorem splitOwns_unique (n : Nat) (hn : 0 < n) (k : Nat) (hk : k < n) :
    ExistsUnique (fun sp => sp < splitSEff n ∧
      splitOwns n (splitChunk n (splitSEff n)) sp k) := by
  have hp := splitPartition n hn
  let s := splitSEff n
  let c := splitChunk n s
  have hkown : k / c < s ∧ splitOwns n c (k / c) k ∧
      ∀ sp, sp < s → splitOwns n c sp k → sp = k / c :=
    hp.1 k hk
  refine ⟨k / c, ⟨⟨hkown.1, hkown.2.1⟩, ?_⟩⟩
  intro sp hp
  exact hkown.2.2 sp hp.1 hp.2

/-- Contiguity: partial `sp` ends exactly where partial `sp + 1` begins
    (23400-23403: `en(sp) = min(st(sp) + chunk, n) = st(sp + 1)`). -/
theorem splitEnd_eq_splitStart_succ (n c sp : Nat) :
    splitEnd n c sp = splitStart n c (sp + 1) := by
  dsimp only [splitEnd, splitStart]
  by_cases hsn : sp * c ≤ n
  · rw [Nat.min_eq_left hsn]
    have hnext : (sp + 1) * c = sp * c + c := by
      rw [Nat.add_mul, Nat.one_mul c]
    rw [hnext]
  · have hinner : min (sp * c) n = n :=
      Nat.min_eq_right (Nat.le_of_lt (Nat.not_le.mp hsn))
    rw [hinner, Nat.min_eq_right (Nat.le_add_right n c)]
    have hsp1c : n ≤ (sp + 1) * c := by
      have h1 : n ≤ sp * c := Nat.le_of_lt (Nat.not_le.mp hsn)
      have h2 : sp * c ≤ (sp + 1) * c := by
        rw [Nat.add_mul, Nat.one_mul c]
        exact Nat.add_le_add_left (Nat.zero_le c) (sp * c)
      exact Nat.le_trans h1 h2
    rw [Nat.min_eq_right hsp1c]

/-- Non-overlap: two distinct partials never own the same key.  (Stronger
    than obligation 2's uniqueness among live partials: it also covers
    dead partial indices, which own nothing at all.) -/
theorem splitOwns_disjoint (n : Nat) (hn : 0 < n) (sp sp' : Nat) (hne : sp ≠ sp') :
    ¬ ∃ k, k < n ∧
        splitOwns n (splitChunk n (splitSEff n)) sp k ∧
        splitOwns n (splitChunk n (splitSEff n)) sp' k := by
  intro he
  rcases he with ⟨k, hk, hown, hown'⟩
  have hp := splitPartition n hn
  let s := splitSEff n
  let c := splitChunk n s
  -- a partial that owns a key < n is live (its chunk starts before n)
  have hlive : sp < s := by
    have hstle : splitStart n c sp ≤ k := hown.1
    have hstlt : splitStart n c sp < n := by omega
    have hspc_lt : sp * c < n := by
      by_cases hsn : sp * c ≤ n
      · have hmin : splitStart n c sp = sp * c := Nat.min_eq_left hsn
        rw [hmin] at hstlt
        exact hstlt
      · have hmin : splitStart n c sp = n :=
          Nat.min_eq_right (Nat.le_of_lt (Nat.not_le.mp hsn))
        rw [hmin] at hstle
        exact False.elim ((Nat.not_le).mpr hk hstle)
    have hceil : n ≤ c * s := by
      simpa [c, s] using splitChunk_mul_ge n s (splitSEff_pos n hn)
    have hlt : sp * c < c * s := Nat.lt_of_lt_of_le hspc_lt hceil
    -- contrapositive: sp ≥ s would give c*s ≤ c*sp, contradicting sp*c < c*s
    exact (Nat.not_le).mp (fun hge => by
      have h1 : c * s ≤ c * sp := Nat.mul_le_mul_left c hge
      have hlt'' : sp * c < c * sp := Nat.lt_of_lt_of_le hlt h1
      rw [Nat.mul_comm c sp] at hlt''
      exact Nat.lt_irrefl (sp * c) hlt'')
  have hlive' : sp' < s := by
    have hstle' : splitStart n c sp' ≤ k := hown'.1
    have hstlt' : splitStart n c sp' < n := by omega
    have hspc_lt' : sp' * c < n := by
      by_cases hsn : sp' * c ≤ n
      · have hmin : splitStart n c sp' = sp' * c := Nat.min_eq_left hsn
        rw [hmin] at hstlt'
        exact hstlt'
      · have hmin : splitStart n c sp' = n :=
          Nat.min_eq_right (Nat.le_of_lt (Nat.not_le.mp hsn))
        rw [hmin] at hstle'
        exact False.elim ((Nat.not_le).mpr hk hstle')
    have hceil' : n ≤ c * s := by
      simpa [c, s] using splitChunk_mul_ge n s (splitSEff_pos n hn)
    have hlt' : sp' * c < c * s := Nat.lt_of_lt_of_le hspc_lt' hceil'
    -- contrapositive: sp' ≥ s would give c*s ≤ c*sp', contradicting sp'*c < c*s
    exact (Nat.not_le).mp (fun hge => by
      have h1 : c * s ≤ c * sp' := Nat.mul_le_mul_left c hge
      have hlt'' : sp' * c < c * sp' := Nat.lt_of_lt_of_le hlt' h1
      rw [Nat.mul_comm c sp'] at hlt''
      exact Nat.lt_irrefl (sp' * c) hlt'')
  have hsp_eq : sp = k / c := (hp.1 k hk).2.2 sp hlive hown
  have hsp_eq' : sp' = k / c := (hp.1 k hk).2.2 sp' hlive' hown'
  exact hne (hsp_eq.trans hsp_eq'.symm)

/-! ### C=256 boundary facts -/

/-- For `n ≤ 2048`, `s_eff` is not capped: `s_eff = (n + 7) / 8`.  (The cap
    at 256 first bites at `n = 2049`, where `(2049 + 7) / 8 = 257`.) -/
theorem splitSEff_eq_sNeed_of_le_2048 (n : Nat) (hnle : n ≤ 2048) :
    splitSEff n = splitSNeed n := by
  dsimp only [splitSEff, splitSNeed, splitS]
  have hle : (n + 7) / 8 ≤ 256 := by
    have hnot : ¬ 256 < (n + 7) / 8 := by
      intro h256
      have hge : 257 ≤ (n + 7) / 8 := Nat.succ_le_of_lt h256
      have hmul : 8 * 257 ≤ 8 * ((n + 7) / 8) := Nat.mul_le_mul_left 8 hge
      have hdivm : 8 * ((n + 7) / 8) ≤ n + 7 := by
        rw [Nat.mul_comm 8]
        exact Nat.div_mul_le_self (n + 7) 8
      have h2056 : 2056 ≤ n + 7 := Nat.le_trans hmul hdivm
      exact False.elim (by omega)
    exact (Nat.not_lt).mp hnot
  rw [Nat.min_eq_left hle]

/-- For `n ≥ 2049`, `s_eff` is capped: `s_eff = 256`. -/
theorem splitSEff_eq_C_of_ge_2049 (n : Nat) (hn : 2048 < n) :
    splitSEff n = splitS := by
  dsimp only [splitSEff, splitSNeed, splitS]
  have hnot : ¬ (n + 7) / 8 ≤ 256 := by
    intro hle
    let q := (n + 7) / 8
    let r := (n + 7) % 8
    have hd : n + 7 = 8 * q + r := by
      simpa [q, r, Nat.mul_comm] using (Nat.div_add_mod (n + 7) 8).symm
    have hr : r < 8 := Nat.mod_lt (n + 7) (by decide)
    have h8 : n + 7 < 8 * 257 := by
      calc n + 7 = 8 * q + r := hd
        _ ≤ 8 * 256 + r := Nat.add_le_add_right (Nat.mul_le_mul_left 8 hle) r
        _ < 8 * 256 + 8 := Nat.add_lt_add_left hr (8 * 256)
        _ = 8 * 257 := by decide
    exact False.elim (by omega)
  have hge : 256 < (n + 7) / 8 := Nat.lt_of_not_le hnot
  rw [Nat.min_eq_right (Nat.le_of_lt hge)]

/-- Boundary values: the cap switches on exactly between 2048 and 2049. -/
theorem splitSEff_2048 : splitSEff 2048 = 256 := by decide
theorem splitSEff_2049 : splitSEff 2049 = 256 := by decide

/-- For `1 ≤ n ≤ 2048` (the no-cap regime), the chunk size is at most 8:
    `s_eff = (n + 7) / 8` and `(n + s_eff - 1) / s_eff ≤ 8`.  At the full
    2048-key window it is exactly 8 (256 partials × 8 keys). -/
theorem splitChunk_le_8_of_n_le_2048 (n : Nat) (hn : 0 < n) (hnle : n ≤ 2048) :
    splitChunk n (splitSEff n) ≤ 8 := by
  dsimp only [splitChunk, splitSEff, splitSNeed, splitS]
  have hseff : min ((n + 7) / 8) 256 = (n + 7) / 8 := by
    simpa [splitSEff, splitSNeed, splitS] using splitSEff_eq_sNeed_of_le_2048 n hnle
  rw [hseff]
  let s := (n + 7) / 8
  -- n + 7 = 8*s + r with r < 8, so n < 8*s + 1, i.e. n ≤ 8*s, i.e.
  -- n - 1 < 8*s (n ≥ 1)
  let r := (n + 7) % 8
  have hd : n + 7 = 8 * s + r := by
    simpa [s, r, Nat.mul_comm] using (Nat.div_add_mod (n + 7) 8).symm
  have hr : r < 8 := Nat.mod_lt (n + 7) (by decide)
  have hlt8 : n + 7 < s * 8 + 8 := by
    calc n + 7 = 8 * s + r := hd
      _ < 8 * s + 8 := Nat.add_lt_add_left hr (8 * s)
      _ = s * 8 + 8 := by rw [Nat.mul_comm 8 s]
  have hn8 : n ≤ s * 8 := by omega
  have hsub : n - 1 < 8 * s := by
    have hsublt : n - 1 < n := Nat.sub_lt hn (Nat.succ_pos 0)
    have hn8s : n ≤ 8 * s := by simpa [Nat.mul_comm] using hn8
    exact Nat.lt_of_lt_of_le hsublt hn8s
  -- contrapositive: 9 ≤ (n + s - 1) / s would give 8*s ≤ n - 1
  have hcontra : ¬ 9 ≤ (n + s - 1) / s := by
    intro hge9
    have hmul9 : 9 * s ≤ ((n + s - 1) / s) * s := by
      simpa [Nat.mul_comm] using Nat.mul_le_mul_left s hge9
    have hdivm' : ((n + s - 1) / s) * s ≤ n + s - 1 := Nat.div_mul_le_self (n + s - 1) s
    have h9s : 9 * s ≤ n + s - 1 := Nat.le_trans hmul9 hdivm'
    have hn1 : 8 * s ≤ n - 1 := by omega
    exact False.elim (by omega)
  by_cases hle8 : (n + s - 1) / s ≤ 8
  · exact hle8
  · have h8ltq : 8 < (n + s - 1) / s := Nat.not_le.mp hle8
    have h9le : 9 ≤ (n + s - 1) / s := Nat.succ_le_of_lt h8ltq
    exact False.elim (hcontra h9le)

/-- At the full 2048-key window: `s_eff = 256`, `chunk = 8` — the deployed
    steady shape, 256 partials of 8 keys. -/
theorem splitChunk_at_2048 : splitChunk 2048 (splitSEff 2048) = 8 := by decide

/-- Non-vacuity (positive side): the last key of a full 2048-key window
    (relative index 2047) is owned by the last live partial, 255:
    `255 * 8 = 2040 ≤ 2047 < 2048 = min (2040 + 8, 2048)`. -/
theorem splitOwns_2047_by_255 :
    splitOwns 2048 (splitChunk 2048 (splitSEff 2048)) 255 2047 := by
  dsimp only [splitOwns, splitStart, splitEnd, splitChunk, splitSEff, splitSNeed, splitS]
  constructor
  · rw [Nat.min_eq_left (by decide)]
    decide
  · rw [Nat.min_eq_left (by decide), Nat.min_eq_left (by decide)]
    decide

/-! ## Obligation 3: the combine reads what the split wrote -/

/-- The split's *write set* for one row: the partial indices the split
    kernel writes for token position `pos` under sliding flag `sliding`,
    i.e. `sp < s_eff(n_keys(pos))` (23508-23512, gated by 23394). -/
def splitWritePartials (pos : Nat) (sliding : Bool) : Nat → Prop :=
  fun sp => sp < splitSEff (splitNKeys pos sliding)

/-- The combine's *read set* for one row: the partial indices the combine
    kernel reads for token position `pos`, i.e. `sp < s_eff(n_keys(pos))`
    (the `scf.for` bound at 23588-23590). -/
def combineReadPartials (pos : Nat) (sliding : Bool) : Nat → Prop :=
  fun sp => sp < combineSEff (combineNKeys pos sliding)

/-- Step 1 of the agreement chain: the two kernels' `w_low` formulas
    agree on every row (1023 is 1023, per kernel site). -/
theorem splitWinLow_eq_combineWinLow (pos : Nat) (sliding : Bool) :
    splitWinLow pos sliding = combineWinLow pos sliding := by
  cases sliding
  · dsimp only [splitWinLow, combineWinLow]
    rfl
  · dsimp only [splitWinLow, combineWinLow]
    rw [splitWin1_eq_combineWin1]

/-- Step 2: the two kernels' `n_keys` formulas agree on every row. -/
theorem splitNKeys_eq_combineNKeys (pos : Nat) (sliding : Bool) :
    splitNKeys pos sliding = combineNKeys pos sliding := by
  cases sliding
  · dsimp only [splitNKeys, combineNKeys]
    rfl
  · dsimp only [splitNKeys, combineNKeys]
    rw [splitWinLow_eq_combineWinLow pos true]

/-- Step 3: the two kernels' `s_eff` formulas agree on every row. -/
theorem splitSEff_eq_combineSEff (pos : Nat) (sliding : Bool) :
    splitSEff (splitNKeys pos sliding) = combineSEff (combineNKeys pos sliding) := by
  dsimp only [splitSEff, combineSEff, splitSNeed, combineSNeed]
  rw [splitNKeys_eq_combineNKeys pos sliding, splitS_eq_combineS]

/-- **Obligation 3, per row.**  For every row position `pos`, sliding flag
    `sliding` and partial index `sp`: the combine reads partial `sp` for
    that row iff the split wrote partial `sp` for that row.  (A `Nat`
    set equality in predicate form, not prose.) -/
theorem rowReadEqWrite (pos : Nat) (sliding : Bool) (sp : Nat) :
    combineReadPartials pos sliding sp ↔ splitWritePartials pos sliding sp := by
  dsimp only [combineReadPartials, splitWritePartials]
  rw [splitSEff_eq_combineSEff pos sliding]

/-- The same, as a function equality (one row). -/
theorem rowReadEqWrite_sets (pos : Nat) (sliding : Bool) :
    combineReadPartials pos sliding = splitWritePartials pos sliding := by
  ext sp
  exact rowReadEqWrite pos sliding sp

/-- The split's *write set for L live rows*: the union, over the rows, of
    the per-row write sets — a pair `(row, sp)` is in it iff `sp` is in
    that row's per-row write set. -/
def splitWriteSet (L : Nat) (pos : Fin L → Nat) (sliding : Bool) :
    (Fin L × Nat) → Prop :=
  fun ⟨i, sp⟩ => splitWritePartials (pos i) sliding sp

/-- The combine's *read set for L live rows*: the partials it reads, over
    the L rows, per the `scf.for` bound. -/
def combineReadSet (L : Nat) (pos : Fin L → Nat) (sliding : Bool) :
    (Fin L × Nat) → Prop :=
  fun ⟨i, sp⟩ => combineReadPartials (pos i) sliding sp

/-- **Obligation 3, parameterised.**  For any live-row count `L` (in
    particular `1 ≤ L ≤ 16`, the deployed decode range), the combine's
    read set over the L rows equals the union of the split's write sets
    over those rows. -/
theorem readSet_eq_writeSet (L : Nat) (pos : Fin L → Nat) (sliding : Bool) :
    combineReadSet L pos sliding = splitWriteSet L pos sliding := by
  ext p
  cases p with
  | mk i sp =>
    exact rowReadEqWrite (pos i) sliding sp

/-- The sixteen cases of the deployed live-row range `1..16`. -/
theorem readSet_eq_writeSet_L1 (pos : Fin 1 → Nat) (sliding : Bool) :
    combineReadSet 1 pos sliding = splitWriteSet 1 pos sliding :=
  readSet_eq_writeSet 1 pos sliding

theorem readSet_eq_writeSet_L2 (pos : Fin 2 → Nat) (sliding : Bool) :
    combineReadSet 2 pos sliding = splitWriteSet 2 pos sliding :=
  readSet_eq_writeSet 2 pos sliding

theorem readSet_eq_writeSet_L3 (pos : Fin 3 → Nat) (sliding : Bool) :
    combineReadSet 3 pos sliding = splitWriteSet 3 pos sliding :=
  readSet_eq_writeSet 3 pos sliding

theorem readSet_eq_writeSet_L4 (pos : Fin 4 → Nat) (sliding : Bool) :
    combineReadSet 4 pos sliding = splitWriteSet 4 pos sliding :=
  readSet_eq_writeSet 4 pos sliding

theorem readSet_eq_writeSet_L5 (pos : Fin 5 → Nat) (sliding : Bool) :
    combineReadSet 5 pos sliding = splitWriteSet 5 pos sliding :=
  readSet_eq_writeSet 5 pos sliding

theorem readSet_eq_writeSet_L6 (pos : Fin 6 → Nat) (sliding : Bool) :
    combineReadSet 6 pos sliding = splitWriteSet 6 pos sliding :=
  readSet_eq_writeSet 6 pos sliding

theorem readSet_eq_writeSet_L7 (pos : Fin 7 → Nat) (sliding : Bool) :
    combineReadSet 7 pos sliding = splitWriteSet 7 pos sliding :=
  readSet_eq_writeSet 7 pos sliding

theorem readSet_eq_writeSet_L8 (pos : Fin 8 → Nat) (sliding : Bool) :
    combineReadSet 8 pos sliding = splitWriteSet 8 pos sliding :=
  readSet_eq_writeSet 8 pos sliding

theorem readSet_eq_writeSet_L9 (pos : Fin 9 → Nat) (sliding : Bool) :
    combineReadSet 9 pos sliding = splitWriteSet 9 pos sliding :=
  readSet_eq_writeSet 9 pos sliding

theorem readSet_eq_writeSet_L10 (pos : Fin 10 → Nat) (sliding : Bool) :
    combineReadSet 10 pos sliding = splitWriteSet 10 pos sliding :=
  readSet_eq_writeSet 10 pos sliding

theorem readSet_eq_writeSet_L11 (pos : Fin 11 → Nat) (sliding : Bool) :
    combineReadSet 11 pos sliding = splitWriteSet 11 pos sliding :=
  readSet_eq_writeSet 11 pos sliding

theorem readSet_eq_writeSet_L12 (pos : Fin 12 → Nat) (sliding : Bool) :
    combineReadSet 12 pos sliding = splitWriteSet 12 pos sliding :=
  readSet_eq_writeSet 12 pos sliding

theorem readSet_eq_writeSet_L13 (pos : Fin 13 → Nat) (sliding : Bool) :
    combineReadSet 13 pos sliding = splitWriteSet 13 pos sliding :=
  readSet_eq_writeSet 13 pos sliding

theorem readSet_eq_writeSet_L14 (pos : Fin 14 → Nat) (sliding : Bool) :
    combineReadSet 14 pos sliding = splitWriteSet 14 pos sliding :=
  readSet_eq_writeSet 14 pos sliding

theorem readSet_eq_writeSet_L15 (pos : Fin 15 → Nat) (sliding : Bool) :
    combineReadSet 15 pos sliding = splitWriteSet 15 pos sliding :=
  readSet_eq_writeSet 15 pos sliding

theorem readSet_eq_writeSet_L16 (pos : Fin 16 → Nat) (sliding : Bool) :
    combineReadSet 16 pos sliding = splitWriteSet 16 pos sliding :=
  readSet_eq_writeSet 16 pos sliding

/-! ### The kernel-faithful step form (dead rows included) -/

/-- A decode step as the kernels see it: `tokens` rows (the grid z-dim is
    over sessions × heads × tokens, flattened to a token axis here), each
    with a position and a live flag from `info[tok, 2]`, and the sliding
    launch argument. -/
structure Step where
  tokens : Nat
  pos : Fin tokens → Nat
  live : Fin tokens → Bool
  sliding : Bool

/-- The number of live rows in a step: `List.ofFn` of the live flags,
    counted at `true` (the `n` count of the `1..16` decode range). -/
def liveCount (st : Step) : Nat := (List.ofFn st.live).count true

/-- The split's write set over the whole step: the rows it touches are
    exactly the live ones (both kernels gate on the same flag, 23361 vs
    23560). -/
def splitWriteSetStep (st : Step) : Fin st.tokens × Nat → Prop :=
  fun ⟨tok, sp⟩ => st.live tok = true ∧
    splitWritePartials (st.pos tok) st.sliding sp

/-- The combine's read set over the whole step. -/
def combineReadSetStep (st : Step) : Fin st.tokens × Nat → Prop :=
  fun ⟨tok, sp⟩ => st.live tok = true ∧
    combineReadPartials (st.pos tok) st.sliding sp

/-- **Obligation 3, kernel-faithful.**  For every step — any number of
    live rows `L = liveCount st` (in the deployment `1 ≤ L ≤ 16`) and any
    pattern of dead rows — the combine's read set equals the union of the
    split's write sets.  Dead rows contribute nothing to either side, so
    the statement does not depend on `liveCount st` at all. -/
theorem readSetStep_eq_writeSetStep (st : Step) :
    combineReadSetStep st = splitWriteSetStep st := by
  ext p
  cases p with
  | mk tok sp =>
    dsimp only [combineReadSetStep, splitWriteSetStep]
    exact ⟨fun h => ⟨h.1, (rowReadEqWrite (st.pos tok) st.sliding sp).mp h.2⟩,
          fun h => ⟨h.1, (rowReadEqWrite (st.pos tok) st.sliding sp).mpr h.2⟩⟩

/-! ## Refutation: the stale `chunk1` assume bound -/

/-- The value the split kernel names `%chunk1` (23396-23397):
    `chunk1 = n_keys + s_eff - 1`, the numerator of the chunk division. -/
def chunk1 (n s : Nat) : Nat := n + s - 1

/-- **Refuted annotation.**  Line 23399 of the deployed program carries
    `index.assume %chunk1 [range(%chunk1, 1, 2097216)]`, i.e. the claim
    `chunk1 ≤ 2097216` for the C=256 kernel.  The bound is the C=64
    residual: for C=64 the maximum is `2097152 + 64 - 1 = 2097215 ≤
    2097216` (tight, see `chunk1_bound_tight_at_c64`), but `make_splits.py`
    re-parameterised C to 256 without updating it.  At the maximum context
    (`n_keys = 2097152`, `pos = 2097151` with sliding off), the C=256
    `s_eff = 256`, so `chunk1 = 2097152 + 256 - 1 = 2097407 > 2097216`.
    The runtime value is correct; only the proof-side bound is stale.  This
    is the obligation-1 (textual strictness) finding, recorded as a
    machine-checked witness rather than forced behind a hypothesis; it does
    not affect obligations 2-3, which use the formulas, not the assume.
    The corrected generator now emits `n_max + C` per path — see
    `chunk1_bound_general` and `chunk1_bound_corrected` below. -/
theorem chunk1_assume_bound_refuted :
    chunk1 2097152 (splitSEff 2097152) > 2097216 := by
  decide

/-- The violation is not a single point: every `n_keys` in
    `[2096962, 2097152]` exceeds the stated bound (there
    `s_eff = 256`, and `n + 256 - 1 > 2097216` iff `n ≥ 2096962`). -/
theorem chunk1_bound_violated (n : Nat) (hn : 2096962 ≤ n) (hnmax : n ≤ 2097152) :
    chunk1 n (splitSEff n) > 2097216 := by
  have hseff : splitSEff n = 256 := by
    simpa [splitS] using splitSEff_eq_C_of_ge_2049 n (by omega)
  rw [hseff, chunk1]
  omega

/-- The same bound *was* correct for the C=64 base kernel: with `s_eff ≤ 64`
    the maximum is `2097152 + 64 - 1 = 2097215 ≤ 2097216`. -/
theorem chunk1_bound_tight_at_c64 : 2097152 + 64 - 1 ≤ 2097216 := by
  decide

/-! ## Corrected bound: `n_max + C` (make_splits fix) -/

/-- The corrected upper bound that `tools/c2/make_splits.py` (commit
    `2baa677`) emits for a path whose `n_keys` is bounded by `n_max` and
    whose tile count is `C`: `n_max + C`.  One of slack over the true
    maximum `n_max + C - 1`; the slack is the base's own convention (the
    C=64 base emitted `n_max + 64` for a true maximum of `n_max + 64 - 1`)
    and is what keeps the C=64 output byte-identical to the pinned base. -/
def chunk1Bound (nmax C : Nat) : Nat := nmax + C

/-- **Corrected bound, general tile count.**  For every tile count `C` and
    every `n_keys ≤ n_max`, with `s_eff = min((n_keys + 7) / 8, C)` (the
    kernel formula with `%cS` set to the tile count actually in force), the
    chunk numerator satisfies `chunk1 n s_eff ≤ n_max + C`:
    `s_eff ≤ C` (the min), `n_keys ≤ n_max`, and the `- 1` only helps. -/
theorem chunk1_bound_general (n nmax C : Nat) (hnmax : n ≤ nmax) :
    chunk1 n (min (splitSNeed n) C) ≤ nmax + C := by
  dsimp only [chunk1]
  have hs : min (splitSNeed n) C ≤ C := Nat.min_le_right _ _
  calc n + min (splitSNeed n) C - 1
      ≤ n + min (splitSNeed n) C := Nat.sub_le (n + min (splitSNeed n) C) 1
      _ ≤ n + C := Nat.add_le_add_left hs n
      _ ≤ nmax + C := Nat.add_le_add_right hnmax C

/-- **Corrected bound, deployed C = 256.**  The corrected generator emits
    `2097152 + 256 = 2097408` on the split path; every legal `n_keys`
    (`1..2097152`) satisfies `chunk1 ≤ 2097408`.  The stale `2097216`
    bound is covered iff `n_keys ≤ 2096961`; the corrected bound removes
    the violation band `2096962..2097152` entirely. -/
theorem chunk1_bound_corrected (n : Nat) (hnmax : n ≤ 2097152) :
    chunk1 n (splitSEff n) ≤ chunk1Bound 2097152 256 := by
  simpa [chunk1Bound, splitSEff, splitS] using
    chunk1_bound_general n 2097152 256 hnmax

/-- **Tight maximum at the deployed C.**  The exact maximum of
    `chunk1 n (splitSEff n)` over the legal range `n ≤ 2097152` is
    `2097152 + 256 - 1 = 2097407`: `s_eff ≤ 256` and `n ≤ 2097152` give
    the upper bound, and it is attained at `n = 2097152` (see
    `chunk1_at_max_deployed`).  So the corrected emitted bound `2097408`
    is **sound, not tight**: it carries exactly one of slack, the base's
    convention. -/
theorem chunk1_max_deployed (n : Nat) (hnmax : n ≤ 2097152) :
    chunk1 n (splitSEff n) ≤ 2097152 + 256 - 1 := by
  by_cases hn : 0 < n
  · have hs : splitSEff n ≤ 256 := splitSEff_le_C n
    dsimp only [chunk1]
    have hsp : 1 ≤ splitSEff n := Nat.succ_le_of_lt (splitSEff_pos n hn)
    rw [Nat.add_sub_assoc hsp n]
    calc n + (splitSEff n - 1)
        ≤ n + (256 - 1) := Nat.add_le_add_left (Nat.sub_le_sub_right hs 1) n
        _ ≤ 2097152 + (256 - 1) := Nat.add_le_add_right hnmax (256 - 1)
        _ = 2097152 + 256 - 1 := by decide
  · have hzero : n = 0 := by omega
    subst n
    dsimp only [chunk1, splitSEff, splitSNeed, splitS]
    decide

/-- The maximum is attained at the maximum context: at `n_keys = 2097152`
    (sliding off, `pos = 2097151`), `s_eff = 256` and
    `chunk1 = 2097152 + 256 - 1 = 2097407`. -/
theorem chunk1_at_max_deployed : chunk1 2097152 (splitSEff 2097152) = 2097407 := by
  decide

/-- **Not tight, stated.**  The corrected bound `2097408` strictly exceeds
    the true maximum `2097407`: one of slack, never less. -/
theorem chunk1_bound_corrected_not_tight :
    chunk1 2097152 (splitSEff 2097152) < chunk1Bound 2097152 256 := by
  rw [chunk1_at_max_deployed, chunk1Bound]
  decide

/-! ### The SWA path: the same C=64 residual the handoff called legitimate -/

/-- The SWA split kernel carries the identical error one path down:
    `range(%chunk1_raw, 1, 1088)` with `1088 = 1024 + 64` and
    `n_keys ≤ 1024`.  At the deployed C = 256 the tile cap no longer bites
    (`s_eff = (n + 7) / 8 ≤ 128`), so `chunk1 = n + (n + 7) / 8 - 1`
    exceeds `1088` for `n_keys` in `969..1024` (at `n = 968` it is
    exactly `1088`; the handoff's 2026-11-27 note that this bound is
    "legitimate" and "not the same residual" is refuted by this theorem —
    it is the same residual, one path smaller). -/
theorem chunk1_swa_bound_refuted (n : Nat) (hn : 969 ≤ n) (hnmax : n ≤ 1024) :
    chunk1 n (splitSEff n) > 1088 := by
  have hnum : n + 7 ≤ 1024 + 7 := Nat.add_le_add_right hnmax 7
  have hle128 : (n + 7) / 8 ≤ 128 := by
    calc (n + 7) / 8 ≤ (1024 + 7) / 8 := Nat.div_le_div_right hnum
      _ = 128 := by decide
  have hseff : splitSEff n = (n + 7) / 8 := by
    dsimp only [splitSEff, splitSNeed, splitS]
    rw [Nat.min_eq_left (by
      calc (n + 7) / 8 ≤ 128 := hle128
        _ ≤ 256 := by decide)]
  rw [hseff, chunk1]
  have hnum2 : 969 + 7 ≤ n + 7 := by omega
  have hneed122 : 122 ≤ (n + 7) / 8 := by
    calc 122 = (969 + 7) / 8 := by decide
      _ ≤ (n + 7) / 8 := Nat.div_le_div_right hnum2
  have hsum : 1091 ≤ n + (n + 7) / 8 := by
    calc 1091 = 969 + 122 := by decide
      _ ≤ n + 122 := Nat.add_le_add_right hn 122
      _ ≤ n + (n + 7) / 8 := Nat.add_le_add_left hneed122 n
  calc 1088 < 1090 := by decide
    _ = 1091 - 1 := by decide
    _ ≤ n + (n + 7) / 8 - 1 := Nat.sub_le_sub_right hsum 1

/-- On the SWA path the tile cap never bites below the deployed C:
    for `n ≤ 1024`, `(n + 7) / 8 ≤ 128`, so `s_eff = (n + 7) / 8`. -/
theorem splitSEff_le_128_of_n_le_1024 (n : Nat) (hnmax : n ≤ 1024) :
    splitSEff n ≤ 128 := by
  dsimp only [splitSEff, splitSNeed, splitS]
  have hnum : n + 7 ≤ 1024 + 7 := Nat.add_le_add_right hnmax 7
  calc min ((n + 7) / 8) 256
      ≤ (n + 7) / 8 := Nat.min_le_left _ _
    _ ≤ (1024 + 7) / 8 := Nat.div_le_div_right hnum
    _ = 128 := by decide

/-- **Corrected bound, SWA path, deployed C = 256.**  The corrected
    generator emits `1024 + 256 = 1280` there; every legal `n_keys`
    (`1..1024`) satisfies `chunk1 ≤ 1280`. -/
theorem chunk1_bound_corrected_swa (n : Nat) (hnmax : n ≤ 1024) :
    chunk1 n (splitSEff n) ≤ chunk1Bound 1024 256 := by
  simpa [chunk1Bound, splitSEff, splitS] using
    chunk1_bound_general n 1024 256 hnmax

/-- **Tight maximum on the SWA path.**  The exact maximum is
    `1024 + 128 - 1 = 1151` (attained at `n = 1024`, where
    `s_eff = (1024 + 7) / 8 = 128`): the emitted `1280` is sound with
    slack `129`, because the cap `256` is above the path's own ceiling
    `128` — the `n_max + C` form is uniform and still correct. -/
theorem chunk1_max_swa_deployed (n : Nat) (hnmax : n ≤ 1024) :
    chunk1 n (splitSEff n) ≤ 1024 + 128 - 1 := by
  by_cases hn : 0 < n
  · have hs : splitSEff n ≤ 128 := splitSEff_le_128_of_n_le_1024 n hnmax
    dsimp only [chunk1]
    have hsp : 1 ≤ splitSEff n := Nat.succ_le_of_lt (splitSEff_pos n hn)
    rw [Nat.add_sub_assoc hsp n]
    calc n + (splitSEff n - 1)
        ≤ n + (128 - 1) := Nat.add_le_add_left (Nat.sub_le_sub_right hs 1) n
        _ ≤ 1024 + (128 - 1) := Nat.add_le_add_right hnmax (128 - 1)
        _ = 1024 + 128 - 1 := by decide
  · have hzero : n = 0 := by omega
    subst n
    dsimp only [chunk1, splitSEff, splitSNeed, splitS]
    decide

/-- The SWA-path maximum is attained at `n = 1024`:
    `1024 + 128 - 1 = 1151`. -/
theorem chunk1_max_swa : chunk1 1024 (splitSEff 1024) = 1151 := by
  decide

end WaveTheorem.Campaign
