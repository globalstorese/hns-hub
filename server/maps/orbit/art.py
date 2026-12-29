# all pictures of kaytos_capture_orbit: wall and floor textures (orbit.wad) and the sky (ktorbit*.tga). Drawn here, nothing borrowed.
import numpy as np, struct, os
from PIL import Image, ImageDraw, ImageFilter
from scipy.ndimage import map_coordinates
R=np.random.default_rng(7); os.makedirs('tex',exist_ok=True); os.makedirs('sky',exist_ok=True)
def fbm(n,a=1.9,sx=1.,sy=1.,seed=0,m=None):
    m=m or n; g=np.random.default_rng(seed); f=np.fft.rfft2(g.normal(size=(m,n))); ky=np.fft.fftfreq(m)[:,None]*m*sy; kx=np.fft.rfftfreq(n)[None]*n*sx; k=np.hypot(kx,ky); k[0,0]=1
    z=np.fft.irfft2(f/k**(a),s=(m,n)); z-=z.mean(); return z/z.std()
def mix(a,b,t): t=np.clip(t,0,1)[...,None]; return np.array(a,float)*(1-t)+np.array(b,float)*t
def save(n,a): Image.fromarray(np.clip(a,0,255).astype('u1')).save(f'tex/{n}.png')
S=256; yy,xx=np.mgrid[0:S,0:S]
def edge(px,py,w): return np.minimum(np.minimum(xx%px,px-1-xx%px),np.minimum(yy%py,py-1-yy%py))<w
def bevel(px,py,w):
    """light from the top left on raised panels"""
    a=np.zeros((S,S)); X=xx%px; Y=yy%py
    a[(Y>=1)&(Y<1+w)&(X>=1)&(X<px-1)]=1; a[(X>=1)&(X<1+w)&(Y>=1)&(Y<py-1)]=.7; a[(Y>=py-1-w)&(Y<py-1)&(X>=1)&(X<px-1)]=-1; a[(X>=px-1-w)&(X<px-1)&(Y>=1)&(Y<py-1)]=-.7; return a
