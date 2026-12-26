Compares `kaytos_gstrafe` with CS 1.6 on the same key presses.
- 1.6 side: `main.cpp` runs ReGameDLL's own `pm_shared.cpp` + `pm_math.cpp` (github.com/rehlds/ReGameDLL_CS, built without REGAMEDLL_FIXES/ADD) on an endless floor; `python3 ref.py` prints the numbers.
- CS:GO side: `kt_gtest.sp` drives one bot (`kt_gtest` in the server console) and writes `logs/gtest.log`. Never leave it on the server.
Columns: end speed, hops, % in the air, highest point, distance after 1 s from 300 u/s.
