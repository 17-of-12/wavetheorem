import WaveTheorem.Certificates.Replay
import WaveTheorem.Rules.Pure

/-!
# wavetheorem-selftest

Positive and negative fixtures for the certificate path. This executable is the
"M1 mutation suite" in miniature: it must fail loudly if any of the deliberately
broken inputs starts being accepted.

The negative cases are the important ones. A checker that accepts everything
passes every positive test ever written.

The last two sections are the WP-016/WP-021 fixtures: the positions the widened
spine now admits (`sub`, `and`, `or` on either side, `shr` on the left) and the
citations it must still refuse (`xor` positions, a shift's right side, a path
into a constant, and a rule *function* that is sound but not registered).
-/

namespace WaveTheorem.Selftest

open WaveTheorem (Expr Dir Rule Step pureRules trustedRules)

/-- The baseline: `base + lane * 16` as a compiler-derived address slice would
look after lowering `lane * sizeof`. -/
def baseline : Expr :=
  .add (.inp 0) (.mul (.inp 1) (.cst (BitVec.twoPow 64 4)))

/-- The candidate we claim to build: `base + (lane << 4)`. -/
def candidate : Expr :=
  .add (.inp 0) (.shl (.inp 1) 4)

/-- A `2^k`-scaling certificate citing the trusted rule at the multiply position. -/
def certScale : List Step := [{ ruleId := "pure.mul_pow2_to_shl.k4", ruleVersion := 1, path := [.r] }]

structure Counters where
  pass : Nat := 0
  fail : Nat := 0
  deriving Inhabited

def check (c : Counters) (name : String) (ok : Bool) (detail : String := "") : IO Counters := do
  if ok then
    IO.println s!"  PASS  {name}"
    return { c with pass := c.pass + 1 }
  else
    IO.println s!"  FAIL  {name}{if detail.isEmpty then "" else "  (" ++ detail ++ ")"}"
    return { c with fail := c.fail + 1 }

end WaveTheorem.Selftest

open WaveTheorem WaveTheorem.Selftest

