import math, sys
from PIL import Image, ImageDraw
sys.path.insert(0,'/home/claude/hat/work'); from mdlread import read
exec(open('makecape.py').read().split('EMB={')[0].split('COLS={')[1].join(['COLS={','']) if False else '')
bones,W,verts=read('/mnt/user-data/uploads/player/gign/gign.mdl')
BI={b[0]:i for i,b in enumerate(bones)}
# emblem drawing functions from the first version
src=open('makecape.py').read()
exec(src[src.index('def knife'):src.index("EMB={")])
EMB={'knife':knife,'nade':nade,'jumper':jumper}
COLS={'blue':(32,86,206),'red':(196,34,34),'green':(36,150,60)}
S=4; TW,TH=128,256
FOLDS=3.0
names=[]
for cn,c in COLS.items():
    dark=tuple(int(v*0.62) for v in c); light=tuple(min(255,int(v*1.15+20)) for v in c)
    for en,fn in EMB.items():
        W_,H_=TW*S,TH*S
        im=Image.new('RGB',(W_,H_),(246,245,240)); d=ImageDraw.Draw(im)
        trim=16*S
        d.rectangle([0,0,trim,H_],fill=c); d.rectangle([W_-trim,0,W_,H_],fill=c)          # side trims
        d.rectangle([0,H_-trim,W_,H_],fill=c)                                              # hem
        d.rectangle([0,0,W_,22*S],fill=dark)                                               # collar band (the collar uses this)
        for x0 in (trim-3*S, W_-trim+1*S): d.rectangle([x0,22*S,x0+2*S,H_-trim+2*S],fill=dark)   # inner lines
        d.rectangle([trim-3*S,H_-trim-1*S,W_-trim+3*S,H_-trim+1*S],fill=dark)
        d.rectangle([3*S,0,6*S,H_],fill=light); d.rectangle([W_-6*S,0,W_-3*S,H_],fill=light)       # outer highlight
        # crest
        cx,cy,r=W_//2,int(H_*0.38),40*S
        d.ellipse([cx-r,cy-r,cx+r,cy+r],fill=c); d.ellipse([cx-r+6*S,cy-r+6*S,cx+r-6*S,cy+r-6*S],fill=(250,250,247))
        d.ellipse([cx-r+9*S,cy-r+9*S,cx+r-9*S,cy+r-9*S],outline=dark,width=S)
        fn(d,c,cx,cy+4*S,S*0.6)
        sm=im.resize((TW,TH),Image.LANCZOS); p=sm.load()
        # cloth shading that matches the folds of the mesh
        for x in range(TW):
            f=0.90+0.10*math.cos(x/TW*FOLDS*2*math.pi)
            for y in range(TH):
                t=y/TH; ff=1-(1-f)*min(1,t*1.6)     # folds deepen downwards
                r_,g_,b_=p[x,y]; p[x,y]=(int(r_*ff),int(g_*ff),int(b_*ff))
        n=f'cape_{cn}_{en}'; names.append(n)
        sm.quantize(colors=256,method=Image.Quantize.MEDIANCUT,dither=Image.Dither.NONE).save(n+'.bmp')
sheet=Image.new('RGB',(9*(TW+10),TH),(30,30,34))
for i,n in enumerate(names): sheet.paste(Image.open(n+'.bmp').convert('RGB'),(i*(TW+10),0))
sheet.save('/tmp/capes2_tex.png')

# ---------------- geometry: back is +y, viewer's right is -x --------------------------
ZT,ZB=56.5,13.0; NC,NR=14,20
def bone_for(z):
    if z>=50: return BI['Bip01 Spine3']
    if z>=45: return BI['Bip01 Spine2']
    if z>=40.5: return BI['Bip01 Spine1']
    if z>=35: return BI['Bip01 Spine']
    return BI['Bip01 Pelvis']
def cloth(s,t):
    half=9.4+5.0*t**0.8                                  # wider downwards
    x=half-2*half*s
    u=x/half
    y=6.4+6.5*t**1.2                                     # further back at the bottom (legs)
    y-=2.6*(u**2)*(1-t*0.5)                              # wraps round the back / shoulders
    y+=(0.4+1.5*t)*math.cos(s*FOLDS*2*math.pi)           # folds, deeper at the bottom
    z=ZT-(ZT-ZB)*t
    if t>0.9: z-=1.8*(1-abs(u))*((t-0.9)/0.1)            # hem curves down in the middle
    return (x,y,z)
grid=[[ (cloth(c/NC,r/NR),(c/NC, 22/256+(1-22/256)*r/NR)) for c in range(NC+1)] for r in range(NR+1)]
tris=[]
def quad(a,b,c,d):
    tris.append((a,b,c)); tris.append((a,c,d))
    tris.append((a,c,b)); tris.append((a,d,c))
for r in range(NR):
    for c in range(NC):
        quad(grid[r][c],grid[r][c+1],grid[r+1][c+1],grid[r+1][c])
# raised collar: a band round the back of the neck, leaning outwards
NK=10
def collar(s,h):
    a=math.pi*(0.08+0.84*s)                               # half ring behind the neck
    rx,ry=7.2+1.6*h,5.6+1.6*h
    return (rx*math.cos(a), -0.7+ry*math.sin(a)+0.6, 55.6+4.2*h)
for k in range(NK):
    s0,s1=k/NK,(k+1)/NK
    a,b=(collar(s0,0),(s0,0.02)),(collar(s1,0),(s1,0.02))
    c_,d_=(collar(s1,1),(s1,0.08)),(collar(s0,1),(s0,0.08))
    quad(a,b,c_,d_)
def smd(path, with_tris):
    L=['version 1','nodes']+[f'{i} "{n}" {p}' for i,(n,p,v) in enumerate(bones)]+['end','skeleton','time 0']
    L+=[f'{i} '+' '.join(f'{x:.6f}' for x in v) for i,(n,p,v) in enumerate(bones)]+['end']
    if with_tris:
        L.append('triangles')
        for t in tris:
            L.append(names[0]+'.bmp')
            # normals from the triangle
            p0,p1,p2=[v[0] for v in t]
            ux,uy,uz=[p1[i]-p0[i] for i in range(3)]; vx,vy,vz=[p2[i]-p0[i] for i in range(3)]
            n=(uy*vz-uz*vy,uz*vx-ux*vz,ux*vy-uy*vx); l=math.sqrt(sum(q*q for q in n)) or 1; n=[q/l for q in n]
            for (p,(s,tt)) in t:
                b=bone_for(p[2]) if p[2] < 55.5 else BI['Bip01 Spine3']
                L.append(f'{b} {p[0]:.4f} {p[1]:.4f} {p[2]:.4f} {n[0]:.4f} {n[1]:.4f} {n[2]:.4f} {s:.4f} {1-tt:.4f}')
        L.append('end')
    open(path,'w').write('\n'.join(L)+'\n')
smd('cape.smd',True); smd('idle.smd',False)
qc=['$modelname kaytos_cape.mdl','$cd .','$cdtexture .','$scale 1.0','$body "cape" "cape"','$texturegroup "skins"','{']+['\t{ "%s.bmp" }'%n for n in names]+['}','$sequence "idle" "idle" fps 1 loop']
open('cape.qc','w').write('\n'.join(qc)+'\n'); print(len(tris),'tris')
