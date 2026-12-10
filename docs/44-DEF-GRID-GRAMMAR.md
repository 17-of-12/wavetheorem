---
status: reference
owner: proofs
---

# 44 — The `kernel.def` grid grammar (what a pinned grid is allowed to contain)

Written 2026-12-02. Question answered: **how much arithmetic may a pinned grid
expression contain before it should be refused, and what exactly does the Reader
accept, resolve, and refuse?**

It exists because `docs/43` §2.3 measured `index.add` inside a `kernel.def` body as the
single largest first gate in the deployed program — **37 kernels, 3,247 launch sites,
39.41 %** of the static 8,239 — and the whole 164-kernel programme was blocked behind a
rule that was never written down anywhere except as an `elif` chain in `def_constant()`.
`docs/09-LOOM-READER-SPEC.md` §3 describes a grammar that has been stale for months; §11
is the current prose. This file is now the normative statement of the def-body grammar,
with `lark_kernels/loom.py` as its implementation and
`scripts/refusal-census.py --def-grammar {v0,current}` as its measurement.

Scope: the `kernel.def` **body** only — the declarations that `kernel.launch.config`
consumes as workgroup counts. Not in scope: the launch-body grammar (docs/43 §3), the
`index.cast` / `index.min` / `index.max` / `index.scale` gates (docs/43 §3.0 lists them;
they need a machine-model constructor, not a grammar), and every task-dependent code
(`loom-symbolic-launch`, `loom-launch-arg`), which is reported as UNKNOWN by docs/43 §5
because no `task.json` exists for a deployed kernel.

---

## 1. The one property that decides everything

A `kernel.def` body is not code. It is the launch configuration written as SSA, and its
only consumer is `kernel.launch.config`, which needs **a workgroup count**: one integer
per axis. So the question "may the Reader accept this declaration?" is not "is this a
legal Loom expression" — it is:

> **Can the Reader name the one value this expression takes, and name the one value of
> the launch argument that produced it?**

Everything in this document follows from that single property, including the rule the
task states as the failure mode to avoid: *a widened grammar that silently reintroduces a
symbolic grid is the failure mode.* Widening the **spelling** is allowed; widening the
**machine's degrees of freedom** is not. The pre-existing `index_assume` rule
("v0 refuses instead of guessing which value the kernel excludes", `loom.py:1379-1386`)
is the same rule in a different place, and `grid_pin` still enforces it verbatim.

## 2. The accepted grammar

Written as data in `lark_kernels/loom.py` (`DEF_BINOPS`, `DEF_ID_OPS`, the block comment
above `Grid`) so the accepted set is auditable instead of inferred from an `elif` chain:

```
def_decl ::= %name = index.constant <integer> (: index | : offset)
           | %name = <binop> <operand>, <operand> : index

binop    ::= index.add | index.sub | index.mul | index.div      ; DEF_BINOPS
operand  ::= <integer literal>                                  ; a constant
           |  <one of the kernel.def arguments>                 ; the ONE free variable
           |  <an earlier %name of this same def body>          ; its own resolved value
```

`index.div` additionally requires a **constant** right operand (the divisor) and a left
operand that **mentions the argument** — `index.div 16, 4` is written `index.constant 4`,
and `index.div %n, %tokens` is two unknowns in one equation. Both rules are the pre-widening
v0 rules, kept verbatim including their messages (`tmp/lark/tests/test_loom.py` pins them).

## 3. The canonical form, and why *this* form

Every accepted expression folds to exactly one shape (`Grid` in `loom.py`):

```
E(arg) = (m * arg + b) / d          integer division; m != 0, d >= 1
```

| source | canonical form | pinned value at grid *x* |
|---|---|---|
| `index.constant 7` | `(None, 0, 7, 1)` | the constant itself (no argument to pin) |
| `%n` (a bare argument) | `("%n", 1, 0, 1)` | `x` — unchanged from v0 |
| `index.div %n, %c16` | `("%n", 1, 0, 16)` | `x * 16` — unchanged from v0 |
| `index.add %n, %c3` | `("%n", 1, 3, 1)` | `x - 3` |
| `index.sub %c9, %n` | `("%n", -1, 9, 1)` | `9 - x` |
| `index.mul %c4, %n` | `("%n", 4, 0, 1)` | `x / 4` (refused unless 4 ∣ x) |
| `index.div index.add %n, %c3, %c2` | `("%n", 1, 3, 2)` | `2x - 3` |

