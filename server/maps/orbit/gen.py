# kaytos_capture_orbit - a Capture map in space. The idea of play is that of kaytos_capture_brickyard (flat open floor, few free
# standing platforms to run under, a long bridge on each flank, ladders and boxes everywhere, one side is the other turned
# round), the plan and all pieces are new: a planet with a ring to run on in the middle, and two swooshes that wrap around it.
import math, numpy as np
from scipy.spatial import ConvexHull
HX,HY,WALL,TOP=1408,1088,480,2112
world,detail,ents=[],[],[]
def swap(t):
    if t=='ob_crest': return t
    if t.startswith('ob_mural_'): return t.replace('_r','_#').replace('_b','_r').replace('_#','_b')
    return t[:-2]+'_b' if t.endswith('_r') else t[:-2]+'_r' if t.endswith('_b') else t
class Br:
    """convex brush: planes (n, d) with n.p <= d inside, a texture for each (name, u, v, offsets, scale)"""
    def __init__(s,pl): s.pl=pl
    def turned(s): return Br([(np.array([-n[0],-n[1],n[2]]),d,(swap(t[0]),(np.array([-t[1][0],-t[1][1],t[1][2]])),(np.array([-t[2][0],-t[2][1],t[2][2]])),t[3],t[4],t[5],t[6])) for n,d,t in s.pl])
    def text(s):
        o='{\n'
        for n,d,(t,u,v,ou,ov,su,sv) in s.pl:
            a=np.array([0,0,1.]) if abs(n[2])<.9 else np.array([1.,0,0]); x=np.cross(n,a); x/=np.linalg.norm(x); y=np.cross(n,x); p=n*d; q=[p,p+x*64,p-y*64]
            # three points clockwise seen from outside
            if np.cross(q[0]-q[1],q[2]-q[1])@n<0: q=[q[0],q[2],q[1]]
            f=lambda k: '%.6f'%k if abs(k-round(k))>1e-7 else '%d'%round(k)
            o+=' '.join('( %s )'%' '.join(f(c) for c in w) for w in q)+' %s [ %s %s ] [ %s %s ] 0 %s %s\n'%(t,' '.join(f(c) for c in u),f(ou),' '.join(f(c) for c in v),f(ov),f(su),f(sv))
        return o+'}\n'
def tx(name,n,sc=1.,ou=0,ov=0):
    a=int(np.abs(n).argmax()); 
    if a==2: u,v=(1,0,0),(0,-1,0)
    elif a==0: u,v=(0,1,0),(0,0,-1)
    else: u,v=(1,0,0),(0,0,-1)
    if isinstance(sc,(int,float)): sc=(sc,sc)
    return (name,np.array(u,float),np.array(v,float),ou,ov,sc[0],sc[1])
T='r'                                                 # the side that is built: T, x < 0
def F(name): return name.replace('*',T)
def add(b,to,both):
    to=detail if to is None else to; to.append(b)
    if both: to.append(b.turned())
    return b
def box(x0,y0,z0,x1,y1,z1,top='ob_top',side='ob_hull_*',bot=None,to=None,both=True,sc=1.,**k):
    """k: north south east west = (texture, scale, ou, ov)"""
    x0,x1=sorted((x0,x1)); y0,y1=sorted((y0,y1)); z0,z1=sorted((z0,z1)); pl=[]
    for nm,n,d in(('top',(0,0,1),z1),('bot',(0,0,-1),-z0),('east',(1,0,0),x1),('west',(-1,0,0),-x0),('north',(0,1,0),y1),('south',(0,-1,0),-y0)):
        n=np.array(n,float); t=k.get(nm); 
        if t: t=tx(F(t[0]),n,*t[1:])
        else: t=tx(F(top if nm=='top' else (bot or side) if nm=='bot' else side),n,sc)
        pl.append((n,float(d),t))
    return add(Br(pl),to,both)
def hull(pts,tex,to=None,both=True,sc=1.):
    """tex(n) -> name or (name, scale)"""
    pts=np.array(pts,float); h=ConvexHull(pts); pl=[]
    for e in h.equations:
        n,d=e[:3],-e[3]
        if any(n@m>1-1e-6 and abs(d-q)<1e-3 for m,q,_ in pl): continue
        n=np.where(np.abs(n)<1e-9,0,n); n=n/np.linalg.norm(n); d=max(pts@n); t=tex(n); t=(t,sc) if isinstance(t,str) else t; pl.append((n,d,tx(F(t[0]),n,t[1])))
    return add(Br(pl),to,both)
