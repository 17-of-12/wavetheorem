# Kernel package: `strata-r9700`

Harvest package for the R9700 (gfx1201) code object that **Strata v0.2.23**
ships as `strata-inkling 0.1.70` (code object sha256
`63b8bf45b3014753a0c8bb19cbebcc7e4377427946ac402339f93f3e57b9c247`, 378 kernel
entries, all `amdhsa_kernel_code`).

**This package is a NOT_PROVED record, not a proof.** The kernel is HIP C++,
not Loom IR: the Reader refuses it (`classify` → `cuda_or_hip`), so every
machine obligation in the manifest stays `not_attempted`. The package's value
is the harvest itself — a hash-bound inventory, a derived resource record,
hash-bound geometry evidence, and one cross-check against the deployed Inkling
model's 1024-token SWA window — recorded in the trusted tree as
`WaveTheorem.Campaign.StrataR9700` (15 theorems, all `axioms=[]`, audit-
registered) and in this directory.

**Provenance caveat:** the shipped engine binary was built from
`f-0221-rc1 d8d4c2d16f6e`, a commit **not in the public repository**; the
closest published source is tag `v0.2.23`
(`4560d03793482ef367294cfbd86a4df8d5679e72`). Source-side evidence is read
from the tag; the recorded divergences are in `evidence/source-manifest.json`
(15 tag kernels absent from the object) and `evidence/name-reconciliation.json`
(378/378 object names resolve to a source declaration).

| File | Purpose |
|---|---|
| `task.json` | inert draft (the Reader cannot run a HIP kernel; fields mirror the named symbol) |
| `contract.json` | the harvest contract the manifest binds to (obligations declared, none discharged) |
| `spec.lean` | **byte copy** of `WaveTheorem/Campaign/StrataR9700.lean` in the trusted tree |
| `reference.py` | placeholder that raises; no numerical claim is made, so no reference exists |
| `src/kernel.loom` | byte slice, lines 421–443 of `engine/src/inkling2/hip/ink_hip_r9700_fp8.hip.h` (v0.2.23 tag): `k_r9700_quant_f32_to_fp8_16` |
| `provenance.json` | origin, author, license (MIT upstream) |
| `certificates/manifest.json` | all claims `not_attempted`; hash-bound evidence list; the two assumptions that load every resource claim |
| `evidence/strata-inkling-0.1.70-gfx1201.co` | the shipped code object, byte-exact copy (3,691,136 B) |
| `evidence/` | hash-bound code object + inventory + derivation script, resource-record summary, geometry evidence, cfg header, RE-lane manifests |
| `Challenge.lean` | the 15 theorem statements restated as axioms (docs/32), for when (and if) a claim ever becomes asserting |
| `NOTES.md` | what was recorded, what was refuted, what stays open |

Batch gate:

```bash
python3 python/wavetheorem/cli.py intake admit kernels/strata-r9700 --strict
```

Expect the honest refusal (`src/kernel.loom` is `cuda_or_hip`), not admission:
admission is out of scope for a harvest, and porting a second engine's kernels
is explicitly not the task (docs/27). The doc-vs-code contradiction in the cfg
header is recorded in `NOTES.md` in the docs/02 claims vocabulary and
machine-checked as `WaveTheorem.Campaign.StrataR9700.DocVsCode.documented_default_refuted`.