This shape is not chosen for convenience; it is chosen because it is **invertible**. The
Reader's whole job at `grid_pin` is to answer "what value of the launch argument does the
task's geometry imply", and that question has exactly one answer for this family of
expressions. `docs/43`'s denominator note says a share without a denominator is not a
claim; an *expression* without an inverse is not a pin.

Composition rules (`grid_form`), all exact, none approximate:

* `add`/`sub` cross-multiply the two numerators: `(a/d1) ± (b/d2) = (a·d2 ± b·d1)/(d1·d2)`.
* `mul` requires at least one constant operand (else the product is quadratic — §4).
* `div` by a constant multiplies the denominator: `x/d2/d3 = x/(d2·d3)`. The canonical
  form then assumes the division *is* exact, and `resolve_grid` proves it by evaluating
  the original node at the value it just computed (§5).
* two floors added together (`index.div %n, %c2` + `index.div %n, %c3`) do **not** fold
  to any `(m·a+b)/d` and are refused (§4).

## 4. The excluded forms, each with its reason

| excluded form | refusal code | why |
|---|---|---|
| `index.rem` / `index.mod` in a def body | `loom-field` | accepted in a *launch body* (`INDEX_OPS` → `Index.mod`, docs/43 second addendum) but absent from this grammar: a remainder has **no inverse** — `{a : a mod d = x}` holds `d` values — so it cannot name the one value the launch needs. The message is byte-identical to the pre-widening one (`unsupported kernel.def statement 'index.rem'`), because the correct answer to a misspelled value is a spelling error, not a grid error. |
| a second free variable (`index.add %n, %tokens`) | `loom-def-grid` | one equation, two unknowns. The geometry names one axis; the other argument stays unknown, which is exactly the symbolic grid `grid_pin` exists to eliminate. |
| `index.mul %n, %n` (both operands mention the argument) | `loom-def-grid` | quadratic in the argument: `(m·a+b)/d` cannot represent `a²`, so no closed-form inverse exists. |
| `kernel.workgroup.id` / `kernel.workitem.id` / `kernel.subgroup.id` / `.lane.id` as a def value or operand | `loom-def-grid` | an id is a value the launch **produces**; a grid written from an id is circular — the launch configuration is what *defines* those ids. (The v0 reader refused the same mistake as `loom-field`; it is now `loom-def-grid` because the grid is the thing being refused. Both spellings — statement form and operand form — give the same code.) |
| a divisor that is not a constant (`index.div %n, %n`) | `loom-field` | v0's rule kept verbatim: a symbolic divisor leaves the quotient unknown. |
| a constant dividend for `index.div` (`index.div 16, 4`) | `loom-field` | it is written `index.constant 4`; folding `index.div` of two constants into a *grid expression* would accept a spelling the rest of the reader refuses. |
| a non-integer literal (`index.add %n, 8.5`) | `loom-field` | `decimal()` accepts only `0..2^31-1`; the index profile has no fractional values. |
| `index.cast`, `view.load`, `buffer.view`, `scalar.constant`, `func.call`, `index.min`, `index.max`, `index.scale`, `index.madd`, `vector.*` | `loom-field` | not launch-argument indices in the def scope. `index.min/max/scale/madd` additionally have no `Lark.Index` constructor (docs/43 §3.0: "machine-model addition") — the grammar is not the blocker there, so accepting their *spelling* would only move the refusal later. |
| a value the expression cannot fold (`add` of two floors) | `loom-def-grid` | see §3: the preimage of the grid would have more than one element. |
| `kernel.launch.config` more than once, a non-`index` def argument, a duplicate name | `loom-field` | unchanged v0 rules. |

## 5. The resolution rule (`resolve_grid`)

