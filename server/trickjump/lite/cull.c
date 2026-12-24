// keeps the triangle sides that some ray from outside can reach
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
typedef double D;static D T[20000][9];static int n;
static int hit(D*o,D*d){for(int i=0;i<n;i++){D*t=T[i];D e1[3],e2[3],p[3],s[3],q[3];for(int k=0;k<3;k++){e1[k]=t[3+k]-t[k];e2[k]=t[6+k]-t[k];s[k]=o[k]-t[k];}
 p[0]=d[1]*e2[2]-d[2]*e2[1];p[1]=d[2]*e2[0]-d[0]*e2[2];p[2]=d[0]*e2[1]-d[1]*e2[0];D a=e1[0]*p[0]+e1[1]*p[1]+e1[2]*p[2];if(fabs(a)<1e-9)continue;D f=1/a,u=f*(s[0]*p[0]+s[1]*p[1]+s[2]*p[2]);if(u<0||u>1)continue;
 q[0]=s[1]*e1[2]-s[2]*e1[1];q[1]=s[2]*e1[0]-s[0]*e1[2];q[2]=s[0]*e1[1]-s[1]*e1[0];D v=f*(d[0]*q[0]+d[1]*q[1]+d[2]*q[2]);if(v<0||u+v>1)continue;if(f*(e2[0]*q[0]+e2[1]*q[1]+e2[2]*q[2])>1e-6)return 1;}return 0;}
static int body(D*o,D*d,D*c,D*r){D a=0,b=0,q=-1;for(int k=0;k<3;k++){D x=(o[k]-c[k])/r[k],y=d[k]/r[k];a+=y*y;b+=x*y;q+=x*x;}D z=b*b-a*q;return q<0||(z>0&&b<0);}
int main(){D c[9];while(scanf("%lf %lf %lf %lf %lf %lf %lf %lf %lf",c,c+1,c+2,c+3,c+4,c+5,c+6,c+7,c+8)==9){for(int k=0;k<9;k++)T[n][k]=c[k];n++;}
 D hc[3]={.33,-1.2,63.7},hr[3]={3.75,4.2,4.4},bc[3]={0,-1,48},br[3]={5.5,3.2,10};
 for(int i=0;i<n;i++){D*t=T[i],e[3],g[3],N[3];for(int k=0;k<3;k++){e[k]=t[3+k]-t[k];g[k]=t[6+k]-t[k];}N[0]=e[1]*g[2]-e[2]*g[1];N[1]=e[2]*g[0]-e[0]*g[2];N[2]=e[0]*g[1]-e[1]*g[0];D l=sqrt(N[0]*N[0]+N[1]*N[1]+N[2]*N[2]);int esc=0,tot=0;if(l<1e-6){printf("0\n");continue;}for(int k=0;k<3;k++)N[k]/=l;
  D W[7][3]={{.34,.33,.33},{.9,.05,.05},{.05,.9,.05},{.05,.05,.9},{.5,.45,.05},{.05,.5,.45},{.45,.05,.5}};
  for(int w=0;w<7;w++){D o[3];for(int k=0;k<3;k++)o[k]=W[w][0]*t[k]+W[w][1]*t[3+k]+W[w][2]*t[6+k]+N[k]*.004;
   for(int j=0;j<90;j++){D z=1-2*(j+.5)/90,a=j*2.399963,r=sqrt(1-z*z),d[3]={r*cos(a),r*sin(a),z};if(d[0]*N[0]+d[1]*N[1]+d[2]*N[2]<.08)continue;tot++;if(!body(o,d,hc,hr)&&!body(o,d,bc,br)&&!hit(o,d))esc++;}}
  printf("%d\n",esc>=tot*.012?1:0);}
}
