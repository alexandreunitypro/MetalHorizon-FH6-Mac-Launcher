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

`smcstall.c` (`runsmc.sh`, EXTRA_UNSET=<variables> to drop some of the route's): one thread rebuilds a ring of 8,192 code
stubs and calls each, four threads run code with indirect calls. Route switches: 136,000-174,000 rewrites a second,
others held up 2.2-2.9 ms at worst; without HB_FEX_SMC_INLINE 55,800 a second, 3.3 ms. With Highball's four lock
switches added (HB_FEX_SMC_SKIP_SAME=1 HB_FEX_SMC_HOT_MAXINST=64 HB_FEX_VM_FASTPATH=1 HB_FEX_SMC_DEFER_CALLRET=1):
correct, but held up 10.4-11.1 ms at worst, so not used. This test does not reach the path Forza Horizon 6 freezes in:
its freeze captures (2026-11-27 21:37-21:39) show the stuck thread in FEX's LookupCache::InvalidateCacheRange,
InvalidateThreadCachedCodeRange and WritePriorityMutex::lock, called from the game's code.
