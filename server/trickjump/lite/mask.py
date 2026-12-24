# KAYTOS Unique Gas Mask: black rubber face mask with two round green glowing lenses,
# a front voice port, two side filter canisters and head straps.
import math, sys, random
from PIL import Image, ImageDraw
sys.path.insert(0, '/home/claude/hat/lite'); sys.path.insert(0, '/home/claude/hat/work')
from lib3d import Mesh, write_idle, write_qc, v_add, v_mul, v_norm, v_sub, v_cross, v_dot
from mdlread import read
bones, W, verts = read('/mnt/user-data/uploads/player/gign/gign.mdl')
HEAD = [i for i, b in enumerate(bones) if b[0] == 'Bip01 Head'][0]

# ------------------------------------------------------------------ texture 256x256
T = 256
random.seed(5)
im = Image.new('RGB', (T, T), (30, 32, 34)); px = im.load(); d = ImageDraw.Draw(im)
for x in range(64):                                    # rubber (0..64, 0..64)
    for y in range(64):
        k = 1 + random.uniform(-.05, .05)
        px[x, y] = (int(40 * k), int(42 * k), int(44 * k))
LC, LR = (160, 64), 60                                 # lens: glowing green, radial
for x in range(LC[0] - LR - 2, LC[0] + LR + 2):
    for y in range(LC[1] - LR - 2, LC[1] + LR + 2):
        r = min(1.0, math.hypot(x - LC[0], y - LC[1]) / LR)
        g = (1 - r) ** 0.8
        c = [20 + 150 * g, 120 + 135 * g, 50 + 80 * g]
        hl = max(0.0, 1 - math.hypot(x - (LC[0] - 22), y - (LC[1] - 22)) / 10) ** 2     # reflection
        px[x, y] = tuple(min(255, int(v + 200 * hl)) for v in c)
for x in range(T):                                     # metal (y 136..168): gunmetal with a shine band
    for y in range(136, 168):
        k = 0.6 + 0.4 * math.sin((y - 136) / 32 * math.pi)
        px[x, y] = (int(70 * k + 26), int(74 * k + 28), int(80 * k + 30))
