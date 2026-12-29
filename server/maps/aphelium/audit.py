# do two pieces stand inside each other? is a gap too narrow for a player? (pieces, not pixels)
import numpy as np, itertools, sys
from scipy.optimize import linprog
import gen
def pts(b):
    from scipy.spatial import HalfspaceIntersection
    A=np.array([[*n,-d] for n,d,_ in b.pl]); r=linprog([0,0,0,-1],A_ub=np.c_[A[:,:3],np.ones(len(A))],b_ub=-A[:,3],bounds=[(None,None)]*3+[(0,None)]); return HalfspaceIntersection(A,r.x[:3]).intersections
D=[b for b in gen.detail]; P=[pts(b) for b in D]; Bx=[(p.min(0),p.max(0)) for p in P]
keep=[i for i in range(len(D)) if Bx[i][1][2]<470 and abs(Bx[i][0][0]+Bx[i][1][0])/2<1408 and abs(Bx[i][0][1]+Bx[i][1][1])/2<1086 and (Bx[i][1]-Bx[i][0])[2]>2 and not any('line' in t[0] or 'crest' in t[0] or t[0]=='CLIP' for _,_,t in D[i].pl)]
bad=[]
def name(i): t=max(D[i].pl,key=lambda q:-q[0][2])[2][0]; return '%s %s..%s'%(D[i].pl[2][2][0][3:],Bx[i][0].round().astype(int).tolist(),Bx[i][1].round().astype(int).tolist())
gaps=[]
for i,j in itertools.combinations(keep,2):
    if (Bx[i][0]>Bx[j][1]+40).any() or (Bx[j][0]>Bx[i][1]+40).any(): continue
    if P[i][:,0].mean()>60 and P[j][:,0].mean()>60: continue
    A=np.array([[*n,1] for n,d,_ in D[i].pl+D[j].pl]); d=np.array([d for n,d,_ in D[i].pl+D[j].pl])
    r=linprog([0,0,0,-1],A_ub=A,b_ub=d,bounds=[(None,None)]*3+[(None,50)])
    if r.status==0 and r.x[3]>.6: bad.append((r.x[3],name(i),name(j)))
    # gap: smallest distance on the ground plan at heights both have
    z0,z1=max(Bx[i][0][2],Bx[j][0][2]),min(Bx[i][1][2],Bx[j][1][2])
    if z1-z0>20:
        # separating distance by QP: nearest points
        from scipy.optimize import minimize
        n1=np.array([p[0] for p in D[i].pl]); d1=np.array([p[1] for p in D[i].pl]); n2=np.array([p[0] for p in D[j].pl]); d2=np.array([p[1] for p in D[j].pl])
        x0=np.r_[P[i].mean(0),P[j].mean(0)]
        q=minimize(lambda x:((x[:3]-x[3:])**2).sum(),x0,jac=lambda x:np.r_[2*(x[:3]-x[3:]),-2*(x[:3]-x[3:])],constraints=[{'type':'ineq','fun':lambda x:d1-n1@x[:3],'jac':lambda x:np.c_[-n1,0*n1]},{'type':'ineq','fun':lambda x:d2-n2@x[3:],'jac':lambda x:np.c_[0*n2,-n2]}],method='SLSQP')
        g=np.sqrt(max(q.fun,0)); 
        if q.success and .8<g<34: gaps.append((round(g,1),name(i),name(j)))
print('pieces',len(keep),'inside each other:',len(bad)); [print('  %.1f'%a,b,'|',c) for a,b,c in sorted(bad,reverse=True)[:40]]
print('gaps too narrow to walk through:',len(gaps)); [print('  ',*g) for g in sorted(gaps)[:40]]
