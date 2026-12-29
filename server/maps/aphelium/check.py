# walks over the finished map: does every place one sees also carry a player, are all points free, can one get everywhere?
import sys; sys.path.insert(0,'/tmp'); from gsbsp import *; import re, heapq
b=B(sys.argv[1]); C=np.frombuffer(b.L['clip'],dtype=[('p','<i4'),('c','<i2',2)])
def cont(h,P,mi=0):
    P=np.asarray(P,float).reshape(-1,3); r=np.zeros(len(P),int); cur=np.full(len(P),int(b.models[mi]['h'][h])); t=b.nodes if h==0 else C; live=np.arange(len(P))
    while len(live):
        n=t[cur[live]]; q=b.planes[n['p']]; d=(q['n']*P[live]).sum(1)-q['d']; c=np.where(d>=0,n['c'][:,0],n['c'][:,1]); e=c<0; r[live[e]]=b.leaves['c'][-1-c[e]] if h==0 else c[e]; cur[live]=c; live=live[~e]
    return r
E=[dict(re.findall('"([^"]*)" "([^"]*)"',m)) for m in b.L['ent'].decode('latin1').split('}')]; bad=0
for e in E:
    n=e.get('targetname') or e.get('classname')
    if n in('cap_jail_t','cap_jail_ct','cap_seat','cap_knife_t','cap_knife_ct','info_player_start','info_player_deathmatch'):
        o=np.array(e['origin'].split(),float); up=cont(1,[o])[0]; dn=cont(1,[o-[0,0,5]])[0]
        if up!=-1 or dn!=-2: bad+=1; print('point',n,o,'free',up==-1,'floor under it',dn==-2)
    if n in('cap_flash','cap_smoke'):
        o=np.array(e['origin'].split(),float); 
        if cont(0,[o])[0]!=-1 or cont(0,[o-[0,0,28]])[0]!=-2: bad+=1; print('nade',n,o)
sys.stdout.flush(); print("points wrong:",bad)
# floors for a standing player, on a grid of 16
G=16; X=np.arange(-1392,1393,G); Y=np.arange(-1072,1073,G); xx,yy=np.meshgrid(X,Y); ZZ=np.arange(400,28,-2.); S={}
prev=None
for z in ZZ:
    c=cont(1,np.stack([xx.ravel(),yy.ravel(),np.full(xx.size,z)],1))
    if prev is not None:
        for k in np.where((prev==-1)&(c==-2))[0]: S.setdefault((int(k%len(X)),int(k//len(X))),[]).append(z+2)
    prev=c
N={}; 
for (i,j),l in S.items():
    for z in l: N[(i,j,z)]=len(N)
L=[]
for i,m in enumerate(b.models): pass
for e in E:
    if e.get('classname')=='func_ladder': m=b.models[int(e['model'][1:])]; L.append((m['mn']-[18,18,0],m['mx']+[18,18,40]))
seen=set(); st=[]
for s in(-1,1):
    i=int(np.argmin(abs(X-s*1064))); j=int(np.argmin(abs(Y-56*s))); z=min(S[(i,j)]); st.append((i,j,z)); seen.add((i,j,z))
def free(a,c):
    P=np.linspace(a,c,12); return (cont(1,P)==-1).all()
on=lambda x,y,z:[k for k,(a,c) in enumerate(L) if a[0]<=x<=c[0] and a[1]<=y<=c[1] and a[2]-4<=z-36<=c[2]]
nodes=[(X[i],Y[j],z,(i,j,z)) for (i,j,z) in N]; P=np.array([n[:3] for n in nodes],float)
while st:
    i,j,z=st.pop(); x,y=X[i],Y[j]
    for di in range(-3,4):                                       # hop: up to 56 up, short ways; the longer jumps are only needed for the stars
        for dj in range(-3,4):
            for zz in S.get((i+di,j+dj),()):
                k=(i+di,j+dj,zz)
                if k in seen or zz-z>56: continue
                t=max(z,zz)+4; a=np.array([x,y,t]); c=np.array([X[i+di],Y[j+dj],t])
                if free([x,y,z+1],a) and free(a,c): seen.add(k); st.append(k)
    for l in on(x,y,z):
        a,c=L[l]; m=(P[:,0]>=a[0]-20)&(P[:,0]<=c[0]+20)&(P[:,1]>=a[1]-20)&(P[:,1]<=c[1]+20)&(P[:,2]>z)&(P[:,2]<=c[2]+4)
        for q in np.where(m)[0]:
            k=nodes[q][3]
            if k not in seen: seen.add(k); st.append(k)
print('spots',len(N),'reached with short hops and ladders',len(seen))
import collections; miss=collections.Counter((int(round(z-36)),X[i]//160*160,Y[j]//160*160) for (i,j,z) in N if (i,j,z) not in seen); print('not reached:',sorted(miss.items(),key=lambda t:-t[1])[:24])
# what one sees against what one can stand on: hull 0 floor and hull 1 floor
bad=0
for (i,j),l in S.items():
    for z in l:
        P=np.array([[X[i]+dx,Y[j]+dy,z-36-3] for dx in(-16.5,-8,0,8,16.5) for dy in(-16.5,-8,0,8,16.5)]); 
        if not (cont(0,P)==-2).any(): bad+=1; 
        if bad and bad<9 and not (cont(0,P)==-2).any(): print('stands on nothing:',X[i],Y[j],z-36)
print('stands on nothing',bad)
