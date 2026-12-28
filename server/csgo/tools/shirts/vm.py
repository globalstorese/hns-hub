# a viewmodel moved by (x forward, y left, z up): one new bone above all root bones; animations (in the game's own include file) stay as they are
import struct,numpy as np
def I(d,o,k=1): 
    r=struct.unpack_from('<%di'%k,d,o); return r[0] if k==1 else r
def P(d,o,v): struct.pack_into('<i',d,o,v)
def cstr(d,o): return bytes(d[o:d.index(b'\0',o)])
def move(src,dst,name,shift,tex=None,cds=None,share=None):
    # share: the shape files (.vvd, .vtx) are the same for every position; the game finds them by the name written inside the .mdl
    d=bytearray(open(src+'.mdl','rb').read()); v=bytearray(open(src+'.vvd','rb').read()); x=open(src+'.dx90.vtx','rb').read()
    nb,bo=I(d,156,2)
    while len(d)%16: d.append(0)
    no=len(d); d.extend(bytes(216*(nb+1)))
    def add(t):
        o=len(d); d.extend(t.encode()+b'\0'); return o
    # the new root
    o=no; quat=(0,0,0,1)
    struct.pack_into('<i',d,o,0); P(d,o+4,-1)
    struct.pack_into('<6i',d,o+8,*[-1]*6)
    struct.pack_into('<3f',d,o+32,*shift); struct.pack_into('<4f',d,o+44,*quat); struct.pack_into('<3f',d,o+60,0,0,0)
    struct.pack_into('<3f',d,o+72,1/32.,1/32.,1/32.); struct.pack_into('<3f',d,o+84,1/1024.,1/1024.,1/1024.)
    struct.pack_into('<12f',d,o+96,1,0,0,-shift[0],0,1,0,-shift[1],0,0,1,-shift[2]); struct.pack_into('<4f',d,o+144,*quat)
    flags=0
    for b in range(nb):
        s=bo+216*b; t=no+216*(b+1); d[t:t+216]=d[s:s+216]
        P(d,t,I(d,s)+s-t); par=I(d,s+4); P(d,t+4,par+1 if par>=0 else 0)
        flags|=I(d,s+160)
        for f in (168,176):       # procindex, surfacepropidx
            if I(d,s+f): P(d,t+f,I(d,s+f)+s-t)
    P(d,o+160,flags & 0xFFFFF)
    P(d,o,0)
    r=add('kaytos_move'); P(d,no,r-no); sp=add('default'); P(d,no+176,sp-no)
    # everything that names a bone by number
    nhs,hs=I(d,172,2)
    for k in range(nhs):
        q=hs+12*k; c,hi=I(d,q+4,2)
        for h in range(c): P(d,q+hi+68*h,I(d,q+hi+68*h)+1)
    na,ao=I(d,240,2)
    for k in range(na): P(d,ao+92*k+8,I(d,ao+92*k+8)+1)
    P(d,156,nb+1); P(d,160,no)
    names=[cstr(d,no+216*b+I(d,no+216*b)).decode().lower() for b in range(nb+1)]
    while len(d)%4: d.append(0)
    bt=len(d); d.extend(bytes(sorted(range(nb+1),key=lambda b:names[b]))); 
    P(d,364,bt)
    h2=I(d,400)
    if h2: P(d,h2+16,0)                       # no table of bones side by side: the engine then reads the bones themselves
    # name, pictures
    nm=name.replace('\\','/'); d[12:76]=nm.encode().ljust(64,b'\0')[:64]
    if h2 and I(d,h2+20): P(d,h2+20,add(nm)-h2)
    nt,ti,ncd,cdi=I(d,204,4)
    if tex:
        for k in range(nt):
            q=ti+64*k; old=cstr(d,q+I(d,q)).decode()
            if old in tex: P(d,q,add(tex[old])-q)
    if cds is not None:
        while len(d)%4: d.append(0)
        off=[add(c) for c in cds]
        while len(d)%4: d.append(0)
        n=len(d); d.extend(struct.pack('<%di'%len(off),*off)); P(d,212,len(off)); P(d,216,n)
    while len(d)%4: d.append(0)
    P(d,76,len(d))
    vo,to=I(v,56,2)
    a=np.frombuffer(v,'u1').copy().reshape(-1); base=vo; n=(to-vo)//48
    A=a[vo:vo+48*n].reshape(n,48); 
    for k in range(3): A[:,12+k]=np.where(A[:,15]>k,A[:,12+k]+1,A[:,12+k])
    a[vo:vo+48*n]=A.reshape(-1); v=a.tobytes()
    y=bytearray(x); sg=0; ch=0
    nbp,bpo=I(y,28,2)
    for b in range(nbp):
        q=bpo+8*b; nm_,mo=I(y,q,2)
        for m in range(nm_):
            q2=q+mo+8*m; nl,lo=I(y,q2,2)
            for l in range(nl):
                q3=q2+lo+12*l; nme,meo=I(y,q3,2)
                for e in range(nme):
                    q4=q3+meo+9*e; ns,so=I(y,q4,2)
                    for g in range(ns):
                        q5=q4+so+33*g; nst,sto=I(y,q5+16,2)
                        for t in range(nst):
                            q6=q5+sto+35*t; c=I(y,q6+19); co=I(y,q6+23)
                            for z in range(c):
                                w=q6+co+8*z; P(y,w+4,I(y,w+4)+1); ch+=1
    for e_,b_ in (('.mdl',bytes(d)),('.vvd',v),('.dx90.vtx',bytes(y))): open((share if share and e_!='.mdl' else dst)+e_,'wb').write(b_)
    return ch
