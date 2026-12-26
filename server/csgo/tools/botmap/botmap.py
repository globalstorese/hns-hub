"""What the learning bot has to know about a map before it can move there.

Reads the brushes of a VMF (see tests: decompile.py), tests every 16 units where a player's box can stand,
and writes platforms, edges, jumps (with the speed they need), drops, ladders and surfs.
  python3 botmap.py map.vmf out.json [out.png]
Heights are the player's feet. A place counts as reached by the middle of the 32 wide player box."""
import sys, re, json, math, heapq
import numpy as np

G = 16                    # grid
HALF, DUCK, STAND = 16.0, 54.0, 72.0
STEP, WALK_NZ = 18.0, 0.7
JUMP_V, GRAV = 301.993377, 800.0
DUCK_GAIN = 9.0           # feet pulled up by crouching in the air
RUN, PRE, MAXAVG = 250.0, 277.0, 320.0
KEY = re.compile(r'"([^"]*)"\s+"([^"]*)"')

def parse(path):
    """list of (classname, keys, solids); solid = list of (normal, dist, material)"""
    ents, stack, cur, solid, side = [], [], None, None, None
    name = None
    for line in open(path):
        s = line.strip()
        if s == '{':
            stack.append(name)
            if len(stack) == 1 and name in ('world', 'entity'): cur = [{}, []]
            elif name == 'solid' and cur is not None: solid = []
            elif name == 'side' and solid is not None: side = {}
        elif s == '}':
            n = stack.pop()
            if n == 'side' and side is not None:
                a, b, c = [np.array([float(v) for v in t.split()]) for t in re.findall(r'\(([^)]*)\)', side['plane'])]
                nn = np.cross(a - b, c - b); L = np.linalg.norm(nn)
                if L > 1e-6: solid.append((nn / L, float(nn @ a / L), side['material'].lower()))
                side = None
            elif n == 'solid' and solid is not None:
                if len(solid) >= 4: cur[1].append(solid)
                solid = None
            elif not stack and cur is not None: ents.append((cur[0].get('classname', ''), cur[0], cur[1])); cur = None
        elif s.startswith('"'):
            m = KEY.match(s)
            if side is not None: side[m[1]] = m[2]
            elif len(stack) == 1 and cur is not None: cur[0][m[1]] = m[2]
        elif s: name = s
    return ents

def orient(sol):
    """outward normals + corner points"""
    pl = [(n, d) for n, d, _ in sol]
    pts = []
    for i in range(len(pl)):
        for j in range(i):
            for k in range(j):
                M = np.array([pl[i][0], pl[j][0], pl[k][0]])
                if abs(np.linalg.det(M)) < 1e-5: continue
                p = np.linalg.solve(M, [pl[i][1], pl[j][1], pl[k][1]])
                if all(n @ p <= d + 0.1 for n, d in pl): pts.append(p)
    return np.array(pts)

