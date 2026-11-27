#define COBJMACROS
#define INITGUID
#include <windows.h>
#include <d3d12.h>
#include <dxgi1_4.h>
#include <stdio.h>
int main(void)
{
    IDXGIFactory1 *factory; IDXGIAdapter1 *adapter; IDXGIAdapter3 *a3; ID3D12Device *device; ID3D12Resource *res;
    DXGI_QUERY_VIDEO_MEMORY_INFO info; HRESULT hr;
    D3D12_HEAP_PROPERTIES heap = { D3D12_HEAP_TYPE_DEFAULT };
    D3D12_RESOURCE_DESC desc = { D3D12_RESOURCE_DIMENSION_BUFFER, 0, 1024ull << 20, 1, 1, 1, DXGI_FORMAT_UNKNOWN, {1, 0}, D3D12_TEXTURE_LAYOUT_ROW_MAJOR, 0 };
    CreateDXGIFactory1(&IID_IDXGIFactory1, (void **)&factory);
    IDXGIFactory1_EnumAdapters1(factory, 0, &adapter);
    IDXGIAdapter1_QueryInterface(adapter, &IID_IDXGIAdapter3, (void **)&a3);
    hr = D3D12CreateDevice((IUnknown *)adapter, D3D_FEATURE_LEVEL_12_0, &IID_ID3D12Device, (void **)&device);
    printf("D3D12CreateDevice %08lx\n", hr); if (FAILED(hr)) return 1;
    hr = ID3D12Device_CreateCommittedResource(device, &heap, 0, &desc, D3D12_RESOURCE_STATE_COMMON, NULL, &IID_ID3D12Resource, (void **)&res);
    printf("1 GB buffer %08lx\n", hr);
    IDXGIAdapter3_QueryVideoMemoryInfo(a3, 0, DXGI_MEMORY_SEGMENT_GROUP_LOCAL, &info);
    printf("local budget %llu MB in use %llu MB\n", (unsigned long long)info.Budget >> 20, (unsigned long long)info.CurrentUsage >> 20);
    return 0;
}
