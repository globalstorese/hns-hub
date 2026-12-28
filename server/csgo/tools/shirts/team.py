# the sets in the colours of the shirts: CT blue, T red, black gloves, white stripes, the KAYTOS shield. CS:GO models and the 1.6 ones
import numpy as np,cv2,os
from PIL import Image
import marine
from marine import mix,mask,SS,det
from paint import crest,word
from gs2s import GS
TEAM={'ct':('blue',np.array([22,68,205.])),'t':('red',np.array([196,20,30.]))}
W=np.array([236,238,240.]);K=np.array([34,36,41.])
def paste(o,L,cx,cy,h,rot=0,flip=False,shade=None,a=1.):
    L=Image.fromarray(L); L=L.transpose(Image.FLIP_LEFT_RIGHT) if flip else L
    w=h*L.width/L.height; l=np.array(L.resize((max(1,round(w)),max(1,round(h))),Image.LANCZOS).rotate(rot,expand=True,resample=Image.BICUBIC)).astype(float); H,Wd=l.shape[:2]
    x,y=round(cx-Wd/2),round(cy-H/2); x0,y0=max(0,x),max(0,y); x1,y1=min(o.shape[1],x+Wd),min(o.shape[0],y+H); l=l[y0-y:y1-y,x0-x:x1-x]; al=l[...,3:]/255*a; c=l[...,:3]
    o[y0:y1,x0:x1]=o[y0:y1,x0:x1]*(1-al)+c*al
def tint(L,c): L=L.copy(); L[...,:3]=np.clip(c,0,255); return L
def run(fn,col,**g):
    keep={k:getattr(marine,k) for k in ('NAVY','GOLD','WHITE','SILVER','LOGO')}
    for k,v in g.items(): setattr(marine,k,v)
    marine.NAVY=col; marine.LOGO=[]
    try: return fn(),marine.LOGO
    finally:
        for k,v in keep.items(): setattr(marine,k,v)
def csgo(t,F=False):
    n,c=TEAM[t]; cr,wd=crest(n),word(n); k=1024/700; R={}
    o,L=run(marine.glove,c,GOLD=W*.95,WHITE=K*1.25); cx,cy,h,_=L[0]; 
    el=[(42,300),(66,281),(150,272),(238,279),(264,298),(262,322),(240,347),(200,358),(140,363),(75,356),(46,334)]      # the plate over the knuckles: black, so that the shield stands out
    o=mix(o,K,mask((1024,1024),lambda d:d.polygon([(x*k*SS,y*k*SS) for x,y in el],fill=255))); o=mix(o,W*.95,mask((1024,1024),lambda d:d.line([(x*k*SS,y*k*SS) for x,y in el+el[:2]],fill=255,width=int(5*k*SS),joint='curve')))
    paste(o,cr,cx,cy,h*1.12,flip=F); R['glove']=o
    o,_=run(marine.sleeve,c,GOLD=W); k2=1024/700; paste(o,cr,330*k2,905*k2,120*k2,flip=F); paste(o,cr,330*k2,1240*k2,120*k2,flip=F); R['sleeve']=o
    o,L=run(marine.knife,c,GOLD=W*.96,SILVER=np.array([168,173,181.]))
    I=np.zeros((1024,1024),'f4'); I[:int(152*k),int(655*k):]=1; I[int(183*k):int(335*k),int(655*k):]=1; o=mix(o,K*1.2,I)              # guard black
    I=np.zeros((1024,1024),'f4'); I[int(308*k):int(528*k),:int(108*k)]=1; o=mix(o,K*1.2,I)
    for y,f in ((87,0),(247,1)): paste(o,tint(wd,c*.85),545*k,y*k,24*k,flip=f)
    paste(o,cr,L[0][0],L[0][1],50*k,rot=90); R['knife']=o
    o,L=run(marine.flash,c,GOLD=W,WHITE=K*1.6,SILVER=K*2.1)
    for x in L: pass
    for y in (344,1000): pass
    paste(o,wd,522*k,235*k,17*k)
    R['flash']=o
    o,L=run(marine.smoke,c,GOLD=W,WHITE=K*1.3,SILVER=K*2.1); paste(o,cr,418*k,452*k,132*k); paste(o,wd,418*k,556*k,23*k); paste(o,cr,215*k,470*k,150*k); R['smoke']=o
    return {a:np.clip(b,0,255).astype('u1') for a,b in R.items()}
D='/home/claude/hns-client/web/files/skins/mariner/'
def old():
    T={}
    for n in ('v_knife','v_flashbang','v_smokegrenade'):
        for t,im in GS(D+n+'.mdl').tex: T[t.lower()]=im
    return T
def rec(im,c,grey,gold=W,wipe=(),up=2):
    """navy -> team colour, gold -> white, grey as told; wipe: boxes where names and anchors are taken away first"""
    f=im.astype('f4'); r,b=f[...,0],f[...,2]; g=((r-b)>22).astype('u1')
    m=np.zeros_like(g)
    for x0,y0,x1,y1 in wipe: m[y0:y1,x0:x1]=g[y0:y1,x0:x1]
    if m.any(): f=cv2.inpaint(im.copy(),cv2.dilate(m,np.ones((3,3),'u1')),4,cv2.INPAINT_TELEA).astype('f4')
    f=cv2.resize(f,None,fx=up,fy=up,interpolation=cv2.INTER_CUBIC).clip(0,255); r,b=f[...,0],f[...,2]; l=f.max(2)
    wn=np.clip((b-r-12)/22,0,1); wg=np.clip((r-b-14)/26,0,1); wr=np.clip(1-wn-wg,0,1)
    o=c*np.clip(l/64,.5,1.3)[...,None]*wn[...,None]+gold*np.clip(l/215,.3,1.08)[...,None]*wg[...,None]+(grey(f,l))*wr[...,None]
    return np.clip(o,0,255)