for x in range(T):                                     # canister (y 176..208): dark with raised ribs along its length
    rib = 1.0 if (x // 10) % 2 == 0 else 0.75
    for y in range(176, 208):
        k = rib * (0.8 + 0.2 * math.sin((y - 176) / 32 * math.pi))
        px[x, y] = (int(58 * k), int(60 * k), int(62 * k))
GC, GR = (40, 232), 22                                 # filter cap: holes
for x in range(GC[0] - GR - 1, GC[0] + GR + 2):
    for y in range(GC[1] - GR - 1, GC[1] + GR + 2):
        r = math.hypot(x - GC[0], y - GC[1])
        if r > GR + 1: continue
        hole = ((x - GC[0]) % 7 < 3 and (y - GC[1]) % 7 < 3 and r < GR - 3)
        px[x, y] = (12, 12, 14) if hole else (104, 108, 112)
for x in range(96, T):                                 # strap (y 216..256): woven black
    for y in range(216, T):
        k = 0.85 + 0.15 * ((x + y) % 4 < 2)
        px[x, y] = (int(28 * k), int(30 * k), int(32 * k))
im.quantize(colors=256, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE).save('mask.bmp')
im.save('/tmp/mask_tex.png')
U = lambda x, y: (x / T, y / T)
RUB, METAL, STRAP = U(32, 32), U(128, 152), U(170, 236)
CAN = lambda t, a: U(4 + 248 * t, 192)

# ------------------------------------------------------------------ mask shell over the face (face = -y)
C = (0.33, -1.5, 63.6)
RX, RY, RZ = 4.05, 4.55, 4.45
TH0, TH1, PH0, PH1 = -1.80, 1.80, math.radians(-62), math.radians(52)
def snout(th, ph):
    # the lower middle pushes forward a bit, like a real respirator
    return 1 + 0.16 * math.exp(-((ph + 0.45) / 0.42) ** 2) * math.cos(th) ** 4
def surf(th, ph, off=0.0):
    k = snout(th, ph)
    dx, dy, dz = math.sin(th) * math.cos(ph), -math.cos(th) * math.cos(ph), math.sin(ph)
    p = (C[0] + RX * dx, C[1] + RY * k * dy, C[2] + RZ * dz)
    if off:
        p = v_add(p, v_mul(surf_n(th, ph), off))
    return p
def surf_n(th, ph):
    e = 1e-3
    a = v_sub(surf(th + e, ph), surf(th - e, ph)); b = v_sub(surf(th, ph + e), surf(th, ph - e))
    n = v_norm(v_cross(b, a))
    d = v_sub(surf(th, ph), C)
    return n if v_dot(n, d) > 0 else v_mul(n, -1)

M = Mesh()
P = M.part(True, center=C)
NT, NP = 14, 8
grid = lambda i, j: (TH0 + (TH1 - TH0) * i / NT, PH0 + (PH1 - PH0) * j / NP)
for i in range(NT):
    for j in range(NP):
        q = [surf(*grid(i, j)), surf(*grid(i + 1, j)), surf(*grid(i + 1, j + 1)), surf(*grid(i, j + 1))]
        M.quad(P, *[(p, RUB) for p in q])

# thick rubber seal around the edge of the mask
def sweep(points, r, uv, closed, seg=8):
    S = M.part(True)
    n = len(points)
    rings = []
    for i in range(n):
        a, b = points[i - 1] if (closed or i > 0) else points[i], points[(i + 1) % n] if (closed or i < n - 1) else points[i]
        t = v_norm(v_sub(b, a))
        u = v_norm(v_cross(t, (0, 0, 1))) if abs(t[2]) < 0.95 else v_norm(v_cross(t, (1, 0, 0)))
        w = v_cross(t, u)
        rings.append([v_add(points[i], v_add(v_mul(u, r * math.cos(2 * math.pi * k / seg)), v_mul(w, r * math.sin(2 * math.pi * k / seg)))) for k in range(seg)])
    for i in range(n if closed else n - 1):
        A_, B_ = rings[i], rings[(i + 1) % n]
        for k in range(seg):
            M.quad(S, (A_[k], uv), (A_[(k + 1) % seg], uv), (B_[(k + 1) % seg], uv), (B_[k], uv))
            S.setdefault('refs', []).extend([points[i], points[i]])
    return S
edge = [surf(TH0 + (TH1 - TH0) * i / NT, PH0) for i in range(NT + 1)]
edge += [surf(TH1, PH0 + (PH1 - PH0) * j / NP) for j in range(1, NP + 1)]
edge += [surf(TH1 - (TH1 - TH0) * i / NT, PH1) for i in range(1, NT + 1)]
edge += [surf(TH0, PH1 - (PH1 - PH0) * j / NP) for j in range(1, NP)]
sweep(edge, 0.32, RUB, True, seg=4)

# lenses: metal rim, raised lip and a glowing green glass
for sx in (-1, 1):
    th, ph = sx * 0.56, math.radians(17)
    p = surf(th, ph); n = surf_n(th, ph)
    n = v_norm(v_add(n, (sx * -0.12, 0, 0)))          # lenses look a bit more forward than the surface
    M.tube(v_sub(p, v_mul(n, 0.3)), v_add(p, v_mul(n, 0.55)), 1.42, 1.42, lambda t, a: METAL, seg=12, cap0=False, cap1=False)
    M.torus(v_add(p, v_mul(n, 0.55)), n, 1.3, 0.2, METAL, seg=12, sseg=3)
    M.disc(v_add(p, v_mul(n, 0.42)), n, 1.24, U(*LC), LR / T, seg=12, bulge=0.28)

# front voice port
th, ph = 0.0, math.radians(-30)
p = surf(th, ph); n = surf_n(th, ph)
M.tube(v_sub(p, v_mul(n, 0.3)), v_add(p, v_mul(n, 0.9)), 1.15, 1.0, lambda t, a: METAL, seg=12, cap0=False, cap1=False)
M.torus(v_add(p, v_mul(n, 0.9)), n, 0.95, 0.16, METAL, seg=12, sseg=3)
M.disc(v_add(p, v_mul(n, 0.86)), n, 0.95, U(*GC), GR / T, seg=12, bulge=0.1)

# side filter canisters, angled down and out
for sx in (-1, 1):
    th, ph = sx * 0.98, math.radians(-22)
    p = surf(th, ph); n = surf_n(th, ph)
    dirv = v_norm(v_add(n, (sx * 0.25, -0.2, -0.32)))
    base = v_sub(p, v_mul(dirv, 0.25))
    neck = v_add(base, v_mul(dirv, 0.75))
    M.tube(base, neck, 0.75, 0.75, lambda t, a: METAL, seg=10, cap0=False, cap1=False)
    end = v_add(neck, v_mul(dirv, 2.2))
    M.tube(neck, end, 1.55, 1.55, CAN, seg=10, cap0=True, cap1=False, rings=1)
    M.torus(neck, dirv, 1.5, 0.18, METAL, seg=12, sseg=3)
    M.torus(end, dirv, 1.5, 0.2, METAL, seg=12, sseg=3)
    M.disc(v_add(end, v_mul(dirv, 0.05)), dirv, 1.45, U(*GC), GR / T, seg=10, bulge=0.12)

# straps around the back of the head
for (zs, zb) in ((65.6, 67.2), (61.6, 61.0)):
    pts = []
    for k in range(11):
        a = -math.pi / 2 - math.pi * k / 10 + math.pi                       # from the right temple round the back to the left
        a = math.pi / 2 - math.pi * k / 10
        f = abs(math.cos(a))                                                # 0 at the back, 1 at the sides
        x = C[0] + 3.95 * math.sin(a) * (1 if True else 1)
        x = C[0] + 4.0 * math.sin(math.pi / 2 - math.pi * k / 10)
        y = C[1] + 4.85 * math.cos(math.pi / 2 - math.pi * k / 10 - math.pi / 2) if False else C[1] + 4.85 * math.sin(math.pi * k / 10)
        z = zs + (zb - zs) * math.sin(math.pi * k / 10)
        pts.append((x, y, z))
    S = M.part(False)
    for (a, b) in zip(pts, pts[1:]):
        q = [(a[0], a[1], a[2] - 0.45), (b[0], b[1], b[2] - 0.45), (b[0], b[1], b[2] + 0.45), (a[0], a[1], a[2] + 0.45)]
        M.quad(S, *[(v, STRAP) for v in q])

n = M.write_smd('mask.smd', bones, lambda p: HEAD, 'mask.bmp')
write_idle('idle.smd', bones)
write_qc('mask.qc', 'kaytos_mask.mdl', 'mask')
print(n, 'tris')
