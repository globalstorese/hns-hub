import struct, math, sys
sys.path.insert(0,'.'); from mdlread import read, angle_matrix, mul, apply
import numpy as np
import matplotlib; matplotlib.use('Agg')
import matplotlib.pyplot as plt
from mpl_toolkits.mplot3d.art3d import Poly3DCollection
def tris(p, skin=0):
    d=open(p,'rb').read(); bones,W,_=read(p)
    numtextures,textureindex=struct.unpack_from('<ii',d,0xb4)
    numskinref,numskinfam,skinindex=struct.unpack_from('<3i',d,0xc0)
    skins=struct.unpack_from(f'<{numskinref*numskinfam}h',d,skinindex)
    texcol=[]
    for t in range(numtextures):
        o=textureindex+80*t; w,h,idx=struct.unpack_from('<3i',d,o+68)
        px=np.frombuffer(d,np.uint8,w*h,idx); pal=np.frombuffer(d,np.uint8,768,idx+w*h).reshape(256,3)
        texcol.append(pal[px].reshape(-1,3).mean(0)/255)
    nbp,bpi=struct.unpack_from('<ii',d,0xcc); out=[]
    for bp in range(nbp):
        o=bpi+76*bp; nm,base,mi=struct.unpack_from('<iii',d,o+64)
        mo=mi
        nmesh,meshindex,nverts,vinfo,vindex=struct.unpack_from('<5i',d,mo+72)
        V=[]
        for k in range(nverts):
            b=d[vinfo+k]; v=struct.unpack_from('<3f',d,vindex+12*k); R,t=W[b]; V.append(apply(R,t,v))
        for m in range(nmesh):
            numtris,triindex,skinref,numnorms,normindex=struct.unpack_from('<5i',d,meshindex+20*m)
            col=texcol[skins[skin*numskinref+skinref]]
            i=triindex
            while True:
                (n,)=struct.unpack_from('<h',d,i); i+=2
                if n==0: break
                fan=n<0; n=abs(n); pts=[]
                for k in range(n):
                    vi,ni,s,t=struct.unpack_from('<4h',d,i); i+=8; pts.append(vi)
                for k in range(n-2):
                    if fan: a,b,c=pts[0],pts[k+1],pts[k+2]
                    elif k%2==0: a,b,c=pts[k],pts[k+1],pts[k+2]
                    else: a,b,c=pts[k+1],pts[k],pts[k+2]
                    out.append(([V[a],V[b],V[c]],col))
    return out
player=tris('/mnt/user-data/uploads/player/gign/gign.mdl')
fig=plt.figure(figsize=(14,5),dpi=110)
views=[(8,0,'front'),(8,90,'side'),(35,40,'3/4')]
for k,(el,az,name) in enumerate(views):
    ax=fig.add_subplot(1,4,k+1,projection='3d')
    head=[(t,c) for t,c in player if min(v[2] for v in t)>48]
    hat=tris('partyhat.mdl', skin=k)
    L=np.array([0.4,-0.5,0.8]); L/=np.linalg.norm(L)
    for group in (head,hat):
        polys=[t for t,c in group]; cols=[]
        for t,c in group:
            n=np.cross(np.subtract(t[1],t[0]),np.subtract(t[2],t[0])); nl=np.linalg.norm(n); s=abs(np.dot(n/nl if nl else n,L))
            cols.append(tuple(np.clip(np.array(c)*(0.45+0.6*s),0,1)))
        ax.add_collection3d(Poly3DCollection(polys,facecolors=cols,edgecolors='none'))
    ax.set_xlim(-8,8); ax.set_ylim(-9,7); ax.set_zlim(52,76); ax.view_init(el,az); ax.set_box_aspect((16,16,24)); ax.set_axis_off(); ax.set_title(name)
ax=fig.add_subplot(1,4,4,projection='3d')
for s in range(9):
    hat=tris('partyhat.mdl', skin=s)
    polys=[[ (v[0]+ (s%3)*14, v[1]+(s//3)*14, v[2]) for v in t] for t,c in hat]
    ax.add_collection3d(Poly3DCollection(polys,facecolors=[c for t,c in hat],edgecolors='none'))
ax.set_xlim(-6,34); ax.set_ylim(-8,32); ax.set_zlim(60,80); ax.view_init(30,-60); ax.set_box_aspect((40,40,20)); ax.set_axis_off(); ax.set_title('all 9 skins')
plt.tight_layout(); plt.savefig('/tmp/hatfit.png')
