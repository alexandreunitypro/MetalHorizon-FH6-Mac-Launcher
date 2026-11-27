/* A copy protection's code rewriting next to a game's other threads: one thread rebuilds a ring of code stubs and calls
 * through each (as Forza Horizon 6's protection does, thousands of times a second); four threads run ordinary code
 * with indirect calls. Reported: the rewrites a second, and how long the other threads were held up at worst. */
#include <windows.h>
#include <stdio.h>
#define SLOTS 8192            /* 64-byte stubs: 512 KB of code, 128 pages */
#define SECONDS 8
static unsigned char *ring;
static volatile LONG stop, rewrites, wrong;
static volatile double worst[4]; static volatile LONGLONG work[4];
static double now(void) { LARGE_INTEGER c, f; QueryPerformanceCounter(&c); QueryPerformanceFrequency(&f); return (double)c.QuadPart / f.QuadPart; }
static DWORD WINAPI rewriter(void *x)
{
    unsigned v = 1;
    while (!stop)
        for (int i = 0; i < SLOTS && !stop; i++, v++)
        {
            unsigned char *p = ring + i * 64;
            p[0] = 0xb8; memcpy(p + 1, &v, 4); p[5] = 0xc3;        /* mov eax, v ; ret */
            FlushInstructionCache(GetCurrentProcess(), p, 6);
            if (((unsigned (*)(void))p)() != v) InterlockedIncrement(&wrong);
            InterlockedIncrement(&rewrites);
        }
    return 0;
}
static unsigned f1(unsigned x) { return x * 2654435761u + 1; }
static unsigned f2(unsigned x) { return (x >> 3) ^ (x * 40503u); }
static unsigned (*volatile table[2])(unsigned) = { f1, f2 };
static DWORD WINAPI worker(void *arg)
{
    int id = (int)(INT_PTR)arg; unsigned x = id + 1; double last = now(), w = 0; LONGLONG n = 0;
    while (!stop)
    {
        for (int i = 0; i < 20000; i++) x = table[x & 1](x);
        double t = now(); if (t - last > w) w = t - last; last = t; n++;
    }
    worst[id] = w; work[id] = n + (x == 12345);
    return 0;
}
int main(void)
{
    HANDLE th[5];
    ring = VirtualAlloc(NULL, SLOTS * 64, MEM_COMMIT | MEM_RESERVE, PAGE_EXECUTE_READWRITE);
    for (int i = 0; i < SLOTS; i++) { ring[i * 64] = 0xb8; memset(ring + i * 64 + 1, 0, 4); ring[i * 64 + 5] = 0xc3; }
    for (int i = 0; i < 4; i++) th[i] = CreateThread(NULL, 0, worker, (void *)(INT_PTR)i, 0, NULL);
    Sleep(500);
    double t0 = now(); th[4] = CreateThread(NULL, 0, rewriter, NULL, 0, NULL);
    Sleep(SECONDS * 1000); stop = 1; WaitForMultipleObjects(5, th, TRUE, 30000);
    double el = now() - t0, w = 0; LONGLONG n = 0;
    for (int i = 0; i < 4; i++) { if (worst[i] > w) w = worst[i]; n += work[i]; }
    printf("RESULT rewrites %.0f a second, %ld wrong; other threads: %.0f work units a second, held up %.1f ms at worst\n",
           rewrites / el, wrong, n / el, w * 1000);
    return 0;
}
