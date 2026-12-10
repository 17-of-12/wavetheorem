#!/usr/bin/env python3
"""Gate shape: every section the gate defines is dispatched, and every section it
dispatches is defined -- in every branch it could be dispatched from.

WHY (2026-12-06 gate audit)
---------------------------
`sec_contract_propagation` was added and dispatched inside

    if [ -x "$VENV_DIR/lark" ] && ...; then
      run_section "contract-propagation" core sec_contract_propagation
      run_section "cache-key-regression" core sec_cache_key
    else
      skip_section "cache-key-regression" public "..."
    fi

In any tree where that condition is false the section vanishes from the receipt --
neither PASS nor SKIP -- while the gate still prints PASS_PUBLIC. The section needs
only python3, so nothing about the venv justified it. The comment right above the
same block records the previous instance of the class ("the old form could never
resolve, which made this section skip unconditionally and look green"): a check
that can vanish is a check that silently stopped checking, and a green receipt is
the worst way to notice it.

THE RULES (pure text analysis of scripts/cpu-only-check.sh -- no build, no card)
----------------------------------------------------------------------------------
  R1 every `sec_*` definition is referenced by at least one `run_section` call --
     a section that exists but is never dispatched can neither pass nor fail;
  R2 every `run_section` target names a definition (nothing dispatches to a
     function that was renamed or deleted);
  R3 every `skip_section` name is a section the gate can also *run* somewhere -- an
     orphan skip is a skip for a section that no longer exists, and reads green;
  R4 every conditional that dispatches something dispatches (or skips) the SAME set
     of sections in EVERY branch, and an `if` that dispatches must have an `else`.
     R4 is the rule that kills the shape quoted above: the then branch named
     {contract-propagation, cache-key-regression}, the else branch named only
     {cache-key-regression}.

ANTI-VACUITY: each rule is also exercised against a synthetic gate text that breaks
it, so the assertions are demonstrated to fire rather than assumed to. The strongest
evidence is the real file: R1/R4 failed against the gate as it stood on 2026-12-06
and pass against the fixed dispatch flow.
"""

from __future__ import annotations

import re
import unittest
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
GATE = ROOT / "scripts" / "cpu-only-check.sh"
FLOW_MARKER = "# --- main flow"
VERBS = ("run_section", "skip_section")
KINDS = {"core", "extended", "public", "required"}

DEF_RE = re.compile(r"^([A-Za-z_][A-Za-z0-9_]*)\s*\(\s*\)")
NAME_RE = re.compile(r"^[A-Za-z0-9_-]+$")


class GateShapeError(Exception):
    """The gate is shaped in a way this test cannot read -- fail loudly, never silently."""


# ---------------------------------------------------------------------------
# parsing
# ---------------------------------------------------------------------------
@dataclass
class Call:
    verb: str          # run_section | skip_section
    name: str          # the section name it records in the receipt
    func: str = ""     # the function it runs (run_section only)


@dataclass
class If:
    cond: str
    branches: list["Block"] = field(default_factory=list)


@dataclass
class Block:
    calls: list[Call] = field(default_factory=list)
    ifs: list[If] = field(default_factory=list)


@dataclass
class Shape:
    defs: set[str]
    flow: Block


def _logical_lines(text: str) -> list[str]:
    """One statement per line: join backslash continuations, drop blank/comment-only noise."""
    out: list[str] = []
    buf = ""
    for raw in text.splitlines():
        line = raw.rstrip()
        if buf:
            buf = f"{buf} {line.strip()}".strip()
        else:
            buf = line.strip()
        if line.endswith("\\"):
            buf = buf[:-1].rstrip()
            continue
        out.append(buf)
        buf = ""
    if buf:
        out.append(buf)
    return out


def _parse_call(line: str) -> Call | None:
    """`run_section NAME KIND FUNC` / `skip_section NAME KIND REASON` -> Call."""
    parts = line.split()
    if not parts or parts[0] not in VERBS:
        return None
    if len(parts) < 3:
        raise GateShapeError(f"{line!r}: {parts[0]} needs a name and a kind")
    verb = parts[0]
    name = parts[1].strip('"')
    if not NAME_RE.match(name):
        raise GateShapeError(f"{line!r}: section name {parts[1]!r} is not a literal name")
    func = parts[3].strip('"') if verb == "run_section" else ""
    if verb == "run_section" and not func:
        raise GateShapeError(f"{line!r}: run_section needs a function argument")
    return Call(verb=verb, name=name, func=func)


