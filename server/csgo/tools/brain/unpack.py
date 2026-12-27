# moves36 / bad36 (short form of what the bots had learned) -> moves.txt, bad.txt for sim.c
import sys
base = sys.argv[1]
s = open(base + '.moves36').read().split()
open('moves.txt', 'w').write('\n'.join(f"{int(l[k:k+3],36)} {int(l[k+3:k+6],36)} {int(l[k+6],36)/10}" for l in s for k in range(0, len(l) - 6, 7)))
v = 0; out = []
for t in open(base + '.bad36').read().split(): v += int(t, 36); out.append(str(v))
open('bad.txt', 'w').write('\n'.join(out))
