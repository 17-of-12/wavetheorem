#!/usr/bin/env bash
# Upstream patch completeness (ADR-009, docs/07).
#
# The patch IS the artifact: everything we added to upstream must be inside it.
# Two classes of checks, both run on the real patch:
#   * static: five needles (Reader, a test, a fixture, the example, a symbol),
#     a minimum file count, and no absolute fixtures path;
#   * Lean layer: every `lean/Lark/*.lean` module the pinned LARK checkout
#     changed relative to BASE_COMMIT must be carried in the patch file.
#
# The enumeration is against the checkout's WORKING TREE, not HEAD, and it
# INCLUDES untracked files. `make deps` resets the clone to BASE_COMMIT and
# applies the patch WITHOUT committing, so HEAD == BASE_COMMIT and
# `git diff BASE..HEAD` enumerates nothing (the vacuity the 2026-12-02 review
# caught: the check printed "OK" while checking zero modules). The patch's
# new modules land as untracked files, so a tracked-only `git diff BASE` is
# equally vacuous; the enumeration is therefore (tracked diff) UNION
# (untracked).
#
#   scripts/check-patch.sh               # run the check (real checkout + patch)
#   scripts/check-patch.sh --selftest    # negative control: drop one module from a
#                                        # scratch copy of the patch and require the
#                                        # named failure (proves the check is not vacuous)
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
PATCH=${LARK_PATCH:-third_party/lark-patch/lark-loom-v0.patch}
LARK=third_party/lark
[ -d "$LARK/.git" ] || LARK=tmp/lark
BASE_FILE=third_party/lark-patch/BASE_COMMIT

# Enumerate the lean/Lark modules the checkout's working tree changed vs BASE:
# tracked modifications plus files the patch ADDS (untracked).
lark_delta() { # $1=lark dir, $2=base commit
  git -C "$1" cat-file -e "$2^{commit}" 2>/dev/null \
    || { echo "PATCH CHECK: base commit $2 is not in $1 (run `make deps`)" >&2; return 1; }
  {
    git -C "$1" diff --name-only "$2" -- 'lean/Lark/*.lean'
    git -C "$1" ls-files --others --exclude-standard -- 'lean/Lark/*.lean'
  } | sort -u
}


# Static patch checks (needles, minimum file count, no absolute fixtures path).
# Prints a named failure per missing needle and returns non-zero if any failed.
static_checks() { # $1=patch
  local patch="$1" needle miss=0 nfiles
  for needle in '+++ b/lark_kernels/loom.py' 'loom-vector-align' '+++ b/tests/test_loom.py' \
                '+++ b/tests/fixtures/loom/g_ink_slot_to_slot.raw.loom' \
                '+++ b/examples/loom_zero_state/task.json'; do
    grep -qF -- "$needle" "$patch" || { echo "PATCH MISSING: $needle"; miss=1; }
  done
  nfiles=$(grep -c '^diff --git' "$patch")
  [ "$nfiles" -ge 15 ] || { echo "PATCH TRUNCATED: only $nfiles files"; miss=1; }
  if grep -qF 'Path("/home' "$patch"; then echo "PATCH CONTAINS AN ABSOLUTE FIXTURES PATH"; miss=1; fi
  return "$miss"
}

# $1=lark dir, $2=base commit, $3=patch file.
# Returns 0 when every enumerated module is present in the patch; prints a
# named failure and returns 1 otherwise. Fails closed on an empty delta.
check() {
  local lark="$1" base="$2" patch="$3" f delta miss=0
  static_checks "$patch" || return 1
  if ! delta=$(lark_delta "$lark" "$base"); then
    return 1
  fi
  if [ -z "$delta" ]; then
    echo "PATCH CHECK: no lean/Lark delta vs $base (patch not applied, or it carries no Lean layer) - failing closed"
    return 1
  fi
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    grep -qxF "+++ b/$f" "$patch" || { echo "PATCH MISSING LEAN MODULE: $f"; miss=1; }
  done <<< "$delta"
  if [ "$miss" -ne 0 ]; then
    return 1
  fi
  echo "patch completeness OK: $(grep -c '^diff --git' "$patch") files, $(printf '%s\n' "$delta" | wc -l) lean/Lark modules, all carried in the patch"
  return 0
}

