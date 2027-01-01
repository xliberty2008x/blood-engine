// Include in a Metal translation unit after metal_stdlib.
// Panel coordinates are relative to its centre, in a common local scale.
inline float glintAxis(float p, float r, float lo, float hi) {
    if (lo >= hi) return 0.f;
    float a=clamp((lo-p)/r,-1.f,1.f), b=clamp((hi-p)/r,-1.f,1.f);
    float2 neg=min(float2(a,b),float2(0.f)), pos=max(float2(a,b),float2(0.f));
    return (neg.y-neg.x)*(1.f+.5f*(neg.x+neg.y))+
           (pos.y-pos.x)*(1.f-.5f*(pos.x+pos.y));
}

inline float glintArea(float2 xy, float2 halfExtent, float2 footprint, float2 band) {
    float x=glintAxis(xy.x,footprint.x,-halfExtent.x,halfExtent.x);
    float y=glintAxis(xy.y,footprint.y,max(-halfExtent.y,band.x),min(halfExtent.y,band.y));
    return saturate(x*y);
}

// Intersect z(t)*h >= +/-depth*y(t) at a fixed horizontal panel coordinate.
// z,y are pairs (intercept, slope) for the direction Q + t*V in socket space.
inline float2 glintBand(float2 h, float depth, float2 z, float2 y, float span) {
    if (h.x+h.y<=0.f) return float2(0.f);
    float2 c=h*z.x+float2(1.f,-1.f)*(depth*y.x);
    float2 m=h*z.y+float2(1.f,-1.f)*(depth*y.y);
    float2 cut=float2(-span,span);
    for(uint j=0;j<2;j++) {
        if(m[j]>0.f) cut.x=max(cut.x,-c[j]/m[j]);
        else if(m[j]<0.f) cut.y=min(cut.y,-c[j]/m[j]);
        else if(c[j]<0.f) return float2(0.f);
    }
    return cut.x<cut.y ? cut : float2(0.f);
}
