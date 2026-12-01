#!/usr/bin/env bash
# The campaign KV port on the verifier's 4.19 toolchain (verifier-port/).
#
# Builds the port (bounded at 300 s) and asserts the axioms of the four
# theorems that the certificate pipeline is allowed to cite from the
# campaign / bridge side:
#
#   WaveTheorem.Campaign.pageAddress_inj    (verifier-port, KvPage)
#   WaveTheorem.Campaign.kvBytes_inj        (verifier-port, KvStorePaged)
#   WaveTheorem.Campaign.fp8Row_cover       (verifier-port, KvFp8Row)
#   LarkIndirect.UniqueWriter_of_pageTable  (verifier tree, Lark/Indirect.lean)
#
# each: axioms within [propext, Classical.choice, Quot.sound], no sorryAx.
#
# Prints exactly one line:
#   campaign-419: PASS (...)   exit 0
#   campaign-419: SKIP (...)   exit 0  - the 4.19 toolchain or the pinned
#                                       checkout is absent; nothing is ever
#                                       downloaded from here
#   campaign-419: FAIL (...)   exit 1
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
export PATH="$HOME/.elan/bin:$PATH"

PORT=verifier-port
LARK=third_party/lark
[ -d "$LARK/.git" ] || LARK=tmp/lark
LARK_LEAN="$LARK/lean"
ALLOWED_AXIOMS="propext Classical.choice Quot.sound"

skip() { echo "campaign-419: SKIP ($1)"; exit 0; }
fail() { echo "campaign-419: FAIL ($1)"; exit 1; }

# The port lives in the parent project; this release tree does not ship it,
# so the check SKIPs (loudly) rather than failing when it is absent.
[ -f "$PORT/lakefile.toml" ] \
  || skip "verifier-port/ is not distributed in this release tree (the campaign KV port lives in the parent project)"
command -v elan >/dev/null 2>&1 || skip "elan not on PATH"
elan toolchain list 2>/dev/null | grep -q "leanprover/lean4:v4.19.0" \
  || skip "Lean 4.19 toolchain not installed (refusing to download)"
if [ ! -d "$LARK/.git" ] && [ ! -f "$LARK_LEAN/lakefile.toml" ]; then
  skip "no pinned verifier checkout at $LARK (see docs/07)"
fi

# --- build the port, bounded at 300 s -------------------------------------
build_log=$( cd "$PORT" && timeout 300 lake build 2>&1 ) \
  || { printf '%s\n' "$build_log" | tail -8; fail "lake build in $PORT"; }

# --- axioms of the port's three campaign theorems (WaveKv/Audit.lean) ------
audit=$( cd "$PORT" && timeout 300 lake env lean WaveKv/Audit.lean 2>&1 ) \
  || fail "axiom audit ($PORT/WaveKv/Audit.lean)"

check_axioms() { # $1 = fully qualified name, $2 = audit text, $3 = source tag
  local name="$1" text="$2" tag="$3" line ax
  line=$(printf '%s\n' "$text" | grep -F "'$name' depends on axioms: " | head -1) \
    || { fail "no axiom line for $name ($tag)"; }
  ax="${line#*axioms: [}"; ax="${ax%]}"; ax="${ax//, / }"
  if printf '%s\n' "$ax" | grep -q "sorryAx"; then
    fail "$name ($tag) depends on sorryAx"
  fi
  local bad=""
  for a in $ax; do
    case " $ALLOWED_AXIOMS " in *" $a "*) ;; *) bad="$bad $a";; esac
  done
  [ -z "$bad" ] || fail "$name ($tag) uses disallowed axioms:$bad"
}
check_axioms WaveTheorem.Campaign.pageAddress_inj "$audit" "$PORT"
check_axioms WaveTheorem.Campaign.kvBytes_inj      "$audit" "$PORT"
check_axioms WaveTheorem.Campaign.fp8Row_cover     "$audit" "$PORT"

# --- axioms of the verifier tree's bridge theorem (Lark/Indirect.lean) -----
if [ -f "$LARK_LEAN/lakefile.toml" ] || [ -f "$LARK_LEAN/lakefile.lean" ]; then
  audit_file=$(mktemp /tmp/indirect-axiom-XXXX.lean)
  trap 'rm -f "$audit_file"' EXIT
  printf 'import Lark.Indirect\n#print axioms LarkIndirect.UniqueWriter_of_pageTable\n' \
    > "$audit_file"
  ( cd "$LARK_LEAN" && timeout 300 lake build Lark.Indirect ) >/dev/null 2>&1 \
    || fail "lake build Lark.Indirect in the verifier tree"
  audit2=$( cd "$LARK_LEAN" && timeout 300 lake env lean "$audit_file" 2>&1 ) \
    || fail "axiom audit (LarkIndirect.UniqueWriter_of_pageTable)"
  check_axioms LarkIndirect.UniqueWriter_of_pageTable "$audit2" "$LARK_LEAN"
else
  fail "verifier checkout present but its lean/ project is missing"
fi

echo "campaign-419: PASS (port build + axioms of pageAddress_inj, kvBytes_inj, fp8Row_cover, UniqueWriter_of_pageTable within the allowed set)"
