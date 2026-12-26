"""CS:GO map (.bsp) -> the site's 3D map (renderer/maps/<name>/map.js + tex/).
  python3 tools/bsp2web.py map.bsp <name> [map.vmf] [sky from map]
Textures come from the map file itself; game textures that are not in it become their average colour.
Light is read from the map's lightmaps at every corner. The .vmf (decompiled) only adds the ladders."""
import sys, struct, zipfile, io, json, os, re, math, shutil
import numpy as np
from PIL import Image
from srctools.vtf import VTF, ImageFormats
HERE = os.path.dirname(os.path.abspath(__file__)); OUT = os.path.join(HERE, '..', 'renderer', 'maps')
src, name = sys.argv[1], sys.argv[2]; vmf = sys.argv[3] if len(sys.argv) > 3 and sys.argv[3] != '-' else None; sky = sys.argv[4] if len(sys.argv) > 4 else None
b = open(src, 'rb').read()
L = [struct.unpack('<iii', b[8 + i * 16:20 + i * 16]) for i in range(64)]
lump = lambda i: b[L[i][0]:L[i][0] + L[i][1]]
ents = [dict(re.findall(r'"([^"]*)" "([^"]*)"', e)) for e in lump(0).decode('latin1').split('}')]
verts = np.frombuffer(lump(3), np.float32).reshape(-1, 3); edges = np.frombuffer(lump(12), np.uint16).reshape(-1, 2); sedges = np.frombuffer(lump(13), np.int32)
texinfo = [struct.unpack('<16fii', lump(6)[i:i + 72]) for i in range(0, L[6][1], 72)]
texdata = [struct.unpack('<3fiiiii', lump(2)[i:i + 32]) for i in range(0, L[2][1], 32)]
table = np.frombuffer(lump(44), np.int32); strings = lump(43)
matname = lambda i: strings[table[i]:strings.index(b'\0', table[i])].decode('latin1').lower().replace('\\', '/')
models = [struct.unpack('<9f3i', lump(14)[i:i + 48]) for i in range(0, L[14][1], 48)]
light = lump(8) or lump(53)
fl = 7 if L[7][1] else 58; faces = [struct.unpack('<HBBihhhh4Bif2i2iiHHI', lump(fl)[i:i + 56]) for i in range(0, L[fl][1], 56)]
pak = zipfile.ZipFile(io.BytesIO(lump(40))); files = {n.lower().replace('\\', '/'): n for n in pak.namelist()}
spawn = np.array([[float(x) for x in e['origin'].split()] for e in ents if e.get('classname', '').startswith('info_player_') and 'origin' in e]); mid = np.median(spawn, 0)
# which entity a brush model belongs to
owner = {0: ((0, 0, 0), 'worldspawn')}
for e in ents:
    if e.get('model', '').startswith('*'): owner[int(e['model'][1:])] = (tuple(float(x) for x in e.get('origin', '0 0 0').split()), e.get('classname', ''))

def material(m):
    """texture picture (or None) and how it is drawn"""
    kind = ''; base = None
    for hop in range(3):
        f = files.get('materials/' + m + '.vmt')
        if not f: break
        t = pak.read(f).decode('latin1').lower()
        inc = re.search(r'"?include"?\s+"?materials/([^"\s]+?)\.vmt', t); bt = re.search(r'"?\$basetexture"?\s+"?([^"\s]+)', t)
        if re.search(r'"?\$alphatest"?\s+"?1', t): kind = '{'
        elif re.search(r'"?\$translucent"?\s+"?1', t): kind = '{'
        if t.lstrip().strip('"').startswith('water'): kind = '!'
        if bt: base = bt[1].replace('\\', '/'); base = base[:-4] if base.endswith('.vtf') else base; break
        if not inc: break
        m = inc[1]
    for c in (base, m):
        f = c and files.get('materials/' + c + '.vtf')
        if f:
            try:
                v = VTF.read(io.BytesIO(pak.read(f))); v.load(); fr = v.get(); im = fr.to_PIL(); return im, kind
            except Exception as x: print('  texture', c, x)
    return None, kind

