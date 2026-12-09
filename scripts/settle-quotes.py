#!/usr/bin/env python3
# Settle `generator verify --quotes` flags that involve one day's stock table (owner chose this 2026-12-08).
# Usage: generator verify --quotes > q.txt; python3 -I scripts/settle-quotes.py . q.txt <table-file-name.md>
# 1929 High/Low: the reading the other days agree on wins and is marked [?]; a tie marks both [?].
# Last/Net: the earlier day's Last and the later day's Net are marked [?].
import sys, re, glob, tomllib, collections
root, qfile, target = sys.argv[1], sys.argv[2], sys.argv[3]
sec = tomllib.load(open(f"{root}/securities.toml", "rb"))
name2id = {p: k for k, v in sec.items() for key in v if key.startswith("printed") for p in v[key]}
files = sorted(glob.glob("articles/1929/10/*/nyt/transactions-on-the-new-york-stock-exchange-*.md", root_dir=root))
text = {f: open(f"{root}/{f}").read().split('\n') for f in files}
hdrs = {}
def header(f, ln):
    for i in range(ln - 1, -1, -1):
        c = [x.strip() for x in text[f][i].strip().strip('|').split('|')]
        if 'Stock' in c: return c
def cells(f, ln): return [x.strip() for x in text[f][ln - 1].strip().strip('|').split('|')]
def clean(s): return s.replace('[?]', '').strip()
def setcell(f, ln, col, val):
    h = header(f, ln); c = cells(f, ln); i = h.index(col)
    if c[i] == val: return False
    c[i] = val; text[f][ln - 1] = '| ' + ' | '.join(c) + ' |'; return True
# every day's value per security, for witnesses
allrows = collections.defaultdict(list)
for f in files:
    for ln, l in enumerate(text[f], 1):
        if l.startswith('|') and not set(l) <= set('|-: '):
            h = header(f, ln)
            if not h or 'Stock' not in h or 'Stock' in cells(f, ln): continue
            r = dict(zip(h, cells(f, ln))); allrows[name2id.get(r['Stock'], r['Stock'])].append((f, ln, r))
log = []
for l in open(qfile):
    if target not in l: continue
    m = re.match(r'^(\S+?):(\d+): \S+ (.+?): (.*)\((\S+?):(\d+)\)\s*$', l)
    f1, l1, name, msg, f2, l2 = m[1], int(m[2]), m[3], m[4], m[5], int(m[6])
    if '1929 High' in msg or '1929 Low' in msg:
        col = '1929 High' if '1929 High' in msg else '1929 Low'
        r1 = dict(zip(header(f1, l1), cells(f1, l1))); r2 = dict(zip(header(f2, l2), cells(f2, l2)))
        a, b = clean(r1[col]), clean(r2[col])
        sid = name2id.get(r1['Stock'], r1['Stock'])
        votes = collections.Counter(clean(r[col]) for f, ln, r in allrows[sid] if f not in (f1, f2))
        va, vb = votes[a], votes[b]
        if va > vb: win = a
        elif vb > va: win = b
        else: win = None
        if win:
            for f, ln, v in ((f1, l1, a), (f2, l2, b)):
                if v != win: setcell(f, ln, col, win + '[?]'); log.append(f"fix {f[17:22]} {name} {col}: {v} -> {win} ({va}:{vb})")
        else:
            setcell(f1, l1, col, a + '[?]'); setcell(f2, l2, col, b + '[?]'); log.append(f"tie {name} {col}: {a} / {b}")
    else:  # Last/Net: mark the earlier day's Last and the later day's Net
        r1 = dict(zip(header(f1, l1), cells(f1, l1))); r2 = dict(zip(header(f2, l2), cells(f2, l2)))
        if not r1['Net'].endswith('[?]'): setcell(f1, l1, 'Net', r1['Net'] + '[?]')
        if not r2['Last'].endswith('[?]'): setcell(f2, l2, 'Last', r2['Last'] + '[?]')
        log.append(f"net {name}")
for f in files: open(f"{root}/{f}", 'w').write('\n'.join(text[f]))
print('\n'.join(log)); print(collections.Counter(x.split()[0] for x in log))
