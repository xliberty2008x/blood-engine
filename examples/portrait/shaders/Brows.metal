// Finer short hair springs directly from the deformable lid ribbons.
// Use unchanging follicle coordinates, including when pausing a blink.
struct Lash {
    float4 clip [[position]];
    float3 rgb;
    float2 ribbon [[center_no_perspective]];
    float3 sampleBand [[sample_no_perspective]];
};
float rnd(uint x){
    x ^= x>>16;x *= 0x7feb352du;x ^= x>>15;x *= 0x846ca68bu;x ^= x>>16;
    return float(x>>8)*5.96046448e-8;
}
vertex Lash brows(uint ix [[vertex_id]],uint k [[instance_id]],device const EyeGrid* grid [[buffer(5)]],constant View& v [[buffer(1)]]){
    uint base=k*7+1112;
    float t=(float(ix/6)+float((0x2cu>>(ix%6))&1u))*.5;
    float s=((0x32u>>(ix%6))&1u)?1.:-1.;
    uint part=(k%2)+1u+3u*((k/2)%2);
    float lon=rnd(base)*79.999,lat=24.*sqrt(.102+.895*rnd(base+1));
    uint index=part*81*25+uint(floor(lat))*81u+uint(lon);
    float4 q=mix(mix(grid[index].q,grid[index+1].q,fract(lon)),mix(grid[index+81].q,grid[index+82].q,fract(lon)),fract(lat));
    float d=.335*(lat/24.)*(lat/24.);
    float signY=part%3==1?1.:-1.;
    float tip=rnd(base+2),flake=rnd(base+3),jitter=rnd(base+4)-.5;
    float angle=(lon/80.-.5)*3.141593;
    float mx=sin(angle),my=signY*cos(angle);
    // Lower lashes fan downwards at the tear duct and sweep into the
    // surrounding cheek coat. Break up the former straight lower seam.
    float lower=signY<0.?1.:0.;
    float fan=lower*smoothstep(.048,.25,d);
    float bridge=lower*(1.-smoothstep(-.19,.13,q.x));
    float comb=.24*sin(11.*mx+3.*signY)+.15*sin(23.*mx+.41);
    // Use fixed UV coordinates. Fine and coarse tufts move with the skin,
    // without reseeding at an eyelid fold or when switching cameras.
    float2 uv=float2(mx*.386,d);
    float2 patch=vellus_guide(uv*float2(11.4,7.7),part+157u);
    float2 down=vellus_guide(uv*float2(26.8,15.5),part+3251u);
    float2 group=.58*patch+.42*down;
    float2 flow=float2(.53*mx+.39+.52*jitter+fan*1.13-.27*bridge+comb,my+.48*jitter+fan*.53);
    flow+=float2(.61*group.y+.36*group.x,.21*group.x*signY);
    // Blend the downward lie beside the nose into the outward cheek fan.
    // The two vellus fields vary the wisps along the anchored follicle row.
    float lowerNap=lower*smoothstep(.046,.129,d);
    float nasal=bridge*smoothstep(.037,.110,d);
    float wisps=smoothstep(.32,1.06,tip+.27*group.x+.19*down.x);
    float2 nasalFlow=float2(-.17+.80*group.y+.60*jitter,-.64+.35*group.x);
    flow=mix(flow,nasalFlow,nasal*(.58+.26*wisps));
    // Comb the upper lid outward into the brow. Keep the finer hairs
    // close to the bridge at the inner corner.
    float brow=(1.f-lower)*smoothstep(.038,.127,d);
    float outer=smoothstep(-.33,.56,mx);
    float shade=outer+(.16f+.33f*smoothstep(.12,.94,v.gaze[part>=3?1:0].z))*(1.f-outer);
    float relief=brow*outer;
    flow.x+=relief*(.49+.35*down.y+.26*patch.x);
    flow.y-=relief*(.22+.39*outer)+.14*lowerNap*outer;
    float2 tangent=dot(flow,flow)>1e-9?normalize(flow):float2(0,signY);
    float3x3 frame=orbitBasis(q.w);
    float3 flat=frame[0],up=frame[1],fw=frame[2];
    float3 n=normalize(fw+flat*(q.x*1.52)+up*(q.y*1.52));
    float3 g=flat*tangent.x+up*tangent.y;
    float rim=smoothstep(.038,.084,d)*(1.-smoothstep(.17,.27,d));
    float3 dir=normalize(g-n*dot(n,g)+(.51+.4*tip-.42*fan+.43*rim+.26*nasal)*n);
    float3 rest=orbitCenter(q.w)+frame*q.xyz;
    float l=(.029+.101*tip+.047*rnd(base+5))*mix(.44,1.21,smoothstep(.036,.155,d));
    l*=mix(1.,.53+.69*flake,fan);
    l*=.68+.15*flake+.19*smoothstep(.054,.21,d);
    l*=1.+(1.-lower)*smoothstep(.043,.138,d)*(.54+.19*comb)+.26*rim;
    float closed=v.gaze[part>=3?1:0].z;
    l*=(1.-bridge*(.22+.10*tip))*(1.-.27*closed);
    l*=1.+nasal*(-.045+.41*wisps)+.12*lowerNap*group.x;
    l*=1.+.25*group.x;
    l*=mix(1.23f,1.f,outer);
    l*=1.-.12*rim*outer+.12*relief*down.x;
    float3 bend=-.24*n+.12*jitter*up+.16*down.y*flat;
    bend+=nasal*(.12*n-.06*up+(.30*patch.y+.17*down.y+.11)*flat);
    bend+=relief*(flat*(.19+.14*patch.y)-up*.22)-.19*lowerNap*outer*up;
    float3 p=rest+l*t*(dir+t*bend);
    float4 pos=float4(p,1);
    p=globalPoint(float3(dot(pos,v.face[0]),dot(pos,v.face[1]),dot(pos,v.face[2])),v);
    dir=posedDir(dir+2.*t*bend,v);
    float4 clip=project(p,v);
    float pixel=2.*max(clip.w,1e-5)/(v.motion.z*v.right.w);
    // Deeply covered roots at the lid margin, fuller guard hairs farther
    // up the brow. Let the shaft taper to zero before pixel filtering.
    float hidden=.80-.16*shade-.09*wisps-.20*(1.-lower)*smoothstep(.066,.134,d);
    float radius=(.00219+.00266*rnd(base+6))*vellus_emergence(t/.45,hidden)
                *(1.-t)*(1.+(.94-.19*shade)*t)*(1.+.125*patch.x);
    radius*=1.-lowerNap*(.07+.14*wisps+.205*bridge);
    radius*=1.-.024*(1.-lower)*smoothstep(.09,.20,d);
    radius*=mix(0.98f,1.f,outer);
    // Keep the analytic pixel box for unresolved hairs. Resolve thicker
    // shafts at the four MSAA locations, with a continuous handoff.
    float2 mode=subpixel_filter(radius/pixel,.6f,1.f,mix(1.f,1.1f,outer));
    float resolve=mode.x;
    float footprint=mode.y*pixel;
    float2 band=vellus_edge(radius/footprint,s);
    float3 across=cross(viewDir(p,v),dir);
    p+=(dot(across,across)>1e-9?normalize(across):v.right.xyz)*band.y*footprint;
    float4 edge=mix(mix(grid[index].lid,grid[index+1].lid,fract(lon)),
                    mix(grid[index+81].lid,grid[index+82].lid,fract(lon)),fract(lat));
    float span=edge.x;
    // Keep the root in the darker colour of the follicle. A broad
    // transition follows the skin, even when a blink raises the lower lid.
    float local=span+.018*flake+.029*t+.012*jitter+.009*comb+.024*group.x;
    float warm=span+.044*flake+.015*t+.024*jitter+.017*comb+.016*lower*group.x+.002*lower;
    float blend=mix(smoothstep(.043,.178,warm),smoothstep(.038,.196,local),shade);
    float tear=smoothstep(.12,.56,-q.x)*smoothstep(.02,.36,-q.y);
    float3 col=mix(float3(.029,.018,.012),float3(.81,.763,.70),blend)*(.38+.8*flake+.055*shade*(.5-flake));
    // Fine cover beside each eyelid takes on the coat pigment.
    if(v.coatTint.w>0.f)col*=mix(float3(1.f),v.coatTint.rgb,.80f*blend);
    col*=mix(float3(1),float3(.74,.60,.52),tear);
    col*=mix(float3(1),float3(.78,.74,.71),lower*(.53+.47*flake));
    col*=1.-bridge*float3(.19,.23,.27);
    col*=1.-nasal*(.52-.1*t+.042*group.x);
    float rimDepth=1.-smoothstep(.07,.23,d);
    col*=1.-(.13+.21*rimDepth)*shade*(1.-t)-.045*(1.-shade)*(1.-t);
    col*=1.-.18*rimDepth*shade;
    float3 hn=normalize(posedDir(n*.52+fw*.48,v));
    float wet=coatWet(rotateY(p-float3(0,0,v.motion.x),-v.motion.y),rotateY(hn,-v.motion.y),v);
    col*=(1.+.15*patch.x)*(1.-.72*wet);
    return Lash{project(p,v),tonemap(velvet(col,p,hn,v.eye.xyz,.74,.14+.77*t,v)),band,float3(band,resolve)};
}
fragment float4 eyebrow(Lash in [[stage_in]]){
    float2 band=subpixel_band(in.ribbon,in.sampleBand);
    return float4(in.rgb,vellus_coverage(band));
}

