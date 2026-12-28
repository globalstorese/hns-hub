# KAYTOS HNS for CS:GO

The CS:GO version of the KAYTOS mix server. It works like the CS 1.6 server: the same modes,
the same mix rules, and queue mixes from kaytos.xyz.

| Plugin | What it does |
|---|---|
| `kaytos_mix.smx` | Port of HnsMatchSystem: training, knife round, public, deathmatch and mix (timer or MR), pause, surrender, AFK pause, swap, the last T's grenade menu, checkpoints |
| `kaytos_core.smx` | Port of KaytosCore: link to the site database, admins, bans and whitelist from the site, Live page and kill feed, queue mixes (only picked players, captains `/ready`, 10 minute timer mix), cash and scramble money matches (everyone `/ready`, long jump round, 15 minutes), long jump stats, leave bans, help for a team that is a player short, match history and ranked, kick/slay/ban/map from the admin page |
| `kaytos_screen.smx` | Stadium screens on the arena editions: dead players and spectators aim at a screen and press E (or `!screen`) to pick a team and player, and see that player's POV; alive players are never sent the screens. During a match only spectators see the screens, the knife arena and the cube; players on a team never do, dead or alive (automatic; `kt_sky_test 1` simulates a match) |
| `kaytos_stab.smx` | No more ghost stabs: when the game says a stab hit nobody, looks again with only enemies counting. Hits if the crosshair is on the body within `kt_stab_reach` (48) units, or the game's own stab box would have reached him without the wall or team mate in between; never through walls. `kt_stab_fix 0` turns it off, `kt_stabinfo` shows how many were saved. Records every stab near an enemy with result, cause and positions in `logs/kt_stabs_YYYYMM.csv` (`kt_stab_log`); `sm_stabs` / `kt_stabreport` sum it up, players mark a wrong miss with `!ghost` |
| `kaytos_gstrafe.smx` | CS 1.6 ground strafe and SGS, on by default. `sm_gs` (admins) or `kt_gstrafe 0` turns it off for everyone until the next restart; built from the 1.6 duck code and tuned against it (see `tests/gstrafe`) |
| `kaytos_moves.smx` | Records how real players move (position, view, keys, every command) for the learning bot, in `addons/sourcemod/data/kt_moves/*.ktm`, about 1.7 MB per player per hour. Always on (`kt_rec`), pauses at `kt_rec_maxmb` (1500) and never deletes anything; `sm_moves` shows how much there is. Reader and format: `tools/ktmoves.js` |
| `kaytos_bot.smx` | A bot, always at its best, that plays Hide'n'Seek alone against a player and keeps learning: from its own tries, and from every jump, surf and trick real players do on the map. `!bot`, `!bot off`, `!bot stats`. Alone on the server it practises (`kt_bot_practice`) and plays itself (`kt_bot_selfplay`). It bunny hops with real strafes (each hop is flown in its head first, so it does not run into boxes), gstrafes in rows when `kaytos_gstrafe` or `gstrafe.smx` (zwolof, diablix, Kevin; the one on the server) is on; the second leaves bots out, so they follow its rules and cvars themselves, climbs ladders, swims out of water, and remembers where it bumped into things. It plans several hops ahead, copies whole runs of real players (`<map>.routes`; `kt_botstudy <file>` learns from an old recording in `data/kt_moves`), agrees with the other seekers on one hider (one hunts, the others close his exits, `<map>.habits` keeps where each player likes to run), dodges and fakes at full speed as a hider, never stops to look around, practises the jumps it misses most, and plays players' hard jumps and surfs again command by command (`<map>.takes`; `kt_bottakes surf` lists them). `!hunt` sets three bots after you, `!hunt off` stops. Rounds against people go to `logs/kt_hunts_YYYYMM.csv`, what works against them to `data/kt_bots/lessons.txt`. It looks ahead all the time and goes round what is in the way (`kt_bot_avoid`). On slopes the key goes across the flight, never straight into the slope (that takes all speed out); a copied surf that ends beside its landing is tried a little higher, lower or turned until it fits; with no speed left on a slope it lets go at once. The speed-up when empty stops while somebody has the Watch page open. Seekers split up over the hiders in groups (all after one was much slower: 41 s against 26 s to catch five, 15 games); which of eight team plans they use comes from their own five against five games (`<map>.plans`, `logs/kt_five.log`). `!5v5` fills both teams up with bots, `!5v5 off` ends it; `kt_five` tells `kaytos_mix` not to swap sides then. `!teach`, a run, `!teach` again: three bots practise that run jump by jump and then in one go (up to 8 lessons wait in line, `!teach stop`, times in `logs/kt_lessons.log`). With people on they only use moves that already work; new ones are practised when nobody is here, at 4 times the speed (`kt_bot_fast`, back to normal as soon as somebody connects). Then they also learn tactics, three against one (`kt_bot_tune`, `logs/kt_tune.log`, `<map>.tuned`): small changes every life, used against people only when they beat the old numbers by a clear margin. `<map>.brain` (made by `tools/brain/sim.c`, a simulation of chases on the map's graph) gives travel times between zones; the tactics it learned in 1.27 million simulated chases did not hold up on the real server (128 rounds: hiders lasted 9 s instead of 13 s, seekers no better), so they are not used. Never there during a match. Needs `data/kt_bots/<map>.ktb`, made by `tools/botmap/botmap.py` from the map's VMF; what it learns is in `<map>.learn` and `<map>.moves` |
| `kaytos_hud.smx` | Speed, pre, keys and jump stats on screen, in each player's own design. Made on kaytos.xyz (page HUD, saved in `cg_hud`) and shown in the game within three seconds; `!hud` has on/off, ready-made looks and colours. Off until a player turns it on 29 parts, own designs as CT and when watching, up to five saved looks (`!hud <name>`), colours that react, and switches that hide the radar, health, weapon list, crosshair or knife |
| `kaytos_live.smx` | Port of KaytosLive: the 3D live view and round replays on the site (last 15 mixes) |

