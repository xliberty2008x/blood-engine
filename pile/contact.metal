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
    // Resolve the azimuth only when the projection is large enough
    // compared with the *new* tangent. Turn on a unit circle so even
    // opposite directions never interpolate through a zero vector.
    float reach=length(slide);
    if(reach<=.015f*bend.y) {
        slide=dot(guide,guide)>1.e-9f ? normalize(guide) : float2(1,0);
    } else if(reach<.21f*bend.y) {
        float2 g=dot(guide,guide)>1.e-9f ? normalize(guide) : float2(1,0);
        float2 q=float2(-g.y,g.x);
        float across=dot(q,slide), along=dot(g,slide);
        float phi=(across==0.f && along<0.f) ? M_PI_F : atan2(across,along);
        float angle=phi*smoothstep(.015f*bend.y,.21f*bend.y,reach);
        slide=g*cos(angle)+q*sin(angle);
    } else slide=normalize(slide);
    slide*=bend.y;
    return float3(slide.x,bend.x,slide.y);
}