// Expand the shared Blood centerline. The two triangles of either
// adjacent segment use the same bisector at their common knot.
struct WhiskerPixel {float4 clip [[position]];float4 color;};
vertex WhiskerPixel whiskers(uint ix [[vertex_id]],uint k [[instance_id]],constant View& v [[buffer(1)]],
                             device const float4* paths [[buffer(5)]]){
    constexpr uint steps=12;
    uint j=ix/6u+((0x2cu>>(ix%6u))&1u), idx=(steps+1)*k+j;
    float t=float(j)/float(steps), wet=paths[idx].w;
    float side=((0x32u>>(ix%6u))&1u)?1.:-1.;
    float3 p=globalPoint(paths[idx].xyz,v);
    float3 axis=paths[idx+uint(j<steps)].xyz-paths[idx-uint(j>0)].xyz;
    float3 T=normalize(rotateY(axis,v.motion.y)), V=viewDir(p,v);
    float3 edge=normalize(cross(V,T)+1.e-6*v.right.xyz);
    // Avoid sparkling tips. Spread any subpixel diameter over the
    // filter footprint and retain the fraction of covered area.
    float radius=(.0030+.0019*rnd(k+4))*(1.-.956*t);
    float pixel=2.*project(p,v).w/(v.motion.z*v.right.w);
    float expanded=max(radius,.49*pixel);
    float opacity=radius/expanded;
    float cosTL=dot(T,v.key.xyz);
    float gloss=pow(saturate(dot(V,2.*T*cosTL-v.key.xyz)),24.);
    float level=mix(.081+.133*rnd(k+33),.54,smoothstep(0.,.89,t))*(1.-.30*wet);
    float3 light=.69*v.sky.xyz+.47*v.key.w*v.lightColor.rgb*sqrt(saturate(1.-cosTL*cosTL));
    light+=.44*v.lightColor.rgb*gloss;
    float3 color=tonemap(float3(.932,.864,.752)*level*light);
    return WhiskerPixel{project(p+side*expanded*edge,v),float4(color,opacity)};
}
fragment float4 vibrissa(WhiskerPixel in [[stage_in]]){return in.color;}
// The outer rows of the moving lip belong to the cheek. Place each
// root on its actual ring triangle, including under asymmetric stretch.
vertex Lash cornerDown(uint ix [[vertex_id]],uint k [[instance_id]],
                       device const Skin* lip [[buffer(5)]],
                       constant uint2& grid [[buffer(6)]],constant View& v [[buffer(1)]]){
    uint base=9*k+638019u;
    float side=(k&1u)?1.f:-1.f;
    float t=(float(ix/6)+float((0x2cu>>(ix%6))&1u))*.5f;
    float s=((0x32u>>(ix%6))&1u)?1.f:-1.f;
    float across=rnd(base)-.5f;
    float rim=.31f+.68f*rnd(base+1);
    // Continue the two patches onto the underside of the lip. Only
    // the outer hem carries fur. Keep the moving wet rim uncovered.
    bool chin=k%5u==0;
    float lon=chin ? .5f+.33f*across : .5f-.25f*side+.265f*across;
    if(chin)rim=0.13f+.34f*rnd(base+1);
    float2 at=float2(lon*float(grid.x),(.5f+.5f*rim)*float(grid.y-1));
    uint a=uint(at.y)*grid.x+uint(at.x);
    float2 uv=fract(at);
    float3 b=lip[a+1].p,c=lip[a+grid.x].p;
    float3 root;
    if(uv.x+uv.y<1.f)root=float3(lip[a].p)*(1.f-uv.x-uv.y)+b*uv.x+c*uv.y;
    else root=float3(lip[a+1+grid.x].p)*(uv.x+uv.y-1.f)+b*(1.f-uv.y)+c*(1.f-uv.x);
    float2 wave=vellus_guide(at*float2(.32f,.48f),5489u);
    float density=smoothstep(.35f,.73f,rim+.09f*wave.x)*(1.-smoothstep(.32f,.50f,abs(across)));
    float3 n=normalize(posedDir(float3(.89f*side,-.31f+wave.x*.12f,.58f),v));
    float fleck=rnd(base+3),tip=rnd(base+4);
    float3 dir=normalize(posedDir(float3(side*(.74f+.41f*rnd(base+5)),
                      -.64f+.47f*(fleck-.5f)-.39f*smoothstep(-.048f,.29f,side*across)+.36f*wave.y,-.12f+.55f*(rnd(base+2)-.5f)),v));
    float3 bend=.21f*posedDir(float3(-.23f*side,-.77f,-.53f),v);
    if(chin){
        // The short, downward sweep is attached to the lower jaw plane,
        // with the head X axis providing the transverse direction.
        float3 down=-normalize(rotateY(v.mouth[1].xyz,v.motion.y));
        float3 right=normalize(posedDir(float3(1,0,0),v));
        float3 front=normalize(cross(down,right));
        float spread=-1.75f*across+.45f*wave.y+.81f*(fleck-.5f);
        density=smoothstep(.15f,.42f,rim+.09f*wave.x)*(1.f-smoothstep(.28f,.50f,abs(across)));
        n=normalize(.43f*down+.72f*front-.46f*across*right);
        dir=normalize(down+spread*right+(1.11f+.78f*rnd(base+5))*front);
        bend=.27f*down-.34f*front+.23f*wave.x*right;
    }
    float len=(.047f+.138f*tip)*density*(1.f+.17f*wave.x);
    if(chin)len*=1.04f+.13f*wave.x;
    float3 p=globalPoint(root,v)+t*len*(dir+t*bend);
    dir=normalize(dir+2.f*t*bend);
    float pixel=2.f*max(project(p,v).w,1e-5f)/(v.motion.z*v.right.w);
    float radius=(.0027f+.0033f*rnd(base+6))*density*(1.f-t*t)*vellus_emergence(t/.45f,.33f);
    float2 mode=subpixel_filter(radius/pixel,.6f,1.f,.69f);
    float2 band=vellus_edge(radius/(pixel*mode.y),s);
    float3 span=cross(viewDir(p,v),dir);
    p+=(dot(span,span)>1e-9?normalize(span):v.right.xyz)*band.y*pixel*mode.y;
    float wet=coatWet(root,rotateY(n,-v.motion.y),v);
    float3 pigment=mix(float3(.032,.020,.013),float3(.74,.65,.55),smoothstep(.12,.93,density+.16*t));
    if(chin)pigment*=.22f+.48f*t;
    float3 col=pigment*(.48+.65*fleck+.13*wave.x)*(.56+.34*t)*(1.-.72*wet);
    return Lash{project(p,v),velvet(col,p,n,viewDir(p,v),.69,.24+.61*t,v),band,float3(band,mode.x)};
}
