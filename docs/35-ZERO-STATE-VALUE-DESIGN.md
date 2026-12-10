---
status: reference
owner: proofs
---

# Zero-state value half — the proof structure, worked out

The structural half of `kernels/g_dsp_zero_state` is done (bounds, coverage, race freedom; certificate 18.6 s, axioms
within the allowed set). What is missing is the **value** claim: that the extracted output equals the specification.
This note is the design; it exists because the obvious route does not close and the reason is worth recording.

## Why the obvious route times out

`extract layout (finalState ...) = some (spec ...)` by `rfl`/`decide` over the whole launch costs more than 200,000
heartbeats and times out. The cost is not the 256 lanes; it is that the final memory is a **256-deep if-chain**
(sixteen nested updates over the same buffer), so evaluating the extraction walks the chain per cell — and on top of
that every `converged` check in the run is a `List.all` over 256 threads. Direct evaluation is the wrong instrument.

## The invariant that makes each step constant

The single fact that collapses the problem: **every store in this shape writes the same literal**. So the memory after
`k` threads is not a chain but one `if`:

```lean
def fillRegion (buffer k : Nat) (l : Location) : Bool :=
  l.space = .global && l.owner == 0 && l.buffer == buffer && l.offset < k

def fillState (base s : State α) (buffer k : Nat) (v : α) : Prop :=
  s.memory = fun l => if fillRegion buffer k l then some v else base.memory l ∧
  s.pc     = fun t => if t < k then 1 else 0
```

Memory plus pc is all the invariant needs: memory for the value claim, pc so each lane is known fresh at its turn and
each `converged` check can be answered without enumerating threads. Nothing else in the state matters to the claim, so
the invariant claims nothing about the trace, epochs, indices or registers.

The crucial lemma is the composition of one more store at the **next** cell — constant work, because the uniform value
means the proof never has to remember *which* cell holds `v`:

```lean
theorem fillState_step (base s s' : State α) (buffer t : Nat) (v : α)
    (hfill : fillState base s buffer t v)
    (hstep : s'.memory = fun l => if l = ⟨.global, 0, buffer, t⟩ then some v else s.memory l)
    (hpc   : s'.pc = fun u => if u = t then 1 else s.pc u) :
    fillState base s' buffer (t + 1) v
```

`funext` and a three-way case split: the new cell, a previously filled cell, or neither. The "neither" case is where
the argument has content — if `l` is in the buffer with `offset < t+1` but not `offset < t`, then `offset = t`, so `l`
is the new cell, contradiction. All of it is `simp` plus `omega`.

## The levels

The launch nests four folds (lane, warp, block, grid). Each level gets one lemma, and each is an induction whose step is
`fillState_step`:

| level | lemma | the step |
|---|---|---|
| lane | `laneFillStep` | unfolds `runLane` twice (store, then parked halt) and characterises the store's result: `evalIndex` gives `Int.ofNat t` (via `LarkZeroState.zeroAddr_eval` and `zeroOffset g cols t = t` under `cols = block`, which is `Nat.div_add_mod`), `location` gives `⟨.global, 0, buffer, t⟩` (needs `t < bsize`), `evalExpr` on a literal gives `ops.literal n d` with the state unchanged (`d ≠ 0`), then `record` + the memory override + `advance` |
| lane list | `foldConsecFill` | fold over `consecFrom k₀ n` — induction on `n`, using `consecFrom_succ` to split `k₀ :: consecFrom (k₀+1) (n-1)` |
| warp | `warpFill` | the warp's lane list **is** a consecutive range: `((List.range block).filter (fun t => t / warp == w)).map (b*block + ·) = (List.range (min warp (block - w*warp))).map (b*block + w*warp + ·)`, then `foldConsecFill`, then `converged` is `.halt` because every lane in it has `pc = 1` and `p[1]? = .halt` |
| warp list | `warpsFill` | fold over `consecFrom w₀ n` of warps, induction on `n`; the advance is `w*warp + min(warp, block - w*warp) = (w+1)*warp` whenever `(w+1)*warp ≤ block`, which holds for every warp but the last |
| block | `blockFill` | `warpsFill` with `w₀ = 0`, list `List.range wcount` (`wcount = (block + warp - 1)/warp`), plus the `.halt` converged check over `blockThreads` |
| block list | `blocksFill` | fold over `consecFrom b₀ n` of blocks; the advance is `(b+1)*block` |
| grid | `zeroState_runFill` | `blocksFill` with `b₀ = 0`, `b₁ = grid`, after `runLaunch`'s non-zero check and the `.halt` converged check over `range (grid*block)` |

Because `runLaunch`'s fuel recursion is never taken (every level's `converged` returns `.halt`, so each `runWarp`,
`runBlock` and `runGrid` returns `some s` without recursing), every level's premise is a **fuel floor**, never a fuel
induction: `1 ≤ f.grid`, `1 ≤ f.block`, `1 ≤ f.warp`, `2 ≤ f.lane`. Adding a fuel induction would be the expensive
mistake — do not.

Premises the certificate discharges with `decide`/`simp`: the buffer is a single output of size `grid*block`
(`by simp [layout]`), `d ≠ 0` (`decide`), the fuel floors (`decide`), `cols = block` (`rfl`), `grid*block ≤ 2^31`
(`decide`), `grid*block ≤ bsize` (`decide`), and `base.pc = 0` (`simp [initial]`).

## The certificate side

1. Add `render_zero_state`'s value theorem, applying `zeroState_runFill`, then `Option.getD` to identify
   `finalState` with the characterised state, then an `extract_fill` lemma (below). Every step is a lemma application
   with `by decide`/`by simp` premises, so the certificate's own kernel work is O(1) and the 18.6 s stays dominated by
   the existing `htrace_unit`.
2. Emit `spec` as `List.replicate size (ops.literal n d)` rather than a 256-node literal list. Both reduce to the same
   term, but emitting the `replicate` form makes `spec ↔ replicate` definitional, so the final bridge is `rfl`
   instead of a 256-step reduction. It also shortens the generated file.
3. `extract_fill` (tree): with `layout.global = [⟨.output, k⟩]`, the cell list is `(List.range k).map (0, ·)`; under
   `fillState` every cell reads `some v`; the `mapM` of a constant function is `List.replicate k v`.
4. Flip the claim in `certificates/manifest.json` **only if** the theorem lands and the audit stays clean, then
   regenerate the patch (`third_party/lark-patch/`) and record the measured cost in `docs/11` §11.

## What would not work, recorded so nobody tries it

- **Inducting on the concrete `List.range 256`** — closed terms do not give you their head as a numeral in the cons
  case; the head is a variable, so `decide` cannot discharge its `evalIndex` range check. That is why the `consecFrom`
  parameterisation (with the offset carried in the list) is the structure that works.
- **Reusing the trace** instead of the fill invariant — the address half already characterises writers, but the value
  half needs *values*, and the trace records locations, not the stored literals.
- **`List.all` over the thread list in the certificate** — it is answered symbolically at each level from the pc half
  of the invariant; enumerating it is what made the direct route time out.
