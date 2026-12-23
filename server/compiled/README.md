# Compiled plugins

Ready-to-upload builds of the plugins in `server/` (AMX Mod X 1.9 compiler).
Upload to `cstrike/addons/amxmodx/plugins/` on the HNS server and change map.

- `KaytosCore.amxx` - KaytosCore 1.5 (queue mixes as 10 min timer mixes, leave bans, 4v5 help, spectator-only joins, whitelist, bans, stats upload)
- `KaytosLive.amxx` - KaytosLive 1.0 (3D live gameplay for the website: T and CT on one clock; every mix round recorded for replays, last 15 mixes kept). Add `KaytosLive.amxx` to plugins.ini below KaytosCore.amxx.
- `HnsCapture.amxx` - Kaytos Capture 1.4.2 (flag mode on kaytos_capture2). Add `HnsCapture.amxx` to plugins.ini below HnsMatchSystem.amxx, and `[Capture]` / `kaytos_capture2 2.5 5 0 0` to configs/mixsystem/hns-maps.ini.
