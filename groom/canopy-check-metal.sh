#!/bin/bash
# Optional macOS check. Pass a static library and a shader to test a linked build.
set -euo pipefail
source_dir="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/canopy.XXXXXX")"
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
    shader="$source_dir/canopy.metal"
elif [[ "$#" == 2 ]]; then
    lib="$1"
    shader="$2"
else
    echo 'Usage: bash canopy-check-metal.sh [static-library metal-source]' >&2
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

extern "C" int32_t canopy_sample(const float*,size_t,float*,size_t);
static void require(bool ok, NSString *why) {
    if(!ok) { fprintf(stderr,"%s\n",why.UTF8String); exit(2); }
}

// Independently resolve tangent and outward lift in double precision.
// Unlike the double cross in the package, subtract the projection.
static double slope(const float *p,int c) {
    double nn=std::hypot(double(p[6]),p[7],p[8]);
    double load=std::hypot(double(p[3]),p[4],p[5])*std::sqrt(double(p[9]));
    double scale=std::hypot(1.,load);
    double h=0.;
    for(int j=0;j<3;j++)h+=double(p[j])*p[j+6]/nn;
    h=std::max(0.,h);
    double y=h/std::hypot(scale,std::sqrt(double(p[10]))*h);
    return (p[c]-p[c+6]*h/nn)/scale+y*p[c+6]/nn;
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
kernel void canopyProbe(uint i [[thread_position_in_grid]],
                          device const float *rows [[buffer(0)]],
                          device packed_float3 *out [[buffer(1)]]) {
    device const float *p=rows+11*i;
    out[2*i]=canopy_slope(float3(p[0],p[1],p[2]),float3(p[3],p[4],p[5]),
                         float3(p[6],p[7],p[8]),p[9],p[10]);
    float3 normal=normalize(float3(p[6],p[7],p[8]));
    float3 link=(i%17==0 ? -normal : normalize(float3(p[0],p[1],p[2])));
    out[2*i+1]=canopy_contact(link,normal,.3f);
}
)MSL";
    auto lib=[gpu newLibraryWithSource:[src stringByAppendingString:[NSString stringWithUTF8String:probe]]
                              options:nil error:&err];
    require(lib!=nil,err.description);
    auto state=[gpu newComputePipelineStateWithFunction:[lib newFunctionWithName:@"canopyProbe"] error:&err];
    require(state!=nil,err.description);

    const float profiles[][2]={{0.f,.1875f},{.3f,0.f},{1.7f,2.f}};
    std::vector<float> rows;
    for(auto& profile:profiles)for(int j=0;j<=60;j++)for(int k=0;k<4;k++)for(int i=0;i<=32;i++){
        float angle=.1f*j,cs=std::cos(angle),sn=std::sin(angle);
        float a=(i-16)/3.f;
        rows.insert(rows.end(),{a,4*cs,sn, k==0?0.f:a,k==1?0.f:cs,k==2?0.f:sn,
                               cs,sn,.75f*k,profile[0],profile[1]});
    }
    const size_t n=rows.size()/11;
    std::vector<float> cpu(n*3,NAN);
    require(canopy_sample(rows.data(),rows.size(),cpu.data(),cpu.size())==1,@"Blood rejected valid rows");
    auto in=[gpu newBufferWithBytes:rows.data() length:rows.size()*sizeof(float) options:MTLResourceStorageModeShared];
    auto out=[gpu newBufferWithLength:2*cpu.size()*sizeof(float) options:MTLResourceStorageModeShared];
    require(in&&out,@"No Metal buffers");
    std::fill_n(static_cast<float*>(out.contents),2*cpu.size(),NAN);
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
        double expected=slope(rows.data()+11*i,j);
        double a=cpu[3*i+j],b=metal[6*i+j];
        require(std::isfinite(a)&&std::isfinite(b),@"Missing output");
        error=std::max({error,std::abs(a-expected),std::abs(b-expected)});
        delta=std::max(delta,std::abs(a-b));
    }
    double contact=0;
    for(size_t i=0;i<n;i++){
        auto p=rows.data()+11*i;
        auto q=metal+6*i+3;
        double nn=std::hypot(double(p[6]),p[7],p[8]),ll=std::hypot(double(p[0]),p[1],p[2]);
        double h=0.,height=0.,length=0.,aligned=0.;
        for(int j=0;j<3;j++){
            require(std::isfinite(q[j]),@"Missing contact");
            double normal=p[6+j]/nn,link=(i%17==0 ? -normal : p[j]/ll);
            h+=link*normal;
            height+=normal*q[j];
            length+=double(q[j])*q[j];
            aligned+=link*q[j];
        }
        // Fused arithmetic can leave a spurious tangent even at
        // the exact antipode. Check the chosen fallback, not just height.
        if(i%17==0){
            double x=p[6]/nn,y=p[7]/nn,z=p[8]/nn;
            bool useX=std::abs(x)<.8;
            double t[]={useX?0.:-z,useX?z:0.,useX?-y:x};
            double scale=std::sqrt(.91)/std::hypot(t[0],t[1],t[2]);
            for(int j=0;j<3;j++)
                contact=std::max(contact,std::abs(.3*p[6+j]/nn+scale*t[j]-q[j]));
        }
        double best=h>=.3 ? 1. : h*.3+std::sqrt(.91*std::max(0.,1.-h*h));
        contact=std::max({contact,std::abs(length-1.),std::abs(height-std::max(.3,h)),std::abs(aligned-best)});
    }
    if(contact>=1.e-5)fprintf(stderr,"contact error %.12g\n",contact);
    require(contact<1.e-5,@"Contact changed length, rise or the nearest direction");
    printf("{\"profiles\":3,\"rows\":%zu,\"max_blood_vs_metal\":%.10g,\"max_error\":%.10g,\"contact_error\":%.10g}\n",n,delta,error,contact);
    require(error<1e-5 && delta<1e-5,@"Unexpected bend");
} }
PROBE
xcrun clang++ -std=c++20 -O2 -fobjc-arc -fno-modules "$work/probe.mm" "$lib" \
    -framework Foundation -framework Metal -o "$work/probe"
"$work/probe" "$shader"
