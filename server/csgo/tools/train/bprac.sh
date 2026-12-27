cd /home/claude/train
Z="python3 -m ziglang cc -target x86_64-windows-gnu -O3 -ffast-math -fno-finite-math-only -fno-sanitize=all"
$Z -march=x86_64_v3 -Dmain=main_new -c prac.c -o pn.obj 2>&1 | grep error; $Z -march=x86_64_v2 -Dmain=main_old -c prac.c -o po.obj 2>&1 | grep error; $Z b2.obj pn.obj po.obj -o KAYTOS_practice.exe -lpthread 2>&1 | grep -E "error|undefined"; cp KAYTOS_practice.exe tricks.bin nav.bin /mnt/user-data/outputs/; ls -la KAYTOS_practice.exe; sleep 4
