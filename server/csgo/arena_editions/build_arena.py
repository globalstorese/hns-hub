# KAYTOS arena editions: takes a decompiled map (VMF) and builds our own stadium around its play
# area plus a knife arena floating above it. The play area itself is not touched: the sky walls and
# ceiling that boxed it in become invisible solid walls (same collision), and a bigger sky box goes
# around the whole stadium.
import sys, json
import numpy as np
from srctools.vmf import VMF, Entity, UVAxis
from srctools.keyvalues import Keyvalues
from srctools.math import Vec

M = {
    'brick_t': 'kaytos/brick_red', 'brick_ct': 'kaytos/brick_blue',
    'paint_t': 'concrete/hr_c/hr_concrete_wall_painted_001_red', 'paint_ct': 'concrete/hr_c/hr_concrete_wall_painted_001_blue',
    'seat_t': 'kaytos/seats_red', 'seat_ct': 'kaytos/seats_blue', 'pan_t': 'kaytos/pan_red', 'pan_ct': 'kaytos/pan_blue',
    'trim': 'kaytos/cornice', 'stone': 'kaytos/stone', 'wood': 'wood/hr_w/hr_wood_beams_a',
    'step': 'concrete/hr_c/hr_concrete_floor_05', 'struct': 'concrete/hr_c/hr_concrete_wall_001',
    'dark': 'concrete/hr_c/hr_concrete_wall_painted_001_darkgrey', 'pole': 'metal/metalroof005a', 'lamp': 'lights/white002',
    'tile_t': 'tile/inferno_tiles_red_01', 'tile_ct': 'tile/inferno_tiles_blue_01', 'barrier': 'metal/hr_metal/hr_security_barrier_color',
    'live': 'kaytos/screen_live', 'inv': 'tools/toolsinvisible', 'sky': 'tools/toolsskybox', 'nodraw': 'tools/toolsnodraw',
}
SCALE = {'brick_t': .5, 'brick_ct': .5}                          # world units per texture pixel (default .25)
FIT = {'trim': (512, 128, False), 'seat_t': (64, 64, False), 'seat_ct': (64, 64, False), 'live': (256, 256, True)}
FITU = {'seat_t': .5, 'seat_ct': .5}                              # one seat = 32 units
RAISE = 256                                                       # screen cube + knife arena: extra height over the map
ARENA_HALF = 384                                                  # knife arena: half size

def bbox(s):
    p = np.array([[*x] for sd in s.sides for x in sd.planes]); return p.min(0), p.max(0)

