"""Add the engine's real collision surfaces (hull 1) to a TrickJump trigger file.

Usage: gen_hull.py map.bsp in.triggers out.triggers

Every walkable / surfable piece of hull 1 is written as an 'H' polygon in the
space of the standing player's centre (= origin): plane n.c = d and the polygon
of centre positions where the engine lets the player rest on that surface.
The plugin tests the player's centre against it directly.
Each piece is given to the existing trigger whose visible face it belongs to.
Pieces with no visible face (clip brushes) become new triggers. On hedge-type
surfs the strip at the top of the slope (where you rest on the little ledge)
goes to the ledge trigger above it.
Existing T/P/B lines are kept as they are, so trigger ids and tricks keep working.
"""
import sys, math
from collections import defaultdict
from hull import surfaces, area, clip_poly
from merge import merge

H1 = (16.0, 16.0, 36.0)
def support(n): return sum(H1[k] * abs(n[k]) for k in range(3))

def read(path):
    T = {}; P = []; other = []
    for line in open(path):
        s = line.split()
        if not s: continue
        if s[0] == 'T':
            T[int(s[1])] = [int(s[2]), s[3]]
        elif s[0] == 'P':
            t = int(s[1]); n = tuple(map(float, s[2:5])); d = float(s[5]); nv = int(s[6])
            v = list(map(float, s[7:7 + 3 * nv]))
            P.append((t, n, d, [tuple(v[k*3:k*3+3]) for k in range(nv)]))
        if s[0] == 'H':
            continue  # regenerated
        other.append(line.rstrip('\n'))
    return T, P, other

def pip_xy(pts, x, y):
    """distance from (x,y) to polygon in xy (0 if inside)"""
    inside = False; best = 1e9; k = len(pts)
    for i in range(k):
        ax, ay = pts[i][0], pts[i][1]; bx, by = pts[(i+1) % k][0], pts[(i+1) % k][1]
        if (ay > y) != (by > y) and x < (bx - ax) * (y - ay) / ((by - ay) or 1e-9) + ax:
            inside = not inside
        ex, ey = bx - ax, by - ay; L = ex*ex + ey*ey
        t = 0 if L == 0 else max(0, min(1, ((x-ax)*ex + (y-ay)*ey) / L))
        best = min(best, math.hypot(x - ax - t*ex, y - ay - t*ey))
    return 0.0 if inside else best

def plane_z(n, d, x, y):
    return (d - n[0]*x - n[1]*y) / n[2]

