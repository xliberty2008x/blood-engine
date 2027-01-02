#!/bin/bash
# Optional macOS check. Pass a static library and a shader to test a linked build.
set -euo pipefail
source_dir="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/vellus.XXXXXX")"
work="$(cd "$work" && pwd)"
trap 'rm -r -- "$work"; test ! -e "$work"' EXIT
export TMPDIR="$work/" CLANG_MODULE_CACHE_PATH="$work/modules"
if [[ "$#" == 0 ]]; then
    compiler="$(command -v "${BLOOD:-blood}")"
    case "$compiler" in
        /*) ;;
        *) compiler="$PWD/$compiler" ;;
    esac
    mkdir "$work/groom" "$work/home"
    export HOME="$work/home" BLOOD_HOME="$work/home/.blood" BLOOD_OFFLINE=1
    cp "$source_dir"/*.blood "$work/groom/"
    (cd "$work/groom"; "$compiler" build groom --emit staticlib -o ../lib.a >&2)
    lib="$work/lib.a"
    shader="$source_dir/vellus.metal"
elif [[ "$#" == 2 ]]; then
    lib="$1"
    shader="$2"
else
    echo 'Usage: bash vellus-check-metal.sh [static-library metal-source]' >&2
    exit 2
fi
cat >"$work/probe.mm" <<'PROBE'
// Measure the package before blending, without a photographed reference.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <vector>

extern "C" float vellus_emergence(float,float);
extern "C" int32_t vellus_sample(uint32_t,const float*,size_t,float*,size_t);

static void require(bool ok, NSString *why) {
    if(!ok) { fprintf(stderr,"%s\n",why.UTF8String); exit(2); }
}

int main(int argc,char**argv){ @autoreleasepool {
    require(argc==2,@"Pass bundled Metal source");
    auto gpu=MTLCreateSystemDefaultDevice();
    require(gpu!=nil,@"No Metal device");
    NSError *err=nil;
    auto src=[NSString stringWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]
                                      encoding:NSUTF8StringEncoding error:&err];
    require(src!=nil,err.description);
    const char *probe=R"MSL(
kernel void vellusProbe(uint i [[thread_position_in_grid]], device const float4 *in [[buffer(0)]],
                        device float4 *out [[buffer(1)]], device float *shaft [[buffer(3)]], constant uint& seed [[buffer(2)]]) {
    float4 row=in[i];
    shaft[i]=vellus_emergence(row.x,row.y);
    out[i]=float4(vellus_guide(row.xy,seed),vellus_coverage(row.zw),vellus_edge(row.z,-1.f).y);
}
)MSL";
    auto lib=[gpu newLibraryWithSource:[src stringByAppendingString:[NSString stringWithUTF8String:probe]]
                              options:nil error:&err];
    require(lib!=nil,err.description);
    auto state=[gpu newComputePipelineStateWithFunction:[lib newFunctionWithName:@"vellusProbe"] error:&err];
    require(state!=nil,err.description);
    auto queue=[gpu newCommandQueue];
    constexpr float radii[]={0.f,.001f,.025f,.1f,.2f,.49f,.5f,.86f,1.63f,2.5f};
    constexpr unsigned pixels=11,phases=129;
    std::vector<float> rows;
    for(float r:radii)for(int k=0;k<phases;k++)for(int j=0;j<pixels;j++){
        float x=(k-64)/17.f, y=(j-5)/3.f;
        rows.insert(rows.end(),{x,y,r,j-5.f-k/128.f});
    }
    const size_t n=rows.size()/4;
    auto in=[gpu newBufferWithBytes:rows.data() length:rows.size()*sizeof(float) options:MTLResourceStorageModeShared];
    auto out=[gpu newBufferWithLength:rows.size()*sizeof(float) options:MTLResourceStorageModeShared];
    auto shaft=[gpu newBufferWithLength:n*sizeof(float) options:MTLResourceStorageModeShared];
    require(in&&out&&shaft,@"No Metal buffers");
    double shaftError=0,guideError=0,alphaError=0,integralError=0;
    double binaryMin=1,binaryMax=0,filteredMin=1,filteredMax=0;
    std::vector<float> cpu(3*n);
    for(unsigned seed:{0u,12345u,0xf3456789u}){
        require(vellus_sample(seed,rows.data(),rows.size(),cpu.data(),cpu.size())==1,@"Blood rejected valid input");
        auto command=[queue commandBuffer];
        auto encoder=[command computeCommandEncoder];
        require(encoder!=nil,@"No Metal command encoder");
        [encoder setComputePipelineState:state];
        [encoder setBuffer:in offset:0 atIndex:0];
        [encoder setBuffer:out offset:0 atIndex:1];
        [encoder setBuffer:shaft offset:0 atIndex:3];
        [encoder setBytes:&seed length:sizeof(seed) atIndex:2];
        [encoder dispatchThreads:MTLSizeMake(n,1,1) threadsPerThreadgroup:MTLSizeMake(64,1,1)];
        [encoder endEncoding]; [command commit]; [command waitUntilCompleted];
        require(command.status==MTLCommandBufferStatusCompleted,command.error.description);
        auto values=(const float*)out.contents;
        for(size_t base=0;base<n;base+=pixels){
            double total=0,binary=0;
            float r=rows[4*base+2];
            for(size_t q=base;q<base+pixels;q++){
                const float *p=values+4*q;
                double u=std::clamp<double>(rows[4*q],0.,1.);
                double hidden=std::clamp<double>(rows[4*q+1],0.,1.);
                double expected=1.-hidden*(1.-u)*(1.-u)*(1.+2.*u);
                double a=vellus_emergence(rows[4*q],rows[4*q+1]);
                double b=((const float*)shaft.contents)[q];
                require(std::isfinite(a)&&std::isfinite(b),@"Non-finite shaft radius");
                shaftError=std::max({shaftError,std::abs(a-expected),std::abs(b-expected)});
                for(int c=0;c<4;c++)require(std::isfinite(p[c]),@"Non-finite Metal result");
                for(int c=0;c<3;c++)require(std::isfinite(cpu[3*q+c]),@"Non-finite Blood result");
                for(int c=0;c<2;c++)guideError=std::max(guideError,std::abs(double(cpu[3*q+c])-p[c]));
                double d=rows[4*q+3];
                double exact=std::max(0.,std::min(double(r),d+.5)-std::max(-double(r),d-.5));
                alphaError=std::max({alphaError,std::abs(exact-p[2]),std::abs(exact-cpu[3*q+2]),std::abs(double(p[3])+r+.5)});
                total+=p[2];
                binary+=(std::abs(d)<r);
            }
            integralError=std::max(integralError,std::abs(total-2.*r));
            if(r==.1f) {
                binaryMin=std::min(binaryMin,binary);binaryMax=std::max(binaryMax,binary);
                filteredMin=std::min(filteredMin,total);filteredMax=std::max(filteredMax,total);
            }
        }
    }
    require(shaftError<2e-6&&guideError<2e-6&&alphaError<2e-6&&integralError<2e-6,@"Coverage or guide mismatch");
    printf("{\"rows\":%zu,\"phases\":%u,\"max_guide_blood_vs_metal\":%.10g,"
           "\"max_edge_or_coverage_error\":%.10g,\"max_width_error_px\":%.10g,\"max_emergence_error\":%.10g,"
           "\"binary_width_0_2px\":[%.10g,%.10g],\"filtered_width_0_2px\":[%.10g,%.10g],"
           "\"scope\":\"1D transverse footprint of a straight ribbon before compositing.\"}\n",
           n*3,phases,guideError,alphaError,integralError,shaftError,binaryMin,binaryMax,filteredMin,filteredMax);
} }
PROBE
xcrun clang++ -std=c++20 -O2 -fobjc-arc -fno-modules "$work/probe.mm" "$lib" \
    -framework Foundation -framework Metal -o "$work/probe"
"$work/probe" "$shader"
