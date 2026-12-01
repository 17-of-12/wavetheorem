#!/usr/bin/env bash
# Everything that must work on a machine with no usable ROCm device.
# Suitable as a pre-commit hook or a CI gate.
#
# Run-scoped logs (trap 36): every section that writes a log writes to a fresh
# mktemp -d directory created here, never to a fixed /tmp path or a fixed
# repo scratch dir. A fixed path is how a previous session's log surfaced as a
# fresh Q1 failure with an impossible hash (docs/21, 2026-11-29). The
# directory is echoed up front and KEPT after the run (a post-mortem needs
# the logs); leftover directories from dead runs are harmless, because no
# section reads a path it did not create in this invocation. Run detached
# with bin/gate-detached (trap 40), which matches the recorded PID and never
# pkills by pattern.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.elan/bin:$PATH"

GATE_TMP="$(mktemp -d "${TMPDIR:-/tmp}/cpu-only-gate.XXXXXX")" || exit 1
echo "run-scoped gate dir: $GATE_TMP (kept for inspection; sections log here, nowhere else)"

# Fail closed on a section that ran but left no log (trap 36): a missing or
# empty log after a section is a named failure, not a green gate.
require_log() {
  [ -s "$1" ] || { echo "SECTION LOG MISSING: $1 (section ran but wrote nothing)"; exit 1; }
}

echo "== toolchain hash pin (ref -> commit + binary hashes) =="
./scripts/toolchain-pin-check.sh

echo "== clean build (includes the axiom audit) =="
lake build 2>&1 | tail -3
if lake build 2>&1 | grep -q "AUDIT FAIL"; then
  echo "axiom audit failed"; exit 1
fi

# --- campaign KV port on the verifier's 4.19 toolchain (docs/37) -----------
# Builds verifier-port/ (the checked-in port of the campaign KV chain) on
# Lean 4.19 and asserts the axioms of pageAddress_inj / kvBytes_inj /
# fp8Row_cover / LarkIndirect.UniqueWriter_of_pageTable are within
# [propext, Classical.choice, Quot.sound] with no sorryAx. Prints one line
# (PASS / SKIP / FAIL); SKIP when the 4.19 toolchain or the pinned checkout
# is absent - it never downloads a toolchain.
echo "== campaign KV port on Lean 4.19 (verifier-port) =="
# TMPDIR steers this script's mktemp audit file into the run-scoped dir.
TMPDIR="$GATE_TMP" ./scripts/campaign-419-check.sh

echo "== certificate fixtures =="
./.lake/build/bin/wavetheorem-selftest

echo "== rule registry agreement =="
python3 python/wavetheorem/cli.py rules --check

echo "== challenge comparator (docs/32) =="
# Every package with a proved claim must carry a Challenge.lean restating the
# proved theorems as unproved statements; a weakened statement is a named
# failure (TYPE_MISMATCH), not a pass. Fail-closed, bounded at 300 s per Lean
# invocation. The sabotage test that keeps this honest is tests/test_challenge.py.
python3 python/wavetheorem/cli.py challenge

echo "== schema validity of fixtures =="
python3 - <<'PY'
import json, sys
try:
    from jsonschema import Draft7Validator
except ImportError:
    print("jsonschema missing; skipped"); sys.exit(0)
pairs = [("fixtures/address-slice.kir.json", "schemas/kir.schema.json"),
         ("fixtures/address-slice.cert.json", "schemas/certificate.schema.json")]
bad = 0
for doc, schema in pairs:
    v = Draft7Validator(json.load(open(schema)))
    for e in v.iter_errors(json.load(open(doc))):
        print(f"INVALID {doc}: {list(e.path)}: {e.message}"); bad += 1
print("schemas OK" if not bad else f"{bad} schema errors")
sys.exit(1 if bad else 0)
PY

echo "== pytest suite =="
# The suite's exit status must reach the gate: capture to a run-scoped log
# and branch on the real exit code (a `| tail` pipeline returns tail's status
# in shells where pipefail is not in effect, which used to let a red suite
# print its failures and still green the gate).
pytest_log="$GATE_TMP/pytest.log"
if ! python3 -m pytest tests -q > "$pytest_log" 2>&1; then
  tail -20 "$pytest_log"
  echo "pytest suite FAILED (full log: $pytest_log)"
  exit 1
fi
tail -3 "$pytest_log"

# --- documentation staleness (paths, hashes, not-installed, pins) ------------
# Machine-checks the doc claims the ledger check does not cover: backticked path
# claims (must exist in a known tree or be exempted in scripts/doc-staleness-allow.txt),
# deployed-program hashes (must appear in docs/34), missing-command assertions
# (re-verified with command -v; remote claims skip loudly), and toolchain/SDK
# version claims (checked against the pin files; absent pin files skip loudly).
# No network. --self-test first proves the gate fails on one injected false claim
# per class, so a stale doc cannot pass through a broken gate.
echo "== doc staleness gate (self-test, then the docs) =="
./scripts/doc-staleness-check.sh --self-test
./scripts/doc-staleness-check.sh

