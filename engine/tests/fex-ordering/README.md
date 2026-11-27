# FEX memory ordering (native engine, x86-64 under FEX)

`runfex.sh <log>` runs `bench.exe` with the native route's environment; FEX_* switches given on the command line win.

`bench.c` (2026-11-27, M5 Pro): what one emulated thread does (the memcpy line is optimised away by the compiler):

| | default | FEX_VECTORTSOENABLED=0 | FEX_MEMCPYSETTSOENABLED=0 | both | FEX_TSOENABLED=0 |
|---|---|---|---|---|---|
| SIMD over memory | 28.0 GB/s | 46.3 | 34.4 | 41.4 | 57.7 |
| rep movsb | 25.9 GB/s | 45.3 | 36.9 | 39.2 | 56.7 |
| byte decoding | 841 MB/s | 862 | 937 | 925 | 944 |
| message passing, wrong of 2,000,000 | 0 | 0 | 0 | 0 | 85 |

`order.c`: SSE stores or rep movsb of a 64-byte block, then a plain flag; the other thread reads the block with SSE
loads once it sees the flag. 0 stale blocks of 3,000,000, twice, with each setting. FEX_TSOENABLED=0 is not used.
