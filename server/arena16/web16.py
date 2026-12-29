# python3 web16.py queue_brick-world.bsp : the stadium for the site's 3D view = the 3D map of rayish_brick-world + the added pictures
import sys, os, json, shutil, struct, numpy as np
from PIL import Image
from gsbsp import B
R = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'renderer', 'maps'); OLD, NEW = 'rayish_brick-world', 'queue_brick-world'
b = B(sys.argv[1]); s = open(f'{R}/{OLD}/map.js').read(); i = s.index(']={') + 2; m = json.loads(s[i:].rstrip().rstrip(';'))
# how the old export turned the texture axes: found from its own numbers
g0 = m['groups'][0]; P = np.array(g0['pos']).reshape(-1, 3); U = np.array(g0['uv']).reshape(-1, 2); ok = {}
at = {}
for f in range(1805):
    if b.tn(f) == g0['name']:
        for p in b.poly(f): at.setdefault(tuple(np.round(p, 1)), []).append(f)
for q, u in list(zip(P, U))[:200]:
    q = np.array([q[0], -q[2], q[1]])                                    # the page has y up: x, z, -y
    for f in at.get(tuple(np.round(q, 1)), []):
        t = b.texinfo[b.faces[f]['ti']]; w, h = b.tex[t['m']][1:3]; x = (q @ t['s'][:3] + t['s'][3]) / w; y = (q @ t['t'][:3] + t['t'][3]) / h
        for sg in (1, -1): ok[sg] = ok.get(sg, 0) + (abs((u[0] - x)) < .01 and abs(u[1] - sg * y) < .01)
sg = max(ok, key=ok.get); print('axes', ok); assert ok[sg] > 100
shutil.rmtree(f'{R}/{NEW}', ignore_errors=True); shutil.copytree(f'{R}/{OLD}', f'{R}/{NEW}')
light = np.frombuffer(b.L['light'], 'u1'); G = {}
for k in range(62, len(b.models)):
    for f in range(b.models[k]['ff'], b.models[k]['ff'] + b.models[k]['nf']):
        F = b.faces[f]; t = b.texinfo[F['ti']]; n, w, h, _ = b.tex[t['m']]; p = b.poly(f).astype(float); S = p @ t['s'][:3] + t['s'][3]; T = p @ t['t'][:3] + t['t'][3]; s0, t0 = np.floor(S.min() / 16), np.floor(T.min() / 16); lw = int(np.ceil(S.max() / 16) - s0) + 1
        g = G.setdefault(n, dict(pos=[], uv=[], col=[], idx=[], m=t['m'])); o = len(g['pos']) // 3
        for q, a, c in zip(p, S, T):
            j = F['lo'] + 3 * (int(round(c / 16 - t0)) * lw + int(round(a / 16 - s0))); g['pos'] += [round(float(x), 1) for x in (q[0], q[2], -q[1])]; g['uv'] += [round(a / w, 4), round(sg * c / h, 4)]; g['col'] += [round(min(1.6, int(x) / 128), 3) for x in light[j:j + 3]]
        for a in range(1, len(p) - 1): g['idx'] += [o, o + a, o + a + 1]
nt = max(int(x.split('.')[0]) for x in os.listdir(f'{R}/{NEW}/tex')) + 1
for n, g in G.items():
    _, w, h, d = b.tex[g.pop('m')]; o = struct.unpack('<I', d[24:28])[0]; e = struct.unpack('<I', d[36:40])[0] + (w >> 3) * (h >> 3) + 2; px = np.frombuffer(d[o:o + w * h], 'u1'); pal = np.frombuffer(d[e:e + 768], 'u1').reshape(-1, 3)
    a = np.zeros((w * h, 4), 'u1'); a[:, :3] = pal[px]; a[:, 3] = 255
    if n[0] == '{': a[px == 255] = 0
    im = Image.fromarray(a.reshape(h, w, 4)); (im if n[0] == '{' else im.convert('RGB')).save(f'{R}/{NEW}/tex/{nt}.png', optimize=True); g.update(tex=nt, name=n); m['groups'].append(g); nt += 1
open(f'{R}/{NEW}/map.js', 'w').write('window.KT_MAPS=window.KT_MAPS||{};window.KT_MAPS[' + json.dumps(NEW) + ']=' + json.dumps(m, separators=(',', ':')) + ';\n'); print('groups', len(m['groups']), 'bytes', os.path.getsize(f'{R}/{NEW}/map.js'))
