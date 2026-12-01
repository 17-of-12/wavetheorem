#!/usr/bin/env bash
# Independent kernel gate (docs/31 item 2, docs/18 "Independent kernel check").
#
# Our axiom audit and Lean's own kernel share a trust root: the audit calls
# Lean's collectAxioms inside the same Lean binary that elaborated the proofs.
# nanoda is a Lean kernel written in Rust (bundled in the Lean 4.36.0
# toolchain, pinned by third_party/lean-toolchain-pin.json). This script
#
#   1. exports the trusted surface — exactly the declarations the axiom audit
#      covers, plus their transitive closure — with leanexport,
#   2. re-checks the export with nanoda,
#   3. runs a sabotage control: a copy of the export with one proof term
#      substituted (replay_matches_sound's proof replaced by replay_sound's)
#      must be REFUSED. A checker that has never been shown to reject
#      something is not evidence.
#
# CPU only, no card. Every Lean invocation bounded. The export is
# leanexport's, not lake's: leanexport panics per missing constant but still
# exits 0, so step 1 fails closed on any panic in the export log — a renamed
# audited declaration must not silently shrink the checked surface.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.elan/bin:$PATH"

echo "== independent kernel (nanoda) =="
NANODA=$(timeout 120 lake env sh -c 'command -v nanoda_bin' 2>/dev/null) || NANODA=""
if [ -z "$NANODA" ] || [ ! -x "$NANODA" ]; then
  echo "nanoda_bin not found in the pinned toolchain; refusing to run the gate without the independent checker"
  exit 1
fi
TBIN=$(dirname "$NANODA")
[ -x "$TBIN/leanexport" ] || { echo "leanexport not found in toolchain"; exit 1; }

WORK="${NANODA_GATE_WORK:-$PWD/tmp/nanoda-gate}"
mkdir -p "$WORK"

# --- the trusted surface: exactly auditedDecls, no more, no less -------------
python3 - <<'PY' > "$WORK/audited-decls.txt"
import re
lines = open('WaveTheorem/Checks/AxiomAudit.lean').read().split('\n')
start = next(i for i, l in enumerate(lines) if 'def auditedDecls' in l)
end = next(i for i, l in enumerate(lines) if i > start and l.strip() == ']')
for l in lines[start:end]:
    m = re.search(r'``([A-Za-z0-9_?.]+)', l)
    if m:
        print(m.group(1))
PY
NDECLS=$(wc -l < "$WORK/audited-decls.txt")
if [ "$NDECLS" -lt 100 ]; then
  echo "extracted only $NDECLS audited declarations; AxiomAudit.lean changed shape, gate must not run on a shrunken surface"
  exit 1
fi

# --- export (bounded; fail closed on any exporter panic) ---------------------
timeout 300 lake env "$TBIN/leanexport" WaveTheorem -- \
  $(tr '\n' ' ' < "$WORK/audited-decls.txt") \
  > "$WORK/export.ndjson" 2> "$WORK/export.err"
# Fail closed (trap 36): read only what THIS invocation wrote — the export
# must exist and be non-empty, and the err log is this run's, not a stale one.
[ -s "$WORK/export.ndjson" ] || {
  echo "EXPORT EMPTY: $WORK/export.ndjson (leanexport produced nothing)"
  [ -f "$WORK/export.err" ] && cat "$WORK/export.err"
  exit 1
}
grep -q "PANIC\|not found in environment" "$WORK/export.err" && {
  echo "export incomplete — an audited declaration is missing from the environment:"
  cat "$WORK/export.err"
  exit 1
}

# --- configuration: the project's axiom policy -------------------------------
# permitted_axioms = docs/02 allowedAxioms plus Lean.trustCompiler, which the
# prelude itself references. unpermitted_axiom_hard_error=false means an
# unpermitted axiom is skipped from the environment but still a hard error if
# any exported declaration actually uses it — i.e. a sorry or native axiom in
# the trusted surface is refused, as the Lean-side audit intends.
cat > "$WORK/config.json" <<EOF
{
    "export_file_path": "$WORK/export.ndjson",
    "use_stdin": false,
    "permitted_axioms": ["propext", "Classical.choice", "Quot.sound", "Lean.trustCompiler"],
    "unpermitted_axiom_hard_error": false,
    "nat_extension": true,
    "string_extension": true,
    "print_success_message": true
}
EOF

timeout 300 "$NANODA" "$WORK/config.json" | tee "$WORK/nanoda.out"
[ -s "$WORK/nanoda.out" ] || { echo "NANODA LOG MISSING: $WORK/nanoda.out (checker produced no output)"; exit 1; }
grep -q "no typechecker errors" "$WORK/nanoda.out" || {
  echo "nanoda did not report a clean check"
  exit 1
}

