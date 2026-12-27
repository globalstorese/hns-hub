cd /home/claude/train
Z="python3 -m ziglang cc -target x86_64-windows-gnu -O3 -ffast-math -fno-finite-math-only -fno-sanitize=all"
$Z -march=x86_64_v3 -Dmain=main_new -c cmp.c -o cn.obj 2>&1 | grep error; $Z -march=x86_64_v2 -Dmain=main_old -c cmp.c -o co.obj 2>&1 | grep error; $Z b2.obj cn.obj co.obj -o KAYTOS_compare.exe -lpthread 2>&1 | grep -E "error|undefined"; cp KAYTOS_compare.exe /mnt/user-data/outputs/; ls -la KAYTOS_compare.exe; sleep 3
