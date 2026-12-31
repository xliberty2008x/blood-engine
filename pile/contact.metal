#include <metal_stdlib>
using namespace metal;

// Direction in the frame of the support normal and a stable sliding tangent.
inline float2 pile_contact(float rise,float height,float span,float radius,float band) {
    float limit=(radius-height)/span;
    float k=min(band,1.f-limit), d=rise-limit;
    float y=rise;
    if(d<k) {
        float w=d+k;
        y=d<=-k ? limit : limit+.25f*w*(w/k);
    }
    float c=clamp(y,-1.f,1.f);
    return float2(c,sqrt((1.f-c)*(1.f+c)));
}

// Unit axis in a Y-up support frame. Use the follicle's preferred azimuth
// for nearly vertical compression. No frame-dependent random direction.
inline float3 pile_link(float3 axis,float2 guide,float height,float span,float radius,float band) {
    float2 bend=pile_contact(axis.y,height,span,radius,band);
    if(bend.x==axis.y)return axis;
    float2 slide=axis.xz;
    if(dot(slide,slide)<1.e-6f)slide=dot(guide,guide)>1.e-9f ? guide : float2(1,0);
    slide=normalize(slide)*bend.y;
    return float3(slide.x,bend.x,slide.y);
}
