# kaytos_tj — all Trick Jump maps in one, with a hub

Built from hns_floppytown, rayish_brick-world and rayish_ruins plus a hub courtyard (kaytos_hub.map).

1. `bsp2wad.py kaytos.wad <the 3 maps>` — textures for the hub, then `make_hub_wad.py` adds the signs → hub.wad
2. `make_hub_map.py` → kaytos_hub.map, compiled with SDHLT (csg -wadinclude hub.wad, bsp, vis -full, rad -extra)
3. `bspguy merge kaytos_tj.bsp -maps "kaytos_hub, hns_floppytown, rayish_brick-world, rayish_ruins" -hl -noripent -noscript -gap "64,64,64"`
4. Entity fix: only the hub's spawns are kept, wad = halflife.wad;liquids.wad, sky cm-twildes_
5. `kaytos_tj.hub` goes to addons/amxmodx/data/trickjump/ — offsets bspguy printed, one spawn per map, the portal boxes and the hub.
   The plugin (3.3+) loads each map's own .triggers/tricks/times/replays and moves them by the offset, so the
   database keeps the original map names and coordinates.

Checks (verify.py, trgcheck.py): collision identical at 80 000 points, each map only sees itself (same visibility
as the original maps), trigger surfaces sit on the same collision as before.
Adding a map later: merge again and give the file a new name (kaytos_tj2) — players keep the old file otherwise.
