/* An upload on a copy queue while the direct queue runs a long compute shader (the GPU busy as with rendering). */
#define COBJMACROS
#define INITGUID
#define WIDL_C_INLINE_WRAPPERS
#include <windows.h>
#include <d3d12.h>
#include <d3dcompiler.h>
#include <stdio.h>
static ID3D12Device *dev;
static double now_ms(void) { LARGE_INTEGER c, f; QueryPerformanceCounter(&c); QueryPerformanceFrequency(&f); return c.QuadPart * 1000.0 / f.QuadPart; }
static ID3D12Resource *buffer(UINT64 size, D3D12_HEAP_TYPE type, D3D12_RESOURCE_STATES state, D3D12_RESOURCE_FLAGS flags)
{
    D3D12_HEAP_PROPERTIES hp = { type };
    D3D12_RESOURCE_DESC d = { D3D12_RESOURCE_DIMENSION_BUFFER, 0, size, 1, 1, 1, DXGI_FORMAT_UNKNOWN, {1, 0}, D3D12_TEXTURE_LAYOUT_ROW_MAJOR, flags };
    ID3D12Resource *r = NULL; ID3D12Device_CreateCommittedResource(dev, &hp, 0, &d, state, NULL, &IID_ID3D12Resource, (void **)&r); return r;
}
static const char hlsl[] =
    "RWStructuredBuffer<float> o : register(u0);\n"
    "cbuffer c : register(b0) { uint iterations; };\n"
    "[numthreads(64,1,1)] void main(uint3 id : SV_DispatchThreadID) {\n"
    "  float x = id.x * 0.001f;\n"
    "  for (uint i = 0; i < iterations; i++) x = sin(x) * 1.0001f + cos(x * 0.5f);\n"
    "  o[id.x & 65535] = x; }\n";
