#!/usr/bin/env python3
"""Regenerate the research-gate registries for this repository's README.

The outer README.md is a publication: every figure in it is bound, by the
research gate (gate.json + gate/*.json), to the file that produces it. This
script is the single source of truth for those bindings. It parses the
sources, derives every number, and writes the four registries:

  gate/receipts.json      sha256 of every file the gate reads
  gate/measurements.json  raw values + derivations (value recomputed over raw)
  gate/claims.json        the exact README sentences each figure belongs to
  gate/renderings.json    prose token coverage: the exemptions, with reasons

Run from the repository root:

  python3 gate/update_gate.py           # regenerate (writes the registries)
  python3 gate/update_gate.py --check   # regenerate to a temp dir, byte-compare
                                        # against the committed registries, and
                                        # fail on any drift. This is what the
                                        # `research-gate` section of
                                        # scripts/cpu-only-check.sh runs.

The script is stdlib-only and fail-closed: a source line it cannot parse is a
named error, never a silently dropped number. When the research-gate package
is importable, --check additionally verifies the rendering token coverage with
the tool's own extractor (every README numeric token must be either derived
from a source or exempted with a reason, and no exemption may be stale). When
it is NOT importable, --check still runs the registry drift check but exits 3
(SKIP) at the end: a missing token-coverage layer is a loud, recorded skip,
never a silent pass (docs/50 row 8 -- the note-and-continue form let the gate
record PASS with the layer absent).

Design notes
------------
* The derivation language (research_gate.derive) is arithmetic over the
  block's `raw` fields with a small builtin allow-list (len/sum/min/max/...).
  Dict `.values()` and comprehensions are not in that language, so where a
  number is the sum over a mapping (the kernel-claim total), the raw block
  carries both the mapping and the sum, and the sum's correctness over the
  mapping is asserted HERE, at parse time. The gate then checks
  receipt -> raw -> value -> token -> sentence along the rest of the chain,
  and this --check mode re-asserts the sum over the current sources on every
  run.
* Token coverage is per printed token (the rendering layer's grain): one
  derived token covers every occurrence of that token in the page, in every
  meaning it carries. The claims layer supplies the sentence-level precision
  for each bound figure; the two layers are complementary, not redundant.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
import tempfile
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
GATE_DIR = REPO / "gate"

DASH = "\u2014"  # the README's em dash


def fail(msg: str) -> None:
    print(f"update_gate: FAIL: {msg}", file=sys.stderr)
    raise SystemExit(1)


def read(rel: str) -> str:
    p = REPO / rel
    if not p.exists():
        fail(f"missing source file: {rel}")
    return p.read_text(encoding="utf-8")


def need(pattern: str, text: str, where: str, name: str,
         flags: int = re.M) -> re.Match:
    m = re.search(pattern, text, flags)
    if not m:
        fail(f"{where}: could not parse {name} (pattern {pattern!r})")
    return m


# --------------------------------------------------------------------------- sources

def parse_theorems(text: str) -> dict:
    """THEOREMS.md: the theorem index generated under the pinned toolchain."""
    rows = re.findall(r"^\| `WaveTheorem\.[^`]*` \| `([^`]+)` \| \d+ \|", text, re.M)
    if not rows:
        fail("THEOREMS.md: no theorem rows found (index format changed?)")
    count = len(rows)
    files = len(set(rows))
    split_combine = sum(f == "WaveTheorem/Campaign/SplitCombine.lean" for f in rows)
    gfx1201 = sum(f == "WaveTheorem/AMD/Gfx1201.lean" for f in rows)
    # the header line must agree with the rows it claims to count
    h = need(r"(\d+) theorems,\s+(\d+) files", text, "THEOREMS.md", "header count line")
    if (int(h.group(1)), int(h.group(2))) != (count, files):
        fail(f"THEOREMS.md: header says {h.group(1)} theorems / {h.group(2)} files, "
             f"rows say {count} / {files}")
    # certificate table: packages whose certificates are rechecked with `lark`
    sec = text.split("## Certificates", 1)
    if len(sec) < 2:
        fail("THEOREMS.md: no '## Certificates' section")
    kinds = re.findall(r"^\| `[^`]+` \| `kernels/[^`]+/certificates/` \| ([^|]+?) \|",
                       sec[1], re.M)
    lark_packages = sum(k.strip().startswith("lark verifier") for k in kinds)
    if lark_packages == 0:
        fail("THEOREMS.md: no 'lark verifier' certificate rows found")
    return {"count": count, "files": files, "split_combine": split_combine,
            "gfx1201": gfx1201, "lark_packages": lark_packages}


def parse_audit(text: str) -> dict:
    """WaveTheorem/Checks/AxiomAudit.lean: one entry per audited declaration,
    each written as a list item beginning with backtick-`` `(`` ``."""
    decls = text.count("(``")
    if decls == 0:
        fail("AxiomAudit.lean: no audited declaration entries found")
    return {"decls": decls}


KNOWN_STATUS = {"DONE", "NEXT", "BLOCKED", "PARTIAL", "ADMITTED"}


def parse_backlog(text: str) -> dict:
    """docs/03-BACKLOG.md: the WP / K / V status tables and the WP-033 line."""
    counts: dict[str, dict[str, int]] = {"WP": {}, "K": {}, "V": {}}
    for m in re.finditer(r"^\|\s*(WP-\d+[a-z]?|K-\d+[a-z]?|V-\d+[a-z]?)\s*\|", text, re.M):
        series = m.group(1).split("-")[0]
        line = text[m.start():].splitlines()[0]
        cells = [c.strip() for c in line.split("|") if c.strip()]
        status = cells[-1].split()[0].rstrip(":;,") if cells else "?"
        if status not in KNOWN_STATUS:
            fail(f"backlog: {m.group(1)} has unknown status {status!r}; "
                 f"the registry needs an explicit update (known: {sorted(KNOWN_STATUS)})")
        d = counts[series]
        d["total"] = d.get("total", 0) + 1
        d[status.lower()] = d.get(status.lower(), 0) + 1
    for series, d in counts.items():
        if d.get("total", 0) == 0:
            fail(f"backlog: no {series}-series rows found")
    r = need(r"\|\s*WP-033\s*\|[^|]*\|[^|]*(?<!\d)(\d+) tests \((\d+) positive "
             r"certificate, (\d+) named refusals\)", text, "backlog", "WP-033 reader line")
    return {
        "wp": counts["WP"], "k": counts["K"], "v": counts["V"],
        "reader": {"tests": int(r.group(1)), "positive": int(r.group(2)),
                   "refusals": int(r.group(3))},
    }


def parse_selftest(text: str) -> dict:
    """Selftest.lean: the certificate replay fixtures, in both printed forms
    (a `c <- check c "..."` line, or a bare `( "..."` tuple in a list)."""
    a = len(re.findall(r"c ← check c \"", text))
    b = len(re.findall(r"^\s*(\[|,)?\s*\(\s*\"", text, re.M))
    if a + b == 0:
        fail("Selftest.lean: no replay fixtures found")
    return {"fixtures": a + b}


def parse_intake(text: str) -> dict:
    n = len(re.findall(r"^\s*def test_", text, re.M))
    if n == 0:
        fail("tests/test_intake.py: no test functions found")
    return {"tests": n}


def parse_roadmap(text: str) -> dict:
    if not re.search(r"Track B [\u2014\u2013-] gfx1151 as a first-class instantiation",
                     text):
        fail("docs/13-ROADMAP.md: 'Track B — gfx1151 as a first-class instantiation' "
             "heading not found")
    return {"track_b": True}


def parse_toolchain(text: str) -> dict:
    m = need(r"leanprover/lean4:v([\d.]+)", text, "lean-toolchain", "toolchain ref")
    return {"version": m.group(1)}


def parse_toolchain_pin(text: str) -> dict:
    m = need(r"pins its own ref \(leanprover/lean4:v([\d.]+)\)", text,
             "third_party/lean-toolchain-pin.json", "verifier toolchain pin")
    return {"verifier_version": m.group(1)}


def parse_manifests() -> dict:
    pkgs: dict[str, int] = {}
    for p in sorted((REPO / "kernels").glob("*/certificates/manifest.json")):
        doc = json.loads(p.read_text(encoding="utf-8"))
        claims = doc.get("claims")
        if not isinstance(claims, list):
            fail(f"{p}: manifest has no 'claims' list")
        pkgs[p.parent.parent.name] = len(claims)
    if len(pkgs) == 0:
        fail("kernels/: no claim manifests found")
    return pkgs


def parse_manifest_statuses() -> dict:
    """Per-package claim counts by status. The README inventory's 'By status'
    column partitions each per-package total; the research-gate binds every
    printed token, so the partition is derived here too -- a status count is
    bound by its own record, not by the coincidence that it happens to equal
    some other derived number."""
    pkgs: dict[str, dict] = {}
    for p in sorted((REPO / "kernels").glob("*/certificates/manifest.json")):
        doc = json.loads(p.read_text(encoding="utf-8"))
        claims = doc.get("claims")
        if not isinstance(claims, list):
            fail(f"{p}: manifest has no 'claims' list")
        counts: dict[str, int] = {}
        for c in claims:
            st = c.get("status") if isinstance(c, dict) else None
            if not isinstance(st, str) or not st:
                st = "missing"
            counts[st] = counts.get(st, 0) + 1
        pkgs[p.parent.parent.name] = counts
    return pkgs


def parse_readme_inventory(text: str, manifests: dict) -> dict:
    """The 'Kernel verification inventory' table in README.md."""
    sec = text.split("## Kernel verification inventory", 1)
    if len(sec) < 2:
        fail("README.md: no 'Kernel verification inventory' section")
    body = sec[1].split("\n## ", 1)[0]
    rows = re.findall(r"^\| `([^`]+)` \| (\d+) \|", body, re.M)
    per_package = {name: int(n) for name, n in rows}
    if len(per_package) != len(manifests):
        fail(f"README.md inventory: {len(per_package)} table rows, "
             f"{len(manifests)} manifests on disk")
    if set(per_package) != set(manifests):
        fail(f"README.md inventory: table/manifest package mismatch: "
             f"{sorted(set(per_package) ^ set(manifests))}")
    for name in per_package:
        if per_package[name] != manifests[name]:
            fail(f"README.md inventory: `{name}` table says {per_package[name]} claims, "
                 f"manifest has {manifests[name]}")
    return per_package


def parse_readme_total(text: str, per_package: dict) -> dict:
    m = need(rf"Total: (\d+) claims across (\d+) packages [{DASH}\u2013-] (\d+) real, "
             r"(\d+) in the template stub", text, "README.md", "inventory total line")
    total, packages, real, template = (int(m.group(i)) for i in range(1, 5))
    if total != sum(per_package.values()):
        fail(f"README.md: total {total} != sum of inventory table "
             f"{sum(per_package.values())}")
    if packages != len(per_package):
        fail(f"README.md: '{packages} packages' != {len(per_package)} table rows")
    if real != sum(per_package.values()) - per_package["_template"]:
        fail("README.md: 'real' count does not match the table minus the template")
    if template != per_package["_template"]:
        fail("README.md: template-stub count does not match the table")
    return {"total": total, "packages": packages, "real": real,
            "template": template, "per_package": per_package}


def parse_readme_quickstart(text: str) -> dict:
    sec = text.split("## Quick start", 1)
    if len(sec) < 2:
        fail("README.md: no 'Quick start' section")
    fence = re.search(r"```(?:\w*)\n(.*?)```", sec[1], re.S)
    if not fence:
        fail("README.md: no fenced command block under 'Quick start'")
    commands = len(re.findall(r"^make \w+", fence.group(1), re.M))
    if commands == 0:
        fail("README.md: the Quick start block contains no `make` commands")
    return {"commands": commands}


def parse_report_readme(text: str) -> dict:
    """The vendored report-001 README's quantity table (file: line pointers in
    the outer README name these exact rows)."""
    g = lambda pat, name: int(need(pat, text, "report README", name).group(1).replace(",", ""))
    rt = need(r"^\| unattended runtime, one session, one local model "
              r"\| (\d+) h (\d+) m \|", text, "report README", "runtime row")
    return {
        "runtime_hours": int(rt.group(1)),
        "runtime_minutes": int(rt.group(2)),
        "turns": g(r"^\| assistant turns \| ([\d,]+) \|", "turns row"),
        "tokens_millions": float(need(r"^\| generated tokens \| ([\d.]+) M \|", text,
                                      "report README", "tokens row").group(1)),
        "compactions": g(r"^\| compactions survived \| (\d+) \|", "compactions row"),
        "human_messages": g(r"^\| human messages in that session \| (\d+) \|",
                            "human messages row"),
        "theorems": g(r"^\| theorems produced \| (\d+) \|", "theorems row"),
        "cost_session": g(r"^\| metered inference cost \| \$(\d+) \|", "cost row"),
        "cost_project": float(need(r"^\| total remote-API spend across the whole project "
                                   r"\| \$([\d.]+) \|", text, "report README",
                                   "spend row").group(1)),
    }


def parse_report_paper(text: str) -> dict:
    """The vendored report-001 paper (revision 5): abstract + §9.3 table."""
    params = int(need(r"(\d+)-billion-parameter model", text, "report paper",
                      "parameter count").group(1))
    abstract_turns = int(need(r"([\d,]+) assistant turns", text, "report paper",
                              "abstract turns").group(1).replace(",", ""))
    abstract_comp = int(need(r"(\d+) automatic context compactions", text, "report paper",
                             "abstract compactions").group(1))
    th = need(r"produced (\d+) machine-checked Lean 4 theorems in a new "
              r"([\d,]+)-line module", text, "report paper", "abstract theorems/module")
    runtime_s = float(need(r"^\| runtime \| ([\d,]+\.\d+) s", text, "report paper",
                           "§9.3 runtime row").group(1).replace(",", ""))
    out_tokens = int(need(r"^\| input / output / cached-read tokens \| [\d,]+ / "
                          r"([\d,]+) / [\d,]+ \|", text, "report paper",
                          "§9.3 token row").group(1).replace(",", ""))
    table_comp = int(need(r"^\| compactions \| (\d+) \|", text, "report paper",
                          "§9.3 compactions row").group(1))
    hmin = need(r"over (\d+) h (\d+) min", text, "report paper", "abstract runtime")
    return {
        "model_params_billion": params,
        "abstract": {"turns": abstract_turns, "compactions": abstract_comp,
                     "theorems": int(th.group(1)), "module_lines": int(th.group(2).replace(",", "")),
                     "runtime_hours": int(hmin.group(1)), "runtime_minutes": int(hmin.group(2))},
        "runtime_s": runtime_s,
        "output_tokens": out_tokens,
        "table_compactions": table_comp,
    }


# --------------------------------------------------------------------------- registries

CTX = {
    "theorems": ("trusted library (WaveTheorem.lean + WaveTheorem/), pinned Lean "
                 "4.36.0 toolchain; THEOREMS.md generated by scripts/theorem-index.sh "
                 "under that toolchain"),
    "audit": "WaveTheorem/Checks/AxiomAudit.lean auditedDecls list, run as part of lake build",
    "backlog": "docs/03-BACKLOG.md status tables (K, WP, V series), current as of the pin",
    "reader": ("Loom IR Reader in the pinned verifier patch (third_party/lark-patch/); "
               "docs/03-BACKLOG.md WP-033 / WP-034"),
    "intake": "python/wavetheorem/intake.py test suite (tests/test_intake.py)",
    "mutation": "Selftest.lean certificate replay fixtures, run by make gate",
    "kernels": "kernels/*/certificates/manifest.json claim manifests (one per package)",
    "quickstart": "make deps / make build / make gate / make verify, on a CPU-only Linux box",
    "toolchain": ("pinned Lean toolchains: lean-toolchain (outer tree) and "
                  "third_party/lean-toolchain-pin.json (the verifier tree's own pin)"),
    "hw_gfx1201": "WaveTheorem/AMD/Gfx1201.lean: device record and occupancy theorems, per THEOREMS.md",
    "hw_gfx1151": "docs/13-ROADMAP.md Track B: gfx1151 as a first-class instantiation (WP-040)",
    "report": ("REPORT-001 revision 5 (17 of 12, 28 November 2026), vendored under "
               "third_party/report-001/ (README.md + paper/REPORT-001-v5.md); the outer "
               "README's source column names the file and line for each figure"),
}


def meas(mid: str, derivation: str, value, context: str, renders=None) -> dict:
    d = {"id": mid, "value": value, "derivation": derivation, "context": context}
    if renders:
        d["renders"] = renders
    return d


def build_receipts(sources: dict[str, str]) -> dict:
    receipts = []
    for rid, rel in sources.items():
        receipts.append({"id": rid, "path": rel,
                         "sha256": hashlib.sha256(read(rel).encode("utf-8")).hexdigest(),
                         "how": f"sha256 of {rel} as committed in this tree"})
    return {"schema": "research-gate/receipts/1",
            "_doc": ["One receipt per file the gate reads. Hashes are over the committed "
                     "bytes of this tree; a local edit to any of these files fails the "
                     "provenance layer until gate/update_gate.py is re-run."],
            "receipts": receipts}


def build_measurements(th: dict, audit: dict, backlog: dict, selftest: dict,
                       intake: dict, roadmap: dict, toolchain: dict, pin: dict,
                       manifests: dict, statuses: dict, total: dict, quick: dict,
                       rep_r: dict, rep_p: dict) -> dict:
    blocks = []

    def block(name, receipt, raw, numbers):
        # the provenance layer reads the receipt per measurement, so stamp it on
        # every entry (the block-level receipt is the human-readable summary)
        for n in numbers:
            n["receipt"] = receipt
        blocks.append({"block": name, "receipt": receipt, "raw": raw, "numbers": numbers})

    # --- THEOREMS.md (the pinned-toolchain theorem index)
    block("theorems", "r.theorems",
          {"count": th["count"], "files": th["files"], "split_combine": th["split_combine"],
           "gfx1201": th["gfx1201"], "lark_packages": th["lark_packages"]},
          [meas("m.theorems.count", "raw.count", th["count"], CTX["theorems"]),
           meas("m.theorems.files", "raw.files", th["files"], CTX["theorems"]),
           meas("m.geometry.theorems", "raw.split_combine", th["split_combine"], CTX["theorems"]),
           meas("m.hw.gfx1201_theorems", "raw.gfx1201", th["gfx1201"],
                CTX["hw_gfx1201"] + " -- " + CTX["theorems"]),
           meas("m.kernels.lark_packages", "raw.lark_packages", th["lark_packages"],
                CTX["theorems"])])

    # --- axiom audit
    block("audit", "r.audit", {"decls": audit["decls"]},
          [meas("m.audit.decls", "raw.decls", audit["decls"], CTX["audit"])])

    # --- backlog status tables (one block per homogeneous group; no block may
    #     hold three or more members with a repeated value, or the claims layer
    #     flags the family for review)
    wp, k, v = backlog["wp"], backlog["k"], backlog["v"]
    block("backlog.wp", "r.backlog",
          {"total": wp["total"], "done": wp.get("done", 0), "next": wp.get("next", 0),
           "blocked": wp.get("blocked", 0)},
          [meas("m.backlog.wp_total", "raw.total", wp["total"], CTX["backlog"]),
           meas("m.backlog.wp_done", "raw.done", wp.get("done", 0), CTX["backlog"]),
           meas("m.backlog.wp_next", "raw.next", wp.get("next", 0), CTX["backlog"]),
           meas("m.backlog.wp_blocked", "raw.blocked", wp.get("blocked", 0), CTX["backlog"])])
    block("backlog.wp.partial", "r.backlog", {"n": wp.get("partial", 0)},
          [meas("m.backlog.wp_partial", "raw.n", wp.get("partial", 0), CTX["backlog"])])
    block("backlog.wp.admitted", "r.backlog", {"n": wp.get("admitted", 0)},
          [meas("m.backlog.wp_admitted", "raw.n", wp.get("admitted", 0), CTX["backlog"])])
    block("backlog.k", "r.backlog",
          {"total": k["total"], "blocked": k.get("blocked", 0)},
          [meas("m.backlog.k_total", "raw.total", k["total"], CTX["backlog"]),
           meas("m.backlog.k_blocked", "raw.blocked", k.get("blocked", 0), CTX["backlog"])])
    block("backlog.k.done", "r.backlog", {"n": k.get("done", 0)},
          [meas("m.backlog.k_done", "raw.n", k.get("done", 0), CTX["backlog"])])
    block("backlog.k.next", "r.backlog", {"n": k.get("next", 0)},
          [meas("m.backlog.k_next", "raw.n", k.get("next", 0), CTX["backlog"])])
    block("backlog.v", "r.backlog",
          {"total": v["total"], "next": v.get("next", 0)},
          [meas("m.backlog.v_total", "raw.total", v["total"], CTX["backlog"]),
           meas("m.backlog.v_next", "raw.next", v.get("next", 0), CTX["backlog"])])

    # --- kernel claim manifests (one block per package, receipt per manifest).
    # The inventory's 'By status' column partitions each per-package total; every
    # status count is derived here so the research-gate binds it by its own record
    # (a status count is not bound by the coincidence that it equals another
    # derived number -- the token '7' in 'proved_symbolic x7' has no other source).
    for name in sorted(manifests):
        raw = {"claims": manifests[name]}
        nums = [meas(f"m.kernels.{name}", "raw.claims", manifests[name], CTX["kernels"])]
        for st in sorted(statuses.get(name, {})):
            raw[st] = statuses[name][st]
            nums.append(meas(f"m.kernels.{name}.{st}", f"raw.{st}",
                             statuses[name][st], CTX["kernels"]))
        block(f"kernels.{name}", f"r.kernels.{name}", raw, nums)

    # --- inventory summary (parsed from the README table, asserted equal to
    #     the manifests above at parse time)
    block("kernels.summary", "r.readme",
          {"per_package": total["per_package"], "total": total["total"],
           "packages": total["packages"], "real": total["real"],
           "template": total["template"]},
          [meas("m.kernels.total_claims", "raw.total", total["total"], CTX["kernels"]),
           meas("m.kernels.packages", "raw.packages", total["packages"], CTX["kernels"]),
           meas("m.kernels.real_claims", "raw.real", total["real"], CTX["kernels"]),
           meas("m.kernels.template_claims", "raw.template", total["template"],
                CTX["kernels"])])

    # --- reader / intake / mutation / quickstart
    rd = backlog["reader"]
    block("reader", "r.backlog",
          {"tests": rd["tests"], "positive": rd["positive"], "refusals": rd["refusals"]},
          [meas("m.reader.tests", "raw.tests", rd["tests"], CTX["reader"]),
           meas("m.reader.positive", "raw.positive", rd["positive"], CTX["reader"]),
           meas("m.reader.refusals", "raw.refusals", rd["refusals"], CTX["reader"])])
    block("intake", "r.intake_tests", {"tests": intake["tests"]},
          [meas("m.intake.tests", "raw.tests", intake["tests"], CTX["intake"])])
    block("mutation", "r.selftest", {"fixtures": selftest["fixtures"]},
          [meas("m.mutation.fixtures", "raw.fixtures", selftest["fixtures"], CTX["mutation"])])
    block("quickstart", "r.readme", {"commands": quick["commands"]},
          [meas("m.quickstart.commands", "raw.commands", quick["commands"], CTX["quickstart"])])

    # --- toolchains
    block("toolchain", "r.toolchain", {"version": toolchain["version"]},
          # the README prints the toolchain version; the rendering layer tokenises
          # '4.36.0' as '4.36', so the render names the token, not the full string
          [meas("m.toolchain.outer", "raw.version", toolchain["version"],
                CTX["toolchain"], renders=[toolchain["version"].rsplit(".", 1)[0]])])
    block("toolchain_pin", "r.toolchain_pin", {"verifier_version": pin["verifier_version"]},
          [meas("m.toolchain.verifier", "raw.verifier_version", pin["verifier_version"],
                CTX["toolchain"],
                renders=[pin["verifier_version"].rsplit(".", 1)[0]])])

    # --- hardware matrix
    block("hw.gfx1151", "r.roadmap", {"track_b": roadmap["track_b"]},
          [meas("m.hw.gfx1151_track", "raw.track_b", roadmap["track_b"], CTX["hw_gfx1151"])])

    # --- the 9-hour session figures (vendored report files)
    block("report.readme", "r.report_readme",
          {k2: rep_r[k2] for k2 in ("runtime_hours", "runtime_minutes", "turns",
                                    "tokens_millions", "compactions", "human_messages",
                                    "theorems", "cost_session", "cost_project")},
          [meas("m.report.runtime_hours", "raw.runtime_hours", rep_r["runtime_hours"],
                CTX["report"]),
           meas("m.report.runtime_minutes", "raw.runtime_minutes", rep_r["runtime_minutes"],
                CTX["report"]),
           meas("m.report.turns", "raw.turns", rep_r["turns"], CTX["report"],
                renders=[f"{rep_r['turns']:,}"]),
           meas("m.report.tokens_millions", "raw.tokens_millions", rep_r["tokens_millions"],
                CTX["report"], renders=[f"{rep_r['tokens_millions']:.2f}"]),
           meas("m.report.compactions", "raw.compactions", rep_r["compactions"], CTX["report"]),
           meas("m.report.human_messages", "raw.human_messages", rep_r["human_messages"],
                CTX["report"]),
           meas("m.report.theorems", "raw.theorems", rep_r["theorems"], CTX["report"]),
           meas("m.report.cost_session", "raw.cost_session", rep_r["cost_session"],
                CTX["report"]),
           meas("m.report.cost_project", "raw.cost_project", rep_r["cost_project"],
                CTX["report"], renders=[f"{rep_r['cost_project']:.2f}"])])
    ab = rep_p["abstract"]
    block("report.paper", "r.report_paper",
          {"runtime_s": rep_p["runtime_s"], "output_tokens": rep_p["output_tokens"],
           "model_params_billion": rep_p["model_params_billion"],
           "module_lines": ab["module_lines"]},
          [meas("m.report.runtime_s", "raw.runtime_s", rep_p["runtime_s"], CTX["report"],
                renders=[f"{rep_p['runtime_s']:,.3f}"]),
           meas("m.report.tokens", "raw.output_tokens", rep_p["output_tokens"], CTX["report"],
                renders=[f"{rep_p['output_tokens']:,}"]),
           meas("m.report.model_params_billion", "raw.model_params_billion",
                rep_p["model_params_billion"], CTX["report"]),
           meas("m.report.module_lines", "raw.module_lines", ab["module_lines"],
                CTX["report"], renders=[f"{ab['module_lines']:,}"])])

    return {"schema": "research-gate/measurements/1",
            "_doc": ["Raw fields are parsed from the receipted file at update time; "
                     "every value is recomputed over its block's raw by the "
                     "measurements layer. Context strings are asserted by the claims "
                     "layer (a claim's context must appear in each cited "
                     "measurement's context)."],
            "blocks": blocks}


# The three claim sentences whose figures are DERIVED, not typed (docs/50 row
# 89). A typed literal needs two edits when a count changes -- the source and
# the literal -- and the drift is silent until the README moves, because nothing
# compares the literal to the measurement the sentence cites: the registry can
# carry "266, in 26 Lean files" while m.theorems.count reads 267 and
# `update_gate.py --check` passes over it (proved on a control tree, 2026-12-10).
# Deriving the sentence from the same parsed values the measurements use makes
# the claim follow the source: one edit (the source) plus a regeneration, and a
# stale sentence fails `--check` by name instead of hiding until the README moves.
# Each entry carries "derive" (the id used by derived_claim_texts) instead of a
# typed "text"; build_claims fills the text and fails closed if a derived id is
# missing or a typed text sneaks back in.
CLAIMS = [
    {"id": "c.theorems",
     "derive": "theorems",
     "metrics": ["m.theorems.count", "m.theorems.files"],
     "context": CTX["theorems"], "where": ["readme"]},
    {"id": "c.audit",
     "derive": "audit",
     "metrics": ["m.audit.decls"],
     "context": CTX["audit"], "where": ["readme"]},
    {"id": "c.kernels",
     "derive": "kernels",
     "metrics": ["m.kernels.total_claims", "m.kernels.packages",
                 "m.kernels.real_claims", "m.kernels.template_claims"],
     "context": CTX["kernels"], "where": ["readme"]},
    {"id": "c.kernels.perpackage",
     "text": "These are claim counts, not fully-verified kernel counts",
     "metrics": None,  # filled at build time: one row per package, parsed from disk
     "context": CTX["kernels"], "where": ["readme"]},
    {"id": "c.certs",
     "text": "3 packages via lark check against the pinned verifier",
     "metrics": ["m.kernels.lark_packages"],
     "context": CTX["theorems"], "where": ["readme"]},
    {"id": "c.quickstart",
     "text": "Four commands, on any CPU-only Linux box",
     "metrics": ["m.quickstart.commands"],
     "context": CTX["quickstart"], "where": ["readme"]},
    {"id": "c.reader",
     "text": "11 tests (1 positive certificate, 10 named refusals), plus scalar vector lowering",
     "metrics": ["m.reader.tests", "m.reader.positive", "m.reader.refusals"],
     "context": CTX["reader"], "where": ["readme"]},
    {"id": "c.intake",
     "text": "intake.py (44 tests)",
     "metrics": ["m.intake.tests"],
     "context": CTX["intake"], "where": ["readme"]},
    {"id": "c.mutation",
     "text": "31 fixtures: positive controls, refusals, no-op guards",
     "metrics": ["m.mutation.fixtures"],
     "context": CTX["mutation"], "where": ["readme"]},
    {"id": "c.geometry",
     "text": "55 theorems, including the refutations below",
     "metrics": ["m.geometry.theorems"],
     "context": CTX["theorems"], "where": ["readme"]},
    {"id": "c.roadmap.items",
     "text": "8 K, 74 WP and 2 V items",
     "metrics": ["m.backlog.k_total", "m.backlog.wp_total", "m.backlog.v_total"],
     "context": CTX["backlog"], "where": ["readme"]},
    {"id": "c.roadmap.wp",
     "text": "48 DONE \u00b7 14 NEXT \u00b7 10 BLOCKED \u00b7 1 PARTIAL \u00b7 1 ADMITTED",
     "metrics": ["m.backlog.wp_done", "m.backlog.wp_next", "m.backlog.wp_blocked",
                 "m.backlog.wp_partial", "m.backlog.wp_admitted"],
     "context": CTX["backlog"], "where": ["readme"]},
    {"id": "c.roadmap.k",
     "text": "1 DONE \u00b7 1 NEXT \u00b7 6 BLOCKED (all on K-1)",
     "metrics": ["m.backlog.k_done", "m.backlog.k_next", "m.backlog.k_blocked"],
     "context": CTX["backlog"], "where": ["readme"]},
    {"id": "c.roadmap.v",
     "text": "(V-2) | 2 NEXT",
     "metrics": ["m.backlog.v_next"],
     "context": CTX["backlog"], "where": ["readme"]},
    {"id": "c.hw.gfx1201",
     "text": "gfx1201 (RDNA4, R9700) | current",
     "metrics": ["m.hw.gfx1201_theorems"],
     "context": CTX["hw_gfx1201"], "where": ["readme"]},
    {"id": "c.hw.gfx1151",
     "text": "gfx1151 (RDNA3.5, Strix Halo) | planned",
     "metrics": ["m.hw.gfx1151_track"],
     "context": CTX["hw_gfx1151"], "where": ["readme"]},
    {"id": "c.toolchain",
     "text": "this tree pins Lean 4.36.0; the verifier pins 4.19.0",
     "metrics": ["m.toolchain.outer", "m.toolchain.verifier"],
     "context": CTX["toolchain"], "where": ["readme"]},
    {"id": "c.report",
     "text": "Every figure below was verified against the report's published files before being quoted",
     "metrics": ["m.report.runtime_hours", "m.report.runtime_minutes", "m.report.turns",
                 "m.report.tokens_millions", "m.report.compactions",
                 "m.report.human_messages", "m.report.theorems", "m.report.cost_session",
                 "m.report.cost_project", "m.report.runtime_s", "m.report.tokens",
                 "m.report.model_params_billion", "m.report.module_lines"],
     "context": CTX["report"], "where": ["readme"]},
    {"id": "c.report.module",
     "text": f"1,975 lines {DASH} the same number the report records",
     "metrics": ["m.report.module_lines"],
     "context": CTX["report"], "where": ["readme"]},
]

# The per-package claim cites every package measurement; the list is built at
# update time because the package set is parsed from disk, not hard-coded.


def derived_claim_texts(th: dict, audit: dict, total: dict) -> dict:
    """The derived claim sentences (docs/50 row 89), as f-strings over the SAME
    parsed values the measurements bind. Byte-identical to the old typed literals
    while the counts are unchanged, so the committed registry does not move; the
    point is that it now MOVES with the source when a count changes."""
    return {
        "theorems": f"{th['count']}, in {th['files']} Lean files, core Lean only",
        "audit": f"{audit['decls']} declarations, audited set "
                 f"{{propext, Classical.choice, Quot.sound}}",
        "kernels": f"{total['total']} claims across {total['packages']} packages "
                   f"{DASH} {total['real']} real, {total['template']} in the template stub",
    }


def build_claims(manifests: dict, statuses: dict, derived: dict) -> dict:
    claims = []
    for c in CLAIMS:
        c = dict(c)
        if "derive" in c:
            if "text" in c:
                fail(f"claim {c['id']!r} carries both a typed text and a derived one; "
                     f"a derived claim must not keep a literal to drift behind")
            if c["derive"] not in derived:
                fail(f"claim {c['id']!r} derives from {c['derive']!r}, which "
                     f"derived_claim_texts did not produce")
            text = derived[c["derive"]]
            # "derive" is a build-time marker, not a registry field: pop it, and
            # rebuild so the registry keeps the historical key order (id, text,
            # metrics, context, where) -- --check byte-compares, so a reordered
            # or extra key is a false drift.
            c.pop("derive")
            c = {"id": c["id"], "text": text,
                 **{k: v for k, v in c.items() if k != "id"}}
        if c["id"] == "c.kernels.perpackage":
            # the per-package claim cites the per-package totals AND their status
            # partitions, so every measurement the inventory table prints is cited
            # (the references layer fails an uncited registry entry)
            c["metrics"] = ([f"m.kernels.{n}" for n in sorted(manifests)]
                            + [f"m.kernels.{n}.{s}" for n in sorted(manifests)
                               for s in sorted(statuses.get(n, {}))])
        claims.append(c)
    return {"schema": "research-gate/claims/1",
            "_doc": ["Each claim is a verbatim sentence of README.md (checked by the "
                     "claims layer after normalisation) bound to the measurements "
                     "behind it, in a context the measurements declare."],
            "claims": claims}


EXEMPT = [
    ("4.0", "the prose license on the badges, CC BY 4.0 (see NOTICE); a licence identifier, not a measured figure"),
    ("17", "part of the publisher name, 17 of 12 Research"),
    ("12", "part of the publisher name, 17 of 12 Research"),
    ("23399", "line 23399 of the deployed program (the stale-assume site) quoted in the bug narrative; a position in the deployment artifact, not a quantity of this library"),
    ("2097216", "the stale C=64 assume bound quoted in the bug narrative; an annotation of the deployed program, refuted in-tree by the SplitCombine theorems; the constant lives in the deployment artifact"),
    ("2097215", "2097152 + 64 - 1, the tight C=64 maximum, quoted in the bug narrative; a deployment-contract constant"),
    ("2097407", "the C=256 maximum chunk1 (2097152 + 256 - 1) from the refutation theorems, quoted in the bug narrative; derived from deployment-contract constants"),
    ("2097152", "the C=64 maximum n_keys from the deployment contract, quoted in the bug narrative"),
    ("2096962", "the lower edge of the violated n_keys range, quoted in the bug narrative"),
    ("64", "the C=64 base-kernel configuration constant, quoted throughout the bug narrative; a deployment-contract value, not a quantity of this library"),
    ("256", "the C=256 re-parameterized split-kernel configuration constant (queue item Q1), quoted in the bug narrative; a deployment-contract value, not a quantity of this library"),
    ("32", "the line pointer 'report-001 README.md:32' in the source column"),
    ("2026", "the year, in prose dates (2026-11-28, 2026-11-30, 28 November 2026)"),
    ("3.6", "the section pointer docs/02-TRUST.md \u00a73.6"),
    ("001", "the report label in 'Technical Report 001' / 'REPORT-001'"),
    ("28", "the day in '28 November 2026', the report's publication date, in prose"),
    ("29", "the line pointer 'report-001 README.md:29' in the source column"),
    ("30", "the line pointer 'report-001 README.md:30' in the source column"),
    ("33", "the line pointer 'report-001 README.md:33' in the source column"),
    ("34", "the line pointer 'report-001 README.md:34' in the source column"),
    ("35", "the line pointer 'report-001 README.md:35' in the source column"),
    ("9.3", "the section pointer 'paper \u00a79.3' in the source column"),
    ("9.5", "the section pointer 'paper \u00a79.5' in the source column"),
]


def build_renderings() -> dict:
    return {"schema": "research-gate/renderings/1",
            "_doc": ["Prose token coverage for the 'readme' rendering. Every numeric "
                     "token in README.md must be either (a) covered by a measurement "
                     "value or one of its declared renders, or (b) listed here with a "
                     "reason. Coverage is per printed token: one derived token covers "
                     "every occurrence in every meaning it carries (the claims layer "
                     "carries the sentence-level precision). Exemptions that no "
                     "longer match a token in the file are a failure of "
                     "gate/update_gate.py --check, so a stale exemption cannot hide a "
                     "new number."],
            "tables": [],
            "readme": [{"rendering": "readme",
                        "exempt": [{"tokens": [t], "reason": r} for t, r in EXEMPT]}]}


# --------------------------------------------------------------------------- the build

def build() -> dict[str, str]:
    """Parse every source and return {registry_filename: json_text}."""
    readme = read("README.md")
    theorems = parse_theorems(read("THEOREMS.md"))
    audit = parse_audit(read("WaveTheorem/Checks/AxiomAudit.lean"))
    backlog = parse_backlog(read("docs/03-BACKLOG.md"))
    selftest = parse_selftest(read("Selftest.lean"))
    intake = parse_intake(read("tests/test_intake.py"))
    roadmap = parse_roadmap(read("docs/13-ROADMAP.md"))
    toolchain = parse_toolchain(read("lean-toolchain"))
    pin = parse_toolchain_pin(read("third_party/lean-toolchain-pin.json"))
    manifests = parse_manifests()
    statuses = parse_manifest_statuses()
    inventory = parse_readme_inventory(readme, manifests)
    total = parse_readme_total(readme, inventory)
    quick = parse_readme_quickstart(readme)
    rep_r = parse_report_readme(read("third_party/report-001/README.md"))
    rep_p = parse_report_paper(read("third_party/report-001/paper/REPORT-001-v5.md"))

    # the two vendored report files must agree with each other (the outer README
    # quotes across both of them, so a disagreement between them is a finding)
    ab = rep_p["abstract"]
    if ab["turns"] != rep_r["turns"]:
        fail(f"report: paper abstract turns {ab['turns']} != README table {rep_r['turns']}")
    if ab["compactions"] != rep_r["compactions"] or rep_p["table_compactions"] != rep_r["compactions"]:
        fail("report: compaction counts disagree between the paper and its README")
    if ab["theorems"] != rep_r["theorems"]:
        fail(f"report: paper abstract theorems {ab['theorems']} != README table {rep_r['theorems']}")
    if (ab["runtime_hours"], ab["runtime_minutes"]) != (rep_r["runtime_hours"], rep_r["runtime_minutes"]):
        fail("report: runtime disagrees between the paper abstract and its README")
    if abs(rep_p["runtime_s"] - (rep_r["runtime_hours"] * 3600 + rep_r["runtime_minutes"] * 60)) > 60:
        fail("report: §9.3 runtime_s is inconsistent with the 9 h 15 m table entry")
    if round(rep_p["output_tokens"] / 1e6, 2) != rep_r["tokens_millions"]:
        fail(f"report: README says {rep_r['tokens_millions']} M tokens, §9.3 says "
             f"{rep_p['output_tokens']}")

    # the README's own table numbers must agree with the derived numbers. Every
    # one of these is a named line in README.md; if a source changes, this is the
    # place that says which side to update (the rendering layer fails the same
    # drift independently, as an unbound token).
    def readme_row(pattern: str, name: str) -> re.Match:
        return need(pattern, readme, "README.md", name)

    rt = readme_row(r"^\| Theorems in the trusted library \| (\d+), in (\d+) Lean files, "
                    r"core Lean only \|", "capabilities theorems row")
    if (int(rt.group(1)), int(rt.group(2))) != (theorems["count"], theorems["files"]):
        fail(f"README capabilities row says {rt.group(1)} theorems in {rt.group(2)} files; "
             f"THEOREMS.md has {theorems['count']} in {theorems['files']} -- update one side "
             f"deliberately, then re-run this script")
    sc = readme_row(r"^\| Split/combine geometry \| (\d+) theorems, including the "
                    r"refutations below \|", "capabilities split/combine row")
    if int(sc.group(1)) != theorems["split_combine"]:
        fail(f"README says {sc.group(1)} split/combine theorems; THEOREMS.md has "
             f"{theorems['split_combine']} -- update the README, then re-run this script")
    la = readme_row(r"^\| Certificates recheckable offline \| (\d+) packages via `lark "
                    r"check`", "capabilities lark row")
    if int(la.group(1)) != theorems["lark_packages"]:
        fail(f"README says {la.group(1)} lark-checked packages; THEOREMS.md has "
             f"{theorems['lark_packages']}")
    au = readme_row(r"^\| Axiom audit \| (\d+) declarations", "capabilities audit row")
    if int(au.group(1)) != audit["decls"]:
        fail(f"README says {au.group(1)} audited declarations; AxiomAudit.lean has "
             f"{audit['decls']}")
    rd = readme_row(r"^\| Loom IR Reader in the verifier patch \| (?<!\d)(\d+) tests "
                    r"\((\d+) positive certificate, (\d+) named refusals\), plus scalar "
                    r"vector lowering \|", "capabilities reader row")
    if tuple(int(rd.group(i)) for i in (1, 2, 3)) != tuple(backlog["reader"][x]
                                                           for x in ("tests", "positive", "refusals")):
        fail("README reader row disagrees with the WP-033 line in docs/03-BACKLOG.md")
    ki = readme_row(r"^\| Kernel intake \| (\d+) tests \|", "capabilities intake row")
    if int(ki.group(1)) != intake["tests"]:
        fail(f"README says {ki.group(1)} intake tests; tests/test_intake.py has "
             f"{intake['tests']}")
    ms = readme_row(r"^\| Mutation suite \| (\d+) fixtures: positive controls, refusals, "
                    r"no-op guards \|", "capabilities mutation row")
    if int(ms.group(1)) != selftest["fixtures"]:
        fail(f"README says {ms.group(1)} mutation fixtures; Selftest.lean has "
             f"{selftest['fixtures']}")
    pk = readme_row(r"^\| Kernel packages with claim manifests \| (\d+) \|",
                    "capabilities packages row")
    if int(pk.group(1)) != len(manifests):
        fail(f"README says {pk.group(1)} kernel packages; the kernels/ glob has "
             f"{len(manifests)}")

    sources = {
        "r.readme": "README.md",
        "r.theorems": "THEOREMS.md",
        "r.audit": "WaveTheorem/Checks/AxiomAudit.lean",
        "r.backlog": "docs/03-BACKLOG.md",
        "r.selftest": "Selftest.lean",
        "r.intake_tests": "tests/test_intake.py",
        "r.roadmap": "docs/13-ROADMAP.md",
        "r.toolchain": "lean-toolchain",
        "r.toolchain_pin": "third_party/lean-toolchain-pin.json",
        "r.report_readme": "third_party/report-001/README.md",
        "r.report_paper": "third_party/report-001/paper/REPORT-001-v5.md",
    }
    for name in manifests:
        sources[f"r.kernels.{name}"] = f"kernels/{name}/certificates/manifest.json"

    docs = {
        "receipts.json": build_receipts(sources),
        "measurements.json": build_measurements(
            theorems, audit, backlog, selftest, intake, roadmap, toolchain, pin,
            manifests, statuses, total, quick, rep_r, rep_p),
        "claims.json": build_claims(manifests, statuses,
                                    derived_claim_texts(theorems, audit, total)),
        "renderings.json": build_renderings(),
    }
    return {name: json.dumps(doc, indent=2, ensure_ascii=False) + "\n"
            for name, doc in docs.items()}


def check_token_coverage(docs: dict) -> bool:
    """With the tool's own extractor: every README token covered or exempted, no
    stale exemption. Returns True when the layer ran, False when research-gate
    was not importable and it could not -- the caller must then exit 3 (SKIP):
    a missing coverage layer is a loud skip, never a silent pass (docs/50 row
    8). The rendering layer re-checks coverage independently at
    `research-gate check` time."""
    try:
        # mirror the rendering layer's pipeline exactly, so a local pass here
        # predicts the gate: prose strip (code, links, URLs, comments) then
        # normalise, then tokenise; the allowed set is the declared renders
        # (tokenised) plus integer values
        from research_gate.layers.rendering import (
            _prose, numeric_tokens, normalise)
    except ImportError as exc:
        print(f"update_gate: SKIP: research-gate not importable ({exc}); "
              f"token-coverage cross-check DID NOT RUN. The gate section puts "
              f"the checkout on PYTHONPATH (PYTHONPATH=$RESEARCH_GATE_DIR); a "
              f"bare invocation without it cannot run this layer. Exit 3 "
              f"(skip): a skip is recorded as a skip, not as a pass.",
              file=sys.stderr)
        return False
    readme = read("README.md")
    tokens = set(numeric_tokens(normalise(_prose(readme))))
    exempt = {t for t, _ in EXEMPT}
    stale = exempt - tokens
    if stale:
        fail(f"stale exemptions (no longer in README.md): {sorted(stale)}")
    allowed = set()
    mdoc = json.loads(docs["measurements.json"])
    for blk in mdoc["blocks"]:
        for n in blk["numbers"]:
            v = n["value"]
            if isinstance(v, bool):
                continue
            if isinstance(v, int):
                allowed.add(str(v))
            for r in n.get("renders", []):
                allowed.update(numeric_tokens(r))
    unbound = tokens - exempt - allowed
    if unbound:
        fail(f"unbound README tokens (derive or exempt with a reason): {sorted(unbound)}")
    return True


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--check", action="store_true",
                    help="regenerate to a temp dir and byte-compare against the "
                         "committed registries; fail on any drift")
    args = ap.parse_args()

    docs = build()
    coverage_ran = check_token_coverage(docs)

    if args.check:
        bad = []
        for name, text in sorted(docs.items()):
            committed = GATE_DIR / name
            if not committed.exists():
                bad.append(f"{name}: not committed")
                continue
            cur = committed.read_text(encoding="utf-8")
            if cur != text:
                bad.append(f"{name}: committed registry differs from a fresh "
                           f"derivation from the sources (re-run "
                           f"`python3 gate/update_gate.py` after updating a source)")
        if bad:
            for line in bad:
                print(f"update_gate: DRIFT: {line}", file=sys.stderr)
            raise SystemExit(1)
        print(f"update_gate: registries are current with the sources "
              f"({len(docs)} files verified)")
        if not coverage_ran:
            # The drift check above stands on its own, but this invocation did
            # not verify the token-coverage layer: exit 3 (SKIP) so the receipt
            # records a skip, not a pass (docs/50 row 8).
            print("update_gate: SKIP: token-coverage layer did not run; "
                  "exit 3 (skip), not a pass", file=sys.stderr)
            raise SystemExit(3)
        return

    for name, text in sorted(docs.items()):
        (GATE_DIR / name).write_text(text, encoding="utf-8")
        print(f"wrote gate/{name}")
    print("update_gate: done. Run `research-gate check .` from the repository root.")
    if not coverage_ran:
        print("update_gate: SKIP: token-coverage layer did not run; "
              "exit 3 (skip), not a pass", file=sys.stderr)
        raise SystemExit(3)


if __name__ == "__main__":
    main()
