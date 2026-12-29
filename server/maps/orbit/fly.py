# a player in the finished map: headroom, jumps and surfs, with the movement of the game (100 fps, sv_airaccelerate 100, gravity 800)
import re,sys; src=open('check.py').read().split("N={};")[0]; sys.argv=['x','kaytos_capture_orbit.bsp']; exec(src)
PN=b.planes['n'].astype(float).tolist(); PD=b.planes['d'].astype(float).tolist(); CP=C['p'].tolist(); CC=C['c'].tolist(); H=[int(x) for x in b.models[0]['h']]
def pc(n,p):
    while n>=0:
        q=PN[CP[n]]; n=CC[n][0 if p[0]*q[0]+p[1]*q[1]+p[2]*q[2]-PD[CP[n]]>=0 else 1]
    return n
def trace(h,p1,p2):
    top=H[h]; tr=dict(f=1.,n=None,start=pc(top,p1)==-2,end=list(p2))
    def rec(n,f1,f2,a,c):
        if n<0: return True
        q=PN[CP[n]]; d=PD[CP[n]]; t1=a[0]*q[0]+a[1]*q[1]+a[2]*q[2]-d; t2=c[0]*q[0]+c[1]*q[1]+c[2]*q[2]-d
        if t1>=0 and t2>=0: return rec(CC[n][0],f1,f2,a,c)
        if t1<0 and t2<0: return rec(CC[n][1],f1,f2,a,c)
        E=.03125; fr=(t1+E)/(t1-t2) if t1<0 else (t1-E)/(t1-t2); fr=min(1,max(0,fr)); m=[a[i]+fr*(c[i]-a[i]) for i in range(3)]; fm=f1+(f2-f1)*fr; s=t1<0
        if not rec(CC[n][1 if s else 0],f1,fm,a,m): return False
        if pc(CC[n][0 if s else 1],m)!=-2: return rec(CC[n][0 if s else 1],fm,f2,m,c)
        if tr['start']: pass
        tr['n']=[-x for x in q] if s else list(q)
        while pc(top,m)==-2 and fr>0: fr-=.1; fr=max(fr,0); m=[a[i]+fr*(c[i]-a[i]) for i in range(3)]; fm=f1+(f2-f1)*fr
        tr['f']=fm; tr['end']=m; return False
    rec(top,0.,1.,list(p1),list(p2)); return tr
def slide(p,v,dt,h):
    """PM_FlyMove"""
    left=dt; pl=[]; org=v[:]; prim=v[:]
    for _ in range(4):
        if not any(v): break
        t=trace(h,p,[p[i]+left*v[i] for i in range(3)])
        if t['f']>0: p=t['end']; pl=[]
        if t['f']==1: break
        left*=1-t['f']; pl.append(t['n']); ok=False
        for i in range(len(pl)):
            k=sum(v[x]*pl[i][x] for x in range(3)); u=[v[x]-pl[i][x]*k for x in range(3)]
            if all(sum(u[x]*q[x] for x in range(3))>=-1e-3 for j,q in enumerate(pl) if j!=i): v=u; ok=True; break
        if not ok:
            if len(pl)!=2: v=[0,0,0]; break
            d=np.cross(pl[0],pl[1]); k=float(d@np.array(v)); v=(d*k).tolist()
        if sum(v[x]*prim[x] for x in range(3))<=0: v=[0,0,0]; break
    return p,v
def ground(p,v,h):
    if v[2]>180: return False
    t=trace(h,p,[p[0],p[1],p[2]-2]); return t['f']<1 and t['n'] and t['n'][2]>.7
def run(p,v,wish,secs,duck=9,crouch=True):
    """in the air until it stands on something. wish(p, v, t) -> direction of the keys or None"""
    dt=.01; t=0; h=1; path=[p[:]]; p=p[:]; v=v[:]
    while t<secs:
        if h==1 and t>duck: h=3; p[2]+=18
        w=wish(p,v,t); v[2]-=400*dt
        if w is not None:
            l=math.hypot(*w); w=(w[0]/l,w[1]/l); k=30-(v[0]*w[0]+v[1]*w[1])
            if k>0: a=min(k,100*250*dt); v[0]+=a*w[0]; v[1]+=a*w[1]
        p,v=slide(p,v,dt,h); v[2]-=400*dt; t+=dt; path.append(p[:])
        if ground(p,v,h): return p,v,t,h,path
    return p,v,t,h,path
