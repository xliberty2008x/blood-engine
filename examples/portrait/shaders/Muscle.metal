// Symmetric tube patch with a transported local frame. The sampled triangle
// strips share the endpoints of each longitudinal band. Diagnostic view only.
struct FiberPath {float4 a,b,c,style;};
// Evaluate each covered MSAA sample on the slender tubes. A shared
// pixel-centre value can extrapolate outside a narrow triangle. Style
// is constant across every instance and needs no interpolation.
struct FiberPixel {
    float4 clip [[position]];
    float3 n [[sample_perspective]];
    float3 p [[sample_perspective]];
    float2 tex [[sample_perspective]];
    float drive [[flat]];
    float seed [[flat]];
};
vertex FiberPixel fiberPatch(uint id [[vertex_id]],uint instance [[instance_id]],
                            constant View& v [[buffer(1)]],device const FiberPath *paths [[buffer(2)]]){
    const uint rows=18,cols=14;
    FiberPath f=paths[instance/rows];
    float t=float(instance%rows+(id&1))/float(rows);
    float angle=float(id/2)*(2*M_PI_F/cols);
    float3 a=f.a.xyz,b=f.b.xyz,c=f.c.xyz;
    float3 mid=(a+c)*.5;
    float3 offset=b-mid;
    // Limit overshoot near the ends when two frames fold back on each other.
    float3 center=mix(a,c,t)+offset*(4*t*(1-t));
    float3 axis=normalize(c-a+offset*(4-8*t)+float3(0,1e-6,0));
    bool bone=f.c.w<0;
    float3 guide=bone?float3(1,0,0):f.style.xyz;
    if(abs(dot(guide,axis))>.985)guide=abs(axis.z)<.8?float3(0,0,1):float3(0,1,0);
    float3 u=normalize(cross(axis,guide)),w=cross(u,axis);
    float breadth=f.b.w;
    float3 ring=u*(sin(angle)*breadth)+w*cos(angle);
    float wave=max(0.f,sin(t*M_PI_F));
    float belly=bone?wave:saturate(1.-abs(2.*t-1.)/f.style.w);
    float section=sin(.5*M_PI_F*belly);
    float form=bone?(.68+.4*pow(1-wave,3.f)):(.080+.920*pow(max(0.f,section),.74));
    float3 pos=center+f.a.w*form*ring;
    float3 normal=u*(sin(angle)/breadth)+w*cos(angle);
    if(!bone)normal-=axis*(2.5*f.a.w*cos(M_PI_F*t)/max(.03,length(a-b)+length(c-b)));
    float3 p=globalPoint(pos,v);
    return FiberPixel{project(p,v),rotateY(normalize(normal),v.motion.y),p,float2(t,angle),f.c.w,float(instance/rows)};
}
fragment float4 fiberInk(FiberPixel x [[stage_in]],constant View& v [[buffer(1)]]){
    // The muscle view is a cutaway. Clip the diagnostic tubes in
    // front of the orbital openings so the whole socket can be read.
    float3 a=rotateY(x.p-float3(0,0,v.motion.x),-v.motion.y);
    a-=float3(v.face[0].w,v.face[1].w,v.face[2].w);
    float3 rest=a.x*v.face[0].xyz+a.y*v.face[1].xyz+a.z*v.face[2].xyz;
    float side=rest.x>0.?1.:-1.;
    float3 local=transpose(orbitBasis(side))*(rest-orbitCenter(side));
    float4 seat=v.seat[side>0.?1:0];
    float2 zone=local.xy/seat.xy;
    if(local.z>-.62 && dot(zone,zone)<.79)discard_fragment();
    float3 e=viewDir(x.p,v),n=normalize(x.n);
    float edge=pow(saturate(1.-abs(dot(n,e))),2.5);
    float diffuse=saturate(dot(n,normalize(float3(.37,.88,.49)+.42*e)));
    float spec=pow(saturate(dot(n,normalize(e+float3(-.5,.82,.34)))),22.);
    bool bone=x.drive<0.;
    float t=x.tex.x;
    float3 cold=mix(float3(.027,.19,.27),float3(.047,.51,.5),.42+.21*cos(x.seed*.9));
    float3 color=mix(cold,float3(1.0,.31,.054),smoothstep(.08,.67,x.drive));
    color=mix(color,float3(1.,.79,.31),smoothstep(.68,.98,x.drive));
    float strands=cos(32*x.tex.y+2.7*sin(t*4.+x.seed)+x.seed);
    float taper=smoothstep(.02,.28,min(t,1.-t));
    color=mix(float3(.76,.77,.55),color*(.93+.07*strands),taper);
    if(bone)color=float3(.54,.69,.71);
    return float4(color*(.34+.76*diffuse)+.22*spec+edge*float3(.15,.22,.23),1);
}
vertex Vertex shellVertex(uint id [[vertex_id]],device const Skin* mesh [[buffer(0)]],constant View& v [[buffer(1)]]){
    float3 p=globalPoint(mesh[id].p,v);
    float4 coord=project(p,v);
    coord.z=.84*coord.w+.12*coord.z;
    return Vertex{coord,p,rotateY(mesh[id].n,v.motion.y),0,0,0,0,0};
}
fragment float4 shellColor(Vertex x [[stage_in]],constant View& v [[buffer(1)]]){
    float3 n=normalize(x.n);
    float rim=1.-abs(dot(n,viewDir(x.p,v)));
    float line=1.-smoothstep(.018,.03,abs(fract(x.p.y*1.5)-.5));
    return float4(float3(.009,.038,.061)+float3(.09,.29,.32)*pow(saturate(rim),3.8)
        +.009*line+.025*saturate(dot(n,v.key.xyz)),1);
}
fragment float4 atlasBack(float4 xy [[position]],constant View& v [[buffer(1)]]){
    float2 p=xy.xy/v.motion.z;
    float2 grid=abs(fract(p*36.-.5)-.5);
    float line=1.-smoothstep(.007,.024,min(grid.x,grid.y));
    float light=saturate(1.-2.*length(p-float2(.5,.28)));
    return float4(float3(.0045,.010,.021)+float3(.012,.028,.034)*light+line*float3(.004,.009,.012),1);
}
