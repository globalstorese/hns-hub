# KAYTOS rainbow backpack: an original low-poly adventurer's pack (body, buckled flap,
# front pocket, bedroll, shoulder straps, canteen) in rainbow fabric. Worn on the back.
import math, sys, random
from PIL import Image, ImageDraw, ImageFilter
sys.path.insert(0, '/home/claude/hat/work'); from mdlread import read
bones, W, verts = read('/mnt/user-data/uploads/player/gign/gign.mdl')
BI = {b[0]: i for i, b in enumerate(bones)}
BONE_UP, BONE_LO = BI['Bip01 Spine3'], BI['Bip01 Spine2']

# ------------------------------------------------------------------ texture 256x256
# top half: rainbow fabric stripes (v 0..0.5) · bottom-left: dark leather · bottom-right: gold
T = 256
im = Image.new('RGB', (T, T)); d = ImageDraw.Draw(im)
RB = [(232, 48, 64), (247, 132, 36), (250, 214, 48), (60, 196, 92), (40, 150, 232), (88, 82, 214), (168, 72, 210)]
band = (T // 2) / len(RB)
for i, c in enumerate(RB):
    d.rectangle([0, int(i * band), T, int((i + 1) * band)], fill=c)
fab = im.crop((0, 0, T, T // 2)).filter(ImageFilter.GaussianBlur(1.2)); im.paste(fab, (0, 0))
random.seed(3); px = im.load()
for y in range(T // 2):                                   # woven fabric grain + soft shading
    for x in range(T):
        r, g, b = px[x, y]
        k = 0.92 + 0.08 * ((x + y) % 4 < 2) + random.uniform(-0.03, 0.03)
        px[x, y] = (min(255, int(r * k)), min(255, int(g * k)), min(255, int(b * k)))
for y in range(0, T // 2, 18):                            # stitch lines
    for x in range(4, T, 8): d.line([x, y + 1, x + 3, y + 1], fill=(255, 255, 255))
d.rectangle([0, T // 2, T // 2, T], fill=(58, 38, 70))  # leather (deep violet)
for y in range(T // 2, T, 6): d.line([0, y, T // 2, y], fill=(70, 48, 84))
for x in range(T // 2, T):                                # gold
    for y in range(T // 2, T):
        k = 0.75 + 0.35 * math.sin((x - y) / 9.0)
        px[x, y] = (min(255, int(235 * k)), min(255, int(185 * k)), int(70 * k))
im.quantize(colors=256, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE).save('pack_rainbow.bmp')
im.save('/tmp/pack_tex.png')

# ------------------------------------------------------------------ geometry helpers
# player space: back is +y, z up. Body sits against the upper back.
tris = []                                                 # (p, uv, bone) x3
ZMIN, ZMAX = 30.0, 58.0

def fabric_uv(p, n):
    v = 0.02 + 0.46 * (ZMAX - p[2]) / (ZMAX - ZMIN)        # stripes follow height
    if abs(n[0]) > 0.6: u = 0.5 + p[1] / 40.0
    else: u = 0.5 + p[0] / 24.0
    return (min(.99, max(.01, u)), min(.49, max(.01, v)))

def leather_uv(p, n): return (0.05 + 0.4 * ((p[0] + p[1] + 20) % 10) / 10, 0.55 + 0.4 * ((p[2] % 10) / 10))
def gold_uv(p, n): return (0.55 + 0.4 * ((p[0] + 10) % 6) / 6, 0.55 + 0.4 * ((p[2] % 6) / 6))

def bone(p): return BONE_UP if p[2] >= 46 else BONE_LO

def face(pts, uvf):
    # polygon (convex, ordered) -> triangles, both windings so it shows from any side
    p0 = pts[0]
    ux, uy, uz = [pts[1][i] - p0[i] for i in range(3)]; vx, vy, vz = [pts[2][i] - p0[i] for i in range(3)]
    n = (uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx); l = math.sqrt(sum(q * q for q in n)) or 1; n = tuple(q / l for q in n)
    for i in range(1, len(pts) - 1):
        a, b, c = pts[0], pts[i], pts[i + 1]
        for tri in ((a, b, c), (a, c, b)):
            tris.append([(q, uvf(q, n), bone(q)) for q in tri])

def box(x0, x1, y0, y1, z0, z1, uvf, bev=0.0, taper=0.0):
    # box with chamfered vertical edges (bev) and a top narrower by taper
    def ring(z, t):
        s = t
        xa, xb = x0 + s, x1 - s
        if bev <= 0: return [(xa, y0, z), (xb, y0, z), (xb, y1, z), (xa, y1, z)]
        return [(xa + bev, y0, z), (xb - bev, y0, z), (xb, y0 + bev, z), (xb, y1 - bev, z),
                (xb - bev, y1, z), (xa + bev, y1, z), (xa, y1 - bev, z), (xa, y0 + bev, z)]
    lo, hi = ring(z0, 0), ring(z1, taper)
    n = len(lo)
    for i in range(n):
        j = (i + 1) % n
        face([lo[i], lo[j], hi[j], hi[i]], uvf)
    face(lo, uvf); face(hi, uvf)

def cylinder_x(x0, x1, cy, cz, r, uvf, seg=12):
    for k in range(seg):
        a0, a1 = 2 * math.pi * k / seg, 2 * math.pi * (k + 1) / seg
        p = lambda x, a: (x, cy + r * math.cos(a), cz + r * math.sin(a))
        face([p(x0, a0), p(x1, a0), p(x1, a1), p(x0, a1)], uvf)
    for x in (x0, x1):
        face([(x, cy + r * math.cos(2 * math.pi * k / seg), cz + r * math.sin(2 * math.pi * k / seg)) for k in range(seg)], uvf)

def cylinder_z(cx, cy, z0, z1, r, uvf, seg=10):
    for k in range(seg):
        a0, a1 = 2 * math.pi * k / seg, 2 * math.pi * (k + 1) / seg
        p = lambda z, a: (cx + r * math.cos(a), cy + r * math.sin(a), z)
        face([p(z0, a0), p(z0, a1), p(z1, a1), p(z1, a0)], uvf)
    face([(cx + r * math.cos(2 * math.pi * k / seg), cy + r * math.sin(2 * math.pi * k / seg), z1) for k in range(seg)], uvf)

# ------------------------------------------------------------------ the pack
Y0 = 2.4                                                  # against the back
box(-7.2, 7.2, Y0, Y0 + 8.6, 34.0, 55.0, fabric_uv, bev=1.4, taper=0.6)          # main body
# flap: over the top and down the outside, a little bigger than the body
box(-7.7, 7.7, Y0 - 0.3, Y0 + 9.4, 54.6, 56.8, fabric_uv, bev=1.4)               # lid
box(-7.7, 7.7, Y0 + 8.6, Y0 + 9.6, 46.5, 56.8, fabric_uv, bev=0.5)               # flap front
face([(-7.7, Y0 + 9.6, 46.5), (7.7, Y0 + 9.6, 46.5), (6.2, Y0 + 9.3, 45.0), (-6.2, Y0 + 9.3, 45.0)], fabric_uv)  # rounded lip
# front pocket
box(-5.0, 5.0, Y0 + 8.6, Y0 + 11.6, 36.0, 45.4, fabric_uv, bev=1.0)
box(-5.3, 5.3, Y0 + 8.6, Y0 + 12.1, 43.4, 45.8, fabric_uv, bev=0.8)              # pocket flap
# buckle straps down the flap and the pocket
box(-0.9, 0.9, Y0 + 9.6, Y0 + 9.95, 43.2, 56.9, leather_uv)
box(-0.8, 0.8, Y0 + 12.1, Y0 + 12.4, 38.0, 45.9, leather_uv)
box(-1.4, 1.4, Y0 + 9.9, Y0 + 10.6, 46.6, 48.8, gold_uv)                         # buckles
box(-1.3, 1.3, Y0 + 12.3, Y0 + 13.0, 40.4, 42.4, gold_uv)
# bedroll under the pack, tied with two straps
cylinder_x(-8.8, 8.8, Y0 + 4.6, 31.6, 3.1, fabric_uv)
for x in (-5.2, 5.2):
    cylinder_x(x - 0.6, x + 0.6, Y0 + 4.6, 31.6, 3.35, leather_uv)
# shoulder straps over the shoulders (disappear into the chest)
for sx in (-4.2, 4.2):
    face([(sx - 1.1, Y0, 55.6), (sx + 1.1, Y0, 55.6), (sx + 1.1, Y0 - 3.4, 58.4), (sx - 1.1, Y0 - 3.4, 58.4)], leather_uv)
    face([(sx - 1.1, Y0 - 3.4, 58.4), (sx + 1.1, Y0 - 3.4, 58.4), (sx + 1.2, Y0 - 7.6, 57.2), (sx - 1.0, Y0 - 7.6, 57.2)], leather_uv)
# side loops for carrying and a canteen on the right side
for sx in (-7.4, 7.4):
    box(sx - 0.25, sx + 0.25, Y0 + 2.0, Y0 + 6.6, 37.0, 38.0, leather_uv)
cylinder_z(-8.9, Y0 + 4.3, 36.0, 44.2, 1.9, gold_uv)
cylinder_z(-8.9, Y0 + 4.3, 44.2, 45.4, 0.8, leather_uv)

# ------------------------------------------------------------------ SMD + QC
def smd(path, with_tris):
    L = ['version 1', 'nodes'] + [f'{i} "{n}" {p}' for i, (n, p, v) in enumerate(bones)] + ['end', 'skeleton', 'time 0']
    L += [f'{i} ' + ' '.join(f'{x:.6f}' for x in v) for i, (n, p, v) in enumerate(bones)] + ['end']
    if with_tris:
        L.append('triangles')
        for t in tris:
            L.append('pack_rainbow.bmp')
            p0, p1, p2 = [v[0] for v in t]
            ux, uy, uz = [p1[i] - p0[i] for i in range(3)]; vx, vy, vz = [p2[i] - p0[i] for i in range(3)]
            n = (uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx); l = math.sqrt(sum(q * q for q in n)) or 1; n = [q / l for q in n]
            for (p, (u, v), b) in t:
                L.append(f'{b} {p[0]:.4f} {p[1]:.4f} {p[2]:.4f} {n[0]:.4f} {n[1]:.4f} {n[2]:.4f} {u:.4f} {1 - v:.4f}')
        L.append('end')
    open(path, 'w').write('\n'.join(L) + '\n')

smd('pack.smd', True); smd('idle.smd', False)
open('pack.qc', 'w').write('\n'.join(['$modelname kaytos_pack.mdl', '$cd .', '$cdtexture .', '$scale 1.0', '$body "pack" "pack"',
                                       '$sequence "idle" "idle" fps 1 loop']) + '\n')
print(len(tris), 'tris')
