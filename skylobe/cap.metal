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
    float c=sqrt((1.f-s)*(1.f+s));
    float a=s*s/(1.f+c);
    float w=min(1.f,spread*(s+.5f*spread));
    float d=y-c;
    // Near the cap edge y-c loses the bits needed by narrow filters.
    // Rationalise y-c and retain the rounding residual of the larger square.
    if (y>=0.f) {
        float hi=max(s,y), lo=min(s,y);
        float prod=hi*hi;
        float z=prod-1.f;
        float err=fma(hi,hi,-prod);
        // Subtraction of 1 is exact for prod in [0.5, 1]. Below that
        // interval subtract a half per square, with no cancellation.
        float numerator=prod<.5f ? fma(lo,lo,-.5f)+fma(hi,hi,-.5f) : fma(lo,lo,z)+err;
        if (y+c>0.f) d=numerator/(y+c);
    }
    if (w==0.f) return d>=0.f ? 1.f : 0.f;
    if (d>=w) return 1.f;
    if (d<=-w) return 0.f;
    return min(a/w,.5f+.5f*d/w);
}
