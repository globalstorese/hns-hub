# KAYTOS Unique Backpack (green / silver, 'Cream' patch) - based on Rainbow Backpack v2: rounded, smooth-shaded adventurer's pack.
# Rainbow fabric (smooth fade), brown leather straps, gold buckles, cream bedroll.
import math, sys, random
from PIL import Image, ImageDraw, ImageFilter
sys.path.insert(0, '/home/claude/hat/work'); from mdlread import read
bones, W, verts = read('/mnt/user-data/uploads/player/gign/gign.mdl')
BI = {b[0]: i for i, b in enumerate(bones)}
BONE_UP, BONE_LO = BI['Bip01 Spine3'], BI['Bip01 Spine2']

# ------------------------------------------------------------------ texture 512x512
# fabric: x 0..512, y 0..320  (rainbow fade along v = height on the pack)
# leather: y 320..416 · piping: y 416..448 · gold: y 448..480 · cream bedroll: y 480..512
T = 512
im = Image.new('RGB', (T, T))
px = im.load()
STOPS = [(0.00, (18, 120, 72)), (0.30, (30, 170, 96)), (0.55, (70, 200, 120)), (0.75, (150, 190, 170)),
         (0.88, (190, 200, 198)), (1.00, (150, 160, 160))]
def rainbow(t):
    for (a, ca), (b, cb) in zip(STOPS, STOPS[1:]):
        if t <= b:
            k = (t - a) / (b - a); k = k * k * (3 - 2 * k)
            return tuple(int(ca[i] + (cb[i] - ca[i]) * k) for i in range(3))
    return STOPS[-1][1]
random.seed(7)
for y in range(320):
    c = rainbow(y / 319)
    for x in range(T):
        weave = 0.94 + 0.06 * (((x >> 1) + (y >> 1)) & 1)           # soft canvas weave
        k = weave * (0.97 + 0.03 * math.sin(x / 7.0) * math.sin(y / 5.0))
        px[x, y] = tuple(min(255, int(v * k)) for v in c)
d = ImageDraw.Draw(im)
for x in range(T):                                                 # leather
    for y in range(320, 416):
        k = 0.9 + 0.1 * math.sin(x / 3.1 + y / 17.0) + random.uniform(-.03, .03)
        px[x, y] = (int(44 * k), int(62 * k), int(54 * k))
for x in range(6, T, 14): d.line([x, 330, x + 6, 330], fill=(190, 198, 200)); d.line([x, 406, x + 6, 406], fill=(190, 198, 200))   # stitching
for y in range(416, 448):                                          # silver piping
    k = 0.8 + 0.25 * math.sin((y - 416) / 32 * math.pi)
    d.line([0, y, T, y], fill=(int(200 * k), int(206 * k), int(212 * k)))
for x in range(T):                                                 # gold
    for y in range(448, 480):
        k = 0.72 + 0.4 * math.sin((x * 0.7 - y) / 6.0)
        px[x, y] = (min(255, int(210 * k)), min(255, int(216 * k)), min(255, int(222 * k)))
for x in range(T):                                                 # cream bedroll with two rainbow pinstripes
    for y in range(480, 512):
        px[x, y] = (196, 202, 204)
for x in range(0, T, 64):
    d.rectangle([x + 20, 480, x + 26, 512], fill=(24, 140, 80)); d.rectangle([x + 30, 480, x + 36, 512], fill=(24, 140, 80))
PX0, PY0, PX1, PY1 = 8, 96, 232, 208
pw, ph = PX1 - PX0, PY1 - PY0
patch = Image.new('RGB', (pw, ph)); pp = patch.load()
for x in range(pw):
    for y in range(ph):
        t = 0.5 + 0.5 * math.sin((x * 0.6 - y) / 18.0)
        v = int(176 + 50 * t)
        pp[x, y] = (v - 6, v, v + 4)                                  # brushed silver
pd = ImageDraw.Draw(patch)
pd.rounded_rectangle([3, 3, pw - 4, ph - 4], radius=16, outline=(20, 110, 64), width=5)
pd.rounded_rectangle([10, 10, pw - 11, ph - 11], radius=11, outline=(120, 130, 134), width=1)
from PIL import ImageFont
f = ImageFont.truetype('/usr/share/fonts/truetype/google-fonts/Lora-Italic-Variable.ttf', 72); f.set_variation_by_axes([700])
bb = pd.textbbox((0, 0), 'Cream', font=f); tw, th = bb[2] - bb[0], bb[3] - bb[1]
tx, ty = (pw - tw) // 2 - bb[0], (ph - th) // 2 - bb[1] - 2
pd.text((tx + 2, ty + 3), 'Cream', font=f, fill=(90, 100, 104))
pd.text((tx, ty), 'Cream', font=f, fill=(16, 128, 70))
im.paste(patch, (PX0, PY0))
im.quantize(colors=256, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE).save('pack_unique.bmp')
im.save('/tmp/packu_tex.png')

