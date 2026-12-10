---
status: reference
owner: proofs
---

# 49 — Intake: Google DeepMind `formal-papers` / PaperLib (borrow the governance, not the code)

Status: survey + recommendation, 2026-12-05. **Nothing here is adopted.** One item is a
policy decision for Shawn (B), one is a small engineering task the proof lane can do
(A), one is a "read before copying" (C). Sections 4-5 say what not to do and why,
including the assessment of upstream's first external PR.

## 0. One line

Their contribution is not mathematics we can import, it is **bookkeeping for trust**:
a machine-enforced, root-based axiom audit, and a first-class `megatheorem` class for
"proved elsewhere, currently assumed" facts. Our `WaveTheorem/Checks/AxiomAudit.lean`
already inspects what the kernel recorded — it is better than most — but it audits a
**hand-maintained list**. That is the gap worth closing.

## 1. Local artifacts (external tree, not part of this repo)

Fetched 2026-12-05 into `[project-home]/projects/deepmind` (outside the repo on purpose):

- `formal-papers/` — sparse checkout of upstream `google-deepmind/formal-papers` at
  `main`: `scripts/` (the audit and gate Python/Lean), `AGENTS.md`, `CONTRIBUTING.md`,
  `lakefile.toml`, `formalization.yaml`, and a **12-file sample** of `annotations/`
  (schema + sidecars from six areas). **`PaperLib/` itself is not checked out** (55k files)
  and the other 83,991 annotation sidecars (881 MB) were deleted after reading; blobless
  clone, 143 MB on disk.
- `fourier-ten-percent/` — the first external PR's package, sparse checkout of
  `nadir-shahkhan/formal-papers-2026` branch `formalize/fourier-ten-percent`, 109 `.lean`
  modules, 16 MB. Kept only as a worked example of a per-paper package layout.

Cheap to recreate, deletable, nothing imports it.

## 2. What is verified (each line was checked, not recalled)

| claim | how | result |
|---|---|---|
| PaperLib is pinned to the same toolchain as our outer tree | `cat formal-papers/lean-toolchain` | `leanprover/lean4:v4.36.0`, byte-identical to our `lean-toolchain` |
| A Mathlib **compatible with 4.36 exists** | GitHub ref API, `git/ref/tags/v4.36.0` | exists, `fc4f59e577feb1` (docs/28 said this was unchecked and unknown) |
| TauCeti and cslib also carry 4.36 tags | same API | both HTTP 200 |
| PaperLib's dependency stack | `lakefile.toml` | mathlib, TauCeti, cslib (`v4.36.0` tags) + cslib-frontier (`release-v4.36.0`) |
| PaperLib scale | GitHub tree API, `?recursive=1` | 55,118 `.lean` files, 2.97 GB of source in the returned page; **the listing is truncated, so these are lower bounds**; packed repo 1.19 GB |
| their audit rejects more than ours by name | `deepmind:formal-papers/scripts/Axioms.lean` doc comment | `sorryAx`, `Lean.ofReduceBool`, `Lean.trustCompiler`, raw unpaired `axiom`, duplicate decl names, `PaperLib.*` megatheorem dependents missing `@[megatheorem_corollary]` |
| coverage is root-based, not list-based | `AGENTS.md` §1, `lakefile.toml` exe `axioms` | `lake exe axioms --root <lib>` walks a module root; no hand list |

Doc 28's open question is therefore answered: a 4.36-compatible Mathlib exists. That does
**not** make it importable here — §4 — but the sentence "whether one exists is unknown"
in `docs/28-MATHLIB-SCRATCHPAD.md` is now stale and should say this instead.

## 3. The two ideas worth stealing

### A. Root-based axiom coverage (engineering task, do this)

Today `auditedDecls` is a list of ~200 `Name × obligation` pairs with the comment "a
theorem that is trusted but unlisted is not audited". That is a convention, and the
`wavetheorem-lean-loop` skill repeats it as a rule, which is the tell: a rule you have to
remember is a rule that will be forgotten. Upstream inverts it — the audit starts from
module roots and therefore cannot miss a declaration.

Narrow version for us, which needs no Mathlib and no megatheorem concept:

