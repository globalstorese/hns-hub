set -e
cd /home/claude/orbit; python3 gen.py; M=kaytos_capture_orbit; T=/home/claude/tools/sdhlt/tools; rm -f $M.bsp
$T/sdHLCSG $M -nowadtextures > csg.log 2>&1 || { tail -25 csg.log; exit 1; }
grep -aE "Warning|Error" csg.log | sort | uniq -c | head -8 || true
$T/sdHLBSP $M > bsp.log 2>&1 || { tail -20 bsp.log; exit 1; }
grep -aiE "leak|error|warning" bsp.log | head -5 || true
$T/sdHLVIS $M ${VIS:--fast} > vis.log 2>&1 || tail -5 vis.log
$T/sdHLRAD $M -lights orbit.rad ${RAD:--fast -bounce 2 -smooth 75 -ambient 0.13 0.145 0.22 -chop 96 -texchop 32} > rad.log 2>&1 || tail -9 rad.log
grep -aiE "error|warning" rad.log | head -5 || true; ls -la $M.bsp
