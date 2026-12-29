#include <math.h>
#include <float.h>
#include <string.h>
// one textured and lit triangle fan at a time, z buffer, perspective right
void poly(const float*v,int n,const unsigned char*tex,int tw,int th,int hole,const unsigned char*lm,int lw,int lh,float*zb,unsigned char*out,int W,int H,float bright){
  // v: x y 1/z s/z t/z ls/z lt/z  per point (already clipped)
  for(int i=1;i<n-1;i++){const float*a=v,*b=v+7*i,*c=v+7*(i+1);
    float ar=(b[0]-a[0])*(c[1]-a[1])-(c[0]-a[0])*(b[1]-a[1]); if(fabsf(ar)<1e-9f)continue;
    int x0=fmaxf(0,floorf(fminf(a[0],fminf(b[0],c[0])))),x1=fminf(W-1,ceilf(fmaxf(a[0],fmaxf(b[0],c[0])))),y0=fmaxf(0,floorf(fminf(a[1],fminf(b[1],c[1])))),y1=fminf(H-1,ceilf(fmaxf(a[1],fmaxf(b[1],c[1]))));
    for(int y=y0;y<=y1;y++)for(int x=x0;x<=x1;x++){float px=x+.5f,py=y+.5f;
      float w1=((px-a[0])*(c[1]-a[1])-(c[0]-a[0])*(py-a[1]))/ar,w2=((b[0]-a[0])*(py-a[1])-(px-a[0])*(b[1]-a[1]))/ar,w0=1-w1-w2; if(w0<0||w1<0||w2<0)continue;
      float q[7];for(int k=2;k<7;k++)q[k]=a[k]*w0+b[k]*w1+c[k]*w2; int p=y*W+x; if(q[2]<=zb[p])continue;
      float s=q[3]/q[2],t=q[4]/q[2]; int u=((int)floorf(s)%tw+tw)%tw,vv=((int)floorf(t)%th+th)%th; const unsigned char*T=tex+4*(vv*tw+u); if(hole&&T[3]<128)continue;
      float L[3]={150,150,150}; if(lm){float ls=q[5]/q[2],lt=q[6]/q[2]; ls=fmaxf(0,fminf(lw-1.001f,ls));lt=fmaxf(0,fminf(lh-1.001f,lt));int i0=ls,j0=lt;float fx=ls-i0,fy=lt-j0;
        for(int k=0;k<3;k++){int i1=i0+1<lw?i0+1:i0,j1=j0+1<lh?j0+1:j0;L[k]=(lm[3*(j0*lw+i0)+k]*(1-fx)+lm[3*(j0*lw+i1)+k]*fx)*(1-fy)+(lm[3*(j1*lw+i0)+k]*(1-fx)+lm[3*(j1*lw+i1)+k]*fx)*fy;}}
      zb[p]=q[2]; for(int k=0;k<3;k++){float z=T[k]*L[k]/255*bright; out[3*p+k]=z>255?255:z;}}}
}
