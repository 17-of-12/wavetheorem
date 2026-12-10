#!/usr/bin/env python3
"""Shared absence predicates for tests gated on trees the release may not carry.

The published export (github.com/17-of-12/wavetheorem) and a fresh `git worktree`
are deliberate subsets of this repository: the pinned verifier checkout
(`tmp/lark` / `third_party/lark`) is not in the index at all, and the export
further excludes the bridge tree (`scripts/rocjitsu-qual/`, 193 files). A test
that needs one of those trees must skip by name -- never fail a tree that was
never asked to carry it (docs/50 row 91) -- and it must do so through these
predicates so the skip condition is defined once and resolved the way the
tooling resolves it, not re-guessed per test.

  verifier_checkout()  -- the pinned verifier checkout, resolved the way the
      challenge comparator and the CPU gate resolve it
      (python/wavetheorem/challenge.py::_lark_tree): third_party/lark when it
      carries a .git, else tmp/lark. The .git requirement is load-bearing: a
      bare directory is not a checkout, and the comparator would still exit 3
      (LARK_TREE_MISSING) for one, so a test that treated it as present would
      run exactly where the skip was owed.

  bridge_tree()  -- the loom-bridge check_split_diff.py that the split-diff
      regression runs; the published export excludes the 193-file rocjitsu
      tree, so that regression module-skips on its absence.

Usage: decorate a unittest class or method with `skip_unless_verifier_checkout()`
/ `skip_unless_bridge_tree()`, or test the predicate directly where a module
needs a module-level `pytest.skip(..., allow_module_level=True)`.
"""
from __future__ import annotations

import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

NO_VERIFIER = "no pinned verifier checkout (third_party/lark or tmp/lark)"
NO_BRIDGE = "scripts/rocjitsu-qual/loom-bridge is not part of this tree (excluded from the published export)"


def verifier_checkout(root: Path = ROOT) -> Path | None:
    """The pinned verifier checkout, or None when absent."""
    for cand in (root / "third_party" / "lark", root / "tmp" / "lark"):
        if (cand / ".git").exists():
            return cand
    return None


def bridge_tree(root: Path = ROOT) -> Path | None:
    """The loom-bridge check_split_diff.py script, or None when the bridge tree is absent."""
    p = root / "scripts" / "rocjitsu-qual" / "loom-bridge" / "check_split_diff.py"
    return p if p.is_file() else None


def skip_unless_verifier_checkout(reason: str = NO_VERIFIER):
    """unittest decorator (class or method): skip by name when the pinned verifier checkout is absent."""
    return unittest.skipUnless(verifier_checkout() is not None, reason)


def skip_unless_bridge_tree(reason: str = NO_BRIDGE):
    """unittest decorator (class or method): skip by name when the bridge tree is absent."""
    return unittest.skipUnless(bridge_tree() is not None, reason)
