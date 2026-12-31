#!/bin/bash
# Optional macOS check. Pass a static library and a shader to test a linked build.
set -euo pipefail
source_dir="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/pile.XXXXXX")"
work="$(cd "$work" && pwd)"
trap 'rm -r -- "$work"; test ! -e "$work"' EXIT
export TMPDIR="$work/" CLANG_MODULE_CACHE_PATH="$work/modules"
if [[ "$#" == 0 ]]; then
    compiler="$(command -v "${BLOOD:-blood}")"
    case "$compiler" in
        /*) ;;
        *) compiler="$PWD/$compiler" ;;
    esac
    mkdir "$work/pile" "$work/home"
    export HOME="$work/home" BLOOD_HOME="$work/home/.blood" BLOOD_OFFLINE=1
    cp "$source_dir"/*.blood "$work/pile/"
    (cd "$work/pile"; "$compiler" build pile --emit staticlib -o ../lib.a >&2)
    lib="$work/lib.a"
    shader="$source_dir/contact.metal"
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

extern "C" int32_t pile_sample(const float*,size_t,float*,size_t);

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
kernel void pileProbe(uint i [[thread_position_in_grid]], device const float *in [[buffer(0)]],
                      device float4 *out [[buffer(1)]]) {
    device const float *p=in+5*i;
    float x=sqrt((1.f-p[0])*(1.f+p[0]));
    float3 link=pile_link(float3(0,p[0],x),float2(0,1),p[1],p[2],p[3],p[4]);
    out[i]=float4(link,pile_contact(p[0],p[1],p[2],p[3],p[4]).y);
}
)MSL";
    auto lib=[gpu newLibraryWithSource:[src stringByAppendingString:[NSString stringWithUTF8String:probe]]
                              options:nil error:&err];
    require(lib!=nil,err.description);
    auto state=[gpu newComputePipelineStateWithFunction:[lib newFunctionWithName:@"pileProbe"] error:&err];
    require(state!=nil,err.description);
    auto queue=[gpu newCommandQueue];
    std::vector<float> rows;
    for(float span:{.25f,1.f,4.f})for(float r:{0.f,.125f,1.f})for(float k:{0.f,.25f})
        for(int h=0;h<=144;h++)for(int rise=-32;rise<=32;rise++)
            rows.insert(rows.end(),{rise/32.f,span*h/64.f,span,span*r,k});
    size_t n=rows.size()/5;
    std::vector<float> cpu(n*2);
    require(pile_sample(rows.data(),rows.size(),cpu.data(),cpu.size())==1,@"Blood rejected valid rows");
    auto in=[gpu newBufferWithBytes:rows.data() length:rows.size()*sizeof(float) options:MTLResourceStorageModeShared];
    auto out=[gpu newBufferWithLength:4*n*sizeof(float) options:MTLResourceStorageModeShared];
    require(in&&out,@"No Metal buffers");
    auto command=[queue commandBuffer];
    auto encoder=[command computeCommandEncoder];
    require(encoder!=nil,@"No Metal command encoder");
    [encoder setComputePipelineState:state];
    [encoder setBuffer:in offset:0 atIndex:0];
    [encoder setBuffer:out offset:0 atIndex:1];
    [encoder dispatchThreads:MTLSizeMake(n,1,1) threadsPerThreadgroup:MTLSizeMake(64,1,1)];
    [encoder endEncoding]; [command commit]; [command waitUntilCompleted];
    require(command.status==MTLCommandBufferStatusCompleted,command.error.description);
    auto values=(const float*)out.contents;
    double errCPU=0,errGPU=0,delta=0,penetration=0,stretch=0;
    uint64_t hash=14695981039346656037ull;
    for(size_t i=0;i<n;i++){
        auto p=rows.data()+5*i;
        auto b=cpu.data()+2*i;
        auto m=values+4*i;
        double a=p[0],limit=(p[3]-p[1])/p[2],k=std::min(1.-limit,double(p[4]));
        // Independent form of the rounded maximum.
        double t=std::max(0.,k-std::abs(a-limit));
        double y=std::max(a,limit)+(k>0?t*t/(4*k):0.);
        double z=std::sqrt(1-y*y);
        for(int j=0;j<4;j++)require(std::isfinite(m[j]),@"Non-finite Metal output");
        require(std::isfinite(b[0])&&std::isfinite(b[1]),@"Non-finite Blood output");
        errCPU=std::max({errCPU,std::abs(y-b[0]),std::abs(z-b[1])});
        errGPU=std::max({errGPU,std::abs(double(m[0])),std::abs(y-m[1]),std::abs(z-m[2]),std::abs(z-m[3])});
        delta=std::max({delta,std::abs(double(b[0])-m[1]),std::abs(double(b[1])-m[2])});
        penetration=std::max(penetration,(limit-std::min(b[0],m[1]))*p[2]);
        stretch=std::max({stretch,std::abs(std::hypot(double(b[0]),b[1])-1),
                         std::abs(std::hypot(double(m[1]),m[2])-1)});
        for(auto v:{b[0],b[1],m[1],m[2]})hash=(hash^uint64_t(std::lround((v+1.)*4096)))*1099511628211ull;
    }
    require(std::max({errCPU,errGPU,delta,penetration,stretch})<1e-5,@"Contact mismatch");
    printf("{\"rows\":%zu,\"hash\":\"%016llx\",\"max_blood_error\":%.10g,\"max_metal_error\":%.10g,"
           "\"max_blood_vs_metal\":%.10g,\"max_penetration\":%.10g,\"max_relative_length_error\":%.10g}\n",
           n,(unsigned long long)hash,errCPU,errGPU,delta,penetration,stretch);
} }
PROBE
xcrun clang++ -std=c++20 -O2 -fobjc-arc -fno-modules "$work/probe.mm" "$lib" \
    -framework Foundation -framework Metal -o "$work/probe"
"$work/probe" "$shader"
