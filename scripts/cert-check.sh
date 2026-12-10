#!/usr/bin/env bash
# Recheck a Lark certificate, with a content-addressed local cache.
#
# The check itself is the expensive step (Lean elaboration of Main.lean): about
# three minutes for the slot-copy certificate on this host. The cache key is the
# SHA256 of a MANIFEST of the effective material (scripts/cert-manifest.sh):
# the certificate's input files, the lark checker's source, the verifier's Lean
# modules, the patch, and the RESOLVED Lean toolchain (version + binary hash).
# The old key hashed only the cert files plus the SHA256 of the `lark` and
# `lean` binaries - both of which are wrappers (a ~200-byte Python entry point
# into an editable install; a ~14 MB elan launcher), so the key stayed constant
# when the effective material changed and produced stale cache hits
# (2026-12-02 review).
#
# The stamp only records that THIS key passed; it is not a substitute for a
# final uncached run.
#
#   scripts/cert-check.sh [cert-dir]          # cached
#   CERT_CHECK_CACHE=0 scripts/cert-check.sh  # force a full recheck
#   scripts/cert-check.sh --key [cert-dir]    # print the cache key and exit
#                                              # (fast; no recheck) - used by the
#                                              # cache-key regression test
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)

KEY_ONLY=0
CERT=""
for a in "$@"; do
  case "$a" in
    --key) KEY_ONLY=1 ;;
    *) CERT="$a" ;;
  esac
done
[ -n "$CERT" ] || CERT="$ROOT/kernels/slot-copy-reduced/certificates/lark"

# 2026-12-06: the venv's `lark` entry point is a console script whose interpreter and
# package both have to resolve here. This tree was once rsynced from another host,
# where the shebang pointed at /home/open-terminal/..., and the `lark_kernels`
# package lives in the verifier tree rather than in either venv -- so the old
# "is it executable" test passed while the section failed on every local run.
# Probe an actual import, and put the verifier tree on the path that makes it work.
if [ -z "${LARK_BIN:-}" ]; then
  for _cand in "$ROOT/.venv-lark/bin/lark" "$ROOT/tmp/venv-lark/bin/lark"; do
    [ -x "$_cand" ] || continue
    _py="$(dirname "$(dirname "$_cand")")/bin/python"
    [ -x "$_py" ] || _py="$(dirname "$_cand")/python3"
    if PYTHONPATH="$ROOT/tmp/lark${PYTHONPATH:+:$PYTHONPATH}" "$_py" -c "import lark_kernels" >/dev/null 2>&1; then
      LARK_BIN="$_cand"; break
    fi
  done
fi
# The package is in the verifier tree, not installed in the venv; give the console
# script the path it needs. Harmless when the package is installed properly.
export PYTHONPATH="$ROOT/tmp/lark${PYTHONPATH:+:$PYTHONPATH}"
export LARK_BIN
LEAN_BIN=${LARK_LEAN:-"$HOME/.elan/bin/lean"}
export LARK_LEAN="$LEAN_BIN"
CACHE=${CERT_CHECK_CACHE_DIR:-"$ROOT/tmp/cert-cache"}

if [ ! -x "$LARK_BIN" ]; then
  echo "cert-check: no usable lark binary (probed .venv-lark and tmp/venv-lark; each needs its own python and lark_kernels importable)" >&2
  exit 2
fi
if [ ! -x "$LEAN_BIN" ]; then
  echo "cert-check: missing lean binary: $LEAN_BIN" >&2
  exit 2
fi

# Key = SHA256 of the manifest of the EFFECTIVE material, not the wrappers.
key=$( "$ROOT/scripts/cert-manifest.sh" "$CERT" | sha256sum | awk '{print $1}' )

if [ "$KEY_ONLY" -eq 1 ]; then
  echo "$key"
  exit 0
fi

if [ "${CERT_CHECK_CACHE:-1}" != "0" ]; then
  stamp="$CACHE/$key.ok"
  if [ -f "$stamp" ]; then
    echo "certificate check cached: $CERT ($key)"
    exit 0
  fi
fi

mkdir -p "$CACHE"
echo "certificate check: $CERT (key $key)"
"$LARK_BIN" check --timeout 900 "$CERT"
if [ "${CERT_CHECK_CACHE:-1}" != "0" ]; then
  touch "$CACHE/$key.ok"
fi
