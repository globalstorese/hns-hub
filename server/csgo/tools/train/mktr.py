import json,struct,math
import numpy as np
f=open('nav.bin','rb').read(); N,ZN=struct.unpack('4i',f[:16])[1:3]; P=np.frombuffer(f,np.float32,N*3,16).reshape(N,3)
out=[];rep=[]
for l in open('tricks.txt',encoding='utf8',errors='replace'):
    if l.startswith('end'): break
    i,j=l.split(' ',1); d=json.loads(j); fr=[list(map(float,s.split(','))) for s in d['frames'].split(';') if s.count(',')==6]
    pts=[(a[0]/1000,a[1]/10,a[2]/10,a[3]/10-(18 if int(a[6])&1 else 36),int(a[6])&3) for a in fr]
    segs=[[pts[0]]]
    for a,b in zip(pts,pts[1:]):
        dt=max(b[0]-a[0],.004)
        if math.dist(a[1:4],b[1:4])>60+1400*dt: segs.append([])
        if b[0]>a[0]: segs[-1].append(b)
    s=max(segs,key=lambda s:sum(math.dist(a[1:4],b[1:4]) for a,b in zip(s,s[1:])) if len(s)>1 else 0)
    mv=[math.dist(a[1:3],b[1:3])/(b[0]-a[0]) for a,b in zip(s,s[1:])]
    a=0
    while a<len(mv)-1 and mv[a]<60 and abs(s[a+1][3]-s[a][3])<2: a+=1
    b=len(s)-1
    while b>a+5 and mv[b-1]<150 and s[b][4]&2: b-=1
    s=s[max(0,a-1):b+1]
    # thin to about 40 ms
    q=[s[0]]
    for p in s[1:]:
        if p[0]-q[-1][0]>=.04 or p is s[-1]: q.append(p)
    g=[p for p in s if p[4]&2]; hit=0
    for p in g:
        m=np.abs(P[:,0]-p[1])<12; m&=np.abs(P[:,1]-p[2])<12; m&=np.abs(P[:,2]-p[3])<10; hit+=m.any()
    rep.append((int(i),d['trick']['name'],d['trick']['tier'],len(q),round(q[-1][0]-q[0][0],2),len(g),hit))
    out.append((int(i),d['trick']['tier'],q))
b=struct.pack('2i',0x314B5254,len(out))
for i,t,q in out:
    b+=struct.pack('3i',i,t,len(q))
    for p in q: b+=struct.pack('4fi',p[0]-q[0][0],p[1],p[2],p[3],p[4])
open('tricks.bin','wb').write(b)
print(len(out),'tricks; on the floor points that are on a known spot: %d of %d'%(sum(r[6] for r in rep),sum(r[5] for r in rep)))
for r in rep: print(r,end=' ')
