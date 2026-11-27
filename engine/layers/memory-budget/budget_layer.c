/* VK_LAYER_METALHORIZON_memory_budget (Blackwell Memory Guard, MetalHorizon, test, 2026-11-27).
 *
 * The video memory budget a game reads (IDXGIAdapter3::QueryVideoMemoryInfo, through DXVK's DXGI) comes from the
 * Vulkan driver's VK_EXT_memory_budget. KosmicKrisp works it out from the memory macOS has free at that moment:
 * 5.6 GB on a 48 GB Mac with nothing running, while Forza Horizon 6 uses 12 to 15 GB of video memory. A game over its
 * budget holds its streaming back ("Débit limité" / low streaming bandwidth). This layer reports, for the device-local
 * heaps, a fixed budget sized to the Mac instead (MH_VK_BUDGET_MB, never more than the heap), and leaves everything
 * else, the usage included, as the driver says. */
#include <vulkan/vulkan.h>
#include <vulkan/vk_layer.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define EXPORT __attribute__((visibility("default")))
#define MAX_ENTRIES 64

struct instance_entry {
    void *key;
    VkInstance instance;
    PFN_vkGetInstanceProcAddr next_gipa;
    PFN_vkGetPhysicalDeviceMemoryProperties2 next_props2;
    PFN_vkGetPhysicalDeviceMemoryProperties2 next_props2_khr;
    PFN_vkDestroyInstance next_destroy;
};
struct device_entry { void *key; PFN_vkGetDeviceProcAddr next_gdpa; PFN_vkDestroyDevice next_destroy; };

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static struct instance_entry instances[MAX_ENTRIES];
static struct device_entry devices[MAX_ENTRIES];
static int reported;

static void *key_of(const void *handle) { return *(void **)handle; }

static struct instance_entry *find_instance(void *key)
{
    struct instance_entry *found = NULL;
    pthread_mutex_lock(&lock);
    for (int i = 0; i < MAX_ENTRIES; i++) if (instances[i].key == key) { found = &instances[i]; break; }
    pthread_mutex_unlock(&lock);
    return found;
}

static struct device_entry *find_device(void *key)
{
    struct device_entry *found = NULL;
    pthread_mutex_lock(&lock);
    for (int i = 0; i < MAX_ENTRIES; i++) if (devices[i].key == key) { found = &devices[i]; break; }
    pthread_mutex_unlock(&lock);
    return found;
}

static uint64_t target_budget(void)
{
    const char *env = getenv("MH_VK_BUDGET_MB");
    return env ? strtoull(env, NULL, 10) << 20 : 0;
}

static void fix_budget(VkPhysicalDeviceMemoryProperties2 *props)
{
    VkPhysicalDeviceMemoryBudgetPropertiesEXT *budget = NULL;
    uint64_t target = target_budget();

    for (VkBaseOutStructure *s = props->pNext; s; s = s->pNext)
        if (s->sType == VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_MEMORY_BUDGET_PROPERTIES_EXT)
            budget = (VkPhysicalDeviceMemoryBudgetPropertiesEXT *)s;
    if (!budget || !target) return;
    for (uint32_t i = 0; i < props->memoryProperties.memoryHeapCount; i++)
    {
        const VkMemoryHeap *heap = &props->memoryProperties.memoryHeaps[i];
        uint64_t was = budget->heapBudget[i], now;
        if (!(heap->flags & VK_MEMORY_HEAP_DEVICE_LOCAL_BIT)) continue;
        now = target < heap->size ? target : heap->size;
        budget->heapBudget[i] = now;
        if (!__atomic_fetch_add(&reported, 1, __ATOMIC_RELAXED))
            fprintf(stderr, "metalhorizon-budget: heap %u of %llu MB: budget %llu MB (the driver said %llu MB, %llu MB in use)\n",
                    i, (unsigned long long)(heap->size >> 20), (unsigned long long)(now >> 20),
                    (unsigned long long)(was >> 20), (unsigned long long)(budget->heapUsage[i] >> 20));
    }
}

