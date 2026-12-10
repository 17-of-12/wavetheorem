#!/usr/bin/env python3
"""doc-staleness-check core — invoked by scripts/doc-staleness-check.sh.

Reads DS_ROOT (repo root), DS_ALLOW (allowlist path), DS_HOME (home dir for ~ and
for locating the rocjitsu source tree) from the environment. Prints loud
PASS/SKIP/FAIL per class and exits 0 (pass) / 1 (fail) / 2 (parse error).

Classes:
  [path]          backticked path claims must exist in a known tree or be allowlisted
  [hash]          deployed-program hashes must appear in docs/34-DEPLOYMENT-LEDGER.md
  [not-installed] "not installed / is not available / absent on" lines re-checked via
                  command -v; remote-host claims skip loudly (no network)
  [pin]           Lean/SDK version assertions checked against the pin files; absent
                  pin files skip loudly, contradictions fail

No network. No `find /`. Every external command is bounded with timeout.
"""
import os, re, glob, subprocess, sys

ROOT   = os.environ["DS_ROOT"]
ALLOW  = os.environ.get("DS_ALLOW", os.path.join(ROOT, "scripts", "doc-staleness-allow.txt"))
HOME_  = os.environ.get("DS_HOME", os.path.expanduser("~"))
INKLING = os.path.normpath(os.path.join(ROOT, "..", "inkling"))
LARK    = os.path.join(ROOT, "tmp", "lark")
ROCSRC  = os.path.normpath(os.path.join(HOME_, "rocjitsu-[emulator-host]",
                                        "src", "rocm-systems", "emulation", "rocjitsu"))

TREES = [("this repo", ROOT),
         ("inkling tree", INKLING),
         ("verifier tree (tmp/lark)", LARK),
         ("rocjitsu source ([emulator-host])", ROCSRC)]
PRUNE = {ROOT: [".git", ".lake", "out", "dist", "__pycache__", ".pytest_cache"],
         INKLING: [".git", "node_modules", "__pycache__"],
         LARK: [".git", ".lake", ".pytest_cache"],
         ROCSRC: [".git", "node_modules"]}

fails = []
def fail(cls, loc, msg):
    fails.append(f"STALENESS FAIL [{cls}] {loc}: {msg}")

def tree_files(root, prune_names):
    if not os.path.isdir(root):
        return None
    expr = []
    for n in prune_names:
        expr += ["-name", n, "-prune", "-o"]
    expr += ["-type", "f", "-print"]
    try:
        out = subprocess.run(["timeout", "60", "find", root] + expr,
                             capture_output=True, text=True, timeout=70)
        return [l for l in out.stdout.splitlines() if l]
    except Exception:
        return None

tfiles = {}
for _name, t in TREES:
    tfiles[t] = tree_files(t, PRUNE.get(t, []))
    if tfiles[t] is None:
        print(f"doc-staleness SKIP: tree absent, its unresolvable claims skip: {t}")
names_idx = {t: ({os.path.basename(f) for f in v} if v else set()) for t, v in tfiles.items() if v is not None}
paths_idx = {t: (set(v) if v else set()) for t, v in tfiles.items() if v is not None}
absent_trees = [name for name, t in TREES if tfiles[t] is None]

# ---------------------------------------------------------------- corpus ----------
SELF_SH     = os.path.join("scripts", "doc-staleness-check.sh")
SELF_PY     = os.path.join("scripts", "doc-staleness-check.py")
ALLOW_REL   = os.path.join("scripts", "doc-staleness-allow.txt")
corpus = [os.path.join(ROOT, "AGENTS.md"), os.path.join(ROOT, "README.md")]
corpus += sorted(glob.glob(os.path.join(ROOT, "docs", "*.md")))
corpus += sorted(glob.glob(os.path.join(ROOT, "bin", "*")))
corpus += sorted(glob.glob(os.path.join(ROOT, "scripts", "*")))
corpus = [f for f in corpus if os.path.isfile(f)
          and os.path.relpath(f, ROOT) not in (SELF_SH, SELF_PY, ALLOW_REL)]

