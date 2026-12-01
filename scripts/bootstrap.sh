#!/usr/bin/env bash
# Bring a fresh CPU-only checkout to a green state.
#
# No sudo, no ROCm, no GPU, no network writes outside the Lean toolchain
# directory. Safe to run repeatedly.
set -euo pipefail
cd "$(dirname "$0")/.."

if ! command -v elan >/dev/null 2>&1 && [ ! -x "$HOME/.elan/bin/elan" ]; then
  echo "elan not found; installing to \$HOME/.elan (no sudo)"
  curl -sSfL --max-time 60 https://raw.githubusercontent.com/leanprover/elan/master/elan-init.sh -o /tmp/elan-init.sh
  sh /tmp/elan-init.sh -y --default-toolchain none
fi
export PATH="$HOME/.elan/bin:$PATH"

# The pinned toolchain in ./lean-toolchain is installed on demand by elan.
lean --version
lake build
./.lake/build/bin/wavetheorem-selftest
python3 python/wavetheorem/cli.py rules --check
echo
echo "green. next: read docs/00-HANDOFF.md"
