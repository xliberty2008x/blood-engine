#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <webgpu/wgpu.h>
#include "live.h"
#include "shader.h"

static void problem(const char *code, const char *at, const char *message) {
    fprintf(stderr, "{\"code\":\"%s\",\"at\":\"%s\",\"message\":\"%s\"}\n", code, at, message);
    exit(1);
}

static void adapter_ready(WGPURequestAdapterStatus status, WGPUAdapter adapter,
                          WGPUStringView msg, void *out, void *unused) {
    if (status == WGPURequestAdapterStatus_Success) *(WGPUAdapter *)out = adapter;
}

static void device_ready(WGPURequestDeviceStatus status, WGPUDevice device,
                         WGPUStringView msg, void *out, void *unused) {
    if (status == WGPURequestDeviceStatus_Success) *(WGPUDevice *)out = device;
}

static void gpu_error(WGPUDevice const *device, WGPUErrorType type,
                      WGPUStringView msg, void *data, void *unused) {
    fprintf(stderr, "%.*s\n", (int)msg.length, msg.data);
    problem("webgpu", "device", "Перевірте опис конвеєра та версію wgpu-native.");
}

static void device_lost(WGPUDevice const *device, WGPUDeviceLostReason reason,
                        WGPUStringView msg, void *data, void *unused) {
    if (reason != WGPUDeviceLostReason_Destroyed)
        problem("device_lost", "device", "Перевірте драйвер і повторіть запуск.");
}

static WGPUDevice open_device(void) {
#ifdef __APPLE__
    const WGPUInstanceBackend backend = WGPUInstanceBackend_Metal;
#else
    const WGPUInstanceBackend backend = WGPUInstanceBackend_Vulkan;
#endif
    WGPUInstanceExtras extras = {.chain.sType = (WGPUSType)WGPUSType_InstanceExtras, .backends = backend};
    WGPUInstance instance = wgpuCreateInstance(&(WGPUInstanceDescriptor){.nextInChain = &extras.chain});
    WGPUAdapter adapter = NULL;
    if (instance) wgpuInstanceRequestAdapter(instance, NULL, (WGPURequestAdapterCallbackInfo){
        .mode = WGPUCallbackMode_AllowSpontaneous, .callback = adapter_ready, .userdata1 = &adapter});
    if (!adapter) problem("no_adapter", "adapter",
        "Немає пристрою. У Linux встановіть mesa-vulkan-drivers і виберіть lavapipe, на Mac перевірте Metal.");
    WGPUAdapterInfo info = WGPU_ADAPTER_INFO_INIT;
    if (wgpuAdapterGetInfo(adapter, &info) == WGPUStatus_Success) {
        printf("adapter=%.*s %.*s\n", (int)info.device.length, info.device.data,
               (int)info.description.length, info.description.data);
        wgpuAdapterInfoFreeMembers(info);
    }
    WGPUDevice device = NULL;
    WGPUDeviceDescriptor desc = WGPU_DEVICE_DESCRIPTOR_INIT;
    desc.uncapturedErrorCallbackInfo.callback = gpu_error;
    desc.deviceLostCallbackInfo.callback = device_lost;
    desc.deviceLostCallbackInfo.mode = WGPUCallbackMode_AllowSpontaneous;
    wgpuAdapterRequestDevice(adapter, &desc, (WGPURequestDeviceCallbackInfo){
        .mode = WGPUCallbackMode_AllowSpontaneous, .callback = device_ready, .userdata1 = &device});
    if (!device) problem("no_device", "device", "Перевірте драйвер Vulkan або Metal.");
    wgpuAdapterRelease(adapter);
    wgpuInstanceRelease(instance);
    return device;
}

