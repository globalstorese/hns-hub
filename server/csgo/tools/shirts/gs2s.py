# GoldSrc (CS 1.6) viewmodel -> Source (CS:GO, mdl 49) viewmodel: mesh, bones and animations as they are, sequences in the order the game's own model has
import struct,numpy as np
from PIL import Image
U=struct.unpack_from
def ang(r):   # radian euler -> matrix, z*y*x
    sr,cr,sp,cp,sy,cy=np.sin(r[0]),np.cos(r[0]),np.sin(r[1]),np.cos(r[1]),np.sin(r[2]),np.cos(r[2])
    return np.array([[cp*cy,sr*sp*cy-cr*sy,cr*sp*cy+sr*sy],[cp*sy,sr*sp*sy+cr*cy,cr*sp*sy-sr*cy],[-sp,sr*cp,cr*cp]])
def quat(r):
    sr,cr,sp,cp,sy,cy=[f(a/2) for a in r for f in (np.sin,np.cos)]
    return (sr*cp*cy-cr*sp*sy,cr*sp*cy+sr*cp*sy,cr*cp*sy-sr*sp*cy,cr*cp*cy+sr*sp*sy)
class GS:
    def __init__(s,p,mirror=False):
        d=s.d=open(p,'rb').read(); z=lambda b:b.split(b'\0')[0].decode('latin1')
        nb,bi=U('<2i',d,140); s.nseq,s.si=U('<2i',d,164); nt,ti=U('<2i',d,180); nbp,bpi=U('<2i',d,204); s.sk=U('<3i',d,192)
        sg=np.array([1,-1,1,-1,1,-1.]) if mirror else np.ones(6)
        s.name=[z(d[bi+112*i:bi+112*i+32]) for i in range(nb)]; s.par=[U('<i',d,bi+112*i+32)[0] for i in range(nb)]
        s.val=np.array([U('<6f',d,bi+112*i+64) for i in range(nb)])*sg; s.sc=np.array([U('<6f',d,bi+112*i+88) for i in range(nb)])*sg
        s.tex=[]
        for i in range(nt):
            o=ti+80*i; f,w,h,x=U('<4i',d,o+64); pal=np.frombuffer(d,'u1',768,x+w*h).reshape(256,3); s.tex.append((z(d[o:o+64]),pal[np.frombuffer(d,'u1',w*h,x).reshape(h,w)]))
        s.W=s.world(s.val); s.tri={}
        for b in range(nbp):
            nm,_,mi=U('<3i',d,bpi+76*b+64); q=mi; nmesh,mesh,nv,vinf,vi,nn,ninf,ni=U('<8i',d,q+72)
            V=np.frombuffer(d,'<f4',nv*3,vi).reshape(-1,3).astype(float).copy(); N=np.frombuffer(d,'<f4',nn*3,ni).reshape(-1,3).astype(float).copy()
            if mirror: V=V*[1,1,1]; 
            vb=d[vinf:vinf+nv]; nbn=d[ninf:ninf+nn]
            if mirror: V[:,1]*=-1; N[:,1]*=-1
            P=np.array([s.W[k][:,:3]@v+s.W[k][:,3] for v,k in zip(V,vb)]); Nw=np.array([s.W[k][:,:3]@v for v,k in zip(N,nbn)])
            for m in range(nmesh):
                nt_,tr,skin,_,_=U('<5i',d,mesh+20*m); t=U('<h',d,s.sk[2]+2*skin)[0]; tw,th=s.tex[t][1].shape[1],s.tex[t][1].shape[0]; o=tr
                while 1:
                    c=U('<h',d,o)[0]; o+=2
                    if c==0: break
                    fan=c<0; c=abs(c); X=[U('<4h',d,o+8*k) for k in range(c)]; o+=8*c
                    for k in range(2,c):
                        a=(X[0],X[k-1],X[k]) if fan else ((X[k-2],X[k-1],X[k]) if k%2==0 else (X[k-1],X[k-2],X[k]))
                        if mirror: a=a[::-1]
                        s.tri.setdefault(t,[]).append([(tuple(P[v]),tuple(Nw[n]),(u/tw,w/th),vb[v]) for v,n,u,w in a])
    def sides(s,which):
        """surfaces that show their picture mirrored get a mesh of their own: key (picture, mirrored)"""
        R={}
        for t,L in s.tri.items():
            for tr in L:
                p=np.array([v[0] for v in tr]); u=np.array([v[2] for v in tr]); a,b=u[1]-u[0],u[2]-u[0]; R.setdefault((t,1 if a[0]*b[1]-a[1]*b[0]<0 and s.tex[t][0].lower() in which else 0),[]).append(tr)
        s.tri=R
    def hide(s,names):
        """bones with the names of CS:GO's arms, far behind the player: arms put on this model follow them and are not seen"""
        s.real=len(s.name); n=len(names); s.name=s.name+list(names); s.par=s.par+[-1]*n; s.val=np.r_[s.val,[[-4000,0,0,0,0,0.]]*n]; s.sc=np.r_[s.sc,[[1/32.]*3+[1/1024.]*3]*n]; s.W=s.world(s.val)
    def longer(s,tex,by=26):
        """the open ends of the sleeves further back, so that they are not seen when the hands stand far away"""
        num={x[0].lower():i for i,x in enumerate(s.tex)}; t=num[tex]; key=lambda v:tuple(np.round(v[0],3)); up={}
        def root(k):
            while up.setdefault(k,k)!=k: k=up[k]
            return k
        for tr in s.tri[t]:
            for v in tr[1:]: up[root(key(v))]=root(key(tr[0]))
        C={}
        for k in list(up): C.setdefault(root(k),set()).add(k)
        glove=np.array([v[0] for q in ('view_glove.bmp','view_finger.bmp') for tr in s.tri[num[q]] for v in tr]); mv={}
        big=sorted(C.values(),key=len)[-2:]          # the two sleeves
        for c in big:
            K=np.array(sorted(c)); m=K.mean(0); ax=np.linalg.svd(K-m)[2][0]; p=(K-m)@ax
            if np.linalg.norm(glove-(m+ax*p.max()),axis=1).min()<np.linalg.norm(glove-(m+ax*p.min()),axis=1).min(): ax=-ax; p=-p
            for k,q in zip(K,p):
                if q>p.max()-.12*np.ptp(p): mv[tuple(k)]=ax*by
        s.tri[t]=[[(tuple(np.array(v[0])+mv[key(v)]) if key(v) in mv else v[0],)+tuple(v[1:]) for v in tr] for tr in s.tri[t]]
        return len(mv),[len(c) for c in C.values()]
    def world(s,v):
        W=[]
        for i,p in enumerate(s.par):
            m=np.c_[ang(v[i][3:]),v[i][:3]]
            if p>=0: m=np.c_[W[p][:,:3]@m[:,:3],W[p][:,:3]@m[:,3]+W[p][:,3]]
            W.append(m)
        return W
    def seq(s,n):
        for i in range(s.nseq):
            o=s.si+176*i
            if s.d[o:o+32].split(b'\0')[0].decode()==n: return o,U('<f',s.d,o+32)[0],U('<i',s.d,o+56)[0],U('<i',s.d,o+124)[0]
    def streams(s,n):
        o,fps,fr,ai=s.seq(n); R=[]
        for b in range(len(s.name)):
            if b>=getattr(s,'real',1e9): R.append([b'']*6); continue
            q=ai+12*b; off=U('<6H',s.d,q); r=[]
            for c in off:
                if not c: r.append(b''); continue
                e=q+c; k=0
                while k<fr: v,t=s.d[e],s.d[e+1]; assert t; k+=t; e+=2+2*v
                r.append(s.d[q+c:e])
            R.append(r)
        return fps,fr,R
    def pose(s,n,f):
        fps,fr,R=s.streams(n); v=s.val.copy()
        for b in range(len(s.name)):
            for c in range(6):
                x=R[b][c]; k=f; o=0
                if not x: continue
                while x[o+1]<=k: k-=x[o+1]; o+=2+2*x[o]
                v[b][c]+=U('<h',x,o+2+2*min(k,x[o]-1))[0]*s.sc[b][c]
        return s.world(v)
