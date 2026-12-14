# KAYTOS Trick Jump hub: open-air courtyard, fountain, 3 portal arches, spawn side with signs.
brushes=[]; ents=[]
AX={'x':((0,1,0),(0,0,-1)),'y':((1,0,0),(0,0,-1)),'z':((1,0,0),(0,-1,0))}
def face(p, tex, axis, sc=1.0, off=(0,0), uaxis=None, vaxis=None):
    u,v=AX[axis]
    if uaxis: u=uaxis
    if vaxis: v=vaxis
    return f"( {p[0][0]} {p[0][1]} {p[0][2]} ) ( {p[1][0]} {p[1][1]} {p[1][2]} ) ( {p[2][0]} {p[2][1]} {p[2][2]} ) {tex} [ {u[0]} {u[1]} {u[2]} {off[0]} ] [ {v[0]} {v[1]} {v[2]} {off[1]} ] 0 {sc} {sc}"
def box(a, b, tex, ov=None, sc=1.0):
    # ov: per-face overrides {'-x':(tex,sc,off,u,v) ...}
    x1,y1,z1=a; x2,y2,z2=b
    assert x1<x2 and y1<y2 and z1<z2, (a,b)
    ov=ov or {}
    def t(k, axis):
        o=ov.get(k)
        if o: return o
        return (tex, sc, (0,0), None, None)
    F=[]
    tx=t('-x','x'); F.append(face(((x1,0,0),(x1,1,0),(x1,0,1)), tx[0],'x',tx[1],tx[2],tx[3],tx[4]))
    tx=t('+x','x'); F.append(face(((x2,0,0),(x2,0,1),(x2,1,0)), tx[0],'x',tx[1],tx[2],tx[3],tx[4]))
    tx=t('-y','y'); F.append(face(((0,y1,0),(0,y1,1),(1,y1,0)), tx[0],'y',tx[1],tx[2],tx[3],tx[4]))
    tx=t('+y','y'); F.append(face(((0,y2,0),(1,y2,0),(0,y2,1)), tx[0],'y',tx[1],tx[2],tx[3],tx[4]))
    tx=t('-z','z'); F.append(face(((0,0,z1),(1,0,z1),(0,1,z1)), tx[0],'z',tx[1],tx[2],tx[3],tx[4]))
    tx=t('+z','z'); F.append(face(((0,0,z2),(0,1,z2),(1,0,z2)), tx[0],'z',tx[1],tx[2],tx[3],tx[4]))
    brushes.append("{\n"+"\n".join(F)+"\n}")
R=576; T=32; H=512   # interior half size, wall thickness, sky height
# rotate helper: side 'n' (wall at +y), 'e' (+x), 'w' (-x), 's' (-y); local (u right-from-inside, v outward, z)
def rot(side,u,v):
    return {'n':(u,v),'s':(-u,-v),'e':(v,-u),'w':(-v,u)}[side]
def lbox(side, u1,u2, v1,v2, z1,z2, tex, ov=None, sc=1.0):
    p=[rot(side,u1,v1),rot(side,u2,v2)]
    xs=sorted([p[0][0],p[1][0]]); ys=sorted([p[0][1],p[1][1]])
    box((xs[0],ys[0],z1),(xs[1],ys[1],z2),tex,ov,sc)
INNER={'n':'-y','s':'+y','e':'-x','w':'+x'}       # face pointing into the courtyard
RIGHT={'n':(1,0,0),'s':(-1,0,0),'e':(0,-1,0),'w':(0,1,0)}  # texture right when looking at that wall from inside

# floor: stone cross paths + grass quadrants
P=112
box((-R-T,-P,-32),(R+T,P,0),'ston_1block',sc=0.5)
box((-P,P,-32),(P,R+T,0),'ston_1block',sc=0.5)
box((-P,-R-T,-32),(P,-P,0),'ston_1block',sc=0.5)
for sx in (-1,1):
    for sy in (-1,1):
        xs=sorted([sx*P,sx*(R+T)]); ys=sorted([sy*P,sy*(R+T)])
        box((xs[0],ys[0],-32),(xs[1],ys[1],0),'grass1')
# sky
box((-R-T,-R-T,H),(R+T,R+T,H+32),'sky')

OPEN=96; OH=224; DEEP=128
portal_tex={'n':'portal_green','e':'portal_red','w':'portal_gold'}
sign_tex={'n':'sign_floppy','e':'sign_brick','w':'sign_ruins','s':'sign_kaytos'}
for side in 'nesw':
    has_portal = side in portal_tex
    lower,upper='Brick13b','Brick05-2'
    if has_portal:
        # wall segments around the opening
        for (u1,u2) in ((-R-T,-OPEN),(OPEN,R+T)):
            lbox(side,u1,u2,R,R+T,0,160,lower); lbox(side,u1,u2,R,R+T,160,H,upper,sc=1.0)
        lbox(side,-OPEN,OPEN,R,R+T,OH,H,upper)
        # alcove behind the opening
        lbox(side,-OPEN-T,-OPEN,R+T,R+T+DEEP,-32,OH+T,'ston_1block',sc=0.5)
        lbox(side,OPEN,OPEN+T,R+T,R+T+DEEP,-32,OH+T,'ston_1block',sc=0.5)
        lbox(side,-OPEN,OPEN,R+T,R+T+DEEP,-32,0,'ston_1block',sc=0.5)
        lbox(side,-OPEN,OPEN,R+T,R+T+DEEP,OH,OH+T,'ston_1block',sc=0.5)
        # glowing back of the portal (192 x 224 -> texture 64x128 tiles)
        inn={'n':'-y','s':'+y','e':'-x','w':'+x'}[side]
        lbox(side,-OPEN,OPEN,R+T+DEEP,R+T+DEEP+T,-32,OH+T,'ston_1block',ov={inn:(portal_tex[side],1.5,(0,0),RIGHT[side],(0,0,-1))},sc=0.5)
        # arch frame: wooden posts and beam on the courtyard side
        lbox(side,-OPEN-24,-OPEN,R-16,R,0,OH+24,'Twood1',sc=0.5)
        lbox(side,OPEN,OPEN+24,R-16,R,0,OH+24,'Twood1',sc=0.5)
        lbox(side,-OPEN-24,OPEN+24,R-16,R,OH,OH+24,'Twood1',sc=0.5)
    else:
        lbox(side,-R-T,R+T,R,R+T,0,160,lower); lbox(side,-R-T,R+T,R,R+T,160,H,upper)
    # painted sign: 192 x 48 board (256x64 texture at 0.75), 8 units off the wall
    sz=(OH+40) if has_portal else 200
    u_off=96/0.75; v_off=((sz+48)/0.75)%64
    lbox(side,-96,96,R-24 if has_portal else R-8,(R-16) if has_portal else R,sz,sz+48,'Twood1',
         ov={INNER[side]:(sign_tex[side],0.75,(u_off,v_off),RIGHT[side],(0,0,-1))},sc=0.5)
