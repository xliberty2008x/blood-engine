
// A soft capsule for a tumbling hair, a tapered irregular flake for dust.
// Each instance is also projected onto the floor along the window direction.
struct DustInstance { float4 center,axis,style; };
struct DriftVarying {
    float4 clip [[position]];
    float2 q;
    float4 shade,shape;
    float3 center;
};
vertex DriftVarying driftVertex(uint k [[vertex_id]],uint i [[instance_id]],
        device const DustInstance *data [[buffer(0)]],constant View& v [[buffer(1)]]){
    DustInstance d=data[i];
    float3 p=d.center.xyz;
    float4 clip=project(p,v);
    float px=max(.0001,clip.w/v.lens.w);
    float2 corner=float2((k&1u)?1.:-1.,(k&2u)?1.:-1.);
    float radius=d.center.w;
    float feather=.745*px;
    float t=d.style.z;
    if(k>=4u){
        // A wider, paler penumbra with separation from the wood.
        float3 L=v.key.xyz;
        float3 foot=p-L*(p.y/L.y);
        float width=1.38*radius+.91*v.lightColor.w*p.y/L.y+feather;
        float amount=1.25*d.style.x*radius/width*(1.-smoothstep(.28,.9,p.y));
        float2 q=corner*2.;
        float2 direction=normalize(L.xz);
        foot.xz+=width*(direction*q.x/L.y+float2(-direction.y,direction.x)*q.y);
        return DriftVarying{project(foot,v),q,float4(-1.,amount,0.,0.),float4(0.),p};
    }
    float2 a=float2(dot(v.right.xyz,d.axis.xyz),dot(v.up.xyz,d.axis.xyz));
    float span=length(a);
    bool hair=dot(d.axis.xyz,d.axis.xyz)>0.;
    float2 u=hair&&span>.000001?a/span:float2(cos(d.style.w),sin(d.style.w));
    float curl=hair?.145*span*t:0.;
    float stretch=hair?1.:1.14+.41*t;
    float2 q=corner*(float2(span,abs(curl))+radius*(hair?1.:1.48)+feather);
    float2 offset=u*q.x*stretch+float2(-u.y,u.x)*q.y/stretch;
    clip.xy+=offset*float2(v.right.w,v.up.w);
    float coverage=min(1.,radius/feather)*min(1.,(radius+span)/feather);
    float4 shade=float4(d.axis.w,d.style.x*coverage,t,hair?1.:0.);
    return DriftVarying{clip,q,shade,float4(span,radius,curl,feather),p};
}
fragment float4 driftColor(DriftVarying in [[stage_in]],constant View& v [[buffer(1)]],
        depth2d<float> sh [[texture(1)]]){
    float lit=visible(sh,in.center,.00035,v)*windowLight(in.center,v);
    if(in.shade.x<0.){
        float density=exp(-1.53*dot(in.q,in.q));
        return float4(.037*v.sky.rgb,density*in.shade.y*(.27+.62*lit));
    }
    float span=in.shape.x,r=in.shape.y,aa=in.shape.w;
    float along=saturate(abs(in.q.x)/max(.000001,span));
    float bend=(1.-along*along)*in.shape.z;
    float dist=length(float2(max(0.,abs(in.q.x)-span),in.q.y-bend));
    float t=in.shade.z;
    float radius=max(aa,r);
    float uneven=1.;
    float tipFade=1.;
    if(in.shade.w>.5){
        float tip=smoothstep(.16,1.,along);
        radius=max(aa,r*(1.-.49*tip));
        tipFade=.86-.61*tip;
        uneven=.89+.12*cos(1.2*t+along*3.5);
    }else{
        // Vary the contour and the light on each tiny flake, continuously
        // in its own coordinates. No frame-space noise on the silhouette.
        float2 q=in.q/radius;
        float wedge=clamp(.82+.27*q.x*t+.11*abs(q.y)-.23*q.x*q.y,.41,1.3);
        radius*=mix(1.,wedge,smoothstep(.4,1.8,r/aa));
        uneven=clamp(.84+.18*t-.37*q.y+.17*q.x,.34,1.16);
    }
    float opacity=in.shade.y*tipFade*(1.-smoothstep(radius-aa,radius+aa,dist));
    float back=max(0.,-dot(viewDir(in.center,v),v.key.xyz));
    float3 pigment=mix(float3(.036,.029,.027),float3(.91,.819,.697),pow(in.shade.x,1.68));
    pigment*=float3(1.+.14*t,1.-.04*t,1.-.23*t);
    float3 diffuse=.69*v.sky.rgb+.093*v.sky.w+v.lightColor.rgb*v.key.w*lit*(.76+.57*back*back);
    if(v.climate.z>0.){
        float wet=v.climate.w;
        pigment=mix(pigment,float3(.56,.72,.89),wet);
        diffuse+=wet*.72*pow(saturate(dot(viewDir(in.center,v),-v.key.xyz)),2.);
        opacity*=1.-.64*wet;
    }
    return float4(tonemap(pigment*diffuse*uneven),opacity);
}
