import struct, random, sys
class B:
    def __init__(s,p):
        d=open(p,'rb').read(); s.d=d; s.L=[struct.unpack_from('<ii',d,4+8*i) for i in range(15)]
        lp=lambda i: d[s.L[i][0]:s.L[i][0]+s.L[i][1]]
        s.planes=[struct.unpack_from('<4fi',lp(1),20*i) for i in range(s.L[1][1]//20)]
        s.nodes=[struct.unpack_from('<i2h',lp(5),24*i) for i in range(s.L[5][1]//24)]
        s.clip=[struct.unpack_from('<i2h',lp(9),8*i) for i in range(s.L[9][1]//8)]
        s.leafs=[struct.unpack_from('<2i',lp(10),28*i) for i in range(s.L[10][1]//28)]  # contents, visofs
        s.models=[struct.unpack_from('<9f4i2i',lp(14),64*i) for i in range(s.L[14][1]//64)]
        s.vis=lp(4); s.nleafs=s.models[0][13]  # visleafs
    def side(s,pl,p): n=s.planes[pl]; return p[0]*n[0]+p[1]*n[1]+p[2]*n[2]-n[3]
    def leaf(s,p):
        n=s.models[0][9]
        while n>=0:
            pl,c0,c1=s.nodes[n]; n=c0 if s.side(pl,p)>=0 else c1
        return -1-n
    def hull(s,h,p):
        n=s.models[0][9+h]
        while n>=0:
            pl,c0,c1=s.clip[n]; n=c0 if s.side(pl,p)>=0 else c1
        return n
    def pvs(s,leaf):
        ofs=s.leafs[leaf][1]
        if ofs<0: return None
        out=set(); i=ofs; l=1; nl=s.nleafs
        while l<=nl:
            b=s.vis[i]; i+=1
            if b==0: l+=8*s.vis[i]; i+=1; continue
            for k in range(8):
                if b&(1<<k) and l+k<=nl: out.add(l+k)
            l+=8
        return out
M=B('kaytos_tj.bsp')
maps={'kaytos_hub':(-2688,-3360,-2656),'hns_floppytown':(528,-2160,-2384),'rayish_brick-world':(-2336,1696,-2208),'rayish_ruins':(2240,3072,-1440)}
# leaf ranges of each zone in merged map (by sampling)
zone_leaves={}
random.seed(1)
for name,off in maps.items():
    O=B(name+'.bsp'); mn=O.models[0][0:3]; mx=O.models[0][3:6]
    bad={0:0,1:0,3:0}; n=0; empty=0; pv_same=0; pv_cross=0; pv_total=0; pvnone=0
    ml=set()
    for _ in range(20000):
        p=[random.uniform(mn[i],mx[i]) for i in range(3)]; q=[p[i]+off[i] for i in range(3)]
        n+=1
        for h in (1,3):
            if O.hull(h,p)!=M.hull(h,q): bad[h]+=1
        lo=O.leaf(p); lm=M.leaf(q)
        if O.leafs[lo][0]!=M.leafs[lm][0]: bad[0]+=1
        if M.leafs[lm][0]==-1: # empty
            ml.add(lm)
    zone_leaves[name]=ml
    print(f"{name:20s} points {n}  hull0 mismatches {bad[0]}  hull1 {bad[1]}  hull3 {bad[3]}  empty leaves seen {len(ml)}")
allz={z:l for z,l in zone_leaves.items()}
for name,ml in allz.items():
    others=set().union(*[l for z,l in allz.items() if z!=name])
    cross=0; nonvis=0; sizes=[]
    for lf in ml:
        pv=M.pvs(lf)
        if pv is None: nonvis+=1; continue
        sizes.append(len(pv)); cross+=len(pv & others)
    print(f"{name:20s} leaves {len(ml)} no-vis-data {nonvis}  avg visible leaves {sum(sizes)/max(1,len(sizes)):.0f}  leaves visible in OTHER maps {cross}")
print('--- original vs merged visible-leaf counts at the same spots')
for name,off in maps.items():
    O=B(name+'.bsp'); mn=O.models[0][0:3]; mx=O.models[0][3:6]; diff=0; tot=0; a=b=0
    for _ in range(3000):
        p=[random.uniform(mn[i],mx[i]) for i in range(3)]; q=[p[i]+off[i] for i in range(3)]
        lo=O.leaf(p); lm=M.leaf(q)
        if O.leafs[lo][0]!=-1: continue
        po=O.pvs(lo); pm=M.pvs(lm)
        if po is None or pm is None: continue
        tot+=1; a+=len(po); b+=len(pm); diff+= len(po)!=len(pm)
    print(f"{name:20s} spots {tot}  avg visible original {a/max(1,tot):.0f}  merged {b/max(1,tot):.0f}  spots that differ {diff}")
