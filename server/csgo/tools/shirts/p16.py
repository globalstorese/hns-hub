import sys,struct,ctypes,numpy as np
from PIL import Image,ImageDraw
from gs2s import GS
from rend import C,fp
def poser(g,seq,fr):
    Q=g.pose(seq,fr); R={}
    for t,L in g.tri.items():
        P=np.array([[v[0] for v in q] for q in L]).reshape(-1,3); N=np.array([[v[1] for v in q] for q in L]).reshape(-1,3); UV=np.array([[v[2] for v in q] for q in L],'f4').reshape(-1,2); B=np.array([[v[3] for v in q] for q in L]).reshape(-1); X=np.zeros_like(P); M=np.zeros_like(N)
        for b in np.unique(B): i=B==b; r=g.W[b]; l=(P[i]-r[:,3])@r[:,:3]; X[i]=l@Q[b][:,:3].T+Q[b][:,3]; M[i]=(N[i]@r[:,:3])@Q[b][:,:3].T
        R[t]=(X,M,UV)
    return R
def draw(g,R,yaw,w=360,h=640,ss=2,tex={},bg=(96,100,108),z=(-38,40)):
    a=np.radians(yaw); f=np.array([np.cos(a),np.sin(a),0]); r=np.array([-np.sin(a),np.cos(a),0]); W,H=w*ss,h*ss; s=H/(z[1]-z[0]); zb=np.full(W*H,-1e9,'f4'); im=np.tile(np.array(bg,'f4'),W*H); L=np.array((.35,.55,.76),'f4')
    for t,(P,N,UV) in R.items():
        S=np.stack([W/2+(P@r)*s,H-(P[:,2]-z[0])*s,P@f],1).astype('f4').copy(); n=np.stack([N@r,N[:,2],N@f],1).astype('f4').copy(); F=np.ascontiguousarray(np.arange(len(P),dtype='i4').reshape(-1,3)); x=tex.get(t,g.tex[t][1]); x=np.ascontiguousarray(np.dstack([x,np.full(x.shape[:2],255,'u1')])); UV=UV.copy()
        C.draw(W,H,zb.ctypes.data_as(fp),im.ctypes.data_as(fp),len(F),F.ctypes.data_as(ctypes.POINTER(ctypes.c_int)),S.ctypes.data_as(fp),n.ctypes.data_as(fp),UV.ctypes.data_as(fp),x.ctypes.data_as(ctypes.POINTER(ctypes.c_ubyte)),x.shape[1],x.shape[0],L.ctypes.data_as(fp),0)
    return Image.fromarray(np.clip(im.reshape(H,W,3),0,255).astype('u1')).resize((w,h),Image.LANCZOS)
if __name__=='__main__':
    B='/mnt/user-data/uploads/cstrike/models/player/'; names=('urban','gign','leet','terror','guerilla','sas'); c=Image.new('RGB',(6*300,2*500+300))
    for i,n in enumerate(names):
        g=GS(B+f'{n}/{n}.mdl'); s=[g.d[g.si+176*k:g.si+176*k+32].split(b'\0')[0].decode() for k in range(g.nseq)]
        if i==0: print(s[:12],[x for x in s if 'knife' in x])
        R=poser(g,'ref_aim_knife' if 'ref_aim_knife' in s else s[1],0)
        for k,y in enumerate((0,180)): c.paste(draw(g,R,y,300,500),(300*i,500*k))
        c.paste(Image.fromarray(g.tex[0][1]).resize((300,300)),(300*i,1000))
    c.save('/tmp/pl.png')
