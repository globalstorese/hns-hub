# Small helpers for building KAYTOS cosmetics as Half-Life SMD meshes.
# Coordinates: model space of the player reference pose (back = +y, face = -y, z up).
import math

def v_add(a, b): return tuple(a[i] + b[i] for i in range(3))
def v_sub(a, b): return tuple(a[i] - b[i] for i in range(3))
def v_mul(a, k): return tuple(a[i] * k for i in range(3))
def v_dot(a, b): return sum(a[i] * b[i] for i in range(3))
def v_cross(a, b): return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])
def v_norm(a):
    l = math.sqrt(v_dot(a, a)) or 1.0
    return tuple(q / l for q in a)
def basis(axis):
    """two unit vectors perpendicular to axis"""
    a = v_norm(axis)
    t = (0, 0, 1) if abs(a[2]) < 0.9 else (1, 0, 0)
    u = v_norm(v_cross(a, t)); w = v_cross(a, u)
    return a, u, w


class Mesh:
    def __init__(self):
        self.parts = []

    def part(self, smooth=True, center=None):
        p = {'tris': [], 'smooth': smooth, 'center': center}
        self.parts.append(p)
        return p

    @staticmethod
    def tri(P, a, b, c): P['tris'].append((a, b, c))

    @staticmethod
    def quad(P, a, b, c, d):
        P['tris'].append((a, b, c)); P['tris'].append((a, c, d))

    # ---------------------------------------------------------------- shapes
    def tube(self, p0, p1, r0, r1, uvf, seg=20, cap0=True, cap1=True, smooth=True, rings=1):
        """cylinder / cone frustum from p0 to p1; uvf(t_along, angle_frac) -> uv"""
        P = self.part(smooth, center=v_mul(v_add(p0, p1), 0.5))
        ax, u, w = basis(v_sub(p1, p0))
        L = math.sqrt(v_dot(v_sub(p1, p0), v_sub(p1, p0)))
        P['axis'] = (p0, ax)
        def pt(t, k):
            a = 2 * math.pi * k / seg
            r = r0 + (r1 - r0) * t
            return v_add(v_add(p0, v_mul(ax, L * t)), v_add(v_mul(u, r * math.cos(a)), v_mul(w, r * math.sin(a))))
        for i in range(rings):
            t0, t1 = i / rings, (i + 1) / rings
            for k in range(seg):
                self.quad(P, (pt(t0, k), uvf(t0, k / seg)), (pt(t0, k + 1), uvf(t0, (k + 1) / seg)),
                          (pt(t1, k + 1), uvf(t1, (k + 1) / seg)), (pt(t1, k), uvf(t1, k / seg)))
        if cap0 and r0 > 0:
            C = self.part(False)
            for k in range(seg): self.tri(C, (p0, uvf(0, 0)), (pt(0, k), uvf(0, 0)), (pt(0, k + 1), uvf(0, 0)))
        if cap1 and r1 > 0:
            C = self.part(False)
            for k in range(seg): self.tri(C, (p1, uvf(1, 0)), (pt(1, k), uvf(1, 0)), (pt(1, k + 1), uvf(1, 0)))
        return P

    def disc(self, c, normal, r, uv_center, uv_r, seg=24, bulge=0.0):
        """slightly domed disc; uv mapped radially (for lenses / radial gradients)"""
        P = self.part(True, center=v_sub(c, v_mul(v_norm(normal), r)))
        n, u, w = basis(normal)
        rings = 4
        def pt(i, k):
            f = i / rings; a = 2 * math.pi * k / seg
            p = v_add(c, v_add(v_mul(u, r * f * math.cos(a)), v_mul(w, r * f * math.sin(a))))
            p = v_add(p, v_mul(n, bulge * (1 - f * f)))
            return (p, (uv_center[0] + uv_r * f * math.cos(a), uv_center[1] + uv_r * f * math.sin(a)))
        for i in range(rings):
            for k in range(seg):
                if i == 0: self.tri(P, pt(0, 0), pt(1, k), pt(1, k + 1))
                else: self.quad(P, pt(i, k), pt(i, k + 1), pt(i + 1, k + 1), pt(i + 1, k))
        return P

    def torus(self, c, normal, R, r, uv, seg=28, sseg=8):
        P = self.part(True)
        n, u, w = basis(normal)
        def pt(k, j):
            a = 2 * math.pi * k / seg; b = 2 * math.pi * j / sseg
            radial = v_add(v_mul(u, math.cos(a)), v_mul(w, math.sin(a)))
            return v_add(c, v_add(v_mul(radial, R + r * math.cos(b)), v_mul(n, r * math.sin(b))))
        pts = {}
        for k in range(seg):
            for j in range(sseg):
                self.quad(P, (pt(k, j), uv), (pt(k + 1, j), uv), (pt(k + 1, j + 1), uv), (pt(k, j + 1), uv))
        # torus: smooth with per-vertex normal away from the ring centre line
        P['torus'] = (c, n, u, w, R)
        return P

    # ---------------------------------------------------------------- output
    def triangles(self):
        out = []
        for P in self.parts:
            fn = []
            for (a, b, c) in P['tris']:
                n = v_cross(v_sub(b[0], a[0]), v_sub(c[0], a[0]))
                fn.append(v_norm(n))
            acc = {}
            if P['smooth'] and P['tris']:
                cen = P.get('center') or tuple(sum(t[k][0][i] for t in P['tris'] for k in range(3)) / (3 * len(P['tris'])) for i in range(3))
                for ti, (tri, n) in enumerate(zip(P['tris'], fn)):
                    mid = tuple(sum(v[0][i] for v in tri) / 3 for i in range(3))
                    if 'refs' in P:
                        ref = P['refs'][ti]
                    elif 'torus' in P:
                        c, nn, u, w, R = P['torus']
                        d = v_sub(mid, c); radial = v_norm(v_sub(d, v_mul(nn, v_dot(d, nn))))
                        ref = v_add(c, v_mul(radial, R))
                    elif 'axis' in P:
                        o, ax = P['axis']
                        ref = v_add(o, v_mul(ax, v_dot(v_sub(mid, o), ax)))
                    else:
                        ref = cen
                    if v_dot(v_sub(mid, ref), n) < 0: n = v_mul(n, -1)
                    for v in tri:
                        key = tuple(round(q, 3) for q in v[0]); a = acc.setdefault(key, [0, 0, 0])
                        for i in range(3): a[i] += n[i]
            for (tri, n) in zip(P['tris'], fn):
                for side, order in enumerate(((0, 1, 2), (0, 2, 1))):
                    vs = []
                    for k in order:
                        p, uv = tri[k]
                        if P['smooth']:
                            nn = v_norm(acc[tuple(round(q, 3) for q in p)])
                        else:
                            nn = n if side == 0 else v_mul(n, -1)
                        vs.append((p, uv, nn))
                    out.append(vs)
        return out

    def write_smd(self, path, bones, bone_of, texture):
        L = ['version 1', 'nodes'] + [f'{i} "{n}" {p}' for i, (n, p, v) in enumerate(bones)] + ['end', 'skeleton', 'time 0']
        L += [f'{i} ' + ' '.join(f'{x:.6f}' for x in v) for i, (n, p, v) in enumerate(bones)] + ['end']
        L.append('triangles')
        tris = self.triangles()
        for t in tris:
            L.append(texture)
            for (p, (u, v), nn) in t:
                L.append(f'{bone_of(p)} {p[0]:.4f} {p[1]:.4f} {p[2]:.4f} {nn[0]:.4f} {nn[1]:.4f} {nn[2]:.4f} {u:.4f} {1 - v:.4f}')
        L.append('end')
        open(path, 'w').write('\n'.join(L) + '\n')
        return len(tris)

def write_idle(path, bones):
    L = ['version 1', 'nodes'] + [f'{i} "{n}" {p}' for i, (n, p, v) in enumerate(bones)] + ['end', 'skeleton', 'time 0']
    L += [f'{i} ' + ' '.join(f'{x:.6f}' for x in v) for i, (n, p, v) in enumerate(bones)] + ['end']
    open(path, 'w').write('\n'.join(L) + '\n')

def write_qc(path, name, body, extra=''):
    open(path, 'w').write('\n'.join([f'$modelname {name}', '$cd .', '$cdtexture .', '$scale 1.0',
                                     f'$body "{body}" "{body}"', '$sequence "idle" "idle" fps 1 loop']) + '\n' + extra)
