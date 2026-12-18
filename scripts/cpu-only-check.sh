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
# A section that RAN and skipped itself (an external dependency it could not reach)
# exits 3 and is recorded SKIP -- never PASS. That is the exit-code contract; see
# sec_deploy_ledger, which is the section that needed it (an unreachable [gpu-host] was
# recorded as PASS).
#
# EXIT 3 IS NOT ENOUGH TO SKIP (docs/50 row 98). Exit 3 is deliberately overloaded:
# a missing dependency is a legitimate SKIP, but a tool that genuinely FAILS with 3
# (a broken `lake`, a crashed helper that happens to use 3 for infra, a hung
# adjudicator) must not read as a dependency skip. So run_section treats 3 as SKIP
# only if the section SAID WHY: its output (stdout+stderr, teed to a run-scoped log)
# must carry at least one line matching the documented marker SKIP_MARKER_RE below --
# the token SKIP followed by ":" or "[", as every dependency-absent producer prints
# (LEDGER-CHECK SKIP:, patch-drift SKIP:, patch-check SKIP:, update_gate: SKIP:,
# selftest SKIP:, KVREAD-AGREE SKIP:, DECISION-REPLAY SKIP:, STRIDE-ADJUDICATION
# SKIP:, SKIP [core]:). A section that exits 3 with no such line is a FAIL. The
# marker line is recorded as the receipt's reason, so a skip names itself there too.
# Control seam: GATE_EXIT3_CONTROL=NAME replaces the named section's body with a
# SILENT `exit 3`, proving the gate goes red on a tool that exits 3 without a reason.
# The receipt (default tmp/gate-receipt.json, override with GATE_RECEIPT=...)
# names every section, its status (PASS/SKIP/FAIL), and its reason.
#
# USAGE
#   scripts/cpu-only-check.sh                the whole gate, as CI runs it
#   scripts/cpu-only-check.sh --only NAME    run exactly one section and exit with
#                that section's status: PASS or SKIP -> 0, FAIL -> 1, unknown NAME
#                -> 2. Before this the 2026-12-06 gate audit had to awk a section
#                body out of this file to reproduce a single check. In --only mode
#                the receipt's verdict is that section's own status instead of the
#                aggregate vocabulary above. If the named section reads `lake
#                build` output, the build runs FIRST and the run says so: a
#                prerequisite is announced, never silently skipped.
#   scripts/cpu-only-check.sh --help         the section names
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

# ---------------------------------------------------------------------------
# Arguments: the whole gate, or exactly one section (--only NAME)
# ---------------------------------------------------------------------------
# The set of section names is the set of dispatch call sites in this file --
# tests/test_gate_shape.py asserts every `sec_*` definition is dispatched and every
# dispatch names a definition, so the call sites cannot drift from the definitions
# and this list cannot drift from either.
known_sections() {
  grep -E '^[[:space:]]*(run_section|skip_section)[[:space:]]+"' "$0" | awk '{print $2}' | tr -d '"'
}

usage() {
  echo "usage: $(basename "$0") [--only SECTION]"
  echo "sections:"
  known_sections | sort -u | sed 's/^/  /'
}

# What a section needs beyond python3, so --only can RUN the prerequisite instead of
# quietly producing a receipt for a section that never really ran:
#   build     -- reads `lake build` output (the workspace binary / the built oleans)
#   toolchain -- needs elan's lake/lean installed, builds nothing here
#   deps      -- needs a `make deps` artifact (the venv's lark CLI, the venv itself)
#   none      -- python3 only
section_prereq() {
  case "$1" in
    clean-build|cert-fixtures|challenge|nanoda|stride-lemma|decision-replay) echo build ;;
    toolchain-pin|campaign-419)                      echo toolchain ;;
    cert-recheck|cache-key-regression|loom-reader)   echo deps ;;
    *)                                               echo none ;;
  esac
}

ONLY=""
case "${1:-}" in
  "") ;;
  --only)
    [ $# -ge 2 ] || { usage >&2; exit 2; }
    ONLY=$2; shift 2
    ;;
  --only=*)
    ONLY=${1#--only=}; shift
    ;;
  -h|--help)
    usage; exit 0
    ;;
  *)
    echo "unknown argument: $1" >&2; usage >&2; exit 2
    ;;
