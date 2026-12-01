# Kernel package: `fill_in_kernel_id`

Copy this directory to `kernels/<kernel_id>/` and replace every stub with
real content. The batch gate is:

```bash
python3 python/wavetheorem/cli.py intake admit kernels/<kernel_id> --strict
```

A package is admitted only when every stage of `docs/14-KERNEL-INTAKE.md`
passes. This template is deliberately **not** admittable: each file below is
an obviously empty stub, and `intake admit` refuses it and says exactly why.

| File | Purpose | Status of this stub |
|---|---|---|
| `task.json` | the Reader's task: entry, buffers, launch, pins (docs/09 §4) | parses, but names nothing real (`fill_in_*`) |
| `contract.json` | the trusted contract claims bind to (`schemas/contract.schema.json`) | `null` placeholder |
| `spec.lean` | the Lean spec/proof for the obligations (docs/11 §1) | empty stub; **must never be quoted as a proof** |
| `reference.py` | the independent CPU reference | raises `NotImplementedError` |
| `src/kernel.loom` | the kernel, in Loom IR — the **only admissible** source format | comments only; `intake classify` reports it as `unknown` |
| `provenance.json` | origin, author, license | `null` placeholder |
| `certificates/manifest.json` | the claim manifest (`schemas/kernel-package.schema.json`) | valid, with every claim `not_attempted` and the nullable fields `null` |

Rules (docs/14 §5): a claim moves only on evidence with a hash; intake never
marks a claim proved; a kernel that is not Loom IR cannot get a certificate
today — its author must compile to Loom IR with `loom-compile` or hand-port
to the Reader's subset (docs/09 §3).
