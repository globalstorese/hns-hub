import struct, math, sys
def angle_matrix(a):
    # GoldSrc AngleMatrix with angles in radians (x=roll, y=pitch, z=yaw) as used by studiomdl
    sr,cr=math.sin(a[0]),math.cos(a[0]); sp,cp=math.sin(a[1]),math.cos(a[1]); sy,cy=math.sin(a[2]),math.cos(a[2])
    return [[cp*cy, sr*sp*cy+cr*-sy, cr*sp*cy+-sr*-sy],
            [cp*sy, sr*sp*sy+cr*cy,  cr*sp*sy+-sr*cy],
            [-sp,   sr*cp,           cr*cp]]
def mul(A,B): return [[sum(A[i][k]*B[k][j] for k in range(3)) for j in range(3)] for i in range(3)]
def apply(R,t,v): return [sum(R[i][k]*v[k] for k in range(3))+t[i] for i in range(3)]
def read(p):
    d=open(p,'rb').read()
    name=d[8:72].split(b'\0')[0]
    numbones,boneindex=struct.unpack_from('<ii',d,0x8c)
    bones=[]
    for i in range(numbones):
        o=boneindex+112*i
        nm=d[o:o+32].split(b'\0')[0].decode(); parent,flags=struct.unpack_from('<ii',d,o+32)
        val=struct.unpack_from('<6f',d,o+64)
        bones.append((nm,parent,val))
    W=[]
    for i,(nm,par,v) in enumerate(bones):
        R=angle_matrix(v[3:6]); t=list(v[0:3])
        if par>=0:
            PR,Pt=W[par]; R=mul(PR,R); t=apply(PR,Pt,t)
        W.append((R,t))
    # mesh vertices of body part 0 model 0
    numbodyparts,bodypartindex=struct.unpack_from('<ii',d,0xcc)
    verts=[]
    for bp in range(numbodyparts):
        o=bodypartindex+76*bp; nmodels,base,modelindex=struct.unpack_from('<iii',d,o+64)
        for m in range(min(nmodels,1)):
            mo=modelindex+112*m
            nverts,vertinfo,vertindex=struct.unpack_from('<3i',d,mo+80)
            for k in range(nverts):
                b=d[vertinfo+k]; v=struct.unpack_from('<3f',d,vertindex+12*k)
                R,t=W[b]; verts.append((b,apply(R,t,v)))
    return bones,W,verts
if __name__=='__main__':
    for p in sys.argv[1:]:
        bones,W,verts=read(p)
        hi=[i for i,b in enumerate(bones) if b[0]=='Bip01 Head'][0]
        hv=[v for b,v in verts if b==hi]
        print(p.split('/')[-1],'bones',len(bones),'head',hi,'parent',bones[hi][1],'head world',[round(x,2) for x in W[hi][1]])
        print('  head verts',len(hv),'min',[round(min(v[i] for v in hv),1) for i in range(3)],'max',[round(max(v[i] for v in hv),1) for i in range(3)])
        R=W[hi][0]; print('  head axes (columns x,y,z):',[[round(R[r][c],2) for r in range(3)] for c in range(3)])
