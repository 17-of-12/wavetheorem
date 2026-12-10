#!/usr/bin/env bash
# Verify that the documents' "current deployment" claims match the live program on [gpu-host].
#
#   * parses docs/34-DEPLOYMENT-LEDGER.md's LEDGER-LIVE anchor (the only machine-readable
#     deployment hash in the tree)
#   * fetches the live sha256 of llm.loom + prepare.loom from [gpu-host] (read-only)
#   * checks the AGENTS.md section 2 "deployed program" / "deployed prepare" rows agree
#
# Exit codes (the gate's vocabulary -- 3 is what makes run_section record SKIP):
#   0 — every class the document declares was actually verified, and matched
#   1 — mismatch or malformed document (fails loudly; update docs/34 and AGENTS.md, commit)
#   3 — a class could not be verified ([gpu-host]/[strix-host] unreachable, AGENTS.md not
#       published): printed loudly and recorded as SKIP by the gate.
#       The 2026-12-06 gate audit, defect 4: this script exited 0 when [gpu-host] was
#       unreachable, so the receipt recorded PASS -- "verified" having read nothing.
#
# Safe to run anywhere with key auth to [gpu-host]; bounded by ConnectTimeout=8.
# Hosts are overridable (GPU_HOST=..., APU_HOST=...) so the unreachable-host path is
# exercisable without waiting on the real fleet.
#
# The variable is deliberately NOT named after a machine: the published export rewrites
# machine names to placeholders, and the first publish rewrote this script's own variable
# (`[gpu-host]=` became `[gpu-host]=`), so the export could not run at all. An identifier that
# names a host is a redaction hazard, not just a style choice (2026-12-10).
set -uo pipefail
cd "$(dirname "$0")/.."

GPU_HOST="${GPU_HOST:-[user]@[ip]}"
APU_HOST="${APU_HOST:-[user]@[ip]}"
LEDGER=docs/34-DEPLOYMENT-LEDGER.md
AGENTS=AGENTS.md
PROG_PATH="/opt/loom/Inkling-2-Mini-fp8kv/program/llm.loom"
PREP_PATH="/opt/loom/Inkling-2-Mini-fp8kv/program/prepare.loom"

die() { echo "LEDGER-CHECK FAIL: $*" >&2; exit 1; }

# Every class this run could not verify is counted and reported; any count makes the
# exit code 3 (SKIP) instead of 0 (PASS). `serving_note`/`apu_note` are only set by a
# check that ACTUALLY ran, so a skipped class can never print "matches".
SKIPPED=0
note_skip() { echo "LEDGER-CHECK SKIP: $*"; SKIPPED=$((SKIPPED + 1)); }
serving_note=""
apu_note=""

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
  "$GPU_HOST" "sha256sum '$PROG_PATH' '$PREP_PATH'" 2>/dev/null) || {
  echo "LEDGER-CHECK SKIP: the R9700 host ($GPU_HOST) unreachable; the deployment was NOT verified this run."
  echo "The CPU gate records this section as SKIP, not PASS. When the host is reachable, run:"
  echo "    $0"
  exit 3   # exit 0 here is what let an offline run claim the deployment had been verified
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
  note_skip "no $AGENTS in this tree (not published); skipping the AGENTS.md rows"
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
    "$GPU_HOST" "cat '/etc/systemd/system/loom-serve-gfx12.service.d/$want_dropin' 2>/dev/null | tr '\n' ' '; echo; sha256sum '$want_model' 2>/dev/null; ls /etc/systemd/system/loom-serve-gfx12.service.d/" 2>/dev/null) || true
  if [ -z "${live_serving:-}" ]; then
    note_skip "could not read the drop-in or the model doc ([gpu-host] unreachable,"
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
    # Only a check that ran may claim it matched -- defect 4's second half was this
    # line printing "serving config matches" after a SERVING-CHECK SKIP.
    if [ "$fail" -eq 0 ]; then
      serving_note="                serving config matches docs/34 LEDGER-SERVING anchor (${want_model##*/})"
    fi
  fi
fi

fi

