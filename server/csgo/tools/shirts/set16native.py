# the team sets for CS 1.6 itself (the pictures come from team.py)
import numpy as np,os
from PIL import Image
from gsmdl import make
from gs2s import GS
from rend import C,fp
import ctypes
SRC='/home/claude/hns-client/web/files/skins/mariner/'; OUT='/home/claude/hns-client/fastdl/public/models/kaytos/'
pic=lambda t,p,n,s:np.array(Image.open(f't/team/{t}_{p}_{n}.png').convert('RGB').resize(s,Image.LANCZOS))
def pics(t,k):
    two=lambda n,s:(pic(t,'o',n,s),pic(t,'m',n,s)); R={'view_glove.bmp':two('glove',(256,128)),'view_skin.bmp':two('skin',(256,256)),'view_finger.bmp':two('finger',(128,128))}
    if k=='knife': a=pic(t,'o','knife',(512,512)).copy(); a[:140]=pic(t,'m','knife',(512,512))[:140]; R['knifeskin.bmp']=(a,None)          # the side of the blade that one sees
    else:
        w='flash' if k=='flashbang' else 'smoke'; R[w+'_body.bmp']=two(w+'_body',(256,256))
        for x,s in (('top',(128,64)),('spoon',(128,128))): R[f'{w}_{x}.bmp']=(pic(t,'m',f'{w}_{x}',s),None)
    return R
def view(f,seq_mirror,w=800,h=450,ss=2,fov=90,seq='idle',fr=0):
    g=GS(f,mirror=seq_mirror); Q=g.pose(seq,fr); inv=[(r[:,:3].T,r[:,3]) for r in g.W]; X=lambda p,b,k: (Q[b][:,:3]@(inv[b][0]@(np.array(p)-(inv[b][1] if k else 0))))+(Q[b][:,3] if k else 0)
    g.tri={t:[[(X(v[0],v[3],1),X(v[1],v[3],0),v[2],v[3]) for v in q] for q in L] for t,L in g.tri.items()}; fo=h*4/3/2/np.tan(np.radians(fov/2))*ss; W,H=w*ss,h*ss; zb=np.full(W*H,-1e9,'f4'); im=np.tile(np.array((58,62,70),'f4'),W*H); L=np.array((.35,.55,.76),'f4')
    for t,tr in g.tri.items():
        P=np.array([[v[0] for v in q] for q in tr]).reshape(-1,3); N=np.array([[v[1] for v in q] for q in tr]).reshape(-1,3); UV=np.array([[v[2] for v in q] for q in tr],'f4').reshape(-1,2)
        x=np.maximum(P[:,0],.5); S=np.stack([W/2-P[:,1]/x*fo,H/2-P[:,2]/x*fo,-P[:,0]],1).astype('f4').copy(); n=np.stack([-N[:,1],N[:,2],-N[:,0]],1).astype('f4').copy(); F=np.arange(len(P),dtype='i4').reshape(-1,3); F=np.ascontiguousarray(F[(P[F][:,:,0]>.6).all(1)])
        a=np.ascontiguousarray(np.dstack([g.tex[t][1],np.full(g.tex[t][1].shape[:2],255,'u1')])); UV=UV.copy()
        if len(F): C.draw(W,H,zb.ctypes.data_as(fp),im.ctypes.data_as(fp),len(F),F.ctypes.data_as(ctypes.POINTER(ctypes.c_int)),S.ctypes.data_as(fp),n.ctypes.data_as(fp),UV.ctypes.data_as(fp),a.ctypes.data_as(ctypes.POINTER(ctypes.c_ubyte)),a.shape[1],a.shape[0],L.ctypes.data_as(fp),0)
    return Image.fromarray(np.clip(im.reshape(H,W,3),0,255).astype('u1')).resize((w,h),Image.LANCZOS)
if __name__=='__main__':
    os.makedirs(OUT,exist_ok=True); sh=Image.new('RGB',(2400,900))
    for i,t in enumerate(('ct','t')):
        for j,(k,s) in enumerate((('knife','v_knife'),('flashbang','v_flashbang'),('smokegrenade','v_smokegrenade'))):
            o=OUT+f'v_{k}_{t}1.mdl'; print(t,k,make(SRC+s+'.mdl',o,pics(t,k),k!='knife'),os.path.getsize(o)); sh.paste(view(o,k!='knife'),(800*j,450*i))
    sh.save('/tmp/n16.png')