1. Enumerate every constant in the imported modules of `WaveTheorem` (prefix walk over
   `Environment.constants`, or `importModules` + module-header scan).
2. For each, `Lean.collectAxioms`; fail if anything outside `allowedAxioms` appears.
3. Keep `auditedDecls` as the *obligation* register (it carries the human sentence for
   each theorem and is used by `scripts/theorem-index.sh`); stop letting it be the
   *coverage* register.
4. Add a negative test: a scratch module declaring `axiom foo : False` (or a
   `native_decide` theorem) that nothing imports must still fail the audit. Without
   that test, "root-based" is a claim, not a property.

Acceptance criteria (all four, measured):

- clean tree: `lake build` still green, audit prints the same declaration count or more.
- planted unreferenced module with a raw `axiom` fails the build with the axiom named.
- planted `native_decide` theorem fails with `NATIVE_DECISION`, not `FOREIGN`.
- audit wall time stays in the seconds band at L1 (report the number); if it does not,
  the walk is in the wrong place (it must not elaborate anything).

Cost gate: L0/L1 only. No certificate, no L3, no `maxHeartbeats` change.

### B. `megatheorem`: a named, owned, dischargeable assumption (policy decision — Shawn)

Upstream's model, exactly: a missing published theorem is stated as a declaration backed
by a **private** axiom, tagged `@[megatheorem]`; dependants are tagged
`@[megatheorem_corollary]`; the axiom is owned by a non-`Meta` module and the audit
kernel-matches the tag to the axiom name; per-paper `formalization.yaml` records the
transitive megatheorem dependencies; when the theorem is later proved the axiom is
discharged and downstream results *lose* the dependency automatically.

Why it is relevant to us, in our own vocabulary:

- `docs/39` already separates **hard legality** / **conditional guarantee** / **heuristic**.
  A conditional guarantee is a theorem with hypotheses the deployment must satisfy. A
  megatheorem is the same accounting for the *proof's* inputs rather than the statement's.
- Our current honest output for a missing fact is a refusal plus the missing fact in prose
  (skill rule 5). Prose does not compose: the next reader cannot tell which of the 256
  theorems actually rest on it. An axiom that `#print axioms` names, and that the audit
  lists per declaration, does compose.
- `docs/41`'s COVERED/NOT_COVERED/UNKNOWN tri-state would gain a fourth, sharper input:
  "COVERED, but only modulo megatheorem X".

Why it is dangerous here, stated plainly: it introduces an axiom class into a project
whose second hard rule is "no new `axiom`", and whose gate — `scripts/check-proof-cost.sh`
plus `cpu-only-check.sh` — must then distinguish three cases it currently does not:
allowed foundational axiom, *owned and tagged* megatheorem axiom, and raw axiom. Get that
distinction wrong in either direction and the audit becomes decorative (too permissive) or
the project loses the ability to record what it is assuming (too strict).

If adopted, the minimum shape:

- one module (`WaveTheorem/Assumptions/` say) that is the only place a megatheorem may be
  declared; nothing else may declare an axiom, and the audit enforces that by module prefix.
- the audit allows an axiom iff `axiomName == declName ++ ".megatheoremAx"`, the owning
  declaration carries `@[megatheorem]`, and the module is in that prefix. Everything else
  stays `FOREIGN`.
- a generated table — `python3 scripts/theorem-index.sh` style — listing every audited
  declaration and its megatheorem cone, so `docs/39`'s "29 theorems, itemised" claim stays
  reproducible.
- an ADR in `docs/04`. This is a trust-policy change; `docs/02` is the file that must
  change with it, and `docs/18`'s ladder gains an L2.5 row ("does this claim depend on an
  assumption, and which").
- acceptance: declare one real missing fact as a megatheorem, prove one theorem that uses
  it, show the table rows, then discharge it and show the dependency disappear without
  touching the dependant.

Do not start this before A ships; A is what makes B safe.

### C. Provenance manifest: read `deepmind:formal-papers/scripts/formalization_yaml.py` before wanting it

Upstream records, per formalized paper, a `formalization.yaml` (schema v0.4): sources with
licence and `author_endorsement`, `automation.methods` (`agent` + framework), `status`
(`sorry_count`, `sorry_in_definitions`), `review.status`, and megatheorem axioms *stamped at
release* rather than hand-authored. That is the same object our certificate report half-has
(`obligations` with `mode` + `theorem`).