if [ "${1:-}" = "--selftest" ]; then
  # The negative control needs the same inputs the real check needs. With none of them
  # there is nothing to reduce and nothing to check, so it reports SKIP (3) rather than
  # an "OK" that proved nothing; scripts/cpu-only-check.sh turns exit 3 into a recorded
  # SKIP instead of a PASS.
  [ -f "$PATCH" ]     || { echo "selftest SKIP: no patch at $PATCH (nothing to reduce)"; exit 3; }
  [ -f "$BASE_FILE" ] || { echo "selftest SKIP: no $BASE_FILE (no base commit to diff against)"; exit 3; }
  { [ -d "$LARK/.git" ] || [ -f "$LARK/lean/lakefile.toml" ]; } \
    || { echo "selftest SKIP: no pinned LARK checkout at $LARK (nothing to check against)"; exit 3; }
  WORK=$(mktemp -d "${TMPDIR:-/tmp}/check-patch.XXXXXX")
  trap 'rm -rf "$WORK"' EXIT
  cp "$PATCH" "$WORK/reduced.patch"
  # Drop the first lean/Lark module's whole diff (from its `diff --git` line to
  # the next `diff --git`) from a SCRATCH copy of the patch. The real patch and
  # the real checkout are left untouched.
  MODULE=$(grep '^+++ b/lean/Lark/' "$PATCH" | head -1 | sed 's|^+++ b/||')
  [ -n "$MODULE" ] || { echo "selftest: no lean/Lark module found in $PATCH"; exit 1; }
  echo "selftest: dropping $MODULE from a scratch copy of the patch"
  python3 - "$WORK/reduced.patch" "$MODULE" <<'PY'
import sys
path, module = sys.argv[1], sys.argv[2]
lines = open(path).read().split("\n")
out, skip = [], False
for l in lines:
    if l.startswith("diff --git"):
        skip = ("b/" + module) in l
    if not skip:
        out.append(l)
open(path, "w").write("\n".join(out))
PY
  # The reduced patch must no longer carry the module.
  grep -qxF "+++ b/$MODULE" "$WORK/reduced.patch" \
    && { echo "selftest: reduction failed, $MODULE still in the scratch patch"; exit 1; }
  echo "selftest: running the check against the real checkout + the reduced patch"
  rc=0
  out=$(check "$LARK" "$(cat "$BASE_FILE")" "$WORK/reduced.patch" 2>&1) || rc=$?
  [ $rc -ne 0 ] \
    || { echo "SELFTEST FAIL: the reduced patch was ACCEPTED - the check is vacuous"; exit 1; }
  # The rejection must be the one the reduction causes. ANY non-zero would satisfy the
  # old form, including "base commit is not in the checkout" -- a control that passes
  # for the wrong reason proves nothing (and did, in every tree without a checkout).
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -qF "PATCH MISSING LEAN MODULE: $MODULE" \
    || { echo "SELFTEST FAIL: rejected, but not for the dropped module (see the output above)"; exit 1; }
  echo "selftest OK: the reduced patch was rejected with the named failure above"
  exit 0
fi

# The real check.
if [ -d "$LARK/.git" ] && [ -f "$LARK/lean-toolchain" ]; then
  check "$LARK" "$(cat "$BASE_FILE")" "$PATCH" || exit 1
else
  # Row 48: skip LOUDLY, not silently. The published export carries no verifier
  # tree, so this skip is expected there -- but it must be a NAMED skip (exit 3,
  # with the SKIP: marker run_section keys on), not an exit 0 that reads as PASS
  # while checking nothing. The tmp/lark source-tree comparison is
  # scripts/patch-drift.py's job, and it skips the same way when the tree is absent.
  echo "patch-check SKIP: pinned LARK checkout absent at $LARK - the patch Lean-module check was not run"
  exit 3
fi