int main(int argc, char **argv)
{
    const char *order = argc > 1 ? argv[1] : "DK";
    UINT iterations = argc > 2 ? atoi(argv[2]) : 20000;
    ID3DBlob *code = NULL, *errors = NULL, *sig = NULL; HRESULT hr;
    if (FAILED(D3D12CreateDevice(NULL, D3D_FEATURE_LEVEL_12_0, &IID_ID3D12Device, (void **)&dev))) { printf("RESULT no device\n"); return 1; }
    if (FAILED(hr = D3DCompile(hlsl, sizeof(hlsl) - 1, NULL, NULL, NULL, "main", "cs_5_0", 0, 0, &code, &errors)))
    { printf("RESULT compile %08lx %s\n", hr, errors ? (char *)ID3D10Blob_GetBufferPointer(errors) : ""); return 1; }
    D3D12_ROOT_PARAMETER params[2] = {0};
    params[0].ParameterType = D3D12_ROOT_PARAMETER_TYPE_UAV; params[0].Descriptor.ShaderRegister = 0;
    params[1].ParameterType = D3D12_ROOT_PARAMETER_TYPE_32BIT_CONSTANTS; params[1].Constants.ShaderRegister = 0; params[1].Constants.Num32BitValues = 1;
    D3D12_ROOT_SIGNATURE_DESC rsd = { 2, params };
    ID3D12RootSignature *rs; ID3D12PipelineState *pso;
    D3D12SerializeRootSignature(&rsd, D3D_ROOT_SIGNATURE_VERSION_1, &sig, NULL);
    ID3D12Device_CreateRootSignature(dev, 0, ID3D10Blob_GetBufferPointer(sig), ID3D10Blob_GetBufferSize(sig), &IID_ID3D12RootSignature, (void **)&rs);
    D3D12_COMPUTE_PIPELINE_STATE_DESC pd = { rs, { ID3D10Blob_GetBufferPointer(code), ID3D10Blob_GetBufferSize(code) } };
    if (FAILED(hr = ID3D12Device_CreateComputePipelineState(dev, &pd, &IID_ID3D12PipelineState, (void **)&pso))) { printf("RESULT pso %08lx\n", hr); return 1; }
    ID3D12CommandQueue *direct = NULL, *copy = NULL;
    for (int i = 0; order[i]; i++)
    {
        D3D12_COMMAND_QUEUE_DESC qd = { order[i] == 'D' ? D3D12_COMMAND_LIST_TYPE_DIRECT : order[i] == 'C' ? D3D12_COMMAND_LIST_TYPE_COMPUTE : D3D12_COMMAND_LIST_TYPE_COPY };
        ID3D12CommandQueue *q; ID3D12Device_CreateCommandQueue(dev, &qd, &IID_ID3D12CommandQueue, (void **)&q);
        if (order[i] == 'D' && !direct) direct = q;
        if (order[i] == 'K') copy = q;
    }
    ID3D12Resource *out = buffer(65536 * 4, D3D12_HEAP_TYPE_DEFAULT, D3D12_RESOURCE_STATE_UNORDERED_ACCESS, D3D12_RESOURCE_FLAG_ALLOW_UNORDERED_ACCESS);
    ID3D12Resource *up = buffer(4 << 20, D3D12_HEAP_TYPE_UPLOAD, D3D12_RESOURCE_STATE_GENERIC_READ, 0), *dst = buffer(4 << 20, D3D12_HEAP_TYPE_DEFAULT, D3D12_RESOURCE_STATE_COMMON, 0);
    ID3D12CommandAllocator *ad, *ac; ID3D12GraphicsCommandList *ld, *lc; ID3D12Fence *fd, *fc;
    ID3D12Device_CreateCommandAllocator(dev, D3D12_COMMAND_LIST_TYPE_DIRECT, &IID_ID3D12CommandAllocator, (void **)&ad);
    ID3D12Device_CreateCommandList(dev, 0, D3D12_COMMAND_LIST_TYPE_DIRECT, ad, NULL, &IID_ID3D12GraphicsCommandList, (void **)&ld); ID3D12GraphicsCommandList_Close(ld);
    ID3D12Device_CreateCommandAllocator(dev, D3D12_COMMAND_LIST_TYPE_COPY, &IID_ID3D12CommandAllocator, (void **)&ac);
    ID3D12Device_CreateCommandList(dev, 0, D3D12_COMMAND_LIST_TYPE_COPY, ac, NULL, &IID_ID3D12GraphicsCommandList, (void **)&lc); ID3D12GraphicsCommandList_Close(lc);
    ID3D12Device_CreateFence(dev, 0, 0, &IID_ID3D12Fence, (void **)&fd); ID3D12Device_CreateFence(dev, 0, 0, &IID_ID3D12Fence, (void **)&fc);
    HANDLE ev = CreateEventW(NULL, FALSE, FALSE, NULL);
    for (int round = 0; round < 5; round++)
    {
        ID3D12CommandAllocator_Reset(ad); ID3D12GraphicsCommandList_Reset(ld, ad, pso);
        ID3D12GraphicsCommandList_SetComputeRootSignature(ld, rs);
        ID3D12GraphicsCommandList_SetComputeRootUnorderedAccessView(ld, 0, ID3D12Resource_GetGPUVirtualAddress(out));
        ID3D12GraphicsCommandList_SetComputeRoot32BitConstant(ld, 1, iterations, 0);
        for (int i = 0; i < 8; i++) ID3D12GraphicsCommandList_Dispatch(ld, 4096, 1, 1);
        ID3D12GraphicsCommandList_Close(ld);
        ID3D12CommandAllocator_Reset(ac); ID3D12GraphicsCommandList_Reset(lc, ac, NULL);
        ID3D12GraphicsCommandList_CopyBufferRegion(lc, dst, 0, up, 0, 4 << 20); ID3D12GraphicsCommandList_Close(lc);
        double t0 = now_ms();
        ID3D12CommandQueue_ExecuteCommandLists(direct, 1, (ID3D12CommandList **)&ld); ID3D12CommandQueue_Signal(direct, fd, round + 1);
        Sleep(5);
        double t1 = now_ms();
        ID3D12CommandQueue_ExecuteCommandLists(copy, 1, (ID3D12CommandList **)&lc); ID3D12CommandQueue_Signal(copy, fc, round + 1);
        ID3D12Fence_SetEventOnCompletion(fc, round + 1, ev); WaitForSingleObject(ev, 30000); double upload = now_ms() - t1;
        ID3D12Fence_SetEventOnCompletion(fd, round + 1, ev); WaitForSingleObject(ev, 30000); double busy = now_ms() - t0;
        printf("RESULT round %d: upload %.1f ms while the shader work took %.1f ms\n", round, upload, busy);
    }
    return 0;
}
