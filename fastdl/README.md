# FastDL

Files the CS 1.6 servers send to players, served by Cloudflare
(`https://kaytos-fastdl.kevinerza1999.workers.dev/`). `public/` mirrors the
server's `cstrike` folder: put a new map's `.bsp` in `public/maps/`, and its
skybox (`gfx/env`), models, sounds, sprites and overview in the same folders as
on the server. Pushing to `main` deploys it (Deploy FastDL workflow).

On the server: `sv_downloadurl "https://kaytos-fastdl.kevinerza1999.workers.dev/"`
(set in `addons/amxmodx/configs/trickjump.cfg` on the Trick Jump server).
