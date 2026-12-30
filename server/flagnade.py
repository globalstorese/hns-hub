# red / blue flag nades from the game's own HE models: only the colours of the grenade itself change, hands stay.
# The first person model also gets the animation order of the C4, because the flag sits in the C4 slot: 1 = draw, 2 = throw.
import struct, colorsys
S='/mnt/user-data/uploads/cstrike/models/'; O='/home/claude/hns-client/fastdl/public/models/hnscap/'
def tint(d,only,rgb):
    n,o,_=struct.unpack_from('<3i',d,180)
    for i in range(n):
        q=o+80*i; name=bytes(d[q:q+64]).split(b'\0')[0].decode(); _,w,h,ix=struct.unpack_from('<4i',d,q+64)
        if not name.startswith(only): continue
        p=ix+w*h; L=[(d[p+3*k]*.3+d[p+3*k+1]*.59+d[p+3*k+2]*.11)/255 for k in range(256)]; used=sorted(L[c] for c in d[ix:p]); hi=max(used[int(len(used)*.98)],.05)
        for k in range(256):
            v=min(L[k]/hi,1)**.6
            for c in range(3):
                x=rgb[c]*(.28+.72*v)+(255-rgb[c])*max(0,v-.8)*1.4; d[p+3*k+c]=max(0,min(255,int(x)))
for team,rgb in (('t',(255,34,30)),('ct',(30,96,255))):
    v=bytearray(open(S+'v_hegrenade.mdl','rb').read()); so=struct.unpack_from('<i',v,168)[0]
    a,b=v[so+176:so+352],v[so+528:so+704]; v[so+176:so+352]=b; v[so+528:so+704]=a
    tint(v,'he_',rgb); w=bytearray(open(S+'w_hegrenade.mdl','rb').read()); tint(w,'f_',rgb)
    for pre,d in (('v',v),('w',w)):
        nm=f'{pre}_flagnade_{team}.mdl'; d[8:72]=nm.encode().ljust(64,b'\0'); open(O+nm,'wb').write(d)
