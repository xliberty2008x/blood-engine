#include <metal_stdlib>
using namespace metal;

// For validated finite slopes in the working range of f32. Supply
// a nonzero normal. Scaling the normal does not change its direction.
inline float3 canopy_slope(float3 v, float3 ref, float3 normal, float crowd, float lift) {
    float gain=rsqrt(1.f+crowd*dot(ref,ref));
    float3 n=normalize(normal);
    float h=dot(n,v);
    if(h<=0.f || lift==0.f) return gain*v;
    float y=gain*h;
    return gain*(cross(n,cross(v,n))+n*(h*rsqrt(1.f+lift*y*y)));
}

// Closest unit direction satisfying dot(link,n) >= rise. The caller
// provides unit vectors and a rise in [-1,1]. At the exact antipode
// there is no preferred tangent, so choose a stable perpendicular axis.
inline float3 canopy_contact(float3 link, float3 n, float rise) {
    if(dot(link,n)>=rise) return link;
    float3 t=cross(n,cross(link,n));
    if(all(link == -n) || dot(t,t)<1.e-16f) t=cross(n,abs(n.x)<.8f ? float3(1,0,0) : float3(0,1,0));
    return n*rise+normalize(t)*sqrt(max(0.f,1.f-rise*rise));
}
