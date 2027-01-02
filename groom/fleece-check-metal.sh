#!/bin/bash
# Optional macOS check. Pass a static library and a shader to test a linked build.
set -euo pipefail
source_dir="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/fleece.XXXXXX")"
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
    shader="$source_dir/fleece.metal"
elif [[ "$#" == 2 ]]; then
    lib="$1"
    shader="$2"
else
    echo 'Usage: bash fleece-check-metal.sh [static-library metal-source]' >&2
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

extern "C" int32_t fleece_sample(uint32_t,const float*,size_t,float*,size_t);
static void require(bool ok, NSString *why) {
    if(!ok) { fprintf(stderr,"%s\n",why.UTF8String); exit(2); }
}

// Independent tensor-product interpolation with double Bernstein weights.
static double reference(const float* p,unsigned seed,int channel) {
    uint32_t salt[]={0x9e3779b1u,0x85ebca77u,0xc2b2ae3du};
    double sum=0;
    for(int mask=0;mask<8;mask++) {
        uint32_t h=seed;
        double w=1;
        for(int j=0;j<3;j++){
            float base=std::floor(p[j]);
            bool upper=mask&(1<<j);
            float node=base+float(upper);
            auto v=node==0.f?0u:std::bit_cast<uint32_t>(node);
            h^=(v^(v>>16))*salt[j];
            double a=double(p[j])-base;
            double t=upper?a:1-a;
            w*=3*t*t*(1-t)+t*t*t;
        }
        h=(h^(h>>16))*0x7feb352du;
        h=(h^(h>>15))*0x846ca68bu;
        unsigned v=((h^(h>>16))>>(10*channel))&1023u;
        sum+=w*((v+.5)/512.-1.);
    }
    return sum;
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
kernel void fleeceProbe(uint i [[thread_position_in_grid]],
                          device const float *rows [[buffer(0)]],
                          device float4 *out [[buffer(1)]]) {
    device const float *p=rows+10*i;
    out[i]=fleece_profile(float3(p[0],p[1],p[2]),float3(p[3],p[4],p[5]),p[6],
                         float3(p[7],p[8],p[9]),119u);
}
)MSL";
    auto lib=[gpu newLibraryWithSource:[src stringByAppendingString:[NSString stringWithUTF8String:probe]]
                              options:nil error:&err];
    require(lib!=nil,err.description);
    auto state=[gpu newComputePipelineStateWithFunction:[lib newFunctionWithName:@"fleeceProbe"] error:&err];
    require(state!=nil,err.description);

    // A combed sheet, crimped locks and a layered guard coat. Exercise
    // negative coordinates, cell boundaries, both octave endpoints and a mix.
    struct Profile {float freq,detail,span,turn,tone;};
    const Profile coats[]={{1.f,0.f,.07f,.1f,.04f},{2.f,1.f,.25f,.42f,.18f},
                           {3.7f,.41f,.58f,.55f,.3f}};
    std::vector<float> rows;
    for(auto s:coats) for(int i=-48;i<=48;i++) for(int j=-32;j<=32;j++) {
        float x=i/16.f, y=j/13.f, z=(i+j)/24.f;
        rows.insert(rows.end(),{x,y,z,s.freq*y,-s.freq*z,s.freq*x,
                                s.detail,s.span,s.turn,s.tone});
    }
    const size_t n=rows.size()/10;
    std::vector<float> cpu(n*4,NAN);
    require(fleece_sample(119u,rows.data(),rows.size(),cpu.data(),cpu.size())==1,@"Blood rejected valid rows");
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
    double error=0,delta=0,area=0;
    for(size_t i=0;i<n;i++) {
        const float *p=rows.data()+i*10;
        double d[3];
        for(int c=0;c<3;c++) {
            double a=reference(p,119u,c),b=reference(p+3,119u^0x27d4eb2du,c);
            d[c]=p[7+c]*((1.-p[6])*a+p[6]*b);
        }
        double expected[]={1.+d[0],1./(1.+d[0]),d[1],1.+d[2]};
        for(size_t j=0;j<4;j++) {
            double b=cpu[i*4+j],m=metal[i*4+j];
            require(std::isfinite(b)&&std::isfinite(m),@"Non-finite or missing output");
            error=std::max({error,std::abs(expected[j]-b),std::abs(expected[j]-m)});
            delta=std::max(delta,std::abs(b-m));
        }
        area=std::max({area,std::abs(double(cpu[4*i])*cpu[4*i+1]-1.),
                       std::abs(double(metal[4*i])*metal[4*i+1]-1.)});
        if(std::max({error,delta,area})>=2e-6){
            fprintf(stderr,"Mismatch at row %zu, reference %.10g, delta %.10g, area %.10g\n",i,error,delta,area);
            return 2;
        }
    }
    printf("{\"profiles\":%zu,\"rows\":%zu,\"max_blood_vs_metal\":%.10g,\"max_error\":%.10g,\"max_area_error\":%.10g}\n",
           sizeof(coats)/sizeof(*coats),n,delta,error,area);
} }
PROBE
xcrun clang++ -std=c++20 -O2 -fobjc-arc -fno-modules "$work/probe.mm" "$lib" \
    -framework Foundation -framework Metal -o "$work/probe"
"$work/probe" "$shader"