The transferable part is the **stamping rule**: the axioms field is generated, never
written by the author, so it cannot be politely wrong. The untransferable part is the
machinery — `deepmind:formal-papers/scripts/formalization_yaml.py` is 90 KB and the
directory carries `deepmind:formal-papers/scripts/pre_commit.py` (50 KB),
`deepmind:formal-papers/scripts/doctor.py` (48 KB),
`deepmind:formal-papers/scripts/prepare_source.py` (63 KB) and a 334 KB search index. Do not port the schema; copy the one rule into whatever emits our report.

### D. (watch) machine-readable source binding, in an existing community format

Upstream keeps one JSONL sidecar per library module — 84,003 of them — in the
`mathlib-initiative/literature-links` v1.0.2 format: CSL-JSON citations, persistent
identifiers (DOI/OpenAlex/arXiv/zbMath/MR/ISBN), a `role` (`states`, `defines`, `proves`,
`exposition`, `conjectures`) and a SKOS `relation` (`exactMatch` … `relatedMatch`). The
12 sidecars kept locally are enough to read the shape; the full set is 881 MB.

That is the same object `docs/12-EXTERNAL-EVIDENCE.md` and `docs/34` carry in prose, and
the one our certificate report cannot cite today: what a theorem rests on outside this
repo. Not worth building now — our sidecars would number in the tens, not 84,003 — but if
`docs/41`'s claim-scope checker ever needs "this statement comes from this spec section",
an existing format beats a new one.

## 4. Do not adopt PaperLib as a dependency

- 55k+ files, ~3 GB of source, Mathlib + TauCeti + cslib + cslib-frontier underneath, and
  by the authors' own words "broader and less curated" than Mathlib. Importing it into a
  core-only trusted tree would replace a trust story we can state in one line with one we
  cannot state at all.
- Their mitigation is exactly the thing we would be importing unproven: everything in it
  is AI-generated, and their README says definitions and statements may misstate.
- Practical: `tmp/mathlib-lab`'s measured floor (6 s no-op build, 5 GB RSS per worker,
  5.6 GB cache) applies to Mathlib alone; adding three more libraries on top is a
  different budget class, on a box whose Lean lane is latency-sensitive.

If a specific PaperLib lemma is ever wanted, the honest route is the one already in
`docs/28`: prove the small version in core, cite the outside result in prose.

## 5. Assessment: upstream PR `formal-papers-2026#1` (asked for explicitly)

Facts, checked 2026-12-05 ~18:00 local:

| | |
|---|---|
| PR | `formal-papers-2026#1`, "Formalize the 10% principal Fourier submatrix norm limit", **open**, opened 2026-12-05T22:40Z |
| author | `nadir-shahkhan` — the **same person named as author of the source manuscript** |
| size | 116 files, +21,150 / -0, 8 commits, all authored 20:25-21:22Z (57 minutes) |
| content | 109 `.lean` modules, `formalization.yaml` v0.4, `lakefile.toml` requiring PaperLib at tag `v4.36.0`, Lean 4.36.0, `lake-manifest.json` |
| source cited | `https://claude.ai/artifact/CGCA72AQ9DErRmjm2F6Jqw` — a nine-page manuscript dated 2 Dec 2026, CC BY 4.0, **self-hosted on an AI chat share link**, no arXiv id, no DOI |
| checks | `cla/google` **failure**; `zizmor` skipped; `check-changes` success; **no Lean build job ran**; 0 reviews, 0 review comments |
| contributor comment | claims an Individual CLA is on file and that the check reports "Internal error", asks a maintainer to rerun |
| hygiene grep over the added lines | no `sorry`, no `axiom`, no `megatheorem`, no `native_decide`, no `#eval`; 19 `decide` (which the audit in §2 confirms introduces no axioms), 7 `simp_all` |
| policy compliance | attribution header, `## Source & Attribution`, no hand-authored `status.axioms`, committed under `other/`, licence CC BY 4.0 (allowed list), AI tool disclosed in README/formalization.yaml and **not** as a commit co-author — the mechanical checklist is respected |

