#!/usr/bin/env bash
# Probe: does an address rewrite that the pure-expression rules license change
# the emitted machine code?
#
# This is the cheapest and most useful measurement in the project. If the answer
# is "no" for a rule family, spending GPU budget on that family is waste, and the
# campaign should move to a dimension the compiler does not already normalise.
#
# Requires: clang with an amdgcn target. No ROCm installation, no GPU and no
# device library are needed (-nogpulib). Verified working on the CPU-only
# workstation with clang 21.1.8.
set -euo pipefail

CLANG="${CLANG:-clang}"
CPU="${CPU:-gfx1201}"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT

emit() {  # emit <name> <body-line>
  local name="$1"; shift
  cat > "$OUT/$name.cl" <<EOF
__kernel void $name(__global ulong *out, ulong base, uint lane) {
  out[lane] = $*;
}
EOF
  "$CLANG" -x cl -cl-std=CL2.0 -target amdgcn-amd-amdhsa -mcpu="$CPU" -nogpulib \
      -O2 -S -o "$OUT/$name.s" "$OUT/$name.cl"
}

emit mul16 "base + (ulong)lane * 16ul"
emit shl4  "base + ((ulong)lane << 4)"

# Compare instruction streams only: drop symbol names and metadata, which
# necessarily differ between two differently named kernels.
strip() {
  grep -E '^\s+[sv]_|^\s+global_|^\s+ds_|^\s+s_endpgm' "$1" | sed -E 's/;.*$//; s/[[:space:]]+$//'
}

echo "clang: $("$CLANG" --version | head -1)"
echo "target: amdgcn-amd-amdhsa -mcpu=$CPU"
echo
echo "--- instructions: mul by 16 ---"
strip "$OUT/mul16.s"
echo
echo "--- instructions: shift left 4 ---"
strip "$OUT/shl4.s"
echo
if diff -q <(strip "$OUT/mul16.s") <(strip "$OUT/shl4.s") >/dev/null; then
  echo "VERDICT: identical instruction streams."
  echo "         The pure.mul_pow2_to_shl rule family cannot change this code."
  echo "         Do not spend GPU budget on it; search a dimension that survives -O2."
else
  echo "VERDICT: instruction streams differ (see diff below)."
  diff <(strip "$OUT/mul16.s") <(strip "$OUT/shl4.s") || true
fi
