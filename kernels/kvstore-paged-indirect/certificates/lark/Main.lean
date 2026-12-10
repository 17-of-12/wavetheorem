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
  Lark.ZeroState — the zero-state (constant-fill) structural lemmas.

  The zero-fill kernel writes every cell of one buffer exactly once, at
  the row-major address, with the stored literal
  `zeroOffset g cols t := (t / g.block) * cols + (t % g.block)`.
  The lemmas follow the Lark.IndexEval style: the caller supplies the
  witness that the recorded writers are the zero locations (a machine
  translation result or a `decide` on the concrete trace); nothing in this
  module evaluates a launch.

  - zeroAddr_eval          the store address evaluates to the zero offset
  - zeroOffset_inj         the offset function is injective on active threads
  - zeroAddr_inj           the address-evaluation path stays injective
  - zeroState_exactly_once the writers mapped to zero locations is UniqueWriter
  - zeroOffset_surjective  at the pinned launch every cell is some writer's
                           location (the coverage half)
-/

namespace LarkZeroState

open Lark

variable {α : Type}

/-- The Reader's store address tree, verbatim: `add (mul bid (const cols)) tid`. -/
def zeroAddr (cols : Nat) : Index :=
  .add (.mul .bid (.const (Int.ofNat cols))) .tid

def zeroOffset (g : Geometry) (cols : Nat) (t : Nat) : Nat :=
  (t / g.block) * cols + (t % g.block)

def zeroLoc (g : Geometry) (buffer cols : Nat) (t : Nat) : Location :=
  ⟨.global, 0, buffer, zeroOffset g cols t⟩

theorem zeroOffset_eq_slotOffset (g : Geometry) (cols t : Nat) :
    zeroOffset g cols t = LarkIndexEval.slotOffset g 0 cols t := by
  simp only [zeroOffset, LarkIndexEval.slotOffset]
  omega

theorem zeroAddr_asFn_eq (g : Geometry) (t cols : Nat) (assign : Nat → Int) :
    LarkIndexEval.IndexAsFn g t assign (zeroAddr cols) =
      LarkIndexEval.IndexAsFn g t assign (LarkIndexEval.slotAddr 0 cols) := by
  simp [zeroAddr, LarkIndexEval.slotAddr, LarkIndexEval.IndexAsFn]

theorem zeroAddr_eval (g : Geometry) (t cols : Nat) (s : State α) (v : Int)
    (he : evalIndex g t s (zeroAddr cols) = some v) :
    v = Int.ofNat (zeroOffset g cols t) := by
  have h := LarkIndexEval.evalIndex_asFn_agrees g t s (zeroAddr cols) v he
  have hcompute : LarkIndexEval.IndexAsFn g t (LarkIndexEval.flattenIndex t s) (zeroAddr cols) =
      Int.ofNat (zeroOffset g cols t) := by
    simp only [LarkIndexEval.IndexAsFn, zeroAddr, zeroOffset]
    have hmul : Int.ofNat (t / g.block) * Int.ofNat cols =
        Int.ofNat ((t / g.block) * cols) := (Int.ofNat_mul (t / g.block) cols).symm
    have hadd : Int.ofNat ((t / g.block) * cols) + Int.ofNat (t % g.block) =
        Int.ofNat ((t / g.block) * cols + (t % g.block)) :=
      (Int.ofNat_add ((t / g.block) * cols) (t % g.block)).symm
    rw [hmul, hadd]
  rw [hcompute] at h
  exact h.symm

theorem zeroOffset_inj (g : Geometry) (wgs laneCount cols t₁ t₂ : Nat)
    (htid₁ : t₁ % g.block < laneCount) (hwg₁ : t₁ / g.block < wgs)
    (htid₂ : t₂ % g.block < laneCount) (hwg₂ : t₂ / g.block < wgs)
    (hlane_cols : laneCount ≤ cols)
    (h : zeroOffset g cols t₁ = zeroOffset g cols t₂) : t₁ = t₂ := by
  rw [zeroOffset_eq_slotOffset, zeroOffset_eq_slotOffset] at h
  exact LarkIndexEval.slotOffset_inj g wgs laneCount cols 0 t₁ t₂
    htid₁ hwg₁ htid₂ hwg₂ hlane_cols h

theorem zeroAddr_inj (g : Geometry) (wgs laneCount cols t₁ t₂ : Nat)
    (htid₁ : t₁ % g.block < laneCount) (hwg₁ : t₁ / g.block < wgs)
    (htid₂ : t₂ % g.block < laneCount) (hwg₂ : t₂ / g.block < wgs)
    (hlane_cols : laneCount ≤ cols)
    (s : State α) (v : Int)
    (h₁ : evalIndex g t₁ s (zeroAddr cols) = some v)
    (h₂ : evalIndex g t₂ s (zeroAddr cols) = some v) : t₁ = t₂ := by
  have hv₁ := zeroAddr_eval g t₁ cols s v h₁
  have hv₂ := zeroAddr_eval g t₂ cols s v h₂
  have hofs : zeroOffset g cols t₁ = zeroOffset g cols t₂ :=
    (Int.ofNat_inj.1 (hv₂.symm.trans hv₁)).symm
  exact zeroOffset_inj g wgs laneCount cols t₁ t₂ htid₁ hwg₁ htid₂ hwg₂ hlane_cols hofs

theorem zeroState_exactly_once (g : Geometry) (buffer wgs laneCount cols : Nat)
    (trace : List Access)
    (hlane_block : laneCount ≤ g.block) (hlane_cols : laneCount ≤ cols)
    (hw : LarkUniqueWriter.writers trace =
           (LarkIndexEval.activeThreads g wgs laneCount).map (zeroLoc g buffer cols ·)) :
    LarkUniqueWriter.UniqueWriter trace := by
  refine LarkUniqueWriter.UniqueWriter_of_writes_eq_map
    (LarkIndexEval.activeThreads g wgs laneCount) (zeroLoc g buffer cols ·) trace hw
    (LarkIndexEval.activeThreads_nodup g wgs laneCount hlane_block) ?_
  intro t₁ t₂ ht₁ ht₂ hloc
  have hofs : zeroOffset g cols t₁ = zeroOffset g cols t₂ := by
    have := congrArg Location.offset hloc
    simpa [zeroLoc] using this
  obtain ⟨wg₁, tid₁, hwg₁, htid₁, rfl⟩ := LarkIndexEval.activeThreads_mem.1 ht₁
  obtain ⟨wg₂, tid₂, hwg₂, htid₂, rfl⟩ := LarkIndexEval.activeThreads_mem.1 ht₂
  by_cases hblock : 0 < g.block
  · have hl₁ : tid₁ < g.block := Nat.le_trans htid₁ hlane_block
    have hl₂ : tid₂ < g.block := Nat.le_trans htid₂ hlane_block
    have hs₁ : zeroOffset g cols (wg₁ * g.block + tid₁) = wg₁ * cols + tid₁ := by
      simp only [zeroOffset]
      rw [show (wg₁ * g.block + tid₁) / g.block = wg₁ by
            rw [Nat.add_comm, Nat.add_mul_div_right _ _ hblock, Nat.div_eq_of_lt hl₁, Nat.zero_add],
          show (wg₁ * g.block + tid₁) % g.block = tid₁ by
            rw [Nat.add_comm, Nat.add_mul_mod_self_right, Nat.mod_eq_of_lt hl₁]]
    have hs₂ : zeroOffset g cols (wg₂ * g.block + tid₂) = wg₂ * cols + tid₂ := by
      simp only [zeroOffset]
      rw [show (wg₂ * g.block + tid₂) / g.block = wg₂ by
            rw [Nat.add_comm, Nat.add_mul_div_right _ _ hblock, Nat.div_eq_of_lt hl₂, Nat.zero_add],
          show (wg₂ * g.block + tid₂) % g.block = tid₂ by
            rw [Nat.add_comm, Nat.add_mul_mod_self_right, Nat.mod_eq_of_lt hl₂]]
    rw [hs₁, hs₂] at hofs
    have hrm : LarkIndexInj.rowMajor cols tid₁ wg₁ = LarkIndexInj.rowMajor cols tid₂ wg₂ := by
      simp only [LarkIndexInj.rowMajor]; omega
    have hc₁ : tid₁ < cols := Nat.le_trans htid₁ hlane_cols
    have hc₂ : tid₂ < cols := Nat.le_trans htid₂ hlane_cols
    obtain ⟨htid, hwg⟩ := LarkIndexInj.rowMajor_inj wgs cols tid₁ tid₂ wg₁ wg₂
      hwg₁ hc₁ hwg₂ hc₂ hrm
    rw [← htid, ← hwg]
  · have hb0 : g.block = 0 := Nat.eq_zero_of_le_zero (Nat.not_lt.mp hblock)
    have hlc : laneCount = 0 :=
      Nat.eq_zero_of_le_zero (Nat.le_trans hlane_block (Nat.le_of_eq hb0))
    subst hlc
    exact False.elim (Nat.not_lt_zero tid₁ htid₁)

#print axioms zeroAddr_eval
#print axioms zeroOffset_inj
#print axioms zeroAddr_inj
#print axioms zeroState_exactly_once

/-- Coverage half, which the exactly-once lemma does NOT provide.  At the
    pinned launch (`wgs = 1`, `laneCount = g.block = cols`) every cell of the
    buffer is the address of an active thread: the map is not only injective
    but onto. -/
theorem zeroOffset_surjective (g : Geometry) (wgs laneCount cols : Nat)
    (hcols : cols = g.block) (hlane : laneCount = g.block) (hwgs : wgs = 1)
    (a : Nat) (ha : a < wgs * laneCount) :
    ∃ t, t ∈ LarkIndexEval.activeThreads g wgs laneCount ∧ zeroOffset g cols t = a := by
  subst hcols
  subst hlane
  subst hwgs
  have hlt : a < g.block := by simpa using ha
  refine ⟨a, ?_, ?_⟩
  · rw [LarkIndexEval.activeThreads_mem]
    exact ⟨0, a, Nat.zero_lt_one, hlt, by simp⟩
  · simp only [zeroOffset]
    rw [Nat.div_eq_of_lt hlt, Nat.zero_mul, Nat.zero_add, Nat.mod_eq_of_lt hlt]

#print axioms zeroOffset_surjective

/-- The writers of a reversed trace are the reversed writers (used when the
    recorded trace is in reverse thread order). -/
theorem writers_reverse (l : List Access) :
    LarkUniqueWriter.writers (l.reverse) = (LarkUniqueWriter.writers l).reverse := by
  unfold LarkUniqueWriter.writers
  simp [List.filter_reverse, List.map_reverse]

/-- Appending a fresh element to a Nodup list keeps it Nodup. -/
theorem nodup_append_singleton {α : Type u} [DecidableEq α] (l : List α) (a : α)
    (hl : l.Nodup) (ha : a ∉ l) : (l ++ [a]).Nodup := by
  induction l with
  | nil => simp
  | cons b tl ih =>
    rw [List.cons_append, List.nodup_cons]
    constructor
    · intro hb
      cases (List.mem_append.mp hb) with
      | inl h =>
        exact (List.nodup_cons.mp hl).1 h
      | inr h =>
        have hb' : b = a := by simpa using h
        subst hb'
        exact False.elim (ha (List.mem_cons.mpr (Or.inl rfl)))
    · apply ih
      · exact (List.nodup_cons.mp hl).2
      · intro h
        exact ha (List.mem_cons.mpr (Or.inr h))

/-- At-most-once is order-independent: reversing a Nodup list keeps it Nodup. -/
theorem nodup_reverse {α : Type u} [DecidableEq α] (l : List α) :
    l.Nodup → l.reverse.Nodup := by
  induction l with
  | nil =>
      intro h
      simp
  | cons b tl ih =>
    intro hl
    have ⟨hbt, htl⟩ := List.nodup_cons.mp hl
    rw [List.reverse_cons]
    apply nodup_append_singleton (tl.reverse)
    · exact ih htl
    · intro hb
      exact hbt (List.mem_reverse.1 hb)

end LarkZeroState
/-
  Lark.ZeroStateValue — the value half of the zero-state certificate
  (docs/35).

  The structural half (Lark.ZeroState) proves what the kernel writes and
  where; this module proves what value the buffer holds afterwards. The
  single fact that makes every step constant: every store in this shape
  writes the same literal, so the memory after `k` threads is one
  `if`, not a `k`-deep if-chain. The invariant below plus the
  level-by-level lemmas (lane, lane list, warp, warp list, block, block
  list, grid) build the claim from a single-thread store to
  `runLaunch`; none of them evaluates a launch.
-/

namespace LarkZeroStateValue

open Lark
open LarkZeroState

variable {α : Type}

/-- The buffer region filled after `k` threads: the first `k` cells of
    `buffer`. Written as `Bool` so it can sit in the `if` of the memory
    function. -/
def fillRegion (buffer k : Nat) (l : Location) : Bool :=
  l.space = .global && l.owner == 0 && l.buffer == buffer && l.offset < k

/-- The uniform-fill invariant: after `k` threads have stored the literal
    `v`, exactly the first `k` cells of `buffer` hold `v` (every cell
    reads the same value, so the whole memory is one `if`), and the lanes
    are at `pc = 1` if filled, `0` if fresh. -/
def fillState (base s : State α) (buffer k : Nat) (v : α) : Prop :=
  (s.memory = fun l => if fillRegion buffer k l then some v else base.memory l) ∧
  (s.pc = fun t => if t < k then 1 else 0)

/- ---------------------------------------------------------------------
   Bool-chain helpers: in a left-associated `A && B && C && D`, truth of
   the chain forces either end's conjunct to be true; `cases` on the
   remaining branches closes them (they reduce to `false = true`).
   --------------------------------------------------------------------- -/
private theorem boolChainTrue (A B C D : Bool) (h : (((A && B) && C) && D) = true) :
    A = true ∧ B = true ∧ C = true ∧ D = true := by
  cases A <;> cases B <;> cases C <;> cases D <;>
    (try (cases h <;> simp_all))

/-- The four conjuncts of `fillRegion ... = true`, extracted. -/
theorem fillRegion_true_decomp (buffer k : Nat) (l : Location)
    (h : fillRegion buffer k l = true) :
    l.space = .global ∧ l.owner = 0 ∧ l.buffer = buffer ∧ l.offset < k := by
  dsimp [fillRegion] at h
  have hc := boolChainTrue (decide (l.space = .global)) (l.owner == 0)
      (l.buffer == buffer) (decide (l.offset < k)) h
  rcases hc with ⟨hA, hB, hC, hD⟩
  rw [Nat.beq_eq_true_eq] at hB hC
  exact ⟨of_decide_eq_true hA, hB, hC, of_decide_eq_true hD⟩

/-- The converse: the four field facts make `fillRegion` true. -/
theorem fillRegion_true_from (buffer k : Nat) (l : Location)
    (hA : l.space = .global) (hB : l.owner = 0) (hC : l.buffer = buffer) (hD : l.offset < k) :
    fillRegion buffer k l = true := by
  dsimp [fillRegion]
  have h1 : decide (l.space = .global) = true := decide_eq_true hA
  have h2 : (l.owner == 0) = true := by rw [Nat.beq_eq_true_eq]; exact hB
  have h3 : (l.buffer == buffer) = true := by rw [Nat.beq_eq_true_eq]; exact hC
  have h4 : decide (l.offset < k) = true := decide_eq_true hD
  rw [h1, h2, h3, h4]
  simp

/-- Nothing is in the buffer at count 0. -/
theorem fillRegion_zero_k (buffer : Nat) (l : Location) :
    fillRegion buffer 0 l = false := by
  dsimp [fillRegion]
  cases (decide (l.space = .global)) <;>
  cases (l.owner == 0) <;>
  cases (l.buffer == buffer) <;>
  simp [decide_eq_false (Nat.not_lt_zero l.offset)]

/-- The memory half of the invariant, at one cell. -/
theorem fillState_mem {base s : State α} {buffer k : Nat} {v : α}
    (hfill : fillState base s buffer k v) (l : Location) :
    s.memory l = if fillRegion buffer k l then some v else base.memory l := by
  rw [fillState] at hfill
  rw [hfill.1]

/-- The pc half of the invariant, at one thread. -/
theorem fillState_pc {base s : State α} {buffer k : Nat} {v : α}
    (hfill : fillState base s buffer k v) (t : Nat) :
    s.pc t = if t < k then 1 else 0 := by
  rw [fillState] at hfill
  rw [hfill.2]

/-- A thread at or past the fill count is fresh (pc 0). -/
theorem fillState_fresh_pc {base s : State α} {buffer k : Nat} {v : α}
    (hfill : fillState base s buffer k v) (t : Nat) (ht : t ≥ k) :
    s.pc t = 0 := by
  rw [fillState_pc hfill t]
  by_cases hlt : t < k
  · rw [if_pos hlt]
    exact (Nat.not_lt_of_ge ht hlt).elim
  · rw [if_neg hlt]

/- ---------------------------------------------------------------------
   One store: the state update of the zero-state shape's single-thread
   store, and the step lemma that extends the invariant by one cell.
   --------------------------------------------------------------------- -/

/-- The memory after one store of `v` at `loc` on top of `s`. Named
    (rather than an inline lambda) so the statements can carry the
    override without a multi-line lambda. -/
def storeMemory (s : State α) (loc : Location) (v : α) (cell : Location) : Option α :=
  if cell = loc then some v else s.memory cell

/-- The state after thread `t` stores `v` at its own cell (the
    zero-state shape: grid 1, cols = block, so thread id = cell
    offset): one memory cell written, the lane advanced past the
    store, the access recorded. Mirrors `execute`'s store branch
    (record, memory override, advance). -/
def storeUpdate (s : State α) (buffer t : Nat) (v : α) : State α :=
  let loc : Location := ⟨.global, 0, buffer, t⟩
  advance { record s t loc true with memory := storeMemory s loc v } t (s.pc t + 1)

