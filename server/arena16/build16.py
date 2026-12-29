# The KAYTOS stadium around brick world for CS 1.6: queue_brick-world.bsp = rayish_brick-world.bsp + the stadium of the CS:GO map.
#
# Nothing of the map itself is compiled again. Walls, floors, light and all four collision trees stay byte for byte what they are,
# so every jump is the same. Added are:
#   - brush models that are only pictures (func_illusionary, outside the map, seen through its sky): stands, banners, cube, knife arena
#   - one closed room above the sky of the map, the knife arena: a new top node "above / below z=1000", below it the old tree
# The map must have another name than the original: players own that one, and the game compares the files.
#
# python3 build16.py rayish_brick-world.bsp scene.json queue_brick-world.bsp
import sys, json, struct, ctypes, io, os
import numpy as np
from PIL import Image, ImageEnhance
from gsbsp import B, N
SRC, SCENE, DST = sys.argv[1:4]
PIC = '/home/claude/banner/'; TEX = '/home/claude/preview/stadium/tex/stadium_'
LIFT = 96.0                                       # the sky of the 1.6 map is higher than in CS:GO: cube and knife arena go up
b = B(SRC); sc = json.load(open(SCENE))
ix0, iy0, ix1, iy1 = sc['edge']; cx, cy, az, AH = sc['arena']; az += LIFT; ztop = sc['ztop']
assert (ix0, iy0, ix1, iy1) == (-1088, -1664, 1216, 832)

# ---------------------------------------------------------------- pictures
def tint(p, rgb, size, k=1.0):
    a = np.asarray(Image.open(p).convert('L').resize(size, Image.LANCZOS)).astype(float); a = a / a.mean()
    return Image.fromarray(np.clip(a[..., None] * np.array(rgb) * k, 0, 255).astype('u1'))
def pic(p, size): return Image.open(p).convert('RGB').resize(size, Image.LANCZOS)
def seats(c):
    im = Image.open(PIC + f'seats_{c}.png').convert('RGBA').resize((32, 32), Image.LANCZOS)
    o = Image.new('RGBA', (128, 32)); [o.paste(im, (i * 32, 0)) for i in range(4)]; return o
def screens():
    """the four screens of the cube: 1.6 cannot show a live picture on a wall, so they carry the KAYTOS crest"""
    W, H = 1024, 576; y, x = np.mgrid[0:H, 0:W]; k = np.clip(1 - np.hypot((x - W / 2) / W, (y - H / 2) / H) * 1.25, .12, 1)
    red = np.array([150, 18, 24.]); blue = np.array([20, 56, 170.]); m = np.clip((x + (y - H / 2) * .35 - W / 2) / 6 + .5, 0, 1)[..., None]
    a = (red * (1 - m) + blue * m) * k[..., None]; a[np.abs(x + (y - H / 2) * .35 - W / 2) < 5] = 235
    im = Image.fromarray(np.clip(a, 0, 255).astype('u1'))
    for c, px in (('t', 150), ('ct', 622)):
        s = Image.open(PIC + f'banner_{c}.png').convert('RGB').crop((180, 260, 830, 1060)); s = s.resize((252, 310), Image.LANCZOS)
        a = np.asarray(s).astype(float); bg = np.median(a[:8].reshape(-1, 3), 0); d = np.abs(a - bg).sum(2); 
        al = Image.fromarray((np.clip(d / 90, 0, 1) * 255).astype('u1')); im.paste(s, (px, 133), al)
    return im
