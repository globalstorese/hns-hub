# KAYTOS arena editions: takes a decompiled map (VMF) and builds our own stadium around its play
# area plus a knife arena floating above it. The play area itself is not touched: the sky walls and
# ceiling that boxed it in become invisible solid walls (same collision), and a bigger sky box goes
# around the whole stadium.
import sys, json
import numpy as np
from srctools.vmf import VMF, Entity
from srctools.keyvalues import Keyvalues
from srctools.math import Vec

M = {
    'tread':   'concrete/hr_c/hr_concrete_floor_05',
    'live':    'kaytos/screen_live',
    'seat_t':  'concrete/hr_c/hr_concrete_wall_painted_001_red',
    'seat_ct': 'concrete/hr_c/hr_concrete_wall_painted_001_blue',
    'podium':  'concrete/hr_c/hr_concrete_wall_painted_001_darkgrey',
    'rail':    'metal/hr_metal/hr_security_barrier_color',
    'roof':    'metal/metalroof005a',
    'fascia':  'concrete/hr_c/hr_concrete_wall_painted_001_darkgrey',
    'riser_t': 'concrete/hr_c/hr_concrete_wall_painted_001_red',
    'riser_ct': 'concrete/hr_c/hr_concrete_wall_painted_001_blue',
    'struct':  'concrete/hr_c/hr_concrete_wall_001',
    'walk':    'concrete/concretefloor001a',
    'ad':      'ads/ad01',
    'screen':  'de_vertigo/tv_news01',
    'pole':    'metal/metalroof005a',
    'lamp':    'lights/white002',
    'tile_t':  'tile/inferno_tiles_red_01',
    'tile_ct': 'tile/inferno_tiles_blue_01',
    'barrier': 'metal/hr_metal/hr_security_barrier_color',
    'inv':     'tools/toolsinvisible',
    'sky':     'tools/toolsskybox',
    'nodraw':  'tools/toolsnodraw',
}
GAP_STADIUM = 448                        # concourse between the play area and the stands
AISLE = 640                              # stairs up through the stands this often          # rows of stands, depth of each row, walkway before them
ARENA_HALF, ARENA_UP = 384, 320          # knife arena: half size, height above the old ceiling

def bbox(s):
    p = np.array([[*x] for sd in s.sides for x in sd.planes]); return p.min(0), p.max(0)

