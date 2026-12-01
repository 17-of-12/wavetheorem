#!/usr/bin/env bash
# Proof-cost gate for generated certificates.
#
# Why it exists: a generated certificate reached 2,375 lines / 202 KB and spent
# >12 min at 9.4 GB RSS, because it materialised the reference as a literal list
# of thousands of terms and then closed its obligations with `decide` over the
# trace, with `set_option maxHeartbeats 100000000` papering over the cost. Lean
# is single-threaded per file, so no amount of cores fixes that; the proof has to
# be structured (cite the lemma, do not enumerate).
#
#   scripts/check-proof-cost.sh [paths...]     # default: any Main.lean outside tmp/
#
# Exit 1 on any violation, so it can gate a batch.
set -uo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
CALLER_PWD=$(pwd)
cd "$ROOT"

# Resolve arguments against the caller's directory, not the repo root, and refuse
# to report success for zero checked files: a skipped path is not a pass. Both
# defects were found on 2026-11-24 - calling the gate from tmp/lark printed
# "proof-cost: ok" having checked nothing at all.
resolve() { case "$1" in /*) printf '%s\n' "$1" ;; *) printf '%s\n' "$CALLER_PWD/$1" ;; esac; }

HB_LIMIT=1000000      # 10x Lean's default; a certificate needing more is a design smell
DECIDE_LIMIT=20       # `decide` uses per certificate, mostly on small concrete facts

if [ $# -gt 0 ]; then
  MAPFILE=()
  for a in "$@"; do MAPFILE+=("$(resolve "$a")"); done
else
  mapfile -t MAPFILE < <(find . -name 'Main.lean' -not -path './tmp/*' -not -path './.lake/*' 2>/dev/null)
fi

[ ${#MAPFILE[@]} -eq 0 ] && { echo "proof-cost: no certificates to check (ok)"; exit 0; }

fail=0
checked=0
for f in "${MAPFILE[@]}"; do
  if [ ! -f "$f" ]; then echo "MISSING $f"; fail=1; continue; fi
  checked=$((checked+1))
  bytes=$(wc -c < "$f"); lines=$(wc -l < "$f")

  # 1. heartbeat ceiling
  hb=$(grep -oE 'maxHeartbeats[[:space:]]+[0-9]+' "$f" | grep -oE '[0-9]+' | sort -n | tail -1)
  if [ -n "${hb:-}" ] && [ "$hb" -gt "$HB_LIMIT" ]; then
    echo "FAIL $f: maxHeartbeats $hb > $HB_LIMIT (raising the ceiling hides an expensive strategy)"
    fail=1
  fi

  # 2. decide over the trace rather than citing a structural lemma
  ndecide=$(grep -cE '^[[:space:]]*decide[[:space:]]*$' "$f" || true)
  if [ "${ndecide:-0}" -gt "$DECIDE_LIMIT" ]; then
    echo "FAIL $f: $ndecide bare 'decide' proofs > $DECIDE_LIMIT"
    fail=1
  fi

  # 3. a reference materialised as one enormous literal list
  biggest=$(awk '{ if (length($0) > m) m = length($0) } END { print m+0 }' "$f")
  if [ "$biggest" -gt 20000 ]; then
    echo "FAIL $f: longest line is $biggest chars - the reference is a literal list, not a spec"
    fail=1
  fi

  # 4. structural obligations must be present when the shape is structural
  if ! grep -qE 'UniqueWriter|slotCopy_exactly_once|rowMajorRect_nodup' "$f"; then
    echo "WARN $f: no structural lemma cited (coverage is probably exhaustive)"
  fi

  printf 'ok   %-50s %6s lines %8s bytes %s decide\n' "$f" "$lines" "$bytes" "${ndecide:-0}"
done

if [ "$checked" -eq 0 ]; then
  echo "proof-cost: FAILED - zero certificates checked (nothing was verified)"; exit 2
fi
[ $fail -eq 0 ] && echo "proof-cost: ok ($checked checked)" || { echo "proof-cost: FAILED"; exit 1; }
