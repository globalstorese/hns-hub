"""Give regenerated triggers the ids (and names) they had in an older file,
matched by their collision polygons, so tricks keep pointing at the right spot.
Usage: remap_ids.py old.triggers new.triggers out.triggers"""
import sys
from collections import defaultdict, Counter
def load(path):
    lines = [l.rstrip('\n') for l in open(path)]
    T = {}; sig = defaultdict(set)
    for l in lines:
        s = l.split()
        if not s: continue
        if s[0] == 'T': T[int(s[1])] = (int(s[2]), s[3])
        if s[0] in ('H', 'K'):
            nv = int(s[6]); v = [round(float(x)) for x in s[7:7 + 3 * nv]]
            for k in range(nv):
                sig[int(s[1])].add((s[0], tuple(v[k*3:k*3+3])))
    return lines, T, sig
_, oT, osig = load(sys.argv[1])
lines, nT, nsig = load(sys.argv[2])
owner = defaultdict(Counter)
for t, ss in osig.items():
    for x in ss: owner[x][t] += 1
remap = {}
used = set(t for t in nT if t < 125)
for t in sorted(nT):
    if t < 125: continue          # map triggers from the BSP keep their ids
    votes = Counter()
    for x in nsig[t]:
        for o, c in owner[x].items():
            if o >= 125: votes[o] += 1
    best = next((o for o, _ in votes.most_common() if o not in used), None)
    if best:
        remap[t] = best; used.add(best)
nxt = max(list(oT) + [0]) + 1
for t in sorted(nT):
    if t >= 125 and t not in remap:
        while nxt in used: nxt += 1
        remap[t] = nxt; used.add(nxt)
out = []
for l in lines:
    s = l.split()
    if s and s[0] in ('T', 'P', 'H', 'K', 'B') and int(s[1]) in remap:
        nid = remap[int(s[1])]
        s[1] = str(nid)
        if s[0] == 'T' and nid in oT: s[3] = oT[nid][1]
        l = ' '.join(s)
    out.append(l)
# T lines in id order
tl = sorted([l for l in out if l.startswith('T ')], key=lambda l: int(l.split()[1]))
it = iter(tl)
out = [next(it) if l.startswith('T ') else l for l in out]
open(sys.argv[3], 'w').write('\n'.join(out) + '\n')
for t in sorted(remap): print(t, '->', remap[t], nT[t][1], '=>', oT.get(remap[t], ('', 'NEW'))[1])
