#!/usr/bin/env python3
"""launch-graph.py - the static launch graph of a Loom program, per command definition.

Sibling of `scripts/kernel-index.sh`, which answers "is this kernel launched at all".
This one answers "in what order, on which branch, and which launches could be fused".

    scripts/launch-graph.py PROGRAM.loom                 # per-def launch sites + branch stacks
    scripts/launch-graph.py PROGRAM.loom --md            # the same, as markdown, for a doc
    scripts/launch-graph.py PROGRAM.loom --chain         # + candidate fusion chains
    scripts/launch-graph.py PROGRAM.loom --assume single=1,gemm=0 --chain --md
    scripts/launch-graph.py PROGRAM.loom --json
    scripts/launch-graph.py PROGRAM.loom --total                  # the census, one line
    scripts/launch-graph.py --selftest                   # the fixture beside this file

What counts as a site: `kernel.launch @name[...](...)` and `template.apply<@name>(...)`.
Both dispatch. `kernel-index.sh` counts only the first, which is why its launch
column and this tool's site column disagree on any program that wires a kernel
through a template - the four `flash2` attention families here are 576 of the
bundle's prefill dispatches.

Output fields (also the doc section in docs/15):
  def, lines            command definition name and its inclusive line range.
  sites                 static launch sites in program order: line, kernel, branch
                        stack ("if %gemm > else %single"), loop stack, and the
                        mutable buffers passed (weight tables resolved away).
  static sites          count of sites; `kernel.launch` and `template.apply`
                        counted separately, because a reader comparing against
                        kernel-index.sh needs to know which one it is looking at.
  by path               sites grouped by their full branch stack. This is the
                        only grouping that survives a reader who wants to know
                        "what actually runs at t=1".
  --assume p=v,...      evaluate the named predicates as constants and report the
                        sites on that path: `always` (every enclosing frame
                        decided) and `conditional` (an enclosing frame is a
                        runtime data-dependent predicate, so the site dispatches
                        only for some inputs). Both are listed; a single number
                        that hides the second class is how a count goes wrong.
  --chain               maximal runs of consecutive on-path launches that share a
                        buffer. `shared` is the per-hop intersection. A chain is a
                        *candidate*: sharing a buffer does not prove a
                        producer/consumer edge, only that a human should look.
                        Weight tables are excluded from the signal - they are
                        read-only, and every launch in a visit touches one, so
                        including them makes every pair a "chain".
                        payoff = (n-1) launches saved x 0.67 us x occurrences,
                        the dispatch cost measured in docs/15.
  --total               the program-wide census in one line, appended to the end
                        of the default output (and included in --json): per path,
                        sites / unconditional / conditional. With --assume that is
                        the on-path count (always vs data-dependent, as above);
                        without it, unconditional = no if/else frame at all and
                        conditional = at least one. Pass --total alone to print
                        ONLY that line - this is the number a doc's dispatch-count
                        table cites, and it used to cost two turns to reproduce by
                        hand (summing the per-def groups).

Comments are stripped before braces are counted (this program has a comment
containing braces), an unbalanced command def is a hard error, and a `--assume`
naming a predicate the def does not use is reported rather than ignored.
"""
import os
import sys
import re
import json
import argparse
import collections

DISPATCH_COST_US = 0.67

CMD_DEF = re.compile(r'^\s*command\.def\b')
NAME_HDR = re.compile(r'@([A-Za-z0-9_]+)\s*\(')
CALL = re.compile(r'(?:kernel\.launch\s+@|template\.apply\s*<\s*@)\s*([A-Za-z0-9_]+)')
IS_TPL = re.compile(r'^\s*template\.apply')
ARGREF = re.compile(r'%([A-Za-z0-9_]+)')
IF_TAIL = re.compile(r'scf\.if\s+(%[A-Za-z0-9_]+)')
ELSE_LINE = re.compile(r'^\s*\}\s*else\s*\{')
LOOP = re.compile(r'scf\.(?:for|while)\s+(%[A-Za-z0-9_]+)')
PARAM = re.compile(r'^\s*%([A-Za-z0-9_]+)\s*=\s*command\.parameter\s+%([A-Za-z0-9_]+)\s*,\s*"([^"]*)"')
VIEW = re.compile(r'^\s*%([A-Za-z0-9_]+)\s*=\s*buffer\.view\s+%([A-Za-z0-9_]+)')
ALLOC = re.compile(r'^\s*%([A-Za-z0-9_]+)\s*=\s*buffer\.alloca')
LAUNCH_ARGS = re.compile(r'\blaunch\s*\((.*?)\)\s*\{')


