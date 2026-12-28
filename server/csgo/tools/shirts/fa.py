# reads the first frame of an animation in CS:GO's own format (frame animation)
import struct,numpy as np
from mdl import M
def h2f(h): return np.frombuffer(struct.pack('<H',h),'<f2')[0].item()
def v48(d,o): return np.array([h2f(x) for x in struct.unpack_from('<3H',d,o)])
def q48(d,o):
    x,y,z=struct.unpack_from('<3H',d,o); w=z>>15; z&=0x7fff; q=np.array([(x-32768)/32768,(y-32768)/32768,(z-16384)/16384]); return np.r_[q,(-1 if w else 1)*np.sqrt(max(0,1-q@q))]
def q48s(d,o):
    A=struct.unpack_from('<3H',d,o); v=[((x&0x7fff)-16384)/23168 for x in A]; i=(A[0]>>15)*2+(A[1]>>15); q=[0]*4
    for k in range(3): q[(i+k)%4]=v[k]
    w=np.sqrt(max(0,1-sum(x*x for x in v))); q[(i+3)%4]=-w if A[2]>>15 else w; return np.array(q)
def qm(q): x,y,z,w=q; return np.array([[1-2*(y*y+z*z),2*(x*y-z*w),2*(x*z+y*w)],[2*(x*y+z*w),1-2*(x*x+z*z),2*(y*z-x*w)],[2*(x*z-y*w),2*(y*z+x*w),1-2*(x*x+y*y)]])
def frame(d,ani,an,fr=0):
    I=lambda o,k=1:struct.unpack_from('<%di'%k,d,o); nb,bo=I(156,2); o=I(184)[0]+100*an; z=lambda o:d[o:d.index(b'\0',o)].decode('latin1')
    blk,ai=I(o+52,2); si,sf=I(o+80,2)
    if sf: blk,ai=I(o+si,2)
    if blk==0: D=d; p=o+ai
    else: bs,_=I(I(356)[0]+8*blk,2); D=ani; p=bs+ai
    co,fo,fl=struct.unpack_from('<3i',D,p); bf=D[p+24:p+24+nb]; c=p+co; f=p+fo+fl*fr; out=[]
    print(z(o+I(o+4)[0]),'blk',blk,'const',co,'frames',fo,'len',fl,'flags',sorted(set(bf)))
    for b in range(nb):
        q=bo+216*b; pos=np.array(struct.unpack_from('<3f',d,q+32)); quat=np.array(struct.unpack_from('<4f',d,q+44)); k=bf[b]
        if k&2: quat=q48(D,c); c+=6
        elif k&0x40: quat=q48s(D,c); c+=6
        if k&1: pos=v48(D,c); c+=6
        elif k&0x20: pos=np.array(struct.unpack_from('<3f',D,c)); c+=12
        if k&8: quat=q48(D,f); f+=6
        elif k&0x80: quat=q48s(D,f); f+=6
        if k&4: pos=v48(D,f); f+=6
        elif k&0x10: pos=np.array(struct.unpack_from('<3f',D,f)); f+=12
        out.append((z(q+I(q)[0]),I(q+4)[0],pos,quat))
    W={}
    L=[]
    for n,par,pos,q in out:
        m=np.c_[qm(q),pos]
        if par>=0: w=L[par]; m=np.c_[w[:,:3]@m[:,:3],w[:,:3]@m[:,3]+w[:,3]]
        L.append(m); W[n]=m
    return W,c-p,co+0,f-(p+fo+fl*fr),fl
if __name__=='__main__':
    for n in ('v_eq_flashbang','v_eq_smokegrenade'):
        d=open(f'g/models/weapons/{n}.mdl','rb').read(); a=open(f'g/models/weapons/{n}.ani','rb').read(); W,ce,co,fu,fl=frame(d,a,0); print(n,'const used to',ce,'frame bytes used',fu,'of',fl); [print('  ',k,W[k][:,3].round(2)) for k in ('v_weapon','v_weapon.Bip01_R_Hand','v_weapon.Bip01_L_Hand')]
