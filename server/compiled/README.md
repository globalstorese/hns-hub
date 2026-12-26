# Compiled plugins

Ready-to-upload builds of the plugins in `server/` (AMX Mod X 1.9 compiler).
Upload to `cstrike/addons/amxmodx/plugins/` on the HNS server and change map.

- `KaytosCore.amxx` - KaytosCore 1.5 (queue mixes as 10 min timer mixes, leave bans, 4v5 help, spectator-only joins, whitelist, bans, stats upload)
- `KaytosLive.amxx` - KaytosLive 1.0 (3D live gameplay for the website: T and CT on one clock; every mix round recorded for replays, last 15 mixes kept). Add `KaytosLive.amxx` to plugins.ini below KaytosCore.amxx.
- `HnsCapture.amxx` - Kaytos Capture 1.4.3 (flag mode on kaytos_capture). Add `HnsCapture.amxx` to plugins.ini below HnsMatchSystem.amxx, and `[Capture]` / `kaytos_capture 2.5 5 0 0` to configs/mixsystem/hns-maps.ini.
- `KaytosStab.amxx` - KAYTOS Stab 1.1.0 (no more ghost stabs, same rules as the CS:GO `kaytos_stab`). Compiled but NOT yet tested on a running 1.6 server. Add `KaytosStab.amxx` to the end of plugins.ini. `kt_stab_fix 0` turns it off, `kt_stabinfo` shows how many stabs were saved. Every stab near an enemy goes to `logs/kt_stabs_YYYYMM.csv` with the reason; `amx_stabs` / `kt_stabreport` sum it up, players mark a wrong miss with `/ghost`. With `kt_stab_fix 0` it only watches.
