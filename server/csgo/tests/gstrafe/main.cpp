#include "precompiled.h"
extern playermove_t *pmove; void PM_Move(playermove_t*,int); void PM_Init(playermove_t*);
static playermove_t P; static movevars_t MV;
// endless flat floor at z=0
static pmtrace_t Tr(float*s,float*e,int f,int ig){ pmtrace_t t; memset(&t,0,sizeof t); float mn=P.player_mins[P.usehull][2]; t.fraction=1; t.ent=-1; t.inopen=1; for(int i=0;i<3;i++) t.endpos[i]=e[i]; float a=s[2]+mn,b=e[2]+mn;
 if(a<-0.001f){ t.startsolid=t.allsolid=1; t.fraction=0; t.ent=0; for(int i=0;i<3;i++) t.endpos[i]=s[i]; return t; }
 if(b<0){ float fr=(a-0.03125f)/(a-b); if(fr<0)fr=0; t.fraction=fr; for(int i=0;i<3;i++) t.endpos[i]=s[i]+fr*(e[i]-s[i]); t.plane.normal[2]=1; t.ent=0; } return t; }
static int Test(float*p,pmtrace_t*){ return p[2]+P.player_mins[P.usehull][2]<-0.001f?0:-1; }
static int Cont(float*p,int*t){ if(t)*t=CONTENTS_EMPTY; return CONTENTS_EMPTY; }
static void DP(char*,...){} static void Snd(int,const char*,float,float,int,int){} static const char*Tx(int,float*,float*){return 0;} static int32 RL(int32 a,int32 b){return a;} static float RF(float a,float b){return a;} static byte*LF(char*,int,int*){return 0;} static const char*IV(const char*,const char*){return "";} static double ft(){return 0;} static void St(int,pmtrace_t*){}
static void Ev(int,int,unsigned short,float,float*,float*,float,float,int,int,int,int){}
// stdin lines: name fps airaccel speed secs strafe(0/1) hold_ms period_ms phase_ms mode
int main(){ P.movevars=&MV; MV.gravity=800;MV.stopspeed=75;MV.maxspeed=320;MV.accelerate=5;MV.friction=4;MV.edgefriction=2;MV.stepsize=18;MV.maxvelocity=2000;MV.entgravity=1;MV.bounce=1;MV.waterfriction=1;MV.wateraccelerate=10;MV.zmax=4096;
 float mn[4]={-36,-18,0,-32},mx[4]={36,18,0,32}; for(int h=0;h<4;h++){ P.player_mins[h][2]=mn[h];P.player_maxs[h][2]=mx[h]; for(int k=0;k<2;k++){P.player_mins[h][k]=-16;P.player_maxs[h][k]=16;} }
 P.PM_PlayerTrace=Tr;P.PM_TestPlayerPosition=Test;P.PM_PointContents=Cont;P.Con_DPrintf=DP;P.Con_Printf=DP;P.PM_PlaySound=Snd;P.PM_TraceTexture=Tx;P.RandomLong=RL;P.RandomFloat=RF;P.COM_LoadFile=LF;P.PM_Info_ValueForKey=IV;P.Sys_FloatTime=ft;P.PM_StuckTouch=St;P.PM_PlaybackEventFull=Ev; PM_Init(&P);
 char name[64]; int fps,sgs; float aa,sp,secs; int strafe; float hold,per,ph; int trace;
 while(scanf("%63s %d %f %f %f %d %f %f %f %d %d",name,&fps,&aa,&sp,&secs,&strafe,&hold,&per,&ph,&sgs,&trace)==11){ MV.airaccelerate=aa; int ms=1000/fps; 
  P.origin[0]=P.origin[1]=0;P.origin[2]=36.03125f;P.velocity[0]=sp;P.velocity[1]=P.velocity[2]=0; for(int i=0;i<3;i++)P.basevelocity[i]=0; P.flags=FL_ONGROUND;P.usehull=0;P.bInDuck=0;P.flDuckTime=0;P.oldbuttons=0;P.movetype=MOVETYPE_WALK;P.friction=1;P.gravity=1;P.maxspeed=P.clientmaxspeed=250;P.view_ofs[2]=17;P.fuser2=0;P.multiplayer=1;P.onground=0;P.flTimeStepSound=0;P.waterlevel=0;
  float peak=0,smax=0; int hops=0,gt=0; bool air=false; float dist=0;
  for(int n=0;n*ms<secs*1000;n++){ float t=n*ms; memset(&P.cmd,0,sizeof P.cmd); P.cmd.msec=ms; P.multiplayer=1; bool d=false;
   static int lg; if(n==0) lg=0; bool g0=P.onground!=-1; lg=g0?lg+1:0;
   if(sgs==1) d = n<2? n<1 : !g0? P.velocity[2]<-60 : lg==2;
   else if(sgs==2) d = g0&&lg==1;                       // perfect taps
   else if(sgs==3) d = ph>=0&&t<per;                            // one long press, then nothing
   else for(float e=ph;e<=t+ms;e+=per) if(e>=t&&e<t+ms) d=true;   // scroll: an event anywhere in this frame
   if(d)P.cmd.buttons|=IN_DUCK; float yaw=0;
   if(strafe){ float x=fmodf(t/1000.f+0.175f+ph*0.0175f,0.7f); bool L=x<0.35f; yaw=L? -25+x/0.35f*50 : 25-(x-0.35f)/0.35f*50; P.cmd.sidemove=L?-250:250; }
   P.angles[0]=0;P.angles[1]=yaw;P.angles[2]=0;P.cmd.viewangles[0]=0;P.cmd.viewangles[1]=yaw;P.cmd.viewangles[2]=0; P.oldbuttons=P.oldbuttons; P.time=t; P.numphysent=1; float ox=P.origin[0],oy=P.origin[1]; PM_Move(&P,1); P.oldbuttons=P.cmd.buttons;
   dist+=hypotf(P.origin[0]-ox,P.origin[1]-oy); float feet=P.origin[2]+P.player_mins[P.usehull][2]; bool g=P.onground!=-1; if(g)gt++; if(!g&&!air)hops++; air=!g; if(feet>peak)peak=feet; float s=hypotf(P.velocity[0],P.velocity[1]); if(s>smax)smax=s;
   if(trace) printf("  %4.0f d%d g%d feet %.2f sp %.1f vz %.0f\n",t,d,g,feet,s,P.velocity[2]); }
  printf("%s end %.1f hops %d air%% %.0f peak %.1f dist %.0f\n",name,hypotf(P.velocity[0],P.velocity[1]),hops,100-100.0*gt/(secs*1000/ms),peak,dist); } }
