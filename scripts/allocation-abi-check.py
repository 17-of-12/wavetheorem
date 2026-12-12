#!/usr/bin/env python3
"""allocation-abi-check.py -- the gate driver for the allocation/launch-ABI check.

The static check that would have refused the C1 arm before it wedged the iGPU
(AGENTS.md trap 52, docs/50 rows 109/111): the variant inserted %slab into one
kernel.def's launch(...) list at the definition only, while all 200 launch sites
kept the base order, so every argument shifted one position, the kernel
dereferenced the wrong roots, and the first real completion raised
DATA_LOSS(15) -> amdgpu coredump -> GPU reset. The checker
(loom-optimized:tools/c2/apu-swastage-20261211/allocation-check.py) proves, per
program: every buffer root a view reads is declared and sized where it comes
from (trap-52's UNDECLARED_BUFFER), every kernel.launch call binds the kernel's
launch(...) list positionally (ABI_DRIFT / ARITY_MISMATCH -- the C1 shape), and
a paired storage.loom covers the command's roots.

This driver wires it into scripts/cpu-only-check.sh as the alloc-abi section:

  * the checker's own selftest runs first (anti-vacuous half): it carries the
    synthetic ABI-drift control -- insert one extra argument into one kernel's
    launch(...) list at the definition only, require FAIL with ABI_DRIFT while
    the unmodified text PASSes -- on the built-in base program, and on the
    deployed pin's own text when the pin is present. The gate never depends on
    the historic wedging artefact, which is in no tree.
  * the checker then runs over the deployed program pin (the LEDGER-LIVE line
    of docs/34) via a local copy in this tree, and over every registered arena
    pair's programme (scripts/arena-pairs.json), verifying each registry sha
    first (drift is a named FAIL, never a silent skip).

Exit codes (the gate contract in cpu-only-check.sh's header): 0 PASS, 1 FAIL
(a finding or registry drift, named), 3 SKIP with a marker line when nothing in
this tree can be checked -- a published export ships the registry but no
programmes, and the checker lives in the loom-optimized tree.

  python3 scripts/allocation-abi-check.py            # gate mode
  python3 scripts/allocation-abi-check.py --selftest # self-contained controls
"""
from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

PIN_RE = re.compile(r"LEDGER-LIVE\s+program=([0-9a-f]{64})")

# A programme that passes the checker and carries a same-name binding at an
# interior launch-list position, so the synthetic drift control can run on it
# without any artefact outside this tree. Modeled on allocation-check.py's own
# built-in base (kernel parameter + 3-parameter launch ABI, %src bound by name
# at index 1).
MINI = """\
kernel.def export("k_demo") @k_demo(%tokens: index) {
  %c1 = index.constant 1 : index
  kernel.launch.config workgroups(%tokens) workgroup_size(%c1) : index
} launch(%tokens_arg: index, %src: buffer, %dst: buffer) {
  %zero = index.constant 0 : offset
  %v1 = buffer.view %src[%zero] : buffer -> view<1024xi8>
  %v2 = buffer.view %dst[%zero] : buffer -> view<1024xi8>
  kernel.return
}

command.def public target(@device) @cmd_demo() launch(%arena: buffer) {
  %tokens = index.constant 1 : index
  %c1 = index.constant 1 : index
  %src_sz = index.constant 1024 : offset
  %src = buffer.alloca<global> align(16) %src_sz : buffer
  %dst_sz = index.constant 1024 : offset
  %dst = buffer.alloca<global> align(16) %dst_sz : buffer
  %r = kernel.launch @k_demo[%tokens](%tokens, %src, %dst) : (index, buffer, buffer)
  kernel.return
}
"""
# The trap-52 shape: a referenced root whose declaration is dropped.
MINI_BROKEN = MINI.replace("  %src = buffer.alloca<global> align(16) %src_sz : buffer\n", "")

DEFAULT_CHECKER = Path("loom-optimized/tools/c2/apu-swastage-20261211/allocation-check.py")
DEFAULT_CANDIDATES = [
    Path("../inkling/tmp/reproduce/live/llm.loom"),
    Path("../inkling/work/kvint8v2/stock-deployed.loom"),
]


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def family_roots(root: Path) -> list[Path]:
    """The project family a relative location resolves against: this repo's
    parent first, then the canonical [project-home]/projects. A git worktree's
    siblings are not the family's siblings, so a worktree resolves its
    ../inkling and ../loom-optimized references against the canonical tree."""
    out: list[Path] = []
    for fam in (root.parent, Path("[project-home]/projects")):
        if fam not in out:
            out.append(fam)
    return out


def resolve_family(root: Path, rel: Path) -> list[Path]:
    """Candidate absolute paths for a tree-relative location, in order: this
    repo root first, then each family root with the leading ..s stripped."""
    if rel.is_absolute():
        return [rel]
    out = [root / rel]
    parts = rel.parts
    k = 0
    while k < len(parts) and parts[k] == "..":
        k += 1
    if parts[k:]:
        inner = Path(*parts[k:])
        for fam in family_roots(root):
            p = fam / inner
            if p not in out:
                out.append(p)
    return out


