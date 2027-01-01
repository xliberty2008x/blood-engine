// Curved surface in bind space, attached to the skinned head, not the camera.
struct EyeGrid { float4 q, lid; };
struct EyePixel {
    float4 clip [[position]];
    float4 q,lid;
    float3 p;
    float3 localEye;
};
float3 posedDir(float3 a,constant View& v){
    return rotateY(float3(dot(v.face[0].xyz,a),dot(v.face[1].xyz,a),dot(v.face[2].xyz,a)),v.motion.y);
}
// Tangent frame of the two orbital openings. The basis mirrors together
// with the head. Origin is the plane of the socket, not the corneal pole.
float3x3 orbitBasis(float side){
    float3 outwards=float3(side,0,0),up=float3(0,.9781476,-.2079117),fw=float3(0,.2079117,.9781476);
    float3 normal=normalize(fw+.253*outwards+.105*up);
    float3 u=normalize(outwards-.253*fw);
    return float3x3(u,normalize(cross(normal,u))*side,normal);
}
float3 orbitCenter(float side){
    return float3(side*1.001,9.9,5.335)+.088*float3(0,.9781476,-.2079117)+3.124*float3(0,.2079117,.9781476);
}
struct OrbitPixel {float4 clip [[position]];float3 normal;float3 p;float3 q;float wall [[flat]];};
vertex OrbitPixel orbitVertex(uint ix [[vertex_id]],device const float4* surface [[buffer(5)]],constant View& v [[buffer(1)]]){
    float4 q=surface[2*ix],n=surface[2*ix+1];
    float3x3 frame=orbitBasis(q.w==0.?1.:q.w);
    float4 pos=float4(orbitCenter(q.w)+frame*q.xyz,1.);
    if(q.w==0.)pos=float4(q.xyz,1.);
    float3 p=globalPoint(float3(dot(pos,v.face[0]),dot(pos,v.face[1]),dot(pos,v.face[2])),v);
    return OrbitPixel{project(p,v),posedDir(q.w==0.?n.xyz:frame*n.xyz,v),p,q.xyz,n.w};
}
fragment float4 orbitInk(OrbitPixel x [[stage_in]],constant View &v [[buffer(1)]]){
    float3 e=viewDir(x.p,v),n=normalize(x.normal);
    n=dot(n,e)<0.?-n:n;
    float3 L=normalize(v.key.xyz+.47*e);
    float3 ivory=mix(float3(.45,.49,.42),float3(.89,.77,.53),smoothstep(-.22,-.01,x.q.z));
    if(x.wall>1.5)ivory=float3(.54,.53,.40);
    float3 iris=mix(float3(.012,.029,.036),float3(.073,.30,.34),smoothstep(.125,.152,length(x.q.xy)));
    float3 globe=mix(float3(.31,.55,.56),iris,smoothstep(-.008,.017,x.q.z));
    float3 color=mix(globe,ivory,saturate(x.wall))*(.27+.71*saturate(dot(n,L)));
    color+=(.35-.29*saturate(x.wall))*pow(saturate(dot(n,normalize(L+e))),32.);
    return float4(color,1);
}
vertex EyePixel cornea(uint ix [[vertex_id]],device const EyeGrid* grid [[buffer(5)]],constant View& v [[buffer(1)]]){
    float4 q=grid[ix].q;
    float3x3 frame=orbitBasis(q.w);
    float3 outwards=frame[0],up=frame[1],forward=frame[2];
    float3 rest=orbitCenter(q.w)+frame*q.xyz;
    float4 pos=float4(rest,1.);
    float3 p=globalPoint(float3(dot(pos,v.face[0]),dot(pos,v.face[1]),dot(pos,v.face[2])),v);
    float3 sight=viewDir(p,v);
    float3 l=float3(dot(posedDir(outwards,v),sight),dot(posedDir(up,v),sight),dot(posedDir(forward,v),sight));
    return EyePixel{project(p,v),q,grid[ix].lid,p,l};
}
float softbox(float3 r, float3 axis, float2 extent, float blur){
    axis=normalize(axis);
    float3 across=normalize(cross(float3(0,1,0),axis));
    float2 xy=float2(dot(r,across),dot(r,cross(axis,across)))/max(.02,dot(axis,r));
    float2 e=abs(xy)-extent;
    float mask=(1.-smoothstep(-blur,blur,max(e.x,e.y)))*step(.05,dot(axis,r));
    return mask;
}
// The observer and intersection are in the same local orthonormal frame.
// B is a normal to the plane through the origin. P is the point of entry.
// Optical directions use unit vectors in scene scale. refract_plane in
// Blood also accepts arbitrary lengths, and evaluates the predicate in f64.
float4 ocularPlane(float3 P,float3 I,float3 N,float3 B,float eta){
    if(dot(I,N)>0.)return float4(0);
    float3 T=refract(I,N,eta);
    float den=dot(T,B);
    float depth=dot(P,B);
    if(den==0.||depth*den>0.)return float4(0);
    return float4(P-T*(depth/den),1.);
}
// Broad sky, far dark contours and the divided key source share the same
// directions in both eyes. Its solid angle controls peak radiance.
// Project each emitter into the actual gap at the point of reflection.
// The wet outer rim itself lies in front of the aperture.
struct EyeGap { float3 forward,up; float2 heights; float depth; };
float panelFraction(float2 xy,float2 extent,float radius,float3 Q,float3 axis,EyeGap gap) {
    float2 band=float2(-extent.y,extent.y);
    if (gap.depth>0.f) {
        float2 z=float2(dot(Q,gap.forward),dot(axis,gap.forward));
        float2 y=float2(dot(Q,gap.up),dot(axis,gap.up));
        band=glintBand(gap.heights,gap.depth,z,y,extent.y);
    }
    return glintArea(xy,extent,float2(radius),band);
}
float3 eyeIncident(float3 origin, float3 R, float blur, constant View& v,EyeGap opening){
    float3 K=v.key.xyz;
    float w=max(.003,v.lightColor.w);
    float2 h=w*float2(.90,1.24);
    float c=dot(R,K);
    float2 xy=float2(dot(R,v.horizontal.xyz),dot(R,v.vertical.xyz))/max(.01,c);
    float3 keyColumn=K+clamp(xy.x,-h.x,h.x)*v.horizontal.xyz;
    float lit=step(.01,c)*panelFraction(xy,h,blur+.018,keyColumn,v.vertical.xyz,opening);
    float2 pane=abs(xy/h+float2(.26,.13));
    float bars=smoothstep(.013,.065+blur/w,min(pane.x,pane.y));
    float3 lamp=v.key.w*v.lightColor.xyz/(4.*h.x*h.y);
    float2 aperture=xy/h;
    float2 sun=aperture-float2(.29,.32);
    float highlight=.067+blur*blur/(w*w);
    float3 radiance=lamp*lit*(.39+.61*bars)*(.21+.58*smoothstep(-.7,.4,aperture.y)
                      +.36*exp(-dot(sun,sun)/highlight)/highlight);
    // Use the same two cylinders and tree distribution as the exterior.
    // Suppress angular frequencies too high for the current pixel footprint.
    float altitude=smoothstep(-.18,.40,R.y);
    float gate=(1.-smoothstep(.029,.088,blur))*(1.-smoothstep(.73,.94,abs(R.y)));
    float3 deck=float3(.077,.037,.023)*v.sky.w;
    float3 air=v.sky.xyz*(.075+1.24*altitude);
    float3 room=mix(deck,air,smoothstep(-.37,.03,R.y));
    if (gate>0. && R.y>-.31) {
        float3 exterior=(v.climate.z>0. && v.vertical.w>1.5)?canopy(R,v):defocused(origin,R,v);
        room+=gate*mix(deck,exterior/(1.+1.45*exterior),smoothstep(-.31,-.04,R.y))*.51;
    }

    // The high fill is an area source. Project its transom and frame into
    // the reflected direction, with a finite angular footprint at every zoom.
    float3 fill=normalize(float3(.22,.42,1.));
    float3 U=normalize(cross(float3(0,1,0),fill));
    float3 V=cross(fill,U);
    float f=dot(R,fill);
    float3 window=float3(6.3,24.9,27.1);
    float plane=dot(window-origin,fill);
    float3 hit=origin+R*(plane/max(.001,f))-window;
    float2 paneUV=float2(dot(hit,U),dot(hit,V))/max(.001,plane);
    float edge=.016+blur;
    float2 sizeHalf=float2(.125,.083);
    float3 column=(window-origin)/max(.001,plane)+clamp(paneUV.x,-sizeHalf.x,sizeHalf.x)*U;
    float win=panelFraction(paneUV,sizeHalf,edge,column,V,opening);
    float frame=smoothstep(.002,.012+blur,abs(paneUV.x+.024));
    float foliage=valueNoise(paneUV*float2(19.,31.));
    float veil=smoothstep(-.077,.035,paneUV.y+.108*(foliage-.66));
    float3 tint=mix(v.sky.xyz,v.lightColor.xyz*.31,.11);
    float solid=1./(1.+blur*blur/(sizeHalf.x*sizeHalf.y));
    room+=tint*win*step(.01,f)*step(.01,plane)*solid*(.32+.68*frame)*(5.5+115.*veil);
    float veilFill=mix(.64,1.,valueNoise(R.xy*float2(9.,6.)+R.z));
    room+=v.sky.xyz*softbox(R,normalize(float3(.43,.53,.85)),float2(.412,.223),blur+.10)
          *(.35+3.67*smoothstep(.17,.66,R.y))*veilFill;
    room+=v.sky.xyz*softbox(R,K,h*2.65,blur+.15)*1.6;
    // Intersect the outgoing ray with the moving lid aperture. Angular
    // extent of the integration footprint softens the edge at grazing views.
    float gateFill=1.f;
    if(opening.depth>0.f){
        float fwd=dot(R,opening.forward);
        float projected=opening.depth*dot(R,opening.up);
        float2 clearance=opening.heights*max(0.f,fwd)+float2(projected,-projected);
        float margin=max(.0003f,opening.depth*blur);
        gateFill=smoothstep(0.f,.055f,fwd)*smoothstep(-margin,margin,min(clearance.x,clearance.y));
    }
    for(int k=0;k<2;k++){
        BounceGlobe g=bounceGlobe(origin,k,v);
        float2 uv=(R-g.axis).xy/max(.01f,g.sine);
        float foliage=valueNoise(uv*float2(4.f,2.f));
        float lintel=smoothstep(-.46f-blur,.18f+blur,uv.y+.29f*(foliage-.5f));
        float post=smoothstep(.01f,.11f+blur,abs(uv.x-.24f));
        float detail=1.f-smoothstep(.022f,.158f,blur);
        float env=mix(1.f,.28f+1.78f*lintel*(.48f+.52f*post)*(.58f+.67f*foliage),detail);
        float penumbra=(k==0 ? .091f : .008f);
        room+=(k==0 ? env : 1.f)*gateFill*g.L*skylobe_reflection(g.sine,clamp(dot(R,g.axis),-1.f,1.f),saturate(blur+penumbra));
    }
    return radiance+room;
}
// Exposed surfaces (enamel, nose) share these emitters without a lid.
float3 eyeIncident(float3 origin,float3 R,float blur,constant View& v){
    EyeGap freeSpace={float3(0.),float3(0.),float2(0.),0.};
    return eyeIncident(origin,R,blur,v,freeSpace);
}
// Lambertian view through two parallel lid margins. Match blink_sky in
// Blood. The distances are from this fragment to each moving edge.
float blinkSky(float lower,float upper,float depth){
    float2 h=max(float2(lower,upper),float2(0.f));
    float2 scale=max(h,float2(depth));
    float2 y=h/scale, z=depth/scale;
    float2 v=y*rsqrt(y*y+z*z);
    return .5f*(v.x+v.y);
}
fragment float4 ocular(EyePixel g [[stage_in]],constant View &v [[buffer(1)]]){
    float2 p=g.q.xy;
    float side=g.q.w;
    float4 look=v.gaze[side>0.?1:0];
    float3 V=viewDir(g.p,v);
    float3x3 frame=orbitBasis(side);
    float4 seat=v.seat[side>0.?1:0];
    float3 tangent=normalize(posedDir(frame[0],v));
    float3 vertical=normalize(posedDir(frame[1],v));
    float3 forward=normalize(posedDir(frame[2],v));
    float2 dx=dfdx(p),dy=dfdy(p);
    float aa=clamp((length(dx)+length(dy))*.36,.0006,.036);
    float blur=clamp(aa*2.8,.007,.105);
    // Signed distance to a sloped lower lid. Finite meniscus curvature
    // tracks the moving contact line, widening at the nasal corner.
    float wetDist=g.lid.w;
    float2 dg=float2(dfdx(wetDist),dfdy(wetDist));
    float jac=dx.x*dy.y-dy.x*dx.y;
    float2 slope=float2(dg.x*dy.y-dg.y*dx.y,jac)*sign(jac);
    float2 tilt=normalize(slope+float2(0,1.e-8));
    float distanceToLid=wetDist*tilt.y;
    float nasal=1.-smoothstep(-.38,-.075,p.x);
    float gap=max(0.,g.lid.z+g.lid.w);
    float canthus=1.-smoothstep(-.366,-.247,p.x);
    float exposed=smoothstep(.003,.085,gap);
    // A thicker pool where the two lid rims join. The visible wedge
    // follows both edges during a blink, not the gaze vector.
    float width=.013+.006*nasal+.004*look.z+.022*canthus*exposed;
    float aaWet=width+aa;
    float meniscus=exp(-pow(abs(distanceToLid-.36*width)/(.54*aaWet),2.))*width/aaWet;
    float2 ratio=p/seat.xy;
    float2 cap=p*seat.z/(seat.xy*seat.xy*sqrt(max(.23,1.-dot(ratio,ratio))));
    // Gradient of a shallow, rotationally symmetric optical cap.
    // The limbus remains seated on the same skinned ellipsoid.
    float2 optical=p-.058f*look.xy;
    cap+=1.29f*optical*saturate(1.f-dot(optical,optical)/.185f);
    cap-=.062*look.xy;
    cap+=tilt*meniscus*(.43+.23*canthus)*exposed;
    // Derivative of the small recess in the Blood eye patch.
    float pocketT=saturate((-p.x-.245)/.136);
    cap.x-=.794*pocketT*(1.-pocketT)*(1.-look.z);
    float3 localN=normalize(float3(cap,1.));
    float3 N=normalize(tangent*localN.x+vertical*localN.y+forward*localN.z);
    float3 ray=reflect(-V,N);
    float fres=.02504+.97496*pow(1.-saturate(dot(V,N)),5.);
    // A mobile film bridges both lid margins. Use reflected scene
    // radiance and the slope of the wet edge, never a screen decal.
    float setback=max(.0001,seat.w-.42*seat.z);
    float skyView=blinkSky(g.lid.w,g.lid.z,setback);
    // Diffuse bounce from the surrounding fur still reaches the eye.
    float wetSetback=max(.004,seat.w-seat.z*sqrt(max(.0,1.-dot(ratio,ratio)))+.108);
    EyeGap opening={forward,vertical,max(float2(0.),g.lid.wz),g.lid.y==0.?wetSetback:0.};
    // The projected panels already carry most of the skylight. Bound the
    // corneal response below unity even when both lids are fully open.
    float3 reflected=(.336+.644*skyView)*fres*eyeIncident(g.p,ray,.89*blur,v,opening);
    if(g.lid.y==0.){
        float3 B=normalize(float3(float2(-.066,-.015)+look.xy,1.));
        float2 shift=float2(.010,.003)+.398*look.xy;
        float3 center=float3(shift,seat.z-seat.w-.139-.21*dot(look.xy,look.xy));
        float4 hit=ocularPlane(g.q.xyz-center,-normalize(g.localEye),localN,B,1./1.376);
        float3 U=normalize(float3(B.z,0.,-B.x));
        float2 uv=float2(dot(hit.xyz,U),dot(hit.xyz,cross(B,U)));
        // A gently folded iris, recessed at the limbus, with the pupil
        // edge behind the raised collarette. Estimate the intersection
        // along the refracted ray a second time in local iris coordinates.
        float pupilR=look.w-.021;
        float rr=length(uv);
        float flat=smoothstep(pupilR-.020,pupilR+.034,rr)*(1.-smoothstep(.278,.355,rr));
        float height=.020*flat-.015*smoothstep(.273,.356,rr);
        float3 T=refract(-normalize(g.localEye),localN,1./1.376);
        float2 slopeT=float2(dot(T,U),dot(T,cross(B,U)))/min(-.23,dot(T,B));
        uv+=slopeT*height;
        float r=length(uv);
        float angle=atan2(uv.y,uv.x+1.e-8)+side*.415;
        // Iris relief moves in material space as the pupil opens.
        float radial=(r-pupilR)/max(.043,.346-pupilR);
        float phase=angle+.016*sin(12.*angle+3.3*radial)+.012*cos(8.*angle-2.6*radial);
        float curving=.62*sin(7.*phase+1.4*radial)+.38*sin(17.*phase-2.5*radial);
        float swirl=phase+.024*curving;
        float arches=sin(33.*swirl+1.8*radial+sin(11.*phase));
        float arc=aa/max(.05,r);
        float fine=1.-smoothstep(.010,.043,arc);
        float reeds=.58*sin(71.*swirl+3.*arches+1.3*radial)+.42*cos(119.*phase-1.5*arches-2.5*radial);
        float pigment=.87+.16*curving+.10*arches*(1.-smoothstep(.03,.07,arc))+
                      fine*(.27*reeds+.06*sin(24.*radial+5.*arches));
        float crypts=exp(-pow(abs(radial-.28-.11*arches-.07*curving)/.102,2.));
        float pupilEdge=pupilR+.002*curving;
        float ring=smoothstep(pupilEdge-aa-.005,pupilEdge+aa+.019,r);
        float limbus=1.-smoothstep(.282,.368,r);
        // A high source lights the opposite crescent after refraction.
        // Project the key onto the tilted iris to rotate its gradient
        // with the head, independently of the surface reflection.
        float3 keyLocal=float3(dot(v.key.xyz,tangent),dot(v.key.xyz,vertical),dot(v.key.xyz,forward));
        float2 keyUV=float2(dot(keyLocal,U),dot(keyLocal,cross(B,U)));
        float driven=smoothstep(-.22,.55,dot(keyLocal,B));
        float roll=saturate(.51-1.53*uv.y-.83*driven*dot(uv,keyUV));
        float3 pigmentLight=mix(float3(.019,.010,.007),float3(.204,.103,.075),roll);
        float ridgeW=1.-smoothstep(.004,.013,aa);
        float radialLip=exp(-pow(abs(radial-.08-.053*arches)/.06,2.));
        float3 stroma=pigmentLight*pigment*(1.-.34*crypts+.23*ridgeW*radialLip);
        stroma*=mix(float3(.77,.68,.63),float3(1.),smoothstep(.0,.54,radial));
        stroma*=mix(float3(.53,.54,.66),float3(1.),.47*v.sky.w+.53*driven);
        stroma+=float3(.026,.015,.012)*flat*roll;
        // Keep the warm transmitted crescent separate from the cool sky
        // reflection. Its attenuation turns with the refracted iris plane.
        stroma*=mix(float3(1.),float3(.94,.8,.81),smoothstep(.03,.226,-uv.y));
        float3 pupil=float3(.009,.00195,.0055);
        float3 eye=mix(pupil,stroma,ring*limbus);
        // Peripheral rays can enter behind the iris. Blend into the
        // pigmented sclera before crossing the plane to avoid a black seam.
        float sclera=max(1.-smoothstep(.0,.026,dot(g.q.xyz-center,B)),
                         smoothstep(.317,.418,r))*hit.w+1.-hit.w;
        eye=mix(eye,float3(.033,.015,.010)*(.45+.55*roll),sclera);
        eye*=mix(.63,1.,v.sky.w)*mix(.28,1.,smoothstep(.0,.175,g.lid.z))
           *mix(.49,1.,smoothstep(.0,.090,g.lid.w));
        float occl=smoothstep(.0,.109,g.lid.z+.003)*smoothstep(.0,.035,g.lid.w+.010);
        float3 lit=(1.-fres)*eye+reflected*occl;
        float veilEye=smoothstep(.02f,.52f,ray.y+.48f)*skyView;
        lit+=v.sky.rgb*(.005f*veilEye)*occl;
        // Wide, low-valued reflection of the floor in the lower cornea.
        float floorFill=smoothstep(.01,.34,-ray.y)*(1.-smoothstep(.36,.87,-ray.y));
        lit+=float3(.010,.007,.008)*floorFill*occl*v.sky.w;
        float water=meniscus*smoothstep(.002,.052,g.lid.z)*(.73+.27*valueNoise(32.*p));
        float upperWidth=width*.67;
        float upperLine=exposed*upperWidth/(upperWidth+aa)*
            exp(-pow(abs(g.lid.z-.42*upperWidth)/(.49*upperWidth+aa),2.));
        float3 topNormal=normalize(N-.56*vertical);
        float3 lowNormal=normalize(N+.31*(tilt.x*tangent+tilt.y*vertical));
        float3 wetRay=reflect(-V,lowNormal);
        float filmF=.0204+.9796*pow(1.-saturate(dot(V,lowNormal)),5.);
        float3 poolLight=eyeIncident(g.p,wetRay,blur+.031,v,opening)*filmF;
        float3 topLight=eyeIncident(g.p,reflect(-V,topNormal),blur+.014,v,opening);
        lit+=water*(.52*reflected+.72*poolLight+v.sky.xyz*(.021+.115*smoothstep(.05,.43,wetRay.y)));
        lit+=upperLine*.014*topLight;

        float relative=g.lid.w/max(.0001,gap);
        // The pooled film tapers into the lower meniscus. Its boundaries
        // move with the two curved margins instead of the camera.
        float bowl=(1.-relative)*(.57+.43*sin(3.14159*relative));
        float bank=p.x+.382-.063*bowl+.003*sin(55.*p.y+9.*p.x);
        float surface=exposed*(1.-smoothstep(-.009-aa,.024+aa,bank));
        float damp=.58+.32*valueNoise(float2(78.,35.)*p)+.10*valueNoise(108.*p);
        float3 tissue=mix(float3(.027,.008,.006),float3(.098,.032,.019),damp);
        float wetEdge=exp(-pow(abs(bank)/(.005+aa),2.));
        float3 pool=tissue*(.40+.33*roll+.16*driven)+.40*reflected;
        pool+=wetEdge*(v.sky.xyz*.069+reflected*.8+poolLight*.21)*smoothstep(.01,.065,g.lid.z);
        lit=mix(lit,pool,surface);
        lit+=exposed*canthus*water*(.018*v.sky.xyz+.59*reflected);
        return float4(tonemap(lit),1.);
    }
    float s=g.lid.y;
    // The surface stretches between the sliding edge and pinned skin.
    // Keep the pigmented wet strip at its own width in socket space.
    float d=g.lid.x;
    float damp=.47+.42*valueNoise(p*float2(34.,13.))+.21*valueNoise(p*float2(83.,69.));
    float dark=1.-smoothstep(.009,.036+.018*damp+.010*canthus,d);
    float pores=valueNoise(float2(167.,98.)*p+5.7)-.5;
    float ridge=exp(-pow(abs(d-.013)/(.006+aa),2.));
    float3 rim=float3(.013,.007,.006)*(.67+.43*damp);
    float inner=saturate((-p.x-.11)/.25)*saturate(-s);
    rim+=inner*float3(.008,.002,.001);
    // Corneal shading cannot describe the turn at a rolled rim. Use
    // the local surface derivatives and blend out the subpixel glints.
    float3 fn=cross(dfdx(g.p),dfdy(g.p));
    float3 gn=fn*rsqrt(max(1.e-18,dot(fn,fn)));
    gn*=dot(gn,V)<0.?-1.:1.;
    float3 lipNormal=normalize(N+.57*gn);
    float3 rimRay=reflect(-V,lipNormal);
    float3 skyReflection=eyeIncident(g.p,rimRay,.043+blur+.022*damp,v,opening);
    float gleam=(.023+.23*pow(1.-saturate(dot(lipNormal,V)),4.));
    float3 edgeLight=skyReflection*gleam*(1.-smoothstep(.005,.018,aa));
    rim*=1.+.31*pores;
    rim+=inner*float3(.012,.003,.001)*(.34+.55*damp);
    rim+=ridge*(.004+.20*reflected+edgeLight)*(.44+.56*saturate(-s))*damp*(1.-.65*look.z);
    // The upper lid turns into pale fur sooner. The recessed lower
    // canthus stays in shadow as the exposed strip of skin stretches.
    float3 tint=mix(float3(.047,.030,.022),float3(.43,.37,.31),smoothstep(.038,.178,d+.033*pores+.015*saturate(s)));
    tint*=.76+.16*damp+.067*valueNoise(float2(155.*p.x+28.*p.y,40.*p.y));
    float coatLoad=coatWet(rotateY(g.p-float3(0,0,v.motion.x),-v.motion.y),rotateY(N,-v.motion.y),v);
    tint*=1.-.68*coatLoad;
    float3 wool=velvet(tint,g.p,N,V,.78,.3,v);
    float hollow=(1.-smoothstep(-.40,.09,p.x))*smoothstep(.02,.092,d)*saturate(-s);
    wool*=1.-hollow*float3(.82,.84,.85);
    return float4(tonemap(mix(wool,rim,dark)),1);
}
