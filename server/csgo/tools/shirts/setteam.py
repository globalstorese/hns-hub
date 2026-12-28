# the team sets for the server: CS:GO models and 1.6 models, skin 0 = CT blue, skin 1 = T red, and the arms of each team
import os,glob,bz2,shutil,struct,numpy as np,cv2
from PIL import Image
import vm
from vm import I,P
from setbuild import add,al,D,S,H
from setmat import rgba
from gs2s import GS,write
from set16 import TX,K as KS,N as NS,ev,SET
from srctools.vtf import VTF,ImageFormats,VTFFlags
from rend import vtf
from mdl import M
V='v8'; ROOT='/home/claude/hns-client/fastdl/public/csgo/'; O=ROOT+'models/weapons/kaytos/'; T=ROOT+'materials/models/player/kaytos/'; W='g/models/weapons/'; TP='models/player/kaytos/'; G='models/weapons/v_models/'
A='g/materials/'+G
pic=lambda t,p:np.array(Image.open(f't/team/{t}_{p}.png').convert('RGB'))
def wv(a,name,al_):
    f=ImageFormats.DXT5 if al_ else ImageFormats.DXT1; v=VTF(a.shape[1],a.shape[0],version=(7,5),fmt=f,flags=VTFFlags.EIGHTBITALPHA if al_ else VTFFlags.EMPTY); v.get().copy_from(np.ascontiguousarray(a).tobytes()); v.compute_mipmaps()
    with open(T+name+'.vtf','wb') as h: v.save(h)
def vmt(n,x,tex=None): open(T+n+'.vmt','w').write('"VertexLitGeneric"\n{\n	"$basetexture" "%s"\n%s}\n'%(TP+(tex or n),''.join('	"%s" "%s"\n'%q for q in x)))
def base(src,dst,tex,include):
    d=bytearray(open(src+'.mdl','rb').read()); nt,ti,ncd,cdi,nr,nf,si=I(d,204,7); assert nt==1 and nr==1 and nf==1
    al(d); a=len(d); d.extend(d[ti:ti+64]*2)
    for k in (0,1): P(d,a+64*k,add(d,tex[k])-(a+64*k))
    al(d); q=add(d,'models\\player\\kaytos\\'); al(d); c=len(d); d.extend(struct.pack('<i',q)); s=len(d); d.extend(struct.pack('<2h',0,1))
    for o,v in zip(range(204,232,4),(2,a,1,c,1,2,s)): P(d,o,v)
    if include:
        al(d); q=len(d); d.extend(bytes(8)); l=add(d,''); n=add(d,include); P(d,q,l-q); P(d,q+4,n-q); al(d); P(d,336,1); P(d,340,q); P(d,180,0); P(d,188,0); P(d,352,0)
    al(d); P(d,76,len(d)); open(dst+'.mdl','wb').write(d)
    for e in ('.vvd','.dx90.vtx'): shutil.copy(src+e,dst+e)
def arms():
    """both hands share one picture, one of them mirrored: the pictures lie side by side, the mirrored hand uses the right half"""
    m=M(W+'ct_arms_gign'); v=bytearray(open(W+'ct_arms_gign.vvd','rb').read()); vote=np.zeros(len(m.V))
    for _,_,t,F in m.meshes:
        u=m.V['uv'][F]; a,b=u[:,1]-u[:,0],u[:,2]-u[:,0]; s=np.sign(a[:,0]*b[:,1]-a[:,1]*b[:,0]); [np.add.at(vote,F[:,k],s) for k in range(3)]
    a=np.frombuffer(v,np.dtype([('w','<f4',3),('b','i1',3),('n','u1'),('p','<f4',3),('nr','<f4',3),('uv','<f4',2)]),len(m.V),m.vo).copy(); mir=vote<0; print('mirrored corners',mir.mean().round(3),'uv',a['uv'].min(0),a['uv'].max(0))
    bad=sum((mir[F].any(1)&~mir[F].all(1)).sum() for _,_,_,F in m.meshes); print('triangles on both sides',bad)
    a['uv'][:,0]=np.clip(a['uv'][:,0],0,1)/2+np.where(mir,.5,0); v[m.vo:m.vo+48*len(m.V)]=a.tobytes()
    for t in ('ct','t'):
        d=bytearray(open(W+'ct_arms_gign.mdl','rb').read()); nt,ti,ncd,cdi=I(d,204,4)
        for k,x in enumerate((f'team_glove_{t}_{V}',f'team_sleeve_{t}_{V}')): P(d,ti+64*k,add(d,x)-(ti+64*k))
        al(d); off=[add(d,c) for c in ['models\\player\\kaytos\\','models\\weapons\\v_models\\arms\\','']]; al(d); c=len(d); d.extend(struct.pack('<3i',*off)); P(d,212,3); P(d,216,c)
        nm=f'weapons/kaytos/team_arms_{V}.mdl'; d[12:76]=nm.encode().ljust(64,b'\0'); h2=I(d,400)
        if h2 and I(d,h2+20): P(d,h2+20,add(d,nm)-h2)
        al(d); P(d,76,len(d)); n=O+f'team_arms_{t}_{V}'; open(n+'.mdl','wb').write(d); open(O+f'team_arms_{V}.vvd','wb').write(v); shutil.copy(W+'ct_arms_gign.dx90.vtx',O+f'team_arms_{V}.dx90.vtx')