import math
def foot(p,h): return p[2]-(36 if h==1 else 18)
bad=0
print('--- headroom')
low={}
for (i,j),l in S.items():
    for z in l:
        if z-36<40 or cont(1,[[X[i]+dx,Y[j]+dy,z-2.5] for dx,dy in((8,0),(-8,0),(0,8),(0,-8))]).max()>-2: continue
        r=cont(1,np.stack([np.full(24,X[i]),np.full(24,Y[j]),z+2*np.arange(1,25)],1)); k=np.where(r==-2)[0]
        if len(k): low.setdefault((int(z-36),int(X[i]//120*120),int(Y[j]//120*120)),[]).append(int(2*(k[0])))
for k,v in sorted(low.items()): print('  height %d near %d %d: %d spots, a jump hits something after %d'%(*k,len(v),min(v)))
print('--- jumps (from the edge, straight, standing jump with a crouch in the air)')
def jump(nm,a,za,c,zc,need=(250,270,290,310,220,190,160)):
    """from the last place at the height za on the way from a to c"""
    global bad
    a,c=np.array(a,float),np.array(c,float); u=c-a; L=np.linalg.norm(u); u/=L; s=0
    for q in np.arange(0,L,1.):
        p=a+u*q
        if cont(1,[[p[0],p[1],za+36.6]])[0]==-1 and cont(1,[[p[0],p[1],za+33.]])[0]==-2: s=q
        elif q>s+3 and s>0: break
    p=a+u*(s-1); res=None
    for sp in need:
        for dk in(9,.05,.2,.3):
            e=run([p[0],p[1],za+36.7],[u[0]*sp,u[1]*sp,math.sqrt(2*800*45)],lambda *x:(u[0],u[1]),2.5,dk)
            if abs(foot(e[0],e[3])-zc)<10: res=(sp,'crouch' if dk<9 else ''); break
        if res: break
    if not res: bad+=1
    print('  %-34s %s'%(nm,'speed %d %s'%res if res else 'NOT possible'))
g=__import__('gen')
jump('bridge -> star 1',(-640,790),160,(-592,640),216); jump('high block -> star 1',(-770,605),160,(-592,640),216); jump('star 1 -> star 2',(-592,640),216,(-425,515),240)
jump('star 2 -> ring',(-425,515),240,(-150,285),162); jump('low block -> high block',(-845,445),104,(-770,605),160); jump('low block -> window wall',(-845,445),104,(-845,274),136)
jump('bridge end -> star at the enemy',(225,822),160,(430,796),160); jump('that star -> enemy deck',(430,796),160,(600,800),184)
jump('ring -> planet',(-225,226),155,(-60,60),203); jump('moon -> ring',(-560,-40),120,(-330,-20),126)
jump('station block -> deck block',(-960,-360),232,(-960,-655),264); jump('deck block -> station block',(-960,-655),264,(-960,-360),232); jump('deck -> star pad high',(-985,-890),184,(-1256,-950),176)
jump('star pad -> higher star pad',(-1190,-760),120,(-1256,-950),176); jump('box -> star pad',(-1190,-604),72,(-1190,-760),120); jump('flag block -> second deck',(-1372,0),248,(-1372,-420),168)
jump('wall step 1 -> 2',(-515,-1056),56,(-647,-1056),112); jump('wall step 2 -> 3',(-647,-1056),112,(-778,-1056),164); jump('wall step 3 -> deck',(-778,-1056),164,(-778,-890),184)
jump('pad 1 -> 2',(-90,-756),48,(-146,-622),64); jump('pad 2 -> 3',(-146,-622),64,(-96,-490),76); jump('pad 3 -> ring',(-96,-490),76,(-70,-330),88)
jump('box -> ring',(-222,-402),56,(-170,-270),95); jump('ledge -> corner ledge',(-1364,930),216,(-1290,1052),208); jump('ledge -> boost ledge alone (must fail)',(-1380,940),216,(-1380,1040),316)
print('--- surfs')
def surf(nm,p,v,wish,secs=4,duck=9):
    e=run(p,v,wish,secs,duck); pa=np.array(e[4]); print('  %-30s lands at %d %d height %d after %.1f s, speed %d, highest %d'%(nm,e[0][0],e[0][1],foot(e[0],e[3]),e[2],math.hypot(e[1][0],e[1][1]),pa[:,2].max()-36)); return pa
into=lambda x0,x1,d:(lambda p,v,t: d if x0<p[0]<x1 else None)
for sp in(250,300,350): surf('long surf, in with %d'%sp,[-1056,1048,236],[sp,0,0],into(-1080,-330,(0,1)))
for sp in(250,300): surf('flag block, over the flag surf, %d'%sp,[-1366,78,285],[0,sp,268],lambda p,v,t:(-1,0) if 190<p[1]<640 else None)
for sp in(250,300): surf('ledge, down the surf to the flag, %d'%sp,[-1366,622,262],[0,-sp,0],lambda p,v,t:(-1,0) if 190<p[1]<640 else None)
for sp in(280,350):
    for sd in(1,-1): surf('ridge, side %+d, %d'%(sd,sp),[-300,698+sd*92,38],[sp,-sd*110,268],into(-330,-110,(0,-sd)))
print('impossible jumps:',bad)
