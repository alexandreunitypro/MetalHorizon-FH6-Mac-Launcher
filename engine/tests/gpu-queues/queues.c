#include <dlfcn.h>
#include <stdio.h>
#include <vulkan/vulkan.h>
int main(int argc, char **argv)
{
    void *lib = dlopen(argv[1], RTLD_NOW); if (!lib) { printf("no loader\n"); return 1; }
    PFN_vkGetInstanceProcAddr gipa = (PFN_vkGetInstanceProcAddr)dlsym(lib, "vkGetInstanceProcAddr");
    PFN_vkCreateInstance create = (PFN_vkCreateInstance)gipa(NULL, "vkCreateInstance");
    const char *exts[] = { "VK_KHR_portability_enumeration" };
    VkApplicationInfo app = { VK_STRUCTURE_TYPE_APPLICATION_INFO, NULL, "q", 1, "q", 1, VK_API_VERSION_1_3 };
    VkInstanceCreateInfo ci = { VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, NULL, VK_INSTANCE_CREATE_ENUMERATE_PORTABILITY_BIT_KHR, &app, 0, NULL, 1, exts };
    VkInstance inst; VkResult r = create(&ci, NULL, &inst); if (r) { printf("instance %d\n", r); return 1; }
    PFN_vkEnumeratePhysicalDevices en = (PFN_vkEnumeratePhysicalDevices)gipa(inst, "vkEnumeratePhysicalDevices");
    PFN_vkGetPhysicalDeviceQueueFamilyProperties qf = (PFN_vkGetPhysicalDeviceQueueFamilyProperties)gipa(inst, "vkGetPhysicalDeviceQueueFamilyProperties");
    PFN_vkGetPhysicalDeviceProperties pp = (PFN_vkGetPhysicalDeviceProperties)gipa(inst, "vkGetPhysicalDeviceProperties");
    uint32_t n = 4; VkPhysicalDevice pd[4]; en(inst, &n, pd);
    for (uint32_t d = 0; d < n; d++)
    {
        VkPhysicalDeviceProperties p; pp(pd[d], &p); printf("device %s\n", p.deviceName);
        uint32_t c = 16; VkQueueFamilyProperties f[16]; qf(pd[d], &c, f);
        for (uint32_t i = 0; i < c; i++)
            printf("  queue family %u: %u queue(s), flags%s%s%s%s\n", i, f[i].queueCount,
                   f[i].queueFlags & VK_QUEUE_GRAPHICS_BIT ? " graphics" : "", f[i].queueFlags & VK_QUEUE_COMPUTE_BIT ? " compute" : "",
                   f[i].queueFlags & VK_QUEUE_TRANSFER_BIT ? " transfer" : "", f[i].queueFlags & VK_QUEUE_SPARSE_BINDING_BIT ? " sparse" : "");
    }
    return 0;
}
