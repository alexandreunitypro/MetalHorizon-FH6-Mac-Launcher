#define COBJMACROS
#define INITGUID
#include <windows.h>
#include <d3d12.h>
#include <dxgi1_4.h>
#include <stdio.h>
/* what a streamer does: a reserved (tiled) buffer whose 64 KB tiles are mapped onto a heap, many times a second */
int main(void)
{
    IDXGIFactory1 *factory; IDXGIAdapter1 *adapter; ID3D12Device *device; ID3D12CommandQueue *queue;
    ID3D12Resource *res; ID3D12Heap *heap; HRESULT hr;
    D3D12_COMMAND_QUEUE_DESC qd = { D3D12_COMMAND_LIST_TYPE_DIRECT };
    D3D12_HEAP_DESC hd = { 256ull << 20, { D3D12_HEAP_TYPE_DEFAULT }, 65536, D3D12_HEAP_FLAG_ALLOW_ONLY_BUFFERS };
    D3D12_RESOURCE_DESC desc = { D3D12_RESOURCE_DIMENSION_BUFFER, 0, 1024ull << 20, 1, 1, 1, DXGI_FORMAT_UNKNOWN, {1, 0}, D3D12_TEXTURE_LAYOUT_ROW_MAJOR, 0 };
    CreateDXGIFactory1(&IID_IDXGIFactory1, (void **)&factory);
    IDXGIFactory1_EnumAdapters1(factory, 0, &adapter);
    if (FAILED(hr = D3D12CreateDevice((IUnknown *)adapter, D3D_FEATURE_LEVEL_12_0, &IID_ID3D12Device, (void **)&device))) { printf("device %08lx\n", hr); return 1; }
    ID3D12Device_CreateCommandQueue(device, &qd, &IID_ID3D12CommandQueue, (void **)&queue);
    hr = ID3D12Device_CreateReservedResource(device, &desc, D3D12_RESOURCE_STATE_COMMON, NULL, &IID_ID3D12Resource, (void **)&res);
    printf("reserved buffer %08lx\n", hr); if (FAILED(hr)) return 1;
    hr = ID3D12Device_CreateHeap(device, &hd, &IID_ID3D12Heap, (void **)&heap);
    printf("heap %08lx\n", hr);
    DWORD t0 = GetTickCount();
    int rounds = 0;
    while (GetTickCount() - t0 < 3000)
    {
        for (UINT tile = 0; tile < 4096; tile += 64, rounds++)
        {
            D3D12_TILED_RESOURCE_COORDINATE coord = { tile + (rounds % 8) * 64 };
            D3D12_TILE_REGION_SIZE size = { 64, FALSE };
            UINT heap_start = (tile / 64 % 64) * 64, count = 64;
            D3D12_TILE_RANGE_FLAGS flags = D3D12_TILE_RANGE_FLAG_NONE;
            ID3D12CommandQueue_UpdateTileMappings(queue, res, 1, &coord, &size, heap, 1, &flags, &heap_start, &count, D3D12_TILE_MAPPING_FLAG_NONE);
        }
    }
    printf("%d tile mapping updates of 64 tiles (4 MB) in 3 s\n", rounds);
    Sleep(2500);
    return 0;
}
