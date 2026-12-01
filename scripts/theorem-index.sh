#!/usr/bin/env bash
# Generate THEOREMS.md: one row per theorem (file, line, axiom footprint) plus
# one row per kernel certificate.
#
# The axiom footprint is the transitive set of axioms each theorem depends on,
# queried with `#print axioms` under the pinned 4.36.0 toolchain (the same
# source of truth as WaveTheorem/Checks/AxiomAudit.lean, which fails the build
# if a new axiom appears).
#
# The per-package kernels/*/spec.lean files are package-level copies of
# library modules (their theorems carry the same FQNs); theorems are listed
# once, from the trusted library.
#
# Usage:
#   scripts/theorem-index.sh             regenerate THEOREMS.md (in place)
#   scripts/theorem-index.sh --check     regenerate to a temp file, cmp, fail on
#                                        drift (wired into `make gate`; the same
#                                        regenerate-and-cmp trick as the Loom
#                                        repo's kernel-index.sh)
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.elan/bin:$PATH"

CHECK=0
[ "${1:-}" = "--check" ] && CHECK=1
OUT=THEOREMS.md

WORK=$(mktemp -d "${TMPDIR:-/tmp}/theorem-index.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

command -v lake >/dev/null 2>&1 || { echo "theorem-index: lake not found; run `make deps` first"; exit 1; }

# ---------------------------------------------------------------------------
# 1) Discover theorems (FQN, file, line) in WaveTheorem.lean + WaveTheorem/
# ---------------------------------------------------------------------------
python3 - "$WORK" <<'PY'
import os, re, sys

work = sys.argv[1]
ns_re = re.compile(r"^\s*namespace\s+(.+?)\s*$")
end_re = re.compile(r"^\s*end(?:\s+(\S+))?\s*(?:--.*)?$")
# Lean theorem names may be dotted (`theorem Device.wavesPerCu_le_slots`);
# capture the whole dotted identifier.
thm_re = re.compile(
    r"^\s*(?:protected\s+)?theorem\s+"
    r"([A-Za-z_][A-Za-z0-9_?'']*(?:\.[A-Za-z_][A-Za-z0-9_?'']*)*)")

def dotted(name: str) -> list[str]:
    parts = []
    for piece in name.split():
        parts.extend(p for p in piece.split(".") if p)
    return parts


def scan(path: str):
    """Yield (line_no, code) with comments removed. Lean comments: block
    `/- ... -/` (they nest), line `--` to end of line. A depth counter tracks
    block-comment nesting across lines."""
    depth = 0
    with open(path, encoding="utf-8") as fh:
        for i, line in enumerate(fh, 1):
            out = []
            j, n = 0, len(line)
            while j < n:
                if depth:
                    o, c = line.find("/-", j), line.find("-/", j)
                    if o == -1 and c == -1:
                        break
                    if o != -1 and (c == -1 or o < c):
                        depth += 1
                        j = o + 2
                    else:
                        depth -= 1
                        j = c + 2
                else:
                    if line.startswith("/-", j):
                        depth += 1
                        j += 2
                    elif line.startswith("--", j):
                        break
                    else:
                        out.append(line[j])
                        j += 1
            yield i, "".join(out).strip()


def walk(d: str):
    for root, dirs, files in os.walk(d):
        dirs[:] = sorted(x for x in dirs if x not in (".lake", "tmp"))
        for f in sorted(files):
            if f.endswith(".lean"):
                yield os.path.join(root, f)

files = ["WaveTheorem.lean"] + sorted(walk("WaveTheorem"))
rows = []
for path in files:
    stack: list[str] = []
    for i, line in scan(path):
        if not line:
            continue
        m = ns_re.match(line)
        if m:
            # a bare `namespace` opens a local scope: nothing to push;
            # a named one EXTENDS the current stack (nested namespaces)
            if m.group(1).strip():
                stack = stack + dotted(m.group(1))
            continue
        m = end_re.match(line)
        if m:
            if m.group(1) is None:
                stack = []
            else:
                want = dotted(m.group(1))
                if stack[-len(want):] == want:
                    stack = stack[: len(stack) - len(want)]
                else:
                    # named end that does not match the tracked stack:
                    # drop the deepest level (Lean files here are regular)
                    stack = stack[:-1] if stack else []
            continue
        m = thm_re.match(line)
        if m:
            rows.append((".".join(stack + [m.group(1)]), path, i))

with open(os.path.join(work, "theorems.tsv"), "w") as fh:
    fh.write("\n".join("\t".join(str(x) for x in r) for r in rows) + "\n")
print(f"theorem-index: {len(rows)} theorems across {len(files)} files", file=sys.stderr)
if not rows:
    sys.exit("theorem-index: no theorems found (wrong tree root?)")
PY

# ---------------------------------------------------------------------------
# 2) Query the transitive axiom footprint for every listed theorem
# ---------------------------------------------------------------------------
python3 - "$WORK" <<'PY'
import os, sys
work = sys.argv[1]
rows = [l.rstrip("\n").split("\t") for l in open(os.path.join(work, "theorems.tsv"))]
by_file = {}
for fqn, path, _ in rows:
    by_file.setdefault(path, []).append(fqn)
with open(os.path.join(work, "axioms.lean"), "w") as fh:
    # import every module that carries a listed theorem: the root module only
    # imports 11 of the 27 library files, and a `#print axioms FQN` needs the
    # defining module in scope.
    for path in sorted(by_file):
        mod = "WaveTheorem" if path == "WaveTheorem.lean" else path[:-5].replace("/", ".")
        fh.write(f"import {mod}\n")
    fh.write("\n")
    for fqn, _, _ in rows:
        fh.write(f"#print axioms {fqn}\n")
PY
if ! timeout 1800 lake env lean "$WORK/axioms.lean" > "$WORK/axioms.out" 2>&1; then
  echo "theorem-index: axiom query failed (does a listed name exist?):"
  tail -5 "$WORK/axioms.out"
  exit 1
fi

# ---------------------------------------------------------------------------
# 3) Certificate rows from kernels/*/certificates/manifest.json
# ---------------------------------------------------------------------------
python3 - "$WORK" <<'PY'
import glob, json, os, sys

work = sys.argv[1]
rows = []
for manifest in sorted(glob.glob("kernels/*/certificates/manifest.json")):
    pkg_dir = os.path.dirname(os.path.dirname(manifest))
    with open(manifest) as fh:
        d = json.load(fh)
    pkg = d.get("kernel_id", os.path.basename(pkg_dir))
    claims = d.get("claims", [])
    statuses = {}
    theorems = []
    for c in claims:
        st = c.get("status", "?")
        statuses[st] = statuses.get(st, 0) + 1
        if c.get("theorem"):
            theorems.append(c["theorem"])
    lark_report = os.path.join(os.path.dirname(manifest), "lark", "report.json")
    is_template = os.path.basename(pkg_dir).startswith("_template")
    if os.path.isfile(lark_report):
        kind = "lark verifier (report.json; recheck with `make verify`)"
    elif d.get("claims"):
        kind = "none (template stub)" if is_template else "not recheckable"
    else:
        kind = "none"
    if is_template:
        kind = "template stub"
    status_s = ", ".join(f"{k} x{v}" for k, v in sorted(statuses.items())) or "-"
    thm_s = ", ".join(f"`{t}`" for t in theorems) or "-"
    rows.append((f"`{pkg}`", f"`kernels/{os.path.basename(pkg_dir)}/certificates/`",
                 kind, f"{len(claims)} ({status_s})", thm_s))
with open(os.path.join(work, "certs.tsv"), "w") as fh:
    fh.write("\n".join("\t".join(r) for r in rows) + "\n")
PY

# ---------------------------------------------------------------------------
# 4) Emit the index
# ---------------------------------------------------------------------------
python3 - "$WORK" <<'PY'
import os, re, sys

work = sys.argv[1]
rows = [l.rstrip("\n").split("\t") for l in open(os.path.join(work, "theorems.tsv"))]
certs = [l.rstrip("\n").split("\t") for l in open(os.path.join(work, "certs.tsv"))]

ax = {}
pat_dep = re.compile(r"^'(.*)' depends on axioms: \[(.*)\]$")
pat_none = re.compile(r"^'(.*)' does not depend on any axioms$")
for line in open(os.path.join(work, "axioms.out"), encoding="utf-8", errors="replace"):
    line = line.strip()
    m = pat_dep.match(line)
    if m:
        ax[m.group(1)] = [a.strip() for a in m.group(2).split(",") if a.strip()]
        continue
    m = pat_none.match(line)
    if m:
        ax.setdefault(m.group(1), [])
missing = [fqn for fqn, _, _ in rows if fqn not in ax]
if missing:
    sys.exit(f"theorem-index: no axiom line for {len(missing)} theorems, e.g. {missing[:3]}")

out = []
out.append("# THEOREMS.md — generated theorem & certificate index")
out.append("")
out.append("**Generated by `scripts/theorem-index.sh` — do not edit by hand.**")
out.append("`make gate` regenerates this file and fails on any difference")
out.append("(the same regenerate-and-cmp trick as the Loom repo's `kernel-index.sh`).")
out.append("")
out.append(f"Scope: every `theorem` in the trusted library (`WaveTheorem.lean` plus")
out.append("`WaveTheorem/`), with its transitive axiom footprint from `#print axioms`")
out.append(f"under the pinned 4.36.0 toolchain. {len(rows)} theorems,")
out.append(f"{len({p for _, p, _ in rows})} files. The per-package `kernels/*/spec.lean`")
out.append("files are package-level copies of library modules; their theorems are")
out.append("listed once, here. A blank axiom cell means `#print axioms` reported none.")
out.append("")
out.append("| theorem | file | line | axioms |")
out.append("|---|---|---:|---|")
for fqn, path, line in rows:
    a = ax[fqn]
    out.append(f"| `{fqn}` | `{path}` | {line} | {', '.join(a) if a else '—'} |")
out.append("")
out.append("## Certificates")
out.append("")
out.append("Kernel packages under `kernels/`, with their certificate state. Lark")
out.append("verifier reports recheck offline against the pinned patch (`make verify`).")
out.append("")
out.append("| package | certificate dir | kind | claims | theorems |")
out.append("|---|---|---|---|---|")
for r in certs:
    out.append("| " + " | ".join(r) + " |")
out.append("")
text = "\n".join(out) + "\n"

target = os.path.join(work, "THEOREMS.md")
with open(target, "w") as fh:
    fh.write(text)
PY

if [ "$CHECK" = 1 ]; then
  if [ ! -f "$OUT" ]; then
    echo "theorem-index: $OUT is missing; run `./scripts/theorem-index.sh`"
    exit 1
  fi
  if ! cmp -s "$OUT" "$WORK/THEOREMS.md"; then
    echo "theorem-index: $OUT is stale (regenerate: ./scripts/theorem-index.sh)"
    diff -u "$OUT" "$WORK/THEOREMS.md" | head -30
    exit 1
  fi
  echo "theorem-index: $OUT current"
else
  cp "$WORK/THEOREMS.md" "$OUT"
  echo "theorem-index: wrote $OUT"
fi
