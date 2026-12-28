# queue_brick-world3 = queue_brick-world2 with team coloured stadium halves and banners. The map itself, its light and its collision are not compiled again: only pictures, names and entities change
import sys,struct,io; sys.path.insert(0,'/home/claude/shirt')
import numpy as np
from PIL import Image
from srctools.bsp import BSP
from srctools.vmf import Entity
from srctools.vtf import VTF,ImageFormats,VTFFlags
from gs2s import write
SRC='/tmp/cgmaps/maps/queue_brick-world2.bsp'; DST='queue_brick-world3.bsp'
W,H=116.,232.
def vtf(png,al=False):
    a=np.array(Image.open(png).convert('RGBA')); v=VTF(a.shape[1],a.shape[0],version=(7,4),fmt=ImageFormats.DXT5 if al else ImageFormats.DXT1,flags=VTFFlags.EIGHTBITALPHA if al else VTFFlags.EMPTY); v.get().copy_from(np.ascontiguousarray(a).tobytes()); v.compute_mipmaps(); f=io.BytesIO(); v.save(f); return f.getvalue()
class G:
    name=['cloth']; par=[-1]; val=np.zeros((1,6)); sc=np.array([[1/32.]*3+[1/1024.]*3]); W=[np.c_[np.eye(3),np.zeros(3)]]
    def streams(s,n): return 30.,1,[[None]*6]
def cloth():
    """faces +x, hangs from a rod; origin in the middle"""
    nu,nv=24,24; V0=300/2048*H; g=G(); p={}; up=lambda u,v:H/2-(v*(H-V0*(abs(u-.5)*2)))                       # the lower end runs to a point
    wave=lambda u,v:1.6*np.sin(u*2*np.pi*3.5+.6+.35*np.sin(v*4.9))*min(1,.35+v)+.9*np.sin(u*2*np.pi*1.5+v*3)*v
    pos=lambda u,v:np.array([wave(u,v),(u-.5)*W,up(u,v)])
    def vert(i,j):
        u,v=i/nu,j/nv; e=1e-3; d1=pos(u+e,v)-pos(u-e,v); d2=pos(u,v+e)-pos(u,v-e); n=np.cross(d2,d1); n/=np.linalg.norm(n); n=n if n[0]>0 else -n
        q=pos(u,v); return (tuple(q),tuple(n),(u,(H/2-q[2])/H*.998+.001),0)
    T=[]
    for i in range(nu):
        for j in range(nv):
            a,b,c,d=vert(i,j),vert(i+1,j),vert(i+1,j+1),vert(i,j+1); T+=[(a,b,c),(a,c,d)]
    R=[]; r=2.6; z=H/2; L=W/2+9
    def ring(y,rr): return [((rr*np.cos(t),y,z+rr*np.sin(t)),(0,np.cos(t),np.sin(t)) if 0 else (np.cos(t),0.,np.sin(t)),(.3,.5-.5*np.sin(t)),0) for t in np.linspace(0,2*np.pi,9)]
    prof=[(-L-5,.1),(-L-3,4.6),(-L,5.4),(-L+3,4.6),(-L+5,r),(L-5,r),(L-3,4.6),(L,5.4),(L+3,4.6),(L+5,.1)]
    for (y0,r0),(y1,r1) in zip(prof,prof[1:]):
        A,B=ring(y0,r0),ring(y1,r1)
        for k in range(8): R+=[(A[k],B[k],B[k+1]),(A[k],B[k+1],A[k+1])]
    # the game draws clockwise triangles: turn those that do not agree with their normal
    def turn(L_):
        o=[]
        for t in L_:
            n=np.cross(np.array(t[1][0])-t[0][0],np.array(t[2][0])-t[0][0]); o.append(t if n@np.array(t[0][1])<0 else (t[0],t[2],t[1]))
        return o
    g.tri={0:turn(T),1:turn(R)}; return g
b=BSP(SRC); z=b.pakfile; have=set(z.namelist())
new={}
for c in('blue','red'):
    new[f'materials/kaytos/brick_{c}_v2.vtf']=vtf(f'brick_{c}.png'); new[f'materials/kaytos/pan_{c}_v2.vtf']=vtf(f'pan_{c}.png'); new[f'materials/kaytos/paint_{c}.vtf']=vtf(f'paint_{c}.png'); new[f'materials/kaytos/seats_{c}_v2.vtf']=vtf(f'seats_{c}.png',True)
    new[f'materials/kaytos/brick_{c}.vmt']='LightmappedGeneric\n{\n\t"$basetexture" "kaytos/brick_%s_v2"\n\t"$bumpmap" "brick/hr_brick/vertigo/hr_brick_white_01_normal"\n\t"$surfaceprop" "brick"\n}\n'%c
    new[f'materials/kaytos/pan_{c}.vmt']='LightmappedGeneric\n{\n\t"$basetexture" "kaytos/pan_%s_v2"\n\t"$surfaceprop" "plastic"\n}\n'%c
    new[f'materials/kaytos/paint_{c}.vmt']='LightmappedGeneric\n{\n\t"$basetexture" "kaytos/paint_%s"\n\t"$surfaceprop" "concrete"\n}\n'%c
    new[f'materials/kaytos/seats_{c}.vmt']='LightmappedGeneric\n{\n\t"$basetexture" "kaytos/seats_%s_v2"\n\t"$alphatest" "1"\n\t"$surfaceprop" "plastic"\n}\n'%c
