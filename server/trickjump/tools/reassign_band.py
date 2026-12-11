"""Move the parts of some triggers that lie inside an x/y box into another trigger.
Usage: reassign_band.py in out target_name x0 x1 y0 y1 name1 [name2 ...]"""
import sys
from hull import clip_poly, area
src, dst, target = sys.argv[1:4]
x0, x1, y0, y1 = map(float, sys.argv[4:8])
srcnames = sys.argv[8:]
lines = [l.rstrip('\n') for l in open(src)]
T = {}
for l in lines:
    s = l.split()
    if s and s[0] == 'T': T[s[3]] = int(s[1])
tgt = T[target]; ids = {T[n] for n in srcnames}
planes = [((1, 0, 0), x0, True), ((1, 0, 0), x1, False), ((0, 1, 0), y0, True), ((0, 1, 0), y1, False)]
out = []; moved = 0
def fmt(s, tid, pts):
    return '%s %d %s %s %s %s %d %s' % (s[0], tid, s[2], s[3], s[4], s[5], len(pts), ' '.join('%.1f %.1f %.1f' % tuple(p) for p in pts))
for l in lines:
    s = l.split()
    if not s or s[0] not in ('P', 'H', 'K') or int(s[1]) not in ids:
        out.append(l); continue
    nv = int(s[6]); v = list(map(float, s[7:7 + 3 * nv])); P = [tuple(v[k*3:k*3+3]) for k in range(nv)]
    inside = P
    for n, d, f in planes:
        inside = clip_poly(inside, n, d, f) if inside else []
    if not inside or area(inside) < 1:
        out.append(l); continue
    # outside = P minus box, as convex pieces: peel off one side at a time
    rest = P
    for n, d, f in planes:
        if not rest: break
        o = clip_poly(rest, n, d, not f)
        if o and area(o) >= 1: out.append(fmt(s, int(s[1]), o))
        rest = clip_poly(rest, n, d, f)
    out.append(fmt(s, tgt, inside)); moved += 1
open(dst, 'w').write('\n'.join(out) + '\n')
print('moved', moved, 'pieces into', target)