def strip_comment(s):
    i = s.find('//')
    return s if i < 0 else s[:i]


def fail(msg):
    raise SystemExit('launch-graph: ' + msg)


def read_lines(path):
    try:
        with open(path, encoding='utf-8', errors='replace') as f:
            return f.read().split('\n')
    except OSError as exc:
        fail('cannot read %s (%s)' % (path, exc))


def parse_defs(lines):
    """[(start, end, name, header)] - 1-based inclusive line ranges."""
    out = []
    for i, raw in enumerate(lines):
        t = strip_comment(raw)
        if not CMD_DEF.match(t):
            continue
        m = NAME_HDR.search(t)
        name = m.group(1) if m else '<unnamed>'
        depth, started, end = 0, False, None
        for j in range(i, len(lines)):
            u = strip_comment(lines[j])
            depth += u.count('{') - u.count('}')
            if not started and '{' in u:
                started = True
            if started and depth == 0:
                end = j + 1
                break
        if end is None:
            fail('unbalanced command def @%s opened at line %d' % (name, i + 1))
        out.append((i + 1, end, name, raw))
    return out


def launch_params(header):
    """(buffer params, all params) declared on the def's launch(...) line."""
    m = LAUNCH_ARGS.search(header)
    if not m:
        return [], []
    bufs, allp = [], []
    for name, typ in re.findall(r'%([A-Za-z0-9_]+)\s*:\s*([^\s,)]+)', m.group(1)):
        allp.append(name)
        if typ.startswith(('buffer', 'view')):
            bufs.append(name)
    return bufs, allp


class Def:
    """One command definition: its launch sites, resolved buffer identities, and
    which of its launch parameters are read-only tables."""

    def __init__(self, start, end, name, header, lines):
        self.start, self.end, self.name, self.header = start, end, name, header
        self.bufparams, _ = launch_params(header)
        self.parent = {}
        self.param = {}
        self.param_base = {}
        self.bufferval = set(self.bufparams)
        for ln in range(start, end):                      # pass 1: the alias graph
            t = strip_comment(lines[ln - 1])
            m = PARAM.match(t)
            if m:
                self.param[m.group(1)] = m.group(3)
                self.param_base[m.group(1)] = m.group(2)
                self.parent[m.group(1)] = m.group(1)
                self.bufferval.add(m.group(1))
                continue
            m = VIEW.match(t)
            if m:
                self.parent.setdefault(m.group(1), m.group(2))
                self.bufferval.add(m.group(1))
                continue
            m = ALLOC.match(t)
            if m:
                self.parent[m.group(1)] = m.group(1)
                self.bufferval.add(m.group(1))
        direct = set()                                    # pass 2: what launch args name
        for ln in range(start, end):
            t = strip_comment(lines[ln - 1])
            mc = CALL.search(t)
            if not mc:
                continue
            a = t.find('(', mc.end())
            if a < 0:
                continue
            for nm in ARGREF.findall(balanced(t, a)):
                direct.add('param:' + nm if nm in self.param else self.root(nm))
        # a launch parameter never handed to a launch is only ever read through
        # `command.parameter` views: a weight table, not a working buffer
        self.tables = {p for p in self.bufparams if p not in direct}

    def root(self, n):
        seen = 0
        while n in self.parent and self.parent[n] != n and seen < 64:
            n = self.parent[n]
            seen += 1
        return n

    def identity(self, arg):
        """(identity, read_only) for one launch argument, or None if it is not a buffer."""
        if arg in self.param:
            base = self.param_base[arg]
            return 'weight:' + self.param[arg], (base in self.tables)
        r = self.root(arg)
        if r not in self.bufferval:
            return None
        return r, (r in self.tables)


