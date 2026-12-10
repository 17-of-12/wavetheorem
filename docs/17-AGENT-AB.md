---
status: historical
owner: programme
---

# 17 — Agent A/B: DeepSeek V4.1 Flash vs Qwen 3.6 27B, same investigation

Run 2026-11-24. Both agents got the identical prompt (read-only): *what is missing to prove
`raceFree` for the Loom slot-copy certificate, and is there a cheaper route than a machine-level
induction?* Both answers were checked claim by claim against the source. This note records the
verdict and the two substantive findings; it is not a league table.

## What both got right

- The case analysis: `raceFree` is a nested `all` over `conflict`, `conflict` requires
  `thread != thread ∧ sameLocation ∧ (write ∨ write) ∧ ¬ordered`, so read/read is dead by
  definition, write/write needs a uniqueness argument, and read/write is the open case
  (`Model.lean:318-334`).
- That the certificate does **not** establish `UniqueWriter traceData`, so even the write/write
  case is open — the inlined lemma is available and unused.
- That the cheap route is buffer identity: `sameLocation` compares `a.buffer == b.buffer`
  (`Model.lean:327`), the trace's reads are all buffer 0 and writes all buffer 1, so read/write
  exclusion follows from a decidable trace predicate rather than an induction over `execute`.
- That `slotCopy_exactly_once` does not fit this kernel as written (four stores per active lane
  over a partial row), so its `writers trace = …` hypothesis has to be re-instantiated.

## Where they differed

**Flash found the port.** `lean/Lark/Bias.lean:345-470` already contains the exact pattern the
obligation needs: `Owned (tr) := ∀ a ∈ tr, if a.write then a.location = cell 3 a.thread else
a.location.buffer < 3`, the cons-pushing lemmas `owned_read` / `owned_write`, and
`owned_raceFree`, whose proof does the four-way `cases` on the write flags and kills the mixed
cases by buffer identity. Verified present and as described. Qwen 27B did not find it and
proposed writing the lemmas from scratch — a day of work that already exists upstream.

**Qwen was more reliable per claim.** Flash's one confident error: it reported that
`lark_kernels/machine.py` re-implements `conflict` "without the sameLocation buffer *and* owner
split matching the Lean definition exactly". Machine.py's `location` is a frozen 4-tuple
`(space, owner, buffer, offset)` and `race()` compares whole tuples (`machine.py:11-16, 232-235`),
which is exactly Lean's `sameLocation`. The *risk* it names is real — two implementations of one
predicate can drift — but the mechanism it states is wrong, and a wrong mechanism is the kind of
claim that gets copied into a design doc and then taken as fact about the code.

**Both found incidental things worth keeping:** Flash noted that the emitted program's `segments`
is a single `.seq` of seven instructions, so barrier-delimited segmentation yields nothing
structural for this kernel; Qwen quantified the cost comparison (a single-pass 768-element
predicate versus the 768² evaluations the fallback does) and was precise about the shape mismatch
in `activeThreads`.

## Verdict

Use flash for reconnaissance across an unfamiliar tree — it reached the actionable artifact (an
existing proved pattern) faster and cheaper, and it produced the sharper reading of our own report
(write/write is not merely "covered by a lemma", it is uninstantiated). Use Qwen 27B when the
output will be quoted without re-verification: it made no claim I could falsify, and flash made
one.

Neither replaces checking. The flash answer would have been materially wrong about `machine.py`
had it been taken at face value, and the Bias find is only useful because it was read back at
`Bias.lean:345-470`.

## Consequence

The `race_free` obligation's stated reason in `lark_kernels/certificate.py` now says both things:
the read/write case is uncovered, and the write/write case is available-and-unused, with the
`Bias.lean` port named as the path. The port is the next increment, and it is a port rather than
research — which changes its estimate from "needs a new lemma" to "instantiate an existing proof
pattern against this trace".