def cut(im, box, size): return im.crop(box).resize(size, Image.LANCZOS)
scr = screens(); ban = {c: Image.open(PIC + f'banner_{c}.png').convert('RGB') for c in ('t', 'ct')}
G = lambda n: TEX + n + '.png'
T = {                                                                     # name: picture, world units per pixel
    'kt_brick_red': (pic(PIC + 'brick_red.png', (256, 256)), 1), 'kt_brick_blue': (pic(PIC + 'brick_blue.png', (256, 256)), 1),
    'kt_paint_red': (pic(PIC + 'paint_red.png', (128, 128)), 2), 'kt_paint_blue': (pic(PIC + 'paint_blue.png', (128, 128)), 2),
    '{kt_seat_red': (seats('red'), 1), '{kt_seat_blue': (seats('blue'), 1),
    'kt_pan_red': (pic(PIC + 'pan_red.png', (64, 64)), 4), 'kt_pan_blue': (pic(PIC + 'pan_blue.png', (64, 64)), 4),
    'kt_trim': (tint(G('brick_hr_brick_venice_basilica_trim_1'), (205, 190, 160), (256, 64)), 1.5),
    'kt_stone': (tint(G('concrete_hr_c_hr_concrete_wall_painted_001_color'), (190, 172, 138), (128, 128)), 4),
    'kt_wood': (pic(G('wood_hr_w_hr_wood_beams_a'), (128, 128)), 2), 'kt_step': (pic(G('concrete_hr_c_hr_concrete_floor_05_color'), (128, 128)), 4),
    'kt_wall': (pic(G('concrete_hr_c_hr_concrete_wall_001_color'), (128, 128)), 2),
    'kt_dark': (tint(G('concrete_hr_c_hr_concrete_wall_painted_001_color'), (58, 60, 66), (128, 128)), 4),
    'kt_metal': (pic(G('metal_metalroof005a'), (64, 64)), 4), 'kt_lamp': (Image.new('RGB', (16, 16), (255, 236, 200)), 8),
    'kt_tile_red': (pic(G('tile_inferno_tiles_red_01'), (128, 128)), 2), 'kt_tile_blue': (pic(G('tile_inferno_tiles_blue_01'), (128, 128)), 2),
    'kt_barrier': (pic(G('metal_hr_metal_hr_security_barrier_color'), (128, 64)), 1),
    'kt_screen_a': (cut(scr, (0, 0, 512, 576), (256, 256)), 1), 'kt_screen_b': (cut(scr, (512, 0, 1024, 576), (256, 256)), 1),
}
for c in ('t', 'ct'):
    T[f'kt_banner_{c}_a'] = (cut(ban[c], (0, 0, 1024, 1024), (256, 256)), 1); T[f'kt_banner_{c}_b'] = (cut(ban[c], (0, 1024, 1024, 2048), (256, 256)), 1)
KEY = {'kaytos/brick_': 'kt_brick_', 'concrete/hr_c/hr_concrete_wall_painted_001_red': 'kt_paint_red', 'concrete/hr_c/hr_concrete_wall_painted_001_blue': 'kt_paint_blue',
       'kaytos/seats_': '{kt_seat_', 'kaytos/pan_': 'kt_pan_', 'kaytos/cornice': 'kt_trim', 'kaytos/stone': 'kt_stone', 'wood/hr_w/hr_wood_beams_a': 'kt_wood',
       'concrete/hr_c/hr_concrete_floor_05': 'kt_step', 'concrete/hr_c/hr_concrete_wall_001': 'kt_wall', 'concrete/hr_c/hr_concrete_wall_painted_001_darkgrey': 'kt_dark',
       'metal/metalroof005a': 'kt_metal', 'lights/white002': 'kt_lamp', 'tile/inferno_tiles_red_01': 'kt_tile_red', 'tile/inferno_tiles_blue_01': 'kt_tile_blue',
       'metal/hr_metal/hr_security_barrier_color': 'kt_barrier', 'kaytos/screen_live': 'screen'}
def key(m):
    if m in KEY: return KEY[m]
    for k, v in KEY.items():
        if k[-1] == '_' and m.startswith(k): return v + m[len(k):]
    return None