def resolve_checker(root: Path) -> Path | None:
    env = os.environ.get("ALLOC_ABI_CHECKER")
    if env:
        p = Path(env)
        return p if p.is_file() else None
    for fam in family_roots(root):
        p = fam / DEFAULT_CHECKER
        if p.is_file():
            return p
    return None


def first_existing(cands: list[Path]) -> Path | None:
    return next((p for p in cands if p.is_file()), None)


def run(cmd: list[str], timeout: int = 600) -> tuple[int, str]:
    """Run a checker invocation; stream its output; return (rc, full_output)."""
    try:
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        print(f"ERROR: {' '.join(cmd)} exceeded {timeout}s")
        return 124, ""
    out = proc.stdout + (("\n[stderr]\n" + proc.stderr) if proc.stderr else "")
    print(out, end="" if out.endswith("\n") else "\n")
    return proc.returncode, out


def read_pin(ledger_path: Path) -> str | None:
    if not ledger_path.is_file():
        return None
    m = PIN_RE.search(ledger_path.read_text(errors="replace"))
    return m.group(1) if m else None


def find_pin_copy(root: Path, pin: str, candidates: list[Path]) -> Path | None:
    """First local copy whose sha256 is the pin; stale copies are named, not used."""
    for cand in candidates:
        for p in resolve_family(root, cand):
            if not p.is_file():
                continue
            got = sha256_file(p)
            if got == pin:
                return p
            print(f"  candidate {p}: stale (sha256 {got[:16]}..., pin {pin[:16]}...) -- not used")
            break  # one verdict per candidate, at its first existing location
    return None


def gate(checker: Path, root: Path, ledger_path: Path, pairs_path: Path,
         candidates: list[Path]) -> int:
    pin = read_pin(ledger_path)
    if pin is None:
        print(f"FAIL [alloc-abi]: no LEDGER-LIVE program pin in {ledger_path} -- "
              f"the tree's own deployment record is damaged; nothing may read as a pass")
        return 1

    pinfile = find_pin_copy(root, pin, candidates)

    # 1) the pin's own check first, so a broken pin is named for its finding
    #    (a drift control run on a broken text would refuse the unclean base and
    #    blur the report).
    checked = 0
    if pinfile:
        rc, _ = run([sys.executable, str(checker), str(pinfile)])
        if rc != 0:
            print(f"FAIL [alloc-abi]: deployed pin {pin[:16]}... ({pinfile}) FAILED the "
                  f"allocation/launch-ABI check")
            return 1
        checked += 1
        print(f"OK       deployed pin {pin[:16]}... ({pinfile})")
    else:
        print(f"SKIP     deployed pin {pin[:16]}...: no local copy in this tree")

    # 2) anti-vacuous half: the checker's built-in controls, including the
    # synthetic ABI-drift control -- on the pin's own text when the pin is present
    # (and now confirmed clean, so the control's PASS base is genuine), on the
    # built-in base programme otherwise. The gate never depends on the historic
    # wedging artefact, which is in no tree.
    rc, _ = run([sys.executable, str(checker), "--selftest"] + ([str(pinfile)] if pinfile else []))
    if rc != 0:
        print(f"FAIL [alloc-abi]: allocation-check selftest rc={rc}")
        return 1

    if pairs_path.is_file():
        data = json.loads(pairs_path.read_text(errors="replace"))
        for entry in data.get("pairs", []):
            name = str(entry.get("name", "?"))
            prog_rel = entry.get("program")
            prog = first_existing(resolve_family(root, Path(prog_rel))) if prog_rel else None
            if prog is None:
                print(f"SKIP     {name:<24} programme not in this tree: "
                      f"{os.path.basename(prog_rel or '?')}")
                continue
            want = entry.get("program_sha256")
            got = sha256_file(prog)
            if want and got != want:
                print(f"FAIL [alloc-abi]: registry drift for pair {name}: {prog} has "
                      f"sha256 {got[:16]}..., the registry says {want[:16]}...")
                return 1
            args = [sys.executable, str(checker), str(prog)]
            stor_rel = entry.get("storage")
            if stor_rel:
                s = first_existing(resolve_family(root, Path(stor_rel)))
                if s is not None:
                    if s.suffix == ".loom":
                        args += ["--storage", str(s)]
                    else:
                        print(f"       {name:<24} storage {s.name} is not a .loom -- "
                              f"storage check skipped, programme only")
            rc, _ = run(args)
            if rc != 0:
                print(f"FAIL [alloc-abi]: pair {name} ({prog}) FAILED the "
                      f"allocation/launch-ABI check")
                return 1
            checked += 1
            print(f"OK       {name:<24} {prog.name}")
    else:
        print(f"SKIP     arena-pairs registry not in this tree: {pairs_path}")

    if checked == 0:
        print("SKIP [alloc-abi]: no programme in this tree carries the deployed pin or any "
              "registered arena pair -- nothing checked here (published-export shape)")
        return 3
    print(f"PASS: {checked} programme(s) checked (allocation declarations + launch-ABI)")
    return 0


