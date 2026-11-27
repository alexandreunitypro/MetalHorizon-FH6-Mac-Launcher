/* VK_LAYER_METALHORIZON_memory_budget (Blackwell Memory Guard, MetalHorizon, test, 2026-11-27).
 *
 * The video memory budget a game reads (IDXGIAdapter3::QueryVideoMemoryInfo, through DXVK's DXGI) comes from the
 * Vulkan driver's VK_EXT_memory_budget. KosmicKrisp works it out from the memory macOS has free at that moment:
 * 5.6 GB on a 48 GB Mac with nothing running, while Forza Horizon 6 uses 12 to 15 GB of video memory. A game over its
 * budget holds its streaming back ("Débit limité" / low streaming bandwidth). This layer reports, for the device-local
 * heaps, a fixed budget sized to the Mac instead (MH_VK_BUDGET_MB, never more than the heap), and leaves everything
 * else, the usage included, as the driver says.
 * With MH_VK_STATS=<file> it also writes, once a second, what the streaming does on the GPU side: sparse (tiled)
 * binding calls and how long they take, memory allocations, the longest submit and frame, and the video memory in
 * use against the budget, so the moment "Débit limité" appears can be read in it. */
#include <vulkan/vulkan.h>
#include <vulkan/vk_layer.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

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
struct device_entry {
    void *key;
    PFN_vkGetDeviceProcAddr next_gdpa;
    PFN_vkDestroyDevice next_destroy;
    PFN_vkQueueBindSparse next_bind_sparse;
    PFN_vkAllocateMemory next_allocate;
    PFN_vkQueueSubmit next_submit;
    PFN_vkQueueSubmit2 next_submit2, next_submit2_khr;
    PFN_vkQueuePresentKHR next_present;
    PFN_vkGetDeviceQueue next_get_queue;
    PFN_vkGetDeviceQueue2 next_get_queue2;
};

/* which Vulkan queue the work goes to: the queues the app fetched, and what each got during the current second */
#define MAX_QUEUES 32
static struct { VkQueue queue; uint32_t family, index; uint64_t submits, binds; } queues[MAX_QUEUES];
static int queue_count;

/* MH_VK_STATS: what happened during the current second */
struct stats {
    uint64_t bind_calls, binds, bind_ns, bind_max_ns;
    uint64_t alloc_calls, alloc_bytes, alloc_ns, alloc_max_ns, alloc_failures;
    uint64_t submit_calls, submit_max_ns;
    uint64_t presents, frame_max_ns, last_present_ns;
};
static pthread_mutex_t stats_lock = PTHREAD_MUTEX_INITIALIZER;
static struct stats stats;
static uint64_t heap_usage, heap_budget, driver_budget;
static FILE *stats_file;
static int stats_started;

static uint64_t now_ns(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000000ull + ts.tv_nsec;
}

static void *stats_thread(void *arg)
{
    for (;;)
    {
        struct stats s;
        char when[16];
        time_t t;
        sleep(1);
        pthread_mutex_lock(&stats_lock);
        s = stats;
        memset(&stats, 0, sizeof(stats));
        stats.last_present_ns = s.last_present_ns;
        pthread_mutex_unlock(&stats_lock);
        t = time(NULL);
        strftime(when, sizeof(when), "%H:%M:%S", localtime(&t));
        fprintf(stats_file, "%s frames %llu (longest %.1f ms) | sparse %llu calls, %llu binds, %.1f ms, longest %.1f ms | "
                "alloc %llu, %llu MB, %.1f ms, longest %.1f ms%s | submit %llu, longest %.1f ms | video memory %llu / %llu MB (driver %llu)\n",
                when, (unsigned long long)s.presents, s.frame_max_ns / 1e6,
                (unsigned long long)s.bind_calls, (unsigned long long)s.binds, s.bind_ns / 1e6, s.bind_max_ns / 1e6,
                (unsigned long long)s.alloc_calls, (unsigned long long)(s.alloc_bytes >> 20), s.alloc_ns / 1e6, s.alloc_max_ns / 1e6,
                s.alloc_failures ? ", FAILED" : "",
                (unsigned long long)s.submit_calls, s.submit_max_ns / 1e6,
                (unsigned long long)(heap_usage >> 20), (unsigned long long)(heap_budget >> 20), (unsigned long long)(driver_budget >> 20));
        {
            /* the per-queue part, appended: "queue family.index submits/binds" for the queues that got work */
            char part[1024]; int n = 0;
            pthread_mutex_lock(&stats_lock);
            for (int i = 0; i < queue_count && n < (int)sizeof(part) - 48; i++)
            {
                if (queues[i].submits || queues[i].binds)
                    n += snprintf(part + n, sizeof(part) - n, " q%u.%u %llu/%llu", queues[i].family, queues[i].index,
                                  (unsigned long long)queues[i].submits, (unsigned long long)queues[i].binds);
                queues[i].submits = queues[i].binds = 0;
            }
            pthread_mutex_unlock(&stats_lock);
            if (n) fprintf(stats_file, "%s   per queue (submits/binds):%s\n", when, part);
        }
        fflush(stats_file);
    }
    return NULL;
}