def _parse_body(lines: list[str], i: int) -> tuple[Block, int]:
    """Parse statements from `i` up to (not including) the `else`/`elif`/`fi` that ends it."""
    block = Block()
    while i < len(lines):
        line = lines[i]
        if line in ("else", "fi") or line.startswith("elif "):
            return block, i
        if line.startswith("if "):
            ifs, i = _parse_if(lines, i)
            block.ifs.append(ifs)
            continue
        call = _parse_call(line)
        if call:
            block.calls.append(call)
        i += 1
    return block, i


def _parse_if(lines: list[str], i: int) -> tuple[If, int]:
    """Parse `if <cond>; then ... [elif ...] [else ...] fi` starting at `i`."""
    header = lines[i]
    if not header.endswith("; then"):
        raise GateShapeError(f"{header!r}: a conditional must end with `; then` (readable or unparsable)")
    cond = header[: -len("; then")].split(" ", 1)[1].strip()
    ifs = If(cond=cond)
    while True:
        body, j = _parse_body(lines, i + 1)
        if j >= len(lines):
            raise GateShapeError(f"unterminated `{header}`")
        ifs.branches.append(body)
        if lines[j] == "fi":
            return ifs, j + 1
        i = j  # `else` or `elif ...; then` -> the next branch
    return ifs


def _calls(block: Block) -> list[Call]:
    """Every dispatch call in a block, including the ones inside its conditionals."""
    calls = list(block.calls)
    for ifs in block.ifs:
        for branch in ifs.branches:
            calls.extend(_calls(branch))
    return calls


def _names(block: Block) -> set[str]:
    """Every section name reachable from a block, nested conditionals folded in."""
    return {call.name for call in _calls(block)}


def parse(text: str) -> Shape:
    """Every sec_* definition plus the parsed main-flow dispatch tree."""
    lines = _logical_lines(text)
    defs = {m.group(1) for line in lines if line.startswith("sec_") and (m := DEF_RE.match(line))}
    markers = [n for n, line in enumerate(lines) if line.startswith(FLOW_MARKER)]
    if not markers:
        raise GateShapeError(f"no {FLOW_MARKER!r} marker: the test parses the flow from it")
    flow, _ = _parse_body(lines, markers[-1] + 1)
    return Shape(defs=defs, flow=flow)


# ---------------------------------------------------------------------------
# the rules, each returning printable violations
# ---------------------------------------------------------------------------
def undefined_dispatches(shape: Shape) -> list[str]:
    """R2: run_section targets with no definition."""
    called = {c.func for c in _calls(shape.flow) if c.verb == "run_section"}
    return sorted(f"run_section -> {fn}: no such definition" for fn in called - shape.defs)


def undispatched_definitions(shape: Shape) -> list[str]:
    """R1: definitions that no run_section call reaches."""
    called = {c.func for c in _calls(shape.flow) if c.verb == "run_section"}
    return sorted(f"{fn} is defined but never dispatched by run_section"
                  for fn in shape.defs - called)


def orphan_skips(shape: Shape) -> list[str]:
    """R3: skip_section names that no run_section can produce."""
    calls = _calls(shape.flow)
    runs = {c.name for c in calls if c.verb == "run_section"}
    skips = {c.name for c in calls if c.verb == "skip_section"}
    return sorted(f"skip_section {n!r} has no run_section anywhere" for n in skips - runs)


def asymmetric_conditionals(block: Block) -> list[str]:
    """R4: a conditional whose branches do not record the same set of sections."""
    problems: list[str] = []
    for ifs in block.ifs:
        branches = [_names(b) for b in ifs.branches]
        if any(branches):
            if len(ifs.branches) == 1:
                problems.append(
                    f"`if {ifs.cond}` dispatches {sorted(branches[0])} with no else branch: "
                    "the section vanishes when the condition is false"
                )
            else:
                everything = set().union(*branches)
                for n, branch in enumerate(branches):
                    for missing in sorted(everything - branch):
                        problems.append(
                            f"`if {ifs.cond}` branch {n} does not record {missing}: a section that "
                            "runs in one branch must run or skip in every branch"
                        )
        for branch in ifs.branches:
            problems.extend(asymmetric_conditionals(branch))
    return problems


def all_violations(text: str) -> list[str]:
    shape = parse(text)
    return (undefined_dispatches(shape) + undispatched_definitions(shape)
            + orphan_skips(shape) + asymmetric_conditionals(shape.flow))


