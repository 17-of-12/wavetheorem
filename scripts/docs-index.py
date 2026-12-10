#!/usr/bin/env python3
"""docs-index.py — regenerate docs/INDEX.md from every doc's front matter + git dates.

The index is a generated artefact, wired into scripts/cpu-only-check.sh as the
`docs-index` section (regenerate to a temp file, diff against the committed
INDEX.md). One row per doc: number, title, status, owner, one-line purpose
(the doc's first substantive sentence), last-modified date. Plus the three
programme reading paths and a superseded section.

Front matter, at the top of every docs/*.md (INDEX.md excepted):

    ---
    status: normative | reference | historical | superseded
    owner: programme | engine | proofs | ops
    superseded_by: <path>    (optional; must exist in the tree)
    ---

Fail closed (exit 2): a doc missing front matter, an unknown status/owner
value, an unknown front-matter key, a duplicate doc number, a superseded_by
target that does not exist, a doc absent from the committed INDEX.md.
--check exits 2 on any mismatch with the committed file; bare mode rewrites
docs/INDEX.md.

Usage:
    python3 scripts/docs-index.py            # regenerate docs/INDEX.md
    python3 scripts/docs-index.py --check    # gate mode: must match the committed file

No network. Git dates via bounded subprocess calls (timeout 30 s each).
"""
import os
import re
import sys
import subprocess
import datetime
import difflib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DOCS_DIR = os.path.join(ROOT, "docs")
INDEX_REL = os.path.join("docs", "INDEX.md")
SELF = "INDEX.md"

STATUSES = {"normative", "reference", "historical", "superseded"}
OWNERS = {"programme", "engine", "proofs", "ops"}
FM_KEYS = {"status", "owner", "superseded_by"}

# The three programme reading paths (census 2026-12-07), kept as the fixed
# content of this generator. The only edit since the census is the forced
# renumber: 40-PROJECT-MAP -> 48-PROJECT-MAP (collision with 40-SUBAGENT-FIT,
# which kept the number; the project map had zero references, the subagent-fit
# doc three).
READING_PATHS = [
    ("New agent", [
        "AGENTS.md",
        "docs/46-PROGRAMME-DIRECTION.md",
        "docs/48-PROJECT-MAP.md (§1, §3, §5)",
        "docs/34-DEPLOYMENT-LEDGER.md",
        "docs/42-OPERATING-MODEL.md",
        "docs/21-AGENT-FEEDBACK.md",
    ]),
    ("Proof worker", [
        "docs/18-PROOF-WORKFLOW.md",
        "docs/02-TRUST.md",
        "docs/32-CHALLENGE-FILES.md",
        "docs/41-CLAIM-SCOPE.md",
        "docs/14-KERNEL-INTAKE.md",
        "docs/47-CHANGE-PROPAGATION.md",
    ]),
    ("Engine worker", [
        "docs/46-PROGRAMME-DIRECTION.md",
        "docs/34-DEPLOYMENT-LEDGER.md",
        "docs/47-CHANGE-PROPAGATION.md",
        "docs/20-DEPLOYED-KERNEL-INDEX.md",
        "docs/44-DEF-GRID-GRAMMAR.md",
        "docs/45-PROFILING-STACK.md",
    ]),
]

# Sentences that are provenance stamps, not purpose; skipped when extracting
# the one-line purpose (a doc whose every sentence in the first paragraphs is
# metadata falls back to its title).
META_SENT = re.compile(
    r"^(Written\b|Date\b|Status\b|Produced by\b|Run\s+\d|For:\s|Owner of this task\b|Reviewer\b|Program\b)")
HEX12 = re.compile(r"\b[0-9a-fA-F]{12,}\b")


def fail(msg):
    print(f"docs-index FAIL [structure]: {msg}")
    sys.exit(2)


def parse_front_matter(path, rel):
    text = open(path, encoding="utf-8").read()
    lines = text.split("\n")
    if not lines or lines[0] != "---":
        fail(f"{rel}: missing front matter — the file must start with a '---' line "
             f"carrying at least status: and owner:")
    fm = {}
    i = 1
    while i < len(lines) and lines[i] != "---":
        m = re.match(r"^([a-z_]+):\s*(.*)$", lines[i])
        if not m:
            fail(f"{rel}: front matter line {i + 1} is not 'key: value': {lines[i]!r}")
        key, val = m.group(1), m.group(2).strip()
        if key not in FM_KEYS:
            fail(f"{rel}: unknown front-matter key {key!r} (allowed: {', '.join(sorted(FM_KEYS))})")
        if key in fm:
            fail(f"{rel}: duplicate front-matter key {key!r}")
        fm[key] = val
        i += 1
    if i >= len(lines):
        fail(f"{rel}: unterminated front matter (no closing '---' line)")
    body = "\n".join(lines[i + 1:])

    status = fm.get("status", "")
    if status not in STATUSES:
        fail(f"{rel}: front matter status {status!r} not in {sorted(STATUSES)}")
    owner = fm.get("owner", "")
    if owner not in OWNERS:
        fail(f"{rel}: front matter owner {owner!r} not in {sorted(OWNERS)}")
    sup = fm.get("superseded_by", "")
    if sup:
        if not os.path.exists(os.path.join(ROOT, sup)):
            fail(f"{rel}: superseded_by target does not exist: {sup}")
    return fm, body


