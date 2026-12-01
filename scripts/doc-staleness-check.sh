#!/usr/bin/env bash
# doc-staleness-check.sh — machine-check the documentation claims that the deployment
# ledger check does not cover. Core logic: scripts/doc-staleness-check.py.
#
# Scans AGENTS.md, README.md, docs/*.md, bin/*, scripts/* for four classes of claim:
#
#   [path]          every absolute or repo-relative path written in backticks that looks
#                   like a file (*.py *.sh *.lean *.md *.loom *.json *.c *.h) must exist
#                   in one of the known trees (this repo, the sibling inkling tree, the
#                   pinned verifier tree third_party/lark, the pinned rocjitsu source
#                   checkout under $HOME), or be named in
#                   scripts/doc-staleness-allow.txt with a reason. Exemptions are narrow
#                   (a path, never a glob) and their count is printed. Redacted home
#                   paths ([user-home]/...) are not path claims at all.
#   [hash]          any 12+ hex hash that the doc names as a deployed program (line
#                   context: "deployed program/prepare", "rollback #", "live program",
#                   /opt/loom/..., `llm.loom`, `prepare.loom` within 80 chars before the
#                   hash) must appear in docs/34-DEPLOYMENT-LEDGER.md. That ledger is
#                   live deployment state and does NOT ship in this release tree, so
#                   this class reports SKIP (loudly) when the ledger is absent.
#   [not-installed] a doc line matching "not installed|is not available|absent on" that
#                   names a command is re-verified with `command -v` — a host-local
#                   claim that the command actually exists is a contradiction. Remote
#                   claims ("on [gpu-host]", [ip]) SKIP loudly: no network in the CPU gate.
#   [pin]           doc assertions of pinned versions (Lean toolchain, hrx_loom SDK)
#                   are compared against the pin files: lean-toolchain,
#                   third_party/lark/lean/lean-toolchain, reference/hrx-system. A missing pin
#                   file is a loud SKIP (fail-open on absence); a contradiction with an
#                   existing pin file is a FAIL (fail-closed).
#
# Known-tree resolution for `name:path` shorthand: `inkling:...` resolves against
# ../inkling; any other `repo:file` skips as an external reference (the survey repos
# of docs/24 are not vendored).
#
# Behavior: loud PASS with per-class counts, loud SKIP for absent artefacts,
# loud FAIL with file, line and both values.
#
# Usage:
#   doc-staleness-check.sh            run the gate on this repo
#   doc-staleness-check.sh --root D   run the gate on another tree (self-test use)
#   doc-staleness-check.sh --self-test
#     copy two docs (README.md, docs/34-DEPLOYMENT-LEDGER.md) plus the pin files into
#     a temp root with a hermetic fake HOME, inject one false claim of each class,
#     and assert the gate FAILS on each with the right class name.
#
# Exit codes: 0 = pass (skips allowed) · 1 = at least one FAIL · 2 = parse/usage error
# No network. No `find /`. Every external command is bounded with timeout.
set -uo pipefail
cd "$(dirname "$0")/.."

ROOT="$PWD"
SELF_TEST=0
if [ "${1:-}" = "--self-test" ]; then
  SELF_TEST=1
elif [ "${1:-}" = "--root" ]; then
  [ -n "${2:-}" ] && [ -d "$2" ] || { echo "doc-staleness: --root needs an existing directory" >&2; exit 2; }
  ROOT="$2"
else
  [ "$#" -le 1 ] || { echo "doc-staleness: unexpected argument: $*" >&2; exit 2; }
fi
[ -f "$ROOT/AGENTS.md" ] || [ -f "$ROOT/README.md" ] || {
  echo "doc-staleness FAIL [parse]: no AGENTS.md or README.md under $ROOT" >&2; exit 2; }

if ! command -v python3 >/dev/null 2>&1; then
  echo "doc-staleness FAIL [parse]: python3 not on PATH" >&2
  exit 2
fi
[ -f "scripts/doc-staleness-check.py" ] || {
  echo "doc-staleness FAIL [parse]: scripts/doc-staleness-check.py missing next to this wrapper" >&2; exit 2; }

CORE="scripts/doc-staleness-check.py"

