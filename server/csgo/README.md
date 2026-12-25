# KAYTOS HNS for CS:GO

The CS:GO version of the KAYTOS mix server. It works like the CS 1.6 server: the same modes,
the same mix rules, and queue mixes from kaytos.xyz.

| Plugin | What it does |
|---|---|
| `kaytos_mix.smx` | Port of HnsMatchSystem: training, knife round, public, deathmatch and mix (timer or MR), pause, surrender, AFK pause, swap, the last T's grenade menu, checkpoints |
| `kaytos_core.smx` | Port of KaytosCore: link to the site database, admins, bans and whitelist from the site, Live page, queue mixes (only picked players, captains `/ready`, 10 minute timer mix), leave bans, help for a team that is a player short, match history and ranked |

## What you need

- A CS:GO server (any host with FTP, 128 tick if possible)
- Metamod:Source 1.11+ and SourceMod 1.11+
- The HNS maps listed in `addons/sourcemod/configs/kaytos/maps.ini`
- The KAYTOS MySQL database (the same one the CS 1.6 server uses)

## Install

1. Upload `compiled/kaytos_mix.smx` and `compiled/kaytos_core.smx` to `csgo/addons/sourcemod/plugins/`.
2. Upload the `cfg` folder into `csgo/` (it adds `cfg/sourcemod/kaytos/...`).
3. Upload `addons/sourcemod/configs/kaytos/maps.ini` to `csgo/addons/sourcemod/configs/kaytos/`.
4. Open `csgo/addons/sourcemod/configs/databases.cfg` and add the `"kaytos"` entry from
   `databases.kaytos.example.cfg` with the real database login.
5. Restart the server. The plugin makes the `cg_` tables itself and writes
   `[KAYTOS] Connected to the KAYTOS database` in the log.
6. On kaytos.xyz go to **Admin → CS:GO** and type the server address (ip:port). The queue
   sends players to that address.

Settings you can change after the first start: `cfg/sourcemod/kaytos_mix.cfg` (hide time,
round time, rules) and `cfg/sourcemod/kaytos_core.cfg` (`kt_whitelist 1` makes the server invite only).

## Chat commands

Everyone: `/score`, `/spec`, `/back`, `/cp`, `/tp`, `/hnshelp`, `/sur` (in a mix).
Admins (flag f): `/mix`, `/mode`, `/mr`, `/timer`, `/pub`, `/dm`, `/start`, `/kf`, `/stop`, `/skill`, `/boost`,
`/rr`, `/swap`, `/pause`, `/live`, `/specall`, `/ttall`, `/ctall`.
Queue mixes: captains type `/ready` (or `/unready`); `/qmix` shows the status.

## Differences from CS 1.6

- CS:GO has no freeze time setting that works for HNS, so the plugin keeps CTs frozen and
  blinded during the hide time itself and ends rounds itself.
- SteamIDs: CS:GO reports `STEAM_1:`; the plugin turns them into `STEAM_0:` so they match the site.
- The Live page's 3D view, cash matches and teams are CS 1.6 only.