static WGPURenderPipeline pipeline(WGPUDevice device, WGPUPipelineLayout layout, bool color) {
    WGPUShaderSourceWGSL src = WGPU_SHADER_SOURCE_WGSL_INIT;
    src.code = (WGPUStringView){wgsl, sizeof wgsl - 1};
    WGPUShaderModule shader = wgpuDeviceCreateShaderModule(device,
        &(WGPUShaderModuleDescriptor){.nextInChain = &src.chain});
    WGPUVertexAttribute attrs[] = {
        {NULL, WGPUVertexFormat_Float32x3, 0, 0}, {NULL, WGPUVertexFormat_Float32x3, 0, 1},
        {NULL, WGPUVertexFormat_Float32x4, 0, 2}, {NULL, WGPUVertexFormat_Float32x4, 16, 3},
        {NULL, WGPUVertexFormat_Float32x4, 32, 4}, {NULL, WGPUVertexFormat_Float32x3, 0, 5}
    };
    WGPUVertexBufferLayout buffers[] = {
        {.stepMode = WGPUVertexStepMode_Vertex, .arrayStride = 12, .attributeCount = 1, .attributes = attrs},
        {.stepMode = WGPUVertexStepMode_Vertex, .arrayStride = 12, .attributeCount = 1, .attributes = attrs+1},
        {.stepMode = WGPUVertexStepMode_Instance, .arrayStride = 48, .attributeCount = 3, .attributes = attrs+2},
        {.stepMode = WGPUVertexStepMode_Instance, .arrayStride = 12, .attributeCount = 1, .attributes = attrs+5}
    };
    WGPUColorTargetState target = WGPU_COLOR_TARGET_STATE_INIT;
    target.format = WGPUTextureFormat_RGBA8Unorm;
    WGPUFragmentState fs = {.module = shader, .entryPoint = {"fs", 2}, .targetCount = 1, .targets = &target};
    WGPUDepthStencilState depth = WGPU_DEPTH_STENCIL_STATE_INIT;
    depth.format = WGPUTextureFormat_Depth32Float;
    depth.depthWriteEnabled = WGPUOptionalBool_True;
    depth.depthCompare = WGPUCompareFunction_Less;
    WGPURenderPipelineDescriptor desc = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    desc.layout = layout;
    desc.vertex = (WGPUVertexState){.module = shader, .entryPoint = {"vs", 2},
                                    .bufferCount = 4, .buffers = buffers};
    desc.primitive = (WGPUPrimitiveState){.topology = WGPUPrimitiveTopology_TriangleList,
        .frontFace = WGPUFrontFace_CCW, .cullMode = WGPUCullMode_Back};
    desc.fragment = color ? &fs : NULL;
    desc.depthStencil = &depth;
    desc.multisample.count = color ? 4 : 1;
    WGPURenderPipeline result = wgpuDeviceCreateRenderPipeline(device, &desc);
    wgpuShaderModuleRelease(shader);
    return result;
}

static WGPUBuffer buffer(WGPUDevice device, WGPUBufferUsage usage, size_t size, bool mapped) {
    return wgpuDeviceCreateBuffer(device, &(WGPUBufferDescriptor){
        .usage = usage, .size = size, .mappedAtCreation = mapped});
}

static WGPUTexture texture(WGPUDevice device, WGPUExtent3D size, WGPUTextureFormat format, int samples) {
    return wgpuDeviceCreateTexture(device, &(WGPUTextureDescriptor){
        .usage = WGPUTextureUsage_RenderAttachment | (samples == 1 ? WGPUTextureUsage_CopySrc : 0),
        .dimension = WGPUTextureDimension_2D, .size = size, .format = format,
        .mipLevelCount = 1, .sampleCount = samples});
}

typedef struct {
    WGPUBuffer buffers[5]; // xyz, normals, affine rows, RGB, indices
    uint32_t count;
    WGPUBindGroup view;
} Scene;

static Scene upload(WGPUDevice device, WGPUBindGroupLayout layout, WGPUBuffer camera) {
    Scene scene;
    uint32_t n[5];
    void *data[5];
    if (!live_sizes(n, 5)) problem("geometry", "sizes", "Перевірте довжини масивів сцени.");
    for (int i = 0; i < 5; i++) {
        WGPUBufferUsage usage = i == 4 ? WGPUBufferUsage_Index : WGPUBufferUsage_Vertex;
        scene.buffers[i] = buffer(device, usage, n[i]*4, true);
        data[i] = wgpuBufferGetMappedRange(scene.buffers[i], 0, n[i]*4);
        if (!data[i]) problem("memory", "buffers", "Перевірте доступну пам’ять пристрою.");
    }
    if (!live_geometry(data[0], n[0], data[1], n[1], data[2], n[2], data[3], n[3], data[4], n[4]))
        problem("length", "geometry", "Звірте розміри з VERTICES, INDICES та INSTANCES.");
    for (int i = 0; i < 5; i++) wgpuBufferUnmap(scene.buffers[i]);
    scene.count = n[4];
    WGPUBindGroupEntry entry = {.binding = 0, .buffer = camera, .size = 48};
    scene.view = wgpuDeviceCreateBindGroup(device, &(WGPUBindGroupDescriptor){
        .layout = layout, .entryCount = 1, .entries = &entry});
    return scene;
}

