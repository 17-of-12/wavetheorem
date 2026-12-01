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
import Lark.Model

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
