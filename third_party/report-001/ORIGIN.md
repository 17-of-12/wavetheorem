# Provenance of the vendored REPORT-001 files

Byte-identical copies of the published REPORT-001 files, vendored so the figures the
outer `README.md` quotes in "The 9-hour session" can be bound, by the research gate
(`gate.json`), to the files that carry them. The gate re-hashes both files on every
run (`gate/receipts.json`), so a local edit to a copy fails the gate.

| vendored file | source | sha256 |
|---|---|---|
| `README.md` | `17-of-12/report-001` → `README.md` (local mirror `[project-home]/projects/report-001/README.md`) | `bea8fc6652935c8c6fc7a7c82d330fd9588f8986f16cda3f83b2c1906c5612ed` |
| `paper/REPORT-001-v5.md` | `17-of-12/report-001` → `paper/REPORT-001-v5.md` (local mirror `[project-home]/projects/report-001/paper/REPORT-001-v5.md`) | `0101dd589b87b55e2b5cc77a2cff4ebc9e016b20aa151ca6a114afd9353a23af` |

Copied 2026-12-03; hash identity verified at copy time. The outer README quotes only
figures that appear in these two files (its "Where the number comes from" column names
the file and line for each). `data/` from the report repository is deliberately not
vendored: no figure on the page is quoted from it.
