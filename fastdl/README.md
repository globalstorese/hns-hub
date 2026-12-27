# FastDL

Files the CS 1.6 servers send to players, served by Cloudflare
(`https://kaytos-fastdl.kevinerza1999.workers.dev/`). `public/` mirrors the
server's `cstrike` folder: put a new map's `.bsp` in `public/maps/`, and its
skybox (`gfx/env`), models, sounds, sprites and overview in the same folders as
on the server. Pushing to `main` deploys it (Deploy FastDL workflow).

On the servers: `sv_downloadurl "https://kaytos-fastdl.kevinerza1999.workers.dev/"`
(Trick Jump: `addons/amxmodx/configs/trickjump.cfg`; HNS: `server.cfg`).

## CS:GO

CS:GO maps are bigger than the 25 MB a static file may be here, so they live on the
`csgo-maps` branch of this repo (`maps/<map>.bsp` for the game server, `maps/<map>.bsp.bz2`
for players) and `src/index.js` streams `/csgo/maps/<file>` from there. On the CS:GO server:
`sv_downloadurl "https://kaytos-fastdl.kevinerza1999.workers.dev/csgo"`.

Small CS:GO files (the KAYTOS shirts) are in `public/csgo/models` and `public/csgo/materials`, each with a `.bz2` next to it.
