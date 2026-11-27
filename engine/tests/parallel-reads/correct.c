/* correctness of overlapped reads on a disk file (run with and without WINE_PARALLEL_READS) */
#include <windows.h>
#include <stdio.h>
#define CHUNK 65536
static unsigned long long sum(const unsigned char *p, DWORD n) { unsigned long long h = 1469598103934665603ull; for (DWORD i = 0; i < n; i++) h = (h ^ p[i]) * 1099511628211ull; return h; }
static HANDLE open_file(const WCHAR *path, DWORD flags) { return CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, flags, NULL); }
int main(int argc, char **argv)
{
    WCHAR path[MAX_PATH]; LARGE_INTEGER size; DWORD got; int fails = 0, i;
    static unsigned char a[64][CHUNK], b[CHUNK];
    OVERLAPPED ov[64];
    MultiByteToWideChar(CP_UTF8, 0, argv[1], -1, path, MAX_PATH);
    HANDLE sync = open_file(path, 0), async = open_file(path, FILE_FLAG_OVERLAPPED);
    GetFileSizeEx(sync, &size);

    /* 1. 64 reads in flight with no event, then GetOverlappedResult(wait): same bytes as a plain read */
    memset(ov, 0, sizeof(ov));
    for (i = 0; i < 64; i++)
    {
        unsigned long long off = (unsigned long long)i * 7919 * CHUNK % (size.QuadPart - CHUNK);
        off &= ~4095ull;
        ov[i].Offset = (DWORD)off; ov[i].OffsetHigh = (DWORD)(off >> 32);
        if (ReadFile(async, a[i], CHUNK, NULL, &ov[i]) || GetLastError() != ERROR_IO_PENDING) { printf("FAIL 1 pending %lu\n", GetLastError()); fails++; }
    }
    for (i = 0; i < 64; i++)
    {
        LARGE_INTEGER o; o.QuadPart = ((unsigned long long)ov[i].OffsetHigh << 32) | ov[i].Offset;
        if (!GetOverlappedResult(async, &ov[i], &got, TRUE) || got != CHUNK) { printf("FAIL 1 result %d got %lu err %lu\n", i, got, GetLastError()); fails++; continue; }
        SetFilePointerEx(sync, o, NULL, FILE_BEGIN); ReadFile(sync, b, CHUNK, &got, NULL);
        if (sum(a[i], CHUNK) != sum(b, CHUNK)) { printf("FAIL 1 bytes differ at read %d\n", i); fails++; }
    }
    printf("1. 64 reads without an event, GetOverlappedResult(wait): %s\n", fails ? "FAIL" : "ok");

    /* 2. GetOverlappedResult(no wait) right after: incomplete or done, never a wrong count */
    {
        int f0 = fails; OVERLAPPED o2 = {0}; BOOL r;
        o2.Offset = CHUNK * 3;
        ReadFile(async, a[0], CHUNK, NULL, &o2);
        r = GetOverlappedResult(async, &o2, &got, FALSE);
        if (!r && GetLastError() != ERROR_IO_INCOMPLETE) { printf("FAIL 2 err %lu\n", GetLastError()); fails++; }
        if (r && got != CHUNK) { printf("FAIL 2 got %lu\n", got); fails++; }
        if (!GetOverlappedResult(async, &o2, &got, TRUE) || got != CHUNK) { printf("FAIL 2 wait got %lu\n", got); fails++; }
        printf("2. no-wait poll then wait (%s first): %s\n", r ? "done" : "incomplete", fails == f0 ? "ok" : "FAIL");
    }

    /* 3. a read across the end of the file: the bytes there; at the end: ERROR_HANDLE_EOF */
    {
        int f0 = fails; OVERLAPPED o3 = {0}; HANDLE ev = CreateEventW(NULL, TRUE, TRUE, NULL);
        unsigned long long off = size.QuadPart - 1000;
        o3.Offset = (DWORD)off; o3.OffsetHigh = (DWORD)(off >> 32); o3.hEvent = ev;
        ReadFile(async, a[0], CHUNK, NULL, &o3);
        if (!GetOverlappedResult(async, &o3, &got, TRUE) || got != 1000) { printf("FAIL 3 tail got %lu err %lu\n", got, GetLastError()); fails++; }
        memset(&o3, 0, sizeof(o3)); off = size.QuadPart; o3.Offset = (DWORD)off; o3.OffsetHigh = (DWORD)(off >> 32); o3.hEvent = ev;
        if (!ReadFile(async, a[0], CHUNK, NULL, &o3) && GetLastError() == ERROR_IO_PENDING) GetOverlappedResult(async, &o3, &got, TRUE);
        if (GetLastError() != ERROR_HANDLE_EOF) { printf("FAIL 3 eof err %lu\n", GetLastError()); fails++; }
        printf("3. end of file: %s\n", fails == f0 ? "ok" : "FAIL");
    }

    /* 4. completion port with 32 in flight, then the handle closed while reads run: every completion still arrives */
    {
        int f0 = fails, n = 0; HANDLE h = open_file(path, FILE_FLAG_OVERLAPPED), port = CreateIoCompletionPort(h, NULL, 42, 0);
        ULONG_PTR key; OVERLAPPED *done;
        memset(ov, 0, sizeof(ov));
        for (i = 0; i < 32; i++) { ov[i].Offset = i * CHUNK * 13; ReadFile(h, a[i], CHUNK, NULL, &ov[i]); }
        CloseHandle(h);
        while (n < 32 && GetQueuedCompletionStatus(port, &got, &key, &done, 5000)) { if (key != 42 || got != CHUNK) fails++; n++; }
        if (n != 32) { printf("FAIL 4 only %d completions\n", n); fails++; }
        printf("4. completion port, handle closed with reads in flight: %d of 32 completions: %s\n", n, fails == f0 ? "ok" : "FAIL");
    }
    printf("RESULT %s\n", fails ? "FAIL" : "ALL OK");
    return fails;
}