# --- theorem index (THEOREMS.md regenerate-and-cmp) --------------------------
# THEOREMS.md lists every theorem (file, line, axiom footprint) plus one row
# per certificate. Stale index = stale proof inventory: regenerate and cmp,
# the same trick as the Loom repo's kernel-index.sh.
echo "== theorem index (THEOREMS.md) =="
if ! ./scripts/theorem-index.sh --check; then
  echo "theorem index FAILED"; exit 1
fi

# --- zero-residual redaction gate ---------------------------------------------
# No internal host names, private IPs, GPU serials/BDFs, home paths or
# agent-config paths may survive in the tree (docs, code, comments, fixtures).
echo "== redaction gate (zero residual) =="
if ! ./scripts/check-redacted.sh; then
  echo "redaction gate FAILED"; exit 1
fi

# --- independent kernel (docs/31 item 2) -------------------------------------
# The axiom audit and Lean's own kernel share a trust root; nanoda (Rust,
# bundled in the pinned 4.36.0 toolchain) does not. Exports the audited
# surface + transitive closure with leanexport, re-checks it with nanoda,
# and runs a sabotage control (substituted proof term must be refused).
echo "== independent kernel check (nanoda) =="
# Work dir is run-scoped (trap 36): a stale tmp/nanoda-gate from a previous
# session must never be read by this run.
NANODA_GATE_WORK="$GATE_TMP/nanoda" ./scripts/nanoda-check.sh
require_log "$GATE_TMP/nanoda/export.ndjson"
require_log "$GATE_TMP/nanoda/nanoda.out"
require_log "$GATE_TMP/nanoda/nanoda-bad.out"

# --- Loom reader (pinned upstream patch) -------------------------------------
# Runs only when the pinned checkout and its venv are present; both are
# gitignored (`make deps` creates them: third_party/lark + .venv-lark).
LARK=third_party/lark
[ -d "$LARK/.git" ] || LARK=tmp/lark
# Absolute venv path: the test invocation does `cd "$LARK"` first, and a
# relative path would no longer resolve from there.
REPO_ROOT=$(pwd)
if [ -x "$REPO_ROOT/.venv-lark/bin/python" ]; then
  VENV="$REPO_ROOT/.venv-lark/bin/python"
elif [ -x "$REPO_ROOT/tmp/venv-lark/bin/python" ]; then
  VENV="$REPO_ROOT/tmp/venv-lark/bin/python"
else
  VENV=
fi
if [ -n "$VENV" ] && [ -d "$LARK" ]; then
  echo "== Loom reader tests (upstream patch) =="
  # The suite's exit status must reach the gate: piping to tail used to
  # swallow a failing run (the 2026-11-28 audit: with LARK_LEAN unset and
  # lean not on PATH, 6 tests errored and the gate stayed green).
  loom_out=$( cd "$LARK" && LARK_LEAN=$HOME/.elan/bin/lean "$VENV" -m unittest tests.test_loom 2>&1 ) \
    || { printf '%s\n' "$loom_out" | tail -15; echo "Loom reader tests FAILED"; exit 1; }
  printf '%s\n' "$loom_out" | tail -3
  if [ -x "$(dirname "$VENV")/lark" ]; then
    echo "== slot-copy certificate recheck =="
    ./scripts/cert-check.sh kernels/slot-copy-reduced/certificates/lark 2>&1 | tail -2
  fi
else
  echo "== Loom reader tests: SKIPPED (no pinned checkout/venv; see docs/07) =="
fi

# --- upstream patch completeness (ADR-009) -----------------------------------
# The patch IS the artifact: everything we added to upstream must be inside it.
# This gate exists because a regeneration once produced a 62-line patch that
# carried only the three plumbing files and silently dropped the Reader itself.
# Verified end-to-end on 2026-11-24 from a pristine BASE_COMMIT clone:
#   git clone ... && git reset --hard $(cat BASE_COMMIT) && git apply <patch>
#   → 16 loom tests, 22 upstream tests, example VERIFIED, check rechecks clean.
PATCH=third_party/lark-patch/lark-loom-v0.patch
miss=0
for needle in '+++ b/lark_kernels/loom.py' 'loom-vector-align' '+++ b/tests/test_loom.py' \
              '+++ b/tests/fixtures/loom/g_ink_slot_to_slot.raw.loom' \
              '+++ b/examples/loom_zero_state/task.json'; do
  grep -qF -- "$needle" "$PATCH" || { echo "PATCH MISSING: $needle"; miss=1; }
