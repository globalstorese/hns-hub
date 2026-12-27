cd /home/claude/train
Z="python3 -m ziglang cc -target x86_64-windows-gnu -O3 -ffast-math -fno-finite-math-only -fno-sanitize=all"
$Z -march=x86_64_v3 -Dmain=main_new -c tune.c -o tn.obj 2>&1 | grep error; $Z -march=x86_64_v2 -Dmain=main_old -c tune.c -o to.obj 2>&1 | grep error; $Z -c both2.c -o b2.obj 2>&1 | grep error; $Z b2.obj tn.obj to.obj -o KAYTOS_learning.exe -lpthread 2>&1 | grep -E "error|undefined"; cp KAYTOS_learning.exe nav.bin /mnt/user-data/outputs/; ls -la KAYTOS_learning.exe; sleep 4
