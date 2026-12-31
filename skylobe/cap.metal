#include <metal_stdlib>
using namespace metal;

// Same units as cap.blood. Call with finite values and unit vectors.
inline float skylobe_diffuse(float s, float x) {
    if (x<=-s) return 0.f;
    if (x>=s) return x*s*s;
    float c=sqrt((1.f-s)*(1.f+s));
    float h=sqrt((s-x)*(s+x));
    return max(0.f,(x*s*s*atan2(h,-x*c)+atan2(h,c)-c*h)/M_PI_F);
}
inline float skylobe_reflection(float s, float y, float spread) {
    if (s==0.f) return 0.f;
    float a=s*s/(1.f+sqrt((1.f-s)*(1.f+s)));
    float q=1.f-y;
    float w=min(1.f,spread*(s+.5f*spread));
    float d=a-q;
    if (w==0.f) return d>=0.f ? 1.f : 0.f;
    if (d>=w) return 1.f;
    if (d<=-w) return 0.f;
    return min(a/w,.5f+.5f*d/w);
}
