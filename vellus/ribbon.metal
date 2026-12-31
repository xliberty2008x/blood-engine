#include <metal_stdlib>
using namespace metal;

// Coordinates in the same rest lattice and seed as vellus_guide in Blood.
inline float vellus_lattice(float2 ij,uint seed) {
    uint x=ij.x==0.f?0u:as_type<uint>(ij.x);
    uint y=ij.y==0.f?0u:as_type<uint>(ij.y);
    uint h=(x^(x>>16))*0x9e3779b1u ^ (y^(y>>16))*0x85ebca77u ^ seed;
    h=(h^(h>>16))*0x7feb352du;
    h=(h^(h>>15))*0x846ca68bu;
    return float((h^(h>>16))>>8)*(1.f/8388608.f)-1.f;
}

inline float2 vellus_guide(float2 xy,uint seed) {
    float2 ij=floor(xy);
    float2 t=xy-ij;
    float2 q=min(t,1.f-t);
    float2 s=q*q*q*(10.f+q*(6.f*q-15.f));
    float2 f=select(1.f-s,s,t<.5f);
    float a=mix(vellus_lattice(ij,seed),vellus_lattice(ij+float2(0,1),seed),f.y);
    float b=mix(vellus_lattice(ij+float2(1,0),seed),vellus_lattice(ij+1.f,seed),f.y);
    float k=t.x*(1.f-t.x);
    return float2(mix(a,b,f.x),7.5f*k*k*(b-a));
}

// Scale the radius in surface space, before adding the screen footprint.
// Use the same factor for the light and the camera.
inline float vellus_emergence(float phase,float hidden) {
    return 1.f-saturate(hidden)*(1.f-smoothstep(0.f,1.f,phase));
}

// At either ribbon vertex use side -1 or +1. Offset the projected position
// by edge.y pixels along the projected across-axis. Interpolate edge.xy
// without perspective correction and evaluate coverage in the fragment.
inline float2 vellus_edge(float radius,float side) {
    return float2(radius,side*(radius+.5f));
}

inline float vellus_coverage(float2 edge) {
    float d=abs(edge.y);
    float overlap=edge.x<=.5f ? edge.x+(.5f-d) : (edge.x-d)+.5f;
    return clamp(overlap,0.f,2.f*min(.5f,edge.x));
}
