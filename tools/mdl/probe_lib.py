import json, struct, numpy as np
from mdl import MDL, angle_matrix
class Posed:
    def __init__(self, path):
        self.m = m = MDL(path)
        self.spine = [b['name'] for b in m.bones].index('Bip01 Spine')
        self.idx = {s['name']: i for i, s in reversed(list(enumerate(m.seqs)))}
    def local(self, seq, frame, blend):
        m = self.m; s = m.seqs[seq]; anim = s['animindex'] + blend*m.numbones*12; L = []
        for i, bn in enumerate(m.bones):
            ao = anim+i*12; offs = struct.unpack_from('<6H', m.b, ao); vals = []
            for j in range(6):
                val = bn['value'][j]
                if offs[j]: val += m._animval(ao+offs[j], frame, bn['scale'][j])
                vals.append(val)
            pos = vals[:3]
            if bn['parent'] == -1:
                mt = s['motiontype']
                if mt & 1: pos[0] = 0
                if mt & 2: pos[1] = 0
                if mt & 4: pos[2] = 0
            M = angle_matrix(vals[3:]); M[:3, 3] = pos; L.append(M)
        return L
    def mats(self, gait, gf, aim, af=0, ab=4):
        m = self.m; Lg = self.local(self.idx[gait], gf, 0); La = self.local(self.idx[aim], af, ab); mats = []
        for i, bn in enumerate(m.bones):
            M = Lg[i] if i < self.spine else La[i]
            if bn['parent'] >= 0: M = mats[bn['parent']] @ M
            mats.append(M)
        return mats
