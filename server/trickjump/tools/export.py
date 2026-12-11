import sys, math, colorsys, random
from collections import Counter
from bspread import load
from gen import main

HINTS = [
    ('asphalt', 'street'), ('roof', 'roof'), ('ceiling', 'roof'), ('hedge', 'hedge'),
    ('crate', 'crate'), ('dumpster', 'dumpster'), ('brick', 'ledge'), ('metal', 'rail'),
    ('lattice', 'lattice'), ('wood', 'wood'), ('cinder', 'block'),
]

def hint(tex, kind):
    if kind == 'surf':
        return 'surf'
    t = tex.lower()
    for k, v in HINTS:
        if k in t:
            return v
    return 'spot'

def run(bsp, mapname, out_txt, out_png):
    B, polys, regions = main(bsp, mapname)
    regions = [r for r in regions if r['area'] >= 64]
    # ground = biggest floor region
    regions.sort(key=lambda r: -r['area'])
    regions[0]['name'] = 'ground'
    rest = regions[1:]
    # number by height then position so names are stable / readable
    rest.sort(key=lambda r: (hint(r['tex'], r['kind']), r['bb'][5], r['bb'][0], r['bb'][1]))
    counters = Counter()
    for r in rest:
        h = hint(r['tex'], r['kind'])
        counters[h] += 1
        r['name'] = '%s%d' % (h, counters[h])

    ladders = []
    for e in B['ents']:
        if e.get('classname') == 'func_ladder' and e.get('model', '').startswith('*'):
            m = B['models'][int(e['model'][1:])]
            ladders.append(dict(mins=m[0:3], maxs=m[3:6]))
    ladders.sort(key=lambda l: (l['mins'][0], l['mins'][1], l['mins'][2]))
    for i, l in enumerate(ladders):
        l['name'] = 'ladder%d' % (i + 1)

    # ---- trigger file
    lines = ['; TrickJump triggers for %s' % mapname,
             '; generated from the BSP. Edit in game with /tadmin -> Triggers.',
             '; T <id> <kind> <name>        kind: 0=floor 1=surf 2=ladder 3=box',
             '; P <id> nx ny nz dist n x y z ...   (surface polygon)',
             '; B <id> minx miny minz maxx maxy maxz   (box)']
    tid = 0
    allr = [regions[0]] + sorted(rest, key=lambda r: r['name'])
    for r in sorted(allr, key=lambda r: (r['name'] != 'ground', r['name'])):
        tid += 1
        r['id'] = tid
        lines.append('T %d %d %s' % (tid, 0 if r['kind'] == 'floor' else 1, r['name']))
        for pi in r['polys']:
            p = polys[pi]
            n = p['n']
            vals = ' '.join('%.1f %.1f %.1f' % v for v in p['pts'])
            lines.append('P %d %.4f %.4f %.4f %.2f %d %s' % (tid, n[0], n[1], n[2], p['d'], len(p['pts']), vals))
    for l in ladders:
        tid += 1
        l['id'] = tid
        lines.append('T %d 2 %s' % (tid, l['name']))
        lines.append('B %d %.1f %.1f %.1f %.1f %.1f %.1f' % (tid, *l['mins'], *l['maxs']))
    open(out_txt, 'w').write('\n'.join(lines) + '\n')

    # ---- overview image
    import matplotlib
    matplotlib.use('Agg')
    import matplotlib.pyplot as plt
    from matplotlib.patches import Polygon as MP
    fig, ax = plt.subplots(figsize=(30, 28), dpi=80)
    ax.set_facecolor('#1b1d22')
    zs = [r['bb'][5] for r in allr]
    zmin, zmax = min(zs), max(zs)
    random.seed(4)
    order = sorted(allr, key=lambda r: r['bb'][5])
    for r in order:
        t = (r['bb'][5] - zmin) / max(1, zmax - zmin)
        if r['name'] == 'ground':
            col = '#3a3d45'
        elif r['kind'] == 'surf':
            col = '#e8456b'
        else:
            col = colorsys.hsv_to_rgb(0.62 - 0.55 * t, 0.65, 0.95)
        for pi in r['polys']:
            pts = [(v[0], v[1]) for v in polys[pi]['pts']]
            ax.add_patch(MP(pts, closed=True, facecolor=col, edgecolor='#111', lw=0.6, alpha=0.95 if r['name'] != 'ground' else 1))
    for r in order:
        if r['name'] == 'ground':
            continue
        cx = (r['bb'][0] + r['bb'][3]) / 2; cy = (r['bb'][1] + r['bb'][4]) / 2
        small = r['area'] < 8000
        ax.text(cx, cy, '%s\n%d' % (r['name'], round(r['bb'][5])), ha='center', va='center',
                fontsize=7 if small else 10, color='white', weight='bold',
                bbox=dict(boxstyle='round,pad=0.15', fc='#000000aa', ec='none'))
    for l in ladders:
        x0, y0, x1, y1 = l['mins'][0], l['mins'][1], l['maxs'][0], l['maxs'][1]
        ax.add_patch(plt.Rectangle((x0 - 4, y0 - 4), x1 - x0 + 8, y1 - y0 + 8, color='#ffd400'))
        ax.text((x0 + x1) / 2, (y0 + y1) / 2 + 22, l['name'], ha='center', fontsize=7, color='#ffd400', weight='bold')
    ax.set_xlim(-560, 2360); ax.set_ylim(-1840, 820)
    ax.set_aspect('equal'); ax.set_xticks([]); ax.set_yticks([])
    ax.set_title('%s - %d triggers (number = height). Blue = low, orange = high, pink = surf, yellow = ladder' % (mapname, tid),
                 fontsize=18, color='white')
    fig.patch.set_facecolor('#1b1d22')
    plt.tight_layout()
    plt.savefig(out_png, facecolor=fig.get_facecolor())
    print('triggers', tid, 'surfaces', len(allr), 'ladders', len(ladders))

if __name__ == '__main__':
    run(*sys.argv[1:5])