def balanced(t, a):
    depth = 0
    for b in range(a, len(t)):
        if t[b] == '(':
            depth += 1
        elif t[b] == ')':
            depth -= 1
            if depth == 0:
                return t[a:b + 1]
    return t[a:]


def walk_def(d, lines):
    """launch sites in program order with their branch and loop stacks."""
    stack, sites = [], []
    for ln in range(d.start, d.end):
        t = strip_comment(lines[ln - 1])
        s = t.strip()
        if not s:
            continue
        opens, closes = t.count('{'), t.count('}')
        if ELSE_LINE.match(t):
            for k in range(len(stack) - 1, -1, -1):
                if stack[k][0] in ('if', 'else'):
                    pred = stack[k][1]
                    del stack[k:]
                    stack.append(('else', pred, 'else'))
                    break
            else:
                stack.append(('block', '', ''))
            opens -= 1
            closes -= 1
        if opens > 0:
            kind, pred, branch = 'block', '', ''
            mi = IF_TAIL.search(t)
            ml = LOOP.search(t)
            if mi and 'scf.if' in t:
                kind, pred, branch = 'if', mi.group(1), 'if'
            elif ml:
                kind, pred, branch = 'loop', ml.group(1), 'loop'
            for _ in range(opens):
                stack.append((kind, pred, branch))
        for _ in range(closes):
            if stack:
                stack.pop()
        m = CALL.search(t)
        if not m:
            continue
        a = t.find('(', m.end())
        args = ARGREF.findall(balanced(t, a)) if a >= 0 else []
        bufs, ro = [], []
        for x in args:
            got = d.identity(x)
            if got is None:
                continue
            ident, read_only = got
            if read_only:
                ro.append(ident)
            else:
                bufs.append(ident)
        sites.append({
            'line': ln,
            'kernel': m.group(1),
            'form': 'template.apply' if IS_TPL.match(t) else 'kernel.launch',
            'frames': list(stack),
            'conds': [(k, p, b) for (k, p, b) in stack if k in ('if', 'else')],
            'loops': [p for (k, p, b) in stack if k == 'loop'],
            'buffers': sorted(set(bufs)),
            'reads': sorted(set(ro)),
        })
    return sites


def analyse(path):
    lines = read_lines(path)
    return [Def(s, e, n, h, lines) for (s, e, n, h) in parse_defs(lines)], lines


def path_label(conds):
    return ' > '.join('%s %s' % (b, p) for (_, p, b) in conds) or '<straight>'


def full_label(site):
    return ' > '.join('%s %s' % (b, p) for (k, p, b) in site['frames']
                      if k in ('if', 'else', 'loop')) or '<straight>'


def on_path(site, assume):
    undecided = False
    for (_, pred, branch) in site['conds']:
        pn = pred.lstrip('%')
        if pn not in assume:
            undecided = True
            continue
        if (branch == 'if') != bool(assume[pn]):
            return False, False
    return True, undecided


def chain_candidates(sites, min_len=2):
    """Maximal runs of consecutive on-path launches that all share one buffer.

    The intersection is carried across the whole run: a chain of 23 launches in
    which every adjacent pair happens to share *something* is not a fusion
    candidate, it is the whole visit. Requiring one buffer common to the entire
    run is what makes the conv chains (stat -> commit over `arena`) appear and
    keeps the MoE march out.
    """
    chains, cur = [], None
    for a, b in zip(sites, sites[1:]):
        shared = set(a['buffers']) & set(b['buffers'])
        if cur is not None:
            keep = cur['common'] & shared
            if keep:
                cur['sites'].append(b)
                cur['shared'].append(tuple(sorted(keep)))
                cur['common'] = keep
                continue
            if len(cur['sites']) >= min_len:
                chains.append(cur)
            cur = None
        if shared:
            cur = {'sites': [a, b], 'shared': [tuple(sorted(shared))], 'common': shared}
    if cur is not None and len(cur['sites']) >= min_len:
        chains.append(cur)
    return chains


