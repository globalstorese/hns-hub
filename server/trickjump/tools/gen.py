"""Generate TrickJump triggers from a GoldSrc BSP.

Trigger kinds:
  surface : standable floor (normal z >= 0.7) or surf ramp (0.05 < z < 0.7),
            stored as convex polygons on their plane
  ladder  : func_ladder bounding box
"""
import sys, math, json
from collections import defaultdict, Counter
from bspread import load, face_poly

FLOOR_NZ = 0.7
SURF_NZ = 0.05
EPS = 0.6

def poly_edges(pts):
    return [(pts[i], pts[(i + 1) % len(pts)]) for i in range(len(pts))]

def seg_dist(p, a, b):
    ax, ay, az = a; bx, by, bz = b; px, py, pz = p
    dx, dy, dz = bx - ax, by - ay, bz - az
    L = dx * dx + dy * dy + dz * dz
    t = 0 if L == 0 else max(0, min(1, ((px - ax) * dx + (py - ay) * dy + (pz - az) * dz) / L))
    cx, cy, cz = ax + t * dx, ay + t * dy, az + t * dz
    return math.sqrt((px - cx) ** 2 + (py - cy) ** 2 + (pz - cz) ** 2)

def touching(P, Q):
    """two polygons share (part of) an edge: some vertex of one lies on an edge of the other"""
    for p in P:
        for a, b in poly_edges(Q):
            if seg_dist(p, a, b) < EPS:
                # need a shared segment, not only a corner: check another point too
                return True
    for q in Q:
        for a, b in poly_edges(P):
            if seg_dist(q, a, b) < EPS:
                return True
    return False

def shares_edge(P, Q):
    cnt = 0
    for p in P:
        if any(seg_dist(p, a, b) < EPS for a, b in poly_edges(Q)):
            cnt += 1
    for q in Q:
        if any(seg_dist(q, a, b) < EPS for a, b in poly_edges(P)):
            cnt += 1
    return cnt >= 2

def main(path, mapname):
    B = load(path)
    polys = []   # dict(pts, n, d, tex, kind, model)
    solid_models = [0]
    for e in B['ents']:
        if e.get('classname') == 'func_wall' and e.get('model', '').startswith('*'):
            solid_models.append(int(e['model'][1:]))
    for mi in solid_models:
        m = B['models'][mi]
        ff, nf = m[-2], m[-1]
        for fi in range(ff, ff + nf):
            pts, n, d, tex = face_poly(B, fi)
            if tex.lower().startswith('sky') or tex.lower() in ('aaatrigger', 'clip', 'null'):
                continue
            if n[2] >= FLOOR_NZ: kind = 'floor'
            elif n[2] > SURF_NZ: kind = 'surf'
            else: continue
            polys.append(dict(pts=pts, n=n, d=d, tex=tex, kind=kind, model=mi))

    # union-find
    par = list(range(len(polys)))
    def find(x):
        while par[x] != x:
            par[x] = par[par[x]]; x = par[x]
        return x
    def union(a, b): par[find(a)] = find(b)

    def bbox(P):
        xs = [p[0] for p in P]; ys = [p[1] for p in P]; zs = [p[2] for p in P]
        return min(xs), min(ys), min(zs), max(xs), max(ys), max(zs)
    bbs = [bbox(p['pts']) for p in polys]
    def bb_near(a, b, m=1.0):
        return not (a[3] + m < b[0] or b[3] + m < a[0] or a[4] + m < b[1] or b[4] + m < a[1] or a[5] + m < b[2] or b[5] + m < a[2])

    for i in range(len(polys)):
        for j in range(i + 1, len(polys)):
            A, Bp = polys[i], polys[j]
            if A['kind'] != Bp['kind']:
                continue
            if not bb_near(bbs[i], bbs[j]):
                continue
            if shares_edge(A['pts'], Bp['pts']):
                union(i, j)

    groups = defaultdict(list)
    for i in range(len(polys)):
        groups[find(i)].append(i)

    regions = []
    for g in groups.values():
        pts = [p for i in g for p in polys[i]['pts']]
        bb = bbox(pts)
        area = 0.0
        for i in g:
            P = polys[i]['pts']
            # polygon area (3D)
            ax = ay = az = 0.0
            for k in range(1, len(P) - 1):
                u = [P[k][c] - P[0][c] for c in range(3)]
                v = [P[k + 1][c] - P[0][c] for c in range(3)]
                ax += u[1] * v[2] - u[2] * v[1]; ay += u[2] * v[0] - u[0] * v[2]; az += u[0] * v[1] - u[1] * v[0]
            area += 0.5 * math.sqrt(ax * ax + ay * ay + az * az)
        tex = Counter()
        for i in g:
            tex[polys[i]['tex']] += 1
        regions.append(dict(polys=g, bb=bb, area=area, kind=polys[g[0]]['kind'], tex=tex.most_common(1)[0][0]))

    return B, polys, regions

if __name__ == '__main__':
    B, polys, regions = main(sys.argv[1], 'x')
    print(len(polys), 'polys', len(regions), 'regions')
    regions.sort(key=lambda r: -r['area'])
    for r in regions[:80]:
        print(r['kind'], len(r['polys']), round(r['area']), [round(x) for x in r['bb']], r['tex'])
