
// Perspective projection of the swept length during an open shutter.
// Use the subject depth buffer for rain, splashes and surface waves.
struct RainData {float4 p,q,style;};
struct RainV { float4 position [[position]];float2 uv;float4 style; };
vertex RainV rainVertex(uint ix [[vertex_id]],uint i [[instance_id]],
        device const RainData* src [[buffer(0)]],constant View& v [[buffer(1)]]) {
    RainData d=src[i];
    float2 corner=float2((ix&1u)?1.:-1.,(ix&2u)?1.:-1.);
    float3 a=d.p.xyz,b=d.q.xyz;
    float radius=d.p.w;
    if(d.q.w==1.){
        float3 p=a+1.15*radius*float3(corner.x,0.,corner.y);
        return RainV{project(p,v),corner*1.15,float4(d.style.x,1.,d.style.y,0.)};
    }
    float4 h=project(a,v);
    float3 axis=b-a;
    float L=length(axis);
    float3 V=viewDir(a,v);
    float3 side=cross(V,axis);
    float3 w=length(side)>.00001?normalize(side):v.right.xyz;
    float3 along=L>.00001?axis/L:v.up.xyz;
    float px=max(.001,h.w/v.lens.w);
    float halfWidth=radius+px*.74;
    float3 p=mix(a,b,(corner.x+1.)*.5)+corner.y*halfWidth*w+corner.x*halfWidth*along;
    float edge=1.-smoothstep(12.,24.,abs(dot(v.eye.xyz,p-v.aim.xyz)));
    float alpha=d.style.x*(radius/halfWidth)*edge*smoothstep(0.,.48,h.w);
    float3 key=normalize(V+v.key.xyz);
    return RainV{project(p,v),corner,float4(alpha,d.q.w,abs(dot(key,along)),px/halfWidth)};
}
fragment float4 rainPixel(RainV in [[stage_in]],constant View& v [[buffer(1)]]){
    float2 q=in.uv;
    if(in.style.y==1.){
        float dist=length(q);
        float w=max(.032,min(.4,fwidth(dist)));
        float edge=1.-smoothstep(.026,.038+w,abs(dist-.91));
        float glint=.43+.57*abs(dot(q,normalize(v.key.xz)));
        return float4(float3(.57,.77,.93),in.style.x*glint*edge);
    }
    float opacity=exp(-3.85*q.y*q.y)*(1.-smoothstep(.45,1.,abs(q.x)));
    float3 shine=mix(float3(.41,.64,.83),float3(.94,.988,1.),in.style.z);
    return float4(shine,opacity*in.style.x);
}

// The terminal fraction of the retained film is drawn as capillary beads
// on a stable subset of exposed guard tips. No separate source of liquid.
struct Pearl {float4 clip [[position]];float2 uv;float3 p;float amount;};
vertex Pearl beadVertex(uint ix [[vertex_id]],uint k [[instance_id]],constant View& v [[buffer(1)]],
                   device const FreeFiber* predicted [[buffer(10)]],device const SolvedFiber* solved [[buffer(11)]]){
    Fiber f=tuftResult(predicted[k*19],solved[k*19]);
    float2 q=float2((ix&1u)?1.:-1.,(ix&2u)?1.:-1.);
    float w=smoothstep(.13,.88,f.wet)*smoothstep(.08,.34,f.step)*smoothstep(.03,.85,f.shade.x);
    float3 p=globalPoint(fiberKnot(f,3u),v);
    float r=pow(max(0.,w),.333333)*min(.049,f.radius*6.8);
    float3 surface=p+r*(v.right.xyz*q.x+v.up.xyz*q.y);
    return Pearl{project(surface,v),q,p,w};
}
fragment float4 beadColor(Pearl in [[stage_in]],constant View& v [[buffer(1)]],depth2d<float> sh [[texture(1)]]){
    float d=dot(in.uv,in.uv);
    if(d>1.)discard_fragment();
    float3 V=viewDir(in.p,v),L=v.key.xyz;
    float3 N=normalize(in.uv.x*v.right.xyz+in.uv.y*v.up.xyz+sqrt(1.-d)*V);
    float key=pow(saturate(dot(normalize(V+L),N)),39.)*visible(sh,in.p,.001,v);
    float rim=d*d*d;
    float sky=saturate(reflect(-V,N).y);
    float3 c=mix(float3(.021,.026,.031),float3(.43,.61,.79),sky);
    return float4(c+2.85*key*v.lightColor.rgb+.22*rim,in.amount*(.61+.26*rim));
}
