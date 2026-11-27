/* the same random 256 KB reads natively on macOS, uncached (F_NOCACHE), with <threads> reads in flight */
#include <fcntl.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#define CHUNK (256 * 1024)
static int fd, per; static off_t size;
static void *worker(void *arg)
{
    unsigned long long s = (unsigned long long)(size_t)arg * 2654435761ull + time(NULL);
    char *buf = malloc(CHUNK);
    for (int i = 0; i < per; i++) { s ^= s << 13; s ^= s >> 7; s ^= s << 17; pread(fd, buf, CHUNK, (s % (size / CHUNK - 1)) * CHUNK); }
    return NULL;
}
int main(int argc, char **argv)
{
    int n = atoi(argv[2]), mb = atoi(argv[3]); struct stat st; struct timespec a, b; pthread_t t[256];
    fd = open(argv[1], O_RDONLY); fcntl(fd, F_NOCACHE, 1); fstat(fd, &st); size = st.st_size; per = mb * 4 / n;
    clock_gettime(CLOCK_MONOTONIC, &a);
    for (int i = 0; i < n; i++) pthread_create(&t[i], NULL, worker, (void *)(size_t)(i + 1));
    for (int i = 0; i < n; i++) pthread_join(t[i], NULL);
    clock_gettime(CLOCK_MONOTONIC, &b);
    double s = b.tv_sec - a.tv_sec + (b.tv_nsec - a.tv_nsec) / 1e9;
    printf("RESULT macOS native, %d in flight: %d MB in %.2f s = %.0f MB/s\n", n, mb, s, mb / s);
}
