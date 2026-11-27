#include <windows.h>
#include <stdio.h>
static void step(const char *what) { printf("%lu %s\n", GetTickCount(), what); fflush(stdout); Sleep(5000); }
int main(void)
{
    SIZE_T mb = 1024 * 1024;
    char *a, *r;
    step("start");
    a = VirtualAlloc(NULL, 2048 * mb, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
    step("committed 2 GB, untouched (stays unwired)");
    memset(a, 1, 512 * mb);
    step("touched 512 MB of it (wired within a second)");
    r = VirtualAlloc(NULL, 1024 * mb, MEM_RESERVE, PAGE_NOACCESS);
    VirtualAlloc(r, 256 * mb, MEM_COMMIT, PAGE_READWRITE); memset(r, 2, 256 * mb);
    VirtualAlloc(r, 512 * mb, MEM_COMMIT, PAGE_READWRITE); memset(r, 3, 512 * mb);   /* committed again, larger */
    step("in a reservation: 256 MB, then 512 MB over it, all touched");
    VirtualFree(a + 128 * mb, 128 * mb, MEM_DECOMMIT);
    step("decommitted 128 MB from the middle of the touched part");
    memset(a + 512 * mb, 4, 1536 * mb);
    step("touched the rest of the 2 GB (past a 2 GB budget)");
    VirtualFree(a, 0, MEM_RELEASE); VirtualFree(r, 0, MEM_RELEASE);
    step("released everything");
    return 0;
}
