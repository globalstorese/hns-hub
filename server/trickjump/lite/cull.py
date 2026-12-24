import subprocess,sys
def load(p):
    L=open(p).read().split('\n');i=L.index('triangles');return L[:i+1],[L[k:k+4] for k in range(i+1,L.index('end',i),4)]
if __name__=='__main__':
    src,dst,flip=sys.argv[1],sys.argv[2],int(sys.argv[3])
    h,t=load(src);X=[' '.join(' '.join(v.split()[1:4]) for v in x[1:]) for x in t]
    keep=subprocess.run(['/home/claude/hat/lite/cull'],input='\n'.join(X),capture_output=True,text=True).stdout.split()
    # a side is seen from where cross(b-a,c-a) points; flip = the game draws the other winding
    out=[]
    for x,k in zip(t,keep):
        if k!='1':continue
        if flip:x=[x[0],x[1],x[3],x[2]]
        # normals towards the side that is seen
        out.append(x)
    open(dst,'w').write('\n'.join(h+['\n'.join(x) for x in out]+['end',''])); print(dst,len(t),'->',len(out))
