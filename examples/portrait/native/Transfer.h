// A single light-space density field, recomputed from the current pose.
// No image history, precomputed occlusion maps or feedback across seeks.
id<MTLTexture> columnDensity,skinDepth;
id<MTLBuffer> cellArea;
id<MTLComputePipelineState> depositPS,integratePS;
static constexpr unsigned gridSide=128;
uint32_t useTransfer=getenv("PORTRAIT_SINGLE_SCATTER")?0u:1u;
void setupTransfer(id<MTLLibrary> lib){
    NSError *err=nil;
    depositPS=[gpu newComputePipelineStateWithFunction:[lib newFunctionWithName:@"depositCoat"] error:&err];
    check(depositPS!=nil,err.description);
    integratePS=[gpu newComputePipelineStateWithFunction:[lib newFunctionWithName:@"integrateCoat"] error:&err];
    check(integratePS!=nil,err.description);
    auto d=[MTLTextureDescriptor new];
    d.textureType=MTLTextureType3D;
    d.width=d.height=d.depth=gridSide;
    d.storageMode=MTLStorageModePrivate;
    d.pixelFormat=MTLPixelFormatRG16Float;
    d.usage=MTLTextureUsageShaderRead|MTLTextureUsageShaderWrite;
    skinDepth=target(2048,2048,MTLPixelFormatDepth32Float,1,true);
    columnDensity=[gpu newTextureWithDescriptor:d];
    cellArea=[gpu newBufferWithLength:2*sizeof(uint32_t)*gridSide*gridSide*gridSide options:MTLResourceStorageModePrivate];
    check(skinDepth&&columnDensity&&cellArea,@"Missing light volume");
}
void buildTransfer(id<MTLCommandBuffer> cmd,const View& v){
    if(!useTransfer||!strandShadows||v.horizontal.w==0)return;
    auto clear=[cmd blitCommandEncoder];
    [clear fillBuffer:cellArea range:NSMakeRange(0,cellArea.length) value:0];
    [clear endEncoding];
    auto pass=[cmd computeCommandEncoder];
    [pass setComputePipelineState:depositPS];
    [pass setBuffer:cellArea offset:0 atIndex:0];
    [pass setBytes:&v length:sizeof(v) atIndex:1];
    uint32_t count=uint32_t(hairs);
    [pass setBytes:&count length:sizeof(count) atIndex:2];
    [pass setBuffer:tuftFree offset:0 atIndex:10];
    [pass setBuffer:tuftSolved offset:0 atIndex:11];
    [pass dispatchThreads:MTLSizeMake(sampledHairs(6),1,1) threadsPerThreadgroup:MTLSizeMake(depositPS.threadExecutionWidth,1,1)];
    [pass endEncoding];
    auto sweep=[cmd computeCommandEncoder];
    [sweep setComputePipelineState:integratePS];
    [sweep setBuffer:cellArea offset:0 atIndex:0];
    [sweep setTexture:columnDensity atIndex:0];
    [sweep dispatchThreads:MTLSizeMake(gridSide,gridSide,1) threadsPerThreadgroup:MTLSizeMake(16,8,1)];
    [sweep endEncoding];
}
