# Technical Report 001 — Beyond Model Scale

**Friction-driven environmental improvement and long-horizon local-first autonomous engineering.**
An empirical case study in formal GPU kernel verification.

**Revision 5 · 28 November 2026 · 17 of 12 Research**
Shawn Austin — `[user]@17of12.com`

[![Report](https://img.shields.io/badge/report-PDF-e2352b)](paper/REPORT-001-v5.pdf)
[![Licence](https://img.shields.io/badge/report-CC%20BY%204.0-green)](LICENSE.md)
[![Status](https://img.shields.io/badge/status-draft%2C%20not%20peer%20reviewed-blue)]()

> **Status: draft, circulated for criticism.** Not peer reviewed. The report's own limitations
> are in §12, and every correction since revision 1 is recorded in
> [`docs/CORRECTIONS-LOG.md`](docs/CORRECTIONS-LOG.md) rather than silently applied.

## What this is

A single, fully instrumented case of autonomous software engineering: a local model — not a
frontier model — carried a formal-verification task in a Lean/GPU-kernel codebase for nine hours
unattended, and a human operator's environment made that possible.

The report argues that the interesting axis is not model scale but the **environment** a fixed
model operates in. It measures what can be measured about that environment and reports what
cannot.

| quantity | value |
|---|---|
| unattended runtime, one session, one local model | 9 h 15 m |
| assistant turns | 1,577 |
| generated tokens | 2.24 M |
| compactions survived | 31 |
| human messages in that session | 1 |
| metered inference cost | $0 |
| theorems produced | 54 |
| certificate verification | 18.3 s, `status: verified` |
| total remote-API spend across the whole project | $3.95 |

## Three findings, and what each is worth

**1. A local model finished a formal task unattended.** The session produced a certificate that an
independent verifier accepted on a second machine from shipped artifacts, with the value theorem
depending only on `propext` and `Quot.sound`. Evidence class: re-executed for revision 5.

**2. A written feedback protocol partly worked, then stopped working.** Before `AGENTS.md` gained a
required end-of-report "Friction" section, 0 of 43 dispatches reported friction; afterwards 33 of 73
did — and then the nine-hour session produced **zero** friction reports despite the instruction,
while an unrelated silent failure (`challenge.py` had no `__main__` guard) was found and fixed
outside the protocol. The report treats that as a negative result about the protocol, not a success
story.

**3. Failures are part of the product.** Three claims the study set out to support did not survive
measurement: agents did not repeat less work over time, early task engagement did not predict
endurance, and no environmental change was shown to improve an outcome, because no unimproved
control arm was ever run.

## What the report does not claim

- **n = 1.** One session, one operator, one codebase. No inferential statistics, no control arm.
- **Not a model comparison.** The frontier model wrote the dispatches; the local model executed them.
  That confound is stated, not resolved.
- **Verification is scoped.** One claim was re-executed independently; six remain recorded evidence.
  Bounds are established by enumeration over one concrete shape, not by a general proof.
- **Cost figures are marginal.** Electricity, hardware and the operator's time are not in the $3.95.

## Contents

| path | what it is |
|---|---|
| [`paper/REPORT-001-v5.pdf`](paper/REPORT-001-v5.pdf) | the report, 23 pages — start here |
| [`paper/REPORT-001-v5.md`](paper/REPORT-001-v5.md) | canonical markdown source |
| [`paper/REPORT-001-v5.tex`](paper/REPORT-001-v5.tex) | LaTeX source of the PDF |
| [`paper/figs/`](paper/figs/) | architecture and timeline figures (PDF + PNG) |
| [`docs/METRICS.md`](docs/METRICS.md) | the metric definitions the report uses, and why |
| [`docs/LEAN-REVIEW.md`](docs/LEAN-REVIEW.md) | independent verification record: what was re-executed, what was not |
| [`docs/BEHAVIOUR-ANALYSIS.md`](docs/BEHAVIOUR-ANALYSIS.md) | the behavioural measurements, including the ones that failed |
| [`docs/EMERGENT-VS-EXPLICIT.md`](docs/EMERGENT-VS-EXPLICIT.md) | four mechanisms by which an environment improves, and how they differ |
| [`docs/LITERATURE-REVIEW.md`](docs/LITERATURE-REVIEW.md) | 16 references, each verified against the arXiv API |
| [`docs/EXPERIMENTAL-DESIGN.md`](docs/EXPERIMENTAL-DESIGN.md) | the controlled experiment this study did not run, specified so someone can |
| [`docs/BACKLOG.md`](docs/BACKLOG.md) | six research questions, R-1 to R-6, with what would answer each |
| [`docs/CORRECTIONS-LOG.md`](docs/CORRECTIONS-LOG.md) | every correction, numbered, with what it changed |
| [`data/`](data/) | session metrics, task-engagement series, friction dataset |

## Reproducing the claim that matters most

The report's central verifiable object is a certificate. Three things about it can be checked
without this repository's cooperation, and the report says so explicitly (§10.5):

1. **Standalone proof verification** — established. The certificate is a self-contained Lean
   artifact; a verifier re-checks it independently of any workflow.
2. **Workflow replay** — established. The artifact identities and the verification transcript are
   recorded.
3. **Regenerating the certificate from the kernel** — requires a vendor artifact that is not
   redistributed here, for licensing reasons. This is stated in the report rather than papered over.

So: the proof can be re-checked, and the process can be read end to end. What cannot be done from
this repository alone is rebuild the Lean certificate from the GPU program. That distinction is in
§10.4.1 and §10.5, and it is the honest boundary of the work.

## Data notes

`data/` holds the derived measurements the report cites. Session paths are reduced to `[session]`
and `[home]`; host names and serials are removed. The raw transcripts are **not** published — they
contain the operator's private working conversation — but every number in the report is derivable
from `data/` plus the documents here, and the derivation scripts are named in
[`docs/DATASET.md`](docs/DATASET.md).

## Where this work sits

Two repositories, one research programme:

- **this report** — the methodology, its measurements, and the three claims that failed.
- **[loom-optimized](https://github.com/17-of-12/loom-optimized)** — the GPU-kernel work the case study
  draws on: the harness, the evidence, and a deployed program that rebuilds byte-for-byte from a clone.

Neither is a product. The kernel repository's `PUBLISHING.md` records the rule both follow: publish by
default, withhold only for third-party rights, third-party privacy, or regenerable bulk data — never for
competitive advantage.

## Citation

`CITATION.cff` is at the root, so GitHub offers **Cite this repository**. Plain text:

> Austin, S. (2026). *Beyond Model Scale: Friction-Driven Environmental Improvement and
> Long-Horizon Local-First Autonomous Engineering.* 17 of 12 Research, Technical Report 001,
> revision 5. https://github.com/17-of-12/report-001

## Licence

Report, figures and documents: **CC BY 4.0**. Code and datasets: **MIT**. See
[`LICENSE.md`](LICENSE.md). Third-party material is identified in [`NOTICE.md`](NOTICE.md) and is
not redistributed here.

## Corrections

Corrections are welcome and are recorded in [`docs/CORRECTIONS-LOG.md`](docs/CORRECTIONS-LOG.md)
with a number, the claim as published, and what replaced it — never applied silently to the text.
Revisions 1 to 4 were superseded before publication; the log explains each.
