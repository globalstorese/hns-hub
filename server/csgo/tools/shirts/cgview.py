# CS:GO viewmodel in its rest pose, seen from the eye, with the arms put on by bone name
import struct,numpy as np,ctypes
from PIL import Image
from mdl import M
import fa,rend
from rend import C,fp
def bones(m):
    d=m.d; I=lambda o,k=1:struct.unpack_from('<%di'%k,d,o); nb,bo=I(156,2); L=[];N=[];P=[]
    for b in range(nb):
        q=bo+216*b; N.append(d[q+I(q)[0]:].split(b'\0')[0].decode()); x=np.c_[fa.qm(np.array(struct.unpack_from('<4f',d,q+44))),struct.unpack_from('<3f',d,q+32)]; p=I(q+4)[0]
        if p>=0: w=L[p]; x=np.c_[w[:,:3]@x[:,:3],w[:,:3]@x[:,3]+w[:,3]]
        L.append(x); P.append(np.array(struct.unpack_from('<12f',d,q+96)).reshape(3,4))
    return N,L,P
RZ=np.array([[0,1,0],[-1,0,0],[0,0,1.]])
def skin(m,N,L,P):
    V=m.V; X=np.zeros((len(V),3)); Q=np.zeros((len(V),3))
    for k in range(3):
        w=V['w'][:,k]*(V['n']>k); b=V['b'][:,k]
        for j in np.unique(b[w>0]):
            i=(b==j)&(w>0); A=L[j][:,:3]@P[j][:,:3]; t=L[j][:,:3]@P[j][:,3]+L[j][:,3]; X[i]+=w[i,None]*(V['p'][i]@A.T+t); Q[i]+=w[i,None]*(V['nr'][i]@A.T)
    return X,Q
def halves(m,T):
    """corners whose picture is shown mirrored, apart from the others"""
    p=m.V['p'][T]; u=m.V['uv'][T]; e1,e2=p[:,1]-p[:,0],p[:,2]-p[:,0]; a,b=u[:,1]-u[:,0],u[:,2]-u[:,0]; det=a[:,0]*b[:,1]-a[:,1]*b[:,0]
    # winding is clockwise seen from outside in all of these models, v goes down: det > 0 = shown as painted
    return ((False,T[det>=0]),(True,T[det<0]))
def scene(items,fov=60,w=640,h=360,ss=2,bg=(70,76,86),off=(0,0,0),light=(.35,.55,.76)):
    f=h*4/3/2/np.tan(np.radians(fov/2))*ss; wd,ht=w*ss,h*ss; zb=np.full(wd*ht,-1e9,'f4'); im=np.tile(np.array(bg,'f4'),wd*ht) if not isinstance(bg,np.ndarray) else bg.astype('f4').reshape(-1).copy(); L=np.array(light,'f4')
    for m,X,N,tex in items:
        X=X+np.array(off); x=np.maximum(X[:,0],.5); P=np.stack([wd/2-X[:,1]/x*f,ht/2-X[:,2]/x*f,-X[:,0]],1).astype('f4').copy(); n=np.stack([-N[:,1],N[:,2],-N[:,0]],1).astype('f4').copy(); U=m.V['uv'].astype('f4').copy()
        for _,_,t,T in m.meshes:
            T=T[(X[T][:,:,0]>.6).all(1)]
            if not len(T): continue
            for flip,T in halves(m,T):
             if not len(T): continue
             a=tex[t+'_m'] if flip and t+'_m' in tex else tex[t]; a=np.ascontiguousarray(a if a.shape[2]==4 else np.dstack([a,np.full(a.shape[:2],255,'u1')])); T=np.ascontiguousarray(T.astype('i4'))
             C.draw(wd,ht,zb.ctypes.data_as(fp),im.ctypes.data_as(fp),len(T),T.ctypes.data_as(ctypes.POINTER(ctypes.c_int)),P.ctypes.data_as(fp),n.ctypes.data_as(fp),U.ctypes.data_as(fp),a.ctypes.data_as(ctypes.POINTER(ctypes.c_ubyte)),a.shape[1],a.shape[0],L.ctypes.data_as(fp),0)
    return Image.fromarray(np.clip(im.reshape(ht,wd,3),0,255).astype('u1')).resize((w,h),Image.LANCZOS)
POSE={}
def place(w,N,L,W):
    d=w.d; I=lambda o:struct.unpack_from('<i',d,o)[0]; bo=I(160); R=[]
    for b,n in enumerate(N):
        if n in W: R.append(W[n]); continue
        q=bo+216*b; x=np.c_[fa.qm(np.array(struct.unpack_from('<4f',d,q+44))),struct.unpack_from('<3f',d,q+32)]; p=R[I(q+4)]; R.append(np.c_[p[:,:3]@x[:,:3],p[:,:3]@x[:,3]+p[:,3]])
    return R
for _n in ('v_eq_flashbang','v_eq_smokegrenade'): POSE[_n]=fa.frame(open(f'g/models/weapons/{_n}.mdl','rb').read(),open(f'g/models/weapons/{_n}.ani','rb').read(),0)[0]
import knifepose; POSE['v_knife_default_ct']=knifepose.pose()[0]
def cg(model,tw,tg,ts,shift=(5,0,-1),**k):
    w=M('g/models/weapons/'+model); a=M('g/models/weapons/ct_arms_gign'); N,L,P=bones(w); L=place(w,N,L,POSE[model]); X,Q=skin(w,N,L,P); D=dict(zip(N,L)); n,l,p=bones(a); miss=[]
    d=a.d; I=lambda o:struct.unpack_from('<i',d,o)[0]; bo=I(160)
    for b in range(len(n)):
        if n[b] in D: l[b]=D[n[b]]
        else:
            miss.append(n[b]); q=bo+216*b; pa=I(q+4); x=np.c_[fa.qm(np.array(struct.unpack_from('<4f',d,q+44))),struct.unpack_from('<3f',d,q+32)]; ww=l[pa]; l[b]=np.c_[ww[:,:3]@x[:,:3],ww[:,:3]@x[:,3]+ww[:,3]]
    Y,R=skin(a,n,l,p); return scene([(w,X,Q,{w.meshes[0][2]:tw}),(a,Y,R,{a.meshes[0][2]:tg[0],a.meshes[0][2]+'_m':tg[1],a.meshes[1][2]:ts[0],a.meshes[1][2]+'_m':ts[1]})],**k)