static void draw(WGPUDevice device, WGPUQueue queue, Scene scene, WGPURenderPipeline pipeline,
                 WGPUTextureView depth, WGPUTextureView color, WGPUTextureView resolved) {
    WGPUCommandEncoder encoder = wgpuDeviceCreateCommandEncoder(device, NULL);
    WGPURenderPassColorAttachment rgba = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    rgba.view = color;
    rgba.resolveTarget = resolved;
    rgba.loadOp = WGPULoadOp_Clear;
    rgba.storeOp = WGPUStoreOp_Discard;
    rgba.clearValue = (WGPUColor){0.035, 0.06, 0.11, 1};
    WGPURenderPassDepthStencilAttachment z = WGPU_RENDER_PASS_DEPTH_STENCIL_ATTACHMENT_INIT;
    z.view = depth;
    z.depthLoadOp = WGPULoadOp_Clear;
    z.depthClearValue = 1;
    z.depthStoreOp = color ? WGPUStoreOp_Discard : WGPUStoreOp_Store;
    WGPURenderPassEncoder pass = wgpuCommandEncoderBeginRenderPass(encoder, &(WGPURenderPassDescriptor){
        .colorAttachmentCount = color ? 1 : 0, .colorAttachments = color ? &rgba : NULL,
        .depthStencilAttachment = &z});
    wgpuRenderPassEncoderSetPipeline(pass, pipeline);
    wgpuRenderPassEncoderSetBindGroup(pass, 0, scene.view, 0, NULL);
    for (int i = 0; i < 4; i++)
        wgpuRenderPassEncoderSetVertexBuffer(pass, i, scene.buffers[i], 0, WGPU_WHOLE_SIZE);
    wgpuRenderPassEncoderSetIndexBuffer(pass, scene.buffers[4], WGPUIndexFormat_Uint32, 0, WGPU_WHOLE_SIZE);
    wgpuRenderPassEncoderDrawIndexed(pass, 6, 1, 0, 0, 0);
    wgpuRenderPassEncoderDrawIndexed(pass, 36, 3, 0, 0, 1);
    wgpuRenderPassEncoderDrawIndexed(pass, scene.count - 36, 1, 36, 0, 4);
    wgpuRenderPassEncoderEnd(pass);
    wgpuRenderPassEncoderRelease(pass);
    WGPUCommandBuffer commands = wgpuCommandEncoderFinish(encoder, NULL);
    wgpuQueueSubmit(queue, 1, &commands);
    wgpuCommandBufferRelease(commands);
    wgpuCommandEncoderRelease(encoder);
    wgpuDevicePoll(device, true, NULL);
}

static void mapped(WGPUMapAsyncStatus status, WGPUStringView msg, void *out, void *unused) {
    *(bool *)out = status == WGPUMapAsyncStatus_Success;
}

// Both supported widths are multiples of 64, so both planes have 256-byte aligned rows.
static void save(WGPUDevice device, WGPUQueue queue, WGPUTexture image, WGPUExtent3D size, bool depth) {
    size_t pixels = (size_t)size.width * size.height;
    WGPUBuffer dst = buffer(device, WGPUBufferUsage_MapRead | WGPUBufferUsage_CopyDst, pixels*4, false);
    WGPUCommandEncoder encoder = wgpuDeviceCreateCommandEncoder(device, NULL);
    wgpuCommandEncoderCopyTextureToBuffer(encoder, &(WGPUTexelCopyTextureInfo){
        .texture = image, .aspect = depth ? WGPUTextureAspect_DepthOnly : WGPUTextureAspect_All},
        &(WGPUTexelCopyBufferInfo){.buffer = dst, .layout = {.bytesPerRow = size.width*4,
        .rowsPerImage = size.height}}, &size);
    WGPUCommandBuffer commands = wgpuCommandEncoderFinish(encoder, NULL);
    wgpuQueueSubmit(queue, 1, &commands);
    wgpuCommandBufferRelease(commands);
    wgpuCommandEncoderRelease(encoder);
    bool ok = false;
    wgpuBufferMapAsync(dst, WGPUMapMode_Read, 0, pixels*4, (WGPUBufferMapCallbackInfo){
        .mode = WGPUCallbackMode_AllowSpontaneous, .callback = mapped, .userdata1 = &ok});
    wgpuDevicePoll(device, true, NULL);
    if (!ok) problem("readback", "map", "Перевірте пам’ять пристрою та повторіть.");
    const uint8_t *data = wgpuBufferGetConstMappedRange(dst, 0, pixels*4);
    const char *name = depth ? "depth.f32" : "frame.ppm";
    FILE *file = fopen(name, "wb");
    if (!file) problem("write", name, "Перевірте права на запис у .work/live.");
    if (depth) {
        fwrite(data, 4, pixels, file);
    } else {
        fprintf(file, "P6\n%u %u\n255\n", size.width, size.height);
        for (size_t i = 0; i < pixels; i++) fwrite(data+4*i, 1, 3, file);
    }
    if (ferror(file) || fclose(file)) problem("write", name, "Перевірте вільне місце на диску.");
    wgpuBufferUnmap(dst);
    wgpuBufferRelease(dst);
}

