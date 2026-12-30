// AppKit and WebGPU stay on the main thread. The same vertex buffers,
// pipeline and draw() are used for the file and the window.
static NSWindow *open_window(void) {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    [NSApp finishLaunching];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 960, 540)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
        backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    window.contentView.layer = [CAMetalLayer layer];
    window.contentView.wantsLayer = YES;
    [window center];
    [window makeKeyAndOrderFront:nil];
    if (@available(macOS 14.0, *)) [NSApp activate];
    else [NSApp activateIgnoringOtherApps:YES];
    return window;
}

static void present(NSWindow *window, WGPUSurface surface, WGPUDevice device, WGPUQueue queue,
                    Scene scene, WGPUBuffer camera, WGPURenderPipeline render,
                    WGPUTextureView z, WGPUTextureView c, WGPUExtent3D size, WGPUTextureFormat format) {
    WGPUSurfaceConfiguration config = WGPU_SURFACE_CONFIGURATION_INIT;
    config.device = device;
    config.format = format;
    config.width = size.width;
    config.height = size.height;
    config.presentMode = WGPUPresentMode_Fifo;
    wgpuSurfaceConfigure(surface, &config);
    float dx = 0, dy = 0;
    while (window.visible) {
        @autoreleasepool {
            NSEvent *event;
            while ((event = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:nil
                                inMode:NSDefaultRunLoopMode dequeue:YES])) {
                if (event.window == window && event.type == NSEventTypeLeftMouseDragged) {
                    dx += event.deltaX;
                    dy += event.deltaY;
                }
                [NSApp sendEvent:event];
            }
            if (!window.visible) break;
            WGPUSurfaceTexture current = WGPU_SURFACE_TEXTURE_INIT;
            wgpuSurfaceGetCurrentTexture(surface, &current);
            if (current.status == WGPUSurfaceGetCurrentTextureStatus_Timeout) continue;
            if (current.status == WGPUSurfaceGetCurrentTextureStatus_Outdated) {
                wgpuSurfaceConfigure(surface, &config);
                continue;
            }
            if (current.status != WGPUSurfaceGetCurrentTextureStatus_SuccessOptimal &&
                current.status != WGPUSurfaceGetCurrentTextureStatus_SuccessSuboptimal)
                problem("surface", "window", "Перевірте дисплей Metal і відкрийте вікно знову.");
            WGPUTextureView target = wgpuTextureCreateView(current.texture, NULL);
            double start = ms();
            float rows[12];
            if (!live_drag(scene.initial, 12, dx, dy, rows, 12))
                problem("camera", "mouse", "Передайте скінченний зсув миші.");
            wgpuQueueWriteBuffer(queue, camera, 0, rows, sizeof rows);
            draw(device, queue, scene, render, z, c, target);
            double elapsed = ms() - start;
            if (wgpuSurfacePresent(surface) != WGPUStatus_Success)
                problem("present", "window", "Відкрийте вікно знову на доступному дисплеї.");
            wgpuTextureViewRelease(target);
            wgpuTextureRelease(current.texture);
            window.title = [NSString stringWithFormat:@"Blood Engine · %.2f ms", elapsed];
            [NSApp updateWindows];
        }
    }
    wgpuSurfaceUnconfigure(surface);
}
