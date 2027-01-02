#include <metal_stdlib>
using namespace metal;

// Evaluate in rest coordinates divided by the cell spacing. Supply
// a conservative pixel width in the same coordinates. Small features
// lose contrast as they approach the pixel footprint.
inline float cushionGrain(float3 p,float footprint) {
    float keep=1.f-smoothstep(.07f,.42f,footprint);
    if (keep==0.f) return .5f;
    float3 cell=floor(p),local=p-cell;
    float sum=0.f,energy=0.f;
    for(int i=-1;i<=1;i++) for(int j=-1;j<=1;j++) for(int k=-1;k<=1;k++){
        float3 shift=float3(i,j,k);
        float3 q=fract((cell+shift)*float3(.11369f,.12771f,.10713f));
        q+=dot(q,q.zxy+17.23f);
        float3 d=shift+(.22f+.56f*fract((q.xyz+q.yxx)*q.zyx))-local;
        float3 e=abs(d);
        // Sites enter or leave the stencil at distance >=1.22.
        // The current cell always has a nonzero contribution.
        float gate=1.f-smoothstep(.81f,1.21f,max(e.x,max(e.y,e.z)));
        float weight=gate*exp2(-8.f*dot(d,d));
        sum+=weight;
        energy+=weight*weight;
    }
    float grain=smoothstep(.24f,1.f,energy/(sum*sum));
    return mix(.5f,grain,keep);
}
