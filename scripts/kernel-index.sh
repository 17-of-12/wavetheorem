#!/usr/bin/env bash
# Emit a markdown index of the kernels in a compiled Loom program: where each is
# defined, how many `kernel.launch @name` sites it has, how many times it is
# referenced at all (template.apply, forward references and direct references
# included), and the first reference line.
#
#   scripts/kernel-index.sh PROGRAM.loom [KERNEL-NAME-PATTERN]
#
# Two bugs were fixed here after an agent caught them the hard way: references
# were only counted for kernels already *defined* at that point in the file (so
# every forward reference vanished and 14 `_lv` kernels looked dead), and the
# name parser missed `kernel.def target(@rdna3) export("...")`, which produced
# 34 rows named by the definition's own syntax.
set -euo pipefail
prog=${1:?usage: kernel-index.sh PROGRAM.loom [pattern]}
pat=${2:-}
[[ -r $prog ]] || { echo "kernel-index: cannot read $prog" >&2; exit 2; }
exec python3 - "$prog" "$pat" <<'PY'
import re, sys
path, pat = sys.argv[1], sys.argv[2]
defre = re.compile(r'^\s*kernel\.def\b')
name_re = re.compile(r'export\("([^"]+)"\)')
tok_re = re.compile(r'@([A-Za-z0-9_]+)')
defs, order = {}, []
refs, launches, first = {}, {}, {}
lines = open(path, encoding='utf-8', errors='replace').read().split('\n')
# pass 1: definitions (targeted or not)
for i, line in enumerate(lines, 1):
    if not defre.match(line):
        continue
    m = name_re.search(line)
    if not m:
        m = re.search(r'\("([^"]+)"\)', line)
    if not m:
        continue
    name = m.group(1)
    if pat and not re.search(pat, name):
        continue
    if name not in defs:
        order.append(name)
    defs[name] = i
# pass 2: references, forward ones included
for i, line in enumerate(lines, 1):
    if defre.match(line):
        continue
    for tok in tok_re.findall(line):
        if tok in defs:
            refs[tok] = refs.get(tok, 0) + 1
            if tok not in first:
                first[tok] = i
            if 'kernel.launch @' in line:
                launches[tok] = launches.get(tok, 0) + 1
print('| kernel | def line | launches | refs | first ref |')
print('|---|---:|---:|---:|---:|')
for k in order:
    print(f"| `{k}` | {defs[k]} | {launches.get(k,0)} | {refs.get(k,0)} | {first.get(k,0) or '-'} |")
PY
