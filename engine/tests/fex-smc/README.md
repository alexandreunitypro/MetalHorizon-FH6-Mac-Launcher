# FEX and the copy protection's code rewriting (2026-11-27, M5 Pro, research)

Freeze captures in Forza Horizon 6: the stuck thread in FEX's invalidation (InvalidateCacheRange,
InvalidateThreadCachedCodeRange, WritePriorityMutex::lock) under the game's code.

`smcburst.c <pages> <threads>`: each page of a translated code region written once while threads run.
4096 pages: 8 threads 22 ms, 64 threads 980 ms, 170 threads 5.3-12 s (cost per page grows with the threads).
Sampled at 170 threads: 78% of the writer's time in Wine's RtlWakeAddressAll (FEX's WritePriorityMutex wakes every
sleeping reader, one Wine call each).

engine/patches-fex/0001 (FEX built from source with llvm-mingw, `ninja arm64ecfex`), 3 runs each, 4096 pages, 170 threads:
- as shipped 7.9-12.2 s; HB_FEX_BATCH_INVALIDATION=1 14.6-15.2 s (worse); HB_FEX_WFE_US=100 3.2-6.2 s;
  HB_FEX_HOST_FUTEX=1 (needs engine/patches-fex/fexunixlib_darwin.cpp) 6.6-8.0 s; futex + spin 100 4.6-5.6 s;
  + HB_FEX_SHARED_ONLY_REWRITTEN=1 3.4-4.7 s.
- But SHARED_ONLY_REWRITTEN collapses steady rewriting (smcstall: 214,000 -> 5,500 rewrites a second): never use it.
- Highball's 17 x86-64 fidelity tests (runfid.sh): identical results old FEX vs new with futex + spin + shared-only.
Not yet measured in the game. Candidate for a test: HB_FEX_HOST_FUTEX=1 HB_FEX_WFE_US=100, with HB_FEX_INV_TRACE=1
FEX_SILENTLOG=0 to log the game's invalidations each second.