def materials():
    ph=[('$phong','1'),('$phongdisablehalflambert','1')]; half=lambda x:cv2.resize(x,None,fx=.5,fy=.5,interpolation=cv2.INTER_AREA)
    n=vtf(A+'arms/ct_base_glove_normal.vtf'); wv(np.hstack([n,n]),'team_glove_normal_'+V,1); n=half(vtf(A+'arms/ct_arms_normal.vtf')); wv(np.hstack([n,n]),'team_sleeve_normal_'+V,1)
    for t in ('ct','t'):
        wv(rgba(np.hstack([pic(t,'cg_glove'),pic(t,'cgm_glove')])),f'team_glove_{t}_{V}',0); vmt(f'team_glove_{t}_{V}',[('$bumpmap',TP+'team_glove_normal_'+V),*ph,('$phongexponent','14'),('$phongboost','.5'),('$phongfresnelranges','[.3 .6 1]'),('$rimlight','1'),('$rimlightexponent','12'),('$rimlightboost','.15')])
        wv(rgba(half(np.hstack([pic(t,'cg_sleeve'),pic(t,'cgm_sleeve')]))),f'team_sleeve_{t}_{V}',0); vmt(f'team_sleeve_{t}_{V}',[('$bumpmap',TP+'team_sleeve_normal_'+V),*ph,('$phongexponent','12'),('$phongboost','.7'),('$phongfresnelranges','[.2 .2 1]'),('$rimlight','1'),('$rimlightexponent','15'),('$rimlightboost','.2')])
        a=np.full((1024,1024),40,'u1'); a[:450]=210; wv(rgba(pic(t,'cg_knife'),a),f'team_knife_{t}_{V}',1); vmt(f'team_knife_{t}_{V}',[*ph,('$basemapalphaphongmask','1'),('$phongexponent','35'),('$phongboost','.9'),('$phongfresnelranges','[.4 .7 1]'),('$phongalbedotint','1'),('$envmap','env_cubemap'),('$basealphaenvmapmask','1'),('$envmapfresnel','1'),('$envmaptint','[.12 .12 .13]')])
        for x in ('flash','smoke'):
            a=np.full((1024,1024),90,'u1'); wv(rgba(pic(t,'cg_'+x),a),f'team_{x}_{t}_{V}',1); vmt(f'team_{x}_{t}_{V}',[*ph,('$basemapalphaphongmask','1'),('$phongexponent','25'),('$phongboost','1'),('$phongfresnelranges','[.4 .7 1]'),('$envmap','env_cubemap'),('$envmapfresnel','1'),('$envmaptint','[.03 .03 .03]')])
LOGOS=('view_glove.bmp','view_skin.bmp','knifeskin.bmp','flash_body.bmp','smoke_body.bmp')
if __name__=='__main__':
    shutil.rmtree(O,ignore_errors=True); os.makedirs(O)
    for f in glob.glob(T+'marine_*')+glob.glob(T+'m16_*')+glob.glob(T+'team_*')+glob.glob(T+'old_*'): os.remove(f)
    arms(); materials()
    for c,src,x,inc in (('k','v_knife_default_ct','knife',None),('f','v_eq_flashbang','flash','models/weapons/v_eq_flashbang.mdl'),('s','v_eq_smokegrenade','smoke','models/weapons/v_eq_smokegrenade.mdl')):
        base(W+src,'t/b_'+c,[f'team_{x}_{t}_{V}' for t in ('ct','t')],inc)
        for i,dd in enumerate(D):
            for j,s in enumerate(S):
                for k,h in enumerate(H): n=f'{c}{i}{j}{k}_{V}'; vm.move('t/b_'+c,O+n,'weapons/kaytos/'+c+'_'+V+'.mdl',(dd,s,h),share=O+c+'_'+V)
    d=open(W+'ct_arms_gign.mdl','rb').read(); q=lambda o,k=1:struct.unpack_from('<%di'%k,d,o); nb,bo=q(156,2); ARM=[d[bo+216*i+q(bo+216*i)[0]:].split(b'\0')[0].decode() for i in range(nb)]
    done=set()
    for c,src,seqs,e,pose,b in SET:
        g=GS('/home/claude/hns-client/web/files/skins/mariner/'+src+'.mdl',mirror=c!='k'); g.longer('view_skin.bmp'); g.sides(LOGOS); g.hide(ARM)
        def names(key):
            t,f=key; b_=g.tex[t][0].lower(); x=TX[b_].replace('m16_',''); r=[]
            for tm in ('ct','t'):
                n='old_%s%s_%s_%s'%(x,'_m' if f else '',tm,V); r.append(n)
                if n not in done: done.add(n); wv(rgba(pic(tm,('m_' if f else 'o_')+x)),n,0); vmt(n,[('$halflambert','1')])
            return r
        for i,dd in enumerate(D):
            for j,s in enumerate(S):
                for k,h in enumerate(H): n=f'r{c}{i}{j}{k}_{V}'; r=write(g,O+n,'weapons/kaytos/r'+c+'_'+V+'.mdl',(b[0]+dd,b[1]+s,b[2]+h),names,seqs,e,pose,share=O+'r'+c+'_'+V)
        print(src,r,len(g.tri),'meshes')
    t=z=0
    for p in glob.glob(O+'*')+[x for x in glob.glob(T+'*') if os.path.basename(x).startswith(('team_','old_'))]:
        x=open(p,'rb').read(); c=bz2.compress(x,9); open(p+'.bz2','wb').write(c); t+=len(x); z+=len(c)
    print('files',len(glob.glob(O+'*'))//2,'pictures',sorted(os.path.basename(x) for x in glob.glob(T+'*.vmt')),round(t/1e6,1),'MB, packed',round(z/1e6,1))
