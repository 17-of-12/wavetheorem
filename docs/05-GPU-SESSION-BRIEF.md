# 05 — GPU session brief (the session that has the card)

You are the session with access to the R9700 host. The CPU side has done what it
can without you: it produced a **legally-checked candidate set** and a **test
plan**. It has produced no measurement and no speed claim, and it cannot.

**Read `docs/00-HANDOFF.md` first** for the boundary rules (do not touch the live
service, do not reset the GPU, do not change production config). This file is only
the work order.

---

## 0. What you are receiving

```
out/candidates.json   12 candidates, JSON-validated against
                      schemas/candidates.schema.json
out/candidates.md     the same, human-readable, with the proved obligations listed
out/candidates.tsv    the raw table Lean emitted
```

Every candidate carries `"evidence": "LEGAL_PROVED"` and
`"ranking": "ESTIMATED"`. Those two labels are the whole contract: the *legality*
of the tiling/vector choice is machine-checked arithmetic, the *ordering* is a
priority list someone wrote down, and **nothing in the bundle is a measurement**.

## 1. First: verify the device record (2 minutes, no GPU needed)

The bundle's occupancy numbers depend on the device record in
`WaveTheorem/AMD/Gfx1201.lean`. Three of its fields are marked `reported` or
`mustVerify`. Confirm them:

```bash
grep -E "^(simd_count|max_waves_per_simd|lds_size_in_kb|gfx_target_version|array_count|simd_arrays_per_engine)" \
  /sys/class/kfd/kfd/topology/nodes/*/properties
```

Expected for the R9700: `gfx_target_version 120001`, `simd_count 128`,
`max_waves_per_simd 16`, `lds_size_in_kb 64`.

For reference, the same read-back on the RDNA3 dev APU at the authoring site
returned `gfx_target_version 110003`, `simd_count 24`, `max_waves_per_simd 16`,
`lds_size_in_kb 64` — which is consistent with the record's two `reported` fields
(wave slots per SIMD, LDS per CU) on a sibling architecture. **Consistent is not
confirmed.** If the R9700 differs, stop and correct `r9700` before using any
occupancy column.

## 2. Second: bind the abstract parameters (this is the real work)

The bundle's parameters are abstract names. Bind them to the actual kernel:

| Bundle field | Must be bound to |
|---|---|
| `row_elems` | the kernel's real page/row length in elements |
| `elem_bytes` | 1 for FP8 E4M3, 2 for FP16/BF16 — read it from the kernel, not the model card |
| `vec_elems`, `vector_bytes` | the emitted global access width (confirm in disassembly) |
| `lane_count` | the launch's workgroup size |
| `stride_bytes` | the actual page/slot stride |
| `rows_per_tile` | rows per workgroup in the launch geometry |

Then answer one question honestly: **can this mapping be expressed exactly, or
only approximately?** If approximately, the bundle is void — do not "close enough"
it into a benchmark. Write the binding into a contract instance
(`schemas/contract.schema.json`) with the code-object hash and symbol.

The default `row_elems = 4096` used to generate the bundle is an assumption, not a
fact. Re-run with the real value:

```bash
.lake/build/bin/wavetheorem-config-search <realRowElems>
python3 python/wavetheorem/cli.py bundle out/candidates.tsv
```

## 3. Third: kill the candidates the compiler already normalises

Before timing anything, diff the emitted instruction stream for the widest vs
narrowest vector width in the bundle, exactly as
`scripts/probe-compiler-identity.sh` does for address rewrites. If two candidates
compile to identical instruction streams, they are **one** experiment, not two,
and should be reported as such.

This step is the cheapest thing you will do all day and it is the one that decides
whether the rest is worth doing.

## 4. Fourth: pre-register the decision rule, then benchmark

Write the rule down before the first timing run:

* Correctness first: run the kernel's existing correctness gate for every
  candidate. A candidate that fails correctness is out, regardless of speed.
* Timing: isolated kernel or isolated Loom instance, ABBA or randomised block
  order, at least 5 independent blocks, median and paired interval reported.
* Reject any candidate whose **protected workload** (2 and 4 concurrent
  long-context sessions) regresses beyond the pre-registered tolerance.
* Keep all rejected samples and their reasons.

Do not benchmark on a card the live service is using. Take a lease or an approved
window; the CPU side keeps working meanwhile.

## 5. Fifth: report back in a shape the CPU side can consume

Per candidate: the contract id, the bound parameters, whether the compiler-identity
check passed, correctness verdict, median ratio with interval, blocks, seed, code
object hashes, and the exact commands. Label every number `TESTED_EMPIRICAL` or
`MEASURED`. Reports go in the repo, not in chat.

## 6. What would make this project valuable, and what would make it worthless

* **Valuable:** one candidate measurably better on the protected workload, with
  correctness intact and a code-object hash that proves which build was timed.
* **Still valuable:** "the whole legal set benchmarks identically", because that
  says the tiling dimension is exhausted and the next effort belongs elsewhere.
* **Worthless:** a table of numbers with no binding to a symbol and no hash; a
  speedup claim on an unprotected workload; a candidate promoted because it passed
  a Lean proof.

## 7. Optional: functional pre-flight with no card at all

PantheonSim (free, Apache-2.0, `pantheongpu/pantheonsim`) runs HIP binaries built
by the real `hipcc` on a CPU and includes a gfx1201 profile. It is a **functional**
simulator: its own documentation says there is no timing or cache model, so timings
from it mean nothing. Its use here is narrow and real: catch a candidate that
crashes, reads out of bounds in a way the simulator models, or produces wrong
numbers, *before* occupying the card. Verify any such finding on hardware; do not
report a simulated result as evidence of performance.

## 8. What is explicitly not available

There is no timing-accurate gfx1201 simulator. Checked, not assumed:

* `llvm-mca` rejects gfx1201 as a processor ("not a recognized processor for this
  target") — verified locally with LLVM 21.
* gem5 models Vega and CDNA3 (`gfx900`, `gfx90a`, `gfx942`), not RDNA.
* MGPUSim models GCN3.
* NaviSim is a cycle-level **RDNA1** (`gfx1010`) simulator reported within 9.92 %
  of hardware on RX 5500 XT / Radeon Pro W6800; it is a different architecture and
  does not model gfx1201.
* PantheonSim (above) is functional only.
* `ROCm/HIP-CPU` is archived (2020) and incomplete.

If someone proposes building a gfx1201 timing simulator to avoid the card, that is
a research project, not a step in this one.
