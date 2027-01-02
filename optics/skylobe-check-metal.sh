#!/bin/bash
# Optional macOS check. Pass a static library and a shader to test a linked build.
set -euo pipefail
source_dir="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/skylobe.XXXXXX")"
work="$(cd "$work" && pwd)"
trap 'rm -r -- "$work"; test ! -e "$work"' EXIT
export TMPDIR="$work/" CLANG_MODULE_CACHE_PATH="$work/modules"
if [[ "$#" == 0 ]]; then
    compiler="$(command -v "${BLOOD:-blood}")"
    case "$compiler" in
        /*) ;;
        *) compiler="$PWD/$compiler" ;;
    esac
    mkdir "$work/optics" "$work/home"
    export HOME="$work/home" BLOOD_HOME="$work/home/.blood" BLOOD_OFFLINE=1
    cp "$source_dir"/*.blood "$work/optics/"
    (cd "$work/optics"; "$compiler" build optics --emit staticlib -o ../lib.a >&2)
    lib="$work/lib.a"
    shader="$source_dir/skylobe.metal"
elif [[ "$#" == 2 ]]; then
    lib="$1"
    shader="$2"
else
    echo 'Usage: bash skylobe-check-metal.sh [static-library metal-source]' >&2
    exit 2
fi
cat >"$work/probe.mm" <<'PROBE'
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <algorithm>
#include <cmath>
#include <bit>
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <vector>

extern "C" int32_t skylobe_sample(const float*,size_t,float*,size_t);
static void require(bool ok, NSString *why) {
    if(!ok) { fprintf(stderr,"%s\n",why.UTF8String); exit(2); }
}

// Integrate the visible azimuth of each ring, then sum equal-area rings.
static double diffuse(const float *p) {
    const double s=p[0],x=p[1],area=1.-std::sqrt(1.-s*s);
    constexpr int count=2048;
    double sum=0.;
    for(int i=0;i<count;i++){
        double t=1.-area*(i+.5)/count;
        double a=x*t,b=std::sqrt((1.-x*x)*(1.-t*t));
        if(a>=b) sum+=2.*a;
        else if(a>-b) sum+=2./M_PI*(a*std::acos(-a/b)+std::sqrt(b*b-a*a));
    }
    return sum*area/count;
}

static double mirror(const float *p) {
    double s=p[0],q=1.-p[2],w=std::min(1.,p[3]*(s+.5*p[3]));
    double a=1.-std::sqrt(1.-s*s);
    if(w==0.) return q<=a && s>0.;
    return std::max(0.,std::min(a,q+w)-std::max(-a,q-w))/(2.*w);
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
kernel void skylobeProbe(uint i [[thread_position_in_grid]],
                         device const float4 *rows [[buffer(0)]],
                         device float2 *out [[buffer(1)]]) {
    float4 p=rows[i];
    out[i]=float2(skylobe_diffuse(p.x,p.y),skylobe_reflection(p.x,p.z,p.w));
}
)MSL";
    auto lib=[gpu newLibraryWithSource:[src stringByAppendingString:[NSString stringWithUTF8String:probe]]
                              options:nil error:&err];
    require(lib!=nil,err.description);
    auto state=[gpu newComputePipelineStateWithFunction:[lib newFunctionWithName:@"skylobeProbe"] error:&err];
    require(state!=nil,err.description);

    std::vector<float> rows;
    for(float s:{.125f,.5f,.93f})for(int j=0;j<=20;j++)for(int i=0;i<=128;i++){
        float x=i/64.f-1.f;
        float y=(j && i==0)?std::sqrt(1.f-s*s):-x;
        rows.insert(rows.end(),{s,i==1?s:i==2?-s:x,y,j/20.f});
    }
    // Filter widths approaching single-precision angular resolution.
    for(float s:{.125f,.5f,.70710677f,.93f,.99f,.999f,.9999f,1.f}){
        float y=float(std::sqrt(1.-double(s)*s));
        for(float b:{1.e-2f,1.e-3f,5.e-4f,2.e-4f,1.e-4f,5.e-5f,1.e-5f,1.e-6f,1.e-7f})
            rows.insert(rows.end(),{s,0.f,y,b});
    }
    rows.insert(rows.end(),{1.f,0.f,-1.e-8f,1.e-7f});
    const size_t n=rows.size()/4;
    std::vector<float> cpu(n*2,NAN);
    require(skylobe_sample(rows.data(),rows.size(),cpu.data(),cpu.size())==1,@"Blood rejected valid rows");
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
    for(size_t i=0;i<n;i++)for(int j=0;j<2;j++){
        double expected=j?mirror(rows.data()+4*i):diffuse(rows.data()+4*i);
        double a=cpu[2*i+j],b=metal[2*i+j];
        require(std::isfinite(a)&&std::isfinite(b),@"Missing output");
        error=std::max({error,std::abs(a-expected),std::abs(b-expected)});
        delta=std::max(delta,std::abs(a-b));
    }
    printf("{\"profiles\":3,\"rows\":%zu,\"max_blood_vs_metal\":%.10g,\"max_error\":%.10g}\n",n,delta,error);
    require(error<1e-4 && delta<1e-4,@"Unexpected light response");
} }
PROBE
xcrun clang++ -std=c++20 -O2 -fobjc-arc -fno-modules "$work/probe.mm" "$lib" \
    -framework Foundation -framework Metal -o "$work/probe"
"$work/probe" "$shader"
