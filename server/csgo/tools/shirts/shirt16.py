# KAYTOS shirts for CS 1.6: the game's plain jacket player for both teams (same body, same hitboxes), CT blue and T red, dark trousers,
# shield on the chest and big on the back with KAYTOS.XYZ under it. The logos are thrown onto the standing player from behind and
# from the front, so they go over the seams of the picture as they should.
import numpy as np,cv2,os
from PIL import Image,ImageDraw
from gs2s import GS
from gsmdl import make
from paint import crest,word
import p16
SRC='/mnt/user-data/uploads/cstrike/models/player/leet/leet.mdl'; OUT='/home/claude/hns-client/fastdl/public/models/player/'
COL={'ct':('blue',np.array([24,72,214.])),'t':('red',np.array([200,20,31.]))}
def texels(g,t,N=512):
    """for every point of the picture: where it is on the player (standing), which way it looks, how many surfaces use it"""
    P=np.zeros((N,N,3)); Q=np.zeros((N,N,3)); cnt=np.zeros((N,N),int); bone=np.full((N,N),-1)
    for tr in g.tri[t]:
        p=np.array([v[0] for v in tr]); n=np.array([v[1] for v in tr]); u=np.array([v[2] for v in tr])*N; x0,y0=np.floor(u.min(0)-1).astype(int); x1,y1=np.ceil(u.max(0)+1).astype(int); x0,y0=max(x0,0),max(y0,0); x1,y1=min(x1,N-1),min(y1,N-1)
        if x1<x0 or y1<y0: continue
        X,Y=np.meshgrid(np.arange(x0,x1+1)+.5,np.arange(y0,y1+1)+.5); d=(u[1,1]-u[2,1])*(u[0,0]-u[2,0])+(u[2,0]-u[1,0])*(u[0,1]-u[2,1])
        if abs(d)<1e-6: continue
        a=((u[1,1]-u[2,1])*(X-u[2,0])+(u[2,0]-u[1,0])*(Y-u[2,1]))/d; b=((u[2,1]-u[0,1])*(X-u[2,0])+(u[0,0]-u[2,0])*(Y-u[2,1]))/d; c=1-a-b; m=(a>-.04)&(b>-.04)&(c>-.04); s=(a>0)&(b>0)&(c>0)
        W=np.stack([a,b,c],-1); yy,xx=np.nonzero(m); P[y0+yy,x0+xx]=W[yy,xx]@p; Q[y0+yy,x0+xx]=W[yy,xx]@n; bone[y0+yy,x0+xx]=tr[0][3]; yy,xx=np.nonzero(s); cnt[y0+yy,x0+xx]+=1
    return P,Q,cnt,bone
def paste(o,L,cx,cy,h,shade,flip=False):
    im=Image.fromarray(L); im=im.transpose(Image.FLIP_LEFT_RIGHT) if flip else im; w=h*im.width/im.height; l=np.array(im.resize((round(w),round(h)),Image.LANCZOS)).astype(float); x,y=round(cx-l.shape[1]/2),round(cy-l.shape[0]/2)
    r=o[y:y+l.shape[0],x:x+l.shape[1]]; a=l[...,3:]/255; r[:]=r*(1-a)+l[...,:3]*a*shade[y:y+l.shape[0],x:x+l.shape[1],None]
def paint(t,im):
    n,c=COL[t]; f=im.astype('f4'); r,g,b=f[...,0],f[...,1],f[...,2]; l=f.max(2); y,x=np.mgrid[:512,:512]
    cloth=np.clip((g-r-1)/7,0,1)*np.clip((g-b-8)/14,0,1); cloth[:240]=0; cloth=(cloth>.35).astype('u1'); cloth=cv2.morphologyEx(cv2.morphologyEx(cloth,cv2.MORPH_CLOSE,np.ones((9,9))),cv2.MORPH_OPEN,np.ones((3,3)))
    cloth[185:332,328:392]=0; cloth[240:262,100:270]*=(y[240:262,100:270]>248).astype('u1')
    n_,lab,st,_=cv2.connectedComponentsWithStats(cloth); cloth=np.isin(lab,[k for k in range(1,n_) if st[k,4]>60]).astype('f4'); cloth=cv2.GaussianBlur(cloth,(0,0),.7)
    for q in ([(3,262),(140,262),(140,365),(3,365)],): pass
    hi=np.clip(1+(l/np.maximum(cv2.GaussianBlur(l,(0,0),22),8)-1)*1.0,.45,1.55)
    legs=np.zeros((512,512),'f4'); legs[:245,:272]=1; legs[118:250,266:304]=1; skin=(x>268)&(y<166)|(x>280)&(y<172); legs[skin]=0; trous=legs*np.clip((r-b-14)/14,0,1); trous=cv2.GaussianBlur(cv2.morphologyEx(trous,cv2.MORPH_CLOSE,np.ones((5,5))),(0,0),.7)
    o=f*(1-cloth[...,None])+(c*hi[...,None])*cloth[...,None]; o=o*(1-trous[...,None])+(np.array([38,40,46.])*np.clip(hi,.6,1.5)[...,None])*trous[...,None]
    boots=((y>120)&(x>330)&(x<392)&(y<330))|((y>415)&(x>240)); br=boots*np.clip((r-b-10)/10,0,1)*(l<110)*(1-cloth); o=o*(1-br[...,None])+(l*.62)[...,None]*br[...,None]          # boots and holster black
    sh=np.clip(hi,.75,1.2); cr,w=crest(n),word(n); paste(o,cr,442,340,84,sh); paste(o,w,441,393,10.5,sh); paste(o,cr,283,308,27,sh)
    for yy in (372,436,480): pass
    return np.clip(o,0,255).astype('u1')
if __name__=='__main__':
    g=GS(SRC); R=p16.poser(g,'ref_aim_knife',0); c=Image.new('RGB',(4*360+520,1280))
    for i,t in enumerate(('ct','t')):
        a=paint(t,g.tex[0][1]); d=OUT+f'kaytos_{t}1'; os.makedirs(d,exist_ok=True); make(SRC,d+f'/kaytos_{t}1.mdl',{g.tex[0][0].lower():(a,None)},False); h=GS(d+f'/kaytos_{t}1.mdl')
        for k,yaw in enumerate((30,180,330,205)): c.paste(p16.draw(h,R,yaw,360,640),(360*k,640*i))
        c.paste(Image.fromarray(a).resize((512,512)),(1444,640*i+60))
    c.save('/tmp/sh.png')
