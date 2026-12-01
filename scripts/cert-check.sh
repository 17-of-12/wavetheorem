#!/usr/bin/env bash
# Recheck a Lark certificate, with a content-addressed local cache.
#
# The check itself is the expensive step (Lean elaboration of Main.lean): about
# three minutes for the slot-copy certificate on this host. The cache key is the
# certificate's input files (logs excluded) plus the lark and lean binaries, so
# an unchanged certificate and toolchain skip the re-elaboration. The stamp only
# records that THIS key passed; it is not a substitute for a final uncached run.
#
#   scripts/cert-check.sh [cert-dir]          # cached
#   CERT_CHECK_CACHE=0 scripts/cert-check.sh  # force a full recheck
#
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
CERT=${1:-"$ROOT/kernels/slot-copy-reduced/certificates/lark"}
if [ -z "${LARK_BIN:-}" ]; then
  if [ -x "$ROOT/.venv-lark/bin/lark" ]; then
    LARK_BIN="$ROOT/.venv-lark/bin/lark"
  else
    LARK_BIN="$ROOT/tmp/venv-lark/bin/lark"
  fi
fi
LEAN_BIN=${LARK_LEAN:-"$HOME/.elan/bin/lean"}
CACHE=${CERT_CHECK_CACHE_DIR:-"$ROOT/tmp/cert-cache"}

if [ ! -x "$LARK_BIN" ]; then
  echo "cert-check: missing lark binary: $LARK_BIN" >&2
  exit 2
fi
if [ ! -x "$LEAN_BIN" ]; then
  echo "cert-check: missing lean binary: $LEAN_BIN" >&2
  exit 2
fi

key=$(
  {
    ( cd "$ROOT" && find "$CERT" -type f ! -name '*.log' -print0 | sort -z | xargs -0 sha256sum )
    sha256sum "$LARK_BIN" "$LEAN_BIN"
  } | sha256sum | awk '{print $1}'
)

if [ "${CERT_CHECK_CACHE:-1}" != "0" ]; then
  stamp="$CACHE/$key.ok"
  if [ -f "$stamp" ]; then
    echo "certificate check cached: $CERT ($key)"
    exit 0
  fi
fi

mkdir -p "$CACHE"
echo "certificate check: $CERT (key $key)"
LARK_LEAN="$LEAN_BIN" "$LARK_BIN" check --timeout 900 "$CERT"
if [ "${CERT_CHECK_CACHE:-1}" != "0" ]; then
  touch "$CACHE/$key.ok"
fi