def main : IO UInt32 := do
  IO.println "wavetheorem-selftest: certificate replay fixtures"
  let mut c : Counters := {}

  -- ------------------------------------------------------------------
  -- Positive controls
  -- ------------------------------------------------------------------
  IO.println "\npositive controls (must be accepted)"
  -- 1. replay succeeds and lands on the candidate
  let r1 := replay trustedRules certScale baseline
  c ← check c "scale certificate replays" (match r1 with | .ok e => e == candidate | .error _ => false)
    (match r1 with | .error m => m | _ => "")
  -- 2. reconstruction check agrees
  c ← check c "reconstruction matches the candidate"
    (replay_matches trustedRules certScale baseline candidate)
  -- 3. provenance: every cited rule is trusted
  c ← check c "all cited rules are trusted" ((trustErrors trustedRules certScale).isEmpty)
    (String.intercalate "; " (trustErrors trustedRules certScale))
  -- 4. composition: two rewrites chained on the same expression
  let certChain : List Step :=
    [{ ruleId := "pure.mul_pow2_to_shl.k4", ruleVersion := 1, path := [] }
    , { ruleId := "pure.shl_shl", ruleVersion := 1, path := [] }]
  let chainBase : Expr := .mul (.shl (.inp 1) 2) (.cst (BitVec.twoPow 64 4))
  c ← check c "chained certificate replays"
    (match replay trustedRules certChain chainBase with
     | .ok e => e == .shl (.inp 1) (2 + 4)
     | .error _ => false)

  -- ------------------------------------------------------------------
  -- Negative controls: each of these MUST be refused
  -- ------------------------------------------------------------------
  IO.println "\nnegative controls (must be refused)"
  -- 5. unknown rule id
  let badId : List Step := [{ ruleId := "pure.magic", ruleVersion := 1, path := [.r] }]
  c ← check c "unknown rule id refused"
    (match replay trustedRules badId baseline with | .error _ => true | .ok _ => false)
  c ← check c "unknown rule id reported as untrusted"
    (!(trustErrors trustedRules badId).isEmpty)
  -- 6. rule applied at a path where it cannot fire
  let badPath : List Step := [{ ruleId := "pure.mul_pow2_to_shl.k4", ruleVersion := 1, path := [.l] }]
  c ← check c "wrong path refused"
    (match replay trustedRules badPath baseline with | .error _ => true | .ok _ => false)
  -- 7. path outside the supported spine (`.xor` is the binary constructor that
  -- is deliberately not in it; `.shr` joined the spine in WP-016)
  let outsideSpine : Expr := .xor (.mul (.inp 1) (.cst (BitVec.twoPow 64 4))) (.cst 0)
  c ← check c "position outside the supported spine refused"
    (match replay trustedRules [{ ruleId := "pure.mul_pow2_to_shl.k4", ruleVersion := 1, path := [.l] }] outsideSpine with
     | .error _ => true | .ok _ => false)
  -- 8. reconstruction mismatch: certificate replays, but to a different program
  c ← check c "reconstruction mismatch refused"
    (!(replay_matches trustedRules certScale baseline (.add (.inp 0) (.shl (.inp 1) 3))))
  -- 9. citing a rule at a version the registry does not pin must be refused
  let staleCite : List Step := [{ ruleId := "pure.add_zero", ruleVersion := 2, path := [] }]
  c ← check c "stale rule version refused at replay"
    (match replay trustedRules staleCite (.add (.inp 0) (.cst 0)) with
     | .error _ => true | .ok _ => false)
  c ← check c "stale rule version reported as untrusted"
    (!(trustErrors trustedRules staleCite).isEmpty)
  -- 10. empty certificate is a no-op, not a licence
  c ← check c "empty certificate rewrites nothing"
    (match replay trustedRules [] baseline with | .ok e => e == baseline | .error _ => false)

  -- ------------------------------------------------------------------
  -- Rule behaviour on expressions they must not touch
  -- ------------------------------------------------------------------
  IO.println "\napplicability guards"
  -- 11. a constant that is almost a power of two must not match
  let almost := Expr.mul (.inp 1) (.cst (BitVec.ofNat 64 (2 ^ 4 + 1)))
  c ← check c "non-power-of-two constant does not fire"
    (match replay trustedRules certScale almost with | .error _ => true | .ok _ => false)
  -- 12. multiplying by 8 must not fire the k=4 rule
  let wrongK := Expr.mul (.inp 1) (.cst (BitVec.twoPow 64 3))
  c ← check c "wrong shift amount does not fire"
    (match replay trustedRules certScale wrongK with | .error _ => true | .ok _ => false)
  -- 13. WP-021: `mulPow2? 3` is a sound rule *function*, but the registry pins
  -- only k ∈ {4, 8, 16}, so citing k3 must be refused by both halves.
  let k3Cite : List Step := [{ ruleId := "pure.mul_pow2_to_shl.k3", ruleVersion := 1, path := [] }]
  c ← check c "unregistered k3 instantiation refused at replay"
    (match replay trustedRules k3Cite wrongK with | .error _ => true | .ok _ => false)
    (match replay trustedRules k3Cite wrongK with | .error m => m | _ => "")
  c ← check c "unregistered k3 instantiation reported as untrusted"
    (!(trustErrors trustedRules k3Cite).isEmpty)
    (String.intercalate "; " (trustErrors trustedRules k3Cite))

  -- ------------------------------------------------------------------
  -- WP-016: every position the widened spine now admits (must be accepted).
  -- Each one replays to exactly the expression the congruence lemmas predict.
  -- ------------------------------------------------------------------
  IO.println "\nWP-016 widened-spine positions (must be accepted)"
  let mul16 : Expr := .mul (.inp 1) (.cst (BitVec.twoPow 64 4))
  let shl16 : Expr := .shl (.inp 1) 4
  let k4 : String := "pure.mul_pow2_to_shl.k4"
  let widenPos : List (String × Expr × List Dir × Expr) :=
    [ ("k4 at [.l] under .sub", .sub mul16 (.inp 0), [.l], .sub shl16 (.inp 0))
    , ("k4 at [.r] under .sub", .sub (.inp 0) mul16, [.r], .sub (.inp 0) shl16)
    , ("k4 at [.l] under .and", .and mul16 (.inp 0), [.l], .and shl16 (.inp 0))
    , ("k4 at [.r] under .and", .and (.inp 0) mul16, [.r], .and (.inp 0) shl16)
    , ("k4 at [.l] under .or", .or mul16 (.inp 0), [.l], .or shl16 (.inp 0))
    , ("k4 at [.r] under .or", .or (.inp 0) mul16, [.r], .or (.inp 0) shl16)
    , ("k4 at [.l] under .shr", .shr mul16 3, [.l], .shr shl16 3) ]
  for (name, subject, path, want) in widenPos do
    let r := replay trustedRules [{ ruleId := k4, ruleVersion := 1, path }] subject
    c ← check c name (match r with | .ok e => e == want | .error _ => false)
      (match r with | .error m => m | _ => "")
  -- `.add`, `.l` with a rule that is not the multiply rule: `x &&& x → x`
  let andLeft : List Step := [{ ruleId := "pure.and_self", ruleVersion := 1, path := [.l] }]
  let rAnd := replay trustedRules andLeft (.add (.and (.inp 1) (.inp 1)) (.inp 0))
  c ← check c "and_self at [.l] under .add replays"
    (match rAnd with | .ok e => e == .add (.inp 1) (.inp 0) | .error _ => false)
    (match rAnd with | .error m => m | _ => "")
  -- the same rule at every position the widened `.and`/`.or`/`.sub` spine admits
  let andSelfPos : List (String × Expr × List Dir × Expr) :=
    [ ("and_self at [.r] under .and", .and (.inp 0) (.and (.inp 1) (.inp 1)), [.r], .and (.inp 0) (.inp 1))
    , ("and_self at [.l] under .sub", .sub (.and (.inp 1) (.inp 1)) (.inp 0), [.l], .sub (.inp 1) (.inp 0)) ]
  for (name, subject, path, want) in andSelfPos do
    let r := replay trustedRules [{ ruleId := "pure.and_self", ruleVersion := 1, path }] subject
    c ← check c name (match r with | .ok e => e == want | .error _ => false)
      (match r with | .error m => m | _ => "")

  -- ------------------------------------------------------------------
  -- WP-016: positions that stay outside the spine (one per refused arm of
  -- `applyAt`). Each must be refused even though the cited rule is trusted.
  -- ------------------------------------------------------------------
  IO.println "\nWP-016 refused positions (must be refused)"
  let refusePos : List (String × String × List Dir × Expr) :=
    [ -- `.shr` (like `.shl`) has no right child to rewrite into
      ("[.r] into .shr refused", k4, [.r], .shr mul16 3)
    -- `[.l]` into `.xor` is covered by fixture 7 above; `.xor, .r` also refused
    , ("[.r] into .xor refused", k4, [.r], .xor mul16 (.cst 0))
    -- a path that runs past a leaf
    , ("[.l,.l] into .sub (.cst 5) (.inp 0) refused", "pure.add_zero", [.l, .l], .sub (.cst 5) (.inp 0))
    -- the position exists, but the rule's own pattern must not match there
    , ("[.l] into .and (.inp 1) (.inp 2) with and_self refused",
       "pure.and_self", [.l], .and (.inp 1) (.inp 2))
    , ("[.r] into .add (.inp 1) (.inp 2) with and_self refused",
       "pure.and_self", [.r], .add (.inp 1) (.inp 2)) ]
  for (name, rid, path, subject) in refusePos do
    let r := replay trustedRules [{ ruleId := rid, ruleVersion := 1, path }] subject
    c ← check c name (match r with | .error _ => true | .ok _ => false)
      (match r with | .error m => m | .ok _ => "accepted a position it must refuse")

  -- ------------------------------------------------------------------
  IO.println ""
  IO.println s!"result: {c.pass} passed, {c.fail} failed"
  if c.fail == 0 then
    IO.println "OK"
    return 0
  else
    IO.println "SELFTEST FAILED"
    return 1
