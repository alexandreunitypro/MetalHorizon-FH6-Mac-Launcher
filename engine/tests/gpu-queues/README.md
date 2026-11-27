# GPU queues (engine/patches-kosmickrisp/0001)

- `queues.c` (macOS): the queue families a Vulkan driver offers. KosmicKrisp: 1 queue; with HB_KK_QUEUES=4, 4.
- `qtest.c` (x86-64, under the native engine with `runq.sh <log> <driver folder>`): a 4 MB upload on a D3D12 copy
  queue while the direct queue copies 40 GB. 1 queue: 361-570 ms. 4 queues: 0.3-1.8 ms (41.6 ms the first time).
- `present.c`: 120 frames cleared and presented in a window: 120 of 120 with 1 and with 4 queues.
