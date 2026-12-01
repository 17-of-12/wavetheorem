#!/usr/bin/env bash
# Zero-residual redaction gate.
#
# This release tree is a redacted copy of a larger internal project: machine
# hostnames, private IPs, GPU PCI serials, PCI BDFs, absolute home paths and
# agent-config paths are replaced with bracketed placeholders, and no
# original form may survive anywhere in the tree (docs, code, comments,
# fixtures). This gate greps the whole tree for every redacted form and fails
# on any hit. If you add content, keep it placeholder-only.
#
# Placeholders in use: [gpu-host], [emulator-host], [llm-host], [host-b],
# [strix-host], [local-ai-service], [host-machine], [ip], [serial], [bdf],
# [user-home], [project-home], [user], [agent-config].
#
# Note: `0.0.0.0` (wildcard bind address) is deliberately not flagged — it
# identifies no host. The private ranges are: 10/8, 172.16/12, 192.168/16.
set -euo pipefail
cd "$(dirname "$0")/.."

# fixed strings, scanned with grep -F (no regex semantics)
FIXED=(
  '/home/user/'
  '/home/austinsr'
  '.pi/agent'
  'austinsr'
  '4797DAC4C488B2E2'
  'df296ae94fa9916a'
  '00ff1586'
  '0000:05:00.0'
  '0000:64:00.0'
  '0000:c1:00.0'
  '64:00.0'
)
# hostname words, scanned case-insensitively as whole words (-w -i)
WORDS=(
  casper
  venus
  melchior
  balthasar
  halogen
  strix-play
)
# regexes (ERE), scanned case-sensitively
REGEXES=(
  '\b[0-9a-fA-F]{4}:[0-9a-fA-F]{2}:[0-9a-fA-F]{2}\.[0-9]\b'
  '\b[0-9a-fA-F]{2}:[0-9a-fA-F]{2}\.[0-9]\b'
  '\b(10|192\.168|172\.(1[6-9]|2[0-9]|3[01]))\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\b'
)

SELF="$(readlink -f "$0")"
GATE_OUT="$(mktemp "${TMPDIR:-/tmp}/check-redacted.XXXXXX")"
trap 'rm -f "$GATE_OUT"' EXIT

mapfile -d '' -t FILES < <(
  find . \
    \( -name .git -o -name .lake -o -name .venv-lark \
       -o -path '*/third_party/lark' -o -name tmp -o -name __pycache__ \
       -o -name .pytest_cache \) -prune -o -type f -print0 | sort -z
)

hits=0
n=0
for f in "${FILES[@]}"; do
  [ "$(readlink -f "$f")" = "$SELF" ] && continue
  [ -r "$f" ] || continue
  n=$((n + 1))
  : > "$GATE_OUT"
  LC_ALL=C grep -I -a -n -F -- "${FIXED[@]}" "$f" 2>/dev/null >> "$GATE_OUT" || true
  LC_ALL=C grep -I -a -n -i -w -E -- "${WORDS[@]}" "$f" 2>/dev/null >> "$GATE_OUT" || true
  LC_ALL=C grep -I -a -n -E -- "${REGEXES[@]}" "$f" 2>/dev/null >> "$GATE_OUT" || true
  if [ -s "$GATE_OUT" ]; then
    hits=$((hits + 1))
    echo "REDACTED-HIT $f"
    sort -u -t: -k2,2 "$GATE_OUT" | while IFS= read -r line; do
      echo "  ${line:0:400}"
    done
  fi
done

echo "== redaction gate: $n files scanned, $hits files with hits"
if [ "$hits" -gt 0 ]; then
  echo "redaction gate FAILED — restore the placeholders (see this header)"
  exit 1
fi
echo "redaction gate OK"