def selftest() -> int:
    """Self-contained negative controls: a temp tree, the real checker, and every
    failure mode the gate must propagate (rc 1 with a name) or skip (rc 3 with a
    marker). No artefact outside this tree is read; the checker itself is the
    one external dependency and its absence is an honest SKIP."""
    root = Path(__file__).resolve().parent.parent
    checker = resolve_checker(root)
    if checker is None:
        print("SKIP [alloc-abi-selftest]: allocation-check.py not at "
              f"{root.parent / DEFAULT_CHECKER} (set ALLOC_ABI_CHECKER to override) -- "
              "the checker's tree is not here, the driver cannot be exercised")
        return 3
    t = Path(tempfile.mkdtemp(prefix="alloc-abi-selftest-"))
    ok = True

    def step(label: str, rc: int, want: int) -> None:
        nonlocal ok
        good = rc == want
        ok = ok and good
        print(f"[{'ok' if good else 'BAD'}] {label}: rc={rc} (want {want})")

    # 1) the checker's own selftest (built-in controls incl. the built-in drift control)
    rc, _ = run([sys.executable, str(checker), "--selftest"])
    step("checker --selftest (built-in controls)", rc, 0)

    # 2) the mini programme passes, and the drift control runs on its own text
    mini = t / "mini.loom"
    mini.write_text(MINI)
    rc, _ = run([sys.executable, str(checker), str(mini)])
    step("checker <mini> PASS", rc, 0)
    rc, _ = run([sys.executable, str(checker), "--selftest", str(mini)])
    step("checker --selftest <mini> (drift control on the mini text)", rc, 0)

    sha = sha256_file(mini)
    ledger = t / "ledger.md"
    ledger.write_text(f"<!-- LEDGER-LIVE program={sha} prepare={'0' * 64} -->\n")
    pairs_ok = t / "pairs-ok.json"
    pairs_ok.write_text(json.dumps({"pairs": [{
        "name": "selftest-pair", "program": "mini.loom",
        "program_sha256": sha, "storage": None}]}))

    # 3) happy path: pin + pair both check
    step("gate happy path (pin + pair)",
         gate(checker, t, ledger, pairs_ok, [mini]), 0)

    # 4) registry sha drift is a named FAIL
    pairs_bad = t / "pairs-bad.json"
    pairs_bad.write_text(json.dumps({"pairs": [{
        "name": "selftest-pair", "program": "mini.loom",
        "program_sha256": "0" * 64, "storage": None}]}))
    step("gate registry sha drift -> named FAIL",
         gate(checker, t, ledger, pairs_bad, [mini]), 1)

    # 5) the pin programme failing the checker (trap-52 shape: dropped alloca)
    #    is a named FAIL, never a pass
    broken = t / "broken.loom"
    broken.write_text(MINI_BROKEN)
    ledger_b = t / "ledger-broken.md"
    ledger_b.write_text(f"<!-- LEDGER-LIVE program={sha256_file(broken)} "
                        f"prepare={'0' * 64} -->\n")
    step("gate pin with dropped alloca (trap 52) -> named FAIL",
         gate(checker, t, ledger_b, pairs_ok, [broken]), 1)

    # 6) nothing checkable in the tree (published-export shape) -> SKIP with a marker
    ledger_gone = t / "ledger-gone.md"
    ledger_gone.write_text(f"<!-- LEDGER-LIVE program={'1' * 64} prepare={'0' * 64} -->\n")
    pairs_gone = t / "pairs-gone.json"
    pairs_gone.write_text(json.dumps({"pairs": [{
        "name": "selftest-pair", "program": "absent.loom",
        "program_sha256": "2" * 64, "storage": None}]}))
    step("gate with nothing checkable -> SKIP (exit 3, marker)",
         gate(checker, t, ledger_gone, pairs_gone, []), 3)

    shutil.rmtree(t, ignore_errors=True)
    print("ALLOC-ABI SELFTEST", "PASS" if ok else "FAIL")
    return 0 if ok else 1


def main(argv: list[str]) -> int:
    root = Path(__file__).resolve().parent.parent
    if "--selftest" in argv:
        return selftest()
    checker = resolve_checker(root)
    if checker is None:
        print("SKIP [alloc-abi]: allocation-check.py not at "
              f"{root.parent / DEFAULT_CHECKER} (set ALLOC_ABI_CHECKER to override) -- "
              "the checker's tree is not here")
        return 3
    env_cands = os.environ.get("ALLOC_ABI_DEPLOYED_CANDIDATES")
    candidates = ([Path(c) for c in env_cands.split(":") if c] if env_cands
                  else list(DEFAULT_CANDIDATES))
    return gate(checker, root,
                root / "docs/34-DEPLOYMENT-LEDGER.md",
                root / "scripts/arena-pairs.json",
                candidates)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