def miptex(name, im):
    w, h = im.size; hole = im.mode == 'RGBA'
    if hole:
        a = np.asarray(im); al = a[..., 3] > 127; q = Image.fromarray(a[..., :3]).quantize(255, dither=0); pal = np.zeros((256, 3), 'u1')
        p = np.array(q.getpalette()[:765], 'u1').reshape(-1, 3); pal[:len(p)] = p; pal[255] = (0, 0, 255)
    else:
        q = im.quantize(256, method=Image.MEDIANCUT); p = np.array(q.getpalette()[:768], 'u1').reshape(-1, 3); pal = np.zeros((256, 3), 'u1'); pal[:len(p)] = p
    out = []; f = pal[:255 if hole else 256].astype(int)
    for l in range(4):
        s = (w >> l, h >> l); m = np.asarray(im.convert('RGB').resize(s, Image.BOX if l else Image.NEAREST)).astype(int).reshape(-1, 3)
        i = np.array([((f - c) ** 2).sum(1).argmin() for c in m], 'u1')
        if hole: i[np.asarray(im.getchannel('A').resize(s, Image.BOX)).reshape(-1) < 128] = 255
        out.append(i.tobytes())
    o = 40; offs = []
    for x in out: offs.append(o); o += len(x)
    return struct.pack('<16s6I', name.encode(), w, h, *offs) + b''.join(out) + struct.pack('<H', 256) + pal.tobytes() + b'\0\0'

# ---------------------------------------------------------------- faces: (group, texture, corners in order, S axis, T axis)
NRM = {'north': (0, 1, 0), 'south': (0, -1, 0), 'east': (1, 0, 0), 'west': (-1, 0, 0), 'top': (0, 0, 1), 'bottom': (0, 0, -1)}
eyes = np.array([[x, y, z] for x in (ix0, ix1) for y in (iy0, iy1) for z in (-450, 768)] + [[x, y, z] for x in (cx - AH, cx + AH) for y in (cy - AH, cy + AH) for z in (az + 10, az + 200)])
F = []; BOX = []
def group(a, c):
    m = (np.array(a) + c) / 2
    if abs(m[0] - cx) < 800 and abs(m[1] - cy) < 800 and m[2] > 700: return 'knife' if a[2] >= sc['arena'][2] - 64 else 'cube'
    d = {'west': ix0 - m[0], 'east': m[0] - ix1, 'south': iy0 - m[1], 'north': m[1] - iy1}; return max(d, key=d.get)
for q in sc['boxes']:
    a, c = np.array(q['a']), np.array(q['b'])
    if all('invisible' in f[0] or 'nodraw' in f[0] for f in q['f'].values()): continue
    g = group(a, c); up = LIFT if g in ('cube', 'knife') else 0
    a = a + [0, 0, up]; c = c + [0, 0, up]
    seat = any('seats' in f[0] for f in q['f'].values())
    if not seat: BOX.append([*a, *c])
    for side, (mat, ua, uo, us, va, vo, vs) in q['f'].items():
        k = key(mat)
        if not k: continue
        n = np.array(NRM[side], float); at = c if n.sum() > 0 else a; d = float(n @ at)
        if (eyes @ n).max() <= d + .5: continue                     # nobody can ever stand in front of it
        ax = int(np.abs(n).argmax()); o = [i for i in range(3) if i != ax]
        ua, va = np.array(ua, float), np.array(va, float)
        lo, hi = a.copy(), c.copy(); lo[ax] = hi[ax] = at[ax]
        F.append(dict(g=g + ('_seat' if k[0] == '{' else ''), k=k, n=n, d=d, lo=lo, hi=hi, u=ua, v=va, uo=uo, us=us, vo=vo, vs=vs, side=side))
