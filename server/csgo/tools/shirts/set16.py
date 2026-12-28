import os,glob,bz2,shutil,numpy as np
from gs2s import GS,write
from srctools.vtf import VTF,ImageFormats,VTFFlags
from setbuild import O,T,D,S,H
V='v4'; SRC='/home/claude/hns-client/web/files/skins/mariner/'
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
    from mdl import M; import struct
    d=open(O+'marine_arms_v2.mdl','rb').read(); q=lambda o,k=1:struct.unpack_from('<%di'%k,d,o); nb,bo=q(156,2); ARM=[d[bo+216*i+q(bo+216*i)[0]:].split(b'\0')[0].decode() for i in range(nb)]
    for c,src,seqs,e,pose,b in SET:
        g=GS(SRC+src+'.mdl',mirror=c!='k')   # 1.6 shows everything but the knife mirrored (cl_righthand 1)
        print('sleeve corners moved',g.longer('view_skin.bmp'))
        if c!='k': g.hide(ARM)
        NV='v4' if c=='k' else 'v5'                  # v5: with the hidden bones, so that CS:GO's arms can stay on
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
                    n=f'r{c}{i}{j}{k}_{NV}'; r=write(g,O+n,'weapons/kaytos/'+n+'.mdl',(b[0]+d,b[1]+s,b[2]+h),names,seqs,e,pose)
        print(src,r)
    # arms that are not there: the same arms with a picture that lets everything through
    x=open(O+'marine_arms_v2.mdl','rb').read()
    for q in (b'marine_glove_v2',b'marine_sleeve_v2'): assert x.count(q)==1; x=x.replace(q,b'm16_none_v4'.ljust(len(q),b'\0'))
    open(O+'noarms_'+V+'.mdl','wb').write(x.replace(b'marine_arms_v2.mdl',b'noarms_v4.mdl\0\0\0\0\0'))
    for e in ('.vvd','.dx90.vtx'): shutil.copy(O+'marine_arms_v2'+e,O+'noarms_'+V+e)
    open(T+'m16_none_v4.vmt','w').write('"VertexLitGeneric"\n{\n	"$basetexture" "models/player/kaytos/m16_skin_v4"\n	"$translucent" "1"\n	"$alpha" "0"\n	"$no_draw" "1"\n}\n')
    t=z=0
    for p in glob.glob(O+'r*')+glob.glob(O+'noarms*')+glob.glob(T+'m16_*'):
        x=open(p,'rb').read(); c=bz2.compress(x,9); open(p+'.bz2','wb').write(c); t+=len(x); z+=len(c)
    print(round(t/1e6,1),round(z/1e6,1))