# --- sabotage control: substitute a proof term, expect refusal ---------------
python3 - "$WORK/export.ndjson" "$WORK/export-bad.ndjson" <<'PY'
import json, sys
src, dst = sys.argv[1], sys.argv[2]
lines = [json.loads(l) for l in open(src)]
names = {}
for o in lines:
    if 'in' in o:
        if 'str' in o: names[o['in']] = ('s', o['str'])
        elif 'num' in o: names[o['in']] = ('n', o['num'])
def name_of(idx, depth=0):
    if depth > 16 or idx not in names: return "?"
    k, v = names[idx]
    pre = v.get('pre', 0)
    base = name_of(pre, depth + 1) if pre else ''
    return base + v['str'] if k == 's' else base + str(v['i'])
targets = {}
for i, o in enumerate(lines):
    if 'thm' in o:
        n = name_of(o['thm']['name']).replace('.', '')
        if n in ('WaveTheoremreplay_sound', 'WaveTheoremreplay_matches_sound'):
            targets[n] = (i, o)
if len(targets) != 2:
    sys.exit('sabotage control cannot find both replay theorems in the export; refusing to run')
i, o = targets['WaveTheoremreplay_matches_sound']
o['thm']['value'] = targets['WaveTheoremreplay_sound'][1]['thm']['value']
lines[i] = o
open(dst, 'w').write('\n'.join(json.dumps(x, separators=(',', ':')) for x in lines))
PY
sed "s|$WORK/export.ndjson|$WORK/export-bad.ndjson|" "$WORK/config.json" > "$WORK/config-bad.json"
set +e
timeout 300 "$NANODA" "$WORK/config-bad.json" > "$WORK/nanoda-bad.out" 2>&1
rc=$?
set -e
[ -s "$WORK/nanoda-bad.out" ] || { echo "SABOTAGE LOG MISSING: $WORK/nanoda-bad.out (refusal run wrote nothing)"; exit 1; }

# A non-zero exit is only a *rejection* if the checker's own error signature is
# in the log. A timeout (124), OOM/SIGKILL (137), abort/segv (134/139), or a
# missing/truncated input (I/O error, rc=1) is an OPERATIONAL failure, not
# evidence the checker refused the bad proof. Before the 2026-12-02 review this
# gate scored ANY non-zero exit with a non-empty log as "refused", so a timeout
# or a missing binary masqueraded as a successful refusal.
nanoda_exit_kind() { # $1=rc $2=log  -> echoes refused | accepted | operational
  local rc="$1" log="$2"
  case "$rc" in
    0) echo accepted; return ;;
    124|137|134|139|125|126|127) echo operational; return ;;
  esac
  if grep -Eq 'panicked at|assertion failed|type mismatch|type error|does not have type|typechecker error|elaboration' "$log"; then
    echo refused
  else
    echo operational
  fi
}
kind=$(nanoda_exit_kind "$rc" "$WORK/nanoda-bad.out")
if [ "$kind" = "accepted" ]; then
  echo "SABOTAGE CONTROL FAIL: nanoda ACCEPTED the export with a substituted proof term"
  cat "$WORK/nanoda-bad.out"
  exit 1
fi
if [ "$kind" != "refused" ]; then
  echo "SABOTAGE CONTROL FAIL: nanoda exited $rc WITHOUT a type-checking rejection signature"
  echo "(operational failure: timeout/OOM/missing-or-truncated input) - not a successful refusal:"
  cat "$WORK/nanoda-bad.out"
  exit 1
fi
echo "sabotage control OK: corrupted export refused (exit $rc, rejection signature present)"

# --- operational-failure control: prove the classifier is not a rubber stamp --
# Point the checker at a MISSING export file. It must be classified as an
# operational failure, NOT a refusal. If the classifier called this a refusal,
# the sabotage control could never tell a real rejection from a crash.
sed "s|$WORK/export-bad.ndjson|$WORK/definitely-missing-$$.ndjson|" "$WORK/config-bad.json" > "$WORK/config-missing.json"
set +e
timeout 120 "$NANODA" "$WORK/config-missing.json" > "$WORK/nanoda-missing.out" 2>&1
rcm=$?
set -e
[ -s "$WORK/nanoda-missing.out" ] || { echo "OPERATIONAL CONTROL: missing-export run wrote no log"; exit 1; }
kindm=$(nanoda_exit_kind "$rcm" "$WORK/nanoda-missing.out")
if [ "$kindm" != "operational" ]; then
  echo "OPERATIONAL CONTROL FAIL: a missing-export run (exit $rcm) was classified as '$kindm', not 'operational':"
  cat "$WORK/nanoda-missing.out"
  exit 1
fi
echo "operational-failure control OK: missing export classified as an operational failure (exit $rcm), not a refusal"
echo "nanoda gate OK: trusted surface accepted, corrupted export refused, operational failure not scored as a refusal"