# ---------------------------------------------------------------- allowlist -------
allow = {}
if os.path.isfile(ALLOW):
    for i, line in enumerate(open(ALLOW, encoding="utf-8"), 1):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        if "#" not in line:
            print(f"doc-staleness FAIL [parse] {ALLOW_REL}:{i}: entry without a '# reason'")
            sys.exit(2)
        p, reason = line.split("#", 1)
        p = p.strip()
        if not p or not reason.strip():
            print(f"doc-staleness FAIL [parse] {ALLOW_REL}:{i}: empty path or reason")
            sys.exit(2)
        # A scrubbed placeholder is a literal directory name in the published export:
        # `[agent-config]/models.json` becomes `~/[agent-config]/models.json`, and the brackets
        # are not a glob. Everything else about the rule stands: no `*`, no `?`, no bare
        # bracket pattern outside a placeholder, no directory.
        _placeholders = re.findall(r"\[[a-z0-9-]+\]", p)
        _p_stripped = p
        for _ph in _placeholders:
            _p_stripped = _p_stripped.replace(_ph, "")
        if any(c in _p_stripped for c in "*?[]") or p.endswith("/"):
            print(f"doc-staleness FAIL [parse] {ALLOW_REL}:{i}: "
                  f"exemptions must be a single path, not a glob or directory: {p}")
            sys.exit(2)
        allow[p] = reason.strip()

# ---------------------------------------------------------------- class 1 --------
EXTS = r"(?:py|sh|lean|md|loom|json|c|h)"
SPAN_RE   = re.compile(r"`([^`\s]+)`")
PATH_TAIL = re.compile(
    r"^(?P<p>(?:[A-Za-z0-9._~-]+/)*[A-Za-z0-9._-]+\." + EXTS + r")"
    r"(?::(?P<lines>\d+(?:[–-]\d+)?))?(?P<sym>::[A-Za-z_][A-Za-z0-9_]*)?$")
PREFIX_RE  = re.compile(r"^(?P<t>[a-z][a-z0-9-]*):(?P<rest>.+)$")
# "<>", "$", "*", "..." are unfilled templates; "[user-home]" / "[project-home]" are the
# redaction placeholders the published tree uses (scripts/check-redacted.sh). Both are
# claims about *something*, so neither is a path this tree is expected to contain -- and an
# unescaped [user-home] in a regex is a character class, which is how this crashed the
# published gate with "bad character range u-h".
PLACEHOLD  = re.compile(r"[<>$*…]|(\.\.\.)|\[[a-z][a-z0-9-]*\]")
PROTOCOL   = re.compile(r"^(?:https?|mailto|ssh|git|sha256|sha)[:,@]")
REMOTE_ABS = re.compile(r"^/(?:opt/loom|opt/llama|home/[user]/deploy|home/[user]/loom)")

p1 = dict(claims=0, ok=0, exempt=0, miss=0, remote=0, external=0, absent=0, placeholder=0)
ext_names = set()

def resolve(p, docdir):
    m = PREFIX_RE.match(p)
    if m:
        t, rest = m.group("t"), m.group("rest")
        if t == "inkling":
            if tfiles[INKLING] is None:
                return "absent-tree"
            return "ok" if os.path.exists(os.path.join(INKLING, rest)) else "miss"
        if t == "[gpu-host]":
            return "remote"
        return "external"
    if p.startswith("~"):
        if os.path.exists(os.path.join(HOME_, p[2:])):
            return "ok"
        return "miss"
    if p.startswith("/"):
        if os.path.exists(p):
            return "ok"
        if REMOTE_ABS.match(p):
            return "remote"   # documented [gpu-host]-only prefixes (AGENTS.md section 2)
        return "miss"
    cands = [os.path.join(ROOT, p)]
    if docdir:
        cands.append(os.path.join(docdir, p))
    if p.startswith("inkling/"):
        cands.append(os.path.join(INKLING, p[len("inkling/"):]))
    cands += [os.path.join(t, p) for t in (INKLING, LARK, ROCSRC)]
    for c in cands:
        if os.path.exists(c):
            return "ok"
    base = os.path.basename(p)
    for t in (ROOT, INKLING, LARK, ROCSRC):
        if tfiles[t] is None:
            continue
        if "/" in p:
            if any(f.endswith("/" + p) for f in paths_idx[t]):
                return "ok"
        elif base in names_idx[t]:
            return "ok"
    if absent_trees:
        return "absent-tree"
    return "miss"

