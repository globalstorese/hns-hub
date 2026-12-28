import numpy as np,cv2
from PIL import Image,ImageDraw,ImageFont
from rend import vtf
from mdl import M
A='g/materials/models/weapons/v_models/'
NAVY=np.array([17,38,92.]);GOLD=np.array([214,164,52.]);WHITE=np.array([214,212,204.]);SILVER=np.array([172,177,184.])
SS=3
LOGO=None          # a list: anchors and names are not drawn but noted here, for the team sets (team.py)
def mask(size,draw,blur=.7):
    im=Image.new('L',(size[0]*SS,size[1]*SS)); draw(ImageDraw.Draw(im)); m=np.array(im.resize(size,Image.LANCZOS)).astype('f4')/255
    return cv2.GaussianBlur(m,(0,0),blur) if blur else m
def det(img,s=18,g=1.,lo=.45,hi=1.45):
    l=img[...,:3].astype('f4').mean(2)+3; d=l/cv2.GaussianBlur(l,(0,0),s); return np.clip(1+(d-1)*g,lo,hi)
def mix(o,c,m): 
    c=np.broadcast_to(np.asarray(c,'f4'),o.shape); return o*(1-m[...,None])+c*m[...,None]
def isl(model,tex,size):
    m=M('g/models/weapons/'+model); im=np.zeros((size[1],size[0]),'u1')
    for b,mm,t,T in m.meshes:
        if t==tex:
            uv=(m.V['uv'][T.reshape(-1,3)]*np.array(size)*16).round().astype(np.int32)
            for q in uv: cv2.fillConvexPoly(im,q,255,cv2.LINE_8,4)
    return im
def anchor(d,cx,cy,h,rot=0,f=255):
    # ring, stock, shank, arms with flukes
    if LOGO is not None: LOGO.append((cx,cy,h,rot)); return
    import math
    c,s=math.cos(math.radians(rot)),math.sin(math.radians(rot)); R=lambda x,y:((cx+(x*c-y*s)*h)*SS,(cy+(x*s+y*c)*h)*SS)
    L=lambda p,w:d.line([R(*q) for q in p],fill=f,width=max(1,int(w*h*SS)),joint='curve')
    circ=[(.09*math.cos(t/24*math.tau),-.40+.09*math.sin(t/24*math.tau)) for t in range(26)]; L(circ,.055)
    L([(0,-.31),(0,.46)],.095); L([(-.2,-.2),(.2,-.2)],.08)
    arc=[(.36*math.cos(math.radians(t)),.10+.36*math.sin(math.radians(t))) for t in range(12,169,4)]; L(arc,.09)
    for g in (-1,1): d.polygon([R(g*.45,.24),R(g*.40,-.02),R(g*.22,.17)],fill=f)
def font(n): return ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSerif-Bold.ttf',int(n*SS))
def glove():
    im=vtf(A+'arms/ct_base_glove_color.vtf')[...,:3]; S=1024; k=S/700; P=lambda *p:[(x*k*SS,y*k*SS) for x,y in p]
    h=det(im,14,.8,.55,1.3); o=WHITE*h[...,None]*np.ones((S,S,1))
    # navy: fingers from the band and out, on both sides, and the strips between them
    nav=mask((S,S),lambda d:[d.polygon(P(*q),fill=255) for q in (
        [(0,85),(78,85),(78,186),(0,192)],[(60,22),(134,22),(134,152),(68,152)],[(136,0),(205,0),(212,146),(136,146)],[(212,18),(280,18),(284,150),(212,150)],
        [(445,20),(510,20),(512,120),(450,120)],[(505,0),(560,0),(562,122),(508,122)],[(555,28),(612,28),(612,130),(558,130)],[(605,82),(662,82),(662,165),(608,158)],
        [(300,0),(332,0),(334,120),(300,120)],[(356,0),(392,0),(388,120),(352,120)],[(405,0),(445,0),(442,110),(405,110)],[(655,0),(700,0),(700,160),(655,160)],
        [(326,215),(402,205),(402,262),(330,262)],
        [(400,365),(432,365),(432,500),(395,500)],[(440,395),(474,395),(474,520),(440,520)],[(490,440),(524,440),(524,560),(490,560)],[(530,525),(560,525),(560,600),(528,600)])])
    o=mix(o,NAVY*1.0*np.clip(h,.6,1.35)[...,None],nav)
    # gold cords: where the navy ends, the lower hem and the border of the patch
    edge=mask((S,S),lambda d:[d.line(P(*q),fill=255,width=int(5*k*SS)) for q in (
        [(5,192),(78,184)],[(70,154),(134,152)],[(138,148),(212,146)],[(214,152),(284,150)],[(450,121),(512,120)],[(508,123),(560,122)],[(560,131),(612,130)],[(610,160),(658,164)],
        [(20,392),(150,397),(293,390)],[(326,264),(398,262)])])
    hem=mask((S,S),lambda d:[d.line(P(*q),fill=255,width=int(11*k*SS),joint='curve') for q in (
        [(18,512),(90,525),(160,534),(206,538),(222,515),(234,470),(252,445),(276,436),(300,446),(316,475),(328,515),(350,530),(390,538)],[(520,498),(676,498)])])
    for m in (edge,hem): o=mix(o,GOLD*np.clip(h,.7,1.25)[...,None],m)
    # the knuckle guard becomes the anchor patch
    el=[(42,300),(66,281),(150,272),(238,279),(264,298),(262,322),(240,347),(200,358),(140,363),(75,356),(46,334)]
    pat=mask((S,S),lambda d:d.polygon(P(*el),fill=255)); ring=mask((S,S),lambda d:d.line(P(*el,el[0],el[1]),fill=255,width=int(6*k*SS),joint='curve'))
    o=mix(o,NAVY*np.clip(det(im,30,.5,.8,1.2),.8,1.2)[...,None],pat); o=mix(o,GOLD*np.clip(h,.8,1.15)[...,None],ring)
    o=mix(o,GOLD*1.05,mask((S,S),lambda d:anchor(d,152*k,317*k,66*k)))
    # leather pads in the palm: a shade darker
    return np.clip(o,0,255)
