import os,glob,bz2,numpy as np
from gs2s import GS,write
from srctools.vtf import VTF,ImageFormats,VTFFlags
from setbuild import O,T,D,S,H
V='v3'; SRC='/home/claude/hns-client/web/files/skins/mariner/'
TX={'knifeskin.bmp':'m16_knife','view_glove.bmp':'m16_glove','view_finger.bmp':'m16_finger','view_skin.bmp':'m16_skin','flash_body.bmp':'m16_flash_body','flash_top.bmp':'m16_flash_top','flash_spoon.bmp':'m16_flash_spoon','smoke_body.bmp':'m16_smoke_body','smoke_top.bmp':'m16_smoke_top','smoke_spoon.bmp':'m16_smoke_spoon'}
K=[('draw','ACT_VM_DRAW',1,0,'draw',.0,.2),('idle1','ACT_VM_IDLE',3,0,'idle',.2,.2),('idle2','ACT_VM_IDLE',1,0,'idle',.2,.2),('light_miss1','ACT_VM_MISSCENTER',1,2,'midslash1',.05,.2),('light_miss2','ACT_VM_MISSCENTER',1,2,'midslash2',.05,.2),
 ('light_hit1','ACT_VM_HITCENTER',1,2,'midslash1',.05,.2),('light_hit2','ACT_VM_HITCENTER',1,2,'midslash2',.05,.2),('light_backstab','ACT_VM_SWINGHIT',1,2,'midslash1',.05,.2),('light_backstab2','ACT_VM_SWINGHIT',1,2,'midslash2',.05,.2),
 ('heavy_miss1','ACT_VM_MISSCENTER2',1,2,'stab_miss',.05,.2),('heavy_hit1','ACT_VM_HITCENTER2',1,2,'stab',.05,.2),('heavy_backstab','ACT_VM_SWINGHARD',1,2,'stab',.05,.2),('lookat01','',0,0,'idle',.2,.2)]
N=[('idle','ACT_VM_IDLE',1,0,'idle',.1,.2),('pullpin','ACT_VM_PULLPIN',1,0,'pullpin',.1,.1),('throw','ACT_VM_THROW',1,2,'throw',.0,.1),('deploy','ACT_VM_DRAW',1,2,'deploy',.0,.2),('underhand','ACT_VM_RELEASE',1,2,'throw',.0,.1),('throwcharge_blend','',0,0,'pullpin',.1,.1)]
def ev(n): return {'pullpin':[(0.,5004,n+'.PullPin_Grenade_Start'),(.41,5004,n+'.PullPin_Grenade')],'deploy':[(0.,5004,n+'.Draw')]}
# 1.6 draws the weapon at the player's own 90 degrees, CS:GO at 60 (viewmodel_fov): the same size on the screen when it stands 1.73 times as far away
SET=(('k','v_knife',K,{'draw':[(0.,5004,'Weapon_Knife.Deploy')]},None,(7.5,0,-1)),('f','v_flashbang',N,ev('Flashbang'),'throwcharge',(6.5,0,-1)),('s','v_smokegrenade',N,ev('SmokeGrenade'),'throwcharge',(6.5,0,-1)))
if __name__=='__main__':
    for f in glob.glob(O+'r*')+glob.glob(O+'noarms*')+glob.glob(T+'m16_*'): os.remove(f)
    done=set(); new=[]
    for c,src,seqs,e,pose,b in SET:
        g=GS(SRC+src+'.mdl',mirror=c!='k')   # 1.6 shows everything but the knife mirrored (cl_righthand 1)
        for n,im in g.tex:
            t=TX[n.lower()]
            if t in done: continue
            done.add(t); a=np.dstack([im,np.full(im.shape[:2],255,'u1')]); v=VTF(a.shape[1],a.shape[0],version=(7,5),fmt=ImageFormats.BGR888); v.get().copy_from(np.ascontiguousarray(a).tobytes()); v.compute_mipmaps()
            with open(T+t+'_'+V+'.vtf','wb') as h: v.save(h)
            open(T+t+'_'+V+'.vmt','w').write('"VertexLitGeneric"\n{\n	"$basetexture" "models/player/kaytos/%s_%s"\n	"$halflambert" "1"\n}\n'%(t,V))
        names={k:t+'_'+V for k,t in TX.items()}
        for i,d in enumerate(D):
            for j,s in enumerate(S):
                for k,h in enumerate(H):
                    n=f'r{c}{i}{j}{k}_{V}'; r=write(g,O+n,'weapons/kaytos/'+n+'.mdl',(b[0]+d,b[1]+s,b[2]+h),names,seqs,e,pose)
        print(src,r)
    # arms that are not there: every corner in one point
    for x in ('.mdl','.dx90.vtx'): open(O+'noarms_'+V+x,'wb').write(open(O+'marine_arms_v2'+x,'rb').read().replace(b'marine_arms_v2.mdl',b'noarms_v3.mdl\0\0\0\0\0'))
    v=bytearray(open(O+'marine_arms_v2.vvd','rb').read()); import struct; a,b=struct.unpack_from('<2i',v,56); q=np.frombuffer(v,'<f4').reshape(-1).copy(); q=q[a//4:b//4].reshape(-1,12); q[:,4:7]=0; v[a:b]=q.tobytes(); open(O+'noarms_'+V+'.vvd','wb').write(v)
    t=z=0
    for p in glob.glob(O+'r*')+glob.glob(O+'noarms*')+glob.glob(T+'m16_*'):
        x=open(p,'rb').read(); c=bz2.compress(x,9); open(p+'.bz2','wb').write(c); t+=len(x); z+=len(c)
    print(round(t/1e6,1),round(z/1e6,1))
