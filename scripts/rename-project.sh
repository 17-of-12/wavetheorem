#!/usr/bin/env bash
# Rename the project identity: WaveTheorem -> WaveTheorem.
#
# The public identity (WaveTheorem, repo `wavetheorem`) was settled on 2026-11-24;
# the Lean namespace, lake package and Python package still say WaveTheorem. This
# script performs that migration as one atomic, verifiable step.
#
#   scripts/rename-project.sh              # dry run: print every change
#   scripts/rename-project.sh --apply      # perform it, then verify
#
# What it does NOT touch: docs/00-HANDOFF.md, docs/04-DECISIONS.md, docs/1x and
# anything else that is a historical record. Renaming inside those would falsify
# what was written at the time; they get a forward reference instead, and the
# dry run prints the list of files that still mention the old name.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
APPLY=0
[ "${1:-}" = "--apply" ] && APPLY=1

[ -d .git ] || { echo "refusing: $ROOT is not a git checkout"; exit 1; }

# Code and configuration only: identifiers, imports, package names, paths that
# are read by the build or by scripts. Never prose.
CODE_GLOBS=(
  '*.lean'
  'lakefile.toml'
  'lake-manifest.json'
  'scripts/*.sh'
  'python/**/*.py'
  'rules/*.toml'
  'schemas/*.json'
  'tests/*.py'
)

# Path renames, applied with git mv so history follows the file.
RENAMES=(
  'WaveTheorem|WaveTheorem'
  'WaveTheorem.lean|WaveTheorem.lean'
  'python/wavetheorem|python/wavetheorem'
)

echo "== path renames =="
for pair in "${RENAMES[@]}"; do
  from=${pair%%|*}; to=${pair##*|}
  if [ -e "$from" ]; then
    echo "  $from -> $to"
    [ $APPLY -eq 1 ] && git mv "$from" "$to"
  fi
done

# The list is computed AFTER the renames: a file inside a renamed directory
# kept its old path in the list and was skipped, which left `import WaveTheorem.*`
# behind and broke the build. Ordering here is load-bearing.
mapfile -t CODE_FILES < <(
  for g in "${CODE_GLOBS[@]}"; do
    # shellcheck disable=SC2086
    find . -path ./tmp -prune -o -path ./.git -prune -o -path ./.lake -prune \
           -path ./out -prune -o -type f -name "${g##*/}" -print
  done | sort -u
)

echo "== identifier substitutions (code only) =="
changed=0
for f in "${CODE_FILES[@]}"; do
  [ -f "$f" ] || continue
  n=$(grep -cE 'WaveTheorem|wavetheorem' "$f" 2>/dev/null || true)
  [ "${n:-0}" -eq 0 ] && continue
  echo "  $f ($n)"
  changed=$((changed+1))
  if [ $APPLY -eq 1 ]; then
    sed -i 's/WaveTheorem/WaveTheorem/g; s/wavetheorem/wavetheorem/g' "$f"
  fi
done
[ $changed -eq 0 ] && echo "  (nothing to do)"

echo "== historical documents left alone (expected to still say WaveTheorem) =="
grep -rlE 'WaveTheorem|wavetheorem' docs README.md 2>/dev/null | sort | sed 's/^/  /' || true

if [ $APPLY -eq 0 ]; then
  echo
  echo "dry run: nothing written. Re-run with --apply, then verify:"
  echo "  export PATH=\"\$HOME/.elan/bin:\$PATH\" && lake build"
  echo "  ./.lake/build/bin/wavetheorem-selftest"
  echo "  python3 python/wavetheorem/cli.py rules --check"
  exit 0
fi

echo
echo "== verifying =="
export PATH="$HOME/.elan/bin:$PATH"
lake build
if [ -x .lake/build/bin/wavetheorem-selftest ]; then
  ./.lake/build/bin/wavetheorem-selftest
elif [ -x .lake/build/bin/wavetheorem-selftest ]; then
  ./.lake/build/bin/wavetheorem-selftest
fi
python3 python/wavetheorem/cli.py rules --check 2>/dev/null \
  || python3 python/wavetheorem/cli.py rules --check
echo "rename complete; review the diff, then update README/docs/13 by hand"
