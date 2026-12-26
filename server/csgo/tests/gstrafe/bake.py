import sys,json,numpy as np,math; sys.path.insert(0,'/tmp')
from gsmdl import *; from PIL import Image; import os
D='/home/claude/preview/gs'; os.makedirs(D,exist_ok=True)
m=Mdl('/home/claude/hns-client/fastdl/public/models/player/ktr_terror/ktr_terror.mdl'); Image.fromarray(m.tex[0][4]).save(D+'/skin.png')
data=json.load(open('/tmp/gsrun.json'))   # per clip: [x,y,feetz,speed,ground,ducked,yaw] at 30 fps
LX,LY=62.0,-488.0; UP={i for i,b in enumerate(m.bones) if i>=3 and i<=37}  # spine1 and above: knife stance; legs and hips: gait
tri=[t for t in m.tris if t['tex']==0]; nv=sum(len(t['v']) for t in tri); V=[];N=[];F=[]; meta=[]
for c,rows in enumerate(data):
    ph=0.0; duck=0.0; px=None; lean=0
    for i,(x,y,z,sp,g,dk,yaw) in enumerate(rows[:112]):
        dx=(x-px[0],y-px[1]) if px else (0,0); px=(x,y); dist=math.hypot(*dx) if math.hypot(*dx)<40 else 0
        duck+=((1.0 if dk else 0.0)-duck)*0.75
        mv=min(1,sp/60)
        run=m.local('run',(ph*36/ 187.0)%36 if sp>5 else 0); idle=m.local('idle1',(i*0.5)%60)
        ph+=dist
        legs=nlerp(idle,run,mv); 
        if duck>0.02: cr=m.local('crouchrun',(ph*30/75.0)%30) if sp>5 else m.local('crouch_idle',0); legs=nlerp(legs,cr,duck)
        arms=m.local('ref_aim_knife',(i*0.4)%30,4)
        if duck>0.02: arms=nlerp(arms,m.local('crouch_aim_knife',0,4),duck)
        loc=[arms[b] if b in UP else legs[b] for b in range(len(m.bones))]
        loc[0]=(loc[0][0]*np.array([0,0,1]) if True else loc[0][0],loc[0][1])
        M=m.pose(loc); a=math.radians(90+yaw*0.6); R=np.eye(4); R[:2,:2]=[[math.cos(a),-math.sin(a)],[math.sin(a),math.cos(a)]]
        orig=36*(1-duck)+18*duck; R[:3,3]=[LX-y,LY+x,z+orig]; M=np.einsum('ij,bjk->bik',R,M)
        vs,ns=zip(*[m.skin(M,t) for t in tri]); v=np.concatenate(vs); n=np.concatenate(ns)
        V.append(np.stack([v[:,0],v[:,2],-v[:,1]],1)); N.append((np.stack([n[:,0],n[:,2],-n[:,1]],1)*126).clip(-127,127).astype(np.int8)); meta.append([LX-y,LY+x,z,sp,c,i,g])
np.array(V,np.float32).tofile(D+'/verts.bin'); np.array(N,np.int8).tofile(D+'/norms.bin'); np.concatenate([t['uv'] for t in tri]).astype(np.float32).tofile(D+'/uv.bin'); json.dump({'nv':nv,'frames':meta},open(D+'/meta.json','w')); print(nv,len(meta))
