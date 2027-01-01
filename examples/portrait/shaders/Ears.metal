// Ear coordinates in the rest frame. Local Z separates the front bowl
// from the convex back even where both share the same radial atlas UV.
float3 earFrame(float3 p){
    float h=(p.y-9.9)*.9781476-(p.z-5.335)*.2079117;
    float f=(p.y-9.9)*.2079117+(p.z-5.335)*.9781476;
    float side=sign(p.x);
    float y=(h-2.332)/(1.36+.046*side);
    float crown=smoothstep(.14,.91,y);
    float span=.946*clamp(1.-.48*y,.39,1.60)+.245*crown;
    float x=(abs(p.x)-1.94-.24*y+.061*side*crown)/span;
    return float3(x,y,f-1.1561+.297*y+.044*x);
}
float earDown(float3 p){
    float3 q=earFrame(p);
    float front=smoothstep(-.26,.04,q.z);
    float bare=1.-smoothstep(.45,.87,length(q.xy));
    // Fine peach fuzz in the hollow; denser down around and behind it.
    // A short nap at the crest follows the broad radius of the rim.
    float crest=smoothstep(.67,1.06,q.y)*(1.-smoothstep(.20,.86,abs(q.x)));
    return mix(1.23,.61,front*bare)*(1.-.18*crest);
}
float3 earSkin(Vertex s,float3 n,float3 eye,float vis,float3 base,constant View& v){
    float3 q=earFrame(s.rest);
    float2 xy=(s.uv-float2(.625,.375))*float2(8.427,-8.427);
    float x=xy.x,y=xy.y;
    float a=x+.315-.16*y+.17*y*y;
    float fold=exp(-34.*a*a-3.6*(y-.04)*(y-.04));
    float ridge=exp(-103.*(a+.156)*(a+.156)-5.*y*y);
    float radius=length((xy-float2(.064,-.026))*float2(1.11,.94));
    float border=exp(-56.*(radius-.72)*(radius-.72));
    float chamber=exp(-4.75*(x-.072)*(x-.072)-4.2*(y+.089)*(y+.089));
    float front=smoothstep(-.254,.019,q.z);
    float nap=smoothstep(.46,.89,radius+.014*sin(26.*x+9.*y));
    // Tissue is anchored to the shell; the soft gradient of cartilage
    // transmission depends on the key direction and local thickness.
    float grain=pores(s.rest*110.)-.5;
    float3 pale=float3(.92,.861,.771);
    float3 skin=mix(float3(.712,.303,.233),float3(.879,.519,.403),saturate(.44+y*.45+.24*fold));
    // Fine branching pigment at the medial root. Filter the marks by
    // their projected pixel footprint as the camera backs away.
    float phase=sign(s.rest.x)*.71;
    float shaft=x-.23-.172*y+.052*sin(8.*y+phase)+.014*sin(24.*y);
    float fork=shaft+.345*(y-.11)+.024*sin(15.*y+phase);
    float span=max(.012,length(fwidth(xy))*.78);
    float veinMask=exp(-(shaft*shaft)/(span*span))+
                .65*exp(-(fork*fork)/(span*span))*smoothstep(.025,.16,y);
    float capillary=veinMask*(.012/span)*(1.-smoothstep(.22,.64,abs(y)));
    skin*=1.-.33*chamber-.178*ridge+.082*grain;
    skin*=1.-float3(.018,.086,.062)*capillary;
    float3 dye=mix(pale,skin,front*(1.-nap));
    float wet=coatWet(rotateY(s.p-float3(0,0,v.motion.x),-v.motion.y),rotateY(n,-v.motion.y),v);
    float3 lit=velvet(dye,s.p,n,eye,vis,.41,v);
    lit*=1.-.28*wet;
    float scatter=saturate(dot(-n,v.key.xyz));
    float thin=(.28+.48*border+.20*fold)*(1.-.62*chamber);
    float through=thin*scatter*scatter*windowLight(s.p,v);
    lit+=float3(.21,.047,.023)*v.lightColor.rgb*v.key.w*through;
    float3 halfDir=normalize(eye+v.key.xyz+float3(.000001,.0,.0));
    float sheen=pow(saturate(dot(n,halfDir)),mix(29.,81.,wet));
    lit+=v.lightColor.rgb*vis*v.key.w*sheen*(.029+.086*wet)*front*(1.-nap);
    return mix(base,lit,.24+.76*max(front,1.-smoothstep(.55,.90,radius)));
}