def main(src, out, png=None):
    ents = parse(src)
    spawns = [np.array([float(v) for v in k['origin'].split()]) for c, k, _ in ents if c.startswith('info_player_')]
    solid, ladders, water = [], [], []
    for c, k, sols in ents:
        if c.startswith(('trigger_', 'func_illusionary', 'func_buyzone', 'func_bomb', 'func_monitor')): continue
        for sol in sols:
            mats = [m for _, _, m in sol]
            pts = orient(sol)
            if len(pts) < 4: continue
            lo, hi = pts.min(0), pts.max(0)
            if any('invisibleladder' in m or '{ladder' in m for m in mats): ladders.append((sol, lo, hi)); 
            if all('skybox' in m or 'trigger' in m or 'npcclip' in m or 'hint' in m or 'skip' in m for m in mats) and not all('skybox' in m for m in mats): continue
            if any('water' in m for m in mats): water.append((lo, hi)); continue
            if all('invisibleladder' in m for m in mats): continue        # ladder volume only, walls behind it are solid
            solid.append((sol, lo, hi))
    c = np.median(np.array(spawns), 0)
    # the play area: everything close to the spawns (far away boxes are other arenas)
    keep = [s for s in solid if np.all(s[1][:2] < c[:2] + 5000) and np.all(s[2][:2] > c[:2] - 5000)]
    sky = [s for s in keep if all('skybox' in m for _, _, m in s[0])]
    body = [s for s in keep if s not in sky] if False else [s for s in keep if not all('skybox' in m for _, _, m in s[0])]
    lo = np.min([s[1] for s in body], 0)[:2]; hi = np.max([s[2] for s in body], 0)[:2]
    x0, y0 = np.floor(lo / G) * G - G, np.floor(hi / G) * G
    x0, y0 = np.floor(lo[0] / G) * G - G, np.floor(lo[1] / G) * G - G
    nx, ny = int((hi[0] - x0) / G) + 2, int((hi[1] - y0) / G) + 2
    print('brushes', len(solid), 'near spawns', len(keep), 'ladders', len(ladders), 'spawns', len(spawns), 'grid', nx, ny, 'area', lo, hi)
    X = x0 + G * np.arange(nx); Y = y0 + G * np.arange(ny)
    cols = [[[] for _ in range(nx)] for _ in range(ny)]
    for bi, (sol, blo, bhi) in enumerate(keep):
        i0, i1 = max(0, int(math.ceil((blo[0] - HALF - x0) / G))), min(nx - 1, int(math.floor((bhi[0] + HALF - x0) / G)))
        j0, j1 = max(0, int(math.ceil((blo[1] - HALF - y0) / G))), min(ny - 1, int(math.floor((bhi[1] + HALF - y0) / G)))
        if i1 < i0 or j1 < j0: continue
        xx, yy = np.meshgrid(X[i0:i1 + 1], Y[j0:j1 + 1])
        z0 = np.full(xx.shape, blo[2] - DUCK); z1 = np.full(xx.shape, bhi[2]); nz1 = np.ones(xx.shape); ok = np.ones(xx.shape, bool)
        # touching a wall exactly is not being inside it
        ok &= (xx > blo[0] - HALF + 0.05) & (xx < bhi[0] + HALF - 0.05) & (yy > blo[1] - HALF + 0.05) & (yy < bhi[1] + HALF - 0.05)
        for n, d, _ in sol:
            e = d + HALF * (abs(n[0]) + abs(n[1])) + (DUCK * -n[2] if n[2] < 0 else 0) - n[0] * xx - n[1] * yy
            if abs(n[2]) < 1e-4: ok &= e > 0.05
            elif n[2] > 0:
                t = e / n[2]; b = t < z1 - 1e-3; nz1 = np.where(b, n[2], nz1); z1 = np.minimum(z1, t)
            else: z0 = np.maximum(z0, e / n[2])
        ok &= z1 > z0 + 0.05
        for jj, ii in zip(*np.nonzero(ok)): cols[j0 + jj][i0 + ii].append((z0[jj, ii], z1[jj, ii], nz1[jj, ii], bi))
    # floors per column
    F = {}
    blocked = {}
    for j in range(ny):
        for i in range(nx):
            c1 = sorted(cols[j][i])
            if not c1: continue
            merged = []
            for a, b, n, bi in c1:
                if merged and a <= merged[-1][1] + 0.3:
                    if b > merged[-1][1]: merged[-1] = [merged[-1][0], b, n, bi]
                else: merged.append([a, b, n, bi])
            blocked[i, j] = merged
            fl = []
            for q, (a, b, n, bi) in enumerate(merged):
                room = (merged[q + 1][0] - b) if q + 1 < len(merged) else 9999
                if room > 1: fl.append((b, n, room + DUCK, bi))
            F[i, j] = fl
    def free(p, h=DUCK):
        """can the crouched box be here"""
        i, j = int(round((p[0] - x0) / G)), int(round((p[1] - y0) / G))
        for a, b, *_ in blocked.get((i, j), ()):
            if a + 0.5 < p[2] < b - 0.5: return False
            if h > DUCK and a - (h - DUCK) + 0.5 < p[2] < a: return False
        return 0 <= i < nx and 0 <= j < ny
    nodes = [(i, j, z, n, room, bi) for (i, j), fl in F.items() for z, n, room, bi in fl]
    idx = {}
    for q, v in enumerate(nodes): idx.setdefault((v[0], v[1]), []).append(q)
    par = list(range(len(nodes)))
    def find(a):
        while par[a] != a: par[a] = par[par[a]]; a = par[a]
        return a
    walk = [n[3] >= WALK_NZ for n in nodes]
    links = [[] for _ in nodes]
    for q, (i, j, z, n, room, bi) in enumerate(nodes):
        if not walk[q]: continue
        for di, dj in ((1, 0), (0, 1), (1, 1), (1, -1)):
            for r in idx.get((i + di, j + dj), ()):
                if walk[r] and abs(nodes[r][2] - z) <= STEP: links[q].append(r); links[r].append(q); par[find(q)] = find(r)
    # reach from the spawns: walk, drop, jump, climb
    def at(p):
        i, j = int(round((p[0] - x0) / G)), int(round((p[1] - y0) / G))
        b = [q for di in (0, 1, -1) for dj in (0, 1, -1) for q in idx.get((i + di, j + dj), ()) if walk[q] and nodes[q][2] <= p[2] + 24]
        return max(b, key=lambda q: nodes[q][2] - 4 * abs(nodes[q][0] - i) - 4 * abs(nodes[q][1] - j)) if b else None
    def need(dist, dz, duck=True):
        """average speed to cover dist and land dz higher, None if too high"""
        h = dz - (DUCK_GAIN if duck else 0)
        disc = JUMP_V ** 2 - 2 * GRAV * h
        return None if disc < 0 else dist / ((JUMP_V + math.sqrt(disc)) / GRAV)
    def pos(q): v = nodes[q]; return np.array([x0 + v[0] * G, y0 + v[1] * G, v[2]])
    def arc_free(a, b):
        d = b - a; dist = math.hypot(d[0], d[1]); v = need(dist, d[2])
        if v is None: return False
        T = dist / v
        for s in range(1, max(4, int(dist / 12))):
            t = T * s / max(4, int(dist / 12)); f = t / T
            z = a[2] + JUMP_V * t - GRAV / 2 * t * t
            if not (free(np.array([a[0] + d[0] * f, a[1] + d[1] * f, z + (DUCK_GAIN if t > 0.1 else 0)])) or free(np.array([a[0] + d[0] * f, a[1] + d[1] * f, z]))): return False
        return True
    edge = [q for q in range(len(nodes)) if walk[q] and sum(any(walk[r] and abs(nodes[r][2] - nodes[q][2]) <= STEP for r in idx.get((nodes[q][0] + di, nodes[q][1] + dj), ())) for di, dj in ((1, 0), (-1, 0), (0, 1), (0, -1))) < 4]
    lad = []
    groups = []
    for sol, llo, lhi in ladders:      # pieces of one ladder touch each other
        if np.any(llo[:2] > hi + 50) or np.any(lhi[:2] < lo - 50): continue
        for g in groups:
            if np.all(llo <= g[1] + 3) and np.all(lhi >= g[0] - 3): g[0] = np.minimum(g[0], llo); g[1] = np.maximum(g[1], lhi); break
        else: groups.append([llo.copy(), lhi.copy()])
    merged = True
    while merged:
        merged = False
        for a in range(len(groups)):
            for b in range(a):
                if np.all(groups[a][0] <= groups[b][1] + 3) and np.all(groups[a][1] >= groups[b][0] - 3):
                    groups[b] = [np.minimum(groups[a][0], groups[b][0]), np.maximum(groups[a][1], groups[b][1])]; groups.pop(a); merged = True; break
            if merged: break
    for g0, g1 in groups:
        mid = (g0 + g1) / 2; best = None
        for ax in (0, 1):
            for sg in (1, -1):
                p = mid.copy(); p[ax] = (g1[ax] + HALF + 9) if sg > 0 else (g0[ax] - HALF - 9)   # clear of the frame, whatever the grid rounds to
                n = sum(free(np.array([p[0], p[1], z])) for z in np.arange(g0[2], g1[2], 16))
                w = (g1 - g0)[1 - ax]
                if best is None or (n, w) > best[:2]: best = (n, w, ax, sg, p)
        n, w, ax, sg, p = best
        bot = at(np.array([p[0], p[1], g0[2] + 40])); 
        tp = p.copy(); tp[ax] -= sg * (HALF * 2 + 16 + (g1 - g0)[ax]); top = at(np.array([tp[0], tp[1], g1[2] + 24]))
        lad.append(dict(lo=g0.round(1).tolist(), hi=g1.round(1).tolist(), face=[int(sg) if ax == 0 else 0, int(sg) if ax == 1 else 0], height=round(float(g1[2] - g0[2]), 1), bottom=bot, top=top))
    adj = {}
    for q in range(len(nodes)):
        if walk[q]: adj[q] = [(r, 'walk', 0) for r in links[q]]
    comp = {}
    for q in range(len(nodes)):
        if walk[q]: comp.setdefault(find(q), []).append(q)
    # drops and jumps from every edge spot
    es = set(edge); R = int(MAXAVG * 1.15 / G)
    offs = sorted(((di, dj) for di in range(-R, R + 1) for dj in range(-R, R + 1) if (di or dj)), key=lambda o: o[0] ** 2 + o[1] ** 2)
    best = {}
    for q in edge:
        a = pos(q); ca = find(q); got = {}
        for di, dj in offs:
            dist = G * math.hypot(di, dj)
            for r in idx.get((nodes[q][0] + di, nodes[q][1] + dj), ()):
                if not walk[r]: continue
                cb = find(r)
                if cb == ca or (cb in got): continue
                dz = nodes[r][2] - a[2]
                if dz > 57 + DUCK_GAIN - 1 or dz < -700: continue
                if dist <= 2 * G + 1 and dz < 0:
                    if free(np.array([x0 + nodes[r][0] * G, y0 + nodes[r][1] * G, a[2] + 1])): got[cb] = ('drop', 0.0, r)
                    continue
                v = need(dist, dz)
                if v is None or v > MAXAVG: continue
                if arc_free(a, pos(r)): got[cb] = ('jump', v, r)
        for cb, (k, v, r) in got.items():
            adj[q].append((r, k, v))
            o = best.get((ca, cb))
            if o is None or (k == 'drop') > (o[0] == 'drop') or (k == o[0] and v < o[1]): best[ca, cb] = (k, v, q, r)
    for L in lad:
        if L['bottom'] is not None and L['top'] is not None and find(L['bottom']) != find(L['top']):
            adj[L['bottom']].append((L['top'], 'ladder', 0)); adj[L['top']].append((L['bottom'], 'ladder', 0))
            best[find(L['bottom']), find(L['top'])] = ('ladder', 0, L['bottom'], L['top'])
    seen = {}; todo = []
    for s in spawns:
        q = at(s)
        if q is not None and q not in seen: seen[q] = None; todo.append(q)
    print('spawns on a floor', len(todo))
    while todo:
        q = todo.pop()
        for r, k, v in adj.get(q, ()):
            if r not in seen: seen[r] = (q, k); todo.append(r)
    ok = {find(q) for q in seen}
    plats = sorted((c for c in ok if len(comp[c]) >= 1), key=lambda c: -len(comp[c])); num = {c: n for n, c in enumerate(plats)}
    surf = {}
    for q, v in enumerate(nodes):
        if 0.05 < v[3] < WALK_NZ: surf.setdefault(v[5], []).append(q)
    reachz = {(nodes[q][0], nodes[q][1]) for q in seen}
    surfs = []
    for b, qs in surf.items():
        near = any((nodes[q][0] + di, nodes[q][1] + dj) in reachz for q in qs for di in (-3, 0, 3) for dj in (-3, 0, 3))
        if len(qs) >= 12 and near:
            P = np.array([pos(q) for q in qs]); surfs.append(dict(lo=P.min(0).round(1).tolist(), hi=P.max(0).round(1).tolist(), steep=round(math.degrees(math.acos(nodes[qs[0]][3])), 1), spots=len(qs)))
    def cls(v): return 'easy' if v <= 200 else 'run' if v <= RUN else 'pre' if v <= PRE else 'long'
    jumps = []
    for (a, b), (k, v, q, r) in best.items():
        if a not in num or b not in num: continue
        A, B = pos(q), pos(r)
        jumps.append(dict(type=k, a=num[a], b=num[b], start=A.round(1).tolist(), end=B.round(1).tolist(), gap=round(max(0, math.hypot(*(B - A)[:2]) - 32), 1), up=round(float(B[2] - A[2]), 1), speed=round(v), level=cls(v) if k == 'jump' else k))
    data = dict(map=src.split('/')[-1], grid=G, origin=[float(x0), float(y0)], size=[nx, ny],
        platforms=[dict(id=num[c], spots=len(comp[c]), z=[round(min(nodes[q][2] for q in comp[c]), 1), round(max(nodes[q][2] for q in comp[c]), 1)]) for c in plats],
        spots=[[nodes[q][0], nodes[q][1], round(nodes[q][2], 1), num[find(q)], int(q in es), int(nodes[q][4] < STAND)] for q in range(len(nodes)) if walk[q] and find(q) in num],
        links=jumps, ladders=[dict(L, bottom=None if L['bottom'] is None else pos(L['bottom']).round(1).tolist(), top=None if L['top'] is None else pos(L['top']).round(1).tolist()) for L in lad], surfs=surfs)
    json.dump(data, open(out, 'w'))
    # the same for the bot plugin (kaytos_bot): every spot with its 8 neighbours, and several ways per platform pair
    keepn = [q for q in range(len(nodes)) if walk[q] and find(q) in num]
    keepn.sort(key=lambda q: (nodes[q][1], nodes[q][0], nodes[q][2])); no = {q: n for n, q in enumerate(keepn)}
    D8 = ((1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0), (-1, -1), (0, -1), (1, -1))
    rec = np.zeros((len(keepn), 11), np.int32)
    for n, q in enumerate(keepn):
        v = nodes[q]; rec[n, 0] = np.array([v[2]], np.float32).view(np.int32)[0]
        rec[n, 1] = v[0] | v[1] << 10 | int(q in es) << 20 | int(v[4] < STAND) << 21; rec[n, 2] = num[find(q)]
        near = {(nodes[r][0] - v[0], nodes[r][1] - v[1]): r for r in links[q]}
        for k, (dx, dy) in enumerate(D8):
            r = near.get((dx, dy)); rec[n, 3 + k] = -1
            if r is None: continue
            if dx and dy and not ((dx, 0) in near and (0, dy) in near): continue      # no cutting corners
            rec[n, 3 + k] = no[r]
    ways = {}
    for q, ls in adj.items():
        if q not in no: continue
        for r, k, v in ls:
            if k in ('jump', 'drop') and r in no: ways.setdefault((find(q), find(r), k), []).append((v, q, r))
    L = []
    for (a, b, k), w in ways.items():
        w.sort(key=lambda t: (round(t[0] / 8), -nodes[t[1]][4])); chosen = []
        for v, q, r in w:
            if all(abs(nodes[q][0] - nodes[o][0]) + abs(nodes[q][1] - nodes[o][1]) >= 6 for _, o, _ in chosen): chosen.append((v, q, r))
            if len(chosen) >= 8: break
        L += [(no[q], no[r], 0 if k == 'drop' else 1, v, -1) for v, q, r in chosen]
    for n, l in enumerate(lad):
        if l['bottom'] in no and l['top'] in no: L += [(no[l['bottom']], no[l['top']], 2, 0, n), (no[l['top']], no[l['bottom']], 3, 0, n)]
    with open(out.rsplit('.', 1)[0] + '.ktb', 'wb') as f:
        f.write(np.array([0x3142544B, G, nx, ny, len(keepn), len(L), len(lad)], np.int32).tobytes()); f.write(np.array([x0, y0], np.float32).tobytes())
        f.write(rec.tobytes())
        for a, b, t, v, x in L: f.write(np.array([a, b, t, x], np.int32).tobytes() + np.array([v], np.float32).tobytes())
        for l in lad: f.write(np.array(l['lo'] + l['hi'] + l['face'], np.float32).tobytes())
    print('bot file: spots', len(keepn), 'ways', len(L), 'ladders', len(lad))
    import collections
    print('platforms', len(plats), 'biggest', [p['spots'] for p in data['platforms'][:8]], 'spots', len(data['spots']), 'edge spots', sum(s[4] for s in data['spots']))
    print('links', collections.Counter(j['level'] for j in jumps)); print('ladders', len(lad), 'usable', sum(L['bottom'] is not None and L['top'] is not None for L in lad), 'surfs', len(surfs))
    print('not reached', sum(1 for c in comp if c not in ok and len(comp[c]) > 20), [len(comp[c]) for c in sorted((c for c in comp if c not in ok), key=lambda c: -len(comp[c]))[:8]])
    return data
if __name__ == '__main__': main(*sys.argv[1:])
