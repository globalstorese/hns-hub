// kaytos_planner: SourceMod extension with the planning bots (movement copy, planner, targets). No files are written, nothing is sent.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <IShareSys.h>
#include <IExtensionSys.h>
using namespace SourceMod; using namespace SourcePawn;
extern "C" { int kp_load(const char *p); void kp_state(int c, int team, const float *p, const float *v, float yaw, int flags, const float *ln, float t); int kp_run(int c, int every, int n, float *out); void kp_gone(int c); int kp_info(int c, float *out); void kp_who(int c, int id); int kp_who_save(const char *p); int kp_who_load(const char *p); int kp_who_info(int c, float *o); int kp_diag(int i, char *o, int n); void kp_set(int i, float v); void kp_stop(void); }
static cell_t N_Load(IPluginContext *x, const cell_t *a) { char *s; x->LocalToString(a[1], &s); return kp_load(s); }
static cell_t N_State(IPluginContext *x, const cell_t *a) { cell_t *p, *v, *l; x->LocalToPhysAddr(a[3], &p); x->LocalToPhysAddr(a[4], &v); x->LocalToPhysAddr(a[7], &l); kp_state(a[1], a[2], (float *)p, (float *)v, sp_ctof(a[5]), a[6], (float *)l, sp_ctof(a[8])); return 1; }
static cell_t N_Run(IPluginContext *x, const cell_t *a) { cell_t *o; x->LocalToPhysAddr(a[4], &o); return kp_run(a[1], a[2], a[3], (float *)o); }
static cell_t N_Gone(IPluginContext *, const cell_t *a) { kp_gone(a[1]); return 1; }
static cell_t N_Info(IPluginContext *x, const cell_t *a) { cell_t *o; x->LocalToPhysAddr(a[2], &o); return kp_info(a[1], (float *)o); }
static cell_t N_Who(IPluginContext *, const cell_t *a) { kp_who(a[1], a[2]); return 1; }
static cell_t N_WhoSave(IPluginContext *x, const cell_t *a) { char *s; x->LocalToString(a[1], &s); return kp_who_save(s); }
static cell_t N_WhoLoad(IPluginContext *x, const cell_t *a) { char *s; x->LocalToString(a[1], &s); return kp_who_load(s); }
static cell_t N_WhoInfo(IPluginContext *x, const cell_t *a) { cell_t *o; x->LocalToPhysAddr(a[2], &o); return kp_who_info(a[1], (float *)o); }
static cell_t N_Diag(IPluginContext *x, const cell_t *a) { char *s; x->LocalToString(a[2], &s); return kp_diag(a[1], s, a[3]); }
static cell_t N_Set(IPluginContext *, const cell_t *a) { kp_set(a[1], sp_ctof(a[2])); return 1; }
static const sp_nativeinfo_t Nat[] = { { "KPlan_Set", N_Set }, { "KPlan_Diag", N_Diag }, { "KPlan_Who", N_Who }, { "KPlan_WhoSave", N_WhoSave }, { "KPlan_WhoLoad", N_WhoLoad }, { "KPlan_WhoInfo", N_WhoInfo }, { "KPlan_Load", N_Load }, { "KPlan_State", N_State }, { "KPlan_Run", N_Run }, { "KPlan_Gone", N_Gone }, { "KPlan_Info", N_Info }, { NULL, NULL } };
class Ext : public IExtensionInterface { public:
	bool OnExtensionLoad(IExtension *me, IShareSys *sys, char *, size_t, bool) { sys->AddNatives(me, Nat); sys->RegisterLibrary(me, "kaytos_planner"); return true; }
	void OnExtensionUnload() { kp_stop(); } void OnExtensionsAllLoaded() {} void OnExtensionPauseChange(bool) {} bool IsMetamodExtension() { return false; }
	const char *GetExtensionName() { return "KAYTOS planner"; } const char *GetExtensionURL() { return "https://kaytos.xyz"; } const char *GetExtensionTag() { return "KPLAN"; } const char *GetExtensionAuthor() { return "KAYTOS"; } const char *GetExtensionVerString() { return "1.2.0"; } const char *GetExtensionDescription() { return "Bots that plan ahead"; } const char *GetExtensionDateString() { return __DATE__; } };
static Ext E; extern "C" __attribute__((visibility("default"))) IExtensionInterface *GetSMExtAPI() { return &E; }
