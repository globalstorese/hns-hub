# our materials: tinted versions of the game's own brick/stone textures, the seats and the live screen
import cv2, numpy as np
from srctools.vtf import VTF, ImageFormats
O='/home/claude/arena/screenmat/kaytos/'
W=lambda n,t: open(O+n+'.vmt','w').write(t)
for n,c in (('red','{222 100 76}'),('blue','{92 146 214}')):
    W('brick_'+n,'LightmappedGeneric\n{\n\t"$basetexture" "brick/hr_brick/vertigo/hr_brick_white_01"\n\t"$bumpmap" "brick/hr_brick/vertigo/hr_brick_white_01_normal"\n\t"$surfaceprop" "brick"\n\t"$color" "%s"\n}\n'%c)
    W('pan_'+n,'LightmappedGeneric\n{\n\t"$basetexture" "concrete/hr_c/hr_concrete_wall_painted_001_color"\n\t"$surfaceprop" "plastic"\n\t"$color" "%s"\n}\n'%c)
    W('seats_'+n,'LightmappedGeneric\n{\n\t"$basetexture" "kaytos/seats"\n\t"$alphatest" "1"\n\t"$surfaceprop" "plastic"\n\t"$color" "%s"\n}\n'%c)
W('cornice','LightmappedGeneric\n{\n\t"$basetexture" "brick/hr_brick/venice/basilica_trim_1"\n\t"$surfaceprop" "concrete"\n\t"$color" "{255 236 200}"\n}\n')
W('stone','LightmappedGeneric\n{\n\t"$basetexture" "concrete/hr_c/hr_concrete_wall_painted_001_color"\n\t"$surfaceprop" "concrete"\n\t"$color" "{236 214 170}"\n}\n')
W('screen_live','UnlitGeneric\n{\n\t"$basetexture" "_rt_Camera"\n\t"%tooltexture" "dev/dev_monitor"\n\t"$surfaceprop" "glass"\n\t"$nofog" "1"\n}\n')
# one plastic stadium seat back per 64x64 tile
n=256; a=np.zeros((n,n),np.uint8); g=np.zeros((n,n),np.uint8)
def rr(im,x0,y0,x1,y1,r,v):
    cv2.rectangle(im,(x0+r,y0),(x1-r,y1),v,-1); cv2.rectangle(im,(x0,y0+r),(x1,y1-r),v,-1)
    for x in (x0+r,x1-r):
        for y in (y0+r,y1-r): cv2.circle(im,(x,y),r,v,-1)
rr(a,16,8,239,300,48,255); rr(g,16,8,239,300,48,150); rr(g,30,22,225,300,38,235); rr(g,46,44,209,215,28,205)
cv2.rectangle(g,(84,60),(171,76),60,-1)
g[200:]=(g[200:]*np.linspace(1,.55,56)[:,None]).astype(np.uint8)
im=cv2.merge([g,g,g,a]); im=cv2.resize(im,(64,64),interpolation=cv2.INTER_AREA)
cv2.imwrite('/home/claude/preview/stadium/tex/stadium_kaytos_seats.png',im)
v=VTF(64,64,version=(7,4),fmt=ImageFormats.RGBA8888,thumb_fmt=ImageFormats.NONE)
v.get().copy_from(im.tobytes(),ImageFormats.RGBA8888)
v.compute_mipmaps()
with open(O+'seats.vtf','wb') as f: v.save(f)
