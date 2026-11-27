#define COBJMACROS
#define INITGUID
#include <windows.h>
#include <dxgi1_4.h>
#include <stdio.h>
int main(void)
{
    IDXGIFactory1 *factory; IDXGIAdapter1 *adapter; IDXGIAdapter3 *a3; DXGI_ADAPTER_DESC1 desc;
    DXGI_QUERY_VIDEO_MEMORY_INFO info;
    if (FAILED(CreateDXGIFactory1(&IID_IDXGIFactory1, (void **)&factory))) { printf("no factory\n"); return 1; }
    if (FAILED(IDXGIFactory1_EnumAdapters1(factory, 0, &adapter))) { printf("no adapter\n"); return 1; }
    IDXGIAdapter1_GetDesc1(adapter, &desc);
    printf("adapter %ls dedicated %llu MB shared %llu MB\n", desc.Description,
           (unsigned long long)desc.DedicatedVideoMemory >> 20, (unsigned long long)desc.SharedSystemMemory >> 20);
    if (SUCCEEDED(IDXGIAdapter1_QueryInterface(adapter, &IID_IDXGIAdapter3, (void **)&a3)))
    {
        IDXGIAdapter3_QueryVideoMemoryInfo(a3, 0, DXGI_MEMORY_SEGMENT_GROUP_LOCAL, &info);
        printf("local budget %llu MB in use %llu MB\n", (unsigned long long)info.Budget >> 20, (unsigned long long)info.CurrentUsage >> 20);
        IDXGIAdapter3_QueryVideoMemoryInfo(a3, 0, DXGI_MEMORY_SEGMENT_GROUP_NON_LOCAL, &info);
        printf("non-local budget %llu MB\n", (unsigned long long)info.Budget >> 20);
    }
    return 0;
}