out = []                                        # finished polygons: group, texture, points, normal, S(4), T(4)
def emit(g, k, P, n, S, Tv): out.append((g, k, np.array(P, float), np.array(n, float), np.array(S, float), np.array(Tv, float)))
def rect(f, k, us, uo, vs, vo, cu=None):
    """cuts a rectangle into pieces of at most 240 texels, the most a lit face may have"""
    u, v = f['u'], f['v']; S = np.r_[u / us, uo]; Tt = np.r_[v / vs, vo]
    iu, iv = int(np.abs(u).argmax()), int(np.abs(v).argmax())
    def cuts(i, s):
        L = f['hi'][i] - f['lo'][i]; m = max(1, int(np.ceil(L / s / 240 - 1e-6))); return np.linspace(f['lo'][i], f['hi'][i], m + 1)
    X = cuts(iu, us) if cu is None else cu; Y = cuts(iv, vs)
    for x0, x1 in zip(X, X[1:]):
        for y0, y1 in zip(Y, Y[1:]):
            P = []
            for x, y in ((x0, y0), (x1, y0), (x1, y1), (x0, y1)):
                p = f['lo'].copy(); p[iu] = x; p[iv] = y; P.append(p)
            emit(f['g'], k, P, f['n'], S, Tt)
for f in F:
    k = f['k']
    left = {'north': f['hi'][0], 'south': -f['lo'][0], 'east': -f['lo'][1], 'west': f['hi'][1]}.get(f['side'], 0)      # u of the left edge, turned round
    if k == 'screen':
        w = max(f['hi'][0] - f['lo'][0], f['hi'][1] - f['lo'][1]); h = f['hi'][2] - f['lo'][2]; iu = int(np.abs(f['u']).argmax()); mid = (f['lo'][iu] + f['hi'][iu]) / 2
        us = w / 512; vs = h / 256; vo = f['hi'][2] / vs
        for j, kk in enumerate(('kt_screen_a', 'kt_screen_b')):
            h2 = dict(f); sg = f['u'][iu]; first = (j == 0) == (sg > 0); h2['lo'], h2['hi'] = f['lo'].copy(), f['hi'].copy()
            if first: h2['hi'][iu] = mid
            else: h2['lo'][iu] = mid
            rect(h2, kk, us, left / us - 256 * j, vs, vo)
        continue
    s = T[k][1]
    if k[0] == '{': rect(f, k, 1, left % 128, 30 / 32, f['hi'][2] / (30 / 32))
    elif k == 'kt_trim': rect(f, k, 1.5, 0, 1.5, f['hi'][2] / 1.5)
    else: rect(f, k, s, 0, s, 0)
# the two big banners
for side, x, yc, c in (('west', ix0 + 5, -110., 't'), ('east', ix1 - 5, -15., 'ct')):
    n = np.array([1., 0, 0] if side == 'west' else [-1., 0, 0]); W, H = 116 * 1.8, 232 * 1.8; zt = ztop - 4; sg = 1 if side == 'west' else -1
    p = lambda u, v: [x, yc + sg * (u - .5) * W, zt - v * H]
    s = 256 / W; t = 512 / H; tip = 1 - 300 / 2048
    S = [0, sg * s, 0, (.5 * W - sg * yc) * s]
    for u0, u1 in ((0, .5), (.5, 1)):
        for v0, v1, kk, off in ((0, .25, 'a', 0), (.25, .5, 'a', 0), (.5, .75, 'b', 256), (.75, None, 'b', 256)):
            Tt = [0, 0, -t, zt * t - off]
            if v1 is None: P = [p(u0, v0), p(u1, v0), p(u1, tip if u1 == 1 else 1), p(u0, 1 if u0 == .5 else tip)]
            else: P = [p(u0, v0), p(u1, v0), p(u1, v1), p(u0, v1)]
            emit('banner', f'kt_banner_{c}_{kk}', P, n, S, Tt)
    for z0, z1 in ((zt - 2, zt + 7),):                                # the rod
        f = dict(g='banner', n=n, lo=np.array([x + n[0], yc - W / 2 - 14, z0]), hi=np.array([x + n[0], yc + W / 2 + 14, z1]), u=np.array([0, float(sg), 0]), v=np.array([0, 0, -1.])); rect(f, 'kt_wood', 2, 0, 2, 0)

