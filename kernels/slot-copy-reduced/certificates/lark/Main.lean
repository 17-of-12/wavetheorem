import Std

/-!
Pinned, dependency-free machine model for the bounded scalar profile.
Scalar arithmetic is universally quantified: the certificate holds for EVERY
interpretation of literal/add/sub/mul/max, including exact real arithmetic.
Addresses and control depend only on exact integer index expressions.
-/
namespace Lark

structure Ops (α : Type) where
  literal : Int → Nat → α
  add : α → α → α
  sub : α → α → α
  mul : α → α → α
  max : α → α → α

inductive Space where
  | global | shared | local
  deriving DecidableEq, Repr, BEq

structure Location where
  space : Space
  owner : Nat
  buffer : Nat
  offset : Nat
  deriving DecidableEq, Repr, BEq

inductive Role where
  | input | output | scratch
  deriving DecidableEq, Repr, BEq

structure Buffer where
  role : Role
  size : Nat
  deriving DecidableEq, Repr

structure Layout where
  global : List Buffer
  shared : List Nat := []
  locals : List Nat := []
  deriving DecidableEq, Repr

structure Geometry where
  grid : Nat
  block : Nat
  warp : Nat
  deriving DecidableEq, Repr

structure Fuel where
  lane : Nat
  warp : Nat
  block : Nat
  grid : Nat
  deriving DecidableEq, Repr

inductive Index where
  | const : Int → Index
  | tid | bid | bdim
  | ivar : Nat → Index
  | add : Index → Index → Index
  | sub : Index → Index → Index
  | mul : Index → Index → Index
  | div : Index → Index → Index
  | mod : Index → Index → Index
  | min : Index → Index → Index
  | max : Index → Index → Index
  deriving DecidableEq, Repr

inductive Predicate where
  | lt : Index → Index → Predicate
  | le : Index → Index → Predicate
  | eq : Index → Index → Predicate
  | ne : Index → Index → Predicate
  deriving DecidableEq, Repr

inductive Binary where
  | add | sub | mul | max
  deriving DecidableEq, Repr

inductive Expr where
  | lit : Int → Nat → Expr
  | reg : Nat → Expr
  | load : Space → Nat → Index → Expr
  | bin : Binary → Expr → Expr → Expr
  deriving DecidableEq, Repr

inductive Cut where
  | warp | block | grid | halt
  deriving DecidableEq, Repr, BEq

inductive Instr where
  | index : Nat → Index → Instr
  | assign : Nat → Expr → Instr
  | store : Space → Nat → Index → Expr → Instr
  | branch : Predicate → Nat → Instr -- false target; true falls through
  | jump : Nat → Instr
  | barrier : Cut → Instr
  | halt
  deriving DecidableEq, Repr

structure Epoch where
  grid : Nat := 0
  block : Nat := 0
  warp : Nat := 0
  deriving DecidableEq, Repr

structure Access where
  thread : Nat
  location : Location
  write : Bool
  epoch : Epoch
  deriving DecidableEq, Repr

structure State (α : Type) where
  pc : Nat → Nat
  indices : Nat → Nat → Option Int
  regs : Nat → Nat → Option α
  memory : Location → Option α
  epochs : Nat → Epoch
  trace : List Access

def initial (layout : Layout) (input : Nat → Nat → α)
    (outside : Location → Option α) : State α where
  pc := fun _ => 0
  indices := fun _ _ => none
  regs := fun _ _ => none
  epochs := fun _ => {}
  trace := []
  memory := fun l =>
    if l.space = .global ∧ l.owner = 0 then
      match layout.global[l.buffer]? with
      | some b => if b.role = .input ∧ l.offset < b.size
                  then some (input l.buffer l.offset) else outside l
      | none => outside l
    else outside l

/-- The fixed interface is satisfiable for every input, without a kernel premise. -/
theorem initial_exists (layout : Layout) (input : Nat → Nat → α) :
    ∃ s : State α, s = initial layout input (fun _ => none) := ⟨_, rfl⟩

def StdPre (layout : Layout) (input : Nat → Nat → α) (s : State α) : Prop :=
  ∃ outside, s = initial layout input outside

theorem pre_satisfiable (layout : Layout) (input : Nat → Nat → α) :
    ∃ s, StdPre layout input s := ⟨_, (fun _ => none), rfl⟩

theorem initial_places (layout : Layout) (input : Nat → Nat → α)
    (outside : Location → Option α) (b i : Nat) (buf : Buffer)
    (hb : layout.global[b]? = some buf) (hr : buf.role = .input) (hi : i < buf.size) :
    (initial layout input outside).memory ⟨.global, 0, b, i⟩ = some (input b i) := by
  simp [initial, hb, hr, hi]

def int32 (n : Int) : Option Int :=
  if 0 ≤ n ∧ n < 2147483648 then some n else none

def evalIndex (g : Geometry) (t : Nat) (s : State α) : Index → Option Int
  | .const n => int32 n
  | .tid => int32 (Int.ofNat (t % g.block))
  | .bid => int32 (Int.ofNat (t / g.block))
  | .bdim => int32 (Int.ofNat g.block)
  | .ivar r => s.indices t r
  | .add a b => do int32 ((← evalIndex g t s a) + (← evalIndex g t s b))
  | .sub a b => do int32 ((← evalIndex g t s a) - (← evalIndex g t s b))
  | .mul a b => do int32 ((← evalIndex g t s a) * (← evalIndex g t s b))
  | .div a b => do
      let x ← evalIndex g t s a
      let y ← evalIndex g t s b
      if y = 0 ∨ x < 0 ∨ y < 0 then none else some (x / y)
  | .mod a b => do
      let x ← evalIndex g t s a
      let y ← evalIndex g t s b
      if y = 0 ∨ x < 0 ∨ y < 0 then none else some (x % y)
  -- `index.min` / `index.max`: the Loom SDK's signed minimum and maximum of
  -- two logical coordinate values (`loom/dialect/index/defs.py:358-386`,
  -- "Signed minimum of two logical coordinate values" / "Signed maximum of
  -- two logical coordinate values"; both commutative, lowered to
  -- `loom::index::min` / `loom::index::max` at
  -- `loom/format/cxx/expressions.py:963-975`).  The comparison is signed, on
  -- `Int`: on this toolchain `min` / `max` are definitionally
  -- `if x ≤ y then x else y` / `if x ≤ y then y else x` (core carries no
  -- `Int.min` constant), which is the signed semantics those docstrings name.
  -- The `int32` range check applies as in every case: a negative result
  -- leaves the machine's nonnegative profile and evaluates to `none`.
  | .min a b => do int32 (min (← evalIndex g t s a) (← evalIndex g t s b))
  | .max a b => do int32 (max (← evalIndex g t s a) (← evalIndex g t s b))

def evalPredicate (g : Geometry) (t : Nat) (s : State α) : Predicate → Option Bool
  | .lt a b => return (← evalIndex g t s a) < (← evalIndex g t s b)
  | .le a b => return (← evalIndex g t s a) ≤ (← evalIndex g t s b)
  | .eq a b => return (← evalIndex g t s a) = (← evalIndex g t s b)
  | .ne a b => return (← evalIndex g t s a) ≠ (← evalIndex g t s b)

def location (layout : Layout) (g : Geometry) (t : Nat) (space : Space)
    (buffer : Nat) (index : Int) (write : Bool) : Option Location := do
  if index < 0 then none else do
    let bounds : Option (Nat × Nat) := match space with
      | .global => do
          let b ← layout.global[buffer]?
          if write && b.role == .input then none else some (0, b.size)
      | .shared => do pure (t / g.block, ← layout.shared[buffer]?)
      | .local => do pure (t, ← layout.locals[buffer]?)
    let (owner, size) ← bounds
    if index.toNat < size then some ⟨space, owner, buffer, index.toNat⟩ else none

def record (s : State α) (t : Nat) (l : Location) (write : Bool) : State α :=
  { s with trace := ⟨t, l, write, s.epochs t⟩ :: s.trace }

def applyBinary (ops : Ops α) : Binary → α → α → α
  | .add => ops.add
  | .sub => ops.sub
  | .mul => ops.mul
  | .max => ops.max

def evalExpr (ops : Ops α) (layout : Layout) (g : Geometry) (t : Nat) :
    Expr → State α → Option (α × State α)
  | .lit n d, s => if d = 0 then none else some (ops.literal n d, s)
  | .reg r, s => return (← s.regs t r, s)
  | .load space b ix, s => do
      let i ← evalIndex g t s ix
      let l ← location layout g t space b i false
      let v ← s.memory l
      return (v, record s t l false)
  | .bin op a b, s => do
      let (x, s) ← evalExpr ops layout g t a s
      let (y, s) ← evalExpr ops layout g t b s
      return (applyBinary ops op x y, s)

def advance (s : State α) (t : Nat) (pc : Nat) : State α :=
  { s with pc := fun u => if u = t then pc else s.pc u }

def execute (ops : Ops α) (layout : Layout) (g : Geometry) (t : Nat)
    (i : Instr) (s : State α) : Option (State α) := do
  let next := s.pc t + 1
  match i with
  | .index r ix =>
      let v ← evalIndex g t s ix
      return advance { s with indices := fun u q =>
        if u = t ∧ q = r then some v else s.indices u q } t next
  | .assign r e =>
      let (v, s) ← evalExpr ops layout g t e s
      return advance { s with regs := fun u q =>
        if u = t ∧ q = r then some v else s.regs u q } t next
  | .store space b ix e =>
      let index ← evalIndex g t s ix
      let loc ← location layout g t space b index true
      let (v, s) ← evalExpr ops layout g t e s
      let s := record s t loc true
      let updated : State α := { s with memory := fun cell =>
        (if cell = loc then some v else s.memory cell) }
      return advance updated t next
  | .branch p target =>
      let yes ← evalPredicate g t s p
      return advance s t (if yes then next else target)
  | .jump target => return advance s t target
  | .barrier _ | .halt => none

def parked (p : List Instr) (s : State α) (t : Nat) : Option Cut :=
  match p[s.pc t]? with
  | some (.barrier c) => some c
  | some .halt => some .halt
  | _ => none

def runLane (ops : Ops α) (layout : Layout) (g : Geometry) (p : List Instr)
    (t : Nat) : Nat → State α → Option (State α)
  | 0, _ => none
  | n + 1, s =>
      match parked p s t with
      | some _ => some s
      | none => do
          let i ← p[s.pc t]?
          let s ← execute ops layout g t i s
          runLane ops layout g p t n s

def converged (p : List Instr) (ts : List Nat) (s : State α) : Option Cut := do
  let t ← ts.head?
  if ts.all (fun u => s.pc u == s.pc t) then parked p s t else none

def bumpEpoch (e : Epoch) : Cut → Epoch
  | .warp => { e with warp := e.warp + 1 }
  | .block => { e with block := e.block + 1 }
  | .grid => { e with grid := e.grid + 1 }
  | .halt => e

def resume (ts : List Nat) (c : Cut) (s : State α) : State α :=
  { s with
    pc := fun t => if ts.contains t then s.pc t + 1 else s.pc t
    epochs := fun t => if ts.contains t then bumpEpoch (s.epochs t) c else s.epochs t }

def warpThreads (g : Geometry) (b w : Nat) : List Nat :=
  ((List.range g.block).filter (fun t => t / g.warp == w)).map (b * g.block + ·)

def blockThreads (g : Geometry) (b : Nat) : List Nat :=
  (List.range g.block).map (b * g.block + ·)

def runWarp (ops : Ops α) (layout : Layout) (g : Geometry) (f : Fuel)
    (p : List Instr) (ts : List Nat) : Nat → State α → Option (State α)
  | 0, _ => none
  | n + 1, s => do
      let s ← ts.foldlM (fun s t => runLane ops layout g p t f.lane s) s
      let c ← converged p ts s
      if c = .warp then runWarp ops layout g f p ts n (resume ts c s) else some s

def runBlock (ops : Ops α) (layout : Layout) (g : Geometry) (f : Fuel)
    (p : List Instr) (b : Nat) : Nat → State α → Option (State α)
  | 0, _ => none
  | n + 1, s => do
      let ws := List.range ((g.block + g.warp - 1) / g.warp)
      let s ← ws.foldlM (fun s w =>
        runWarp ops layout g f p (warpThreads g b w) f.warp s) s
      let ts := blockThreads g b
      let c ← converged p ts s
      if c = .block then runBlock ops layout g f p b n (resume ts c s) else
        if c = .grid ∨ c = .halt then some s else none

def runGrid (ops : Ops α) (layout : Layout) (g : Geometry) (f : Fuel)
    (p : List Instr) : Nat → State α → Option (State α)
  | 0, _ => none
  | n + 1, s => do
      let s ← (List.range g.grid).foldlM (fun s b =>
        runBlock ops layout g f p b f.block s) s
      let ts := List.range (g.grid * g.block)
      let c ← converged p ts s
      if c = .grid then runGrid ops layout g f p n (resume ts c s) else
        if c = .halt then some s else none

def runLaunch (ops : Ops α) (layout : Layout) (g : Geometry) (f : Fuel)
    (p : List Instr) (s : State α) : Option (State α) :=
  if g.grid = 0 ∨ g.block = 0 ∨ g.warp = 0 then none
  else runGrid ops layout g f p f.grid s

/-- Only a synchronization scope shared by BOTH threads orders two accesses. -/
def ordered (g : Geometry) (a b : Access) : Bool :=
  a.epoch.grid != b.epoch.grid ||
  (a.thread / g.block == b.thread / g.block &&
    (a.epoch.block != b.epoch.block ||
      ((a.thread % g.block) / g.warp == (b.thread % g.block) / g.warp &&
        a.epoch.warp != b.epoch.warp)))

def sameLocation (a b : Location) : Bool :=
  decide (a.space = b.space) && a.owner == b.owner &&
    a.buffer == b.buffer && a.offset == b.offset

def conflict (g : Geometry) (a b : Access) : Bool :=
  a.thread != b.thread && sameLocation a.location b.location &&
    (a.write || b.write) && !(ordered g a b)

def raceFree (g : Geometry) (trace : List Access) : Bool :=
  trace.all (fun a => trace.all (fun b => !(conflict g a b)))

def extract (layout : Layout) (s : State α) : Option (List α) := do
  let cells := (layout.global.zipIdx).flatMap fun (b, id) =>
    if b.role = .output then (List.range b.size).map (id, ·) else []
  cells.mapM fun (b, i) => s.memory ⟨.global, 0, b, i⟩

inductive Segment where
  | op : Instr → Segment
  | seq : List Segment → Segment
  | repeat : Nat → List Instr → Segment
  deriving Repr

def flattenSegment : Segment → List Instr
  | .op i => [i]
  | .seq ss => ss.flatMap flattenSegment
  | .repeat n body => (List.replicate n body).flatten

def flatten (ss : List Segment) : List Instr := ss.flatMap flattenSegment

/-- The final statement fixes its program and specification before any proof proposal. -/
def Correct (ops : Ops α) (layout : Layout) (g : Geometry) (f : Fuel)
    (p : List Instr) (spec : (Nat → Nat → α) → List α) : Prop :=
  ∀ input outside, ∃ final,
    runLaunch ops layout g f p (initial layout input outside) = some final ∧
    raceFree g final.trace = true ∧ extract layout final = some (spec input)

theorem correct_from_pre (ops : Ops α) (layout : Layout) (g : Geometry) (f : Fuel)
    (p : List Instr) (spec : (Nat → Nat → α) → List α)
    (h : Correct ops layout g f p spec) (input : Nat → Nat → α) (s : State α)
    (pre : StdPre layout input s) :
    ∃ final, runLaunch ops layout g f p s = some final ∧
      raceFree g final.trace = true ∧ extract layout final = some (spec input) := by
  obtain ⟨outside, rfl⟩ := pre
  exact h input outside

theorem assemble (ops : Ops α) (layout : Layout) (g : Geometry) (f : Fuel)
    (p : List Instr) (segments : List Segment)
    (spec : (Nat → Nat → α) → List α)
    (seg : flatten segments = p)
    (eqv : Correct ops layout g f (flatten segments) spec) :
    Correct ops layout g f p spec := by
  rw [← seg]
  exact eqv

end Lark


/-! Opt-in initialization for explicitly declared initialized, mutable buffers.
Execution, bounds, writes, synchronization and extraction use the pinned
Lark.Model machine unchanged. This does not permit argument-buffer aliases.
-/
namespace LarkModelInOut
open Lark

/-- Port of `LarkInOut.seededOutside` onto `Lark.Model`. A listed buffer's
initial contents are the input (a seed), not garbage; everything else is
outside. -/
def seededOutside (layout : Layout) (buffers : List Nat)
    (input : Nat → Nat → α) (outside : Location → Option α)
    (l : Location) : Option α :=
  if l.space = .global ∧ l.owner = 0 ∧ l.buffer ∈ buffers then
    match layout.global[l.buffer]? with
    | some b => if l.offset < b.size then some (input l.buffer l.offset) else outside l
    | none => outside l
  else outside l

/-- Port of `LarkInOut.initial` onto `Lark.Model`. -/
def initial (layout : Layout) (buffers : List Nat) (input : Nat → Nat → α)
    (outside : Location → Option α) : State α :=
  Lark.initial layout input (seededOutside layout buffers input outside)

/-- Port of `LarkInOut.Valid` onto `Lark.Model`. The seeded buffers are
output-role buffers, so the seeded cells are both read and written. -/
def Valid (layout : Layout) (buffers : List Nat) : Prop :=
  buffers.Nodup ∧ ∀ id ∈ buffers, ∃ b, layout.global[id]? = some b ∧ b.role = .output

/-- Port of `LarkInOut.initial_mutable` onto `Lark.Model`. -/
theorem initial_mutable (layout : Layout) (buffers : List Nat)
    (input : Nat → Nat → α) (outside : Location → Option α) (id offset : Nat) (b : Buffer)
    (hm : id ∈ buffers) (hb : layout.global[id]? = some b) (ho : b.role = .output)
    (hi : offset < b.size) :
    (initial layout buffers input outside).memory ⟨.global, 0, id, offset⟩ =
      some (input id offset) := by
  simp [initial, Lark.initial, seededOutside, hb, ho, hi, hm]

/-- Port of `LarkInOut.initial_readonly` onto `Lark.Model`. -/
theorem initial_readonly (layout : Layout) (buffers : List Nat)
    (input : Nat → Nat → α) (outside : Location → Option α) (id offset : Nat) (b : Buffer)
    (hb : layout.global[id]? = some b) (hr : b.role = .input) (hi : offset < b.size) :
    (initial layout buffers input outside).memory ⟨.global, 0, id, offset⟩ =
      some (input id offset) :=
  Lark.initial_places layout input (seededOutside layout buffers input outside) id offset b hb hr hi

/-- Port of `LarkInOut.initial_controls` onto `Lark.Model`. -/
theorem initial_controls (layout : Layout) (buffers : List Nat)
    (input : Nat → Nat → α) (outside : Location → Option α) :
    (initial layout buffers input outside).pc = (fun _ => 0) ∧
    (initial layout buffers input outside).trace = [] ∧
    (initial layout buffers input outside).epochs = (fun _ => {}) := ⟨rfl, rfl, rfl⟩

/-- Port of `LarkInOut.StdPre` onto `Lark.Model`. -/
def StdPre (layout : Layout) (buffers : List Nat) (input : Nat → Nat → α)
    (s : State α) : Prop := ∃ outside, s = initial layout buffers input outside

/-- Port of `LarkInOut.pre_satisfiable` onto `Lark.Model`. The precondition
is inhabited: take the all-`none` outside and the corresponding initial
state, so the ported model cannot vacuously verify everything. -/
theorem pre_satisfiable (layout : Layout) (buffers : List Nat) (input : Nat → Nat → α) :
    ∃ s, StdPre layout buffers input s := ⟨_, (fun _ => none), rfl⟩

#print axioms initial_mutable
#print axioms initial_readonly
#print axioms initial_controls
#print axioms pre_satisfiable
end LarkModelInOut

/-! A port of `InOutScalar.lean` onto `Lark.Model`. The execution, bounds,
race test and extraction are unchanged - only the initial-state seeding
differs. -/
namespace LarkModelInOutScalar
open Lark

def Correct (ops : Ops α) (layout : Layout) (mutable : List Nat) (g : Geometry) (f : Fuel)
    (program : List Instr) (spec : (Nat → Nat → α) → List α) : Prop :=
  LarkModelInOut.Valid layout mutable ∧ ∀ input outside, ∃ final,
    runLaunch ops layout g f program (LarkModelInOut.initial layout mutable input outside) = some final ∧
    raceFree g final.trace = true ∧ extract layout final = some (spec input)

