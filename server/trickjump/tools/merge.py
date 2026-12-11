"""Merge coplanar convex polygons of the same trigger that share an edge,
as long as the result stays convex. Cuts the fragment count a lot."""
import math
from collections import defaultdict

def _key(n, d):
    return (round(n[0], 3), round(n[1], 3), round(n[2], 3), round(d, 1))

def _eq(a, b, e=0.05):
    return abs(a[0]-b[0]) < e and abs(a[1]-b[1]) < e and abs(a[2]-b[2]) < e

def _clean(P, n):
    # drop duplicate and collinear points
    out = []
    for p in P:
        if not out or not _eq(out[-1], p): out.append(p)
    if len(out) > 1 and _eq(out[0], out[-1]): out.pop()
    changed = True
    while changed and len(out) > 3:
        changed = False
        for i in range(len(out)):
            a, b, c = out[i-1], out[i], out[(i+1) % len(out)]
            u = [b[k]-a[k] for k in range(3)]; v = [c[k]-b[k] for k in range(3)]
            cr = [u[1]*v[2]-u[2]*v[1], u[2]*v[0]-u[0]*v[2], u[0]*v[1]-u[1]*v[0]]
            if math.sqrt(sum(x*x for x in cr)) < 1e-3 * (1 + math.sqrt(sum(x*x for x in u)) * math.sqrt(sum(x*x for x in v))):
                out.pop(i); changed = True; break
    return out

def _convex(P, n):
    sgn = 0
    for i in range(len(P)):
        a, b, c = P[i-1], P[i], P[(i+1) % len(P)]
        u = [b[k]-a[k] for k in range(3)]; v = [c[k]-b[k] for k in range(3)]
        cr = [u[1]*v[2]-u[2]*v[1], u[2]*v[0]-u[0]*v[2], u[0]*v[1]-u[1]*v[0]]
        dot = sum(cr[k]*n[k] for k in range(3))
        if abs(dot) < 1e-6: continue
        s = 1 if dot > 0 else -1
        if sgn == 0: sgn = s
        elif s != sgn: return False
    return True

def _orient(P, n):
    # make winding counter-clockwise around n
    cr = [0.0, 0.0, 0.0]
    for i in range(len(P)):
        a, b = P[i], P[(i+1) % len(P)]
        cr[0] += a[1]*b[2]-a[2]*b[1]; cr[1] += a[2]*b[0]-a[0]*b[2]; cr[2] += a[0]*b[1]-a[1]*b[0]
    return P if sum(cr[k]*n[k] for k in range(3)) >= 0 else P[::-1]

def _join(A, B):
    """A and B ccw; if they share an edge (A[i]->A[i+1] == B[j+1]->B[j]) join them"""
    na, nb = len(A), len(B)
    for i in range(na):
        a0, a1 = A[i], A[(i+1) % na]
        for j in range(nb):
            b0, b1 = B[j], B[(j+1) % nb]
            if _eq(a0, b1) and _eq(a1, b0):
                # A up to a0 (from a1 around), then B from b1... around to b0 excluded
                out = [A[(i+1+k) % na] for k in range(na)]   # starts at a1, ends at a0
                rest = [B[(j+2+k) % nb] for k in range(nb-2)] # B after b1 up to before b0
                return out + rest
    return None

def _split_tjunctions(polys):
    """insert vertices of neighbours that lie on an edge so shared edges match exactly"""
    pts = [p for P in polys for p in P]
    out = []
    for P in polys:
        Q = []
        for i in range(len(P)):
            a, b = P[i], P[(i+1) % len(P)]
            Q.append(a)
            d = [b[k]-a[k] for k in range(3)]; L2 = sum(x*x for x in d)
            if L2 < 1e-6: continue
            mids = []
            for p in pts:
                t = sum((p[k]-a[k])*d[k] for k in range(3)) / L2
                if 0.001 < t < 0.999:
                    q = [a[k]+t*d[k] for k in range(3)]
                    if _eq(q, p, 0.05): mids.append((t, p))
            for t, p in sorted(mids):
                if not Q or not _eq(Q[-1], p): Q.append(p)
        out.append(Q)
    return out

def merge(items):
    """items: list of (trigger, n, d, pts). Returns merged list."""
    groups = defaultdict(list)
    for t, n, d, P in items:
        groups[(t, _key(n, d))].append((n, d, P))
    res = []
    for (t, _), lst in groups.items():
        n, d = lst[0][0], lst[0][1]
        polys = [_orient(_clean(list(P), n), n) for _, _, P in lst]
        polys = [P for P in polys if len(P) >= 3]
        if len(polys) > 1:
            polys = _split_tjunctions(polys)
        changed = True
        while changed:
            changed = False
            for i in range(len(polys)):
                for j in range(i+1, len(polys)):
                    J = _join(polys[i], polys[j])
                    if J is None: continue
                    C = _clean(J, n)
                    if len(C) >= 3 and _convex(C, n):
                        polys[i] = C; polys.pop(j); changed = True; break
                if changed: break
        for P in polys:
            P = _clean(P, n)
            if len(P) >= 3:
                res.append((t, n, d, P))
    return res