FAB = lambda v: (0.5, 0.01 + 0.60 * min(1, max(0, v)))           # v 0..1 top->bottom of the pack
LEA = (0.645, 0.80)
PIP = (0.835, 0.86)
GLD = (0.90, 0.92)
CRM = (0.96, 0.98)

ZTOP, ZBOT = 57.5, 33.0
def fab_v(z): return (ZTOP - z) / (ZTOP - ZBOT)

# ------------------------------------------------------------------ mesh building
parts = []                                    # each part: list of triangles [(p, uv)]*3, smooth flag
def part(smooth=True):
    p = {'tris': [], 'smooth': smooth}; parts.append(p); return p

def quad(P, a, b, c, d):
    P['tris'].append((a, b, c)); P['tris'].append((a, c, d))

def superellipse(a, b, n, t):
    c, s = math.cos(t), math.sin(t)
    return (a * math.copysign(abs(c) ** (2 / n), c), b * math.copysign(abs(s) ** (2 / n), s))

def rounded_body(cx, cy, rings, seg, uvf, n=4.0, cap_top=True, cap_bot=True, P=None):
    # rings: list of (z, half_x, half_y, y_offset). Builds a smooth rounded tube with caps.
    P = P or part()
    R = []
    for (z, ax, ay, yo) in rings:
        R.append([(cx + superellipse(ax, ay, n, 2 * math.pi * k / seg)[0],
                   cy + yo + superellipse(ax, ay, n, 2 * math.pi * k / seg)[1], z) for k in range(seg)])
    for i in range(len(R) - 1):
        for k in range(seg):
            j = (k + 1) % seg
            quad(P, *[(p, uvf(p)) for p in (R[i][k], R[i][j], R[i + 1][j], R[i + 1][k])])
    for ring, on in ((R[0], cap_bot), (R[-1], cap_top)):
        if not on: continue
        cxz = (sum(p[0] for p in ring) / seg, sum(p[1] for p in ring) / seg, ring[0][2])
        for k in range(seg):
            j = (k + 1) % seg
            P['tris'].append(((cxz, uvf(cxz)), (ring[k], uvf(ring[k])), (ring[j], uvf(ring[j]))))
    return P

def box(x0, x1, y0, y1, z0, z1, uv, smooth=False):
    P = part(smooth)
    v = [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0), (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)]
    U = lambda p: uv if not callable(uv) else uv(p)
    for f in ((0, 1, 2, 3), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)):
        quad(P, *[(v[i], U(v[i])) for i in f])
    return P

def tube_x(x0, x1, cy, cz, r, uv, seg=16):
    P = part(True)
    for k in range(seg):
        a0, a1 = 2 * math.pi * k / seg, 2 * math.pi * (k + 1) / seg
        pt = lambda x, a: (x, cy + r * math.cos(a), cz + r * math.sin(a))
        quad(P, *[(q, uv) for q in (pt(x0, a0), pt(x1, a0), pt(x1, a1), pt(x0, a1))])
    for x in (x0, x1):
        c = (x, cy, cz)
        for k in range(seg):
            a0, a1 = 2 * math.pi * k / seg, 2 * math.pi * (k + 1) / seg
            P['tris'].append(((c, uv), ((x, cy + r * math.cos(a0), cz + r * math.sin(a0)), uv), ((x, cy + r * math.cos(a1), cz + r * math.sin(a1)), uv)))
    return P

def strap(points, w, th, uv):
    # flat band along a polyline (points in y/z at fixed x set per point), thickness th outwards (+y)
    P = part(False)
    for (a, b) in zip(points, points[1:]):
        (xa, ya, za), (xb, yb, zb) = a, b
        q = [(xa - w, ya, za), (xa + w, ya, za), (xb + w, yb, zb), (xb - w, yb, zb)]
        quad(P, *[(p, uv) for p in q])
        q2 = [(p[0], p[1] + th, p[2]) for p in q]
        quad(P, *[(p, uv) for p in q2])
        for i in range(4):
            j = (i + 1) % 4
            quad(P, (q[i], uv), (q[j], uv), (q2[j], uv), (q2[i], uv))
    return P

FABUV = lambda p: FAB(fab_v(p[2]))
Y0 = 2.6                                   # touches the player's back
D = 9.4                                    # depth of the pack
CY = Y0 + D / 2

