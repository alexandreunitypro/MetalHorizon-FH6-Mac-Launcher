/* which Vulkan queue each D3D12 queue lands on: queues made in a given order, one small copy submitted on each */
#define COBJMACROS
#define INITGUID
#include <windows.h>
#include <d3d12.h>
#include <dxgi1_4.h>
#include <stdio.h>
#include <string.h>
int main(int argc, char **argv)
{
    ID3D12Device *dev; ID3D12Fence *fence; UINT64 v = 0; HANDLE ev = CreateEventW(NULL, FALSE, FALSE, NULL);
    const char *order = argc > 1 ? argv[1] : "DCCKK";
    if (FAILED(D3D12CreateDevice(NULL, D3D_FEATURE_LEVEL_12_0, &IID_ID3D12Device, (void **)&dev))) return 1;
    ID3D12Device_CreateFence(dev, 0, 0, &IID_ID3D12Fence, (void **)&fence);
    for (int i = 0; order[i]; i++)
    {
        D3D12_COMMAND_LIST_TYPE t = order[i] == 'D' ? D3D12_COMMAND_LIST_TYPE_DIRECT : order[i] == 'C' ? D3D12_COMMAND_LIST_TYPE_COMPUTE : D3D12_COMMAND_LIST_TYPE_COPY;
        D3D12_COMMAND_QUEUE_DESC d = { t }; ID3D12CommandQueue *q; ID3D12CommandAllocator *a; ID3D12GraphicsCommandList *l;
        ID3D12Device_CreateCommandQueue(dev, &d, &IID_ID3D12CommandQueue, (void **)&q);
        ID3D12Device_CreateCommandAllocator(dev, t, &IID_ID3D12CommandAllocator, (void **)&a);
        ID3D12Device_CreateCommandList(dev, 0, t, a, NULL, &IID_ID3D12GraphicsCommandList, (void **)&l);
        ID3D12GraphicsCommandList_Close(l);
        Sleep(200);
        printf("MAP queue %d (%c) submits at %lu\n", i, order[i], GetTickCount()); fflush(stdout);
        ID3D12CommandQueue_ExecuteCommandLists(q, 1, (ID3D12CommandList **)&l);
        ID3D12CommandQueue_Signal(q, fence, ++v); ID3D12Fence_SetEventOnCompletion(fence, v, ev); WaitForSingleObject(ev, 5000);
    }
    return 0;
}
