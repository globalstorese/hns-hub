# python3 view16.py map.bsp out.png x y z yaw pitch [more views]: draws the map like the game does (one sided faces, sky is see-through)
import sys, ctypes, numpy as np, struct
from PIL import Image
sys.path.insert(0, '/tmp')
from gsbsp import B
L = ctypes.CDLL('/home/claude/orbit/ras.so'); b = B(sys.argv[1]); W, H = 1280, 720
fp = lambda a: a.ctypes.data_as(ctypes.POINTER(ctypes.c_float)); up = lambda a: a.ctypes.data_as(ctypes.POINTER(ctypes.c_ubyte))
def rgba(t):
    n, w, h, d = t
    if len(d) < 100: return None
    o = struct.unpack('<I', d[24:28])[0]; px = np.frombuffer(d[o:o + w * h], 'u1'); e = struct.unpack('<I', d[36:40])[0] + (w >> 3) * (h >> 3) + 2; pal = np.frombuffer(d[e:e + 768], 'u1').reshape(-1, 3)
    r = np.zeros((w * h, 4), 'u1'); r[:, :3] = pal[px]; r[:, 3] = np.where((px == 255) & (n[:1] == '{'), 0, 255); return np.ascontiguousarray(r)
TX = [rgba(t) for t in b.tex]; hide = set()
import re
for e in b.L['ent'].decode('latin1').split('}'):
    if re.search('trigger|buyzone|func_ladder|bomb', e) and '"*' in e: hide.add(int(e.split('"*')[1].split('"')[0]))
FL = [f for i, m in enumerate(b.models) if i not in hide for f in range(m['ff'], m['ff'] + m['nf'])]; light = np.frombuffer(b.L['light'], 'u1')
import os
SKY = {n: np.asarray(Image.open(f'/home/claude/orbit/sky/ktorbit{n}.png')) for n in ('rt', 'lf', 'bk', 'ft', 'up', 'dn')}
def view(x, y, z, yaw, pitch, fov=90):
    e = np.array([x, y, z], float); ya, pa = np.radians([yaw, pitch]); f = np.array([np.cos(pa) * np.cos(ya), np.cos(pa) * np.sin(ya), -np.sin(pa)]); r = np.array([np.sin(ya), -np.cos(ya), 0]); u = np.cross(r, f); k = W / 2 / np.tan(np.radians(fov / 2))
    zb = np.zeros(W * H, 'f4'); out = np.zeros((W * H, 3), 'u1'); g = np.linspace(0, 1, H); out[:] = np.repeat(np.stack([90 + 60 * g, 110 + 50 * g, 160 + 20 * g], 1), W, 0).astype('u1')
    if SKY:
        gx, gy = np.meshgrid((np.arange(W) + .5 - W / 2) / k, (H / 2 - np.arange(H) - .5) / k); d = f + gx[..., None] * r + gy[..., None] * u; m = np.abs(d).max(-1); X, Y, Z = d[..., 0], d[..., 1], d[..., 2]; o = np.zeros((H, W, 3), 'u1')
        for n, (c, s_, t_) in {'rt': (X, -Y, Z), 'lf': (-X, Y, Z), 'bk': (Y, X, Z), 'ft': (-Y, -X, Z), 'up': (Z, -Y, -X), 'dn': (-Z, -Y, X)}.items():
            z = (c >= m - 1e-9) & (c > 0); a = SKY[n]; N = a.shape[0]; o[z] = a[np.clip(((1 - t_[z] / c[z]) / 2 * N).astype(int), 0, N - 1), np.clip(((s_[z] / c[z] + 1) / 2 * N).astype(int), 0, N - 1)]
        out[:] = o.reshape(-1, 3)
    for i in FL:
        F = b.faces[i]; q = b.planes[F['p']]; s = (q['n'] @ e - q['d']) * (-1 if F['side'] else 1)
        if s <= 0: continue
        t = b.texinfo[F['ti']]; nm, tw, th, _ = b.tex[t['m']]
        if nm == 'sky' or TX[t['m']] is None or nm in ('CLIP', 'NULL', 'aaatrigger'): continue
        P = b.poly(i).astype(float); S = P @ t['s'][:3] + t['s'][3]; T = P @ t['t'][:3] + t['t'][3]; s0, t0 = np.floor(S.min() / 16), np.floor(T.min() / 16); lw, lh = int(np.ceil(S.max() / 16) - s0) + 1, int(np.ceil(T.max() / 16) - t0) + 1
        D = P - e; V = np.c_[D @ r, D @ u, D @ f, S, T, S / 16 - s0, T / 16 - t0]; c = []
        for j in range(len(V)):
            A, C = V[j], V[(j + 1) % len(V)]; ia, ic = A[2] > 2, C[2] > 2
            if ia: c.append(A)
            if ia != ic: c.append(A + (C - A) * (2 - A[2]) / (C[2] - A[2]))
        if len(c) < 3: continue
        c = np.array(c); iz = 1 / c[:, 2]; v = np.ascontiguousarray(np.c_[W / 2 + k * c[:, 0] * iz, H / 2 - k * c[:, 1] * iz, iz, c[:, 3:] * iz[:, None]].astype('f4'))
        lm = np.ascontiguousarray(light[F['lo']:F['lo'] + lw * lh * 3]) if F['lo'] >= 0 else None
        L.poly(fp(v), len(v), up(TX[t['m']]), tw, th, int(nm[:1] == '{'), up(lm) if lm is not None else None, lw, lh, fp(zb), up(out), W, H, ctypes.c_float(1.9))
    return Image.fromarray(out.reshape(H, W, 3))
if __name__ == '__main__':
    a = [float(q) for q in sys.argv[3:]]; V = [view(*a[i:i + 5]) for i in range(0, len(a), 5)]; n = len(V); c = 2 if n > 1 else 1; im = Image.new('RGB', (W * c, H * ((n + c - 1) // c)))
    for i, q in enumerate(V): im.paste(q, (i % c * W, i // c * H))
    im.save(sys.argv[2])