# logo plaque on the spawn wall above the sign
box((-48,-R,272),(48,-R+8,368),'Twood1',ov={'+y':('sign_logo',0.75,(-(-48)/0.75 % 128, (368/0.75) % 128),(-1,0,0),(0,0,-1))},sc=0.5)

# hedges along the walls (leave room around portals and paths)
def hedge(a,b): box(a,b,'spa_hedge01a',sc=0.5)
for s in (-1,1):
    for side_y in (-1,1):
        # along north/south walls
        xs=sorted([s*(P+120),s*(R-8)]); 
        y0=side_y*R; ys=sorted([y0, y0-side_y*48])
        hedge((xs[0],ys[0],0),(xs[1],ys[1],56))
        # along east/west walls
        ys2=sorted([s*(P+120),s*(R-56)]); x0=side_y*R; xs2=sorted([x0,x0-side_y*48])
        hedge((xs2[0],ys2[0],0),(xs2[1],ys2[1],56))

# fountain
F=112
for (a,b) in [((-F,-F,0),(F,-F+20,32)),((-F,F-20,0),(F,F,32)),((-F,-F+20,0),(-F+20,F-20,32)),((F-20,-F+20,0),(F,F-20,32))]:
    box(a,b,'Brick5',sc=0.5)
box((-F+20,-F+20,-32),(F-20,F-20,0),'ston_1block',sc=0.5)          # basin floor (below grade)
box((-F+20,-F+20,0),(F-20,F-20,20),'!water2b')                      # water
box((-20,-20,0),(20,20,88),'ston_1block',sc=0.5)                   # column
box((-52,-52,88),(52,52,100),'Brick5',sc=0.5)                       # top bowl

# lamp posts with lights, benches near spawn
for (x,y) in [(-P-40,-P-40),(P+40,-P-40),(-P-40,P+40),(P+40,P+40)]:
    box((x-8,y-8,0),(x+8,y+8,136),'Twood1',sc=0.5)
    box((x-14,y-14,136),(x+14,y+14,148),'spa_wood01b',sc=0.5)
    ents.append({'classname':'light','origin':f'{x} {y} 170','_light':'255 196 128 260'})
for x in (-288,288):
    box((x-80,-R+80,0),(x+80,-R+112,18),'spa_wood01b',sc=0.5)
    box((x-80,-R+64,0),(x+80,-R+80,40),'spa_wood01b',sc=0.5)
for (x,y,sz) in [(-R+40,R-120,48),(-R+40,R-72,48),(-R+88,R-72,40),(R-40,-R+40,56),(R-96,-R+40,40),(R-40,-R+96,40)]:
    box((x-sz/2,y-sz/2,0),(x+sz/2,y+sz/2,sz),'CrateSide01',sc=sz/128)

# portal lights
pcol={'n':'90 255 160 320','e':'255 110 90 320','w':'255 200 90 320'}
for side in 'new':
    u,v=rot(side,0,R+T+DEEP/2); ents.append({'classname':'light','origin':f'{u} {v} 150','_light':pcol[side]})
    u,v=rot(side,0,R-60); ents.append({'classname':'light','origin':f'{u} {v} 270','_light':'255 220 170 180'})
u,v=rot('s',0,R-60); ents.append({'classname':'light','origin':f'{u} {v} 300','_light':'255 220 170 200'})
ents.append({'classname':'light_environment','origin':'0 0 400','angles':'-55 130 0','pitch':'-55','_light':'255 226 190 210','_diffuse_light':'150 170 220 60'})
# spawns: 16 CT + 16 T on the south side, facing the fountain
k=0
for row in range(2):
    for i in range(8):
        x=-224+i*64; y=-R+160+row*64
        ents.append({'classname':'info_player_start' if row==0 else 'info_player_deathmatch','origin':f'{x} {y} 36','angle':'90'})
        if row==0: ents.append({'classname':'info_player_deathmatch','origin':f'{x} {y+128} 36','angle':'90'})
        else: ents.append({'classname':'info_player_start','origin':f'{x} {y+128} 36','angle':'90'})
out=['{','"classname" "worldspawn"','"mapversion" "220"','"wad" "hub.wad"','"skyname" "cm-twildes_"','"message" "KAYTOS Trick Jump Hub"']+brushes+['}']
for e in ents: out+=['{']+[f'"{k}" "{v}"' for k,v in e.items()]+['}']
open('kaytos_hub.map','w').write("\n".join(out)+"\n")
print(len(brushes),'brushes',len(ents),'ents')
