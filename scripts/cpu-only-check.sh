#!/usr/bin/env bash
# Everything that must work on a machine with no usable ROCm device.
# Suitable as a pre-commit hook or a CI gate.
#
# OUTCOME VOCABULARY (2026-12-02 review): the gate no longer prints a bare
# "OK". It ends with exactly one verdict line and a machine-readable receipt:
#   PASS_FULL    every section ran and passed (nothing skipped).
#   PASS_PUBLIC  every section the public tree supports ran and passed; the
#                skipped set is non-empty but consists only of checks whose
#                dependency is inherently absent from this release tree
#                (verifier-port, the inkling sibling, optional python deps) or
#                is a `make deps` artifact in a tree where `make deps` has not
#                been run. The skipped set is named in the receipt.
#   PASS_PARTIAL every section that ran passed, but a check whose dependency
#                should be present in this environment (a `make deps` artifact
#                in a tree that HAS the pinned checkout) was skipped. Named.
#   FAIL         a section ran and failed (the gate exits non-zero).
# The receipt (default tmp/gate-receipt.json, override with GATE_RECEIPT=...)
# names every section, its status (PASS/SKIP/FAIL), and its reason.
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
export GATE_TMP
echo "run-scoped gate dir: $GATE_TMP (kept for inspection; sections log here, nowhere else)"

# Fail closed on a section that ran but left no log (trap 36): a missing or
# empty log after a section is a named failure, not a green gate.
require_log() {
  [ -s "$1" ] || { echo "SECTION LOG MISSING: $1 (section ran but wrote nothing)"; exit 1; }
}

command -v lake >/dev/null 2>&1 || { echo "lake not found; install elan and run `make deps` first"; exit 1; }

LARK=third_party/lark
[ -d "$LARK/.git" ] || LARK=tmp/lark
# A tree WITHOUT the pinned checkout is a "public tree" (`make deps` not run):
# its make-deps-dependent skips are expected (PASS_PUBLIC), not a defect.
PUBLIC_TREE=0
[ -d "$LARK/.git" ] || PUBLIC_TREE=1

# Absolute venv path: the test invocation does `cd "$LARK"` first, and a
# relative path would no longer resolve from there.
if [ -x "$(pwd)/.venv-lark/bin/python" ]; then
  VENV="$(pwd)/.venv-lark/bin/python"
elif [ -x "$(pwd)/tmp/venv-lark/bin/python" ]; then
  VENV="$(pwd)/tmp/venv-lark/bin/python"
else
  VENV=
fi
export LARK VENV

# research-gate (the publication gate, gate/update_gate.py + gate/registries):
# a pinned sibling checkout of this tree, overridable for CI/elsewhere.
RGATE="${RESEARCH_GATE_DIR:-$(cd "$(dirname "$0")/../.." && pwd)/research-gate}"

# ---------------------------------------------------------------------------
# Section tracking + JSON receipt
# ---------------------------------------------------------------------------
RECEIPT=${GATE_RECEIPT:-"$(pwd)/tmp/gate-receipt.json"}
export RECEIPT
REC=()
VERDICT="FAIL"
record() { REC+=("$1"$'\t'"$2"$'\t'"$3"$'\t'"$4"); }   # name, kind, status, reason
write_receipt() {
  mkdir -p "$(dirname "$RECEIPT")" 2>/dev/null || true
  {
    echo "{"
    printf '  "verdict": "%s",\n' "$VERDICT"
    printf '  "schema": "gate-receipt/1",\n'
    printf '  "timestamp": "%s",\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf '  "public_tree": %s,\n' "$PUBLIC_TREE"
    printf '  "skipped": ['
    local first=1 r name kind status reason
    for r in "${REC[@]}"; do
      IFS=$'\t' read -r name kind status reason <<< "$r"
      [ "$status" = "SKIP" ] || continue
      [ $first -eq 1 ] || printf ', '
      first=0
      printf '"%s"' "$name"
    done
    printf '],\n'
    printf '  "sections": [\n'
    first=1
    for r in "${REC[@]}"; do
      IFS=$'\t' read -r name kind status reason <<< "$r"
      [ $first -eq 1 ] || printf ',\n'
      first=0
      printf '    {"name": "%s", "kind": "%s", "status": "%s", "reason": "%s"}' \
        "$name" "$kind" "$status" "$reason"
    done
    printf '\n  ]\n'
    printf '}\n'
  } > "$RECEIPT"
  echo "receipt: $RECEIPT"
}
trap 'write_receipt' EXIT