if [ "$SELF_TEST" -eq 1 ]; then
  # README + the pin files + a synthetic ledger, copied into a temp root under a
  # hermetic fake HOME, so the docs' real path claims resolve against the real
  # files and the known search trees exist as empty/controlled trees. Every
  # search tree must EXIST in the temp root: an absent tree makes the [path]
  # class skip unresolvable claims as "tree absent", which would let the
  # injected ghost-path claim pass. One false claim per class is appended to
  # the README copy; the gate must fail on each, naming its class.
  T=$(mktemp -d "${TMPDIR:-/tmp}/doc-staleness-selftest.XXXXXX") || exit 2
  trap 'rm -rf "$T"' EXIT
  REPO="$T/repo"
  mkdir -p "$REPO/docs" "$REPO/reference" "$REPO/third_party/lark/lean" \
           "$T/inkling" \
           "$T/home/rocjitsu-[emulator-host]/src/rocm-systems/emulation/rocjitsu"
  cp "$ROOT/README.md" "$REPO/README.md" || exit 2
  if [ -f "$ROOT/lean-toolchain" ]; then
    cp "$ROOT/lean-toolchain" "$REPO/lean-toolchain"
  else
    echo "leanprover/lean4:v4.36.0" > "$REPO/lean-toolchain"
  fi
  # Stub of the pinned verifier checkout: the [path] class needs the tree to
  # exist (see above); its toolchain pin keeps the verifier [pin] class live.
  echo "leanprover/lean4:v4.19.0" > "$REPO/third_party/lark/lean/lean-toolchain"
  echo "0.3.0" > "$REPO/reference/hrx-system"
  # The release tree ships no live ledger: a synthetic one keeps the [hash]
  # class live in the selftest.
  cat > "$REPO/docs/34-DEPLOYMENT-LEDGER.md" <<'LEDGER'
| row one (2026-11-28) | current | `113c95b7adade76d30b68366caa995cc6cb3f1c80c0caeb0553ffc9cc4238224` |
| row two (2026-11-27) | superseded | `3a111c8a5efd8251e3546dd8dddf53d927873cef95058952f89bd7c6502e4d54` |
LEDGER
  {
    echo ""
    echo 'Self-test: the module `ghost/selftest_ghost_module_xyz.py` lives in this repo.'
    echo 'Self-test: the deployed program is `deadbeefdeadbeefdeadbeefdeadbeefdeadbeef`.'
    echo 'Self-test: the `bash` shell is not installed on this machine.'
    echo 'Self-test: the outer repo builds with Lean 4.99.9 (pinned in lean-toolchain).'
  } >> "$REPO/README.md"
  [ -s "$REPO/README.md" ] || exit 2

  OUT=$(DS_ROOT="$REPO" DS_ALLOW="$REPO/scripts/doc-staleness-allow.txt" \
        DS_HOME="$T/home" HOME="$T/home" \
        timeout 120 python3 "$ROOT/$CORE" 2>&1)
  RC=$?
  st_fail=0
  check() {  # check <class> <regex the gate output must match>
    if printf '%s\n' "$OUT" | grep -qE "$2"; then
      echo "self-test PASS [$1]: gate flagged the injected contradiction"
    else
      echo "self-test FAIL [$1]: gate did NOT match: $2" >&2
      st_fail=1
    fi
  }
  if [ "$RC" -eq 0 ]; then
    echo "self-test FAIL: gate exited 0 on a tree with four injected contradictions" >&2
    st_fail=1
  fi
  check path          'FAIL \[path\] README\.md:[0-9]+: `ghost/selftest_ghost_module_xyz\.py` not found'
  check hash          'FAIL \[hash\] README\.md:[0-9]+: `deadbeefdeadbeefdeadbeefdeadbeefdeadbeef` is named as a deployed program'
  check not-installed 'FAIL \[not-installed\] README\.md:[0-9]+: doc says `bash` is not installed, but it is on PATH'
  check pin           'FAIL \[pin\] README\.md:[0-9]+: doc claims outer repo Lean 4\.99\.9'
  if [ "$st_fail" -eq 0 ]; then
    echo "self-test OK: all 4 classes fail on injected contradictions (rc=$RC)"
  else
    echo "self-test output was:" >&2
    printf '%s\n' "$OUT" >&2
  fi
  exit "$st_fail"
fi

DS_ROOT="$ROOT" DS_ALLOW="$ROOT/scripts/doc-staleness-allow.txt" DS_HOME="${HOME:-}" \
  timeout 300 python3 "$ROOT/$CORE"
rc=$?
[ "$rc" -eq 0 ] && echo "doc-staleness check OK"
exit "$rc"
