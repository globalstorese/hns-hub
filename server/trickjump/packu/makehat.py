import math, sys
from PIL import Image, ImageDraw, ImageFilter
sys.path.insert(0,'.'); from mdlread import read
bones,W,verts=read('/mnt/user-data/uploads/player/gign/gign.mdl')
HEAD=[i for i,b in enumerate(bones) if b[0]=='Bip01 Head'][0]

# --- textures: 64x32 paper with a soft fold shading, one per colour -------------
COL={'red':(214,40,40),'yellow':(240,200,40),'green':(52,180,70),'blue':(40,96,214),'purple':(140,70,200),'white':(236,236,236),'black':(36,36,40)}
def paper(base):
    im=Image.new('RGB',(64,32)); px=im.load()
    for x in range(64):
        for y in range(32):
            fold=0.88+0.12*math.cos((x%8)/8*2*math.pi)          # a fold every point
            shade=0.82+0.18*(y/31)                               # lighter towards the points
            px[x,y]=tuple(max(0,min(255,int(c*fold*shade))) for c in base)
    return im
skins=[]
for n,c in COL.items(): paper(c).save(f'{n}.bmp'); skins.append(n)
# rainbow: vertical stripes around the crown
rb=[(214,40,40),(240,140,30),(240,210,40),(52,180,70),(40,120,214),(140,70,200)]
im=Image.new('RGB',(64,32)); d=ImageDraw.Draw(im)
for i in range(64): d.line([(i,0),(i,31)],fill=rb[(i*6//64)%6])
p=paper((255,255,255)); im=Image.composite(im,im,Image.new('L',(64,32),255))
im=Image.blend(im,Image.eval(p,lambda v:v),0.0); im=Image.fromarray(__import__('numpy').uint8(__import__('numpy').array(im)*(__import__('numpy').array(p)/255.0))) 
im.save('rainbow.bmp'); skins.append('rainbow')
# gold: metallic gradient with a shine band
im=Image.new('RGB',(64,32)); px=im.load()
for x in range(64):
    for y in range(32):
        t=0.5+0.5*math.sin(x/64*4*math.pi+y/20)
        shine=max(0,1-abs(y-12)/5)*0.35
        r,g,b=[int(min(255,a*(0.7+0.3*t)+255*shine)) for a in (232,184,60)]
        px[x,y]=(r,g,b)
im.save('gold.bmp'); skins.append('gold')
# unique: emerald green and polished silver stripes with a shine band
im=Image.new('RGB',(64,32)); px=im.load()
for x in range(64):
    for y in range(32):
        shine=max(0,1-abs(y-12)/5)*0.3
        if (x//8)%2==0:
            k=0.85+0.15*math.cos((x%8)/8*2*math.pi)
            base=(24,150,84)
        else:
            k=0.8+0.2*math.sin(x/64*8*math.pi+y/10)
            base=(200,206,212)
        px[x,y]=tuple(int(min(255,c*k*(0.85+0.15*y/31)+255*shine)) for c in base)
im.save('unique.bmp'); skins.append('unique')
for n in skins:
    Image.open(f'{n}.bmp').convert('RGB').quantize(colors=256,method=Image.Quantize.MEDIANCUT,dither=Image.Dither.NONE).save(f'{n}.bmp')

# --- geometry, in model space of the reference pose ------------------------------
hv=[v for b,v in verts if b==HEAD]
cx=(min(v[0] for v in hv)+max(v[0] for v in hv))/2; cy=(min(v[1] for v in hv)+max(v[1] for v in hv))/2
top=max(v[2] for v in hv)
z0=top-3.6            # the band sits over the top of the head
RX,RY=3.9,5.0         # oval: front-back, left-right
FLARE=1.12            # wider at the top edge
N=16                  # 8 points
LOW,HIGH=2.6,6.4
ring=[]
for i in range(N+1):
    a=i/N*2*math.pi
    h=HIGH if i%2==0 else LOW
    bx,by=cx+RX*math.cos(a),cy+RY*math.sin(a)
    tx,ty=cx+RX*FLARE*math.cos(a),cy+RY*FLARE*math.sin(a)
    nx,ny=math.cos(a)/RX,math.sin(a)/RY; l=math.hypot(nx,ny); nx/=l; ny/=l
    ring.append(((bx,by,z0),(tx,ty,z0+h),(nx,ny),i/N))
tris=[]
def tri(a,b,c): tris.append((a,b,c))
for i in range(N):
    b0,t0,n0,u0=ring[i]; b1,t1,n1,u1=ring[i+1]
    # outside: texture u around, v = height (0 bottom .. 1 top of the highest point)
    def V(p,n,u,inside=False):
        v=(p[2]-z0)/HIGH
        nn=(-n[0],-n[1],0.0) if inside else (n[0],n[1],0.25)
        return (p,nn,u,v)
    tri(V(b0,n0,u0),V(b1,n1,u1),V(t1,n1,u1)); tri(V(b0,n0,u0),V(t1,n1,u1),V(t0,n0,u0))
    # inside (reversed winding, darker by facing away from the light)
    tri(V(b0,n0,u0,True),V(t1,n1,u1,True),V(b1,n1,u1,True)); tri(V(b0,n0,u0,True),V(t0,n0,u0,True),V(t1,n1,u1,True))
print('head centre',round(cx,2),round(cy,2),'top',round(top,2),'band bottom',round(z0,2),'tris',len(tris))

# --- SMD: the player's skeleton (so the head bone matches), hat on the head bone ----
def smd(path, with_tris):
    L=['version 1','nodes']
    for i,(n,par,v) in enumerate(bones): L.append(f'{i} "{n}" {par}')
    L+=['end','skeleton','time 0']
    for i,(n,par,v) in enumerate(bones): L.append(f'{i} '+' '.join(f'{x:.6f}' for x in v))
    L.append('end')
    if with_tris:
        L.append('triangles')
        for t in tris:
            L.append('red.bmp')
            for (p,n,u,v) in t:
                L.append(f'{HEAD} {p[0]:.4f} {p[1]:.4f} {p[2]:.4f} {n[0]:.4f} {n[1]:.4f} {n[2]:.4f} {u:.4f} {v:.4f}')
        L.append('end')
    open(path,'w').write('\n'.join(L)+'\n')
smd('hat.smd',True); smd('idle.smd',False)
qc=['$modelname kaytos_partyhat2.mdl','$cd .','$cdtexture .','$scale 1.0','$body "hat" "hat"',
    '$texturegroup "skins"','{']+['\t{ "%s.bmp" }'%s for s in skins]+['}','$sequence "idle" "idle" fps 1 loop']
open('partyhat.qc','w').write('\n'.join(qc)+'\n'); print('skins',skins)
