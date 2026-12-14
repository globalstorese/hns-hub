import struct, sys
out=sys.argv[1]; entries=[]; seen=set()
for p in sys.argv[2:]:
    d=open(p,'rb').read(); o,l=struct.unpack_from('<ii',d,4+16)
    n=struct.unpack_from('<i',d,o)[0]; offs=struct.unpack_from(f'<{n}i',d,o+4)
    for i,x in enumerate(offs):
        if x<0: continue
        base=o+x; name=d[base:base+16].split(b'\0')[0].decode()
        w,h=struct.unpack_from('<II',d,base+16); mo=struct.unpack_from('<4I',d,base+24)
        if mo[0]==0 or name.lower() in seen: continue
        end=offs[i+1]+o if i+1<n and offs[i+1]>0 else o+l
        # miptex size: header 40 + pixels + 2 + 256*3 (+pad)
        size=40+w*h*85//64+2+768
        entries.append((name, d[base:base+size], w, h)); seen.add(name.lower())
data=b'WAD3'+struct.pack('<ii',len(entries),0); body=b''; dir_=b''; off=12
for name,blob,w,h in entries:
    blob=blob+b'\0'*((4-len(blob)%4)%4)
    dir_+=struct.pack('<iiibbh16s',off,len(blob),len(blob),0x43,0,0,name.encode()[:15]+b'\0')
    body+=blob; off+=len(blob)
open(out,'wb').write(b'WAD3'+struct.pack('<ii',len(entries),off)+body+dir_)
for name,_,w,h in entries: print(name,w,h)
