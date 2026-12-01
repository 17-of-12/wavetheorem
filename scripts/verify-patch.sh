#!/usr/bin/env bash
# Prove the pinned-verifier patch from a pristine base: clone, apply, test.
#
# This replaces the old habit of keeping a 4 GB `verify-lark` checkout around
# "in case". A verification that has to be maintained is a verification that
# quietly goes stale; this one is rebuilt on demand and thrown away.
#
#   scripts/verify-patch.sh            # verify, then delete the throwaway clone
#   scripts/verify-patch.sh --keep     # leave it at tmp/.verify-patch for digging
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
PATCH=third_party/lark-patch/lark-loom-v0.patch
BASE=$(cat third_party/lark-patch/BASE_COMMIT)
WORK=tmp/.verify-patch
KEEP=0
[ "${1:-}" = "--keep" ] && KEEP=1

[ -d tmp/lark/.git ] || { echo "missing tmp/lark (the pinned checkout); see docs/07"; exit 1; }

cleanup() { [ $KEEP -eq 1 ] || rm -rf "$WORK"; }
trap cleanup EXIT

rm -rf "$WORK"
echo "== cloning base $BASE =="
git clone -q --no-hardlinks tmp/lark "$WORK"
( cd "$WORK" && git reset --hard -q "$BASE" && git clean -qfd )

echo "== applying $PATCH =="
git -C "$WORK" apply --check "$ROOT/$PATCH"
git -C "$WORK" apply "$ROOT/$PATCH" 2>&1 | sed 's/^/  /' || true

export PATH="$HOME/.elan/bin:$PATH"
export LARK_LEAN="$HOME/.elan/bin/lean"
export PYTHONPATH="$WORK"
cd "$WORK"

echo "== loom tests =="
python3 -m pytest tests/test_loom.py -q 2>&1 | tail -2
echo "== upstream suite =="
python3 -m pytest tests/test_lark.py -q 2>&1 | tail -2
echo "== Lean modules the patch adds =="
( cd lean && lake build Lark.InOutModel Lark.InOutModelScalar Lark.Preserve \
      Lark.UniqueWriter Lark.IndexInj Lark.IndexEval Lark.ZeroState \
      Lark.ZeroStateValue Lark.Indirect Lark.IndirectPreserve 2>&1 | tail -3 )

echo
echo "verified from a pristine base: apply + tests + Lean modules"
[ $KEEP -eq 1 ] && echo "clone kept at $WORK" || true
