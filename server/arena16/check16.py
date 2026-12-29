# python3 check16.py old.bsp new.bsp : is the collision below the arena exactly the old one? is every number in range?
import sys, numpy as np, struct
from gsbsp import B
a, b = B(sys.argv[1]), B(sys.argv[2])
def clip(m): return np.frombuffer(m.L['clip'], dtype=[('p', '<i4'), ('c', '<i2', 2)])
def cont(m, h, P):
    pl = m.planes; r = np.zeros(len(P), int); cur = np.full(len(P), int(m.models[0]['h'][h])); t = m.nodes if h == 0 else clip(m); live = np.arange(len(P))
    while len(live):
        n = t[cur[live]]; q = pl[n['p']]; d = (q['n'] * P[live]).sum(1) - q['d']; c = np.where(d >= 0, n['c'][:, 0], n['c'][:, 1]); end = c < 0
        e = live[end]; r[e] = m.leaves['c'][-1 - c[end]] if h == 0 else c[end]; cur[live] = c; live = live[~end]
    return r
g = np.random.default_rng(1); P = g.uniform([-1300, -1900, -560], [1450, 1050, 999], (3000000, 3)).astype('f4')
for h in range(4): x, y = cont(a, h, P), cont(b, h, P); print('hull', h, 'different points:', int((x != y).sum()), 'open', round(float((x == -1).mean()), 3))
o = next(e for e in b.L['ent'].decode('latin1').split('}') if 'kaytos_arena' in e).split('"origin" "')[1].split('"')[0]; o = np.array(o.split(), float); print('arena', o)
for h, z in ((0, 1), (1, 37), (3, 19)): print('hull', h, 'on the floor', cont(b, h, np.array([o + [0, 0, z], o + [0, 0, z - 2], o + [360, 0, z], o + [390, 0, z]])))
for i in range(1, len(a.models)): assert (a.models[i]['mn'] == b.models[i]['mn']).all() and a.models[i]['nf'] == b.models[i]['nf']
nl = len(b.leaves); c = b.nodes['c']; assert c.min() >= -nl and c.max() < len(b.nodes) and b.marks.max() < len(b.faces) and b.edges.max() < len(b.verts) and b.faces['p'].max() < len(b.planes)
assert (b.leaves['fm'].astype(int) + b.leaves['nm'] <= len(b.marks)).all(); print('light lumps the same:', a.L['light'] == b.L['light'][:len(a.L['light'])])
# every face: do its points turn the way the plane looks?
bad = 0
for f in range(len(b.faces)):
    p = b.poly(f); q = b.planes[b.faces[f]['p']]; n = q['n'] * (-1 if b.faces[f]['side'] else 1); k = sum(np.cross(p[i] - p[0], p[i + 1] - p[0]) for i in range(1, len(p) - 1)) @ n
    if k >= 0 or np.abs(p @ q['n'] - q['d']).max() > .2: bad += 1
print('odd faces', bad)
# the game stops the server when a node lies before the top of its tree
for i, m in enumerate(b.models):
    for h in range(4):
        t = b.nodes if h == 0 else clip(b); top = int(m['h'][h])
        if h and top < 0: continue
        st = [top]; low = top; seen = 0
        while st:
            k = st.pop(); seen += 1; low = min(low, k); st += [int(x) for x in t['c'][k] if x >= 0]
            assert seen < 40000
        assert low >= top, ('model', i, 'hull', h, 'node', low, 'before the top', top)
print('trees in order')
def vis(m):
    n = int(m.models[0]['vl']); d = m.L['vis']; R = []
    for l in m.leaves[1:n + 1]:
        if l['v'] < 0: R.append(None); continue
        r = bytearray(); o = int(l['v'])
        while len(r) < (n + 7) >> 3:
            if d[o]: r.append(d[o]); o += 1
            else: r += b'\0' * d[o + 1]; o += 2
        R.append(np.unpackbits(np.frombuffer(bytes(r), 'u1'), bitorder='little')[:n])
    return R
va, vb = vis(a), vis(b); print('sight the same:', all((x is None and y is None) or (x == y[:len(x)]).all() for x, y in zip(va, vb)), 'arena sees', int(vb[-1].sum()), 'of', len(vb), 'arena seen from the map', sum(int(y[-1]) for y in vb[:-1] if y is not None))
