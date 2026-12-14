import math, sys
from PIL import Image, ImageDraw
sys.path.insert(0,'/home/claude/hat/work'); from mdlread import read
bones,W,verts=read('/mnt/user-data/uploads/player/gign/gign.mdl')
BI={b[0]:i for i,b in enumerate(bones)}

# ---------------- textures: 128x256, white interior, coloured outline, emblem -------
COLS={'blue':(36,92,214),'red':(206,38,38),'green':(40,160,64)}
S=4; TW,TH=128,256
def knife(d,c,cx,cy,k):
    # blade (pointing up) + guard + handle
    d.polygon([(cx-9*k,cy+10*k),(cx+9*k,cy+10*k),(cx+9*k,cy-28*k),(cx,cy-44*k),(cx-9*k,cy-28*k)],fill=c)
    d.polygon([(cx-3*k,cy+6*k),(cx+3*k,cy+6*k),(cx+3*k,cy-34*k),(cx,cy-38*k),(cx-3*k,cy-34*k)],fill=(255,255,255))   # fuller
    d.rounded_rectangle([cx-20*k,cy+10*k,cx+20*k,cy+17*k],radius=3*k,fill=c)
    d.rounded_rectangle([cx-7*k,cy+17*k,cx+7*k,cy+44*k],radius=5*k,fill=c)
    for i in range(3): d.line([(cx-7*k,cy+(24+i*7)*k),(cx+7*k,cy+(24+i*7)*k)],fill=(255,255,255),width=int(2*k))
def nade(d,c,cx,cy,k):
    d.ellipse([cx-20*k,cy-12*k,cx+20*k,cy+36*k],fill=c)                       # body
    for i in range(-1,2): d.line([(cx+i*12*k,cy-8*k),(cx+i*12*k,cy+32*k)],fill=(255,255,255),width=int(2*k))
    d.line([(cx-18*k,cy+12*k),(cx+18*k,cy+12*k)],fill=(255,255,255),width=int(2*k))
    d.rounded_rectangle([cx-9*k,cy-22*k,cx+9*k,cy-10*k],radius=2*k,fill=c)   # top
    d.polygon([(cx+6*k,cy-20*k),(cx+26*k,cy-12*k),(cx+24*k,cy+8*k),(cx+19*k,cy+6*k),(cx+20*k,cy-8*k),(cx+5*k,cy-14*k)],fill=c)  # lever
    d.ellipse([cx-24*k,cy-32*k,cx-8*k,cy-16*k],outline=c,width=int(4*k))          # pin ring
def jumper(d,c,cx,cy,k):
    w=int(6*k)
    d.ellipse([cx-8*k+6*k,cy-46*k,cx+8*k+6*k,cy-30*k],fill=c)                # head
    d.line([(cx+4*k,cy-28*k),(cx-2*k,cy+2*k)],fill=c,width=w)                # body, leaning
    d.line([(cx+3*k,cy-22*k),(cx-14*k,cy-40*k)],fill=c,width=w)              # arm up back
    d.line([(cx+3*k,cy-22*k),(cx+20*k,cy-36*k)],fill=c,width=w)              # arm up front
    d.line([(cx-2*k,cy+2*k),(cx+16*k,cy+12*k),(cx+8*k,cy+30*k)],fill=c,width=w,joint='curve')   # knee tucked
    d.line([(cx-2*k,cy+2*k),(cx-18*k,cy+14*k),(cx-12*k,cy+32*k)],fill=c,width=w,joint='curve')
    for i in range(3): d.line([(cx-34*k,cy+(20+i*9)*k),(cx-24*k,cy+(20+i*9)*k)],fill=c,width=int(2*k))   # speed lines
    d.arc([cx-40*k,cy+30*k,cx+40*k,cy+52*k],200,340,fill=c,width=int(3*k))       # jump arc