# ---------------------------------------------------------------------------
# the real gate
# ---------------------------------------------------------------------------
class RealGate(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.text = GATE.read_text()
        cls.shape = parse(cls.text)

    def test_gate_script_exists(self) -> None:
        self.assertTrue(GATE.is_file(), f"missing {GATE}")

    def test_every_definition_is_dispatched(self) -> None:
        self.assertEqual(undispatched_definitions(self.shape), [])

    def test_every_dispatch_target_is_defined(self) -> None:
        self.assertEqual(undefined_dispatches(self.shape), [])

    def test_every_skip_names_a_runnable_section(self) -> None:
        self.assertEqual(orphan_skips(self.shape), [])

    def test_conditional_dispatch_is_symmetric(self) -> None:
        self.assertEqual(asymmetric_conditionals(self.shape.flow), [])

    def test_section_kinds_are_in_the_documented_vocabulary(self) -> None:
        bad: list[tuple[str, str]] = []
        for line in _logical_lines(self.text):
            parts = line.split()
            if parts and parts[0] in VERBS and len(parts) > 2:
                kind = parts[2].strip('"')
                if kind.startswith("$"):
                    continue  # `"$kind"`: chosen by the branch that sets it
                if kind not in KINDS:
                    bad.append((parts[1].strip('"'), kind))
        self.assertEqual(bad, [])

    def test_no_vacuous_shape_problems(self) -> None:
        self.assertEqual(all_violations(self.text), [])


# ---------------------------------------------------------------------------
# anti-vacuity: every rule proven to fire, on synthetic gates
# ---------------------------------------------------------------------------
CLEAN = """\
#!/usr/bin/env bash
set -euo pipefail
run_section() { :; }
skip_section() { :; }
sec_alpha() { echo a; }
sec_beta() { echo b; }
# --- main flow ---------------------------------------------------------
run_section "alpha" core sec_alpha
if [ -f somewhere ]; then
  run_section "beta" core sec_beta
else
  skip_section "beta" public "somewhere absent"
fi
"""


class AntiVacuity(unittest.TestCase):
    def test_clean_gate_is_accepted(self) -> None:
        self.assertEqual(all_violations(CLEAN), [])

    def test_undefined_dispatch_target_is_caught(self) -> None:
        broken = CLEAN.replace('run_section "alpha" core sec_alpha',
                               'run_section "alpha" core sec_missing')
        self.assertNotIn("sec_missing", parse(broken).defs)
        self.assertEqual(
            undefined_dispatches(parse(broken)),
            ["run_section -> sec_missing: no such definition"],
        )

    def test_definition_without_dispatch_is_caught(self) -> None:
        broken = CLEAN.replace('run_section "alpha" core sec_alpha\n', "")
        self.assertEqual(
            undispatched_definitions(parse(broken)),
            ["sec_alpha is defined but never dispatched by run_section"],
        )

    def test_orphan_skip_is_caught(self) -> None:
        broken = CLEAN + 'skip_section "ghost" public "no such section"\n'
        self.assertEqual(orphan_skips(parse(broken)), ["skip_section 'ghost' has no run_section anywhere"])

    def test_the_audited_shape_is_caught(self) -> None:
        """The exact 2026-12-06 defect: else branch records one of the two sections."""
        audited = """\
#!/usr/bin/env bash
sec_contract_propagation() { :; }
sec_cache_key() { :; }
# --- main flow ---------------------------------------------------------
if [ -x "$VENV_DIR/lark" ] && [ -d tmp/lark ]; then
  run_section "contract-propagation" core sec_contract_propagation
  run_section "cache-key-regression" core sec_cache_key
else
  skip_section "cache-key-regression" public "pinned Lark checkout and/or venv absent"
fi
"""
        problems = asymmetric_conditionals(parse(audited).flow)
        self.assertTrue(any("contract-propagation" in p for p in problems), problems)
        # ... and the fix (both branches record both sections) is accepted.
        fixed = audited.replace(
            '  skip_section "cache-key-regression" public "pinned Lark checkout and/or venv absent"\n',
            '  skip_section "contract-propagation" public "pinned Lark checkout and/or venv absent"\n'
            '  skip_section "cache-key-regression" public "pinned Lark checkout and/or venv absent"\n',
        )
        self.assertEqual(asymmetric_conditionals(parse(fixed).flow), [])

    def test_if_without_else_is_caught(self) -> None:
        only_then = """\
#!/usr/bin/env bash
sec_alpha() { echo a; }
# --- main flow ---------------------------------------------------------
if [ -f somewhere ]; then
  run_section "alpha" core sec_alpha
fi
"""
        self.assertTrue(any("no else branch" in p for p in asymmetric_conditionals(parse(only_then).flow)))

    def test_unparsable_shape_raises_instead_of_passing(self) -> None:
        with self.assertRaises(GateShapeError):
            parse("#!/usr/bin/env bash\n# --- main flow\nif [ -f x ]\n")

    def test_missing_flow_marker_raises(self) -> None:
        with self.assertRaises(GateShapeError):
            parse("#!/usr/bin/env bash\nsec_alpha() { :; }\n")


if __name__ == "__main__":
    unittest.main()