theorem correct_from_pre (ops : Ops α) (layout : Layout) (mutable : List Nat) (g : Geometry) (f : Fuel)
    (program : List Instr) (spec : (Nat → Nat → α) → List α)
    (correct : Correct ops layout mutable g f program spec) (input : Nat → Nat → α) (s : State α)
    (pre : LarkModelInOut.StdPre layout mutable input s) :
    ∃ final, runLaunch ops layout g f program s = some final ∧
      raceFree g final.trace = true ∧ extract layout final = some (spec input) := by
  obtain ⟨outside, rfl⟩ := pre
  exact correct.2 input outside

#print axioms correct_from_pre
end LarkModelInOutScalar
/-
  Lark.IndexInj — the row-major index function is injective on the active
  rectangle, and its row-major enumeration covers every address exactly once.

  This is the structural core of the "no duplicate writes, no missing writes"
  obligation.  Instead of deciding coverage over the actual trace (comparing
  every access with every other one — infeasible beyond a few hundred
  accesses), the obligation is stated about the *index function*: if the map
  from grid positions to addresses is injective on the active set, then every
  address has exactly one owner.  Everything here is at the `Nat` level.  The
  bridge to the machine address arithmetic used by `Lark.Model`'s index
  expressions (wrapping integers) is a separate, later obligation: a `Nat`
  identity transfers to a machine address only once a no-wrap condition is
  discharged.

  The shape mirrors `WaveProof.Core.Layout` (`tileIndex`, `cover_exactly_once`),
  re-derived here because this package has no dependency on the outer repo.
-/

namespace LarkIndexInj

/-- Row-major flat index of grid position (row `r`, column `c`) in a matrix of
    `cols` columns: `rowMajor cols c r = r * cols + c`.

    The argument order is deliberate and asymmetric: `cols` (the stride, number
    of entries per row) comes first, then the column index `c` (the
    fast-varying coordinate), then the row index `r` (the slow-varying
    coordinate).  This order makes `rowMajor cols · r` — the partial
    application `Nat → Nat` — the enumeration of row `r` by columns, and
    `rowMajor cols 0` the enumeration of column 0 by rows.
-/
def rowMajor (cols c r : Nat) : Nat := r * cols + c

/-! ### Basic facts -/

/-- `m ∈ List.range n ↔ m < n`.  (Core Lean 4.19 provides `List.mem_range'`
    for `range'` but not this form; it is used repeatedly below.) -/
theorem mem_range {m n : Nat} : m ∈ List.range n ↔ m < n := by
  simp only [List.range_eq_range', List.mem_range'_1, Nat.zero_le, Nat.zero_add, true_and]

/-- The address of a grid position inside the `rows × cols` rectangle lies in
    the rectangle: `r < rows ∧ c < cols → rowMajor cols c r < rows * cols`. -/
theorem rowMajor_in_range (rows cols c r : Nat) (hr : r < rows) (hc : c < cols) :
    rowMajor cols c r < rows * cols := by
  unfold rowMajor
  have h1 : r * cols + c < r * cols + cols := Nat.add_lt_add_left hc (r * cols)
  have h2 : r * cols + cols ≤ (r + 1) * cols := Nat.le_of_eq (Nat.succ_mul r cols).symm
  have h3 : (r + 1) * cols ≤ rows * cols :=
    Nat.mul_le_mul_right cols (by omega)
  exact Nat.lt_of_lt_of_le h1 (Nat.le_trans h2 h3)

set_option linter.unusedVariables false in
/-- **Injectivity on the rectangle.** Two grid positions inside the rectangle
    cannot collide: equal addresses force equal columns and equal rows.

    This is the load-bearing fact: coverage becomes a statement about the
    index function instead of a pairwise scan of a trace.  No side condition
    `0 < cols` is needed — it is forced by `c₁ < cols`.
-/
theorem rowMajor_inj (rows cols c₁ c₂ r₁ r₂ : Nat)
    (hr₁ : r₁ < rows) (hc₁ : c₁ < cols) (hr₂ : r₂ < rows) (hc₂ : c₂ < cols)
    (h : rowMajor cols c₁ r₁ = rowMajor cols c₂ r₂) : c₁ = c₂ ∧ r₁ = r₂ := by
  -- `hr₁`/`hr₂` are part of the stated rectangle interface; the quotient/
  -- remainder argument only needs the column bounds.
  unfold rowMajor at h
  have hcols : 0 < cols := by omega
  -- The quotients by `cols` are the rows ...
  have hdiv₁ : (r₁ * cols + c₁) / cols = r₁ := by
    rw [Nat.add_comm, Nat.add_mul_div_right _ _ hcols, Nat.div_eq_of_lt hc₁, Nat.zero_add]
  have hdiv₂ : (r₂ * cols + c₂) / cols = r₂ := by
    rw [Nat.add_comm, Nat.add_mul_div_right _ _ hcols, Nat.div_eq_of_lt hc₂, Nat.zero_add]
  have hr : r₁ = r₂ := by
    have hq : (r₁ * cols + c₁) / cols = (r₂ * cols + c₂) / cols := by
      rw [← h]
    rw [hdiv₁, hdiv₂] at hq
    exact hq
  -- ... and the remainders mod `cols` are the columns.
  have hmod₁ : (r₁ * cols + c₁) % cols = c₁ := by
    rw [Nat.add_comm, Nat.add_mul_mod_self_right, Nat.mod_eq_of_lt hc₁]
  have hmod₂ : (r₂ * cols + c₂) % cols = c₂ := by
    rw [Nat.add_comm, Nat.add_mul_mod_self_right, Nat.mod_eq_of_lt hc₂]
  have hc : c₁ = c₂ := by
    have hm : (r₁ * cols + c₁) % cols = (r₂ * cols + c₂) % cols := by
      rw [← h]
    rw [hmod₁, hmod₂] at hm
    exact hm
  exact ⟨hc, hr⟩

/-- **Exact-once coverage.** Every address `a < rows * cols` is the row-major
    address of exactly one grid position of the rectangle, namely
    `(a / cols, a % cols)` (row, column), and any other grid position of the
    rectangle with the same address is that position.

    Stated without a `0 < cols` side condition: when `cols = 0` the premise
    `a < rows * 0` is impossible, so the statement is vacuously true there and
    the non-degenerate case is exactly where the quotient/remainder witness
    lives.  Uniqueness is `rowMajor_inj`.
-/
theorem rowMajor_exactly_once (rows cols a : Nat) (ha : a < rows * cols) :
    ∃ p : Nat × Nat, p.1 < rows ∧ p.2 < cols ∧ rowMajor cols p.2 p.1 = a ∧
      ∀ q : Nat × Nat, q.1 < rows ∧ q.2 < cols ∧ rowMajor cols q.2 q.1 = a → q = p := by
  by_cases hcols : 0 < cols
  · refine ⟨(a / cols, a % cols), ⟨?_, ?_, ?_, ?_⟩⟩
    · exact Nat.div_lt_of_lt_mul (by simpa [Nat.mul_comm] using ha)
    · exact Nat.mod_lt a hcols
    · unfold rowMajor
      rw [Nat.mul_comm, Nat.div_add_mod]
    · rintro ⟨r, c⟩ ⟨hr, hc, hq⟩
      have hw : a / cols < rows := Nat.div_lt_of_lt_mul (by simpa [Nat.mul_comm] using ha)
      -- both `rowMajor cols c r` and the witness address equal `a`
      have hrow : rowMajor cols c r = rowMajor cols (a % cols) (a / cols) := by
        rw [hq]
        simpa [rowMajor, Nat.mul_comm] using (Nat.div_add_mod a cols).symm
      have hpair : c = a % cols ∧ r = a / cols :=
        rowMajor_inj rows cols c (a % cols) r (a / cols) hr hc hw (Nat.mod_lt a hcols) hrow
      exact Prod.ext hpair.2 hpair.1
  · have hzero : cols = 0 := Nat.eq_zero_of_le_zero (Nat.not_lt.mp hcols)
    subst hzero
    rw [Nat.mul_zero] at ha
    have ha0 : a = 0 := Nat.eq_zero_of_le_zero (Nat.le_of_lt ha)
    subst ha0
    exact False.elim (Nat.lt_irrefl 0 ha)

/-! ### The row-major enumeration -/

/-- The row-major enumeration of the full `rows × cols` rectangle: row `r`
    contributes the addresses `r * cols + 0, ..., r * cols + (cols - 1)`, rows
    in order `0, ..., rows - 1`.  This is the list a coverage certificate
    consumes: proved `Nodup` with length `rows * cols`, it is the rectangle's
    address set, each address having exactly one owner. -/
def rowMajorList (rows cols : Nat) : List Nat :=
  (List.range rows).flatMap (fun r => (List.range cols).map (rowMajor cols · r))

/-- Successor equation: the last row is appended as its own block. -/
theorem rowMajorList_succ (k cols : Nat) :
    rowMajorList (k + 1) cols = rowMajorList k cols ++ (List.range cols).map (rowMajor cols · k) := by
  rw [rowMajorList, List.range_succ, List.flatMap_append, List.flatMap_singleton, rowMajorList]

/-- **The full rectangle enumerated row-major is a `Nodup` list.**  Distinct
    grid positions of the rectangle have distinct addresses — exactly
    `rowMajor_inj` (within one row: distinct columns; between rows: distinct
    rows).  The coordinate bounds come from list membership, not from any
    computation on the rectangle's size, so the proof scales to deployment
    shapes. -/
theorem rowMajorList_nodup (rows cols : Nat) : (rowMajorList rows cols).Nodup := by
  unfold List.Nodup
  dsimp only [rowMajorList]
  rw [List.pairwise_flatMap]
  constructor
  · -- within one row: distinct columns are distinct addresses
    intro r hr
    rw [List.pairwise_map, List.pairwise_iff_forall_sublist]
    rintro c₁ c₂ hsub heq
    have hne := (List.pairwise_iff_forall_sublist.mp List.nodup_range) hsub
    have hc₁ : c₁ < cols := mem_range.1 (hsub.subset (List.Mem.head [c₂]))
    have hc₂ : c₂ < cols := mem_range.1 (hsub.subset (List.Mem.tail c₁ (List.Mem.head [])))
    exact hne (rowMajor_inj (r + 1) cols c₁ c₂ r r (Nat.lt_succ_self r) hc₁ (Nat.lt_succ_self r) hc₂ heq).1
  · -- between rows: distinct rows are distinct addresses
    rw [List.pairwise_iff_forall_sublist]
    rintro r₁ r₂ hsub
    have hne := (List.pairwise_iff_forall_sublist.mp List.nodup_range) hsub
    have hr₁ : r₁ < rows := mem_range.1 (hsub.subset (List.Mem.head [r₂]))
    have hr₂ : r₂ < rows := mem_range.1 (hsub.subset (List.Mem.tail r₁ (List.Mem.head [])))
    rintro c₁ h₁ c₂ h₂ heq
    rcases (List.mem_map.1 h₁) with ⟨c₁, hc₁, rfl⟩
    rcases (List.mem_map.1 h₂) with ⟨c₂, hc₂, rfl⟩
    exact hne (rowMajor_inj rows cols c₁ c₂ r₁ r₂ hr₁ (mem_range.1 hc₁) hr₂ (mem_range.1 hc₂) heq).2

/-- The row-major enumeration of the full rectangle has exactly `rows * cols`
    addresses.  Together with `rowMajorList_nodup`, the enumeration is the
    rectangle's address set `[0, rows * cols)` written out once. -/
theorem rowMajorList_length (rows cols : Nat) : (rowMajorList rows cols).length = rows * cols := by
  induction rows with
  | zero =>
      simp [rowMajorList]
  | succ k ih =>
      rw [rowMajorList_succ, List.length_append, ih, List.length_map, List.length_range,
          Nat.add_mul, Nat.one_mul]

/-- An address is in the row-major enumeration of the rectangle iff it is the
    row-major address of a grid position of the rectangle.  This is the
    certificate form of membership: a test against the index function, not a
    scan of the list. -/
theorem rowMajorList_mem (a rows cols : Nat) :
    a ∈ rowMajorList rows cols ↔ ∃ r c, r < rows ∧ c < cols ∧ rowMajor cols c r = a := by
  constructor
  · intro ha
    rcases (List.mem_flatMap.1 ha) with ⟨r, hr, hc⟩
    rcases (List.mem_map.1 hc) with ⟨c, hcr, rfl⟩
    exact ⟨r, c, mem_range.1 hr, mem_range.1 hcr, rfl⟩
  · rintro ⟨r, c, hr, hc, rfl⟩
    refine List.mem_flatMap_of_mem (mem_range.mpr hr) ?_
    exact List.mem_map.mpr ⟨c, mem_range.mpr hc, rfl⟩

/-- Every address in the row-major enumeration lies strictly below
    `rows * cols`. -/
theorem rowMajorList_bdd (a rows cols : Nat) (ha : a ∈ rowMajorList rows cols) :
    a < rows * cols := by
  rcases ((rowMajorList_mem a rows cols).1 ha) with ⟨r, c, hr, hc, rfl⟩
  exact rowMajor_in_range rows cols c r hr hc

/-- **A general `List.range` fact.**  For `0 < cols`, the column-0 slice
    `(List.range n).map (rowMajor cols 0)` = `[0, cols, 2 * cols, ...]` is
    `Nodup` for every `n`: no upper bound on `n` is needed, because equal
    entries `r₁ * cols = r₂ * cols` with `0 < cols` force `r₁ = r₂` — this is
    `rowMajor_inj` with both column coordinates `0`.  The side condition
    `0 < cols` is necessary: with `cols = 0` every entry is `0`, so the list
    duplicates as soon as `n ≥ 2`.
    (The form useful to a coverage certificate is the full rectangle,
    `rowMajorList`, proved `Nodup` above.) -/
theorem range_col_nodup (n cols : Nat) (hcols : 0 < cols) :
    ((List.range n).map (rowMajor cols 0)).Nodup := by
  unfold List.Nodup
  rw [List.pairwise_map, List.pairwise_iff_forall_sublist]
  rintro r₁ r₂ hsub heq
  have hne := (List.pairwise_iff_forall_sublist.mp List.nodup_range) hsub
  have hr₁ : r₁ < n := mem_range.1 (hsub.subset (List.Mem.head [r₂]))
  have hr₂ : r₂ < n := mem_range.1 (hsub.subset (List.Mem.tail r₁ (List.Mem.head [])))
  exact hne (rowMajor_inj n cols 0 0 r₁ r₂ hr₁ hcols hr₂ hcols heq).2

/-! ### Disjoint rectangles -/

/-- The row-major enumeration of the rectangle of `rows` rows and `cols`
    columns starting at base address `base`: the addresses
    `base + r * cols + c`, rows in order `0 ..< rows`, columns in order
    `0 ..< cols`.  A buffer occupying `[base, base + rows * cols)` enumerates
    exactly this list. -/
def rowMajorRect (base rows cols : Nat) : List Nat :=
  (rowMajorList rows cols).map (base + ·)

/-- Translating a `Nodup` list by a constant keeps it `Nodup` (the map
    `base + ·` is injective), so every rectangle enumeration is `Nodup`. -/
theorem rowMajorRect_nodup (base rows cols : Nat) : (rowMajorRect base rows cols).Nodup := by
  unfold rowMajorRect
  unfold List.Nodup
  exact List.Pairwise.map (base + ·)
    (fun x y hxy heq => hxy (Nat.add_left_cancel heq))
    (rowMajorList_nodup rows cols)

/-- **Disjoint rectangles stay disjoint under enumeration.**  If two
    `rows × cols` rectangles at base addresses `src` and `dst` do not overlap —
    one starts at or after the other ends, `src + rows * cols ≤ dst` or
    symmetrically — then the concatenation of their row-major enumerations is
    still `Nodup`: no address is owned by both rectangles.  This is the
    structural fact a slot-copy kernel needs: the copy writes only into its
    destination slot and cannot clobber the source region. -/
