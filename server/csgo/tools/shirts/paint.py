import numpy as np,cv2
from PIL import Image,ImageDraw
from rend import vtf
B='g/materials/models/player/custom_player/econ/body/tm_jumpsuit/jumpsuit_'
RED='/mnt/user-data/uploads/75397c8d-image.png'; BLU='/mnt/user-data/uploads/ebb2fc6e-image.png'
POLY=np.array([(937,265),(1074,416),(1504,349),(1480,501),(1519,517),(1462,606),(1439,750),(1499,1002),(1382,1370),(937,1673),(492,1370),(374,1002),(434,750),(369,349),(800,416)],float)
def crest(col):
    a=np.array(Image.open(BLU if col=='blue' else RED).convert('RGB').resize((1932,1932),Image.LANCZOS))
    p=POLY.copy()
    if col=='blue': s=(1383-504)/(1504-369); p=(p-[937,265])*s+[943,290]
    m=Image.new('L',(1932*2,1932*2)); ImageDraw.Draw(m).polygon([tuple(q*2) for q in p],fill=255); m=np.array(m.resize((1932,1932),Image.LANCZOS))
    x0,y0=np.floor(p.min(0)).astype(int); x1,y1=np.ceil(p.max(0)).astype(int)
    return np.dstack([a,m])[y0:y1,x0:x1]
def word(col):
    a=np.array(Image.open(BLU).convert('RGB').resize((1932,1932),Image.LANCZOS)).astype(float)[1455:1680,170:1762]; bg=np.array([11,26,69.]); bg=a[0,0]
    acc=a[..., :].reshape(-1,3); xs=np.arange(a.shape[1])+170
    ref=np.where((xs<1166)[:,None],np.array([255,255,255.]),np.array([61,125,255.]))
    al=np.clip(((a-bg)*(ref-bg)).sum(2)/((ref-bg)**2).sum(1),0,1)
    c=np.where((xs<1166)[:,None],np.array([255,255,255.]),np.array([255,255,255.] )); 
    return np.dstack([np.broadcast_to(c,a.shape),al*255]).astype('u1')
def paste(img,L,cx,cy,w,shade=None,ang=0):
    h=round(L.shape[0]*w/L.shape[1]); l=np.array(Image.fromarray(L).resize((round(w),h),Image.LANCZOS).rotate(ang,expand=True,resample=Image.BICUBIC)).astype(float); h,w=l.shape[:2]
    x=round(cx-w/2);y=round(cy-h/2); al=l[...,3:]/255; r=img[y:y+h,x:x+w]; c=l[...,:3]
    if shade is not None: c=c*shade[y:y+h,x:x+w,None]
    r[:]=r*(1-al)+c*al
S=2048
def up(a): return cv2.resize(a,(S,S),interpolation=cv2.INTER_CUBIC)
def base():
    c=vtf(B+'body_color.vtf')[...,:3].copy(); m2=vtf(B+'body_masks2.vtf'); mk=(m2[...,3]<200).astype('u1'); mk=cv2.dilate(mk,np.ones((13,13)))
    c=cv2.inpaint(c,mk,7,cv2.INPAINT_TELEA); return c,mk
def shirt(col,cx=None):
    c,mk=base(); f=c.astype('f4'); r,g,b=f[...,0],f[...,1],f[...,2]
    lum=f.max(2); sat=(lum-f.min(2))/(lum+1)
    cloth=np.clip((sat-.45)/.2,0,1)*(r>b*1.4)*(r>g)       # orange cloth
    H=np.zeros((1024,1024),'f4'); H[512:,:900]=1
    m1=vtf(B+'body_masks1.vtf')[...,3]; panel=((m1>140)).astype('f4')         # shiny panels = front, back, hood
    panel=cv2.dilate(panel,np.ones((5,5)))
    cloth=np.maximum(cloth,panel); cloth=cv2.GaussianBlur(cloth,(0,0),1)
    # shading: brightness against its surroundings, panels and sleeves on one level
    hi=lum/np.maximum(cv2.GaussianBlur(lum,(0,0),45),8); hi=np.clip(1+(hi-1)*1.35,.4,1.5)
    T=np.array([25,74,214.]) if col=='blue' else np.array([198,20,31.])
    out=T*hi[...,None]
    o=f*(1-cloth[...,None])+out*cloth[...,None]
    o=up(np.clip(o,0,255)); sh=np.clip(up(hi),.6,1.25)
    return o,sh,mk
def finish(col):
    o,sh,mk=shirt(col); k=S/800
    cr,w=crest(col),word(col)
    paste(o,cr,551*k,583*k,184*k,sh*.98); paste(o,w,551*k,717*k,212*k,sh*.98)
    paste(o,cr,252*k,466*k,46*k,sh)
    for x in(111,654): paste(o,cr,x*k,268*k,54*k,sh)
    return np.clip(o,0,255).astype('u1')
def pants(col):
    a=vtf(B+'pants_color.vtf').astype('f4'); f=a[...,:3]; lum=f.max(2); hi=lum/np.maximum(cv2.GaussianBlur(lum,(0,0),40),8); hi=np.clip(hi,.5,1.5)
    o=np.array([34,36,42.])*hi[...,None]; yy=np.arange(1024)[:,None,None]
    boot=(yy>785); g=f.mean(2,keepdims=True)*.45; o=np.where(boot,np.repeat(g,3,2),o)
    return np.clip(o,0,255).astype('u1')
def rgba(a): return np.dstack([a,np.full(a.shape[:2],255,'u1')])
if __name__=='__main__':
    from rend import *
    w,h=380,640; Sx=Image.new('RGB',(w*4,h*2))
    for i,(col,v) in enumerate((('blue','b'),('red','a'))):
        b=finish(col); p=pants(col); Image.fromarray(b).save(f'body_{col}.png'); Image.fromarray(p).save(f'pants_{col}.png')
        m=M('g/models/player/custom_player/legacy/tm_jumpsuit_variant'+v); ov={'jumpsuit_body':rgba(b),'jumpsuit_pants':rgba(p)}
        for j,y in enumerate((180,0,215,35)): Sx.paste(render(m,y,w,h,ov),(j*w,i*h))
    Sx.save('look.png')