done
# The Lean layer of the patch (the hole the 2026-11-28 audit found): the
# needles above saw the Reader, the tests, the fixtures, the example and the
# axiom list - never the Lean library. Every module under the pinned LARK
# checkout's lean/Lark/ whose content the verifier tree changed relative to
# BASE_COMMIT must be carried in the patch: the tracked set minus the files
# still byte-identical to base, computed from the tree's committed state
# (HEAD), not the working tree (APPLY.md hazard 1). A pre-ZeroStatePreserve
# patch passed the needles above while missing the preserve layer entirely.
if [ -d "$LARK/.git" ] && [ -f "$LARK/lean-toolchain" ]; then
  LARK_BASE=$(cat third_party/lark-patch/BASE_COMMIT)
  lark_delta=$(git -C "$LARK" diff --name-only "$LARK_BASE" HEAD -- 'lean/Lark/*.lean') \
    || { echo "PATCH CHECK: cannot compute the lean/Lark delta against $LARK_BASE"; exit 1; }
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    grep -qxF "+++ b/$f" "$PATCH" || { echo "PATCH MISSING LEAN MODULE: $f"; miss=1; }
  done <<< "$lark_delta"
else
  echo "NOTE: pinned LARK checkout absent - the patch Lean-module check was skipped"
fi
nfiles=$(grep -c '^diff --git' "$PATCH")
[ "$nfiles" -ge 15 ] || { echo "PATCH TRUNCATED: only $nfiles files"; miss=1; }
grep -qF 'Path("/home' "$PATCH" && { echo "PATCH CONTAINS AN ABSOLUTE FIXTURES PATH"; miss=1; }
if [ "$miss" -eq 0 ]; then
  printf 'patch completeness OK (%s files, %s lines)\n' "$nfiles" "$(wc -l < "$PATCH")"
else
  echo "patch completeness FAILED"; exit 1
fi

# --- Q1 split-mutation confinement (docs/16) --------------------------------
# The C=256 variant produced by inkling's make_splits.py must differ from the
# committed base only at the declared constant sites (five attention kernels +
# two decode split-K scratch allocations), and the checker's negative controls
# (a body-line mutation, a constant in a non-declared kernel) must be refused.
# WANT_VARIANT pinned 2026-11-25 (8adfbef1..., 96 sites); re-pinned 2026-11-28
# (91542a9a..., 101 sites) after inkling 2baa677 made make_splits re-derive
# the chunk1/ch1 assume bounds as n_max + C (five extra sites, same kernels).
INK_BASE=[project-home]/projects/inkling/dist/pkg/inkling-kernel-handoff/programs/llm.fp8.loom
INK_SPLITS=[project-home]/projects/inkling/tools/c2/make_splits.py
if [ -f "$INK_BASE" ] && [ -f "$INK_SPLITS" ]; then
  echo "== Q1 split-mutation confinement (real pair + selftest) =="
  WANT_BASE=d30ae3eba6cc097e6c12c28e840888232251ca181b41a8237b897751e7402877
  got=$(sha256sum "$INK_BASE" | cut -d' ' -f1)
  [ "$got" = "$WANT_BASE" ] || { echo "pinned base sha mismatch: $got"; exit 1; }
  Q1DIR="$GATE_TMP/q1-check"
  mkdir -p "$Q1DIR"
  python3 "$INK_SPLITS" "$Q1DIR" "$INK_BASE" 256 >/dev/null
  VARIANT="$Q1DIR/llm.s256.loom"
  [ -f "$VARIANT" ] || { echo "Q1 VARIANT MISSING: $VARIANT (make_splits wrote nothing in this run)"; exit 1; }
  WANT_VARIANT=91542a9a7fa1d1409694f3975b4c02eb2bbdbf5f50b9219c34dc9814f93ab2bf
  got=$(sha256sum "$VARIANT" | cut -d' ' -f1)
  [ "$got" = "$WANT_VARIANT" ] || { echo "C=256 variant sha mismatch: $got"; exit 1; }
  python3 scripts/check-split-mutation.py "$INK_BASE" "$VARIANT" 256 |
    python3 -c 'import json,sys
d=json.load(sys.stdin)
assert d["verdict"]=="pass", d["undeclared"][:3]
print("confinement OK: %d sites, kernels: %s" % (len(d["sites"]), ", ".join(d["kernels_touched"])))'
  python3 scripts/check-split-mutation.py --selftest "$INK_BASE"
else
  echo "== Q1 split-mutation: SKIPPED real pair (inkling tree absent); synthetic selftest only =="
  python3 scripts/check-split-mutation.py --selftest
fi

echo "== all green (CPU only) =="
