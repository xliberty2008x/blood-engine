#include <metal_stdlib>
using namespace metal;

inline uint3 fleece_key(float3 cell) {
    uint3 u=select(as_type<uint3>(cell),uint3(0),cell==0.f);
    return (u^(u>>16u))*uint3(0x9e3779b1u,0x85ebca77u,0xc2b2ae3du);
}
inline float3 fleece_corner(uint h) {
    h=(h^(h>>16u))*0x7feb352du;
    h=(h^(h>>15u))*0x846ca68bu;
    h^=h>>16u;
    return (float3(uint3(h,h>>10u,h>>20u)&1023u)-511.5f)/512.f;
}

inline float3 fleece_field(float3 p,uint seed) {
    float3 cell=floor(p),t=p-cell;
    float3 u=t*t*(3.f-2.f*t);
    uint3 lo=fleece_key(cell),hi=fleece_key(cell+1.f);
    uint4 xy=uint4(lo.x,hi.x,lo.x,hi.x)^uint4(lo.y,lo.y,hi.y,hi.y)^seed;
    uint4 a=xy^lo.z,b=xy^hi.z;
    float3 x=mix(mix(fleece_corner(a.x),fleece_corner(a.y),u.x),
                 mix(fleece_corner(a.z),fleece_corner(a.w),u.x),u.y);
    float3 y=mix(mix(fleece_corner(b.x),fleece_corner(b.y),u.x),
                 mix(fleece_corner(b.z),fleece_corner(b.w),u.x),u.y);
    return mix(x,y,u.z);
}

inline float4 fleece_profile(float3 a,float3 b,float detail,float3 amp,uint seed) {
    float3 d=amp*mix(fleece_field(a,seed),fleece_field(b,seed^0x27d4eb2du),detail);
    float l=1.f+d.x;
    return float4(l,1.f/l,d.y,1.f+d.z);
}
