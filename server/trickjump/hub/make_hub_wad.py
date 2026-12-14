import struct
from PIL import Image, ImageDraw, ImageFont, ImageFilter
W = 'kaytos.wad'
def read_wad(p):
    d=open(p,'rb').read(); n,diro=struct.unpack_from('<ii',d,4); out=[]
    for i in range(n):
        off,ds,s,t,c,pad,name=struct.unpack_from('<iiibbh16s',d,diro+32*i)
        out.append((name.split(b'\0')[0].decode(), d[off:off+ds]))
    return out
def tex_rgb(blob):
    w,h=struct.unpack_from('<II',blob,16); m0=struct.unpack_from('<I',blob,24)[0]
    pal=blob[40+w*h*85//64+2:][:768]; im=Image.frombytes('P',(w,h),blob[m0:m0+w*h]); im.putpalette(pal); return im.convert('RGB')
def miptex(name, im):
    w,h=im.size; q=im.convert('RGB').quantize(colors=256, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE)
    pal=q.getpalette()[:768]; pal+= [0]*(768-len(pal))
    mips=[]
    for k in range(4):
        m=q if k==0 else im.convert('RGB').resize((w>>k,h>>k),Image.LANCZOS).quantize(palette=q, dither=Image.Dither.NONE)
        mips.append(m.tobytes())
    off=40; offs=[]
    for m in mips: offs.append(off); off+=len(m)
    blob=name.encode()[:15].ljust(16,b'\0')+struct.pack('<II',w,h)+struct.pack('<4I',*offs)+b''.join(mips)+struct.pack('<H',256)+bytes(pal)+b'\0\0'
    return blob
texs=read_wad(W); T={n:b for n,b in texs}
wood=tex_rgb(T['Twood1']).resize((256,256))
def board(text, sub, color):
    im=Image.new('RGB',(256,64)); 
    for x in range(0,256,256): im.paste(wood.crop((0,40,256,104)),(x,0))
    im=Image.blend(im, Image.new('RGB',im.size,(40,24,12)), .35)
    dr=ImageDraw.Draw(im)
    dr.rectangle([0,0,255,63], outline=(28,16,8), width=3); dr.rectangle([4,4,251,59], outline=(150,105,60), width=1)
    f=ImageFont.truetype('/usr/share/fonts/truetype/google-fonts/Poppins-Bold.ttf', 26)
    f2=ImageFont.truetype('/usr/share/fonts/truetype/google-fonts/Poppins-Bold.ttf', 11)
    tw=dr.textlength(text,font=f); 
    dr.text(((256-tw)/2+2,6+2),text,font=f,fill=(20,10,4)); dr.text(((256-tw)/2,6),text,font=f,fill=color)
    sw=dr.textlength(sub,font=f2); dr.text(((256-sw)/2,42),sub,font=f2,fill=(235,215,180))
    return im
signs={'sign_floppy':board('FLOPPYTOWN','hns_floppytown',(120,235,140)),
       'sign_brick':board('BRICK WORLD','rayish_brick-world',(255,140,110)),
       'sign_ruins':board('RUINS','rayish_ruins',(255,205,110)),
       'sign_kaytos':board('TRICK JUMP','KAYTOS  -  /hub  /maps  /tj',(90,230,250))}
logo=Image.open('/home/claude/hns-hub/renderer/logo.png').convert('RGBA').resize((128,128),Image.LANCZOS)
bg=Image.new('RGBA',(128,128),(12,13,18,255)); bg.alpha_composite(logo); signs['sign_logo']=bg.convert('RGB')
# glowing portal "curtain"
for nm,c in [('portal_green',(60,230,140)),('portal_red',(255,90,80)),('portal_gold',(255,190,70))]:
    im=Image.new('RGB',(64,128),(0,0,0)); dr=ImageDraw.Draw(im)
    for y in range(128):
        k=abs(y-64)/64; dr.line([(0,y),(63,y)],fill=tuple(int(v*(0.55+0.45*(1-k))) for v in c))
    for x in range(0,64,8): dr.line([(x,0),(x,127)],fill=tuple(min(255,int(v*1.1)) for v in c))
    signs[nm]=im.filter(ImageFilter.GaussianBlur(1.2))
entries=[(n,b) for n,b in texs]+[(n,miptex(n,im)) for n,im in signs.items()]
body=b''; dir_=b''; off=12
for name,blob in entries:
    blob=blob+b'\0'*((4-len(blob)%4)%4)
    dir_+=struct.pack('<iiibbh16s',off,len(blob),len(blob),0x43,0,0,name.encode()[:15]+b'\0'); body+=blob; off+=len(blob)
open('hub.wad','wb').write(b'WAD3'+struct.pack('<ii',len(entries),off)+body+dir_)
prev=Image.new('RGB',(256,64*4+128+10)); y=0
for n in ['sign_floppy','sign_brick','sign_ruins','sign_kaytos']: prev.paste(signs[n],(0,y)); y+=64
prev.paste(signs['sign_logo'],(0,y)); prev.paste(signs['portal_green'],(140,y)); prev.save('/tmp/signs.png'); print(len(entries))