def main(src, dst, scene_out):
    vmf = VMF.parse(Keyvalues.parse(open(src)))
    spawns = np.array([[*e.get_origin()] for e in vmf.entities if e['classname'].startswith('info_player_')])
    c = spawns.mean(0)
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
    wtop = max(inner) if inner else ceil
    top_total = max(600, (wtop - base) + 520)            # the top row towers well over the buildings
    rise = 0
    scene = []
    detail = vmf.create_ent('func_detail')
    def box(a, b, faces, solid_list=None, ent=None):
        ent = ent or detail
        p = vmf.make_prism(Vec(*a), Vec(*b), M['nodraw'])
        for k in ('top', 'bottom', 'north', 'south', 'east', 'west'):
            getattr(p, k).mat = M.get(faces.get(k, faces.get('all', 'nodraw')), faces.get(k, faces.get('all')))
        (ent.solids if ent else vmf.brushes).append(p.solid)
        scene.append({'a': list(map(float, a)), 'b': list(map(float, b)),
                      'f': {k: getattr(p, k).mat for k in ('top', 'bottom', 'north', 'south', 'east', 'west')}})
    # ======== the stadium (our own build, all outside the play area) ========
    G = GAP_STADIUM
    zf = min(base - 32, max(play_mn[2] - 16, base - 300))         # stands are solid down to below the lowest part of the map
    U_ROWS = 12
    if not tight:
        # the play area sits inside a bigger sky box shared with other parts of the map: fit inside it
        avail = min(x0 - smn[0], smx[0] - x1, y0 - smn[1], smx[1] - y1) - 96
        G = 256
        U_ROWS = int(max(4, min(12, (avail - (G + 32 + 800 + 168 + 48)) // 72)))
    SIDES = ('south', 'north', 'west', 'east')
    FACE_IN = {'south': 'north', 'north': 'south', 'west': 'east', 'east': 'west'}
    def side_box(side, d0, d1, lo=None, hi=None):
        """rectangle of one side of a ring at distance d0..d1 from the play edge; long sides own the corners"""
        if side == 'south': r = ((x0 - d1, y0 - d1), (x1 + d1, y0 - d0))
        elif side == 'north': r = ((x0 - d1, y1 + d0), (x1 + d1, y1 + d1))
        elif side == 'west': r = ((x0 - d1, y0 - d0), (x0 - d0, y1 + d0))
        else: r = ((x1 + d0, y0 - d0), (x1 + d1, y1 + d0))
        (a0, a1), (b0, b1) = r
        if lo is not None:
            if side in ('south', 'north'): a0, b0 = lo, hi
            else: a1, b1 = lo, hi
        return (a0, a1), (b0, b1)
    def ring(d0, d1, z0, z1, faces):
        for sd in SIDES:
            (a0, a1), (b0, b1) = side_box(sd, d0, d1)
            f = dict(faces); f[FACE_IN[sd]] = faces.get('in', faces.get('all'))
            box((a0, a1, z0), (b0, b1, z1), f)
    def team(xm, sd):
        if sd == 'west': return 'seat_t'
        if sd == 'east': return 'seat_ct'
        return 'seat_t' if xm < cx else 'seat_ct'
    def seat_rows(d0, depth, z_top_of, rows, z_floor):
        """stepped rows of seats: concrete steps with a row of coloured seat backs on each, aisles of stairs"""
        for k in range(rows):
            r0, r1 = d0 + depth * k, d0 + depth * (k + 1)
            zt = z_top_of(k)
            for sd in SIDES:
                (a0, a1), (b0, b1) = side_box(sd, r0, r1)
                along = 0 if sd in ('south', 'north') else 1
                lo, hi = (a0, b0) if along == 0 else (a1, b1)
                # cut at the middle of the long sides (team colours) and at every aisle
                cuts = [lo]
                p = (np.floor(lo / AISLE) + 1) * AISLE
                marks = sorted(set([x for x in np.arange(p, hi - 60, AISLE)] + ([cx] if along == 0 else [])))
                for m in marks:
                    if m - 32 > cuts[-1] + 40 and m + 32 < hi - 40: cuts += [m - 32, m + 32]
                cuts.append(hi)
                for i in range(len(cuts) - 1):
                    s0, s1 = cuts[i], cuts[i + 1]
                    if s1 - s0 < 1: continue
                    (qa0, qa1), (qb0, qb1) = side_box(sd, r0, r1, s0, s1)
                    aisle = (i % 2 == 1)
                    box((qa0, qa1, z_floor), (qb0, qb1, zt), {'top': 'tread', 'all': 'struct'})
                    if aisle: continue
                    # seat backs: a low coloured block set back from the front edge of the step
                    xm = (qa0 + qb0) / 2
                    col = team(xm, sd)
                    if sd == 'south': ra, rb = (qa0 + 4, qb1 - 30, zt), (qb0 - 4, qb1 - 18, zt + 28)
                    elif sd == 'north': ra, rb = (qa0 + 4, qa1 + 18, zt), (qb0 - 4, qa1 + 30, zt + 28)
                    elif sd == 'west': ra, rb = (qb0 - 30, qa1 + 4, zt), (qb0 - 18, qb1 - 4, zt + 28)
                    else: ra, rb = (qa0 + 18, qa1 + 4, zt), (qa0 + 30, qb1 - 4, zt + 28)
                    box(ra, rb, {'all': col})
                    # seat pans in front of the backs
                    if sd == 'south': ra, rb = (qa0 + 4, qb1 - 18, zt), (qb0 - 4, qb1 - 4, zt + 12)
                    elif sd == 'north': ra, rb = (qa0 + 4, qa1 + 4, zt), (qb0 - 4, qa1 + 18, zt + 12)
                    elif sd == 'west': ra, rb = (qb0 - 18, qa1 + 4, zt), (qb0 - 4, qb1 - 4, zt + 12)
                    else: ra, rb = (qa0 + 4, qa1 + 4, zt), (qa0 + 18, qb1 - 4, zt + 12)
                    box(ra, rb, {'all': col})
    # concourse floor all round, then LED ad boards, a podium wall, the lower tier, a mid concourse,
    # the upper tier, the back wall and a roof all the way round
    ring(0, G, zf, base, {'top': 'walk', 'all': 'struct'})
    ring(G - 120, G - 112, base, base + 48, {'in': 'ad', 'all': 'struct'})
    POD = 160
    ring(G, G + 32, zf, base + POD, {'in': 'podium', 'top': 'tread', 'all': 'struct'})
    L_ROWS, L_D, L_R = 10, 80, 40
    zl = lambda k: base + POD + L_R * (k + 1)
    seat_rows(G + 32, L_D, zl, L_ROWS, zf)
    mid0 = G + 32 + L_D * L_ROWS
    zmid = zl(L_ROWS - 1) + 24
    ring(mid0, mid0 + 160, zf, zmid, {'top': 'walk', 'all': 'struct'})
    ring(mid0 + 4, mid0 + 12, zmid, zmid + 40, {'all': 'rail'})
    U_D, U_R = 72, 56
    up0 = mid0 + 160
    zu = lambda k: zmid + 96 + U_R * (k + 1)
    ring(up0, up0 + 8, zf, zmid + 96, {'in': 'podium', 'all': 'struct'})
    seat_rows(up0 + 8, U_D, zu, U_ROWS, zf)
    back0 = up0 + 8 + U_D * U_ROWS
    stand_top = zu(U_ROWS - 1)
    ring(back0, back0 + 48, zf, stand_top + 224, {'in': 'struct', 'all': 'struct'})
    # roof: covers the upper tier, with light strips underneath and a fascia at the front
    rz = stand_top + 300
    r_in = up0 + 8 + U_D * 3
    ring(r_in, back0 + 48, rz, rz + 24, {'all': 'roof'})
    ring(r_in, r_in + 16, rz - 64, rz, {'in': 'fascia', 'all': 'roof'})
    for sd in SIDES:
        (a0, a1), (b0, b1) = side_box(sd, r_in + 64, r_in + 80)
        along = 0 if sd in ('south', 'north') else 1
        lo, hi = (a0, b0) if along == 0 else (a1, b1)
        for p in np.arange(lo + 96, hi - 96, 384):
            (qa0, qa1), (qb0, qb1) = side_box(sd, r_in + 64, r_in + 80, p, p + 192)
            box((qa0, qa1, rz - 12), (qb0, qb1, rz), {'all': 'lamp'})
        # columns along the back wall holding the roof
        (a0, a1), (b0, b1) = side_box(sd, back0 - 24, back0)
        lo, hi = (a0, b0) if along == 0 else (a1, b1)
        for p in np.arange(lo + 64, hi - 32, 768):
            (qa0, qa1), (qb0, qb1) = side_box(sd, back0 - 24, back0, p, p + 24)
            box((qa0, qa1, stand_top), (qb0, qb1, rz), {'all': 'roof'})
    # big screens hanging under the roof front on the long sides
    for sgn in (-1, 1):
        yf = (y0 - r_in) if sgn < 0 else (y1 + r_in)
        ya, yb = (yf - 8, yf + 8)
        front = 'north' if sgn < 0 else 'south'
        box((cx - 448, ya, rz - 64 - 300), (cx + 448, yb, rz - 64), {front: 'podium', 'all': 'roof'})
        # the live screen itself (func_monitor): only spectators and dead players are sent it,
        # kaytos_screen.smx picks the camera per viewer
        mon = vmf.create_ent('func_monitor', targetname='kaytos_screen_%s' % ('s' if sgn < 0 else 'n'),
                             target='kaytos_cam_idle', StartDisabled='0', rendermode='0', disablereceiveshadows='1',
                             disableshadows='1', solidity='1')
        fy0, fy1 = (yb, yb + 2) if sgn < 0 else (ya - 2, ya)
        box((cx - 432, fy0, rz - 64 - 284), (cx + 432, fy1, rz - 64 - 16), {front: 'live', 'all': 'nodraw'}, ent=mon)
    vmf.create_ent('point_camera', targetname='kaytos_cam_idle', FOV='75', UseScreenAspectRatio='0', spawnflags='1',
                   origin=f'{cx:.0f} {y0 - G * 0.6:.0f} {ceil + 380:.0f}', angles='38 90 0')
    # floodlights from the roof front, aimed at the pitch
    for sd in SIDES:
        (a0, a1), (b0, b1) = side_box(sd, r_in, r_in + 16)
        along = 0 if sd in ('south', 'north') else 1
        lo, hi = (a0, b0) if along == 0 else (a1, b1)
        for p in np.linspace(lo + 300, hi - 300, 3):
            lx, ly = (p, (a1 + b1) / 2) if along == 0 else ((a0 + b0) / 2, p)
            yaw = np.degrees(np.arctan2(cy - ly, cx - lx))
            vmf.create_ent('light_spot', origin=f'{lx:.0f} {ly:.0f} {rz - 80}', angles=f'-40 {yaw:.0f} 0', pitch='-40',
                           _light='255 244 228 900', _inner_cone='35', _cone='55', _exponent='1',
                           _fifty_percent_distance='2400', _zero_percent_distance='5200')
    stand_out = back0 + 48
    tower_top = rz + 24
    # ---- the knife arena, floating above the middle of the play area ----
    az = ceil + ARENA_UP
    h = ARENA_HALF
    box((cx - h, cy - h, az - 16), (cx, cy + h, az), {'top': 'tile_t', 'all': 'struct'})
    box((cx, cy - h, az - 16), (cx + h, cy + h, az), {'top': 'tile_ct', 'all': 'struct'})
    for (a, b) in [((cx - h - 16, cy - h - 16, az - 16), (cx + h + 16, cy - h, az + 48)), ((cx - h - 16, cy + h, az - 16), (cx + h + 16, cy + h + 16, az + 48)),
                   ((cx - h - 16, cy - h, az - 16), (cx - h, cy + h, az + 48)), ((cx + h, cy - h, az - 16), (cx + h + 16, cy + h, az + 48))]:
        box(a, b, {'all': 'barrier'})
        box((a[0], a[1], az + 48), (b[0], b[1], az + 256), {'all': 'inv'})
    # underside so it reads as a solid platform from below
    box((cx - h - 16, cy - h - 16, az - 64), (cx + h + 16, cy + h + 16, az - 16), {'all': 'struct'})
    vmf.create_ent('info_target', targetname='kaytos_knife_arena', origin=f'{cx} {cy} {az}', half=str(h))
    for lx, col in ((cx - h / 2, '255 80 70 500'), (cx + h / 2, '80 140 255 500'), (cx, '255 245 230 350')):
        vmf.create_ent('light', origin=f'{lx} {cy} {az + 200}', _light=col, _fifty_percent_distance='500', _zero_percent_distance='900')
    # ---- the new sky box around everything ----
    m = 256
    S0 = np.array([x0 - stand_out - m, y0 - stand_out - m, min(base - 320, zf - 128)])
    S1 = np.array([x1 + stand_out + m, y1 + stand_out + m, max(tower_top + 96, az + 256) + 512])
    inside_play = lambda a, b: np.all(a >= np.minimum(play_mn, [x0, y0, base - 400]) - 1) and np.all(b <= np.maximum(play_mx, [x1, y1, ceil + 100]) + 1)
    clash_of = lambda S0, S1: [(a, b) for a, b in world if np.all(a < S1 + 64) and np.all(b > S0 - 64) and not inside_play(a, b)]
    clash = clash_of(S0, S1)
    if clash and max(b[2] for a, b in clash) < base - 96:
        # another part of the map lies under the stadium: float the sky box's floor above it
        S0[2] = max(b[2] for a, b in clash) + 8 + 64
        clash = clash_of(S0, S1)
    if tight:
        for s in vmf.make_hollow(Vec(*S0), Vec(*S1), thick=64, mat=M['sky']): vmf.brushes.append(s)
    with open(dst, 'w') as f: vmf.export(f)
    json.dump({'boxes': scene, 'play': [play_mn.tolist(), play_mx.tolist()], 'base': base, 'ceil': ceil, 'arena': [cx, cy, az, h],
               'sky': [S0.tolist(), S1.tolist()]}, open(scene_out, 'w'))
    print(src, 'tight shell' if tight else 'open sky', 'play', play_mn.round(), play_mx.round(), 'base', base, 'ceil', ceil,
          'urows', U_ROWS, 'depth', stand_out, 'stand top', stand_top, 'arena z', az, 'sky', S0.round(), S1.round(), 'clashes', len(clash))
    for a, b in clash[:5]: print('   clash', a.round(), b.round())

if __name__ == '__main__':
    main(*sys.argv[1:4])
