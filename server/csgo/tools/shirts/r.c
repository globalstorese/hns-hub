#include <math.h>
#include <string.h>
// orthographic-ish rasterizer. P: verts in screen space x,y,z ; N normal ; UV
void draw(int W,int H,float*zb,float*img,int nt,const int*T,const float*P,const float*N,const float*U,const unsigned char*tex,int tw,int th,const float*L,int alphatest){
 for(int t=0;t<nt;t++){const int*q=T+3*t;const float*a=P+3*q[0],*b=P+3*q[1],*c=P+3*q[2];
  float ar=(b[0]-a[0])*(c[1]-a[1])-(b[1]-a[1])*(c[0]-a[0]);if(fabsf(ar)<1e-9)continue;
  int x0=fmaxf(0,floorf(fminf(a[0],fminf(b[0],c[0])))),x1=fminf(W-1,ceilf(fmaxf(a[0],fmaxf(b[0],c[0])))),y0=fmaxf(0,floorf(fminf(a[1],fminf(b[1],c[1])))),y1=fminf(H-1,ceilf(fmaxf(a[1],fmaxf(b[1],c[1]))));
  for(int y=y0;y<=y1;y++)for(int x=x0;x<=x1;x++){float px=x+.5f,py=y+.5f;float w0=((b[0]-px)*(c[1]-py)-(b[1]-py)*(c[0]-px))/ar,w1=((c[0]-px)*(a[1]-py)-(c[1]-py)*(a[0]-px))/ar,w2=1-w0-w1;if(w0<-1e-4||w1<-1e-4||w2<-1e-4)continue;
   float z=w0*a[2]+w1*b[2]+w2*c[2];int i=y*W+x;if(z<=zb[i])continue;
   float n[3],u[2];for(int k=0;k<3;k++)n[k]=w0*N[3*q[0]+k]+w1*N[3*q[1]+k]+w2*N[3*q[2]+k];for(int k=0;k<2;k++)u[k]=w0*U[2*q[0]+k]+w1*U[2*q[1]+k]+w2*U[2*q[2]+k];
   float l=sqrtf(n[0]*n[0]+n[1]*n[1]+n[2]*n[2])+1e-9f;
   float fx=(u[0]-floorf(u[0]))*tw-.5f,fy=(u[1]-floorf(u[1]))*th-.5f;int ix=floorf(fx),iy=floorf(fy);fx-=ix;fy-=iy;float col[4]={0};
   for(int k=0;k<4;k++){int X=(ix+(k&1)+tw)%tw,Y=(iy+(k>>1)+th)%th;float w=((k&1)?fx:1-fx)*((k>>1)?fy:1-fy);for(int j=0;j<4;j++)col[j]+=w*tex[4*(Y*tw+X)+j];}
   if(alphatest&&col[3]<128)continue;
   float d=(n[0]*L[0]+n[1]*L[1]+n[2]*L[2])/l;float s=.5f+.65f*(d>0?d:0)+.12f*(d<0?-d:0);
   zb[i]=z;for(int k=0;k<3;k++)img[3*i+k]=col[k]*s;}}
}
