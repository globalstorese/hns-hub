import os,struct,bz2,shutil,subprocess,numpy as np
from PIL import Image
import vm,marine
from vm import I,P,cstr
ROOT='/home/claude/hns-client/fastdl/public/csgo/'; O=ROOT+'models/weapons/kaytos/'; T=ROOT+'materials/models/player/kaytos/'
V='v2'; W='g/models/weapons/'
def add(d,t):
    o=len(d); d.extend(t.encode()+b'\0'); return o
def al(d):
    while len(d)%4: d.append(0)
def second(src,dst,tex,include=None):
    """a second skin (family 1) with a picture of ours; include: take animations from the game's own file instead of our copy"""
    d=bytearray(open(src+'.mdl','rb').read()); nt,ti,ncd,cdi,nr,nf,si=I(d,204,7)
    assert nt==1 and nr==1 and nf==1
    al(d); a=len(d); d.extend(d[ti:ti+64]*2); P(d,a,I(d,ti)+ti-a); P(d,a+64,add(d,tex)-(a+64))
    al(d); cds=[cstr(d,I(d,cdi+4*k)).decode() for k in range(ncd)]+['models\\player\\kaytos\\']; off=[add(d,c) for c in cds]; al(d); c=len(d); d.extend(struct.pack('<%di'%len(off),*off))
    s=len(d); d.extend(struct.pack('<2h',0,1))
    for o,v in zip(range(204,232,4),(2,a,len(cds),c,1,2,s)): P(d,o,v)
    if include:
        al(d); q=len(d); d.extend(bytes(8)); l=add(d,''); n=add(d,include); P(d,q,l-q); P(d,q+4,n-q); al(d)
        P(d,336,1); P(d,340,q); P(d,180,0); P(d,188,0); P(d,352,0)
    al(d); P(d,76,len(d)); open(dst+'.mdl','wb').write(d)
    for e in ('.vvd','.dx90.vtx'): shutil.copy(src+e,dst+e)
def arms():
    d=bytearray(open(W+'ct_arms_gign.mdl','rb').read()); nt,ti,ncd,cdi=I(d,204,4); new=['marine_glove_'+V,'marine_sleeve_'+V]
    for k,t in enumerate(new): P(d,ti+64*k,add(d,t)-(ti+64*k))
    al(d); off=[add(d,c) for c in ['models\\player\\kaytos\\','models\\weapons\\v_models\\arms\\','']]; al(d); c=len(d); d.extend(struct.pack('<3i',*off)); P(d,212,3); P(d,216,c)
    nm='weapons/kaytos/marine_arms_%s.mdl'%V; d[12:76]=nm.encode().ljust(64,b'\0'); h2=I(d,400)
    if h2 and I(d,h2+20): P(d,h2+20,add(d,nm)-h2)
    al(d); P(d,76,len(d)); open(O+'marine_arms_%s.mdl'%V,'wb').write(d)
    for e in ('.vvd','.dx90.vtx'): shutil.copy(W+'ct_arms_gign'+e,O+'marine_arms_'+V+e)
D=(-2.5,0,4,9); S=(-2.5,0,4,8); H=(-2.5,0)
if __name__=='__main__':
    shutil.rmtree(O,ignore_errors=True); os.makedirs(O)
    K=(('k','v_knife_default_ct','marine_knife_',None),('f','v_eq_flashbang','marine_flash_','models/weapons/v_eq_flashbang.mdl'),('s','v_eq_smokegrenade','marine_smoke_','models/weapons/v_eq_smokegrenade.mdl'))
    for c,src,tex,inc in K:
        second(W+src,'t/b_'+c,tex+V,inc)
        for i,dd in enumerate(D):
            for j,s in enumerate(S):
                for k,h in enumerate(H):
                    n=f'{c}{i}{j}{k}_{V}'; vm.move('t/b_'+c,O+n,'weapons/kaytos/'+n+'.mdl',(dd,s,h))
    arms(); print(len(os.listdir(O)))
