# the banners in the site's 3D version of the map
import sys,json,shutil,numpy as np
sys.path.insert(0,'/home/claude/banner'); src=open('/home/claude/banner/make.py').read(); ns={}; exec(src[:src.index('b=BSP(SRC)')],ns)
from PIL import Image
d='/home/claude/hns-client/renderer/maps/queue_brick-world4/'; s=open(d+'map.js').read(); i=s.index(']=')+2; m=json.loads(s[i:].rstrip().rstrip(';'))
g=ns['cloth'](); P=json.load(open('/home/claude/banner/banners.json')); n=len(m['groups'])
light=lambda N: float(np.clip(.62+.38*max(0,N@np.array([.35,.5,.79])),.1,1))
out={k:dict(name=k,tex=n+j,pos=[],uv=[],col=[],idx=[]) for j,k in enumerate(('banner_t','banner_ct','banner_rod'))}
for x,y,z,yaw,t,sc in P:
    c,q=np.cos(np.radians(yaw)),np.sin(np.radians(yaw)); R=np.array([[c,-q,0],[q,c,0],[0,0,1]])
    for k,T in g.tri.items():
        o=out['banner_'+t if k==0 else 'banner_rod']; seen={}
        for tr in T:
            for v in tr[::-1]:
                if v not in seen:
                    seen[v]=len(o['pos'])//3; p=R@np.array(v[0])*sc+[x,y,z]; N=R@np.array(v[1]); o['pos']+=[round(float(p[0]),1),round(float(p[2]),1),round(float(-p[1]),1)]; o['uv']+=[round(float(v[2][0]),3),round(1-float(v[2][1]),3)]; o['col']+=[round(light(N),2)]*3
                o['idx'].append(seen[v])
m['groups']+=list(out.values())
for k,f in(('banner_t','banner_t'),('banner_ct','banner_ct'),('banner_rod','banner_rod')): im=Image.open(f'/home/claude/banner/{f}.png').convert('RGB'); im.thumbnail((512,1024)); im.quantize(128).save(d+f'tex/{out[k]["tex"]}.png')
open(d+'map.js','w').write(s[:i]+json.dumps(m,separators=(',',':'))+';\n')
