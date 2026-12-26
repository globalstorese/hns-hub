import json,sys,colorsys
from PIL import Image,ImageDraw,ImageFont
d=json.load(open(sys.argv[1])); K=9; nx,ny=d['size']; G=d['grid']; ox,oy=d['origin']; M=30; TOP=40; W=nx*K+2*M; H=ny*K+TOP+110
im=Image.new('RGB',(W,H),(16,20,28)); g=ImageDraw.Draw(im,'RGBA')
def P(x,y): return M+(x-ox)/G*K, TOP+(ny-1-(y-oy)/G)*K
try: f=ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf',26); fs=ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',24)
except OSError: f=fs=ImageFont.load_default()
zs=[s[2] for s in d['spots']]; lo,hi=min(zs),max(zs)
for i,j,z,p,e,low in sorted(d['spots'],key=lambda s:s[2]):
    t=(z-lo)/(hi-lo+1); c=int(55+125*t); x,y=M+i*K,TOP+(ny-1-j)*K; g.rectangle((x-K/2,y-K/2,x+K/2,y+K/2),fill=(int(c*.72),int(c*.85),c)if not low else (c//2,c//2,c//3))
for i,j,z,p,e,low in d['spots']:
    if e: x,y=M+i*K,TOP+(ny-1-j)*K; g.rectangle((x-2,y-2,x+2,y+2),fill=(255,255,255,70))
for s in d['surfs']: a,b=P(s['lo'][0],s['hi'][1]),P(s['hi'][0],s['lo'][1]); g.rectangle((*a,*b),outline=(190,110,255),width=4)
C={'easy':(90,220,120),'run':(255,214,64),'pre':(255,140,40),'long':(255,60,60)}
for l in sorted(d['links'],key=lambda l:l['speed']):
    if l['type']!='jump' or l['level']=='easy': continue
    a,b=P(*l['start'][:2]),P(*l['end'][:2]); g.line((*a,*b),fill=C[l['level']]+(230,),width=4); g.ellipse((b[0]-6,b[1]-6,b[0]+6,b[1]+6),fill=C[l['level']])
for L in d['ladders']:
    x,y=P((L['lo'][0]+L['hi'][0])/2,(L['lo'][1]+L['hi'][1])/2); ok=L['bottom'] and L['top']; g.rectangle((x-9,y-9,x+9,y+9),fill=(40,210,255) if ok else (255,0,200),outline=(0,0,0),width=2)
x=M; y=H-86
for n,c in (('Ladder',(40,210,255)),('Surf',(190,110,255)),('Normal jump',C['run']),('Needs pre',C['pre']),('Long jump',C['long'])):
    g.rectangle((x,y,x+26,y+26),fill=c); g.text((x+36,y-1),n,font=fs,fill=(230,235,245)); x+=60+g.textlength(n,font=fs)+22
g.text((M,H-42),'Lighter = higher. Easy jumps and drops are left out.',font=fs,fill=(150,160,175))
im.save(sys.argv[2]); print(im.size)
