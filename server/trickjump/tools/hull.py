"""Walkable surfaces as the engine's player hull (hull 1) sees them.

Clip brushes and func_illusionary visuals mean the faces you SEE are not
always what you STAND on. The clipnode tree of hull 1 is exactly what the
engine collides the standing player with, so every surface the player can
stand or surf on is a boundary of a solid cell in that tree.
Returns polygons in hull space (where the player ORIGIN sits).
"""
import struct, math
from bspread import load

BIG = 16384.0

def load_clip(path):
    d = open(path, 'rb').read()
    L = [struct.unpack_from('<ii', d, 4 + 8 * i) for i in range(15)]
    o, l = L[9]
    return [struct.unpack_from('<ihh', d, o + i) for i in range(0, l, 8)]

def clip_poly(pts, n, dist, keep_front=True, eps=0.01):
    """keep part with n.p - dist >= 0 (front) or <= 0 (back)"""
    out = []
    s = 1 if keep_front else -1
    k = len(pts)
    for i in range(k):
        a, b = pts[i], pts[(i + 1) % k]
        da = s * (n[0]*a[0] + n[1]*a[1] + n[2]*a[2] - dist)
        db = s * (n[0]*b[0] + n[1]*b[1] + n[2]*b[2] - dist)
        if da >= -eps: out.append(a)
        if (da > eps and db < -eps) or (da < -eps and db > eps):
            t = da / (da - db)
            out.append(tuple(a[c] + t * (b[c] - a[c]) for c in range(3)))
    return out if len(out) >= 3 else []

def base_poly(n, d):
    # large quad on plane n.p = d
    ax = max(range(3), key=lambda i: abs(n[i]))
    up = (0, 0, 1) if ax != 2 else (1, 0, 0)
    # u = up x n, v = n x u
    u = (up[1]*n[2]-up[2]*n[1], up[2]*n[0]-up[0]*n[2], up[0]*n[1]-up[1]*n[0])
    L = math.sqrt(sum(x*x for x in u)); u = tuple(x / L for x in u)
    v = (n[1]*u[2]-n[2]*u[1], n[2]*u[0]-n[0]*u[2], n[0]*u[1]-n[1]*u[0])
    o = tuple(n[i] * d for i in range(3))
    return [tuple(o[i] + BIG*(su*u[i] + sv*v[i]) for i in range(3)) for su, sv in ((-1,-1),(1,-1),(1,1),(-1,1))]

def contents(B, clip, node, p):
    while node >= 0:
        pl, c0, c1 = clip[node]
        nx, ny, nz, dd, _ = B['planes'][pl]
        node = c0 if nx*p[0] + ny*p[1] + nz*p[2] - dd >= 0 else c1
    return node

def solid_models(B):
    """world + func_wall brush models (everything the player collides with)"""
    out = [0]
    for e in B['ents']:
        if e.get('classname') in ('func_wall', 'func_wall_toggle') and e.get('model', '').startswith('*'):
            out.append(int(e['model'][1:]))
    return out

def surfaces(path, min_nz=0.05, hull=1, models=None):
    B = load(path)
    clip = load_clip(path)
    import sys; sys.setrecursionlimit(10000)
    mods = solid_models(B) if models is None else models
    heads = [B['models'][mi][9 + hull] for mi in mods]

    def cells(head):
        solid_cells = []
        def walk(node, cons):
            if node < 0:
                if node == -2: solid_cells.append(cons)
                return
            pl, c0, c1 = clip[node]
            nx, ny, nz, dd, _ = B['planes'][pl]
            walk(c0, cons + [((nx, ny, nz), dd, True)])
            walk(c1, cons + [((nx, ny, nz), dd, False)])
        walk(head, [])
        return solid_cells

    res = []
    for mi, head in zip(mods, heads):
        out = []
        for cons in cells(head):
            for i, (n, d, front) in enumerate(cons):
                on = n if not front else tuple(-x for x in n)
                od = d if not front else -d
                if on[2] < min_nz:
                    continue
                poly = base_poly(n, d)
                for j, (n2, d2, f2) in enumerate(cons):
                    if j == i: continue
                    poly = clip_poly(poly, n2, d2, f2)
                    if not poly: break
                if poly:
                    out.append((poly, on, od))
        # keep the parts that face empty space in this model, then drop
        # parts buried inside any other solid model (a block on the floor)
        def push(node, poly, on, od, acc):
            if node < 0:
                if node != -2:
                    acc.append(poly)
                return
            pl, c0, c1 = clip[node]
            nx, ny, nz, dd, _ = B['planes'][pl]
            f = clip_poly(poly, (nx, ny, nz), dd, True)
            bk = clip_poly(poly, (nx, ny, nz), dd, False)
            if f: push(c0, f, on, od, acc)
            if bk: push(c1, bk, on, od, acc)
        for poly, on, od in out:
            frags = [[tuple(p[c] + on[c] * 0.5 for c in range(3)) for p in poly]]
            for h2 in [head] + [h for h in heads if h != head]:
                nxt = []
                for fp in frags:
                    acc = []
                    push(h2, fp, on, od, acc)
                    nxt.extend(acc)
                frags = nxt
                if not frags: break
            for fp in frags:
                res.append(([tuple(p[c] - on[c] * 0.5 for c in range(3)) for p in fp], on, od))
    return B, res

def area(P):
    ax = ay = az = 0.0
    for k in range(1, len(P) - 1):
        u = [P[k][c] - P[0][c] for c in range(3)]; v = [P[k + 1][c] - P[0][c] for c in range(3)]
        ax += u[1]*v[2]-u[2]*v[1]; ay += u[2]*v[0]-u[0]*v[2]; az += u[0]*v[1]-u[1]*v[0]
    return 0.5 * math.sqrt(ax*ax + ay*ay + az*az)

if __name__ == '__main__':
    import sys
    B, res = surfaces(sys.argv[1])
    res = [r for r in res if area(r[0]) > 1]
    print(len(res), 'hull1 walkable fragments')
    print('surf', sum(1 for r in res if r[1][2] < 0.7), 'floor', sum(1 for r in res if r[1][2] >= 0.7))