def doc_number(basename):
    m = re.match(r"^(\d+)-", basename)
    return int(m.group(1)) if m else None


def clean_title(h1, basename):
    t = h1.lstrip("#").strip()
    t = re.sub(r"^\d+\s*[—–-]\s*", "", t)          # drop the "40 — " number prefix
    t = re.sub(r"\s*\([^)]*[0-9a-fA-F]{12,}[^)]*\)", "", t)  # drop hash-bearing parentheticals
    t = t.replace("|", "\\|").strip()
    if len(t) > 90:
        t = t[:90].rsplit(" ", 1)[0].rstrip(" ,;:") + "…"
    return t


def split_sentences(par):
    return [s.strip() for s in re.split(r"(?<=[.?!])\s+", par) if s.strip()]


def first_purpose(body):
    """First substantive sentence of the first non-metadata paragraph."""
    for par in re.split(r"\n\s*\n", body):
        lines = []
        for l in par.split("\n"):
            ls = l.strip()
            if not ls or ls.startswith("#") or ls.startswith("|"):
                continue
            lines.append(ls.lstrip(">*").lstrip("- ").strip())
        if not lines:
            continue
        text = " ".join(lines).replace("**", "")
        text = re.sub(r"\s+", " ", text).strip()
        if not text:
            continue
        for sent in split_sentences(text):
            if META_SENT.match(sent):
                continue
            if sent.endswith(":"):        # introduces a table/list, carries no claim
                continue
            if len(sent) < 25:            # stubs like "Ordered." / "Both." / "Read order."
                continue
            sent = sent.replace("|", "\\|")
            if len(sent) > 160:
                sent = sent[:160].rsplit(" ", 1)[0].rstrip(" ,;:") + "…"
            return sent
    return ""


def git_date(rel):
    """Last-modified date: committer date of the last commit touching the path
    (following renames); mtime only for a file git has never seen (pre-commit)."""
    try:
        r = subprocess.run(["git", "log", "--follow", "-1", "--format=%cs", "--", rel],
                           cwd=ROOT, capture_output=True, text=True, timeout=30)
        d = r.stdout.strip()
        if d:
            return d
    except (OSError, subprocess.TimeoutExpired):
        pass
    st = os.stat(os.path.join(ROOT, rel))
    return datetime.date.fromtimestamp(st.st_mtime).isoformat()


def collect():
    docs = []
    seen_numbers = {}
    for name in sorted(os.listdir(DOCS_DIR)):
        if not name.endswith(".md") or name == SELF:
            continue
        rel = os.path.join("docs", name)
        path = os.path.join(DOCS_DIR, name)
        fm, body = parse_front_matter(path, rel)
        num = doc_number(name)
        if num is not None:
            if num in seen_numbers:
                fail(f"duplicate doc number {num}: {seen_numbers[num]} and {rel}")
            seen_numbers[num] = rel
        h1 = ""
        for l in body.split("\n"):
            if l.startswith("# "):
                h1 = l
                break
        title = clean_title(h1, name) if h1 else name
        docs.append({
            "rel": rel, "name": name, "num": num, "title": title,
            "status": fm["status"], "owner": fm["owner"],
            "superseded_by": fm.get("superseded_by", ""),
            "purpose": first_purpose(body) or title,
            "date": git_date(rel),
        })
    docs.sort(key=lambda d: (d["num"] is None, d["num"] if d["num"] is not None else 0, d["name"]))
    return docs


