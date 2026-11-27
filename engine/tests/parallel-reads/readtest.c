/* readtest <file> <mode> <depth> <MB> [seed]: random 256 KB reads of a big file, as a streamer does.
 * mode: event (overlapped + one event per read), iocp (overlapped + a completion port), sync (plain ReadFile). */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#define CHUNK (256 * 1024)
static unsigned long long rnd_state;
static unsigned long long rnd(void) { rnd_state ^= rnd_state << 13; rnd_state ^= rnd_state >> 7; rnd_state ^= rnd_state << 17; return rnd_state; }
int main(int argc, char **argv)
{
    const char *mode = argv[2];
    int depth = atoi(argv[3]), total = atoi(argv[4]) * 4, issued = 0, done = 0, i;
    WCHAR path[MAX_PATH];
    HANDLE file, port = NULL;
    LARGE_INTEGER size, f, t0, t1;
    OVERLAPPED *ov; HANDLE *events; char **buf;
    rnd_state = argc > 5 ? strtoull(argv[5], NULL, 10) : GetTickCount64() * 2654435761ull;
    MultiByteToWideChar(CP_UTF8, 0, argv[1], -1, path, MAX_PATH);
    file = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING,
                       strcmp(mode, "sync") ? FILE_FLAG_OVERLAPPED | FILE_FLAG_NO_BUFFERING : FILE_FLAG_NO_BUFFERING, NULL);
    if (file == INVALID_HANDLE_VALUE) { printf("open failed %lu\n", GetLastError()); return 1; }
    GetFileSizeEx(file, &size);
    if (!strcmp(mode, "iocp")) port = CreateIoCompletionPort(file, NULL, 7, 0);
    ov = calloc(depth, sizeof(*ov)); events = calloc(depth, sizeof(*events)); buf = calloc(depth, sizeof(*buf));
    for (i = 0; i < depth; i++) { buf[i] = VirtualAlloc(NULL, CHUNK, MEM_COMMIT, PAGE_READWRITE); events[i] = CreateEventW(NULL, TRUE, FALSE, NULL); }
    QueryPerformanceFrequency(&f); QueryPerformanceCounter(&t0);
#define OFFSET() ((rnd() % (size.QuadPart / CHUNK - 1)) * CHUNK)
    if (!strcmp(mode, "sync"))
    {
        for (; done < total; done++) { LARGE_INTEGER o; DWORD got; o.QuadPart = OFFSET(); SetFilePointerEx(file, o, NULL, FILE_BEGIN); ReadFile(file, buf[0], CHUNK, &got, NULL); }
    }
    else
    {
        for (i = 0; i < depth && issued < total; i++, issued++)
        {
            unsigned long long o = OFFSET();
            memset(&ov[i], 0, sizeof(ov[i])); ov[i].Offset = (DWORD)o; ov[i].OffsetHigh = (DWORD)(o >> 32);
            if (!port) ov[i].hEvent = events[i];
            if (!ReadFile(file, buf[i], CHUNK, NULL, &ov[i]) && GetLastError() != ERROR_IO_PENDING) { printf("read failed %lu\n", GetLastError()); return 1; }
        }
        while (done < total)
        {
            DWORD got; ULONG_PTR key; OVERLAPPED *o2;
            if (port) { if (!GetQueuedCompletionStatus(port, &got, &key, &o2, 30000)) { printf("iocp wait failed %lu\n", GetLastError()); return 1; } i = o2 - ov; }
            else { i = WaitForMultipleObjects(depth < 64 ? depth : 64, events, FALSE, 30000) - WAIT_OBJECT_0; if (i < 0 || i >= depth) { printf("wait failed\n"); return 1; } GetOverlappedResult(file, &ov[i], &got, FALSE); ResetEvent(events[i]); }
            if (got != CHUNK) { printf("short read %lu\n", got); return 1; }
            done++;
            if (issued < total)
            {
                unsigned long long o = OFFSET();
                memset(&ov[i], 0, sizeof(ov[i])); ov[i].Offset = (DWORD)o; ov[i].OffsetHigh = (DWORD)(o >> 32);
                if (!port) ov[i].hEvent = events[i];
                if (!ReadFile(file, buf[i], CHUNK, NULL, &ov[i]) && GetLastError() != ERROR_IO_PENDING) { printf("read failed %lu\n", GetLastError()); return 1; }
                issued++;
            }
        }
    }
    QueryPerformanceCounter(&t1);
    {
        double s = (double)(t1.QuadPart - t0.QuadPart) / f.QuadPart;
        printf("RESULT %s depth %d: %d MB in %.2f s = %.0f MB/s (%.2f ms a read)\n", mode, depth, total / 4, s, total / 4 / s, s * 1000 / total * (depth));
    }
    return 0;
}