for t in('ct','t'):
    n=f'banner_{t}_v1'; print(n,write(cloth(),n,f'kaytos/{n}.mdl',(0,0,0),lambda k,n=n:[[n],['banner_rod_v1']][k],[('idle','ACT_IDLE',1,0,'idle',.2,.2)]))
    for e in('mdl','vvd','dx90.vtx'): new[f'models/kaytos/{n}.{e}']=open(f'{n}.{e}','rb').read()
    new[f'materials/models/player/kaytos/{n}.vtf']=vtf(f'banner_{t}.png'); new[f'materials/models/player/kaytos/{n}.vmt']='VertexLitGeneric\n{\n\t"$basetexture" "models/player/kaytos/%s"\n\t"$nocull" "1"\n}\n'%n
new['materials/models/player/kaytos/banner_rod_v1.vtf']=vtf('banner_rod.png'); new['materials/models/player/kaytos/banner_rod_v1.vmt']='VertexLitGeneric\n{\n\t"$basetexture" "models/player/kaytos/banner_rod_v1"\n}\n'
# the pictures that changed are taken out of the map's own archive first
import zipfile
buf=io.BytesIO(); q=zipfile.ZipFile(buf,'w')
for i in z.infolist():
    if i.filename not in new and i.filename!='materials/kaytos/seats.vtf': q.writestr(i.filename,z.read(i))
for k,v in new.items(): q.writestr(k,v)
b.pakfile=q
# ---- where they hang
ix0,iy0,ix1,iy1=-1088.,-1664.,1216.,832.; cx,cy=64.,-416.; ztop=192.
P=[]
def hang(side,a,d,ztopb,s):
    """d: how far outside the edge of the map (inside: negative)"""
    zc=ztopb-H/2*s
    x,y,yaw={'south':(a,iy0-d,90),'north':(a,iy1+d,270),'west':(ix0-d,a,0),'east':(ix1+d,a,180)}[side]
    t='t' if x<cx else 'ct'; P.append((x,y,zc,yaw,t,s))
for side in('south','north'):
    for o in(190,570,950):
        for sg in(-1,1): hang(side,cx+sg*o,-5,ztop-6,1.)
    for o in(380,760,1120):
        for sg in(-1,1): hang(side,cx+sg*o,240,620,1.3)
for side in('west','east'):
    for o in(-960,-480,0,480,960): 
        low=side=='east' and cy+o<-1150; hang(side,cy+o,-5,ztop-6,.75 if low else 1.)
    for o in(-720,-240,240,720): hang(side,cy+o,240,620,1.3)
for x,y,zc,yaw,t,s in P:
    b.ents.create_ent('prop_dynamic',targetname='kaytos_banner',origin=f'{x:g} {y:g} {zc:g}',angles=f'0 {yaw} 0',model=f'models/kaytos/banner_{t}_v1.mdl',solid='0',disableshadows='1',disablereceiveshadows='0',fademindist='-1',fademaxdist='0',fadescale='0',skin='0',spawnflags='0',MinAnimTime='5',MaxAnimTime='10',modelscale=f'{s:g}',rendercolor='255 255 255',renderamt='255',DefaultAnim='idle')
b.save(DST); print('banners',len(P))
# the painted concrete of the stadium gets names of its own (the map itself does not use it): same place in the list of names
d=bytearray(open(DST,'rb').read()); o,l=struct.unpack('<ii',d[8+43*16:16+43*16]); s=bytes(d[o:o+l])
for c in('red','blue'):
    a=b'concrete/hr_c/hr_concrete_wall_painted_001_'+c.encode()+b'\0'; assert s.lower().count(a)==1,s.lower().count(a); n=(b'kaytos/paint_'+c.encode()).ljust(len(a),b'\0'); i=s.lower().index(a); s=s[:i]+n+s[i+len(a):]
d[o:o+l]=s; open(DST,'wb').write(d)
import json; json.dump(P,open('banners.json','w'))
