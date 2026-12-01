#!/usr/bin/env bash
# Verify that the documents' "current deployment" claims match the live program on [gpu-host].
#
#   * parses docs/34-DEPLOYMENT-LEDGER.md's LEDGER-LIVE anchor (the only machine-readable
#     deployment hash in the tree)
#   * fetches the live sha256 of llm.loom + prepare.loom from [gpu-host] (read-only)
#   * checks the AGENTS.md section 2 "deployed program" / "deployed prepare" rows agree
#
# Exit codes:
#   0 — match (or [gpu-host] unreachable: SKIP is printed loudly, the CPU gate stays usable offline)
#   1 — mismatch or malformed document (fails loudly; update docs/34 and AGENTS.md, commit)
#
# Safe to run anywhere with key auth to [gpu-host]; bounded by ConnectTimeout=8.
set -uo pipefail
cd "$(dirname "$0")/.."

[gpu-host]="[user]@[ip]"
LEDGER=docs/34-DEPLOYMENT-LEDGER.md
AGENTS=AGENTS.md
PROG_PATH="/opt/loom/Inkling-2-Mini-fp8kv/program/llm.loom"
PREP_PATH="/opt/loom/Inkling-2-Mini-fp8kv/program/prepare.loom"

die() { echo "LEDGER-CHECK FAIL: $*" >&2; exit 1; }

[ -f "$LEDGER" ] || die "missing $LEDGER"
# AGENTS.md is the developer-facing contract and is deliberately NOT published (docs/38: the
# export carries project material, not the operating layer). Its absence is not an error -- skip
# that class loudly, the way an unreachable host is skipped.
HAVE_AGENTS=1
[ -f "$AGENTS" ] || HAVE_AGENTS=0

# --- 1. parse the machine anchor from the ledger ---------------------------------------
anchor=$(grep -m1 'LEDGER-LIVE' "$LEDGER") || die "no LEDGER-LIVE anchor in $LEDGER"
want_prog=$(printf '%s\n' "$anchor" | sed -n 's/.*program=\([0-9a-f]\{64\}\).*/\1/p')
want_prep=$(printf '%s\n' "$anchor" | sed -n 's/.*prepare=\([0-9a-f]\{64\}\).*/\1/p')
[ -n "$want_prog" ] || die "malformed LEDGER-LIVE anchor (program hash)"
[ -n "$want_prep" ] || die "malformed LEDGER-LIVE anchor (prepare hash)"

# --- 2. fetch the live hashes (read-only) ----------------------------------------------
live=$(ssh -o BatchMode=yes -o ConnectTimeout=8 -o StrictHostKeyChecking=accept-new \
  "$[gpu-host]" "sha256sum '$PROG_PATH' '$PREP_PATH'" 2>/dev/null) || {
  echo "LEDGER-CHECK SKIP: [gpu-host] unreachable; the check is skipped (not failed) so the"
  echo "CPU gate stays usable offline. When [gpu-host] is reachable, run:"
  echo "    $0"
  exit 0
}
live_prog=$(printf '%s\n' "$live" | awk 'NR==1{print $1}')
live_prep=$(printf '%s\n' "$live" | awk 'NR==2{print $1}')
[ -n "$live_prog" ] && [ -n "$live_prep" ] || die "unexpected ssh output: $live"

fail=0
if [ "$live_prog" != "$want_prog" ]; then
  echo "MISMATCH llm.loom:"
  echo "  live   ([gpu-host]): $live_prog"
  echo "  docs/34 anchor : $want_prog"
  fail=1
fi
if [ "$live_prep" != "$want_prep" ]; then
  echo "MISMATCH prepare.loom:"
  echo "  live   ([gpu-host]): $live_prep"
  echo "  docs/34 anchor : $want_prep"
  fail=1
fi

# --- 3. AGENTS.md section 2 current-hash rows ------------------------------------------
if [ "$HAVE_AGENTS" -eq 0 ]; then
  echo "LEDGER-CHECK SKIP: no $AGENTS in this tree (not published); skipping the AGENTS.md rows"
  agents_prog=""; agents_prep=""
fi
if [ "$HAVE_AGENTS" -eq 1 ]; then
agents_prog=$(awk '/^## 2\. Pinned artifacts/{f=1} f && /^\| \*\*deployed program/{print; exit} /^## 3\./{f=0}' "$AGENTS" \
  | grep -o '[0-9a-f]\{64\}' | head -1)
agents_prep=$(awk '/^## 2\. Pinned artifacts/{f=1} f && /^\| \*\*deployed prepare/{print; exit} /^## 3\./{f=0}' "$AGENTS" \
  | grep -o '[0-9a-f]\{64\}' | head -1)
