# Builds the compile package: un-patched VMFs, the maps' own custom content (for the compiler to
# read), a gameinfo that mounts CS:GO, and compile.bat.
import os, re, shutil, sys
from srctools.bsp import BSP
from srctools.vmf import VMF
from srctools.keyvalues import Keyvalues
OUT = 'pack'
MAPS = ['mixk_brickworld', 'brick_virtual', 'hns_ruins_sway-2', 'hns_sunset_sway-2', 'cpflag_brickyard']
shutil.rmtree(OUT, ignore_errors=True); os.makedirs(OUT + '/game'); os.makedirs(OUT + '/maps')
for m in MAPS:
    b = BSP('/tmp/cgmaps/maps/%s.bsp' % m)
    z = b.pakfile
    unpatch = {}
    for n in z.namelist():
        ln = n.lower().replace('\\', '/')
        if ln.startswith('materials/maps/'):
            if ln.endswith('.vmt'):
                t = z.read(n).decode('latin1')
                inc = re.search(r'"include"\s+"([^"]+)"', t, re.I)
                if inc:
                    unpatch[ln[len('materials/'):-4]] = inc.group(1).replace('\\', '/').lower().removeprefix('materials/').removesuffix('.vmt')
            continue                                   # cubemaps / patches belong to the old map
        dst = os.path.join(OUT, 'game', ln)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        if not os.path.exists(dst):
            with open(dst, 'wb') as f: f.write(z.read(n))
    vmf = VMF.parse(Keyvalues.parse(open('%s_kaytos.vmf' % m)))
    fixed = 0
    for s in list(vmf.brushes) + [s for e in vmf.entities for s in e.solids]:
        for sd in s.sides:
            k = sd.mat.lower().replace('\\', '/')
            if k in unpatch: sd.mat = unpatch[k]; fixed += 1
    with open(os.path.join(OUT, 'maps', m + '_kaytos.vmf'), 'w') as f: vmf.export(f)
    print(m, 'unpatched faces', fixed)
open(OUT + '/game/gameinfo.txt', 'w').write('''"GameInfo"
{
	game	"KAYTOS arena build"
	title	"KAYTOS"
	type	multiplayer_only
	FileSystem
	{
		SteamAppId	730
		SearchPaths
		{
			Game	|gameinfo_path|.
			Game	csgo
			Game	platform
		}
	}
}
''')
bat = ['@echo off', 'setlocal', 'cd /d "%~dp0"',
       'set CSGO=C:\\Program Files (x86)\\Steam\\steamapps\\common\\Counter-Strike Global Offensive',
       'set GAME=%~dp0game', 'echo started %date% %time% > status.txt']
for m in MAPS:
    v = '%~dp0maps\\' + m + '_kaytos'
    bat += [f'echo {m}: vbsp >> status.txt', f'"%CSGO%\\bin\\vbsp.exe" -game "%GAME%" "{v}" > "maps\\{m}_kaytos.log" 2>&1',
            f'echo {m}: vvis >> status.txt', f'"%CSGO%\\bin\\vvis.exe" -game "%GAME%" "{v}" >> "maps\\{m}_kaytos.log" 2>&1',
            f'echo {m}: vrad >> status.txt', f'"%CSGO%\\bin\\vrad.exe" -game "%GAME%" -final "{v}" >> "maps\\{m}_kaytos.log" 2>&1',
            f'echo {m}: done >> status.txt']
bat += ['echo ALL DONE %date% %time% >> status.txt']
open(OUT + '/compile.bat', 'w', newline='\r\n').write('\n'.join(bat) + '\n')
tot = sum(os.path.getsize(os.path.join(r, f)) for r, _, fs in os.walk(OUT) for f in fs)
print('package', tot // 1024 // 1024, 'MB', sum(len(fs) for _, _, fs in os.walk(OUT)), 'files')