grain=fbm(S,.55,seed=1); cloud=fbm(S,1.7,seed=2)
# ---- deck: big plates, quiet, so that players stand out
for n,c in(('b',(70,86,148)),('r',(98,76,142))):
    a=np.array(c,float)*(1+.05*cloud+.035*grain)[...,None]; p=((xx//128)*3+(yy//128)*5)%4; a*=(1+.035*(p-1.5))[...,None]
    a+=bevel(128,128,1)[...,None]*16; a[edge(128,128,1)]=np.array(c)*.42
    for x in(10,117):
        for y in(10,117):
            d=np.hypot(xx%128-x,yy%128-y); a[d<2.6]=np.array(c)*.6
    save('ob_deck_'+n,a)
# ---- hull: sides of the modules
for n,c in(('b',(66,88,172)),('r',(118,66,144))):
    a=np.array(c,float)*(1+.07*cloud+.04*grain)[...,None]; X=(xx+(yy//64%2)*64)%256
    e=np.minimum(X%128,127-X%128); f=np.minimum(yy%64,63-yy%64); a[(np.minimum(e,f)<4)]*=.93; a[(f==1)|(e==1)]+=22; a[(np.minimum(e,f)<1)]=np.array(c)*.35
    d=np.hypot(X%128-9,yy%64-9); a[d<2]+=40; d=np.hypot(X%128-118,yy%64-54); a[d<2]+=40
    save('ob_hull_'+n,a)
# ---- top of everything one can stand on: white with a cool sheen, blue seams
a=mix((176,184,226),(210,216,248),.5+.28*cloud); a*=(1+.018*grain)[...,None]; a+=bevel(64,64,1)[...,None]*9; a[edge(64,64,1)]=(128,142,226); save('ob_top',a)
# ---- glowing edges
w=np.linspace(-1,1,32)[:,None]*np.ones((1,256)); 
for n,c in(('b',(38,92,255)),('r',(255,42,92)),('w',(208,214,255))):
    k=np.exp(-(w*1.5)**2*2); a=np.array(c)*(.55+.45*k)[...,None]+90*(np.exp(-(w*4)**2))[...,None]; a[[0,31]]*=.5; save('ob_glow_'+n,a)
# ---- planet and its ring
def marble(n,m,seed):
    q=fbm(n,2.0,2.2,.8,seed,m); r=fbm(n,1.5,2.6,1.0,seed+1,m); return np.tanh(.75*q+.4*r)
z=marble(S,S,11); f=np.abs(fbm(S,1.8,2.,.8,14))
a=mix((8,22,214),(62,92,250),.5+.5*z); a=mix(a,(150,156,255),np.clip(.55-f*1.1,0,.6)) if False else a*(1-np.clip(.5-f*1.0,0,.5)[...,None])+np.array((158,166,255))*np.clip(.5-f*1.0,0,.5)[...,None]; save('ob_planet',a)
u=fbm(S,1.2,60,.8,21); a=mix((36,60,176),(104,124,226),.5+.35*u); a*=(1+.03*grain)[...,None]; a[(yy%64)<2]=(150,166,250); a[(yy%64)==2]=(28,44,130); save('ob_ring',a)
# ---- the big walls: night blue plates with clouds of light in them
for n,c0,c1,c2 in(('b',(24,36,104),(48,80,220),(140,156,255)),('r',(46,26,98),(118,46,170),(236,136,214))):
    z=fbm(S,2.1,seed=31); r=np.abs(fbm(S,1.9,seed=33)); a=mix(c0,c1,.42+.36*z); k=np.clip(.32-r*.8,0,.32)*np.clip(.6+.5*z,0,1); a=a*(1-k[...,None])+np.array(c2)*k[...,None]
    st=np.random.default_rng(5).random((S,S)); a[st>.9988]=(214,220,255); a+=bevel(256,128,1)[...,None]*9; a[edge(256,128,1)]=np.array(c0)*.5; save('ob_wall_'+n,a)
# ---- cargo box with a star
def star(px,cx,cy,r,p=.52):
    x=np.abs(px[0]-cx)/r; y=np.abs(px[1]-cy)/r; return x**p+y**p<1
b=96; Y,X=np.mgrid[0:b,0:b]; a=np.ones((b,b,3))*np.array((58,70,128))*(1+.05*fbm(b,.8,seed=41))[...,None]; e=np.minimum(np.minimum(X,b-1-X),np.minimum(Y,b-1-Y)); a[e<9]=(196,204,244); a[e<1]=(90,104,190); a[(e>=8)&(e<10)]=(24,30,70); a[star((X,Y),47.5,47.5,30)]=(226,230,255); save('ob_box',a)
b=64; Y,X=np.mgrid[0:b,0:b]; a=np.ones((b,b,3))*np.array((150,160,206)); a+=(12*np.sin(X/1.7))[...,None]; a[(Y%32)<1]=(70,80,130); save('ob_metal',a)
a=np.ones((b,b,3))*np.array((150,170,250)); a[np.abs((X+Y)%32-16)<2]=(214,222,255); save('ob_glass',a)
a=np.ones((b,b,3))*np.array((236,240,255)); a[(Y%32)<16]=(255,214,92); a[(Y%16)<1]=(60,60,90); save('ob_line',a)
b=64; a=np.ones((b,b,3))*np.array((44,52,108))*(1+.06*fbm(b,.8,seed=43))[...,None]; save('ob_dark',a)
a=np.ones((b,b,3))*np.array((214,220,255)); save('ob_star',a)
# seats
for n,c in(('b',(40,84,236)),('r',(226,44,92))):
    a=np.ones((32,128,3))*np.array((20,26,60)); 
    for i in range(4):
        im=Image.new('L',(32,32)); ImageDraw.Draw(im).rounded_rectangle((3,2,28,34),7,255); k=np.asarray(im)/255.; g=np.linspace(1.1,.6,32)[:,None]*np.ones((1,32)); a[:,i*32:i*32+32]=a[:,i*32:i*32+32]*(1-k[...,None])+np.array(c)*(k*g)[...,None]
    save('ob_seat_'+n,a)
# ---- the ringed planet: used for the wall pictures and the sky
VOL=np.random.default_rng(3).normal(size=(48,48,48))
def noise3(p,f): return map_coordinates(VOL,[(p[...,i]*f)%48 for i in range(3)],order=3,mode='grid-wrap')
def turb(p,f): return sum(noise3(p+7.3*o,f*2**o)/1.7**o for o in range(4))/1.6
def planet(u,v,bg,pal,tilt=np.radians(-31),rin=1.42,rout=2.02,flat=.2,soft=.012):
    """u, v: around the middle, 1 = its radius. pal: deep, body, light, ring"""
    deep,body,lite,ring=[np.array(c,float) for c in pal]; c,s=np.cos(tilt),np.sin(tilt); a=u*c+v*s; b=-u*s+v*c; r=np.hypot(u,v); q=np.hypot(a,b/flat); out=bg.astype(float)
    sm=lambda x: np.clip(x/soft+.5,0,1)[...,None]
    rm=sm(np.minimum(q-rin,rout-q)); t=(q-rin)/(rout-rin); band=.78+.22*np.sin(t*40)*np.exp(-t)+.1*np.sin(t*13); rc=ring*(band*(.62+.38*np.clip(.5-a/rout*.5,0,1)))[...,None]
    back=(b>0)[...,None]; out=np.where(back,out*(1-rm)+rc*rm,out)
    z=np.sqrt(np.clip(1-r*r,0,1)); p=np.stack([a,b*1.9,z],-1); w=turb(p*np.array([1.2,.55,1.2])+.35*turb(p,2.)[...,None],2.6)
    lit=np.clip(1-np.hypot(u+.12,v+.18)*.92,0,1); col=mix(deep,body,.35+.55*lit+.22*w); col=mix(col,lite,np.clip(lit*1.05-.32+.16*w,0,.8)); col*=(.42+.58*z**.45)[...,None]
    pm=sm(1-r); out=out*(1-pm)+col*pm; hz=np.exp(-np.clip(r-1,0,9)*7)*(r>1)*.5; out=out+(body*hz[...,None])*(1-pm)
    gap=sm(np.minimum(q-(rin-.09),(rout+.05)-q))*(~(b>0))[...,None]*pm; out=out*(1-gap*.82)
    fr=rm*(~(b>0))[...,None]; return out*(1-fr)+rc*1.12*fr
BLUE=((4,10,150),(24,60,250),(176,186,255),(74,104,222)); PINK=((70,6,86),(214,34,112),(255,190,224),(188,82,186))
for n,pal,c0,c1 in(('b',BLUE,(8,12,44),(24,40,130)),('r',PINK,(18,8,42),(74,20,104))):
    H,W=512,1024; y,x=np.mgrid[0:H,0:W]; z=fbm(W,2.1,1,1,51,H); bg=mix(c0,c1,.35+.3*z); st=np.random.default_rng(9).random((H,W)); im=Image.fromarray(((st>.9986)*255).astype('u1')).filter(ImageFilter.GaussianBlur(.8)); bg=bg+np.asarray(im)[...,None]*1.6
    for cx,cy,r in((140,120,34),(880,110,46),(790,420,26),(230,400,40)): bg[star((x,y),cx,cy,r)]=(232,236,255)
    a=planet((x-W/2)/150.,-(y-H/2)/150.,bg,pal); im=Image.fromarray(np.clip(a,0,255).astype('u1')).resize((512,256),Image.LANCZOS); im.crop((0,0,256,256)).save(f'tex/ob_mural_{n}1.png'); im.crop((256,0,512,256)).save(f'tex/ob_mural_{n}2.png')
# the KAYTOS crest on night blue
cr=Image.open('/home/claude/banner/banner_ct.png').convert('RGB').crop((110,262,910,1062)); c=np.asarray(cr).astype(float); bgc=np.median(c[:20,:20].reshape(-1,3),0); d=np.clip((np.abs(c-bgc).sum(2)-60)/60,0,1); m=Image.fromarray((d*255).astype('u1'))
fl=m.copy(); ImageDraw.floodfill(fl,(2,2),0); 
from scipy.ndimage import binary_fill_holes
k=binary_fill_holes(np.asarray(m)>110); a=np.where(k[...,None],c,np.array((14,20,58))); Image.fromarray(a.astype('u1')).resize((256,256),Image.LANCZOS).save('tex/ob_crest.png')
# ---- sky
N=512; g=(np.arange(N)+.5)/N*2-1; s,t=np.meshgrid(g,-g); o=np.ones_like(s)
FACE={'rt':(o,-s,t),'lf':(-o,s,t),'bk':(s,o,t),'ft':(-s,-o,t),'up':(-t,-s,o),'dn':(t,-s,-o)}
sg=np.random.default_rng(17); sd=sg.normal(size=(2600,3)); sd/=np.linalg.norm(sd,axis=1)[:,None]; sb=sg.pareto(1.6,2600)*38+24
def view(c):
    c=np.array(c,float); c/=np.linalg.norm(c); r=np.cross(c,(0,0,1)); r/=np.linalg.norm(r); return c,r,np.cross(r,c)
def aim(az,el): az,el=np.radians([az,el]); return (np.cos(el)*np.cos(az),np.cos(el)*np.sin(az),np.sin(el))
P1=view(aim(62,33)); P2=view(aim(243,37)); P3=view(aim(150,52))
for n,v in FACE.items():
    d=np.stack(v,-1); d=d/np.linalg.norm(d,axis=-1,keepdims=True); w=turb(d*1.1+.4*turb(d,1.5)[...,None],2.2); w2=turb(d+3.1,3.1); band=np.exp(-((d@np.array([.35,-.3,.89]))*2.1)**2)
    a=mix((3,4,16),(12,20,74),np.clip(.18+.42*w*band+.3*band,0,1)); k=np.clip(w2*.5+.1,0,1)*band*.5; a=a*(1-k[...,None])+np.array((44,32,124))*k[...,None]
    st=np.zeros((N,N)); M=np.abs(d).max(-1)
    ax=np.array([v[0][0,0]*0,0,0]); 
    c0=np.stack([x[N//2,N//2] for x in v]); c0=np.round(c0/np.abs(c0).max()); du=np.stack([x[0,1]-x[0,0] for x in v])/(2/N); dv=np.stack([x[0,0]-x[1,0] for x in v])/(2/N)
    q=sd@c0; ok=q>.5; pu=(sd[ok]@du)/q[ok]; pv=(sd[ok]@dv)/q[ok]; hue=sg.random(ok.sum())
    for x,y,br,h in zip(pu,pv,sb[ok],hue):
        if abs(x)>1 or abs(y)>1: continue
        X=(x+1)/2*N-.5; Y=(1-y)/2*N-.5; r=.55+min(br,240)/260; x0,x1,y0,y1=max(0,int(X)-4),min(N,int(X)+5),max(0,int(Y)-4),min(N,int(Y)+5); gx,gy=np.meshgrid(np.arange(x0,x1),np.arange(y0,y1)); f=np.exp(-((gx-X)**2+(gy-Y)**2)/(r*r)); a[y0:y1,x0:x1]+=f[...,None]*min(br,250)*np.array([.82+.18*h,.88+.12*h,1.])
    for (c,r_,u_),size,pal,til in((P2,.075,PINK,np.radians(24)),(P1,.40,BLUE,np.radians(-31))):
        z=d@c; f=z>.2; zz=np.where(f,z,1); u=(d@r_)/zz/size; vv=(d@u_)/zz/size; b=planet(u,vv,a,pal,til,soft=.006/size); a=np.where((f&(np.hypot(u,vv)<2.6))[...,None],b,a)
    z=d@P3[0]; zz=np.where(z>.2,z,1); u=(d@P3[1])/zz/.05; vv=(d@P3[2])/zz/.05; r=np.hypot(u,vv); m=np.clip((1-r)/.12+.5,0,1)*(z>.2); lum=(150+40*turb(np.stack([u,vv,u*0],-1),3))*np.clip(.25+.9*(u*-.6+vv*.5+np.sqrt(np.clip(1-r*r,0,1))*.6),.12,1); a=a*(1-m[...,None])+lum[...,None]*np.array([.86,.9,1.])*m[...,None]
    a=np.clip(a,0,255).astype('u1'); Image.fromarray(a).save(f'sky/ktorbit{n}.png'); h=struct.pack('<BBBHHBHHHHBB',0,0,2,0,0,0,0,0,N,N,24,0); open(f'sky/ktorbit{n}.tga','wb').write(h+a[::-1,:,::-1].tobytes())
# ---- wad
def lump(name,im):
    w,h=im.size; assert w%16==0 and h%16==0; q=im.quantize(256,method=Image.MEDIANCUT); p=np.array(q.getpalette()[:768],'u1').reshape(-1,3); pal=np.zeros((256,3),'u1'); pal[:len(p)]=p; f=pal.astype(int); out=[]
    for l in range(4):
        i=im.resize((w>>l,h>>l),Image.BOX) if l else im; m=np.asarray(i).astype(int).reshape(-1,3); u,inv=np.unique(m,axis=0,return_inverse=True); k=np.array([((f-c)**2).sum(1).argmin() for c in u],'u1'); out.append(k[inv.ravel()].tobytes())
    o=40; of=[]
    for x in out: of.append(o); o+=len(x)
    return struct.pack('<16s6I',name.encode(),w,h,*of)+b''.join(out)+struct.pack('<H',256)+pal.tobytes()+b'\0\0'
L=[(f[:-4],lump(f[:-4],Image.open('tex/'+f).convert('RGB'))) for f in sorted(os.listdir('tex'))]
L.append(('sky',lump('sky',Image.new('RGB',(16,16),(10,14,50)))))
b=b''; d=b''
for n,x in L: d+=struct.pack('<iiibbh16s',12+len(b),len(x),len(x),0x43,0,0,n.encode()); b+=x
open('orbit.wad','wb').write(b'WAD3'+struct.pack('<ii',len(L),12+len(b))+b+d); print(len(L),[n for n,_ in L])
