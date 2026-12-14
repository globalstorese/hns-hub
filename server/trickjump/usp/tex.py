import struct, sys
import numpy as np
from PIL import Image
def textures(p):
    d=open(p,'rb').read()
    ntex,tidx,tdata=struct.unpack_from('<3i',d,0xb4)
    out=[]
    for t in range(ntex):
        o=tidx+80*t; name=d[o:o+64].split(b'\0')[0].decode(); flags,w,h,idx=struct.unpack_from('<4i',d,o+64)
        out.append((t,name,flags,w,h,idx))
    return d,out
if __name__=='__main__':
    for p in sys.argv[1:]:
        d,ts=textures(p)
        for (t,name,flags,w,h,idx) in ts:
            px=np.frombuffer(d,np.uint8,w*h,idx); pal=np.frombuffer(d,np.uint8,768,idx+w*h).reshape(256,3)
            Image.fromarray(pal[px].reshape(h,w,3)).save(f'{p[:-4]}_{t}_{name.replace(".bmp","")}.png')
            print(p,t,name,flags,w,h)
