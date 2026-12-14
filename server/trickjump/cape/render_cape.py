import sys; sys.path.insert(0,'/home/claude/hat/work')
from mdltris import tris
import numpy as np, matplotlib; matplotlib.use('Agg')
import matplotlib.pyplot as plt
from mpl_toolkits.mplot3d.art3d import Poly3DCollection
player=tris('/mnt/user-data/uploads/player/gign/gign.mdl')
fig=plt.figure(figsize=(15,6),dpi=100)
L=np.array([0.3,0.8,0.6]); L/=np.linalg.norm(L)
views=[(10,90,'behind',0),(10,0,'side',4),(25,50,'3/4 behind',8)]
for k,(el,az,name,skin) in enumerate(views):
    ax=fig.add_subplot(1,3,k+1,projection='3d')
    cape=tris('kaytos_cape.mdl',skin=skin)
    for group in (player,cape):
        cols=[]
        for t,c in group:
            n=np.cross(np.subtract(t[1],t[0]),np.subtract(t[2],t[0])); nl=np.linalg.norm(n); s=abs(np.dot(n/nl if nl else n,L))
            cols.append(tuple(np.clip(np.array(c)*(0.5+0.6*s),0,1)))
        ax.add_collection3d(Poly3DCollection([t for t,c in group],facecolors=cols,edgecolors='none'))
    ax.set_xlim(-20,20); ax.set_ylim(-20,20); ax.set_zlim(0,72); ax.view_init(el,az); ax.set_box_aspect((40,40,72)); ax.set_axis_off(); ax.set_title(name)
plt.tight_layout(); plt.savefig('/tmp/capefit.png')
