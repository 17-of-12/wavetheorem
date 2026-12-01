import Lark.Model
import Lark.UniqueWriter
import WaveKv.Campaign.KvPage

/-! The bridge: instantiate `UniqueWriter_of_injective` (generic over `f : ι → Location`)
at the paged-KV address function from `WaveTheorem.Campaign.KvPage`, discharging
injectivity with `pageAddress_inj`. -/

namespace WaveKv.Bridge

open Lark
open LarkUniqueWriter
open WaveTheorem.Campaign

/-- A `Nat` address as a `Location` in one fixed global buffer. -/
def natLoc (addr : Nat) : Location :=
  { space := Space.global, owner := 0, buffer := 0, offset := addr }

/-- `natLoc` is injective, because `Location.offset` is a field projection. -/
theorem natLoc_inj {a b : Nat} (h : natLoc a = natLoc b) : a = b := by
  have := congrArg Location.offset h
  simpa [natLoc] using this

/-- The kernel's addressing function: a `(block, in-page offset)` pair to the
location it writes. -/
def pageLoc (table : Nat → Nat) (stride fixed : Nat) (p : Nat × Nat) : Location :=
  natLoc (pageAddress table stride fixed p.1 p.2)

/-- Injectivity of the addressing function on any index list whose entries are
in range — `pageAddress_inj` plus the field projection. -/
theorem pageLoc_injOn (table : Nat → Nat) (stride fixed numBlocks : Nat)
    (hstride : 0 < stride)
    (htable : ∀ a b, a < numBlocks → b < numBlocks → table a = table b → a = b)
    (is : List (Nat × Nat))
    (his : ∀ p, p ∈ is → p.1 < numBlocks ∧ p.2 < stride) :
    injOn (pageLoc table stride fixed) is := by
  intro x y hx hy heq
  have hx' := his x hx
  have hy' := his y hy
  have haddr : pageAddress table stride fixed x.1 x.2
      = pageAddress table stride fixed y.1 y.2 := natLoc_inj heq
  have := pageAddress_inj hstride htable hx'.1 hy'.1 hx'.2 hy'.2 haddr
  exact Prod.ext this.1 this.2

/-- **The certificate's conclusion, on the machine model's own predicate**: the
locations a launch writes, addressed by the page table, contain no duplicate —
obtained from `pageAddress_inj` alone. -/
theorem uniqueWriter_pageLoc (table : Nat → Nat) (stride fixed numBlocks : Nat)
    (hstride : 0 < stride)
    (htable : ∀ a b, a < numBlocks → b < numBlocks → table a = table b → a = b)
    (is : List (Nat × Nat)) (hnd : is.Nodup)
    (his : ∀ p, p ∈ is → p.1 < numBlocks ∧ p.2 < stride) :
    (is.map (pageLoc table stride fixed)).Nodup :=
  UniqueWriter_of_injective is (pageLoc table stride fixed) hnd
    (pageLoc_injOn table stride fixed numBlocks hstride htable is his)

/-- The same, stated as the machine obligation: a trace whose writes are exactly
those addresses is `UniqueWriter`. -/
theorem uniqueWriter_of_trace (table : Nat → Nat) (stride fixed numBlocks : Nat)
    (hstride : 0 < stride)
    (htable : ∀ a b, a < numBlocks → b < numBlocks → table a = table b → a = b)
    (is : List (Nat × Nat)) (trace : List Access) (hnd : is.Nodup)
    (his : ∀ p, p ∈ is → p.1 < numBlocks ∧ p.2 < stride)
    (hw : LarkUniqueWriter.writers trace = is.map (pageLoc table stride fixed)) :
    LarkUniqueWriter.UniqueWriter trace :=
  LarkUniqueWriter.UniqueWriter_of_writes_eq_map is (pageLoc table stride fixed) trace hw hnd
    (pageLoc_injOn table stride fixed numBlocks hstride htable is his)

end WaveKv.Bridge