def sleeve():
    im=vtf(A+'arms/ct_arms_gign.vtf')[...,:3]; H,W=im.shape[:2]; k=W/700; f=im.astype('f4'); l=f.mean(2)
    y0=int(568*k); sub=l[y0:]; ref=np.median(sub); h=np.clip(sub/ref,.25,1.6)[...,None]; o=f.copy(); n=NAVY*h
    def band(a,b): 
        m=np.zeros(sub.shape,'f4'); m[int(a*k)-y0:int(b*k)-y0]=1; return cv2.GaussianBlur(m,(0,0),1.)
    g=np.clip(h,.5,1.25)
    for a,b in ((775,803),(826,854)): n=mix(n,GOLD*g,band(a,b))
    # gold edge on the strap at the wrist, gold button
    m=mask((W,H),lambda d:[d.line([(x*k*SS,y*k*SS) for x,y in q],fill=255,width=int(5*k*SS)) for q in ([(100,654),(360,654),(470,640),(700,632)],[(100,706),(700,706)],[(100,654),(84,672),(100,706)])]+[d.ellipse([110*k*SS,661*k*SS,149*k*SS,700*k*SS],fill=255)])[y0:]
    n=mix(n,GOLD*g,m); o[y0:]=n; return np.clip(o,0,255)