## What you need

- A CS:GO server (any host with FTP, 128 tick if possible)
- Metamod:Source 1.11+ and SourceMod 1.11+ (the plugins are built with the SourceMod 1.11 compiler)
- The HNS maps listed in `addons/sourcemod/configs/kaytos/maps.ini`
- The KAYTOS MySQL database (the same one the CS 1.6 server uses)

## Install

1. Upload `compiled/kaytos_mix.smx`, `compiled/kaytos_core.smx` and `compiled/kaytos_live.smx` (and `compiled/kaytos_screen.smx` for the arena screens, `compiled/kaytos_stab.smx` for the stab fix, `compiled/kaytos_gstrafe.smx` for 1.6 gstrafe, `compiled/kaytos_moves.smx` for the movement recorder, `compiled/kaytos_bot.smx` for the bot) to `csgo/addons/sourcemod/plugins/`.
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
Queue mixes: captains type `/ready` (or `/unready`); `/qmix` shows the status. Prize matches: every player types `/ready`.
Long jumps: `/lj` (messages on/off), `/mylj`, `/ljtop`.

## Differences from CS 1.6

- CS:GO has no freeze time setting that works for HNS, so the plugin keeps CTs frozen and
  blinded during the hide time itself and ends rounds itself.
- SteamIDs: CS:GO reports `STEAM_1:`; the plugin turns them into `STEAM_0:` so they match the site.
- Players join CS:GO through the old version: in Steam, right-click Counter-Strike 2 -> Properties -> Betas -> **csgo_legacy**.
- Prize matches tint the teams blue (CT) and red (T) instead of using special player models.
- Teams are shared by both games; cash matches, long jumps, bans and ranked are per game. Prize match bans count for both.

## The planner (kaytos_planner)

`compiled/kaytos_planner.ext.so` goes to `addons/sourcemod/extensions/` together with a file `kaytos_planner.autoload`; `tools/botmap/<map>.kpn` goes to `data/kt_bots/`.
Every bot plays 32 short plans forward (0.8 s, 16 times a second) in a copy of the game's movement and takes the best. Source and tests: `tools/train` (`bext.sh` builds it, the map is built in through `world_data.h`, so another map needs a new build).
Keep `kt_bot_fast` at 1 with it: five times the speed took the server down to 2 frames a second.
`kt_bot_plan` 1 hiders, 2 seekers, 3 both, 0 the old way. `kt_planinfo` shows cost, speed and bumps.
Measured 27 Dec 2026, bots five against five, seconds to catch all five: old/old 32, planning seekers 17, planning hiders 78 (against old seekers), both 31.
Copying the planner with a small net was tried first and did not work (the net cannot guess the search).

