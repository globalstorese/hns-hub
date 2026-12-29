import re; src=open('check.py').read().split("E=[dict")[0]; import sys; sys.argv=['x','kaytos_capture_orbit.bsp']; exec(src)
g=np.random.default_rng(3); P=g.uniform([-1390,-1070,1],[0,1070,470],(2000000,3)); Q=P*[-1,-1,1]
for h in(1,3):
    a,c=cont(h,P),cont(h,Q); d=a!=c; print(h,d.sum()); 
    if d.sum(): p=P[d]; k=(p//[60,60,40]).astype(int); u,n=np.unique(k,axis=0,return_counts=True); o=n.argsort()[::-1][:8]; print([(tuple(u[i]*[60,60,40]),n[i]) for i in o])
E=[dict(re.findall('"([^"]*)" "([^"]*)"',m)) for m in b.L['ent'].decode('latin1').split('}')]
for e in E:
    if e.get('classname')=='func_ladder': m=b.models[int(e['model'][1:])]; print(m['mn'],m['mx'],end=' | ')
P=[[1312,0,z] for z in range(36,300,24)]; print(cont(1,P),cont(1,np.array(P)*[-1,1,1])); print(cont(1,[[1340,0,286],[1340,40,286],[-1340,0,286]]))
