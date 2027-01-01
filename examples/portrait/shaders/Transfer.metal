// Geometric path through a volume of moving fibres. The lattice follows
// translation and lives in a light basis, independent of the aperture ray.
constant uint volumeN=128;
constant float cellsPerUnit=4.f;
constant float fixedCoverage=4096.f;
float3 lightGrid(float3 p,constant View& v){
    float3 d=p-float3(0,6,v.motion.x);
    return .5f+float3(dot(d,v.horizontal.xyz),dot(d,v.vertical.xyz),-dot(d,v.key.xyz))*(cellsPerUnit/float(volumeN));
}

// Same optical-depth contract as twostream.layer_response. No unscaled
// exponentials. Evaluate the series for (1-exp(-2b))/(2b) near the origin.
struct Flux {float3 R,T;};
Flux layerFlux(float3 K,float3 S){
    float3 b=sqrt(K*(K+2.f*S));
    float3 e=exp(-b);
    float3 h=select((1.f-e*e)/max(2.f*b,1.e-20f),
                    1.f+b*(-1.f+b*(2.f/3.f-b/3.f)),b<.015625f);
    float3 inv=1.f/(.5f*(1.f+e*e)+(K+S)*h);
    return Flux{S*h*inv,e*inv};
}

Flux furFlux(float2 path, float3 pigment) {
    // Optical cross sections are relative to the model's ribbon width.
    // A wet bundle exposes fewer air/keratin boundaries per unit volume.
    float3 k=(float3(.038,.054,.087)+.064*saturate(1.-pigment))*(path.x+.91*path.y);
    float3 s=float3(.62,.615,.594)*(path.x-.59*path.y);
    return layerFlux(k,s);
}

// Finite neighbourhood of the illuminated fibres. Integrate a smooth
// penumbra in the light frame instead of blurring camera-space pixels.
float dispersedVisibility(depth2d<float> opaque,float3 p,constant View& v) {
    float3 q=shadowClip(p,v).xyz;
    float2 uv=q.xy*float2(.5,-.5)+.5;
    float visible=0.f;
    for(int j=0;j<12;j++) {
        float2 dx=disk[j]*.157f;
        float back=opaque.sample(linearZ,uv+dx*lightScale,level(0.f));
        visible+=smoothstep(-.45f,.24f,(back-q.z)/depthScale+.05f);
    }
    return visible/12.f;
}
