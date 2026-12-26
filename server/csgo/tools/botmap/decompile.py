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
    LADDER, PCLIP, NCLIP, DETAIL = 0x20000000, 0x10000, 0x20000, 0x8000000
    detail = vmf.create_ent('func_detail')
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
        # tool brushes: the texture left in the file is often a leftover, the contents say what it is
        cv = br.contents.value
        tool = all(sd.mat.lower().startswith('tools/') for sd in solid.sides)
        if tool and cv & (PCLIP | NCLIP) and 'clip' not in solid.sides[0].mat.lower():
            for sd in solid.sides: sd.mat = 'tools/toolsclip' if cv & NCLIP and cv & PCLIP else 'tools/toolsnpcclip' if cv & NCLIP else 'tools/toolsplayerclip'
        elif not cv & (PCLIP | NCLIP) and any('clip' in sd.mat.lower() and sd.mat.lower().startswith('tools/') for sd in solid.sides):
            # hidden sides of a normal brush carrying a leftover clip texture would turn all of it into a clip
            for sd in solid.sides:
                if sd.mat.lower().startswith('tools/') and 'clip' in sd.mat.lower(): sd.mat = 'tools/toolsinvisibleladder' if cv & LADDER else 'tools/toolsnodraw'
            if cv & LADDER and tool:
                for sd in solid.sides: sd.mat = 'tools/toolsinvisibleladder'
        elif tool and cv & LADDER:
            for sd in solid.sides: sd.mat = 'tools/toolsinvisibleladder'
        c = np.mean(allp, 0)
        owner = owner_of.get(id(br))
        if owner is not None and owner['origin', '']:
            # brush models of entities with an origin are stored relative to it
            from srctools.math import Angle
            solid.localise(Vec.from_str(owner['origin']), Angle.from_str(owner['angles', '0 0 0']))
        if owner is not None: owner.solids.append(solid)
        elif cv & DETAIL and not cv & (PCLIP | NCLIP): detail.solids.append(solid)
        else: vmf.brushes.append(solid)
        nsolid += 1
    if not detail.solids: detail.remove()
    # static props
    for p in bsp.props:
        if p.model.lower().endswith('pi_fern.mdl'): continue      # loose plants, removed on request
        e = vmf.create_ent('prop_static', model=p.model, origin=p.origin, angles=p.angles, skin=p.skin,
                           solid=int(p.solidity), fademindist=p.min_fade, fademaxdist=p.max_fade)
        fl = str(p.flags)
        if 'NO_SHADOW' in fl: e['disableshadows'] = 1
        if 'NO_SELF_SHADOWING' in fl: e['disableselfshadowing'] = 1
        if 'NO_PER_VERTEX_LIGHTING' in fl: e['disablevertexlighting'] = 1
        if p.scaling != 1: e['uniformscale'] = p.scaling
    SWAY = ('sway/', 'wad_sway', 'decals/sway')
    def is_sway(m): m = m.lower(); return any(k in m for k in SWAY) and 'player_clip' not in m
    for e in list(vmf.entities):
        mdl = (e['model', ''] + ' ' + e['texture', '']).lower()
        if 'sway' in mdl and e['classname'] in ('infodecal', 'prop_dynamic', 'prop_dynamic_override', 'prop_static', 'info_overlay'):
            e.remove(); continue
        if e.solids and all(all(is_sway(sd.mat) or sd.mat.lower().startswith('tools/') for sd in s.sides) for s in e.solids) \
                and any(is_sway(sd.mat) for s in e.solids for sd in s.sides):
            e.remove()
    for s in list(vmf.brushes):
        if any(is_sway(sd.mat) for sd in s.sides):
            for sd in s.sides:
                if is_sway(sd.mat): sd.mat = 'tools/toolsnodraw'
    with open(dst, 'w') as f: vmf.export(f)
    print(dst, nsolid, 'solids', len(bsp.props), 'props', len(vmf.entities), 'entities')

if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2])
