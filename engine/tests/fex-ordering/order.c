/* x86 ordering with SIMD data: a producer writes a 64-byte block with SSE stores (or rep movsb), then a flag with a
 * plain store; the consumer sees the flag, then reads the block with SSE loads. On x86 it always sees the new block. */
#include <windows.h>
#include <emmintrin.h>
#include <stdio.h>
#include <string.h>
#define N 3000000
static __declspec(align(64)) volatile unsigned char block[4][64];
static volatile int flag_; static volatile LONG errors_, done_; static int mode;
static DWORD WINAPI producer(void *x)
{
    __declspec(align(16)) unsigned char tmp[64];
    for (int i = 1; i <= N; i++)
    {
        unsigned char v = (unsigned char)i; volatile unsigned char *b = block[i & 3];
        if (mode == 0) { __m128i s = _mm_set1_epi8((char)v); for (int k = 0; k < 4; k++) _mm_store_si128((__m128i *)(b + 16 * k), s); }
        else { memset(tmp, v, 64); void *d = (void *)b, *sp = tmp; size_t n = 64; __asm__ volatile("rep movsb" : "+D"(d), "+S"(sp), "+c"(n) :: "memory"); }
        flag_ = i;
        while (flag_ == i && !done_) ;
    }
    return 0;
}
static DWORD WINAPI consumer(void *x)
{
    for (int i = 1; i <= N; i++)
    {
        while (flag_ != i) ;
        volatile unsigned char *b = block[i & 3]; unsigned char want = (unsigned char)i;
        for (int k = 0; k < 4; k++) { __m128i l = _mm_load_si128((__m128i *)(b + 16 * k)); if (_mm_movemask_epi8(_mm_cmpeq_epi8(l, _mm_set1_epi8((char)want))) != 0xffff) { InterlockedIncrement(&errors_); break; } }
        flag_ = -i;
    }
    done_ = 1; return 0;
}
int main(int argc, char **argv)
{
    for (mode = 0; mode < 2; mode++)
    {
        errors_ = 0; done_ = 0; flag_ = 0;
        HANDLE a = CreateThread(NULL, 0, producer, NULL, 0, NULL), b = CreateThread(NULL, 0, consumer, NULL, 0, NULL);
        WaitForSingleObject(b, 120000); done_ = 1; WaitForSingleObject(a, 5000);
        printf("RESULT %s then a flag: %ld stale blocks of %d\n", mode ? "rep movsb" : "SSE stores", errors_, N);
    }
    return 0;
}
