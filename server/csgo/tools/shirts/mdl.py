import struct,numpy as np
def rd(b,f,o): return struct.unpack_from('<'+f,b,o)
class M:
    def __init__(s,base):
        d=s.d=open(base+'.mdl','rb').read(); s.vvd=v=open(base+'.vvd','rb').read(); s.vtx=x=open(base+'.dx90.vtx','rb').read()
        z=lambda o:d[o:d.index(b'\0',o)].decode('latin1')
        nt,ti,ncd,cdi,nsk,nsf,ski,nb,bi=rd(d,'9i',204)
        s.ti=ti;s.cdi=cdi
        s.tex=[z(ti+64*i+rd(d,'i',ti+64*i)[0]) for i in range(nt)]; s.cd=[z(rd(d,'i',cdi+4*i)[0]) for i in range(ncd)]
        s.skin=np.frombuffer(d,'<i2',nsk*nsf,ski).reshape(nsf,nsk)
        # vvd
        ver,ck,nl=rd(v,'3i',4); lv=rd(v,'8i',16); nfx,fxo,vo,to=rd(v,'4i',48)
        V=np.frombuffer(v,np.dtype([('w','<f4',3),('b','i1',3),('n','u1'),('p','<f4',3),('nr','<f4',3),('uv','<f4',2)]),(to-vo)//48,vo)
        if nfx:
            L=[]
            for i in range(nfx):
                l,sv,nv=rd(v,'3i',fxo+12*i)
                if l>=0: L.append(np.arange(sv,sv+nv))
            s.map=np.concatenate(L); V=V[s.map]
        else: s.map=np.arange(len(V))
        s.V=V; s.vo=vo
        # walk
        s.meshes=[]
        nbp,bpo=rd(x,'2i',28)
        for b in range(nb):
            bo=bi+16*b; nm,base_,mi=rd(d,'3i',bo+4); xb=bpo+8*b; xnm,xmo=rd(x,'2i',xb)
            for m in range(nm):
                mo=bo+mi+148*m; nme,mei=rd(d,'2i',mo+72); nv,vi=rd(d,'2i',mo+80); vs=vi//48
                xm=xb+xmo+8*m; xnl,xlo=rd(x,'2i',xm); xl=xm+xlo; nxm,xmeo=rd(x,'2i',xl)
                for k in range(nme):
                    ko=mo+mei+116*k; mat,_,mnv,mvo=rd(d,'4i',ko)
                    xk=xl+xmeo+9*k; nsg,sgo=rd(x,'2i',xk); T=[]
                    for g in range(nsg):
                        for hs in (33,25):
                            pass
                        go=xk+sgo+s.sgsize()*g
                        gv,gvo,gi,gio=rd(x,'4i',go); 
                        ids=np.frombuffer(x,np.dtype([('a','u1',4),('o','<u2'),('c','u1',3)]),gv,go+gvo)['o']
                        ix=np.frombuffer(x,'<u2',gi,go+gio); T.append(ids[ix].reshape(-1,3).astype(int)+vs+mvo)
                    if T: s.meshes.append((b,m,s.tex[s.skin[0][mat]],np.concatenate(T)))
    def sgsize(s): return 33 if rd(s.d,'i',4)[0]>=49 else 25
