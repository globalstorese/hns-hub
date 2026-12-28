import numpy as np
from PIL import Image
from mdl import M
import cgview,fa,struct
from cgview import bones,place,skin,scene,POSE
from eye import E,ROOT
from rend import vtf
O=ROOT+'models/weapons/kaytos/'; T=lambda n:vtf(ROOT+'materials/models/player/kaytos/'+n+'.vtf')
import re
def tex(m,f,A={}):
    n=m.skin.shape[1]; return {m.tex[m.skin[0][i]]:T(m.tex[m.skin[f][i]]) for i in range(n) if not m.tex[m.skin[f][i]].startswith('ct_arms')}
def new(kind,team,pos='111'):
    f=0 if team=='ct' else 1; a=M(O+f'team_arms_{team}_v7'); an,al_,ap=bones(a)
    if kind[0]=='r':
        w=E(O+f'{kind}{pos}_v7'); N=w.bn; n,L=w.pose({'k':1,'f':0,'s':0}[kind[1]],5); P=w.p2b
    else:
        w=M(O+f'{kind}{pos}_v7'); N,L0,P=bones(w); src={'k':'v_knife_default_ct','f':'v_eq_flashbang','s':'v_eq_smokegrenade'}[kind]; sh=L0[0][:,3]; L=[np.c_[np.eye(3),sh]]+[None]*(len(N)-1)
        d=w.d; I=lambda o:struct.unpack_from('<i',d,o)[0]; bo=I(160)
        for b in range(1,len(N)):
            if N[b] in POSE[src]: x=POSE[src][N[b]]; L[b]=np.c_[x[:,:3],x[:,3]+sh]
            else: q=bo+216*b; x=np.c_[fa.qm(np.array(struct.unpack_from('<4f',d,q+44))),struct.unpack_from('<3f',d,q+32)]; p=L[I(q+4)]; L[b]=np.c_[p[:,:3]@x[:,:3],p[:,:3]@x[:,3]+p[:,3]]
    X,Q=skin(w,N,L,P); D=dict(zip(N,L)); d=a.d; I=lambda o:struct.unpack_from('<i',d,o)[0]; bo=I(160)
    for b in range(len(an)):
        if an[b] in D: al_[b]=D[an[b]]
        else: q=bo+216*b; x=np.c_[fa.qm(np.array(struct.unpack_from('<4f',d,q+44))),struct.unpack_from('<3f',d,q+32)]; p=al_[I(q+4)]; al_[b]=np.c_[p[:,:3]@x[:,:3],p[:,:3]@x[:,3]+p[:,3]]
    Y,R=skin(a,an,al_,ap); return scene([(w,X,Q,tex(w,f)),(a,Y,R,tex(a,0))],w=640,h=360,bg=(58,62,70))
c=Image.new('RGB',(1920,1440))
for i,(t,k) in enumerate((('ct',''),('ct','r'),('t',''),('t','r'))):
    for j,x in enumerate('kfs'): c.paste(new(k+x,t,'111' if i<2 else '211'),(j*640,i*360))
c.save('t/built.png')
