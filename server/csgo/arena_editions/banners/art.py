# banners and stadium pictures in the colours of the shirts
import sys; sys.path.insert(0,'/home/claude/shirt')
import os; os.chdir('/home/claude/shirt')
import numpy as np,cv2
from PIL import Image,ImageDraw
from paint import crest,word
O='/home/claude/banner/'
TEAM={'ct':('blue',np.array([22,68,205.])),'t':('red',np.array([196,20,30.]))}
W,H=1024,2048
V=300                                              # how high the point at the bottom is
rng=np.random.default_rng(4)
def shape(inset):                                  # a gonfalon: straight sides, one point down
    a=inset; k=a*1.25
    return [(a,a),(W-a,a),(W-a,H-V-a*.55),(W/2,H-k),(a,H-V-a*.55)]
def mask(p,ss=2):
    m=Image.new('L',(W*ss,H*ss)); ImageDraw.Draw(m).polygon([(x*ss,y*ss) for x,y in p],fill=255); return np.array(m.resize((W,H),Image.LANCZOS))/255.
def paste(o,L,cx,cy,w):
    h=round(L.shape[0]*w/L.shape[1]); l=np.array(Image.fromarray(L).resize((round(w),h),Image.LANCZOS)).astype(float); x,y=round(cx-w/2),round(cy-h/2); al=l[...,3:]/255; o[y:y+h,x:x+l.shape[1]]=o[y:y+h,x:x+l.shape[1]]*(1-al)+l[...,:3]*al
WH=np.array([234,236,239.]); GO=np.array([205,160,62.])
def banner(t):
    n,c=TEAM[t]; o=np.ones((H,W,3))*c*.92
    def band(a,b,col):
        m=(mask(shape(a))-mask(shape(b)))[...,None]; o[:]=o*(1-m)+col*m
    band(0,26,GO); band(56,92,WH); band(108,120,WH)
    # stripes over the chest, as on the sleeves
    inner=mask(shape(120))[...,None]
    s=np.zeros((H,W)); 
    for y0,h in((1230,58),(1312,26)):
        I=Image.new('L',(W,H)); ImageDraw.Draw(I).polygon([(0,y0-0),(W/2,y0+190),(W,y0),(W,y0+h),(W/2,y0+190+h),(0,y0+h)],fill=255); s=np.maximum(s,np.array(I)/255.)
    s=(s[...,None]*inner); o=o*(1-s)+WH*s
    cr=crest(n)
    # a thin white line around the shield so that it stands out on its own colour
    al=np.pad(cr[...,3],60); fat=cv2.GaussianBlur(cv2.dilate(al,cv2.getStructuringElement(cv2.MORPH_ELLIPSE,(61,61))),(0,0),3); ring=np.dstack([np.broadcast_to(WH,al.shape+(3,)),fat]).astype('u1')
    k=600/cr.shape[1]; paste(o,ring,W/2,660,ring.shape[1]*k); paste(o,cr,W/2,660,600)
    paste(o,word(n),W/2,1130,640)
    # cloth: weave, folds
    yy,xx=np.mgrid[0:H,0:W]; f=1+.055*np.sin(xx/W*2*np.pi*3.5+.6+.35*np.sin(yy/420.))+.035*np.sin(xx/W*2*np.pi*8+1.7)*(yy/H); weave=1+.03*(np.sin(xx*np.pi/2)*np.sin(yy*np.pi/2)); noise=1+cv2.GaussianBlur(rng.normal(0,1,(H,W)).astype('f4'),(0,0),2.2)*.09
    o=o*(f*weave*noise)[...,None]; top=np.clip(yy/70.,.55,1)[...,None]
    return np.clip(o*top,0,255).astype('u1')
def tinted(png,c,lo,hi,gain=1.,size=None):
    a=np.array(Image.open('/home/claude/preview/stadium/tex/stadium_'+png).convert('RGBA')).astype(float); l=a[...,:3].mean(2); l=l/np.average(l,weights=a[...,3]+1e-3); l=np.clip(1+(l-1)*gain,lo,hi)
    r=np.clip(c*l[...,None],0,255); return np.dstack([r,a[...,3]]).astype('u1')
if __name__=='__main__':
    for t,(n,c) in TEAM.items():
        Image.fromarray(banner(t)).resize((512,1024),Image.LANCZOS).save(O+f'banner_{t}.png')
        Image.fromarray(tinted('brick_hr_brick_vertigo_hr_brick_white_01.png',c*.74+4,.35,1.4,1.5)).convert('RGB').save(O+f'brick_{n}.png')
        Image.fromarray(tinted('concrete_hr_c_hr_concrete_wall_painted_001_color.png',c,.6,1.3)).convert('RGB').save(O+f'pan_{n}.png')
        Image.fromarray(tinted('concrete_hr_c_hr_concrete_wall_painted_001_color.png',WH*.93,.7,1.1)).convert('RGB').save(O+f'paint_{n}.png')
        s=tinted('kaytos_seats.png',c*1.08,.25,1.3); Image.fromarray(s).save(O+f'seats_{n}.png')
    g=np.ones((32,32,3))*GO; g[:]*=np.linspace(1.15,.6,32)[:,None,None]; Image.fromarray(np.clip(g,0,255).astype('u1')).save(O+'banner_rod.png')
    L=[Image.open(O+x).convert('RGB') for x in('banner_ct.png','banner_t.png','brick_blue.png','brick_red.png','seats_blue.png')]; c=Image.new('RGB',(1700,1024),(128,)*3); x=0
    for i in L: c.paste(i,(x,0)); x+=i.width if i.width==512 and i.height==1024 else 200
    c.save(O+'sheet.png')
