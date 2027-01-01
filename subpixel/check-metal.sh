#!/bin/bash
# Optional macOS check. Pass a static library and a shader to test a linked build.
set -euo pipefail
source_dir="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/subpixel.XXXXXX")"
work="$(cd "$work" && pwd)"
trap 'rm -r -- "$work"; test ! -e "$work"' EXIT
export TMPDIR="$work/" CLANG_MODULE_CACHE_PATH="$work/modules"
if [[ "$#" == 0 ]]; then
    compiler="$(command -v "${BLOOD:-blood}")"
    case "$compiler" in
        /*) ;;
        *) compiler="$PWD/$compiler" ;;
    esac
    mkdir "$work/subpixel" "$work/home"
    export HOME="$work/home" BLOOD_HOME="$work/home/.blood" BLOOD_OFFLINE=1
    cp "$source_dir"/*.blood "$work/subpixel/"
    (cd "$work/subpixel"; "$compiler" build subpixel --emit staticlib -o ../lib.a >&2)
    lib="$work/lib.a"
    shader="$source_dir/filter.metal"
elif [[ "$#" == 2 ]]; then
    lib="$1"
    shader="$2"
else
    echo 'Usage: bash check-metal.sh [static-library metal-source]' >&2
    exit 2
fi
cat >"$work/probe.mm" <<'PROBE'
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <vector>

extern "C" int32_t subpixel_sample(const float*,size_t,float*,size_t);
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
kernel void subpixelProbe(uint i [[thread_position_in_grid]],
                          device const float *rows [[buffer(0)]],
                          device float4 *out [[buffer(1)]]) {
    device const float *p=rows+9*i;
    float2 filter=subpixel_filter(p[0],p[1],p[2],p[3]);
    float2 band=subpixel_band(float2(p[4],p[5]),float3(p[6],p[7],p[8]));
    out[i]=float4(filter,band);
}
)MSL";
    auto lib=[gpu newLibraryWithSource:[src stringByAppendingString:[NSString stringWithUTF8String:probe]]
                              options:nil error:&err];
    require(lib!=nil,err.description);
    auto state=[gpu newComputePipelineStateWithFunction:[lib newFunctionWithName:@"subpixelProbe"] error:&err];
    require(state!=nil,err.description);

    // Three synthetic coats, from fine down to thick guard hairs. Vary the
    // interpolated weight independently of projected shaft thickness.
    struct Profile { float lo,hi,scale; };
    const Profile coats[]={{0.f,.5f,.5f},{.35f,.95f,.72f},{1.f,2.f,1.f}};
    std::vector<float> rows;
    for(auto p:coats) for(int i=0;i<=128;i++) for(int j=0;j<=16;j++) {
        float radius=std::max(0.f,p.lo+(p.hi-p.lo)*(i-32)/64.f);
        if(i==0) radius=0;
        if(i==96) radius=p.hi;
        if(i==128) radius=1000;
        float weight=j==0?-2.f:j==16?2.f:(j-4)/8.f;
        // Extrapolated centres can lie beyond either side of a tapered tip.
        // Opposite signs test that clipping happens after interpolation.
        float t=(i-64)/64.f;
        rows.insert(rows.end(),{radius,p.lo,p.hi,p.scale,16*t,-8*t,1.f-4*t,16*t,weight});
    }
    const size_t n=rows.size()/9;
    std::vector<float> cpu(n*4,NAN);
    require(subpixel_sample(rows.data(),rows.size(),cpu.data(),cpu.size())==1,@"Blood rejected valid rows");
    auto in=[gpu newBufferWithBytes:rows.data() length:rows.size()*sizeof(float) options:MTLResourceStorageModeShared];
    auto out=[gpu newBufferWithLength:cpu.size()*sizeof(float) options:MTLResourceStorageModeShared];
    require(in&&out,@"No Metal buffers");
    std::fill_n(static_cast<float*>(out.contents),cpu.size(),NAN);
    auto queue=[gpu newCommandQueue];
    auto command=[queue commandBuffer];
    auto encoder=[command computeCommandEncoder];
    require(encoder!=nil,@"No Metal command encoder");
    [encoder setComputePipelineState:state];
    [encoder setBuffer:in offset:0 atIndex:0];
    [encoder setBuffer:out offset:0 atIndex:1];
    [encoder dispatchThreads:MTLSizeMake(n,1,1) threadsPerThreadgroup:MTLSizeMake(64,1,1)];
    [encoder endEncoding]; [command commit]; [command waitUntilCompleted];
    require(command.status==MTLCommandBufferStatusCompleted,command.error.description);

    const float *metal=static_cast<const float*>(out.contents);
    double error=0,delta=0;
    for(size_t i=0;i<n;i++) {
        const float *p=rows.data()+i*9;
        // Double-precision Bernstein form with controls (0,0,1,1).
        double t=std::clamp((double(p[0])-p[1])/(double(p[2])-p[1]),0.,1.);
        double rise=3*(1-t)*t*t+t*t*t;
        double w=std::clamp(double(p[8]),0.,1.);
        double expected[]={rise,(1-rise)+rise*p[3],
                           std::max(0.,(1-w)*p[4]+w*p[6]),(1-w)*p[5]+w*p[7]};
        for(size_t j=0;j<4;j++) {
            double b=cpu[i*4+j],m=metal[i*4+j];
            require(std::isfinite(b)&&std::isfinite(m),@"Non-finite or missing output");
            error=std::max({error,std::abs(expected[j]-b),std::abs(expected[j]-m)});
            delta=std::max(delta,std::abs(b-m));
            if(std::max(error,delta)>=2e-6) {
                fprintf(stderr,"row %zu column %zu expected %.9g Blood %.9g Metal %.9g\n",i,j,expected[j],b,m);
                return 2;
            }
        }
    }
    printf("{\"profiles\":%zu,\"rows\":%zu,\"max_blood_vs_metal\":%.10g,\"max_error\":%.10g}\n",
           sizeof(coats)/sizeof(*coats),n,delta,error);
} }
PROBE
xcrun clang++ -std=c++20 -O2 -fobjc-arc -fno-modules "$work/probe.mm" "$lib" \
    -framework Foundation -framework Metal -o "$work/probe"
"$work/probe" "$shader"
