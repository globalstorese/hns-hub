import json, numpy as np, sys, os
from PIL import Image
from probe_lib import Posed
src, glob, prefix, out = sys.argv[1:5]
P = Posed(src); m = P.m
model = m.bodyparts()[0]['models'][0]
v, bone = m.verts(model)
tris = m.triangles(model)
POSES = {'idle': [('idle1', 0, 'ref_aim_knife')], 'jump': [('jump', 18, 'ref_aim_knife')], 'crouch': [('crouch_idle', 0, 'crouch_aim_knife')],
         'run': [('run', int(i * 4.5), 'ref_aim_knife') for i in range(8)], 'crun': [('crouchrun', i * 5, 'crouch_aim_knife') for i in range(6)]}
posed = {}
for k, lst in POSES.items():
    posed[k] = []
    for g, f, a in lst:
        mats = P.mats(g, f, a)
        o = np.empty_like(v)
        for i in range(len(v)): M = mats[bone[i]]; o[i] = M[:3, :3] @ v[i] + M[:3, 3]
        posed[k].append(np.stack([o[:, 0], o[:, 2], -o[:, 1]], 1))
entries = []
os.makedirs(os.path.join(out, 'ghost', 'tex'), exist_ok=True)
for ref in sorted(set(r for r, _ in tris)):
    t = m.textures[m.skinref[ref]]
    name = f'{prefix}_{ref}'
    Image.fromarray(m.tex_rgb(t)).save(os.path.join(out, 'ghost', 'tex', name + '.png'))
    order, uv = [], []
    for r, tri in tris:
        if r != ref: continue
        for vi, s, tt in tri:
            order.append(vi); uv += [round(s / t['w'], 4), round(1 - tt / t['h'], 4)]
    e = {'tex': name, 'uv': uv, 'idx': list(range(len(order))), 'poses': {}}
    for k, frames in posed.items():
        e['poses'][k] = [[round(float(x), 1) for x in F[order].reshape(-1)] for F in frames]
    entries.append(e)
    print(name, t['name'], len(order) // 3, 'tris')
open(os.path.join(out, glob.lower().replace('kt_', '') + '.js'), 'w').write(f'window.{glob}=' + json.dumps(entries, separators=(',', ':')) + ';\n')
