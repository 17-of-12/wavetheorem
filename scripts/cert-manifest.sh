#!/usr/bin/env bash
# Compute a canonical manifest of the EFFECTIVE material a certificate recheck
# depends on, for cert-check.sh's content-addressed cache key.
#
# The old key hashed the certificate files plus the SHA256 of the `lark` and
# `lean` BINARIES. Both are wrappers, not the effective material:
#   * .venv-lark/bin/lark is a ~200-byte Python entry point into an EDITABLE
#     install - the checker's real source lives in the lark_kernels package
#     dir the venv resolves to, not in the entry point;
#   * ~/.elan/bin/lean is a ~14 MB elan LAUNCHER that dispatches to whichever
#     toolchain the surrounding `lean-toolchain` selects.
# So the old key stayed constant when the checker's source, the active Lean
# toolchain, or the verifier's Lean modules changed - a stale cache hit.
# This manifest binds the effective material instead (2026-12-02 review).
#
#   scripts/cert-manifest.sh [cert-dir]
# Honours LARK_BIN, LARK_LEAN, CERT_MANIFEST_LARK_SRC (override the lark
# source for tests). Prints the manifest to stdout; the caller hashes it.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
CERT=${1:-"$ROOT/kernels/slot-copy-reduced/certificates/lark"}
CERT=$(cd "$CERT" && pwd)

if [ -z "${LARK_BIN:-}" ]; then
  if [ -x "$ROOT/.venv-lark/bin/lark" ]; then LARK_BIN="$ROOT/.venv-lark/bin/lark"
  else LARK_BIN="$ROOT/tmp/venv-lark/bin/lark"; fi
fi
LEAN_BIN=${LARK_LEAN:-"$HOME/.elan/bin/lean"}

# Resolve the lark_kernels source dir the CLI actually loads.
resolve_lark_src() {
  if [ -n "${CERT_MANIFEST_LARK_SRC:-}" ]; then echo "$CERT_MANIFEST_LARK_SRC"; return; fi
  local py; py="$(dirname "$LARK_BIN")/python3"
  [ -x "$py" ] || py="$(dirname "$LARK_BIN")/python"
  local src=""
  if [ -x "$py" ]; then
    src=$("$py" -c 'import lark_kernels, os; print(os.path.dirname(lark_kernels.__file__))' 2>/dev/null) || src=""
  fi
  if [ -n "$src" ] && [ -d "$src" ]; then echo "$src"; return; fi
  # Fallback: the pinned checkout in this tree (what `make deps` installs).
  for c in third_party/lark/lark_kernels tmp/lark/lark_kernels; do
    if [ -d "$ROOT/$c" ]; then echo "$ROOT/$c"; return; fi
  done
  echo "" 
}
LARK_SRC=$(resolve_lark_src)

LARK=third_party/lark
[ -d "$LARK/.git" ] || LARK=tmp/lark

echo "# cert-manifest v1"
echo "# cert=$CERT"

# 1) certificate files (excluding *.log)
echo "[cert-files]"
( cd "$CERT" && find . -type f ! -name '*.log' ! -path './.lake/*' -print0 | sort -z | xargs -0 sha256sum ) | sed 's|\t\./|\t|'

# 2) lark python source (the checker itself) + python/lark identity
echo "[lark-python]"
if [ -n "$LARK_SRC" ] && [ -d "$LARK_SRC" ]; then
  ( cd "$LARK_SRC" && find . -type f -name '*.py' -print0 | sort -z | xargs -0 sha256sum ) | sed 's|\t\./|\t|'
  py="$(dirname "$LARK_BIN")/python3"; [ -x "$py" ] || py="$(dirname "$LARK_BIN")/python"
  echo "python-version: $("$py" --version 2>&1 | head -1)"
  echo "lark-version: $("$py" -c 'import importlib.metadata as m; print(m.version("lark_kernels"))' 2>/dev/null || echo unknown)"
  echo "lark-source: $LARK_SRC"
else
  echo "lark-source: MISSING (no resolvable lark_kernels; key degrades to the entry point)"
  sha256sum "$LARK_BIN" 2>/dev/null | sed 's|^|entrypoint: |'
fi

# 3) the verifier's Lean layer (the modules a cert may import)
echo "[lark-lean]"
if [ -d "$ROOT/$LARK/lean/Lark" ]; then
  ( cd "$ROOT/$LARK/lean/Lark" && find . -type f -name '*.lean' -print0 | sort -z | xargs -0 sha256sum ) | sed 's|\t\./|\t|'
else
  echo "lark-lean: MISSING ($ROOT/$LARK/lean/Lark)"
fi

# 4) patch identity (BASE_COMMIT + the patch file)
echo "[patch]"
if [ -f "$ROOT/third_party/lark-patch/lark-loom-v0.patch" ]; then
  ( cd "$ROOT" && sha256sum third_party/lark-patch/lark-loom-v0.patch third_party/lark-patch/BASE_COMMIT )
else
  echo "patch: MISSING"
fi

# 5) resolved Lean toolchain identity (version + commit, and the binary hash)
echo "[lean-toolchain]"
if [ -x "$LEAN_BIN" ]; then
  lean_ver=$(cd "$CERT" && "$LEAN_BIN" --version 2>&1 | head -1)
  echo "lean-version: $lean_ver"
  # hash the RESOLVED toolchain binary, not the launcher
  tb=""
  case "$LEAN_BIN" in
    *"/toolchains/"*) tb="$LEAN_BIN" ;;
    *) ver_num=$(printf '%s\n' "$lean_ver" | sed -n 's/.*version \([0-9][0-9.]*\),.*/\1/p')
       [ -n "$ver_num" ] && tb=$(ls -d "$HOME"/.elan/toolchains/*"v$ver_num"*/bin/lean 2>/dev/null | head -1) ;;
  esac
  if [ -n "$tb" ] && [ -f "$tb" ]; then
    echo "toolchain-binary: $(sha256sum "$tb" | cut -d' ' -f1) path=$tb"
  else
    # fall back to hashing the launcher we were given (still catches swaps)
    echo "launcher-binary: $(sha256sum "$LEAN_BIN" | cut -d' ' -f1) path=$LEAN_BIN"
  fi
else
  echo "lean-toolchain: MISSING ($LEAN_BIN not executable)"
fi
