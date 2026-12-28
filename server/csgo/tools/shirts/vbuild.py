import os,bz2,shutil
from vm import move
O='/home/claude/hns-client/fastdl/public/csgo/models/weapons/kaytos/'; shutil.rmtree(O,ignore_errors=True); os.makedirs(O)
D=(-2.5,0,4,9); S=(-2.5,0,4,8); H=(-2.5,0)       # further out, to the left, up
z=t=0
for i,d in enumerate(D):
    for j,s in enumerate(S):
        for k,h in enumerate(H):
            if (i,j,k)==(1,1,1): continue
            n=f'k{i}{j}{k}_v1'; move('../shirt/g/models/weapons/v_knife_default_ct',O+n,'weapons/kaytos/'+n+'.mdl',(d,s,h))
for f in os.listdir(O):
    x=open(O+f,'rb').read(); c=bz2.compress(x,9); open(O+f+'.bz2','wb').write(c); t+=len(x); z+=len(c)
print(len(os.listdir(O)),t/1e6,z/1e6)