def rank(chains):
    agg = collections.OrderedDict()
    for c in chains:
        key = tuple(s['kernel'] for s in c['sites'])
        e = agg.setdefault(key, {'occ': 0, 'shared': collections.Counter(),
                                 'common': collections.Counter(), 'lines': []})
        e['common'][', '.join(sorted(c['common']))] += 1
        e['occ'] += 1
        if len(e['lines']) < 3:
            e['lines'].append([s['line'] for s in c['sites']])
        for hop in c['shared']:
            e['shared'][hop] += 1
    rows = []
    for key, e in agg.items():
        n = len(key)
        rows.append({'kernels': list(key), 'n': n, 'occ': e['occ'],
                     'lines': e['lines'],
                     'shared': {', '.join(k): v for k, v in e['shared'].items()},
                     'common': e['common'].most_common(1)[0][0],
                     'save': (n - 1) * e['occ'],
                     'payoff_us': (n - 1) * e['occ'] * DISPATCH_COST_US})
    rows.sort(key=lambda r: (-r['payoff_us'], -r['n'], r['kernels']))
    return rows


def fmt_chain(r, width=4):
    return ' -> '.join(r['kernels'])


def total_counts(sites, assume):
    """The program-wide census: (sites, unconditional, conditional).

    With assume: on-path sites, split decided (True, False) vs data-dependent
    (True, True) - the same split --assume reports per def. Without: all sites,
    unconditional = no if/else frame at all, conditional = at least one.
    """
    if assume:
        got = [on_path(s, assume) for s in sites]
        return (sum(1 for g in got if g[0]),
                sum(1 for g in got if g == (True, False)),
                sum(1 for g in got if g == (True, True)))
    uncond = sum(1 for s in sites if not s['conds'])
    return (len(sites), uncond, len(sites) - uncond)


def total_line(total, assume):
    path = ('path ' + ','.join('%s=%d' % kv for kv in sorted(assume.items()))) \
        if assume else 'all paths'
    return ('=== TOTAL (%s): sites=%d (unconditional=%d, conditional=%d)'
            % (path, total[0], total[1], total[2]))


# --------------------------------------------------------------------------- selftest
SELFTEST_PATH = 'fixtures/launch-graph-selftest.loom'
# Read off scripts/fixtures/launch-graph-selftest.loom by hand, not from a run of
# this tool: the point of a selftest is that it can disagree.
SELFTEST_EXPECT = {
    'defs': [('fixture_prep', 11, 15), ('fixture_run', 16, 52)],
    'sites': {11: [(13, 'g_copy', 'kernel.launch', '<straight>')],
              16: [(26, 'g_norm', 'kernel.launch', '<straight>'),
                   (28, 'g_split', 'kernel.launch', 'if %gemm'),
                   (30, 'g_combine', 'kernel.launch', 'if %gemm > if %big'),
                   (32, 'sel_tile', 'template.apply', 'if %gemm > else %big'),
                   (36, 'g_single', 'kernel.launch', 'else %gemm > if %single'),
                   (38, 'g_t4', 'kernel.launch', 'else %gemm > else %single'),
                   (40, 'g_loopstep', 'kernel.launch',
                    'else %gemm > else %single > loop %step')]},
    'loops': {40: ['%step']},
    'buffers': {26: ['x'], 28: ['x', 'y']},
    'reads': {26: ['weight:blk.0.q.weight']},
    'assume': [({'single': 1, 'gemm': 0, 'big': 0}, 2, 2, 0),
               ({'single': 0, 'gemm': 1, 'big': 0}, 3, 3, 0),
               ({'gemm': 1}, 4, 2, 2)],
    # total = both defs, not just fixture_run (the fixture_prep site at line 13
    # is on every path and unconditional): +1 unconditional site vs 'assume'.
    'total': [({'single': 1, 'gemm': 0, 'big': 0}, (3, 3, 0)),
              ({'single': 0, 'gemm': 1, 'big': 0}, (4, 4, 0)),
              ({'gemm': 1}, (5, 3, 2)),
              ({}, (8, 2, 6))],
    'chain': [('g_norm', 'g_single')],
}