Two things I checked that are *not* in their checklist:

1. **The constant is numerically plausible.** 10% Bernoulli principal submatrix of the
   normalized DFT, largest singular value, `numpy` 2.3.5, 12 draws each, same selector on
   both axes: 0.5912 ± 0.0103 (n=1000), 0.5927 ± 0.0041 (n=2000), 0.5947 ± 0.0022
   (n=4000). Moving toward 3/5, not contradicting it. (Independent row/column selectors
   measured within noise of the shared selector at these sizes — 0.5886 / 0.5900 / 0.5956 —
   which is a question about their model, not a refutation.) This rules out a grossly
   wrong constant; it does not verify the statement.
2. **Their zero-megatheorem claim is consistent with the diff** — nothing in the added
   code references the megatheorem mechanism at all, so the "0 PaperLib megatheorem
   assumptions" line in the package README is at least not contradicted by its own source.

Verdict: **it should not be merged as it stands, and the reason is not the Lean.** The
Lean is tidy by every proxy that can be checked cheaply. The problem is that the object of
the claim cannot be reviewed:

- The thing a reviewer must check is *faithfulness of the statements to the manuscript*.
  The manuscript is a share link on an AI chat service: not archival, not versioned, not
  citable, mutable by its owner. Upstream's own README says this exact class of error is
  the one proof checking cannot catch. Accepting it means accepting an unauditable claim
  inside the repo whose whole proposition is machine-checked mathematics.
- It is a self-formalization of an unrefereed preprint, arriving at a three-day-old repo,
  marked `review.status: "agent-reviewed"`. Upstream's `AGENTS.md` §5 is strict about
  unrefereed sources at the *axiom* level ("open conjectures and unrefereed preprints must
  be explicit `Prop` hypotheses") but silent about unrefereed sources at the *scope* level.
  This PR is the first test of that gap, and it is the precedent that matters, not these
  109 files.
- Operationally: 21k AI-generated lines with a self-reported build and no CI job is not a
  reviewable delta. Whatever the maintainers decide, the merge decision would rest
  entirely on the author's report.

What I would ask for before any review work: (1) maintainer rerun/verification of the CLA,
since it gates everything else; (2) an archival identifier — post the manuscript to arXiv
and resubmit with `arXiv:<id>vN` in the README and `sources[].id`, which is also what the
`CONTRIBUTING.md` workflow expects; (3) a section map plus 3-5 named declarations a
reviewer can spot-check against the manuscript in ten minutes, instead of 109 modules;
(4) at least one non-vacuity witness per headline theorem stated as a concrete instance
(they have `FourierLowerWitness`/`FourierMatchingWitness` files — name the declarations).

Separately, a packaging note for whoever adopts their layout: `[[require]] PaperLib rev =
"v4.36.0"` is a **tag ref**. Their repo has exactly one tag, so today it resolves to one
commit; a moved tag silently changes every historical build. Pin the sha.

## 6. Open questions

1. Does `docs/02` want a megatheorem class at all, or is "refuse and write the missing fact
   down in prose" the deliberate end state? If the latter, say so in `docs/02` — right now
   the refusal rule reads like a limitation rather than a decision.
2. ~~`docs/29`'s "Docs by number" table stops at 29; 30-45 exist and are unlisted.~~
   Resolved 2026-12-06: `docs/29` is deleted; `docs/INDEX.md` (generated from every doc's
   front matter, gated by `scripts/cpu-only-check.sh`) lists every doc and cannot drift.
3. If Mathlib 4.36 is ever wanted (§2), the scratchpad's 4.19 pin is no longer the only
   vetted pair — but the trust-policy decision it was avoiding is still unmade.

## 7. Friction (for the next reader)

- `git clone --filter=blob:none --depth 1` on `formal-papers` still pulled ~1 GB before
  sparse-checkout narrowed it, because the root tree's `PaperLib/` glob matches thousands
  of files. Clone with `--no-checkout`, write `.git/info/sparse-checkout` **first**, then
  `git checkout`. Never `git clone` this repo plainly: 3 GB of source.
- Upstream's own tooling is the fastest way to answer "how big is this": `git/trees/main?recursive=1`
  is truncated at 100k entries, so treat any count from it as a lower bound.