for f in corpus:
    rel = os.path.relpath(f, ROOT)
    docdir = os.path.dirname(f)
    for i, line in enumerate(open(f, encoding="utf-8", errors="replace"), 1):
        for m in SPAN_RE.finditer(line):
            tok = m.group(1)
            if PROTOCOL.match(tok):
                continue
            p = None
            m2 = PATH_TAIL.match(tok)
            if m2 and m2.group("p"):
                p = m2.group("p")
            else:
                m3 = PREFIX_RE.match(tok)
                if m3 and m3.group("rest"):
                    m4 = PATH_TAIL.match(m3.group("rest"))
                    if m4 and m4.group("p"):
                        p = m3.group("t") + ":" + m4.group("p")
            if not p:
                continue
            base = os.path.basename(p)
            if (PLACEHOLD.search(p) or p.startswith("-") or "=" in p
                    or len(base) <= 2 or base.startswith(".")):
                p1["placeholder"] += 1
                continue
            p1["claims"] += 1
            if p in allow:
                p1["exempt"] += 1
                continue
            res = resolve(p, docdir)
            if res == "ok":
                p1["ok"] += 1
            elif res == "remote":
                p1["remote"] += 1
            elif res == "external":
                p1["external"] += 1
                ext_names.add(p.split(":", 1)[0])
            elif res == "absent-tree":
                p1["absent"] += 1
            else:
                p1["miss"] += 1
                present = ", ".join(n for n, t in TREES if tfiles[t] is not None)
                fail("path", f"{rel}:{i}",
                     f"`{p}` not found in: {present}"
                     + (f" (absent trees skipped: {', '.join(absent_trees)})" if absent_trees else "")
                     + " — fix the doc or add a narrow exemption in scripts/doc-staleness-allow.txt")

# ---------------------------------------------------------------- class 2 --------
HEX_RE = re.compile(r"\b[0-9a-f]{12,}\b")
NAME_BEFORE = re.compile(r"deployed program|deployed prepare|rollback #|live program"
                         r"|/opt/loom/|`llm\.loom`|`prepare\.loom`", re.I)
ledger_rel = os.path.join("docs", "34-DEPLOYMENT-LEDGER.md")
ledger = None
if os.path.isfile(os.path.join(ROOT, ledger_rel)):
    ledger = open(os.path.join(ROOT, ledger_rel), encoding="utf-8").read()
p2 = dict(claims=0, ok=0, bad=0)
if ledger is None:
    fail("parse", ledger_rel,
         "missing — the [hash] class cannot verify deployed-program claims")
else:
    for f in corpus:
        rel = os.path.relpath(f, ROOT)
        for i, line in enumerate(open(f, encoding="utf-8", errors="replace"), 1):
            for m in HEX_RE.finditer(line):
                h = m.group(0)
                if NAME_BEFORE.search(line[max(0, m.start() - 80):m.start()]):
                    p2["claims"] += 1
                    if h[:12] in ledger:
                        p2["ok"] += 1
                    else:
                        p2["bad"] += 1
                        fail("hash", f"{rel}:{i}",
                             f"`{h}` is named as a deployed program but does not appear in "
                             f"{ledger_rel} — add the ledger row or correct the doc")