theorem srcDst_disjoint (rows cols src dst : Nat)
    (h : src + rows * cols ≤ dst ∨ dst + rows * cols ≤ src) :
    (rowMajorRect src rows cols ++ rowMajorRect dst rows cols).Nodup := by
  unfold List.Nodup
  rw [List.pairwise_append]
  constructor
  · exact rowMajorRect_nodup src rows cols
  · constructor
    · exact rowMajorRect_nodup dst rows cols
    · rintro x hx y hy
      rcases (List.mem_map.1 hx) with ⟨a, ha, rfl⟩
      rcases (List.mem_map.1 hy) with ⟨b, hb, rfl⟩
      rcases h with hle | hle
      · -- src + size ≤ dst: every src address is below every dst address
        have ha' : a < rows * cols := rowMajorList_bdd a rows cols ha
        have hb' : b < rows * cols := rowMajorList_bdd b rows cols hb
        have hlt : src + a < dst + b :=
          Nat.lt_of_lt_of_le (Nat.lt_of_lt_of_le (Nat.add_lt_add_left ha' src) hle)
            (Nat.le_add_right dst b)
        intro heq
        rw [← heq] at hlt
        exact Nat.lt_irrefl (src + a) hlt
      · -- dst + size ≤ src: every dst address is below every src address
        have ha' : a < rows * cols := rowMajorList_bdd a rows cols ha
        have hb' : b < rows * cols := rowMajorList_bdd b rows cols hb
        have hlt : dst + b < src + a :=
          Nat.lt_of_lt_of_le (Nat.lt_of_lt_of_le (Nat.add_lt_add_left hb' dst) hle)
            (Nat.le_add_right src a)
        intro heq
        rw [heq] at hlt
        exact Nat.lt_irrefl (dst + b) hlt

#print axioms LarkIndexInj.mem_range
#print axioms LarkIndexInj.rowMajor_in_range
#print axioms LarkIndexInj.rowMajor_inj
#print axioms LarkIndexInj.rowMajor_exactly_once
#print axioms LarkIndexInj.rowMajorList_succ
#print axioms LarkIndexInj.rowMajorList_nodup
#print axioms LarkIndexInj.rowMajorList_length
#print axioms LarkIndexInj.rowMajorList_mem
#print axioms LarkIndexInj.rowMajorList_bdd
#print axioms LarkIndexInj.range_col_nodup
#print axioms LarkIndexInj.rowMajorRect_nodup
#print axioms LarkIndexInj.srcDst_disjoint

end LarkIndexInj
/-
  Lark.UniqueWriter — a launch writes each location at most once, structurally.

  `raceFree` (Lark.Model) decides the obligation by comparing every pair of
  accesses in the recorded trace: exact, but hopeless for a full-shape kernel
  and reusable for nothing.  This file gives the structural form a certificate
  needs instead.  `UniqueWriter trace` says the list of locations the trace
  writes has no duplicates.  The algebra below (`UniqueWriter_cons`,
  `UniqueWriter_append`, ...) lets a certificate build that evidence from
  local facts, and the bridge `UniqueWriter_of_injective` turns the kernel's
  own reasoning — "lane index i addresses f i, and f is injective on the
  active indices" — into a `Nodup` list of written locations.  The corollary
  `UniqueWriter_of_writes_eq_map` then transfers that to any trace whose
  writes are exactly those locations, reads interleaved as the kernel emits
  them.  Finally, `UniqueWriter_implies_no_write_conflict` connects the
  obligation back to the machine: a `UniqueWriter` trace has no two distinct
  write accesses at the same location, which is the write/write part of what
  `raceFree`'s `conflict` rules out.
-/

namespace LarkUniqueWriter

open Lark

/-! ## The obligation -/

/-- The locations a trace writes, in trace order.  Reads are dropped; a
    certificate reasoning about where a kernel stores only ever needs this
    list, not the interleaved read accesses. -/
def writers (trace : List Access) : List Location :=
  (trace.filter (fun a => a.write)).map (fun a => a.location)

/-- Each location is written at most once: the written locations contain no
    duplicate.  This is the "unique writer" obligation in its structural
    form — checkable from how the trace is built, not by scanning pairs. -/
def UniqueWriter (trace : List Access) : Prop :=
  (writers trace).Nodup

/-- `f` is injective on the index list `is`: two active indices that address
    the same location are the same index.  This is the injectivity statement
    a certificate supplies for its own lane-index → location addressing
    function (the list-level counterpart of `WaveProof`'s `tileIndex_inj`). -/
def injOn {ι : Type} (f : ι → Location) (is : List ι) : Prop :=
  ∀ x y, x ∈ is → y ∈ is → f x = f y → x = y

-- ---------------------------------------------------------------- helpers

/-- Adding an access to the front of a trace adds its location to the writer
    list exactly when the access is a write.  This is the workhorse for
    induction on traces. -/
theorem writers_cons (a : Access) (as : List Access) :
    writers (a :: as) = if a.write = true then a.location :: writers as else writers as := by
  by_cases h : a.write = true
  · rw [if_pos h, writers, List.filter_cons, if_pos h, List.map_cons]
    rfl
  · rw [if_neg h, writers, List.filter_cons, if_neg h, writers]

/-- A location is in a trace's writer list exactly when some access of the
    trace writes to it.  This is how a certificate moves between "access a
    writes to l" and "l is a written location". -/
theorem mem_writes (trace : List Access) (l : Location) :
    l ∈ writers trace ↔ ∃ a ∈ trace, a.write = true ∧ a.location = l := by
  simp only [writers, List.mem_map, List.mem_filter]
  constructor
  · rintro ⟨a, ⟨ha, haw⟩, rfl⟩
    exact ⟨a, ha, haw, rfl⟩
  · rintro ⟨a, ha, ⟨haw, rfl⟩⟩
    exact ⟨a, ⟨ha, haw⟩, rfl⟩

/-- Filtering a list twice by the same flag is the same as filtering it once.
    Needed to show that dropping reads from a trace does not change who its
    writers are. -/
theorem filter_idempotent {α : Type} (p : α → Bool) (l : List α) :
    (l.filter p).filter p = l.filter p := by
  induction l with
  | nil => rfl
  | cons x xs ih =>
      by_cases hpx : p x = true
      · simp [ih, hpx]
      · simp [ih, hpx]

-- ------------------------------------------------------------------ bases

/-- An empty trace writes nothing, so it trivially writes each location at
    most once: the base case when a certificate discharges a launch's
    obligation inductively over its trace. -/
theorem UniqueWriter_nil : UniqueWriter [] := by
  simp [UniqueWriter, writers]

/-- A trace whose first access is the unique write (the rest only read)
    writes one location, hence at most once: the base case for a kernel that
    stores once and then only reads. -/
theorem UniqueWriter_single (a : Access) (as : List Access)
    (ha : a.write = true) (hno : writers as = []) : UniqueWriter (a :: as) := by
  unfold UniqueWriter
  rw [writers_cons, if_pos ha, hno]
  simp

-- -------------------------------------------------------------- algebra

/-- A trace is `UniqueWriter` exactly when the head access writes to a
    location the tail never writes and the tail itself is `UniqueWriter`.
    This is the induction step a certificate uses to extend the obligation
    from one access at a time: a read head is discharged automatically, a
    write head costs one "not in the tail" fact. -/
theorem UniqueWriter_cons (a : Access) (as : List Access) :
    UniqueWriter (a :: as) ↔
      (a.write = true → a.location ∉ writers as) ∧ UniqueWriter as := by
  by_cases h : a.write = true
  · rw [UniqueWriter, writers_cons, if_pos h]
    constructor
    · intro hL
      exact ⟨fun _ => (List.nodup_cons.mp hL).1, (List.nodup_cons.mp hL).2⟩
    · rintro ⟨himp, hR⟩
      apply List.nodup_cons.mpr
      exact ⟨himp h, hR⟩
  · rw [UniqueWriter, writers_cons, if_neg h]
    constructor
    · intro hL
      exact ⟨fun habs => False.elim (h habs), hL⟩
    · rintro ⟨_, hR⟩
      exact hR

/-- Concatenating two `UniqueWriter` traces stays `UniqueWriter` when the
    first's written locations avoid the second's: a certificate combines
    per-phase obligations (e.g. one per tile or per iteration) by supplying
    the disjointness of their address sets. -/
theorem UniqueWriter_append (as bs : List Access)
    (ha : UniqueWriter as) (hb : UniqueWriter bs)
    (hd : ∀ l ∈ writers as, l ∉ writers bs) : UniqueWriter (as ++ bs) := by
  unfold UniqueWriter
  simp only [writers, List.filter_append, List.map_append,
    List.Nodup, List.pairwise_append]
  exact ⟨ha, hb, fun a ha' b hb' h => (hd a ha') (h ▸ hb')⟩

/-- Dropping the read accesses from a trace does not change who its writers
    are: the writer list of the write-only subtrace is the writer list of the
    trace.  This lets a certificate collect write facts on the subtrace it
    cares about and read them back off the full recorded trace. -/
theorem writers_filter_writes (trace : List Access) :
    writers (trace.filter (fun a => a.write)) = writers trace := by
  simp only [writers, filter_idempotent]

/-- Restricting a trace to its write accesses preserves — indeed
    characterizes — `UniqueWriter`: the writer list is unchanged by dropping
    reads.  A certificate may therefore reason on the write-only subtrace
    (what the kernel stores) and transfer the result to the full trace. -/
theorem UniqueWriter_filter_writes (trace : List Access) :
    UniqueWriter (trace.filter (fun a => a.write)) ↔ UniqueWriter trace := by
  simp only [UniqueWriter, writers_filter_writes]

-- ----------------------------------------------------------------- bridge

/-- A globally injective addressing function is injective on every index
    list: a certificate that has proven equality-reflection of its lane-index
    → location arithmetic (as `WaveProof` does for `tileIndex`) reuses it
    here for the active set, no matter what that set is. -/
theorem injOn_of_global {ι : Type} (f : ι → Location) (is : List ι)
    (hf : ∀ x y, f x = f y → x = y) : injOn f is :=
  fun x y _ _ heq => hf x y heq

/-- **The structural bridge.** If the index list `is` has no duplicates and
    the address function `f` is injective on it, then the image list
    `is.map f` of written locations has no duplicates.  This is the
    `UniqueWriter` content of "each lane writes a distinct location": the
    certificate supplies the injectivity proof of its own addressing
    function, and obtains that its written locations are pairwise distinct —
    no trace scanning, no pairwise comparison. -/
theorem UniqueWriter_of_injective {ι : Type} (is : List ι) (f : ι → Location)
    (his : is.Nodup) (hf : injOn f is) : (is.map f).Nodup := by
  have h : is.Pairwise (fun a b => f a ≠ f b) :=
    List.Pairwise.imp_of_mem
      (fun {a} {b} ha hb (hne : a ≠ b) (heq : f a = f b) => hne (hf a b ha hb heq))
      his
  simpa only [List.Nodup] using List.pairwise_map.mpr h

/-- **The machine corollary.** If a trace's writes are exactly the image
    `is.map f` of an index list under `f`, in that order, and `f` is
    injective on `is`, then the trace is `UniqueWriter`.  This is what ties
    the kernel's arithmetic to the machine's recorded trace: prove the
    addressing facts (injectivity on the active indices, and that the stores
    recorded by the launch are exactly those addresses), and the write
    locations come out distinct. -/
theorem UniqueWriter_of_writes_eq_map {ι : Type} (is : List ι) (f : ι → Location)
    (trace : List Access)
    (hw : writers trace = is.map f)
    (his : is.Nodup) (hf : injOn f is) : UniqueWriter trace := by
  unfold UniqueWriter
  rw [hw]
  exact UniqueWriter_of_injective is f his hf

-- ---------------------------------------------------------- to the model

/-- In a trace whose written locations are `Nodup`, any two write accesses
    to the same location are the same access: `Nodup` means each written
    location occurs at most once, so no two distinct write records can land
    on it.  This is the "at most one writer per location" fact used below. -/
theorem writes_nodup_at_most_one (trace : List Access) (l : Location)
    (hu : (writers trace).Nodup)
    (a b : Access) (ha : a ∈ trace) (hb : b ∈ trace)
    (haw : a.write = true) (hbw : b.write = true)
    (hal : a.location = l) (hbl : b.location = l) : a = b := by
  induction trace with
  | nil =>
      cases ha
  | cons x xs ih =>
      have hxs : (writers xs).Nodup := by
        by_cases hwx : x.write = true
        · rw [writers_cons, if_pos hwx] at hu
          exact (List.nodup_cons.mp hu).2
        · rw [writers_cons, if_neg hwx] at hu
          exact hu
      -- Bind the head's location once: the dev toolchain's parser
      -- intermittently rejects the field projection spelled at each use
      -- site in this branch ("unknown identifier 'x.location'").
      let xl := x.location
      rcases List.mem_cons.mp ha with rfl | ha'
      · rcases List.mem_cons.mp hb with rfl | hb'
        · rfl
        · have hndup : (xl :: writers xs).Nodup := by
            simpa only [writers, haw, List.filter_cons_of_pos, List.map_cons] using hu
          rw [← hal] at hbl
          exact False.elim
            ((List.nodup_cons.mp hndup).1
              (mem_writes xs xl |>.mpr ⟨b, hb', hbw, hbl⟩))
      · rcases List.mem_cons.mp hb with rfl | hb'
        · have hndup : (xl :: writers xs).Nodup := by
            simpa only [writers, hbw, List.filter_cons_of_pos, List.map_cons] using hu
          exact False.elim
            ((List.nodup_cons.mp hndup).1
              (mem_writes xs xl |>.mpr ⟨a, ha', haw, hal.trans hbl.symm⟩))
        · exact ih hxs ha' hb'

/-- A `UniqueWriter` trace has no two write accesses at the same location:
    any two of them are the same access.  This is the write/write connection
    to `raceFree`: `conflict g a b` for two writes requires distinct threads
    and the same location, which this theorem forbids — so a launch whose
    trace is `UniqueWriter` cannot contain a write/write conflict, regardless
    of epochs or ordering.  (It says nothing about read/write pairs, which
    `conflict` also admits; that is a separate obligation.) -/
theorem UniqueWriter_implies_no_write_conflict (trace : List Access)
    (hu : UniqueWriter trace) (a b : Access)
    (ha : a ∈ trace) (hb : b ∈ trace)
    (haw : a.write = true) (hbw : b.write = true)
    (hle : a.location = b.location) : a = b :=
  writes_nodup_at_most_one trace a.location hu a b ha hb haw hbw rfl hle.symm

#print axioms LarkUniqueWriter.writers
#print axioms LarkUniqueWriter.UniqueWriter
#print axioms LarkUniqueWriter.injOn
#print axioms LarkUniqueWriter.writers_cons
#print axioms LarkUniqueWriter.mem_writes
#print axioms LarkUniqueWriter.filter_idempotent
#print axioms LarkUniqueWriter.UniqueWriter_nil
#print axioms LarkUniqueWriter.UniqueWriter_single
#print axioms LarkUniqueWriter.UniqueWriter_cons
#print axioms LarkUniqueWriter.UniqueWriter_append
#print axioms LarkUniqueWriter.writers_filter_writes
#print axioms LarkUniqueWriter.UniqueWriter_filter_writes
#print axioms LarkUniqueWriter.injOn_of_global
#print axioms LarkUniqueWriter.UniqueWriter_of_injective
#print axioms LarkUniqueWriter.UniqueWriter_of_writes_eq_map
#print axioms LarkUniqueWriter.writes_nodup_at_most_one
#print axioms LarkUniqueWriter.UniqueWriter_implies_no_write_conflict

end LarkUniqueWriter
/-
  Lark.RaceFree — race freedom from a unique writer plus a buffer split.

  `raceFree` (Lark.Model) is a `Bool` predicate over the recorded trace: it
  is true exactly when no pair of accesses conflicts.  Deciding it directly
  compares every pair of accesses — exact, but hopeless for a full-shape
  kernel (768² pairs for the reduced slot-copy trace) and reusable for
  nothing.  This file gives the structural form a certificate needs instead,
  in the same spirit as Lark.Bias (`Owned` and `owned_raceFree`) but not
  tied to its cell addressing.

  `raceFree_of_uniqueWriter_splits` discharges the `race_free` obligation
  for any trace with three single-pass properties: the written locations are
  unique (`LarkUniqueWriter.UniqueWriter`), every write lands in one buffer
  (`BufferSplit`), and every read stays out of it (`BufferReadOnly`).  The
  proof splits each access pair on the two write flags.  read/read dies on
  `conflict`'s `write || write` conjunct; read/write in both directions dies
  on `sameLocation`'s buffer comparison; write/write dies on
  `LarkUniqueWriter.UniqueWriter_implies_no_write_conflict` (two writes to
  the same location are the same access, hence the same thread, which
  `conflict`'s thread-distinctness guard forbids).  None of the four cases
  looks at `ordered`: the write-flag and buffer conjuncts of `conflict`
  already fail.

  For a certificate over a concrete trace the three properties are
  single-pass predicates, so they close with `decide` in one pass each —
  one `Nodup` check over the written locations plus two scans — replacing
  the 768² pair evaluations a direct `raceFree` decide would perform.
-/

namespace LarkRaceFree

open Lark

/-! ## The obligations -/

/-- The write side of the buffer split: every write in the trace lands in
    the single write buffer `wbuf`.  A certificate discharges it with one
    `decide` pass over the concrete trace (every access checks a write flag
    and a buffer equality), not by scanning access pairs. -/
def BufferSplit (wbuf : Nat) (tr : List Access) : Prop :=
  ∀ a ∈ tr, a.write = true → a.location.buffer = wbuf

/-- The read side of the buffer split: every access that is not a write
    reads from a buffer other than `wbuf`.  Paired with `BufferSplit`, the
    trace touches two disjoint buffer worlds — writes in `wbuf`, reads
    elsewhere — which is exactly the shape `sameLocation`'s buffer
    comparison needs to kill read/write conflicts.  The `≠ wbuf` form (rather
    than an ordering such as `buffer < wbuf`) is the honest one:
    `sameLocation` compares buffer identities, so no ordering assumption on
    `wbuf` is made or needed. -/
def BufferReadOnly (wbuf : Nat) (tr : List Access) : Prop :=
  ∀ a ∈ tr, a.write = false → a.location.buffer ≠ wbuf

-- ------------------------------------------------------------------ helpers

private theorem sameLocation_true (a b : Location) :
    sameLocation a b = true ↔ a = b := by
  cases a
  cases b
  simp [sameLocation, Bool.and_eq_true, Location.mk.injEq, and_assoc]

-- ---------------------------------------------------------------- the lemma

/-- **The race-free obligation.** A trace whose written locations are
    unique, whose writes all land in one buffer `wbuf`, and whose reads all
    stay out of it, is race free: no pair of its accesses conflicts.  This
    is the structural form of the certificate's `race_free` slot — the
    four-way split on the two write flags of an access pair kills every case
    on a conjunct of `conflict` short of `ordered` (read/read: `write ||
    write` is false; read/write, both directions: the buffer conjunct of
    `sameLocation` is false by the split; write/write: unique written
    locations make the pair the same access, hence the same thread, against
    `conflict`'s thread-distinctness guard). -/
theorem raceFree_of_uniqueWriter_splits (g : Geometry) (tr : List Access) (wbuf : Nat)
    (hu : LarkUniqueWriter.UniqueWriter tr) (hw : BufferSplit wbuf tr)
    (hr : BufferReadOnly wbuf tr) : raceFree g tr = true := by
  apply List.all_eq_true.mpr
  intro a ha
  apply List.all_eq_true.mpr
  intro b hb
  cases hwa : a.write
  · cases hwb : b.write
    · -- read/read: no write in the pair, so `conflict`'s
      -- `a.write || b.write` conjunct is false.
      simp [conflict, hwa, hwb]
    · -- a reads, b writes: the buffers differ, so the buffer conjunct of
      -- `sameLocation` is false.
      have hbb : b.location.buffer = wbuf := hw b hb hwb
      have hab : a.location.buffer ≠ wbuf := hr a ha hwa
      have hsl : sameLocation a.location b.location = false := by
        simp [sameLocation, hbb, hab]
      simp [conflict, hsl, hwa, hwb]
  · cases hwb : b.write
    · -- a writes, b reads: the buffers differ, so the buffer conjunct of
      -- `sameLocation` is false.
      have hab : a.location.buffer = wbuf := hw a ha hwa
      have hne : wbuf ≠ b.location.buffer := Ne.symm (hr b hb hwb)
      have hsl : sameLocation a.location b.location = false := by
        simp [sameLocation, hab, hne]
      simp [conflict, hsl, hwa, hwb]
    · -- write/write: same location plus both writes makes the pair the
      -- same access (unique written locations), hence the same thread,
      -- against `conflict`'s thread-distinctness guard.
      cases hsl : sameLocation a.location b.location with
        | false => simp [conflict, hsl, hwa, hwb]
        | true =>
            have hle : a.location = b.location := (sameLocation_true _ _).mp hsl
            have heq : a = b := LarkUniqueWriter.UniqueWriter_implies_no_write_conflict
              tr hu a b ha hb hwa hwb hle
            have hne : a.thread = b.thread := congrArg (·.thread) heq
            simp [conflict, hsl, hwa, hwb, hne]

#print axioms LarkRaceFree.BufferSplit
#print axioms LarkRaceFree.BufferReadOnly
#print axioms LarkRaceFree.raceFree_of_uniqueWriter_splits

end LarkRaceFree
/-
  Lark.IndexEval — the index language as a function, bridged to
  row-major injectivity.

  Part 1 gives the machine's index expressions a total functional
  meaning.  `IndexAsFn` mirrors `Lark.evalIndex`'s case analysis but is
  total: no `Option`, no `int32` range check — exact integer arithmetic.
  (The machine's index registers are `Option Int` and `evalIndex` may
  return negative `Int`s, e.g. from `.sub`, so the total meaning lives in
  `Int`, not `Nat`: a `Nat → Nat` assignment cannot represent a negative
  register.)  `evalIndex_asFn_agrees` proves the meaning agrees with
  `evalIndex` wherever `evalIndex` returns a value.

  Part 2 closes the bridge for the address shape of a slot-copy store,
  `dst_base + wg * stride + tid` (with `wg` the machine's `bid =
  t / g.block` and `tid` the machine's `tid = t % g.block`; the exact
  contiguous shape `dst_base + (tid + wg * laneCount)` is the case
  `stride = laneCount`):

  - `slotAddr_eval`: a machine evaluation of the expression is the
    row-major address `base + wg * stride + tid` at the `Nat` level;
  - `slotOffset_inj` / `slotAddr_inj`: on the active (tid, wg) set
    (`tid < laneCount`, `wg < wgs`, `laneCount ≤ stride`), two threads
    with the same address are the same thread — discharged by
    `LarkIndexInj.rowMajor_inj`, not by a trace enumeration;
  - `slotCopy_exactly_once`: a launch whose writes are exactly one per
    active thread at those addresses writes every location at most once
    (combined with `LarkUniqueWriter.UniqueWriter_of_injective`).
-/

namespace LarkIndexEval

open Lark

variable {α : Type}

/-! ### Part 1 — the index language as a function -/

/-- The total read of the machine's index registers for thread `t`:
    register `r` evaluates to the stored value, or `0` when unset.  The
    `0` default is harmless for agreement with `evalIndex`: an unset
    register makes `evalIndex` return `none`, where no agreement is
    owed. -/
def flattenIndex (t : Nat) (s : State α) : Nat → Int :=
  fun r => (s.indices t r).getD 0

/-- The total functional meaning of an index expression: the case
    analysis of `Lark.evalIndex` without `Option` and without the `int32`
    range check — exact integer arithmetic, total on every expression and
    every assignment.  `tid`/`bid`/`bdim` read the geometry and thread id
    exactly as `evalIndex` does; `.ivar r` reads the assignment
    (typically `flattenIndex t s`).  Division and modulo are totalized to
    `0` when the divisor is `0`, a case where `evalIndex` returns
    `none` anyway.  `.min`/`.max` are the SDK's signed minimum/maximum
    (`index.min`/`index.max`, `loom/dialect/index/defs.py:358-386`); on
    `Int`, `min`/`max` are definitionally the signed `if x ≤ y` forms, so
    no totalization is needed - they are total already. -/
def IndexAsFn (g : Geometry) (t : Nat) (assign : Nat → Int) : Index → Int
  | .const n => n
  | .tid => Int.ofNat (t % g.block)
  | .bid => Int.ofNat (t / g.block)
  | .bdim => Int.ofNat g.block
  | .ivar r => assign r
  | .add a b => IndexAsFn g t assign a + IndexAsFn g t assign b
  | .sub a b => IndexAsFn g t assign a - IndexAsFn g t assign b
  | .mul a b => IndexAsFn g t assign a * IndexAsFn g t assign b
  | .div a b =>
      let y := IndexAsFn g t assign b
      if y = 0 then 0 else IndexAsFn g t assign a / y
  | .mod a b =>
      let y := IndexAsFn g t assign b
      if y = 0 then 0 else IndexAsFn g t assign a % y
  | .min a b => min (IndexAsFn g t assign a) (IndexAsFn g t assign b)
  | .max a b => max (IndexAsFn g t assign a) (IndexAsFn g t assign b)

/-! ### Agreement with the machine -/

/-- `int32 n` returns `some v` only when `v` is `n` itself (and `n`
    fits in int32). -/
theorem int32_some (n v : Int) : int32 n = some v → v = n := by
  intro h
  simp only [int32] at h
  by_cases hc : 0 ≤ n ∧ n < 2147483648
  · simp [hc] at h
    exact h.symm
  · simp [hc] at h

/-- **Agreement of the total meaning with the machine.**
    Discharges the "index arithmetic" half of the certificate: wherever
    `evalIndex` returns a value, `IndexAsFn` computes the same value,
    under the register assignment `flattenIndex t s`.  This is the
    honest form of the statement: the machine's index registers are
    `Option Int` and `evalIndex` may return negative `Int`s (e.g. from
    `.sub`), so the total meaning lives in `Int`, not `Nat`. -/
theorem evalIndex_asFn_agrees (g : Geometry) (t : Nat) (s : State α) (e : Index) (v : Int) :
    evalIndex g t s e = some v → IndexAsFn g t (flattenIndex t s) e = v := by
  induction e generalizing v with
  | const n =>
      intro he
      simp only [IndexAsFn]
      rcases (int32_some n v he) with rfl
      rfl
  | tid =>
      intro he
      simp only [IndexAsFn]
      rcases (int32_some (Int.ofNat (t % g.block)) v he) with rfl
      rfl
  | bid =>
      intro he
      simp only [IndexAsFn]
      rcases (int32_some (Int.ofNat (t / g.block)) v he) with rfl
      rfl
  | bdim =>
      intro he
      simp only [IndexAsFn]
      rcases (int32_some (Int.ofNat g.block) v he) with rfl
      rfl
  | ivar r =>
      intro he
      dsimp only [evalIndex] at he
      simp only [IndexAsFn, flattenIndex]
      rw [he]
      simp
  | add a b ih_a ih_b =>
      intro he
      have hsum : Option.bind (evalIndex g t s a)
          (fun x => Option.bind (evalIndex g t s b) (fun y => int32 (x + y))) = some v := he
      rw [Option.bind_eq_some] at hsum
      obtain ⟨x, hxa, h₁⟩ := hsum
      have hinner : Option.bind (evalIndex g t s b) (fun y => int32 (x + y)) = some v := h₁
      rw [Option.bind_eq_some] at hinner
      obtain ⟨y, hyb, h₂⟩ := hinner
      have hx : IndexAsFn g t (flattenIndex t s) a = x := ih_a x hxa
      have hy : IndexAsFn g t (flattenIndex t s) b = y := ih_b y hyb
      rcases (int32_some (x + y) v h₂) with rfl
      simp only [IndexAsFn]
      rw [hx, hy]
  | sub a b ih_a ih_b =>
      intro he
      have hsum : Option.bind (evalIndex g t s a)
          (fun x => Option.bind (evalIndex g t s b) (fun y => int32 (x - y))) = some v := he
      rw [Option.bind_eq_some] at hsum
      obtain ⟨x, hxa, h₁⟩ := hsum
      have hinner : Option.bind (evalIndex g t s b) (fun y => int32 (x - y)) = some v := h₁
      rw [Option.bind_eq_some] at hinner
      obtain ⟨y, hyb, h₂⟩ := hinner
      have hx : IndexAsFn g t (flattenIndex t s) a = x := ih_a x hxa
      have hy : IndexAsFn g t (flattenIndex t s) b = y := ih_b y hyb
      rcases (int32_some (x - y) v h₂) with rfl
      simp only [IndexAsFn]
      rw [hx, hy]
  | mul a b ih_a ih_b =>
      intro he
      have hsum : Option.bind (evalIndex g t s a)
          (fun x => Option.bind (evalIndex g t s b) (fun y => int32 (x * y))) = some v := he
      rw [Option.bind_eq_some] at hsum
      obtain ⟨x, hxa, h₁⟩ := hsum
      have hinner : Option.bind (evalIndex g t s b) (fun y => int32 (x * y)) = some v := h₁
      rw [Option.bind_eq_some] at hinner
      obtain ⟨y, hyb, h₂⟩ := hinner
      have hx : IndexAsFn g t (flattenIndex t s) a = x := ih_a x hxa
      have hy : IndexAsFn g t (flattenIndex t s) b = y := ih_b y hyb
      rcases (int32_some (x * y) v h₂) with rfl
      simp only [IndexAsFn]
      rw [hx, hy]
  | div a b ih_a ih_b =>
      intro he
      have hsum : Option.bind (evalIndex g t s a) (fun x₁ => Option.bind (evalIndex g t s b)
          (fun y => if y = 0 ∨ x₁ < 0 ∨ y < 0 then none else some (x₁ / y))) = some v := he
      rw [Option.bind_eq_some] at hsum
      obtain ⟨x, hxa, h₁⟩ := hsum
      have hinner : Option.bind (evalIndex g t s b)
          (fun y => if y = 0 ∨ x < 0 ∨ y < 0 then none else some (x / y)) = some v := h₁
      rw [Option.bind_eq_some] at hinner
      obtain ⟨y, hyb, h₂⟩ := hinner
      simp at h₂
      by_cases hbad : y = 0 ∨ x < 0 ∨ y < 0
      · have : ¬(y = 0 ∨ x < 0 ∨ y < 0) := by
          rintro (rfl | hlx | hly)
          · exact h₂.1.1 rfl
          · exact Int.not_lt.2 h₂.1.2.1 hlx
          · exact Int.not_lt.2 h₂.1.2.2 hly
        contradiction
      · have hv : x / y = v := h₂.2
        subst hv
        have hx : IndexAsFn g t (flattenIndex t s) a = x := ih_a x hxa
        have hy : IndexAsFn g t (flattenIndex t s) b = y := ih_b y hyb
        simp only [IndexAsFn]
        rw [hy, hx]
        by_cases hy0 : y = 0
        · exact False.elim (hbad (Or.inl hy0))
        · simp [hy0]
  | mod a b ih_a ih_b =>
      intro he
      have hsum : Option.bind (evalIndex g t s a) (fun x₁ => Option.bind (evalIndex g t s b)
          (fun y => if y = 0 ∨ x₁ < 0 ∨ y < 0 then none else some (x₁ % y))) = some v := he
      rw [Option.bind_eq_some] at hsum
      obtain ⟨x, hxa, h₁⟩ := hsum
      have hinner : Option.bind (evalIndex g t s b)
          (fun y => if y = 0 ∨ x < 0 ∨ y < 0 then none else some (x % y)) = some v := h₁
      rw [Option.bind_eq_some] at hinner
      obtain ⟨y, hyb, h₂⟩ := hinner
      simp at h₂
      by_cases hbad : y = 0 ∨ x < 0 ∨ y < 0
      · have : ¬(y = 0 ∨ x < 0 ∨ y < 0) := by
          rintro (rfl | hlx | hly)
          · exact h₂.1.1 rfl
          · exact Int.not_lt.2 h₂.1.2.1 hlx
          · exact Int.not_lt.2 h₂.1.2.2 hly
        contradiction
      · have hv : x % y = v := h₂.2
        subst hv
        have hx : IndexAsFn g t (flattenIndex t s) a = x := ih_a x hxa
        have hy : IndexAsFn g t (flattenIndex t s) b = y := ih_b y hyb
        simp only [IndexAsFn]
        rw [hy, hx]
        by_cases hy0 : y = 0
        · exact False.elim (hbad (Or.inl hy0))
        · simp [hy0]
  | min a b ih_a ih_b =>
      intro he
      have hsum : Option.bind (evalIndex g t s a)
          (fun x => Option.bind (evalIndex g t s b) (fun y => int32 (min x y))) = some v := he
      rw [Option.bind_eq_some] at hsum
      obtain ⟨x, hxa, h₁⟩ := hsum
      have hinner : Option.bind (evalIndex g t s b) (fun y => int32 (min x y)) = some v := h₁
      rw [Option.bind_eq_some] at hinner
      obtain ⟨y, hyb, h₂⟩ := hinner
      have hx : IndexAsFn g t (flattenIndex t s) a = x := ih_a x hxa
      have hy : IndexAsFn g t (flattenIndex t s) b = y := ih_b y hyb
      rcases (int32_some (min x y) v h₂) with rfl
      simp only [IndexAsFn]
      rw [hx, hy]
  | max a b ih_a ih_b =>
      intro he
      have hsum : Option.bind (evalIndex g t s a)
          (fun x => Option.bind (evalIndex g t s b) (fun y => int32 (max x y))) = some v := he
      rw [Option.bind_eq_some] at hsum
      obtain ⟨x, hxa, h₁⟩ := hsum
      have hinner : Option.bind (evalIndex g t s b) (fun y => int32 (max x y)) = some v := h₁
      rw [Option.bind_eq_some] at hinner
      obtain ⟨y, hyb, h₂⟩ := hinner
      have hx : IndexAsFn g t (flattenIndex t s) a = x := ih_a x hxa
      have hy : IndexAsFn g t (flattenIndex t s) b = y := ih_b y hyb
      rcases (int32_some (max x y) v h₂) with rfl
      simp only [IndexAsFn]
      rw [hx, hy]

/-! ### Part 2 — the slot-copy store shape -/

/-- The slot-copy store address in the machine's index language:
    `dst_base + wg * stride + tid`, where `wg` is the machine's `bid`
    (`t / g.block`) and `tid` the machine's `tid` (`t % g.block`).
    This is the shape `dst_base + (tid + wg * laneCount)` with a per-row
    `stride` (the contiguous case is `stride = laneCount`). -/
def slotAddr (base stride : Nat) : Index :=
  .add (.const (Int.ofNat base))
       (.add (.mul .bid (.const (Int.ofNat stride))) .tid)

/-- The row-major form, at the `Nat` level, of the slot-copy address of
    thread `t`: `base + (t / g.block) * stride + (t % g.block)`, i.e.
    `base + wg * stride + tid`. -/
def slotOffset (g : Geometry) (base stride : Nat) (t : Nat) : Nat :=
  base + (t / g.block) * stride + (t % g.block)

/-- The location of the slot-copy store of thread `t` into global buffer
    `buffer` at base `base` with per-row `stride`: the machine writes the
    index value `slotOffset g base stride t` into the global, owner-0
    cell of that buffer. -/
def slotLoc (g : Geometry) (buffer base stride : Nat) (t : Nat) : Location :=
  ⟨.global, 0, buffer, slotOffset g base stride t⟩

/-- **Machine evaluation of the slot-copy address is the row-major
    address.**  Discharges the bridge between the machine's own index
    arithmetic (`evalIndex` over the `Index` tree) and the `Nat`
    row-major function that `LarkIndexInj` reasons about: whenever
    `evalIndex` evaluates the slot-copy address expression of thread `t`
    to a value, that value is exactly `base + wg * stride + tid` with
    `wg = t / g.block` and `tid = t % g.block`. -/
theorem slotAddr_eval (g : Geometry) (t base stride : Nat) (s : State α) (v : Int)
    (he : evalIndex g t s (slotAddr base stride) = some v) :
    v = Int.ofNat (slotOffset g base stride t) := by
  have h := evalIndex_asFn_agrees g t s (slotAddr base stride) v he
  have hcompute : IndexAsFn g t (flattenIndex t s) (slotAddr base stride) =
      Int.ofNat (slotOffset g base stride t) := by
    simp only [IndexAsFn, slotAddr]
    have hmul : Int.ofNat (t / g.block) * Int.ofNat stride =
        Int.ofNat ((t / g.block) * stride) := (Int.ofNat_mul (t / g.block) stride).symm
    have hadd₁ : Int.ofNat ((t / g.block) * stride) + Int.ofNat (t % g.block) =
        Int.ofNat ((t / g.block) * stride + (t % g.block)) :=
      (Int.ofNat_add ((t / g.block) * stride) (t % g.block)).symm
    have hadd₂ : Int.ofNat base + Int.ofNat ((t / g.block) * stride + (t % g.block)) =
        Int.ofNat (base + ((t / g.block) * stride + (t % g.block))) :=
      (Int.ofNat_add base ((t / g.block) * stride + (t % g.block))).symm
    rw [hmul, hadd₁, hadd₂, ← Nat.add_assoc]
    rfl
  rw [hcompute] at h
  exact h.symm

/-- **The slot-copy address map is injective on the active set (at the
    `Nat` level).**  Discharges a collision obligation structurally: two
    active threads (`tid < laneCount`, `wg < wgs`) whose
    `base + wg * stride + tid` addresses agree are the same thread —
    exactly the quotient/remainder argument of
    `LarkIndexInj.rowMajor_inj` with `cols = stride`; no trace
    enumeration.  Needs `laneCount ≤ stride` so that a row of
    `laneCount` consecutive addresses fits inside its stride. -/
theorem slotOffset_inj (g : Geometry) (wgs laneCount stride base : Nat)
    (t₁ t₂ : Nat)
    (htid₁ : t₁ % g.block < laneCount) (hwg₁ : t₁ / g.block < wgs)
    (htid₂ : t₂ % g.block < laneCount) (hwg₂ : t₂ / g.block < wgs)
    (hlane_stride : laneCount ≤ stride)
    (h : slotOffset g base stride t₁ = slotOffset g base stride t₂) :
    t₁ = t₂ := by
  unfold slotOffset at h
  simp only [Nat.add_assoc] at h
  have h' := Nat.add_left_cancel h
  have hrm : LarkIndexInj.rowMajor stride (t₁ % g.block) (t₁ / g.block) =
             LarkIndexInj.rowMajor stride (t₂ % g.block) (t₂ / g.block) := by
    simpa [LarkIndexInj.rowMajor] using h'
  have hc₁ : t₁ % g.block < stride := Nat.le_trans htid₁ hlane_stride
  have hc₂ : t₂ % g.block < stride := Nat.le_trans htid₂ hlane_stride
  rcases (LarkIndexInj.rowMajor_inj wgs stride (t₁ % g.block) (t₂ % g.block)
      (t₁ / g.block) (t₂ / g.block) hwg₁ hc₁ hwg₂ hc₂ hrm) with ⟨htid, hwg⟩
  rw [← Nat.div_add_mod t₁ g.block, ← Nat.div_add_mod t₂ g.block]
  rw [← htid, ← hwg]

/-- **Machine bridge: equal machine-evaluated slot-copy addresses force
    equal threads.**  Discharges the collision obligation of a real
    kernel: if two active threads (`tid < laneCount`, `wg < wgs`)
    evaluate `dst_base + wg * stride + tid` to the same int32 value,
    they are the same thread — via `slotAddr_eval` (Part 1) and
    `slotOffset_inj` (`LarkIndexInj.rowMajor_inj`), not by scanning the
    trace.  Side condition: `laneCount ≤ stride` (rows do not overlap). -/
theorem slotAddr_inj (g : Geometry) (wgs laneCount stride base : Nat)
    (t₁ t₂ : Nat)
    (htid₁ : t₁ % g.block < laneCount) (hwg₁ : t₁ / g.block < wgs)
    (htid₂ : t₂ % g.block < laneCount) (hwg₂ : t₂ / g.block < wgs)
    (hlane_stride : laneCount ≤ stride)
    (s : State α) (v : Int)
    (h₁ : evalIndex g t₁ s (slotAddr base stride) = some v)
    (h₂ : evalIndex g t₂ s (slotAddr base stride) = some v) :
    t₁ = t₂ := by
  have hv₁ : v = Int.ofNat (slotOffset g base stride t₁) := slotAddr_eval g t₁ base stride s v h₁
  have hv₂ : v = Int.ofNat (slotOffset g base stride t₂) := slotAddr_eval g t₂ base stride s v h₂
  have hofs : slotOffset g base stride t₁ = slotOffset g base stride t₂ :=
    (Int.ofNat_inj.1 (hv₂.symm.trans hv₁)).symm
  exact slotOffset_inj g wgs laneCount stride base t₁ t₂
    htid₁ hwg₁ htid₂ hwg₂ hlane_stride hofs

/-- **A real store lands at the slot location.**  Discharges the
    "address in range" side of the coverage obligation for a slot-copy
    store: when the machine evaluates the store's index expression for
    thread `t` and the offset is inside buffer `buffer` (not an input
    buffer), the `location` recorded in the trace is exactly
    `slotLoc g buffer base stride t`. -/
theorem slotAddr_location (layout : Layout) (g : Geometry)
    (buffer base stride : Nat) (t : Nat) (s : State α) (v : Int)
    (b : Buffer) (hb : layout.global[buffer]? = some b)
    (hrole : (b.role == .input) = false)
    (hs : slotOffset g base stride t < b.size)
    (he : evalIndex g t s (slotAddr base stride) = some v) :
    location layout g t .global buffer v true = some (slotLoc g buffer base stride t) := by
  have hv : v = Int.ofNat (slotOffset g base stride t) := slotAddr_eval g t base stride s v he
  subst hv
  have hnn : ¬ (Int.ofNat (slotOffset g base stride t) < 0) := by
    intro hlt
    have hnnat : slotOffset g base stride t < 0 := by
      rw [show (0 : Int) = Int.ofNat 0 from rfl] at hlt
      exact Int.ofNat_lt.1 hlt
    exact Nat.not_lt_zero (slotOffset g base stride t) hnnat
  have hdec : decide (Int.ofNat (slotOffset g base stride t) < 0) = false :=
    decide_eq_false hnn
  simp [location, slotLoc, hb, hrole, hs, hdec]

/-! ### The active set and the exactly-once closure -/

/-- The active threads of a slot-copy launch: workgroup `wg < wgs`, lane
    `tid < laneCount`, machine thread id `wg * g.block + tid`. -/
def activeThreads (g : Geometry) (wgs laneCount : Nat) : List Nat :=
  (List.range wgs).flatMap (fun wg =>
    (List.range laneCount).map (fun tid => wg * g.block + tid))

/-- Membership in the active set: `t` is active iff `t = wg * g.block +
    tid` for a `wg < wgs` and a `tid < laneCount`. -/
theorem activeThreads_mem {g : Geometry} {wgs laneCount t : Nat} :
    t ∈ activeThreads g wgs laneCount ↔
      ∃ wg tid, wg < wgs ∧ tid < laneCount ∧ t = wg * g.block + tid := by
  unfold activeThreads
  constructor
  · intro ht
    rcases (List.mem_flatMap.1 ht) with ⟨wg, hwg, h⟩
    rcases (List.mem_map.1 h) with ⟨tid, htid, rfl⟩
    exact ⟨wg, tid, LarkIndexInj.mem_range.1 hwg, LarkIndexInj.mem_range.1 htid, rfl⟩
  · rintro ⟨wg, tid, hwg, htid, rfl⟩
    refine List.mem_flatMap_of_mem (LarkIndexInj.mem_range.mpr hwg) ?_
    exact List.mem_map.mpr ⟨tid, LarkIndexInj.mem_range.mpr htid, rfl⟩

/-- **The active set has no duplicate threads.**  Discharges the
    "no duplicate work items" premise that
    `LarkUniqueWriter.injOn` needs for the
    active-thread list: `laneCount ≤ g.block` keeps each row of
    `laneCount` lanes inside one block, so `wg * g.block + tid` is
    unique per (wg, tid). -/
theorem activeThreads_nodup (g : Geometry) (wgs laneCount : Nat)
    (hlane : laneCount ≤ g.block) : (activeThreads g wgs laneCount).Nodup := by
  unfold List.Nodup
  dsimp only [activeThreads]
  rw [List.pairwise_flatMap]
  constructor
  · -- within one workgroup: distinct lanes give distinct threads
    intro wg hwg
    rw [List.pairwise_map, List.pairwise_iff_forall_sublist]
    rintro tid₁ tid₂ hsub heq
    have hne := (List.pairwise_iff_forall_sublist.mp List.nodup_range) hsub
    exact hne (Nat.add_left_cancel heq)
  · -- between workgroups: distinct workgroups give disjoint rows
    rw [List.pairwise_iff_forall_sublist]
    rintro wg₁ wg₂ hsub
    have hne := (List.pairwise_iff_forall_sublist.mp List.nodup_range) hsub
    rintro tid₁ h₁ tid₂ h₂ heq
    rcases (List.mem_map.1 h₁) with ⟨tid₁a, htid₁, rfl⟩
    rcases (List.mem_map.1 h₂) with ⟨tid₂a, htid₂, rfl⟩
    by_cases hblock : 0 < g.block
    · -- divide by the block size: the quotients are the workgroups
      have hlt₁ : tid₁a < g.block := Nat.le_trans (LarkIndexInj.mem_range.1 htid₁) hlane
      have hlt₂ : tid₂a < g.block := Nat.le_trans (LarkIndexInj.mem_range.1 htid₂) hlane
      have hq : (wg₁ * g.block + tid₁a) / g.block = (wg₂ * g.block + tid₂a) / g.block := by
        rw [heq]
      have hq₁ : (wg₁ * g.block + tid₁a) / g.block = wg₁ := by
        rw [Nat.add_comm, Nat.add_mul_div_right _ _ hblock,
            Nat.div_eq_of_lt hlt₁, Nat.zero_add]
      have hq₂ : (wg₂ * g.block + tid₂a) / g.block = wg₂ := by
        rw [Nat.add_comm, Nat.add_mul_div_right _ _ hblock,
            Nat.div_eq_of_lt hlt₂, Nat.zero_add]
      have hwgeq : wg₁ = wg₂ := by rw [hq₁, hq₂] at hq; exact hq
      exact hne hwgeq
    · -- `g.block = 0` forces `laneCount = 0`, so no lane exists
      have hb0 : g.block = 0 := Nat.eq_zero_of_le_zero (Nat.not_lt.mp hblock)
      have hlc : laneCount = 0 :=
        Nat.eq_zero_of_le_zero (Nat.le_trans hlane (Nat.le_of_eq hb0))
      subst hlc
      rcases (List.mem_map.1 h₁) with ⟨a, ha, _⟩
      have hlt : a < 0 := LarkIndexInj.mem_range.1 ha
      exact Nat.not_lt_zero a hlt

/-- **The slot-copy address map is injective on the active set, at the
    location level.**  Discharges the position-level injectivity of the
    write map `slotLoc` for the exactly-once closure: two active threads
    storing into the same global location are the same thread.  Needs
    `laneCount ≤ g.block` (the active set is a rectangle in (tid, wg)
    coordinates) and `laneCount ≤ stride` (destination rows do not
    overlap). -/
theorem activeThreads_slotOffset_inj (g : Geometry) (wgs laneCount stride base : Nat)
    (hlane_block : laneCount ≤ g.block) (hlane_stride : laneCount ≤ stride)
    (t₁ t₂ : Nat)
    (ht₁ : t₁ ∈ activeThreads g wgs laneCount)
    (ht₂ : t₂ ∈ activeThreads g wgs laneCount)
    (h : slotOffset g base stride t₁ = slotOffset g base stride t₂) :
    t₁ = t₂ := by
  have h₁ : ∃ wg tid, wg < wgs ∧ tid < laneCount ∧ t₁ = wg * g.block + tid := activeThreads_mem.1 ht₁
  rcases h₁ with ⟨wg₁, tid₁, hwg₁, htid₁, rfl⟩
  have h₂ : ∃ wg tid, wg < wgs ∧ tid < laneCount ∧ t₂ = wg * g.block + tid := activeThreads_mem.1 ht₂
  rcases h₂ with ⟨wg₂, tid₂, hwg₂, htid₂, rfl⟩
  by_cases hblock : 0 < g.block
  · -- slotOffset (wg * g.block + tid) = base + wg * stride + tid
    have hlt₁ : tid₁ < g.block := Nat.le_trans htid₁ hlane_block
    have hlt₂ : tid₂ < g.block := Nat.le_trans htid₂ hlane_block
    have hs₁ : slotOffset g base stride (wg₁ * g.block + tid₁) = base + wg₁ * stride + tid₁ := by
      unfold slotOffset
      rw [show (wg₁ * g.block + tid₁) / g.block = wg₁ by
        rw [Nat.add_comm, Nat.add_mul_div_right _ _ hblock, Nat.div_eq_of_lt hlt₁, Nat.zero_add],
          show (wg₁ * g.block + tid₁) % g.block = tid₁ by
        rw [Nat.add_comm, Nat.add_mul_mod_self_right, Nat.mod_eq_of_lt hlt₁]]
    have hs₂ : slotOffset g base stride (wg₂ * g.block + tid₂) = base + wg₂ * stride + tid₂ := by
      unfold slotOffset
      rw [show (wg₂ * g.block + tid₂) / g.block = wg₂ by
        rw [Nat.add_comm, Nat.add_mul_div_right _ _ hblock, Nat.div_eq_of_lt hlt₂, Nat.zero_add],
          show (wg₂ * g.block + tid₂) % g.block = tid₂ by
        rw [Nat.add_comm, Nat.add_mul_mod_self_right, Nat.mod_eq_of_lt hlt₂]]
    rw [hs₁, hs₂] at h
    simp only [Nat.add_assoc] at h
    have h' := Nat.add_left_cancel h
    have hrm : LarkIndexInj.rowMajor stride tid₁ wg₁ = LarkIndexInj.rowMajor stride tid₂ wg₂ := by
      simpa [LarkIndexInj.rowMajor] using h'
    have hc₁ : tid₁ < stride := Nat.le_trans htid₁ hlane_stride
    have hc₂ : tid₂ < stride := Nat.le_trans htid₂ hlane_stride
    rcases (LarkIndexInj.rowMajor_inj wgs stride tid₁ tid₂ wg₁ wg₂
        hwg₁ hc₁ hwg₂ hc₂ hrm) with ⟨htid, hwg⟩
    rw [← htid, ← hwg]
  · -- `g.block = 0` forces `laneCount = 0`, so no active lane exists
    have hb0 : g.block = 0 := Nat.eq_zero_of_le_zero (Nat.not_lt.mp hblock)
    have hlc : laneCount = 0 :=
      Nat.eq_zero_of_le_zero (Nat.le_trans hlane_block (Nat.le_of_eq hb0))
    subst hlc
    exact False.elim (Nat.not_lt_zero tid₁ htid₁)

/-- **Exactly-once writes for a slot-copy launch.**  The Part 2 closure:
    takes the side conditions (`laneCount ≤ g.block`: the active lanes fit
    in one machine block, so the active set is the (tid, wg) rectangle;
    `laneCount ≤ stride`: destination rows do not overlap) and returns
    that the launch writes every location at most once.  It does NOT take
    injectivity as a hypothesis: injectivity is derived here from
    `LarkIndexInj.rowMajor_inj` via `activeThreads_slotOffset_inj`, and
    combined with `LarkUniqueWriter.UniqueWriter_of_injective`.  The
    structural hypothesis `hw` says the launch's writes are exactly one
    per active thread, at the slot-copy address — the program-level fact
    a certificate about the kernel supplies; together with the
    conclusion, "exactly once" = once per active thread (`hw`) and never
    twice (this theorem). -/
theorem slotCopy_exactly_once (g : Geometry) (buffer wgs laneCount stride base : Nat)
    (trace : List Access)
    (hlane_block : laneCount ≤ g.block)
    (hlane_stride : laneCount ≤ stride)
    (hw : LarkUniqueWriter.writers trace =
           (activeThreads g wgs laneCount).map (slotLoc g buffer base stride ·)) :
    LarkUniqueWriter.UniqueWriter trace := by
  exact LarkUniqueWriter.UniqueWriter_of_writes_eq_map
    (activeThreads g wgs laneCount) (slotLoc g buffer base stride ·) trace hw
    (activeThreads_nodup g wgs laneCount hlane_block)
    (fun t₁ t₂ ht₁ ht₂ hloc =>
      activeThreads_slotOffset_inj g wgs laneCount stride base
        hlane_block hlane_stride t₁ t₂ ht₁ ht₂ (congrArg (·.offset) hloc))

#print axioms LarkIndexEval.evalIndex_asFn_agrees
#print axioms LarkIndexEval.slotAddr_eval
#print axioms LarkIndexEval.slotOffset_inj
#print axioms LarkIndexEval.slotAddr_inj
#print axioms LarkIndexEval.slotAddr_location
#print axioms LarkIndexEval.activeThreads_mem
#print axioms LarkIndexEval.activeThreads_nodup
#print axioms LarkIndexEval.activeThreads_slotOffset_inj
#print axioms LarkIndexEval.slotCopy_exactly_once
-- The new `Index` constructors of the machine-model extension
-- (`index.min`/`index.max`): data declarations, but the change that
-- introduced them asks for their footprint on the record.
#print axioms Lark.Index.min
#print axioms Lark.Index.max

end LarkIndexEval
/-
  Lark.Preserve — memory outside an untouched region survives a GPU launch.

  The model is an interpreter (Lark.Model): `execute` and the `run*` family
  thread a `State` and may only change `memory` through `.store`, and every
  store records a write `Access` into the trace.  A region `R` is "untouched"
  by a trace when no write access recorded in the trace lands inside `R`;
  this file proves that any such region is preserved across a full
  `runLaunch`, regardless of the buffer list the launch was seeded with.
-/

namespace LarkPreserve

open Lark

variable {α : Type}

/-- A trace leaves R untouched: it records no write to a location in R. -/
def untouched (R : Location → Prop) (trace : List Access) : Prop :=
  ∀ a ∈ trace, a.write = true → ¬ R a.location

/-- Two memories agree on R. -/
def AgreeOn (R : Location → Prop) (m n : Location → Option α) : Prop :=
  ∀ l, R l → m l = n l

-- ---------------------------------------------------------------- helpers

/-- `none` is not equal to `some a`. -/
theorem none_ne_some (a : α) : (none : Option α) = some a → False :=
  Option.noConfusion

/-- A trace that is untouched after concatenation leaves the right operand untouched. -/
theorem untouched_append (R : Location → Prop) (as bs : List Access)
    (h : untouched R (as ++ bs)) : untouched R bs := by
  intro a ha hw
  exact h a (List.mem_append_right as ha) hw

/-- `untouched` sees only the written set: a trace leaves `R` untouched
    whenever its writer list avoids `R`. Reads play no part in `untouched`,
    so a certificate may discharge the premise from the structural writer
    characterisation alone, without enumerating the trace's fields. -/
theorem untouched_of_writers (R : Location → Prop) (trace : List Access)
    (L : List Location) (hw : LarkUniqueWriter.writers trace = L)
    (hL : ∀ x ∈ L, ¬ R x) : untouched R trace := by
  intro a ha hw'
  have hl : a.location ∈ LarkUniqueWriter.writers trace :=
    (LarkUniqueWriter.mem_writes trace a.location).mpr ⟨a, ha, hw', rfl⟩
  rw [hw] at hl
  exact hL a.location hl

/-- Evaluating an expression never changes memory. -/
theorem evalExpr_memory (ops : Ops α) (layout : Layout) (g : Geometry) (t : Nat)
    (e : Expr) (s s' : State α) (v : α)
    (he : evalExpr ops layout g t e s = some (v, s')) :
    s'.memory = s.memory := by
  induction e generalizing s s' v with
  | lit n d =>
      by_cases hd : d = 0
      · simp only [evalExpr, hd] at he
        simp at he
      · simp only [evalExpr, hd] at he
        simp at he
        exact (congrArg (fun p : State α => p.memory) he.2).symm
  | reg r =>
      cases hv : s.regs t r with
      | none =>
          simp only [evalExpr, hv] at he
          simp at he
      | some val =>
          simp only [evalExpr, hv] at he
          simp at he
          exact (congrArg (fun p : State α => p.memory) he.2).symm
  | load space buffer ix =>
      cases hi : evalIndex g t s ix with
      | none =>
          simp only [evalExpr, hi] at he
          simp at he
      | some i =>
          simp only [evalExpr, hi] at he
          simp at he
          cases hl : location layout g t space buffer i false with
          | none =>
              simp only [hl] at he
              simp at he
          | some l =>
              simp only [hl] at he
              simp at he
              cases hm : s.memory l with
              | none =>
                  simp only [hm] at he
                  simp at he
              | some val =>
                  simp only [hm] at he
                  simp at he
                  exact ((congrArg (fun p : State α => p.memory) he.2).symm).trans
                    (by simp [record])
  | bin op a b iha ihb =>
      cases ha : evalExpr ops layout g t a s with
      | none =>
          simp only [evalExpr, ha] at he
          simp at he
      | some p₁ =>
          rcases p₁ with ⟨va, s₁⟩
          simp only [evalExpr, ha] at he
          simp at he
          cases hb : evalExpr ops layout g t b s₁ with
          | none =>
              simp only [hb] at he
              simp at he
          | some p₂ =>
              rcases p₂ with ⟨vb, s₂⟩
              simp only [hb] at he
              simp at he
              exact (Eq.trans (Eq.trans (congrArg (fun p : State α => p.memory) he.2).symm
                (ihb s₁ s₂ vb hb)) (iha s s₁ va ha))

/-- Evaluating an expression only prepends read accesses to the trace. -/
theorem evalExpr_trace_prepend (ops : Ops α) (layout : Layout) (g : Geometry)
    (t : Nat) (e : Expr) (s s' : State α) (v : α)
    (he : evalExpr ops layout g t e s = some (v, s')) :
    ∃ xs : List Access, s'.trace = xs ++ s.trace := by
  induction e generalizing s s' v with
  | lit n d =>
      by_cases hd : d = 0
      · simp only [evalExpr, hd] at he
        simp at he
      · simp only [evalExpr, hd] at he
        simp at he
        exact ⟨[], (congrArg (fun p : State α => p.trace) he.2).symm⟩
  | reg r =>
      cases hv : s.regs t r with
      | none =>
          simp only [evalExpr, hv] at he
          simp at he
      | some val =>
          simp only [evalExpr, hv] at he
          simp at he
          exact ⟨[], (congrArg (fun p : State α => p.trace) he.2).symm⟩
  | load space buffer ix =>
      cases hi : evalIndex g t s ix with
      | none =>
          simp only [evalExpr, hi] at he
          simp at he
      | some i =>
          simp only [evalExpr, hi] at he
          simp at he
          cases hl : location layout g t space buffer i false with
          | none =>
              simp only [hl] at he
              simp at he
          | some l =>
              simp only [hl] at he
              simp at he
              cases hm : s.memory l with
              | none =>
                  simp only [hm] at he
                  simp at he
              | some val =>
                  simp only [hm] at he
                  simp at he
                  refine ⟨[⟨t, l, false, s.epochs t⟩], ?_⟩
                  rw [← he.2]
                  simp [record]
  | bin op a b iha ihb =>
      cases ha : evalExpr ops layout g t a s with
      | none =>
          simp only [evalExpr, ha] at he
          simp at he
      | some p₁ =>
          rcases p₁ with ⟨va, s₁⟩
          simp only [evalExpr, ha] at he
          simp at he
          cases hb : evalExpr ops layout g t b s₁ with
          | none =>
              simp only [hb] at he
              simp at he
          | some p₂ =>
              rcases p₂ with ⟨vb, s₂⟩
              simp only [hb] at he
              simp at he
              obtain ⟨xs₁, hxs₁⟩ := ihb s₁ s₂ vb hb
              obtain ⟨xs₂, hxs₂⟩ := iha s s₁ va ha
              refine ⟨xs₁ ++ xs₂, ?_⟩
              rw [← he.2, hxs₁, List.append_assoc, hxs₂]

-- ---------------------------------------------------------------- execute

/-- One `execute` step either leaves memory alone, or writes exactly one cell;
    in either case the trace only grows by a prefix of recorded accesses. -/
theorem execute_step_case (ops : Ops α) (layout : Layout) (g : Geometry) (t : Nat)
    (i : Instr) (s s' : State α)
    (he : execute ops layout g t i s = some s') :
    (s'.memory = s.memory ∨
      ∃ loc, (∃ a ∈ s'.trace, a.write = true ∧ a.location = loc) ∧
        ∃ v, s'.memory = fun l => if l = loc then some v else s.memory l) ∧
    ∃ xs : List Access, s'.trace = xs ++ s.trace := by
  cases i with
  | index r ix =>
      simp only [execute] at he
      simp at he
      rw [Option.bind_eq_some] at he
      obtain ⟨v, hv, hnext⟩ := he
      rw [Option.some_inj] at hnext
      constructor
      · left
        rw [← hnext]
        simp [advance]
      · refine ⟨[], ?_⟩
        have htr : s'.trace = s.trace := by
          rw [← hnext]
          simp [advance]
        rw [htr]
        simp
  | assign r e =>
      simp only [execute] at he
      simp at he
      rw [Option.bind_eq_some] at he
      obtain ⟨p, hexpr, hnext⟩ := he
      rcases p with ⟨v, s₁⟩
      rw [Option.some_inj] at hnext
      constructor
      · left
        rw [← hnext]
        simp [advance]
        exact evalExpr_memory ops layout g t e s s₁ v hexpr
      · obtain ⟨xs₁, hxs₁⟩ := evalExpr_trace_prepend ops layout g t e s s₁ v hexpr
        refine ⟨xs₁, ?_⟩
        have htr : s'.trace = s₁.trace := by
          rw [← hnext]
          simp [advance]
        rw [htr, hxs₁]
  | store space buffer ix e =>
      simp only [execute] at he
      simp at he
      rw [Option.bind_eq_some] at he
      obtain ⟨index, hi, h1⟩ := he
      rw [Option.bind_eq_some] at h1
      obtain ⟨loc, hl, h2⟩ := h1
      rw [Option.bind_eq_some] at h2
      obtain ⟨p, hexpr, h3⟩ := h2
      rcases p with ⟨v, s₁⟩
      rw [Option.some_inj] at h3
      have hmem : s'.memory = fun l => if l = loc then some v else s₁.memory l := by
        rw [← h3]
        funext l
        simp [advance, record]
      have htr0 : s'.trace = ⟨t, loc, true, s₁.epochs t⟩ :: s₁.trace := by
        rw [← h3]
        simp [advance, record]
      have hacc : ∃ a ∈ s'.trace, a.write = true ∧ a.location = loc := by
        refine ⟨⟨t, loc, true, s₁.epochs t⟩, ?_, rfl, rfl⟩
        rw [htr0]
        simp
      refine ⟨Or.inr ⟨loc, hacc, v, ?_⟩, ?_⟩
      · rw [hmem]
        rw [evalExpr_memory ops layout g t e s s₁ v hexpr]
      · obtain ⟨xs₁, hxs₁⟩ := evalExpr_trace_prepend ops layout g t e s s₁ v hexpr
        refine ⟨⟨t, loc, true, s₁.epochs t⟩ :: xs₁, ?_⟩
        rw [htr0, List.cons_append, hxs₁]
  | branch p target =>
      simp only [execute] at he
      simp at he
      rw [Option.bind_eq_some] at he
      obtain ⟨yes, hyes, hnext⟩ := he
      rw [Option.some_inj] at hnext
      constructor
      · left
        rw [← hnext]
        simp [advance]
      · refine ⟨[], ?_⟩
        have htr : s'.trace = s.trace := by
          rw [← hnext]
          simp [advance]
        rw [htr]
        simp
  | jump target =>
      simp only [execute] at he
      simp at he
      constructor
      · left
        rw [← he]
        simp [advance]
      · refine ⟨[], ?_⟩
        have htr : s'.trace = s.trace := by
          rw [← he]
          simp [advance]
        rw [htr]
        simp
  | barrier c =>
      simp only [execute] at he
      simp at he
  | halt =>
      simp only [execute] at he
      simp at he

/-- `execute` records its accesses by prepending them to the trace. -/
theorem execute_trace_prepend (ops : Ops α) (layout : Layout) (g : Geometry) (t : Nat)
    (i : Instr) (s s' : State α)
    (he : execute ops layout g t i s = some s') :
    ∃ xs : List Access, s'.trace = xs ++ s.trace :=
  (execute_step_case ops layout g t i s s' he).2

/-- One `execute` step preserves the memory of every region its trace leaves
    untouched. -/
theorem execute_preserves (ops : Ops α) (layout : Layout) (g : Geometry) (t : Nat)
    (i : Instr) (R : Location → Prop) (s s' : State α)
    (he : execute ops layout g t i s = some s') (hu : untouched R s'.trace) :
    AgreeOn R s.memory s'.memory ∧ ∃ xs : List Access, s'.trace = xs ++ s.trace := by
  obtain ⟨hm, htr⟩ := execute_step_case ops layout g t i s s' he
  refine ⟨?_, htr⟩
  intro l hR
  cases hm with
  | inl hmem =>
      exact congrArg (fun m : Location → Option α => m l) hmem.symm
  | inr hinr =>
      rcases hinr with ⟨loc, hacc, v, hmem⟩
      by_cases hl : l = loc
      · obtain ⟨a, hain, haw, hal⟩ := hacc
        have hno : ¬ R l := by
          rw [hl, ← hal]
          exact hu a hain haw
        exact (hno hR).elim
      · have hmeml : s'.memory l = if l = loc then some v else s.memory l := by
          rw [hmem]
        rw [hmeml, if_neg hl]

-- ---------------------------------------------------------------- runLane

/-- One bounded lane run preserves an untouched region and only extends the
    trace by a prefix. -/
theorem runLane_preserves (ops : Ops α) (layout : Layout) (g : Geometry)
    (p : List Instr) (t : Nat) (fuel : Nat) (R : Location → Prop)
    (s s' : State α)
    (hl : runLane ops layout g p t fuel s = some s') (hu : untouched R s'.trace) :
    AgreeOn R s.memory s'.memory ∧ ∃ xs : List Access, s'.trace = xs ++ s.trace := by
  induction fuel generalizing s s' with
  | zero =>
      simp only [runLane] at hl
      simp at hl
  | succ n ih =>
      simp only [runLane] at hl
      cases hp : parked p s t with
      | some c =>
          rw [hp] at hl
          simp at hl
          subst hl
          exact ⟨fun l _ => rfl, ⟨[], rfl⟩⟩
      | none =>
          rw [hp] at hl
          simp at hl
          rw [Option.bind_eq_some] at hl
          obtain ⟨i, hi, h1⟩ := hl
          rw [Option.bind_eq_some] at h1
          obtain ⟨s₁, hexec, hrec⟩ := h1
          obtain ⟨hag_t, htr_t⟩ := ih s₁ s' hrec hu
          obtain ⟨xs₁, hxs₁⟩ := htr_t
          have hmid : untouched R (xs₁ ++ s₁.trace) := by
            rw [← hxs₁]
            exact hu
          have hut1 : untouched R s₁.trace := untouched_append R xs₁ s₁.trace hmid
          obtain ⟨hag_h, htr_h⟩ := execute_preserves ops layout g t i R s s₁ hexec hut1
          obtain ⟨xs₂, hxs₂⟩ := htr_h
          constructor
          · intro l hR
            exact (hag_h l hR).trans (hag_t l hR)
          · refine ⟨xs₁ ++ xs₂, ?_⟩
            rw [hxs₁, List.append_assoc, hxs₂]

-- ------------------------------------------------------------------ foldlM

/-- A lane-fold preserves an untouched region and only extends the trace by a
    prefix. -/
theorem foldlM_runLane_preserves (ops : Ops α) (layout : Layout) (g : Geometry)
    (p : List Instr) (fuel : Nat) (ts : List Nat) (R : Location → Prop)
    (s s' : State α)
    (hf : ts.foldlM (fun s t => runLane ops layout g p t fuel s) s = some s')
    (hu : untouched R s'.trace) :
    AgreeOn R s.memory s'.memory ∧ ∃ xs : List Access, s'.trace = xs ++ s.trace := by
  induction ts generalizing s s' with
  | nil =>
      simp only [List.foldlM_nil] at hf
      simp at hf
      subst hf
      exact ⟨fun l _ => rfl, ⟨[], rfl⟩⟩
  | cons t ts ih =>
      rw [List.foldlM_cons] at hf
      simp at hf
      rw [Option.bind_eq_some] at hf
      obtain ⟨s₁, hhead, htail⟩ := hf
      obtain ⟨hag_t, htr_t⟩ := ih s₁ s' htail hu
      obtain ⟨xs₁, hxs₁⟩ := htr_t
      have hmid : untouched R (xs₁ ++ s₁.trace) := by
        rw [← hxs₁]
        exact hu
      have hut1 : untouched R s₁.trace := untouched_append R xs₁ s₁.trace hmid
      obtain ⟨hag_h, htr_h⟩ := runLane_preserves ops layout g p t fuel R s s₁ hhead hut1
      obtain ⟨xs₂, hxs₂⟩ := htr_h
      constructor
      · intro l hR
        exact (hag_h l hR).trans (hag_t l hR)
      · refine ⟨xs₁ ++ xs₂, ?_⟩
        rw [hxs₁, List.append_assoc, hxs₂]

-- ----------------------------------------------------------------- runWarp

/-- One bounded warp run preserves an untouched region and only extends the
    trace by a prefix. -/
theorem runWarp_preserves (ops : Ops α) (layout : Layout) (g : Geometry) (f : Fuel)
    (p : List Instr) (ts : List Nat) (R : Location → Prop) (s s' : State α)
    (hw : runWarp ops layout g f p ts fuel s = some s') (hu : untouched R s'.trace) :
    AgreeOn R s.memory s'.memory ∧ ∃ xs : List Access, s'.trace = xs ++ s.trace := by
  induction fuel generalizing s s' with
  | zero =>
      simp only [runWarp] at hw
      simp at hw
  | succ n ih =>
      simp only [runWarp] at hw
      simp at hw
      rw [Option.bind_eq_some] at hw
      obtain ⟨s₁, hfold, hc⟩ := hw
      rw [Option.bind_eq_some] at hc
      obtain ⟨c, hcv, hif⟩ := hc
      split at hif
      · obtain ⟨hag_ih, htr_ih⟩ := ih (resume ts c s₁) s' hif hu
        obtain ⟨xs₁, hxs₁⟩ := htr_ih
        have hres : (resume ts c s₁).trace = s₁.trace := by simp [resume]
        have hmid : untouched R (xs₁ ++ s₁.trace) := by
          rw [← hres, ← hxs₁]
          exact hu
        have hut : untouched R s₁.trace := untouched_append R xs₁ s₁.trace hmid
        obtain ⟨hag_f, htr_f⟩ := foldlM_runLane_preserves ops layout g p f.lane ts R s s₁ hfold hut
        obtain ⟨xs₂, hxs₂⟩ := htr_f
        have hresm : (resume ts c s₁).memory = s₁.memory := by simp [resume]
        constructor
        · intro l hR
          exact (Eq.trans (Eq.trans (hag_f l hR)
            (congrArg (fun m : Location → Option α => m l) hresm).symm) (hag_ih l hR))
        · refine ⟨xs₁ ++ xs₂, ?_⟩
          rw [hxs₁, hres, List.append_assoc, hxs₂]
      · rw [Option.some_inj] at hif
        subst hif
        exact foldlM_runLane_preserves ops layout g p f.lane ts R s s₁ hfold hu

/-- A warp-fold (as in `runBlock`, with per-warp thread sets) preserves an
    untouched region and only extends the trace by a prefix. -/
theorem foldlM_runWarp_preserves (ops : Ops α) (layout : Layout) (g : Geometry)
    (f : Fuel) (p : List Instr) (b : Nat) (ws : List Nat) (R : Location → Prop)
    (s s' : State α)
    (hf : ws.foldlM (fun s w => runWarp ops layout g f p (warpThreads g b w) f.warp s) s = some s')
    (hu : untouched R s'.trace) :
    AgreeOn R s.memory s'.memory ∧ ∃ xs : List Access, s'.trace = xs ++ s.trace := by
  induction ws generalizing s s' with
  | nil =>
      simp only [List.foldlM_nil] at hf
      simp at hf
      subst hf
      exact ⟨fun l _ => rfl, ⟨[], rfl⟩⟩
  | cons w ws ih =>
      rw [List.foldlM_cons] at hf
      simp at hf
      rw [Option.bind_eq_some] at hf
      obtain ⟨s₁, hhead, htail⟩ := hf
      obtain ⟨hag_t, htr_t⟩ := ih s₁ s' htail hu
      obtain ⟨xs₁, hxs₁⟩ := htr_t
      have hmid : untouched R (xs₁ ++ s₁.trace) := by
        rw [← hxs₁]
        exact hu
      have hut1 : untouched R s₁.trace := untouched_append R xs₁ s₁.trace hmid
      obtain ⟨hag_h, htr_h⟩ :=
        runWarp_preserves ops layout g f p (warpThreads g b w) R s s₁ hhead hut1
      obtain ⟨xs₂, hxs₂⟩ := htr_h
      constructor
      · intro l hR
        exact (hag_h l hR).trans (hag_t l hR)
      · refine ⟨xs₁ ++ xs₂, ?_⟩
        rw [hxs₁, List.append_assoc, hxs₂]

-- ----------------------------------------------------------------- runBlock

/-- One bounded block run preserves an untouched region and only extends the
    trace by a prefix. -/
theorem runBlock_preserves (ops : Ops α) (layout : Layout) (g : Geometry) (f : Fuel)
    (p : List Instr) (b : Nat) (R : Location → Prop) (s s' : State α)
    (hw : runBlock ops layout g f p b fuel s = some s') (hu : untouched R s'.trace) :
    AgreeOn R s.memory s'.memory ∧ ∃ xs : List Access, s'.trace = xs ++ s.trace := by
  induction fuel generalizing s s' with
  | zero =>
      simp only [runBlock] at hw
      simp at hw
  | succ n ih =>
      simp only [runBlock] at hw
      simp at hw
      rw [Option.bind_eq_some] at hw
      obtain ⟨s₁, hfold, hc⟩ := hw
      rw [Option.bind_eq_some] at hc
      obtain ⟨c, hcv, hif⟩ := hc
      split at hif
      · obtain ⟨hag_ih, htr_ih⟩ := ih (resume (blockThreads g b) c s₁) s' hif hu
        obtain ⟨xs₁, hxs₁⟩ := htr_ih
        have hres : (resume (blockThreads g b) c s₁).trace = s₁.trace := by simp [resume]
        have hmid : untouched R (xs₁ ++ s₁.trace) := by
          rw [← hres, ← hxs₁]
          exact hu
        have hut : untouched R s₁.trace := untouched_append R xs₁ s₁.trace hmid
        obtain ⟨hag_f, htr_f⟩ :=
          foldlM_runWarp_preserves ops layout g f p b
            (List.range ((g.block + g.warp - 1) / g.warp)) R s s₁ hfold hut
        obtain ⟨xs₂, hxs₂⟩ := htr_f
        have hresm : (resume (blockThreads g b) c s₁).memory = s₁.memory := by simp [resume]
        constructor
        · intro l hR
          exact (Eq.trans (Eq.trans (hag_f l hR)
            (congrArg (fun m : Location → Option α => m l) hresm).symm) (hag_ih l hR))
        · refine ⟨xs₁ ++ xs₂, ?_⟩
          rw [hxs₁, hres, List.append_assoc, hxs₂]
      · split at hif
        · rw [Option.some_inj] at hif
          subst hif
          exact foldlM_runWarp_preserves ops layout g f p b
            (List.range ((g.block + g.warp - 1) / g.warp)) R s s₁ hfold hu
        · simp at hif

/-- A block-fold preserves an untouched region and only extends the trace by a
    prefix. -/
theorem foldlM_runBlock_preserves (ops : Ops α) (layout : Layout) (g : Geometry)
    (f : Fuel) (p : List Instr) (bs : List Nat) (R : Location → Prop)
    (s s' : State α)
    (hf : bs.foldlM (fun s b => runBlock ops layout g f p b f.block s) s = some s')
    (hu : untouched R s'.trace) :
    AgreeOn R s.memory s'.memory ∧ ∃ xs : List Access, s'.trace = xs ++ s.trace := by
  induction bs generalizing s s' with
  | nil =>
      simp only [List.foldlM_nil] at hf
      simp at hf
      subst hf
      exact ⟨fun l _ => rfl, ⟨[], rfl⟩⟩
  | cons b bs ih =>
      rw [List.foldlM_cons] at hf
      simp at hf
      rw [Option.bind_eq_some] at hf
      obtain ⟨s₁, hhead, htail⟩ := hf
      obtain ⟨hag_t, htr_t⟩ := ih s₁ s' htail hu
      obtain ⟨xs₁, hxs₁⟩ := htr_t
      have hmid : untouched R (xs₁ ++ s₁.trace) := by
        rw [← hxs₁]
        exact hu
      have hut1 : untouched R s₁.trace := untouched_append R xs₁ s₁.trace hmid
      obtain ⟨hag_h, htr_h⟩ := runBlock_preserves ops layout g f p b R s s₁ hhead hut1
      obtain ⟨xs₂, hxs₂⟩ := htr_h
      constructor
      · intro l hR
        exact (hag_h l hR).trans (hag_t l hR)
      · refine ⟨xs₁ ++ xs₂, ?_⟩
        rw [hxs₁, List.append_assoc, hxs₂]

-- ------------------------------------------------------------------ runGrid

/-- One bounded grid run preserves an untouched region and only extends the
    trace by a prefix. -/
theorem runGrid_preserves (ops : Ops α) (layout : Layout) (g : Geometry) (f : Fuel)
    (p : List Instr) (R : Location → Prop) (s s' : State α)
    (hw : runGrid ops layout g f p fuel s = some s') (hu : untouched R s'.trace) :
    AgreeOn R s.memory s'.memory ∧ ∃ xs : List Access, s'.trace = xs ++ s.trace := by
  induction fuel generalizing s s' with
  | zero =>
      simp only [runGrid] at hw
      simp at hw
  | succ n ih =>
      simp only [runGrid] at hw
      simp at hw
      rw [Option.bind_eq_some] at hw
      obtain ⟨s₁, hfold, hc⟩ := hw
      rw [Option.bind_eq_some] at hc
      obtain ⟨c, hcv, hif⟩ := hc
      split at hif
      · obtain ⟨hag_ih, htr_ih⟩ := ih (resume (List.range (g.grid * g.block)) c s₁) s' hif hu
        obtain ⟨xs₁, hxs₁⟩ := htr_ih
        have hres : (resume (List.range (g.grid * g.block)) c s₁).trace = s₁.trace := by simp [resume]
        have hmid : untouched R (xs₁ ++ s₁.trace) := by
          rw [← hres, ← hxs₁]
          exact hu
        have hut : untouched R s₁.trace := untouched_append R xs₁ s₁.trace hmid
        obtain ⟨hag_f, htr_f⟩ :=
          foldlM_runBlock_preserves ops layout g f p (List.range g.grid) R s s₁ hfold hut
        obtain ⟨xs₂, hxs₂⟩ := htr_f
        have hresm : (resume (List.range (g.grid * g.block)) c s₁).memory = s₁.memory := by simp [resume]
        constructor
        · intro l hR
          exact (Eq.trans (Eq.trans (hag_f l hR)
            (congrArg (fun m : Location → Option α => m l) hresm).symm) (hag_ih l hR))
        · refine ⟨xs₁ ++ xs₂, ?_⟩
          rw [hxs₁, hres, List.append_assoc, hxs₂]
      · split at hif
        · rw [Option.some_inj] at hif
          subst hif
          exact foldlM_runBlock_preserves ops layout g f p (List.range g.grid) R s s₁ hfold hu
        · simp at hif

-- ---------------------------------------------------------------- runLaunch

/-- A launch preserves every region its trace leaves untouched. -/
theorem runLaunch_preserves (ops : Ops α) (layout : Layout) (g : Geometry) (f : Fuel)
    (p : List Instr) (R : Location → Prop) (s s' : State α)
    (hl : runLaunch ops layout g f p s = some s') (hu : untouched R s'.trace) :
    AgreeOn R s.memory s'.memory ∧ ∃ xs : List Access, s'.trace = xs ++ s.trace := by
  simp only [runLaunch] at hl
  split at hl
  · simp at hl
  · exact runGrid_preserves ops layout g f p R s s' hl hu


-- --------------------------------------------------------- preserves_outside

/-- Memory outside a region left untouched by a launch's trace is preserved. -/
theorem preserves_outside (ops : Ops α) (layout : Layout) (g : Geometry) (f : Fuel)
    (p : List Instr) (R : Location → Prop) (s s' : State α)
    (hl : runLaunch ops layout g f p s = some s') (hu : untouched R s'.trace) :
    AgreeOn R s.memory s'.memory := by
  simp only [runLaunch] at hl
  split at hl
  · simp at hl
  · exact (runGrid_preserves ops layout g f p R s s' hl hu).1

-- ------------------------------------------------- seeded initial state

/-- A cell seeded by `LarkModelInOut.initial`: a global, owner-0 cell of a
    listed buffer, within that buffer's size. -/
def seededCell (layout : Layout) (buffers : List Nat) (l : Location) : Prop :=
  l.space = .global ∧ l.owner = 0 ∧ l.buffer ∈ buffers ∧
    ∃ b, layout.global[l.buffer]? = some b ∧ l.offset < b.size

/-- The region `LarkModelInOut.initial` fills with `outside` (not with the
    input seed). -/
def outsideRegion (layout : Layout) (buffers : List Nat) : Location → Prop :=
  fun l => ¬ seededCell layout buffers l

/-- Cells outside the seeded buffers survive a launch unchanged. -/
theorem preserves_outside_seeded (ops : Ops α) (layout : Layout) (buffers : List Nat)
    (g : Geometry) (f : Fuel) (p : List Instr) (input : Nat → Nat → α)
    (outside : Location → Option α) (s' : State α)
    (hl : runLaunch ops layout g f p (LarkModelInOut.initial layout buffers input outside) = some s')
    (hu : untouched (outsideRegion layout buffers) s'.trace) :
    ∀ l, outsideRegion layout buffers l →
      s'.memory l = (LarkModelInOut.initial layout buffers input outside).memory l := by
  have hag := preserves_outside ops layout g f p (outsideRegion layout buffers)
    (LarkModelInOut.initial layout buffers input outside) s' hl hu
  intro l hlR
  exact (hag l hlR).symm

#print axioms LarkPreserve.execute_preserves
#print axioms LarkPreserve.runLane_preserves
#print axioms LarkPreserve.runWarp_preserves
#print axioms LarkPreserve.runBlock_preserves
#print axioms LarkPreserve.runGrid_preserves
#print axioms LarkPreserve.untouched_of_writers
#print axioms LarkPreserve.preserves_outside
#print axioms LarkPreserve.preserves_outside_seeded
/-- `List.all` is true exactly when the predicate is true of every element. -/
theorem all_true_iff {α : Type} (l : List α) (p : α → Bool) :
    l.all p = true ↔ ∀ x ∈ l, p x = true := by
  induction l with
  | nil => simp
  | cons x xs ih =>
      cases p x with
      | true => simp [ih, List.mem_cons]
      | false => simp [ih, List.mem_cons]

/- Convert a negative Bool-equality to the positive one. -/
theorem bool_false_of_not_true (b : Bool) (h : ¬(b = true)) : b = false := by
  cases b with
  | true => exfalso; exact h rfl
  | false => rfl

/-- `sameLocation a b = true` is exactly `a = b` (Location is a 4-field
    structure and sameLocation checks all four). -/
theorem sameLocation_true_iff (a b : Location) : sameLocation a b = true ↔ a = b := by
  cases a
  cases b
  simp [sameLocation, Bool.and_eq_true, Location.mk.injEq, and_assoc]


namespace LarkCertificate
open Lark
set_option maxRecDepth 100000
-- Heartbeat budget. Lean 4.19.0's default maxHeartbeats is
-- 200000; below it this file cannot elaborate. The ceiling is
-- the MEASURED minimum for the heaviest single declaration,
-- `htrace_unit` (the `rfl` that computes the full execution):
-- elaboration fails at 611000 heartbeats and succeeds at
-- 612000 (the timeout is deterministic), so no headroom is
-- added. The budget is per declaration; each race-free
-- witness costs one pass over the 768-access trace (384
-- writes), far below it.
set_option maxHeartbeats 612000
set_option linter.unusedVariables false

def layout : Layout := ⟨[⟨.input, 3072⟩, ⟨.output, 3072⟩], [], []⟩
def mutableBuffers : List Nat := [1]
def geometry : Geometry := ⟨3, 64, 32⟩
def fuel : Fuel := ⟨256, 64, 64, 64⟩
def program : List Instr := [(.branch (.lt (.add (.mul (.div .bid (.const (1))) (.const (64))) .tid) (.const (96))) 6), (.store .global 1 (.add (.mul (.add (.mul (.add (.mul (.const (1)) (.const (1))) (.mod .bid (.const (1)))) (.const (96))) (.add (.mul (.div .bid (.const (1))) (.const (64))) .tid)) (.const (4))) (.const (0))) (.load .global 0 (.add (.mul (.add (.mul (.add (.mul (.const (0)) (.const (1))) (.mod .bid (.const (1)))) (.const (96))) (.add (.mul (.div .bid (.const (1))) (.const (64))) .tid)) (.const (4))) (.const (0))))), (.store .global 1 (.add (.add (.mul (.add (.mul (.add (.mul (.const (1)) (.const (1))) (.mod .bid (.const (1)))) (.const (96))) (.add (.mul (.div .bid (.const (1))) (.const (64))) .tid)) (.const (4))) (.const (0))) (.const (1))) (.load .global 0 (.add (.add (.mul (.add (.mul (.add (.mul (.const (0)) (.const (1))) (.mod .bid (.const (1)))) (.const (96))) (.add (.mul (.div .bid (.const (1))) (.const (64))) .tid)) (.const (4))) (.const (0))) (.const (1))))), (.store .global 1 (.add (.add (.mul (.add (.mul (.add (.mul (.const (1)) (.const (1))) (.mod .bid (.const (1)))) (.const (96))) (.add (.mul (.div .bid (.const (1))) (.const (64))) .tid)) (.const (4))) (.const (0))) (.const (2))) (.load .global 0 (.add (.add (.mul (.add (.mul (.add (.mul (.const (0)) (.const (1))) (.mod .bid (.const (1)))) (.const (96))) (.add (.mul (.div .bid (.const (1))) (.const (64))) .tid)) (.const (4))) (.const (0))) (.const (2))))), (.store .global 1 (.add (.add (.mul (.add (.mul (.add (.mul (.const (1)) (.const (1))) (.mod .bid (.const (1)))) (.const (96))) (.add (.mul (.div .bid (.const (1))) (.const (64))) .tid)) (.const (4))) (.const (0))) (.const (3))) (.load .global 0 (.add (.add (.mul (.add (.mul (.add (.mul (.const (0)) (.const (1))) (.mod .bid (.const (1)))) (.const (96))) (.add (.mul (.div .bid (.const (1))) (.const (64))) .tid)) (.const (4))) (.const (0))) (.const (3))))), (.jump 6), .halt]
def traceData : List Access := [
   ⟨95, ⟨.global, 0, 1, 767⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨95, ⟨.global, 0, 0, 383⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨95, ⟨.global, 0, 1, 766⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨95, ⟨.global, 0, 0, 382⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨95, ⟨.global, 0, 1, 765⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨95, ⟨.global, 0, 0, 381⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨95, ⟨.global, 0, 1, 764⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨95, ⟨.global, 0, 0, 380⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨94, ⟨.global, 0, 1, 763⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨94, ⟨.global, 0, 0, 379⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨94, ⟨.global, 0, 1, 762⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨94, ⟨.global, 0, 0, 378⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨94, ⟨.global, 0, 1, 761⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨94, ⟨.global, 0, 0, 377⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨94, ⟨.global, 0, 1, 760⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨94, ⟨.global, 0, 0, 376⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨93, ⟨.global, 0, 1, 759⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨93, ⟨.global, 0, 0, 375⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨93, ⟨.global, 0, 1, 758⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨93, ⟨.global, 0, 0, 374⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨93, ⟨.global, 0, 1, 757⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨93, ⟨.global, 0, 0, 373⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨93, ⟨.global, 0, 1, 756⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨93, ⟨.global, 0, 0, 372⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨92, ⟨.global, 0, 1, 755⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨92, ⟨.global, 0, 0, 371⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨92, ⟨.global, 0, 1, 754⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨92, ⟨.global, 0, 0, 370⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨92, ⟨.global, 0, 1, 753⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨92, ⟨.global, 0, 0, 369⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨92, ⟨.global, 0, 1, 752⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨92, ⟨.global, 0, 0, 368⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨91, ⟨.global, 0, 1, 751⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨91, ⟨.global, 0, 0, 367⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨91, ⟨.global, 0, 1, 750⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨91, ⟨.global, 0, 0, 366⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨91, ⟨.global, 0, 1, 749⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨91, ⟨.global, 0, 0, 365⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨91, ⟨.global, 0, 1, 748⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨91, ⟨.global, 0, 0, 364⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨90, ⟨.global, 0, 1, 747⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨90, ⟨.global, 0, 0, 363⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨90, ⟨.global, 0, 1, 746⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨90, ⟨.global, 0, 0, 362⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨90, ⟨.global, 0, 1, 745⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨90, ⟨.global, 0, 0, 361⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨90, ⟨.global, 0, 1, 744⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨90, ⟨.global, 0, 0, 360⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨89, ⟨.global, 0, 1, 743⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨89, ⟨.global, 0, 0, 359⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨89, ⟨.global, 0, 1, 742⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨89, ⟨.global, 0, 0, 358⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨89, ⟨.global, 0, 1, 741⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨89, ⟨.global, 0, 0, 357⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨89, ⟨.global, 0, 1, 740⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨89, ⟨.global, 0, 0, 356⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨88, ⟨.global, 0, 1, 739⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨88, ⟨.global, 0, 0, 355⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨88, ⟨.global, 0, 1, 738⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨88, ⟨.global, 0, 0, 354⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨88, ⟨.global, 0, 1, 737⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨88, ⟨.global, 0, 0, 353⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨88, ⟨.global, 0, 1, 736⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨88, ⟨.global, 0, 0, 352⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨87, ⟨.global, 0, 1, 735⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨87, ⟨.global, 0, 0, 351⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨87, ⟨.global, 0, 1, 734⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨87, ⟨.global, 0, 0, 350⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨87, ⟨.global, 0, 1, 733⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨87, ⟨.global, 0, 0, 349⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨87, ⟨.global, 0, 1, 732⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨87, ⟨.global, 0, 0, 348⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨86, ⟨.global, 0, 1, 731⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨86, ⟨.global, 0, 0, 347⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨86, ⟨.global, 0, 1, 730⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨86, ⟨.global, 0, 0, 346⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨86, ⟨.global, 0, 1, 729⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨86, ⟨.global, 0, 0, 345⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨86, ⟨.global, 0, 1, 728⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨86, ⟨.global, 0, 0, 344⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨85, ⟨.global, 0, 1, 727⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨85, ⟨.global, 0, 0, 343⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨85, ⟨.global, 0, 1, 726⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨85, ⟨.global, 0, 0, 342⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨85, ⟨.global, 0, 1, 725⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨85, ⟨.global, 0, 0, 341⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨85, ⟨.global, 0, 1, 724⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨85, ⟨.global, 0, 0, 340⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨84, ⟨.global, 0, 1, 723⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨84, ⟨.global, 0, 0, 339⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨84, ⟨.global, 0, 1, 722⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨84, ⟨.global, 0, 0, 338⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨84, ⟨.global, 0, 1, 721⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨84, ⟨.global, 0, 0, 337⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨84, ⟨.global, 0, 1, 720⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨84, ⟨.global, 0, 0, 336⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨83, ⟨.global, 0, 1, 719⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨83, ⟨.global, 0, 0, 335⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨83, ⟨.global, 0, 1, 718⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨83, ⟨.global, 0, 0, 334⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨83, ⟨.global, 0, 1, 717⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨83, ⟨.global, 0, 0, 333⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨83, ⟨.global, 0, 1, 716⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨83, ⟨.global, 0, 0, 332⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨82, ⟨.global, 0, 1, 715⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨82, ⟨.global, 0, 0, 331⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨82, ⟨.global, 0, 1, 714⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨82, ⟨.global, 0, 0, 330⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨82, ⟨.global, 0, 1, 713⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨82, ⟨.global, 0, 0, 329⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨82, ⟨.global, 0, 1, 712⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨82, ⟨.global, 0, 0, 328⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨81, ⟨.global, 0, 1, 711⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨81, ⟨.global, 0, 0, 327⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨81, ⟨.global, 0, 1, 710⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨81, ⟨.global, 0, 0, 326⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨81, ⟨.global, 0, 1, 709⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨81, ⟨.global, 0, 0, 325⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨81, ⟨.global, 0, 1, 708⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨81, ⟨.global, 0, 0, 324⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨80, ⟨.global, 0, 1, 707⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨80, ⟨.global, 0, 0, 323⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨80, ⟨.global, 0, 1, 706⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨80, ⟨.global, 0, 0, 322⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨80, ⟨.global, 0, 1, 705⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨80, ⟨.global, 0, 0, 321⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨80, ⟨.global, 0, 1, 704⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨80, ⟨.global, 0, 0, 320⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨79, ⟨.global, 0, 1, 703⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨79, ⟨.global, 0, 0, 319⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨79, ⟨.global, 0, 1, 702⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨79, ⟨.global, 0, 0, 318⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨79, ⟨.global, 0, 1, 701⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨79, ⟨.global, 0, 0, 317⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨79, ⟨.global, 0, 1, 700⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨79, ⟨.global, 0, 0, 316⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨78, ⟨.global, 0, 1, 699⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨78, ⟨.global, 0, 0, 315⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨78, ⟨.global, 0, 1, 698⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨78, ⟨.global, 0, 0, 314⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨78, ⟨.global, 0, 1, 697⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨78, ⟨.global, 0, 0, 313⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨78, ⟨.global, 0, 1, 696⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨78, ⟨.global, 0, 0, 312⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨77, ⟨.global, 0, 1, 695⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨77, ⟨.global, 0, 0, 311⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨77, ⟨.global, 0, 1, 694⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨77, ⟨.global, 0, 0, 310⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨77, ⟨.global, 0, 1, 693⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨77, ⟨.global, 0, 0, 309⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨77, ⟨.global, 0, 1, 692⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨77, ⟨.global, 0, 0, 308⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨76, ⟨.global, 0, 1, 691⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨76, ⟨.global, 0, 0, 307⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨76, ⟨.global, 0, 1, 690⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨76, ⟨.global, 0, 0, 306⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨76, ⟨.global, 0, 1, 689⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨76, ⟨.global, 0, 0, 305⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨76, ⟨.global, 0, 1, 688⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨76, ⟨.global, 0, 0, 304⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨75, ⟨.global, 0, 1, 687⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨75, ⟨.global, 0, 0, 303⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨75, ⟨.global, 0, 1, 686⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨75, ⟨.global, 0, 0, 302⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨75, ⟨.global, 0, 1, 685⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨75, ⟨.global, 0, 0, 301⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨75, ⟨.global, 0, 1, 684⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨75, ⟨.global, 0, 0, 300⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨74, ⟨.global, 0, 1, 683⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨74, ⟨.global, 0, 0, 299⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨74, ⟨.global, 0, 1, 682⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨74, ⟨.global, 0, 0, 298⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨74, ⟨.global, 0, 1, 681⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨74, ⟨.global, 0, 0, 297⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨74, ⟨.global, 0, 1, 680⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨74, ⟨.global, 0, 0, 296⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨73, ⟨.global, 0, 1, 679⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨73, ⟨.global, 0, 0, 295⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨73, ⟨.global, 0, 1, 678⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨73, ⟨.global, 0, 0, 294⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨73, ⟨.global, 0, 1, 677⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨73, ⟨.global, 0, 0, 293⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨73, ⟨.global, 0, 1, 676⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨73, ⟨.global, 0, 0, 292⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨72, ⟨.global, 0, 1, 675⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨72, ⟨.global, 0, 0, 291⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨72, ⟨.global, 0, 1, 674⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨72, ⟨.global, 0, 0, 290⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨72, ⟨.global, 0, 1, 673⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨72, ⟨.global, 0, 0, 289⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨72, ⟨.global, 0, 1, 672⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨72, ⟨.global, 0, 0, 288⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨71, ⟨.global, 0, 1, 671⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨71, ⟨.global, 0, 0, 287⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨71, ⟨.global, 0, 1, 670⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨71, ⟨.global, 0, 0, 286⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨71, ⟨.global, 0, 1, 669⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨71, ⟨.global, 0, 0, 285⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨71, ⟨.global, 0, 1, 668⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨71, ⟨.global, 0, 0, 284⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨70, ⟨.global, 0, 1, 667⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨70, ⟨.global, 0, 0, 283⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨70, ⟨.global, 0, 1, 666⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨70, ⟨.global, 0, 0, 282⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨70, ⟨.global, 0, 1, 665⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨70, ⟨.global, 0, 0, 281⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨70, ⟨.global, 0, 1, 664⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨70, ⟨.global, 0, 0, 280⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨69, ⟨.global, 0, 1, 663⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨69, ⟨.global, 0, 0, 279⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨69, ⟨.global, 0, 1, 662⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨69, ⟨.global, 0, 0, 278⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨69, ⟨.global, 0, 1, 661⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨69, ⟨.global, 0, 0, 277⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨69, ⟨.global, 0, 1, 660⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨69, ⟨.global, 0, 0, 276⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨68, ⟨.global, 0, 1, 659⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨68, ⟨.global, 0, 0, 275⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨68, ⟨.global, 0, 1, 658⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨68, ⟨.global, 0, 0, 274⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨68, ⟨.global, 0, 1, 657⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨68, ⟨.global, 0, 0, 273⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨68, ⟨.global, 0, 1, 656⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨68, ⟨.global, 0, 0, 272⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨67, ⟨.global, 0, 1, 655⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨67, ⟨.global, 0, 0, 271⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨67, ⟨.global, 0, 1, 654⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨67, ⟨.global, 0, 0, 270⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨67, ⟨.global, 0, 1, 653⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨67, ⟨.global, 0, 0, 269⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨67, ⟨.global, 0, 1, 652⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨67, ⟨.global, 0, 0, 268⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨66, ⟨.global, 0, 1, 651⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨66, ⟨.global, 0, 0, 267⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨66, ⟨.global, 0, 1, 650⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨66, ⟨.global, 0, 0, 266⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨66, ⟨.global, 0, 1, 649⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨66, ⟨.global, 0, 0, 265⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨66, ⟨.global, 0, 1, 648⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨66, ⟨.global, 0, 0, 264⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨65, ⟨.global, 0, 1, 647⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨65, ⟨.global, 0, 0, 263⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨65, ⟨.global, 0, 1, 646⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨65, ⟨.global, 0, 0, 262⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨65, ⟨.global, 0, 1, 645⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨65, ⟨.global, 0, 0, 261⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨65, ⟨.global, 0, 1, 644⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨65, ⟨.global, 0, 0, 260⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨64, ⟨.global, 0, 1, 643⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨64, ⟨.global, 0, 0, 259⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨64, ⟨.global, 0, 1, 642⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨64, ⟨.global, 0, 0, 258⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨64, ⟨.global, 0, 1, 641⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨64, ⟨.global, 0, 0, 257⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨64, ⟨.global, 0, 1, 640⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨64, ⟨.global, 0, 0, 256⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨63, ⟨.global, 0, 1, 639⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨63, ⟨.global, 0, 0, 255⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨63, ⟨.global, 0, 1, 638⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨63, ⟨.global, 0, 0, 254⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨63, ⟨.global, 0, 1, 637⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨63, ⟨.global, 0, 0, 253⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨63, ⟨.global, 0, 1, 636⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨63, ⟨.global, 0, 0, 252⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨62, ⟨.global, 0, 1, 635⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨62, ⟨.global, 0, 0, 251⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨62, ⟨.global, 0, 1, 634⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨62, ⟨.global, 0, 0, 250⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨62, ⟨.global, 0, 1, 633⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨62, ⟨.global, 0, 0, 249⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨62, ⟨.global, 0, 1, 632⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨62, ⟨.global, 0, 0, 248⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨61, ⟨.global, 0, 1, 631⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨61, ⟨.global, 0, 0, 247⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨61, ⟨.global, 0, 1, 630⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨61, ⟨.global, 0, 0, 246⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨61, ⟨.global, 0, 1, 629⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨61, ⟨.global, 0, 0, 245⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨61, ⟨.global, 0, 1, 628⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨61, ⟨.global, 0, 0, 244⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨60, ⟨.global, 0, 1, 627⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨60, ⟨.global, 0, 0, 243⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨60, ⟨.global, 0, 1, 626⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨60, ⟨.global, 0, 0, 242⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨60, ⟨.global, 0, 1, 625⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨60, ⟨.global, 0, 0, 241⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨60, ⟨.global, 0, 1, 624⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨60, ⟨.global, 0, 0, 240⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨59, ⟨.global, 0, 1, 623⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨59, ⟨.global, 0, 0, 239⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨59, ⟨.global, 0, 1, 622⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨59, ⟨.global, 0, 0, 238⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨59, ⟨.global, 0, 1, 621⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨59, ⟨.global, 0, 0, 237⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨59, ⟨.global, 0, 1, 620⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨59, ⟨.global, 0, 0, 236⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨58, ⟨.global, 0, 1, 619⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨58, ⟨.global, 0, 0, 235⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨58, ⟨.global, 0, 1, 618⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨58, ⟨.global, 0, 0, 234⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨58, ⟨.global, 0, 1, 617⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨58, ⟨.global, 0, 0, 233⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨58, ⟨.global, 0, 1, 616⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨58, ⟨.global, 0, 0, 232⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨57, ⟨.global, 0, 1, 615⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨57, ⟨.global, 0, 0, 231⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨57, ⟨.global, 0, 1, 614⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨57, ⟨.global, 0, 0, 230⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨57, ⟨.global, 0, 1, 613⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨57, ⟨.global, 0, 0, 229⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨57, ⟨.global, 0, 1, 612⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨57, ⟨.global, 0, 0, 228⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨56, ⟨.global, 0, 1, 611⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨56, ⟨.global, 0, 0, 227⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨56, ⟨.global, 0, 1, 610⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨56, ⟨.global, 0, 0, 226⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨56, ⟨.global, 0, 1, 609⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨56, ⟨.global, 0, 0, 225⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨56, ⟨.global, 0, 1, 608⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨56, ⟨.global, 0, 0, 224⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨55, ⟨.global, 0, 1, 607⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨55, ⟨.global, 0, 0, 223⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨55, ⟨.global, 0, 1, 606⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨55, ⟨.global, 0, 0, 222⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨55, ⟨.global, 0, 1, 605⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨55, ⟨.global, 0, 0, 221⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨55, ⟨.global, 0, 1, 604⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨55, ⟨.global, 0, 0, 220⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨54, ⟨.global, 0, 1, 603⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨54, ⟨.global, 0, 0, 219⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨54, ⟨.global, 0, 1, 602⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨54, ⟨.global, 0, 0, 218⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨54, ⟨.global, 0, 1, 601⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨54, ⟨.global, 0, 0, 217⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨54, ⟨.global, 0, 1, 600⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨54, ⟨.global, 0, 0, 216⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨53, ⟨.global, 0, 1, 599⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨53, ⟨.global, 0, 0, 215⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨53, ⟨.global, 0, 1, 598⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨53, ⟨.global, 0, 0, 214⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨53, ⟨.global, 0, 1, 597⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨53, ⟨.global, 0, 0, 213⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨53, ⟨.global, 0, 1, 596⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨53, ⟨.global, 0, 0, 212⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨52, ⟨.global, 0, 1, 595⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨52, ⟨.global, 0, 0, 211⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨52, ⟨.global, 0, 1, 594⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨52, ⟨.global, 0, 0, 210⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨52, ⟨.global, 0, 1, 593⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨52, ⟨.global, 0, 0, 209⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨52, ⟨.global, 0, 1, 592⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨52, ⟨.global, 0, 0, 208⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨51, ⟨.global, 0, 1, 591⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨51, ⟨.global, 0, 0, 207⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨51, ⟨.global, 0, 1, 590⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨51, ⟨.global, 0, 0, 206⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨51, ⟨.global, 0, 1, 589⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨51, ⟨.global, 0, 0, 205⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨51, ⟨.global, 0, 1, 588⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨51, ⟨.global, 0, 0, 204⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨50, ⟨.global, 0, 1, 587⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨50, ⟨.global, 0, 0, 203⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨50, ⟨.global, 0, 1, 586⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨50, ⟨.global, 0, 0, 202⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨50, ⟨.global, 0, 1, 585⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨50, ⟨.global, 0, 0, 201⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨50, ⟨.global, 0, 1, 584⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨50, ⟨.global, 0, 0, 200⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨49, ⟨.global, 0, 1, 583⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨49, ⟨.global, 0, 0, 199⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨49, ⟨.global, 0, 1, 582⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨49, ⟨.global, 0, 0, 198⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨49, ⟨.global, 0, 1, 581⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨49, ⟨.global, 0, 0, 197⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨49, ⟨.global, 0, 1, 580⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨49, ⟨.global, 0, 0, 196⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨48, ⟨.global, 0, 1, 579⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨48, ⟨.global, 0, 0, 195⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨48, ⟨.global, 0, 1, 578⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨48, ⟨.global, 0, 0, 194⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨48, ⟨.global, 0, 1, 577⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨48, ⟨.global, 0, 0, 193⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨48, ⟨.global, 0, 1, 576⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨48, ⟨.global, 0, 0, 192⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨47, ⟨.global, 0, 1, 575⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨47, ⟨.global, 0, 0, 191⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨47, ⟨.global, 0, 1, 574⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨47, ⟨.global, 0, 0, 190⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨47, ⟨.global, 0, 1, 573⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨47, ⟨.global, 0, 0, 189⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨47, ⟨.global, 0, 1, 572⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨47, ⟨.global, 0, 0, 188⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨46, ⟨.global, 0, 1, 571⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨46, ⟨.global, 0, 0, 187⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨46, ⟨.global, 0, 1, 570⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨46, ⟨.global, 0, 0, 186⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨46, ⟨.global, 0, 1, 569⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨46, ⟨.global, 0, 0, 185⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨46, ⟨.global, 0, 1, 568⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨46, ⟨.global, 0, 0, 184⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨45, ⟨.global, 0, 1, 567⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨45, ⟨.global, 0, 0, 183⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨45, ⟨.global, 0, 1, 566⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨45, ⟨.global, 0, 0, 182⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨45, ⟨.global, 0, 1, 565⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨45, ⟨.global, 0, 0, 181⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨45, ⟨.global, 0, 1, 564⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨45, ⟨.global, 0, 0, 180⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨44, ⟨.global, 0, 1, 563⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨44, ⟨.global, 0, 0, 179⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨44, ⟨.global, 0, 1, 562⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨44, ⟨.global, 0, 0, 178⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨44, ⟨.global, 0, 1, 561⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨44, ⟨.global, 0, 0, 177⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨44, ⟨.global, 0, 1, 560⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨44, ⟨.global, 0, 0, 176⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨43, ⟨.global, 0, 1, 559⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨43, ⟨.global, 0, 0, 175⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨43, ⟨.global, 0, 1, 558⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨43, ⟨.global, 0, 0, 174⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨43, ⟨.global, 0, 1, 557⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨43, ⟨.global, 0, 0, 173⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨43, ⟨.global, 0, 1, 556⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨43, ⟨.global, 0, 0, 172⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨42, ⟨.global, 0, 1, 555⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨42, ⟨.global, 0, 0, 171⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨42, ⟨.global, 0, 1, 554⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨42, ⟨.global, 0, 0, 170⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨42, ⟨.global, 0, 1, 553⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨42, ⟨.global, 0, 0, 169⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨42, ⟨.global, 0, 1, 552⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨42, ⟨.global, 0, 0, 168⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨41, ⟨.global, 0, 1, 551⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨41, ⟨.global, 0, 0, 167⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨41, ⟨.global, 0, 1, 550⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨41, ⟨.global, 0, 0, 166⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨41, ⟨.global, 0, 1, 549⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨41, ⟨.global, 0, 0, 165⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨41, ⟨.global, 0, 1, 548⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨41, ⟨.global, 0, 0, 164⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨40, ⟨.global, 0, 1, 547⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨40, ⟨.global, 0, 0, 163⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨40, ⟨.global, 0, 1, 546⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨40, ⟨.global, 0, 0, 162⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨40, ⟨.global, 0, 1, 545⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨40, ⟨.global, 0, 0, 161⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨40, ⟨.global, 0, 1, 544⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨40, ⟨.global, 0, 0, 160⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨39, ⟨.global, 0, 1, 543⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨39, ⟨.global, 0, 0, 159⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨39, ⟨.global, 0, 1, 542⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨39, ⟨.global, 0, 0, 158⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨39, ⟨.global, 0, 1, 541⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨39, ⟨.global, 0, 0, 157⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨39, ⟨.global, 0, 1, 540⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨39, ⟨.global, 0, 0, 156⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨38, ⟨.global, 0, 1, 539⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨38, ⟨.global, 0, 0, 155⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨38, ⟨.global, 0, 1, 538⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨38, ⟨.global, 0, 0, 154⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨38, ⟨.global, 0, 1, 537⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨38, ⟨.global, 0, 0, 153⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨38, ⟨.global, 0, 1, 536⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨38, ⟨.global, 0, 0, 152⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨37, ⟨.global, 0, 1, 535⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨37, ⟨.global, 0, 0, 151⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨37, ⟨.global, 0, 1, 534⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨37, ⟨.global, 0, 0, 150⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨37, ⟨.global, 0, 1, 533⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨37, ⟨.global, 0, 0, 149⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨37, ⟨.global, 0, 1, 532⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨37, ⟨.global, 0, 0, 148⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨36, ⟨.global, 0, 1, 531⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨36, ⟨.global, 0, 0, 147⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨36, ⟨.global, 0, 1, 530⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨36, ⟨.global, 0, 0, 146⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨36, ⟨.global, 0, 1, 529⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨36, ⟨.global, 0, 0, 145⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨36, ⟨.global, 0, 1, 528⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨36, ⟨.global, 0, 0, 144⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨35, ⟨.global, 0, 1, 527⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨35, ⟨.global, 0, 0, 143⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨35, ⟨.global, 0, 1, 526⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨35, ⟨.global, 0, 0, 142⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨35, ⟨.global, 0, 1, 525⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨35, ⟨.global, 0, 0, 141⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨35, ⟨.global, 0, 1, 524⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨35, ⟨.global, 0, 0, 140⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨34, ⟨.global, 0, 1, 523⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨34, ⟨.global, 0, 0, 139⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨34, ⟨.global, 0, 1, 522⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨34, ⟨.global, 0, 0, 138⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨34, ⟨.global, 0, 1, 521⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨34, ⟨.global, 0, 0, 137⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨34, ⟨.global, 0, 1, 520⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨34, ⟨.global, 0, 0, 136⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨33, ⟨.global, 0, 1, 519⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨33, ⟨.global, 0, 0, 135⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨33, ⟨.global, 0, 1, 518⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨33, ⟨.global, 0, 0, 134⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨33, ⟨.global, 0, 1, 517⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨33, ⟨.global, 0, 0, 133⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨33, ⟨.global, 0, 1, 516⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨33, ⟨.global, 0, 0, 132⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨32, ⟨.global, 0, 1, 515⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨32, ⟨.global, 0, 0, 131⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨32, ⟨.global, 0, 1, 514⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨32, ⟨.global, 0, 0, 130⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨32, ⟨.global, 0, 1, 513⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨32, ⟨.global, 0, 0, 129⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨32, ⟨.global, 0, 1, 512⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨32, ⟨.global, 0, 0, 128⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨31, ⟨.global, 0, 1, 511⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨31, ⟨.global, 0, 0, 127⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨31, ⟨.global, 0, 1, 510⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨31, ⟨.global, 0, 0, 126⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨31, ⟨.global, 0, 1, 509⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨31, ⟨.global, 0, 0, 125⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨31, ⟨.global, 0, 1, 508⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨31, ⟨.global, 0, 0, 124⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨30, ⟨.global, 0, 1, 507⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨30, ⟨.global, 0, 0, 123⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨30, ⟨.global, 0, 1, 506⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨30, ⟨.global, 0, 0, 122⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨30, ⟨.global, 0, 1, 505⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨30, ⟨.global, 0, 0, 121⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨30, ⟨.global, 0, 1, 504⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨30, ⟨.global, 0, 0, 120⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨29, ⟨.global, 0, 1, 503⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨29, ⟨.global, 0, 0, 119⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨29, ⟨.global, 0, 1, 502⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨29, ⟨.global, 0, 0, 118⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨29, ⟨.global, 0, 1, 501⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨29, ⟨.global, 0, 0, 117⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨29, ⟨.global, 0, 1, 500⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨29, ⟨.global, 0, 0, 116⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨28, ⟨.global, 0, 1, 499⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨28, ⟨.global, 0, 0, 115⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨28, ⟨.global, 0, 1, 498⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨28, ⟨.global, 0, 0, 114⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨28, ⟨.global, 0, 1, 497⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨28, ⟨.global, 0, 0, 113⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨28, ⟨.global, 0, 1, 496⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨28, ⟨.global, 0, 0, 112⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨27, ⟨.global, 0, 1, 495⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨27, ⟨.global, 0, 0, 111⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨27, ⟨.global, 0, 1, 494⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨27, ⟨.global, 0, 0, 110⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨27, ⟨.global, 0, 1, 493⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨27, ⟨.global, 0, 0, 109⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨27, ⟨.global, 0, 1, 492⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨27, ⟨.global, 0, 0, 108⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨26, ⟨.global, 0, 1, 491⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨26, ⟨.global, 0, 0, 107⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨26, ⟨.global, 0, 1, 490⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨26, ⟨.global, 0, 0, 106⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨26, ⟨.global, 0, 1, 489⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨26, ⟨.global, 0, 0, 105⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨26, ⟨.global, 0, 1, 488⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨26, ⟨.global, 0, 0, 104⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨25, ⟨.global, 0, 1, 487⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨25, ⟨.global, 0, 0, 103⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨25, ⟨.global, 0, 1, 486⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨25, ⟨.global, 0, 0, 102⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨25, ⟨.global, 0, 1, 485⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨25, ⟨.global, 0, 0, 101⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨25, ⟨.global, 0, 1, 484⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨25, ⟨.global, 0, 0, 100⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨24, ⟨.global, 0, 1, 483⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨24, ⟨.global, 0, 0, 99⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨24, ⟨.global, 0, 1, 482⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨24, ⟨.global, 0, 0, 98⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨24, ⟨.global, 0, 1, 481⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨24, ⟨.global, 0, 0, 97⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨24, ⟨.global, 0, 1, 480⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨24, ⟨.global, 0, 0, 96⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨23, ⟨.global, 0, 1, 479⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨23, ⟨.global, 0, 0, 95⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨23, ⟨.global, 0, 1, 478⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨23, ⟨.global, 0, 0, 94⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨23, ⟨.global, 0, 1, 477⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨23, ⟨.global, 0, 0, 93⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨23, ⟨.global, 0, 1, 476⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨23, ⟨.global, 0, 0, 92⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨22, ⟨.global, 0, 1, 475⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨22, ⟨.global, 0, 0, 91⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨22, ⟨.global, 0, 1, 474⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨22, ⟨.global, 0, 0, 90⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨22, ⟨.global, 0, 1, 473⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨22, ⟨.global, 0, 0, 89⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨22, ⟨.global, 0, 1, 472⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨22, ⟨.global, 0, 0, 88⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨21, ⟨.global, 0, 1, 471⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨21, ⟨.global, 0, 0, 87⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨21, ⟨.global, 0, 1, 470⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨21, ⟨.global, 0, 0, 86⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨21, ⟨.global, 0, 1, 469⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨21, ⟨.global, 0, 0, 85⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨21, ⟨.global, 0, 1, 468⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨21, ⟨.global, 0, 0, 84⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨20, ⟨.global, 0, 1, 467⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨20, ⟨.global, 0, 0, 83⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨20, ⟨.global, 0, 1, 466⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨20, ⟨.global, 0, 0, 82⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨20, ⟨.global, 0, 1, 465⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨20, ⟨.global, 0, 0, 81⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨20, ⟨.global, 0, 1, 464⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨20, ⟨.global, 0, 0, 80⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨19, ⟨.global, 0, 1, 463⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨19, ⟨.global, 0, 0, 79⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨19, ⟨.global, 0, 1, 462⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨19, ⟨.global, 0, 0, 78⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨19, ⟨.global, 0, 1, 461⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨19, ⟨.global, 0, 0, 77⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨19, ⟨.global, 0, 1, 460⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨19, ⟨.global, 0, 0, 76⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨18, ⟨.global, 0, 1, 459⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨18, ⟨.global, 0, 0, 75⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨18, ⟨.global, 0, 1, 458⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨18, ⟨.global, 0, 0, 74⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨18, ⟨.global, 0, 1, 457⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨18, ⟨.global, 0, 0, 73⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨18, ⟨.global, 0, 1, 456⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨18, ⟨.global, 0, 0, 72⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨17, ⟨.global, 0, 1, 455⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨17, ⟨.global, 0, 0, 71⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨17, ⟨.global, 0, 1, 454⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨17, ⟨.global, 0, 0, 70⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨17, ⟨.global, 0, 1, 453⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨17, ⟨.global, 0, 0, 69⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨17, ⟨.global, 0, 1, 452⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨17, ⟨.global, 0, 0, 68⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨16, ⟨.global, 0, 1, 451⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨16, ⟨.global, 0, 0, 67⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨16, ⟨.global, 0, 1, 450⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨16, ⟨.global, 0, 0, 66⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨16, ⟨.global, 0, 1, 449⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨16, ⟨.global, 0, 0, 65⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨16, ⟨.global, 0, 1, 448⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨16, ⟨.global, 0, 0, 64⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨15, ⟨.global, 0, 1, 447⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨15, ⟨.global, 0, 0, 63⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨15, ⟨.global, 0, 1, 446⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨15, ⟨.global, 0, 0, 62⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨15, ⟨.global, 0, 1, 445⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨15, ⟨.global, 0, 0, 61⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨15, ⟨.global, 0, 1, 444⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨15, ⟨.global, 0, 0, 60⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨14, ⟨.global, 0, 1, 443⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨14, ⟨.global, 0, 0, 59⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨14, ⟨.global, 0, 1, 442⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨14, ⟨.global, 0, 0, 58⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨14, ⟨.global, 0, 1, 441⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨14, ⟨.global, 0, 0, 57⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨14, ⟨.global, 0, 1, 440⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨14, ⟨.global, 0, 0, 56⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨13, ⟨.global, 0, 1, 439⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨13, ⟨.global, 0, 0, 55⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨13, ⟨.global, 0, 1, 438⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨13, ⟨.global, 0, 0, 54⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨13, ⟨.global, 0, 1, 437⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨13, ⟨.global, 0, 0, 53⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨13, ⟨.global, 0, 1, 436⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨13, ⟨.global, 0, 0, 52⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨12, ⟨.global, 0, 1, 435⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨12, ⟨.global, 0, 0, 51⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨12, ⟨.global, 0, 1, 434⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨12, ⟨.global, 0, 0, 50⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨12, ⟨.global, 0, 1, 433⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨12, ⟨.global, 0, 0, 49⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨12, ⟨.global, 0, 1, 432⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨12, ⟨.global, 0, 0, 48⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨11, ⟨.global, 0, 1, 431⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨11, ⟨.global, 0, 0, 47⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨11, ⟨.global, 0, 1, 430⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨11, ⟨.global, 0, 0, 46⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨11, ⟨.global, 0, 1, 429⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨11, ⟨.global, 0, 0, 45⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨11, ⟨.global, 0, 1, 428⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨11, ⟨.global, 0, 0, 44⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨10, ⟨.global, 0, 1, 427⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨10, ⟨.global, 0, 0, 43⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨10, ⟨.global, 0, 1, 426⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨10, ⟨.global, 0, 0, 42⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨10, ⟨.global, 0, 1, 425⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨10, ⟨.global, 0, 0, 41⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨10, ⟨.global, 0, 1, 424⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨10, ⟨.global, 0, 0, 40⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨9, ⟨.global, 0, 1, 423⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨9, ⟨.global, 0, 0, 39⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨9, ⟨.global, 0, 1, 422⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨9, ⟨.global, 0, 0, 38⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨9, ⟨.global, 0, 1, 421⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨9, ⟨.global, 0, 0, 37⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨9, ⟨.global, 0, 1, 420⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨9, ⟨.global, 0, 0, 36⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨8, ⟨.global, 0, 1, 419⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨8, ⟨.global, 0, 0, 35⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨8, ⟨.global, 0, 1, 418⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨8, ⟨.global, 0, 0, 34⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨8, ⟨.global, 0, 1, 417⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨8, ⟨.global, 0, 0, 33⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨8, ⟨.global, 0, 1, 416⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨8, ⟨.global, 0, 0, 32⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨7, ⟨.global, 0, 1, 415⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨7, ⟨.global, 0, 0, 31⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨7, ⟨.global, 0, 1, 414⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨7, ⟨.global, 0, 0, 30⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨7, ⟨.global, 0, 1, 413⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨7, ⟨.global, 0, 0, 29⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨7, ⟨.global, 0, 1, 412⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨7, ⟨.global, 0, 0, 28⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨6, ⟨.global, 0, 1, 411⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨6, ⟨.global, 0, 0, 27⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨6, ⟨.global, 0, 1, 410⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨6, ⟨.global, 0, 0, 26⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨6, ⟨.global, 0, 1, 409⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨6, ⟨.global, 0, 0, 25⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨6, ⟨.global, 0, 1, 408⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨6, ⟨.global, 0, 0, 24⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨5, ⟨.global, 0, 1, 407⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨5, ⟨.global, 0, 0, 23⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨5, ⟨.global, 0, 1, 406⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨5, ⟨.global, 0, 0, 22⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨5, ⟨.global, 0, 1, 405⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨5, ⟨.global, 0, 0, 21⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨5, ⟨.global, 0, 1, 404⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨5, ⟨.global, 0, 0, 20⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨4, ⟨.global, 0, 1, 403⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨4, ⟨.global, 0, 0, 19⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨4, ⟨.global, 0, 1, 402⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨4, ⟨.global, 0, 0, 18⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨4, ⟨.global, 0, 1, 401⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨4, ⟨.global, 0, 0, 17⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨4, ⟨.global, 0, 1, 400⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨4, ⟨.global, 0, 0, 16⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨3, ⟨.global, 0, 1, 399⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨3, ⟨.global, 0, 0, 15⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨3, ⟨.global, 0, 1, 398⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨3, ⟨.global, 0, 0, 14⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨3, ⟨.global, 0, 1, 397⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨3, ⟨.global, 0, 0, 13⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨3, ⟨.global, 0, 1, 396⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨3, ⟨.global, 0, 0, 12⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨2, ⟨.global, 0, 1, 395⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨2, ⟨.global, 0, 0, 11⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨2, ⟨.global, 0, 1, 394⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨2, ⟨.global, 0, 0, 10⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨2, ⟨.global, 0, 1, 393⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨2, ⟨.global, 0, 0, 9⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨2, ⟨.global, 0, 1, 392⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨2, ⟨.global, 0, 0, 8⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨1, ⟨.global, 0, 1, 391⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨1, ⟨.global, 0, 0, 7⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨1, ⟨.global, 0, 1, 390⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨1, ⟨.global, 0, 0, 6⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨1, ⟨.global, 0, 1, 389⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨1, ⟨.global, 0, 0, 5⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨1, ⟨.global, 0, 1, 388⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨1, ⟨.global, 0, 0, 4⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨0, ⟨.global, 0, 1, 387⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨0, ⟨.global, 0, 0, 3⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨0, ⟨.global, 0, 1, 386⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨0, ⟨.global, 0, 0, 2⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨0, ⟨.global, 0, 1, 385⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨0, ⟨.global, 0, 0, 1⟩, false, ⟨0, 0, 0⟩⟩,
   ⟨0, ⟨.global, 0, 1, 384⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨0, ⟨.global, 0, 0, 0⟩, false, ⟨0, 0, 0⟩⟩
 ]
def segments : List Segment := [(.seq [(.op (.branch (.lt (.add (.mul (.div .bid (.const (1))) (.const (64))) .tid) (.const (96))) 6)), (.op (.store .global 1 (.add (.mul (.add (.mul (.add (.mul (.const (1)) (.const (1))) (.mod .bid (.const (1)))) (.const (96))) (.add (.mul (.div .bid (.const (1))) (.const (64))) .tid)) (.const (4))) (.const (0))) (.load .global 0 (.add (.mul (.add (.mul (.add (.mul (.const (0)) (.const (1))) (.mod .bid (.const (1)))) (.const (96))) (.add (.mul (.div .bid (.const (1))) (.const (64))) .tid)) (.const (4))) (.const (0)))))), (.op (.store .global 1 (.add (.add (.mul (.add (.mul (.add (.mul (.const (1)) (.const (1))) (.mod .bid (.const (1)))) (.const (96))) (.add (.mul (.div .bid (.const (1))) (.const (64))) .tid)) (.const (4))) (.const (0))) (.const (1))) (.load .global 0 (.add (.add (.mul (.add (.mul (.add (.mul (.const (0)) (.const (1))) (.mod .bid (.const (1)))) (.const (96))) (.add (.mul (.div .bid (.const (1))) (.const (64))) .tid)) (.const (4))) (.const (0))) (.const (1)))))), (.op (.store .global 1 (.add (.add (.mul (.add (.mul (.add (.mul (.const (1)) (.const (1))) (.mod .bid (.const (1)))) (.const (96))) (.add (.mul (.div .bid (.const (1))) (.const (64))) .tid)) (.const (4))) (.const (0))) (.const (2))) (.load .global 0 (.add (.add (.mul (.add (.mul (.add (.mul (.const (0)) (.const (1))) (.mod .bid (.const (1)))) (.const (96))) (.add (.mul (.div .bid (.const (1))) (.const (64))) .tid)) (.const (4))) (.const (0))) (.const (2)))))), (.op (.store .global 1 (.add (.add (.mul (.add (.mul (.add (.mul (.const (1)) (.const (1))) (.mod .bid (.const (1)))) (.const (96))) (.add (.mul (.div .bid (.const (1))) (.const (64))) .tid)) (.const (4))) (.const (0))) (.const (3))) (.load .global 0 (.add (.add (.mul (.add (.mul (.add (.mul (.const (0)) (.const (1))) (.mod .bid (.const (1)))) (.const (96))) (.add (.mul (.div .bid (.const (1))) (.const (64))) .tid)) (.const (4))) (.const (0))) (.const (3)))))), (.op (.jump 6)), (.op .halt)])]
def spec (ops : Ops α) (input : Nat → Nat → α) : List α :=
  (List.range 384).map (fun k => input 1 k) ++
  (List.range 384).map (fun k => input 0 k) ++
  (List.range 2304).map (fun k => input 1 (768 + k))

def finalState (ops : Ops α) (input : Nat → Nat → α)
    (outside : Location → Option α) : State α :=
  (runLaunch ops layout geometry fuel program (LarkModelInOut.initial layout mutableBuffers input outside)).getD
    (LarkModelInOut.initial layout mutableBuffers input outside)

def unitOps : Ops Unit := ⟨fun _ _ => (), fun _ _ => (), fun _ _ => (),
  fun _ _ => (), fun _ _ => ()⟩

theorem htrace_unit : (finalState unitOps (fun _ _ => ()) (fun _ => some ())).trace = traceData := by
  rfl

def slotBuffer : Nat := 1

/- The race-free obligation, discharged from the structural lemmas. The
   three witnesses below are single-pass predicates over the concrete
   trace - one Nodup check over the 384 written locations
   plus two scans - not the 768^2 pair evaluations a direct
   `raceFree` decide would need. Each `unfold` exposes the wrapped
   predicate so `decide` sees the bounded statement over the concrete
   list. -/
theorem unique_writer : LarkUniqueWriter.UniqueWriter traceData := by
  unfold LarkUniqueWriter.UniqueWriter
  decide

theorem buffer_split : LarkRaceFree.BufferSplit slotBuffer traceData := by
  unfold LarkRaceFree.BufferSplit
  decide

theorem buffer_reads : LarkRaceFree.BufferReadOnly slotBuffer traceData := by
  unfold LarkRaceFree.BufferReadOnly
  decide

theorem race_free : raceFree geometry traceData = true :=
  LarkRaceFree.raceFree_of_uniqueWriter_splits geometry traceData slotBuffer
    unique_writer buffer_split buffer_reads
end LarkCertificate
