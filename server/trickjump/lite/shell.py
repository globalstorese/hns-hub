# KAYTOS Unique Turtle Shell: a domed green shell worn on the back, raised hexagonal
# scutes with growth rings, silver spikes, a rolled rim.
import math, sys, random
from PIL import Image, ImageDraw
sys.path.insert(0, '/home/claude/hat/lite'); sys.path.insert(0, '/home/claude/hat/work')
from lib3d import Mesh, write_idle, write_qc, v_add, v_mul, v_norm, v_sub
from mdlread import read
bones, W, verts = read('/mnt/user-data/uploads/player/gign/gign.mdl')
BI = {b[0]: i for i, b in enumerate(bones)}
BONE_UP, BONE_LO = BI['Bip01 Spine3'], BI['Bip01 Spine2']

# ------------------------------------------------------------------ texture 256x256
T = 256
random.seed(3)
im = Image.new('RGB', (T, T), (40, 56, 30)); px = im.load(); d = ImageDraw.Draw(im)
for x in range(64):                       # groove / base: dark olive  (0..64, 0..64)
    for y in range(64):
        k = 0.9 + random.uniform(-.06, .06)
        px[x, y] = (int(40 * k), int(58 * k), int(30 * k))
SC, SR = (160, 64), 60                    # scute: radial gradient with growth rings
for x in range(SC[0] - SR - 2, SC[0] + SR + 2):
    for y in range(SC[1] - SR - 2, SC[1] + SR + 2):
        r = math.hypot(x - SC[0], y - SC[1]) / SR
        if r > 1.04: continue
        r = min(r, 1.0)
        base = [184 - 84 * r ** 1.8, 204 - 76 * r ** 1.8, 128 - 66 * r ** 1.8]
        ring = 0.965 + 0.035 * math.cos(r * 6 * math.pi)                      # growth rings
        k = ring * (1 + random.uniform(-.025, .025))
        px[x, y] = tuple(max(0, min(255, int(c * k))) for c in base)
for x in range(T):                        # spike: bone-silver, darker base -> bright tip  (y 140..172)
    t = x / (T - 1)
    for y in range(140, 172):
        sh = 0.85 + 0.15 * math.sin((y - 140) / 32 * math.pi)
        c = [176 + 72 * t, 170 + 72 * t, 150 + 78 * t]
        px[x, y] = tuple(min(255, int(v * sh)) for v in c)
for x in range(T):                        # rim  (y 180..212)
    for y in range(180, 212):
        k = 0.85 + 0.15 * math.sin((y - 180) / 32 * math.pi) + random.uniform(-.03, .03)
        px[x, y] = (int(104 * k), int(126 * k), int(66 * k))
for x in range(T):                        # under side against the back (y 220..256)
    for y in range(220, T):
        px[x, y] = (34, 40, 28)
im.quantize(colors=256, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE).save('shell.bmp')
im.save('/tmp/shell_tex.png')
U = lambda x, y: (x / T, y / T)
BASE, RIM, UNDER = U(32, 32), U(128, 196), U(128, 238)
SPIKE = lambda t: U(4 + 248 * t, 156)

# ------------------------------------------------------------------ shell shape
Y0 = 2.4                 # against the player's back
A, B, ZC, H = 10.2, 14.0, 45.4, 8.8
def rr(x, z): return (x / A) ** 2 + ((z - ZC) / B) ** 2
def dome(x, z):
    r2 = min(1.0, rr(x, z))
    return Y0 + 0.4 + H * (1 - r2) ** 0.55
def dome_n(x, z):
    e = 0.05
    gx = (dome(x + e, z) - dome(x - e, z)) / (2 * e)
    gz = (dome(x, z + e) - dome(x, z - e)) / (2 * e)
    return v_norm((-gx, 1.0, -gz))
def clamp_in(x, z, lim):
    r = math.sqrt(rr(x, z))
    if r <= lim: return x, z
    f = lim / r
    return x * f, ZC + (z - ZC) * f

M = Mesh()
# base dome (the dark grooves between scutes)
P = M.part(True, center=(0, Y0 - 6, ZC))
RN, SN = 3, 20
def dp(i, k):
    f = i / RN; a = 2 * math.pi * k / SN
    x, z = A * f * math.cos(a), ZC + B * f * math.sin(a)
    return ((x, dome(x, z), z), BASE)
for i in range(RN):
    for k in range(SN):
        if i == 0: M.tri(P, dp(0, 0), dp(1, k), dp(1, k + 1))
        else: M.quad(P, dp(i, k), dp(i, k + 1), dp(i + 1, k + 1), dp(i + 1, k))
# rolled rim around the edge
P = M.part(True)
RS = 2
def rim_pt(k, j):
    a = 2 * math.pi * k / SN; b = math.pi * j / RS            # half tube from the dome edge down to the back
    ex, ez = A * math.cos(a), ZC + B * math.sin(a)
    out = v_norm((math.cos(a) / A, 0, math.sin(a) / B))
    rad = 0.75
    c = (ex, Y0 + 0.4 + rad, ez)
    p = v_add(c, v_add(v_mul(out, rad * math.sin(b)), (0, rad * math.cos(b), 0)))
    return (p, RIM)
P['rim'] = True
for k in range(SN):
    for j in range(RS):
        M.quad(P, rim_pt(k, j), rim_pt(k + 1, j), rim_pt(k + 1, j + 1), rim_pt(k, j + 1))
