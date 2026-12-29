// how much sky and sun reaches a point between axis aligned boxes
#include <math.h>
#include <stdlib.h>
static int hit(const float*o,const float*d,const float*B,int n,float mx){
  for(int i=0;i<n;i++){const float*b=B+6*i;float t0=0,t1=mx;int ok=1;
    for(int k=0;k<3&&ok;k++){ if(fabsf(d[k])<1e-6f){if(o[k]<=b[k]||o[k]>=b[k+3])ok=0;continue;}
      float a=(b[k]-o[k])/d[k],c=(b[k+3]-o[k])/d[k]; if(a>c){float x=a;a=c;c=x;} if(a>t0)t0=a; if(c<t1)t1=c; if(t0>=t1)ok=0; }
    if(ok)return 1;}
  return 0;}
void light(const float*P,const float*N,int np,const float*B,int nb,const float*sun,float*ao,float*su){
  #pragma omp parallel for schedule(dynamic,64)
  for(int i=0;i<np;i++){const float*n=N+3*i;float o[3];for(int k=0;k<3;k++)o[k]=P[3*i+k]+n[k]*.6f;
    unsigned s=i*7919+13; float a=0; int R=64;
    float t[3]={0,0,0}; t[fabsf(n[0])>.5f?1:0]=1; float b[3]={n[1]*t[2]-n[2]*t[1],n[2]*t[0]-n[0]*t[2],n[0]*t[1]-n[1]*t[0]};
    for(int r=0;r<R;r++){float u=(r+.5f)/R,v=6.2831853f*fmodf(r*.618034f+(i%16)/16.f,1),q=sqrtf(u),z=sqrtf(1-u),d[3];
      for(int k=0;k<3;k++)d[k]=n[k]*z+t[k]*q*cosf(v)+b[k]*q*sinf(v);
      if(!hit(o,d,B,nb,900))a+=d[2]>-.1f?1:.45f; else a+=.22f;}
    ao[i]=a/R; float c=n[0]*sun[0]+n[1]*sun[1]+n[2]*sun[2]; su[i]=c>0&&!hit(o,sun,B,nb,6000)?c:0; (void)s;}
}