# main body: rounded, a bit wider at the bottom, domed top
rings = []
for i in range(9):
    t = i / 8
    z = ZBOT + (ZTOP - 2.2 - ZBOT) * t
    ax = 7.4 - 0.9 * t
    ay = D / 2 + 0.5 * math.sin(math.pi * t)          # belly bulge
    rings.append((z, ax, ay, 0.35 * math.sin(math.pi * t)))
for i, f in enumerate((0.85, 0.6, 0.25)):             # domed top
    rings.append((ZTOP - 2.2 + 2.2 * (1 - f ** 1.4) + 0.0, (7.4 - 0.9) * f + 0.4, (D / 2) * f + 0.4, 0.2))
rounded_body(0, CY, rings, 24, FABUV, n=3.2)

# flap: a curved lid over the top that hangs down the outside, white piping on its edge
flap = part(True)
FS = 16
def flap_pt(s, t):
    # s across (-1..1), t from the back over the top (0) and down the outside (1)
    x = s * (7.0 + 0.3 * t)
    if t < 0.35:
        k = t / 0.35
        y = Y0 + 1.0 + (D - 0.6) * k
        z = ZTOP + 0.6 - 0.9 * k * k
    else:
        k = (t - 0.35) / 0.65
        y = Y0 + D + 0.7 + 0.6 * math.sin(math.pi * k * 0.8)
        z = ZTOP - 0.3 - 10.5 * k
        z += 2.2 * (abs(s) ** 2) * k                   # rounded bottom corners of the flap
    return (x, y, z)
for i in range(FS):
    for j in range(8):
        s0, s1 = -1 + 2 * i / FS, -1 + 2 * (i + 1) / FS
        t0, t1 = j / 8, (j + 1) / 8
        q = [flap_pt(s0, t0), flap_pt(s1, t0), flap_pt(s1, t1), flap_pt(s0, t1)]
        quad(flap, *[(p, FAB(fab_v(p[2]))) for p in q])
pip = part(False)
for i in range(FS):
    s0, s1 = -1 + 2 * i / FS, -1 + 2 * (i + 1) / FS
    a, b = flap_pt(s0, 1.0), flap_pt(s1, 1.0)
    q = [a, b, (b[0], b[1] + 0.25, b[2] - 0.7), (a[0], a[1] + 0.25, a[2] - 0.7)]
    quad(pip, *[(p, PIP) for p in q])

# padded front pocket with a piped flap
rounded_body(0, Y0 + D + 1.6, [(35.2, 5.2, 1.6, 0), (37.0, 5.6, 2.0, 0), (41.5, 5.6, 2.0, 0), (43.4, 5.1, 1.6, 0)], 20, FABUV, n=3.0)
rounded_body(0, Y0 + D + 2.0, [(42.0, 5.5, 1.9, 0), (43.8, 5.8, 2.1, 0), (44.6, 5.4, 1.7, 0)], 20, lambda p: FAB(fab_v(p[2]) * 0.9), n=3.0)
box(-5.6, 5.6, Y0 + D + 3.9, Y0 + D + 4.15, 41.6, 42.2, PIP)

# 'Cream' name patch on the outward face of the pocket, following its curve
PAT = part(False)
PCY, PAY, PAX = Y0 + D + 1.6, 2.0, 5.6
def pocket_y(x): return PCY + PAY * max(0.0, 1 - abs(x / PAX) ** 3) ** (1 / 3)
XS, ZB, ZT = 4.7, 35.6, 41.3
NX = 14
def puv(x, z): return ((PX0 + (XS - x) / (2 * XS) * pw) / T, (PY0 + (ZT - z) / (ZT - ZB) * ph) / T)
for i in range(NX):
    x0, x1 = -XS + 2 * XS * i / NX, -XS + 2 * XS * (i + 1) / NX
    q = [(x0, pocket_y(x0) + 0.18, ZT), (x1, pocket_y(x1) + 0.18, ZT), (x1, pocket_y(x1) + 0.18, ZB), (x0, pocket_y(x0) + 0.18, ZB)]
    quad(PAT, *[(p, puv(p[0], p[2])) for p in q])

# side pockets
for sx in (-1, 1):
    rounded_body(sx * 7.6, CY + 0.6, [(35.0, 1.4, 3.2, 0), (36.5, 1.7, 3.6, 0), (41.0, 1.7, 3.6, 0), (42.0, 1.4, 3.2, 0)], 14, FABUV, n=3.0)

