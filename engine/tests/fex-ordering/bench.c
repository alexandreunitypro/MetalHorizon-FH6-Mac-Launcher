/* What one emulated x86 thread gets done: a streamer's kind of work (byte decoding, copies, SIMD), plus a
 * multithreaded check that x86 memory ordering still holds (message passing between two threads). */
#include <windows.h>
#include <emmintrin.h>
#include <stdio.h>
#include <string.h>
static double now(void) { LARGE_INTEGER c, f; QueryPerformanceCounter(&c); QueryPerformanceFrequency(&f); return (double)c.QuadPart / f.QuadPart; }
static unsigned char src[64 << 20], dst[64 << 20];
static volatile int data_[1024], flag_;
static volatile LONG errors_, done_;
static DWORD WINAPI producer(void *x) { for (int i = 1; i <= 2000000; i++) { data_[i & 1023] = i; flag_ = i; while (flag_ == i && !done_) ; } return 0; }
static DWORD WINAPI consumer(void *x) { for (int i = 1; i <= 2000000; i++) { while (flag_ != i) ; if (data_[i & 1023] != i) InterlockedIncrement(&errors_); flag_ = -i; } done_ = 1; return 0; }
int main(void)
{
    double t; unsigned h = 2166136261u;
    for (int i = 0; i < (int)sizeof(src); i++) src[i] = (unsigned char)(i * 2654435761u >> 13);
    /* 1. byte-by-byte decoding (an LZ-style decoder's inner loop) */
    t = now();
    for (int r = 0; r < 4; r++) for (int i = 0; i < (int)sizeof(src); i++) { h = (h ^ src[i]) * 16777619u; dst[i] = (unsigned char)(h >> 7); }
    printf("RESULT bytes decoded: %.0f MB/s (%u)\n", 4 * 64 / (now() - t), h);
    /* 2. copies (memcpy and rep movsb) */
    t = now(); for (int r = 0; r < 20; r++) memcpy(dst, src, sizeof(src));
    printf("RESULT memcpy: %.0f MB/s\n", 20 * 64 / (now() - t));
    t = now(); for (int r = 0; r < 20; r++) { void *d = dst, *s = src; size_t n = sizeof(src); __asm__ volatile("rep movsb" : "+D"(d), "+S"(s), "+c"(n) :: "memory"); }
    printf("RESULT rep movsb: %.0f MB/s\n", 20 * 64 / (now() - t));
    /* 3. SIMD over memory (SSE2 loads, adds and stores, as texture and audio code does) */
    t = now();
    for (int r = 0; r < 10; r++) for (int i = 0; i < (int)sizeof(src); i += 64) {
        __m128i a = _mm_loadu_si128((__m128i *)(src + i)), b = _mm_loadu_si128((__m128i *)(src + i + 16));
        __m128i c = _mm_loadu_si128((__m128i *)(src + i + 32)), d = _mm_loadu_si128((__m128i *)(src + i + 48));
        _mm_storeu_si128((__m128i *)(dst + i), _mm_adds_epu8(a, b)); _mm_storeu_si128((__m128i *)(dst + i + 16), _mm_avg_epu8(c, d));
        _mm_storeu_si128((__m128i *)(dst + i + 32), _mm_xor_si128(a, d)); _mm_storeu_si128((__m128i *)(dst + i + 48), _mm_sub_epi8(b, c)); }
    printf("RESULT SIMD over memory: %.0f MB/s\n", 10 * 64 / (now() - t));
    /* 4. message passing between two threads: x86 ordering means the consumer always sees the data */
    HANDLE a = CreateThread(NULL, 0, producer, NULL, 0, NULL), b = CreateThread(NULL, 0, consumer, NULL, 0, NULL);
    t = now(); WaitForSingleObject(b, 60000); done_ = 1; WaitForSingleObject(a, 5000);
    printf("RESULT message passing: %ld wrong of 2000000 (%.2f s)\n", errors_, now() - t);
    return 0;
}