static void start_stats(void)
{
    const char *path = getenv("MH_VK_STATS");
    pthread_t thread;
    if (!path || !path[0] || __atomic_exchange_n(&stats_started, 1, __ATOMIC_SEQ_CST)) return;
    if (!(stats_file = fopen(path, "a"))) return;
    fprintf(stats_file, "== the GPU side of the streaming, once a second (pid %d)\n", (int)getpid());
    if (!pthread_create(&thread, NULL, stats_thread, NULL)) pthread_detach(thread);
}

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
        heap_usage = budget->heapUsage[i];
        heap_budget = now;
        driver_budget = was;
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
        devices[i].next_bind_sparse = (PFN_vkQueueBindSparse)next_gdpa(*out, "vkQueueBindSparse");
        devices[i].next_allocate = (PFN_vkAllocateMemory)next_gdpa(*out, "vkAllocateMemory");
        devices[i].next_submit = (PFN_vkQueueSubmit)next_gdpa(*out, "vkQueueSubmit");
        devices[i].next_submit2 = (PFN_vkQueueSubmit2)next_gdpa(*out, "vkQueueSubmit2");
        devices[i].next_submit2_khr = (PFN_vkQueueSubmit2)next_gdpa(*out, "vkQueueSubmit2KHR");
        devices[i].next_present = (PFN_vkQueuePresentKHR)next_gdpa(*out, "vkQueuePresentKHR");
        devices[i].next_get_queue = (PFN_vkGetDeviceQueue)next_gdpa(*out, "vkGetDeviceQueue");
        devices[i].next_get_queue2 = (PFN_vkGetDeviceQueue2)next_gdpa(*out, "vkGetDeviceQueue2");
        break;
    }
    pthread_mutex_unlock(&lock);
    start_stats();
    return VK_SUCCESS;
}

static VKAPI_ATTR void VKAPI_CALL layer_DestroyDevice(VkDevice device, const VkAllocationCallbacks *alloc)
{
    struct device_entry *e = find_device(key_of(device));
    PFN_vkDestroyDevice next = e ? e->next_destroy : NULL;
    if (e) { pthread_mutex_lock(&lock); memset(e, 0, sizeof(*e)); pthread_mutex_unlock(&lock); }
    if (next) next(device, alloc);
}

/* stats_lock held */
static void note_queue(VkQueue queue, int submits, uint64_t binds)
{
    static int trace = -1;
    if (trace < 0) trace = getenv("MH_VK_TRACE") != NULL;
    for (int i = 0; i < queue_count; i++)
        if (queues[i].queue == queue)
        {
            queues[i].submits += submits; queues[i].binds += binds;
            if (trace && stats_file) fprintf(stats_file, "trace %.3f ms %s on q%u.%u\n", now_ns() / 1e6, submits ? "submit" : "bind", queues[i].family, queues[i].index);
            return;
        }
}

static void remember_queue(VkQueue queue, uint32_t family, uint32_t index)
{
    pthread_mutex_lock(&stats_lock);
    for (int i = 0; i < queue_count; i++) if (queues[i].queue == queue) { pthread_mutex_unlock(&stats_lock); return; }
    if (queue_count < MAX_QUEUES)
    {
        queues[queue_count].queue = queue; queues[queue_count].family = family; queues[queue_count].index = index;
        queue_count++;
        if (stats_file) { fprintf(stats_file, "queue %u.%u fetched (%d so far)\n", family, index, queue_count); fflush(stats_file); }
    }
    pthread_mutex_unlock(&stats_lock);
}

static VKAPI_ATTR void VKAPI_CALL layer_GetDeviceQueue(VkDevice device, uint32_t family, uint32_t index, VkQueue *out)
{
    struct device_entry *e = find_device(key_of(device));
    e->next_get_queue(device, family, index, out);
    if (*out) remember_queue(*out, family, index);
}

static VKAPI_ATTR void VKAPI_CALL layer_GetDeviceQueue2(VkDevice device, const VkDeviceQueueInfo2 *info, VkQueue *out)
{
    struct device_entry *e = find_device(key_of(device));
    e->next_get_queue2(device, info, out);
    if (*out) remember_queue(*out, info->queueFamilyIndex, info->queueIndex);
}

