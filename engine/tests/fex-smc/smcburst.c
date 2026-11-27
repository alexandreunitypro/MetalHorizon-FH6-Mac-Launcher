/* First-time code rewriting in a burst: a large code region is translated page by page (one stub per page called),
 * many threads run, then one thread writes once into every page and calls it again, as a copy protection decrypting
 * a block of code the first time. Reported: how long the burst took, and how long the other threads were held up. */
#include <windows.h>
#include <stdio.h>
static int PAGES = 4096, THREADS = 64; static int SLEEP_BEFORE = 1000;
static unsigned char *region;
static volatile LONG stop; static double *worst; static volatile LONG running;
static double now(void) { LARGE_INTEGER c, f; QueryPerformanceCounter(&c); QueryPerformanceFrequency(&f); return (double)c.QuadPart / f.QuadPart; }
static unsigned f1(unsigned x) { return x * 2654435761u + 1; }
static unsigned f2(unsigned x) { return (x >> 3) ^ (x * 40503u); }
static unsigned (*volatile table[2])(unsigned) = { f1, f2 };
static volatile double burst_start, burst_end;
static DWORD WINAPI worker(void *arg)
{
    int id = (int)(INT_PTR)arg; unsigned x = id + 1; double last = now(), w = 0;
    InterlockedIncrement(&running);
    while (!stop)
    {
        for (int i = 0; i < 2000; i++) x = table[x & 1](x);
        /* also call a stub of the region now and then, as the game's threads run the protected code */
        x += ((unsigned (*)(void))(region + ((x >> 4) % PAGES) * 4096))();
        double t = now();
        if (t > burst_start && burst_start > 0 && t - last > w) w = t - last;
        last = t;
    }
    worst[id] = w + (x == 1) * 1e-9;
    return 0;
}
static void write_stub(unsigned char *p, unsigned v) { p[0] = 0xb8; memcpy(p + 1, &v, 4); p[5] = 0xc3; }
int main(int argc, char **argv)
{
    if (argc > 1) PAGES = atoi(argv[1]);
    if (argc > 2) THREADS = atoi(argv[2]);
    if (argc > 3) SLEEP_BEFORE = atoi(argv[3]);
    worst = calloc(THREADS, sizeof(double));
    HANDLE *th = calloc(THREADS, sizeof(HANDLE));
    region = VirtualAlloc(NULL, (SIZE_T)PAGES * 4096, MEM_COMMIT | MEM_RESERVE, PAGE_EXECUTE_READWRITE);
    for (int i = 0; i < PAGES; i++) write_stub(region + i * 4096, i);
    FlushInstructionCache(GetCurrentProcess(), region, (SIZE_T)PAGES * 4096);
    for (int i = 0; i < PAGES; i++) ((unsigned (*)(void))(region + i * 4096))();      /* every page translated */
    for (int i = 0; i < THREADS; i++) th[i] = CreateThread(NULL, 0, worker, (void *)(INT_PTR)i, 0, NULL);
    while (running < THREADS) Sleep(10);
    Sleep(SLEEP_BEFORE);
    printf("FEXBASE %p NTDLLBASE %p\n", (void *)GetModuleHandleA("xtajit64.dll"), (void *)GetModuleHandleA("ntdll.dll"));
    printf("BURST START\n"); fflush(stdout);
    burst_start = now();
    for (int i = 0; i < PAGES; i++)                         /* one write into each page, then its code runs again */
    {
        unsigned char *p = region + i * 4096;
        write_stub(p, 0x10000 + i);
        FlushInstructionCache(GetCurrentProcess(), p, 6);
        if (((unsigned (*)(void))p)() != 0x10000u + i) printf("wrong at %d\n", i);
    }
    burst_end = now();
    Sleep(300); stop = 1; for (int i = 0; i < THREADS; i++) WaitForSingleObject(th[i], 30000);
    double w = 0; for (int i = 0; i < THREADS; i++) if (worst[i] > w) w = worst[i];
    printf("RESULT %d pages written once with %d threads running: burst %.0f ms (%.1f us a page), others held up %.0f ms at worst\n",
           PAGES, THREADS, (burst_end - burst_start) * 1000, (burst_end - burst_start) * 1e6 / PAGES, w * 1000);
    return 0;
}