esac
[ $# -eq 0 ] || { echo "too many arguments: $*" >&2; usage >&2; exit 2; }

if [ -n "$ONLY" ] && ! known_sections | grep -qxF "$ONLY"; then
  echo "--only $ONLY: no such section" >&2
  usage >&2
  exit 2
fi
PREREQ=none
[ -n "$ONLY" ] && PREREQ=$(section_prereq "$ONLY")

GATE_TMP="$(mktemp -d "${TMPDIR:-/tmp}/cpu-only-gate.XXXXXX")" || exit 1
export GATE_TMP
echo "run-scoped gate dir: $GATE_TMP (kept for inspection; sections log here, nowhere else)"

# Fail closed on a section that ran but left no log (trap 36): a missing or
# empty log after a section is a named failure, not a green gate.
require_log() {
  [ -s "$1" ] || { echo "SECTION LOG MISSING: $1 (section ran but wrote nothing)"; exit 1; }
}

# The toolchain is a prerequisite of the whole gate, and of any --only target that
# builds or elaborates something. A python3-only section must not be blocked by a
# missing elan install -- that is how a section that needs nothing ended up looking
# like a section that could not run.
if [ "$PREREQ" != "none" ]; then
  command -v lake >/dev/null 2>&1 || { echo "lake not found; install elan and run `make deps` first"; exit 1; }
fi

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

# l1-dataflow-check.py lives in the loom-optimized tree (its programs and registry are
# there). Resolve: explicit file -> loom-optimized dir -> sibling checkout. Echoes the
# path, or returns 1 when nothing exists (the section turns that into a loud skip).
l1_dataflow_check_path() {
  local c
  for c in "${L1_DATAFLOW_CHECK:-}" \
           "${LOOM_OPTIMIZED_DIR:-[project-home]/projects/loom-optimized}/tools/c2/l1-dataflow-20261212/l1-dataflow-check.py" \
           "$(cd "$(dirname "$0")/../.." && pwd)/loom-optimized/tools/c2/l1-dataflow-20261212/l1-dataflow-check.py"; do
    [ -n "$c" ] && [ -f "$c" ] && { printf '%s\n' "$c"; return 0; }
  done
  return 1
}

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

# ONLY / ONLY_HIT / ONLY_STATUS: the --only filter and the single section's verdict.
# With no --only every section runs and ONLY_STATUS stays unused.
ONLY_HIT=0
ONLY_STATUS=""

# only_selected NAME -- does this dispatch call execute, given --only?
only_selected() { [ -z "$ONLY" ] || [ "$ONLY" = "$1" ]; }

# run_section NAME KIND FUNCNAME -- run FUNCNAME, capture output + exit code.
# Exit 0 records PASS; exit 3 means the section ran and skipped itself (its own
# dependency was unreachable) and records SKIP; anything else records FAIL and
# aborts the gate (the trap writes the receipt).
#
# CONSEQUENCE FOR SECTION BODIES (found by the 2026-12-06 mutation tests): bash
# ignores `set -e` inside a subshell that is invoked as part of a `||` list, so
# `( "$func" ) || rc=$?` does NOT abort a function at its first failing command --
# the function runs to the end and returns the LAST command's status. A section with
# more than one command must therefore forward each status itself (`cmd || return $?`
# -- the form sec_contract_propagation already uses), otherwise a failing early
# command is invisible and the section reports whatever the last command said. That
# is exactly how an arena-geometry `--selftest` returning 1 still recorded PASS.
# The documented skip-reason marker (docs/50 row 98): a section that exits 3 is a
# SKIP only if its output carries a line with the token SKIP followed by ":" or "[".
# Every dependency-absent producer prints such a line; a tool that fails with 3
# silently does not, and is recorded FAIL.
SKIP_MARKER_RE='SKIP[:[]'

run_section() {
  local name=$1 kind=$2 func=$3 rc=0 log reason
  only_selected "$name" || return 0
  ONLY_HIT=1
  log="$GATE_TMP/section-$name.log"
  # Control seam (docs/50 row 98): GATE_EXIT3_CONTROL=NAME replaces the named
  # section's body with a SILENT `exit 3` -- a tool that exits 3 without saying why.
  # The gate must record that as FAIL, not SKIP. A test seam only; never set in a
  # production run.
  if [ "${GATE_EXIT3_CONTROL:-}" = "$name" ]; then
    : > "$log"
    rc=3
  else
    # Run in a subshell so a failure is contained and reported as a section FAIL
    # rather than killing the shell. Output is teed to the run-scoped log (so the
    # exit-3 classifier can read the section's own words, stdout AND stderr) AND
    # streamed to the console, as before. PIPESTATUS[0] is the section's own exit
    # code; tee does not mask it.
    rc=0
    ( "$func" ) 2>&1 | tee "$log" || rc=${PIPESTATUS[0]}
  fi
  if [ $rc -eq 0 ]; then
    record "$name" "$kind" "PASS" "ran and passed"
    ONLY_STATUS="PASS"
  elif [ $rc -eq 3 ]; then
    # The section ran and exited 3. That is a SKIP only if it NAMED a reason (the
    # marker above); a tool that genuinely failed with 3 must not read as a
    # dependency skip (docs/50 row 98, the 2026-12-06 ledger defect one level up).
    reason=$(grep -m1 -E "$SKIP_MARKER_RE" "$log" 2>/dev/null) || reason=""
    if [ -n "$reason" ]; then
      # JSON-escape the free-text reason for the receipt (backslash, then quote).
      reason=$(printf '%s\n' "$reason" | sed 's/\\/\\\\/g; s/"/\\"/g')
      echo "SKIP [$kind]: $name -- $reason"
      record "$name" "$kind" "SKIP" "$reason"
      ONLY_STATUS="SKIP"
    else
      echo "FAIL [$kind]: $name -- exit 3 with no named skip reason: a tool that exits 3 without saying why is a failure, not a dependency skip (full output: $log)"
      record "$name" "$kind" "FAIL" "exit 3 with no named skip reason"
      exit 1
    fi
  else
    record "$name" "$kind" "FAIL" "exit $rc"
    exit 1
  fi
}
# skip_section NAME KIND REASON -- record an honest SKIP (dependency absent).
skip_section() {
  local name=$1 kind=$2 reason=$3
  only_selected "$name" || return 0
  ONLY_HIT=1
  echo "SKIP [$kind]: $name -- $reason"
  record "$name" "$kind" "SKIP" "$reason"
  ONLY_STATUS="SKIP"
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
  # reachable and contradicts the record. When it is NOT reachable the script exits 3, which
  # run_section records as SKIP -- the old `exit 0` recorded PASS, so an offline run claimed the
  # deployment had been verified when nothing had been read (2026-12-06 audit, defect 4). The
  # gate still stays usable offline: a SKIP on a core section does not fail the run.
  ./scripts/deploy-ledger-check.sh
}

sec_doc_pins() {
  echo "== hash tables in documents vs the tree (check-doc-pins) =="
  # The ledger check above verifies the machine anchors against the live host; it says nothing
  # about the sha256 tables written in prose, and that is the class W29-C had to catch by hand
  # (four wrong rows in one document, then a fifth pairing error introduced by the fix -- see
  # loom-optimized:docs/DETERMINISM-BOUNDARY-20261217.md §4). The checker lives in
  # loom-optimized's campaign refbase-20261215 (lane W31-B) as
  # loom-optimized:tools/c2/refbase-20261215/w31b-docpins/check_doc_pins.py, and checks this repository's
  # documents too: its corpus names `lean-kernel:docs/34-DEPLOYMENT-LEDGER.md` explicitly, so a
  # stale or mispaired hash in the ledger fails the gate that publishes the ledger.
  # Each command forwards its status: bash ignores `set -e` inside a subshell run as part of a
  # `||` list, so a silent tool must not be able to pass by being last.
  local checker
  checker="${LOOM_OPTIMIZED_DIR:-$(cd "$(dirname "$0")/../.." && pwd)/loom-optimized}"
  checker="$checker/tools/c2/refbase-20261215/w31b-docpins/check_doc_pins.py"
  if [ ! -f "$checker" ]; then
    echo "DOC-PINS SKIP: $checker is absent; the hash tables in documents were NOT verified this run."
    return 3
  fi
  python3 "$checker" --selftest | tail -1 || return 1
  python3 "$checker" --all --quiet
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
sec_claim_scope() {
  echo "== claim-scope schema validity of every manifest (docs/41) =="
  # The structured claim-scope vocabulary: every kernels/*/certificates/manifest.json
  # is validated against schemas/kernel-package.schema.json, and every claim's
  # scope against schemas/claim-scope.schema.json, plus the rules JSON Schema
  # cannot express (min <= max, the parametric-dimension agreement, and a proved
  # claim never being shape-less) which the script checks in code. This section
  # is the schema half only -- the coverage verdicts (--manifest/--invocation)
  # are exercised by tests/test_claim_scope.py in the pytest section, which also
  # runs the script's --selftest, so this section cannot pass vacuously.
  python3 scripts/check-claim-scope.py --check-schemas
}
sec_spec_identity() {
  echo "== spec.lean identity: every module-copy package spec is byte-identical to its library module =="
  # docs/50 row 87: a package's spec.lean that is a byte copy of a library module
  # (kvstore-paged-f16{,-live} -> WaveTheorem.Campaign.KvStorePaged, strata-r9700
  # -> WaveTheorem.Campaign.StrataR9700) was unenforced: no script compared them, so
  # a stale copy was invisible until a certificate was replayed. This section compares
  # every copy-kind spec.lean (one that opens with `import` and names its module in a
  # `# <Module>` header) to that module and fails, naming the package and both sha256,
  # on any byte difference. The --selftest leg carries the negative controls (byte
  # drift, missing module, header-less copy, unclassified spec), so the check cannot
  # pass vacuously. Standalone certificate specs copy no module and are named skips.
  python3 scripts/check-spec-identity.py --selftest || return $?
  python3 scripts/check-spec-identity.py || return $?
}
sec_arena_geometry() {
  echo "== arena geometry: every registered (program, storage, deck) triple =="
  # The static half of the gate that would have refused the f16 arena variant (AGENTS.md
  # trap 46): for a program plus the storage and deck it will be launched with, derive the
  # pool the service passes (`memory_bytes / (pos_bytes * planes)`, or the deck's explicit
  # per-region pool), and check the program's own `index.assume` on that pool argument
  # admits it -- alongside stride agreement, bounds, and coverage, so an unreadable or
  # partial input can never read as a pass. `--pairs` walks scripts/arena-pairs.json,
  # verifies every file's sha256 against the registry (drift is the named failure
  # UNPARSABLE_PAIR, never a silent skip) and re-derives each entry's verdict, so a
  # registered pair whose verdict moved fails here instead of shipping.
  # The anti-vacuous half first (2026-12-06 audit, defect 2): `--selftest` exercises
  # every refusal code the tool can emit -- with only `--pairs`, and every registered
  # pair expecting `refuse:*`, a parser regression that flipped a pass into a refuse
  # (or simply stopped reading files) was invisible, because the selftest that would
  # notice had never been invoked by anything.
  python3 scripts/arena-geometry-check.py --selftest || return $?
  python3 scripts/arena-geometry-check.py --pairs || return $?
}
sec_alloc_abi() {
  echo "== allocation/launch-ABI: deployed pin + registered arena pairs (allocation-check.py) =="
  # The static check that would have refused the C1 arm before it wedged the iGPU
  # (AGENTS.md trap 52): that variant inserted %slab into one kernel.def's launch(...)
  # list at the definition only, all 200 launch sites kept the base order, every
  # argument shifted one position, and the first real completion raised DATA_LOSS(15)
  # -> coredump -> GPU reset. Per programme the checker proves every buffer root a
  # view reads is declared and sized where it comes from, and every kernel.launch
  # call binds the kernel's launch(...) list positionally. The pin is docs/34's
  # LEDGER-LIVE line via a local copy in this tree; every registered arena pair's
  # programme is checked too (registry sha verified first, drift is a named FAIL).
  # The anti-vacuous half (2026-12-06 audit, defect 2, again): the driver's selftest
  # exercises the checker's built-in controls plus its synthetic ABI-drift control
  # (a definition-only launch-list insertion must FAIL with ABI_DRIFT while the
  # unmodified text PASSes -- on the pin's own text when present) and every failure
  # mode the gate must propagate or skip. A published export ships no programmes
  # and skips loudly (exit 3 + marker), never PASS.
  python3 scripts/allocation-abi-check.py --selftest || return $?
  python3 scripts/allocation-abi-check.py || return $?
}
sec_l1_dataflow() {
  echo "== L1 launch graph: dead producers and too-small bindings (loom-optimized l1-dataflow-check.py) =="
  # The gate class the C1 arm-B program slipped through on 2026-12-12
  # (loom-optimized tools/c2/c1-wrongout-20261212, records/sentinel-experiment-20261212.json):
  # the L1 equivalence gate compares kernels against fixtures and never reads the
  # program's launch graph, so a program whose producer kernel
  # (`@g_ink_attn_rel_slab`, `@g_ink_attn_rel_slab_log2`) had ZERO launch sites passed
  # 12/12 shapes bit-identically while the reader kept loading a slab at offset 65,536
  # past a 65,536-byte weight view -- a silent out-of-bounds read that answered
  # "17 x 23 -> User: 23 level: 23" when served. the allocation checker in
  # loom-optimized (tools/c2/apu-swastage-20261211/allocation-check.py) is blind to the same
  # class: its view_bytes returns None whenever the element count is not a literal, which is
  # exactly the view<[%tokens]x24x1024xf32> the C1
  # reader used, so it passed arm B with 4,756 views and 0 findings.
  # The tool lives in loom-optimized (tools/c2/l1-dataflow-20261212/l1-dataflow-check.py)
  # because that is where its programs and registry live; this section is its consumer on
  # this side and resolves it through $L1_DATAFLOW_CHECK, then $LOOM_OPTIMIZED_DIR, then
  # ../loom-optimized. Absent -> exit 3 with a named skip reason (never a silent PASS): a
  # gate section that cannot see its input must say so in the receipt.
  # `--selftest` runs the tool's built-in controls (the C1 defect reproduced in miniature,
  # correct-program base, orphan, static and dynamic overruns, template.apply sites) AND
  # re-verifies its program registry: every registered file's sha256 must match and every
  # registered verdict must still be the derived one, so the C1 arm-B program staying broken
  # is asserted, not assumed -- the doctrine scripts/arena-pairs.json uses for the same
  # problem (drift is a named failure, never a silent skip).
  local check
  check=$(l1_dataflow_check_path) || {
    echo "SKIP: l1-dataflow-check.py not found (set L1_DATAFLOW_CHECK or LOOM_OPTIMIZED_DIR)"
    return 3
  }
  python3 "$check" --selftest || return $?
  python3 "$check" --all || return $?
}
sec_stride_lemma() {
  echo "== stride-agreement lemma: Lean-backed stride adjudication (trap 46, proved half) =="
  # The static arena-geometry gate DETECTS a layout split by reading a program and its
  # storage declarations; this section is the PROVED companion: a (writer, reader)
  # stride pair is adjudicated over the deployed region (planes 16, pool 4,194,304) by
  # elaborating the verdict in Lean against WaveTheorem.Campaign.KvStorePaged.
  # The two pinned pairs are the adjudicated records: the deployed pair is consistent
  # (stride_agreement_consistent / deployed_stride_pair_consistent), the 2026-12-06
  # f16 split is REFUTED by a kernel-checked statement (stride_split_incoherent /
  # f16_arena_split_refuted), and the 2026-12-09 fp4 pair (1104, 1104) is consistent
  # over the fp4 pair region (planes 8, pool 4,194,304; kvPairRegion_nondegenerate /
  # fp4_pair_stride_consistent, decision 2026-12-09-fp4-parameter-space). --selftest
  # carries the wrong-branch controls: a driver whose branch disagrees with the
  # constants must fail to elaborate.
  python3 scripts/stride-agreement-check.py --selftest || return $?
  python3 scripts/stride-agreement-check.py 1024 1024 --expect consistent || return $?
  python3 scripts/stride-agreement-check.py 1024 2048 --expect refuted || return $?
  python3 scripts/stride-agreement-check.py 1104 1104 --expect consistent || return $?
}
sec_kvread_agree() {
  echo "== read-side KV agreement: claim obligation on Lark.KvReadAgree (kv_agree_iff) =="
  # ADR-019: the read-side address agreement (ADR-018's surviving work) is a claim
  # obligation, not a landed module nothing checks. The claim (kv_read_agreement) lives
  # in the kvstore-paged-f16 and kvstore-paged-f16-live manifests and names
  # kv_agree_iff in the pinned verifier tree, through a claim-level proof override
  # (schemas/kernel-package.schema.json claim.proof; the challenge comparator routes it
  # out of the main-tree twin set after validating shape, pin and declaration -- a
  # Challenge.lean cannot span the two toolchains). This checker carries the substance:
  # the sha pin, the declaration, the module build + elaboration, the axiom bar
  # (propext / Quot.sound -- the module's standard set), and the claim's scope strings
  # against the module's own ## Scope section. --selftest carries the negative controls
  # (pin drift, undeclared theorem, scope overreach, dropped exclusion, axiom breach,
  # malformed override): a gate that cannot fail is not a gate. No verifier tree ->
  # exit 3, recorded SKIP (the same contract as patch-drift / decision-replay).
  python3 scripts/kvread-agree-check.py --selftest || return $?
  python3 scripts/kvread-agree-check.py || return $?
}
sec_decision_replay() {
  echo "== decision records: every row in decisions/ replays (adjudicator, shas, registry, cert binding) =="
  # The durable-record half of the stride adjudication. scripts/stride-agreement-check.py
  # is the checker; a record under decisions/ is a claim that the checker, the
  # artifacts, the pair registry and the certificate still say what the record
  # says. Every row replays through all five legs (schema, adjudicator over its
  # checked_values, sha256 of each artifact, the registry entry's verdict
  # RE-DERIVED from the registered files, the cert binding); any drift is a
  # named failure, exit 1. The selftest carries the two negative controls - a
  # tampered checked_value must fail naming row+field, moved artifact bytes
  # must fail naming the file - so the replay cannot pass vacuously.
  python3 scripts/decision-replay.py --selftest || return $?
  python3 scripts/decision-replay.py || return $?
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
sec_open_items_table() {
  # A row appended without a newline becomes the tail of the previous row: the document still
  # renders, every number is still present, and no other leg parses this file. It happened twice
  # on 2026-12-10/11 and only a human diff caught it.
  python3 ./scripts/check-open-items-table.py
}

sec_privilege() {
  # The rule, the four shapes it catches and why they matter live in scripts/check-privilege.sh:
  #   scripts/check-privilege.sh                 # this tree
  #   scripts/check-privilege.sh <dir>           # any directory, for a planted control
  # Short version: a bare mutating systemctl is polkit action manage-units; pkcheck on this host
  # answers auth_admin_keep, so it asks the logged-in desktop session. On 2026-12-12 07:38:21 that
  # put an authorisation dialog on Shawn's screen during a fleet-filter install, and the window
  # drivers in this tree stop and start the production unit on every card window, where an
  # unanswered dialog leaves a restore path stuck.
  echo "== privilege: no mutating systemctl without sudo -n =="
  ./scripts/check-privilege.sh
}

sec_doc_staleness() {
  echo "== doc staleness gate (self-test, then the docs) =="
  ./scripts/doc-staleness-check.sh --self-test || return $?
  ./scripts/doc-staleness-check.sh
}
sec_docs_index() {
  echo "== docs index (docs/INDEX.md is generated and cannot drift) =="
  # Every doc carries front matter (status/owner/superseded_by); INDEX.md is
  # regenerated from it plus git dates and must match the committed file. A doc
  # without front matter, a duplicate number, or a doc absent from INDEX.md is a
  # named failure (exit 2), not a silent gap.
  python3 scripts/docs-index.py --check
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
  # PYTHONPATH is set on BOTH legs (2026-12-07, docs/50 row 8): the dispatch
  # condition below proves the checkout exists, and update_gate.py's own
  # token-coverage layer imports research_gate -- without PYTHONPATH it could
  # never import it and the layer silently never ran here. update_gate.py now
  # exits 3 (SKIP) when the import fails instead of printing a note and
  # exiting 0; run_section records exit 3 as SKIP, never PASS. Exit 3 here
  # also stops the second leg, which could not pass against the same broken
  # checkout anyway -- a skip is the honest verdict for the whole section.
  PYTHONPATH="$RGATE" python3 gate/update_gate.py --check || return $?
  PYTHONPATH="$RGATE" python3 -m research_gate.cli check . || return $?
}
sec_loom_publication() {
  echo "== loom-optimized publication gate (benchmark record under research-gate) =="
  local LOOM
  LOOM="${LOOM_OPTIMIZED_DIR:-$(cd "$(dirname "$0")/../.." && pwd)/loom-optimized}"
  if [ ! -x "$LOOM/gate/check.sh" ]; then
    # exit 3, not 0: the section did not run, so it must not be recorded PASS.
    echo "SKIP [core]: loom-optimized gate/check.sh absent at $LOOM; the benchmark record is not checked here"
    return 3
  fi
  # Two directions: derive --check catches a record edited without regenerating the document,
  # research-gate catches a number in the document that no record produces.
  if ! ( cd "$LOOM" && RESEARCH_GATE_DIR="$RGATE" bash gate/check.sh ); then
    echo "loom-optimized publication gate FAILED"; exit 1
  fi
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
  # HEAD == BASE). The comment used to CLAIM it ran its own --selftest negative
  # control (2026-12-06 audit, defect 3: it never did); now it does -- and the
  # section's exit code is the union of the two, so a check that passes while its
  # negative control would fail cannot green-light the gate. check-patch.sh exits 3
  # from --selftest when there is no patch/checkout to work against, which
  # run_section records as SKIP rather than PASS.
  local rc=0
  ./scripts/check-patch.sh || rc=$?
  [ $rc -eq 0 ] || { return $rc; }
  ./scripts/check-patch.sh --selftest || rc=$?
  return $rc
}

sec_patch_drift() {
  echo "== patch drift: does the committed patch still reproduce tmp/lark? =="
  # check-patch.sh compares the patch to the VENDORED checkout, so it catches an
  # internally incomplete patch and cannot catch the failure that recurs: patch
  # and checkout both agree, and both are behind the source tree.  That happened
  # twice in two dispatches (Lark.NumericFormats on 2026-12-07, Lark.KvReadAgree
  # on 2026-12-08), both passing patch-completeness.  scripts/patch-drift.py
  # answers the other question: every file the source tree changed since
  # BASE_COMMIT is in the patch, the vendored bytes equal the source bytes, and
  # the patch carries nothing the tree does not.  Its --selftest runs one
  # negative control per leg and names each, so a leg whose parsing fails cannot
  # report PASS (ADR-021).  Exit 3 means there is no vendored patch to check --
  # run_section records that as SKIP, not PASS.
  local rc=0
  python3 scripts/patch-drift.py || rc=$?
  [ $rc -eq 0 ] || [ $rc -eq 3 ] || return $rc
  local drift_rc=$rc
  rc=0
  python3 scripts/patch-drift.py --selftest || rc=$?
  [ $rc -eq 0 ] || return $rc
  return $drift_rc
}
sec_contract_propagation() {
  echo "== contract propagation: change surface, staleness, every kernel contract =="
  # Catches four failures, each of which shipped at least once:
  #  (a) a template contract that is `null`, so every package copied from
  #      kernels/_template is born invalid (fixed 2026-12-06);
  #  (b) a changed declared variable leaving claims looking valid (must be STALE);
  #  (c) the tool losing its three-verdict discipline (selftest);
  #  (d) a contract OUTSIDE the template that is schema-invalid -- q3's sat
  #      unnoticed until 2026-12-07 because only the template was checked
  #      (docs/50 row 13). check-contracts.py validates every
  #      kernels/*/contract.json against schemas/contract.schema.json, keeps
  #      the template check (the template is a promise about new packages),
  #      and carries synthetic negative controls of its own -- a checker that
  #      stopped reading files fails its selftest, so this leg cannot pass
  #      vacuously.
  python3 scripts/change-impact.py --selftest || return 1
  python3 scripts/check-contracts.py --selftest || return $?
  python3 scripts/check-contracts.py || return $?
  if python3 scripts/change-impact.py --changed position_bytes=4096 >/dev/null 2>&1; then
    echo "  FAIL: a value that violates a declared constraint was accepted"
    return 1
  fi
  echo "  negative control: position_bytes=4096 refused as STALE"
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

# --only on a section that reads `lake build` output runs the build FIRST and says
# so: a prerequisite is announced, never silently skipped (clean-build is the build).
if [ -n "$ONLY" ] && [ "$PREREQ" = build ] && [ "$ONLY" != "clean-build" ]; then
  echo "--only $ONLY: this section reads \`lake build\` output -- running the build first"
  sec_clean_build
fi

# --- main flow: run or skip each section ------------------------------------
run_section "toolchain-pin"      core      sec_toolchain
run_section "clean-build"        core      sec_clean_build
run_section "deploy-ledger"      core      sec_deploy_ledger
run_section "doc-pins"           core      sec_doc_pins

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

# claim-scope schema validity: core, and it needs only python3 -- jsonschema is
# used when present, and the script's own structural validator covers a tree
# without it (unlike the extended `schema` section, which skips instead).
run_section "claim-scope"       core      sec_claim_scope
run_section "spec-identity"     core      sec_spec_identity
run_section "arena-geometry"    core      sec_arena_geometry
run_section "alloc-abi"         core      sec_alloc_abi
run_section "l1-dataflow"     core      sec_l1_dataflow
run_section "stride-lemma"      core      sec_stride_lemma
run_section "kvread-agree"      core      sec_kvread_agree
run_section "decision-replay"   core      sec_decision_replay
# contract-propagation needs only python3, so it belongs with the python-only group
# above. It used to be dispatched from the `if [ -x "$VENV_DIR/lark" ]` guard further
# down (and, before that, its whole branch could never resolve): in a tree without
# the venv's lark binary the section disappeared from the receipt -- neither PASS nor
# SKIP -- while the gate still printed a verdict (2026-12-06 audit, defect 1).
run_section "contract-propagation" core   sec_contract_propagation

if python3 -c "import jsonschema" 2>/dev/null; then
  run_section "schema"           extended  sec_schema
else
  skip_section "schema"          public    "python jsonschema not installed"
fi

run_section "pytest"             core      sec_pytest
run_section "doc-staleness"      core      sec_doc_staleness
run_section "open-items-table"   core      sec_open_items_table
run_section "privilege"          core      sec_privilege
run_section "docs-index"         core      sec_docs_index
run_section "theorem-index"      core      sec_theorem_index

# publication gate: research-gate is a pinned sibling of this tree (make deps
# reports its state); absent -> public skip, as the jsonschema section.
if [ -d "$RGATE/research_gate" ]; then
  run_section "publication-gate" core sec_publication_gate
  run_section "loom-publication" core sec_loom_publication
else
  skip_section "publication-gate" public \
    "research-gate checkout absent (expected sibling of this tree; override with RESEARCH_GATE_DIR=...)"
  skip_section "loom-publication" public \
    "research-gate checkout absent (the loom-optimized benchmark record is only bound by it)"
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
run_section "patch-drift"        core      sec_patch_drift
# needs the pinned lark CLI (the key hashes the checker's source and the toolchain), exactly like
# cert-recheck -- so it skips for the same reason instead of failing a fresh clone.
# VENV is the interpreter (…/bin/python), so the CLI is its sibling, not "$VENV/bin/lark". The old
# form could never resolve, which made this section skip unconditionally and look green.
# contract-propagation used to be dispatched from here too despite needing only
# python3 -- it now runs from the python-only group above.
VENV_DIR=$(dirname "$VENV")
if [ -x "$VENV_DIR/lark" ] && { [ -d "$LARK/.git" ] || [ -f "$LARK/lean/lakefile.toml" ]; }; then
  run_section "cache-key-regression" core  sec_cache_key
else
  skip_section "cache-key-regression" public "pinned Lark checkout and/or venv absent (make deps)"
fi

# split-mutation: the REAL C=256 comparison needs the inkling sibling tree
# (a separate repo, inherently external). The synthetic selftest always runs.
# Sibling repo, resolved relatively so a published tree carries no absolute home path.
# These were the literal placeholder `[project-home]/...`, which never resolves: the
# section reported "inkling sibling tree absent" while both files were present on disk.
ROOT_DIR=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
INK_BASE=${INK_BASE:-$ROOT_DIR/../inkling/dist/pkg/inkling-kernel-handoff/programs/llm.fp8.loom}
INK_SPLITS=${INK_SPLITS:-$ROOT_DIR/../inkling/tools/c2/make_splits.py}
if [ -f "$INK_BASE" ] && [ -f "$INK_SPLITS" ]; then
  export INK_BASE INK_SPLITS
  run_section "split-mutation"   extended  sec_split_mutation_real
else
  # In --only mode this inline selftest belongs to the split-mutation section, so it
  # runs only when that section is the selected one (or in a full run).
  if only_selected "split-mutation"; then
    echo "== Q1 split-mutation: SKIPPED real pair (inkling tree absent); synthetic selftest only =="
    python3 scripts/check-split-mutation.py --selftest
  fi
  skip_section "split-mutation"  public    "inkling sibling tree absent; real C=256 comparison not run (synthetic selftest ran)"
fi

# --- --only: the receipt describes one section, so the verdict is its status ----
if [ -n "$ONLY" ]; then
  VERDICT=${ONLY_STATUS:-FAIL}
  echo "GATE: $VERDICT (only: $ONLY; receipt: $RECEIPT)"
  if [ "$VERDICT" = "FAIL" ]; then
    exit 1
  fi
  exit 0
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
