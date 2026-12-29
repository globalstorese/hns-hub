# CS 1.6 models with pictures of ours: the model stays byte for byte the same, new pictures are put at the end of the file.
# One picture is often used for both hands, one of them mirrored: for those the picture is made twice as wide (right half with
# the logos the other way round) and the strips that show it mirrored use the right half.
import struct,numpy as np
from PIL import Image
U=struct.unpack_from
def pal256(a):
    im=Image.fromarray(a).quantize(256,method=Image.MEDIANCUT,dither=Image.FLOYDSTEINBERG); p=(im.getpalette()+[0]*768)[:768]; return np.array(im,'u1').tobytes(),bytes(p)
def make(src,dst,pics,mirror_shown,name=None):
    """pics: texture name (lower case) -> (normal picture, picture for mirrored places or None). mirror_shown: the game shows the whole model mirrored (grenades)"""
    d=bytearray(open(src,'rb').read()); nt,ti=U('<2i',d,180); nr,nf,sk=U('<3i',d,192); nbp,bpi=U('<2i',d,204); T={}
    for i in range(nt):
        o=ti+80*i; nm=d[o:o+64].split(b'\0')[0].decode().lower(); fl,w,h,ix=U('<4i',d,o+64); T[i]=(nm,w,h,o)
    stat={}
    for b in range(nbp):
        nmod,_,mi=U('<3i',d,bpi+76*b+64)
        for q in range(nmod):
            m=mi+112*q; nmesh,mesh=U('<2i',d,m+72); nv,vinf,vi=U('<3i',d,m+80)
            V=np.frombuffer(bytes(d[vi:vi+12*nv]),'<f4').reshape(-1,3)
            for k in range(nmesh):
                _,tr,skin=U('<3i',d,mesh+20*k); t=U('<h',d,sk+2*skin)[0]; nm,w,h,_=T[t]; p=pics.get(nm)
                if not p or p[1] is None: continue
                o=tr
                while 1:
                    c=U('<h',d,o)[0]; o+=2
                    if c==0: break
                    fan=c<0; c=abs(c); X=[U('<4h',d,o+8*z) for z in range(c)]; s=0
                    for z in range(2,c):
                        a=(X[0],X[z-1],X[z]) if fan else ((X[z-2],X[z-1],X[z]) if z%2==0 else (X[z-1],X[z-2],X[z]))
                        s+=(a[1][2]-a[0][2])*(a[2][3]-a[0][3])-(a[1][3]-a[0][3])*(a[2][2]-a[0][2])
                    e=stat.setdefault(nm,[0,0]); right=(s<0)!=mirror_shown; e[right]+=1
                    W2=p[0].shape[1]; H2=p[0].shape[0]
                    for z in range(c):
                        S,Tt=X[z][2],X[z][3]; S=min(max(S,0),w)*W2/w; Tt=Tt*H2/h; struct.pack_into('<2h',d,o+8*z+4,int(round(S+(W2 if right else 0))),int(round(Tt)))
                    o+=8*c
    for i,(nm,w,h,o) in T.items():
        p=pics.get(nm)
        if not p: continue
        a=np.hstack([p[0],p[1]]) if p[1] is not None else p[0]
        while len(d)%16: d.append(0)
        px,pl=pal256(a); struct.pack_into('<3i',d,o+68,a.shape[1],a.shape[0],len(d)); d.extend(px+pl)
        if p[1] is None and (a.shape[1],a.shape[0])!=(w,h): raise SystemExit('size '+nm)
    if name: d[8:72]=name.encode().ljust(64,b'\0')
    struct.pack_into('<i',d,72,len(d)); open(dst,'wb').write(d); return stat