# ---------------------------------------------------------------- light
sun = np.array([.28, .62, .73], 'f4'); sun /= np.linalg.norm(sun)
LP, LN, meta = [], [], []
for g, k, P, n, S, Tt in out:
    s = P @ S[:3] + S[3]; t = P @ Tt[:3] + Tt[3]
    s0, s1 = int(np.floor(s.min() / 16 + 1e-4)), int(np.ceil(s.max() / 16 - 1e-4)); t0, t1 = int(np.floor(t.min() / 16 + 1e-4)), int(np.ceil(t.max() / 16 - 1e-4))
    # the game works the size out from floats: leave no doubt about the edge
    s0, s1 = int(np.floor(np.float32(s.min()) / 16)), int(np.ceil(np.float32(s.max()) / 16)); t0, t1 = int(np.floor(np.float32(t.min()) / 16)), int(np.ceil(np.float32(t.max()) / 16))
    w, h = s1 - s0 + 1, t1 - t0 + 1; assert w <= 18 and h <= 18, (k, w, h)
    M = np.array([S[:3], Tt[:3], n]); I = np.linalg.inv(M); d = n @ P[0]
    jj, ii = np.mgrid[0:h, 0:w]; ss = np.clip((s0 + ii) * 16., s.min(), s.max()); tt = np.clip((t0 + jj) * 16., t.min(), t.max())
    pts = np.stack([ss - S[3], tt - Tt[3], np.full(ss.shape, d)], -1).reshape(-1, 3) @ I.T
    meta.append((len(LP) and sum(map(len, LP)) or 0, w, h)) if False else meta.append((w, h)); LP.append(pts); LN.append(np.tile(n, (len(pts), 1)))
P_ = np.concatenate(LP).astype('f4'); N_ = np.concatenate(LN).astype('f4'); BX = np.array(BOX, 'f4').ravel()
ao = np.zeros(len(P_), 'f4'); su = np.zeros(len(P_), 'f4'); L = ctypes.CDLL('/tmp/light.so'); fp = lambda a: a.ctypes.data_as(ctypes.POINTER(ctypes.c_float))
P_ = np.ascontiguousarray(P_); N_ = np.ascontiguousarray(N_)
L.light(fp(P_), fp(N_), len(P_), fp(BX), len(BOX), fp(sun), fp(ao), fp(su))
lamps = np.array([(p[:3], p[3:]) for p, q in zip(BOX, [0] * len(BOX))]) if False else np.array([(np.array(q['a']) + q['b']) / 2 for q in sc['boxes'] if any('white002' in f[0] for f in q['f'].values())])
warm = np.zeros(len(P_), 'f4')
for l in lamps:
    v = l - [0, 0, 10] - P_; r = np.linalg.norm(v, axis=1); warm += np.clip((v * N_).sum(1) / np.maximum(r, 1), 0, 1) * np.clip(1 - r / 520, 0, 1) ** 2
col = ao[:, None] * np.array([118, 122, 130.]) + su[:, None] * np.array([120, 112, 92.]) + warm[:, None] * np.array([150, 104, 56.])
col = np.clip(col, 0, 235)

# ---------------------------------------------------------------- write it into the map
NEW = {k: miptex(k, v[0]) for k, v in T.items()}
tid = {}; tex = [t[3] for t in b.tex]; b_names = [t[0] for t in b.tex]
for k, v in NEW.items(): tid[k] = len(tex); tex.append(v)
planes = list(b.planes); pi = {}
def plane(n, d):
    k = (tuple(n), float(d))
    if k not in pi:
        r = np.zeros(1, b.planes.dtype)[0]; r['n'] = n; r['d'] = d; r['t'] = int(np.abs(n).argmax()); pi[k] = len(planes); planes.append(r)
    return pi[k]
verts = b.verts.tolist(); vi = {}; edges = b.edges.tolist(); sedges = b.sedges.tolist(); texinfo = list(b.texinfo); ti = {}; light = bytearray(b.L['light'])
def vert(p):
    k = tuple(round(float(x), 3) for x in p)
    if k not in vi: vi[k] = len(verts); verts.append(list(k))
    return vi[k]
