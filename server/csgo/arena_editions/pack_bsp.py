# Puts each original map's own custom content (textures, models, sounds) into its arena edition.
import sys, zipfile, io
from srctools.bsp import BSP
src, new, out = sys.argv[1:4]
o = BSP(src); n = BSP(new)
have = {x.lower() for x in n.pakfile.namelist()}
added = 0
for name in o.pakfile.namelist():
    ln = name.lower().replace('\\', '/')
    if ln.startswith('materials/maps/') or ln.startswith('sp_') or ln in have: continue
    n.pakfile.writestr(name, o.pakfile.read(name)); added += 1
n.save(out)
print(out, 'added', added, 'files')
