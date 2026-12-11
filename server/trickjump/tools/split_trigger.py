"""Split one trigger into one trigger per separate floor (same plane, connected).
Tiny pieces join the neighbour they touch. The part touching <keep_touch>
keeps the original id and name (so tricks that use it still work).
Usage: split_trigger.py in.triggers out.triggers <name> <keep_touch_name> <new_prefix>"""
import sys, math
from collections import defaultdict
from hull import area

src, dst, name, keep_touch, prefix = sys.argv[1:6]
lines = [l.rstrip('\n') for l in open(src)]
T = {}; polys = []   # (line index, type, trigger, n, d, pts)
for i, l in enumerate(lines):
    s = l.split()
    if not s: continue
    if s[0] == 'T': T[int(s[1])] = [int(s[2]), s[3]]
    if s[0] in ('P', 'H', 'K'):
        nv = int(s[6]); v = list(map(float, s[7:7 + 3 * nv]))
        polys.append([i, s[0], int(s[1]), tuple(map(float, s[2:5])), float(s[5]), [tuple(v[k*3:k*3+3]) for k in range(nv)]])
tid = [k for k, v in T.items() if v[1] == name][0]
kid = [k for k, v in T.items() if v[1] == keep_touch][0]

def touch(a, b, e=1.5):
    for p in a:
        for q in b:
            if abs(p[0]-q[0]) + abs(p[1]-q[1]) + abs(p[2]-q[2]) < e: return True
    # vertex on an edge
    for P, Q in ((a, b), (b, a)):
        for p in P:
            for i in range(len(Q)):
                x, y = Q[i], Q[(i+1) % len(Q)]
                d = [y[k]-x[k] for k in range(3)]; L2 = sum(t*t for t in d)
                if L2 < 1e-6: continue
                t = max(0, min(1, sum((p[k]-x[k])*d[k] for k in range(3)) / L2))
                if sum((p[k]-x[k]-t*d[k])**2 for k in range(3)) < 1.0: return True
    return False

H = [p for p in polys if p[1] == 'H' and p[2] == tid]
# components: same plane + touching
par = list(range(len(H)))
def find(x):
    while par[x] != x: par[x] = par[par[x]]; x = par[x]
    return x
def same_plane(a, b):
    return abs(a[4] - b[4]) < 0.5 and sum(a[3][k]*b[3][k] for k in range(3)) > 0.999
for i in range(len(H)):
    for j in range(i + 1, len(H)):
        if same_plane(H[i], H[j]) and touch(H[i][5], H[j][5]):
            par[find(i)] = find(j)
comp = defaultdict(list)
for i in range(len(H)): comp[find(i)].append(i)
carea = {c: sum(area(H[i][5]) for i in m) for c, m in comp.items()}
# tiny groups join the neighbour group with the most contact
changed = True
while changed:
    changed = False
    for c in sorted(comp, key=lambda c: carea[c]):
        if carea[c] >= 1500 or c not in comp: continue
        best = None
        for i in comp[c]:
            for d, m in comp.items():
                if d == c: continue
                if any(touch(H[i][5], H[j][5]) for j in m):
                    if best is None or carea[d] > carea[best]: best = d
        if best is not None:
            comp[best] += comp.pop(c); carea[best] += carea.pop(c); changed = True
            break
# which group keeps the id: the one touching <keep_touch>
KT = [p for p in polys if p[1] == 'H' and p[2] == kid]
keep = None
for c, m in comp.items():
    if any(touch(H[i][5], q[5], 3.0) for i in m for q in KT):
        if keep is None or carea[c] > carea[keep]: keep = c
if keep is None: keep = max(comp, key=lambda c: carea[c])
nid = max(T) + 1
newid = {}
cnt = {}
for c in sorted(comp, key=lambda c: -carea[c]):
    if c == keep: newid[c] = tid; continue
    # a sloped floor (ramp, slanted wall top) is called rampN, a flat one <prefix>N
    flat = sum(area(H[i][5]) for i in comp[c] if H[i][3][2] > 0.99) >= carea[c] / 2
    base = prefix if flat else 'ramp'
    cnt[base] = cnt.get(base, 0) + 1
    newid[c] = nid; T[nid] = [0, '%s%d' % (base, cnt[base])]; nid += 1
owner = {}
for c, m in comp.items():
    for i in m: owner[H[i][0]] = newid[c]
# K (crouched) and P (faces) follow the H piece right above / around them
def inside_xy(pt, P, m=2.0):
    xs = [p[0] for p in P]; ys = [p[1] for p in P]
    return min(xs)-m <= pt[0] <= max(xs)+m and min(ys)-m <= pt[1] <= max(ys)+m
Hc = [(H[i], newid[c]) for c, m in comp.items() for i in m]
for p in polys:
    if p[2] != tid or p[1] == 'H': continue
    c = [sum(q[j] for q in p[5]) / len(p[5]) for j in range(3)]
    best = None; bd = 1e9
    for h, t in Hc:
        if sum(h[3][j]*p[3][j] for j in range(3)) < 0.99: continue
        hz = sum(q[2] for q in h[5]) / len(h[5])
        dz = abs((hz - c[2]) - (18 if p[1] == 'K' else 36))
        if dz > 6 and p[1] == 'K': continue
        if not inside_xy(c, h[5]): continue
        sc = dz
        if sc < bd: bd = sc; best = t
    if best is None:   # nearest piece
        for h, t in Hc:
            hc = [sum(q[j] for q in h[5]) / len(h[5]) for j in range(3)]
            dd = math.dist(hc, c)
            if dd < bd: bd = dd; best = t
    owner[p[0]] = best
out = []
added = sorted(t for t in T if t >= min(newid.values() | {nid}) and t not in [x for x in T if x < nid - len(comp) + 1]) if False else [t for t in T if t not in dict.fromkeys([int(l.split()[1]) for l in lines if l.startswith('T ')])]
last_t = max(i for i, l in enumerate(lines) if l.startswith('T '))
for i, l in enumerate(lines):
    if i in owner:
        s = l.split(); s[1] = str(owner[i]); l = ' '.join(s)
    out.append(l)
    if i == last_t:
        for t in added: out.append('T %d %d %s' % (t, T[t][0], T[t][1]))
open(dst, 'w').write('\n'.join(out) + '\n')
print('split %s into %d triggers; kept id %d on %.0f u2 (touches %s); new: %s' % (name, len(comp), tid, carea[keep], keep_touch, ', '.join(T[t][1] for t in added)))