static VKAPI_ATTR void VKAPI_CALL layer_GetPhysicalDeviceMemoryProperties2(VkPhysicalDevice pd, VkPhysicalDeviceMemoryProperties2 *props)
{
    struct instance_entry *e = find_instance(key_of(pd));
    if (!e || !e->next_props2) return;
    e->next_props2(pd, props);
    fix_budget(props);
}

static VKAPI_ATTR void VKAPI_CALL layer_GetPhysicalDeviceMemoryProperties2KHR(VkPhysicalDevice pd, VkPhysicalDeviceMemoryProperties2 *props)
{
    struct instance_entry *e = find_instance(key_of(pd));
    PFN_vkGetPhysicalDeviceMemoryProperties2 next = e ? (e->next_props2_khr ? e->next_props2_khr : e->next_props2) : NULL;
    if (!next) return;
    next(pd, props);
    fix_budget(props);
}

static VKAPI_ATTR VkResult VKAPI_CALL layer_CreateInstance(const VkInstanceCreateInfo *info, const VkAllocationCallbacks *alloc, VkInstance *out)
{
    VkLayerInstanceCreateInfo *chain = (VkLayerInstanceCreateInfo *)info->pNext;
    PFN_vkGetInstanceProcAddr next_gipa;
    PFN_vkCreateInstance next_create;
    VkResult res;

    while (chain && !(chain->sType == VK_STRUCTURE_TYPE_LOADER_INSTANCE_CREATE_INFO && chain->function == VK_LAYER_LINK_INFO))
        chain = (VkLayerInstanceCreateInfo *)chain->pNext;
    if (!chain) return VK_ERROR_INITIALIZATION_FAILED;
    next_gipa = chain->u.pLayerInfo->pfnNextGetInstanceProcAddr;
    chain->u.pLayerInfo = chain->u.pLayerInfo->pNext;
    next_create = (PFN_vkCreateInstance)next_gipa(VK_NULL_HANDLE, "vkCreateInstance");
    if ((res = next_create(info, alloc, out)) != VK_SUCCESS) return res;

    pthread_mutex_lock(&lock);
    for (int i = 0; i < MAX_ENTRIES; i++) if (!instances[i].key)
    {
        instances[i].key = key_of(*out);
        instances[i].instance = *out;
        instances[i].next_gipa = next_gipa;
        instances[i].next_props2 = (PFN_vkGetPhysicalDeviceMemoryProperties2)next_gipa(*out, "vkGetPhysicalDeviceMemoryProperties2");
        instances[i].next_props2_khr = (PFN_vkGetPhysicalDeviceMemoryProperties2)next_gipa(*out, "vkGetPhysicalDeviceMemoryProperties2KHR");
        instances[i].next_destroy = (PFN_vkDestroyInstance)next_gipa(*out, "vkDestroyInstance");
        break;
    }
    pthread_mutex_unlock(&lock);
    return VK_SUCCESS;
}

static VKAPI_ATTR void VKAPI_CALL layer_DestroyInstance(VkInstance instance, const VkAllocationCallbacks *alloc)
{
    struct instance_entry *e = find_instance(key_of(instance));
    PFN_vkDestroyInstance next = e ? e->next_destroy : NULL;
    if (e) { pthread_mutex_lock(&lock); memset(e, 0, sizeof(*e)); pthread_mutex_unlock(&lock); }
    if (next) next(instance, alloc);
}