def selftest(fixture):
    lines = read_lines(fixture)
    defs = [Def(s, e, n, h, lines) for (s, e, n, h) in parse_defs(lines)]
    ok = True

    def check(label, got, want):
        nonlocal ok
        if got != want:
            ok = False
            sys.stderr.write('FAIL %s\n  got  %r\n  want %r\n' % (label, got, want))
        else:
            sys.stdout.write('ok   %s\n' % label)

    check('def ranges', [(d.name, d.start, d.end) for d in defs], SELFTEST_EXPECT['defs'])
    byline = {}
    for d in defs:
        sites = walk_def(d, lines)
        want = SELFTEST_EXPECT['sites'].get(d.start, [])
        check('sites @%s' % d.name,
              [(s['line'], s['kernel'], s['form'], full_label(s)) for s in sites], want)
        for s in sites:
            byline[s['line']] = s
    check('template.def body is not a site',
          [ln for ln in byline if ln == 8], [])
    for ln, want in SELFTEST_EXPECT['loops'].items():
        check('loop stack :%d' % ln, byline[ln]['loops'], want)
    for ln, want in SELFTEST_EXPECT['buffers'].items():
        check('mutable buffers :%d' % ln, byline[ln]['buffers'], want)
    for ln, want in SELFTEST_EXPECT['reads'].items():
        check('read-only tables :%d' % ln, byline[ln]['reads'], want)
    runsites = [s for s in byline.values() if s['line'] > 20]
    for assume, nsites, always, cond in SELFTEST_EXPECT['assume']:
        got = [on_path(s, assume) for s in runsites]
        check('--assume %s' % ','.join('%s=%d' % kv for kv in sorted(assume.items())),
              (sum(1 for g in got if g[0]),
               sum(1 for g in got if g == (True, False)),
               sum(1 for g in got if g == (True, True))),
              (nsites, always, cond))
    allsites = [s for d in defs for s in walk_def(d, lines)]
    for assume, want in SELFTEST_EXPECT['total']:
        check('total %s' % (','.join('%s=%d' % kv for kv in sorted(assume.items())) or 'all-paths'),
              total_counts(allsites, assume), want)
    dec = [s for s in runsites if on_path(s, {'single': 1, 'gemm': 0, 'big': 0})[0]]
    check('chains on the t=1 path',
          [(c['sites'][0]['kernel'], c['sites'][1]['kernel'])
           for c in chain_candidates(dec)][:1], SELFTEST_EXPECT['chain'])
    rows = rank(chain_candidates(dec))
    check('chain payoff = (n-1) x 0.67 x occ',
          [(r['n'], r['occ'], round(r['payoff_us'], 2)) for r in rows],
          [(2, 1, 0.67)])
    sys.stdout.write('selftest: %s\n' % ('PASS' if ok else 'FAIL'))
    return 0 if ok else 1


