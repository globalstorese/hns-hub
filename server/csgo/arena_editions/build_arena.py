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
TIERS, DEPTH, GAP = 16, 72, 160
AISLE = 512                              # stairs up through the stands this often          # rows of stands, depth of each row, walkway before them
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
    rise = max(40, round(top_total / TIERS / 8) * 8)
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
    # ---- walkway ring around the play area ----
    W = GAP
    for (a, b) in [((x0 - W, y0 - W, base - 32), (x1 + W, y0, base)), ((x0 - W, y1, base - 32), (x1 + W, y1 + W, base)),
                   ((x0 - W, y0, base - 32), (x0, y1, base)), ((x1, y0, base - 32), (x1 + W, y1, base))]:
        box(a, b, {'top': 'walk', 'all': 'struct'})
    # ---- the stands: TIERS rings, each one row further out and higher; T half red, CT half blue ----
    for k in range(TIERS):
        d0, d1 = GAP + DEPTH * k, GAP + DEPTH * (k + 1)
        zt = base + rise * (k + 1)
        rings = [((x0 - d1, y0 - d1), (x1 + d1, y0 - d0), 'south'), ((x0 - d1, y1 + d0), (x1 + d1, y1 + d1), 'north'),
                 ((x0 - d1, y0 - d0), (x0 - d0, y1 + d0), 'west'), ((x1 + d0, y0 - d0), (x1 + d1, y1 + d0), 'east')]
        for (a, b, side) in rings:
            # split the long sides at the middle so each half gets its team colour
            parts = [(a, b)]
            if side in ('south', 'north'):
                parts = [(a, (cx, b[1])), ((cx, a[1]), b)]
            for (pa, pb) in parts:
                team = 'riser_t' if (pa[0] + pb[0]) / 2 < cx else 'riser_ct'
                face_in = {'south': 'north', 'north': 'south', 'west': 'east', 'east': 'west'}[side]
                # aisles: concrete stairs every AISLE units along the side, coloured seat blocks between
                along = 0 if side in ('south', 'north') else 1
                lo, hi = pa[along], pb[along]
                cuts = [lo]
                p = (np.floor(lo / AISLE) + 1) * AISLE
                while p < hi - 48:
                    if p - 32 > cuts[-1] + 48: cuts += [p - 32, p + 32]
                    p += AISLE
                cuts.append(hi)
                for i in range(len(cuts) - 1):
                    s0, s1 = cuts[i], cuts[i + 1]
                    if s1 - s0 < 1: continue
                    qa, qb = list(pa), list(pb); qa[along], qb[along] = s0, s1
                    aisle = (i % 2 == 1)
                    box((qa[0], qa[1], base - 32), (qb[0], qb[1], zt), {'top': 'tread', 'all': 'struct'})
                    if not aisle:
                        # a row of seat backs standing on the step, set back from its front edge
                        din = {'south': (0, 1), 'north': (0, -1), 'west': (1, 0), 'east': (-1, 0)}[side]   # toward the pitch
                        ra, rb = list(qa), list(qb)
                        ax2 = 1 - along
                        front = qb[ax2] if din[ax2] > 0 else qa[ax2]
                        sgn = -1 if din[ax2] > 0 else 1
                        e0, e1 = sorted((front + sgn * 18, front + sgn * 30))
                        ra[ax2], rb[ax2] = e0, e1
                        box((ra[0] + (2 if along == 0 else 0), ra[1] + (2 if along == 1 else 0), zt),
                            (rb[0] - (2 if along == 0 else 0), rb[1] - (2 if along == 1 else 0), zt + 30), {'all': team})
    stand_out = GAP + DEPTH * TIERS
    stand_top = base + rise * TIERS
    # ---- roofs over the top rows of the north and south stands, on pillars ----
    r0 = GAP + DEPTH * (TIERS - 6)
    rz = stand_top + 288
    for sgn in (-1, 1):
        ya, yb = ((y0 - stand_out - 32, y0 - r0) if sgn < 0 else (y1 + r0, y1 + stand_out + 32))
        box((x0 - stand_out, ya, rz), (x1 + stand_out, yb, rz + 24), {'all': 'pole'})
        yp = y0 - stand_out + 24 if sgn < 0 else y1 + stand_out - 24
        for xp in np.arange(x0 - stand_out + 64, x1 + stand_out - 32, 768):
            box((xp - 12, yp - 12, stand_top), (xp + 12, yp + 12, rz), {'all': 'pole'})
    # ---- advertising boards along the front of the stands ----
    ab = 6
    for (a, b, f) in [((x0 - GAP, y0 - GAP, base), (x1 + GAP, y0 - GAP + ab, base + 56), 'north'),
                      ((x0 - GAP, y1 + GAP - ab, base), (x1 + GAP, y1 + GAP, base + 56), 'south'),
                      ((x0 - GAP, y0 - GAP + ab, base), (x0 - GAP + ab, y1 + GAP - ab, base + 56), 'east'),
                      ((x1 + GAP - ab, y0 - GAP + ab, base), (x1 + GAP, y1 + GAP - ab, base + 56), 'west')]:
        box(a, b, {f: 'ad', 'all': 'struct'})
    # ---- big screens above the middle of the north and south stands ----
    for sy, f in ((y0 - stand_out, 'north'), (y1 + stand_out, 'south')):
        ya, yb = (sy - 16, sy) if f == 'north' else (sy, sy + 16)
        box((cx - 320, ya, stand_top), (cx + 320, yb, stand_top + 320), {f: 'screen', 'all': 'struct'})
    # ---- floodlight towers on the four corners ----
    tower_top = stand_top + 480
    for sx in (-1, 1):
        for sy in (-1, 1):
            tx = (x1 if sx > 0 else x0) + sx * (stand_out - 48); ty = (y1 if sy > 0 else y0) + sy * (stand_out - 48)
            box((tx - 32, ty - 32, base - 32), (tx + 32, ty + 32, tower_top), {'all': 'pole'})
            box((tx - 120, ty - 120, tower_top), (tx + 120, ty + 120, tower_top + 96), {'all': 'lamp'})
            vmf.create_ent('light_spot', origin=f'{tx - sx * 160} {ty - sy * 160} {tower_top - 16}',
                           angles=f'-35 {np.degrees(np.arctan2(cy - ty, cx - tx)):.0f} 0', pitch='-35',
                           _light='255 245 225 1200', _inner_cone='40', _cone='60', _exponent='1',
                           _distance='0', _fifty_percent_distance='2600', _zero_percent_distance='6000')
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
    S0 = np.array([x0 - stand_out - m, y0 - stand_out - m, base - 320])
    S1 = np.array([x1 + stand_out + m, y1 + stand_out + m, max(tower_top + 96, az + 256) + 512])
    inside_play = lambda a, b: np.all(a >= np.minimum(play_mn, [x0, y0, base - 400]) - 1) and np.all(b <= np.maximum(play_mx, [x1, y1, ceil + 100]) + 1)
    clash_of = lambda S0, S1: [(a, b) for a, b in world if np.all(a < S1 + 64) and np.all(b > S0 - 64) and not inside_play(a, b)]
    clash = clash_of(S0, S1)
    if clash and max(b[2] for a, b in clash) < base - 96:
        # another part of the map lies under the stadium: float the sky box's floor above it
        S0[2] = max(b[2] for a, b in clash) + 8 + 64
        clash = clash_of(S0, S1)
    for s in vmf.make_hollow(Vec(*S0), Vec(*S1), thick=64, mat=M['sky']): vmf.brushes.append(s)
    with open(dst, 'w') as f: vmf.export(f)
    json.dump({'boxes': scene, 'play': [play_mn.tolist(), play_mx.tolist()], 'base': base, 'ceil': ceil, 'arena': [cx, cy, az, h],
               'sky': [S0.tolist(), S1.tolist()]}, open(scene_out, 'w'))
    print(src, 'tight shell' if tight else 'open sky', 'play', play_mn.round(), play_mx.round(), 'base', base, 'ceil', ceil,
          'rise', rise, 'stand top', stand_top, 'arena z', az, 'sky', S0.round(), S1.round(), 'clashes', len(clash))
    for a, b in clash[:5]: print('   clash', a.round(), b.round())

if __name__ == '__main__':
    main(*sys.argv[1:4])