def main(src, dst, scene_out):
    vmf = VMF.parse(Keyvalues.parse(open(src)))
    spawns = np.array([[*e.get_origin()] for e in vmf.entities if e['classname'].startswith('info_player_')])
    c = spawns.mean(0)
    own = 'cpflag' in src
    # ---- the sky shell around the play area ----
    sky = [s for s in vmf.brushes if any('skybox' in sd.mat.lower() for sd in s.sides)]
    boxes = [bbox(s) for s in sky]
    touch = lambda i, j: np.all(boxes[i][0] <= boxes[j][1] + 2) and np.all(boxes[j][0] <= boxes[i][1] + 2)
    start = [i for i, (a, b) in enumerate(boxes) if a[0] <= c[0] <= b[0] and a[1] <= c[1] <= b[1] and a[2] > c[2]]
    seen = set(start); st = list(start)
    while st:
        i = st.pop()
        for j in range(len(boxes)):
            if j not in seen and touch(i, j): seen.add(j); st.append(j)
    smn = np.min([boxes[i][0] for i in seen], 0); smx = np.max([boxes[i][1] for i in seen], 0)
    world = [bbox(s) for s in vmf.brushes if s not in sky]
    tight = (smx[0] - smn[0]) < 6000 and (smx[1] - smn[1]) < 6000
    if tight:
        play_mn, play_mx = smn.copy(), smx.copy()
        # sky walls/ceiling -> invisible solid (same collision, but you can see through them)
        for i in seen:
            for sd in sky[i].sides: sd.mat = M['inv']
        ceil = smx[2]
    else:
        # the play area sits in a big open sky: take the geometry around the spawns
        lo, hi = spawns.min(0) - 400, spawns.max(0) + 400
        near = [(a, b) for a, b in world if np.all(b[:2] > lo[:2]) and np.all(a[:2] < hi[:2]) and (b - a).max() < 4000]
        play_mn = np.min([a for a, b in near], 0); play_mx = np.max([b for a, b in near], 0)
        ceil = play_mx[2] + 256
    base = spawns[:, 2].min() - 96
    x0, y0, x1, y1 = play_mn[0], play_mn[1], play_mx[0], play_mx[1]
    cx = (x0 + x1) / 2; cy = (y0 + y1) / 2
    inner = [b[2] for a, b in world if np.all(a[:2] >= play_mn[:2] - 1) and np.all(b[:2] <= play_mx[:2] + 1)]
    allb = [bbox(q) for q in vmf.brushes if q not in sky] + [bbox(q) for e in vmf.entities for q in e.solids]
    tops = [q[2] for p, q in allb if np.all(p[:2] >= play_mn[:2] - 1) and np.all(q[:2] <= play_mx[:2] + 1) and p[2] >= play_mn[2] - 600]
    wtop = max(tops) if tops else ceil
    scene = []
    # everything visible is a func_brush: brush entities cast no baked shadow, so the light on the
    # original map stays exactly what it was
    def fb(name, solid):
        return vmf.create_ent('func_brush', targetname=name, Solidity='0' if solid else '1', disableshadows='1', vrad_brush_cast_shadows='0')
    E = {k: fb('kaytos_' + k, False) for k in ('wall', 'stand_s', 'stand_n', 'stand_w', 'stand_e', 'roof', 'cube')}
    E['knife'] = fb('kaytos_knife', True)
    AX = {'north': ((-1, 0, 0), (0, 0, -1)), 'south': ((1, 0, 0), (0, 0, -1)), 'east': ((0, 1, 0), (0, 0, -1)), 'west': ((0, -1, 0), (0, 0, -1)),
          'top': ((1, 0, 0), (0, -1, 0)), 'bottom': ((1, 0, 0), (0, -1, 0))}
    def box(a, b, faces, ent=None):
        """box with a material per face; faces map to a name in M, textures are placed by SCALE / FIT"""
        a, b = [float(v) for v in a], [float(v) for v in b]
        p = vmf.make_prism(Vec(*a), Vec(*b), M['nodraw'])
        rec = {}
        for k in AX:
            key = faces.get(k, faces.get('all', 'nodraw'))
            sd = getattr(p, k); sd.mat = M[key]; sd.lightmap = 64
            u, v = AX[k]; su = sv = SCALE.get(key, 0.25); ou = ov = 0.0
            if key in FIT and k not in ('top', 'bottom'):
                tw, th, full = FIT[key]
                sv = (b[2] - a[2]) / th; ov = b[2] / sv          # full texture height over the face
                if full:                                          # and full width too (the live screen)
                    left = {'north': b[0], 'south': -a[0], 'east': -a[1], 'west': b[1]}[k]
                    wid = (b[0] - a[0]) if k in ('north', 'south') else (b[1] - a[1])
                    su = wid / tw; ou = left / su
                else:
                    su = FITU.get(key, sv)
                    if key in FITU: ou = {'north': b[0], 'south': -a[0], 'east': -a[1], 'west': b[1]}[k] / su      # whole seats
            sd.uaxis = UVAxis(*u, offset=ou, scale=su); sd.vaxis = UVAxis(*v, offset=ov, scale=sv)
            rec[k] = [sd.mat, list(u), ou, su, list(v), ov, sv]
        (ent.solids if ent else vmf.brushes).append(p.solid)
        scene.append({'a': a, 'b': b, 'f': rec})
    # ======== the scoreboard cube: four live screens hanging under the knife arena ========
    def cube(cx, cy, cz0):
        SW, SH, BZ = 1280, 720, 32
        cz1 = cz0 + SH + 2 * BZ; hc = SW / 2 + BZ
        def frame(o, i, z0, z1, mat):                                # square ring: hollow in the middle, so the sky stays open
            for p, q in (((cx - o, cy - o), (cx + o, cy - i)), ((cx - o, cy + i), (cx + o, cy + o)), ((cx - o, cy - i), (cx - i, cy + i)), ((cx + i, cy - i), (cx + o, cy + i))):
                box((*p, z0), (*q, z1), {'all': mat}, E['cube'])
        frame(hc, hc - 40, cz0, cz1, 'dark')
        frame(hc + 8, hc - 48, cz1, cz1 + 24, 'stone'); frame(hc + 8, hc - 48, cz0 - 16, cz0, 'stone')
        for q in (-(ARENA_HALF - 40), ARENA_HALF - 40):              # steel beams across the top carry it
            box((cx - hc, cy + q - 14, cz1 + 24), (cx + hc, cy + q + 14, cz1 + 52), {'all': 'pole'}, E['cube'])
            box((cx + q - 14, cy - hc, cz1 + 24), (cx + q + 14, cy + hc, cz1 + 52), {'all': 'pole'}, E['cube'])
        for nm, a_, b_, face in (('n', (cx - SW / 2, cy + hc, cz0 + BZ), (cx + SW / 2, cy + hc + 2, cz1 - BZ), 'north'),
                                 ('s', (cx - SW / 2, cy - hc - 2, cz0 + BZ), (cx + SW / 2, cy - hc, cz1 - BZ), 'south'),
                                 ('e', (cx + hc, cy - SW / 2, cz0 + BZ), (cx + hc + 2, cy + SW / 2, cz1 - BZ), 'east'),
                                 ('w', (cx - hc - 2, cy - SW / 2, cz0 + BZ), (cx - hc, cy + SW / 2, cz1 - BZ), 'west')):
            # only spectators and dead players are sent the screens; kaytos_screen.smx picks the camera per viewer
            mon = vmf.create_ent('func_monitor', targetname='kaytos_screen_' + nm, target='kaytos_cam_idle', StartDisabled='0',
                                 rendermode='0', disablereceiveshadows='1', disableshadows='1', solidity='1', Solidity='1')
            box(a_, b_, {face: 'live'}, mon)
        return cz1, hc
    if own:
        # cpflag_brickyard has its own stands and its own floating knife island: keep them, lift the
        # island (and the sky) by LIFT and hang the screen cube around the rock under it
        LIFT = 480
        everything = list(vmf.brushes) + [q for e in vmf.entities for q in e.solids if not e['targetname'].startswith('kaytos_')]
        for q in everything:
            lo, hi = bbox(q)
            if lo[2] >= 1100: q.localise(Vec(0, 0, LIFT))
            else:
                for sd in q.sides:
                    for p in sd.planes:
                        if p.z >= 2239: p.z += LIFT
        for e in vmf.entities:
            if e['origin', ''] and not e.solids:
                o = Vec.from_str(e['origin'])
                if o.z >= 1100: o.z += LIFT; e['origin'] = str(o)
        # the island as named entities, so the plugin can hide it from players in a match
        K = E['knife']
        for e in list(vmf.entities):
            if e['classname'] == 'func_detail':
                for q in [q for q in e.solids if bbox(q)[0][2] >= 1100 + LIFT]:
                    e.solids.remove(q); K.solids.append(q)
            elif e['classname'] == 'func_illusionary' and e.solids:
                up = [q for q in e.solids if bbox(q)[0][2] >= 1100 + LIFT]
                if up:
                    n = vmf.create_ent('func_illusionary', targetname='kaytos_island', disableshadows='1')
                    for q in up: e.solids.remove(q); n.solids.append(q)
                    if not e.solids: e.remove()
        cz1 = 1400 + LIFT
        cz1, hc = cube(0.0, 0.0, cz1 - 784.0)
        vmf.create_ent('point_camera', targetname='kaytos_cam_idle', FOV='90', UseScreenAspectRatio='1', spawnflags='0', origin='0 -1080 1010', angles='36 90 0')
        # seal it: the map's own outside walls are detail brushes, which do not close the hull
        for q in vmf.make_hollow(Vec(-2080, -1696, -64), Vec(2080, 1696, 2304 + LIFT), thick=32, mat=M['sky']): vmf.brushes.append(q)
        for n, e in E.items():
            if not e.solids: e.remove()
        with open(dst, 'w') as f: vmf.export(f)
        json.dump({'boxes': scene, 'play': [[-2016, -1632, -40], [2016, 1632, 2240]], 'base': 0, 'ceil': 2240, 'arena': [0, 0, 1500 + LIFT, 288], 'cube': [cz1 - 784, cz1, hc]}, open(scene_out, 'w'))
        print(src, 'own stands kept, cube', cz1 - 784, cz1, 'lift', LIFT); return
    # ======== the stadium: walls straight up from the edge of the map, the stands start on top ========
    if tight:                                                    # inner faces of the old sky walls = the edge of the map
        ix0, iy0, ix1, iy1 = x0 + 32, y0 + 32, x1 - 32, y1 - 32
    else: ix0, iy0, ix1, iy1 = x0, y0, x1, y1
    ix0, iy0, ix1, iy1 = [float(round(v)) for v in (ix0, iy0, ix1, iy1)]
    cx, cy = (ix0 + ix1) / 2, (iy0 + iy1) / 2
    zlow = float(np.floor(min(play_mn[2], base - 64)))
    ztop = float(np.ceil((wtop + 128) / 16) * 16)
    SIDES = ('south', 'north', 'west', 'east')
    FACE_IN = {'south': 'north', 'north': 'south', 'west': 'east', 'east': 'west'}
    def span(side, d): return (ix0 - d, ix1 + d) if side in ('south', 'north') else (iy0 - d, iy1 + d)
    def sb(side, d0, d1, lo, hi, z0, z1):
        """box on one side at distance d0..d1 outside the map edge, lo..hi along the side"""
        if side == 'south': return (lo, iy0 - d1, z0), (hi, iy0 - d0, z1)
        if side == 'north': return (lo, iy1 + d0, z0), (hi, iy1 + d1, z1)
        if side == 'west': return (ix0 - d1, lo, z0), (ix0 - d0, hi, z1)
        return (ix1 + d0, lo, z0), (ix1 + d1, hi, z1)
    def halves(side, d_corner):
        """(lo, hi, team) pieces along a side: red half and blue half"""
        lo, hi = span(side, d_corner)
        if side == 'west': return [(lo, hi, 't')]
        if side == 'east': return [(lo, hi, 'ct')]
        return [(lo, cx, 't'), (cx, hi, 'ct')]
    corner = lambda side, d0, d1: d1 if side in ('south', 'north') else d0      # long sides own the corners
    def ring(d0, d1, z0, z1, faces, ent):
        for sd in SIDES:
            for lo, hi, t in halves(sd, corner(sd, d0, d1)):
                f = {k: (v + '_' + t if v in ('brick', 'paint', 'seat', 'pan') else v) for k, v in faces.items()}
                if 'in' in f: f[FACE_IN[sd]] = f['in']
                box(*sb(sd, d0, d1, lo, hi, z0, z1), f, ent if ent else E['stand_' + sd[0]])
    # the wall: team brick, a painted band and a stone cornice, flush with the edge of the map
    ring(0, 24, zlow, ztop - 112, {'in': 'brick'}, E['wall'])
    ring(0, 24, ztop - 112, ztop - 96, {'in': 'paint'}, E['wall'])
    ring(0, 24, ztop - 96, ztop, {'in': 'trim', 'top': 'stone'}, E['wall'])
    if not tight:                                                # virtual had no walls at its edge: keep players in
        for sd in SIDES:
            lo, hi = span(sd, corner(sd, 0, 32)); box(*sb(sd, 0, 32, lo, hi, zlow, ceil + 512), {'all': 'inv'})
    # seats: 8 rows straight from the top of the wall
    ROWS, D, R, SEAT = 8, 52, 30, 32
    d_seat = 40
    ring(24, d_seat, ztop - 8, ztop, {'top': 'stone'}, None)
    for k in range(ROWS):
        r0, r1, zt = d_seat + D * k, d_seat + D * (k + 1), ztop + R * (k + 1)
        ring(r0, r1, zt - R - 4, zt, {'in': 'step', 'top': 'step'}, None)
        for sd in SIDES:
            for lo, hi, t in halves(sd, r0):
                n = max(1, int(round((hi - lo) / 672))); w = (hi - lo) / n
                for i in range(n):                               # blocks of seats with stairs between them
                    m = (lo + hi) / 2 if n == 1 else lo + w * (i + .5)
                    half = np.floor((w / 2 - 28) / SEAT) * SEAT
                    if half < SEAT: continue
                    box(*sb(sd, r0 + 30, r0 + 32, m - half, m + half, zt + 4, zt + 34), {FACE_IN[sd]: 'seat_' + t}, E['stand_' + sd[0]])
                    box(*sb(sd, r0 + 14, r0 + 30, m - half, m + half, zt + 10, zt + 14), {FACE_IN[sd]: 'pan_' + t, 'top': 'pan_' + t}, E['stand_' + sd[0]])
    # back wall, timber roof on posts, warm lamps under it, battlements and towers on top
    d_back = d_seat + D * ROWS
    z_seat = ztop + R * ROWS
    rz = z_seat + 200
    ring(d_back, d_back + 24, ztop - 8, rz, {'in': 'brick', 'all': 'brick'}, E['roof'])
    d_front = d_seat + D * 4
    ring(d_front, d_back + 40, rz, rz + 20, {'all': 'wood'}, E['roof'])
    ring(d_front - 6, d_front, rz - 14, rz + 30, {'all': 'paint'}, E['roof'])
    ring(d_back, d_back + 24, rz + 20, rz + 84, {'all': 'brick', 'top': 'stone'}, E['roof'])
    for sd in SIDES:
        lo, hi = span(sd, d_front - 24 if sd in ('south', 'north') else d_front - 60)
        n = max(2, int(round((hi - lo) / 560)))
        for i in range(n + 1):
            p = lo + (hi - lo) * i / n
            zf = ztop + R * 4
            box(*sb(sd, d_front + 4, d_front + 24, p - 10, p + 10, zf, rz), {'all': 'wood'}, E['roof'])            # post
            box(*sb(sd, d_front, d_back, p - 8, p + 8, rz - 20, rz), {'all': 'wood'}, E['roof'])                      # beam
        for i in range(n):
            p = lo + (hi - lo) * (i + .5) / n; dl = (d_front + d_back) / 2
            box(*sb(sd, dl - 12, dl + 12, p - 48, p + 48, rz - 8, rz), {'all': 'lamp'}, E['roof'])
            A, B_ = sb(sd, dl, dl, p, p, rz - 40, rz - 40)
            vmf.create_ent('light', origin=f'{A[0]:.0f} {A[1]:.0f} {A[2]:.0f}', _light='255 190 110 420', _fifty_percent_distance='180', _zero_percent_distance='420')
        # merlons along the battlement
        lo, hi = span(sd, d_back + (24 if sd in ('south', 'north') else -40))
        nm = int((hi - lo) // 144); st = (hi - lo) / nm
        for i in range(nm):
            p = lo + st * (i + .5); t = 't' if (sd == 'west' or (sd in ('south', 'north') and p < cx)) else 'ct'
            box(*sb(sd, d_back, d_back + 24, p - 36, p + 36, rz + 84, rz + 116), {'all': 'stone'}, E['roof'])
    tz = rz + 230
    def tower(px, py, t):
        w = 88
        box((px - w, py - w, rz + 20), (px + w, py + w, tz), {'all': 'brick_' + t}, E['roof'])
        box((px - w - 12, py - w - 12, tz), (px + w + 12, py + w + 12, tz + 24), {'all': 'stone'}, E['roof'])
        for sx in (-1, 1):
            for sy in (-1, 1):
                qx, qy = px + sx * (w - 20), py + sy * (w - 20)
                box((qx - 32, qy - 32, tz + 24), (qx + 32, qy + 32, tz + 64), {'all': 'stone'}, E['roof'])
    dt = d_back - 20
    for px, t in ((ix0 - dt, 't'), (ix1 + dt, 'ct')):
        for py in (iy0 - dt, cy, iy1 + dt): tower(px, py, t)
    for py in (iy0 - dt, iy1 + dt):
        tower(ix0 + (ix1 - ix0) * .3, py, 't'); tower(ix0 + (ix1 - ix0) * .7, py, 'ct')
    stand_out = d_back + 100; tower_top = tz + 64; stand_top = z_seat; U_ROWS = ROWS
    cz0 = float(np.ceil(ceil / 16) * 16) + 64 + (RAISE if ceil < 1000 else 0)      # sunset is already that high
    cz1, hc = cube(cx, cy, cz0)
    vmf.create_ent('point_camera', targetname='kaytos_cam_idle', FOV='90', UseScreenAspectRatio='1', spawnflags='0',
                   origin=f'{cx:.0f} {iy0 - 20:.0f} {min(ztop + 200, cz0 - 60):.0f}', angles='28 90 0')
    # ---- the knife arena, on top of the cube ----
    az = cz1 + 24 + 72 + 64
    h = ARENA_HALF; K = E['knife']
    for sx in (-1, 1):
        for sy in (-1, 1):                                       # the four beams the cube hangs from
            px, py = cx + sx * (h - 40), cy + sy * (h - 40)
            box((px - 14, py - 14, cz1 + 52), (px + 14, py + 14, az - 64), {'all': 'pole'}, E['cube'])
    box((cx - h, cy - h, az - 16), (cx, cy + h, az), {'top': 'tile_t', 'all': 'struct'}, K)
    box((cx, cy - h, az - 16), (cx + h, cy + h, az), {'top': 'tile_ct', 'all': 'struct'}, K)
    for (p, q) in [((cx - h - 16, cy - h - 16, az - 16), (cx + h + 16, cy - h, az + 48)), ((cx - h - 16, cy + h, az - 16), (cx + h + 16, cy + h + 16, az + 48)),
                   ((cx - h - 16, cy - h, az - 16), (cx - h, cy + h, az + 48)), ((cx + h, cy - h, az - 16), (cx + h + 16, cy + h, az + 48))]:
        box(p, q, {'all': 'barrier'}, K)
        box((p[0], p[1], az + 48), (q[0], q[1], az + 256), {'all': 'inv'})
    box((cx - h - 16, cy - h - 16, az - 64), (cx + h + 16, cy + h + 16, az - 16), {'all': 'dark'}, K)
    vmf.create_ent('info_target', targetname='kaytos_knife_arena', origin=f'{cx} {cy} {az}', half=str(h))
    for lx, col in ((cx - h / 2, '255 80 70 500'), (cx + h / 2, '80 140 255 500'), (cx, '255 245 230 350')):
        vmf.create_ent('light', origin=f'{lx} {cy} {az + 200}', _light=col, _fifty_percent_distance='300', _zero_percent_distance='620')
    # ---- the new sky box around everything ----
    m = 256
    S0 = np.array([ix0 - stand_out - m, iy0 - stand_out - m, zlow - 64])
    S1 = np.array([ix1 + stand_out + m, iy1 + stand_out + m, max(tower_top + 96, az + 256) + 256])
    inside_play = lambda a, b: np.all(a >= np.minimum(play_mn, [x0, y0, base - 400]) - [1, 1, 40]) and np.all(b <= np.maximum(play_mx, [x1, y1, ceil + 100]) + 1)
    clash_of = lambda S0, S1: [(a, b) for a, b in world if np.all(a < S1 + 64) and np.all(b > S0 - 64) and not inside_play(a, b)]
    clash = clash_of(S0, S1)
    if clash and max(b[2] for a, b in clash) < base - 96:
        # another part of the map lies under the stadium: float the sky box's floor above it
        S0[2] = max(b[2] for a, b in clash) + 8 + 64
        clash = clash_of(S0, S1)
    assert S0[2] <= zlow, 'sky floor cuts the map'
    for s in vmf.make_hollow(Vec(*S0), Vec(*S1), thick=64, mat=M['sky']): vmf.brushes.append(s)
    with open(dst, 'w') as f: vmf.export(f)
    json.dump({'boxes': scene, 'play': [play_mn.tolist(), play_mx.tolist()], 'base': base, 'ceil': ceil, 'arena': [cx, cy, az, h], 'cube': [cz0, cz1, hc], 'ztop': ztop, 'edge': [ix0, iy0, ix1, iy1],
               'sky': [S0.tolist(), S1.tolist()]}, open(scene_out, 'w'))
    print(src, 'tight shell' if tight else 'open sky', 'play', play_mn.round(), play_mx.round(), 'base', base, 'ceil', ceil, 'wall', zlow, ztop,
          'urows', U_ROWS, 'depth', stand_out, 'stand top', stand_top, 'arena z', az, 'sky', S0.round(), S1.round(), 'clashes', len(clash))
    for a, b in clash[:5]: print('   clash', a.round(), b.round())

if __name__ == '__main__':
    main(*sys.argv[1:4])
