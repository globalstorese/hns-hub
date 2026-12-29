# the game's T knife in the colours of the teams, like the CT knife: silver blade, black guard, handle in the team's colour.
# Both sides of the knife share one picture, one of them mirrored: the pictures lie side by side (left half as it is, right half
# with the letters the other way round), and the mirrored corners look at the right half.
import numpy as np,cv2
from PIL import Image
from rend import vtf
from mdl import M
from team import TEAM,paste,tint,crest,word,W,K
SRC='g/models/weapons/v_knife_default_t'
def split():
    """(new uv, which corners are mirrored) ; the letters must be right on both sides"""
    m=M(SRC); vote=np.zeros(len(m.V))
    for _,_,_,F in m.meshes:
        u=m.V['uv'][F]; a,b=u[:,1]-u[:,0],u[:,2]-u[:,0]; s=np.sign(a[:,0]*b[:,1]-a[:,1]*b[:,0]); [np.add.at(vote,F[:,k],s) for k in range(3)]
    mir=vote<0; bad=sum((mir[F].any(1)&~mir[F].all(1)).sum() for _,_,_,F in m.meshes); return m,mir,bad
def paint(t,F=False):
    n,c=TEAM[t]; cr,wd=crest(n),word(n); a=vtf('g/materials/models/weapons/v_models/knife_t/knife_t.vtf')[...,:3].astype('f4'); l=a.max(2); y,x=np.mgrid[:1024,:1024]
    det=np.clip(l/np.maximum(cv2.GaussianBlur(l,(0,0),30),10),.55,1.7)
    metal=(np.array([172,177,185.])*np.clip(1+(det-1)*.55,.6,1.35)[...,None])
    edge=np.clip((l-88)/40,0,1)[...,None]*(y<245)[...,None]; metal=metal*(1-edge)+np.array([232,235,240.])*edge
    o=metal.copy(); g=(y>=252); o[g]=(K*1.15*np.clip(det,.7,1.5)[...,None])[g]
    h=(x>405)&(y>338); wood=h&((a[...,0]-a[...,2])>14); wm=cv2.morphologyEx(wood.astype('u1'),cv2.MORPH_CLOSE,np.ones((31,31))); wm=cv2.morphologyEx(wm,cv2.MORPH_OPEN,np.ones((21,21)))*h
    wm=cv2.GaussianBlur(wm.astype('f4'),(0,0),1.2)[...,None]; shade=np.clip(1+(det-1)*.45,.72,1.25)[...,None]*np.clip(cv2.GaussianBlur(l,(0,0),12)/70,.62,1.12)[...,None]
    col=c*shade; o=o*(1-wm)+col*wm
    st=np.zeros((1024,1024),'f4')
    for cx,x0,x1,top,bot,curve in ((556,428,686,395,968,26),(868,738,1003,362,972,26)):
        for f_ in (.14,.29,.71,.86):
            yy=top+(bot-top)*f_-curve*(1-2*abs(f_-.5)*0)*0; xs=(x>=x0-24)&(x<=x1+24); st[(np.abs(y-yy)<5.2)&xs]=1
    st=cv2.GaussianBlur(st,(0,0),.8)[...,None]*wm; o=o*(1-st)+W*np.clip(shade,.8,1.05)*st
    for cx,cy in ((556,684),(868,668)): paste(o,cr,cx,cy,118,flip=F)
    paste(o,tint(wd,c*.85),560,126,46,rot=180,flip=F)
    return np.clip(o,0,255).astype('u1')
if __name__=='__main__':
    m,mir,bad=split(); print('mirrored corners',mir.mean().round(3),'of',len(mir),'triangles on both sides',bad)
    import cgview,knifepose
    cgview.POSE['v_knife_default_t']=knifepose.pose()[0]
    T=lambda t,p:np.array(Image.open(f't/team/{t}_{p}.png').convert('RGB')); sh=Image.new('RGB',(1600,1800))
    for i,t in enumerate(TEAM):
        A,B=paint(t),paint(t,True); Image.fromarray(A).save(f't/team/{t}_cg_knifet.png'); Image.fromarray(B).save(f't/team/{t}_cgm_knifet.png')
        # the preview tells the two sides apart by itself
        old=cgview.cg.__code__
        w=M(SRC); n=w.meshes[0][2]; keep=cgview.scene
        cgview.scene=lambda items,**k: keep([(items[0][0],items[0][1],items[0][2],{n:A,n+'_m':B}),items[1]],**k)
        sh.paste(cgview.cg('v_knife_default_t',A,(T(t,'cg_glove'),T(t,'cgm_glove')),(T(t,'cg_sleeve'),T(t,'cgm_sleeve')),w=1600,h=900,bg=(58,62,70),off=(-1.5,.5,.8)),(0,900*i)); cgview.scene=keep
    sh.save('/tmp/kt_prev.png'); Image.open('t/team/ct_cg_knifet.png').save('/tmp/kt_ct.png')
    import shutil,bz2,glob,struct,os
    from setteam import base,wv,vmt,V,O,T as TD,rgba,D,S,H
    import vm
    from vm import I
    for t in TEAM:
        A,B=(np.array(Image.open(f't/team/{t}_{p}_knifet.png')) for p in ('cg','cgm')); a=np.full((1024,2048),40,'u1'); a[:252]=210; wv(rgba(np.hstack([A,B]),a),f'team_knifet_{t}_{V}',1)
        vmt(f'team_knifet_{t}_{V}',[('$phong','1'),('$phongdisablehalflambert','1'),('$basemapalphaphongmask','1'),('$phongexponent','35'),('$phongboost','.9'),('$phongfresnelranges','[.4 .7 1]'),('$phongalbedotint','1'),('$envmap','env_cubemap'),('$basealphaenvmapmask','1'),('$envmapfresnel','1'),('$envmaptint','[.12 .12 .13]')])
    v=bytearray(open(SRC+'.vvd','rb').read()); a=np.frombuffer(v,np.dtype([('w','<f4',3),('b','i1',3),('n','u1'),('p','<f4',3),('nr','<f4',3),('uv','<f4',2)]),len(m.V),m.vo).copy()
    a['uv'][:,0]=np.clip(a['uv'][:,0],0,1)/2+np.where(mir,.5,0); v[m.vo:m.vo+48*len(m.V)]=a.tobytes()
    for e in ('.mdl','.dx90.vtx'): shutil.copy(SRC+e,'t/src_t'+e)
    open('t/src_t.vvd','wb').write(v); base('t/src_t','t/b_t',[f'team_knifet_{t}_{V}' for t in TEAM],None)
    for i,dd in enumerate(D):
        for j,s in enumerate(S):
            for k,h in enumerate(H): vm.move('t/b_t',O+f't{i}{j}{k}_{V}',f'weapons/kaytos/t_{V}.mdl',(dd,s,h),share=O+f't_{V}')
    n=0
    for p in glob.glob(O+f't[0-9_]*{V}*')+glob.glob(TD+'team_knifet_*'):
        if p.endswith('.bz2'): continue
        x=open(p,'rb').read(); open(p+'.bz2','wb').write(bz2.compress(x,9)); n+=os.path.getsize(p+'.bz2')
    print('packed MB',round(n/1e6,2),sorted(os.path.basename(p) for p in glob.glob(O+f't[0-9_]*{V}*') if not p.endswith('.bz2'))[:3])
