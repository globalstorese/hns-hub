# GoldSrc studio model -> skinned triangles for any pose
import struct, numpy as np, math
class Mdl:
    def __init__(s,path):
        d=s.d=open(path,'rb').read(); h=struct.unpack('<21i',d[136:136+84])
        k="flags nb bi nbc bci nhb hbi nseq seqi nsg sgi ntex texi texd nskr nskf skini nbp bpi natt atti".split(); s.h=dict(zip(k,h)); H=s.h
        s.bones=[]
        for i in range(H['nb']):
            o=H['bi']+112*i; s.bones.append((d[o:o+32].split(b'\0')[0].decode(),struct.unpack('<i',d[o+32:o+36])[0],struct.unpack('<6f',d[o+64:o+88]),struct.unpack('<6f',d[o+88:o+112])))
        s.seqs={}
        for i in range(H['nseq']):
            o=H['seqi']+176*i; n=d[o:o+32].split(b'\0')[0].decode(); s.seqs[n]=dict(fps=struct.unpack('<f',d[o+32:o+36])[0],nf=struct.unpack('<i',d[o+56:o+60])[0],nbl=struct.unpack('<i',d[o+120:o+124])[0],ai=struct.unpack('<i',d[o+124:o+128])[0])
        s.tex=[]
        for i in range(H['ntex']):
            o=H['texi']+80*i; fl,w,hh,ix=struct.unpack('<4i',d[o+64:o+80]); px=np.frombuffer(d,np.uint8,w*hh,ix).reshape(hh,w); pal=np.frombuffer(d,np.uint8,768,ix+w*hh).reshape(256,3); s.tex.append((d[o:o+64].split(b'\0')[0].decode(),fl,w,hh,pal[px]))
        skin=struct.unpack('<%dh'%H['nskr'],d[H['skini']:H['skini']+2*H['nskr']])
        s.tris=[]
        for bp in range(H['nbp']):
            o=H['bpi']+76*bp; nm=d[o:o+64].split(b'\0')[0].decode(); nmod,base,mi=struct.unpack('<3i',d[o+64:o+76])
            m=mi; name=d[m:m+64].split(b'\0')[0].decode(); _t,_r,nmesh,meshi,nv,vb,vi,nn,nb2,ni,_a,_b=struct.unpack('<ifiiiiiiiiii',d[m+64:m+112]); print('bodypart',nm,nmod,name,nmesh,nv)
            vbone=np.frombuffer(d,np.uint8,nv,vb); V=np.frombuffer(d,np.float32,nv*3,vi).reshape(-1,3); nbone=np.frombuffer(d,np.uint8,nn,nb2); N=np.frombuffer(d,np.float32,nn*3,ni).reshape(-1,3)
            for q in range(nmesh):
                nt,ti,sr,nno,nix=struct.unpack('<5i',d[meshi+20*q:meshi+20*q+20]); t=skin[sr]; tw,th=s.tex[t][2],s.tex[t][3]; p=ti; idx=[]
                while True:
                    c=struct.unpack('<h',d[p:p+2])[0]; p+=2
                    if c==0: break
                    fan=c<0; c=abs(c); vs=[struct.unpack('<4h',d[p+8*z:p+8*z+8]) for z in range(c)]; p+=8*c
                    for z in range(c-2):
                        tri=(vs[0],vs[z+1],vs[z+2]) if fan else ((vs[z],vs[z+1],vs[z+2]) if z%2==0 else (vs[z+1],vs[z],vs[z+2])); idx+=tri
                a=np.array(idx); s.tris.append(dict(tex=t,v=V[a[:,0]],vb=vbone[a[:,0]].astype(int),n=N[a[:,1]],nb=nbone[a[:,1]].astype(int),uv=np.stack([a[:,2]/tw,a[:,3]/th],1).astype(np.float32)))
    def _val(s,o,frame):
        d=s.d
        while True:
            valid,total=d[o],d[o+1]
            if total<=frame: frame-=total; o+=2*(valid+1); 
            else: break
            if total==0: return 0
        return struct.unpack('<h',d[o+2+2*min(frame,valid-1):o+4+2*min(frame,valid-1)])[0]
    def local(s,seq,frame,blend=0):
        q=s.seqs[seq]; nb=s.h['nb']; f0=int(frame)%max(1,q['nf']-1 if q['nf']>1 else 1); fr=frame-int(frame); out=[]
        for b in range(nb):
            ao=q['ai']+12*(nb*blend+b); off=struct.unpack('<6H',s.d[ao:ao+12]); val,sc=s.bones[b][2],s.bones[b][3]; r=[]
            for f in (f0,min(f0+1,q['nf']-1)): r.append([val[j]+(s._val(ao+off[j],f)*sc[j] if off[j] else 0) for j in range(6)])
            p=[r[0][j]*(1-fr)+r[1][j]*fr for j in range(3)]; qa,qb=quat(r[0][3:]),quat(r[1][3:]); 
            if np.dot(qa,qb)<0: qb=-qb
            qq=qa*(1-fr)+qb*fr; out.append((np.array(p),qq/np.linalg.norm(qq)))
        return out
    def pose(s,loc):
        M=[]
        for b,(p,q) in enumerate(loc):
            m=np.eye(4); m[:3,:3]=qmat(q); m[:3,3]=p; pa=s.bones[b][1]; M.append(M[pa]@m if pa>=0 else m)
        return np.array(M)
    def skin(s,M,t):
        a=M[t['vb']]; v=np.einsum('nij,nj->ni',a[:,:3,:3],t['v'])+a[:,:3,3]; b=M[t['nb']]; return v.astype(np.float32),np.einsum('nij,nj->ni',b[:,:3,:3],t['n']).astype(np.float32)
def quat(a):
    x,y,z=[v/2 for v in a]; sr,cr,sp,cp,sy,cy=math.sin(x),math.cos(x),math.sin(y),math.cos(y),math.sin(z),math.cos(z)
    return np.array([sr*cp*cy-cr*sp*sy,cr*sp*cy+sr*cp*sy,cr*cp*sy-sr*sp*cy,cr*cp*cy+sr*sp*sy])
def qmat(q):
    x,y,z,w=q; return np.array([[1-2*(y*y+z*z),2*(x*y-z*w),2*(x*z+y*w)],[2*(x*y+z*w),1-2*(x*x+z*z),2*(y*z-x*w)],[2*(x*z-y*w),2*(y*z+x*w),1-2*(x*x+y*y)]])
def nlerp(a,b,t):
    r=[]
    for (p,q),(p2,q2) in zip(a,b):
        if np.dot(q,q2)<0: q2=-q2
        qq=q*(1-t)+q2*t; r.append((p*(1-t)+p2*t,qq/np.linalg.norm(qq)))
    return r
if __name__=='__main__':
    m=Mdl('/home/claude/hns-client/fastdl/public/models/player/ktb_urban/ktb_urban.mdl')
    for q in ('run','crouchrun','ref_aim_knife','crouch_aim_knife','idle1'):
        M=m.pose(m.local(q,3.5,4 if m.seqs[q]['nbl']>1 else 0)); v=np.concatenate([m.skin(M,t)[0] for t in m.tris]); print(q,m.seqs[q],v.min(0).round(1),v.max(0).round(1),len(v)//3)
    print([(t[0],t[2],t[3]) for t in m.tex])