def info(S, Tt, m, fl=0):
    k = (tuple(np.round(S, 6)), tuple(np.round(Tt, 5)), m, fl)
    if k not in ti:
        r = np.zeros(1, b.texinfo.dtype)[0]; r['s'] = S; r['t'] = Tt; r['m'] = m; r['f'] = fl; ti[k] = len(texinfo); texinfo.append(r)
    return ti[k]
# which way round do the map's own faces go?
P0 = b.poly(0); pn = b.planes[b.faces[0]['p']]['n'] * (-1 if b.faces[0]['side'] else 1); CW = np.cross(P0[1] - P0[0], P0[2] - P0[0]) @ pn < 0
def face(P, n, tinfo, lo):
    c = sum(np.cross(P[i] - P[0], P[i + 1] - P[0]) for i in range(1, len(P) - 1)) @ n
    if (c < 0) != CW: P = P[::-1]
    pos = np.abs(n); side = int(n.sum() < 0); r = np.zeros(1, b.faces.dtype)[0]
    r['p'] = plane(pos, float(P[0] @ pos)); r['side'] = side; r['fe'] = len(sedges); r['ne'] = len(P); r['ti'] = tinfo; r['st'] = (0, 255, 255, 255) if lo >= 0 else (255,) * 4; r['lo'] = lo
    v = [vert(p) for p in P]
    for i in range(len(v)): sedges.append(len(edges)); edges.append([v[i], v[(i + 1) % len(v)]])
    return r
faces = list(b.faces); models = list(b.models); off = 0
order = sorted(range(len(out)), key=lambda i: out[i][0]); starts = np.cumsum([0] + [w * h for w, h in meta]); groups = {}
for i in order:
    g, k, P, n, S, Tt = out[i]; c = col[starts[i]:starts[i + 1]]
    if k == 'kt_lamp': c = np.full_like(c, 250)
    if k.startswith('kt_screen'): c = np.full_like(c, 200)
    lo = len(light); light += c.astype('u1').tobytes()
    groups.setdefault(g, [len(faces), 0, []]); faces.append(face(P, n, info(S, Tt, tid[k]), lo)); groups[g][1] += 1; groups[g][2].append(P)

# ---- the tree: leaf number 287 is the arena, everything behind it moves up by one
NL = int(b.models[0]['vl']); A = NL + 1
nodes = list(b.nodes); leaves = list(b.leaves); marks = b.marks.tolist(); clip = np.frombuffer(b.L['clip'], dtype=[('p', '<i4'), ('c', '<i2', 2)]).tolist()
clip = [(p, list(c)) for p, c in clip]
for r in nodes:
    for j in (0, 1):
        if r['c'][j] < 0 and -1 - r['c'][j] >= A: r['c'][j] -= 1
H0, H1 = az, az + 448; bx0, bx1, by0, by1 = cx - AH, cx + AH, cy - AH, cy + AH
skyti = next(i for i, t in enumerate(b.texinfo) if b_names[t['m']] == 'sky')
sk = {}
for nm, n, P in (('x0', (1, 0, 0), [(bx0, by0, H0), (bx0, by1, H0), (bx0, by1, H1), (bx0, by0, H1)]), ('x1', (-1, 0, 0), [(bx1, by0, H0), (bx1, by1, H0), (bx1, by1, H1), (bx1, by0, H1)]),
                 ('y0', (0, 1, 0), [(bx0, by0, H0), (bx1, by0, H0), (bx1, by0, H1), (bx0, by0, H1)]), ('y1', (0, -1, 0), [(bx0, by1, H0), (bx1, by1, H0), (bx1, by1, H1), (bx0, by1, H1)]),
                 ('z1', (0, 0, -1), [(bx0, by0, H1), (bx1, by0, H1), (bx1, by1, H1), (bx0, by1, H1)])):
    sk[nm] = len(faces); faces.append(face(np.array(P, float), np.array(n, float), skyti, -1))
