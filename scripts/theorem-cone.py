#!/usr/bin/env python3
"""Print the transitive theorem cone of a Lean module.

Written because a classification document asserted "29 theorems compose into ConfigSearch.legal"
without itemizing them, and an investigator had to reconcile the number by hand. A count that cannot
be reproduced by a command is a claim, not a measurement.

  python3 scripts/theorem-cone.py WaveTheorem.Campaign.KvConfig WaveTheorem.AMD.Occupancy
"""
import re, pathlib, sys

root = pathlib.Path(__file__).resolve().parent.parent

def module_path(m):
    return root / (m.replace('.', '/') + '.lean')

def cone(roots):
    seen, order = set(), []
    def visit(m):
        if m in seen:
            return
        seen.add(m)
        p = module_path(m)
        if not p.exists():
            return
        order.append(m)
        for imp in re.findall(r'^import\s+(\S+)', p.read_text(), re.M):
            if imp.startswith('WaveTheorem'):
                visit(imp)
    for r in roots:
        visit(r)
    return order

def coverage(doc):
    """Modules in THEOREMS.md that the classification document never names.

    Added because a document that classifies 256 theorems silently omitted three modules (9 theorems),
    and nothing noticed until an investigator counted by hand.
    """
    idx = {}
    for line in (root / 'THEOREMS.md').read_text().splitlines():
        m = re.match(r'\| `WaveTheorem[^`]*`\s*\|\s*`([^`]+)`', line)
        if m:
            mod = m.group(1).replace('WaveTheorem/', '').replace('.lean', '')
            idx[mod] = idx.get(mod, 0) + 1
    text = pathlib.Path(doc).read_text()
    missing = {m: n for m, n in idx.items() if f'`{m}' not in text and m.split('/')[-1] not in text}
    print(f"  index: {len(idx)} modules, {sum(idx.values())} theorems")
    print(f"  unlisted in {doc}: {len(missing)} modules, {sum(missing.values())} theorems")
    for m, n in sorted(missing.items(), key=lambda x: -x[1]):
        print(f"    {m:32} {n}")
    return 0 if not missing else 1


def main():
    if len(sys.argv) > 1 and sys.argv[1] == '--coverage':
        sys.exit(coverage(sys.argv[2] if len(sys.argv) > 2 else 'docs/39-THEOREM-CLASSIFICATION.md'))
    roots = sys.argv[1:] or ['WaveTheorem.Campaign.KvConfig']
    total, rows = 0, []
    for m in sorted(cone(roots)):
        p = module_path(m)
        n = len(re.findall(r'^(?:theorem|lemma)\s', p.read_text(), re.M))
        if n:
            rows.append((m, n)); total += n
    width = max((len(m) for m, _ in rows), default=20)
    for m, n in rows:
        print(f"  {m:{width}}  {n:3}")
    print(f"  {'TOTAL':{width}}  {total:3}  (transitive cone of: {', '.join(roots)})")

if __name__ == '__main__':
    main()
