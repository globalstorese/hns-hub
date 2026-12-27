cd /home/claude/train
Z="python3 -m ziglang cc -target x86_64-windows-gnu -O3 -ffast-math -fno-finite-math-only -fno-sanitize=all"
$Z -march=x86_64_v3 -Dmain=main_new -c train.c -o new.obj 2>&1 | grep error; $Z -march=x86_64_v2 -Dmain=main_old -c train.c -o old.obj 2>&1 | grep error; $Z both.obj new.obj old.obj -o KAYTOS_training.exe -lpthread 2>&1 | grep -E "error|undefined"; cp KAYTOS_training.exe /mnt/user-data/outputs/KAYTOS_training.exe; echo stop > /mnt/user-data/outputs/stop.txt; ls -la KAYTOS_training.exe; sleep 4
