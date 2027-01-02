#include <metal_stdlib>
using namespace metal;

// Same normalized arc, coordinate frame and units as drape_slope in Blood.
inline float3 drape_slope(float3 axis,float3 a,float3 b,float span,float density,float ei,float t) {
    float k=t*span*span*span*density/ei;
    float allLoad=k*(3.f-t*(3.f-t))/6.f;
    float root=k*(4.f-t*(6.f-t*(4.f-t)))/24.f;
    float3 slope=a*root+b*(allLoad-root);
    return slope-axis*dot(slope,axis);
}
