#!/usr/bin/env bash
# Toolchain hash pin (docs/31 item 3, docs/18 "Toolchain hash pin").
#
# `lean-toolchain` pins a git *ref*, not a hash. A silent upstream move of the
# ref — or a different build of the same commit — would change what our
# certificates mean without any diff in this repository. This script fails if
# the installed toolchain is not exactly the pinned one:
#
#   1. `lean --version` must report the pinned commit.
#   2. Each pinned binary (the kernel and the independent checker stack the
#      gate depends on) must match the pinned sha256, which was verified
#      byte-identical to the official release tarball.
#
# CPU only, no network, no card. Bounded: seconds.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.elan/bin:$PATH"

PIN=third_party/lean-toolchain-pin.json
[ -f "$PIN" ] || { echo "pin file missing: $PIN"; exit 1; }
want_commit=$(python3 -c 'import json; print(json.load(open("'"$PIN"'"))["commit"])')

echo "== toolchain hash pin =="
got_version=$(timeout 60 lean --version)
got_commit=$(printf '%s\n' "$got_version" | sed -n 's/.*commit \([0-9a-f]\{40\}\).*/\1/p')
if [ -z "$got_commit" ]; then
  echo "cannot parse a 40-hex commit from: $got_version"
  exit 1
fi
if [ "$got_commit" != "$want_commit" ]; then
  echo "TOOLCHAIN PIN FAIL: lean is at commit $got_commit, pin is $want_commit"
  echo "the $'lean-toolchain' ref no longer resolves to the pinned commit; do not run gates or trust certificates until this is resolved"
  exit 1
fi
echo "commit OK: $got_commit"

# Resolve the real toolchain bin dir through lake, which picks the toolchain
# named by the project's lean-toolchain file.
TBIN=$(timeout 120 lake env sh -c 'dirname "$(command -v lean)"')
[ -d "$TBIN" ] || { echo "cannot resolve toolchain bin dir via lake env"; exit 1; }

bad=0
while read -r name want; do
  [ "$name" = "note" ] && continue
  f="$TBIN/$name"
  if [ ! -f "$f" ]; then
    echo "PIN FAIL: $name missing from toolchain at $TBIN"; bad=1; continue
  fi
  got=$(sha256sum "$f" | cut -d' ' -f1)
  if [ "$got" != "$want" ]; then
    echo "PIN FAIL: $name is $got, pin is $want"; bad=1
  fi
done < <(python3 -c '
import json
d = json.load(open("'"$PIN"'"))["binaries"]
for k, v in d.items():
    if k != "note":
        print(k, v)')
if [ "$bad" -ne 0 ]; then
  echo "toolchain binary hashes do not match the pinned release artifact"
  exit 1
fi
echo "binary hashes OK (lean, nanoda_bin, leanexport, lean4lean, con-leche, con-ron)"