### Planner 1.1 (27 Dec 2026)
Seekers have roles (`roles()` in `tools/train/env.h`): one hunts, the others get to a place that shuts the ways out before the hider and wait there. Hiders have their own taste in ways (changes every 12-20 s) and keep away from where team mates run. New: surfing (style 4), ladders up and sideways (380 a second), ways across a drop count while he is in the air.
Players: what each one does as a hider (from which part of the map to which, how often he turns back) is kept by account number in `data/kt_bots/<map>.who`, on the server only. `kt_planinfo` lists the ones who are on.
Learning: `tools/train/tune.c` (built by `btune.sh`) plays games of five against five in the copy with other numbers and keeps the better ones: `best_ct.par`, `best_t.par`. The `ct_` lines of the first and the `t_` lines of the second go to `data/kt_bots/<map>.kpn.par`, then `kt_planinfo 1` loads them. Try them against the old ones on the server first.
A new `.so` only after `sm plugins unload kaytos_bot` and `sm exts unload <number>`.

### Planner 1.2: tricks (27 Dec 2026)
The trick jump server's brick world replays (CS 1.6) are the map of the way, not the keys: `gettj.c` fetches them, `mktr.py` turns them into `tricks.bin`, `prac.c` practises them with the CS:GO movement; a run that works becomes the new way to follow (`tricks.csgo`). On the server: `data/kt_bots/<map>.kpn.tricks`. A trick that works at least 60 % of the time counts as a way of the map (`tricks_ready`), so hiders flee over it and seekers cut the way short with it.
What the real server does and the copy has to: speed is cut to 250 on the second tick on the floor; who ducked in the air stays ducked until he lands; after a jump off a ladder no key, or he has it again. `kt_plandiag` compares each predicted tick with the real one (0.15 units off).

### Planner 1.3: team play (27 Dec 2026)
Seekers agree on one hider (`kt_bot_group` 5 = all on one, 3 = three and two, 2 = pairs; `kt_bot_hunters` how many of a group chase, the others cut him off). A player in the team counts: the bots go for the hider he is after. Human seekers are watched too: where they stand for every part of the map the hider is in, more when it ends in a catch (number 1 in `<map>.who`). `kt_planwho` lists who goes for whom.

The thinking runs in a second thread of the extension (1.2.0): `plan()` was nearly all of its cost (1.7 ms of a 7.8 ms tick on average, up to 12 ms at once, which players saw as var spikes). The game never waits for it, a bot goes on with its old plan for a tick. Now 0.02 ms a tick. `sm prof start vprof`, `sm prof stop`, `sm prof dump vprof` in the console shows what costs time.

A map change sets the game clock back to zero, and kaytos_freshmap reloads the map every hour: the bot plugin reloads itself on every new map after its first, or old "not before" times keep the bots from stabbing for up to an hour.

No plugin may write to the disk while people play: on this host one write took 1.4 s and the whole server stood still (seen with `sm prof`, vprof). `kaytos_io.inc` (`IoLine`, `KIo_Bytes`) hands it to a thread of the planner extension (1.3.0); moves, stab list and hunt list use it. The bots' own files (`Save()`) are only written while nobody plays, at the end of a map and of the plugin.

`kaytos_view.sp`: `!viewmodel`. A server can not change a client's viewmodel cvars (tested: ClientCommand is refused), so this version needs the arrow keys bound once.

Boxing (`ct_area*`, `squeeze()` in tools/train/env.h): two chase, each of the others takes the place where he shuts off most of what the hider can still reach. Simulation, one hider against five: caught in 8.5 s +-0.3 instead of 10.1 +-0.5, room left 19% instead of 32%; five against five no worse (41.3 +-1.9 against 42.3 +-1.8). `tools/train/bx.c` measures it.

