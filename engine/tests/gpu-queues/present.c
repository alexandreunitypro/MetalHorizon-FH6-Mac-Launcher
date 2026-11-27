#define COBJMACROS
#define WIDL_C_INLINE_WRAPPERS
#define INITGUID
#include <windows.h>
#include <d3d12.h>
#include <dxgi1_4.h>
#include <stdio.h>
int main(void)
{
    ID3D12Device *dev; ID3D12CommandQueue *q; IDXGIFactory4 *f; IDXGISwapChain1 *sc1; IDXGISwapChain3 *sc; ID3D12DescriptorHeap *heap;
    ID3D12CommandAllocator *al; ID3D12GraphicsCommandList *l; ID3D12Fence *fence; ID3D12Resource *bb[2]; HRESULT hr;
    D3D12_COMMAND_QUEUE_DESC qd = { D3D12_COMMAND_LIST_TYPE_DIRECT };
    WNDCLASSA wc = { 0, DefWindowProcA, 0, 0, GetModuleHandleA(NULL), 0, 0, 0, 0, "mhpresent" };
    RegisterClassA(&wc);
    HWND w = CreateWindowA("mhpresent", "present test", WS_OVERLAPPEDWINDOW | WS_VISIBLE, 100, 100, 640, 360, 0, 0, wc.hInstance, 0);
    if (FAILED(hr = D3D12CreateDevice(NULL, D3D_FEATURE_LEVEL_12_0, &IID_ID3D12Device, (void **)&dev))) { printf("RESULT no device %08lx\n", hr); return 1; }
    ID3D12Device_CreateCommandQueue(dev, &qd, &IID_ID3D12CommandQueue, (void **)&q);
    CreateDXGIFactory2(0, &IID_IDXGIFactory4, (void **)&f);
    DXGI_SWAP_CHAIN_DESC1 sd = { 640, 360, DXGI_FORMAT_R8G8B8A8_UNORM, FALSE, {1, 0}, DXGI_USAGE_RENDER_TARGET_OUTPUT, 2, DXGI_SCALING_STRETCH, DXGI_SWAP_EFFECT_FLIP_DISCARD };
    if (FAILED(hr = IDXGIFactory4_CreateSwapChainForHwnd(f, (IUnknown *)q, w, &sd, NULL, NULL, &sc1))) { printf("RESULT no swapchain %08lx\n", hr); return 1; }
    IDXGISwapChain1_QueryInterface(sc1, &IID_IDXGISwapChain3, (void **)&sc);
    D3D12_DESCRIPTOR_HEAP_DESC hd = { D3D12_DESCRIPTOR_HEAP_TYPE_RTV, 2 };
    ID3D12Device_CreateDescriptorHeap(dev, &hd, &IID_ID3D12DescriptorHeap, (void **)&heap);
    D3D12_CPU_DESCRIPTOR_HANDLE h0 = ID3D12DescriptorHeap_GetCPUDescriptorHandleForHeapStart(heap);
    UINT inc = ID3D12Device_GetDescriptorHandleIncrementSize(dev, D3D12_DESCRIPTOR_HEAP_TYPE_RTV);
    for (int i = 0; i < 2; i++) { D3D12_CPU_DESCRIPTOR_HANDLE h = { h0.ptr + i * inc }; IDXGISwapChain3_GetBuffer(sc, i, &IID_ID3D12Resource, (void **)&bb[i]); ID3D12Device_CreateRenderTargetView(dev, bb[i], NULL, h); }
    ID3D12Device_CreateCommandAllocator(dev, D3D12_COMMAND_LIST_TYPE_DIRECT, &IID_ID3D12CommandAllocator, (void **)&al);
    ID3D12Device_CreateCommandList(dev, 0, D3D12_COMMAND_LIST_TYPE_DIRECT, al, NULL, &IID_ID3D12GraphicsCommandList, (void **)&l);
    ID3D12GraphicsCommandList_Close(l);
    ID3D12Device_CreateFence(dev, 0, 0, &IID_ID3D12Fence, (void **)&fence);
    HANDLE ev = CreateEventW(NULL, FALSE, FALSE, NULL);
    DWORD t0 = GetTickCount(); int ok = 0;
    for (UINT64 n = 1; n <= 120; n++)
    {
        MSG m; while (PeekMessageA(&m, 0, 0, 0, PM_REMOVE)) DispatchMessageA(&m);
        UINT i = IDXGISwapChain3_GetCurrentBackBufferIndex(sc);
        D3D12_CPU_DESCRIPTOR_HANDLE h = { h0.ptr + i * inc };
        float color[4] = { (n % 60) / 60.0f, 0.3f, 0.6f, 1 };
        D3D12_RESOURCE_BARRIER b = { D3D12_RESOURCE_BARRIER_TYPE_TRANSITION }; b.Transition.pResource = bb[i]; b.Transition.Subresource = D3D12_RESOURCE_BARRIER_ALL_SUBRESOURCES;
        ID3D12CommandAllocator_Reset(al); ID3D12GraphicsCommandList_Reset(l, al, NULL);
        b.Transition.StateBefore = D3D12_RESOURCE_STATE_PRESENT; b.Transition.StateAfter = D3D12_RESOURCE_STATE_RENDER_TARGET; ID3D12GraphicsCommandList_ResourceBarrier(l, 1, &b);
        ID3D12GraphicsCommandList_ClearRenderTargetView(l, h, color, 0, NULL);
        b.Transition.StateBefore = D3D12_RESOURCE_STATE_RENDER_TARGET; b.Transition.StateAfter = D3D12_RESOURCE_STATE_PRESENT; ID3D12GraphicsCommandList_ResourceBarrier(l, 1, &b);
        ID3D12GraphicsCommandList_Close(l);
        ID3D12CommandQueue_ExecuteCommandLists(q, 1, (ID3D12CommandList **)&l);
        if (SUCCEEDED(hr = IDXGISwapChain3_Present(sc, 1, 0))) ok++; else printf("present %08lx\n", hr);
        ID3D12CommandQueue_Signal(q, fence, n); ID3D12Fence_SetEventOnCompletion(fence, n, ev);
        if (WaitForSingleObject(ev, 5000)) { printf("RESULT frame %llu never finished\n", n); return 1; }
    }
    printf("RESULT %d of 120 frames presented in %lu ms\n", ok, GetTickCount() - t0);
    return 0;
}