def prism(poly,z0,z1,top='ob_top',side='ob_hull_*',bot='ob_dark',**k):
    """z1: height, or a function of (x, y) that is a plane"""
    f=z1 if callable(z1) else lambda x,y:z1; g=z0 if callable(z0) else lambda x,y:z0
    both=k.pop('both',True); to=k.pop('to',None); b=hull([(x,y,f(x,y)) for x,y in poly]+[(x,y,g(x,y)) for x,y in poly],lambda n: top if n[2]>.7 else bot if n[2]<-.7 else side,to=[],both=False,**k)
    if isinstance(side,str) and side.startswith('ob_glow'):                     # the strip of light follows the edge, also up a slope
        h=f(*poly[0])-g(*poly[0]); q=32./h; z=f(0,0); gx,gy=f(1,0)-z,f(0,1)-z
        b.pl=[(n,d,t if abs(n[2])>.7 else (t[0],t[1],np.array([gx*q,gy*q,-q]),0,z*q,1.,1.)) for n,d,t in b.pl]
    return add(b,to,both)
def ngon(cx,cy,r,n=8,rot=.5): return [(cx+r*math.cos((i+rot)*2*math.pi/n),cy+r*math.sin((i+rot)*2*math.pi/n)) for i in range(n)]
def slab(x0,y0,x1,y1,z,th=16,**k):
    """a platform: white top, glowing edge of the team"""
    e=('ob_glow_*',(1,th/32.),0,z/(th/32.)); return box(x0,y0,z-th,x1,y1,z,bot='ob_dark',north=e,south=e,east=e,west=e,**k)
def leg(x0,y0,x1,y1,z1,z0=0,**k): return box(x0,y0,z0,x1,y1,z1,**k)
def crate(x,y,s,z=0,**k): 
    c=('ob_box',s/96.); q=lambda o,p:(c[0],c[1],-o/c[1],p/c[1]); return box(x,y,z,x+s,y+s,z+s,top='ob_box',east=q(y,z+s),west=q(y,z+s),north=q(x,z+s),south=q(x,z+s),bot='ob_box',sc=c[1]) if 0 else hull_crate(x,y,s,z,c[1],k.get('both',True))
def hull_crate(x,y,s,z,c,both):
    f=lambda o:(-o/c)%96
    return box(x,y,z,x+s,y+s,z+s,both=both,top=None or 'ob_box',**{'east':('ob_box',c,f(y),((z+s)/c)%96),'west':('ob_box',c,f(y),((z+s)/c)%96),'north':('ob_box',c,f(x),((z+s)/c)%96),'south':('ob_box',c,f(x),((z+s)/c)%96)},**{'topt':1}) if 0 else _crate(x,y,s,z,c,both)
def _crate(x,y,s,z,c,both):
    pl=[]
    for n,d in(((0,0,1),z+s),((0,0,-1),-z),((1,0,0),x+s),((-1,0,0),-x),((0,1,0),y+s),((0,-1,0),-y)):
        n=np.array(n,float); a=int(np.abs(n).argmax()); u0=x if a!=0 else y; v0=(z+s) if a!=2 else (y+s); pl.append((n,float(d),tx('ob_box',n,c,(-u0/c)%96,(v0/c)%96)))
    return add(Br(pl),None,both)
LAD=[]
def ladder(x,y,side,z1,z0=0,both=True):
    """side: which way one looks at it from (n s e w); x, y: middle of the ladder at the wall"""
    dx,dy={'n':(0,1),'s':(0,-1),'e':(1,0),'w':(-1,0)}[side]; w=24
    def bx(a0,a1,o0,o1,za,zb):
        p=[(x+dx*o+(-dy)*a*0+(a if dy else 0),y+dy*o+(a if dx else 0)) for a,o in((a0,o0),(a1,o1))]; return (min(p[0][0],p[1][0]),min(p[0][1],p[1][1]),za,max(p[0][0],p[1][0]),max(p[0][1],p[1][1]),zb)
    vol=[]; box(*bx(-w,w,0,8,z0,z1),top='AAATRIGGER',side='AAATRIGGER',to=vol,both=False)
    vis=[]
    for s in(-1,1): box(*bx(s*w,s*(w-5),1,6,z0,z1),top='ob_star',side='ob_star',to=vis,both=False)
    z=z0+12
    while z<z1-3: box(*bx(-w+5,w-5,2,5,z,z+4),top='ob_glow_w',side='ob_glow_w',to=vis,both=False,sc=.25); z+=16
    for q in((vol,vis),([b.turned() for b in vol],[b.turned() for b in vis])) if both else((vol,vis),):
        ents.append(({'classname':'func_ladder'},q[0])); ents.append(({'classname':'func_illusionary','skin':'-1','_minlight':'0.6'},q[1]))