# ---------------------------------------------------------------- class 3 --------
NINST   = re.compile(r"not installed|is not available|absent on", re.I)
CMD_TOK = re.compile(r"`([A-Za-z][A-Za-z0-9_+.-]*)`")
# Built from escaped literals on purpose. A hostname inside a regex is code, and the published
# tree rewrites hostnames to bracketed placeholders ("[gpu-host]"), which a regex reads as a
# character class -- that crashed the published gate with "bad character range u-h". Escaping makes
# the scrubbed form ("on [gpu-host]") a literal that matches literally, which is what it is.
REMOTE_HOSTS = ("[gpu-host]", "[emulator-host]")
REMOTE = re.compile(
    "|".join(["on " + re.escape(h) for h in REMOTE_HOSTS] + [r"192\.168\.4\."]), re.I)
p3 = dict(lines=0, verified=0, bad=0, skip_remote=0, skip_nocmd=0)
for f in corpus:
    rel = os.path.relpath(f, ROOT)
    in_fence = False
    for i, line in enumerate(open(f, encoding="utf-8", errors="replace"), 1):
        if line.lstrip().startswith("```"):
            in_fence = not in_fence
            continue
        if in_fence or not NINST.search(line):
            continue
        p3["lines"] += 1
        if REMOTE.search(line):
            p3["skip_remote"] += 1
            print(f"doc-staleness SKIP [not-installed] {rel}:{i}: remote-host claim, "
                  f"not verified from the CPU gate (no network)")
            continue
        cmds = [t for t in CMD_TOK.findall(line) if "/" not in t]
        if not cmds:
            p3["skip_nocmd"] += 1
            print(f"doc-staleness SKIP [not-installed] {rel}:{i}: no command named on the line")
            continue
        for c in cmds:
            r = subprocess.run(["timeout", "5", "bash", "-c", 'command -v "$1"', "sh", c],
                               capture_output=True, text=True)
            if r.returncode == 0:
                p3["bad"] += 1
                fail("not-installed", f"{rel}:{i}",
                     f"doc says `{c}` is not installed, but it is on PATH: {r.stdout.strip()}")
            else:
                p3["verified"] += 1

# ---------------------------------------------------------------- class 4 --------
def pin_version(path, pat):
    if not os.path.isfile(path):
        return None
    try:
        s = open(path, encoding="utf-8").read()
    except OSError:
        return None
    m = re.search(pat, s)
    return m.groups() if m else None

OUTER_PIN    = pin_version(os.path.join(ROOT, "lean-toolchain"), r"4\.(\d+)(?:\.(\d+))?")
VERIFIER_PIN = pin_version(os.path.join(LARK, "lean", "lean-toolchain"), r"4\.(\d+)(?:\.(\d+))?")
SDK_PIN      = pin_version(os.path.join(ROOT, "reference", "hrx-system"), r"(\d+)\.(\d+)(?:\.(\d+))?")

VER_CTX   = re.compile(r"verifier|tmp/lark|harsh-nod|upstream|\bLark\b", re.I)
OUT_CTX   = re.compile(r"our repo|outer repo|this repo|\bours\b|our Lean stack|on this box"
                       r"|pinned in `?lean-toolchain", re.I)
LEAN_VER  = re.compile(r"4\.(\d+)(?:\.(\d+))?")
LEAN_WORD = re.compile(r"Lean|lean|toolchain|elan", re.I)
SDK_CTX   = re.compile(r"hrx_loom|hrx-system|\bSDK\b|loom-compile", re.I)
SDK_VER   = re.compile(r"(?<![A-Za-z0-9_.-])0\.(\d+)(?:\.(\d+))?")
NEG       = re.compile(r"\bnot\b|\bwas\b|stale|older|earlier|previously|no longer|used to"
                       r"|superseded|claimed|corrected|validated|re-count|separate"
                       r"|\bor `?0\.\d", re.I)

def mm_eq(claim, pin):
    return claim[0] == pin[0] and (claim[1] or "0") == (pin[1] or "0")

def fmt(ver):
    a, b = ver
    return f"4.{a}.{b}" if b and b != "0" else f"4.{a}"

