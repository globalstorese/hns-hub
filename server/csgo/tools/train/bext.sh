cd /home/claude/train
A=/tmp/sp111/third_party/amtl/amtl; Z="python3 -m ziglang"; T="-target x86-linux-gnu.2.17 -march=nehalem -mfpmath=sse -O3 -fPIC -fno-sanitize=all -fvisibility=hidden -DNDEBUG"
$Z cc $T -ffast-math -fno-finite-math-only -c kp.c -o kp.o 2>&1 | grep error
$Z cc $T -c kio.c -o kio.o 2>&1 | grep error
$Z c++ $T -std=c++17 -fno-rtti -fno-exceptions -w -I/tmp/sm111/public -I$A -I$A/.. -I/tmp/sp111/include -c ext.cpp -o ext.o 2>&1 | grep -E "error" | head
$Z cc -target x86-linux-gnu.2.17 -shared -s -o kaytos_planner.ext.so ext.o kp.o kio.o -lm -lpthread 2>&1 | tail -5; ls -la kaytos_planner.ext.so
