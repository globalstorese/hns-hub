import numpy as np,struct
from PIL import Image,ImageDraw,ImageFont
import cgview,eye
from eye import E,ROOT
T=lambda t,p:np.array(Image.open(f't/team/{t}_{p}.png').convert('RGB'))
Wd,Hd=1600,900
def cg(t,m,x): return cgview.cg(m,T(t,'cg_'+x),(T(t,'cg_glove'),T(t,'cgm_glove')),(T(t,'cg_sleeve'),T(t,'cgm_sleeve')),w=Wd,h=Hd,bg=(58,62,70),off=(-1.5 if 'knife' in m else -2,.5,.8))
def o16(t,k,seq,fr):
    e=E(ROOT+f'models/weapons/kaytos/{k}111_'+('v4' if k=='rk' else 'v5')); n,W=e.pose(seq,fr); O={}
    for _,_,x,_ in e.meshes:
        y=x.replace('m16_','').rsplit('_v',1)[0]; O[x]=T(t,'o_'+y); O[x+'_m']=T(t,'m_'+y)
    X,Q=cgview.skin(e,e.bn,W,e.p2b); return cgview.scene([(e,X,Q,O)],w=Wd,h=Hd,bg=(58,62,70))
if __name__=='__main__':
    f=ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf',26); V=[]
    for t in ('ct','t'):
        V.append([cg(t,'v_knife_default_ct','knife'),cg(t,'v_eq_flashbang','flash'),cg(t,'v_eq_smokegrenade','smoke')]); V.append([o16(t,'rk',1,30),o16(t,'rf',0,5),o16(t,'rs',0,5)])
    F=lambda n:ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf',n)
    CR={'k':(20,250,1420,900),'n':(930,470,1430,900)}; G=12; W0=1400; kh=int(W0*650/1400); nw=(W0-G)//2; nh=int(nw*430/500); HB=64; LB=44
    H0=2*(HB+2*(LB+kh+G+nh+G))+G; c=Image.new('RGB',(W0+2*G,H0),(18,19,23)); d=ImageDraw.Draw(c); y=G
    for i,(nm,col) in enumerate((('CT',(40,96,235)),('T',(214,34,44)))):
        d.rectangle([G,y,G+W0,y+HB-10],fill=col); d.text((G+18,y+(HB-10)//2),nm,font=F(34),fill='white',anchor='lm'); y+=HB
        for j,lab in enumerate(('CS:GO models','1.6 models')):
            d.text((G+4,y+LB//2-2),lab,font=F(26),fill=(225,227,232),anchor='lm'); y+=LB; r=V[2*i+j]
            c.paste(r[0].crop(CR['k']).resize((W0,kh),Image.LANCZOS),(G,y)); y+=kh+G
            for q in (1,2):
                x=G+(q-1)*(nw+G); c.paste(r[q].crop(CR['n']).resize((nw,nh),Image.LANCZOS),(x,y)); d.text((x+14,y+12),('Flash','Smoke')[q-1],font=F(24),fill=(225,227,232))
            y+=nh+G
    c.save('t/kaytos_team_sets.png'); print(c.size)