EMB={'knife':knife,'nade':nade,'jumper':jumper}
names=[]
for cn,c in COLS.items():
    for en,fn in EMB.items():
        im=Image.new('RGB',(TW*S,TH*S),(247,247,244)); d=ImageDraw.Draw(im)
        b=10*S
        d.rectangle([0,0,TW*S-1,TH*S-1],outline=c,width=b)                    # outline
        d.rectangle([b+5*S,b+5*S,TW*S-1-b-5*S,TH*S-1-b-5*S],outline=c,width=2*S)  # inner trim line
        dark=tuple(int(v*0.7) for v in c)
        d.rectangle([0,0,TW*S-1,b*2],fill=dark)                               # collar band
        fn(d,c,TW*S//2,int(TH*S*0.42),S*1.15)
        # soft cloth shading: folds
        px=im.load()
        sm=im.resize((TW,TH),Image.LANCZOS); p=sm.load()
        for x in range(TW):
            f=0.93+0.07*math.cos(x/TW*6*math.pi)
            for y in range(TH):
                r,g,bb=p[x,y]; p[x,y]=(int(r*f),int(g*f),int(bb*f))
        n=f'cape_{cn}_{en}'; names.append(n)
        sm.quantize(colors=256,method=Image.Quantize.MEDIANCUT,dither=Image.Dither.NONE).save(n+'.bmp')
sheet=Image.new('RGB',(TW*9+80,TH),(30,30,34))
for i,n in enumerate(names): sheet.paste(Image.open(n+'.bmp').convert('RGB'),(i*(TW+10),0))
sheet.save('/tmp/capes_tex.png')

# ---------------- geometry (reference pose: back is +y, viewer's right is -x) -------
ZT,ZB=57.0,27.0; COLS_N,ROWS_N=8,12
def bone_for(z):
    if z>=50: return BI['Bip01 Spine3']
    if z>=45: return BI['Bip01 Spine2']
    if z>=40.5: return BI['Bip01 Spine1']
    if z>=35: return BI['Bip01 Spine']
    return BI['Bip01 Pelvis']
grid=[]
for r in range(ROWS_N+1):
    t=r/ROWS_N; z=ZT-(ZT-ZB)*t
    half=8.6+3.0*t                     # wider towards the bottom
    row=[]
    for cidx in range(COLS_N+1):
        s=cidx/COLS_N; x=half-2*half*s  # s=0 at +x (viewer's left)
        y=6.6+3.2*t-1.6*(x/half)**2     # behind the back, flaring out, curved round the back
        if t<0.05: y-=0.6               # tuck the collar in
        row.append(((x,y,z),(s,t),bone_for(z)))
    grid.append(row)
tris=[]
for r in range(ROWS_N):
    for cidx in range(COLS_N):
        a,b,c_,d_=grid[r][cidx],grid[r][cidx+1],grid[r+1][cidx+1],grid[r+1][cidx]
        tris.append(('out',(a,b,c_))); tris.append(('out',(a,c_,d_)))
        tris.append(('in',(a,c_,b))); tris.append(('in',(a,d_,c_)))
def smd(path, with_tris):
    L=['version 1','nodes']+[f'{i} "{n}" {p}' for i,(n,p,v) in enumerate(bones)]+['end','skeleton','time 0']
    L+=[f'{i} '+' '.join(f'{x:.6f}' for x in v) for i,(n,p,v) in enumerate(bones)]+['end']
    if with_tris:
        L.append('triangles')
        for side,t in tris:
            L.append(names[0]+'.bmp')
            for (p,(s,tt),b) in t:
                n=(0,1,0) if side=='out' else (0,-1,0)
                L.append(f'{b} {p[0]:.4f} {p[1]:.4f} {p[2]:.4f} {n[0]} {n[1]} {n[2]} {s:.4f} {1-tt:.4f}')
        L.append('end')
    open(path,'w').write('\n'.join(L)+'\n')
smd('cape.smd',True); smd('idle.smd',False)
qc=['$modelname kaytos_cape.mdl','$cd .','$cdtexture .','$scale 1.0','$body "cape" "cape"','$texturegroup "skins"','{']+['\t{ "%s.bmp" }'%n for n in names]+['}','$sequence "idle" "idle" fps 1 loop']
open('cape.qc','w').write('\n'.join(qc)+'\n'); print(names)