# --- APU ([strix-host]) anchor: LEDGER-SERVING-APU ---------------------------------
# Added 2026-12-06 after the APU went stale-green: row 15 said arm B while the box
# served the BF program, because this script only ever looked at [gpu-host]. Same rule
# as the [gpu-host] check: verify against the host, skip LOUDLY when it is unreachable.
apu_anchor=$(grep -m1 'LEDGER-SERVING-APU' "$LEDGER" 2>/dev/null || true)
if [ -n "${apu_anchor:-}" ]; then
  apu_sha=$(printf '%s\n' "$apu_anchor" | sed -n 's/.*program=\([0-9a-f]\{64\}\).*/\1/p')
  apu_deck=$(printf '%s\n' "$apu_anchor" | sed -n 's/.*model=\([^ ]*\).*/\1/p')
  apu_unit=$(printf '%s\n' "$apu_anchor" | sed -n 's/.*unit=\([^ ]*\).*/\1/p')
  if [ -z "$apu_sha" ] || [ -z "$apu_deck" ]; then
    echo "MALFORMED LEDGER-SERVING-APU anchor (need unit= model= sha= program=<64 hex>)"; fail=1
  elif ! command -v ssh >/dev/null 2>&1; then
    note_skip "no ssh binary; the APU anchor is UNVERIFIED this run"
  elif ! timeout 12 ssh -o BatchMode=yes -o ConnectTimeout=6 "$APU_HOST" true 2>/dev/null; then
    note_skip "[strix-host] ($APU_HOST) unreachable — the APU anchor is UNVERIFIED this run"
  else
    read -r apu_live_prog apu_live_deck apu_live_active <<EOF
$(timeout 20 ssh -o BatchMode=yes $APU_HOST 'P=$(python3 -c "import json,os;d=json.load(open(\"'$apu_deck'\"));print(os.path.join(os.path.dirname(d[\"model\"][\"path\"]),\"program\",\"llm.loom\"))"); sha256sum "$P" 2>/dev/null | cut -d" " -f1; sha256sum "'$apu_deck'" | cut -d" " -f1; systemctl is-active "'$apu_unit'"' 2>/dev/null | tr "\n" " ")
EOF
    if [ "$apu_live_prog" != "$apu_sha" ]; then
      echo "APU MISMATCH program: anchor ${apu_sha:0:16}… live ${apu_live_prog:0:16}…"; fail=1
    fi
    if [ "$apu_live_deck" != "$(printf '%s\n' "$apu_anchor" | sed -n 's/.*sha=\([0-9a-f]\{64\}\).*/\1/p')" ]; then
      echo "APU MISMATCH deck sha: anchor $(printf '%s\n' "$apu_anchor" | sed -n 's/.*sha=\([0-9a-f]\{64\}\).*/\1/p' | cut -c1-16)… live ${apu_live_deck:0:16}…"; fail=1
    fi
    if [ "$apu_live_active" != "active" ]; then
      echo "APU MISMATCH unit state: $apu_unit is '$apu_live_active'"; fail=1
    fi
    [ "$apu_live_prog" = "$apu_sha" ] && apu_note="                APU anchor matches: ${apu_sha:0:16}… on $(basename "$apu_deck")"
  fi
fi

if [ "$fail" -ne 0 ]; then
  echo
  echo "The live deployment has moved on. Update docs/34-DEPLOYMENT-LEDGER.md (add the row,"
  echo "refresh the LEDGER-LIVE anchor), the AGENTS.md section 2 rows, regenerate docs/20 with"
  echo "scripts/kernel-index.sh against the new program, and commit — per the ledger's"
  echo "'Updating the ledger' section. Then re-run this check."
  echo
  echo "If the failure is the SERVING anchor, refresh the LEDGER-SERVING line and the"
  echo "live-serving table in docs/34 — a restart with a different deploy doc is a"
  echo "deployment event even when no program byte changed."
  exit 1
fi

# Nothing contradicted the record, but if any class went unverified the answer is
# SKIP (3), not PASS (0).
if [ "$SKIPPED" -gt 0 ]; then
  echo "LEDGER-CHECK: $SKIPPED class(es) could not be verified this run (named above)"
  exit 3
fi

echo "ledger check OK: live llm.loom=$live_prog"
echo "                live prepare.loom=$live_prep"
if [ "$HAVE_AGENTS" -eq 1 ]; then
  echo "                matches docs/34 LEDGER-LIVE anchor and AGENTS.md section 2"
else
  echo "                matches docs/34 LEDGER-LIVE anchor (AGENTS.md not in this tree, skipped)"
fi
# Printed from the note a real check wrote -- never after a SERVING-CHECK SKIP.
if [ -n "$serving_note" ]; then echo "$serving_note"; fi
if [ -n "$apu_note" ]; then echo "$apu_note"; fi
exit 0