def main(bsp, src, dst, drop=()):
    T, P, other = read(src)
    # triggers we don't want (e.g. 'hedge'): remove them and their faces
    gone = {t for t, (k, name) in T.items() if any(name.rstrip('0123456789') == d for d in drop)}
    if gone:
        T = {t: v for t, v in T.items() if t not in gone}
        P = [p for p in P if p[0] not in gone]
        keep = []
        for line in other:
            s2 = line.split()
            if s2 and s2[0] in ('T', 'P', 'B') and int(s2[1]) in gone:
                continue
            keep.append(line)
        other = keep
    LEDGES = False   # ledge strips on top of surfs are not wanted (floppytown: hedges were removed)
    B, res = surfaces(bsp)
    frags = []
    for poly, n, od in res:
        if area(poly) < 2: continue
        s = support(n)
        rd = od - s
        # centre positions: hull space == origin == box centre for the standing hull
        frags.append(dict(pts=poly, n=n, d=rd, hd=od))

    def samples(f):
        pts = f['pts']; c = [sum(p[k] for p in pts) / len(pts) for k in range(3)]
        out = [c] + [tuple(c[k] + 0.7 * (p[k] - c[k]) for k in range(3)) for p in pts]
        return out

    def owner(f, H=H1):
        """existing trigger whose visible face this collision piece belongs to:
        same plane direction, collision plane a player-box above the face
        (compilers expand slopes a bit differently, so allow some slack) and
        the player's centre over (or right next to) the face"""
        votes = defaultdict(float)
        n = f['n']; s = sum(H[k] * abs(n[k]) for k in range(3))
        for sp in samples(f):
            best = None; bd = 1e9
            for t, pn, pd, ppts in P:
                if T.get(t, [9])[0] > 1: continue
                if pn[0]*n[0] + pn[1]*n[1] + pn[2]*n[2] < 0.995: continue
                off = f['hd'] - pd
                if off < s - 16 or off > s + 6: continue
                dxy = pip_xy(ppts, sp[0], sp[1])
                if dxy > 18: continue
                sc = dxy + abs(off - s) * 0.5
                if sc < bd: bd = sc; best = t
            if best: votes[best] += 1
        return max(votes, key=votes.get) if votes else None

    for f in frags:
        f['t'] = owner(f)

    # collision that runs past the visible face (e.g. ground up to a hedge
    # slope): same plane and touching a matched piece -> same trigger
    def same_plane(a, b):
        return abs(a['d'] - b['d']) < 0.5 and sum(a['n'][k] * b['n'][k] for k in range(3)) > 0.999
    def touch_pts(a, b):
        for p in a['pts']:
            for q in b['pts']:
                if abs(p[0]-q[0]) + abs(p[1]-q[1]) + abs(p[2]-q[2]) < 1.5: return True
        return False
    changed = True
    while changed:
        changed = False
        for f in frags:
            if f['t']: continue
            for g in frags:
                if g['t'] and same_plane(f, g) and touch_pts(f, g):
                    f['t'] = g['t']; changed = True; break

    # new triggers for collision with no visible face
    nid = max(T) + 1
    count = defaultdict(int)
    for t, (k, name) in T.items():
        base = name.rstrip('0123456789'); num = name[len(base):]
        if num.isdigit(): count[base] = max(count[base], int(num))
    un = [f for f in frags if not f['t']]
    par = list(range(len(un)))
    def find(x):
        while par[x] != x: par[x] = par[par[x]]; x = par[x]
        return x
    def touch(a, b):
        if (a['n'][2] >= 0.7) != (b['n'][2] >= 0.7): return False
        for p in a['pts']:
            for q in b['pts']:
                if abs(p[0]-q[0]) + abs(p[1]-q[1]) + abs(p[2]-q[2]) < 1.5: return True
        return False
    for i in range(len(un)):
        for j in range(i + 1, len(un)):
            if touch(un[i], un[j]): par[find(i)] = find(j)
    groups = defaultdict(list)
    for i, f in enumerate(un): groups[find(i)].append(f)
    added = []
    # small pieces with no visible face (seams of bumpy ground, slivers) join
    # the trigger they touch instead of becoming a trigger of their own
    for g in groups.values():
        tot = sum(area(f['pts']) for f in g)
        if tot >= 1500: continue
        best = None
        for f in g:
            for m in frags:
                if m['t'] and touch_pts(f, m):
                    if (m['n'][2] >= 0.7) == (f['n'][2] >= 0.7) or not best:
                        best = m['t']
                    if (m['n'][2] >= 0.7) == (f['n'][2] >= 0.7): break
            if best: break
        if best and not (g[0]['n'][2] >= 0.7 and T[best][0] == 1):   # floor strip under a surf stays a -foot
            for f in g: f['t'] = best
    groups = {k: [f for f in g if not f['t']] for k, g in groups.items()}
    groups = {k: g for k, g in groups.items() if g}
    for g in groups.values():
        if sum(area(f['pts']) for f in g) < 200: continue   # slivers
        kind = 0 if g[0]['n'][2] >= 0.7 else 1
        foot = None
        for f in g:
            for m in frags:
                if m['t'] and T[m['t']][0] == 1 and touch_pts(f, m):
                    foot = T[m['t']][1]; break
            if foot: break
        if foot and kind == 0 and ('%s-foot' % foot) not in [v[1] for v in T.values()]:
            name = '%s-foot' % foot
        else:
            base = 'spot' if kind == 0 else 'surf'
            count[base] += 1
            name = '%s%d' % (base, count[base])
        T[nid] = [kind, name]
        added.append(nid)
        for f in g: f['t'] = nid
        nid += 1

    # hedge ledge: top strip of a surf piece goes to the floor trigger whose face
    # sits right above the slope's top edge (the small ledge you rest on)
    ledge_split = 0
    out = []
    for f in frags:
        if not f['t']: continue
        n = f['n']
        if T[f['t']][0] == 1 and 0.05 < n[2] < 0.7:
            zt = max(p[2] for p in f['pts'])
            # horizontal direction up the slope
            hx, hy = -n[0], -n[1]; L = math.hypot(hx, hy); hx /= L; hy /= L
            top = [p for p in f['pts'] if p[2] > zt - 0.5]
            mx = sum(p[0] for p in top) / len(top); my = sum(p[1] for p in top) / len(top)
            ftop = zt - H1[2]          # feet height when the centre is at the top edge
            cx, cy = mx + hx * 16, my + hy * 16   # where the box's leading edge is
            led = None
            for t, pn, pd, ppts in P:
                if T.get(t, [9])[0] != 0 or pn[2] < 0.99: continue
                if abs(plane_z(pn, pd, cx, cy) - ftop) > 12: continue
                if pip_xy(ppts, cx, cy) > 6: continue
                led = t; break
            if led and LEDGES:
                # cut the strip within 8 units (horizontally) of the top edge
                cut_d = hx * mx + hy * my - 8.0
                lo = clip_poly(f['pts'], (hx, hy, 0.0), cut_d, False)
                hi = clip_poly(f['pts'], (hx, hy, 0.0), cut_d, True)
                if lo: out.append((f['t'], n, f['hd'], lo))
                if hi: out.append((led, n, f['hd'], hi)); ledge_split += 1
                continue
        out.append((f['t'], n, f['hd'], f['pts']))

    # crouched players collide with hull 3: give each hull-3 piece the trigger
    # of the hull-1 piece right above it (same direction, same spot in x/y)
    B3, res3 = surfaces(bsp, hull=3)
    out3 = []
    def xy_clip(pts, ref):
        # keep the part of pts whose x/y lies inside convex polygon ref
        k = len(ref)
        # orientation of ref in xy
        sa = sum(ref[i][0] * ref[(i+1) % k][1] - ref[(i+1) % k][0] * ref[i][1] for i in range(k))
        for i in range(k):
            a, b = ref[i], ref[(i+1) % k]
            ex, ey = b[0] - a[0], b[1] - a[1]
            if abs(ex) + abs(ey) < 1e-6: continue
            # inward normal in xy
            nx, ny = (-ey, ex) if sa > 0 else (ey, -ex)
            L = math.hypot(nx, ny); nx /= L; ny /= L
            pts = clip_poly(pts, (nx, ny, 0.0), nx * a[0] + ny * a[1], True)
            if not pts: return []
        return pts
    lost3 = 0
    lost = []
    for poly, n, od in res3:
        if area(poly) < 2: continue
        got = False
        for t, n1, hd1, p1 in out:
            if sum(n[k] * n1[k] for k in range(3)) < 0.999: continue
            off = hd1 - od
            if off < -1 or off > 24: continue
            # vertical gap between the two planes at this spot must be the
            # crouch difference, not another surface further down
            if n[2] >= 0.7 and abs(off - 18 * n[2]) > 6: continue
            piece = xy_clip(poly, p1)
            if piece and area(piece) > 0.5:
                out3.append((t, n, od, piece)); got = True
        if not got:
            lost3 += 1
            lost.append(dict(pts=poly, n=n, hd=od, d=od))

    # crouch-only places (tunnels, low gaps): the visible face they belong to,
    # otherwise a trigger of their own
    H3 = (16.0, 16.0, 18.0)
    for f in lost:
        f['t'] = owner(f, H3)
    un3 = [f for f in lost if not f['t']]
    par3 = list(range(len(un3)))
    def find3(x):
        while par3[x] != x: par3[x] = par3[par3[x]]; x = par3[x]
        return x
    for i in range(len(un3)):
        for j in range(i + 1, len(un3)):
            if touch(un3[i], un3[j]): par3[find3(i)] = find3(j)
    g3 = defaultdict(list)
    for i, f in enumerate(un3): g3[find3(i)].append(f)
    for g in g3.values():
        if sum(area(f['pts']) for f in g) < 150: continue
        kind = 0 if g[0]['n'][2] >= 0.7 else 1
        count['duck'] += 1
        T[nid] = [kind, 'duck%d' % count['duck']]
        added.append(nid)
        for f in g: f['t'] = nid
        nid += 1
    for f in lost:
        if f['t']:
            out3.append((f['t'], f['n'], f['hd'], f['pts']))
    print('crouch-only pieces', len(lost), 'given to visible faces', sum(1 for f in lost if f['t'] and f not in un3), 'new duck triggers', count['duck'])

    nb = (len(out), len(out3))
    out = merge(out)
    out3 = merge(out3)
    print('merged pieces: standing %d -> %d, crouched %d -> %d' % (nb[0], len(out), nb[1], len(out3)))
    lines = []
    tl = []
    for line in other:
        lines.append(line)
    for t in added:
        lines.append('T %d %d %s' % (t, T[t][0], T[t][1]))
    lines.append('; H <id> nx ny nz dist n x y z ...  collision surface (hull 1, standing player): plane and polygon of player-centre positions')
    for t, n, d, pts in out:
        if len(pts) > 60: continue
        lines.append('H %d %.4f %.4f %.4f %.2f %d %s' % (t, n[0], n[1], n[2], d, len(pts), ' '.join('%.1f %.1f %.1f' % p for p in pts)))
    lines.append('; K <id> ...  same for a crouched player (hull 3)')
    for t, n, d, pts in out3:
        if len(pts) > 60: continue
        lines.append('K %d %.4f %.4f %.4f %.2f %d %s' % (t, n[0], n[1], n[2], d, len(pts), ' '.join('%.1f %.1f %.1f' % p for p in pts)))
    open(dst, 'w').write('\n'.join(lines) + '\n')
    print('crouch pieces', len(out3), 'hull-3 surfaces with no standing match', lost3)
    print('collision pieces', len(frags), 'matched', sum(1 for f in frags if f['t'] and f['t'] not in added),
          'new triggers', [(t, T[t][1]) for t in added], 'ledge strips', ledge_split, 'H lines', len(out))

if __name__ == '__main__':
    # gen_hull.py map.bsp in.triggers out.triggers [--drop hedge]
    a = sys.argv[1:]
    drop = ()
    if '--drop' in a:
        i = a.index('--drop'); drop = tuple(a[i + 1].split(',')); a = a[:i] + a[i + 2:]
    main(a[0], a[1], a[2], drop)