def write(g,out,name,shift,texn,seqs,events={},pose=None,share=None):
    """texn: for a mesh its picture names, one for each skin; seqs: (label, activity, weight, flags, 1.6 sequence, fade in, fade out)"""
    base=np.array(shift,float); nb=len(g.name)+1; mats=sorted(g.tri); fam=len(texn(mats[0])); chk=__import__("zlib").crc32(name.encode())&0x7fffffff
    verts=[];meshes=[]
    for t in mats:
        seen={};idx=[];v0=len(verts)
        for tr in g.tri[t]:
            for v in tr:
                k=(tuple(np.round(v[0],5)),tuple(np.round(v[1],4)),v[2],v[3])
                if k not in seen: seen[k]=len(verts)-v0; verts.append(v)
                idx.append(seen[k])
        meshes.append((t,v0,len(verts)-v0,idx))
    P=np.array([v[0] for v in verts]); N=np.array([v[1] for v in verts]); N/=np.linalg.norm(N,axis=1)[:,None]; UV=np.array([v[2] for v in verts]); B=[v[3]+1 for v in verts]
    # ---- vvd
    a=np.zeros(len(verts),np.dtype([('w','<f4',3),('b','i1',3),('n','u1'),('p','<f4',3),('nr','<f4',3),('uv','<f4',2)]))
    a['w'][:,0]=1; a['b'][:,0]=B; a['n']=1; a['p']=P; a['nr']=N; a['uv']=UV
    tan=np.cross(N,[0,0,1.]); l=np.linalg.norm(tan,axis=1); tan[l<.01]=[1,0,0]; tan/=np.linalg.norm(tan,axis=1)[:,None]; T=np.c_[tan,np.ones(len(N))].astype('<f4')
    n=len(verts); open((share or out)+'.vvd','wb').write(struct.pack('<4s3i8i4i',b'IDSV',4,chk,1,*[n]*8,0,64,64,64+48*n)+a.tobytes()+T.tobytes())
    # ---- vtx
    x=bytearray(struct.pack('<2i2Hi4i',7,24,53,9,3,chk,1,0,1)+struct.pack('<i',0)); x[24:28]=struct.pack('<i',36+0)
    # header 36, body part 8, model 8, lod 12, mesh 9 each, then the rest
    bp=36; x+=struct.pack('<2i',1,8); x+=struct.pack('<2i',1,8); x+=struct.pack('<2if',len(meshes),12,-1.0); me=len(x); x+=bytes(9*len(meshes)); struct.pack_into('<2i',x,28,1,bp)
    for i,(t,v0,nv,idx) in enumerate(meshes):
        q=me+9*i; sg=len(x); struct.pack_into('<2iB',x,q,1,sg-q,0); x+=bytes(33+35)
        vo=len(x); used=sorted({B[v0+k] for k in range(nv)}); hw={b:j for j,b in enumerate(used)}
        for k in range(nv): x+=struct.pack('<4BH3B',0,1,2,1,k,hw[B[v0+k]],0,0)
        io=len(x); x+=struct.pack('<%dH'%len(idx),*idx); st=sg+33; bo=len(x)
        for b in used: x+=struct.pack('<2i',hw[b],b)
        struct.pack_into('<6iB2i',x,sg,nv,vo-sg,len(idx),io-sg,1,33,2,0,0)
        struct.pack_into('<4ihB4i',x,st,len(idx),0,nv,0,1,1,len(used),bo-st,0,0)
    mr=len(x); x+=struct.pack('<2i',0,8); struct.pack_into('<i',x,24,mr); struct.pack_into('<i',x,20,1)
    open((share or out)+'.dx90.vtx','wb').write(x)
    # ---- mdl
    d=bytearray(408+256); Z=[]
    def al(k=4):
        while len(d)%k: d.append(0)
    def st(o,s,rel=0): Z.append((o,s,rel))
    I=lambda o,*v: struct.pack_into('<%di'%len(v),d,o,*v); F=lambda o,*v: struct.pack_into('<%df'%len(v),d,o,*v)
    d[0:4]=b'IDST'; I(4,49,chk); d[12:76]=name.encode().ljust(64,b'\0'); lo,hi=P.min(0)-8+base,P.max(0)+8+base
    F(80,0,0,0); F(92,*((lo+hi)/2)); F(104,*lo); F(116,*hi); I(152,1)
    al(16); bo=len(d); d+=bytes(216*nb); W=[np.c_[np.eye(3),np.zeros(3)]]+list(g.W)          # the shape stands where it stood in 1.6; only the first bone is moved
    for b in range(nb):
        o=bo+216*b; st(o,'kaytos_move' if b==0 else g.name[b-1],o); I(o+4,-1 if b==0 else g.par[b-1]+1,*[-1]*6)
        v=np.r_[base,0,0,0] if b==0 else g.val[b-1]; s=np.r_[[1/32.]*3,[1/1024.]*3] if b==0 else g.sc[b-1]
        F(o+32,*v[:3]); F(o+44,*quat(v[3:])); F(o+60,*v[3:]); F(o+72,*s)
        R=W[b][:,:3].T; F(o+96,*np.c_[R,-R@W[b][:,3]].reshape(-1)); F(o+144,0,0,0,1); I(o+160,0x40500); st(o+176,'default',o); I(o+180,1)
    I(156,nb,bo); I(168,len(d))
    hs=len(d); d+=bytes(12+68); st(hs,'default',hs); I(hs+4,1,12); I(hs+12,0,0); F(hs+20,-1,-1,-1,1,1,1); I(172,1,hs)
    srcs=[]; [srcs.append(q[4]) for q in seqs if q[4] not in srcs]
    ad=len(d); d+=bytes(100*len(srcs)); I(180,len(srcs),ad); info={}
    for i,sn in enumerate(srcs):
        fps,fr,R=g.streams(sn); info[sn]=(fps,fr); o=ad+100*i; I(o,-o); st(o+4,'@'+sn,o); F(o+8,fps); I(o+12,1 if sn=='idle' else 0,fr); al()
        I(o+56,len(d)-o); last=None
        for b in range(nb-1):
            r=R[b]
            if not any(r): continue
            q=len(d); fl=(8 if any(r[3:]) else 0)|(4 if any(r[:3]) else 0); d+=struct.pack('<2Bh',b+1,fl,0)
            for grp in ([3,4,5],[0,1,2]):
                if any(r[c] for c in grp): d+=bytes(6)
            p=q+4
            for grp in ([3,4,5],[0,1,2]):
                if not any(r[c] for c in grp): continue
                for j,c in enumerate(grp):
                    if r[c]: assert len(d)-p<32767; struct.pack_into('<h',d,p+2*j,len(d)-p); d+=r[c]
                p+=6
            al()
            if last is not None: assert q-last<32767; struct.pack_into('<h',d,last+2,q-last)
            last=q
        al()
    sd=len(d); d+=bytes(212*len(seqs)); I(188,len(seqs),sd)
    for i,(lab,act,w,fl,sn,fi,fo) in enumerate(seqs):
        o=sd+212*i; I(o,-o); st(o+4,lab,o); st(o+8,act,o); I(o+12,fl|(1 if sn=='idle' else 0),-1,w)
        ev=events.get(lab,[]); I(o+24,len(ev),len(d)-o); ea=len(d); d+=bytes(80*len(ev))
        for k,(cy,ty,opt) in enumerate(ev): q=ea+80*k; F(q,cy); I(q+4,ty,0); d[q+12:q+76]=opt.encode().ljust(64,b'\0'); st(q+76,'',q)
        F(o+32,*lo,*hi); I(o+56,1,len(d)-o); d+=struct.pack('<2h',srcs.index(sn),0); I(o+68,1,1,-1,-1); F(o+104,fi,fo)
        I(o+156,len(d)-o); d+=struct.pack('<%df'%nb,*[1.]*nb)
        for f in (152,160,168,172,184): I(o+f,len(d)-o)
    al(); to=len(d); d+=bytes(64*len(mats)*fam)
    for i,t in enumerate(mats):
        for f,x in enumerate(texn(t)): j=f*len(mats)+i; st(to+64*j,x,to+64*j)
    co=len(d); d+=bytes(4); st(co,'models\\player\\kaytos\\',0); so=len(d); d+=struct.pack('<%dh'%(len(mats)*fam),*range(len(mats)*fam)); al()
    I(204,len(mats)*fam,to,1,co,len(mats),fam,so)
    b0=len(d); d+=bytes(16+148+116*len(meshes)); I(232,1,b0); st(b0,'studio',b0); I(b0+4,1,1,16); m=b0+16; d[m:m+64]=b'reference'.ljust(64,b'\0'); I(m+72,len(meshes),148,n,0,0)
    F(m+68,float(np.linalg.norm(P,axis=1).max()))
    for i,(t,v0,nv,idx) in enumerate(meshes):
        q=m+148+116*i; I(q,i,m-q,nv,v0,0,0,0,0,i); F(q+36,*P[v0:v0+nv].mean(0)); I(q+48,0,*[nv]*8)
    I(240,0,len(d)); 
    if pose: po=len(d); d+=bytes(20); st(po,pose,po); F(po+8,0,1,0); I(300,1,po)
    else: I(300,0,len(d))
    for f in (252,256,264,272,280,288,296,324,340,356,388): I(f,len(d))
    st(308,'default',0); st(348,'',0); F(328,1.); I(332,1); I(400,408); st(408+20,name,408); I(408+4,len(d))
    names=['kaytos_move']+g.name; I(364,len(d)); d+=bytes(sorted(range(nb),key=lambda b:names[b].lower())); al()
    kv=len(d); I(312,kv,0)
    tab={}
    for o,s,rel in Z:
        if s not in tab: tab[s]=len(d); d+=s.encode('latin1')+b'\0'
        I(o,tab[s]-rel)
    al(); I(76,len(d)); open(out+'.mdl','wb').write(d)
    return n,sum(len(q[3])//3 for q in meshes),len(d)