# run_section NAME KIND FUNCNAME -- run FUNCNAME, capture output + exit code.
# A non-zero exit records FAIL and aborts the gate (the trap writes the receipt).
run_section() {
  local name=$1 kind=$2 func=$3 rc=0
  # Run in a subshell (inherits set -e) so an unguarded failure is contained and
  # reported as a section FAIL; stdout is NOT captured, so long sections stream.
  ( "$func" ) || rc=$?
  if [ $rc -eq 0 ]; then
    record "$name" "$kind" "PASS" "ran and passed"
  else
    record "$name" "$kind" "FAIL" "exit $rc"
    exit 1
  fi
}
# skip_section NAME KIND REASON -- record an honest SKIP (dependency absent).
skip_section() {
  local name=$1 kind=$2 reason=$3
  echo "SKIP [$kind]: $name -- $reason"
  record "$name" "$kind" "SKIP" "$reason"
}

echo "== CPU-only gate =="

# --- section bodies ---------------------------------------------------------
sec_toolchain() {
  echo "== toolchain hash pin (ref -> commit + binary hashes) =="
  ./scripts/toolchain-pin-check.sh
}
sec_deploy_ledger() {
  echo "== deployment ledger vs live (docs/34) =="
  # The ledger is the only place a deployment hash is written down, and it also carries the
  # LEDGER-SERVING anchor (unit drop-in, deploy-doc path + sha). Fails loudly when the host is
  # reachable and contradicts the record; prints SKIP and passes when it is not, so the gate stays
  # usable offline and in CI.
  ./scripts/deploy-ledger-check.sh
}

