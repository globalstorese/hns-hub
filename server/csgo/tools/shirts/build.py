import struct,os,shutil,bz2,re,numpy as np,cv2
from srctools.vtf import VTF,ImageFormats,VTFFlags
from PIL import Image
from paint import *
from rend import *
OUT='/home/claude/hns-client/fastdl/public/csgo/'
shutil.rmtree(OUT,ignore_errors=True)
MD='models/player/custom_player/kaytos/'; TD='materials/models/player/kaytos/'
os.makedirs(OUT+MD); os.makedirs(OUT+TD)
def wv(a,name,fmt):
    v=VTF(a.shape[1],a.shape[0],version=(7,5),fmt=fmt,flags=VTFFlags.EIGHTBITALPHA if fmt==ImageFormats.DXT5 else VTFFlags.EMPTY)
    v.get().copy_from(np.ascontiguousarray(a).tobytes()); v.compute_mipmaps()
    with open(OUT+TD+name+'.vtf','wb') as f: v.save(f)
mk=base()[1]
m1=vtf(B+'body_masks1.vtf').copy(); m1[...,:3]=cv2.inpaint(m1[...,:3].copy(),mk,7,cv2.INPAINT_TELEA); wv(m1,'shirt_masks1_v1',ImageFormats.DXT5)
m2=vtf(B+'body_masks2.vtf').copy(); m2[...,3]=255; wv(cv2.resize(m2,(512,512),interpolation=cv2.INTER_AREA),'shirt_masks2_v1',ImageFormats.DXT5)
J='models/player/custom_player/econ/body/tm_jumpsuit/'; SH='models/player/custom_player/shared/'
common='''	"$phongwarptexture"       "%sctm_specwarp_v2"
	"$fresnelrangestexture"   "%sctm_fresnelwarp_v2"
	"$phongalbedoboost"       "1"
	"$phongexponent"          "20"
	"$rimlightexponent"       "4"
	"$rimlightboost"          "1"
	"$rimlightalbedo"         "0.0"
	"$fakerimtint"            "[0.5 0.7 1]"
	"$fakerimboost"           "%s"
	"$shadowsaturation"       "0.2"
	"$shadowsaturationbounds" "[-1 0 0.2 1.5]"
	"$shadowcontrast"         "0.4"
	"$shadowtint"             "[0 0.5 1 0.2]"
	"$ambientreflectionboost" "0.2"
	"$model"                  "1"
}
'''
for col,team,var in(('blue','ct','b'),('red','t','a')):
    b=rgba(finish(col)); wv(b,f'shirt_{team}_v1',ImageFormats.DXT1)
    open(OUT+TD+f'shirt_{team}_v1.vmt','w').write('"character"\n{\n	"$basetexture"            "models/player/kaytos/shirt_%s_v1"\n	"$bumpmap"                "%sjumpsuit_body_normal"\n	"$masks1"                 "models/player/kaytos/shirt_masks1_v1"\n	"$masks2"                 "models/player/kaytos/shirt_masks2_v1"\n	"$fresnelranges"          "[1 1 1]"\n	"$anisotropyamount"       "0.7"\n	"$phongboost"             "0.7"\n'%(team,J)+common%(SH,SH,'5'))
    if team=='ct':
        wv(rgba(pants(col)),'pants_v1',ImageFormats.DXT1)
        open(OUT+TD+'pants_v1.vmt','w').write('"character"\n{\n	"$basetexture"            "models/player/kaytos/pants_v1"\n	"$bumpmap"                "%sjumpsuit_pants_normal"\n	"$masks1"                 "%sjumpsuit_pants_masks1"\n	"$phongboost"             "0.4"\n'%(J,J)+common%(SH,SH,'4'))
    s='g/models/player/custom_player/legacy/tm_jumpsuit_variant'+var; n=f'kaytos_{team}_v1'
    d=bytearray(open(s+'.mdl','rb').read()); m=M(s)
    print(team,bytes(d[12:76]).split(b'\0')[0], [x.start() for x in re.finditer(b'tm_jumpsuit_variant',bytes(d))])
    new=b'player/custom_player/kaytos/'+n.encode()+b'.mdl'; d[12:76]=new.ljust(64,b'\0')
    def add(t):
        o=len(d); d.extend(t.encode()+b'\0'); return o
    for i,t in enumerate(m.tex):
        r={'jumpsuit_body':f'shirt_{team}_v1','jumpsuit_pants':'pants_v1'}.get(t)
        if r: o=m.ti+64*i; struct.pack_into('<i',d,o,add(r)-o)
    assert m.cd[0]=='models\\player\\tm_jumpsuit\\',m.cd
    struct.pack_into('<i',d,m.cdi,add('models\\player\\kaytos\\'))
    h2=struct.unpack_from('<i',d,400)[0]; nn='player/custom_player/kaytos/'+n+'.mdl'; assert bytes(d[h2+struct.unpack_from('<i',d,h2+20)[0]:][:27])==b'player/custom_player/legacy'; struct.pack_into('<i',d,h2+20,add(nn)-h2)
    while len(d)%4: d.append(0)
    struct.pack_into('<i',d,76,len(d))
    open(OUT+MD+n+'.mdl','wb').write(d)
    for e in('.vvd','.dx90.vtx','.phy'): shutil.copy(s+e,OUT+MD+n+e)
tot=z=0
for r,_,fs in os.walk(OUT):
    for f in fs:
        p=os.path.join(r,f); x=open(p,'rb').read(); c=bz2.compress(x,9); open(p+'.bz2','wb').write(c); tot+=len(x); z+=len(c); print(p[len(OUT):],len(x),len(c))
print(tot/1e6,z/1e6)
