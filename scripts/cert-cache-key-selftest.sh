#!/usr/bin/env bash
# Regression test for the cert-check cache key (2026-12-02 review, concern 5).
#
# The key must CHANGE when the effective material changes, so a stale cache
# cannot serve a hit for a recheck whose inputs differ. We prove it by
# perturbing one input at a time (in a SCRATCH copy, never the tree) and
# asserting the key changes:
#   1. the lark checker's source (the code the recheck actually runs)
#   2. the resolved Lean toolchain (swap the active pin for another toolchain)
#   3. a certificate source file
# The toolchain-swap case is skipped if only one toolchain is installed.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
CERT="$ROOT/kernels/slot-copy-reduced/certificates/lark"
key_for() { ( cd "$ROOT" && ./scripts/cert-check.sh --key "$1" ); }
base=$(key_for "$CERT")
echo "baseline key: $base"
fail=0
check_diff() { # $1=label $2=newkey
  if [ "$2" != "$base" ]; then
    echo "PASS  $1: key changed (${base:0:12} -> ${2:0:12})"
  else
    echo "FAIL  $1: key UNCHANGED - a stale cache would wrongly hit"; fail=1
  fi
}

# 1) lark checker source
src=$(./scripts/cert-manifest.sh "$CERT" | sed -n 's/^lark-source: //p')
if [ -n "$src" ] && [ -d "$src" ]; then
  d=$(mktemp -d); cp -r "$src" "$d/lk"; echo "// perturbation" >> "$d/lk/loom.py"
  check_diff "lark checker source" "$(CERT_MANIFEST_LARK_SRC="$d/lk" key_for "$CERT")"
  rm -rf "$d"
else
  echo "SKIP  lark checker source (no resolvable lark source)"
fi

# 2) resolved Lean toolchain (find any installed toolchain with a different version)
cur_ver=$(./scripts/cert-manifest.sh "$CERT" | sed -n 's/^lean-version: //p')
alt_bin=""
for tb in "$HOME"/.elan/toolchains/*/bin/lean; do
  [ -x "$tb" ] || continue
  if [ "$("$tb" --version 2>&1 | head -1)" != "$cur_ver" ]; then alt_bin="$tb"; break; fi
done
if [ -n "$alt_bin" ]; then
  check_diff "resolved Lean toolchain" "$(LARK_LEAN="$alt_bin" key_for "$CERT")"
else
  echo "SKIP  resolved Lean toolchain (only one toolchain installed)"
fi

# 3) a certificate source file
d=$(mktemp -d); cp -r "$CERT" "$d/cert"; rm -rf "$d/cert/.lake"; echo "// perturbation" >> "$d/cert/Main.lean"
check_diff "certificate source" "$(key_for "$d/cert")"
rm -rf "$d"

if [ "$fail" -ne 0 ]; then
  echo "cert cache-key regression: FAIL"
  exit 1
fi
echo "cert cache-key regression: PASS (key tracks the effective material)"
