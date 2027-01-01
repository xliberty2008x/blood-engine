// The camera and both shadow passes share the current, deformed mesh.
constant float lightScale=.0275;
constant float depthScale=.0175;
constant float floorScale=.035;
float4 shadowClip(float3 p,constant View& v){
    float3 s=p-float3(0,6,v.motion.x);
    return float4(2.*lightScale*float2(dot(s,v.horizontal.xyz),dot(s,v.vertical.xyz)),
                  .5-dot(s,v.key.xyz)*depthScale,1.);
}
vertex float4 lightVertex(uint i [[vertex_id]],device const Skin* mesh [[buffer(0)]],constant View& v [[buffer(1)]]){
    return shadowClip(globalPoint(mesh[i].p,v),v);
}
// Read the first surface seen from below, including the moving toes.
vertex float4 undersideVertex(uint i [[vertex_id]],device const Skin* mesh [[buffer(0)]],constant View& v [[buffer(1)]]){
    float3 p=rotateY(mesh[i].p,v.motion.y);
    return float4(2.*floorScale*p.xz,(p.y+1.)/32.,1.);
}

constant float2 disk[40]={
    {0.70711,0.00000},{-0.90309,0.82730},{0.13823,-1.57508},{1.13828,1.48469},
    {-2.08889,-0.36950},{1.97878,-1.25874},{-0.66186,2.46210},{-1.26225,-2.43038},
    {2.73857,1.00012},{-2.84902,1.17604},{1.37342,-2.93491},{1.01492,3.23573},
    {-3.05898,-1.77274},{3.58854,-0.78893},{-2.19003,3.11509},{-0.50595,-3.90436},
    {3.10602,2.61776},{-4.17973,0.17284},{3.04879,-3.03395},{-0.20398,4.41117},
    {-2.90093,-3.47629},{4.59540,0.61830},{-3.89367,2.70912},{1.06398,-4.72948},
    {2.46092,4.29463},{-4.81086,-1.53480},{4.67314,-2.15911},{-2.02452,4.83749},
    {-1.80684,-5.02348},{4.80781,2.52685},{-5.34027,1.40768},{3.03544,-4.72081},
    {0.96559,5.61851},{-4.57606,-3.54396},{5.85362,-0.48496},{-4.04608,4.37370},
    {0.02947,-6.04145},{4.11444,4.53557},{-6.17836,-0.57261},{5.00630,-3.79960}
};
constexpr sampler nearestZ(coord::normalized,address::clamp_to_edge,filter::nearest);
// Filter the blocker depth used for penumbra size. A nearest-only
// estimate jumps by a full texel under moving subpixel fibres. Actual
// visibility below still compares each light ray against depth.
constexpr sampler linearZ(coord::normalized,address::clamp_to_edge,filter::linear);
constexpr sampler shadowTest(coord::normalized,address::clamp_to_edge,filter::linear,compare_func::less_equal);
float visible(depth2d<float> map,float3 p,float bias,constant View& v){
    if(v.horizontal.w==0.)return 1.;
    float3 q=shadowClip(p,v).xyz;
    float2 xy=q.xy*float2(.5,-.5)+.5;
    float separation=0.;
    for(int i=0;i<4;i++){
        float dz=q.z-bias-map.sample(linearZ,xy+disk[i]*.0013);
        separation+=max(0.,dz);
    }
    float width=.045+min(.34,separation*(.25/depthScale)*v.lightColor.w);
    float vis=0.;
    for(int i=0;i<9;i++)
        vis+=map.sample_compare(shadowTest,xy+disk[i]*(width*lightScale/3.),q.z-bias);
    return vis/9.;
}
// Slope-correct the receiver for *each* tap. At grazing angles one side
// of the penumbra otherwise appears to dig into the ground.
float floorVisibility(depth2d<float> map,float3 p,constant View& v){
    float3 q=shadowClip(p,v).xyz;
    float2 uv=q.xy*float2(.5,-.5)+.5;
    if(max(abs(q.x),abs(q.y))>=1.2 || q.z<=0.)return 1.;
    float slope=-depthScale*v.vertical.y/v.key.y;
    float sum=0.,weight=0.;
    for(int i=0;i<12;i++){
        float2 d=disk[i]*(.047+.057*float(i));
        float dz=q.z+slope*d.y-map.sample(nearestZ,uv+d*lightScale);
        float w=smoothstep(.0,.00046,dz)/(1.+dot(d,d));
        sum+=max(dz,0.)*w;weight+=w;
    }
    // Even a lone shallow sample is evidence of a nearby blocker.
    // A large default gap creates an artificial halo at contact edges.
    float separation=sum/max(.0001,weight)/depthScale;
    float penumbra=.046+v.lightColor.w*min(20.,separation);
    float visibility=0.;
    for(int i=0;i<40;i++){
        float2 d=disk[i]*(penumbra*.158114);
        float2 t=uv+d*lightScale;
        float depth=q.z+slope*d.y-.00034;
        // Beyond the far plane an empty texel must still return light.
        visibility+=map.sample_compare(shadowTest,t,min(.99999,depth));
    }
    return visibility/40.;
}
// Filter the *attenuation*, not the raw height. Averaging depth would
// let an empty floor texel erase a whole toe at the next mip level.
kernel void heightFalloff(depth2d<float,access::read> h [[texture(0)]],
                          texture2d<float,access::write> output [[texture(1)]],
                          uint2 pos [[thread_position_in_grid]]){
    float y=max(0.,32.*h.read(pos)-1.);
    output.write(float4(exp(-.29*y)),pos);
}
float floorAO(texture2d<float> floorMap,float2 r,float occ){
    float2 uv=r*float2(floorScale,-floorScale)+.5;
    constexpr sampler area(coord::normalized,address::clamp_to_edge,filter::linear,mip_filter::linear);
    float fine=floorMap.sample(area,uv,level(2.55)).r;
    float broad=0.;
    for(int i=0;i<12;i++)
        broad+=floorMap.sample(area,uv+disk[i]*.032,level(4.98)).r;
    return exp(-.85*occ-.49*fine-1.53*broad/12.);
}
// Project a large, divided window in the fixed light frame. Both the
// ground and moving subject cross the same band of light.
float windowLight(float3 p,constant View& v){
    if(v.climate.z>.5)return .884;
    p.z+=v.aim.w;
    float along=dot(p,v.horizontal.xyz);
    float crossbar=dot(p,v.vertical.xyz);
    float edge=(1.-smoothstep(8.,13.,abs(along)))*(1.-smoothstep(10.,15.,abs(crossbar-2.)));
    float frame=.64+.36*smoothstep(.12,1.55,abs(along+4.8));
    frame*=.69+.31*smoothstep(.14,1.11,abs(crossbar+3.8));
    return .18+.82*edge*frame;
}
// Shared fill sources. Positions stay fixed in the room. An overcast
// sky replaces most of the directional fill as the weather changes.
struct BounceGlobe { float3 axis; float sine; float3 L; };
inline BounceGlobe bounceGlobe(float3 point, int panel, constant View& v){
    float3 centre=panel==0 ? float3(5.7f,7.5f,31.f) : float3(1.3f,5.5f,31.f);
    float3 d=centre-point;
    float inv=rsqrt(max(1.e-5f,dot(d,d)));
    float radius=panel==0 ? 9.2f : 1.49f;
    float strength=v.vertical.w<.5f?1.f:(v.vertical.w<1.5f?.34f:.20f);
    strength=mix(strength,.28f,saturate(v.climate.z));
    float3 radiance=panel==0 ? float3(6.6f,8.2f,9.5f) : float3(89.f,96.f,106.f);
    return BounceGlobe{d*inv,min(1.f,radius*inv),strength*radiance};
}
inline float3 diffuseFill(float3 p, float3 n, constant View& v){
    BounceGlobe a=bounceGlobe(p,0,v), b=bounceGlobe(p,1,v);
    return a.L*skylobe_diffuse(a.sine,dot(n,a.axis))+b.L*skylobe_diffuse(b.sine,dot(n,b.axis));
}
float3 velvet(float3 color,float3 p,float3 n,float3 eye,float shadow,float h,constant View& v){
    float3 L=v.key.xyz;
    float ndl=dot(n,L);
    float tip=smoothstep(.0,.82,h);
    float direct=windowLight(p,v)*v.key.w*saturate((ndl+.245)/1.245);
    float3 sun=v.lightColor.rgb*direct*(.057+.943*shadow);
    float3 floorTint=float3(.242,.165,.109)*v.sky.w;
    float3 room=mix(floorTint,v.sky.rgb,saturate(.55+n.y*.64));
    float bounce=saturate(dot(n,normalize(float3(-L.x,.25,-L.z))));
    float3 reflected=mix(float3(.31,.23,.153),float3(.31,.19,.113),step(1.5,v.vertical.w));
    float rim=pow(1.-saturate(dot(n,eye)),3.);
    float ao=(.36+.64*smoothstep(.01,1.9,p.y))*(.73+.27*shadow);
    // Large side opening. The warm board return decreases with height.
    float gate=saturate(dot(n,normalize(float3(.48,.48,.82))));
    float3 fill=v.sky.rgb*(.22+.66*gate)*gate;
    float3 ambient=room*(.73+.21*tip)+reflected*(bounce*bounce)*(.59+.34*rim)+fill;
    ambient+=floorTint*saturate(-n.y)*(.53/(1.+.16*max(0.,p.y)));
    ambient+=diffuseFill(p,n,v)*(.74+.26*tip);
    float contact=mix(.41,1.,smoothstep(.0,.74,p.y));
    float3 result=color*(ambient*ao+sun*contact)*(.63+.39*tip);
    float edgeLit=saturate(dot(L,-eye));
    float3 veil=v.key.w*v.lightColor.rgb*(edgeLit*edgeLit)*smoothstep(-.85,.04,ndl);
    return result+rim*(.09*v.sky.rgb+.21*sun+.37*veil*shadow)*(.35+.65*tip);
}
