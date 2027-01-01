#include <metal_stdlib>
using namespace metal;

// Vertex stage. Input radius and transition bounds are in screen pixels.
// Result: fraction resolved per sample, box width relative to one pixel.
inline float2 subpixel_filter(float radius_px,float lo,float hi,float scale) {
    float u=smoothstep(lo,hi,radius_px);
    return float2(u,mix(1.f,scale,u));
}

// Fragment stage. Interpolate center and per-sample values separately,
// both without perspective correction. At a tapered silhouette the center
// may lie beyond a triangle even when one of its samples is inside.
inline float2 subpixel_band(float2 center,float3 sampleBand) {
    float2 band=mix(center,sampleBand.xy,saturate(sampleBand.z));
    return float2(max(0.f,band.x),band.y);
}