groups = {}
for mi, mod in enumerate(models):
    if mi not in owner: continue
    org, cls = owner[mi]
    if cls.startswith(('trigger_', 'func_buyzone', 'func_bomb', 'func_hostage', 'func_clip', 'func_ladder')): continue
    for fi in range(mod[10], mod[10] + mod[11]):
        f = faces[fi]; first, n, ti, disp = f[3], f[4], f[5], f[6]
        if ti < 0 or disp >= 0: continue
        T = texinfo[ti]; flags = T[16]; td = texdata[T[17]]
        if flags & (0x2 | 0x4 | 0x80 | 0x100 | 0x200 | 0x40): continue
        mat = matname(td[3])
        mat = re.sub(r'^maps/[^/]+/(.+?)(_-?\d+){3}$', r'\1', mat)
        if mat.startswith('tools/'): continue
        P = []
        for s in sedges[first:first + n]: P.append(verts[edges[s][0]] if s >= 0 else verts[edges[-s][1]])
        P = np.array(P, float)
        if np.any(np.abs(P[:, :2].mean(0) + org[:2] - mid[:2]) > 5600): continue
        g = groups.setdefault(mat, dict(pos=[], uv=[], col=[], idx=[], refl=td[:3], w=td[4], h=td[5]))
        w, h = max(1, td[4]), max(1, td[5]); lo, (mu, mv), (lw, lh) = f[12], f[14:16], f[16:18]
        k = len(g['pos']) // 3
        # light: big faces are cut so the light keeps its shape
        def lum(p):
            if lo < 0 or not light: return 0.8
            u = p @ T[8:11] + T[11] - mu; v = p @ T[12:15] + T[15] - mv
            x, y = int(min(max(round(u), 0), lw)), int(min(max(round(v), 0), lh)); o = lo + 4 * (y * (lw + 1) + x)
            r, gg, bb, e = struct.unpack('<BBBb', light[o:o + 4]); s = 2.0 ** e / 255
            return np.clip(np.array([r, gg, bb]) * s, 0, 4)
        def tri(a, bq, c, depth):
            e = [np.linalg.norm(a - bq), np.linalg.norm(bq - c), np.linalg.norm(c - a)]; q = int(np.argmax(e))
            if e[q] > 220 and depth < 7 and lo >= 0 and abs(P[:, :2].mean(0) - mid[:2]).max() < 1500:
                if q == 0: m = (a + bq) / 2; tri(a, m, c, depth + 1); tri(m, bq, c, depth + 1)
                elif q == 1: m = (bq + c) / 2; tri(a, bq, m, depth + 1); tri(a, m, c, depth + 1)
                else: m = (c + a) / 2; tri(a, bq, m, depth + 1); tri(m, bq, c, depth + 1)
                return
            for p in (a, bq, c): put(p)
        seen = {}
        def put(p):
            key = tuple(np.round(p, 2))
            if key not in seen:
                seen[key] = len(g['pos']) // 3
                x, y, z = p + org
                g['pos'] += [round(x, 1) + 0.0, round(z, 1) + 0.0, round(-y, 1) + 0.0]
                g['uv'] += [round(float(p @ T[0:3] + T[3]) / w, 3), round(-float(p @ T[4:7] + T[7]) / h, 3)]
                g['col'] += list(np.broadcast_to(lum(p), 3))
            g['idx'].append(seen[key])
        for q in range(1, n - 1): tri(P[0], P[q], P[q + 1], 0)
# exposure: the same for the whole map, so half of what you see is about 60% bright
allc = np.concatenate([np.array(g['col']) for g in groups.values()]); scale = 0.62 / max(0.02, np.percentile(allc, 60) ** (1 / 2.2))
d = os.path.join(OUT, name); shutil.rmtree(d, ignore_errors=True); os.makedirs(d + '/tex')
out = []; lost = []
for i, (m, g) in enumerate(sorted(groups.items())):
    im, kind = material(m)
    if im is None:
        lost.append(m); c = np.clip(np.array(g['refl']) ** (1 / 2.2), 0.12, 1); im = Image.new('RGB', (8, 8), tuple(int(255 * x) for x in c))
    im = im.convert('RGBA' if kind == '{' else 'RGB')
    if max(im.size) > 512: im = im.resize((max(1, im.width * 512 // max(im.size)), max(1, im.height * 512 // max(im.size))), Image.LANCZOS)
    if kind != '{' and max(im.size) > 64: im = im.quantize(128, dither=Image.Dither.FLOYDSTEINBERG)
    im.save(f'{d}/tex/{i}.png')
    col = [round(float(x), 2) for x in np.clip(np.power(np.array(g['col']), 1 / 2.2) * scale, 0.1, 1)]
    out.append(dict(name=kind + m.split('/')[-1].lstrip('{!'), tex=i, pos=g['pos'], uv=g['uv'], col=col, idx=g['idx']))
lad = dict(pos=[], idx=[])
if vmf:
    sys.path.insert(0, os.path.join(HERE, '..', 'server/csgo/tools/botmap')); import botmap
    for c, k, sols in botmap.parse(vmf):
        for sol in sols:
            if not any('invisibleladder' in x[2] for x in sol): continue
            p = botmap.orient(sol)
            if len(p) < 4 or np.any(np.abs(p.mean(0)[:2] - mid[:2]) > 5600): continue
            a, z = p.min(0), p.max(0); s = len(lad['pos']) // 3
            for x in (a[0], z[0]):
                for y in (a[1], z[1]):
                    for h in (a[2], z[2]): lad['pos'] += [round(x, 1), round(h, 1), round(-y, 1)]
            for q in ((0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (1, 5, 7, 3), (0, 2, 6, 4)): lad['idx'] += [s + q[0], s + q[1], s + q[2], s + q[0], s + q[2], s + q[3]]
sides = []
if sky and os.path.isdir(f'{OUT}/{sky}/sky'): shutil.copytree(f'{OUT}/{sky}/sky', d + '/sky'); sides = sorted(x[:-4] for x in os.listdir(d + '/sky'))
class E(json.JSONEncoder):
    def default(s, o): return float(o) if isinstance(o, np.floating) else int(o)
open(d + '/map.js', 'w').write('/* made by tools/bsp2web.py */\nwindow.KT_MAPS=window.KT_MAPS||{};window.KT_MAPS[' + json.dumps(name) + ']=' + json.dumps(dict(groups=out, ladders=lad, sky=sides), separators=(',', ':'), cls=E) + ';\n')
size = sum(os.path.getsize(os.path.join(r, x)) for r, _, fs in os.walk(d) for x in fs)
print(name, 'groups', len(out), 'triangles', sum(len(g['idx']) for g in out) // 3, 'ladders', len(lad['pos']) // 24, 'size %.1f MB' % (size / 1e6), 'exposure %.2f' % scale); print('  colours only:', len(lost), lost[:12])
