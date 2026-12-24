# plain textured software render of an smd with back sides hidden, for comparing old and new
import numpy as np,sys
from PIL import Image
sys.path.insert(0,'.');import cull
def draw(smd,bmp,yaw,S=420):
    _,t=cull.load(smd);V=np.array([[[float(z) for z in v.split()[1:9]] for v in x[1:]] for x in t])
    tex=np.array(Image.open(bmp).convert('RGB')).astype(float);H,W=tex.shape[:2]
    a=np.radians(yaw);R=np.array([[np.cos(a),-np.sin(a),0],[np.sin(a),np.cos(a),0],[0,0,1]]);tl=np.radians(12);R=np.array([[1,0,0],[0,np.cos(tl),-np.sin(tl)],[0,np.sin(tl),np.cos(tl)]])@R
    P=V[...,:3]@R.T;N=V[...,3:6]@R.T;c=P.reshape(-1,3);mid=(c.min(0)+c.max(0))/2;sc=S*.86/(c.max(0)-c.min(0))[[0,2]].max()
    X=(P[...,0]-mid[0])*sc+S/2;Y=S/2-(P[...,2]-mid[2])*sc;Z=P[...,1];img=np.full((S,S,3),225.);zb=np.full((S,S),1e9)
    for i in range(len(P)):
        x,y=X[i],Y[i];A=(x[1]-x[0])*(y[2]-y[0])-(x[2]-x[0])*(y[1]-y[0])
        if A>=0:continue   # facing away
        x0,x1=max(0,int(x.min())),min(S-1,int(x.max())+1);y0,y1=max(0,int(y.min())),min(S-1,int(y.max())+1)
        if x1<x0 or y1<y0:continue
        gx,gy=np.meshgrid(np.arange(x0,x1+1),np.arange(y0,y1+1))
        w1=((gx-x[0])*(y[2]-y[0])-(x[2]-x[0])*(gy-y[0]))/A;w2=((x[1]-x[0])*(gy-y[0])-(gx-x[0])*(y[1]-y[0]))/A;w0=1-w1-w2
        m=(w0>=-1e-3)&(w1>=-1e-3)&(w2>=-1e-3);z=w0*Z[i,0]+w1*Z[i,1]+w2*Z[i,2];m&=z<zb[y0:y1+1,x0:x1+1]
        if not m.any():continue
        u=w0*V[i,0,6]+w1*V[i,1,6]+w2*V[i,2,6];v=1-(w0*V[i,0,7]+w1*V[i,1,7]+w2*V[i,2,7])
        n=w0[...,None]*N[i,0]+w1[...,None]*N[i,1]+w2[...,None]*N[i,2];n/=np.linalg.norm(n,axis=-1,keepdims=True)+1e-9
        L=np.clip(n@np.array([-.45,-.7,.55]),0,1)*.75+.35
        col=tex[np.clip((v*H).astype(int),0,H-1),np.clip((u*W).astype(int),0,W-1)]*L[...,None]
        img[y0:y1+1,x0:x1+1][m]=np.clip(col,0,255)[m];zb[y0:y1+1,x0:x1+1][m]=z[m]
    return img.astype(np.uint8)
H='/home/claude/hat/'
J=[('shell',H+'shell/shell.smd',H+'shell/shell.bmp','b_shell/shell.smd',(180,130,60)),('mask',H+'mask/mask.smd',H+'mask/mask.bmp','b_mask/mask.smd',(0,50,180)),#('pack',H+'pack/pack.smd',H+'pack/pack_rainbow.bmp','b_pack/pack.smd',(180,130,40)),('packu',H+'packu/pack.smd',H+'packu/pack_unique.bmp','b_packu/pack.smd',(180,130,40))]
for n,o,bm,nw,ys in J:
    Image.fromarray(np.vstack([np.hstack([draw(f,bm,y) for y in ys]) for f in(o,nw)])).save(f'cmp_{n}.png')
