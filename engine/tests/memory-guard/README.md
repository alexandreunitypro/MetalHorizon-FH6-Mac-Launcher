# Blackwell Memory Guard tests (native engine, without the game)

Test material for engine/patches-arm64-xbox/0106 (the game's memory wired within a budget) and
engine/layers/memory-budget (the video memory budget sized to the Mac). Run from a copy in a scratch folder that holds
`native/` (a copy of the installed Blackwell Engine Native with the rebuilt `ntdll.so`) and `layer/` (the layer built by
`engine/layers/memory-budget/build.sh layer`). Build with llvm-mingw's `x86_64-w64-mingw32-clang` (the game is x86-64).

- `wiretest.c` + `run.sh wiretest.exe log` + `python3 -I wired.py wiretest.exe 45`: commits, a commit inside a
  reservation, a 64 KB commit (too small), a decommit from the middle, a release, then 4 GB past a 2 GB budget. The
  process's wired size (proc_pid_rusage) measured 332 -> 1100 -> 1612 -> 1356 -> 332 -> 332 MB.
- `dxgitest.c` / `d3d12test.c` + `run-dxgi.sh log` (the native route's environment from metalhorizon-common.sh): on a
  48 GB Mac, DXGI says 24576 MB dedicated, and the local budget is 24576 MB with the layer, 5.6 GB without it (what
  KosmicKrisp works out from the memory macOS has free). D3D12CreateDevice and a 1 GB buffer work through the layer,
  1025 MB in use.

test2 (the pages touched, not whole commits):
- `wiretest2.c`: 2 GB committed and untouched 1 MB wired; 512 MB touched 513 MB; 512 MB touched in a reservation
  (committed twice over) 1025 MB; 128 MB decommitted 897 MB; the rest touched, stopped at the 2 GB budget 1985 MB;
  released 1 MB.
- `tiletest.c` with `MH_VK_STATS=<file>`: a reserved buffer whose 64 KB tiles are remapped as fast as the program can
  ask. It asked 100,160 UpdateTileMappings in 3 s; vkd3d-proton on KosmicKrisp passed 740, then 562, 438, 377 a
  second (one vkQueueBindSparse and one submit each, about 0.25 ms in the driver, up to 86 ms).