sec_clean_build() {
  echo "== clean build (includes the axiom audit) =="
  lake build 2>&1 | tail -3
  if lake build 2>&1 | grep -q "AUDIT FAIL"; then
    echo "axiom audit failed"; exit 1
  fi
}
sec_campaign_419() {
  echo "== campaign KV port on Lean 4.19 (verifier-port) =="
  # TMPDIR steers this script's mktemp audit file into the run-scoped dir.
  TMPDIR="$GATE_TMP" ./scripts/campaign-419-check.sh
}
sec_cert_fixtures() {
  echo "== certificate fixtures =="
  ./.lake/build/bin/wavetheorem-selftest
}
sec_rule_registry() {
  echo "== rule registry agreement =="
  python3 python/wavetheorem/cli.py rules --check
}
sec_challenge() {
  echo "== challenge comparator (docs/32) =="
  # Every package with a proved claim must carry a Challenge.lean restating the
  # proved theorems as unproved statements; a weakened statement is a named
  # failure (TYPE_MISMATCH), not a pass. Fail-closed, bounded. The sabotage
  # test that keeps this honest is tests/test_challenge.py.
  python3 python/wavetheorem/cli.py challenge
}
sec_schema() {
  echo "== schema validity of fixtures =="
  python3 - <<'PY'
import json, sys
from jsonschema import Draft7Validator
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
}
sec_pytest() {
  echo "== pytest suite =="
  # The suite's exit status must reach the gate: capture to a run-scoped log
  # and branch on the real exit code (a `| tail` pipeline used to swallow a
  # red suite and still green the gate).
  pytest_log="$GATE_TMP/pytest.log"
  if ! python3 -m pytest tests -q > "$pytest_log" 2>&1; then
    tail -20 "$pytest_log"
    echo "pytest suite FAILED (full log: $pytest_log)"
    exit 1
  fi
  tail -3 "$pytest_log"
}
sec_doc_staleness() {
  echo "== doc staleness gate (self-test, then the docs) =="
  ./scripts/doc-staleness-check.sh --self-test
  ./scripts/doc-staleness-check.sh
}
sec_theorem_index() {
  echo "== theorem index (THEOREMS.md) =="
  if ! ./scripts/theorem-index.sh --check; then
    echo "theorem index FAILED"; exit 1
  fi
}
sec_publication_gate() {
  echo "== publication gate (research-gate: every README figure bound) =="
  # The committed registries must still match their sources (update_gate runs
  # in --check mode: regenerate to a temp dir, byte-compare), and the five
  # layers must pass on the publication as committed.
  python3 gate/update_gate.py --check
  PYTHONPATH="$RGATE" python3 -m research_gate.cli check .
}
sec_redaction() {
  echo "== redaction gate (zero residual) =="
  if ! ./scripts/check-redacted.sh; then
    echo "redaction gate FAILED"; exit 1
  fi
}
sec_nanoda() {
  echo "== independent kernel check (nanoda) =="
  # Work dir is run-scoped (trap 36): a stale tmp/nanoda-gate from a previous
  # session must never be read by this run.
  NANODA_GATE_WORK="$GATE_TMP/nanoda" ./scripts/nanoda-check.sh
  require_log "$GATE_TMP/nanoda/export.ndjson"
  require_log "$GATE_TMP/nanoda/nanoda.out"
  require_log "$GATE_TMP/nanoda/nanoda-bad.out"
}
sec_loom_reader() {
  echo "== Loom reader tests (upstream patch) =="
  loom_out=$( cd "$LARK" && LARK_LEAN=$HOME/.elan/bin/lean "$VENV" -m unittest tests.test_loom 2>&1 ) \
    || { printf '%s\n' "$loom_out" | tail -15; echo "Loom reader tests FAILED"; exit 1; }
  printf '%s\n' "$loom_out" | tail -3
}
sec_cert_recheck() {
  echo "== slot-copy certificate recheck =="
  ./scripts/cert-check.sh kernels/slot-copy-reduced/certificates/lark 2>&1 | tail -2
}
sec_patch_completeness() {
  echo "== upstream patch completeness (ADR-009; tracked + untracked) =="
  # Everything added to upstream must be inside the patch. The check now
  # enumerates the UNION of the tracked diff and the untracked additions under
  # the lean/Lark tree (2026-12-02 review: the tracked-only diff was vacuous
  # for the untracked 13 modules, and a BASE..HEAD diff is empty here because
  # HEAD == BASE). Includes its own --selftest negative control.
  ./scripts/check-patch.sh
}
sec_cache_key() {
  echo "== certificate cache-key regression (2026-12-02 review) =="
  # Proves the cert-check cache key changes when the effective material
  # changes (lark source, Lean toolchain, cert source), so a stale cache
  # cannot serve a hit for a recheck whose inputs differ.
  ./scripts/cert-cache-key-selftest.sh
}
sec_split_mutation_real() {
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
}

# --- main flow: run or skip each section ------------------------------------
run_section "toolchain-pin"      core      sec_toolchain
run_section "clean-build"        core      sec_clean_build
run_section "deploy-ledger"      core      sec_deploy_ledger

# campaign KV port: needs verifier-port/ (not distributed in this release
# tree), the 4.19 toolchain, and the pinned checkout. Inherently-external or
# make-deps dependency -> public skip.
if [ -d verifier-port ] && elan toolchain list 2>/dev/null | grep -q "leanprover/lean4:v4.19.0" \
   && { [ -d "$LARK/.git" ] || [ -f "$LARK/lean/lakefile.toml" ]; }; then
  run_section "campaign-419"     extended  sec_campaign_419
else
  skip_section "campaign-419"    public    "verifier-port/ (not distributed in this release tree) or the 4.19 toolchain or the pinned checkout is absent"
fi

run_section "cert-fixtures"      core      sec_cert_fixtures
run_section "rule-registry"      core      sec_rule_registry
run_section "challenge"          core      sec_challenge

if python3 -c "import jsonschema" 2>/dev/null; then
  run_section "schema"           extended  sec_schema
else
  skip_section "schema"          public    "python jsonschema not installed"
fi

run_section "pytest"             core      sec_pytest
run_section "doc-staleness"      core      sec_doc_staleness
run_section "theorem-index"      core      sec_theorem_index

# publication gate: research-gate is a pinned sibling of this tree (make deps
# reports its state); absent -> public skip, as the jsonschema section.
if [ -d "$RGATE/research_gate" ]; then
  run_section "publication-gate" core sec_publication_gate
else
  skip_section "publication-gate" public \
    "research-gate checkout absent (expected sibling of this tree; override with RESEARCH_GATE_DIR=...)"