static VKAPI_ATTR VkResult VKAPI_CALL layer_QueueBindSparse(VkQueue queue, uint32_t count, const VkBindSparseInfo *info, VkFence fence)
{
    struct device_entry *e = find_device(key_of(queue));
    uint64_t binds = 0, start, took;
    VkResult res;
    for (uint32_t i = 0; i < count; i++)
    {
        for (uint32_t j = 0; j < info[i].bufferBindCount; j++) binds += info[i].pBufferBinds[j].bindCount;
        for (uint32_t j = 0; j < info[i].imageOpaqueBindCount; j++) binds += info[i].pImageOpaqueBinds[j].bindCount;
        for (uint32_t j = 0; j < info[i].imageBindCount; j++) binds += info[i].pImageBinds[j].bindCount;
    }
    start = now_ns();
    res = e->next_bind_sparse(queue, count, info, fence);
    took = now_ns() - start;
    pthread_mutex_lock(&stats_lock);
    stats.bind_calls++; stats.binds += binds; stats.bind_ns += took;
    note_queue(queue, 0, binds ? binds : 1);
    if (took > stats.bind_max_ns) stats.bind_max_ns = took;
    pthread_mutex_unlock(&stats_lock);
    return res;
}

static VKAPI_ATTR VkResult VKAPI_CALL layer_AllocateMemory(VkDevice device, const VkMemoryAllocateInfo *info, const VkAllocationCallbacks *alloc, VkDeviceMemory *out)
{
    struct device_entry *e = find_device(key_of(device));
    uint64_t start = now_ns(), took;
    VkResult res = e->next_allocate(device, info, alloc, out);
    took = now_ns() - start;
    pthread_mutex_lock(&stats_lock);
    stats.alloc_calls++; stats.alloc_bytes += info->allocationSize; stats.alloc_ns += took;
    if (took > stats.alloc_max_ns) stats.alloc_max_ns = took;
    if (res != VK_SUCCESS) stats.alloc_failures++;
    pthread_mutex_unlock(&stats_lock);
    return res;
}

static void note_submit(VkQueue queue, uint64_t took)
{
    pthread_mutex_lock(&stats_lock);
    note_queue(queue, 1, 0);
    stats.submit_calls++;
    if (took > stats.submit_max_ns) stats.submit_max_ns = took;
    pthread_mutex_unlock(&stats_lock);
}

static VKAPI_ATTR VkResult VKAPI_CALL layer_QueueSubmit(VkQueue queue, uint32_t count, const VkSubmitInfo *info, VkFence fence)
{
    struct device_entry *e = find_device(key_of(queue));
    uint64_t start = now_ns();
    VkResult res = e->next_submit(queue, count, info, fence);
    note_submit(queue, now_ns() - start);
    return res;
}

static VKAPI_ATTR VkResult VKAPI_CALL layer_QueueSubmit2(VkQueue queue, uint32_t count, const VkSubmitInfo2 *info, VkFence fence)
{
    struct device_entry *e = find_device(key_of(queue));
    uint64_t start = now_ns();
    VkResult res = (e->next_submit2 ? e->next_submit2 : e->next_submit2_khr)(queue, count, info, fence);
    note_submit(queue, now_ns() - start);
    return res;
}

static VKAPI_ATTR VkResult VKAPI_CALL layer_QueuePresentKHR(VkQueue queue, const VkPresentInfoKHR *info)
{
    struct device_entry *e = find_device(key_of(queue));
    VkResult res = e->next_present(queue, info);
    uint64_t now = now_ns();
    pthread_mutex_lock(&stats_lock);
    stats.presents++;
    if (stats.last_present_ns && now - stats.last_present_ns > stats.frame_max_ns) stats.frame_max_ns = now - stats.last_present_ns;
    stats.last_present_ns = now;
    pthread_mutex_unlock(&stats_lock);
    return res;
}

EXPORT VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL budget_GetDeviceProcAddr(VkDevice device, const char *name)
{
    struct device_entry *e;
    if (!strcmp(name, "vkGetDeviceProcAddr")) return (PFN_vkVoidFunction)budget_GetDeviceProcAddr;
    if (!strcmp(name, "vkDestroyDevice")) return (PFN_vkVoidFunction)layer_DestroyDevice;
    e = device ? find_device(key_of(device)) : NULL;
    if (!e) return NULL;
    if (getenv("MH_VK_STATS"))
    {
        PFN_vkVoidFunction next = e->next_gdpa(device, name);
        if (!next) return NULL;
        if (!strcmp(name, "vkQueueBindSparse")) return (PFN_vkVoidFunction)layer_QueueBindSparse;
        if (!strcmp(name, "vkAllocateMemory")) return (PFN_vkVoidFunction)layer_AllocateMemory;
        if (!strcmp(name, "vkQueueSubmit")) return (PFN_vkVoidFunction)layer_QueueSubmit;
        if (!strcmp(name, "vkQueueSubmit2") || !strcmp(name, "vkQueueSubmit2KHR")) return (PFN_vkVoidFunction)layer_QueueSubmit2;
        if (!strcmp(name, "vkQueuePresentKHR")) return (PFN_vkVoidFunction)layer_QueuePresentKHR;
        if (!strcmp(name, "vkGetDeviceQueue")) return (PFN_vkVoidFunction)layer_GetDeviceQueue;
        if (!strcmp(name, "vkGetDeviceQueue2")) return (PFN_vkVoidFunction)layer_GetDeviceQueue2;
        return next;
    }
    return e->next_gdpa(device, name);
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
