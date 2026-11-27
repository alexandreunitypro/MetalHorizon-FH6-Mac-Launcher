#include <windows.h>
#include <stdio.h>
static void step(const char *what) { printf("%lu %s\n", GetTickCount(), what); fflush(stdout); Sleep(6000); }
int main(void)
{
    SIZE_T mb = 1024 * 1024;
    char *a, *r;
    step("start");
    a = VirtualAlloc(NULL, 768 * mb, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);   /* wired */
    printf("a=%p\n", a);
    step("committed 768 MB in one call");
    r = VirtualAlloc(NULL, 1024 * mb, MEM_RESERVE, PAGE_NOACCESS);
    for (int i = 0; i < 4; i++) VirtualAlloc(r + i * 128 * mb, 128 * mb, MEM_COMMIT, PAGE_READWRITE); /* wired */
    VirtualAlloc(r + 512 * mb, 64 * 1024, MEM_COMMIT, PAGE_READWRITE);   /* too small: not wired */
    step("reserved 1 GB, committed 4 x 128 MB in it");
    VirtualFree(a + 256 * mb, 256 * mb, MEM_DECOMMIT);                 /* splits a's range */
    step("decommitted 256 MB from the middle of the 768");
    VirtualFree(a, 0, MEM_RELEASE);
    VirtualFree(r, 0, MEM_RELEASE);
    step("released everything");
    /* past the budget */
    a = VirtualAlloc(NULL, 4096 * mb, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
    printf("big=%p\n", a);
    step("committed 4 GB (past a 2 GB budget)");
    return 0;
}
