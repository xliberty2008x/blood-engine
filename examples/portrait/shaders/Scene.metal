#include <metal_stdlib>
using namespace metal;
struct Skin { packed_float3 p,n; };
struct Guide { packed_float3 dir; float len,sag,zone; };
struct Seed { uint a,b,c; float x,y,len,phase,tone; };
struct View {
    float4 right,up,eye,aim;       // scales, aspect and time in .w
    float4 motion;                // travel, yaw, pixel width, vocal effort
    float4 paws[4],face[3],gaze[2],lens,mouth[2],key,lightColor,sky,horizontal,vertical,weather,climate,catchment[15],water[15],pupil,seat[2],coatTint;
};
struct Vertex {
    float4 clip [[position]];
    float3 p,n;
    float2 uv;
    float level,tint;
    float3 rest;
    float3 strand;
};
float3 rotateY(float3 v,float a){
    float c=cos(a),s=sin(a);
    return float3(c*v.x+s*v.z,v.y,c*v.z-s*v.x);
}
float3 globalPoint(float3 p,constant View& v){
    return rotateY(p,v.motion.y)+float3(0,0,v.motion.x);
}
float4 project(float3 p,constant View& v){
    float3 d=p-v.aim.xyz;
    float z=dot(d,v.eye.xyz),w=1.-z*v.lens.x;
    // The sampled rays agree at z = focus. A nearer point moves in
    // the direction opposite to the pupil offset in the projected image.
    float2 xy=float2(dot(d,v.right.xyz),dot(d,v.up.xyz))+(v.lens.y-z)*v.pupil.zw;
    return float4(xy*float2(v.right.w,v.up.w),.5*w-z*.012,w);
}
float3 viewDir(float3 p,constant View& v){
    float3 offset=v.right.xyz*v.pupil.x+v.up.xyz*v.pupil.y;
    return normalize(v.eye.xyz-(p-v.aim.xyz-offset)*v.lens.x);
}

// Water attached to the moving body proxies, in the local frame.
// Blend neighboring patches at their shoulders to avoid cell boundaries.
float coatWet(float3 p,float3 n,constant View& v) {
    if(v.climate.x<=0.)return 0.;
    float4 a=max(float4(n.y,n.x,-n.x,-n.y),0.);
    a+=float4(.12,.07,.07,.025)+n.z*n.z*float4(.14,.32,.32,.04);
    a/=dot(a,float4(1.));
    float4 sum=0.; float den=0.;
    for(int i=0;i<15;i++){
        float3 d=p-v.catchment[i].xyz;
        float w=v.catchment[i].w/(dot(d,d)+.62*v.catchment[i].w);
        w*=w; w*=w;
        den+=w; sum+=w*v.water[i];
    }
    return saturate(dot(sum,a)/max(den,.000001));
}