P['center'] = (0, Y0 + 0.4 + 0.75 - 20, ZC)        # normals point away from the back: ok for the visible top
# under plate (closes the shell against the back)
P = M.part(False)
for k in range(SN):
    a0, a1 = 2 * math.pi * k / SN, 2 * math.pi * (k + 1) / SN
    M.tri(P, ((0, Y0 + 0.4, ZC), UNDER), ((A * 1.07 * math.cos(a0), Y0 + 0.4, ZC + B * 1.07 * math.sin(a0)), UNDER),
          ((A * 1.07 * math.cos(a1), Y0 + 0.4, ZC + B * 1.07 * math.sin(a1)), UNDER))

# big scutes: a column down the middle (vertebral) and one each side (costal), cells grown
# like a Voronoi diagram so neighbouring plates meet with a thin groove
SEEDS = [(0, v) for v in (0.66, 0.33, 0.0, -0.33, -0.66)] + [(sx * 0.56, v) for sx in (-1, 1) for v in (0.5, 0.17, -0.17, -0.5)]
SEEDS = [(A * u, ZC + B * v) for (u, v) in SEEDS]
RAYS, RINGS, GAP, LIM = 16, 1, 0.32, 0.845
def owner(x, z):
    return min(range(len(SEEDS)), key=lambda i: (SEEDS[i][0] - x) ** 2 + (SEEDS[i][1] - z) ** 2)
for si, (cx, cz) in enumerate(SEEDS):
    center_r = math.sqrt(rr(cx, cz))
    bound = []
    for q in range(RAYS):
        ang = 2 * math.pi * q / RAYS
        dx, dz = math.cos(ang), math.sin(ang)
        t = 0.0
        while t < 12:
            x, z = cx + dx * (t + 0.05), cz + dz * (t + 0.05)
            if owner(x, z) != si or math.sqrt(rr(x, z)) > LIM: break
            t += 0.05
        bound.append(max(0.3, t - GAP))
    P = M.part(True)
    def plate(i, q):
        kf = i / RINGS
        ang = 2 * math.pi * (q % RAYS) / RAYS
        x, z = cx + math.cos(ang) * bound[q % RAYS] * kf, cz + math.sin(ang) * bound[q % RAYS] * kf
        lift = 0.3 + 0.75 * (1 - kf * kf) * (1 - 0.3 * center_r)
        n = dome_n(x, z)
        p = v_add((x, dome(x, z), z), v_mul(n, lift))
        return (p, U(SC[0] + SR * kf * math.cos(ang), SC[1] + SR * kf * math.sin(ang)))
    for i in range(RINGS):
        for q in range(RAYS):
            if i == 0: M.tri(P, plate(0, 0), plate(1, q), plate(1, q + 1))
            else: M.quad(P, plate(i, q), plate(i, q + 1), plate(i + 1, q + 1), plate(i + 1, q))
    P['center'] = v_sub((cx, dome(cx, cz), cz), v_mul(dome_n(cx, cz), 6.0))
    W_ = M.part(False)
    for q in range(RAYS):
        a_, b_ = plate(RINGS, q), plate(RINGS, q + 1)
        dn = lambda v: ((v[0][0], dome(v[0][0], v[0][2]) + 0.02, v[0][2]), BASE)
        M.quad(W_, a_, b_, dn(b_), dn(a_))
    n = dome_n(cx, cz)
    top = v_add((cx, dome(cx, cz), cz), v_mul(n, 1.0 * (1 - 0.3 * center_r)))
    L = 2.1 - 0.5 * center_r
    M.tube(v_sub(top, v_mul(n, 0.2)), v_add(top, v_mul(n, L)), 1.3 - 0.25 * center_r, 0.05, lambda t, a: SPIKE(t), seg=5, cap0=False, cap1=False, rings=1)

# marginal scutes: a ring of smaller plates around the edge
MS = 20
for m in range(MS):
    a0 = 2 * math.pi * (m + 0.06) / MS; a1 = 2 * math.pi * (m + 0.94) / MS
    r0, r1 = 0.865, 0.985
    P = M.part(True)
    G = 2
    def mp(i, j):
        a = a0 + (a1 - a0) * i / G; r = r0 + (r1 - r0) * j / G
        x, z = A * r * math.cos(a), ZC + B * r * math.sin(a)
        fi, fj = abs(i / G - 0.5) * 2, abs(j / G - 0.5) * 2
        kf = max(fi, fj)
        n = dome_n(x, z)
        p = v_add((x, dome(x, z), z), v_mul(n, 0.22 + 0.4 * (1 - kf * kf)))
        ang = math.atan2(j / G - 0.5, i / G - 0.5)
        return (p, U(SC[0] + SR * kf * math.cos(ang), SC[1] + SR * kf * math.sin(ang)))
    for i in range(G):
        for j in range(G):
            M.quad(P, mp(i, j), mp(i + 1, j), mp(i + 1, j + 1), mp(i, j + 1))
    am, rm = (a0 + a1) / 2, (r0 + r1) / 2
    xm, zm = A * rm * math.cos(am), ZC + B * rm * math.sin(am)
    P['center'] = v_sub((xm, dome(xm, zm), zm), v_mul(dome_n(xm, zm), 6.0))
    if m % 2 == 0:                       # small spikes on every other edge plate
        n = dome_n(xm, zm)
        top = v_add((xm, dome(xm, zm), zm), v_mul(n, 0.5))
        M.tube(v_sub(top, v_mul(n, 0.15)), v_add(top, v_mul(n, 1.1)), 0.6, 0.04, lambda t, a: SPIKE(t), seg=4, cap0=False, cap1=False, rings=1)

def bone_of(p): return BONE_UP if p[2] >= 46 else BONE_LO
n = M.write_smd('shell.smd', bones, bone_of, 'shell.bmp')
write_idle('idle.smd', bones)
write_qc('shell.qc', 'kaytos_shell.mdl', 'shell')
print(n, 'tris', len(SEEDS), 'scutes')
