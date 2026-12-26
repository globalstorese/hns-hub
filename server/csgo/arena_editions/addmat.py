import sys, os
from srctools.bsp import BSP
b = BSP(sys.argv[1]); z = b.pakfile; have = {n.lower() for n in z.namelist()}
D = '/home/claude/arena/screenmat/kaytos/'
for f in sorted(os.listdir(D)):
    n = 'materials/kaytos/' + f
    if n not in have: z.writestr(n, open(D + f, 'rb').read())
b.save(); print('ok', sys.argv[1])