static double ms(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return 1000.0*t.tv_sec + t.tv_nsec/1e6;
}

static int compare(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    return (x > y) - (x < y);
}

int main(int argc, char **argv) {
    char *end;
    long frames = argc > 1 ? strtol(argv[1], &end, 10) : 1;
    if ((argc > 1 && (*end || frames < 1 || frames > UINT32_MAX)) ||
        argc > 3 || (argc == 3 && strcmp(argv[2], "hd")))
        problem("arguments", "frames", "Вкажіть кількість кадрів, наприклад ./run.sh 300 hd.");
    WGPUExtent3D size = argc == 3 ? (WGPUExtent3D){1920,1080,1} : (WGPUExtent3D){384,216,1};
    WGPUDevice device = open_device();
    WGPUQueue queue = wgpuDeviceGetQueue(device);
    WGPUBindGroupLayoutEntry binding = {.binding = 0, .visibility = WGPUShaderStage_Vertex,
        .buffer = {.type = WGPUBufferBindingType_Uniform, .minBindingSize = 48}};
    WGPUBindGroupLayout group = wgpuDeviceCreateBindGroupLayout(device, &(WGPUBindGroupLayoutDescriptor){
        .entryCount = 1, .entries = &binding});
    WGPUPipelineLayout layout = wgpuDeviceCreatePipelineLayout(device, &(WGPUPipelineLayoutDescriptor){
        .bindGroupLayoutCount = 1, .bindGroupLayouts = &group});
    WGPURenderPipeline render = pipeline(device, layout, true);
    WGPURenderPipeline measure = pipeline(device, layout, false);
    WGPUBuffer camera = buffer(device, WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst, 48, false);
    Scene scene = upload(device, group, camera);
    WGPUTexture color = texture(device, size, WGPUTextureFormat_RGBA8Unorm, 4);
    WGPUTexture depth = texture(device, size, WGPUTextureFormat_Depth32Float, 4);
    WGPUTexture resolved = texture(device, size, WGPUTextureFormat_RGBA8Unorm, 1);
    WGPUTexture center = texture(device, size, WGPUTextureFormat_Depth32Float, 1);
    WGPUTextureView c = wgpuTextureCreateView(color, NULL), z = wgpuTextureCreateView(depth, NULL);
    WGPUTextureView r = wgpuTextureCreateView(resolved, NULL), d = wgpuTextureCreateView(center, NULL);

    double *times = calloc(frames, sizeof(double));
    if (!times) problem("memory", "frames", "Зменште кількість кадрів.");
    for (long i = -1; i < frames; i++) {
        double start = ms();
        float view[12];
        if (!live_camera(i < 0 ? 0 : i/60.0f, view, 12))
            problem("camera", "time", "Передайте скінченний час у секундах і матрицю 3×4.");
        wgpuQueueWriteBuffer(queue, camera, 0, view, sizeof view);
        draw(device, queue, scene, render, z, c, r);
        if (i >= 0) times[i] = ms() - start;
    }
    qsort(times, frames, sizeof(double), compare);
    double median = (times[(frames-1)/2] + times[frames/2])/2;
    printf("%ux%u frames=%ld warmup=1 median_ms=%.3f p95_ms=%.3f\n",
           size.width, size.height, frames, median, times[(95*frames-1)/100]);
    free(times);
    draw(device, queue, scene, measure, d, NULL, NULL);
    save(device, queue, resolved, size, false);
    save(device, queue, center, size, true);

    wgpuTextureViewRelease(c); wgpuTextureViewRelease(z);
    wgpuTextureViewRelease(r); wgpuTextureViewRelease(d);
    wgpuTextureRelease(color); wgpuTextureRelease(depth);
    wgpuTextureRelease(resolved); wgpuTextureRelease(center);
    wgpuBindGroupRelease(scene.view); wgpuBufferRelease(camera);
    for (int i = 0; i < 5; i++) wgpuBufferRelease(scene.buffers[i]);
    wgpuRenderPipelineRelease(render); wgpuRenderPipelineRelease(measure);
    wgpuPipelineLayoutRelease(layout); wgpuBindGroupLayoutRelease(group);
    wgpuQueueRelease(queue); wgpuDeviceRelease(device);
    return 0;
}