lf = np.zeros(1, b.leaves.dtype)[0]; lf['c'] = -1; lf['mn'] = (bx0, by0, H0); lf['mx'] = (bx1, by1, H1); lf['fm'] = len(marks); lf['nm'] = 5; marks += list(sk.values())
leaves.insert(A, lf)
def node(p, front, back, ff=0, nf=0):
    r = np.zeros(1, b.nodes.dtype)[0]; r['p'] = p; r['c'] = (front, back); r['mn'] = (-4000, -4000, 900); r['mx'] = (4000, 4000, 4000); r['ff'] = ff; r['nf'] = nf; nodes.append(r); return len(nodes) - 1
X, Y, Z = (1., 0, 0), (0, 1., 0), (0, 0, 1.); air = -1 - A
old = len(nodes); nodes.append(nodes[0].copy())                          # the old top goes to the end, number 0 must be the top
q = node(plane(Z, H1), -1, air, sk['z1'], 1); q = node(plane(Z, H0), q, -1); q = node(plane(Y, by1), -1, q, sk['y1'], 1); q = node(plane(Y, by0), q, -1, sk['y0'], 1)
q = node(plane(X, bx1), -1, q, sk['x1'], 1); q = node(plane(X, bx0), q, -1, sk['x0'], 1)
SPLIT = 1000.; r = nodes[0] = nodes[0].copy(); r['p'] = plane(Z, SPLIT); r['c'] = (q, old); r['mn'] = (-4000, -4000, -4000); r['mx'] = (4000, 4000, 4000); r['ff'] = r['nf'] = 0
def cn(p, f, k): clip.append((p, [f, k])); return len(clip) - 1
for h, (ex, ez) in ((1, (16, 36)), (2, (32, 32)), (3, (16, 18))):
    q = cn(plane(Z, H1 - ez), -2, -1); q = cn(plane(Z, H0 + ez), q, -2); q = cn(plane(Y, by1 - ex), -2, q); q = cn(plane(Y, by0 + ex), q, -2); q = cn(plane(X, bx1 - ex), -2, q); q = cn(plane(X, bx0 + ex), q, -2)
    # the game refuses a tree with a node before its top one: the new top takes the place of the old, which goes to the end
    t = int(b.models[0]['h'][h]); clip.append(clip[t]); clip[t] = (plane(Z, SPLIT), [q, len(clip) - 1])
models[0]['vl'] = NL + 1; models[0]['mx'][2] = H1 + 32
# a node for the pictures: no surfaces, air on both sides
el = np.zeros(1, b.leaves.dtype)[0]; el['c'] = -1; el['v'] = -1; leaves.append(el); pn_ = node(plane(Z, SPLIT), -len(leaves), -len(leaves)); pc = cn(plane(Z, SPLIT), -1, -1)
# ---- what sees what
def unpack(d, o, n):
    r = bytearray()
    while len(r) < n:
        if d[o]: r.append(d[o]); o += 1
        else: r += b'\0' * d[o + 1]; o += 2
    return r[:n]
def pack(r):
    o = bytearray(); i = 0
    while i < len(r):
        if r[i]: o.append(r[i]); i += 1; continue
        k = 0
        while i < len(r) and not r[i] and k < 255: k += 1; i += 1
        o += bytes((0, k))
    return o
n0, n1 = (NL + 7) >> 3, (NL + 8) >> 3; vis = bytearray(); seen = {}
for i, l in enumerate(leaves):
    if i == 0 or i > NL + 1: continue
    if i == A: r = bytearray(b'\xff' * n1); 
    elif l['v'] < 0: continue
    else: r = unpack(b.L['vis'], int(l['v']), n0) + bytearray(n1 - n0)
    if i != A and NL % 8: r[NL >> 3] &= (1 << (NL % 8)) - 1
    if i == A and (NL + 1) % 8: r[n1 - 1] = (1 << ((NL + 1) % 8)) - 1
    z = bytes(pack(r))
    if z not in seen: seen[z] = len(vis); vis += z
    l['v'] = seen[z]