def pt(name,x,y,z,ang=None,both=True,other=None,**kw):
    e={'classname':'info_target','targetname':name,'origin':'%d %d %d'%(x,y,z),**kw}
    if ang is not None: e['angles']='0 %d 0'%ang
    ents.append((e,None))
    if both:
        q=dict(e); q['origin']='%d %d %d'%(-x,-y,z); q['targetname']=other or name
        if ang is not None: q['angles']='0 %d 0'%((ang+180)%360)
        if e['classname']=='info_player_deathmatch': q['classname']='info_player_start'; 
        ents.append((q,None))
def light(x,y,z,c,both=True):
    for s in((1,-1) if both else(1,)): ents.append(({'classname':'light','origin':'%d %d %d'%(x*s,y*s,z),'_light':c},None))
def star4(cx,cy,r,z,th=16,k=.42,rot=0,legs=None,rim='ob_glow_*',**kw):
    """a four pointed star to stand on: a square with four points"""
    P=[(cx+(r if i%2==0 else r*k)*math.cos(rot+i*math.pi/4),cy+(r if i%2==0 else r*k)*math.sin(rot+i*math.pi/4)) for i in range(8)]
    prism([P[1],P[3],P[5],P[7]],z-th,z,side=rim,**kw)
    for i in(0,2,4,6): prism([P[i-1],P[i],P[(i+1)%8]],z-th,z,side=rim,**kw)
    if legs is not None: prism(ngon(cx,cy,legs),0,z-th,**kw)

