import random, sys
sys.argv=['x']; exec(open('/tmp/verify.py').read().split('M=B(')[0])
M=B('kaytos_tj.bsp')
offs={'hns_floppytown':(528,-2160,-2384),'rayish_brick-world':(-2336,1696,-2208),'rayish_ruins':(2240,3072,-1440)}
random.seed(3)
for m,o in offs.items():
    O=B(m+'.bsp'); same=diff=0; tested=0
    for line in open(f'/home/claude/hns-hub/server/trickjump/{m}.triggers'):
        s=line.split()
        if not s or s[0] not in ('H','K'): continue
        h=1 if s[0]=='H' else 3
        n=list(map(float,s[2:5])); d=float(s[5]); nv=int(s[6]); v=list(map(float,s[7:7+3*nv])); P=[v[k*3:k*3+3] for k in range(nv)]
        d2=d+sum(n[k]*o[k] for k in range(3)); P2=[[p[k]+o[k] for k in range(3)] for p in P]
        for _ in range(3):
            k=random.randrange(1,nv-1); r1,r2=random.random(),random.random()
            if r1+r2>1: r1,r2=1-r1,1-r2
            c=[P[0][i]+r1*(P[k][i]-P[0][i])+r2*(P[k+1][i]-P[0][i]) for i in range(3)]
            c2=[P2[0][i]+r1*(P2[k][i]-P2[0][i])+r2*(P2[k+1][i]-P2[0][i]) for i in range(3)]
            # the shifted point must lie on the shifted plane
            assert abs((sum(n[i]*c2[i] for i in range(3))-d2)-(sum(n[i]*c[i] for i in range(3))-d))<0.01
            for eps in (0.5,-1.5):
                a=O.hull(h,[c[i]+n[i]*eps for i in range(3)]); b=M.hull(h,[c2[i]+n[i]*eps for i in range(3)])
                tested+=1; same+= a==b; diff+= a!=b
    print(f"{m:20s} trigger checks {tested}  same as original {same}  different {diff}")
