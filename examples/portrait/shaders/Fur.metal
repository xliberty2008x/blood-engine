vertex Vertex body(uint id [[vertex_id]],device const Skin* mesh [[buffer(0)]],constant View& v [[buffer(1)]],device const float2* uv [[buffer(2)]],device const float* bind [[buffer(4)]]){
    float4 q=float4(mesh[id].p,1.);
    float3 rest=float3(bind[14*id],bind[14*id+1],bind[14*id+2]);
    float3 p=globalPoint(q.xyz,v);
    float exposed=0.f;
    if(uv[id].x>2.f && uv[id].x<3.f){
        float4 hinge=float4(0,9.040573,7.958004,1);
        float3 origin=float3(dot(hinge,v.face[0]),dot(hinge,v.face[1]),dot(hinge,v.face[2]));
        float3 side=float3(v.face[0].x,v.face[1].x,v.face[2].x);
        float3 forward=cross(side,v.mouth[1].xyz);
        exposed=smoothstep(.96f,1.27f,dot(q.xyz-origin,forward));
    }
    return Vertex{project(p,v),p,rotateY(mesh[id].n,v.motion.y),uv[id],0,1,rest,
                  float3(-dot(v.mouth[0],q),dot(v.mouth[1],q),exposed)};
}
float3 tonemap(float3 x){
    // Scene materials retain radiance above white through MSAA resolve.
    return max(x,0.);
}
float pores(float3 p){
    return fract(sin(dot(floor(p),float3(11.33,17.873,7.61)))*1597.32);
}
// Voronoi cells on the pads and tongue. The nose uses a volume below.
float2 cellRand(float2 grid){
    float3 u=fract(float3(grid.xyx)*float3(.1031,.1030,.0973));
    u+=dot(u,u.yzx+33.33);
    return fract((u.xx+u.yz)*u.zy);
}
float leather(float2 p){
    float2 base=floor(p);
    float first=6.,second=6.;
    for(int i=-1;i<=1;i++)for(int j=-1;j<=1;j++){
        float2 offset=base+float2(i,j);
        float2 d=offset+.15+.7*cellRand(offset)-p;
        float u=dot(d,d);
        second=min(second,max(first,u));
        first=min(first,u);
    }
    return smoothstep(0.,.27,second-first)*(.99-.71*first);
}
// N is unit length. Keep the signed determinant through mirrored views.
float3 reliefNormal(float3 N,float3 U,float3 W,float du,float dw){
    float3 x=cross(W,N), y=cross(N,U);
    float det=dot(U,x);
    float scale=length(U)*length(W);
    if(abs(det)<=max(1.e-16f,1.e-4f*scale))return N;
    float3 grad=(x*du+y*dw)/det;
    grad*=.55f/max(.55f,length(grad));
    return normalize(N-grad);
}
// A soft Voronoi section through the bind surface. Where two or more
// seeds compete, their normalized weights have a smaller squared norm.
// The resulting furrows have rounded bottoms even at triple junctions.
float noseGrain(float3 p){
    float3 base=floor(p);
    float sum=0.,squares=0.;
    for(int i=-1;i<=1;i++)for(int j=-1;j<=1;j++)for(int k=-1;k<=1;k++){
        float3 cell=base+float3(i,j,k);
        float3 r=fract(cell*float3(.1031,.1030,.0973));
        r+=dot(r,r.yxz+33.33);
        float3 jitter=fract((r.xxy+r.yzz)*r.zyx);
        float3 d=cell+.115+.77*jitter-p;
        // Fade a site before the 3x3x3 stencil drops it. Its own cell
        // is always within .885, so the denominator stays positive.
        float3 a=abs(d);
        float gate=1.-smoothstep(.89,1.11,max(a.x,max(a.y,a.z)));
        float w=exp2(-9.5*dot(d,d))*gate;
        sum+=w;
        squares+=w*w;
    }
    return saturate((squares/(sum*sum)-.3)*1.43);
}
float valueNoise(float2 p);
float3 eyeIncident(float3 origin,float3 R,float blur,constant View& v);
float3 noseVelvet(float3 p,float3 N,float3 V,float2 masks,constant View& v,float3 world){
    float h=(p.y-9.9)*.9781476-(p.z-5.335)*.2079117;
    float z=(p.y-9.9)*.2079117+(p.z-5.335)*.9781476;
    float cavity=saturate((masks.x-.262)/.096);
    float edge=saturate((masks.y-.14)/.09);
    float3 local=float3(p.x,h+.61,z-3.98);
    float3 coord=local*float3(28.,33.,29.)+.29*sin(local.yzx*17.+local.zxy*9.);
    float span=max(length(dfdx(coord)),length(dfdy(coord)));
    float detail=1.-smoothstep(.085,.46,span);
    float grain=noseGrain(coord);
    float g=mix(.64,grain,detail);
    float damp=valueNoise(7.*(local.xy+local.z*float2(.48,-.72))+5.3);
    float rim=smoothstep(.03,.88,edge);
    float fold=smoothstep(.01,.38,cavity);
    float rain=coatWet(rotateY(world-float3(0,0,v.motion.x),-v.motion.y),rotateY(N,-v.motion.y),v);
    float moisture=saturate(.16+.55*damp+.28*rim+.15*fold+.28*rain);
    // Filter the slopes after differentiation. Differentiating the
    // footprint itself would introduce second derivatives at the poles.
    // A dog rhinarium has a mosaic of raised, variably pigmented pads.
    // Keep the larger islands readable after individual papillae vanish.
    float2 axis=local.xy+local.z*float2(.31,-.58);
    float cloudy=valueNoise(axis*8.6+float2(13.61,-2.21));
    float2 field=(local.xy-local.z*float2(.76,.35))*18.9;
    float fieldFade=1.-smoothstep(.16,.54,max(length(dfdx(field)),length(dfdy(field))));
    float spots=valueNoise(field+cloudy);
    float variegation=(spots-.5)*fieldFade;
    float dh=.00296*grain;
    float attenuation=detail*(1.-.44*moisture)*(1.-.78*fold);
    float3 U=dfdx(world),W=dfdy(world);
    float2 small=coord.xy*3.85+coord.z*float2(1.82,-2.47);
    float pits=valueNoise(small);
    float micro=(1.-smoothstep(.13,.5,max(length(dfdx(small)),length(dfdy(small)))))*attenuation;
    float poreHeight=.00096*pits;
    float3 n=reliefNormal(N,U,W,dfdx(dh)*attenuation+dfdx(poreHeight)*micro,
                              dfdy(dh)*attenuation+dfdy(poreHeight)*micro);
    float3 R=reflect(-V,n);
    // The film sees the same divided window and sky as the corneas.
    // Transfer unresolved relief to angular spread on distant shots.
    // Blur the coat as subpixel facets become unresolved. A second,
    // spatially coarser signal breaks the specular band along the wing.
    float fluid=saturate(moisture+.38*variegation+.22*(g-.65));
    float blur=mix(.22,.081,fluid)+.12*(1.-detail);
    float3 reflected=eyeIncident(world,R,blur,v);
    float3 key=v.key.w*v.lightColor.rgb;
    float spread=pow(saturate(dot(R,v.key.xyz)),6.);
    float soft=pow(saturate(dot(R,normalize(float3(.43,.53,.85)))),6.);
    reflected+=key*(1.35*spread)+v.sky.rgb*(.18+1.22*max(0.,R.y)+2.05*soft);
    float fresnel=.028+.105*pow(1.-saturate(dot(n,V)),5.);
    // Bright brown-grey pigment across the bridge, a dark centre
    // split, pale patch boundaries, and a translucent nostril margin.
    float mid=exp(-2350.*p.x*p.x)*(1.-smoothstep(-.07,.13,local.y));
    float crown=smoothstep(-.17,.125,local.y+.13*(cloudy-.5)+.081*variegation);
    float sides=1.-smoothstep(.09,.44,abs(p.x));
    float rose=saturate(.60*cloudy+.55*damp+.3*variegation-.18);
    float3 lightPigment=mix(float3(.065,.058,.055),float3(.180,.148,.136),rose);
    float3 skin=mix(float3(.013,.010,.009),lightPigment,
            crown*(.36+.64*sides)*(1.-.63*rim));
    skin*=max(.33,.71+.23*g+.26*cloudy+.33*variegation+.4*micro*(pits-.5));
    float3 ambient=.20+.48*saturate(n.y+.36)+.23*diffuseFill(world,n,v);
    float3 rgb=skin*(ambient+.20*key*saturate(dot(n,v.key.xyz)));
    float film=(.33+.72*fluid+.21*g+.23*micro*(pits-.5))*(1.-.78*fold);
    rgb+=reflected*fresnel*film;
    rgb*=1.-.48*mid;
    float depth=smoothstep(.015,.74,cavity);
    float3 lining=float3(.0037,.0023,.0021)*(.88+.34*cloudy)*(1.-.73*depth);
    return mix(rgb,lining,depth);

}
// Scissor-cut cream undercoat. In the short coat the pale tips pick up
// some warm, diffuse bounce from the floor even under the edge of the trim.
float shortCoat(float3 p){
    return smoothstep(2.55,5.68,-p.z)*smoothstep(1.23,3.18,p.y)*(1.-smoothstep(6.46,9.47,p.y));
}
float3 ivoryBounce(float3 p,float3 n,float3 pigment){
    float low=shortCoat(p)*(.46+.54*saturate(.45-.82*n.y));
    return pigment*float3(.104,.088,.071)*low;
}
// Near the neck, the hood and the chest overlap. Blend both shells
// toward the same round ruff normal, evaluated in the dog's frame.
float3 ruffNormal(float3 n, float3 p,constant View& v){
    float bib=smoothstep(3.65,5.48,p.z)*(1.-smoothstep(7.52,8.52,p.y))
              *smoothstep(4.98,6.27,p.y)*(1.-smoothstep(1.78,3.16,abs(p.x)));
    float3 axis=normalize(float3(.26*p.x,.095*(p.y-7.1),1.));
    return normalize(mix(n,rotateY(axis,v.motion.y),.67*bib));
}
float3 coatDetail(float3 p){
    float ax=abs(p.x);
    float2 q=float2(ax-1.,p.y-10.59);
    q.y-=q.x*.18;
    float r=length(q*float2(.94,1.13));
    float brow=.74*exp(-2.9*r*r)+.18*exp(-.67*r*r);
    float tear=.095*exp(-14.*pow(abs(ax-.70+.07*sin(10.*p.y)),2.)-3.75*pow(abs(p.y-10.15),2.));
    float lip=.71*exp(-6.7*pow(abs(p.y-9.20-.10*ax),2.)-1.25*ax*ax);
    lip+=.29*exp(-11.*pow(abs(p.y-9.79),2.)-3.8*ax*ax);
    float h=(p.y-9.9)*.9781476-(p.z-5.335)*.2079117;
    float tip=smoothstep(8.50,9.12,p.z);
    float fold=tip*smoothstep(.99,1.28,-h)*(1.-smoothstep(1.44,1.58,-h))*exp(-pow(ax/.054,2.));
    float lower=tip*exp(-pow(abs(h+1.465)/.253,2.))*exp(-1.45*ax*ax);
    float contact=tip*exp(-pow(ax/.474,2.)-pow(abs(h+.977)/.285,2.));
    float freckle=.016*(sin(ax*84.+p.z*62.)*cos(p.y*117.+p.x*33.));
    // Hair under the wet nose and at the corners of the lower lip.
    float edge=.224+.019*sin(67.*p.y+23.*p.x);
    float bib=tip*exp(-pow(ax/edge,2.)-pow(abs(h+1.195)/.23,2.));
    float chin=.24*exp(-2.8*pow(abs(p.y-8.30),2.)-.98*ax*ax);
    return max(float3(.038),1.-smoothstep(6.55,7.95,p.z)*(brow*float3(.92,1.,1.08)+tear*float3(.84,.97,1.09)+chin+.54*lip+freckle+.27*lower+.403*contact+.202*fold+.231*bib));
}
// Four toe pads and a lobed central pad on each sole. Coordinates use
// the bind pose so that the pigment stays on the pad as the ankle twists.
float pads(float3 p){
    float z=p.z-(p.z>0.?4.587:-3.993);
    float x=abs(p.x)-(p.z>0.?1.639:1.837)-.106*(z+.30);
    // A soft occlusion falloff under each cushion joins its edge to the
    // surrounding skin. Use the same taper and toe spread as the mesh.
    float v=(z+.121)/.264;
    float u=x/(.396*max(.50,1.+.076*v));
    float d=length(float2(u,v+1.035*u*u));
    float2 a=float2(abs(x)-.159+.034*(z-.465),z-.465);
    float2 b=float2(abs(x)-.430+.212*(z-.161),z-.161);
    d=min(d,min(length(a/float2(.139,.208)),length(b/float2(.132,.199))));
    float pore=valueNoise(float2(x*49.,z*7.));
    float tuft=valueNoise(float2(x*117.-z*28.,z*32.));
    float fuzz=mix(tuft,pore,.45);
    return saturate(.075+.19*fuzz+(1.-smoothstep(.48,1.33,d+.14*fuzz))*.82)
        *(1.-smoothstep(.056,.170,p.y));
}
// Compute the cotangent frame from the moving surface. Keep the relief
// in atlas space, including mirrored triangles, as the skin bends.
float3 relief(Vertex v,float3 n,float3 rgb,float strength) {
    float3 a=dfdx(v.p), b=dfdy(v.p);
    float2 du=dfdx(v.uv), dv=dfdy(v.uv);
    float3 x=cross(b,n),y=cross(n,a);
    float3 T=x*du.x+y*dv.x, B=x*du.y+y*dv.y;
    float k=strength*rsqrt(max(1.e-16,max(dot(T,T),dot(B,B))));
    float2 slope=rgb.xy*2.-1.;
    return normalize(n+k*(T*slope.x-B*slope.y));
}
fragment float4 fringeColor(Vertex in [[stage_in]],constant View& v [[buffer(1)]],texture2d<float> atlas [[texture(0)]],depth2d<float> sh [[texture(1)]],texture2d<float> normalMap [[texture(2)]]){
    constexpr sampler tex(coord::normalized,address::clamp_to_edge,filter::linear,mip_filter::linear);
    float4 sample=atlas.sample(tex,in.uv);
    float3 V=viewDir(in.p,v);
    float3 n=normalize(in.n);
    n=dot(n,V)<0.?-n:n;
    n=relief(in,n,normalMap.sample(tex,in.uv).rgb,.46);
    n=ruffNormal(n,in.rest,v);
    float alpha=smoothstep(.33,1.,sample.a);
    if(alpha<.06)discard_fragment();
    float vis=visible(sh,in.p+n*.061,.0016,v);
    float3 rgb=mix(float3(.86,.814,.74),sample.rgb,.45);
    float3 lit=velvet(rgb,in.p,n,V,vis,.65,v);
    // Taper alpha at the two edges of every atlas lock. Reduce the mass
    // of the outer shell where it already overlaps dense body fibers.
    float2 local=fract(in.uv*4.);
    float fade=smoothstep(.015,.19,min(local.x,1.-local.x));
    float plume=smoothstep(10.4,13.7,in.rest.y)*(1.-smoothstep(-.4,1.1,in.rest.z));
    // Let the solved shaft silhouettes and their moving shadow volume
    // define the outer fleece. Keep a softer, thinner veil of backing
    // over the flanks where the sheared undercoat is denser.
    float mantleCover=smoothstep(3.7,5.3,in.rest.y)*(1.-smoothstep(8.3,10.9,in.rest.y))
                    *(1.-smoothstep(3.2,6.1,in.rest.z));
    float alphaScale=mix(.49*(1.-.82*mantleCover),.69,plume);
    // Fade the broad backing strips at the throat. Strands cross the
    // jaw hinge without stamping a horizontal card on the white ruff.
    float bib=(1.-smoothstep(1.7,3.2,abs(in.rest.x)))*smoothstep(3.2,5.1,in.rest.z)*(1.-smoothstep(8.4,9.7,in.rest.y));
    alphaScale*=1.-.94*bib;
    // The old cards should not trace a stiff second outline at the nape.
    float nape=smoothstep(1.4,4.2,in.rest.z)*(1.-smoothstep(7.25,8.05,in.rest.z))
              *smoothstep(5.55,8.4,in.rest.y)*(1.-smoothstep(10.5,11.84,in.rest.y));
    alphaScale*=1.-.88*nape;
    if(v.climate.z>0.){
        float saturation=coatWet(rotateY(in.p-float3(0,0,v.motion.x),-v.motion.y),rotateY(n,-v.motion.y),v);
        float mantle=smoothstep(5.7,9.5,in.rest.y)*(1.-smoothstep(.9,4.6,in.rest.z));
        float film=smoothstep(.008,.43,saturation);
        // Retreat of the light scattering halo with loss of trapped air.
        // Leave the individual moving shafts above the wet backing layer.
        alphaScale*=(1.-.84*saturation)*(1.-.93*film*max(plume,mantle));
        lit*=1.-.64*saturation;
    }
    float trim=(1.-smoothstep(-6.85,-3.95,in.rest.z))*(1.-smoothstep(6.90,9.56,in.rest.y))*smoothstep(2.73,4.1,in.rest.y);
    // Suppress the long rectangular leg ribbons below the cut.
    alphaScale*=1.-smoothstep(1.74,3.95,-in.rest.z)*(1.-smoothstep(3.5,5.12,in.rest.y));
    alphaScale*=1.-trim*(.77+.08*(1.-smoothstep(.18,1.2,abs(in.rest.x))));
    lit+=ivoryBounce(in.rest,n,rgb);
    return float4(tonemap(lit*coatDetail(in.rest)),alpha*alphaScale*fade);
}
float3 enamel(Vertex in,float3 n,float3 eye,float vis,float3 sun,constant View& v);
float3 oralTissue(Vertex s,float3 eye,float vis,float3 sun,constant View& v);
float3 earSkin(Vertex s,float3 n,float3 eye,float vis,float3 base,constant View& v);
// Pigment is transported in the rest frame. Apply it before attenuation
// and scattering so transmitted light sees the same material as the camera.
float3 portraitPigment(float3 albedo,float3 p,float depth,constant View& v){
    if(v.coatTint.w==0.f)return albedo;
    float h=(p.y-9.9f)*.9781476f-(p.z-5.335f)*.2079117f;
    float z=(p.y-9.9f)*.2079117f+(p.z-5.335f)*.9781476f;
    float ears=smoothstep(1.58f,2.45f,abs(p.x))*smoothstep(1.05f,2.23f,h);
    float mask=smoothstep(1.84f,3.03f,z)*(1.f-smoothstep(.87f,1.86f,
                  length(float2(.77f*p.x,h+1.14f))));
    float top=smoothstep(1.7f,3.25f,h)*(1.f-ears);
    float3 tint=v.coatTint.rgb*(.76f+.31f*depth+.11f*top)*(1.f-.59f*ears);
    return albedo*mix(tint,float3(1.f),mask);
}
fragment float4 surface(Vertex in [[stage_in]],constant View& v [[buffer(1)]],texture2d<float> albedo [[texture(0)]],depth2d<float> sh [[texture(1)]],texture2d<float> normalMap [[texture(2)]]){

    constexpr sampler tex(coord::normalized,address::clamp_to_edge,filter::linear,mip_filter::linear);
    float3 color=albedo.sample(tex,in.uv).rgb;
    float3 n=relief(in,normalize(in.n),normalMap.sample(tex,in.uv).rgb,.55),eye=viewDir(in.p,v);
    n=ruffNormal(n,in.rest,v);
    float3 sun=v.key.xyz;
    float vis=visible(sh,in.p+n*.048,.0009,v);
    float3 lit=velvet(color,in.p,n,eye,vis,.26,v);
    float2 uv=in.uv;
    bool nose=uv.y>.125 && uv.y<.25 && uv.x>.25 && uv.x<.375;
    lit+=ivoryBounce(in.rest,n,color);
    lit*=coatDetail(in.rest);
    if(v.climate.z>0.){
        float wet=coatWet(rotateY(in.p-float3(0,0,v.motion.x),-v.motion.y),rotateY(n,-v.motion.y),v);
        lit*=1.-wet*.67;
    }
    if(uv.x<0.){
        // The grain is fixed in object space. Derivatives use the
        // deformed surface, including the near-flat supporting strip.
        float3 cell=in.rest*41.f+.29*sin(27.*in.rest.zxy);
        float span=max(length(dfdx(cell)),length(dfdy(cell)));
        float grain=cushionGrain(cell,span);
        float patch=valueNoise(in.rest.xz*10.f+in.rest.y*6.f);
        float high=.0033f*grain+.004f*patch;
        float3 N=reliefNormal(normalize(in.n),dfdx(in.p),dfdy(in.p),dfdx(high),dfdy(high));
        float edge=smoothstep(.74,.99,uv.y);
        float worn=(.29+.26*grain+.45*patch)*(1.-.62*edge);
        float3 pad=mix(float3(.016,.009,.008),float3(.125,.091,.082),worn);
        float wet=coatWet(rotateY(in.p-float3(0,0,v.motion.x),-v.motion.y),rotateY(N,-v.motion.y),v);
        float ndl=saturate(dot(N,sun)), ndv=saturate(dot(N,eye));
        float occ=visible(sh,in.p+.022*N,.0007,v);
        float3 key=windowLight(in.p,v)*v.lightColor.rgb*v.key.w*occ;
        float3 H=normalize(sun+eye+1.e-6*N);
        float sheen=pow(saturate(dot(N,H)),mix(15.,48.,wet));
        float3 sky=v.sky.rgb*(.47+.49*saturate(N.y+.48));
        float3 bounce=float3(.28,.215,.174)*saturate(.62-N.y);
        float film=pow(1.-ndv,3.);
        lit=pad*(sky+bounce+.56*key*ndl)*(1.-.58*wet)
            +(.019+.05*grain+.103*wet)*sheen*key*ndl
            +(.036+.07*wet)*sky*film;
        lit*=(1.-edge*.4)*(.21+.79*smoothstep(.002,.097,in.p.y));
    }else if(in.rest.y<.175){
        lit*=1.-.73*pads(in.rest);
    }
    if(nose)lit=noseVelvet(in.rest,normalize(in.n),eye,uv,v,in.p);
    if(uv.x>.875 && uv.x<1. && uv.y>.125 && uv.y<.25){
        // The upper gingival margin descends over each canine neck.
        // Apply the socket depth in the skull frame, before enamel
        // shading and visibility, so the root cannot peek above the lip.
        uint crown=uint(floor((uv.y-.125)*160.));
        if(crown==3u || crown==8u)in.strand.x-=.051;
        float inside=min(in.strand.x,in.strand.y);
        if(inside<0.)discard_fragment();
        lit=enamel(in,n,eye,vis,sun,v);
    }
    if(uv.y>.125 && uv.y<.25 && uv.x>.375 && uv.x<.5){
        float glint=pow(saturate(dot(reflect(-eye,n),normalize(float3(-.76,.58,.56)))),15.);
        lit=float3(.013,.008,.008)*(.69+.61*pores(in.rest*87.))+.025*glint;
    }
    if(uv.y>.125 && uv.y<.25 && uv.x>.5 && uv.x<.75){
        float lip=1.-smoothstep(.0,.48,abs(in.rest.x));
        lit=float3(.004,.0018,.0022)+float3(.015,.003,.004)*lip*smoothstep(8.1,9.24,in.rest.z);
    }
    if(uv.y<.125 && uv.x>.5 && uv.x<.625 && in.rest.z>7.){
        float edge=abs(in.rest.x);
        float side=smoothstep(.19,.48,edge);
        float depth=smoothstep(8.34,8.91,in.rest.z)*(1.-smoothstep(.45,.56,edge));
        float low=1.-smoothstep(.0,.31,in.strand.y);
        float gum=1.-smoothstep(.02,.18,in.strand.x);
        float shine=pow(saturate(dot(reflect(-eye,n),sun)),24.);
        lit=float3(.006,.0014,.002)+depth*(float3(.039,.003,.004)*(.14+.81*side)
             +float3(.063,.008,.01)*(.89*low+.61*gum)+.025*shine);
    }
    if(uv.y>.125 && uv.y<.25 && uv.x>.75 && uv.x<.875){
        float z=(in.rest.y-9.9)*.2079117+(in.rest.z-5.335)*.9781476;
        float groove=exp(-202.*pow(abs(in.rest.x+.006*sin(z*19.)),2.));
        float front=smoothstep(2.94,3.66,z);
        float grain=pores(in.rest*83.);
        float3 wet=normalize(n+float3(.13*grain,.05*pores(in.rest*121.),0));
        float spec=pow(saturate(dot(wet,normalize(eye+sun))),24.);
        lit=mix(float3(.029,.003,.004),float3(.37,.092,.084),front)*(.84+.21*grain)*(.55+.4*saturate(wet.y+.35));
        lit*=(1.-.21*groove)*(1.-smoothstep(.21,.58,abs(in.rest.x))*.54);
        lit+=float3(.13,.104,.09)*spec*grain*grain+.016*pow(1.-saturate(dot(n,eye)),3.);
    }
    if(uv.x>.5 && uv.x<.75 && uv.y>.25 && uv.y<.5)lit=earSkin(in,n,eye,vis,lit,v);
    if(uv.x>1.)lit=oralTissue(in,eye,vis,sun,v);
    return float4(tonemap(lit),1);
}
struct TuftVertex {
    float4 clip [[position]];
    float3 p,n;
    float2 uv;
    float level,tint;
    float3 rest,strand;
    float wet;
};
// Matched to fibre_scatter in Blood. Both directions point away from
// the sample. Cylinder projection is returned separately from the lobes.
float3 fibreScatter(float tl,float tv,float sigma,float tilt){
    tl=clamp(tl,-1.f,1.f); tv=clamp(tv,-1.f,1.f);
    float h=.5f*(asin(tl)+asin(tv));
    float2 t=float2(h-tilt,.5f*h+tilt)/sigma;
    return float3(sqrt(max(0.f,1.f-tl*tl)),exp(-.5f*t*t));
}
// Azimuthal densities per radian. Both cross products rotate the
// projections equally. Leave them unnormalised so axial views go diffuse.
// T, L, V are unit vectors and both roughnesses are in [0,1].
float2 azimuthScatter(float3 T,float3 L,float3 V,float2 roughness){
    float3 l=cross(T,L),w=cross(T,V);
    float d=clamp(dot(l,w),-1.f,1.f);
    float p2=min(1.f,dot(l,l)*dot(w,w));
    float a=1.f-roughness.x,b=1.f-roughness.y;
    float r=1.f+a*d,h=1.f-b*d,u=b*b*p2;
    return float2(r*r/(1.f+.5f*a*a*p2),h*h*h*h/(1.f+3.f*u+.375f*u*u))*.159154943091895f;
}
float orbitalNap(float3 rest){
    return smoothstep(6.9,7.96,rest.z)*(1.-smoothstep(.58,1.47,length(float2(abs(rest.x)-1.0,rest.y-10.64))));
}
fragment float4 strands(TuftVertex in [[stage_in]],constant View& v [[buffer(1)]],depth2d<float> sh [[texture(1)]],
                         texture3d<half> density [[texture(4)]],depth2d<float> opaque [[texture(5)]],
                         constant uint &transfer [[buffer(6)]]){
    float3 n=normalize(in.n),L=v.key.xyz,V=viewDir(in.p,v);
    n=ruffNormal(n,in.rest,v);
    float3 T=in.strand*rsqrt(max(1.e-10,dot(in.strand,in.strand)));
    float vis=transfer?visible(opaque,in.p+n*.053,.0011,v):visible(sh,in.p+n*.053,.0011,v);
    float guard=saturate(in.uv.x);
    float depth=smoothstep(.0,.89,in.level);
    float facing=saturate(.46+.54*dot(n,L));
    float grazing=1.-saturate(dot(n,V));
    float film=in.wet*(.56+.44*depth);
    // Finite angular source broadened by the cuticle. Exposed guard
    // hairs narrow the primary lobe; a water film smooths its surface.
    float width=mix(.213,.132,guard)*(1.-.54*film);
    float sigma=sqrt(width*width+.25*v.lightColor.w*v.lightColor.w);
    float tilt=(.092+.014*in.uv.y)*(1.-.76*film);
    float3 lobes=fibreScatter(dot(T,L),dot(T,V),sigma,tilt);
    // Broader on down than on the polished surface of a guard hair.
    // The aperture of the light sets a lower bound for wet highlights.
    float2 rough=mix(float2(.50,.62),float2(.23,.37),guard)*(1.-.57*film);
    rough=saturate(sqrt(rough*rough+v.lightColor.w*v.lightColor.w));
    // Convert per-radian values to unit azimuthal mean before multiplying
    // the longitudinal response. Only the direct path retains orientation.
    float2 angular=azimuthScatter(T,L,V,rough)*6.28318530718f;
    // The undercoat masks shafts close to their roots. Soft light from
    // neighbours fills the shadow more strongly than direct reflection.
    float under=exp(-(.46+.36*(1.-vis))*(1.-depth)*(1.-.61*orbitalNap(in.rest)));
    float tuft=in.uv.y*(.047+.042*depth);
    float flank=smoothstep(3.5,6.7,in.rest.y)*(1.-smoothstep(6.,8.4,in.rest.z));
    float cream=saturate(.72-.44*depth-.16*guard+.11*flank-.42*tuft);
    float3 albedo=mix(float3(.98,.973,.944),float3(.93,.815,.675),cream);
    albedo=portraitPigment(albedo,in.rest,depth,v);
    float3 pigment=albedo*mix(1.,in.tint,.72)*(1.+tuft);
    float3 base=velvet(pigment,in.p,n,V,vis,in.level,v)+ivoryBounce(in.rest,n,pigment);
    float3 transmitted=1.f;
    float3 returnLight=0.f;
    // At the outer tips a fraction of the direct diffuse return still
    // remembers the angle of incidence. Randomised paths stay diffuse.
    float phase=mix(1.f,angular.x,depth*(.11+.16*guard)*(1.-.58*film));
    float3 skyOnly=velvet(pigment,in.p,n,V,0.,in.level,v)+ivoryBounce(in.rest,n,pigment);
    float3 source=(base-skyOnly)*phase;
    if(transfer){
        constexpr sampler vox(coord::normalized,address::clamp_to_zero,filter::linear);
        float3 coord=lightGrid(in.p,v);
        float2 path=float2(density.sample(vox,coord,level(0.f)).rg);
        Flux f=furFlux(path,pigment);
        transmitted=f.T;
        // Light arriving through the overburden. The independent solid
        // shadow prevents an illuminated far side from lighting the belly.
        float wide=dispersedVisibility(opaque,in.p,v);
        float3 irradiance=v.lightColor.rgb*v.key.w*windowLight(in.p,v)*mix(wide,vis,.15f);
        returnLight=f.R*pigment*irradiance*(.16+.32*facing)*(.64+.36*depth);
        base=skyOnly*(1.-.24*(1.-f.T-f.R))+source*f.T+returnLight;
    }else base=skyOnly+source;
    float3 col=base*(.45+.55*under)*(.80+.23*lobes.x);
    col*=1.-film*float3(.68,.635,.55);
    float3 key=v.lightColor.rgb*v.key.w*windowLight(in.p,v);
    float3 incident=key*vis*lobes.x*transmitted;
    float glint=(.109+.152*guard+.29*film)*lobes.y*angular.x;
    float scatter=(.087+.064*guard)*(1.-.72*film)*lobes.z;
    col+=incident*facing*depth*(glint+scatter*albedo*albedo*(.28+.72*angular.x));
    // Transmission is already attenuated through the coat and by the
    // opaque shadow. Weight the exposed tips rather than adding a sky rim.
    float thin=grazing*grazing*(.19+.81*depth);
    float through=angular.y*(.13+.87*lobes.z);
    col+=incident*albedo*(.032*depth+.27*thin)*through*(1.-.44*film);
    return float4(tonemap(col*coatDetail(in.rest)),1);
}
vertex float4 background(uint id [[vertex_id]]){
    return float4(id==1?3.:-1.,id==2?3.:-1.,.9999,1);
}
float hash21(float2 p){
    float3 m=fract(float3(p.xyx)*.1031);m+=dot(m,m.yzx+33.33);return fract((m.x+m.y)*m.z);
}
float valueNoise(float2 p){
    float2 u=fract(p);u=u*u*(3.-2.*u);p=floor(p);
    return mix(mix(hash21(p),hash21(p+float2(1,0)),u.x),
               mix(hash21(p+float2(0,1)),hash21(p+1.),u.x),u.y);
}
// A sheltered veranda. Ray hits on two cylinders give different
// parallax for the cedar frame and the distant orchard. The cell
// coordinates wrap at the rear seam. No texture is attached to the lens.
float2 panoPoint(float3 p,float3 dir,float radius){
    float a=max(1.e-5,dot(dir.xz,dir.xz));
    float b=dot(p.xz,dir.xz);
    float d=radius*radius-dot(p.xz,p.xz);
    float3 q=p+dir*((sqrt(max(0.,b*b+a*d))-b)/a);
    return float2(.5+atan2(q.x,-q.z)*.15915494309,q.y);
}
float opening(float2 q, float period, float spread){
    float2 cell=float2(period,period*.00355);
    float2 w=(q+float2(.0031,0.))*cell;
    float2 origin=floor(w), pos=fract(w);
    float light=0.;
    for(int j=-1;j<2;j++)for(int i=-1;i<2;i++){
        float2 ij=origin+float2(i,j);
        ij.x-=floor(ij.x/period)*period;
        float2 t=cellRand(ij+period*.71);
        float2 xy=float2(i,j)+.18+.64*t-pos;
        float r=spread*(.36+.69*t.y);
        float a=length(xy);
        float disc=1.-smoothstep(.33*r,1.41*r,a);
        light+=disc*(.018+1.66*pow(t.x,14.))+.031*exp(-a*a*3.);
    }
    return light;
}
float3 defocused(float3 src,float3 ray,constant View& v){
    float2 q=panoPoint(src,ray,47.);
    float2 beam=panoPoint(src,ray,26.);
    float az=(q.x-.5)*6.283185307;
    float season=v.vertical.w;
    float noon=1.-step(.5,season);
    float evening=step(.5,season)-step(1.5,season);
    float2 canopyUV=float2(13.*sin(az-.51),q.y*.15+5.*cos(az));
    float branches=valueNoise(canopyUV);
    float leaf=valueNoise(canopyUV*2.43)+.4*valueNoise(canopyUV*4.83);
    float patches=smoothstep(.54,1.42,leaf*.85+.58*branches+.022*q.y);
    float horizon=smoothstep(-6.,16.,q.y);
    float3 tint=mix(float3(.083,.182,.13),float3(.123,.107,.039),evening);
    float3 under=mix(float3(.016,.037,.039),float3(.068,.034,.021),evening);
    float3 fleck=mix(float3(.57,.73,.57),float3(1.4,.58,.17),evening);
    float spots=opening(q,92.,.44)+.5*opening(q+float2(.03,2.),177.,.56);
    float indirect=.24+.76*patches;
    float3 background=mix(under,tint,patches*branches);
    background+=fleck*(.77*spots+.123*patches)*indirect*horizon;
    float backlight=pow(saturate(dot(ray,normalize(float3(v.key.x,.045,v.key.z)))),10.);
    background+=(.08+.77*spots)*v.lightColor.xyz*backlight;
    float2 wall=beam*float2(9.,1.);
    float stud=abs(fract(wall.x+.18)-.5);
    float bar=1.-smoothstep(.009,.094,stud);
    float rail=1.-smoothstep(.18,1.13,abs(wall.y-3.55));
    float woodgrain=.63+.29*cos(19.*wall.x)+.08*sin(66.*wall.x);
    float3 wood=float3(.084,.046,.027)*woodgrain*(.86+.57*noon);
    float sill=1.-smoothstep(1.65,3.45,wall.y);
    float3 room=mix(background,wood,max(max(bar,rail),sill*.85));
    room*=.61+.42*smoothstep(.12,.86,branches+.12*leaf);
    float mist=.36+.64*horizon;
    return room*mist*mix(float3(.55,.69,1.),float3(1.),step(season,1.1));
}
// A distant tree line seen from the timber deck. Backlit rain uses the
// same directional light as the coat and the specular return on wet wood.
float3 canopy(float3 dir,constant View& v){
    float2 xz=normalize(dir.xz+.000001);
    float2 p=float2(atan2(xz.x,xz.y),dir.y);
    float sky=smoothstep(-.15,.46,dir.y);
    float leaves=valueNoise(p*float2(11.,13.))+.39*valueNoise(p*float2(32.,41.));
    float crown=smoothstep(.31,.97,leaves-.37*sky);
    float trunks=smoothstep(.87,1.,cos(23.*p.x+.68*leaves+.43*p.y));
    float open=saturate(.13+.82*crown-.46*trunks+.13*sky);
    float3 col=mix(float3(.008,.024,.027),float3(.043,.098,.114),open);
    col+=float3(.084,.139,.178)*sky*open;
    float key=pow(saturate(dot(dir,normalize(float3(v.key.x,.076,v.key.z)))),9.);
    col+=.21*key*float3(.69,.84,.99)*(.28+open);
    for(int j=0;j<13;j++){
        float2 offset=cellRand(float2(j,11.));
        float angle=j*.483+offset.x*.22;
        float2 d=float2(2.*sin(.5*(p.x-angle)),p.y-.056-.134*offset.y);
        float r=.009+.016*offset.x;
        col+=float3(.76,.32,.085)*(.08+.45*offset.y)*(1.-smoothstep(r*.57,r*1.3,length(d)));
        col+=float3(.082,.036,.012)*exp(-dot(d,d)*145.);
    }
    return col;
}
fragment float4 studio(float4 pos [[position]],constant View& v [[buffer(1)]],depth2d<float> sh [[texture(1)]],texture2d<float> bottom [[texture(3)]]){
    float2 uv=pos.xy/float2(v.motion.z,v.motion.z*v.right.w/v.up.w);
    float3 src=v.aim.xyz+v.right.xyz*((uv.x*2.-1.)/v.right.w)+v.up.xyz*((1.-uv.y*2.)/v.up.w);
    float3 shear=v.right.xyz*v.pupil.z+v.up.xyz*v.pupil.w;
    float3 dir=normalize((src-v.aim.xyz)*v.lens.x-v.eye.xyz-shear);
    src-=shear*v.lens.y;
    float3 p=src+dir*(src.y/max(.006,-dir.y));
    float3 wall=(v.climate.z>0. && v.vertical.w>1.5)?canopy(dir,v):defocused(src,dir,v);
    float2 r=p.xz-float2(0,v.motion.x);
    float depth=-dot(p-v.aim.xyz,v.eye.xyz);
    float haze=max(smoothstep(10.,27.,depth),smoothstep(-.03,.013,dir.y));
    if(haze>=.998)return float4(tonemap(wall),1.);
    // Warm, satin boards and the broad strip of daylight reflected on them.
    float2 q=p.xz+float2(0,v.aim.w);
    q=float2(q.x*.952+q.y*.306,-.306*q.x+.952*q.y);
    float row=floor(q.y/5.7);
    float2 edge=fract(q/float2(37.,5.7)+float2(hash21(row),0));
    float2 seam=min(edge,1.-edge)*float2(37.,5.7);
    float2 footprint=clamp(fwidth(q),.008,1.);
    float2 groove=1.-smoothstep(float2(.002),.042+.53*footprint,seam);
    float joint=1.-max(groove.x/(1.+8.*footprint.x),groove.y/(1.+8.*footprint.y));
    float split=hash21(float2(floor(q.x/37.+hash21(row)),row));
    // Warp the earlywood and latewood bands together around occasional
    // knots. Filter progressively where the projected board is edge-on.
    q+=float2(16.*split,9.*split);
    float knots=valueNoise(q*float2(.103,.49));
    float wobble=valueNoise(q*float2(.257,1.62));
    float2 knot=fract(q*float2(.041,.233))-.5;
    float k=length(knot*float2(2.,1.));
    float growth=q.y+.165*knots+.073*wobble+.21*knot.y*exp(-18.*k*k);
    float fibre=valueNoise(float2(q.x*.46,26.*growth));
    float span=footprint.y+.025*footprint.x;
    float rings=sin(43.*growth+knots*6.+fibre*1.23);
    float stripe=smoothstep(.19,.99,rings)*exp(-span*6.);
    float grain=.818+.238*knots+.144*(wobble-.5)+.183*(fibre-.5)*exp(-span*4.)-.158*stripe;
    grain-=.19*exp(-491.*k*k)*smoothstep(.1,.49,knots);
    float3 board=mix(float3(.186,.105,.060),float3(.305,.191,.105),split)*grain*mix(.42,1.,joint);
    float3 L=v.key.xyz;
    float sunlit=windowLight(p,v);
    float occ=0.,shadow=1.,occlusion=1.;
    if(v.horizontal.w>0.){
        shadow=floorVisibility(sh,p,v);
        float2 f=float2(sin(v.motion.y),cos(v.motion.y));
        for(int i=0;i<4;i++){
            float4 paw=v.paws[i];
            float2 a=p.xz-paw.xz;
            float2 local=float2(dot(a,float2(f.y,-f.x)),dot(a,f));
            float ellipse=dot(local*local,float2(2.05,1.08));
            float lift=max(0.,paw.y-.043);
            occ+=1.81*exp(-ellipse-3.2*lift)+.53*exp(-dot(a,a)*.45-.96*lift);
        }
        occlusion=floorAO(bottom,r,occ);
    }
    float3 incident=v.lightColor.rgb*(v.key.w*sunlit*shadow);
    float3 ground=board*(1.22*v.sky.rgb*occlusion+incident*L.y*mix(.33,1.,occlusion));
    // Elongated, grain-broken reflection on the finished wood. The
    // window only reflects where it can actually be seen from the board.
    float3 R=reflect(dir,float3(0.,1.,0.));
    float lobe=pow(saturate(dot(R,L)),9.);
    float sheen=pow(1.-saturate(R.y),4.);
    ground+=incident*(.014+.147*sheen)*(.84+.24*wobble)*lobe*occlusion;
    ground+=v.sky.rgb*.17*sheen*occlusion;
    if(v.climate.z>0.){
        float water=v.climate.w;
        float pool=water*smoothstep(.09,.68,water+.37*(wobble-.72)+.28*(knots-.5));
        float3 damp=mix(float3(.78,.868,.974),float3(.42,.54,.72),water);
        float3 ref=canopy(normalize(R+float3(wobble-.5,.32*grain-.26,0.)*.175),v);
        float fresnel=.037+.963*pow(1.-saturate(R.y),5.);
        float3 spot=incident*(.02+.43*fresnel)*pow(saturate(dot(R,L)),19.)*occlusion;
        ground=ground*damp+pool*(ref*fresnel*1.25+spot)*occlusion*saturate(grain*joint);
    }
    return float4(tonemap(mix(ground,wall,haze)),1);
}
