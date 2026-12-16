# GoldSrc studio model (v10) reader: meshes, textures, bone animation -> posed vertices
import struct, math
import numpy as np

class MDL:
    def __init__(self, path):
        self.b = b = open(path, 'rb').read()
        assert b[:4] == b'IDST', b[:4]
        I = lambda o: struct.unpack_from('<i', b, o)[0]
        self.I = I
        self.numbones, self.boneindex = I(140), I(144)
        self.numseq, self.seqindex = I(164), I(168)
        self.numseqgroups = I(172)
        self.numtex, self.texindex = I(180), I(184)
        self.numskinref, self.numskinfam, self.skinindex = I(192), I(196), I(200)
        self.numbp, self.bpindex = I(204), I(208)
        self.bones = []
        for i in range(self.numbones):
            o = self.boneindex + i * 112
            name = b[o:o+32].split(b'\0')[0].decode('latin1')
            parent = I(o + 32)
            value = struct.unpack_from('<6f', b, o + 64)
            scale = struct.unpack_from('<6f', b, o + 88)
            self.bones.append(dict(name=name, parent=parent, value=value, scale=scale))
        self.seqs = []
        for i in range(self.numseq):
            o = self.seqindex + i * 176
            self.seqs.append(dict(name=b[o:o+32].split(b'\0')[0].decode('latin1'), fps=struct.unpack_from('<f', b, o+32)[0],
                                  numframes=I(o+56), motiontype=I(o+68), motionbone=I(o+72), numblends=I(o+120),
                                  animindex=I(o+124), seqgroup=I(o+156)))
        self.textures = []
        for i in range(self.numtex):
            o = self.texindex + i * 80
            self.textures.append(dict(name=b[o:o+64].split(b'\0')[0].decode('latin1'), flags=I(o+64), w=I(o+68), h=I(o+72), index=I(o+76)))
        self.skinref = list(struct.unpack_from('<%dh' % self.numskinref, b, self.skinindex))

    def tex_rgb(self, t):
        w, h, o = t['w'], t['h'], t['index']
        idx = np.frombuffer(self.b, np.uint8, w * h, o).reshape(h, w)
        pal = np.frombuffer(self.b, np.uint8, 768, o + w * h).reshape(256, 3)
        return pal[idx]

    def bodyparts(self):
        b, I = self.b, self.I
        out = []
        for i in range(self.numbp):
            o = self.bpindex + i * 76
            name = b[o:o+64].split(b'\0')[0].decode('latin1')
            nummodels, modelindex = I(o+64), I(o+72)
            models = []
            for m in range(nummodels):
                mo = modelindex + m * 112
                models.append(dict(name=b[mo:mo+64].split(b'\0')[0].decode('latin1'), nummesh=I(mo+72), meshindex=I(mo+76),
                                   numverts=I(mo+80), vertinfoindex=I(mo+84), vertindex=I(mo+88)))
            out.append(dict(name=name, models=models))
        return out

    def triangles(self, model):
        """list of (skinref, [(vertidx, s, t) x3])"""
        b, I = self.b, self.I
        tris = []
        for k in range(model['nummesh']):
            mo = model['meshindex'] + k * 20
            triindex, skinref = I(mo + 4), I(mo + 8)
            p = triindex
            while True:
                n = struct.unpack_from('<h', b, p)[0]; p += 2
                if n == 0: break
                fan = n < 0; n = abs(n)
                cmds = [struct.unpack_from('<4h', b, p + j * 8) for j in range(n)]; p += n * 8
                vs = [(c[0], c[2], c[3]) for c in cmds]
                for j in range(2, n):
                    if fan: tri = (vs[0], vs[j-1], vs[j])
                    elif j % 2 == 0: tri = (vs[j-2], vs[j-1], vs[j])
                    else: tri = (vs[j-1], vs[j-2], vs[j])
                    tris.append((skinref, tri))
        return tris

    def verts(self, model):
        n = model['numverts']
        v = np.frombuffer(self.b, np.float32, n * 3, model['vertindex']).reshape(n, 3).astype(np.float64)
        bone = np.frombuffer(self.b, np.uint8, n, model['vertinfoindex'])
        return v, bone

    def _animval(self, p, frame, scale):
        b = self.b
        k = frame
        while True:
            valid, total = b[p], b[p+1]
            if total > k: break
            k -= total
            p += (valid + 1) * 2
            if total == 0: return 0.0
        if valid > k: return struct.unpack_from('<h', b, p + (k + 1) * 2)[0] * scale
        return struct.unpack_from('<h', b, p + valid * 2)[0] * scale

    def bone_matrices(self, seqi, frame, blend=0):
        s = self.seqs[seqi]
        assert s['seqgroup'] == 0
        nb = self.numbones
        anim = s['animindex'] + blend * nb * 12
        mats = []
        for i, bn in enumerate(self.bones):
            ao = anim + i * 12
            offs = struct.unpack_from('<6H', self.b, ao)
            vals = []
            for j in range(6):
                v = bn['value'][j]
                if offs[j]: v += self._animval(ao + offs[j], frame, bn['scale'][j])
                vals.append(v)
            pos, ang = vals[:3], vals[3:]
            if i == s['motionbone'] or bn['parent'] == -1:
                mt = s['motiontype']
                if mt & 1: pos[0] = 0.0
                if mt & 2: pos[1] = 0.0
                if mt & 4: pos[2] = 0.0
            m = angle_matrix(ang); m[:3, 3] = pos
            if bn['parent'] >= 0: m = mats[bn['parent']] @ m
            mats.append(m)
        return mats

def angle_matrix(a):
    # HL AngleQuaternion(angles) then QuaternionMatrix; angles: [0]=roll(x) [1]=pitch(y) [2]=yaw(z)
    sy, cy = math.sin(a[2] * .5), math.cos(a[2] * .5)
    sp, cp = math.sin(a[1] * .5), math.cos(a[1] * .5)
    sr, cr = math.sin(a[0] * .5), math.cos(a[0] * .5)
    x = sr * cp * cy - cr * sp * sy
    y = cr * sp * cy + sr * cp * sy
    z = cr * cp * sy - sr * sp * cy
    w = cr * cp * cy + sr * sp * sy
    m = np.eye(4)
    m[0, 0] = 1 - 2*y*y - 2*z*z; m[1, 0] = 2*x*y + 2*w*z; m[2, 0] = 2*x*z - 2*w*y
    m[0, 1] = 2*x*y - 2*w*z; m[1, 1] = 1 - 2*x*x - 2*z*z; m[2, 1] = 2*y*z + 2*w*x
    m[0, 2] = 2*x*z + 2*w*y; m[1, 2] = 2*y*z - 2*w*x; m[2, 2] = 1 - 2*x*x - 2*y*y
    return m
