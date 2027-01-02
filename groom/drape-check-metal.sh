#!/bin/bash
# Optional macOS check. Pass a static library and a shader to test a linked build.
set -euo pipefail
source_dir="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/drape.XXXXXX")"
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
    shader="$source_dir/drape.metal"
elif [[ "$#" == 2 ]]; then
    lib="$1"
    shader="$2"
else
    echo 'Usage: bash drape-check-metal.sh [static-library metal-source]' >&2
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

extern "C" int32_t drape_sample(const float*,size_t,float*,size_t);
static void require(bool ok, NSString *why) {
    if(!ok) { fprintf(stderr,"%s\n",why.UTF8String); exit(2); }
}

// Integrate the bending moment over the free end using 4-point Gauss
// quadrature. A force at u acts only up to min(t,u), so split at t.
static double slope(const float *p,int c){
    double t=p[12],sum=0;
    double x[]={-.8611363115940526,-.3399810435848563,.3399810435848563,.8611363115940526};
    double w[]={.3478548451374539,.6521451548625461,.6521451548625461,.3478548451374539};
    for(int side=0;side<2;side++){
        double lo=side?t:0.,hi=side?1.:t;
        for(int i=0;i<4;i++){
            double u=lo+(hi-lo)*(1.+x[i])*.5;
            auto load=[&](int j){return (1.-u)*p[j+3]+u*p[j+6];};
            double projection=0;
            for(int j=0;j<3;j++)projection+=load(j)*p[j];
            double stop=std::min(t,u);
            sum+=(hi-lo)*.5*w[i]*stop*(u-.5*stop)*(load(c)-projection*p[c]);
        }
    }
    return sum*std::pow(double(p[9]),3)*p[10]/p[11];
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
kernel void drapeProbe(uint i [[thread_position_in_grid]],
                          device const float *rows [[buffer(0)]],
                          device packed_float3 *out [[buffer(1)]]) {
    device const float *p=rows+13*i;
    out[i]=drape_slope(float3(p[0],p[1],p[2]),float3(p[3],p[4],p[5]),
                         float3(p[6],p[7],p[8]),p[9],p[10],p[11],p[12]);
}
)MSL";
    auto lib=[gpu newLibraryWithSource:[src stringByAppendingString:[NSString stringWithUTF8String:probe]]
                              options:nil error:&err];
    require(lib!=nil,err.description);
    auto state=[gpu newComputePipelineStateWithFunction:[lib newFunctionWithName:@"drapeProbe"] error:&err];
    require(state!=nil,err.description);

    const float profiles[][3]={{.25f,.4f,.02f},{.62f,.08f,.05f},{1.35f,.07f,.17f}};
    std::vector<float> rows;
    for(auto& profile:profiles)for(int j=0;j<=60;j++)for(int k=0;k<4;k++)for(int i=0;i<=32;i++){
        float angle=.1f*j,cs=std::cos(angle),sn=std::sin(angle);
        float a=k==0?0.f:-9.81f,b=k==1?0.f:-9.81f;
        rows.insert(rows.end(),{cs,sn,0.f,0.f,a,0.f,k==3?2.f:0.f,b,k==3?-3.f:0.f,
                                  profile[0],profile[1],profile[2],i/32.f});
    }
    const size_t n=rows.size()/13;
    std::vector<float> cpu(n*3,NAN);
    require(drape_sample(rows.data(),rows.size(),cpu.data(),cpu.size())==1,@"Blood rejected valid rows");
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
    for(size_t i=0;i<n;i++)for(int j=0;j<3;j++){
        double expected=slope(rows.data()+13*i,j);
        double a=cpu[3*i+j],b=metal[3*i+j];
        require(std::isfinite(a)&&std::isfinite(b),@"Missing output");
        error=std::max({error,std::abs(a-expected),std::abs(b-expected)});
        delta=std::max(delta,std::abs(a-b));
    }
    printf("{\"profiles\":3,\"rows\":%zu,\"max_blood_vs_metal\":%.10g,\"max_error\":%.10g}\n",n,delta,error);
    require(error<1e-5 && delta<1e-5,@"Unexpected bend");
} }
PROBE
xcrun clang++ -std=c++20 -O2 -fobjc-arc -fno-modules "$work/probe.mm" "$lib" \
    -framework Foundation -framework Metal -o "$work/probe"
"$work/probe" "$shader"