def knife():
    im=vtf(A+'knife_ct/knife_ct.vtf'); f=im[...,:3].astype('f4'); S=1024; k=S/700; l=f.mean(2); P=lambda *p:[(x*k*SS,y*k*SS) for x,y in p]
    box=lambda x0,y0,x1,y1:mask((S,S),lambda d:d.rectangle([v*k*SS for v in (x0,y0,x1,y1)],fill=255),0)
    d=det(im,25,.35,.8,1.25)[...,None]; o=SILVER*d*np.ones((S,S,1))
    I=isl('v_knife_default_ct','knife_ct',(S,S)); top=np.zeros((S,S),'u1'); top[:int(313*k)]=I[:int(313*k)]
    er=cv2.erode(top,np.ones((3,3)),iterations=5); rim=cv2.GaussianBlur(((cv2.dilate(top,np.ones((3,3)),iterations=2)>0)&(er==0)).astype('f4'),(0,0),1.)
    r2=box(0,0,700,152)+box(0,183,700,313); teeth=box(430,0,640,152)+box(430,183,640,313)
    o=mix(o,np.array([206,210,216.])*d,rim*r2)
    o=mix(o,GOLD*d,rim*teeth)
    o=mix(o,GOLD*d,box(655,0,700,152)+box(655,183,700,335))            # the guard
    for y in (87,247): o=mix(o,GOLD*d,mask((S,S),lambda q:q.line(P((235,y),(430,y)),fill=255,width=int(3.4*k*SS))))
    def txt(y,flip):
        t=Image.new('L',(int(150*k*SS),int(46*k*SS))); q=ImageDraw.Draw(t); q.text((t.size[0]//2,t.size[1]//2),'B E N J I',font=font(31*k),fill=255,anchor='mm')
        if flip: t=t.transpose(Image.FLIP_LEFT_RIGHT)
        x=Image.new('L',(S*SS,S*SS)); x.paste(t,(int(462*k*SS),int((y-23)*k*SS))); return np.array(x.resize((S,S),Image.LANCZOS)).astype('f4')/255
    if LOGO is None:
        for y,fl in ((87,0),(247,1)): o=mix(o,GOLD*.8,txt(y,fl))
    # handle: navy cord with gold rings
    w=det(im,10,.55,.6,1.35)[...,None]; o=mix(o,NAVY*w,box(0,308,700,528))
    for x in (258,350,438,524): o=mix(o,GOLD*w,box(x-5,308,x+5,528))
    o=mix(o,GOLD*w,box(0,308,108,528))
    lo=box(198,528,700,700); o=mix(o,NAVY*d,lo); hl=np.clip((cv2.GaussianBlur(l,(0,0),1.5)-34)/14,0,1)*lo; o=mix(o,GOLD*np.ones((S,S,1)),hl)
    o=mix(o,GOLD*d,mask((S,S),lambda q:q.rounded_rectangle([v*k*SS for v in (414,641,692,692)],radius=26*k*SS,outline=255,width=int(6*k*SS))))
    o=mix(o,GOLD*1.05,mask((S,S),lambda q:anchor(q,555*k,667*k,36*k,90)))
    return np.clip(o,0,255)
def flash():
    im=cv2.resize(vtf(A+'eq_grenades/m84_flashbang_grenade.vtf')[...,:3],(1024,1024),interpolation=cv2.INTER_CUBIC); f=im.astype('f4'); S=1024;k=S/700; l=f.max(2)
    yy,xx=np.mgrid[:S,:S]/k; body=(yy>313)&(xx<497); teal=body&(yy>448)&(yy<563); hexa=(yy>200)&(yy<=313); lev=(yy<=200)&(yy>32)&~((xx>490)&(yy>75)&(yy<105))
    o=f.copy(); h=np.clip(l/64,0,1.5)[...,None]; o=np.where((body|hexa)[...,None],NAVY*1.15*np.clip(h,0,1.3),o)
    o=np.where(teal[...,None],WHITE*np.clip(l/125,0,1.12)[...,None],o); o=np.where(lev[...,None],SILVER*np.clip(l/85,0,1.2)[...,None],o)
    for y in (452,559): m=(abs(yy-y)<6)&body&(l>30); o[m]=GOLD
    tx=(hexa&(yy>262)&(xx>345)&(f.min(2)>95)); o=mix(o,GOLD,cv2.GaussianBlur(tx.astype('f4'),(0,0),.6))
    o=mix(o,NAVY,(mask((S,S),lambda d:[anchor(d,x*k,505*k,17*k) for x in (86,168,250,332,413)])*teal))
    return np.clip(o,0,255)
def smoke():
    im=cv2.resize(vtf(A+'eq_grenades/smoke_grenade.vtf')[...,:3],(1024,1024),interpolation=cv2.INTER_CUBIC); f=im.astype('f4'); S=1024;k=S/700; l=f.max(2)
    yy,xx=np.mgrid[:S,:S]/k; body=(yy>261)&(xx>77); lev=(yy<=261)&(l>38)&((f[...,0]-f[...,2])>14)
    org=((f[...,0]-f[...,2])>45)&body; b=im.copy(); b=cv2.inpaint(b,cv2.dilate(org.astype('u1'),np.ones((5,5))),5,cv2.INPAINT_TELEA).max(2).astype('f4')
    o=np.where(body[...,None],NAVY*1.15*np.clip(b/118,0,1.25)[...,None],f); o=np.where(lev[...,None],SILVER*np.clip(l/95,0,1.2)[...,None],o)
    sh=np.clip(b/118,0,1.1)[...,None]
    for a,c in ((339,358),(606,625)): o=np.where(((yy>=a)&(yy<=c)&body)[...,None],GOLD*sh,o)
    for a,c in ((362,366),(598,602)): o=np.where(((yy>=a)&(yy<=c)&body)[...,None],WHITE*sh,o)
    if LOGO is None: o=mix(o,WHITE,mask((S,S),lambda d:d.text((342*k*SS,548*k*SS),'KAYTOS',font=font(50*k),fill=255,anchor='mm')))
    o=mix(o,GOLD,mask((S,S),lambda d:anchor(d,342*k,445*k,118*k)))
    return np.clip(o,0,255)
ALL=dict(marine_glove=glove,marine_sleeve=sleeve,marine_knife=knife,marine_flash=flash,marine_smoke=smoke)
if __name__=='__main__':
    for n,fn in ALL.items():
        o=fn().astype('u1'); Image.fromarray(o).save(f't/{n}.png')
    c=Image.new('RGB',(2100,1400)); 
    for i,n in enumerate(ALL): im=Image.open(f't/{n}.png'); im=im.resize((700,700) if n!='marine_sleeve' else (350,700)); c.paste(im,(i%3*700,i//3*700))
    c.save('t/sheet.png')
