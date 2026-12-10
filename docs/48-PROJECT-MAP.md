---
status: reference
owner: programme
---

# 48 — Project map: where the truth lives

**Audience:** a fresh session that has to pick a copy of a kernel, a hash or a number and
knows that several copies exist. Every path below was listed and every hash was
`sha256sum`-ed on 2026-12-01 (commands at the end). Paths in this tree and in the inkling
tree are backticked — that is what `scripts/doc-staleness-check.sh` can verify. Paths in
other trees are written in prose; the gate cannot see them, so do not quote them by
backtick alone.

## 1. The three trees, the published mirrors, the substrate

| location | what it owns (the truth it carries) | what it must never claim |
|---|---|---|
| [gpu-host], `/opt/loom/` (the card; R9700, `loom-serve-gfx12`) | the **running artifact**: `program/llm.loom` plus `prepare.loom`, `storage.loom`, `control.loom`, `service.loom` in that directory, and `head_weights.loom`, `weights.loom` at the package root; the SDK in `venv03`; the deploy docs (`deploy-fp8-4x192k-big.json` and friends) | history or intent — it is bytes, not a record. What is deployed and since when: `docs/34-DEPLOYMENT-LEDGER.md`, verified against the card |
| [host-b], `~/models/` (the APU host, Strix Halo) | a 17 GB copy of the deployed fp8 package — `Inkling-2-Mini-fp8kv`, program verified `113c95b7…` at copy time per loom-optimized's docs/STRIX-HALO-[host-b].md — plus experimental packages: `Inkling-int8kv` (llm `37dd1ea0…`) and `Inkling-int8v3` (llm `e5395f7b…`) | production behaviour: it is the APU arm. Its throughput, capacity and KV numbers are APU numbers, never card numbers |
| `inkling` (model & kernel programme, public repo) | the build chain: `inkling/tools/c2/reproduce_program.sh` + the text-exact patchers; campaign windows under `inkling/tools/c2/` (`*-win-*`, `*-card-*`, `kvint8-*`); campaign evidence in `inkling/kernel-autotune/` (`RESULTS.md`, `MODEL-GEOMETRY.md`); extracted kernel bodies in `inkling/work/kernels/` with `twin-manifest.json`; the local program mirror `inkling/tmp/reproduce/live/llm.loom` | proof status (there is no Lean here) and "the deployed hash" as its own truth — it defers to `docs/34-DEPLOYMENT-LEDGER.md` |
| `lean-kernel` (this tree; internal development tree of the published wavetheorem repo) | the proofs (`WaveTheorem/`, 235 audited declarations as of today), the kernel packages (`kernels/`), intake (`python/wavetheorem/intake.py`), the gate (`scripts/cpu-only-check.sh`), the deployment ledger (`docs/34-DEPLOYMENT-LEDGER.md`), the emulator bridge (`scripts/rocjitsu-qual/loom-bridge/`), the host policy (`AGENTS.md`) | GPU timings (the emulator gives per-dispatch counters, never cycles) and deployment state beyond what the ledger records |
| `loom-optimized` (public measurement repo) | the **published, redacted snapshot of the measurements**: `evidence/` (per-window `RESULTS.md` + verdict JSONs + the deployed program in its `evidence/programs/` copy), `programs/` (the pinned fp8 base + its programs/MANIFEST.md), `tools/c2/` (patchers and windows), `docs/` (redacted mirror of inkling's kernel-autotune), `FINDINGS.md` (append-only ledger, newest first) | anything newer than its snapshot — fresh campaign lines land in `inkling` first. It does not say what is deployed today; the ledger does |
| `wavetheorem` (public proof repo) | the redacted export of this tree, produced by `scripts/publish-public.sh`: proofs, kernel packages, gate. Its `docs/` is a subset (this file among the excluded) | internal identifiers (scrubbed to bracketed placeholders) and the state of the development tree — an export lags master by construction |

Adjacent, one line each (none of them carry kernel truth):

- `research-gate` — the publication-gate tool (alpha 0.1.1) that wavetheorem's `make gate`
  uses to bind every number in its README to evidence.
- `engram-transplant` (Mnemosyne) — CPU-only research on grafting an external conditional-memory
  table into frozen Inkling 2 Mini. No card, no kernels of its own.
- `report-001` — the technical report on the nine-hour autonomous verification session; vendored
  byte-identical under wavetheorem's `third_party/report-001/`.
- `fleet-filter` — a zero-day web-security gateway. Unrelated to the kernel programme.

## 2. Where one kernel lives, end to end: `g_dsp_kv_store_paged`

Chosen because it appears in every location in §1. It is the paged F16 KV store of the
draft/verify path: f16, 2,048 B per position, its own page table in the draft cache region
(the 2,048 B stride is correct *for that region* — trap 42 in `AGENTS.md`).

| # | step | location | identity | verified 2026-12-01 |
|---|---|---|---|---|
| 1 | **live source — canonical** | [gpu-host], `/opt/loom/Inkling-2-Mini-fp8kv/program/llm.loom` | program `113c95b7adade76d…`; `kernel.def` at line 40708, launch at line 81809 | `sha256sum` on the card + `grep -n` over ssh |
| 2 | local mirror of the deployed program | `inkling/tmp/reproduce/live/llm.loom` | `113c95b7adade76d…` | `sha256sum` |
| 3 | published copy of the deployed program | loom-optimized, file llm.v0.1.2-deployed.loom under its evidence/programs/ | `113c95b7adade76d…` | `sha256sum` |
| 4 | intake source — the program the package binds | `inkling/tmp/reproduce/fullc2304/llm.fullc2304.loom` | `102d4f7c…` (regenerated in place 2026-11-30; original pin `9bcdfe18…`); lines 10–62 = helpers `@g_kv_offset`/`@g_kv_offset8`, lines 40379–40506 = the entry kernel | `sha256sum` + `sed` on both line ranges |
| 5 | intake package (this tree) | `kernels/kvstore-paged-f16/` | `src/kernel.loom` = the two line ranges, slice sha `122398d5…`; `contract.json`, `task.json`, `spec.lean` (the proof, module `WaveTheorem.Campaign.KvStorePaged`), `provenance.json`, `NOTES.md` | slice re-derived from #4 today: identical sha |
| 6 | certificate | `kernels/kvstore-paged-f16/certificates/` | `kernel.gfx1201.hsaco` sha `e3c86d3e…` (loom-compile 0.3.0, `--root=@g_dsp_kv_store_paged`, gfx1201); `manifest.json`: five claims — four `proved_symbolic` (address equivalence, bounds, byte range, f16 store rows) + one `unsupported` (race freedom — the store body is not modelled) | `sha256sum` + manifest read |
| 7 | sibling bound to the then-live program | `kernels/kvstore-paged-f16-live/` | binds `inkling/tmp/reproduce/live/llm.13762314.loom` (5,872,118 B; the T1-combine deployment, superseded 2026-11-28); **same slice sha** `122398d5…` at lines 10–62 + 40601–40728, **same code object** `e3c86d3e…` | file listed; line ranges checked with `sed` |
| 8 | published packages | wavetheorem, same two packages under its `kernels/` | byte-identical to #5/#7 except identifier redaction | `diff -r`: 5 and 3 files differ, every diff line an identifier replacement |
| 9 | evidence of a measurement | — | **no per-kernel µs measurement of this kernel exists in any tree.** What exists: program-level deployment evidence for the program that contains it (loom-optimized's `evidence/normquant3-card-20261128/`), APU serving runs that executed it in the draft path, and the kvint8 windows' record that it is the deliberately-f16 member of the DSP pair (loom-optimized's tools/c2/kvint8-dynfix-20261201/NOTES.md) | listed on the card, in loom-optimized, and in `inkling` |

**Which copy is canonical, and why.**

- **What the kernel is, right now:** the card's program (row 1). Every other row is a copy
  that can go stale; row 2 goes stale silently, rows 4–7 go stale by construction (they bind
  earlier programs on purpose).
- **Its address arithmetic:** the package's `spec.lean` (row 5) — the only copy a proof can
  cite, bound to program hash + line ranges + slice digest.
- **What is deployed:** `docs/34-DEPLOYMENT-LEDGER.md` — never the convenience pins in
  `AGENTS.md`, which copy it.
- The binding in row 7 is *correct as written* even though its program is superseded: a
  package binds a pinned program, not "whatever is live". If you need a package for the
  current live program, that is new intake work, not an edit of row 7.

## 3. Which number to trust where

| number | the overlap that causes errors | canonical source |
|---|---|---|
| **the deployed program hash** | `AGENTS.md` §2 pins, package provenance pins and scratch builds all circulate other hashes: `9bcdfe18…` (conv fusions, deployed 2026-11-26, superseded), `13762314b8c0693d…` (T1 combine, deployed 2026-11-27, superseded), `3037bff8d13c88a2…` (guarded U4 — the reproduce script's *default* output, never the live one), `102d4f7c…`/`d9e1dd…` (2026-11-30 regenerate chain). Only one program is live. | `docs/34-DEPLOYMENT-LEDGER.md` anchor, verified read-only: `113c95b7adade76d…` on 2026-12-01 on the card, in `inkling/tmp/reproduce/live/llm.loom` and in loom-optimized's evidence copy — all three agree |
| **throughput (t/s)** | measured vs modelled vs published; absolute card numbers drift across sessions (interleaved A/B ratios are the only trustworthy form, per the methodology); APU numbers are not card numbers and vice versa | card: loom-optimized's evidence/normquant3-card-20261128/RESULTS.md (129.20–134.84 t/s, four streams at ~124 K, two post-deployment runs) and its live counterpart in `inkling/kernel-autotune/RESULTS.md`. APU: loom-optimized's docs/STRIX-HALO-[host-b].md (25.8 t/s warm at 10 K). Anything modelled must carry the tag |
| **KV bytes/token** | 16 KiB/token is the *documented fp8 allocation*; 15.78 KiB is the *measured committed* figure (APU); an earlier 8.8 KiB was a wrong subtraction and is recorded as corrected; f16 is 32 KiB | allocation: loom-optimized's docs/MODEL-GEOMETRY.md (identical file in `inkling/kernel-autotune/MODEL-GEOMETRY.md`). Measurement + correction: loom-optimized's FINDINGS.md and ACTION-PLAN.md |
| **capacity** | "4 × 196,608 tokens" is **configured session capacity**; 4 × 193,001 is the shape measured 2026-12-02, charged **30.43 GiB** with `draft_depth 2` and **28.19 GiB** without drafting (2 × 349,990: 30.18 / 28.07 GiB; 4 × 60,000: 26.55 / 25.50 GiB), so the pool must be **31 GiB**: at 28 GiB only the 4 × 60,000 shape fits | loom-optimized's README keeps configured capacity and measured depth apart; the earlier 4 × 193,140 run charged 27.16 GiB on a 28 GiB pool and does not reproduce with the current package |
| **emulator numbers** | per-dispatch counters (`wgs`, waves, `wave_instructions`, instruction mix) from the rocjitsu bridge — they are a correctness instrument, never a speed instrument | `docs/19-ROCJITSU-QUALIFICATION.md`: no cycles, `wall_seconds` is simulation wall time |
| **proof counts** | historical snapshot lines ("207 declarations", "18 declarations") still sit in older docs next to current ones | counted from `AxiomAudit.lean` today: 235 audited declarations in both trees (files identical); 256 theorems per `THEOREMS.md` (generated) |

## 4. What is stale right now, and who owns it (as of 2026-12-01)

1. `docs/00-HANDOFF.md` — "Current state (2026-11-27). The audit is 207 declarations": the
   audit is 235 (counted today; both trees' `AxiomAudit.lean` are byte-identical). The
   handoff's kvstore-paged-f16-live line correctly carries its own "superseded 2026-11-28"
   marker, so that part is honest history, not a live claim. **Owner:** the proof lane (this tree).
2. `docs/03-BACKLOG.md` — WP-007 still says "207 today" (same staleness). Separately, K-1
   is still `NEXT` although its done-means (host identity recorded, CPU-only checkout builds)
   has been met and re-verified many times over in `AGENTS.md` §1/§2; K-2…K-7 sit `BLOCKED`
   on a K-1 that is effectively done. **Owner:** the backlog.
3. `kernels/kvstore-paged-f16/provenance.json` — top-level `program_sha256` is `9bcdfe18…`
   while the file on disk is `102d4f7c…` (regenerated in place 2026-11-30 through the fixed
   split patcher). The manifest's binding carries the new hash plus an assumption recording
   the regeneration and proving the slice byte-identical — so the manifest is the
   self-consistent record and `provenance.json`'s field is the stale one. Verified: file sha
   matches the manifest, not the provenance field. **Owner:** the proof lane.
4. `kernels/kvstore-paged-f16/certificates/manifest.json` — `known_limitations` still says
   "the live production program is `13762314…`": stale since the 2026-11-28 12:47 UTC
   deployment of `113c95b7adade76d…`. **Owner:** the proof lane.
5. `loom-optimized` — a snapshot, and it says so. Its `docs/` mirror of inkling's
   kernel-autotune is redaction-identical for the shared files checked today
   (`MODEL-GEOMETRY.md`, `KERNEL-SPEC.md` byte-identical; `RESULTS.md`,
   `BENCHMARK-METHOD.md` differ only in identifier redaction). New campaign lines land in
   `inkling` first. The APU int8 KV work (`Inkling-int8kv`, `Inkling-int8v3`) has not reached
   the card; its ACTION-PLAN.md (2026-12-02) is explicitly waiting on the operator.
   **Owner:** the campaign lane.
6. **Remotes and uncommitted work (checked 2026-12-01):**
   - `engram-transplant` — **no git remote at all**; untracked docs/RELEASE-PLAN.md, gh.md.
   - `report-001` — untracked publication gate data (`data/*.json`, `gate.json`,
     `release.json`, `scripts/`).
   - `fleet-filter` — remote is a local bare repo only; modified `data/intake/deferred.jsonl`,
     untracked `modal-live.png`.
   - `wavetheorem` — untracked `third_party/lark/` (the pinned verifier checkout; expected,
     it is the patch target and is excluded from the gate's scans).
   - `inkling` — 13 commits ahead of `origin/master` as of the last successful fetch; today's
     fetch failed (no credentials), so the count is a floor, not a number. Working tree clean.
   - `lean-kernel` — clean; the public export (wavetheorem HEAD) was cut 2026-12-01.
7. **Contradictions found, both recorded:**
   - "207 declarations" (docs/00-HANDOFF.md, docs/03-BACKLOG.md) vs 235 (counted from
     `AxiomAudit.lean`). **Believed: 235** — counted in the file today; the 207 lines are
     dated 2026-11-27 snapshots that were never refreshed.
   - `provenance.json` (`9bcdfe18…`) vs manifest binding (`102d4f7c…`) for
     kvstore-paged-f16. **Believed: the manifest** — it is the file the gate reads, it
     documents the in-place regeneration, and the disk file hashes to `102d4f7c…`.

## 5. If you are starting cold (first hour)

1. Read `AGENTS.md` in this tree — the host policy, the three-tree map, the pins, the traps.
   It is the floor, not the substitute for the task's own facts.
2. Run the gate: `bash scripts/cpu-only-check.sh`. Green means the tree is sound; its output
   is the current audit/theorem count, which outranks any snapshot line in a doc.
3. Verify the deployment, read-only, one line: the `sha256sum` command at the top of
   `docs/34-DEPLOYMENT-LEDGER.md`. Compare with the ledger anchor. The card is the truth,
   the ledger is the record; if they disagree, the ledger is wrong until you say why.
4. Read the head of `docs/34-DEPLOYMENT-LEDGER.md` (what is deployed, when, rollback files)
   and `docs/INDEX.md` (task → document map, generated).
5. Route by task shape: kernel line numbers → the index for your host + program —
   `docs/20-DEPLOYED-KERNEL-INDEX.md` ([gpu-host] `113c95b7…`) or
   `docs/51-DEPLOYED-KERNEL-INDEX-APU.md` (APU `c8ab834b…`) — both generated by
   `scripts/kernel-index.sh`; a proof → `docs/18-PROOF-WORKFLOW.md`; a measurement →
   `inkling/kernel-autotune/README.md` and loom-optimized's docs/BENCHMARK-METHOD.md — and
   remember only interleaved A/B ratios are trustworthy.
6. **Do not:** run `systemctl`/`service` for anything on the card (restarts go through the
   project's own tooling, when a window directs it); write under `/opt/loom`; send requests
   to the card from this box; `find /`; ssh without `timeout`; compare absolute numbers
   across sessions; say an unqualified "verified"; `git add -A` (the trees are shared NFS).

## 6. How this document is kept honest

- `bash scripts/doc-staleness-check.sh` checks the backticked paths in this file against this
  tree and the inkling tree, and checks every hash it names as a deployed program against
  `docs/34-DEPLOYMENT-LEDGER.md`.
- Re-verify the deployment pin (read-only):

  ```bash
  timeout 20 ssh -o BatchMode=yes [user]@[ip] 'sha256sum /opt/loom/Inkling-2-Mini-fp8kv/program/llm.loom /opt/loom/Inkling-2-Mini-fp8kv/program/prepare.loom'
  ```

- Re-derive the intake slice of §2 (must print `122398d5…`):

  ```bash
  { sed -n '10,62p;40379,40506p' inkling/tmp/reproduce/fullc2304/llm.fullc2304.loom; } | sha256sum
  ```

  (Note: `sed -n '10,62p;40379,40506p'` concatenates the two ranges in file order, which is
  exactly the stored slice; the stored file hashes to `122398d5…`.)