def old16(t,F):
    """mirror: for the grenades, which 1.6 shows mirrored: their logos are painted the other way round"""
    n,c=TEAM[t]; cr,wd=crest(n),word(n); T=old(); R={}; blk=lambda f,l:K*np.clip(l/190,.45,1.7)[...,None]**1.5*1.35; same=lambda f,l:f
    o=rec(T['view_glove.bmp'],c,blk,wipe=[]); g=o.shape[0]; o[2*119:]=np.repeat(o[2*112:2*112+1],g-2*119,0); I=np.zeros(o.shape[:2],'f4'); I[2*49:2*95,2*21:2*82]=1; o=mix(o,K*.9,I); paste(o,cr,2*51,2*71.5,2*42,flip=F); R['glove']=o
    o=rec(T['view_finger.bmp'],c,blk,wipe=[(34,43,56,64)]); R['finger']=o
    o=rec(T['view_skin.bmp'],c,blk,wipe=[(74,82,106,120),(190,44,222,82)]); paste(o,cr,2*90,2*102,2*44,flip=F); paste(o,cr,2*205,2*63,2*44,flip=F); R['skin']=o
    if 1:
        im=T['knifeskin.bmp']; o=rec(im,c,lambda f,l:f*np.array([.97,.98,1.]),wipe=[(38,30,190,92)],up=2); s=512/360*2; bl=cv2.resize(cv2.inpaint(im.copy(),cv2.dilate((((im[...,0].astype(int)-im[...,2])>8)&(np.mgrid[:512,:512][0]<130)).astype('u1'),np.ones((5,5),'u1')),5,cv2.INPAINT_TELEA).astype('f4'),None,fx=2,fy=2); y,x=np.mgrid[:1024,:1024]; hd=(y>int(168*s)); o[hd]=np.clip(o[hd]*1.0+c*np.clip(cv2.resize(im.max(2).astype('f4'),None,fx=2,fy=2)[hd]/60,.0,1)[:,None]*.45*(1-np.clip(o[hd].max(1)/160,0,1))[:,None],0,255); up_=y<int(92*s); lu=bl.max(2); nb=lu*np.array([.965,.98,1.])[:,None,None].transpose(2,1,0) if 0 else np.dstack([lu*.95,lu*.97,lu]); o[up_]=nb[up_]
        paste(o,tint(wd,c*.85),112*s,45*s,17*s,flip=F); 
        for y in (236,313): paste(o,wd,206*s,y*s,15*s,flip=F)
        R['knife']=o
    if 1:
        for w in ('flash','smoke'):
            o=rec(T[w+'_body.bmp'],c,same,gold=W,wipe=[(40,14,220,71),(186,42,222,72),(74,92,106,124)]); 
            H=o.shape[0]; sh=np.clip(cv2.GaussianBlur(cv2.resize(T[w+'_body.bmp'].max(2).astype('f4'),None,fx=2,fy=2)[2*92:2*160].mean(0)[None],(0,0),5)[0]/38,.55,1.15); b=(c*1.02 if w=='flash' else K*1.35)*sh[None,:,None]
            for y0,y1 in ((0,2*75),(2*89,2*166)): o[y0:y1]=np.broadcast_to(b,(y1-y0,)+b.shape[1:])
            if w=='smoke':
                for y0,y1 in ((2*58,2*75),(2*89,2*101)): o[y0:y1]=np.broadcast_to(c*sh[None,:,None],(y1-y0,)+b.shape[1:])
            I=np.zeros(o.shape[:2],'f4'); I[2*167:]=1; l=T[w+'_body.bmp'].max(2); o=mix(o,K*np.clip(cv2.resize(l.astype('f4'),None,fx=2,fy=2)/200,.4,1.4)[...,None]*1.5,I)
            paste(o,cr,2*60,2*(42 if w=='flash' else 29),2*(50 if w=='flash' else 48),flip=F); paste(o,wd,2*150,2*(42 if w=='flash' else 29),2*14,flip=F); paste(o,cr,2*90,2*130,2*50,flip=F); paste(o,cr,2*205,2*130,2*50,flip=F); paste(o,cr,2*132,2*211,2*46,flip=F); R[w+'_body']=o
            R[w+'_top']=rec(T[w+'_top.bmp'],c,blk,gold=K*2.6); R[w+'_spoon']=rec(T[w+'_spoon.bmp'],c,blk,gold=c*1.1)
    return {a:np.clip(b,0,255).astype('u1') for a,b in R.items()}
if __name__=='__main__':
    for t in TEAM:
        A=csgo(t); A2=csgo(t,True); B=old16(t,False); C=old16(t,True); os.makedirs('t/team',exist_ok=True)
        for p,X in (('cg',A),('cgm',A2),('o',B),('m',C)):
            for n,o in X.items(): Image.fromarray(o).save(f't/team/{t}_{p}_{n}.png')
        c=Image.new('RGB',(2000,1200),(90,90,90)); x=y=0
        for X in (A,B):
            for n,o in X.items():
                i=Image.fromarray(o); i.thumbnail((395,395)); 
                if x+i.width>2000: x=0;y+=400
                c.paste(i,(x,y)); x+=i.width+5
            x=0;y+=400
        c.save(f't/team_{t}.png')