p4 = dict(claims=0, ok=0, bad=0, skip_sdk_absent=0, skip_lean_absent=0)
for f in corpus:
    rel = os.path.relpath(f, ROOT)
    in_fence = False
    for i, line in enumerate(open(f, encoding="utf-8", errors="replace"), 1):
        if line.lstrip().startswith("```"):
            in_fence = not in_fence
            continue
        if in_fence:
            continue
        is_table = line.lstrip().startswith("|")
        clauses = [line] if is_table else re.split(r"[;,]", line)
        for cl in clauses:
            # Lean toolchain claims
            lv = LEAN_VER.findall(cl)
            if lv and LEAN_WORD.search(cl):
                if VER_CTX.search(cl):
                    target, pin, which = "verifier tree", VERIFIER_PIN, "tmp/lark/lean/lean-toolchain"
                elif OUT_CTX.search(cl):
                    target, pin, which = "outer repo", OUTER_PIN, "lean-toolchain"
                elif "lean-toolchain" in cl:
                    if is_table and VER_CTX.search(line) and not OUT_CTX.search(line):
                        target, pin, which = "verifier tree", VERIFIER_PIN, "tmp/lark/lean/lean-toolchain"
                    else:
                        target, pin, which = "outer repo", OUTER_PIN, "lean-toolchain"
                else:
                    continue
                if pin is None:
                    p4["claims"] += 1
                    p4["skip_lean_absent"] += 1
                    print(f"doc-staleness SKIP [pin] {rel}:{i}: {which} absent, "
                          f"Lean-version claim skipped")
                    continue
                p4["claims"] += 1
                if any(mm_eq(c, pin) for c in lv):
                    p4["ok"] += 1
                else:
                    p4["bad"] += 1
                    fail("pin", f"{rel}:{i}",
                         f"doc claims {target} Lean {fmt(lv[0])} (found {lv}), "
                         f"pin file {which} says 4.{pin[0]}.{pin[1] or '0'}")
            # hrx_loom SDK claims
            sv = SDK_VER.findall(cl)
            if sv and SDK_CTX.search(cl) and not NEG.search(cl):
                if SDK_PIN is None:
                    p4["claims"] += 1
                    p4["skip_sdk_absent"] += 1
                    print(f"doc-staleness SKIP [pin] {rel}:{i}: reference/hrx-system absent, "
                          f"SDK-version claim skipped")
                    continue
                p4["claims"] += 1
                if mm_eq(sv[0], SDK_PIN[:2]):
                    p4["ok"] += 1
                else:
                    p4["bad"] += 1
                    fail("pin", f"{rel}:{i}",
                         f"doc claims SDK 0.{sv[0][0]}.{sv[0][1] or '0'}, "
                         f"pin file reference/hrx-system says {SDK_PIN[0]}.{SDK_PIN[1]}")

# ---------------------------------------------------------------- summary --------
print()
print("doc-staleness: " + ("FAIL" if fails else "PASS"))
print(f"  [path]          claims={p1['claims']}  ok={p1['ok']}  exempt={p1['exempt']}  "
      f"fail={p1['miss']}  skip: remote={p1['remote']} external={p1['external']} "
      f"tree-absent={p1['absent']} placeholder={p1['placeholder']}")
if ext_names:
    print(f"                external refs skipped: {', '.join(sorted(ext_names))}")
print(f"  [hash]          claims={p2['claims']}  ok={p2['ok']}  fail={p2['bad']}")
print(f"  [not-installed] lines={p3['lines']}  verified-holds={p3['verified']}  fail={p3['bad']}  "
      f"skip: remote={p3['skip_remote']} no-command={p3['skip_nocmd']}")
print(f"  [pin]           claims={p4['claims']}  ok={p4['ok']}  fail={p4['bad']}  "
      f"skip: pin-file-absent={p4['skip_sdk_absent'] + p4['skip_lean_absent']}")
print(f"  exemptions:     {len(allow)} entries in {os.path.relpath(ALLOW, ROOT)} "
      f"({p1['exempt']} applied)")
for x in fails:
    print(x, file=sys.stderr)
sys.exit(1 if fails else 0)