# =============================================================== the shell
OUT=2016; OUTY=1632
for a in((-OUT,-OUTY,-16,0,OUTY,0),): box(*a,top='ob_deck_*',side='ob_dark',to=world)
S=lambda *a: box(*a,top='sky',side='sky',to=world,both=False)
S(-OUT-16,-OUTY-16,-16,-OUT,OUTY+16,TOP); S(OUT,-OUTY-16,-16,OUT+16,OUTY+16,TOP); S(-OUT,-OUTY-16,-16,OUT,-OUTY,TOP); S(-OUT,OUTY,-16,OUT,OUTY+16,TOP); S(-OUT-16,-OUTY-16,TOP,OUT+16,OUTY+16,TOP+16)
# walls round the play area. T end: the pink planet behind the flag
W=dict(top='ob_metal',side='ob_wall_*',to=world,sc=2.)
MW,MH=896,448; z0=16
for i,(y0,y1) in enumerate(((0,MW//2),(-MW//2,0))):              # seen from inside, looking west: left is south
    pass
box(-HX-24,-HY-24,0,-HX,-MW//2,WALL,**W); box(-HX-24,MW//2,0,-HX,HY+24,WALL,**W)
box(-HX-24,-MW//2,0,-HX,0,WALL,**{**W,'east':('ob_mural_*1',1.75,0,0)}); box(-HX-24,0,0,-HX,MW//2,WALL,**{**W,'east':('ob_mural_*2',1.75,0,0)})
JX,JZ0,JZ1=200,256,416                                               # window of the jail, half on each side of the middle
for ys in(1,-1):
    y0,y1=(HY,HY+24) if ys>0 else(-HY-24,-HY)
    box(-HX,y0,0,-JX,y1,WALL,**W); box(-JX,y0,0,0,y1,JZ0,**W); box(-JX,y0,JZ1,0,y1,WALL,**W)
# bands of light along the walls, and a dark foot
for z,h,t in((WALL-16,10,'ob_glow_*'),(176,8,'ob_glow_*'),(0,16,'ob_metal')):
    d=4 if h<16 else 6
    for a in((-HX,HY-d,z,-(JX if 0 else 0),HY,z+h),(-HX,-HY,z,0,-HY+d,z+h),(-HX,-HY+d,z,-HX+d,-MW//2 if z<WALL-20 and z>20 else HY-d,z+h)): box(*a,top=t,side=t,sc=(1,h/32.))
    if 20<z<WALL-20: box(-HX,MW//2,z,-HX+d,HY-d,z+h,top=t,side=t,sc=(1,h/32.))
for s in(-1,1): box(-HX,s*MW//2-6,16,-HX+6,s*MW//2+6,WALL-16,top='ob_star',side='ob_star')
# ---- stands: four steps of seats all round behind glass, open to the sky
D,R=60,34; n=4
def ring(d0,d1,z0,z1,top,side='ob_dark',inner=None,sc=1.,to=None):
    i={'east':inner} if inner else {}
    box(-HX-d1,-HY-d1,z0,-HX-d0,HY+d1,z1,top=top,side=side,sc=sc,to=to,**i)
    for s in(1,-1):
        a=(-HX-d0,HY+d0,z0,0,HY+d1,z1) if s>0 else(-HX-d0,-HY-d1,z0,0,-HY-d0,z1); box(*a,top=top,side=side,sc=sc,to=to,**({('south' if s>0 else 'north'):inner} if inner else {}))
ring(24,64,WALL-16,WALL,'ob_metal')
for k in range(n):
    d0=64+D*k; z=WALL+R*(k+1); ring(d0,d0+D,z-R-8,z,'ob_dark',inner=('ob_seat_*',(1,R/32.),0,z/(R/32.)))
dz=64+D*n; ztop=WALL+R*n
ring(dz,dz+20,WALL-16,ztop+110,'ob_metal','ob_wall_*',sc=2.); ring(dz-4,dz,ztop+90,ztop+102,'ob_glow_*','ob_glow_*',sc=(1,.375))
# glass in front of the first row
gl=[]; box(-HX-22,-HY-22,WALL,-HX-18,HY+22,WALL+44,top='ob_glass',side='ob_glass',to=gl,both=False)
for s in(1,-1): box(-HX-18,s*(HY+18),WALL,0,s*(HY+22),WALL+44,top='ob_glass',side='ob_glass',to=gl,both=False)
for q in(gl,[b.turned() for b in gl]): ents.append(({'classname':'func_wall','rendermode':'2','renderamt':'50'},q))
ring(16,24,WALL+44,WALL+50,'ob_glow_*','ob_glow_*',sc=(1,.25))
# curved horns of light over the stands, like the swooshes
for cx in(-1100,-620):
    for s in(1,-1):
        for i in range(8):
            t0,t1=i/8,(i+1)/8; f=lambda t:(s*(HY+dz+26-150*t*t),ztop+110+230*t,26*(1-t)+3)
            (ya,za,wa),(yb,zb,wb)=f(t0),f(t1); hull([(cx+q*w,y,z+p*8) for y,z,w in((ya,za,wa),(yb,zb,wb)) for q in(-.5,.5) for p in(0,1)],lambda n:'ob_star' if n[2]<-.2 else 'ob_ring')
# ---- nobody climbs out: solid air from the wall to the sky, behind it the seats
clip=lambda *a: box(*a,top='CLIP',side='CLIP',to=world,both=False)
for s in(1,-1): clip(s*HX,-HY-16,WALL,s*(HX+16),HY+16,1100); clip(-HX,s*HY,WALL,HX,s*(HY+16),1100)
# ---- jails: a cell in the wall over the middle, north for T
for x0,x1 in((-JX-24,-JX),(JX,JX+24)): box(x0,HY+24,JZ0-20,x1,HY+256,JZ1+40,top='ob_dark',side='ob_hull_*')
box(-JX-24,HY+256,JZ0-20,JX+24,HY+272,JZ1+40,top='ob_dark',side='ob_wall_*',sc=1.)
box(-JX,HY+24,JZ0-20,JX,HY+256,JZ0,top='ob_deck_*',side='ob_dark'); box(-JX,HY+24,JZ1+4,JX,HY+256,JZ1+40,top='ob_dark',side='ob_dark',bot='ob_metal')
box(-120,HY+250,JZ1-40,120,HY+256,JZ1-24,top='ob_glow_w',side='ob_glow_w',sc=(1,.5))
for x in range(-JX+20,JX,40): box(x-3,HY+8,JZ0,x+3,HY+14,JZ1,top='ob_star',side='ob_star')
ents_cell=[]; box(-JX,HY+16,JZ0,JX,HY+20,JZ1,top='CLIP',side='CLIP',to=world)
for a in((-JX-20,JZ0-20,JX+20,JZ0),(-JX-20,JZ1,JX+20,JZ1+20),(-JX-20,JZ0,-JX,JZ1),(JX,JZ0,JX+20,JZ1)): box(a[0],HY-8,a[1],a[2],HY,a[3],top='ob_top',side='ob_top')
light(0,HY+140,JZ1-50,'190 200 255 90')

# =============================================================== the middle: a planet and the ring round it
M=dict(both=False)
def dome(r,n,lev,tex):
    """half a ball, layer by layer; the picture is laid round it like on a globe"""
    A=[k/lev*math.pi/2 for k in range(lev)]+[1.36]
    for a0,a1 in zip(A,A[1:]):
        r0,z0,r1,z1=r*math.cos(a0),r*math.sin(a0),r*math.cos(a1),r*math.sin(a1); c=math.cos(math.pi/n)
        b=hull([(x,y,z0) for x,y in ngon(0,0,r0,n,0)]+[(x,y,z1) for x,y in ngon(0,0,r1,n,0)],lambda q:(tex,1.5),both=False); pl=[]
        for m,d,t in b.pl:
            if abs(m[2])<.99:
                am=math.atan2(m[1],m[0])%(2*math.pi); u=np.array([-math.sin(am),math.cos(am),0]); v=-np.cross(m,u); v=v if v[2]<0 else -v
                rm=(r0+r1)/2*c; pc=np.array([rm*math.cos(am),rm*math.sin(am),(z0+z1)/2]); su=2*rm*math.tan(math.pi/n)/(512/n); sv=r*math.pi/2/208
                t=(tex,u,v,am/(2*math.pi)*512-pc@u/su,-(a0+a1)/2/(math.pi/2)*208-pc@v/sv,su,sv)
            pl.append((m,d,t))
        b.pl=pl
dome(208,16,6,'ob_planet')
RI,RO,NS=264,376,24; K=.12; ZR=128
for i in range(NS//2):                                                # T half: rises to the north. CT is that turned round
    a0,a1=(math.pi/2+math.pi*q/(NS//2) for q in(i,i+1)); P=[(r*math.cos(a),r*math.sin(a)) for r,a in((RI,a0),(RO,a0),(RO,a1),(RI,a1))]; h=lambda x,y:ZR+K*y
    prism(P,lambda x,y:h(x,y)-16,h,top=('ob_top',1.),side='ob_glow_*',bot='ob_ring')
for a in(110,150,210,250):                                            # legs under it
    x,y=320*math.cos(math.radians(a)),320*math.sin(math.radians(a)); prism([(x+dx,y+dy) for dx,dy in((-24,-24),(24,-24),(24,24),(-24,24))],0,lambda x,y:ZR-16+K*y)
def onring(a): return 376*math.cos(math.radians(a)),376*math.sin(math.radians(a))
leg(-120,350,-72,392,ZR+K*362); ladder(-96,392,'n',ZR+K*362)
crate(-300,-372,56); crate(-356,-372,40)                                # up to the low end
# the line between the sides
for y0,y1 in((-HY+6,-206),(206,HY-6)): box(-8,y0,0,8,y1,1,top='ob_line',side='ob_line',both=False)
for s in(1,-1): box(-8,s*(HY-4),16,8,s*HY,JZ0-20,top='ob_line',side='ob_line',both=False); box(-8,s*(HY-4),JZ1+20,8,s*HY,WALL,top='ob_line',side='ob_line',both=False)

# =============================================================== T side (CT is the same, turned round)
# ---- flag: a round pad under the planet on the wall
prism(ngon(-1200,0,128),0,16,side='ob_metal'); prism(ngon(-1200,0,112),16,24,side='ob_glow_*'); prism(ngon(-1200,0,84),24,32,side='ob_star',top=('ob_deck_*',1.))
pt('cap_flag_t',-1200,0,33,other='cap_flag_ct')
# the block behind it, with a ladder
leg(-HX,-88,-HX+72,88,232); slab(-HX,-96,-HX+80,96,248); box(-HX,-96,0,-HX+72,-88,232); box(-HX,88,0,-HX+72,96,232); ladder(-HX+80,0,'e',248) if 0 else None
leg(-HX+72,-24,-HX+80,24,232); ladder(-HX+80,0,'e',248)
# ---- the north swoosh: starts wide at home, wraps round the middle and runs out thin on the other side
C=(-190,430); RX,RY=960,500; ZS=160
def sw(t):
    a=math.radians(180-118*t); x,y=C[0]+RX*math.cos(a),C[1]+RY*math.sin(a); tx_,ty=RX*math.sin(a),-RY*math.cos(a); L=math.hypot(tx_,ty); w=52+124*math.sin(math.pi*min(1,.30+.70*t))**1.0 if 0 else 60+128*(1-t)**1.15; return x,y,ty/L*-1,tx_/L,w
NT=22; Q=[]
for i in range(NT+1):
    x,y,nx,ny,w=sw(i/NT); Q.append(((x+nx*w/2,y+ny*w/2),(x-nx*w/2,y-ny*w/2),(x,y)))
for i in range(NT):
    (a,b,_),(c,d,_)=Q[i],Q[i+1]; own=(a[0]+b[0]+c[0]+d[0])/4<0
    e='ob_glow_*' if own else('ob_glow_b' if T=='r' else 'ob_glow_r')
    prism([a,c,d,b],ZS-16,ZS,side=e,bot='ob_ring')
def foot(i,hw=22):
    x,y=Q[i][2]; dx,dy=Q[min(NT,i+1)][2][0]-Q[max(0,i-1)][2][0],Q[min(NT,i+1)][2][1]-Q[max(0,i-1)][2][1]; L=math.hypot(dx,dy); dx,dy=dx/L,dy/L; own=x<0
    prism([(x+p*dx*hw-q*dy*hw,y+p*dy*hw+q*dx*hw) for p,q in((-1,-1),(1,-1),(1,1),(-1,1))],0,ZS-16,side='ob_hull_*' if own else 'ob_hull_b')
for i in(3,7,11,15,19): foot(i)
# its foot: a slope to walk up
xa,xb=Q[0][0][0],Q[0][1][0]; xa,xb=min(xa,xb),max(xa,xb); y0=Q[0][2][1]
hull([(x,y,z) for x in(xa,xb) for y,z in((y0,0),(y0,ZS),(y0-256,0))],lambda n:'ob_top' if n[2]>.7 else 'ob_hull_*')
# the star at the thin end: a jump away, on the enemy's side
xe,ye=Q[-1][2]; xq,yq=Q[-2][2]; L=math.hypot(xe-xq,ye-yq); ux,uy=(xe-xq)/L,(ye-yq)/L
SX,SY=round(xe+ux*205),round(ye+uy*205)
T='b'; star4(SX,SY,104,ZS,legs=30); T='r'
# ladder on the swoosh near the middle
xm,ym,_,_,wm=sw(.52); 
# ---- the station: a platform on legs with a block on it, south of the flag line
slab(-1040,-420,-700,-60,144); 
for a in((-1040,-420,-992,-372),(-748,-420,-700,-372),(-1040,-108,-992,-60),(-748,-108,-700,-60)): leg(*a,128)
box(-1040,-420,144,-900,-300,216,top='ob_top'); slab(-1048,-428,-892,-292,232)
ladder(-1016,-60,'n',144); ladder(-724,-420,'s',144); crate(-884,-356,48,144)
# ---- the moon: a round block close to the ring, with boxes to it
prism(ngon(-560,60,84),0,104,side=('ob_planet',1.)); prism(ngon(-560,60,92),104,120,side='ob_glow_*'); crate(-704,24,64); crate(-744,30,36)
# ---- the big deck in the south west, with a hole to drop through
z=184
for a in((-1010,-930,-560,-840),(-1010,-840,-870,-700),(-720,-840,-560,-700),(-1010,-700,-560,-610)): slab(*a,z)
for a in((-1010,-930,-950,-870),(-620,-930,-560,-870),(-1010,-670,-950,-610),(-620,-670,-560,-610)): leg(*a,z-16)
ladder(-590,-610,'n',z); ladder(-1010,-900,'w',z); crate(-700,-820,48); 
box(-1010,-690,z,-910,-610,z+64); slab(-1018,-698,-902,-602,z+80); crate(-890,-668,40,z)
# ---- star pads up the corner behind it
star4(-1190,-760,92,120,legs=26); star4(-1270,-960,96,176,legs=26); crate(-1226,-640,72); crate(-1154,-626,40)
# ---- slopes to surf and trick on along the south wall, near the middle
hull([(x,y,z) for x in(-420,-170) for y,z in((-HY,0),(-HY,112),(-HY+80,0))],lambda n:'ob_planet' if n[1]>.3 else 'ob_hull_*')
hull([(x,y,z) for y in(-760,-520) for x,z in((-330,0),(-226,0),(-250,88),(-306,88))],lambda n:'ob_top' if n[2]>.9 else 'ob_planet' if abs(n[0])>.3 else 'ob_hull_*')
crate(-440,-620,48)
# ---- surfs: along the north wall, in from the corner ledge, out over the middle; and one beside the flag that carries up to the ledge
hull([(x,y,z) for x in(-1050,-330) for y,z in((HY-100,0),(HY-100,36),(HY,204),(HY,0))],lambda n:'ob_planet' if n[2]>.3 else 'ob_hull_*')
hull([(x,y,z) for y in(200,636) for x,z in((-HX+108,0),(-HX+108,8),(-HX,196),(-HX,0))],lambda n:'ob_planet' if n[2]>.3 else 'ob_hull_*')
# ---- boosts: about 100 over the last place to stand, too high alone
slab(-HX,120,-HX+72,330,344); slab(-970,-HY,-790,-HY+76,284); star4(-970,-196,84,332); star4(0,0,96,306,rim='ob_glow_w',both=False)
# ---- more to trick on
# the wall with the window
box(-930,262,0,-760,286,48); box(-930,262,48,-882,286,120); box(-808,262,48,-760,286,120); slab(-934,258,-756,290,136); 
# two blocks to climb, then stars in the air: from the swoosh or from the blocks up and over to the ring
leg(-780,384,-676,480,88); slab(-784,380,-672,484,104); leg(-600,544,-500,636,144); slab(-604,540,-496,640,160)
star4(-560,745,84,216); star4(-335,606,84,264)
# a ridge to surf on both sides, with a thin top to run on
hull([(x,y,z) for x in(-410,-170) for y,z in((540,0),(680,0),(598,116),(622,116))],lambda n:'ob_top' if n[2]>.9 else 'ob_planet' if n[2]>.3 else 'ob_hull_*')
# round pads to hop along the middle, over to the low end of the ring
for x,y,z in((-100,-760,48),(-150,-660,64),(-96,-566,76),(-150,-470,84)): prism(ngon(x,y,30),0,z-12,side='ob_hull_*'); prism(ngon(x,y,36),z-12,z,side='ob_glow_*')
# a second deck on the end wall between flag and corner, open below
slab(-HX,-560,-1270,-330,168); leg(-1310,-560,-1270,-520,152); leg(-1310,-370,-1270,-330,152); ladder(-1290,-330,'n',168); slab(-HX,-560,-1340,-470,216); box(-HX,-556,168,-1344,-474,200)
# a beam from the station to the moon, one foot wide
hull([(x,y,z+d) for x,y,z in((-712,-60,144),(-684,-60,144),(-636,28,120),(-608,-4,120)) for d in(0,-10)],lambda n:'ob_star' if n[2]>.7 else 'ob_glow_*')
# steps on the south wall up to the deck side, and a pipe to run on
box(-560,-HY,0,-470,-HY+64,64); box(-690,-HY,0,-600,-HY+64,116)
# ---- low walls to hide behind and hop over
box(-540,-300,0,-500,-170,48); box(-560,420,0,-430,460,56); crate(-430,412,40); crate(-820,560,56); crate(-764,572,36)
# ---- a ledge on the west wall in the north corner
slab(-HX,640,-HX+88,960,216); leg(-HX,780,-HX+60,820,200); ladder(-HX+60,800,'e',216) if 0 else None
leg(-HX+80,790,-HX+88,838,200) if 0 else None
leg(-HX+24,776,-HX+88,824,200); ladder(-HX+88,800,'e',216); crate(-1290,900,56,ZS-160); slab(-HX+88,HY-72,-1080,HY,208); leg(-1110,HY-40,-1080,HY,192)

# ---- the KAYTOS crest on both long walls
for x in(-620,): 
    n=np.array([0,-1.,0]); b=box(x-80,HY-3,266,x+80,HY,426,top='ob_dark',side='ob_dark',to=(q:=[]),both=False); b.pl=[(m,d,('ob_crest',np.array([1.,0,0]),np.array([0,0,-1.]),(-(x-80)/.625)%256,(426/.625)%256,.625,.625) if m[1]<-.9 else t) for m,d,t in b.pl]; detail+= [b,b.turned()]
# =============================================================== things and people
for x,y in((-1064,56),(-1064,-56),(-1112,120),(-1112,-120),(-1200,152),(-1200,-152),(-1288,140),(-1288,-140),(-1000,56),(-1000,-40)): pt('x',x,y,38,0,classname='info_player_deathmatch')
for x in(-144,-72,0,72,144):
    for y in(HY+80,HY+170): pt('cap_jail_t',x,y,JZ0+38,270,other='cap_jail_ct')
pt('cap_mid',0,0,300,both=False)
fl=lambda x,y,z,**k: pt('cap_flash',x,y,z+24,**k); sm=lambda x,y,z,**k: pt('cap_smoke',x,y,z+24,**k)
fl(0,0,204,both=False); fl(-956,-360,232); fl(SX,SY,ZS); sm(-970,-650,264); sm(-HX+40,900,216); sm(-560,60,120)
for x in(-1250,-900,-550,-200):
    for s in(1,-1): pt('cap_seat',x,s*(HY+64+D*1.5),WALL+R*2+38,270 if s>0 else 90)
for y in(-560,0,560): pt('cap_seat',-HX-64-D*1.5,y,WALL+R*2+38,0)
# ---- the knife arena above it all
KZ=1400; prism(ngon(0,0,560),KZ-40,KZ-16,top='ob_dark',side='ob_ring',both=False); 
def half(poly): 
    return None
O=ngon(0,0,544); west=[(0,544*math.cos(math.pi/8))]+[p for p in O if p[0]<0]+[(0,-544*math.cos(math.pi/8))]
prism(west,KZ-16,KZ,top='ob_deck_*',side='ob_glow_*')
box(-6,-496,KZ,6,496,KZ+1,top='ob_line',side='ob_line',both=False)
star4(-250,0,150,KZ+1,th=1,k=.30) ; 
for i in range(8):                                                       # glowing rail and invisible wall
    a,b=O[i],O[(i+1)%8]; f=lambda p,k:(p[0]*k,p[1]*k); own='ob_glow_r' if a[0]+b[0]<-1 else 'ob_glow_b' if a[0]+b[0]>1 else 'ob_glow_w'
    hull([(*f(p,k),z) for p in(a,b) for k in(1.0,1.02) for z in(KZ+36,KZ+44)],lambda n:own,both=False)
    for k in(0,.5): 
        q=(a[0]+(b[0]-a[0])*k,a[1]+(b[1]-a[1])*k); prism([(q[0]+dx,q[1]+dy) for dx,dy in((-5,-5),(5,-5),(5,5),(-5,5))],KZ-16,KZ+36,side='ob_star',both=False)
    hull([(*f(p,k),z) for p in(a,b) for k in(1.0,1.03) for z in(KZ,TOP)],lambda n:'CLIP',to=world,both=False)
N=0
for x,ys in((-440,(0,-64,64,-128,128,-192,192)),(-376,(-32,32,-96,96,-160,160,-224,224))):
    for y in ys: pt('cap_knife_t',x,y,KZ+38,0,other='cap_knife_ct')
for x in(-300,): 
    for y in(-300,300): light(x,y,KZ+260,'200 210 255 170')
# ---- light: the white sun far behind the planet, blue sky light, and lamps that glow by themselves (orbit.rad)
ents.append(({'classname':'light_environment','origin':'0 0 1000','angles':'0 235 0','pitch':'-56','_light':'225 230 255 72','_diffuse_light':'150 165 245 150','_spread':'4'},None))
for x,y in((-1000,520),(-420,-880),(-1240,-420)): light(x,y,330,'150 170 255 80')

def main():
    kv=lambda e:''.join('"%s" "%s"\n'%i for i in e.items())
    o='{\n'+kv({'classname':'worldspawn','message':'KAYTOS Orbit','skyname':'ktorbit','MaxRange':'8192','mapversion':'220','wad':'/home/claude/orbit/orbit.wad;/home/claude/tools/sdhlt/tools/sdhlt.wad;'})+''.join(b.text() for b in world)+'}\n'
    for i in range(0,len(detail),1): o+='{\n"classname" "func_detail"\n'+detail[i].text()+'}\n'
    for e,bs in ents: 
        if e['classname'].startswith('info_player'): e={k:v for k,v in e.items() if k!='targetname'}
        o+='{\n'+kv(e)+(''.join(b.text() for b in bs) if bs else '')+'}\n'
    open('kaytos_capture_orbit.map','w').write(o); print('world',len(world),'detail',len(detail),'ents',len(ents),'star',SX,SY,'tip',Q[-1][2],'ramp',xa,xb,y0)
main()
