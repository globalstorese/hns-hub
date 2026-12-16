# Exports a CS 1.6 player model as a bone rig for the web viewer, plus the knife and grenade models.
#   rig: bones (parents), which bones follow the legs animation, skinned meshes (vertices in bone space),
#        and the animation frames we need (local position + quaternion per bone)
import json, math, os, struct, sys
import numpy as np
from PIL import Image
from mdl import MDL

def quat(a):
    sy, cy = math.sin(a[2] * .5), math.cos(a[2] * .5)
    sp, cp = math.sin(a[1] * .5), math.cos(a[1] * .5)
    sr, cr = math.sin(a[0] * .5), math.cos(a[0] * .5)
    return (sr * cp * cy - cr * sp * sy, cr * sp * cy + sr * cp * sy, cr * cp * sy - sr * sp * cy, cr * cp * cy + sr * sp * sy)

def local_frame(m, seq, frame, blend):
    s = m.seqs[seq]; anim = s['animindex'] + blend * m.numbones * 12; out = []
    for i, bn in enumerate(m.bones):
        ao = anim + i * 12; offs = struct.unpack_from('<6H', m.b, ao); vals = []
        for j in range(6):
            v = bn['value'][j]
            if offs[j]: v += m._animval(ao + offs[j], frame, bn['scale'][j])
            vals.append(v)
        pos = vals[:3]
        if bn['parent'] == -1:
            mt = s['motiontype']
            if mt & 1: pos[0] = 0
            if mt & 2: pos[1] = 0
            if mt & 4: pos[2] = 0
        q = quat(vals[3:])
        out += [round(pos[0], 2), round(pos[1], 2), round(pos[2], 2)] + [round(x, 4) for x in q]
    return out

def seqinfo(m, i):
    o = m.seqindex + i * 176
    return dict(fps=struct.unpack_from('<f', m.b, o + 32)[0], lin=struct.unpack_from('<3f', m.b, o + 76))

def tex_png(m, t, path):
    Image.fromarray(m.tex_rgb(t)).save(path)

def meshes(m, model, texnames, bone_space=True, mats=None, to_three=False):
    v, bone = m.verts(model)
    out = []
    tris = m.triangles(model)
    for ref in sorted(set(r for r, _ in tris)):
        t = m.textures[m.skinref[ref]]
        uv, bones, pos = [], [], []
        for r, tri in tris:
            if r != ref: continue
            for vi, s, tt in tri:
                uv += [round(s / t['w'], 4), round(1 - tt / t['h'], 4)]
                p = v[vi]
                if mats is not None:
                    M = mats[bone[vi]]; p = M[:3, :3] @ p + M[:3, 3]
                if to_three: p = (p[0], p[2], -p[1])
                pos += [round(float(x), 2) for x in p]
                bones.append(int(bone[vi]))
        e = {'tex': texnames[m.skinref[ref]], 'uv': uv, 'pos': pos}
        if bone_space: e['bone'] = bones
        out.append(e)
    return out

def player(path, prefix, texdir):
    m = MDL(path)
    names = [b['name'] for b in m.bones]
    parents = [b['parent'] for b in m.bones]
    # legs animation drives the root, the pelvis and everything hanging off the thighs/butt
    def under(i, roots):
        while i >= 0:
            if names[i] in roots: return True
            i = parents[i]
        return False
    legs = {'Bip01 L Thigh', 'Bip01 R Thigh', '-- R Butt', '-- L butt'}
    gait = [names[i] in ('Bip01', 'Bip01 Pelvis') or under(i, legs) for i in range(len(names))]
    texnames = []
    for i, t in enumerate(m.textures):
        n = f'{prefix}_{i}'; texnames.append(n); tex_png(m, t, os.path.join(texdir, n + '.png'))
    body = m.bodyparts()[0]['models'][0]
    idx = {s['name']: i for i, s in reversed(list(enumerate(m.seqs)))}
    seqs = {}
    def add(name, blends, frames=None):
        i = idx[name]; info = seqinfo(m, i); nf = m.seqs[i]['numframes']
        fr = range(nf) if frames is None else frames
        for b in blends:
            key = name if len(blends) == 1 else f'{name}@{b}'
            seqs[key] = {'fps': info['fps'], 'lin': round(info['lin'][0], 2), 'frames': [local_frame(m, i, f, b) for f in fr]}
    for g in ['idle1', 'walk', 'run', 'crouch_idle', 'crouchrun']: add(g, [0], [0] if g in ('idle1', 'crouch_idle') else None)
    add('jump', [0], [18])
    for a in ['ref_aim_knife', 'crouch_aim_knife', 'ref_aim_grenade', 'crouch_aim_grenade']: add(a, [1, 4, 7], [0])
    for a in ['ref_shoot_knife', 'crouch_shoot_knife', 'ref_shoot_grenade', 'crouch_shoot_grenade']: add(a, [4])
    return {'bones': len(names), 'parents': parents, 'gait': gait, 'hand': names.index('Bip01 R Hand'),
            'meshes': meshes(m, body, texnames), 'seqs': seqs}

def held(path, prefix, texdir):
    # a p_ model: its vertices in the right hand's space
    m = MDL(path)
    names = [b['name'] for b in m.bones]
    mats = m.bone_matrices(0, 0)
    h = names.index('Bip01 R Hand')
    inv = np.linalg.inv(mats[h])
    texnames = []
    for i, t in enumerate(m.textures):
        n = f'{prefix}_{i}'; texnames.append(n); tex_png(m, t, os.path.join(texdir, n + '.png'))
    rel = [inv @ M for M in mats]
    return meshes(m, m.bodyparts()[0]['models'][0], texnames, bone_space=False, mats=rel)

def world(path, prefix, texdir):
    m = MDL(path)
    mats = m.bone_matrices(0, 0)
    texnames = []
    for i, t in enumerate(m.textures):
        n = f'{prefix}_{i}'; texnames.append(n); tex_png(m, t, os.path.join(texdir, n + '.png'))
    return meshes(m, m.bodyparts()[0]['models'][0], texnames, bone_space=False, mats=mats, to_three=True)

if __name__ == '__main__':
    out = sys.argv[1]
    texdir = os.path.join(out, 'rig', 'tex'); os.makedirs(texdir, exist_ok=True)
    P = '/mnt/user-data/uploads/'
    for key, path in [('t', P + 'player/leet/leet.mdl'), ('ct', P + 'player/gign/gign.mdl')]:
        rig = player(path, key, texdir)
        open(os.path.join(out, 'rig', f'{key}.js'), 'w').write(f'(window.KT_RIG=window.KT_RIG||{{}}).{key}=' + json.dumps(rig, separators=(',', ':')) + ';\n')
        print(key, rig['bones'], 'bones', sum(len(s['frames']) for s in rig['seqs'].values()), 'frames')
    items = {
        'held': {k: held(P + f'models/p_{f}.mdl', 'p' + k, texdir) for k, f in [('knife', 'knife'), ('flash', 'flashbang'), ('smoke', 'smokegrenade'), ('he', 'hegrenade')]},
        'world': {k: world(P + f'models/w_{f}.mdl', 'w' + k, texdir) for k, f in [('flash', 'flashbang'), ('smoke', 'smokegrenade'), ('he', 'hegrenade')]},
    }
    open(os.path.join(out, 'rig', 'items.js'), 'w').write('window.KT_ITEMS=' + json.dumps(items, separators=(',', ':')) + ';\n')