# --------------------------------------------------------------------------- output
def emit(path, md, chain, assume_raw, want_json, top, total_only=False):
    defs, lines = analyse(path)
    for d in defs:
        d.sites = walk_def(d, lines)
    assume = {}
    if assume_raw:
        for part in assume_raw.split(','):
            if '=' not in part:
                fail('--assume expects pred=0/1, got %r' % part)
            k, v = part.split('=', 1)
            assume[k.strip().lstrip('%')] = 1 if v.strip() in ('1', 'true') else 0
    total = total_counts([s for d in defs for s in d.sites], assume)
    if want_json:
        out = {'program': path, 'assume': assume, 'total': {
            'sites': total[0], 'unconditional': total[1], 'conditional': total[2]}}
        if total_only:
            print(json.dumps(out, indent=2))
            return 0
        out['defs'] = []
        for d in defs:
            out['defs'].append({'name': d.name, 'start': d.start, 'end': d.end,
                                'sites': [{k: s[k] for k in ('line', 'kernel', 'form', 'buffers')}
                                          for s in d.sites]})
        print(json.dumps(out, indent=2))
        return 0
    known = set()
    for d in defs:
        for s in d.sites:
            for (_, pred, _b) in s['conds']:
                known.add(pred.lstrip('%'))
    for p in assume:
        if p not in known:
            sys.stderr.write('launch-graph: warning: --assume %s: no site is guarded on '
                             'that predicate in this program\n' % p)
    if total_only:
        print(total_line(total, assume))
        return 0
    if md:
        print('## Launch graph — `%s`\n' % path)
    for d in defs:
        sites = d.sites
        if assume:
            sites = [s for s in sites if on_path(s, assume)[0]]
        kl = sum(1 for s in sites if s['form'] == 'kernel.launch')
        tp = sum(1 for s in sites if s['form'] == 'template.apply')
        if md:
            print('### `@%s` — lines %d–%d\n' % (d.name, d.start, d.end))
            print('static sites **%d** (%d `kernel.launch`, %d `template.apply`)\n'
                  % (len(sites), kl, tp))
            if assume:
                al = sum(1 for s in d.sites if on_path(s, assume) == (True, False))
                cd = sum(1 for s in d.sites if on_path(s, assume) == (True, True))
                print('on the path %s: **%d** sites (%d always, %d conditional on a '
                      'data-dependent predicate)\n'
                      % (', '.join('%s=%d' % kv for kv in sorted(assume.items())),
                         al + cd, al, cd))
            print('| path | sites | first launch |')
            print('|---|---:|---|')
            groups = collections.OrderedDict()
            for s in sites:
                groups.setdefault(full_label(s), []).append(s)
            for label, ss in sorted(groups.items(), key=lambda kv: (-len(kv[1]), kv[0]))[:top]:
                print('| `%s` | %d | `%s` :%d |' % (label, len(ss), ss[0]['kernel'], ss[0]['line']))
            print()
        else:
            print('== @%s  lines %d-%d  sites %d (%d kernel.launch, %d template.apply)'
                  % (d.name, d.start, d.end, len(sites), kl, tp))
            groups = collections.OrderedDict()
            for s in sites:
                groups.setdefault(full_label(s), []).append(s)
            for label, ss in sorted(groups.items(), key=lambda kv: (-len(kv[1]), kv[0]))[:top]:
                print('   %5d  %s' % (len(ss), label))
        if chain:
            rows = rank(chain_candidates(sites))
            if md:
                print('| # | chain | common buffer | n | occ | saved | payoff µs | first lines |')
                print('|---:|---|---|---:|---:|---:|---:|---|')
                for i, r in enumerate(rows[:top], 1):
                    print('| %d | `%s` | `%s` | %d | %d | %d | %.0f | %s |'
                          % (i, fmt_chain(r), r['common'], r['n'], r['occ'], r['save'],
                             r['payoff_us'], ','.join(str(x) for x in r['lines'][0])))
                print()
            else:
                for i, r in enumerate(rows[:top], 1):
                    print('   %2d payoff %6.0f us  n=%-2d occ=%-3d  [%s]  %s'
                          % (i, r['payoff_us'], r['n'], r['occ'], r['common'], fmt_chain(r)))
    print(total_line(total, assume))
    return 0


def main(argv):
    ap = argparse.ArgumentParser(description='static launch graph of a Loom program')
    ap.add_argument('program', nargs='?')
    ap.add_argument('--md', action='store_true', help='markdown output')
    ap.add_argument('--chain', action='store_true', help='candidate fusion chains')
    ap.add_argument('--assume', default='', help='predicate assignment, e.g. single=1,gemm=0')
    ap.add_argument('--json', action='store_true')
    ap.add_argument('--total', action='store_true',
                    help='print only the program-wide TOTAL line (it is also '
                         'appended to the default output and included in --json)')
    ap.add_argument('--top', type=int, default=12)
    ap.add_argument('--selftest', action='store_true')
    ap.add_argument('--fixture', default=None, help='fixture for --selftest')
    a = ap.parse_args(argv)
    if a.selftest:
        # resolved against this script's own directory, never against the CWD:
        # a selftest that only passes from one working directory is a trap (AGENTS trap 5)
        here = os.path.dirname(os.path.abspath(__file__))
        cands = [a.fixture] if a.fixture else []
        cands += [os.path.join(here, SELFTEST_PATH),
                  os.path.join(here, 'fixtures', 'launch-graph-selftest.loom')]
        for cand in cands:
            if cand and os.path.exists(cand):
                return selftest(cand)
        fail('selftest fixture not found (looked for %s beside this script)' % SELFTEST_PATH)
    if not a.program:
        ap.error('a program path is required (or --selftest)')
    return emit(a.program, a.md, a.chain, a.assume, a.json, a.top, total_only=a.total)


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