static VKAPI_ATTR VkResult VKAPI_CALL layer_CreateDevice(VkPhysicalDevice pd, const VkDeviceCreateInfo *info, const VkAllocationCallbacks *alloc, VkDevice *out)
{
    VkLayerDeviceCreateInfo *chain = (VkLayerDeviceCreateInfo *)info->pNext;
    PFN_vkGetInstanceProcAddr next_gipa;
    PFN_vkGetDeviceProcAddr next_gdpa;
    PFN_vkCreateDevice next_create;
    struct instance_entry *e = find_instance(key_of(pd));
    VkResult res;

    while (chain && !(chain->sType == VK_STRUCTURE_TYPE_LOADER_DEVICE_CREATE_INFO && chain->function == VK_LAYER_LINK_INFO))
        chain = (VkLayerDeviceCreateInfo *)chain->pNext;
    if (!chain || !e) return VK_ERROR_INITIALIZATION_FAILED;
    next_gipa = chain->u.pLayerInfo->pfnNextGetInstanceProcAddr;
    next_gdpa = chain->u.pLayerInfo->pfnNextGetDeviceProcAddr;
    chain->u.pLayerInfo = chain->u.pLayerInfo->pNext;
    next_create = (PFN_vkCreateDevice)next_gipa(e->instance, "vkCreateDevice");
    if ((res = next_create(pd, info, alloc, out)) != VK_SUCCESS) return res;

    pthread_mutex_lock(&lock);
    for (int i = 0; i < MAX_ENTRIES; i++) if (!devices[i].key)
    {
        devices[i].key = key_of(*out);
        devices[i].next_gdpa = next_gdpa;
        devices[i].next_destroy = (PFN_vkDestroyDevice)next_gdpa(*out, "vkDestroyDevice");
        break;
    }
    pthread_mutex_unlock(&lock);
    return VK_SUCCESS;
}

static VKAPI_ATTR void VKAPI_CALL layer_DestroyDevice(VkDevice device, const VkAllocationCallbacks *alloc)
{
    struct device_entry *e = find_device(key_of(device));
    PFN_vkDestroyDevice next = e ? e->next_destroy : NULL;
    if (e) { pthread_mutex_lock(&lock); memset(e, 0, sizeof(*e)); pthread_mutex_unlock(&lock); }
    if (next) next(device, alloc);
}

EXPORT VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL budget_GetDeviceProcAddr(VkDevice device, const char *name)
{
    struct device_entry *e;
    if (!strcmp(name, "vkGetDeviceProcAddr")) return (PFN_vkVoidFunction)budget_GetDeviceProcAddr;
    if (!strcmp(name, "vkDestroyDevice")) return (PFN_vkVoidFunction)layer_DestroyDevice;
    e = device ? find_device(key_of(device)) : NULL;
    return e ? e->next_gdpa(device, name) : NULL;
}

EXPORT VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL budget_GetInstanceProcAddr(VkInstance instance, const char *name)
{
    struct instance_entry *e;
    if (!strcmp(name, "vkGetInstanceProcAddr")) return (PFN_vkVoidFunction)budget_GetInstanceProcAddr;
    if (!strcmp(name, "vkCreateInstance")) return (PFN_vkVoidFunction)layer_CreateInstance;
    if (!strcmp(name, "vkDestroyInstance")) return (PFN_vkVoidFunction)layer_DestroyInstance;
    if (!strcmp(name, "vkCreateDevice")) return (PFN_vkVoidFunction)layer_CreateDevice;
    if (!strcmp(name, "vkGetDeviceProcAddr")) return (PFN_vkVoidFunction)budget_GetDeviceProcAddr;
    if (!strcmp(name, "vkDestroyDevice")) return (PFN_vkVoidFunction)layer_DestroyDevice;
    if (!strcmp(name, "vkGetPhysicalDeviceMemoryProperties2")) return (PFN_vkVoidFunction)layer_GetPhysicalDeviceMemoryProperties2;
    if (!strcmp(name, "vkGetPhysicalDeviceMemoryProperties2KHR")) return (PFN_vkVoidFunction)layer_GetPhysicalDeviceMemoryProperties2KHR;
    if (!instance) return NULL;
    e = find_instance(key_of(instance));
    return e ? e->next_gipa(instance, name) : NULL;
}

EXPORT VKAPI_ATTR VkResult VKAPI_CALL budget_NegotiateLoaderLayerInterfaceVersion(VkNegotiateLayerInterface *v)
{
    if (v->loaderLayerInterfaceVersion > 2) v->loaderLayerInterfaceVersion = 2;
    v->pfnGetInstanceProcAddr = budget_GetInstanceProcAddr;
    v->pfnGetDeviceProcAddr = budget_GetDeviceProcAddr;
    v->pfnGetPhysicalDeviceProcAddr = NULL;
    return VK_SUCCESS;
}
