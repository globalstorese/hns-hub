import math, random, sys
F = sys.argv[1] if len(sys.argv) > 1 else 'out.triggers'
polys=[]; names={}
for line in open(F):
    s=line.split()
    if not s or s[0].startswith(';'): continue
    if s[0]=='T': names[int(s[1])]=s[3]
    elif s[0] in ('P','H','K'):
        t=int(s[1]); n=list(map(float,s[2:5])); d=float(s[5]); nv=int(s[6]); v=list(map(float,s[7:7+3*nv]))
        pts=[v[k*3:k*3+3] for k in range(nv)]
        ax=max(range(3),key=lambda k:abs(n[k]))
        polys.append(dict(typ=s[0],h=s[0]!='P',t=t,n=n,d=d,pts=pts,ax=ax,mn=[min(p[k] for p in pts) for k in range(3)],mx=[max(p[k] for p in pts) for k in range(3)]))
sgn=lambda v: 1 if v>0.001 else -1 if v<-0.001 else 0
def poly_dist(p,pt):
    ax=p['ax']; u=1 if ax==0 else 0; w=1 if ax==2 else 2
    pos=neg=0; best=1e9; P=p['pts']; nv=len(P)
    for i in range(nv):
        a=P[i]; b=P[(i+1)%nv]
        ex=b[u]-a[u]; ey=b[w]-a[w]; px=pt[u]-a[u]; py=pt[w]-a[w]
        c=ex*py-ey*px
        if c>0.01: pos+=1
        elif c<-0.01: neg+=1
        l2=ex*ex+ey*ey; t=0
        if l2>0: t=max(0,min(1,(px*ex+py*ey)/l2))
        best=min(best,math.hypot(px-t*ex,py-t*ey))
    return 0.0 if (not pos or not neg) else best
H1=[16,16,36]
hull_trg=set(p['t'] for p in polys if p['h'])
def detect(c,onground,H=H1):
    crouch = H[2] < 27
    amin=[c[k]-H[k]-1 for k in range(3)]; amax=[c[k]+H[k]+1 for k in range(3)]
    best=None;bs=1e9;bf=None;bfs=1e9
    for p in polys:
        n=p['n']
        sup=sum(H[k]*abs(n[k]) for k in range(3))
        if p['h']:
            if (p['typ']=='K') != crouch: continue
            if c[0]<p['mn'][0]-2 or c[0]>p['mx'][0]+2 or c[1]<p['mn'][1]-2 or c[1]>p['mx'][1]+2: continue
            dist=sum(n[k]*c[k] for k in range(3))-p['d']
            if dist<-2 or dist>2.5: continue
            d=poly_dist(p,c)
            if d>1.0: continue
        else:
            if p['t'] in hull_trg: continue
            if amax[0]<p['mn'][0]-2 or amin[0]>p['mx'][0]+2 or amax[1]<p['mn'][1]-2 or amin[1]>p['mx'][1]+2 or amax[2]<p['mn'][2]-2 or amin[2]>p['mx'][2]+3: continue
            dist=sum(n[k]*c[k] for k in range(3))-p['d']-sup
            if dist<-2 or dist>2.5: continue
            pt=[c[k]-H[k]*sgn(n[k]) for k in range(3)]
            fx=H[0] if abs(n[0])<0.001 else 0; fy=H[1] if abs(n[1])<0.001 else 0
            d=poly_dist(p,pt)
            if d>math.hypot(fx,fy)+1: continue
        sc=d+abs(dist)
        if n[2]>=0.7 and sc<bfs: bfs=sc;bf=p
        if sc<bs: bs=sc;best=p
    if onground and bf: return bf['t']
    return best['t'] if best else None

if __name__=='__main__':
    random.seed(1)
    ok=bad=0; wrong={}
    air=0; duck_ok=duck_bad=0
    for p in [q for q in polys if q['h']]:
        P=p['pts']; n=p['n']; crouched=p['typ']=='K'
        for it in range(6):
            # random point inside (fan triangle)
            k=random.randrange(1,len(P)-1); r1,r2=random.random(),random.random()
            if r1+r2>1: r1,r2=1-r1,1-r2
            c=[P[0][i]+r1*(P[k][i]-P[0][i])+r2*(P[k+1][i]-P[0][i]) for i in range(3)]
            c=[c[i]+n[i]*0.05 for i in range(3)]
            if crouched:
                if detect(c,n[2]>=0.7,[16,16,18])==p['t']: duck_ok+=1
                else: duck_bad+=1
                continue
            got=detect(c,n[2]>=0.7)
            if got==p['t']: ok+=1
            else:
                bad+=1; wrong[(names[p['t']],names.get(got))]=wrong.get((names[p['t']],names.get(got)),0)+1
            if detect([c[0],c[1],c[2]+20],False) is not None: air+=1
    print('standing ok',ok,'other',bad,'| ducked ok',duck_ok,'other',duck_bad,'| hits 20u in air',air)
    for k,v in sorted(wrong.items(),key=lambda x:-x[1])[:25]: print(' ',k,v)