def render(docs):
    out = []
    out.append("# INDEX — every doc in this tree")
    out.append("")
    out.append("**Generated artefact — do not edit by hand.** Regenerate with")
    out.append("`python3 scripts/docs-index.py`; the `docs-index` section of")
    out.append("`scripts/cpu-only-check.sh` regenerates to a temp file and diffs")
    out.append("against this file, so it cannot drift. Each row's source of truth is the")
    out.append("doc's own front matter (`status`, `owner`, `superseded_by`) and its git")
    out.append("history (last-modified). The `modified` column is the committer date of the")
    out.append("last commit that touched the file; every doc received its front matter in")
    out.append("that same migration commit, so rows show 2026-12-06 until a doc next changes")
    out.append("— the column tracks commits, not prose. The `docs/29-READING-MAP.md` index")
    out.append("was deleted 2026-12-06: its job is this file plus `AGENTS.md` section 6.")
    out.append("")
    out.append("## Reading paths")
    out.append("")
    out.append("The three programme reading paths (census 2026-12-07):")
    out.append("")
    for label, paths in READING_PATHS:
        rendered = ", ".join(f"`{p.split(' (')[0]}`" + (" " + p[p.index('('):] if '(' in p else "")
                             for p in paths)
        out.append(f"- **{label}:** {rendered}.")
    out.append("")
    out.append("## Docs")
    out.append("")
    out.append("| # | doc | title | status | owner | purpose | modified |")
    out.append("|---|---|---|---|---|---|---|")
    for d in docs:
        num = f"{d['num']:02d}" if d["num"] is not None else "—"
        out.append(f"| {num} | `{d['rel']}` | {d['title']} | {d['status']} | {d['owner']} "
                   f"| {d['purpose']} | {d['date']} |")
    out.append("")
    out.append("## Superseded")
    out.append("")
    out.append("Docs whose work now lives elsewhere — `status: superseded`, or carrying a")
    out.append("`superseded_by` target. Read the target, not the doc.")
    out.append("")
    sup_docs = [d for d in docs if d["status"] == "superseded" or d["superseded_by"]]
    if sup_docs:
        out.append("| # | doc | status | superseded by |")
        out.append("|---|---|---|---|")
        for d in sup_docs:
            num = f"{d['num']:02d}" if d["num"] is not None else "—"
            by = f"`{d['superseded_by']}`" if d["superseded_by"] else "—"
            out.append(f"| {num} | `{d['rel']}` | {d['status']} | {by} |")
    else:
        out.append("(none)")
    out.append("")
    out.append("## Vocabulary")
    out.append("")
    out.append("- `status`: **normative** (rules other work must follow) · **reference**")
    out.append("  (describes or records) · **historical** (dated snapshot, kept for the")
    out.append("  trail) · **superseded** (replaced; see the section above)")
    out.append("- `owner`: **programme** (direction, dispatch, policy) · **engine**")
    out.append("  (kernels, serving, measurement) · **proofs** (Lean, certificates,")
    out.append("  verifier) · **ops** (hosts, deployment)")
    out.append("")
    return "\n".join(out)


def check(committed_text, rendered, docs):
    if committed_text == rendered:
        print(f"docs-index OK: {INDEX_REL} matches the regeneration ({len(docs)} docs)")
        return 0
    absent = []
    for d in docs:
        if f"`{d['rel']}`" not in committed_text:
            absent.append(d["rel"])
    if absent:
        print(f"docs-index FAIL [absent]: {len(absent)} doc(s) missing from {INDEX_REL}:")
        for a in absent:
            print(f"  {a}")
    else:
        print(f"docs-index FAIL [drift]: {INDEX_REL} differs from the regeneration")
    sys.stdout.writelines(difflib.unified_diff(
        committed_text.splitlines(keepends=True), rendered.splitlines(keepends=True),
        fromfile=f"a/{INDEX_REL}", tofile=f"b/{INDEX_REL}", n=1))
    return 2


def main():
    check_mode = "--check" in sys.argv[1:]
    extra = [a for a in sys.argv[1:] if a != "--check"]
    if extra:
        print(f"docs-index FAIL [usage]: unexpected argument(s): {extra}")
        return 2
    docs = collect()
    if not docs:
        fail("no docs found — wrong root?")
    rendered = render(docs)
    if check_mode:
        index_path = os.path.join(ROOT, INDEX_REL)
        if not os.path.exists(index_path):
            fail(f"{INDEX_REL} does not exist — run `python3 scripts/docs-index.py` and commit the result")
        committed = open(index_path, encoding="utf-8").read()
        return check(committed, rendered, docs)
    index_path = os.path.join(ROOT, INDEX_REL)
    with open(index_path, "w", encoding="utf-8") as f:
        f.write(rendered)
    counts = {}
    for d in docs:
        counts[d["status"]] = counts.get(d["status"], 0) + 1
    print(f"docs-index OK: wrote {INDEX_REL} ({len(docs)} docs; "
          + ", ".join(f"{k}={v}" for k, v in sorted(counts.items())) + ")")
    return 0


if __name__ == "__main__":
    sys.exit(main())
