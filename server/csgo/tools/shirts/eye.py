# reads a finished viewmodel (bones, animations, corners) as the game does and draws it from the player's eye
import struct,numpy as np,ctypes,sys
from PIL import Image
from mdl import M
import rend
from rend import C,fp,vtf
from gs2s import ang
ROOT='/home/claude/hns-client/fastdl/public/csgo/'
class E(M):
    def __init__(s,p):
        super().__init__(p); d=s.d; I=s.I=lambda o,k=1:struct.unpack_from('<%di'%k,d,o); z=s.z=lambda o:d[o:d.index(b'\0',o)].decode('latin1')
        nb,bo=I(156,2); s.nb=nb; s.par=[I(bo+216*b+4)[0] for b in range(nb)]; s.bn=[z(bo+216*b+I(bo+216*b)[0]) for b in range(nb)]
        F=lambda o,k:np.array(struct.unpack_from('<%df'%k,d,o)); s.pos=[F(bo+216*b+32,3) for b in range(nb)]; s.rot=[F(bo+216*b+60,3) for b in range(nb)]; s.ps=[F(bo+216*b+72,3) for b in range(nb)]; s.rs=[F(bo+216*b+84,3) for b in range(nb)]; s.p2b=[F(bo+216*b+96,12).reshape(3,4) for b in range(nb)]
    def pose(s,seq,fr):
        d,I=s.d,s.I; q=I(192)[0]+212*seq; a=struct.unpack_from('<h',d,q+I(q+60)[0])[0]; o=I(184)[0]+100*a; n=I(o+16)[0]; fr=min(fr,n-1); pos=[p.copy() for p in s.pos]; rot=[p.copy() for p in s.rot]; p=o+I(o+56)[0]
        def val(b,off):
            if off==0: return 0
            e=b+off; k=fr
            while d[e+1]<=k: k-=d[e+1]; e+=2+2*d[e]
            return struct.unpack_from('<h',d,e+2+2*min(k,d[e]-1))[0]
        while 1:
            b,f,nx=struct.unpack_from('<2Bh',d,p); r=p+4
            if f&8: rot[b]=rot[b]+[val(r,x)*s.rs[b][j] for j,x in enumerate(struct.unpack_from('<3h',d,r))]; r+=6
            if f&4: pos[b]=pos[b]+[val(r,x)*s.ps[b][j] for j,x in enumerate(struct.unpack_from('<3h',d,r))]
            if not nx: break
            p+=nx
        W=[]
        for b in range(s.nb):
            m=np.c_[ang(rot[b]),pos[b]]
            if s.par[b]>=0: w=W[s.par[b]]; m=np.c_[w[:,:3]@m[:,:3],w[:,:3]@m[:,3]+w[:,3]]
            W.append(m)
        return s.z(q+I(q+4)[0]),W
def draw(e,W,fovh43,off=(0,0,0),w=640,h=360,ss=2,bg=(70,76,86)):
    f=(w*0+h*4/3)/2/np.tan(np.radians(fovh43/2))*ss; V=e.V; X=np.zeros((len(V),3)); N=np.zeros((len(V),3)); b0=V['b'][:,0]
    for b in range(e.nb):
        i=b0==b
        if i.any(): A=W[b][:,:3]@e.p2b[b][:,:3]; t=W[b][:,:3]@e.p2b[b][:,3]+W[b][:,3]; X[i]=V['p'][i]@A.T+t; N[i]=V['nr'][i]@A.T
    X=X-np.array(off); x=np.maximum(X[:,0],.5); wd,ht=w*ss,h*ss
    P=np.stack([wd/2-X[:,1]/x*f,ht/2-X[:,2]/x*f,-X[:,0]],1).astype('f4').copy(); n=np.stack([-N[:,1],N[:,2],-N[:,0]],1).astype('f4').copy(); U=V['uv'].astype('f4').copy()
    zb=np.full(wd*ht,-1e9,'f4'); im=np.tile(np.array(bg,'f4'),wd*ht); L=np.array([.35,.55,.76],'f4')
    for _,_,t,T in e.meshes:
        T=T[(X[T][:,:,0]>.6).all(1)]
        if not len(T): continue
        a=np.ascontiguousarray(vtf(ROOT+'materials/models/player/kaytos/'+t+'.vtf')); T=np.ascontiguousarray(T.astype('i4'))
        C.draw(wd,ht,zb.ctypes.data_as(fp),im.ctypes.data_as(fp),len(T),T.ctypes.data_as(ctypes.POINTER(ctypes.c_int)),P.ctypes.data_as(fp),n.ctypes.data_as(fp),U.ctypes.data_as(fp),a.ctypes.data_as(ctypes.POINTER(ctypes.c_ubyte)),a.shape[1],a.shape[0],L.ctypes.data_as(fp),0)
    return Image.fromarray(np.clip(im.reshape(ht,wd,3),0,255).astype('u1')).resize((w,h),Image.LANCZOS)
if __name__=='__main__':
    c=Image.new('RGB',(1920,1440))
    for r,(k,base,sh) in enumerate((('rk',(7.5,0,-1),((1,30,),(3,8),(9,14))),('rf',(6.5,0,-1),((0,5),(1,20),(3,10))))):
        e=E(ROOT+f'models/weapons/kaytos/{k}111_'+('v4' if k=='rk' else 'v5'))
        for i,(s,f) in enumerate(sh):
            n,W=e.pose(s,f); print(k,n)
            c.paste(draw(e,W,90,(base[0],0,0)),(i*640,r*720)); c.paste(draw(e,W,60),(i*640,r*720+360))
    c.save('t/eye.png')
