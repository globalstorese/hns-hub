import struct, sys, json, os
import numpy as np
from PIL import Image
sys.path.insert(0,'/home/claude/hat/work'); from mdlread import read, apply
def export(p, outdir, prefix, skin=0, tint=None, offset=(0,0,0)):
    d=open(p,'rb').read(); bones,W,_=read(p)
    ntex,tidx=struct.unpack_from('<ii',d,0xb4); nref,nfam,sidx=struct.unpack_from('<3i',d,0xc0)
    skins=struct.unpack_from(f'<{nref*nfam}h',d,sidx)
    texinfo=[]
    for t in range(ntex):
        o=tidx+80*t; w,h,idx=struct.unpack_from('<3i',d,o+68)
        px=np.frombuffer(d,np.uint8,w*h,idx); pal=np.frombuffer(d,np.uint8,768,idx+w*h).reshape(256,3)
        img=pal[px].reshape(h,w,3)
        if tint is not None: img=(np.full_like(img,1)*np.array(tint,np.uint8))
        Image.fromarray(img).save(f'{outdir}/tex/{prefix}{t}.png'); texinfo.append((w,h))
    nbp,bpi=struct.unpack_from('<ii',d,0xcc); groups={}
    for bp in range(nbp):
        nm,base,mi=struct.unpack_from('<iii',d,bpi+76*bp+64)
        nmesh,meshindex,nverts,vinfo,vindex=struct.unpack_from('<5i',d,mi+72)
        V=[]
        for k in range(nverts):
            b=d[vinfo+k]; v=struct.unpack_from('<3f',d,vindex+12*k); R,t=W[b]; V.append(apply(R,t,v))
        for m in range(nmesh):
            numtris,triindex,skinref,nn,ni=struct.unpack_from('<5i',d,meshindex+20*m)
            tex=skins[skin*nref+skinref]; w,h=texinfo[tex]
            g=groups.setdefault(tex,{'tex':prefix+str(tex),'name':'m','pos':[],'uv':[],'col':[],'idx':[]})
            i=triindex
            while True:
                (n,)=struct.unpack_from('<h',d,i); i+=2
                if n==0: break
                fan=n<0; n=abs(n); pts=[]
                for k in range(n):
                    vi,nri,s,t=struct.unpack_from('<4h',d,i); i+=8; pts.append((vi,s,t))
                for k in range(n-2):
                    if fan: tri=(pts[0],pts[k+1],pts[k+2])
                    elif k%2==0: tri=(pts[k],pts[k+1],pts[k+2])
                    else: tri=(pts[k+1],pts[k],pts[k+2])
                    a,b_,c_=[V[q[0]] for q in tri]
                    nrm=np.cross(np.subtract(b_,a),np.subtract(c_,a)); l=np.linalg.norm(nrm) or 1; nrm/=l
                    L=np.array([0.35,0.75,0.55]); L/=np.linalg.norm(L); sh=0.55+0.55*abs(float(np.dot(nrm,L)))
                    base_i=len(g['pos'])//3
                    for (vi,s,t) in tri:
                        x,y,z=V[vi]; x+=offset[0]; y+=offset[1]; z+=offset[2]
                        g['pos']+=[round(x,2),round(z,2),round(-y,2)]; g['uv']+=[s/w,1-t/h]; g['col']+=[sh,sh,sh]
                    g['idx']+=[base_i,base_i+1,base_i+2]
    return list(groups.values())
out='/home/claude/hub/view/capescene'; os.makedirs(out+'/tex',exist_ok=True)
scene=[]
for k,skin in enumerate([0,4,8]):
    off=(k*-34,0,0)
    scene+=export('/mnt/user-data/uploads/player/gign/gign.mdl',out,f'p{k}_',0,tint=(70,72,80),offset=off)
    scene+=export('kaytos_cape.mdl',out,f'c{k}_',skin,offset=off)
    scene+=export('/home/claude/hat/work/partyhat.mdl',out,f'h{k}_',[0,2,8][k],offset=off)
json.dump(scene,open(out+'/scene.json','w')); print(len(scene))
