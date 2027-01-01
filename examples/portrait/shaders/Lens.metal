// The distance to the plane, in world units, with the viewer on +Z.
// d = .5 - z * slope / (1 - z/distance). The same slope is used in project().
float axialDepth(float raw, float inverseD) {
    return (.5-raw)/max(.001,.012+inverseD*(.5-raw));
}
float focusRadius(float z, constant View& v) {
    return min(11.0,abs(z-v.lens.y)*v.lens.z*v.lens.x/max(.18,1.-z*v.lens.x));
}
constant float2 taps[16] = {
    {-.11,.16},{.37,.06},{-.26,-.29},{.05,.44},
    {.34,-.41},{-.55,.1},{.54,.31},{-.13,-.62},
    {-.41,.58},{.71,-.23},{-.71,-.32},{.28,.79},
    {.33,-.81},{-.86,.36},{.86,.46},{-.38,-.9}
};
// Coefficients packed by Blood photometry_fit. Inputs are linear HDR.
// Evaluate after aperture integration, before sRGB conversion at display.
float3 sensorResponse(float3 rgb,constant float* c){
    float3 x=max(rgb,0.)*float3(c[0],c[1],c[2]);
    return x*(x+c[3])/(x*(x+c[4])+c[5]);
}
fragment float4 lensResolve(float4 pos [[position]],constant View& v [[buffer(1)]],
        texture2d<float> plate [[texture(0)]],depth2d<float> zbuffer [[texture(1)]],constant float* camera [[buffer(2)]]) {
    constexpr sampler tex(coord::pixel,address::clamp_to_edge,filter::linear);
    constexpr sampler point(coord::pixel,address::clamp_to_edge,filter::nearest);
    float2 xy=pos.xy;
    float2 size=float2(plate.get_width(),plate.get_height());
    float3 rgb=plate.sample(tex,xy).rgb;
    float raw=zbuffer.sample(point,xy);
    bool wall=raw>.998;
    float z=axialDepth(raw,v.lens.x);
    float radius=wall?1.45:focusRadius(z,v);
    float aperture=step(.00001,v.lens.z);
    radius*=aperture;
    // Keep the complete aperture pattern across the focus transition.
    // The inner eight samples alone undersample narrow strand silhouettes.
    float r=max(v.lens.z<0.?.49:.91,radius);
    // Soft optical response even for the focused plane. Reject near or far
    // layers at silhouettes instead of washing dark fur into a bright floor.
    float wsum=mix(v.lens.z<0.?6.:2.5,1.,smoothstep(.68,1.35,radius));
    float3 sum=rgb*wsum;
    for(int i=0;i<16;i++){
        float2 p=xy+r*taps[i];
        float d=zbuffer.sample(point,p);
        float dz=abs(d-raw);
        float w=1.-.97*smoothstep(.003,.011,dz);
        float3 value=plate.sample(tex,p).rgb;
        sum+=w*value;
        wsum+=w;
    }
    rgb=sum/wsum;
    // Short-range screen-space cavity term with a smooth range cutoff.
    // Reject the horizon, the far side of the head and isolated foreground hairs.
    if(!wall && v.lens.z>=0.){
        float ao=0.;
        float span=clamp(.186*v.lens.w,5.,32.);
        for(int i=0;i<8;i++){
            float2 off=taps[2*i]*span;
            float near=zbuffer.sample(point,xy+off);
            float far=zbuffer.sample(point,xy-off);
            float x=(raw-near)*83.333,y=(raw-far)*83.333;
            float delta=length(off)/v.lens.w;
            float fade=1.-smoothstep(.09,.68,max(abs(x),abs(y)));
            ao+=fade*smoothstep(.22,1.6,(x+y)/(.028+delta));
        }
        rgb*=1.-.036*ao;
    }
    float2 vpos=(xy-.5*size)/size;
    float falloff=1.-.58*dot(vpos,vpos);
    // Lens scatter redistributes a small fraction of light from the
    // same high dynamic range image. Normalized weights preserve flat fields.
    constexpr sampler area(coord::normalized,address::clamp_to_edge,filter::linear,mip_filter::linear);
    float footprint=log2(max(1.,size.y/480.));
    float3 halo=plate.sample(area,xy/size,level(1.6+footprint)).rgb*.51
               +plate.sample(area,xy/size,level(3.3+footprint)).rgb*.32
               +plate.sample(area,xy/size,level(5.1+footprint)).rgb*.17;
    rgb=mix(rgb,halo,camera[6]);
    float grain=hash21(xy)-.5;
    float3 display=sensorResponse(rgb*falloff,camera);
    return float4(max(float3(0),display+grain*.0038*sqrt(max(.0,display))),1);
}

// Each view has its own occlusion, normals and highlights. Only ungraded
// linear radiance is combined. The first pass ignores previous exposures.
kernel void accumulateRadiance(texture2d<float, access::read> view [[texture(0)]],
                 texture2d<float, access::write> exposed [[texture(1)]],
                 device float4 *sums [[buffer(0)]], constant uint2& pass [[buffer(1)]],
                 uint2 px [[thread_position_in_grid]]) {
    uint id=px.y*view.get_width()+px.x;
    float4 light=view.read(px);
    if(pass.x!=0)light+=sums[id];
    if(pass.x+1==pass.y)exposed.write(light/float(pass.y),px);
    else sums[id]=light;
}