[ -n "$agents_prog" ] || die "AGENTS.md section 2 'deployed program' row has no full 64-hex hash"
[ -n "$agents_prep" ] || die "AGENTS.md section 2 'deployed prepare' row has no full 64-hex hash"
if [ "$agents_prog" != "$live_prog" ]; then
  echo "MISMATCH AGENTS.md section 2 'deployed program' row: $agents_prog (live: $live_prog)"
  fail=1
fi
if [ "$agents_prep" != "$live_prep" ]; then
  echo "MISMATCH AGENTS.md section 2 'deployed prepare' row: $agents_prep (live: $live_prep)"
  fail=1
fi



# --- 4. live serving configuration (drop-in path + model doc sha) ----------------------
# The deployment rows cover programs; this anchor covers what the unit is *started from*,
# which no other check reaches. A restart that swaps the deploy doc changes capacity,
# draft_depth and continuation_epochs without touching a single program byte.
# match the anchor line itself, not a heading or prose that names LEDGER-SERVING
serving_anchor=$(grep -m1 'LEDGER-SERVING.*dropin=' "$LEDGER") || true
if [ -n "${serving_anchor:-}" ]; then
  want_dropin=$(printf '%s\n' "$serving_anchor" | sed -n 's/.*dropin=\([^ ]*\).*/\1/p')
  want_model=$(printf '%s\n' "$serving_anchor"  | sed -n 's/.*model=\([^ ]*\).*/\1/p')
  want_msha=$(printf '%s\n' "$serving_anchor"   | sed -n 's/.*sha=\([0-9a-f]\{64\}\).*/\1/p')
  [ -n "$want_dropin" ] && [ -n "$want_model" ] && [ -n "$want_msha" ] \
    || die "malformed LEDGER-SERVING anchor (need dropin= model= sha=<64 hex>)"
  live_serving=$(ssh -o BatchMode=yes -o ConnectTimeout=8 -o StrictHostKeyChecking=accept-new \
    "$[gpu-host]" "cat '/etc/systemd/system/loom-serve-gfx12.service.d/$want_dropin' 2>/dev/null | tr '\n' ' '; echo; sha256sum '$want_model' 2>/dev/null; ls /etc/systemd/system/loom-serve-gfx12.service.d/" 2>/dev/null) || true
  if [ -z "${live_serving:-}" ]; then
    echo "SERVING-CHECK SKIP: could not read the drop-in or the model doc ([gpu-host] unreachable,"
    echo "or the host denies read). The program check above already ran."
  else
    live_dropin_text=$(printf '%s\n' "$live_serving" | sed -n '1p')
    live_model_path=$(printf '%s\n' "$live_dropin_text" | sed -n 's/.*--model=\([^ ]*\).*/\1/p')
    live_msha=$(printf '%s\n' "$live_serving" | awk 'NR==2{print $1}')
    live_dropins=$(printf '%s\n' "$live_serving" | awk 'NR>=3 && NF {print}' | tr '\n' ' ')
    if [ "$live_model_path" != "$want_model" ]; then
      echo "MISMATCH serving config path:"
      echo "  live ExecStart --model= : ${live_model_path:-<none>}"
      echo "  docs/34 LEDGER-SERVING  : $want_model"
      fail=1
    fi
    if [ -n "$live_msha" ] && [ "$live_msha" != "$want_msha" ]; then
      echo "MISMATCH serving config sha256:"
      echo "  live  ($want_model): $live_msha"
      echo "  docs/34 anchor     : $want_msha"
      fail=1
    fi
    case " $live_dropins " in
      *" $want_dropin "*) : ;;
      *) echo "MISMATCH drop-in not present on the host: $want_dropin (present: $live_dropins)"; fail=1 ;;
    esac
  fi
fi

fi

if [ "$fail" -ne 0 ]; then
  echo
  echo "The live deployment has moved on. Update docs/34-DEPLOYMENT-LEDGER.md (add the row,"
  echo "refresh the LEDGER-LIVE anchor), the AGENTS.md section 2 rows, regenerate docs/20 with"
  echo "scripts/kernel-index.sh against the new program, and commit — per the ledger's"
  echo "'Updating the ledger' section. Then re-run this check."
  exit 1
fi
if [ "$fail" -ne 0 ]; then
  echo
  echo "If the failure is the SERVING anchor, refresh the LEDGER-SERVING line and the"
  echo "live-serving table in docs/34 — a restart with a different deploy doc is a"
  echo "deployment event even when no program byte changed."
  exit 1
fi
echo "ledger check OK: live llm.loom=$live_prog"
echo "                live prepare.loom=$live_prep"
if [ "$HAVE_AGENTS" -eq 1 ]; then
  echo "                matches docs/34 LEDGER-LIVE anchor and AGENTS.md section 2"
else
  echo "                matches docs/34 LEDGER-LIVE anchor (AGENTS.md not in this tree, skipped)"
fi
if [ -n "${serving_anchor:-}" ]; then echo "                serving config matches docs/34 LEDGER-SERVING anchor (${want_model##*/})"; fi
exit 0
