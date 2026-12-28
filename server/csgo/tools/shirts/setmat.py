import numpy as np,os,glob,bz2
from PIL import Image
from srctools.vtf import VTF,ImageFormats,VTFFlags
from setbuild import T,V,O,ROOT
import marine
from rend import vtf
A=marine.A
def wv(a,name,al):
    f=ImageFormats.DXT5 if al else ImageFormats.DXT1
    v=VTF(a.shape[1],a.shape[0],version=(7,5),fmt=f,flags=VTFFlags.EIGHTBITALPHA if al else VTFFlags.EMPTY); v.get().copy_from(np.ascontiguousarray(a).tobytes()); v.compute_mipmaps()
    with open(T+name+'.vtf','wb') as h: v.save(h)
def rgba(o,a=None):
    a=np.full(o.shape[:2],255,'u1') if a is None else a; return np.dstack([o.astype('u1'),a.astype('u1')])
P='models/player/kaytos/'; G='models/weapons/v_models/'
def vmt(n,t): open(T+n+'.vmt','w').write('"VertexLitGeneric"\n{\n	"$basetexture" "%s"\n%s}\n'%(P+n,''.join('	"%s" "%s"\n'%x for x in t)))
ph=[('$phong','1'),('$phongdisablehalflambert','1')]
if __name__=='__main__':
    for f in glob.glob(T+'marine_*'): os.remove(f)
    wv(rgba(marine.glove()),'marine_glove_'+V,0); vmt('marine_glove_'+V,[('$bumpmap',G+'arms/ct_base_glove_normal'),*ph,('$phongexponent','14'),('$phongboost','.35'),('$phongfresnelranges','[.3 .6 1]'),('$rimlight','1'),('$rimlightexponent','12'),('$rimlightboost','.15')])
    wv(rgba(marine.sleeve()),'marine_sleeve_'+V,0); vmt('marine_sleeve_'+V,[('$bumpmap',G+'arms/ct_arms_normal'),*ph,('$phongexponent','12'),('$phongboost','.7'),('$phongfresnelranges','[.2 .2 1]'),('$rimlight','1'),('$rimlightexponent','15'),('$rimlightboost','.2')])
    a=np.full((1024,1024),40,'u1'); a[:450]=210
    wv(rgba(marine.knife(),a),'marine_knife_'+V,1); vmt('marine_knife_'+V,[*ph,('$basemapalphaphongmask','1'),('$phongexponent','35'),('$phongboost','1.6'),('$phongfresnelranges','[.4 .7 1]'),('$phongalbedotint','1'),('$envmap','env_cubemap'),('$basealphaenvmapmask','1'),('$envmapfresnel','1'),('$envmaptint','[.12 .12 .13]')])
    for n,fn,e in (('flash',marine.flash,'m84_flashbang_grenade_exponent'),('smoke',marine.smoke,'smoke_grenade_exponent')):
        a=np.full((1024,1024),90,'u1'); x=[*ph,('$basemapalphaphongmask','1'),('$phongexponent','25'),('$phongboost','1'),('$phongfresnelranges','[.4 .7 1]'),('$envmap','env_cubemap'),('$envmapfresnel','1'),('$envmaptint','[.03 .03 .03]')]
        wv(rgba(fn(),a),f'marine_{n}_{V}',1); vmt(f'marine_{n}_{V}',x)
    t=z=0
    for p in glob.glob(O+'*')+glob.glob(T+'marine_*'):
        if p.endswith('.bz2'): continue
        x=open(p,'rb').read(); c=bz2.compress(x,9); open(p+'.bz2','wb').write(c); t+=len(x); z+=len(c)
    print(round(t/1e6,1),round(z/1e6,1))
