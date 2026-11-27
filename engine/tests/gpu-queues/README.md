# GPU queues (engine/patches-kosmickrisp/0001, research, off)

- `queues.c` (macOS): the queue families a Vulkan driver offers. KosmicKrisp: 1 queue; with HB_KK_QUEUES=4, 4.
- `qtest.c` (x86-64, under the native engine with `runq.sh <log> <driver folder>`): a 4 MB upload on a D3D12 copy
  queue while the direct queue copies 40 GB. 1 queue: 361-570 ms. 4 queues: 0.3-1.8 ms (41.6 ms the first time).
- `present.c`: 120 frames cleared and presented in a window: 120 of 120 with 1 and with 4 queues.
- `qmap.c`: which Vulkan queue each D3D12 queue gets. vkd3d-proton takes 4 queues of a family and hands them out in
  creation order (DCCKK -> q0.2 q0.3 q0.0 q0.1 q0.2: the 5th shares the 1st). With HB_KK_QUEUE_FAMILIES=1:
  q0.0 q1.2 q1.3 q2.0 q2.1 (copy queues on the transfer family).
- `qtestx.c <order>`: the upload test with any queue layout. With families: mostly 0.2-0.7 ms, some rounds ~400 ms.
- `shadertest.c <order> <iterations>`: the upload behind a compute shader that fills the GPU: 609-620 ms with
  families too, the same as one queue. Separate queues do not get the GPU while shaders fill it; off.