Given the axis expression `E(arg) = (m·arg + b)/d` and the concrete workgroup count
`x = task.grid // (gy · gz)` (exact division, unchanged from v0):

```
num  = x * d - b
if num % m != 0      -> refuse loom-def-grid  (never truncate)
value = num // m
if value < 0 or value >= 2**31 -> refuse loom-def-grid
if <the original node> evaluated at `value` != x -> refuse loom-def-grid
```

The last check is what stops the canonical form from being an *approximation* of the
source: `(n / 4) * 4` at grid 18 has the affine solution `n = 18`, but the source
evaluates to `(18 / 4) * 4 = 16`, so the reader refuses instead of certifying a grid the
kernel would then disagree with. It is the same discipline as `index_assume`'s
single-value rule and `check-claim-scope.py`'s "no unqualified verified".

For the two forms v0 already accepted, the resolved value is **bit-for-bit what v0
computed** — a bare argument resolves to `x`, `index.div %n, %c16` to `x * 16`. The test
`test_division_by_a_constant_still_pins_to_the_product` pins that fact.

## 6. Refusal codes this grammar emits

| code | emitted for |
|---|---|
| `loom-def-grid` | arithmetic the Reader cannot resolve to one value: two arguments, quadratic product, non-foldable composition, non-integer solution, negative/too-large solution, inexact floor round-trip, a workgroup/workitem/subgroup id used as a value |
| `loom-field` | a statement or operand that is not spellable in this grammar at all: `index.rem`/`index.mod`, `index.cast`, `scalar.constant`, an undeclared name, `index.div` with a constant dividend or a non-constant divisor, a non-integer literal, a second `kernel.launch.config` |
| `loom-dtype` | `index.constant … : <not index or offset>` |
| `loom-symbolic-launch`, `loom-launch-arg` | unchanged v0 geometry rules (a double-pinned grid, a grid that is not a multiple of the fixed workgroup count, a task pin that disagrees with the value the geometry fixes) |

`loom-def-grid` is **not** a new code: it exists in `lark_kernels/ir.py`'s vocabulary and
`docs/43` §3 lists its raise sites. What changed is that it now covers the def-body
expressions too, instead of only the ones the emitter produced.

## 7. Measurement

`scripts/refusal-census.py` (docs/43 §7.2 method) now takes `--def-grammar v0|current`;
`current` asks the **Reader's own tables** (`DEF_BINOPS`, `grid_form`) rather than keeping
a second copy of the grammar in the census — a copied grammar is how `docs/43` and the
reader drifted before. The full measured result, both measures and both denominators, is
appended to `docs/43`; the headline: the 37 `index.add` first-gated kernels (3,247 sites,
39.41 %) are no longer first-gated by the def body, and every one of them is now
first-gated by a *launch-body* construct (`kernel.subgroup.id` for 33 of them,
`vector.splatf`/`vector.splati` for the rest) — i.e. the change moved the wall exactly
where docs/43 §2.4 predicted it would, and unblocked nothing end-to-end.

## 8. Tests

`tmp/lark/tests/test_loom.py::LoomDefGridGrammarTests` (18 tests): the deployed
`g_mv_q8_0_k2304_q8_r1` body verbatim (and its `tg=4, tg_less=3` variant, which resolves a
padded division `(tokens + 3) / 4` to 17 at grid 2 — not 2, not 8); a table of every
accepted form with the value each one pins; each excluded form with its code; the three
non-integral/negative/inexact-floor refusals. The suite is now 117 tests, `OK` (see
`docs/43`'s third addendum for the command).

## Friction

* `docs/09-LOOM-READER-SPEC.md` §3 describes a def-body grammar that has been stale for
  months; this file is now normative for the def body, and §3/§11 still need a rewrite
  (not done here — docs/09 covers the whole reader and its staleness is a separate task).
* `docs/43`'s "Denominator, stated once" attributes 5,150,787 sites to `docs/20`'s
  `launches` column; that column sums to 8,239 (`awk` in docs/43 §7.1), and 5,150,787 is
  the sum of the **`def line`** column. The static figure is the one `refusal-census.py`
  computes and the one every table here uses.
