// Meshes that bend with a skeleton. For every frame rig finds the place in each clip and makes the matrices,
// each body has its own slot for them in one uniform buffer.
static void pose(const Body *b, uint64_t key, uint64_t next, float share) {
    uint64_t n = b->sizes[1];
    if (rig_pose(b->parents, n, b->bind, 12*n, b->keys, 10*n*b->sizes[2], key, next, share, b->world, 12*n, b->matrices, 12*n) != 1)
        problem("pose", "bodies", "У ключах і батьках: батько перед дитиною, кватерніон довжиною 1, масштаб 1.");
}

static void move_bodies(WGPUQueue queue, Bodies bodies, double seconds) {
    for (size_t i = 0; i < bodies.count; i++) {
        const Body *b = bodies.list + i;
        uint64_t keys[2];
        float share;
        rig_cycle(b->ticks, b->sizes[2], b->sizes[3] + (uint64_t)llround(seconds*1e6), keys, 2, &share, 1);
        pose(b, keys[0], keys[1], share);
        wgpuQueueWriteBuffer(queue, bodies.slots, i*SLOT, b->matrices, 48*b->sizes[1]);
    }
}

static Bodies load_bodies(WGPUDevice device, WGPUBindGroupLayout layout, const uint8_t *bytes, size_t size, size_t count) {
    Bodies bodies = {.count = count, .list = calloc(count, sizeof(Body))};
    if (!bodies.list) problem("memory", "bodies", "Перевірте доступну пам’ять.");
    for (size_t i = 0; i < count; i++) {
        Body *b = bodies.list + i;
        uint64_t *n = b->sizes;
        bool ok = live_body(bytes, size, i, n, 4, NULL, 0, NULL, 0, NULL, 0, NULL, 0);
        size_t keys = 10*n[1]*n[2];
        b->parents = malloc(4*n[1]);
        b->ticks = malloc(8*n[2]);
        b->bind = malloc(4*(36*n[1] + keys));
        if (!ok || !b->parents || !b->ticks || !b->bind) problem("memory", "bodies", "Перевірте доступну пам’ять.");
        b->world = b->bind + 12*n[1];
        b->matrices = b->world + 12*n[1];
        b->keys = b->matrices + 12*n[1];
        if (!live_body(bytes, size, i, n, 4, b->parents, n[1], b->bind, 12*n[1], b->ticks, n[2], b->keys, keys))
            problem("length", "bodies", "Звірте довжини буферів з описом сцени.");
        // A bad key has to stop the program now, not when its time comes.
        for (uint64_t k = 0; k < n[2]; k++) pose(b, k, k, 0);
    }
    bodies.slots = buffer(device, WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst, count*SLOT, false);
    bodies.group = wgpuDeviceCreateBindGroup(device, &(WGPUBindGroupDescriptor){.layout = layout, .entryCount = 1,
        .entries = &(WGPUBindGroupEntry){.binding = 0, .buffer = bodies.slots, .size = SLOT}});
    return bodies;
}

static void free_bodies(Bodies bodies) {
    for (size_t i = 0; i < bodies.count; i++) {
        free(bodies.list[i].parents); free(bodies.list[i].ticks); free(bodies.list[i].bind);
    }
    free(bodies.list);
    wgpuBindGroupRelease(bodies.group); wgpuBufferRelease(bodies.slots);
}

