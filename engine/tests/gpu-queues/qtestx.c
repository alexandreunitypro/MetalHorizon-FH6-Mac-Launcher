/* A streamer's upload on the copy queue while the direct queue is busy: how long the upload waits. */
#define COBJMACROS
#define INITGUID
#include <windows.h>
#include <d3d12.h>
#include <dxgi1_4.h>
#include <stdio.h>
static ID3D12Device *dev;
static double now_ms(void) { LARGE_INTEGER c, f; QueryPerformanceCounter(&c); QueryPerformanceFrequency(&f); return c.QuadPart * 1000.0 / f.QuadPart; }
static ID3D12Resource *buffer(UINT64 size, D3D12_HEAP_TYPE type, D3D12_RESOURCE_STATES state)
{
    D3D12_HEAP_PROPERTIES hp = { type };
    D3D12_RESOURCE_DESC d = { D3D12_RESOURCE_DIMENSION_BUFFER, 0, size, 1, 1, 1, DXGI_FORMAT_UNKNOWN, {1, 0}, D3D12_TEXTURE_LAYOUT_ROW_MAJOR, 0 };
    ID3D12Resource *r = NULL;
    HRESULT hr = ID3D12Device_CreateCommittedResource(dev, &hp, 0, &d, state, NULL, &IID_ID3D12Resource, (void **)&r);
    if (FAILED(hr)) printf("buffer %08lx\n", hr);
    return r;
}
static ID3D12CommandQueue *queue(D3D12_COMMAND_LIST_TYPE t) { D3D12_COMMAND_QUEUE_DESC d = { t }; ID3D12CommandQueue *q; ID3D12Device_CreateCommandQueue(dev, &d, &IID_ID3D12CommandQueue, (void **)&q); return q; }
static ID3D12GraphicsCommandList *list(D3D12_COMMAND_LIST_TYPE t, ID3D12CommandAllocator **a)
{
    ID3D12GraphicsCommandList *l;
    ID3D12Device_CreateCommandAllocator(dev, t, &IID_ID3D12CommandAllocator, (void **)a);
    ID3D12Device_CreateCommandList(dev, 0, t, *a, NULL, &IID_ID3D12GraphicsCommandList, (void **)&l);
    return l;
}
static double wait_fence(ID3D12Fence *f, UINT64 v, double t0)
{
    HANDLE e = CreateEventW(NULL, FALSE, FALSE, NULL);
    ID3D12Fence_SetEventOnCompletion(f, v, e); WaitForSingleObject(e, 20000); return now_ms() - t0;
}
int main(int argc, char **argv)
{
    IDXGIFactory1 *factory; IDXGIAdapter1 *adapter; ID3D12CommandAllocator *ad, *ac; ID3D12Fence *fd, *fc;
    CreateDXGIFactory1(&IID_IDXGIFactory1, (void **)&factory); IDXGIFactory1_EnumAdapters1(factory, 0, &adapter);
    if (FAILED(D3D12CreateDevice((IUnknown *)adapter, D3D_FEATURE_LEVEL_12_0, &IID_ID3D12Device, (void **)&dev))) { printf("no device\n"); return 1; }
    /* argv[1]: the queues made, in order (D direct, C compute, K copy); the busy work goes on the first D, the upload
     * on the last K */
    const char *order = argc > 1 ? argv[1] : "DK";
    ID3D12CommandQueue *direct = NULL, *copy = NULL;
    for (int i = 0; order[i]; i++)
    {
        ID3D12CommandQueue *q = queue(order[i] == 'D' ? D3D12_COMMAND_LIST_TYPE_DIRECT : order[i] == 'C' ? D3D12_COMMAND_LIST_TYPE_COMPUTE : D3D12_COMMAND_LIST_TYPE_COPY);
        if (order[i] == 'D' && !direct) direct = q;
        if (order[i] == 'K') copy = q;
    }
    ID3D12Device_CreateFence(dev, 0, 0, &IID_ID3D12Fence, (void **)&fd); ID3D12Device_CreateFence(dev, 0, 0, &IID_ID3D12Fence, (void **)&fc);
    UINT64 big = 1024ull << 20;
    ID3D12Resource *a = buffer(big, D3D12_HEAP_TYPE_DEFAULT, D3D12_RESOURCE_STATE_COMMON), *b = buffer(big, D3D12_HEAP_TYPE_DEFAULT, D3D12_RESOURCE_STATE_COMMON);
    ID3D12Resource *up = buffer(4 << 20, D3D12_HEAP_TYPE_UPLOAD, D3D12_RESOURCE_STATE_GENERIC_READ), *dst = buffer(4 << 20, D3D12_HEAP_TYPE_DEFAULT, D3D12_RESOURCE_STATE_COMMON);
    ID3D12GraphicsCommandList *ld = list(D3D12_COMMAND_LIST_TYPE_DIRECT, &ad), *lc = list(D3D12_COMMAND_LIST_TYPE_COPY, &ac);
    for (int round = 0; round < 3; round++)
    {
        int i;
        ID3D12CommandAllocator_Reset(ad); ID3D12GraphicsCommandList_Reset(ld, ad, NULL);
        for (i = 0; i < 40; i++) ID3D12GraphicsCommandList_CopyBufferRegion(ld, i & 1 ? a : b, 0, i & 1 ? b : a, 0, big);
        ID3D12GraphicsCommandList_Close(ld);
        ID3D12CommandAllocator_Reset(ac); ID3D12GraphicsCommandList_Reset(lc, ac, NULL);
        ID3D12GraphicsCommandList_CopyBufferRegion(lc, dst, 0, up, 0, 4 << 20);
        ID3D12GraphicsCommandList_Close(lc);
        double t0 = now_ms();
        ID3D12CommandQueue_ExecuteCommandLists(direct, 1, (ID3D12CommandList **)&ld); ID3D12CommandQueue_Signal(direct, fd, round + 1);
        Sleep(2);
        double t1 = now_ms();
        ID3D12CommandQueue_ExecuteCommandLists(copy, 1, (ID3D12CommandList **)&lc); ID3D12CommandQueue_Signal(copy, fc, round + 1);
        double upload = wait_fence(fc, round + 1, t1), busy = wait_fence(fd, round + 1, t0);
        printf("RESULT round %d: the 4 MB upload took %.1f ms; the busy queue's 40 GB of copies %.1f ms\n", round, upload, busy);
    }
    return 0;
}