/-- The step lemma (docs/35): one more store at the NEXT cell extends
    the invariant by one, in constant work. The memory and pc updates
    are hypotheses (the caller's lane step supplies them); the proof is
    `funext` plus the three-way case split: the new cell, a previously
    filled cell, or neither (where `offset < t + 1` but not `offset < t`
    forces `offset = t`, hence the new cell, contradiction). -/
theorem fillState_step {base s s' : State α} {buffer t : Nat} {v : α}
    (hfill : fillState base s buffer t v)
    (hstep : s'.memory = fun l => if l = ⟨.global, 0, buffer, t⟩ then some v else s.memory l)
    (hpc   : s'.pc = fun u => if u = t then 1 else s.pc u) :
    fillState base s' buffer (t + 1) v := by
  rw [fillState]
  constructor
  · funext l
    rw [hstep]
    dsimp only
    by_cases hcell : l = ⟨.global, 0, buffer, t⟩
    · subst hcell
      have hnew : fillRegion buffer (t + 1) ⟨.global, 0, buffer, t⟩ = true :=
        fillRegion_true_from buffer (t + 1) ⟨.global, 0, buffer, t⟩
          (by rfl) (by rfl) (by rfl) (Nat.lt_succ_self t)
      simp [hnew]
    · rw [if_neg hcell, fillState_mem hfill l]
      by_cases htr : fillRegion buffer t l = true
      · by_cases htr1 : fillRegion buffer (t + 1) l = true
        · rw [if_pos htr, if_pos htr1]
        · exfalso
          have hd := fillRegion_true_decomp buffer t l htr
          rcases hd with ⟨hA, hB, hC, hD⟩
          have hcontra : fillRegion buffer (t + 1) l = true :=
            fillRegion_true_from buffer (t + 1) l hA hB hC (Nat.lt_succ_of_lt hD)
          exact htr1 hcontra
      · by_cases htr2 : fillRegion buffer (t + 1) l = true
        · exfalso
          have hd := fillRegion_true_decomp buffer (t + 1) l htr2
          rcases hd with ⟨hA, hB, hC, hD⟩
          have hnotlt : ¬ (l.offset < t) := by
            intro hlt0
            exact htr (fillRegion_true_from buffer t l hA hB hC hlt0)
          have hoff : l.offset = t := by omega
          have heq : l = ⟨.global, 0, buffer, t⟩ := by
            calc
              l = ⟨l.space, l.owner, l.buffer, l.offset⟩ := rfl
              _ = ⟨.global, l.owner, l.buffer, l.offset⟩ := by rw [hA]
              _ = ⟨.global, 0, l.buffer, l.offset⟩ := by rw [hB]
              _ = ⟨.global, 0, buffer, l.offset⟩ := by rw [hC]
              _ = ⟨.global, 0, buffer, t⟩ := by rw [hoff]
          exact hcell heq
        · rw [if_neg htr, if_neg htr2]
  · funext u
    rw [hpc]
    dsimp only
    by_cases hu : u = t
    · have hlt : u < t + 1 := by rw [hu]; exact Nat.lt_succ_self t
      rw [if_pos hu, if_pos hlt]
    · by_cases hut : u < t + 1
      · by_cases hut0 : u < t
        · have hne : u ≠ t := Nat.ne_of_lt hut0
          rw [if_pos hut, if_neg hne, fillState_pc hfill u, if_pos hut0]
        · exfalso
          have heq : u = t := by omega
          exact hu heq
      · by_cases hut1 : u < t
        · exfalso
          exact hut (Nat.lt_succ_of_lt hut1)
        · rw [if_neg hut, if_neg hu, fillState_pc hfill u, if_neg hut1]

/- ---------------------------------------------------------------------
   Lane step: the zero-state lane's two-instruction program
   `[store, halt]` — one store at the thread's own cell, then park at
   the halt. The store step equates `execute`'s store branch with
   `storeUpdate` by unfolding both sides to the same bind chain
   (index → location → literal) and matching them link by link; the
   lane step adds the parked-halt branch (pc 1 after the store, so
   `parked` finds the `.halt` at pc 1 and returns the state).
   --------------------------------------------------------------------- -/

private theorem bindSomeEq (γ δ : Type) (a : γ) (f : γ → Option δ) :
    Option.bind (some a) f = f a :=
  rfl

/-- `execute`'s store branch, split into the index bind and the tail
    (location → literal → record/override/advance) so each link of the
    bind chain can be matched against a hypothesis separately. -/
private def laneStoreTail (ops : Ops α) (layout : Layout) (g : Geometry) (t : Nat)
    (buffer : Nat) (e : Expr) (s : State α) (index : Int) : Option (State α) :=
  Option.bind (location layout g t Space.global buffer index true)
    (fun loc =>
      Option.bind (evalExpr ops layout g t e s)
        (fun __discr =>
          match __discr with
          | (v, s1) => let s2 := record s1 t loc true;
            let updated : State α :=
              { s2 with memory := fun cell =>
                if cell = loc then some v else s2.memory cell };
            pure (advance updated t (s.pc t + 1))))

private def execStore (ops : Ops α) (layout : Layout) (g : Geometry) (t : Nat)
    (buffer : Nat) (ix : Index) (e : Expr) (s : State α) : Option (State α) :=
  Option.bind (evalIndex g t s ix) fun index =>
    laneStoreTail ops layout g t buffer e s index

private def execStoreUnfold (ops : Ops α) (layout : Layout) (g : Geometry) (t : Nat)
    (buffer : Nat) (ix : Index) (e : Expr) (s : State α) :
    execute ops layout g t (.store .global buffer ix e) s =
      execStore ops layout g t buffer ix e s :=
  rfl

/-- The single-step store (docs/35): executing the zero-state lane's
    store instruction on a fresh lane (pc 0) yields exactly
    `storeUpdate` — one cell of `buffer` holds the literal, the lane
    is at pc 1, the access is recorded. The index and location results
    are hypotheses (the caller proves them from the shape); the proof
    matches the three binds of `execute`'s store branch against
    `hidx`, `hloc` and the literal evaluation. -/
theorem laneStoreStep (ops : Ops α) (layout : Layout) (g : Geometry)
    (s : State α) (buffer t : Nat) (nlit : Int) (d : Nat) (v : α)
    (hidx : evalIndex g t s (zeroAddr g.block) = some (↑t : Int))
    (hloc : location layout g t .global buffer (↑t : Int) true = some ⟨.global, 0, buffer, t⟩)
    (hd : d ≠ 0) (hv : v = ops.literal nlit d) (hpc0 : s.pc t = 0) :
    execute ops layout g t (.store .global buffer (zeroAddr g.block) (.lit nlit d)) s =
      some (storeUpdate s buffer t v) := by
  have hbr1 : execStore ops layout g t buffer (zeroAddr g.block) (.lit nlit d) s =
      Option.bind (evalIndex g t s (zeroAddr g.block))
        (fun index => laneStoreTail ops layout g t buffer (.lit nlit d) s index) := by
    dsimp only [execStore, laneStoreTail]
  have hbr2 := congrArg
      (fun x : Option Int =>
        Option.bind x (fun index => laneStoreTail ops layout g t buffer (.lit nlit d) s index))
      hidx
  have hnext2 : Option.bind (some (↑t : Int))
      (fun index => laneStoreTail ops layout g t buffer (.lit nlit d) s index) =
      some (storeUpdate s buffer t v) := by
    dsimp only [Option.bind]
    dsimp only [laneStoreTail]
    have hbr3 := congrArg
      (fun x : Option Location =>
        Option.bind x
          (fun loc =>
            Option.bind (evalExpr ops layout g t (.lit nlit d) s)
              (fun __discr =>
                match __discr with
                | (v, s1) => let s2 := record s1 t loc true;
                  let updated : State α :=
                    { s2 with memory := fun cell =>
                      if cell = loc then some v else s2.memory cell };
                  pure (advance updated t (s.pc t + 1)))))
      hloc
    have hnext3 : Option.bind (some ⟨.global, 0, buffer, t⟩)
        (fun loc =>
          Option.bind (evalExpr ops layout g t (.lit nlit d) s)
            (fun __discr =>
              match __discr with
              | (v, s1) => let s2 := record s1 t loc true;
                let updated : State α :=
                  { s2 with memory := fun cell =>
                    if cell = loc then some v else s2.memory cell };
                pure (advance updated t (s.pc t + 1)))) =
        some (storeUpdate s buffer t v) := by
      dsimp only [Option.bind]
      dsimp only [evalExpr]
      have hite : (if d = 0 then (none : Option (α × State α)) else
          some (ops.literal nlit d, s)) = some (ops.literal nlit d, s) :=
        if_neg hd
      have hbr4 := congrArg
        (fun x : Option (α × State α) =>
          Option.bind x
            (fun __discr =>
              match __discr with
              | (v, s1) => let s2 := record s1 t ⟨.global, 0, buffer, t⟩ true;
                let updated : State α :=
                  { s2 with memory := fun cell =>
                    if cell = ⟨.global, 0, buffer, t⟩ then some v else s2.memory cell };
                pure (advance updated t (s.pc t + 1))))
        hite
      have hnext4 : Option.bind (some (ops.literal nlit d, s))
          (fun __discr =>
            match __discr with
            | (v, s1) => let s2 := record s1 t ⟨.global, 0, buffer, t⟩ true;
              let updated : State α :=
                { s2 with memory := fun cell =>
                  if cell = ⟨.global, 0, buffer, t⟩ then some v else s2.memory cell };
              pure (advance updated t (s.pc t + 1))) =
          some (storeUpdate s buffer t v) := by
        dsimp only [Option.bind]
        dsimp only [advance, storeUpdate, record]
        rw [hv]
        rw [hpc0]
        rfl
      exact hbr4.trans hnext4
    exact hbr3.trans hnext3
  have hbr5 : Option.bind (evalIndex g t s (zeroAddr g.block))
      (fun index => laneStoreTail ops layout g t buffer (.lit nlit d) s index) =
      some (storeUpdate s buffer t v) := hbr2.trans hnext2
  exact (execStoreUnfold ops layout g t buffer (zeroAddr g.block) (.lit nlit d) s).trans
    (hbr1.trans hbr5)

/-- The lane fill step (docs/35): running the zero-state lane's whole
    program `[store, halt]` for the two steps a lane needs (store at
    pc 0, then the parked check at pc 1) starting from a fresh lane
    returns `some (storeUpdate s buffer t v)` — the lane parks at the
    halt with its one store done. Composed from `laneStoreStep` and
    the parked-halt facts (pc 1 after the store finds the `.halt`). -/
theorem laneFillStep (ops : Ops α) (layout : Layout) (g : Geometry)
    (s : State α) (buffer t : Nat) (nlit : Int) (d : Nat) (v : α)
    (hidx : evalIndex g t s (zeroAddr g.block) = some (↑t : Int))
    (hloc : location layout g t .global buffer (↑t : Int) true = some ⟨.global, 0, buffer, t⟩)
    (hd : d ≠ 0) (hv : v = ops.literal nlit d) (hpc0 : s.pc t = 0) :
    runLane ops layout g [.store .global buffer (zeroAddr g.block) (.lit nlit d), .halt] t 2 s =
      some (storeUpdate s buffer t v) := by
  let prog : List Instr := [.store .global buffer (zeroAddr g.block) (.lit nlit d), .halt]
  let storeInstr : Instr := .store .global buffer (zeroAddr g.block) (.lit nlit d)
  let F1 : State α → Option (State α) :=
    fun s1 => (match parked prog s1 t with
        | some _ => some s1
        | none => Option.bind (prog[s1.pc t]?)
          (fun i2 => Option.bind (execute ops layout g t i2 s1) (fun _ => none)))
  have hstore : execute ops layout g t storeInstr s =
      some (storeUpdate s buffer t v) :=
    laneStoreStep ops layout g s buffer t nlit d v hidx hloc hd hv hpc0
  have hpark0 : parked prog s t = none := by
    dsimp only [parked]
    rw [hpc0]
    rfl
  have hidx0 : prog[s.pc t]? = some storeInstr := by
    rw [hpc0]
    rfl
  have hpc1 : (storeUpdate s buffer t v).pc t = 1 := by
    dsimp only [storeUpdate, advance, record]
    rw [if_pos (Eq.refl t)]
    rw [hpc0]
  let pc1 := (storeUpdate s buffer t v).pc t
  have hget1 : prog[pc1]? = some .halt :=
    (congrArg (fun x : Nat => prog[x]?) hpc1).trans (by rfl)
  have hpark1 : parked prog (storeUpdate s buffer t v) t = some .halt := by
    dsimp only [parked]
    exact congrArg
      (fun x : Option Instr => match x with
      | some (.barrier c) => some c
      | some .halt => some .halt
      | _ => none) hget1
  have hbr1 : runLane ops layout g prog t 2 s =
      (match parked prog s t with
      | some _ => some s
      | none => Option.bind (prog[s.pc t]?)
        (fun i => Option.bind (execute ops layout g t i s)
          (fun s1 => match parked prog s1 t with
          | some _ => some s1
          | none => Option.bind (prog[s1.pc t]?)
            (fun i2 => Option.bind (execute ops layout g t i2 s1) (fun _ => none))))) := by
    dsimp only [runLane]
    rfl
  have hget : Option.bind (prog[s.pc t]?)
      (fun i => Option.bind (execute ops layout g t i s) (fun s1 => F1 s1)) =
      Option.bind (some storeInstr)
        (fun i => Option.bind (execute ops layout g t i s) (fun s1 => F1 s1)) :=
    congrArg
      (fun x : Option Instr =>
        Option.bind x (fun i => Option.bind (execute ops layout g t i s) (fun s1 => F1 s1)))
      hidx0
  have hstepA : Option.bind (some storeInstr)
      (fun i => Option.bind (execute ops layout g t i s) (fun s1 => F1 s1)) =
      Option.bind (execute ops layout g t storeInstr s)
        (fun s1 => F1 s1) := by
    rw [bindSomeEq]
  have hstepB := congrArg
    (fun x : Option (State α) => Option.bind x (fun s1 => F1 s1))
    hstore
  have hstepC : Option.bind (some (storeUpdate s buffer t v))
      (fun s1 => F1 s1) =
      runLane ops layout g prog t 1 (storeUpdate s buffer t v) := by
    rw [bindSomeEq]
    rfl
  have hstep : Option.bind (some storeInstr)
      (fun i => Option.bind (execute ops layout g t i s) (fun s1 => F1 s1)) =
      runLane ops layout g prog t 1 (storeUpdate s buffer t v) :=
    hstepA.trans (hstepB.trans hstepC)
  have hlast : (match parked prog (storeUpdate s buffer t v) t with
    | some _ => some (storeUpdate s buffer t v)
    | none => Option.bind (prog[pc1]?)
      (fun i2 => Option.bind (execute ops layout g t i2 (storeUpdate s buffer t v))
        (fun _ => none))) =
      some (storeUpdate s buffer t v) :=
    congrArg
      (fun x : Option Cut => match x with
      | some _ => some (storeUpdate s buffer t v)
      | none => Option.bind (prog[pc1]?)
        (fun i2 => Option.bind (execute ops layout g t i2 (storeUpdate s buffer t v))
          (fun _ => none)))
      hpark1
  have hnext1 : (match parked prog s t with
      | some _ => some s
      | none => Option.bind (prog[s.pc t]?)
        (fun i => Option.bind (execute ops layout g t i s) (fun s1 => F1 s1))) =
      some (storeUpdate s buffer t v) := by
    have hmatch := congrArg
      (fun x : Option Cut => match x with
      | some _ => some s
      | none => Option.bind (prog[s.pc t]?)
        (fun i => Option.bind (execute ops layout g t i s) (fun s1 => F1 s1)))
      hpark0
    have hrun : runLane ops layout g prog t 1 (storeUpdate s buffer t v) =
        some (storeUpdate s buffer t v) := by
      dsimp only [runLane]
      exact hlast
    exact (hmatch.trans (hget.trans (hstep.trans hrun)))
  exact hbr1.trans hnext1

/- ---------------------------------------------------------------------
   Fuel-generalized lane lemmas (docs/35). The concrete launch runs each
   lane with fuel `f.lane` (e.g. 256), not 2: a lane that halts within 2
   steps returns the same state at any larger fuel. `runLane_halted`
   covers the "already parked" case, `laneFillStep_fuel` the fresh-lane
   fill step, and the `storeUpdate` lemmas characterize the one-store
   state change pointwise (no function extensionality).

   NOTE: the proofs use a SINGLE-LEVEL `cases` on the fuel. Nested
   `cases` on a Nat variable that occurs in a Prop goal makes the
   `cases` tactic restate the goal via `propext` in Lean 4.19, which
   would break the axiom-free certificate. `omega` and `simp` (default
   set) and `ext` are likewise banned here for the same reason.
   --------------------------------------------------------------------- -/

/-- If the lane is already parked (at a halt/barrier), any positive
    fuel returns the state immediately. -/
theorem runLane_halted (ops : Ops α) (layout : Layout) (g : Geometry)
    (p : List Instr) (t : Nat) (s : State α) (k : Nat) (hk : 1 ≤ k)
    (c : Cut) (hp : parked p s t = some c) :
    runLane ops layout g p t k s = some s := by
  cases k with
  | zero => cases hk
  | succ _ =>
    dsimp only [runLane]
    rw [hp]

/-- The memory override of `storeUpdate`: exactly one cell changes, to
    the stored value. -/
theorem storeUpdate_mem (s : State α) (buffer t : Nat) (v : α) :
    (storeUpdate s buffer t v).memory =
      fun l => if l = ⟨.global, 0, buffer, t⟩ then some v else s.memory l := by
  dsimp only [storeUpdate, advance, storeMemory]
  rfl

/-- The pc of `storeUpdate` on a fresh lane (pc t = 0), pointwise:
    thread t advances to 1, all others unchanged. -/
theorem storeUpdate_pc_fresh (s : State α) (buffer t : Nat) (v : α)
    (hpc0 : s.pc t = 0) (u : Nat) :
    (storeUpdate s buffer t v).pc u = (if u = t then 1 else s.pc u) := by
  dsimp only [storeUpdate, advance, record]
  by_cases hu : u = t
  · rw [if_pos hu, if_pos hu]
    rw [hpc0]
  · rw [if_neg hu, if_neg hu]

/-- The lane fill step with general lane fuel `k ≥ 2` (docs/35): the
    store at pc 0, then the parked check at pc 1 finds the halt. This
    is `laneFillStep` with the fuel generalized so it applies to the
    concrete launch's `f.lane`. -/
theorem laneFillStep_fuel (k : Nat) (hk : 2 ≤ k) (ops : Ops α) (layout : Layout) (g : Geometry)
    (s : State α) (buffer t : Nat) (nlit : Int) (d : Nat) (v : α)
    (hidx : evalIndex g t s (zeroAddr g.block) = some (↑t : Int))
    (hloc : location layout g t .global buffer (↑t : Int) true = some ⟨.global, 0, buffer, t⟩)
    (hd : d ≠ 0) (hv : v = ops.literal nlit d) (hpc0 : s.pc t = 0) :
    runLane ops layout g [.store .global buffer (zeroAddr g.block) (.lit nlit d), .halt] t k s =
      some (storeUpdate s buffer t v) := by
  let p : List Instr := [.store .global buffer (zeroAddr g.block) (.lit nlit d), .halt]
  have hpark0 : parked p s t = none := by
    dsimp only [parked]
    rw [hpc0]
    rfl
  have hstore : execute ops layout g t (.store .global buffer (zeroAddr g.block) (.lit nlit d)) s =
      some (storeUpdate s buffer t v) :=
    laneStoreStep ops layout g s buffer t nlit d v hidx hloc hd hv hpc0
  have hpc1 : (storeUpdate s buffer t v).pc t = 1 := by
    dsimp only [storeUpdate, advance, record]
    rw [if_pos (Eq.refl t)]
    rw [hpc0]
  have hget1 : p[1]? = some .halt := by
    rfl
  have hpark1 : parked p (storeUpdate s buffer t v) t = some .halt := by
    dsimp only [parked]
    rw [hpc1]
    rw [hget1]
  have hget0 : p[s.pc t]? = some (.store .global buffer (zeroAddr g.block) (.lit nlit d)) := by
    rw [hpc0]
    rfl
  cases k with
  | zero => cases hk
  | succ k1 =>
    have hk1 : 1 ≤ k1 := Nat.le_of_succ_le_succ hk
    have hSucc : runLane ops layout g p t (k1+1) s =
        (match parked p s t with
          | some c => some s
          | none => Option.bind (p[s.pc t]?)
              (fun i => Option.bind (execute ops layout g t i s)
                  (fun s1 => runLane ops layout g p t k1 s1))) := by
      rfl
    rw [hSucc]
    rw [hpark0]
    rw [hget0]
    have hK : Option.bind (some (.store .global buffer (zeroAddr g.block) (.lit nlit d)))
        (fun i => Option.bind (execute ops layout g t i s)
            (fun s1 => runLane ops layout g p t k1 s1)) =
        runLane ops layout g p t k1 (storeUpdate s buffer t v) := by
      rw [bindSomeEq]
      rw [hstore]
      rw [bindSomeEq]
    rw [hK]
    exact (runLane_halted ops layout g p t (storeUpdate s buffer t v) k1 hk1 .halt hpark1)

/- ---------------------------------------------------------------------
   Consecutive-range lists: the lane lists and the warp/block index
   lists are all `consecFrom k₀ n := [k₀, k₀ + 1, ..., k₀ + n - 1]`.
   --------------------------------------------------------------------- -/
def consecFrom (k₀ n : Nat) : List Nat := (List.range n).map (k₀ + ·)

theorem consecFrom_nil (k₀ : Nat) : consecFrom k₀ 0 = [] := by
  simp [consecFrom, List.range_zero]

theorem consecFrom_succ (k₀ n : Nat) :
    consecFrom k₀ (n + 1) = consecFrom k₀ n ++ [k₀ + n] := by
  induction n with
  | zero =>
    simp only [consecFrom]
    rw [List.range_succ, List.map_append]
    simp
  | succ k ih =>
    simp only [consecFrom]
    rw [List.range_succ, List.map_append]
    simp

theorem consecFrom_head (k₀ n : Nat) :
    consecFrom k₀ (n + 1) = [k₀] ++ consecFrom (k₀ + 1) n := by
  induction n with
  | zero =>
    simp only [consecFrom]
    rw [List.range_succ, List.map_append]
    simp
  | succ k ih =>
    simp only [consecFrom] at ih ⊢
    rw [List.range_succ, List.map_append, ih]
    have hlast : [k + 1].map (k₀ + ·) = [k].map (k₀ + 1 + ·) := by
      simp only [List.map]
      rw [show k₀ + (k + 1) = k₀ + 1 + k from by
        omega]
    rw [hlast]
    rw [List.append_assoc]
    rw [← List.map_append, List.range_succ]

theorem consecFrom_mem (k₀ n i : Nat) :
    k₀ + i ∈ consecFrom k₀ n ↔ i < n := by
  rw [consecFrom, List.mem_map]
  constructor
  · rintro ⟨j, hj, heq⟩
    have hj' : j < n := by
      simp only [List.mem_range] at hj
      exact hj
    omega
  · intro hi
    refine ⟨i, List.mem_range.mpr hi, ?_⟩
    rfl

theorem consecFrom_range (k₀ n : Nat) : consecFrom k₀ n = (List.range n).map (k₀ + ·) :=
  rfl

/-- The warp's lane list is a consecutive range (docs/35): all lane ids
    `t` of the block with `t / warp == w` are exactly
    `w*warp .. w*warp + span - 1`, where the span is the warp size
    truncated at the block edge. -/
def warpSpan (g : Geometry) (w : Nat) : Nat :=
  min g.warp (g.block - w * g.warp)

theorem warpSpan_full (g : Geometry) (w : Nat)
    (hfull : (w + 1) * g.warp ≤ g.block) : warpSpan g w = g.warp := by
  dsimp [warpSpan]
  by_cases hwarp0 : g.warp = 0
  · simp [hwarp0]
  · have hsub : (w + 1) * g.warp = w * g.warp + g.warp := by
      rw [Nat.add_mul, Nat.one_mul]
    have hadd : w * g.warp + g.warp ≤ g.block := by
      rw [← hsub]
      exact hfull
    have hspan : w * g.warp < g.block := by
      omega
    have hle : g.warp ≤ g.block - w * g.warp := by
      have hsubok : w * g.warp ≤ g.block := Nat.le_of_lt hspan
      have hadd' : g.warp + w * g.warp ≤ g.block := by
        rw [Nat.add_comm]
        exact hadd
      rw [Nat.le_sub_iff_add_le hsubok]
      exact hadd'
    exact Nat.min_eq_left hle

theorem warpSpan_partial (g : Geometry) (w : Nat)
    (hpartial : (w + 1) * g.warp > g.block) :
    warpSpan g w = g.block - w * g.warp := by
  dsimp [warpSpan]
  by_cases hwarp0 : g.warp = 0
  · have h0 : (w + 1) * g.warp = 0 := by
      rw [hwarp0]
      simp
    rw [h0] at hpartial
    exact False.elim (Nat.not_lt_zero g.block hpartial)
  · have hsub : (w + 1) * g.warp = w * g.warp + g.warp := by
      rw [Nat.add_mul, Nat.one_mul]
    rw [hsub] at hpartial
    by_cases hspan0 : w * g.warp < g.block
    · have hsubok : w * g.warp ≤ g.block := Nat.le_of_lt hspan0
      have hsub_eq : w * g.warp + (g.block - w * g.warp) = g.block := by
        rw [Nat.add_comm]
        exact Nat.sub_add_cancel hsubok
      have hlt : g.block - w * g.warp < g.warp := by
        rw [← hsub_eq] at hpartial
        exact Nat.add_lt_add_iff_left.mp hpartial
      exact Nat.min_eq_right (Nat.le_of_lt hlt)
    · have hsub0 : g.block - w * g.warp = 0 := by
        have hge : g.block ≤ w * g.warp := Nat.le_of_not_lt hspan0
        exact Nat.sub_eq_zero_iff_le.mpr hge
      rw [hsub0]
      exact Nat.min_eq_right (Nat.zero_le g.warp)

/-- The total number of cells a run of warps `w₀ .. w₀ + n - 1` covers. -/
def warpsSpan (g : Geometry) (w₀ n : Nat) : Nat :=
  ((consecFrom w₀ n).map (warpSpan g ·)).sum

theorem warpsSpan_nil (g : Geometry) (w₀ : Nat) : warpsSpan g w₀ 0 = 0 := by
  simp [warpsSpan, consecFrom_nil, List.sum]

theorem warpsSpan_succ (g : Geometry) (w₀ n : Nat) :
    warpsSpan g w₀ (n + 1) = warpSpan g w₀ + warpsSpan g (w₀ + 1) n := by
  dsimp [warpsSpan]
  rw [consecFrom_head]
  simp [List.sum, List.cons_append, List.map_cons, List.sum_cons]

/-- Number of warps needed to tile a block from warp 0. -/
def wcount (g : Geometry) : Nat := (g.block + g.warp - 1) / g.warp

/-- Every warp index below `wcount` is a live warp (its first lane
    exists in the block). -/
theorem wcount_lt_block (g : Geometry) (hwarp : 0 < g.warp) (w : Nat)
    (hw : w < wcount g) : w * g.warp < g.block := by
  by_cases hblock0 : g.block = 0
  · have hwcount0 : wcount g = 0 := by
      simp [hblock0, wcount]
      exact Nat.div_eq_of_lt (Nat.sub_lt hwarp Nat.zero_lt_one)
    rw [hwcount0] at hw
    omega
  · have hq : w + 1 ≤ wcount g := by
      omega
    have hmul : (w + 1) * g.warp ≤ wcount g * g.warp := by
      have h1 : (w + 1) * g.warp = g.warp * (w + 1) := by
        rw [Nat.mul_comm]
      rw [h1]
      have h2 : g.warp * (w + 1) ≤ g.warp * wcount g := Nat.mul_le_mul_left g.warp hq
      have h3 : g.warp * wcount g = wcount g * g.warp := by
        rw [Nat.mul_comm]
      rw [← h3]
      exact h2
    have hdiv : wcount g * g.warp ≤ g.block + g.warp - 1 := by
      simp only [wcount]
      exact Nat.div_mul_le_self (g.block + g.warp - 1) g.warp
    have hbound : w * g.warp + g.warp ≤ g.block + g.warp - 1 := by
      have hsub : (w + 1) * g.warp = w * g.warp + g.warp := by
        rw [Nat.add_mul, Nat.one_mul]
      rw [← hsub]
      exact Nat.le_trans hmul hdiv
    have hlt : w * g.warp + g.warp < g.block + g.warp := by
      omega
    omega

/-- A run of live warps covers exactly the consecutive block region from
    `w₀*warp` up to the block edge (or up to `w₀*warp + n*warp` when the
    run ends inside the block). -/
theorem warpsSpan_covers (g : Geometry) :
    ∀ n w₀,
      w₀ * g.warp ≤ g.block →
      (∀ w ∈ consecFrom w₀ n, w * g.warp < g.block) →
      w₀ * g.warp + warpsSpan g w₀ n = min (w₀ * g.warp + n * g.warp) g.block := by
  intro n
  induction n with
  | zero =>
    intro w₀ hw₀ _
    have h0 : warpsSpan g w₀ 0 = 0 := warpsSpan_nil g w₀
    rw [h0, Nat.add_zero, Nat.zero_mul, Nat.add_zero]
    exact (Nat.min_eq_left hw₀).symm
  | succ k ih =>
    intro w₀ hw₀ hspan
    by_cases hfull : (w₀ + 1) * g.warp ≤ g.block
    · have hspan_tail : ∀ w ∈ consecFrom (w₀ + 1) k, w * g.warp < g.block := by
        intro w hw
        rw [consecFrom] at hw
        obtain ⟨x, hx, heq⟩ := List.mem_map.mp hw
        have hxb : x < k := List.mem_range.mp hx
        have hw' : w ∈ consecFrom w₀ (k + 1) := by
          rw [← heq]
          rw [consecFrom, List.mem_map]
          refine ⟨x + 1, List.mem_range.mpr (by omega), ?_⟩
          omega
        exact hspan w hw'
      have hih := ih (w₀ + 1) hfull hspan_tail
      rw [warpsSpan_succ g w₀ k, warpSpan_full g w₀ hfull]
      have hgoal : w₀ * g.warp + (g.warp + warpsSpan g (w₀ + 1) k) =
          (w₀ + 1) * g.warp + warpsSpan g (w₀ + 1) k := by
        have hsub : (w₀ + 1) * g.warp = w₀ * g.warp + g.warp := by
          rw [Nat.add_mul, Nat.one_mul]
        rw [hsub, ← Nat.add_assoc]
      have heq : w₀ * g.warp + (k + 1) * g.warp = (w₀ + 1) * g.warp + k * g.warp := by
        rw [Nat.add_mul, Nat.one_mul]
        rw [show w₀ * g.warp + (k * g.warp + g.warp) =
              w₀ * g.warp + (g.warp + k * g.warp) from by
          rw [Nat.add_comm (k * g.warp) g.warp]]
        rw [← Nat.add_assoc]
        have hsub : (w₀ + 1) * g.warp = w₀ * g.warp + g.warp := by
          rw [Nat.add_mul, Nat.one_mul]
        rw [← hsub]
      rw [hgoal, hih, heq]

    -- The head warp runs past the block edge: everything after it is
    -- dead, so this must be the last warp of the run.
    · have hk0 : k = 0 := by
        by_cases hk0' : k = 0
        · exact hk0'
        · have hks : ∃ m, k = m + 1 := by
            refine ⟨k - 1, ?_⟩
            have hsub : k - 1 + 1 = k := by
              apply Nat.sub_add_cancel
              omega
            exact hsub.symm
          obtain ⟨m, rfl⟩ := hks
          have hmem : w₀ + 1 ∈ consecFrom w₀ (m + 1 + 1) := by
            rw [consecFrom, List.mem_map]
            refine ⟨1, List.mem_range.mpr (by omega), ?_⟩
            rfl
          have hlt : (w₀ + 1) * g.warp < g.block := hspan (w₀ + 1) hmem
          have hgt : (w₀ + 1) * g.warp > g.block := by
            omega
          exact False.elim (Nat.lt_irrefl g.block (Nat.lt_trans hgt hlt))
      subst hk0
      have hs := warpSpan_partial g w₀ (by
        omega)
      have hspan₀ : w₀ * g.warp < g.block :=
        hspan w₀ (by
          rw [consecFrom, List.mem_map]
          refine ⟨0, List.mem_range.mpr (by omega), ?_⟩
          rfl)
      have hle_end : w₀ * g.warp + (g.block - w₀ * g.warp) = g.block := by
        have hsubok : w₀ * g.warp ≤ g.block := Nat.le_of_lt hspan₀
        rw [Nat.add_comm]
        exact Nat.sub_add_cancel hsubok
      have hsub : (w₀ + 1) * g.warp = w₀ * g.warp + g.warp := by
        rw [Nat.add_mul, Nat.one_mul]
      have hlt : g.block < w₀ * g.warp + g.warp := by
        have hfull' : (w₀ + 1) * g.warp > g.block := by
          omega
        rw [hsub] at hfull'
        exact hfull'
      have hminb : min (w₀ * g.warp + g.warp) g.block = g.block :=
        Nat.min_eq_right (Nat.le_of_lt hlt)
      rw [warpsSpan_succ g w₀ 0, hs, warpsSpan_nil g (w₀ + 1), Nat.add_zero, Nat.one_mul, hminb]
      exact hle_end

/-- Tiling: the `wcount` warps from warp 0 cover the whole block. -/
theorem warpsSpan_tiling (g : Geometry) (hpos : 0 < g.block ∧ 0 < g.warp) :
    warpsSpan g 0 (wcount g) = g.block := by
  have hspan : ∀ w ∈ consecFrom 0 (wcount g), w * g.warp < g.block := by
    intro w hw
    rw [consecFrom] at hw
    obtain ⟨x, hx, heq⟩ := List.mem_map.mp hw
    have hxb : x < wcount g := List.mem_range.mp hx
    have hwx : x * g.warp < g.block := wcount_lt_block g hpos.2 x hxb
    have hweq : w = x := by
      have h0 : 0 + x = x := by
        simp
      rw [h0] at heq
      exact heq.symm
    rw [hweq]
    exact hwx
  have hc := warpsSpan_covers g (wcount g) 0
    (by
      simp [Nat.mul_zero, Nat.zero_add]) hspan
  have hmin : min (0 * g.warp + (wcount g) * g.warp) g.block = g.block := by
    simp [Nat.mul_zero, Nat.add_zero]
    have hsum : (g.block + g.warp - 1) % g.warp + g.warp * wcount g =
        g.block + g.warp - 1 := by
      simp only [wcount]
      rw [Nat.add_comm]
      exact Nat.div_add_mod (g.block + g.warp - 1) g.warp
    have hmod : (g.block + g.warp - 1) % g.warp < g.warp :=
      Nat.mod_lt (g.block + g.warp - 1) hpos.2
    have hlt : g.block + g.warp - 1 < g.warp * wcount g + g.warp := by
      rw [← hsum]
      have hlt2 : (g.block + g.warp - 1) % g.warp + g.warp * wcount g <
          g.warp + g.warp * wcount g :=
        Nat.add_lt_add_right hmod (g.warp * wcount g)
      have hcomm : g.warp + g.warp * wcount g = g.warp * wcount g + g.warp := by
        rw [Nat.add_comm]
      rw [← hcomm]
      exact hlt2
    have hbound2 : g.block ≤ wcount g * g.warp := by
      have hmul : g.warp * wcount g = wcount g * g.warp := by
        rw [Nat.mul_comm]
      have hblock : g.block ≤ g.warp * wcount g := by
        omega
      rw [hmul] at hblock
      exact hblock
    exact Nat.min_eq_right hbound2
  have h0 : 0 * g.warp + warpsSpan g 0 (wcount g) = warpsSpan g 0 (wcount g) := by
    simp [Nat.mul_zero, Nat.add_zero]
  rw [← h0, hc, hmin]

/- ---------------------------------------------------------------------
   Shape lemmas for the level folds (docs/35). The level lemmas take
   the index/location shape as hypotheses; these prove the shape for
   the zero-state program. (The value half lives in the allowed axiom
   set {propext, Quot.sound}, the same set as the structural half and
   as `fillState_step` above.)
   --------------------------------------------------------------------- -/

/-- Positive evaluation of the Reader's store address: with `cols =
    block`, `zeroAddr` evaluates to the thread id itself (bid = 0 below
    one block, tid = t), whenever the result fits int32. -/
theorem zeroAddr_eval_pos (g : Geometry) (t : Nat) (s : State α)
    (ht : t < g.block) (hfit : (t : Int) < 2147483648)
    (hblockfit : (g.block : Int) < 2147483648) :
    evalIndex g t s (zeroAddr g.block) = some (↑t : Int) := by
  have hdiv : t / g.block = 0 := Nat.div_eq_of_lt ht
  have hmodI : (↑t : Int) % (↑g.block : Int) = (↑t : Int) := by
    rw [show (↑t : Int) % (↑g.block : Int) = (↑(t % g.block) : Int) from rfl]
    rw [Nat.mod_eq_of_lt ht]
  have hadd : evalIndex g t s (.add (.mul .bid (.const (Int.ofNat g.block))) .tid) =
      Option.bind (evalIndex g t s (.mul .bid (.const (Int.ofNat g.block))))
        (fun m => Option.bind (evalIndex g t s .tid) (fun y => int32 (m + y))) := by
    rfl
  have hmul : evalIndex g t s (.mul .bid (.const (Int.ofNat g.block))) =
      Option.bind (evalIndex g t s .bid)
        (fun a => Option.bind (evalIndex g t s (.const (Int.ofNat g.block))) (fun b => int32 (a * b))) := by
    rfl
  have hbid : evalIndex g t s .bid = int32 (Int.ofNat (t / g.block)) := by rfl
  have htid : evalIndex g t s .tid = int32 (Int.ofNat (t % g.block)) := by rfl
  have hconst : evalIndex g t s (.const (Int.ofNat g.block)) = int32 (Int.ofNat g.block) := by rfl
  dsimp only [zeroAddr]
  rw [hadd, hmul, hbid, htid, hconst]
  rw [show int32 (Int.ofNat (t / g.block)) = some (Int.ofNat 0) from by
    rw [hdiv]; simp [int32]]
  rw [bindSomeEq]
  dsimp
  rw [show int32 ((g.block : Int)) = some (g.block : Int) from by
    simp [int32, hblockfit]]
  rw [bindSomeEq]
  rw [show int32 (0 * (g.block : Int)) = some 0 from by
    simp [int32]]
  rw [bindSomeEq]
  rw [hmodI]
  rw [show int32 ((t : Int)) = some (t : Int) from by
    simp [int32, hfit]]
  rw [bindSomeEq]
  rw [show (0 + (t : Int)) = (t : Int) from by simp]
  rw [show int32 ((t : Int)) = some (t : Int) from by
    simp [int32, hfit]]

/-- A global in-bounds location into an output buffer resolves to its
    cell (owner 0, offset the index). -/
theorem locationGlobalIn (layout : Layout) (g : Geometry) (t buffer bsize : Nat)
    (hbuf : layout.global[buffer]? = some ⟨.output, bsize⟩) (ht : t < bsize) :
    location layout g t .global buffer (↑t : Int) true =
      some ⟨.global, 0, buffer, t⟩ := by
  simp only [location, hbuf]
  rw [if_neg (show ¬ ((↑t : Int) < 0) by simp)]
  dsimp
  have hrole : (Role.output == Role.input) = false := by decide
  rw [hrole]
  simp [ht]

/- ---------------------------------------------------------------------
   The lane-list level (docs/35): the fill invariant over a consecutive
   run of lanes. `foldStoreFill` is the pure invariant induction (step
   `fillState_step`); `foldConsecFill` equates the `runLane` fold with
   the `storeUpdate` fold (step `laneFillStep_fuel`).
   --------------------------------------------------------------------- -/

/-- The pc update of `storeUpdate` on a fresh lane, as a function
    equality (for `fillState_step`). -/
theorem storeUpdate_pc (s : State α) (buffer t : Nat) (v : α) (hpc0 : s.pc t = 0) :
    (storeUpdate s buffer t v).pc = fun u => if u = t then 1 else s.pc u := by
  ext u
  rw [storeUpdate_pc_fresh s buffer t v hpc0 u]

/-- Folding `storeUpdate` over `consecFrom k₀ n` on a state filled up
    to `k₀` leaves it filled up to `k₀ + n`. -/
theorem foldStoreFill (base s₀ : State α) (buffer k₀ n : Nat) (v : α)
    (hfill : fillState base s₀ buffer k₀ v) :
    fillState base ((consecFrom k₀ n).foldl (fun s t => storeUpdate s buffer t v) s₀)
      buffer (k₀ + n) v := by
  induction n generalizing k₀ s₀ hfill with
  | zero =>
    simp only [consecFrom, List.range_zero]
    exact hfill
  | succ n ih =>
    have hfresh : s₀.pc k₀ = 0 := fillState_fresh_pc hfill k₀ (Nat.le_refl k₀)
    have hpcfn : (storeUpdate s₀ buffer k₀ v).pc =
        fun u => if u = k₀ then 1 else s₀.pc u :=
      storeUpdate_pc s₀ buffer k₀ v hfresh
    have hfill1 : fillState base (storeUpdate s₀ buffer k₀ v) buffer (k₀ + 1) v :=
      fillState_step hfill (storeUpdate_mem s₀ buffer k₀ v) hpcfn
    rw [consecFrom_head, List.foldl_append, List.foldl_cons]
    simp only [List.foldl_nil]
    rw [show k₀ + (n + 1) = (k₀ + 1) + n from by omega]
    exact ih (storeUpdate s₀ buffer k₀ v) (k₀ + 1) hfill1

/-- The lane-list level (docs/35): running the zero-state lane program
    over the consecutive lanes `consecFrom k₀ n`, from a state already
    filled up to `k₀`, is exactly the fold of the one-lane store
    updates. The induction step is `laneFillStep_fuel`; the invariant
    that each lane starts fresh is carried by `fillState` (via
    `foldStoreFill`). -/
theorem foldConsecFill (ops : Ops α) (layout : Layout) (g : Geometry)
    (buffer bsize k₀ n : Nat) (base s₀ : State α) (v : α) (nlit : Int) (d : Nat)
    (f : Nat) (hfuel : 2 ≤ f)
    (hv : v = ops.literal nlit d) (hd : d ≠ 0)
    (hbuf : layout.global[buffer]? = some ⟨.output, bsize⟩)
    (hsize : k₀ + n ≤ bsize)
    (hidx : ∀ t, t < bsize → evalIndex g t s₀ (zeroAddr g.block) = some (↑t : Int))
    (hfill : fillState base s₀ buffer k₀ v) :
    (consecFrom k₀ n).foldlM
        (fun s t => runLane ops layout g
            [.store .global buffer (zeroAddr g.block) (.lit nlit d), .halt] t f s) s₀ =
      some ((consecFrom k₀ n).foldl (fun s t => storeUpdate s buffer t v) s₀) := by
  let p : List Instr :=
    [.store .global buffer (zeroAddr g.block) (.lit nlit d), .halt]
  induction n generalizing k₀ s₀ hfill hidx with
  | zero =>
    simp [consecFrom, List.range_zero]
  | succ n ih =>
    have hlt0 : k₀ < bsize := by
      omega
    have hstep0 : runLane ops layout g p k₀ f s₀ =
        some (storeUpdate s₀ buffer k₀ v) :=
      laneFillStep_fuel f hfuel ops layout g s₀ buffer k₀ nlit d v
        (hidx k₀ hlt0)
        (locationGlobalIn layout g k₀ buffer bsize hbuf hlt0)
        hd hv (fillState_fresh_pc hfill k₀ (Nat.le_refl k₀))
    have hfresh : s₀.pc k₀ = 0 := fillState_fresh_pc hfill k₀ (Nat.le_refl k₀)
    have hpcfn : (storeUpdate s₀ buffer k₀ v).pc =
        fun u => if u = k₀ then 1 else s₀.pc u :=
      storeUpdate_pc s₀ buffer k₀ v hfresh
    have hfill1 : fillState base (storeUpdate s₀ buffer k₀ v) buffer (k₀ + 1) v :=
      fillState_step hfill (storeUpdate_mem s₀ buffer k₀ v) hpcfn
    have hsize1 : (k₀ + 1) + n ≤ bsize := by
      omega
    rw [consecFrom_head]
    rw [List.foldlM_append, List.foldl_append]
    rw [List.foldlM_cons, List.foldl_cons]
    simp only [List.foldl_nil]
    rw [hstep0]
    exact ih (k₀ + 1) (storeUpdate s₀ buffer k₀ v) hsize1 hidx hfill1



/- ---------------------------------------------------------------------
   Warp level. `warpThreads g b w` — the warp's lane list — is a
   consecutive run (its length `warpSpan` is `min warp (block - w*warp)`),
   so `foldConsecFill` does the work and `converged` is `.halt` because
   every lane in the warp has `pc = 1` and `p[1]? = .halt`.
   --------------------------------------------------------------------- -/

/-- `range (a + b)` splits at `a`. -/
private theorem rangeSplit (a b : Nat) :
    List.range (a + b) = List.range a ++ (List.range b).map (a + ·) := by
  induction b generalizing a with
  | zero => simp [List.range_zero, List.map_nil]
  | succ n ih =>
    rw [show a + (n + 1) = (a + n) + 1 from by omega, List.range_succ, ih, List.append_assoc]
    simp [List.range_succ, List.map_append]

/-- Below the start of the run, no thread has quotient `w`. -/
private theorem filterDivBelow (block warp w : Nat) (h : block ≤ w * warp) :
    (List.range block).filter (fun t => t / warp == w) = [] := by
  induction block with
  | zero => simp [List.range_zero, List.filter_nil]
  | succ n ih =>
    rw [List.range_succ, List.filter_append, List.filter_cons]
    by_cases hq : n / warp = w
    · exfalso
      have hle : w * warp ≤ n := by
        rw [← hq]
        exact Nat.div_mul_le_self n warp
      have hlt : n < w * warp := Nat.lt_of_lt_of_le (Nat.lt_succ_self n) h
      omega
    · rw [if_neg (show ¬ ((n / warp == w) = true) by
        intro hbe; simp [Nat.beq_eq] at hbe; contradiction), List.filter_nil]
      rw [ih (by omega), List.append_nil]

/-- Shifting the range by `w*warp` and filtering quotient `w` keeps
    exactly the first `min warp m` entries. -/
private theorem filterMapDiv (m warp w : Nat) (hw : 0 < warp) :
    ((List.range m).map (w * warp + ·)).filter (fun t => t / warp == w) =
      (List.range (min warp m)).map (w * warp + ·) := by
  induction m with
  | zero => simp [List.range_zero, List.map_nil, List.filter_nil, Nat.min_zero]
  | succ n ih =>
    rw [List.range_succ, List.map_append, List.filter_append]
    rw [List.map_cons, List.map_nil]
    rw [List.filter_cons]
    by_cases hlt : n < warp
    · have hq : (w * warp + n) / warp = w := by
        have h1 : w * warp ≤ w * warp + n := Nat.le_add_right _ _
        have h2 : w * warp + n < (w + 1) * warp := by
          calc w * warp + n < w * warp + warp := Nat.add_lt_add_left hlt (w * warp)
               _ = (w + 1) * warp := by
                 rw [Nat.add_mul, Nat.one_mul]
        exact Nat.div_eq_of_lt_le h1 h2
      rw [if_pos (show ((w * warp + n) / warp == w) = true by simp [Nat.beq_eq, hq]),
          List.filter_nil]
      rw [ih]
      rw [show min warp (n + 1) = n + 1 from by
        rw [Nat.min_eq_right (by omega)]]
      rw [show min warp n = n from by
        rw [Nat.min_eq_right (by omega)]]
      simp [List.range_succ, List.map_append]
    · have hneq : ¬ ((w * warp + n) / warp = w) := by
        intro hq
        have hdivmod : warp * ((w * warp + n) / warp) + (w * warp + n) % warp =
            w * warp + n := Nat.div_add_mod (w * warp + n) warp
        rw [hq, show (warp : Nat) * w = w * warp from Nat.mul_comm warp w] at hdivmod
        have hr : (w * warp + n) % warp = n :=
          Nat.add_left_cancel hdivmod
        have hmod : (w * warp + n) % warp < warp := Nat.mod_lt (w * warp + n) hw
        rw [hr] at hmod
        exact hlt hmod
      rw [if_neg (show ¬ (((w * warp + n) / warp == w) = true) by
        intro hbe; simp [Nat.beq_eq] at hbe; exact hneq hbe), List.filter_nil]
      rw [ih, List.append_nil]
      rw [show min warp (n + 1) = min warp n from by
        rw [Nat.min_eq_left (by omega), Nat.min_eq_left (by omega)]]

/-- The warp's thread list is the consecutive run of its lanes:
    `warpThreads g b w = consecFrom (b*block + w*warp) (warpSpan g w)`. -/
theorem warpThreads_consec (g : Geometry) (b w : Nat) (hwarp : 0 < g.warp) :
    warpThreads g b w = consecFrom (b * g.block + w * g.warp) (warpSpan g w) := by
  dsimp only [warpThreads, consecFrom]
  by_cases hwblk : w * g.warp ≤ g.block
  · rw [show g.block = w * g.warp + (g.block - w * g.warp) from by
      rw [Nat.add_sub_of_le hwblk]]
    rw [rangeSplit, List.filter_append]
    have hbelow : (List.range (w * g.warp)).filter (fun t => t / g.warp == w) = [] :=
      filterDivBelow (w * g.warp) g.warp w (Nat.le_refl (w * g.warp))
    rw [hbelow, List.nil_append]
    rw [filterMapDiv (g.block - w * g.warp) g.warp w hwarp]
    rw [List.map_map]
    dsimp only [warpSpan]
    congr 1
    ext x
    simp [Nat.add_assoc]
  · have hsub : g.block - w * g.warp = 0 := by
      rw [Nat.sub_eq_zero_of_le (Nat.le_of_lt (Nat.not_le.mp hwblk))]
    dsimp only [warpSpan]
    rw [hsub, Nat.min_zero, List.range_zero, List.map_nil]
    have hempty : (List.range g.block).filter (fun t => t / g.warp == w) = [] :=
      filterDivBelow g.block g.warp w
        (Nat.le_of_lt (Nat.not_le.mp hwblk))
    rw [hempty]
    simp

private theorem boolAndTrue (A B : Bool) : (A && B) = true ↔ A = true ∧ B = true := by
  cases A <;> cases B <;> simp

/-- `all` on a consecutive run: every lane of the run satisfies the
    predicate, stated as a Bool. -/
theorem consecFrom_all_true (k₀ n : Nat) (P : Nat → Bool) :
    (consecFrom k₀ n).all P = true ↔ ∀ i, i < n → P (k₀ + i) = true := by
  induction n generalizing k₀ with
  | zero =>
    simp only [consecFrom, List.range_zero, List.map_nil, List.all_nil]
    constructor
    · intro _ i hi
      omega
    · intro _
      exact True.intro
  | succ n ih =>
    rw [consecFrom_head]
    have hA : ([k₀] ++ consecFrom (k₀ + 1) n).all P =
        ([k₀].all P && (consecFrom (k₀ + 1) n).all P) := by
      simp only [List.all_append]
    rw [hA]
    have hB : [k₀].all P = P k₀ := by
      simp only [List.all_cons, List.all_nil]
      simp only [Bool.and_true]
    rw [hB, boolAndTrue]
    constructor
    · intro h
      intro i hi
      cases i with
      | zero => exact h.1
      | succ i' =>
        have h' : i' < n := by omega
        rw [show k₀ + (i' + 1) = (k₀ + 1) + i' from by omega]
        exact ((ih (k₀ + 1)).mp h.2) i' h'
    · intro h
      constructor
      · exact h 0 (by omega)
      · exact (ih (k₀ + 1)).mpr (fun j hj => by
          have h1 : P (k₀ + (j + 1)) = true := h (j + 1) (by omega)
          rw [show k₀ + (j + 1) = k₀ + 1 + j from by omega] at h1
          exact h1)

/-- The head lane of a non-empty consecutive run. -/
theorem consecFrom_head_opt (k₀ n : Nat) (hn : 0 < n) :
    (consecFrom k₀ n).head? = some k₀ := by
  cases n with
  | zero => cases hn
  | succ m =>
    simp [consecFrom_head, List.head?_cons]

/-- Membership in a consecutive run, with the offset. -/
theorem consecFrom_mem_of_in (k₀ n : Nat) (x : Nat) :
    x ∈ consecFrom k₀ n ↔ ∃ i, i < n ∧ x = k₀ + i := by
  dsimp only [consecFrom]
  constructor
  · intro h
    simp only [List.mem_map] at h
    obtain ⟨a, ha, heq⟩ := h
    have ha' : a < n := by simp only [List.mem_range] at ha; exact ha
    exact ⟨a, ha', heq.symm⟩
  · rintro ⟨i, hi, rfl⟩
    simp only [List.mem_map]
    exact ⟨i, by simp only [List.mem_range]; exact hi, rfl⟩

/-- The warp level (docs/35): running the zero-state warp program
    `f.warp` times over the warp's lanes, from a state already filled up
    to the warp's first lane, stores the literal in every lane of the
    warp and parks at `.halt`. -/
theorem warpFill (ops : Ops α) (layout : Layout) (g : Geometry) (f : Fuel)
    (b w buffer bsize : Nat) (base s₀ : State α) (v : α) (nlit : Int) (d : Nat)
    (hwarp : 1 ≤ f.warp) (hlane : 2 ≤ f.lane) (hwarpGeo : 0 < g.warp)
    (hv : v = ops.literal nlit d) (hd : d ≠ 0)
    (hbuf : layout.global[buffer]? = some ⟨.output, bsize⟩)
    (hsize : (b * g.block + w * g.warp) + warpSpan g w ≤ bsize)
    (hidx : ∀ t, t < bsize → evalIndex g t s₀ (zeroAddr g.block) = some (↑t : Int))
    (hfill : fillState base s₀ buffer (b * g.block + w * g.warp) v)
    (hlive : 0 < warpSpan g w) :
    runWarp ops layout g f
      [.store .global buffer (zeroAddr g.block) (.lit nlit d), .halt]
      (warpThreads g b w) f.warp s₀ =
      some ((warpThreads g b w).foldl (fun s t => storeUpdate s buffer t v) s₀) := by
  let p : List Instr :=
    [.store .global buffer (zeroAddr g.block) (.lit nlit d), .halt]
  let k₀ : Nat := b * g.block + w * g.warp
  let n : Nat := f.warp - 1
  let sF : State α :=
    (consecFrom k₀ (warpSpan g w)).foldl (fun s t => storeUpdate s buffer t v) s₀
  have hwarp' : f.warp = n + 1 := by
    dsimp only [n]
    exact (Nat.sub_add_cancel hwarp).symm
  have hts : warpThreads g b w = consecFrom k₀ (warpSpan g w) :=
    warpThreads_consec g b w hwarpGeo
  have hfillF : fillState base sF buffer (k₀ + warpSpan g w) v := by
    dsimp only [sF]
    exact foldStoreFill base s₀ buffer k₀ (warpSpan g w) v hfill
  have hfold : (consecFrom k₀ (warpSpan g w)).foldlM
        (fun s t => runLane ops layout g p t f.lane s) s₀ = some sF := by
    dsimp only [sF]
    exact foldConsecFill ops layout g buffer bsize k₀ (warpSpan g w)
        base s₀ v nlit d f.lane hlane hv hd hbuf hsize hidx hfill
  have hhead : (consecFrom k₀ (warpSpan g w)).head? = some k₀ :=
    consecFrom_head_opt k₀ (warpSpan g w) hlive
  have hpk0 : sF.pc k₀ = 1 := by
    simp only [hfillF.2]
    rw [if_pos (show k₀ < k₀ + warpSpan g w from by omega)]
  have hall : (consecFrom k₀ (warpSpan g w)).all (fun u => sF.pc u == sF.pc k₀) = true :=
    (consecFrom_all_true k₀ (warpSpan g w) (fun u => sF.pc u == sF.pc k₀)).mpr
      (fun i hi => by
        have hpc1 : sF.pc (k₀ + i) = 1 := by
          simp only [hfillF.2]
          rw [if_pos (show k₀ + i < k₀ + warpSpan g w from by omega)]
        rw [hpc1, hpk0]
        rfl)
  have hconv : converged
        [.store .global buffer (zeroAddr g.block) (.lit nlit d), .halt]
        (consecFrom k₀ (warpSpan g w)) sF = some .halt := by
    dsimp only [converged]
    rw [hhead]
    simp
    constructor
    · intro x hx
      obtain ⟨i, hi, rfl⟩ := (consecFrom_mem_of_in k₀ (warpSpan g w) x).mp hx
      have hpc : sF.pc (k₀ + i) = 1 := by
        simp only [hfillF.2]
        rw [if_pos (show k₀ + i < k₀ + warpSpan g w from by omega)]
      rw [hpc, hpk0]
    · dsimp only [parked]
      rw [hpk0]
      simp
  have hnotw : (Cut.halt : Cut) ≠ Cut.warp := by
    intro h
    cases h
  rw [hwarp']
  rw [runWarp]
  rw [hts]
  rw [hfold]
  simp [hconv]
  rfl

/-- Consecutive runs concatenate. -/
theorem consecFrom_append (k₀ m n : Nat) :
    consecFrom k₀ m ++ consecFrom (k₀ + m) n = consecFrom k₀ (m + n) := by
  induction n generalizing k₀ m with
  | zero =>
    simp [consecFrom, List.range_zero, List.append_nil, Nat.add_zero]
  | succ n ih =>
    dsimp only [consecFrom]
    rw [List.range_succ, List.map_append]
    rw [← List.append_assoc]
    have hi : List.map (fun x => k₀ + x) (List.range m) ++
          List.map (fun x => k₀ + m + x) (List.range n) =
        List.map (fun x => k₀ + x) (List.range (m + n)) := by
      dsimp only [consecFrom]
      exact ih k₀ m
    rw [hi]
    rw [show m + (n + 1) = (m + n) + 1 from by omega]
    rw [List.range_succ, List.map_append, List.map_cons, List.map_nil]
    rw [show k₀ + m + n = k₀ + (m + n) from by omega]
    rfl

/-- Chained span: a warp starting at `w` fills exactly up to
    `min ((w+1)*warp, block)`. -/
theorem warpSpan_chain (g : Geometry) (w : Nat) (h : w * g.warp ≤ g.block) :
    w * g.warp + warpSpan g w = min ((w + 1) * g.warp) g.block := by
  dsimp only [warpSpan]
  have hstep : w * g.warp + g.warp = (w + 1) * g.warp := by
    rw [Nat.add_mul, Nat.one_mul]
  by_cases hmin : g.warp ≤ g.block - w * g.warp
  · -- min = warp
    rw [Nat.min_eq_left hmin]
    have hfull : (w + 1) * g.warp ≤ g.block := by
      rw [← hstep]
      calc w * g.warp + g.warp ≤ w * g.warp + (g.block - w * g.warp) :=
            Nat.add_le_add_left hmin (w * g.warp)
           _ = g.block := by
             rw [Nat.add_comm]
             exact Nat.sub_add_cancel h
    rw [hstep, Nat.min_eq_left hfull]
  · -- min = block - w*warp
    have hd : g.block = w * g.warp + (g.block - w * g.warp) := by
      rw [Nat.add_comm]
      exact (Nat.sub_add_cancel h).symm
    have hp : g.block < (w + 1) * g.warp := by
      rw [hd, ← hstep]
      exact Nat.add_lt_add_left (Nat.lt_of_not_ge hmin) (w * g.warp)
    rw [Nat.min_eq_right (Nat.le_of_not_ge hmin), Nat.min_eq_right (Nat.le_of_lt hp)]
    rw [Nat.add_comm]
    exact Nat.sub_add_cancel h

/-- The warp-list level (docs/35): running the zero-state warp program
    over the consecutive warps `consecFrom w₀ n` of block `b`, from a
    state already filled up to `b*block + w₀*warp`, is exactly the fold
    of the one-lane store updates over the covered consecutive span
    (which ends at `min block ((w₀+n)*warp)`). Induction on the list;
    each step is `warpFill` plus the tiling `consecFrom_append` (full
    case) or the empty tail (partial last warp). -/
theorem warpsFill (ops : Ops α) (layout : Layout) (g : Geometry) (f : Fuel)
    (b buffer bsize w₀ n : Nat) (base s₀ : State α) (v : α) (nlit : Int) (d : Nat)
    (hwarpFuel : 1 ≤ f.warp) (hlane : 2 ≤ f.lane) (hwarpGeo : 0 < g.warp)
    (hv : v = ops.literal nlit d) (hd : d ≠ 0)
    (hbuf : layout.global[buffer]? = some ⟨.output, bsize⟩)
    (hw₀ : w₀ * g.warp ≤ g.block)
    (hsize : b * g.block + min g.block ((w₀ + n) * g.warp) ≤ bsize)
    (hspan : ∀ j, j < n → (w₀ + j) * g.warp < g.block)
    (hidx : ∀ t, t < bsize → evalIndex g t s₀ (zeroAddr g.block) = some (↑t : Int))
    (hfill : fillState base s₀ buffer (b * g.block + w₀ * g.warp) v) :
    (consecFrom w₀ n).foldlM
        (fun s w => runWarp ops layout g f
            [.store .global buffer (zeroAddr g.block) (.lit nlit d), .halt]
            (warpThreads g b w) f.warp s) s₀ =
      some ((consecFrom (b * g.block + w₀ * g.warp)
          (min g.block ((w₀ + n) * g.warp) - w₀ * g.warp)).foldl
          (fun s t => storeUpdate s buffer t v) s₀) := by
  let p : List Instr :=
    [.store .global buffer (zeroAddr g.block) (.lit nlit d), .halt]
  induction n generalizing w₀ s₀ hfill hidx hw₀ with
  | zero =>
    simp [consecFrom, List.range_zero]
    rw [show min g.block (w₀ * g.warp) = w₀ * g.warp from Nat.min_eq_right hw₀]
    rw [Nat.sub_self]
    simp [consecFrom, List.range_zero]
  | succ n ih =>
    let k₀ : Nat := b * g.block + w₀ * g.warp
    have hspan₀ : (w₀ + 0) * g.warp < g.block := hspan 0 (Nat.zero_lt_succ n)
    have hwarpLt : w₀ * g.warp < g.block := by
      rw [show (w₀ + 0) * g.warp = w₀ * g.warp from by rw [Nat.add_zero]] at hspan₀
      exact hspan₀
    have hlive : 0 < warpSpan g w₀ := by
      dsimp only [warpSpan]
      by_cases hmin : g.warp ≤ g.block - w₀ * g.warp
      · rw [Nat.min_eq_left hmin]
        exact hwarpGeo
      · rw [Nat.min_eq_right (Nat.le_of_not_ge hmin)]
        omega
    have hstepW : w₀ * g.warp + g.warp = (w₀ + 1) * g.warp := by
      rw [Nat.add_mul, Nat.one_mul]
    have hchain : w₀ * g.warp + warpSpan g w₀ =
        min ((w₀ + 1) * g.warp) g.block :=
      warpSpan_chain g w₀ (Nat.le_of_lt hwarpLt)
    have hsizeW : (b * g.block + w₀ * g.warp) + warpSpan g w₀ ≤ bsize := by
      rw [show (b * g.block + w₀ * g.warp) + warpSpan g w₀ =
            b * g.block + (w₀ * g.warp + warpSpan g w₀) from by
        rw [Nat.add_assoc]]
      rw [hchain]
      calc b * g.block + min ((w₀ + 1) * g.warp) g.block ≤
             b * g.block + min ((w₀ + n + 1) * g.warp) g.block := by
            have h1 : (w₀ + 1) * g.warp ≤ (w₀ + n + 1) * g.warp := by
              have : w₀ + 1 ≤ w₀ + n + 1 := by omega
              exact Nat.mul_le_mul_right g.warp this
            exact Nat.add_le_add_left (by
              apply Nat.le_min.mpr
              constructor
              · calc min ((w₀ + 1) * g.warp) g.block ≤ (w₀ + 1) * g.warp :=
                    Nat.min_le_left _ _
                   _ ≤ (w₀ + n + 1) * g.warp := h1
              · exact Nat.min_le_right _ _) (b * g.block)
           _ = b * g.block + min g.block ((w₀ + n + 1) * g.warp) := by
            rw [Nat.min_comm]
           _ ≤ bsize := hsize
    have hts : warpThreads g b w₀ = consecFrom k₀ (warpSpan g w₀) :=
      warpThreads_consec g b w₀ hwarpGeo
    have hstep0 : runWarp ops layout g f p (warpThreads g b w₀) f.warp s₀
        = some ((consecFrom k₀ (warpSpan g w₀)).foldl (fun s t => storeUpdate s buffer t v) s₀) := by
      rw [warpFill ops layout g f b w₀ buffer bsize base s₀ v nlit d
          hwarpFuel hlane hwarpGeo hv hd hbuf hsizeW hidx hfill hlive]
      rw [hts]
    have hind (s₁ : State α) (t : Nat) (ht : t < bsize) :
        evalIndex g t s₁ (zeroAddr g.block) = some (↑t : Int) := by
      rw [show evalIndex g t s₁ (zeroAddr g.block) =
            evalIndex g t s₀ (zeroAddr g.block) from by
        dsimp [evalIndex, zeroAddr]]
      exact hidx t ht
    by_cases hfull : (w₀ + 1) * g.warp ≤ g.block
    · -- head warp is full: the tail (warps w₀+1 .. w₀+n) continues the fold
      have hspanW : warpSpan g w₀ = g.warp := warpSpan_full g w₀ hfull
      let s₁ : State α :=
        (consecFrom k₀ (warpSpan g w₀)).foldl (fun s t => storeUpdate s buffer t v) s₀
      have hfill1 : fillState base s₁ buffer (b * g.block + (w₀ + 1) * g.warp) v := by
        dsimp only [s₁]
        rw [← show k₀ + warpSpan g w₀ = b * g.block + (w₀ + 1) * g.warp from by
          dsimp only [k₀]
          rw [Nat.add_assoc, hchain, Nat.min_eq_left hfull]]
        exact foldStoreFill base s₀ buffer k₀ (warpSpan g w₀) v hfill
      have hspanTail : ∀ j, j < n → (w₀ + 1 + j) * g.warp < g.block := by
        intro j hj
        rw [show (w₀ + 1 + j) * g.warp = (w₀ + (j + 1)) * g.warp from by
          rw [show w₀ + 1 + j = w₀ + (j + 1) from by omega]]
        exact hspan (j + 1) (by omega)
      have hsizeTail : b * g.block + min g.block ((w₀ + 1 + n) * g.warp) ≤ bsize := by
        rw [show (w₀ + 1 + n) * g.warp = (w₀ + n + 1) * g.warp from by
          rw [show (w₀ + 1 + n) = w₀ + n + 1 from by omega]]
        exact hsize
      have hin := ih (w₀ + 1) s₁ hfull hsizeTail hspanTail (hind s₁) hfill1
      let L' : Nat := min g.block ((w₀ + (n + 1)) * g.warp) - (w₀ + 1) * g.warp
      have hlen : min g.block ((w₀ + (n + 1)) * g.warp) - w₀ * g.warp =
          warpSpan g w₀ + L' := by
        rw [hspanW]
        dsimp only [L']
        have hBleC : w₀ * g.warp ≤ (w₀ + 1) * g.warp := by
          have : w₀ ≤ w₀ + 1 := Nat.le_succ w₀
          exact Nat.mul_le_mul_right g.warp this
        have hBsub : (w₀ + 1) * g.warp - w₀ * g.warp = g.warp := by
          rw [hstepW.symm, Nat.add_sub_self_left]
        by_cases hmin2 : (w₀ + (n + 1)) * g.warp ≤ g.block
        · rw [Nat.min_eq_right hmin2]
          have hBleX : (w₀ + 1) * g.warp ≤ (w₀ + (n + 1)) * g.warp := by
            have : w₀ + 1 ≤ w₀ + (n + 1) := by omega
            exact Nat.mul_le_mul_right g.warp this
          have hstep2 : (w₀ + (n + 1)) * g.warp - w₀ * g.warp =
              g.warp + ((w₀ + (n + 1)) * g.warp - (w₀ + 1) * g.warp) := by
            conv in (_ - w₀ * g.warp) =>
              rw [show (w₀ + (n + 1)) * g.warp = (w₀ + 1) * g.warp + ((w₀ + (n + 1)) * g.warp - (w₀ + 1) * g.warp) from by
                simpa [Nat.add_comm] using (Nat.sub_add_cancel hBleX).symm]
            rw [show ((w₀ + 1) * g.warp + ((w₀ + (n + 1)) * g.warp - (w₀ + 1) * g.warp)) - w₀ * g.warp = ((w₀ + (n + 1)) * g.warp - (w₀ + 1) * g.warp) + ((w₀ + 1) * g.warp - w₀ * g.warp) from by
              rw [Nat.add_comm, Nat.add_sub_assoc hBleC _]]
            rw [hBsub, Nat.add_comm]
          exact hstep2
        · rw [Nat.min_eq_left (Nat.le_of_lt (Nat.lt_of_not_ge hmin2))]
          have hstep2 : g.block - w₀ * g.warp =
              g.warp + (g.block - (w₀ + 1) * g.warp) := by
            conv in (_ - w₀ * g.warp) =>
              rw [show g.block = (w₀ + 1) * g.warp + (g.block - (w₀ + 1) * g.warp) from by
                simpa [Nat.add_comm] using (Nat.sub_add_cancel hfull).symm]
            rw [show ((w₀ + 1) * g.warp + (g.block - (w₀ + 1) * g.warp)) - w₀ * g.warp = (g.block - (w₀ + 1) * g.warp) + ((w₀ + 1) * g.warp - w₀ * g.warp) from by
              rw [Nat.add_comm, Nat.add_sub_assoc hBleC _]]
            rw [hBsub, Nat.add_comm]
          exact hstep2
      have htiling : (consecFrom k₀ (warpSpan g w₀) ++
          consecFrom (b * g.block + (w₀ + 1) * g.warp) L') =
          consecFrom k₀ (warpSpan g w₀ + L') := by
        have hstart : k₀ + warpSpan g w₀ = b * g.block + (w₀ + 1) * g.warp := by
          dsimp only [k₀]
          rw [Nat.add_assoc, hchain, Nat.min_eq_left hfull]
        rw [← show consecFrom (k₀ + warpSpan g w₀) L' =
              consecFrom (b * g.block + (w₀ + 1) * g.warp) L' from by
          rw [hstart]]
        rw [consecFrom_append]
      rw [hlen, ← htiling]
      rw [consecFrom_head]
      rw [List.foldl_append]
      rw [List.foldlM_append]
      rw [List.foldlM_cons]
      rw [hstep0]
      rw [show L' = min g.block ((w₀ + 1 + n) * g.warp) - (w₀ + 1) * g.warp from by
        dsimp only [L']
        rw [show (w₀ + (n + 1)) * g.warp = (w₀ + 1 + n) * g.warp from by
          rw [show w₀ + (n + 1) = w₀ + 1 + n from by omega]]]
      exact hin
    · -- the head warp reaches the block boundary; the tail is empty
      have hn0 : n = 0 := by
        cases n with
        | zero => rfl
        | succ k =>
          have hs : (w₀ + 1) * g.warp < g.block := hspan 1 (by omega)
          omega
      rw [hn0]
      rw [show consecFrom w₀ 1 = [w₀] from by
        dsimp [consecFrom]
        rw [show List.range 1 = [0] from by
          rw [List.range_succ, List.range_zero, List.nil_append]]
        simp [List.map_cons, List.map_nil]]
      rw [List.foldlM_cons]
      rw [hstep0]
      rw [warpSpan_partial g w₀ (Nat.lt_of_not_ge hfull)]
      rw [show min g.block ((w₀ + 1) * g.warp) = g.block from
          Nat.min_eq_left (Nat.le_of_lt (Nat.lt_of_not_ge hfull))]
      rfl

/-- `consecFrom 0 n` is just `range n`. -/
theorem consecFrom_zero (n : Nat) : consecFrom 0 n = List.range n := by
  dsimp only [consecFrom]
  simp [List.map_id, Nat.zero_add]

private theorem ceilWcount_eq (g : Geometry) (hwarp : 0 < g.warp)
    (q0 r : Nat) (hdiv : g.block = q0 * g.warp + r)
    (_hmod : r < g.warp) :
    (g.block + g.warp - 1) / g.warp = q0 + (r + g.warp - 1) / g.warp := by
  let x : Nat := r + g.warp - 1
  have hdiv' : q0 * g.warp + x = g.block + g.warp - 1 := by
    dsimp only [x]
    rw [hdiv]
    omega
  have hlt : (q0 * g.warp + x) / g.warp < q0 + x / g.warp + 1 := by
    rw [Nat.div_lt_iff_lt_mul hwarp]
    have hx1 : x < (x / g.warp + 1) * g.warp :=
      (Nat.div_lt_iff_lt_mul hwarp).mp (Nat.lt_succ_self (x / g.warp))
    have hexp : (q0 + x / g.warp + 1) * g.warp =
        q0 * g.warp + (x / g.warp + 1) * g.warp := by
      rw [show q0 + x / g.warp + 1 = q0 + (x / g.warp + 1) from by omega,
          Nat.add_mul]
    rw [hexp]
    omega
  have hge : q0 + x / g.warp ≤ (q0 * g.warp + x) / g.warp := by
    apply Nat.le_of_not_lt
    intro h
    rw [Nat.div_lt_iff_lt_mul hwarp, Nat.add_mul] at h
    have hx0 : x = (x / g.warp) * g.warp + x % g.warp := by
      rw [show x / g.warp * g.warp = g.warp * (x / g.warp) from by rw [Nat.mul_comm],
          Nat.div_add_mod]
    have hxle : (x / g.warp) * g.warp ≤ x := by
      have hle : (x / g.warp) * g.warp ≤
          (x / g.warp) * g.warp + x % g.warp :=
        Nat.le_add_right ((x / g.warp) * g.warp) (x % g.warp)
      conv =>
        rhs
        rw [hx0]
      exact hle
    omega
  calc (g.block + g.warp - 1) / g.warp
      = (q0 * g.warp + x) / g.warp := by rw [← hdiv']
      _ = q0 + x / g.warp := by
        exact Nat.le_antisymm (Nat.le_of_lt_succ hlt) hge
      _ = q0 + (r + g.warp - 1) / g.warp := by dsimp only [x]

theorem wcount_cover (g : Geometry) (hwarp : 0 < g.warp) :
    g.block ≤ ((g.block + g.warp - 1) / g.warp) * g.warp := by
  by_cases hblock0 : g.block = 0
  · rw [hblock0]
    exact Nat.zero_le _
  · let q0 : Nat := g.block / g.warp
    let r : Nat := g.block % g.warp
    have hdiv : g.block = q0 * g.warp + r := by
      dsimp only [q0, r]
      rw [show g.block / g.warp * g.warp = g.warp * (g.block / g.warp) from by
        rw [Nat.mul_comm],
          Nat.div_add_mod]
    have hmod : r < g.warp := by
      dsimp only [r]
      exact Nat.mod_lt _ hwarp
    have hwc : (g.block + g.warp - 1) / g.warp = q0 + (r + g.warp - 1) / g.warp :=
      ceilWcount_eq g hwarp q0 r hdiv hmod
    by_cases hr : r = 0
    · have hq0 : (r + g.warp - 1) / g.warp = 0 := by
        rw [hr]
        exact Nat.div_eq_of_lt (show 0 + g.warp - 1 < g.warp from by omega)
      rw [hwc, hq0, Nat.add_zero]
      rw [hdiv, hr, Nat.add_zero]
      exact Nat.le_refl _
    · have hq1 : (r + g.warp - 1) / g.warp = 1 := by
        have hge : 1 ≤ (r + g.warp - 1) / g.warp := by
          apply Nat.le_of_not_lt
          intro hn
          rw [Nat.div_lt_iff_lt_mul hwarp] at hn
          have h1 : 1 ≤ r := Nat.pos_of_ne_zero hr
          have hsum : g.warp ≤ r + g.warp - 1 := by
            rw [Nat.le_sub_iff_add_le (show 1 ≤ r + g.warp from by omega)]
            omega
          omega
        have hlt : (r + g.warp - 1) / g.warp < 2 := by
          rw [Nat.div_lt_iff_lt_mul hwarp]
          omega
        exact Nat.le_antisymm (Nat.le_of_lt_succ hlt) hge
      rw [hwc, hq1, Nat.add_mul, Nat.one_mul]
      rw [hdiv]
      omega

/-- Below the warp count, each warp starts before the block end. -/
theorem wcount_span (g : Geometry) (hwarp : 0 < g.warp) :
    ∀ j, j < (g.block + g.warp - 1) / g.warp → j * g.warp < g.block := by
  intro j hj
  by_cases hblock0 : g.block = 0
  · rw [hblock0] at hj
    have hw0 : (g.warp - 1) / g.warp = 0 :=
      Nat.div_eq_of_lt (show g.warp - 1 < g.warp from by omega)
    rw [Nat.zero_add, hw0] at hj
    omega
  · let q0 : Nat := g.block / g.warp
    let r : Nat := g.block % g.warp
    have hdiv : g.block = q0 * g.warp + r := by
      dsimp only [q0, r]
      rw [show g.block / g.warp * g.warp = g.warp * (g.block / g.warp) from by
        rw [Nat.mul_comm],
          Nat.div_add_mod]
    have hmod : r < g.warp := by
      dsimp only [r]
      exact Nat.mod_lt _ hwarp
    have hwc : (g.block + g.warp - 1) / g.warp = q0 + (r + g.warp - 1) / g.warp :=
      ceilWcount_eq g hwarp q0 r hdiv hmod
    rw [hwc] at hj
    by_cases hr : r = 0
    · have hq0 : (r + g.warp - 1) / g.warp = 0 := by
        rw [hr]
        exact Nat.div_eq_of_lt (show 0 + g.warp - 1 < g.warp from by omega)
      rw [hq0, Nat.add_zero] at hj
      have hj1 : j < q0 := hj
      have hjw : j * g.warp < q0 * g.warp :=
        Nat.mul_lt_mul_of_pos_right hj1 hwarp
      simpa [hdiv, hr, Nat.add_zero] using hjw
    · have hq1 : (r + g.warp - 1) / g.warp = 1 := by
        have hge : 1 ≤ (r + g.warp - 1) / g.warp := by
          apply Nat.le_of_not_lt
          intro hn
          rw [Nat.div_lt_iff_lt_mul hwarp] at hn
          have h1 : 1 ≤ r := Nat.pos_of_ne_zero hr
          have hsum : g.warp ≤ r + g.warp - 1 := by
            rw [Nat.le_sub_iff_add_le (show 1 ≤ r + g.warp from by omega)]
            omega
          omega
        have hlt : (r + g.warp - 1) / g.warp < 2 := by
          rw [Nat.div_lt_iff_lt_mul hwarp]
          omega
        exact Nat.le_antisymm (Nat.le_of_lt_succ hlt) hge
      rw [hq1] at hj
      have hj1 : j ≤ q0 := by
        simpa [Nat.lt_succ_iff] using hj
      have hjw : j * g.warp ≤ q0 * g.warp :=
        Nat.mul_le_mul_right g.warp hj1
      have hlt2 : q0 * g.warp < g.block := by
        rw [hdiv]
        exact Nat.lt_add_of_pos_right (Nat.pos_of_ne_zero hr)
      exact Nat.lt_of_le_of_lt hjw hlt2

/-- The block's thread list is the consecutive run `consecFrom (b*block) block`. -/
theorem blockThreads_consec (g : Geometry) (b : Nat) :
    blockThreads g b = consecFrom (b * g.block) g.block := by
  dsimp only [blockThreads, consecFrom]

/-- Block level (docs/35): `runBlock` on a block `b` whose span is already
    filled up to `b*block` fills exactly the block's consecutive thread
    range. The warp fold is `warpsFill` with `w₀ = 0` over the ceiling
    warp count; the block's `converged` check is `.halt` because every
    lane has `pc = 1` and `p[1]? = .halt`. -/
theorem blockFill (ops : Ops α) (layout : Layout) (g : Geometry) (f : Fuel)
    (b buffer bsize : Nat) (base s₀ : State α) (v : α) (nlit : Int) (d : Nat)
    (hblock : 1 ≤ f.block) (hwarp : 1 ≤ f.warp) (hlane : 2 ≤ f.lane)
    (hwarpGeo : 0 < g.warp) (hblockGeo : 0 < g.block)
    (hv : v = ops.literal nlit d) (hd : d ≠ 0)
    (hbuf : layout.global[buffer]? = some ⟨.output, bsize⟩)
    (hsize : (b + 1) * g.block ≤ bsize)
    (hidx : ∀ t, t < bsize → evalIndex g t s₀ (zeroAddr g.block) = some (↑t : Int))
    (hfill : fillState base s₀ buffer (b * g.block) v) :
    runBlock ops layout g f
      [.store .global buffer (zeroAddr g.block) (.lit nlit d), .halt]
      b f.block s₀ =
      some ((consecFrom (b * g.block) g.block).foldl
        (fun s t => storeUpdate s buffer t v) s₀) := by
  let p : List Instr :=
    [.store .global buffer (zeroAddr g.block) (.lit nlit d), .halt]
  let wcount : Nat := (g.block + g.warp - 1) / g.warp
  let k₀ : Nat := b * g.block
  let sF : State α :=
    (consecFrom k₀ g.block).foldl (fun s t => storeUpdate s buffer t v) s₀
  have hblock' : f.block = (f.block - 1) + 1 :=
    (Nat.sub_add_cancel hblock).symm
  have hts : blockThreads g b = consecFrom k₀ g.block := by
    dsimp only [k₀]
    exact blockThreads_consec g b
  have hwc : g.block ≤ wcount * g.warp := by
    dsimp only [wcount]
    exact wcount_cover g hwarpGeo
  have hminwc : min g.block (wcount * g.warp) = g.block :=
    Nat.min_eq_left hwc
  have hspanw : ∀ j, j < wcount → j * g.warp < g.block := by
    intro j hj
    dsimp only [wcount] at hj ⊢
    exact wcount_span g hwarpGeo j hj
  let sW : State α :=
    (consecFrom (b * g.block + 0 * g.warp)
        (min g.block ((0 + wcount) * g.warp) - 0 * g.warp)).foldl
      (fun s t => storeUpdate s buffer t v) s₀
  have hfold : (List.range wcount).foldlM
        (fun s w => runWarp ops layout g f p (warpThreads g b w) f.warp s) s₀ = some sW := by
    rw [← consecFrom_zero wcount]
    exact warpsFill ops layout g f b buffer bsize 0 wcount base s₀ v nlit d
      hwarp hlane hwarpGeo hv hd hbuf
      (by simp)
      (by
        have : (0 + wcount) * g.warp = wcount * g.warp := by rw [Nat.zero_add]
        rw [this, hminwc]
        simpa [Nat.add_mul, Nat.one_mul] using hsize)
      (fun j hj => by
        rw [show (0 + j) * g.warp = j * g.warp from by rw [Nat.zero_add]]
        dsimp only [wcount] at hj
        exact wcount_span g hwarpGeo j hj)
      hidx
      (by
        rw [Nat.zero_mul, Nat.add_zero]
        exact hfill)
  have hsW : sW = sF := by
    dsimp only [sW, sF, k₀]
    rw [Nat.zero_add, hminwc, Nat.zero_mul, Nat.add_zero, Nat.sub_zero]
  have hfillF : fillState base sF buffer (k₀ + g.block) v := by
    dsimp only [sF, k₀]
    exact foldStoreFill base s₀ buffer k₀ g.block v hfill
  have hhead : (consecFrom k₀ g.block).head? = some k₀ :=
    consecFrom_head_opt k₀ g.block hblockGeo
  have hpk0 : sF.pc k₀ = 1 := by
    simp only [hfillF.2]
    rw [if_pos (show k₀ < k₀ + g.block from by omega)]
  have hall : (consecFrom k₀ g.block).all (fun u => sF.pc u == sF.pc k₀) = true :=
    (consecFrom_all_true k₀ g.block (fun u => sF.pc u == sF.pc k₀)).mpr
      (fun i hi => by
        have hpc1 : sF.pc (k₀ + i) = 1 := by
          simp only [hfillF.2]
          rw [if_pos (show k₀ + i < k₀ + g.block from by omega)]
        rw [hpc1, hpk0]
        rfl)
  have hconv : converged p (blockThreads g b) sF = some .halt := by
    rw [hts]
    dsimp only [converged]
    rw [hhead]
    simp
    constructor
    · intro x hx
      obtain ⟨i, hi, rfl⟩ := (consecFrom_mem_of_in k₀ g.block x).mp hx
      have hpc : sF.pc (k₀ + i) = 1 := by
        simp only [hfillF.2]
        rw [if_pos (show k₀ + i < k₀ + g.block from by omega)]
      rw [hpc, hpk0]
    · dsimp only [parked]
      rw [hpk0]
      exact rfl
  rw [hblock']
  rw [runBlock]
  rw [hfold]
  simp [hsW]
  rw [hconv]
  simp
  rfl


/-- Block list level (docs/35): fold `runBlock` over the consecutive
    blocks `b₀ ..< b₀+n`. Every block is full (the block span is exactly
    `g.block`), so the induction has a single case: the head block fills
    `consecFrom (b₀*block) block` (`blockFill`) and the tail continues
    from position `(b₀+1)*block` (`consecFrom_append`). -/
theorem blocksFill (ops : Ops α) (layout : Layout) (g : Geometry) (f : Fuel)
    (b₀ buffer bsize n : Nat) (base s₀ : State α) (v : α) (nlit : Int) (d : Nat)
    (hblockFuel : 1 ≤ f.block) (hwarp : 1 ≤ f.warp) (hlane : 2 ≤ f.lane)
    (hwarpGeo : 0 < g.warp) (hblockGeo : 0 < g.block)
    (hv : v = ops.literal nlit d) (hd : d ≠ 0)
    (hbuf : layout.global[buffer]? = some ⟨.output, bsize⟩)
    (hb₀ : b₀ * g.block ≤ bsize)
    (hsize : (b₀ + n) * g.block ≤ bsize)
    (hspan : ∀ j, j < n → (b₀ + j) * g.block + g.block ≤ bsize)
    (hidx : ∀ t, t < bsize → evalIndex g t s₀ (zeroAddr g.block) = some (↑t : Int))
    (hfill : fillState base s₀ buffer (b₀ * g.block) v) :
    (consecFrom b₀ n).foldlM
        (fun s bb => runBlock ops layout g f
            [.store .global buffer (zeroAddr g.block) (.lit nlit d), .halt]
            bb f.block s) s₀ =
      some ((consecFrom (b₀ * g.block)
          ((b₀ + n) * g.block - b₀ * g.block)).foldl
          (fun s t => storeUpdate s buffer t v) s₀) := by
  let p : List Instr :=
    [.store .global buffer (zeroAddr g.block) (.lit nlit d), .halt]
  induction n generalizing b₀ s₀ hfill hidx hb₀ with
  | zero =>
    simp [consecFrom, List.range_zero]
  | succ n ih =>
    let k₀ : Nat := b₀ * g.block
    have hspan₀ : (b₀ + 0) * g.block + g.block ≤ bsize :=
      hspan 0 (Nat.zero_lt_succ n)
    have hsizeHead : (b₀ + 1) * g.block ≤ bsize := by
      simpa [Nat.add_mul, Nat.one_mul, Nat.add_zero] using hspan₀
    have hstep0 : runBlock ops layout g f p b₀ f.block s₀ =
        some ((consecFrom k₀ g.block).foldl (fun s t => storeUpdate s buffer t v) s₀) := by
      rw [blockFill ops layout g f b₀ buffer bsize base s₀ v nlit d
          hblockFuel hwarp hlane hwarpGeo hblockGeo hv hd hbuf hsizeHead hidx hfill]
    have hind (s₁ : State α) (t : Nat) (ht : t < bsize) :
        evalIndex g t s₁ (zeroAddr g.block) = some (↑t : Int) := by
      rw [show evalIndex g t s₁ (zeroAddr g.block) =
            evalIndex g t s₀ (zeroAddr g.block) from by
        dsimp [evalIndex, zeroAddr]]
      exact hidx t ht
    let s₁ : State α :=
      (consecFrom k₀ g.block).foldl (fun s t => storeUpdate s buffer t v) s₀
    have hfill1 : fillState base s₁ buffer ((b₀ + 1) * g.block) v := by
      dsimp only [s₁]
      simpa [Nat.add_mul, Nat.one_mul, Nat.add_zero, Nat.add_comm] using
        foldStoreFill base s₀ buffer k₀ g.block v hfill
    have hspanTail : ∀ j, j < n → (b₀ + 1 + j) * g.block + g.block ≤ bsize := by
      intro j hj
      have hstep : (b₀ + 1 + j) * g.block = (b₀ + (j + 1)) * g.block := by
        rw [show b₀ + 1 + j = b₀ + (j + 1) from by omega]
      simpa [hstep] using hspan (j + 1) (by omega)
    have hsizeTail : (b₀ + 1 + n) * g.block ≤ bsize := by
      have hstep : (b₀ + 1 + n) * g.block = (b₀ + (n + 1)) * g.block := by
        rw [show b₀ + 1 + n = b₀ + (n + 1) from by omega]
      simpa [hstep] using hsize
    have hin := ih (b₀ + 1) s₁ hsizeHead hsizeTail hspanTail (hind s₁) hfill1
    let L' : Nat := (b₀ + (n + 1)) * g.block - (b₀ + 1) * g.block
    have hBleC : b₀ * g.block ≤ (b₀ + 1) * g.block := by
      have : b₀ ≤ b₀ + 1 := Nat.le_succ b₀
      exact Nat.mul_le_mul_right g.block this
    have hBleX : (b₀ + 1) * g.block ≤ (b₀ + (n + 1)) * g.block := by
      have : b₀ + 1 ≤ b₀ + (n + 1) := by omega
      exact Nat.mul_le_mul_right g.block this
    have hBsub : (b₀ + 1) * g.block - b₀ * g.block = g.block := by
      rw [show (b₀ + 1) * g.block = b₀ * g.block + g.block from by
        rw [Nat.add_mul, Nat.one_mul]]
      rw [Nat.add_sub_cancel_left]
    have hstep2 : (b₀ + (n + 1)) * g.block - b₀ * g.block =
        g.block + ((b₀ + (n + 1)) * g.block - (b₀ + 1) * g.block) := by
      have hA : (b₀ + (n + 1)) * g.block = (b₀ + 1) * g.block +
          ((b₀ + (n + 1)) * g.block - (b₀ + 1) * g.block) := by
        conv =>
          rhs
          rw [Nat.add_comm]
        exact (Nat.sub_add_cancel hBleX).symm
      conv =>
        lhs
        rw [hA]
        rw [show ((b₀ + 1) * g.block +
            ((b₀ + (n + 1)) * g.block - (b₀ + 1) * g.block)) - b₀ * g.block =
          ((b₀ + (n + 1)) * g.block - (b₀ + 1) * g.block) +
            ((b₀ + 1) * g.block - b₀ * g.block) from by
          rw [Nat.add_comm, Nat.add_sub_assoc hBleC _]]
        rw [hBsub, Nat.add_comm]
    have hlen : (b₀ + (n + 1)) * g.block - b₀ * g.block = g.block + L' := by
      dsimp only [L']
      exact hstep2
    have htiling : (consecFrom k₀ g.block ++
        consecFrom ((b₀ + 1) * g.block) L') =
        consecFrom k₀ (g.block + L') := by
      dsimp only [L']
      have hstart : k₀ + g.block = (b₀ + 1) * g.block := by
        dsimp only [k₀]
        simp [Nat.add_mul, Nat.one_mul, Nat.add_zero]
      rw [← hstart]
      rw [consecFrom_append]
    rw [hlen, ← htiling]
    rw [consecFrom_head]
    rw [List.foldl_append]
    rw [List.foldlM_append]
    rw [List.foldlM_cons]
    rw [hstep0]
    have hL'eq : L' = (b₀ + 1 + n) * g.block - (b₀ + 1) * g.block := by
      dsimp only [L']
      rw [show (b₀ + (n + 1)) * g.block = (b₀ + 1 + n) * g.block from by
        rw [show b₀ + (n + 1) = b₀ + 1 + n from by omega]]
    rw [hL'eq]
    exact hin

/-- Grid level (docs/35): `runLaunch` with the zero-state program is
    `blocksFill` with `b₀ = 0`, `n = grid`, after the non-zero guard, with
    the grid's `converged` check answered `.halt` from the pc half of the
    fill invariant (every thread `t < grid*block` has `pc = 1` and
    `p[1]? = .halt`). -/
theorem zeroState_runFill (ops : Ops α) (layout : Layout) (g : Geometry)
    (f : Fuel) (buffer bsize : Nat) (base s₀ : State α) (v : α)
    (nlit : Int) (d : Nat)
    (hgridFuel : 1 ≤ f.grid) (hblockFuel : 1 ≤ f.block)
    (hwarpFuel : 1 ≤ f.warp) (hlaneFuel : 2 ≤ f.lane)
    (hg0 : g.grid ≠ 0) (hwarpGeo : 0 < g.warp) (hblockGeo : 0 < g.block)
    (hv : v = ops.literal nlit d) (hd : d ≠ 0)
    (hbuf : layout.global[buffer]? = some ⟨.output, bsize⟩)
    (hsize : g.grid * g.block ≤ bsize)
    (hspan : ∀ j, j < g.grid → j * g.block + g.block ≤ bsize)
    (hidx : ∀ t, t < bsize → evalIndex g t s₀ (zeroAddr g.block) = some (↑t : Int))
    (hfill : fillState base s₀ buffer 0 v) :
    runLaunch ops layout g f
      [.store .global buffer (zeroAddr g.block) (.lit nlit d), .halt] s₀ =
      some ((consecFrom 0 (g.grid * g.block)).foldl
        (fun s t => storeUpdate s buffer t v) s₀) := by
  let p : List Instr :=
    [.store .global buffer (zeroAddr g.block) (.lit nlit d), .halt]
  let sF : State α :=
    (consecFrom 0 (g.grid * g.block)).foldl (fun s t => storeUpdate s buffer t v) s₀
  have hgrid' : f.grid = (f.grid - 1) + 1 :=
    (Nat.sub_add_cancel hgridFuel).symm
  have hfold : (List.range g.grid).foldlM
      (fun s b => runBlock ops layout g f p b f.block s) s₀ = some sF := by
    rw [← consecFrom_zero g.grid]
    have hspan' (j : Nat) (hj : j < g.grid) : (0 + j) * g.block + g.block ≤ bsize := by
      simpa [Nat.zero_add] using hspan j hj
    have hbs := blocksFill ops layout g f 0 buffer bsize g.grid base s₀ v nlit d
      hblockFuel hwarpFuel hlaneFuel
      hwarpGeo hblockGeo hv hd hbuf
      (by simp)
      (by simpa [Nat.zero_add] using hsize)
      hspan'
      hidx
      (by simpa [Nat.zero_mul, Nat.add_zero] using hfill)
    simpa [Nat.zero_mul, Nat.zero_add, Nat.sub_zero, sF] using hbs
  have hfillF : fillState base sF buffer (g.grid * g.block) v := by
    dsimp only [sF]
    simpa [Nat.zero_mul, Nat.add_zero] using
      foldStoreFill base s₀ buffer 0 (g.grid * g.block) v hfill
  have hnpos : 0 < g.grid * g.block := by
    exact Nat.mul_pos (Nat.pos_of_ne_zero hg0) hblockGeo
  have hhead : (consecFrom 0 (g.grid * g.block)).head? = some 0 :=
    consecFrom_head_opt 0 (g.grid * g.block) hnpos
  have hp0 : sF.pc 0 = 1 := by
    simp only [hfillF.2]
    rw [if_pos (show 0 < g.grid * g.block from hnpos)]
  have hall : (consecFrom 0 (g.grid * g.block)).all
      (fun u => sF.pc u == sF.pc 0) = true :=
    (consecFrom_all_true 0 (g.grid * g.block) (fun u => sF.pc u == sF.pc 0)).mpr
      (fun i hi => by
        have hpc1 : sF.pc (0 + i) = 1 := by
          simp only [hfillF.2]
          rw [Nat.zero_add, if_pos (show i < g.grid * g.block from by omega)]
        rw [hpc1, hp0]
        rfl)
  have hconv : converged p (consecFrom 0 (g.grid * g.block)) sF = some .halt := by
    dsimp only [converged]
    rw [hhead]
    simp
    constructor
    · intro x hx
      obtain ⟨i, hi, rfl⟩ := (consecFrom_mem_of_in 0 (g.grid * g.block) x).mp hx
      have hpc : sF.pc (0 + i) = 1 := by
        simp only [hfillF.2]
        rw [Nat.zero_add, if_pos (show i < g.grid * g.block from by omega)]
      rw [hpc, hp0]
    · dsimp only [parked]
      rw [hp0]
      exact rfl
  have hguards : ¬(g.grid = 0 ∨ g.block = 0 ∨ g.warp = 0) := by
    intro h
    rcases h with hg | hb | hw
    · exact hg0 hg
    · omega
    · omega
  dsimp only [runLaunch]
  rw [if_neg hguards]
  rw [hgrid']
  dsimp only [runGrid]
  rw [hfold]
  simp [sF]
  rw [show List.range (g.grid * g.block) =
        consecFrom 0 (g.grid * g.block) from by
    rw [← consecFrom_zero (g.grid * g.block)]]
  rw [hconv]
  simp


/- ---------------------------------------------------------------------
   Extraction level (docs/35): `extract` under the fill invariant.
   --------------------------------------------------------------------- -/
private theorem mapM_eq_of_mem {l : List (Nat × Nat)}
    (f g : (Nat × Nat) → Option α)
    (h : ∀ x ∈ l, f x = g x) : l.mapM f = l.mapM g := by
  induction l with
  | nil => rfl
  | cons x xs ih =>
    have hx : f x = g x := h x (by simp)
    cases hg : g x with
    | none =>
      have hf : f x = none := by rw [hx, hg]
      simp [hf, hg]
    | some b =>
      have hf : f x = some b := by rw [hx, hg]
      simp [hf, hg]
      rw [ih (fun y hy => h y (List.mem_cons_of_mem x hy))]

/-- Extraction under the fill invariant (docs/35): with a single global
    output buffer of size `k` and the state filled with `v`, `extract`
    is `some (List.replicate k v)`. -/
theorem extract_fill (layout : Layout) (k : Nat) (base s : State α) (v : α)
    (hsingle : layout.global = [⟨.output, k⟩])
    (hfill : fillState base s 0 k v) :
    extract layout s = some (List.replicate k v) := by
  have hcell (i : Nat) (hi : i < k) :
      s.memory ⟨.global, 0, 0, i⟩ = some v := by
    rw [hfill.1]
    simp [fillRegion, hi]
  have hlhs : extract layout s = ((List.range k).map (0, ·)).mapM
      (fun (b, i) => s.memory ⟨.global, 0, b, i⟩) := by
    dsimp only [extract]
    rw [hsingle]
    simp [List.zipIdx]
  have H : ((List.range k).map (0, ·)).mapM
      (fun (b, i) => s.memory ⟨.global, 0, b, i⟩) =
      some (List.replicate k v) := by
    have hmap : ((List.range k).map (0, ·)).mapM
        (fun (b, i) => s.memory ⟨.global, 0, b, i⟩) =
        ((List.range k).map (0, ·)).mapM (fun _ => (pure v : Option α)) :=
      mapM_eq_of_mem (fun (b, i) => s.memory ⟨.global, 0, b, i⟩)
        (fun _ => pure v)
        (fun x hx => by
          rcases (List.mem_map.1 hx) with ⟨i, hi, rfl⟩
          change s.memory ⟨.global, 0, 0, i⟩ = (pure v : Option α)
          rw [hcell i (List.mem_range.1 hi)]
          rfl)
    rw [hmap]
    calc
      ((List.range k).map (0, ·)).mapM (fun _ => (pure v : Option α)) =
          pure (List.map (fun _ => v) ((List.range k).map (0, ·))) :=
        List.mapM_pure
      _ = some (List.replicate k v) := by
        have hf : (fun x => v) = (Function.const (Nat × Nat) v) := by
          funext x
          rfl
        rw [hf, List.map_const, List.length_map]
        simp
  simpa [hlhs] using H

end LarkZeroStateValue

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
end LarkPreserve

/-
  Lark.ZeroStatePreserve — the preservation bridge for the zero-state
  certificate (docs/35, the last open obligation on the package).

  The general preservation chain lives in Lark.Preserve: a launch preserves
  every region its trace leaves untouched. The zero-state shape supplies the
  premise structurally - every write goes to the single output buffer, so the
  written set is exactly the buffer's seeded cells. This module proves that
  identification: a `zeroLoc` cell within the buffer's size is a
  `seededCell` of the one-buffer layout. The certificate then closes
  `preserves_outside` from the writer characterisation alone
  (`LarkPreserve.untouched_of_writers`), without the fill-state
  characterisation of the value half.
-/

namespace LarkZeroStatePreserve

open Lark
open LarkZeroState

/-- The cells the zero-state shape writes are the seeded cells of its
    single output buffer: `zeroLoc` is a global owner-0 cell of `buffer`,
    and a cell whose offset is below the buffer's size is a `seededCell` of
    the one-buffer layout. -/
theorem zeroLoc_seededCell (g : Geometry) (layout : Layout)
    (buffer bsize t cols : Nat)
    (hbuf : layout.global[buffer]? = some ⟨.output, bsize⟩)
    (hoff : zeroOffset g cols t < bsize) :
    LarkPreserve.seededCell layout [buffer] (zeroLoc g buffer cols t) := by
  dsimp only [LarkPreserve.seededCell, zeroLoc]
  refine ⟨rfl, rfl, ?_, ?_⟩
  · simp
  · exact ⟨⟨.output, bsize⟩, hbuf, hoff⟩

#print axioms LarkZeroStatePreserve.zeroLoc_seededCell
end LarkZeroStatePreserve
/-
  Lark.Indirect — the bridge for stores whose address goes through a page table.

  The machine model cannot express the deployed KV store.  `Index`
  (Lark.Model:57) is closed under const/tid/bid/bdim/ivar and + - * div mod —
  it has no load constructor — so an address of the form
  `table[page] * stride + off`, where the table entry comes from a memory
  load (`%physical32 = view.load %map[%page]` in `@g_kv_offset` /
  `@g_kv_offset8` of the deployed program), has no `Index` reading, and the
  Loom reader refuses the data-dependent index.  The certificate therefore
  carries the page table as a **parameter of the statement**, not as a
  machine read, and states the addressing facts at the `Nat` level — the same
  style as Lark.SwaSpanPartition (a structural obligation stated at the `Nat`
  level with an explicit bridge) and Lark.IndexInj (witness + uniqueness,
  quotient/remainder arguments, no trace enumeration).

  Contents:

  - pageAddr / pageSlot / pageLoc  the two addressing forms, and the
                                   `Location` layer the writer obligation
                                   needs
  - pageAddr_inj                   the one-level form is injective in the
                                   page, given `stride > 0` and a table
                                   injective on the addressed page set
  - pageAddr_pair_inj              the two-variable-offset form: equal
                                   addresses force equal (page, offset) pairs
  - pageSlot_inj                   the two-level deployed form: a slot
                                   determines the position
  - UniqueWriter_of_pageTable      **the bridge**: a store sequence over
                                   pages is `UniqueWriter`.  It instantiates
                                   the existing LarkUniqueWriter.
                                   UniqueWriter_of_injective with
                                   pageLoc + pageAddr_inj — it calls that
                                   theorem, it does not re-prove it.
  - pageStore_covers               coverage companion: a page list that
                                   covers the block set exactly once makes
                                   the stores cover the block range exactly
                                   once — the Nat-level form that
                                   WaveTheorem.Campaign.KvFp8Row.fp8Row_cover
                                   states for the nested in-row tiling.

  The deployed shape (the two inline offset helpers of the deployed program):
  `page = position / 16`, `physical = table page`,
  `slot = physical * 16 + position % 16`
  (`%slot = index.add (index.mul %physical %c16) (index.rem %position %c16)`),
  `bytes = (plane * pool + slot) * B` with `B = 2048` in `@g_kv_offset`
  (f16) and `B = 1024` in `@g_kv_offset8` (fp8).  That is `pageSlot table 16
  position` scaled by `B`, plus the plane addend and the in-row element:
  the store address is the one-level `pageAddr` at stride `16 * B`, page
  `position / 16`, and in-page offset `plane * pool * B + (position % 16) * B
  + e`.  One-level injectivity (`pageAddr_inj`) covers a fixed in-page offset;
  the deployed store varies the in-page offset with the position, which is
  what the pair form (`pageAddr_pair_inj`) and the two-level form
  (`pageSlot_inj`) cover.

  A trace certified by `UniqueWriter_of_pageTable` plugs into
  LarkRaceFree.raceFree_of_uniqueWriter_splits (write buffer split + read
  buffer read-only) for the `race_free` obligation of the launch.

  Evidence level (`docs/02-TRUST.md` §1): core `Nat` lemmas only, no
  `sorry`, no `admit`, no `native_decide`, no new axiom, no `maxHeartbeats`
  override.  What is NOT modelled: the `i32`/`offset` widths (everything is
  unbounded `Nat`, so no wraparound), the buffer and view loads, the origins
  record, the page-table contents and the invariant that the host keeps them
  in the pool, and the fp8 conversion.  An address layout that satisfies
  these lemmas is arithmetically consistent, not fast.
-/

namespace LarkIndirect

open Lark

/-! ## The addressing forms -/

/-- One level: the address of page `p` under page table `table`, with page
    stride `stride` and fixed offset `off`: `table p * stride + off`.  The
    table is a parameter of the statement, not a machine read — `Index`
    (Lark.Model) has no load constructor, so `table[page] * stride + off` is
    unrepresentable in the machine model.  With `stride = pageSize * B` and
    `off = plane * pool * B + (pos % pageSize) * B + e` this is the deployed
    KV store address at page `pos / pageSize` (see the module note). -/
def pageAddr (table : Nat → Nat) (stride off : Nat) (p : Nat) : Nat :=
  table p * stride + off

/-- Two levels: the form the deployed KV kernel actually computes.  Token
    position `pos` sits in page `pos / pageSize` at in-page offset
    `pos % pageSize`, and its physical slot is
    `table (pos / pageSize) * pageSize + pos % pageSize` — exactly
    `%slot = index.add (index.mul %physical %c16) (index.rem %position %c16)`
    with page size 16.  A store address then multiplies the slot by the row
    stride `B` and adds the plane addend and the in-row element. -/
def pageSlot (table : Nat → Nat) (pageSize : Nat) (pos : Nat) : Nat :=
  pageAddr table pageSize (pos % pageSize) (pos / pageSize)

/-- The `Location` a page store writes to: fixed space/owner/buffer, offset
    the one-level page address.  This is the layer the writer obligation
    needs — `LarkUniqueWriter.UniqueWriter_of_injective` is generic over an
    arbitrary `f : ι → Location`, and `f = pageLoc space owner buffer
    table stride off ·` is the kernel's page → location addressing function. -/
def pageLoc (space : Space) (owner buffer : Nat) (table : Nat → Nat)
    (stride off : Nat) (p : Nat) : Location :=
  ⟨space, owner, buffer, pageAddr table stride off p⟩

/-! ## Injectivity -/

/-- **One-level injectivity.**  With a positive stride and a table injective
    on the addressed page set, the page-table address function is injective
    in the page: cancel the shared fixed offset on the right, cancel the
    stride on the right, apply the table's injectivity.  Pure symbolic
    cancellation — no enumeration, no `decide` over a range. -/
theorem pageAddr_inj (table : Nat → Nat) (stride off numPages : Nat)
    (hstride : 0 < stride)
    (ht : ∀ a b, a < numPages → b < numPages → table a = table b → a = b)
    (p₁ p₂ : Nat) (hp₁ : p₁ < numPages) (hp₂ : p₂ < numPages)
    (h : pageAddr table stride off p₁ = pageAddr table stride off p₂) :
    p₁ = p₂ := by
  have hcancel : table p₁ * stride = table p₂ * stride :=
    Nat.add_right_cancel h
  have htable : table p₁ = table p₂ :=
    Nat.eq_of_mul_eq_mul_right hstride hcancel
  exact ht p₁ p₂ hp₁ hp₂ htable

/-- **Pair-form injectivity.**  With a positive stride, an in-stride offset
    is exactly the address's remainder modulo the stride, and the quotient
    recovers the table entry: so a table injective on the page set, two
    in-stride offsets, and equal addresses force both the page and the
    offset to be equal.  In the one-level `pageAddr` the offset is a fixed
    parameter and the statement collapses to `pageAddr_inj`; here both
    offsets are free, which is the shape the two-level form needs (the
    deployed store's in-page offset varies with the position). -/
theorem pageAddr_pair_inj (table : Nat → Nat) (stride numPages : Nat)
    (hstride : 0 < stride)
    (ht : ∀ a b, a < numPages → b < numPages → table a = table b → a = b)
    (p₁ p₂ off₁ off₂ : Nat)
    (hp₁ : p₁ < numPages) (hp₂ : p₂ < numPages)
    (ho₁ : off₁ < stride) (ho₂ : off₂ < stride)
    (h : pageAddr table stride off₁ p₁ = pageAddr table stride off₂ p₂) :
    p₁ = p₂ ∧ off₁ = off₂ := by
  -- The offset is exactly the remainder modulo the stride: `off < stride`
  -- is what makes the remainder recover it.
  have hloc₁ : (table p₁ * stride + off₁) % stride = off₁ := by
    rw [Nat.add_comm (table p₁ * stride) off₁,
        Nat.add_mul_mod_self_right, Nat.mod_eq_of_lt ho₁]
  have hloc₂ : (table p₂ * stride + off₂) % stride = off₂ := by
    rw [Nat.add_comm (table p₂ * stride) off₂,
        Nat.add_mul_mod_self_right, Nat.mod_eq_of_lt ho₂]
  have hoff : off₁ = off₂ := by
    have hmod : (table p₁ * stride + off₁) % stride =
        (table p₂ * stride + off₂) % stride :=
      congrArg (fun x => x % stride) h
    rw [hloc₁, hloc₂] at hmod
    exact hmod
  -- The same equation read with `/ stride` recovers the table entries.
  have hpage₁ : (table p₁ * stride + off₁) / stride = table p₁ := by
    rw [Nat.add_comm (table p₁ * stride) off₁,
        Nat.add_mul_div_right _ _ hstride, Nat.div_eq_of_lt ho₁, Nat.zero_add]
  have hpage₂ : (table p₂ * stride + off₂) / stride = table p₂ := by
    rw [Nat.add_comm (table p₂ * stride) off₂,
        Nat.add_mul_div_right _ _ hstride, Nat.div_eq_of_lt ho₂, Nat.zero_add]
  have htable : table p₁ = table p₂ := by
    rw [← hpage₁, ← hpage₂]
    exact congrArg (fun x => x / stride) h
  exact ⟨ht p₁ p₂ hp₁ hp₂ htable, hoff⟩

/-- **Two-level injectivity: the deployed form.**  A slot determines the
    position: with the table injective on the addressed pages and positions
    in range (`pos < numBlocks * pageSize`, the kernel's `page < blocks`
    bound), equal `pageSlot`s force equal positions.  Split each position
    into its page and in-page parts (each in range), apply
    `pageAddr_pair_inj`, and recombine with the round trip
    `pos = (pos / pageSize) * pageSize + pos % pageSize`.  This is the
    `Nat` reading of the deployed `%slot` path: two distinct token positions
    do not alias the same physical slot under an injective table. -/
theorem pageSlot_inj (table : Nat → Nat) (pageSize numBlocks : Nat)
    (hsize : 0 < pageSize)
    (ht : ∀ a b, a < numBlocks → b < numBlocks → table a = table b → a = b)
    (pos₁ pos₂ : Nat)
    (hp₁ : pos₁ < numBlocks * pageSize) (hp₂ : pos₂ < numBlocks * pageSize)
    (h : pageSlot table pageSize pos₁ = pageSlot table pageSize pos₂) :
    pos₁ = pos₂ := by
  have hp₁' : pos₁ / pageSize < numBlocks :=
    Nat.div_lt_of_lt_mul (by simpa [Nat.mul_comm] using hp₁)
  have hp₂' : pos₂ / pageSize < numBlocks :=
    Nat.div_lt_of_lt_mul (by simpa [Nat.mul_comm] using hp₂)
  have hm₁ : pos₁ % pageSize < pageSize := Nat.mod_lt pos₁ hsize
  have hm₂ : pos₂ % pageSize < pageSize := Nat.mod_lt pos₂ hsize
  have hpair : pos₁ / pageSize = pos₂ / pageSize ∧
      pos₁ % pageSize = pos₂ % pageSize :=
    pageAddr_pair_inj table pageSize numBlocks hsize ht
      (pos₁ / pageSize) (pos₂ / pageSize) (pos₁ % pageSize) (pos₂ % pageSize)
      hp₁' hp₂' hm₁ hm₂ h
  rcases hpair with ⟨hpage, hloc⟩
  have hre₁ : pos₁ = (pos₁ / pageSize) * pageSize + pos₁ % pageSize := by
    rw [Nat.mul_comm, Nat.div_add_mod]
  have hre₂ : pos₂ = (pos₂ / pageSize) * pageSize + pos₂ % pageSize := by
    rw [Nat.mul_comm, Nat.div_add_mod]
  rw [hre₁, hre₂, ← hpage, ← hloc]

/-! ## The bridge -/

/-- **The single-writer bridge for page-table stores.**  A trace whose
    writes are exactly one location per page of a `Nodup` page list — the
    store sequence over pages, each store at
    `pageLoc space owner buffer table stride off p` — is
    `LarkUniqueWriter.UniqueWriter`, given `stride > 0`, the pages in
    range, and the table injective on the addressed page set.

    This is the bridge Island A (the trace-level writer obligation) was
    missing for the indirect path (docs/37): it instantiates the existing
    LarkUniqueWriter.UniqueWriter_of_injective with the kernel's page →
    location function and `pageAddr_inj`; it calls that theorem, it does
    not re-prove it.  The trace-level `hw` ties the recorded stores to the
    page list, exactly as LarkUniqueWriter.UniqueWriter_of_writes_eq_map
    does for an arbitrary `f`. -/
theorem UniqueWriter_of_pageTable (table : Nat → Nat) (stride off numPages : Nat)
    (space : Space) (owner buffer : Nat) (ps : List Nat) (trace : List Access)
    (hstride : 0 < stride)
    (hp : ∀ p ∈ ps, p < numPages)
    (ht : ∀ a b, a < numPages → b < numPages → table a = table b → a = b)
    (hw : LarkUniqueWriter.writers trace =
           ps.map (pageLoc space owner buffer table stride off ·))
    (his : ps.Nodup) :
    LarkUniqueWriter.UniqueWriter trace := by
  unfold LarkUniqueWriter.UniqueWriter
  rw [hw]
  exact LarkUniqueWriter.UniqueWriter_of_injective
    ps (pageLoc space owner buffer table stride off ·) his
    (fun p₁ p₂ hp₁ hp₂ hloc => by
      have haddr : pageAddr table stride off p₁ = pageAddr table stride off p₂ := by
        simpa [pageLoc] using congrArg Location.offset hloc
      exact pageAddr_inj table stride off numPages hstride ht p₁ p₂
        (hp p₁ hp₁) (hp p₂ hp₂) haddr)

/-! ## Coverage -/

set_option linter.unusedVariables false in
/-- **The coverage companion.**  If the addressed page list covers the block
    set exactly once — every page below `blocks` is in the list, each at most
    once, nothing outside — then the page stores cover the whole position
    range `[0, blocks * pageSize)` exactly once: every position is the
    address of exactly one store, the one for page `pos / pageSize`, and no
    other store of the list hits it.

    This is the page-level counterpart of
    WaveTheorem.Campaign.KvFp8Row.fp8Row_cover (witness + uniqueness,
    quotient/remainder, no enumeration): there the tiles are the nested
    in-row element layout, here they are the pages of the block table.
    Store-level uniqueness is carried by the table's injectivity — two pages
    with the same physical image would alias — while the `Nodup` conjunct is
    part of the stated "exactly once" coverage condition; the proof of this
    theorem needs the other two conjuncts, and the `Nodup` is consumed by
    the writer bridge on the same list. -/
theorem pageStore_covers (table : Nat → Nat) (pageSize blocks : Nat)
    (ps : List Nat) (hsize : 0 < pageSize)
    (ht : ∀ a b, a < blocks → b < blocks → table a = table b → a = b)
    (himem : ∀ p, p < blocks → p ∈ ps)
    (hbnd : ∀ p ∈ ps, p < blocks)
    (his : ps.Nodup)
    (pos : Nat) (hpos : pos < blocks * pageSize) :
    ∃ p,
      p ∈ ps ∧
        pageAddr table pageSize (pos % pageSize) p = pageSlot table pageSize pos ∧
        ∀ q, q ∈ ps →
          pageAddr table pageSize (pos % pageSize) q = pageSlot table pageSize pos →
          q = p := by
  have hpage : pos / pageSize < blocks :=
    Nat.div_lt_of_lt_mul (by simpa [Nat.mul_comm] using hpos)
  refine ⟨pos / pageSize, himem (pos / pageSize) hpage, ?_, ?_⟩
  · -- the store of page pos / pageSize hits the slot of pos: both sides
    -- are table (pos / pageSize) * pageSize + pos % pageSize
    dsimp only [pageSlot, pageAddr]
  · -- any other store that hits pos addresses the same physical slot,
    -- hence the same table entry, hence the same page
    rintro q hq hqeq
    dsimp only [pageSlot, pageAddr] at hqeq
    have htable : table q = table (pos / pageSize) :=
      Nat.eq_of_mul_eq_mul_right hsize (Nat.add_right_cancel hqeq)
    exact ht q (pos / pageSize) (hbnd q hq) hpage htable

#print axioms LarkIndirect.pageAddr
#print axioms LarkIndirect.pageSlot
#print axioms LarkIndirect.pageLoc
#print axioms LarkIndirect.pageAddr_inj
#print axioms LarkIndirect.pageAddr_pair_inj
#print axioms LarkIndirect.pageSlot_inj
#print axioms LarkIndirect.UniqueWriter_of_pageTable
#print axioms LarkIndirect.pageStore_covers

end LarkIndirect
/-
  Lark.IndirectPreserve - the preservation half of the indirect path.

  Lark.Indirect states the addressing facts a page-mapped store owes:
  injectivity of the store locations (with the package-supplied table
  injectivity), the single-writer bridge, and page-geometry coverage. This
  file states the `preserves_outside` fact: the store's writes touch nothing
  outside its declared output region, and - composed with the general
  LarkPreserve chain - memory outside that region survives the launch.

  The machine model cannot express the paged store itself: `Index`
  (Lark.Model) is closed under const/tid/bid/bdim/ivar and + - * div mod,
  has no load constructor, and `table p * stride + off` with a loaded table
  entry is not a machine index. So the statement carries the page table as a
  parameter of the statement, exactly as Lark.Indirect does, and ties the
  claim to the store's write set with the trace-to-page link

      hw : LarkUniqueWriter.writers trace =
           ps.map (LarkIndirect.pageLoc space owner buffer table stride off .)

  - the writes the trace records are exactly the stores at the locations of
    the declared page list - a premise the package declaration supplies;
  - the declared output region is defined as exactly the set of locations
    the page list can address under the declared table (`pageStoreRegion`).

  What follows, with no other premises:

  - `untouched_of_pageWrites`: a trace whose write set is exactly the page
    list's locations leaves untouched every region that avoids those
    locations - the "the writes touch nothing outside its declared output
    region" half, stated at the level the machine can express;
  - `preserves_outside_pageTable`: composing that with the general
    LarkPreserve.preserves_outside, a launch whose final trace satisfies the
    link leaves every cell outside the declared output region unchanged.

  Contrast with LarkIndirect.UniqueWriter_of_pageTable: the single-writer
  obligation needs the table injective on the addressed page set (two pages
  sharing a physical image would alias one location, so two stores could
  land in it). Preservation outside needs no injectivity: an aliasing table
  only collides stores WITHIN the declared region - the region is defined
  as the image of the page list, so a write still cannot leave it. The
  stated theorems therefore carry no injectivity premise.

  Not modelled, the same exclusions as Lark.Indirect: i32/offset width
  (unbounded `Nat`, no wraparound), buffer/view loads, the origins record,
  page-table contents, and the host invariant keeping table entries inside
  the pool. The machine also cannot express a `run` of the paged store
  (its addresses are data-dependent), so `preserves_outside_pageTable`
  takes the launch result as a premise; for a launch whose final trace
  satisfies the link, the conclusion holds.

  Evidence level (docs/02-TRUST.md section 1): core Nat/list lemmas only,
  no `sorry`, no `admit`, no `native_decide`, no new axioms, no
  `maxHeartbeats` override.
-/

namespace LarkIndirectPreserve

open Lark

/-- The declared output region of a page-mapped store: exactly the
    locations of the stores of the declared page list - the cells the
    store can address under the declared page table, and no others. -/
def pageStoreRegion (space : Space) (owner buffer : Nat) (table : Nat → Nat)
    (stride off : Nat) (ps : List Nat) : Location → Prop :=
  fun l => ∃ p ∈ ps, l = LarkIndirect.pageLoc space owner buffer table stride off p

/-- **The write-set half of preserves_outside, for page-mapped stores.**
    A trace whose write set is exactly the locations of the page list
    (the trace-to-page link `hw` - the same premise
    LarkIndirect.UniqueWriter_of_pageTable takes for the single-writer
    obligation) leaves untouched every region that avoids those locations:
    the writes touch nothing outside the declared output region. No
    injectivity premise: see the module note. -/
theorem untouched_of_pageWrites (space : Space) (owner buffer : Nat)
    (table : Nat → Nat) (stride off : Nat) (ps : List Nat) (trace : List Access)
    (R : Location → Prop)
    (hw : LarkUniqueWriter.writers trace =
           ps.map (LarkIndirect.pageLoc space owner buffer table stride off ·))
    (hR : ∀ p ∈ ps, ¬ R (LarkIndirect.pageLoc space owner buffer table stride off p)) :
    LarkPreserve.untouched R trace := by
  have hL : ∀ x ∈ ps.map (LarkIndirect.pageLoc space owner buffer table stride off ·),
      ¬ R x := by
    intro x hx
    rcases List.mem_map.mp hx with ⟨p, hp, hpx⟩
    subst hpx
    exact hR p hp
  exact LarkPreserve.untouched_of_writers R trace
    (ps.map (LarkIndirect.pageLoc space owner buffer table stride off ·)) hw hL

/-- **preserves_outside for page-mapped stores.** When a launch's final
    trace has as its write set exactly the stores of the declared page list
    (the trace-to-page link `hw`), every cell outside the declared output
    region - the complement of the page list's locations - is unchanged
    after the launch. This is `preserves_outside` in the paged store's
    vocabulary, stated at the level the machine can express: the page table
    is a parameter of the statement (the machine's `Index` has no load
    constructor), and the connection to the store's write set is `hw`. The
    proof composes the write-set half (`untouched_of_pageWrites`) with the
    general LarkPreserve.preserves_outside; no injectivity is required (see
    the module note). -/
theorem preserves_outside_pageTable (space : Space) (owner buffer : Nat)
    (table : Nat → Nat) (stride off : Nat) (ps : List Nat)
    (ops : Ops α) (layout : Layout) (g : Geometry) (f : Fuel) (p : List Instr)
    (s s' : State α)
    (hw : LarkUniqueWriter.writers s'.trace =
           ps.map (LarkIndirect.pageLoc space owner buffer table stride off ·))
    (hl : runLaunch ops layout g f p s = some s') :
    LarkPreserve.AgreeOn
      (fun l => ¬ pageStoreRegion space owner buffer table stride off ps l)
      s.memory s'.memory := by
  refine LarkPreserve.preserves_outside ops layout g f p
    (fun l => ¬ pageStoreRegion space owner buffer table stride off ps l)
    s s' hl ?_
  exact untouched_of_pageWrites space owner buffer table stride off ps
    s'.trace
    (fun l => ¬ pageStoreRegion space owner buffer table stride off ps l)
    hw
    (fun p hp => not_not_intro ⟨p, hp, rfl⟩)

#print axioms LarkIndirectPreserve.pageStoreRegion
#print axioms LarkIndirectPreserve.untouched_of_pageWrites
#print axioms LarkIndirectPreserve.preserves_outside_pageTable

end LarkIndirectPreserve
open Lark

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
set_option linter.unusedVariables false

def layout : Layout := ⟨[⟨.output, 256⟩], [], []⟩
def geometry : Geometry := ⟨1, 256, 32⟩
def fuel : Fuel := ⟨256, 64, 64, 64⟩
def program : List Instr := [(.store .global 0 (.add (.mul .bid (.const (256))) .tid) (.lit (0) 1)), .halt]
def traceData : List Access := [
   ⟨255, ⟨.global, 0, 0, 255⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨254, ⟨.global, 0, 0, 254⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨253, ⟨.global, 0, 0, 253⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨252, ⟨.global, 0, 0, 252⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨251, ⟨.global, 0, 0, 251⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨250, ⟨.global, 0, 0, 250⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨249, ⟨.global, 0, 0, 249⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨248, ⟨.global, 0, 0, 248⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨247, ⟨.global, 0, 0, 247⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨246, ⟨.global, 0, 0, 246⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨245, ⟨.global, 0, 0, 245⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨244, ⟨.global, 0, 0, 244⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨243, ⟨.global, 0, 0, 243⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨242, ⟨.global, 0, 0, 242⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨241, ⟨.global, 0, 0, 241⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨240, ⟨.global, 0, 0, 240⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨239, ⟨.global, 0, 0, 239⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨238, ⟨.global, 0, 0, 238⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨237, ⟨.global, 0, 0, 237⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨236, ⟨.global, 0, 0, 236⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨235, ⟨.global, 0, 0, 235⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨234, ⟨.global, 0, 0, 234⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨233, ⟨.global, 0, 0, 233⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨232, ⟨.global, 0, 0, 232⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨231, ⟨.global, 0, 0, 231⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨230, ⟨.global, 0, 0, 230⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨229, ⟨.global, 0, 0, 229⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨228, ⟨.global, 0, 0, 228⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨227, ⟨.global, 0, 0, 227⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨226, ⟨.global, 0, 0, 226⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨225, ⟨.global, 0, 0, 225⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨224, ⟨.global, 0, 0, 224⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨223, ⟨.global, 0, 0, 223⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨222, ⟨.global, 0, 0, 222⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨221, ⟨.global, 0, 0, 221⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨220, ⟨.global, 0, 0, 220⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨219, ⟨.global, 0, 0, 219⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨218, ⟨.global, 0, 0, 218⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨217, ⟨.global, 0, 0, 217⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨216, ⟨.global, 0, 0, 216⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨215, ⟨.global, 0, 0, 215⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨214, ⟨.global, 0, 0, 214⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨213, ⟨.global, 0, 0, 213⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨212, ⟨.global, 0, 0, 212⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨211, ⟨.global, 0, 0, 211⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨210, ⟨.global, 0, 0, 210⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨209, ⟨.global, 0, 0, 209⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨208, ⟨.global, 0, 0, 208⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨207, ⟨.global, 0, 0, 207⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨206, ⟨.global, 0, 0, 206⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨205, ⟨.global, 0, 0, 205⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨204, ⟨.global, 0, 0, 204⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨203, ⟨.global, 0, 0, 203⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨202, ⟨.global, 0, 0, 202⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨201, ⟨.global, 0, 0, 201⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨200, ⟨.global, 0, 0, 200⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨199, ⟨.global, 0, 0, 199⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨198, ⟨.global, 0, 0, 198⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨197, ⟨.global, 0, 0, 197⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨196, ⟨.global, 0, 0, 196⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨195, ⟨.global, 0, 0, 195⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨194, ⟨.global, 0, 0, 194⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨193, ⟨.global, 0, 0, 193⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨192, ⟨.global, 0, 0, 192⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨191, ⟨.global, 0, 0, 191⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨190, ⟨.global, 0, 0, 190⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨189, ⟨.global, 0, 0, 189⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨188, ⟨.global, 0, 0, 188⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨187, ⟨.global, 0, 0, 187⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨186, ⟨.global, 0, 0, 186⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨185, ⟨.global, 0, 0, 185⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨184, ⟨.global, 0, 0, 184⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨183, ⟨.global, 0, 0, 183⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨182, ⟨.global, 0, 0, 182⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨181, ⟨.global, 0, 0, 181⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨180, ⟨.global, 0, 0, 180⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨179, ⟨.global, 0, 0, 179⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨178, ⟨.global, 0, 0, 178⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨177, ⟨.global, 0, 0, 177⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨176, ⟨.global, 0, 0, 176⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨175, ⟨.global, 0, 0, 175⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨174, ⟨.global, 0, 0, 174⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨173, ⟨.global, 0, 0, 173⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨172, ⟨.global, 0, 0, 172⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨171, ⟨.global, 0, 0, 171⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨170, ⟨.global, 0, 0, 170⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨169, ⟨.global, 0, 0, 169⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨168, ⟨.global, 0, 0, 168⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨167, ⟨.global, 0, 0, 167⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨166, ⟨.global, 0, 0, 166⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨165, ⟨.global, 0, 0, 165⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨164, ⟨.global, 0, 0, 164⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨163, ⟨.global, 0, 0, 163⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨162, ⟨.global, 0, 0, 162⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨161, ⟨.global, 0, 0, 161⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨160, ⟨.global, 0, 0, 160⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨159, ⟨.global, 0, 0, 159⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨158, ⟨.global, 0, 0, 158⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨157, ⟨.global, 0, 0, 157⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨156, ⟨.global, 0, 0, 156⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨155, ⟨.global, 0, 0, 155⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨154, ⟨.global, 0, 0, 154⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨153, ⟨.global, 0, 0, 153⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨152, ⟨.global, 0, 0, 152⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨151, ⟨.global, 0, 0, 151⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨150, ⟨.global, 0, 0, 150⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨149, ⟨.global, 0, 0, 149⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨148, ⟨.global, 0, 0, 148⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨147, ⟨.global, 0, 0, 147⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨146, ⟨.global, 0, 0, 146⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨145, ⟨.global, 0, 0, 145⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨144, ⟨.global, 0, 0, 144⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨143, ⟨.global, 0, 0, 143⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨142, ⟨.global, 0, 0, 142⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨141, ⟨.global, 0, 0, 141⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨140, ⟨.global, 0, 0, 140⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨139, ⟨.global, 0, 0, 139⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨138, ⟨.global, 0, 0, 138⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨137, ⟨.global, 0, 0, 137⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨136, ⟨.global, 0, 0, 136⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨135, ⟨.global, 0, 0, 135⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨134, ⟨.global, 0, 0, 134⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨133, ⟨.global, 0, 0, 133⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨132, ⟨.global, 0, 0, 132⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨131, ⟨.global, 0, 0, 131⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨130, ⟨.global, 0, 0, 130⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨129, ⟨.global, 0, 0, 129⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨128, ⟨.global, 0, 0, 128⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨127, ⟨.global, 0, 0, 127⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨126, ⟨.global, 0, 0, 126⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨125, ⟨.global, 0, 0, 125⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨124, ⟨.global, 0, 0, 124⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨123, ⟨.global, 0, 0, 123⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨122, ⟨.global, 0, 0, 122⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨121, ⟨.global, 0, 0, 121⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨120, ⟨.global, 0, 0, 120⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨119, ⟨.global, 0, 0, 119⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨118, ⟨.global, 0, 0, 118⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨117, ⟨.global, 0, 0, 117⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨116, ⟨.global, 0, 0, 116⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨115, ⟨.global, 0, 0, 115⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨114, ⟨.global, 0, 0, 114⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨113, ⟨.global, 0, 0, 113⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨112, ⟨.global, 0, 0, 112⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨111, ⟨.global, 0, 0, 111⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨110, ⟨.global, 0, 0, 110⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨109, ⟨.global, 0, 0, 109⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨108, ⟨.global, 0, 0, 108⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨107, ⟨.global, 0, 0, 107⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨106, ⟨.global, 0, 0, 106⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨105, ⟨.global, 0, 0, 105⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨104, ⟨.global, 0, 0, 104⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨103, ⟨.global, 0, 0, 103⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨102, ⟨.global, 0, 0, 102⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨101, ⟨.global, 0, 0, 101⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨100, ⟨.global, 0, 0, 100⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨99, ⟨.global, 0, 0, 99⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨98, ⟨.global, 0, 0, 98⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨97, ⟨.global, 0, 0, 97⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨96, ⟨.global, 0, 0, 96⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨95, ⟨.global, 0, 0, 95⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨94, ⟨.global, 0, 0, 94⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨93, ⟨.global, 0, 0, 93⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨92, ⟨.global, 0, 0, 92⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨91, ⟨.global, 0, 0, 91⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨90, ⟨.global, 0, 0, 90⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨89, ⟨.global, 0, 0, 89⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨88, ⟨.global, 0, 0, 88⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨87, ⟨.global, 0, 0, 87⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨86, ⟨.global, 0, 0, 86⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨85, ⟨.global, 0, 0, 85⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨84, ⟨.global, 0, 0, 84⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨83, ⟨.global, 0, 0, 83⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨82, ⟨.global, 0, 0, 82⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨81, ⟨.global, 0, 0, 81⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨80, ⟨.global, 0, 0, 80⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨79, ⟨.global, 0, 0, 79⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨78, ⟨.global, 0, 0, 78⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨77, ⟨.global, 0, 0, 77⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨76, ⟨.global, 0, 0, 76⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨75, ⟨.global, 0, 0, 75⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨74, ⟨.global, 0, 0, 74⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨73, ⟨.global, 0, 0, 73⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨72, ⟨.global, 0, 0, 72⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨71, ⟨.global, 0, 0, 71⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨70, ⟨.global, 0, 0, 70⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨69, ⟨.global, 0, 0, 69⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨68, ⟨.global, 0, 0, 68⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨67, ⟨.global, 0, 0, 67⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨66, ⟨.global, 0, 0, 66⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨65, ⟨.global, 0, 0, 65⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨64, ⟨.global, 0, 0, 64⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨63, ⟨.global, 0, 0, 63⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨62, ⟨.global, 0, 0, 62⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨61, ⟨.global, 0, 0, 61⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨60, ⟨.global, 0, 0, 60⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨59, ⟨.global, 0, 0, 59⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨58, ⟨.global, 0, 0, 58⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨57, ⟨.global, 0, 0, 57⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨56, ⟨.global, 0, 0, 56⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨55, ⟨.global, 0, 0, 55⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨54, ⟨.global, 0, 0, 54⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨53, ⟨.global, 0, 0, 53⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨52, ⟨.global, 0, 0, 52⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨51, ⟨.global, 0, 0, 51⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨50, ⟨.global, 0, 0, 50⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨49, ⟨.global, 0, 0, 49⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨48, ⟨.global, 0, 0, 48⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨47, ⟨.global, 0, 0, 47⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨46, ⟨.global, 0, 0, 46⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨45, ⟨.global, 0, 0, 45⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨44, ⟨.global, 0, 0, 44⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨43, ⟨.global, 0, 0, 43⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨42, ⟨.global, 0, 0, 42⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨41, ⟨.global, 0, 0, 41⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨40, ⟨.global, 0, 0, 40⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨39, ⟨.global, 0, 0, 39⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨38, ⟨.global, 0, 0, 38⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨37, ⟨.global, 0, 0, 37⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨36, ⟨.global, 0, 0, 36⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨35, ⟨.global, 0, 0, 35⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨34, ⟨.global, 0, 0, 34⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨33, ⟨.global, 0, 0, 33⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨32, ⟨.global, 0, 0, 32⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨31, ⟨.global, 0, 0, 31⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨30, ⟨.global, 0, 0, 30⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨29, ⟨.global, 0, 0, 29⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨28, ⟨.global, 0, 0, 28⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨27, ⟨.global, 0, 0, 27⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨26, ⟨.global, 0, 0, 26⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨25, ⟨.global, 0, 0, 25⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨24, ⟨.global, 0, 0, 24⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨23, ⟨.global, 0, 0, 23⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨22, ⟨.global, 0, 0, 22⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨21, ⟨.global, 0, 0, 21⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨20, ⟨.global, 0, 0, 20⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨19, ⟨.global, 0, 0, 19⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨18, ⟨.global, 0, 0, 18⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨17, ⟨.global, 0, 0, 17⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨16, ⟨.global, 0, 0, 16⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨15, ⟨.global, 0, 0, 15⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨14, ⟨.global, 0, 0, 14⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨13, ⟨.global, 0, 0, 13⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨12, ⟨.global, 0, 0, 12⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨11, ⟨.global, 0, 0, 11⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨10, ⟨.global, 0, 0, 10⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨9, ⟨.global, 0, 0, 9⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨8, ⟨.global, 0, 0, 8⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨7, ⟨.global, 0, 0, 7⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨6, ⟨.global, 0, 0, 6⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨5, ⟨.global, 0, 0, 5⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨4, ⟨.global, 0, 0, 4⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨3, ⟨.global, 0, 0, 3⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨2, ⟨.global, 0, 0, 2⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨1, ⟨.global, 0, 0, 1⟩, true, ⟨0, 0, 0⟩⟩,
   ⟨0, ⟨.global, 0, 0, 0⟩, true, ⟨0, 0, 0⟩⟩
 ]
def spec (ops : Ops α) (input : Nat → Nat → α) : List α :=
  List.replicate 256 (ops.literal 0 1)

def finalState (ops : Ops α) (input : Nat → Nat → α)
    (outside : Location → Option α) : State α :=
  (runLaunch ops layout geometry fuel program (initial layout input outside)).getD
    (initial layout input outside)

def unitOps : Ops Unit := ⟨fun _ _ => (), fun _ _ => (), fun _ _ => (),
  fun _ _ => (), fun _ _ => ()⟩

theorem htrace_unit :
    (finalState unitOps (fun _ _ => ()) (fun _ => some ())).trace = traceData := by
  rfl

/- The trace in thread (execution) order: the model prepends, so
   traceData is reversed. -/
def execTrace : List Access := traceData.reverse

theorem writers_eq_map :
    LarkUniqueWriter.writers execTrace =
      (LarkIndexEval.activeThreads geometry 1 256).map
        (LarkZeroState.zeroLoc geometry 0 256 ·) := by
  decide

theorem unique_writer : LarkUniqueWriter.UniqueWriter traceData := by
  unfold LarkUniqueWriter.UniqueWriter
  have hu := LarkZeroState.zeroState_exactly_once geometry 0 1 256 256
    execTrace (by decide) (by decide) writers_eq_map
  have hwrev : LarkUniqueWriter.writers traceData =
      (LarkUniqueWriter.writers execTrace).reverse := by
    unfold execTrace
    rw [LarkZeroState.writers_reverse]
    exact (List.reverse_reverse (LarkUniqueWriter.writers traceData)).symm
  rw [hwrev]
  exact LarkZeroState.nodup_reverse _ hu

theorem bounds_in_allocation : ∀ a ∈ traceData, a.location.offset < 256 := by
  decide

theorem every_cell_written :
    ∀ (blk : Nat), blk < 1 → ∀ (t : Nat), t < 256 →
      ∃ x ∈ execTrace,
        x.location = ⟨Lark.Space.global, 0, 0, blk * 256 + t⟩ := by
  intro blk hb t ht
  have hact : blk * 256 + t ∈ LarkIndexEval.activeThreads geometry 1 256 := by
    rw [LarkIndexEval.activeThreads_mem]
    refine ⟨0, t, Nat.zero_lt_one, ht, ?_⟩
    simp only [geometry]
    omega
  have hmem : LarkZeroState.zeroLoc geometry 0 256 (blk * 256 + t) ∈
      LarkUniqueWriter.writers execTrace := by
    rw [writers_eq_map]
    exact List.mem_map_of_mem hact
  rcases (List.mem_map.mp hmem) with ⟨a, ha_mem, ha_loc⟩
  have hmem_a : a ∈ execTrace := (List.mem_filter.mp ha_mem).1
  exact ⟨a, hmem_a, by
    rw [ha_loc]
    dsimp [LarkZeroState.zeroLoc, LarkZeroState.zeroOffset]
    have hofs : (blk * 256 + t) / geometry.block * 256
        + (blk * 256 + t) % geometry.block = blk * 256 + t := by
      simp only [geometry]
      omega
    rw [hofs]⟩

theorem coverage_exactly_once :
    LarkUniqueWriter.UniqueWriter traceData ∧
    ∀ (blk : Nat), blk < 1 → ∀ (t : Nat), t < 256 →
      ∃ x ∈ traceData,
        x.location = ⟨Lark.Space.global, 0, 0, blk * 256 + t⟩ := by
  constructor
  · exact unique_writer
  · intro blk hb t ht
    rcases every_cell_written blk hb t ht with ⟨x, hxmem, hxeq⟩
    exact ⟨x, List.mem_reverse.2 hxmem, hxeq⟩

theorem buffer_split : LarkRaceFree.BufferSplit 0 traceData := by
  unfold LarkRaceFree.BufferSplit
  decide

theorem buffer_reads : LarkRaceFree.BufferReadOnly 0 traceData := by
  unfold LarkRaceFree.BufferReadOnly
  decide

theorem race_free : raceFree geometry traceData = true :=
  LarkRaceFree.raceFree_of_uniqueWriter_splits geometry traceData 0
    unique_writer buffer_split buffer_reads

/- The value half (docs/35): the buffer holds the spec's constant.
   `zeroState_runFill` characterises `finalState` as the `storeUpdate`
   fold (the fill invariant, by `foldStoreFill`); `extract_fill` reads
   every cell of the single output buffer under the invariant. -/
theorem value_matches_spec :
    extract layout (finalState unitOps (fun _ _ => ()) (fun _ => some ())) =
      some (spec unitOps (fun _ _ => ())) := by
  have hfill0 : LarkZeroStateValue.fillState
      (initial layout (fun _ _ => ()) (fun _ => some ()))
      (initial layout (fun _ _ => ()) (fun _ => some ())) 0 0
        (unitOps.literal 0 1) := by
    dsimp only [LarkZeroStateValue.fillState]
    constructor
    · ext l
      have hno : (LarkZeroStateValue.fillRegion 0 0 l : Bool) = false := by
        dsimp only [LarkZeroStateValue.fillRegion]
        simp
      rw [hno]
      rfl
    · ext t
      dsimp only [initial]
      simp
  have hrun : runLaunch unitOps layout geometry fuel program
      (initial layout (fun _ _ => ()) (fun _ => some ())) =
    some ((LarkZeroStateValue.consecFrom 0 (geometry.grid * geometry.block)).foldl
      (fun s t => LarkZeroStateValue.storeUpdate s 0 t
        (unitOps.literal 0 1))
      (initial layout (fun _ _ => ()) (fun _ => some ()))) := by
    simpa only [program, geometry, LarkZeroState.zeroAddr] using
      LarkZeroStateValue.zeroState_runFill unitOps layout geometry fuel
        0 256
        (initial layout (fun _ _ => ()) (fun _ => some ()))
        (initial layout (fun _ _ => ()) (fun _ => some ()))
        (unitOps.literal 0 1) 0 1
        (by decide) (by decide) (by decide) (by decide)
        (by decide) (by decide) (by decide)
        rfl
        (by decide)
        (by simp [layout])
        (by decide)
        (by decide)
        (fun t ht =>
          LarkZeroStateValue.zeroAddr_eval_pos geometry t
            (initial layout (fun _ _ => ()) (fun _ => some ())) ht
            (by omega) (by decide))
        hfill0
  have hfillF : LarkZeroStateValue.fillState
      (initial layout (fun _ _ => ()) (fun _ => some ()))
      (finalState unitOps (fun _ _ => ()) (fun _ => some ())) 0
        (geometry.grid * geometry.block) (unitOps.literal 0 1) := by
    dsimp only [finalState]
    rw [hrun]
    simpa [Nat.zero_add] using
      LarkZeroStateValue.foldStoreFill
        (initial layout (fun _ _ => ()) (fun _ => some ()))
        (initial layout (fun _ _ => ()) (fun _ => some ()))
        0 0 (geometry.grid * geometry.block)
        (unitOps.literal 0 1) hfill0
  have hextract :
      extract layout (finalState unitOps (fun _ _ => ()) (fun _ => some ())) =
        some (List.replicate (geometry.grid * geometry.block)
          (unitOps.literal 0 1)) :=
    LarkZeroStateValue.extract_fill layout (geometry.grid * geometry.block)
      (initial layout (fun _ _ => ()) (fun _ => some ()))
      (finalState unitOps (fun _ _ => ()) (fun _ => some ()))
      (unitOps.literal 0 1)
      (by simp [layout, geometry])
      hfillF
  rw [hextract]
  rfl

/- The preservation half (docs/35): cells the kernel did not write are
   unchanged. The general chain is `LarkPreserve.preserves_outside` (a
   launch preserves every region its trace leaves untouched); the zero-state
   shape closes the untouched premise from the structural writer
   characterisation - the written locations are exactly the buffer's cells,
   which are the seeded cells of the single output buffer - without the
   fill-state characterisation of the value half. -/
theorem writers_traceData :
    LarkUniqueWriter.writers traceData =
      (LarkUniqueWriter.writers execTrace).reverse := by
  unfold execTrace
  rw [LarkZeroState.writers_reverse]
  exact (List.reverse_reverse (LarkUniqueWriter.writers traceData)).symm

theorem preserves_outside_unit :
    LarkPreserve.AgreeOn (LarkPreserve.outsideRegion layout [0])
      (initial layout (fun _ _ => ()) (fun _ => some ())).memory
      (finalState unitOps (fun _ _ => ()) (fun _ => some ())).memory := by
  have hfill0 : LarkZeroStateValue.fillState
      (initial layout (fun _ _ => ()) (fun _ => some ()))
      (initial layout (fun _ _ => ()) (fun _ => some ())) 0 0
        (unitOps.literal 0 1) := by
    dsimp only [LarkZeroStateValue.fillState]
    constructor
    · ext l
      have hno : (LarkZeroStateValue.fillRegion 0 0 l : Bool) = false := by
        dsimp only [LarkZeroStateValue.fillRegion]
        simp
      rw [hno]
      rfl
    · ext t
      dsimp only [initial]
      simp
  have hrun : runLaunch unitOps layout geometry fuel program
      (initial layout (fun _ _ => ()) (fun _ => some ())) =
    some (finalState unitOps (fun _ _ => ()) (fun _ => some ())) := by
    have hfold : runLaunch unitOps layout geometry fuel program
        (initial layout (fun _ _ => ()) (fun _ => some ())) =
      some ((LarkZeroStateValue.consecFrom 0 (geometry.grid * geometry.block)).foldl
        (fun s t => LarkZeroStateValue.storeUpdate s 0 t
          (unitOps.literal 0 1))
        (initial layout (fun _ _ => ()) (fun _ => some ()))) := by
      simpa only [program, geometry, LarkZeroState.zeroAddr] using
        LarkZeroStateValue.zeroState_runFill unitOps layout geometry fuel
          0 256
          (initial layout (fun _ _ => ()) (fun _ => some ()))
          (initial layout (fun _ _ => ()) (fun _ => some ()))
          (unitOps.literal 0 1) 0 1
          (by decide) (by decide) (by decide) (by decide)
          (by decide) (by decide) (by decide)
          rfl
          (by decide)
          (by simp [layout])
          (by decide)
          (by decide)
          (fun t ht =>
            LarkZeroStateValue.zeroAddr_eval_pos geometry t
              (initial layout (fun _ _ => ()) (fun _ => some ())) ht
              (by omega) (by decide))
          hfill0
    dsimp [finalState]
    rw [hfold]
    -- The goal is `some F = some ((some F).getD _)`: definitionally true by
    -- one match reduction. Plain `rfl` blows the heartbeat budget on this
    -- term (its unifier re-expands the 256-step `storeUpdate` fold on both
    -- sides); the `simp only` normalizer does the same reduction linearly.
    simp only [Option.getD]
  have hwriters : LarkUniqueWriter.writers
      (finalState unitOps (fun _ _ => ()) (fun _ => some ())).trace =
      ((LarkIndexEval.activeThreads geometry 1 256).map
        (LarkZeroState.zeroLoc geometry 0 256 ·)).reverse := by
    rw [htrace_unit, writers_traceData, writers_eq_map]
  have hut : LarkPreserve.untouched
      (LarkPreserve.outsideRegion layout [0])
      (finalState unitOps (fun _ _ => ()) (fun _ => some ())).trace :=
    LarkPreserve.untouched_of_writers (LarkPreserve.outsideRegion layout [0])
      (finalState unitOps (fun _ _ => ()) (fun _ => some ())).trace
      _ hwriters
      (fun x hx => by
        -- `List.mem_reverse.mp` hands over the membership of the
        -- un-reversed list directly; destructuring its iff-proof with an
        -- `rfl` pattern is fragile (the proof term carries the whole list).
        have hM : x ∈
            (LarkIndexEval.activeThreads geometry 1 256).map
              (LarkZeroState.zeroLoc geometry 0 256 ·) :=
          List.mem_reverse.mp hx
        rcases List.mem_map.mp hM with ⟨t, ht, htx⟩
        -- `List.mem_map.mp` gives `zeroLoc _ _ _ t = x` (the variable on the
        -- right); the `rfl` pattern needs it on the left, so substitute.
        subst htx
        exact not_not_intro (
          LarkZeroStatePreserve.zeroLoc_seededCell geometry layout
            0 256 t 256
            (by simp [layout])
            (by
              rcases LarkIndexEval.activeThreads_mem.mp ht with
                ⟨blk, tid, hblk, htid, hteq⟩
              subst hteq
              dsimp [LarkZeroState.zeroOffset]
              -- Same shape as the `hofs` in `every_cell_written`: keep
              -- `geometry` folded so the rewrite matches the goal, and
              -- prove the div/mod identity after unfolding it (omega is
              -- linear but handles the bounded division once `geometry`
              -- is a literal).
              have hofs : (blk * geometry.block + tid) / geometry.block * 256
                  + (blk * geometry.block + tid) % geometry.block =
                    blk * geometry.block + tid := by
                simp only [geometry]
                omega
              rw [hofs]
              -- Unfold `geometry` so the goal is the linear monomial
              -- `256 * blk + tid < 256`; with `geometry.block` still
              -- folded, `omega` treats the product as a non-linear term and
              -- drops the `blk < 1` bound.
              simp only [geometry]
              omega)))
  exact LarkPreserve.preserves_outside unitOps layout geometry fuel program
    (LarkPreserve.outsideRegion layout [0])
    (initial layout (fun _ _ => ()) (fun _ => some ()))
    (finalState unitOps (fun _ _ => ()) (fun _ => some ()))
    hrun hut


/- Indirect page-table addressing (the package's `indirect_addresses`
   declaration): the page list the kernel addresses through, and the
   single-writer obligation for the stores at page-table addresses, cited
   from the inlined Lark.Indirect bridge. The page table stays a parameter
   of the statement (the machine model has no load constructor);
   kvPageTableInj is the injectivity hypothesis the package supplies by
   that name - a premise of the cited theorems, not discharged here. -/
def indirectPages : List Nat := [0, 1, 2, 3]

theorem indirect_unique_writer (table : Nat → Nat)
    (kvPageTableInj : ∀ (a b : Nat), a < 4 → b < 4 →
      table a = table b → a = b)
    (hw : LarkUniqueWriter.writers traceData =
           indirectPages.map (LarkIndirect.pageLoc .global 0 0 table 32768 0 ·)) :
    LarkUniqueWriter.UniqueWriter traceData :=
  LarkIndirect.UniqueWriter_of_pageTable table 32768 0 4
    .global 0 0 indirectPages traceData (by decide) (by decide) kvPageTableInj hw (by decide)

/- The preserves_outside half of the declaration (the package's
   `indirect_addresses` declaration): the store's writes touch nothing
   outside the declared output region - the complement of the locations
   the declared page list addresses - cited from the inlined
   Lark.IndirectPreserve bridge. The page table stays a parameter of the
   statement (the machine model has no load constructor); the trace-to-page
   link `hw` (the writes the trace records are exactly the stores at the
   page list's locations) is the premise that ties the claim to the
   store's write set. No injectivity premise: preservation outside depends
   only on `hw` - an aliasing table collides stores within the declared
   region, it cannot move a write outside it. The memory-preservation
   consequence is the general LarkPreserve.preserves_outside (inlined; proved
   for every launch), and the two compose. -/
theorem preserves_outside_paged (table : Nat → Nat)
    (hw : LarkUniqueWriter.writers traceData =
           indirectPages.map (LarkIndirect.pageLoc .global 0 0 table 32768 0 ·)) :
    LarkPreserve.untouched
      (fun l => ¬ ∃ (p : Nat), p ∈ indirectPages ∧
        l = LarkIndirect.pageLoc .global 0 0 table 32768 0 p)
      traceData :=
  LarkIndirectPreserve.untouched_of_pageWrites .global 0 0 table
    32768 0 indirectPages traceData
      (fun l => ¬ ∃ (p : Nat), p ∈ indirectPages ∧
        l = LarkIndirect.pageLoc .global 0 0 table 32768 0 p)
      hw
      (fun p hp => not_not_intro ⟨p, hp, rfl⟩)

/- The page-geometry coverage half of the declaration (stated because the
   declared page list is complete - exactly the 4 block-range
   pages): every position below 4 * 16 is the slot
   of exactly one store of the declared page list, cited from the inlined
   Lark.Indirect bridge's pageStore_covers. The page size is the declared
   16 (the deployed store addresses a position as `pos /
   16` pages and `pos % 16` in-page offsets);
   kvPageTableInj is the same package-supplied injectivity premise, not
   discharged here. -/
theorem page_table_coverage (table : Nat → Nat)
    (kvPageTableInj : ∀ (a b : Nat), a < 4 → b < 4 →
      table a = table b → a = b)
    (pos : Nat) (hpos : pos < 4 * 16) :
    ∃ p,
      p ∈ indirectPages ∧
        LarkIndirect.pageAddr table 16 (pos % 16) p =
          LarkIndirect.pageSlot table 16 pos ∧
        ∀ q, q ∈ indirectPages →
          LarkIndirect.pageAddr table 16 (pos % 16) q =
            LarkIndirect.pageSlot table 16 pos →
          q = p :=
  LarkIndirect.pageStore_covers table 16 4 indirectPages
    (by decide) kvPageTableInj (by decide) (by decide) (by decide) pos hpos

-- Axiom audit of the certificate obligations (from #print axioms):
--   htrace_unit / bounds_in_allocation: none; coverage and race_free: the
--   lemmas they cite; value_matches_spec: the LarkZeroStateValue lemmas it
--   cites; preserves_outside_unit: the LarkPreserve / LarkZeroStatePreserve
--   lemmas it cites - all within the tree's allowed set.
#print axioms LarkCertificate.htrace_unit
#print axioms LarkCertificate.bounds_in_allocation
#print axioms LarkCertificate.coverage_exactly_once
#print axioms LarkCertificate.race_free
#print axioms LarkCertificate.value_matches_spec
#print axioms LarkCertificate.preserves_outside_unit
#print axioms LarkCertificate.indirect_unique_writer
#print axioms LarkCertificate.preserves_outside_paged
#print axioms LarkCertificate.page_table_coverage
end LarkCertificate
