import numpy as np,ctypes,os,re,glob
from PIL import Image,ImageDraw
from srctools.vtf import VTF
from mdl import M
C=ctypes.CDLL('./r.so'); fp=ctypes.POINTER(ctypes.c_float)
low={p[2:].lower():p for p in []}
F={os.path.relpath(p,'g').lower():p for p in glob.glob('g/**/*',recursive=True) if os.path.isfile(p)}
def vtf(p):
    with open(p,'rb') as f:
        v=VTF.read(f); fr=v.get(); fr.load(); return np.array(fr.to_PIL().convert('RGBA'))
def vmt(m,name):
    for c in ['']+m.cd:
        k=('materials/'+(c+name).replace('\\','/')+'.vmt').lower().replace('//','/')
        if k in F: return F[k]
_c={}
def tex(m,name):
    p=vmt(m,name)
    if not p: return None
    if p in _c: return _c[p]
    t=open(p,errors='ignore').read(); g=re.search(r'"?\$basetexture"?\s+"?([^"\s]+)',t,re.I); q=g and F.get(('materials/'+g[1].replace('\\','/')+'.vtf').lower().replace('.vtf.vtf','.vtf'))
    _c[p]=vtf(q) if q else None; return _c[p]
def render(m,yaw,W=360,H=640,over={},ss=2,z=(-1,78),cx=0,skip=(2,3,4,5)):
    W*=ss;H*=ss; a=np.radians(yaw); V=m.V; p=V['p'][:,[2,0,1]];n=V['nr'][:,[2,0,1]]
    f=np.array([np.cos(a),np.sin(a),0]); r=np.array([-np.sin(a),np.cos(a),0]) # camera looks along -f; right = r
    s=H/(z[1]-z[0]); P=np.stack([W/2+(p@r-cx)*s,H-(p[:,2]-z[0])*s,p@f],1).astype('f4'); N=np.stack([n@r,n[:,2],n@f],1).astype('f4'); U=V['uv'].astype('f4').copy()
    P=np.ascontiguousarray(P);N=np.ascontiguousarray(N);U=np.ascontiguousarray(U)
    zb=np.full(W*H,-1e9,'f4'); im=np.tile(np.array([96,100,108],'f4'),W*H); L=np.array([.35,.55,.76],'f4')
    for b,mm,t,T in m.meshes:
        if b in skip: continue
        x=over.get(t); x=tex(m,t) if x is None else x
        if x is None: x=np.full((4,4,4),(150,120,100,255),'u1')
        x=np.ascontiguousarray(x); T=np.ascontiguousarray(T.astype('i4'))
        C.draw(W,H,zb.ctypes.data_as(fp),im.ctypes.data_as(fp),len(T),T.ctypes.data_as(ctypes.POINTER(ctypes.c_int)),P.ctypes.data_as(fp),N.ctypes.data_as(fp),U.ctypes.data_as(fp),x.ctypes.data_as(ctypes.POINTER(ctypes.c_ubyte)),x.shape[1],x.shape[0],L.ctypes.data_as(fp),0)
    return Image.fromarray(np.clip(im.reshape(H,W,3),0,255).astype('u1')).resize((W//ss,H//ss),Image.LANCZOS)
