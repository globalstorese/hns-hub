import struct, sys
import numpy as np
from PIL import Image, ImageDraw, ImageFont, ImageFilter
sys.path.insert(0,'.'); from tex import textures
BOLD='/usr/share/fonts/opentype/inter/Inter-Bold.otf'
CYAN=(42,228,248)
STOPS=[(0.0,(12,13,18)),(0.25,(36,40,50)),(0.5,(66,73,88)),(0.75,(104,118,134)),(0.9,(132,196,214)),(1.0,(186,248,255))]
def grade(img):
    a=np.asarray(img.convert('RGB')).astype(float)/255
    L=(0.3*a[...,0]+0.59*a[...,1]+0.11*a[...,2])
    L=np.clip((L-0.03)/0.75,0,1)
    out=np.zeros(a.shape)
    for (t0,c0),(t1,c1) in zip(STOPS,STOPS[1:]):
        m=(L>=t0)&(L<=t1); f=((L-t0)/(t1-t0))[...,None]
        out[m]=(np.array(c0)*(1-f)+np.array(c1)*f)[m]
    return Image.fromarray(out.astype(np.uint8))
def engrave(img, box, text, size, fill=CYAN):
    d=ImageDraw.Draw(img); x0,y0,x1,y1=box
    # clear the old marking with the surrounding metal colour
    px=np.asarray(img); ring=np.concatenate([px[y0-2,x0:x1],px[y1+1,x0:x1]]); col=tuple(int(v) for v in ring.mean(0))
    m=Image.new('L',img.size,0); ImageDraw.Draw(m).rectangle(box,fill=255); m=m.filter(ImageFilter.GaussianBlur(1.5))
    img.paste(Image.new('RGB',img.size,col),(0,0),m)
    f=ImageFont.truetype(BOLD,size); w=d.textlength(text,font=f); bb=d.textbbox((0,0),text,font=f)
    tx=x0+(x1-x0-w)/2; ty=y0+(y1-y0-(bb[3]-bb[1]))/2-bb[1]
    glow=Image.new('L',img.size,0); ImageDraw.Draw(glow).text((tx,ty),text,font=f,fill=160); glow=glow.filter(ImageFilter.GaussianBlur(1.2))
    img.paste(Image.new('RGB',img.size,fill),(0,0),glow.point(lambda v:v//3))
    ImageDraw.Draw(img).text((tx,ty),text,font=f,fill=fill)
def k_logo(img, cx, cy, s):
    logo=Image.open('/home/claude/hns-hub/renderer/logo.png').convert('RGBA').resize((s,s),Image.LANCZOS)
    a=np.asarray(logo).astype(float); lum=(a[...,0]+a[...,1]+a[...,2])/3
    mask=Image.fromarray((np.clip(lum*1.4-40,0,255)*(a[...,3]/255)).astype(np.uint8))
    img.paste(Image.new('RGB',(s,s),CYAN),(cx-s//2,cy-s//2),mask)
def stripe(img, y, x0, x1, h=1):
    ImageDraw.Draw(img).rectangle([x0,y,x1,y+h-1],fill=CYAN)
def write(src, dst, edits):
    d,ts=textures(src); d=bytearray(d)
    for (t,name,flags,w,h,idx) in ts:
        if t not in edits: continue
        px=np.frombuffer(bytes(d),np.uint8,w*h,idx); pal=np.frombuffer(bytes(d),np.uint8,768,idx+w*h).reshape(256,3)
        img=Image.fromarray(pal[px].reshape(h,w,3))
        img=edits[t](img)
        q=img.convert('RGB').quantize(colors=256,method=Image.Quantize.MEDIANCUT,dither=Image.Dither.NONE)
        pal2=bytes(q.getpalette()[:768]).ljust(768,b'\0')
        d[idx:idx+w*h]=q.tobytes(); d[idx+w*h:idx+w*h+768]=pal2
        img.save(f'out_{dst[:-4]}_{t}.png')
    open(dst,'wb').write(d)
def slide(img):
    img=grade(img)
    engrave(img,(206,41,252,55),'KAYTOS',10)          # replaces the big side marking
    engrave(img,(98,59,132,67),'KAYTOS',6)             # small marking under it
    stripe(img,57,40,195)                              # cyan line along the slide
    return img
def handle(img):
    img=grade(img)
    k_logo(img,58,89,22)                               # K on the grip
    return img
def silencer(img):
    img=grade(img)
    engrave(img,(56,10,92,22),'KAYTOS',7)
    for x in (20,24,100): stripe(img,0,x,x,32) if False else ImageDraw.Draw(img).rectangle([x,2,x+1,29],fill=CYAN)
    return img
def plain(img): return grade(img)
write('v_usp.mdl','v_usp_kaytos.mdl',{3:slide,4:handle,5:plain,6:silencer})
def pskin(img):
    img=grade(img)
    stripe(img,26,30,140)
    return img
write('p_usp.mdl','p_usp_kaytos.mdl',{0:pskin})
import glob
fs=['out_v_usp_kaytos_3.png','out_v_usp_kaytos_4.png','out_v_usp_kaytos_5.png','out_v_usp_kaytos_6.png','out_p_usp_kaytos_0.png']
ims=[Image.open(f) for f in fs]; W=512; H=sum(i.height*2+8 for i in ims)
s=Image.new('RGB',(W,H),(40,0,40)); y=0
for i in ims: s.paste(i.resize((i.width*2,i.height*2),Image.NEAREST),(0,y)); y+=i.height*2+8
s.save('/tmp/usp_new.png'); print('ok')