# leather straps down the flap and the pocket, with gold buckles
strap([(0, Y0 + D + 1.15, ZTOP + 0.4), (0, Y0 + D + 1.5, ZTOP - 4.0), (0, Y0 + D + 1.3, ZTOP - 10.6)], 1.0, 0.35, LEA)
for z in (ZTOP - 8.2,):
    yb = Y0 + D + (1.75 if z > 45 else 4.05)
    box(-1.5, 1.5, yb, yb + 0.55, z - 1.2, z + 1.2, GLD)
    box(-0.9, 0.9, yb + 0.5, yb + 0.6, z - 0.6, z + 0.6, LEA)

# carry handle on top
strap([(0, Y0 + 2.0, ZTOP + 0.4), (0, Y0 + 3.0, ZTOP + 2.6), (0, Y0 + 5.8, ZTOP + 2.6), (0, Y0 + 6.8, ZTOP + 0.4)], 0.8, 0.6, LEA)

# shoulder straps: from the top of the pack over the shoulders, then down the chest
for sx in (-4.4, 4.4):
    strap([(sx, Y0 + 0.2, ZTOP - 0.5), (sx, Y0 - 2.6, 59.0), (sx * 1.02, Y0 - 6.4, 58.0), (sx * 1.05, Y0 - 9.2, 52.0)], 1.2, 0.4, LEA)
    strap([(sx, Y0 + 0.2, 36.0), (sx * 1.2, Y0 - 1.0, 38.0)], 1.0, 0.4, LEA)

# bedroll under the pack, tied with two straps
tube_x(-8.6, 8.6, CY + 0.4, ZBOT - 2.6, 3.0, CRM)
for x in (-5.0, 5.0):
    tube_x(x - 0.7, x + 0.7, CY + 0.4, ZBOT - 2.6, 3.25, LEA)

# ------------------------------------------------------------------ normals + SMD
def bone(p): return BONE_UP if p[2] >= 46 else BONE_LO
out = []
for P in parts:
    fn = []
    for (a, b, c) in P['tris']:
        p0, p1, p2 = a[0], b[0], c[0]
        ux, uy, uz = [p1[i] - p0[i] for i in range(3)]; vx, vy, vz = [p2[i] - p0[i] for i in range(3)]
        n = (uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx); l = math.sqrt(sum(q * q for q in n)) or 1
        fn.append(tuple(q / l for q in n))
    acc = {}
    if P['smooth']:
        # average normals per position; flip each face normal to point away from the part centre first
        cen = [sum(t[k][0][i] for t in P['tris'] for k in range(3)) / (3 * len(P['tris'])) for i in range(3)]
        for (tri, n) in zip(P['tris'], fn):
            mid = [sum(v[0][i] for v in tri) / 3 for i in range(3)]
            if sum((mid[i] - cen[i]) * n[i] for i in range(3)) < 0: n = tuple(-q for q in n)
            for v in tri:
                key = tuple(round(q, 2) for q in v[0]); a = acc.setdefault(key, [0, 0, 0])
                for i in range(3): a[i] += n[i]
    for (tri, n) in zip(P['tris'], fn):
        for side, order in enumerate(((0, 1, 2), (0, 2, 1))):  # both sides
            vs = []
            for k in order:
                p, uv = tri[k]
                if P['smooth']:
                    a = acc[tuple(round(q, 2) for q in p)]; l = math.sqrt(sum(q * q for q in a)) or 1; nn = [q / l for q in a]
                else:
                    nn = list(n) if side == 0 else [-q for q in n]
                vs.append((p, uv, nn))
            out.append(vs)

def smd(path, with_tris):
    L = ['version 1', 'nodes'] + [f'{i} "{n}" {p}' for i, (n, p, v) in enumerate(bones)] + ['end', 'skeleton', 'time 0']
    L += [f'{i} ' + ' '.join(f'{x:.6f}' for x in v) for i, (n, p, v) in enumerate(bones)] + ['end']
    if with_tris:
        L.append('triangles')
        for t in out:
            L.append('pack_unique.bmp')
            for (p, (u, v), nn) in t:
                L.append(f'{bone(p)} {p[0]:.4f} {p[1]:.4f} {p[2]:.4f} {nn[0]:.4f} {nn[1]:.4f} {nn[2]:.4f} {u:.4f} {1 - v:.4f}')
        L.append('end')
    open(path, 'w').write('\n'.join(L) + '\n')

smd('pack.smd', True); smd('idle.smd', False)
open('pack.qc', 'w').write('\n'.join(['$modelname kaytos_packu.mdl', '$cd .', '$cdtexture .', '$scale 1.0', '$body "pack" "pack"',
                                       '$sequence "idle" "idle" fps 1 loop']) + '\n')
print(len(out), 'tris')