A bot that ends up inside a player of the other team (one lands on the other, a gstrafe lifts it into him, a respawn) is not solid until they are apart (`NoStick`), so nobody gets stuck in it.

Tested in the copy (`cmp.c`): against a very good hider alone, three chasing and two cutting off 12.7 s, five chasing 15.0 s. All five hiders: pairs 47 s, three and two 49 s, all on one 78 s. Trap (`ct_trapwait`), jumping down (`ct_high`) and hiding (`ct_hide`) are built but bring nothing yet or cost time: off.

## Checker (kaytos_check)
Counts how exactly everybody hops, gstrafes and stabs, for kaytos.xyz/#/checker. Changes nothing in the game. Table `cg_check` (steamid, day, k, n), bots as `BOT`. Numbers `k`: bhop 0 tries, 1-8 left the floor after 1, 2, 3, 4, 5-6, 7-8, 9-11, 12-14 ticks, 9 missed, 10 perfect with one press, 11/12 presses and landings with presses, 13-20 ticks between presses (2, 3, 4, 5, 6, 7-8, 9-12, 13+), 21 how many of those, 22-30 press against the exact tick (-4 to +4); gstrafe the same + 40, 71-78 how long duck was held; stabs 80 near an enemy, 81 hits, 82 too early, 83-90 ticks from "in reach" to the stab (0, 1, 2, 3-4, 5-8, 9-16, 17-32, 33+), 91 how many of those, 92 view turned more than 25 degrees onto him, 93 and back again, 94 aim beside him x 10, 95 stabs at 40-48 units, 96 aim within 3 degrees; 100-102 seconds, ping, loss; 200/201 longest perfect run, 202 worst ping.
The judging is in `api/src/check.js`. The limits are thought out, not measured yet: look at them again when real players have been counted. `kt_checkinfo` shows what is not saved yet.

## PC scan (kaytos_pcscan)
`!scan <name>` (admins) asks a player to scan his PC with KAYTOS Scan (kaytos.xyz/scan), tells the admins when he starts and what the result is, and when he leaves without doing it. `!scan` alone shows everybody where to get it and his last result. Nobody is kicked or banned. An asked player also sees it on the site. When somebody joins whose last scan found a cheat, the admins are told. Tables `kt_scan_ask`, `kt_scan`. Server console: `kt_scan_rule "<line>"` adds a line to the private list of what the scan looks for (kept in the database only), `kt_scan_rules_count`, `kt_scan_rules_clear`. An asked player has `kt_scan_minutes` (5) to start, the admins are told when he does not. The last 4 minutes of everybody are kept in memory (20 positions a second) and saved when somebody is asked (`kt_scan_proof`, `kt_scan_frames`, kept 14 days, only admins can watch them). Every player gets a code in his game console (`kt_scan_here`), which the scan looks for in the game's memory, and his address is kept as a hash to compare it with the PC that is scanned.

## !1v5
After a start of the server the mode is training (nobody can be hurt); `!1v5` switches to deathmatch by itself (`kt_dm`). `!1v5`: you alone as T against five CT bots at their best (`!1v5 off` ends it, `!hunt` is the same with three). You stay T whatever happens. Every try starts from the spawns, the bots stand still for 5 seconds, and when you are caught the chat says how long you lasted and your longest time. Never during a match. Who is alone on the server is told about it. `kt_hunt_test 1` in the server console lets a bot play the hunted one on an empty server and prints the times.

## Shirts
`kaytos_shirts.sp`: everybody wears the KAYTOS shirt, CT blue and T red, logo on the back (`kt_shirts 0` switches it off, `kt_shirts_info` shows who wears what). The models are the game's hoodie body with our picture on it, hitboxes equal to the normal T model; made by `tools/shirts/build.py` (paint.py draws the shirt, mdl.py and rend.py read a model and draw a preview). Files are in `fastdl/public/csgo/`, the same ones go into the server's `csgo` folder. A changed file needs a new version in its name (`_v2`), players keep a file they already have. The plugin needs a map change to switch on: players get the files while joining.
