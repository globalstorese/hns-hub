import struct, re, sys, math
from collections import Counter, defaultdict

def load(path):
    d = open(path, 'rb').read()
    L = [struct.unpack_from('<ii', d, 4 + 8 * i) for i in range(15)]
    def lump(i): o, l = L[i]; return d[o:o + l]
    B = {}
    ents_txt = lump(0).decode('latin1')
    ents = []
    for blk in re.findall(r'\{([^{}]*)\}', ents_txt):
        ents.append(dict(re.findall(r'"([^"]*)"\s+"([^"]*)"', blk)))
    B['ents'] = ents
    p = lump(1); B['planes'] = [struct.unpack_from('<4fi', p, i) for i in range(0, len(p), 20)]
    v = lump(3); B['verts'] = [struct.unpack_from('<3f', v, i) for i in range(0, len(v), 12)]
    e = lump(12); B['edges'] = [struct.unpack_from('<2H', e, i) for i in range(0, len(e), 4)]
    s = lump(13); B['surfedges'] = [struct.unpack_from('<i', s, i)[0] for i in range(0, len(s), 4)]
    f = lump(7); B['faces'] = [struct.unpack_from('<HHiHH4Bi', f, i) for i in range(0, len(f), 20)]
    t = lump(6); B['texinfo'] = [struct.unpack_from('<8f2i', t, i) for i in range(0, len(t), 40)]
    m = lump(14); B['models'] = [struct.unpack_from('<9f4i3i', m, i) for i in range(0, len(m), 64)]
    tx = lump(2); n = struct.unpack_from('<i', tx, 0)[0]
    offs = struct.unpack_from('<%di' % n, tx, 4)
    names = []
    for o in offs:
        names.append(tx[o:o + 16].split(b'\0')[0].decode('latin1') if o >= 0 else '')
    B['texnames'] = names
    return B

def face_poly(B, fi):
    pl, side, fe, ne, ti = B['faces'][fi][:5]
    pts = []
    for k in range(fe, fe + ne):
        se = B['surfedges'][k]
        if se >= 0: pts.append(B['verts'][B['edges'][se][0]])
        else: pts.append(B['verts'][B['edges'][-se][1]])
    nx, ny, nz, dist, _ = B['planes'][pl]
    if side: nx, ny, nz, dist = -nx, -ny, -nz, -dist
    tex = B['texnames'][B['texinfo'][ti][8]]
    return pts, (nx, ny, nz), dist, tex