// bent.f32: what the vertex stage made of every vertex of the scene with the matrices of each body, place and
// normal. The stage cannot write numbers itself, so each vertex paints them on a pixel of its own.
static void save_bent(WGPUDevice device, WGPUQueue queue, Scene scene, WGPUPipelineLayout layout) {
    const WGPUExtent3D size = {256, 256, 1};
    const WGPUBuffer streams[] = {scene.buffers[0], scene.buffers[1], scene.buffers[8], scene.buffers[9]};
    WGPUShaderModule shader = program(device);
    WGPUVertexAttribute attrs[] = {
        {NULL, WGPUVertexFormat_Float32x3, 0, 0}, {NULL, WGPUVertexFormat_Float32x3, 0, 1},
        {NULL, WGPUVertexFormat_Float32x4, 0, 7}, {NULL, WGPUVertexFormat_Uint32x4, 0, 8}};
    WGPUVertexBufferLayout buffers[4];
    WGPUColorTargetState targets[2];
    WGPURenderPassColorAttachment colors[2];
    WGPUTexture images[2];
    for (int i = 0; i < 4; i++)
        buffers[i] = (WGPUVertexBufferLayout){.stepMode = WGPUVertexStepMode_Vertex, .arrayStride = i < 2 ? 12 : 16,
                                              .attributeCount = 1, .attributes = attrs+i};
    for (int i = 0; i < 2; i++) {
        targets[i] = (WGPUColorTargetState)WGPU_COLOR_TARGET_STATE_INIT;
        targets[i].format = WGPUTextureFormat_RGBA32Float;
        images[i] = texture(device, size, targets[i].format, 1);
        colors[i] = (WGPURenderPassColorAttachment)WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
        colors[i].view = wgpuTextureCreateView(images[i], NULL);
        colors[i].loadOp = WGPULoadOp_Clear;
        colors[i].storeOp = WGPUStoreOp_Store;
    }
    WGPURenderPipelineDescriptor desc = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    desc.layout = layout;
    desc.vertex = (WGPUVertexState){.module = shader, .entryPoint = {"vs_mark", WGPU_STRLEN}, .bufferCount = 4, .buffers = buffers};
    desc.primitive.topology = WGPUPrimitiveTopology_PointList;
    desc.fragment = &(WGPUFragmentState){.module = shader, .entryPoint = {"fs_mark", WGPU_STRLEN}, .targetCount = 2, .targets = targets};
    WGPURenderPipeline marks = wgpuDeviceCreateRenderPipeline(device, &desc);
    FILE *file = fopen("bent.f32", "wb");
    if (!file) problem("write", "bent.f32", "Перевірте права на запис у .work/live.");
    uint64_t vertices = wgpuBufferGetSize(scene.buffers[0])/12;
    for (uint32_t i = 0, slot = 0; i < scene.bodies.count; i++, slot += SLOT)
        for (uint64_t first = 0; first < vertices; first += 65536) {
            uint32_t count = vertices - first < 65536 ? vertices - first : 65536;
            WGPUCommandEncoder encoder = wgpuDeviceCreateCommandEncoder(device, NULL);
            WGPURenderPassEncoder pass = wgpuCommandEncoderBeginRenderPass(encoder, &(WGPURenderPassDescriptor){
                .colorAttachmentCount = 2, .colorAttachments = colors});
            wgpuRenderPassEncoderSetPipeline(pass, marks);
            wgpuRenderPassEncoderSetBindGroup(pass, 0, scene.view, 0, NULL);
            wgpuRenderPassEncoderSetBindGroup(pass, 1, scene.bodies.group, 1, &slot);
            for (int k = 0; k < 4; k++) wgpuRenderPassEncoderSetVertexBuffer(pass, k, streams[k], 0, WGPU_WHOLE_SIZE);
            wgpuRenderPassEncoderDraw(pass, count, 1, first, 0);
            wgpuRenderPassEncoderEnd(pass);
            wgpuRenderPassEncoderRelease(pass);
            WGPUCommandBuffer commands = wgpuCommandEncoderFinish(encoder, NULL);
            wgpuQueueSubmit(queue, 1, &commands);
            wgpuCommandBufferRelease(commands);
            wgpuCommandEncoderRelease(encoder);
            uint8_t *at = pixels(device, queue, images[0], size, 16, false), *normal = pixels(device, queue, images[1], size, 16, false);
            for (uint32_t v = 0; v < count; v++) {
                fwrite(at + 16*v, 4, 3, file);
                fwrite(normal + 16*v, 4, 3, file);
            }
            free(at); free(normal);
        }
    if (ferror(file) || fclose(file)) problem("write", "bent.f32", "Перевірте вільне місце на диску.");
    for (int i = 0; i < 2; i++) { wgpuTextureViewRelease(colors[i].view); wgpuTextureRelease(images[i]); }
    wgpuRenderPipelineRelease(marks);
    wgpuShaderModuleRelease(shader);
}
