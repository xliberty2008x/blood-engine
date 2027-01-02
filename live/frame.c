#ifndef __APPLE__
#define _POSIX_C_SOURCE 200809L
#endif
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <webgpu/wgpu.h>
#include "live.h"
#include "rig.h"
#ifdef __APPLE__
#import <AppKit/AppKit.h>
#import <QuartzCore/CAMetalLayer.h>
#endif

static const char wgsl[] = {
#embed "light.wgsl"
,
#embed "shadow.wgsl"
,
#embed "mirror.wgsl"
,
#embed "frame.wgsl"
,
#embed "skin.wgsl"
,
#embed "marks.wgsl"
};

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

static WGPUDevice open_device(void *layer, WGPUSurface *surface) {
#ifdef __APPLE__
    const WGPUInstanceBackend backend = WGPUInstanceBackend_Metal;
#else
    const WGPUInstanceBackend backend = WGPUInstanceBackend_Vulkan;
#endif
    WGPUInstanceExtras extras = {.chain.sType = (WGPUSType)WGPUSType_InstanceExtras, .backends = backend};
    WGPUInstance instance = wgpuCreateInstance(&(WGPUInstanceDescriptor){.nextInChain = &extras.chain});
    WGPURequestAdapterOptions options = WGPU_REQUEST_ADAPTER_OPTIONS_INIT;
    if (instance && layer) {
        WGPUSurfaceSourceMetalLayer source = WGPU_SURFACE_SOURCE_METAL_LAYER_INIT;
        source.layer = layer;
        *surface = wgpuInstanceCreateSurface(instance, &(WGPUSurfaceDescriptor){.nextInChain = &source.chain});
        if (!*surface) problem("surface", "window", "Перевірте сумісність дисплея з Metal.");
        options.compatibleSurface = *surface;
    }
    WGPUAdapter adapter = NULL;
    if (instance) wgpuInstanceRequestAdapter(instance, &options, (WGPURequestAdapterCallbackInfo){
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

static WGPUShaderModule program(WGPUDevice device) {
    WGPUShaderSourceWGSL src = WGPU_SHADER_SOURCE_WGSL_INIT;
    src.code = (WGPUStringView){wgsl, sizeof wgsl};
    return wgpuDeviceCreateShaderModule(device, &(WGPUShaderModuleDescriptor){.nextInChain = &src.chain});
}

// Two pipelines make one picture: the first draws meshes that stand, the second those that bend with a skeleton.
typedef struct { WGPURenderPipeline still, bent; } Pipelines;

// Every pass but the measuring ones has four samples. Those read a single centre sample.
static WGPURenderPipeline pipeline(WGPUDevice device, WGPUPipelineLayout layout, WGPUTextureFormat color, bool bent) {
    bool linear = color == WGPUTextureFormat_RGBA32Float;
    WGPUShaderModule shader = program(device);
    WGPUVertexAttribute attrs[] = {
        {NULL, WGPUVertexFormat_Float32x3, 0, 0}, {NULL, WGPUVertexFormat_Float32x3, 0, 1},
        {NULL, WGPUVertexFormat_Float32x4, 0, 2}, {NULL, WGPUVertexFormat_Float32x4, 16, 3},
        {NULL, WGPUVertexFormat_Float32x4, 32, 4}, {NULL, WGPUVertexFormat_Float32x3, 0, 5},
        {NULL, WGPUVertexFormat_Float32x3, 0, 6},
        {NULL, WGPUVertexFormat_Float32x4, 0, 7}, {NULL, WGPUVertexFormat_Uint32x4, 0, 8}
    };
    WGPUVertexBufferLayout buffers[] = {
        {.stepMode = WGPUVertexStepMode_Vertex, .arrayStride = 12, .attributeCount = 1, .attributes = attrs},
        {.stepMode = WGPUVertexStepMode_Vertex, .arrayStride = 12, .attributeCount = 1, .attributes = attrs+1},
        {.stepMode = WGPUVertexStepMode_Instance, .arrayStride = 48, .attributeCount = 3, .attributes = attrs+2},
        {.stepMode = WGPUVertexStepMode_Instance, .arrayStride = 12, .attributeCount = 1, .attributes = attrs+5},
        {.stepMode = WGPUVertexStepMode_Instance, .arrayStride = 12, .attributeCount = 1, .attributes = attrs+6},
        {.stepMode = WGPUVertexStepMode_Vertex, .arrayStride = 16, .attributeCount = 1, .attributes = attrs+7},
        {.stepMode = WGPUVertexStepMode_Vertex, .arrayStride = 16, .attributeCount = 1, .attributes = attrs+8}
    };
    WGPUColorTargetState target = WGPU_COLOR_TARGET_STATE_INIT;
    target.format = color;
    WGPUFragmentState fs = {.module = shader, .entryPoint = {linear ? "linear" : "fs", WGPU_STRLEN}, .targetCount = 1, .targets = &target};
    WGPUDepthStencilState depth = WGPU_DEPTH_STENCIL_STATE_INIT;
    depth.format = WGPUTextureFormat_Depth32Float;
    depth.depthWriteEnabled = WGPUOptionalBool_True;
    depth.depthCompare = WGPUCompareFunction_Less;
    WGPURenderPipelineDescriptor desc = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    desc.layout = layout;
    desc.vertex = (WGPUVertexState){.module = shader, .entryPoint = {bent ? "vs_bent" : "vs", WGPU_STRLEN},
                                    .bufferCount = bent ? 7 : 5, .buffers = buffers};
    desc.primitive = (WGPUPrimitiveState){.topology = WGPUPrimitiveTopology_TriangleList,
        .frontFace = WGPUFrontFace_CCW, .cullMode = WGPUCullMode_Back};
    desc.fragment = color ? &fs : NULL;
    desc.depthStencil = &depth;
    desc.multisample.count = color && !linear ? 4 : 1;
    WGPURenderPipeline result = wgpuDeviceCreateRenderPipeline(device, &desc);
    wgpuShaderModuleRelease(shader);
    return result;
}

static Pipelines pipelines(WGPUDevice device, const WGPUPipelineLayout layouts[2], WGPUTextureFormat color, bool bodies) {
    return (Pipelines){pipeline(device, layouts[0], color, false), bodies ? pipeline(device, layouts[1], color, true) : NULL};
}

static void release(Pipelines p) {
    wgpuRenderPipelineRelease(p.still);
    if (p.bent) wgpuRenderPipelineRelease(p.bent);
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

// What a frame is drawn into, four samples a pixel. Made anew when the size changes.
typedef struct {
    WGPUExtent3D size;
    WGPUTexture color, depth;
    WGPUTextureView c, z;
} Target;

static void resize(WGPUDevice device, Target *t, WGPUExtent3D full, float scale, WGPUTextureFormat format) {
    WGPUExtent3D size = {(uint32_t)lroundf(full.width*scale), (uint32_t)lroundf(full.height*scale), 1};
    if (t->color && size.width == t->size.width) return;
    if (t->color) {
        wgpuTextureViewRelease(t->c); wgpuTextureViewRelease(t->z);
        wgpuTextureRelease(t->color); wgpuTextureRelease(t->depth);
    }
    t->size = size;
    if (!scale) return;
    t->color = texture(device, size, format, 4);
    t->depth = texture(device, size, WGPUTextureFormat_Depth32Float, 4);
    t->c = wgpuTextureCreateView(t->color, NULL);
    t->z = wgpuTextureCreateView(t->depth, NULL);
}

// The size that the next frame is drawn with. Zero scale in the arguments lets the time of the frames choose it.
typedef struct { float numbers[11]; bool free; } Pace;
static const float BUDGET = 1000.0f/60;
static void pace(Pace *p, double ms) {
    if (p->free && live_pace(p->numbers, 11, (float)ms, BUDGET) == 0)
        problem("pace", "time", "Передайте час кадру й бюджет у мілісекундах.");
}

// A mesh that bends with a skeleton, see body.h.
enum { JOINTS = 128, SLOT = JOINTS*48 }; // as in skin.wgsl and body.blood
typedef struct {
    uint64_t sizes[4]; // row of meshes, joints, keys, tick of the first frame
    int32_t *parents;
    uint64_t *ticks;
    float *bind, *world, *matrices, *keys;
} Body;
typedef struct {
    size_t count;
    Body *list;
    WGPUBuffer slots; // matrices of every body
    WGPUBindGroup group;
} Bodies;

typedef struct {
    WGPUBuffer buffers[10]; // xyz, normals, affine rows, RGB, materials, indices, blockers, where each can shade, weights, joints
    uint32_t *meshes;
    size_t count;
    float initial[20]; // camera rows, lamp, exposure
    WGPUBindGroup view;
    Bodies bodies;
} Scene;

static uint8_t *read_input(const char *name, size_t *size) {
    FILE *file = fopen(name, "rb");
    long length = file && !fseek(file, 0, SEEK_END) ? ftell(file) : -1;
    if (length < 0)
        problem("read", "scene", "Перевірте шлях і права читання файлу сцени.");
    *size = (size_t)length;
    if (!*size) problem("empty", "scene", "Передайте файл з описом сцени.");
    rewind(file);
    uint8_t *bytes = malloc(*size);
    if (!bytes || fread(bytes, 1, *size, file) != *size || fclose(file))
        problem("read", "scene", "Перевірте доступну пам’ять і цілісність файлу.");
    return bytes;
}

static void load(const uint8_t *bytes, size_t size, uint64_t n[12], void *data[10], Scene *scene) {
    uint8_t error[512] = {0};
    if (live_scene(bytes, size, n, 12, error, sizeof error,
        data[0], n[0], data[1], n[1], data[2], n[2], data[3], n[3], data[5], n[4],
        scene->meshes, n[5], data[4], n[6], scene->meshes ? scene->initial : NULL, scene->meshes ? 20 : 0,
        data[6], n[7], data[7], n[8], data[8], n[9], data[9], n[10])) return;
    if (!error[0]) problem("length", "buffers", "Звірте довжини буферів з описом сцени.");
    fprintf(stderr, "%s\n", (const char *)error);
    exit(1);
}

static Scene upload(WGPUDevice device, WGPUBindGroupLayout layout, WGPUBuffer camera,
                    const uint8_t *bytes, size_t size, uint64_t n[12]) {
    Scene scene = {.count = n[5], .meshes = calloc(n[5], sizeof(uint32_t))};
    if (!scene.meshes) problem("memory", "meshes", "Перевірте доступну пам’ять.");
    void *data[10] = {0};
    const uint64_t counts[10] = {n[0], n[1], n[2], n[3], n[6], n[4], n[7], n[8], n[9], n[10]};
    for (int i = 0; i < 10 && counts[i]; i++) {
        WGPUBufferUsage usage = i == 6 || i == 7 ? WGPUBufferUsage_Storage : i == 5 ? WGPUBufferUsage_Index : WGPUBufferUsage_Vertex;
        scene.buffers[i] = buffer(device, usage, counts[i]*4, true);
        data[i] = wgpuBufferGetMappedRange(scene.buffers[i], 0, counts[i]*4);
        if (!data[i]) problem("memory", "buffers", "Перевірте доступну пам’ять пристрою.");
    }
    load(bytes, size, n, data, &scene);
    for (int i = 0; i < 10 && counts[i]; i++) wgpuBufferUnmap(scene.buffers[i]);
    WGPUBindGroupEntry entries[] = {{.binding = 0, .buffer = camera, .size = sizeof scene.initial},
                                    {.binding = 1, .buffer = scene.buffers[6], .size = WGPU_WHOLE_SIZE},
                                    {.binding = 2, .buffer = scene.buffers[7], .size = WGPU_WHOLE_SIZE}};
    scene.view = wgpuDeviceCreateBindGroup(device, &(WGPUBindGroupDescriptor){
        .layout = layout, .entryCount = 3, .entries = entries});
    return scene;
}

static void draw(WGPUDevice device, WGPUQueue queue, Scene scene, Pipelines pipelines,
                 WGPUTextureView depth, WGPUTextureView color, WGPUTextureView resolved, long passes) {
    WGPUCommandEncoder encoder = wgpuDeviceCreateCommandEncoder(device, NULL);
    WGPURenderPassColorAttachment rgba = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    rgba.view = color;
    rgba.resolveTarget = resolved;
    rgba.loadOp = WGPULoadOp_Clear;
    rgba.storeOp = resolved ? WGPUStoreOp_Discard : WGPUStoreOp_Store;
    rgba.clearValue = (WGPUColor){0.035, 0.06, 0.11, 1};
    WGPURenderPassDepthStencilAttachment z = WGPU_RENDER_PASS_DEPTH_STENCIL_ATTACHMENT_INIT;
    z.view = depth;
    z.depthLoadOp = WGPULoadOp_Clear;
    z.depthClearValue = 1;
    z.depthStoreOp = color ? WGPUStoreOp_Discard : WGPUStoreOp_Store;
    for (; passes > 0; passes--) {
        WGPURenderPassEncoder pass = wgpuCommandEncoderBeginRenderPass(encoder, &(WGPURenderPassDescriptor){
            .colorAttachmentCount = color ? 1 : 0, .colorAttachments = color ? &rgba : NULL,
            .depthStencilAttachment = &z});
        wgpuRenderPassEncoderSetPipeline(pass, pipelines.still);
        wgpuRenderPassEncoderSetBindGroup(pass, 0, scene.view, 0, NULL);
        for (int i = 0; i < 5; i++)
            wgpuRenderPassEncoderSetVertexBuffer(pass, i, scene.buffers[i], 0, WGPU_WHOLE_SIZE);
        wgpuRenderPassEncoderSetIndexBuffer(pass, scene.buffers[5], WGPUIndexFormat_Uint32, 0, WGPU_WHOLE_SIZE);
        for (size_t i = 0; i < scene.count; i += 4) {
            const uint32_t *mesh = scene.meshes + i;
            bool bends = false;
            for (size_t k = 0; k < scene.bodies.count; k++) bends |= scene.bodies.list[k].sizes[0] == i/4;
            if (!bends) wgpuRenderPassEncoderDrawIndexed(pass, mesh[1], mesh[3], mesh[0], 0, mesh[2]);
        }
        for (uint32_t k = 0, slot = 0; k < scene.bodies.count; k++, slot += SLOT) {
            const uint32_t *mesh = scene.meshes + 4*scene.bodies.list[k].sizes[0];
            if (!k) {
                wgpuRenderPassEncoderSetPipeline(pass, pipelines.bent);
                wgpuRenderPassEncoderSetVertexBuffer(pass, 5, scene.buffers[8], 0, WGPU_WHOLE_SIZE);
                wgpuRenderPassEncoderSetVertexBuffer(pass, 6, scene.buffers[9], 0, WGPU_WHOLE_SIZE);
            }
            wgpuRenderPassEncoderSetBindGroup(pass, 1, scene.bodies.group, 1, &slot);
            wgpuRenderPassEncoderDrawIndexed(pass, mesh[1], mesh[3], mesh[0], 0, mesh[2]);
        }
        wgpuRenderPassEncoderEnd(pass);
        wgpuRenderPassEncoderRelease(pass);
    }
    WGPUCommandBuffer commands = wgpuCommandEncoderFinish(encoder, NULL);
    wgpuQueueSubmit(queue, 1, &commands);
    wgpuCommandBufferRelease(commands);
    wgpuCommandEncoderRelease(encoder);
    wgpuDevicePoll(device, true, NULL);
}

static void mapped(WGPUMapAsyncStatus status, WGPUStringView msg, void *out, void *unused) {
    *(bool *)out = status == WGPUMapAsyncStatus_Success;
}

// The rows of an image one after another. The caller frees them.
static uint8_t *pixels(WGPUDevice device, WGPUQueue queue, WGPUTexture image, WGPUExtent3D size, uint32_t texel, bool depth) {
    size_t wide = size.width*texel, row = (wide + 255) & ~255u; // WebGPU wants rows of whole 256 bytes
    size_t bytes = row * size.height;
    WGPUBuffer dst = buffer(device, WGPUBufferUsage_MapRead | WGPUBufferUsage_CopyDst, bytes, false);
    WGPUCommandEncoder encoder = wgpuDeviceCreateCommandEncoder(device, NULL);
    wgpuCommandEncoderCopyTextureToBuffer(encoder, &(WGPUTexelCopyTextureInfo){
        .texture = image, .aspect = depth ? WGPUTextureAspect_DepthOnly : WGPUTextureAspect_All},
        &(WGPUTexelCopyBufferInfo){.buffer = dst, .layout = {.bytesPerRow = row,
        .rowsPerImage = size.height}}, &size);
    WGPUCommandBuffer commands = wgpuCommandEncoderFinish(encoder, NULL);
    wgpuQueueSubmit(queue, 1, &commands);
    wgpuCommandBufferRelease(commands);
    wgpuCommandEncoderRelease(encoder);
    bool ok = false;
    wgpuBufferMapAsync(dst, WGPUMapMode_Read, 0, bytes, (WGPUBufferMapCallbackInfo){
        .mode = WGPUCallbackMode_AllowSpontaneous, .callback = mapped, .userdata1 = &ok});
    wgpuDevicePoll(device, true, NULL);
    uint8_t *rows = malloc(wide*size.height);
    if (!ok || !rows) problem("readback", "map", "Перевірте пам’ять пристрою та повторіть.");
    const uint8_t *data = wgpuBufferGetConstMappedRange(dst, 0, bytes);
    for (uint32_t y = 0; y < size.height; y++) memcpy(rows + wide*y, data + row*y, wide);
    wgpuBufferUnmap(dst);
    wgpuBufferRelease(dst);
    return rows;
}

typedef enum { COLOR, DEPTH, LIGHT } Kind;
static void save(WGPUDevice device, WGPUQueue queue, WGPUTexture image, WGPUExtent3D size, Kind kind) {
    bool depth = kind == DEPTH;
    uint32_t texel = kind == LIGHT ? 16 : 4;
    uint8_t *data = pixels(device, queue, image, size, texel, depth);
    const char *name = (const char *[]){"frame.ppm", "depth.f32", "light.f32"}[kind];
    FILE *file = fopen(name, "wb");
    if (!file) problem("write", name, "Перевірте права на запис у .work/live.");
    if (kind == COLOR) fprintf(file, "P6\n%u %u\n255\n", size.width, size.height);
    for (size_t i = 0; i < (size_t)size.width*size.height; i++)
        fwrite(data+texel*i, kind == LIGHT ? 4 : 1, depth ? 4 : 3, file);
    if (ferror(file) || fclose(file)) problem("write", name, "Перевірте вільне місце на диску.");
    free(data);
}

#include "body.h"

static double ms(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return 1000.0*t.tv_sec + t.tv_nsec/1e6;
}

static int compare(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    return (x > y) - (x < y);
}

static void headless(WGPUDevice device, WGPUQueue queue, Scene scene, WGPUBuffer camera, const WGPUPipelineLayout layouts[2],
                     Pipelines render, WGPUTextureFormat format, Target *to, Pace *speed,
                     WGPUExtent3D full, long frames, long passes, bool animate) {
    Pipelines measure = pipelines(device, layouts, WGPUTextureFormat_Undefined, scene.bodies.count);
    Pipelines exact = pipelines(device, layouts, WGPUTextureFormat_RGBA32Float, scene.bodies.count);
    // The last size stays for the files.
    WGPUTexture resolved = texture(device, to->size, format, 1);
    WGPUTextureView r = wgpuTextureCreateView(resolved, NULL);

    double *times = calloc(frames, sizeof(double));
    if (!times) problem("memory", "frames", "Зменште кількість кадрів.");
    for (long i = -1; i < frames; i++) {
        resize(device, to, full, speed->numbers[0], format);
        if (wgpuTextureGetWidth(resolved) != to->size.width) {
            wgpuTextureViewRelease(r); wgpuTextureRelease(resolved);
            resolved = texture(device, to->size, format, 1);
            r = wgpuTextureCreateView(resolved, NULL);
        }
        double start = ms();
        float view[12];
        if (!animate) memcpy(view, scene.initial, sizeof view);
        else if (!live_camera(i < 0 ? 0 : i/60.0f, view, 12))
            problem("camera", "time", "Передайте скінченний час у секундах і матрицю 3×4.");
        wgpuQueueWriteBuffer(queue, camera, 0, view, sizeof view);
        move_bodies(queue, scene.bodies, i < 0 ? 0 : i/60.0);
        draw(device, queue, scene, render, to->z, to->c, r, passes);
        if (i < 0) continue;
        times[i] = (ms() - start)/passes;
        pace(speed, times[i]);
    }
    qsort(times, frames, sizeof(double), compare);
    double median = (times[(frames-1)/2] + times[frames/2])/2;
    printf("%ux%u frames=%ld warmup=1 median_ms=%.3f p95_ms=%.3f\n",
           to->size.width, to->size.height, frames, median, times[(95*frames-1)/100]);
    free(times);
    WGPUExtent3D size = to->size;
    WGPUTexture light = texture(device, size, WGPUTextureFormat_RGBA32Float, 1);
    WGPUTexture center = texture(device, size, WGPUTextureFormat_Depth32Float, 1);
    WGPUTextureView d = wgpuTextureCreateView(center, NULL), l = wgpuTextureCreateView(light, NULL);
    draw(device, queue, scene, exact, d, l, NULL, 1);
    draw(device, queue, scene, measure, d, NULL, NULL, 1);
    save(device, queue, resolved, size, COLOR);
    save(device, queue, center, size, DEPTH);
    save(device, queue, light, size, LIGHT);
    if (scene.bodies.count) save_bent(device, queue, scene, layouts[1]);

    wgpuTextureViewRelease(r); wgpuTextureViewRelease(d); wgpuTextureViewRelease(l);
    wgpuTextureRelease(resolved); wgpuTextureRelease(center); wgpuTextureRelease(light);
    release(measure); release(exact);
}

#ifdef __APPLE__
#include "window.h"
#endif

static int run(int argc, char **argv) {
    const char *path = NULL;
    if (argc >= 3 && strcmp(argv[1], "--scene") == 0) {
        path = argv[2];
        argv += 2;
        argc -= 2;
    }
    bool windowed = argc == 2 && strcmp(argv[1], "--window") == 0;
    if (windowed) argc--;
    char *end;
    long frames = argc > 1 ? strtol(argv[1], &end, 10) : 1;
    if ((argc > 1 && (*end || frames < 1 || frames > UINT32_MAX)) ||
        argc > 5 || (argc >= 3 && strcmp(argv[2], "hd")))
        problem("arguments", "frames", "Вкажіть кількість кадрів, наприклад ./run.sh 300 hd.");
    // Percent of the side, or the word that lets the time of the frames choose it, as the window does.
    Pace speed = {.numbers = {1}, .free = windowed || (argc >= 4 && strcmp(argv[3], "auto") == 0)};
    if (argc >= 4 && !speed.free) {
        long percent = strtol(argv[3], &end, 10);
        if (*end || percent < 50 || percent > 100 || percent % 5)
            problem("arguments", "scale", "Вкажіть від 50 до 100 відсотків кроком 5 або auto, наприклад ./run.sh 300 hd 70.");
        speed.numbers[0] = percent/100.0f;
    }
    // The same frame drawn several times in a row and waited for once: the wait itself takes longer than a light frame.
    long passes = argc == 5 ? strtol(argv[4], &end, 10) : 1;
    if (passes < 1 || passes > 64 || (argc == 5 && *end))
        problem("arguments", "passes", "Вкажіть від 1 до 64 проходів, наприклад ./run.sh 60 hd 100 16.");
    WGPUExtent3D size = argc >= 3 ? (WGPUExtent3D){1920,1080,1} : (WGPUExtent3D){384,216,1};
    size_t size_bytes = 0;
    uint8_t *bytes = path ? read_input(path, &size_bytes) : NULL;
    uint64_t lengths[12] = {0};
    load(bytes, size_bytes, lengths, (void *[10]){0}, &(Scene){0});
    WGPUTextureFormat format = WGPUTextureFormat_RGBA8Unorm;
    WGPUSurface surface = NULL;
    void *layer = NULL;
#ifdef __APPLE__
    NSWindow *window = nil;
    if (windowed) {
        size = (WGPUExtent3D){1920,1080,1};
        format = WGPUTextureFormat_BGRA8Unorm;
        window = open_window();
        layer = (__bridge void *)window.contentView.layer;
    }
#else
    if (windowed) problem("platform", "window", "Запустіть вікно на macOS.");
#endif
    WGPUDevice device = open_device(layer, &surface);
    WGPUQueue queue = wgpuDeviceGetQueue(device);
    WGPUBindGroupLayoutEntry bindings[] = {
        {.binding = 0, .visibility = WGPUShaderStage_Vertex | WGPUShaderStage_Fragment,
         .buffer = {.type = WGPUBufferBindingType_Uniform, .minBindingSize = sizeof(float[20])}},
        {.binding = 1, .visibility = WGPUShaderStage_Fragment,
         .buffer = {.type = WGPUBufferBindingType_ReadOnlyStorage, .minBindingSize = sizeof(float[4])}},
        {.binding = 2, .visibility = WGPUShaderStage_Fragment,
         .buffer = {.type = WGPUBufferBindingType_ReadOnlyStorage, .minBindingSize = sizeof(uint32_t[10])}}};
    WGPUBindGroupLayout group = wgpuDeviceCreateBindGroupLayout(device, &(WGPUBindGroupLayoutDescriptor){
        .entryCount = 3, .entries = bindings});
    WGPUBindGroupLayout bones = wgpuDeviceCreateBindGroupLayout(device, &(WGPUBindGroupLayoutDescriptor){
        .entryCount = 1, .entries = &(WGPUBindGroupLayoutEntry){.binding = 0, .visibility = WGPUShaderStage_Vertex,
         .buffer = {.type = WGPUBufferBindingType_Uniform, .hasDynamicOffset = true, .minBindingSize = SLOT}}});
    WGPUPipelineLayout layouts[2];
    for (int i = 0; i < 2; i++)
        layouts[i] = wgpuDeviceCreatePipelineLayout(device, &(WGPUPipelineLayoutDescriptor){
            .bindGroupLayoutCount = 1+i, .bindGroupLayouts = (WGPUBindGroupLayout[]){group, bones}});
    Pipelines render = pipelines(device, layouts, format, lengths[11]);
    WGPUBuffer camera = buffer(device, WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst, sizeof(float[20]), false);
    Scene scene = upload(device, group, camera, bytes, size_bytes, lengths);
    if (lengths[11]) scene.bodies = load_bodies(device, bones, bytes, size_bytes, lengths[11]);
    free(bytes);
    wgpuQueueWriteBuffer(queue, camera, 0, scene.initial, sizeof scene.initial);
    Target target = {0};
    resize(device, &target, size, speed.numbers[0], format);
#ifdef __APPLE__
    if (windowed) {
        present(window, surface, device, queue, scene, camera, render, &target, &speed, size, format);
        wgpuSurfaceRelease(surface);
    } else
#endif
    headless(device, queue, scene, camera, layouts, render, format, &target, &speed, size, frames, passes, path == NULL);
    resize(device, &target, size, 0, format);
    if (scene.bodies.count) free_bodies(scene.bodies);
    free(scene.meshes);
    wgpuBindGroupRelease(scene.view); wgpuBufferRelease(camera);
    for (int i = 0; i < 10 && scene.buffers[i]; i++) wgpuBufferRelease(scene.buffers[i]);
    release(render);
    for (int i = 0; i < 2; i++) wgpuPipelineLayoutRelease(layouts[i]);
    wgpuBindGroupLayoutRelease(group); wgpuBindGroupLayoutRelease(bones);
    wgpuQueueRelease(queue); wgpuDeviceRelease(device);
    return 0;
}

int main(int argc, char **argv) {
#ifdef __APPLE__
    @autoreleasepool { return run(argc, argv); }
#else
    return run(argc, argv);
#endif
}