fi
# The redaction gate is a property of the PUBLISHED tree, not of this development tree: this tree
# is where the real paths, hostnames and serials legitimately live (163 files carry them, by
# design). Running it here could only ever fail, which teaches everyone to ignore it. It runs where
# it means something -- in the export, and in CI on the published branch. `.publish/` is the marker
# that says "this is the development tree".
if [ -f .publish/exclude.txt ]; then
  skip_section "redaction"       public    "development tree: the redaction gate runs on the published export (see docs/38)"
else
  run_section "redaction"        core      sec_redaction
fi
run_section "nanoda"             core      sec_nanoda

if [ -n "$VENV" ] && [ -d "$LARK" ]; then
  run_section "loom-reader"      extended  sec_loom_reader
  if [ -x "$(dirname "$VENV")/lark" ]; then
    run_section "cert-recheck"   extended  sec_cert_recheck
  else
    if [ "$PUBLIC_TREE" -eq 1 ]; then
      skip_section "cert-recheck" public   "pinned checkout/venv absent (public tree; run make deps)"
    else
      skip_section "cert-recheck" required "venv present but its lark binary is missing/broken (make deps did not complete)"
    fi
  fi
else
  kind=public; [ "$PUBLIC_TREE" -eq 0 ] && kind=required
  skip_section "loom-reader"    "$kind"   "pinned Lark checkout and/or venv absent$([ "$PUBLIC_TREE" -eq 0 ] && echo ' in a tree that has the checkout (make deps incomplete)')"
  kind=public; [ "$PUBLIC_TREE" -eq 0 ] && kind=required
  skip_section "cert-recheck"   "$kind"   "pinned Lark checkout and/or venv absent$([ "$PUBLIC_TREE" -eq 0 ] && echo ' in a tree that has the checkout (make deps incomplete)')"
fi

run_section "patch-completeness" core      sec_patch_completeness
# needs the pinned lark CLI (the key hashes the checker's source and the toolchain), exactly like
# cert-recheck -- so it skips for the same reason instead of failing a fresh clone.
if [ -x "$VENV/bin/lark" ] && { [ -d "$LARK/.git" ] || [ -f "$LARK/lean/lakefile.toml" ]; }; then
  run_section "cache-key-regression" core  sec_cache_key
else
  skip_section "cache-key-regression" public "pinned Lark checkout and/or venv absent (make deps)"
fi

# split-mutation: the REAL C=256 comparison needs the inkling sibling tree
# (a separate repo, inherently external). The synthetic selftest always runs.
INK_BASE=[project-home]/projects/inkling/dist/pkg/inkling-kernel-handoff/programs/llm.fp8.loom
INK_SPLITS=[project-home]/projects/inkling/tools/c2/make_splits.py
if [ -f "$INK_BASE" ] && [ -f "$INK_SPLITS" ]; then
  export INK_BASE INK_SPLITS
  run_section "split-mutation"   extended  sec_split_mutation_real
else
  echo "== Q1 split-mutation: SKIPPED real pair (inkling tree absent); synthetic selftest only =="
  python3 scripts/check-split-mutation.py --selftest
  skip_section "split-mutation"  public    "inkling sibling tree absent; real C=256 comparison not run (synthetic selftest ran)"
fi

# --- verdict ----------------------------------------------------------------
n_skip=0
n_required_skip=0
for r in "${REC[@]}"; do
  IFS=$'\t' read -r name kind status reason <<< "$r"
  if [ "$status" = "SKIP" ]; then
    n_skip=$((n_skip+1))
    if [ "$kind" = "required" ]; then
      n_required_skip=$((n_required_skip+1))
    fi
  fi
done
if [ "$n_skip" -eq 0 ]; then
  VERDICT="PASS_FULL"
elif [ "$n_required_skip" -eq 0 ]; then
  VERDICT="PASS_PUBLIC"
else
  VERDICT="PASS_PARTIAL"
fi

if [ "$VERDICT" = "PASS_PUBLIC" ] || [ "$VERDICT" = "PASS_PARTIAL" ]; then
  echo "skipped: $n_skip section(s) named in $RECEIPT"
fi
echo "GATE: $VERDICT (receipt: $RECEIPT)"
