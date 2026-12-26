# Minimal BSP (v21, CS:GO) -> VMF decompiler: world/entity brushes from the brush lump, all point
# entities, static props as prop_static, displacements from the dispinfo of their faces.
import sys, math, struct
import numpy as np
from srctools.bsp import BSP
from srctools.vmf import VMF, Solid, Side, UVAxis, Entity
from srctools.math import Vec

def poly(planes, i):
    n, d = planes[i]
    # big quad on plane i
    a = np.array([1.0, 0, 0]) if abs(n[0]) < 0.9 else np.array([0, 1.0, 0])
    u = np.cross(n, a); u /= np.linalg.norm(u); v = np.cross(n, u)
    c = n * d; S = 65536.0
    pts = [c + (u * S + v * S), c + (u * S - v * S), c + (-u * S - v * S), c + (-u * S + v * S)]
    for j, (m, e) in enumerate(planes):
        if j == i or not pts: continue
        out = []
        for k in range(len(pts)):
            p, q = pts[k], pts[(k + 1) % len(pts)]
            dp, dq = p @ m - e, q @ m - e
            if dp <= 0.01: out.append(p)
            if (dp > 0.01) != (dq > 0.01):
                t = dp / (dp - dq); out.append(p + (q - p) * t)
        pts = out
    return pts

def main(src, dst):
    bsp = BSP(src)
    vmf = bsp.ents                      # world + entities, already a VMF
    vmf.map_ver = 1
    # which brushes belong to brush entities: bmodel bounds
    owner_of = {}
    for ent, bm in bsp.bmodels.items():
        if ent['classname'] == 'worldspawn': continue
        for lf in bm.node.iter_leafs():
            for br in lf.brushes: owner_of[id(br)] = ent
    LADDER = 0x20000000
    nsolid = 0
    for br in bsp.brushes:
        sides = [s for s in br.sides if not s.is_bevel_plane]
        planes = [(np.array(tuple(s.plane.normal), float), float(s.plane.dist)) for s in sides]
        solid = Solid(vmf)
        allp = []
        for i, s in enumerate(sides):
            pts = poly(planes, i)
            if len(pts) < 3: continue
            allp += pts
            ti = s.texinfo
            mat = ti.mat if ti is not None else 'TOOLS/TOOLSNODRAW'
            # sides that never became a face carry a leftover texinfo: make them nodraw
            if mat.upper() == 'TOOLS/TOOLSINVISIBLELADDER' and not (br.contents.value & LADDER): mat = 'TOOLS/TOOLSNODRAW'
            # 3 well-spread points (avoid near-collinear triples -> 'bad normal'); clockwise from outside
            P = np.array(pts)
            if len(P) < 3: continue
            p0 = P[0]
            p1 = P[np.argmax(((P - p0) ** 2).sum(1))]
            ar = np.linalg.norm(np.cross(P - p0, p1 - p0), axis=1)
            if ar.max() < 1.0: continue          # degenerate side
            p2 = P[np.argmax(ar)]
            n = planes[i][0]
            if np.dot(np.cross(p1 - p0, p2 - p0), n) > 0: p0, p2 = p2, p0
            def axis(o, shift):
                vv = np.array(tuple(o), float); L = np.linalg.norm(vv) or 1.0
                return UVAxis(*(vv / L), offset=shift, scale=1.0 / L)
            ua = axis(ti.s_off, ti.s_shift) if ti else UVAxis(1, 0, 0)
            va = axis(ti.t_off, ti.t_shift) if ti else UVAxis(0, -1, 0)
            solid.sides.append(Side(vmf, [Vec(*p0), Vec(*p1), Vec(*p2)], mat=mat, uaxis=ua, vaxis=va))
        if len(solid.sides) < 4 or not allp: continue
        c = np.mean(allp, 0)
        owner = owner_of.get(id(br))
        (owner.solids if owner is not None else vmf.brushes).append(solid)
        nsolid += 1
    # static props
    for p in bsp.props:
        e = vmf.create_ent('prop_static', model=p.model, origin=p.origin, angles=p.angles, skin=p.skin,
                           solid=int(p.solidity), fademindist=p.min_fade, fademaxdist=p.max_fade)
        if p.scaling != 1: e['uniformscale'] = p.scaling
    with open(dst, 'w') as f: vmf.export(f)
    print(dst, nsolid, 'solids', len(bsp.props), 'props', len(vmf.entities), 'entities')

if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2])
