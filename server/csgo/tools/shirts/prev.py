import numpy as np
from PIL import Image
from mdl import M
import rend,ctypes
C=rend.C;fp=rend.fp
def draw(model,over,R,W,H,c,s,ss=3):
    m=M(model); W*=ss;H*=ss; p=m.V['p']@R.T; n=m.V['nr']@R.T; P=np.stack([W/2+(p[:,0]-c[0])*s*ss,H/2-(p[:,1]-c[1])*s*ss,p[:,2]],1).astype('f4').copy(); N=n.astype('f4').copy(); U=m.V['uv'].astype('f4').copy()
    zb=np.full(W*H,-1e9,'f4'); im=np.tile(np.array([70,74,82],'f4'),W*H); L=np.array([.35,.55,.76],'f4')
    for b,mm,t,T in m.meshes:
        x=np.ascontiguousarray(over[t]); T=np.ascontiguousarray(T.astype('i4'))
        C.draw(W,H,zb.ctypes.data_as(fp),im.ctypes.data_as(fp),len(T),T.ctypes.data_as(ctypes.POINTER(ctypes.c_int)),P.ctypes.data_as(fp),N.ctypes.data_as(fp),U.ctypes.data_as(fp),x.ctypes.data_as(ctypes.POINTER(ctypes.c_ubyte)),x.shape[1],x.shape[0],L.ctypes.data_as(fp),0)
    return Image.fromarray(np.clip(im.reshape(H,W,3),0,255).astype('u1')).resize((W//ss,H//ss),Image.LANCZOS)
t=lambda n:np.dstack([np.array(Image.open(f't/marine_{n}.png').convert('RGB')),np.full(Image.open(f't/marine_{n}.png').size[::-1],255,'u1')])
g='g/models/weapons/'; Mx=lambda *r:np.array(r,float)
top=Mx([1,0,0],[0,1,0],[0,0,1]); bot=Mx([-1,0,0],[0,1,0],[0,0,-1])
c=Image.new('RGB',(1500,1500)); ov={'ct_fbi_glove':t('glove'),'ct_arms_gign':t('sleeve')}
c.paste(draw(g+'ct_arms_gign',ov,top,1500,480,(0,7),25),(0,0)); c.paste(draw(g+'ct_arms_gign',ov,bot,1500,480,(0,7),25),(0,480))
k={'knife_ct':t('knife')}
for i,R in enumerate((Mx([0,0,1],[0,1,0],[-1,0,0]),Mx([0,0,1],[0,-1,0],[1,0,0]))): c.paste(draw(g+'v_knife_default_ct',k,R,750,260,(2.7,0),46),(i*750,960))
for i,(n,x) in enumerate((('v_eq_flashbang','flash'),('v_eq_smokegrenade','smoke'))):
    m=M(g+n); mid=(m.V['p'].min(0)+m.V['p'].max(0))/2
    for j,R in enumerate((Mx([0,1,0],[0,0,1],[1,0,0]),Mx([0,-1,0],[0,0,1],[-1,0,0]))): c.paste(draw(g+n,{m.meshes[0][2]:t(x)},R,375,280,(R@mid)[:2],42),((i*2+j)*375,1220))
c.save('t/prev.png')