# ---- entities
ents = b.L['ent'].rstrip(b'\0').decode('latin1').rstrip() + '\n'
for g, (ff, nf, Ps) in groups.items():
    P = np.concatenate(Ps); m = np.zeros(1, b.models.dtype)[0]; m['mn'] = P.min(0) - 1; m['mx'] = P.max(0) + 1; m['h'] = (pn_, pc, pc, pc); m['vl'] = 1; m['ff'] = ff; m['nf'] = nf
    ents += '{\n"classname" "func_illusionary"\n"model" "*%d"\n"targetname" "kaytos_%s"\n"skin" "-1"\n%s}\n' % (len(models), g, '"rendermode" "4"\n"renderamt" "255"\n' if g.endswith('_seat') else ''); models.append(m)
ents += '{\n"classname" "info_target"\n"targetname" "kaytos_arena"\n"origin" "%g %g %g"\n}\n' % (cx, cy, H0)
ents = ents.replace('"message" "rayish_brick-world"', '"message" "KAYTOS brick world (map by Reavap)"')
# ---- lumps
pad = lambda x: bytes(x) + b'\0' * (-len(x) % 4)
to = 4 + 4 * len(tex); tl = b''; offs = []
for x in tex:
    if not x: offs.append(-1); continue
    offs.append(to + len(tl)); tl += pad(x)
arr = lambda l, d: np.array([tuple(x) for x in l], dtype=d).tobytes()
O = dict(b.L); O['tex'] = struct.pack('<i%di' % len(tex), len(tex), *offs) + tl; O['ent'] = ents.encode('latin1') + b'\0'; O['planes'] = arr(planes, b.planes.dtype)
O['verts'] = np.array(verts, '<f4').tobytes(); O['edges'] = np.array(edges, '<u2').tobytes(); O['sedges'] = np.array(sedges, '<i4').tobytes(); O['texinfo'] = arr(texinfo, b.texinfo.dtype)
O['faces'] = arr(faces, b.faces.dtype); O['light'] = bytes(light); O['nodes'] = arr(nodes, b.nodes.dtype); O['leaves'] = arr(leaves, b.leaves.dtype); O['marks'] = np.array(marks, '<u2').tobytes()
O['models'] = arr(models, b.models.dtype); O['vis'] = bytes(vis); O['clip'] = b''.join(struct.pack('<ihh', p, *c) for p, c in clip)
pos = 124; hd = struct.pack('<i', 30); body = b''
for n in N: hd += struct.pack('<ii', pos + len(body), len(O[n])); body += pad(O[n])
open(DST, 'wb').write(hd + body)
assert len(verts) < 65535 and len(planes) < 32767 and len(faces) < 65535 and len(texinfo) < 8192
# how many of the 64 light pages (128 x 128) does the game need? same way of filling as the game
def pages(bs):
    al = [[0] * 128]
    for w, h in bs:
        for pg in range(99):
            if pg == len(al): al.append([0] * 128)
            best = 128; a = al[pg]; x = -1
            for i in range(128 - w):
                m = max(a[i:i + w])
                if m < best: best = m; x = i
            if best + h <= 128: a[x:x + w] = [best + h] * w; break
    return len(al)
def ext(f):
    P = nb.poly(f); t = nb.texinfo[nb.faces[f]['ti']]; s = P @ t['s'][:3] + t['s'][3]; u = P @ t['t'][:3] + t['t'][3]; return int(np.ceil(s.max() / 16) - np.floor(s.min() / 16)) + 1, int(np.ceil(u.max() / 16) - np.floor(u.min() / 16)) + 1
nb = B(DST); lit = [ext(i) for i in range(len(nb.faces)) if nb.faces[i]['lo'] >= 0 and not nb.tn(i).startswith(('sky', '!'))]
print('faces', len(b.faces), '->', len(nb.faces), {g: v[1] for g, v in groups.items()}, 'models', len(models), 'texinfo', len(texinfo), 'light pages', pages(lit), 'biggest', max(map(max, lit)), 'bytes', os.path.getsize(DST), 'arena', cx, cy, H0)
