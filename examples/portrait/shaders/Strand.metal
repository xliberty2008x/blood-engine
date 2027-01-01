// The three links live in posed object space. Only the final ribbon
// extrusion depends on the camera or light. All widths are in studs.
struct Fiber {
    float3 root, a, b, c; // directions of consecutive links
    float3 normal, rest;
    float2 shade;
    float step, radius, tint, wet;
};

// Integrate a transverse angular response. The restoring component along
// the rest direction keeps the fiber from flipping even during a fast kick.
// Floor contact rotates a link into the tangent plane without shortening it.
float3 fiberLink(float3 axis,float3 lag,float3 n,float step,float y,float radius,float band){
    float3 d=normalize(axis);
    float3 tilted=d+lag-d*dot(lag,d);
    // Preserve authored inward curl, resist extra penetration of the coat.
    tilted+=n*max(0.f,min(0.f,dot(n,d))-dot(n,tilted));
    float3 link=normalize(tilted);
    if(radius>0.f && step>0.f && y<radius+(1.f+band)*step)
        return pile_link(link,n.xz,max(0.f,y),step,min(radius,step),band);
    if(y+step*link.y < 0.f && step>0.f){
        float dy=clamp(-y/step,-1.f,0.f);
        float2 slide=link.xz;
        if(dot(slide,slide)<1.e-9f) slide=float2(1.f,0.f);
        link.xz=normalize(slide)*sqrt(max(0.f,1.f-dy*dy));
        link.y=dy;
    }
    return link;
}

float3 fiberLink(float3 axis,float3 lag,float3 n,float step,float y){
    return fiberLink(axis,lag,n,step,y,0.f,0.f);
}

// A C1 cut-height field and its analytic gradient in bind space.
// The scalar is the clipper envelope; the transverse slope combs nearby
// follicles towards its crests. No cell identity is carried by a tip.
float4 cutHeights(int3 cell){
    uint h=as_type<uint>(cell.x)*0x8da6b343u+as_type<uint>(cell.y)*0xd8163841u+as_type<uint>(cell.z)*0xcb1ab31fu;
    uint4 v=h+uint4(0u,0x8da6b343u,0xd8163841u,0x8da6b343u+0xd8163841u);
    v^=v>>16u; v*=0x7feb352du; v^=v>>15u;
    return float4(v>>8u)*(2.f/16777216.f)-1.f;
}
float4 cutField(float3 p){
    int3 cell=int3(floor(p));
    float4 a=cutHeights(cell);
    float4 b=cutHeights(cell+int3(0,0,1));
    float3 f=fract(p);
    float3 m=f*f*(3.f-2.f*f),s=6.f*f*(1.f-f);
    float4 z=mix(a,b,m.z);
    float2 x=mix(z.xz,z.yw,m.x);
    float4 dz=b-a;
    return float4(mix(z.y-z.x,z.w-z.z,m.y)*s.x,(x.y-x.x)*s.y,
                  mix(mix(dz.x,dz.y,m.x),mix(dz.z,dz.w,m.x),m.y)*s.z,mix(x.x,x.y,m.y));
}
// Pull the transverse direction back through the deformed triangle.
// Use its adjugate up to positive scale, so thin triangles cannot cause
// large excursions. At the comb pole the transported tangent fades to zero.
float3 cutCross(float3 side,float3 u,float3 v,float3 a,float3 b){
    float3 normal=cross(u,v);
    float3 t=cross(normal,side);
    float3 pulled=dot(t,v)*a-dot(t,u)*b;
    // Same contract as Blood weave_axis for these model-scale edges.
    // Zero-area triangles have no transverse material direction.
    float3 base=cross(a,b);
    float scale=max(max(abs(pulled.x),abs(pulled.y)),abs(pulled.z));
    if(scale==0.f || dot(base,base)==0.f)return float3(0);
    return normalize(pulled/scale);
}

// Sample the original three quadratic chords. The small sinusoidal curl
// is fixed to the follicle. Its phases below are 5.2/3, 10.4/3 and 5.2.
Fiber growFiber(uint k,device const Skin* mesh,device const Guide* coat,
                device const Seed* seeds,device const float* bind,device const float4* pattern,
                device const packed_float3* lag,device const packed_float3* tipLag,constant View& v){
    Seed f=seeds[k];
    float z=1.0-f.x-f.y;
    float3 p=float3(mesh[f.a].p)*f.x+float3(mesh[f.b].p)*f.y+float3(mesh[f.c].p)*z;
    float3 n=normalize(float3(mesh[f.a].n)*f.x+float3(mesh[f.b].n)*f.y+float3(mesh[f.c].n)*z);
    Guide g=coat[f.a], b=coat[f.b], c=coat[f.c];
    float3 axis=float3(g.dir)*f.x+float3(b.dir)*f.y+float3(c.dir)*z;
    float l=(g.len*f.x+b.len*f.y+c.len*z)*f.len;
    float3 ra,rb,rc;
    for(int j=0;j<3;++j){ra[j]=bind[14*f.a+j];rb[j]=bind[14*f.b+j];rc[j]=bind[14*f.c+j];}
    float3 rest=ra*f.x+rb*f.y+rc*z;
    float4 flock=pattern[k];
    bool fine=g.zone>=4.;
    float3 flow=axis-n*dot(axis,n);
    // Work in the transported local frame, including the basis for curl.
    float3 lateral=cross(n,axis);
    float3 tangent=lateral*rsqrt(dot(lateral,lateral)+.011);
    float3 along=cross(tangent,n);
    float u=sin(f.phase),q=cos(f.phase);
    // A dense down layer and occasional stronger, more reflective guard hairs.
    // All variation is bound to the rest position and follicle seed.
    float guard=smoothstep(1.02,1.37,f.len);
    float clump=sin(dot(rest,float3(13.9,3.2,-7.1))+.91*flock.y);
    float3 dir=normalize(flow+n*((fine?.39:.43)+.12*u+.12*guard)
                         +tangent*(flock.x+.117*u+.078*clump)+along*(.075*q));
    float3 bend=float3(0,-g.sag,0)+tangent*(flock.y+.081*q-.147*clump)-n*(.132+.062*q);
    // Keep the fine coat over the cheeks close to its lie, leaving
    // longer outer hairs on the ruff. The phase coheres across a lock.
    float cheek=smoothstep(5.1,7.35,rest.z)*smoothstep(7.5,9.6,rest.y);
    float align=mix(.14,.42,cheek)*(1.-.47*guard);
    dir=normalize(mix(dir,axis,align));
    bend-=tangent*align*(.081*q-.147*clump);
    l*=mix(.96,1.17-.18*cheek,guard);
    // Offset the parting on the two cheek pads, anchored to the skin.
    float pads=cheek*smoothstep(.9,1.9,abs(rest.x))*(1.-smoothstep(10.05,11.35,rest.y));
    float whorl=sin(1.83*rest.y+rest.x+.88*rest.z);
    dir=normalize(dir+pads*(.13*whorl*along+.07*tangent));
    l*=1.+pads*(.045*whorl+.031*rest.x);
    // Short nap follows each rounded pad, turns down towards the lip
    // and softens the bare margin at the outer mouth corners.
    if(g.zone==4. && rest.z>8.0){
        float h=dot(rest-float3(0,9.9,5.335),float3(0,.9781476,-.2079117));
        float arc=smoothstep(.398,.747,abs(rest.x))*smoothstep(-1.475,-1.38,h)
                 *(1.-smoothstep(-1.25,-.88,h));
        float3 down=normalize(float3(-v.face[0].y,-v.face[1].y,-v.face[2].y));
        float3 front=normalize(float3(v.face[0].z,v.face[1].z,v.face[2].z));
        dir=normalize(dir+arc*(.65*down+.37*front+.13*n));
        l+=arc*f.len*.089;
    }
    if(f.phase>=6.2831855f){
        // Converge into small locks and turn the down towards the edge
        // of the pad. Head-space axes follow the cheek, including on barks.
        float h=dot(rest-float3(0,9.9,5.335),float3(0,.9781476,-.2079117));
        float swing=.17*sin(21.*h+9.*abs(rest.x)+flock.x)+.085*q;
        float3 side=float3(v.face[0].x,v.face[1].x,v.face[2].x)*sign(rest.x);
        float3 down=-float3(v.face[0].y,v.face[1].y,v.face[2].y);
        float fan=smoothstep(.036,.61,abs(rest.x));
        float3 comb=side*(.31+.48*fan)+down*(.47-.24*fan+swing);
        comb-=n*dot(n,comb);
        dir=normalize(.54*dir+.68*comb+(.24+.081*u)*n);
        bend=.49*bend+.109*down-.083*n;
        l*=1.18+.092*clump+.09*q;
    }
    // When the muzzle lifts, the hanging undercoat has to bridge
    // the edge of the two overlapping neck surfaces.
    float bib=smoothstep(3.6,5.7,rest.z)*(1.-smoothstep(7.64,8.70,rest.y))
              *smoothstep(4.9,6.6,rest.y)*(1.-smoothstep(1.6,3.2,abs(rest.x)));
    l*=1.+.66*bib;
    dir=normalize(dir+.46*bib*n+float3(.05*u,-.22,.15)*bib);
    if(g.zone==2.) {
        // A longer flowing fringe covers the hard tips of the legacy tail mesh.
        float3 sweep=normalize(axis+.21*dir+float3(0.,-.19,0.));
        dir=normalize(mix(dir,sweep,smoothstep(.95,3.7,rest.x)*.65));
        l*=1.27;
    }
    // The shorter rounded coat has a narrow length distribution.
    if(g.zone==1. && rest.z < -3.9){
        float trim=(1.-smoothstep(-6.73,-3.90,rest.z))*(1.-smoothstep(6.93,9.66,rest.y))*smoothstep(2.7,4.4,rest.y);
        l*=mix(1.,.95/(.33+.72*f.len),trim);
    }
    float3 mask=float3(abs(rest.x)-1.,rest.y-10.62,rest.z);
    l*=flock.z;
    if(rest.z>6 && rest.y>7.9){
        float d=length(mask.xy*float2(.92,1.15));
        l*=smoothstep(.43,.724,d);
        float muzzle=smoothstep(8.43,9.23,rest.z);
        float scuff=smoothstep(.31,.63,abs(rest.x));
        l*=mix(1.,.93+.31*scuff,muzzle);
        if(g.zone==1.)l*=1.-.24*smoothstep(7.9,8.7,rest.y)*smoothstep(6.,6.9,rest.z);
        l*=1.-.28*smoothstep(.88,1.35,abs(rest.x))*smoothstep(11.75,12.16,rest.y);
    }
    // Short crimped hairs over the toes. Keep the underside of the pads
    // uncovered even when the foot turns up towards the camera.
    if(g.zone==5.)l*=earDown(rest);
    float foot=g.zone==3.?1.-smoothstep(.88,2.12,rest.y):0.;
    l*=1.+foot*(.63+.13*guard);
    dir=normalize(dir+foot*(n*.17+tangent*(.16*u+.11*flock.x)));
    // Blend fields at two local cut scales, without rescaling absolute
    // coordinates across the forehead. The finer wave follows the short nap.
    float4 broad=cutField(rest*1.84f);
    float4 small=cutField(rest*4.37f+float3(2.8f,.23f,5.9f));
    float4 patch=mix(broad,small,.30f+.48f*cheek);
    float3 across=cutCross(tangent,float3(mesh[f.b].p)-float3(mesh[f.a].p),
                            float3(mesh[f.c].p)-float3(mesh[f.a].p),rb-ra,rc-ra);
    float gradient=dot(patch.xyz,across);
    float gather=gradient*rsqrt(1.f+gradient*gradient);
    float relief=patch.w;
    float strength=(fine?.44f:1.f)*mix(1.f,.23f,foot)*mix(1.f,.41f,shortCoat(rest));
    strength*=smoothstep(.055f,.29f,l);
    // Protect eyelid contact, the cutaway under the nose and the lip.
    float orbit=length(mask.xy*float2(.92f,1.15f));
    strength*=1.f-cheek*(1.f-smoothstep(.55f,.95f,orbit));
    // Keep the longest outer hairs from sticking straight up, especially
    // along the tail plume. They comb with their neighbours but carry
    // less of the high-frequency curl than the down underneath.
    float fly=smoothstep(1.06f,1.32f,f.len)*smoothstep(.25f,.95f,u);
    strength*=mix(1.f,.26f,smoothstep(1.04f,1.49f,f.len))*(g.zone==2.f?.49f:1.f);
    float loft=.26f*relief+.084f*fly;
    float steer=.44f*gather+.27f*broad.w;
    float3 deflect=(steer*tangent+loft*n)*strength;
    dir=normalize(dir+.46f*deflect);
    bend+=.58f*deflect;
    l*=1.f+strength*(.27f*relief+.07f*fly);
    float3 curl=(.024f-.008f*guard)*float3(sin(f.phase+5.2f/3.f),2.f*sin(f.phase+10.4f/3.f),3.f*sin(f.phase+5.2f));
    // Material space follows the original triangle, including in motion.
    // Use two anisotropic fields, one spanning a lock and one for wisps.
    // Give long guard hairs a lower turn amplitude than the down.
    float ruff=smoothstep(2.25f,5.3f,rest.z)*(1.f-smoothstep(8.7f,10.4f,rest.y));
    float3 locks=rest*float3(1.48f,.83f,1.34f);
    float3 wisps=float3(rest.z+.24f*rest.x,rest.x-.28f*rest.y,rest.y+.12f*rest.z)
                 *float3(5.93f,5.83f,3.15f);
    float envelope=smoothstep(.04f,.37f,l)*mix(1.f,.48f,guard);
    envelope*=(fine?.65f:1.f)*mix(1.f,.12f,foot);
    envelope*=1.f-cheek*(1.f-smoothstep(1.01f,1.76f,orbit));
    envelope*=1.f-smoothstep(7.74f,8.97f,rest.z)*(1.f-smoothstep(1.f,1.86f,abs(rest.x)));
    // Preserve the cropped outline at both ear tips and the highest
    // tail plume. A continuous taper avoids seams between guide zones.
    envelope*=1.f-smoothstep(11.13f,12.1f,rest.y);
    float4 profile=fleece_profile(locks,wisps,.47f+.08f*cheek,
                         envelope*float3(.52f+.082f*ruff,.71f+.11f*ruff,.345f),2653u);
    float turn=profile.z;
    float3 transverse=tangent-dir*dot(dir,tangent);
    dir=normalize(dir*cos(turn)+transverse*sin(turn));
    bend+=.19f*turn*tangent;
    // Cover the moving junction at the nape with overlapping shafts.
    // Vary the lengths in locks, taper before the clipped crown and lips.
    float nape=smoothstep(1.55f,4.35f,rest.z)*(1.f-smoothstep(6.52f,7.55f,rest.z))
              *smoothstep(5.35f,7.23f,rest.y)*(1.f-smoothstep(10.25f,11.16f,rest.y));
    float mane=(g.zone==1.f?nape:0.f);
    l*=1.f+mane*(.35f+.19f*flock.x+.15f*relief);
    dir=normalize(dir+float3(0,-.28f*mane,-.11f*mane));
    float originalLength=l;
    l*=profile.x;
    // Filtered effective acceleration at each end. Both palettes
    // include the yaw of the control frame. Their vectors were already
    // returned to posed object space, in units at 50 units per metre.
    uint a=2u*f.a,bx=2u*f.b,cx=2u*f.c;
    float3 r0=float3(lag[a])*f.x+float3(lag[bx])*f.y+float3(lag[cx])*z;
    float3 r1=float3(tipLag[a])*f.x+float3(tipLag[bx])*f.y+float3(tipLag[cx])*z;
    float3 d0=(float3(lag[a+1])*f.x+float3(lag[bx+1])*f.y+float3(lag[cx+1])*z-r0)*l;
    float3 d1=(float3(tipLag[a+1])*f.x+float3(tipLag[bx+1])*f.y+float3(tipLag[cx+1])*z-r1)*l;
    float wet=coatWet(p,n,v);
    float lengthFactor=smoothstep(.105f,.87f,l);
    float3 wind=rotateY(float3(v.weather.x,0,v.weather.z),-v.motion.y)/42.f;
    float exposure=.24f+.76f*smoothstep(-.50f,.65f,-dot(wind,n));
    float3 air=wind-dir*dot(wind,dir);
    // The groomed direction already includes the static set of the
    // undercoat. Only unsupported weight remains on the exposed arc.
    float exposed=(g.zone==1.f?smoothstep(.19f,.49f,l):0.f);
    float yieldFactor=mix(1.f,4.55f,exposed);
    float3 pressure=air*(length(air)*exposure*435.f/yieldFactor/(1.f+.55f*wet));
    float3 weight=float3(0,-490.5f/yieldFactor,0);
    // Displacements of a base-driven spring multiplied by omega^2
    // approximate the opposing acceleration, with damping and phase lag.
    float fastW=6.3f*6.2831853f,slowW=3.25f*6.2831853f;
    float3 quick=r0*(fastW*fastW),slow=r1*(slowW*slowW);
    float3 tipQ=quick+d0*(fastW*fastW),tipS=slow+d1*(slowW*slowW);
    float response=saturate(.14f+.52f*lengthFactor+.15f*guard+.085f*clump+.21f*wet);
    // A stiffer core supports longer guard hairs. Never scale the arc
    // by the imposed force. Wet bundles gain mass along the shaft.
    float mass=(1.f+.63f*wet)*(.90f+.23f*guard+.09f*flock.x);
    float rigidity=(34.f+64.f*l*l*l)*(1.f+.26f*guard+.16f*clump)/yieldFactor;
    float3 fastBase=weight+pressure+quick, fastEnd=weight+pressure+tipQ;
    float3 baseLoad=weight+pressure+mix(quick,slow,response);
    float3 endLoad=weight+pressure+mix(tipQ,tipS,response);
    // The clipped ear pile follows the cartilage more closely.
    float clipped=g.zone==5.f?1.f:smoothstep(10.85f,11.93f,rest.y);
    bend-=mix(.10f+.18f*lengthFactor,.12f+.19f*lengthFactor,clipped)*wet*n;
    float step=l/3.f;
    float width=(fine?.0038:.0066)*mix(1.,.69,foot)*(.86+.16*f.len)*min(1.0,originalLength*10.0);
    width*=profile.y;
    float3 nn=normalize(n*.92+tangent*.38f*turn+dir*.13+tangent*flock.x*.37
                        -tangent*strength*(.44f*gather+.06f*small.w));
    if(f.phase>=6.2831855f)width*=.60f;
    // Match the fine orbital nap at its transition to the main coat.
    float periocular=orbitalNap(rest);
    width*=mix(1.,.42+.17*guard,periocular);
    // Only the short lower coat enters the compliant support region.
    float radius=foot*width,band=.18f*foot;
    float3 a0=dir+bend/3.f+tangent*curl.x;
    float3 a1=dir+bend+tangent*(curl.y-curl.x);
    float3 a2=dir+(5.f/3.f)*bend+tangent*(curl.z-curl.y);
    float3 da=drape_slope(normalize(a0),fastBase,fastEnd,l,mass,rigidity,1.f/6.f);
    float3 db=drape_slope(normalize(a1),baseLoad,endLoad,l,mass,rigidity,.5f);
    float3 dc=drape_slope(normalize(a2),baseLoad,endLoad,l,mass,rigidity,5.f/6.f);
    // Neighbouring fibres share transverse load as they compact. Use
    // the fast mode alone near the root, then a shared tip compliance.
    float lift=exposed*(4.8f+3.9f*mane)*(1.f+.7f*wet);
    float crowd=exposed*1.35f;
    da=canopy_slope(da,da,n,crowd,lift);
    db=canopy_slope(db,dc,n,crowd,lift);
    dc=canopy_slope(dc,dc,n,crowd,lift);
    if(clipped>0.f){
        float3 fastLag=r0-n*dot(r0,n),slowLag=r1-n*dot(r1,n);
        float compliance=(.048f+.81f*lengthFactor)*(.96f+.09f*guard+.084f*clump);
        float drag=saturate(.065f+.61f*lengthFactor+.29f*guard+.045f*clump);
        fastLag*=compliance*rsqrt(.066f+dot(fastLag,fastLag));
        slowLag*=compliance*rsqrt(.143f+dot(slowLag,slowLag));
        float3 load=air*(length(air)*exposure*.65f/(1.f+.55f*wet));
        load.y-=wet*(.54f+.36f*lengthFactor);
        slowLag*=1.f+.54f*wet*lengthFactor;
        load*=compliance;
        drag=mix(drag,1.f,.49f*wet);
        da=mix(da,.27f*fastLag+.26f*load,clipped);
        fastLag=mix(fastLag,slowLag,.34f*wet);
        db=mix(db,.99f*mix(fastLag,slowLag,.46f*drag)+.88f*load,clipped);
        dc=mix(dc,1.78f*mix(fastLag,slowLag,drag)+1.37f*load,clipped);
    }
    float3 aDir=fiberLink(a0,da,n,step,p.y,radius,band);
    // Follow the local surface through compression on the shoulder.
    // Root positions and the length of each link stay fixed.
    float collar=(g.zone==1.f ? smoothstep(.2f,2.15f,rest.z)*(1.f-smoothstep(6.87f,7.72f,rest.z))
               *smoothstep(4.9f,6.23f,rest.y)*(1.f-smoothstep(10.1f,11.08f,rest.y))
               *smoothstep(1.5f,2.72f,abs(rest.x)) : 0.f);
    float3 support=n;
    if(collar>0.f){
        float3 plane=cross(float3(mesh[f.b].p)-float3(mesh[f.a].p),float3(mesh[f.c].p)-float3(mesh[f.a].p));
        if(dot(plane,plane)>1.e-12f){
            plane=normalize(plane)*(dot(n,plane)<0.f?-1.f:1.f);
            support=normalize(n+.81f*plane);
            float rise=(.64f+.072f*flock.x)*(1.f-.29f*wet);
            aDir=normalize(mix(aDir,canopy_contact(aDir,support,rise),collar));
        }
    }
    float3 bDir=fiberLink(a1,db,n,step,p.y+step*aDir.y,radius,band);
    if(collar>0.f)bDir=normalize(mix(bDir,canopy_contact(bDir,support,.25f-.13f*wet),collar));
    float3 cDir=fiberLink(a2,dc,n,step,p.y+step*(aDir.y+bDir.y),radius,band);
    if(collar>0.f)cDir=normalize(mix(cDir,canopy_contact(cDir,support,.05f-.12f*wet),collar));
    return Fiber{p,aDir,bDir,cDir,nn,rest,float2(guard,clump),step,width,f.tone*flock.w*profile.w,wet};
}

float3 fiberKnot(Fiber f,uint index){
    float3 offset=index==0u ? float3(0) : (index==1u ? f.a : (index==2u ? f.a+f.b : f.a+f.b+f.c));
    return f.root+offset*f.step;
}
float3 fiberAxis(Fiber f,uint index){
    if(index==0u) return f.a;
    if(index==3u) return f.c;
    float3 chord=f.b+(index==1u ? f.a : f.c);
    return dot(chord,chord)>1.e-8f ? normalize(chord) : f.b;
}
float3 fiberEdge(float3 p,float3 tangent,float3 eye,float radius,uint ix){
    float3 crossDir=cross(eye,tangent);
    // A nearly end-on link has vanishing projected area. Fade across
    // singularities and stop both ribbon edges at the contact plane.
    float3 across=crossDir*rsqrt(dot(crossDir,crossDir)+1.e-6f);
    p+=((ix&1u) ? radius : -radius)*across;
    p.y=max(0.f,p.y);
    return p;
}

// Geometry is predicted once for the full coat even when a lower cost
// rendering level displays fewer ribbons. The second pass gathers from a
// read-only array, so thread scheduling cannot affect pair corrections.
struct FreeFiber { float4 root,a,b,c,normal,rest; };
struct SolvedFiber { float4 b,c; };
kernel void tuftPredict(uint k [[thread_position_in_grid]],
                     device const Skin* mesh [[buffer(0)]],constant View& v [[buffer(1)]],
                     device const Guide* coat [[buffer(2)]],device const Seed* seeds [[buffer(3)]],
                     device const float* bind [[buffer(4)]],device const float4* pattern [[buffer(6)]],
                     device const packed_float3* lag [[buffer(7)]],device const packed_float3* tipLag [[buffer(8)]],
                     device FreeFiber* predicted [[buffer(10)]]){
    Fiber f=growFiber(k,mesh,coat,seeds,bind,pattern,lag,tipLag,v);
    predicted[k]=FreeFiber{float4(f.root,f.step),float4(f.a,f.radius),float4(f.b,f.tint),
                           float4(f.c,f.wet),float4(f.normal,f.shade.x),float4(f.rest,f.shade.y)};
}
Fiber tuftResult(FreeFiber f,SolvedFiber done){
    return Fiber{f.root.xyz,f.a.xyz,done.b.xyz,done.c.xyz,f.normal.xyz,f.rest.xyz,
                 float2(f.normal.w,f.rest.w),f.root.w,f.a.w,f.b.w,f.c.w};
}
// Same pair correction as Blood tuft_contact. Inputs are relative vectors
// in object space. A bridge vanishes smoothly at the capture distance.
float3 tuftContact(float3 delta,float3 fallback,float gap,float reach,float wet){
    float d=length(delta);
    if(d>=reach)return float3(0.f);
    float3 axis=d>0.f ? delta/d : fallback/max(length(fallback),1.e-10f);
    float pressure=.5f*(gap-d);
    if(d<=gap)return pressure*axis;
    float u=(reach-d)/(reach-gap);
    return pressure*wet*u*u*(3.f-2.f*u)*axis;
}
float3 tuftAt(FreeFiber f,float span){
    // Position relative to the skin over an equal arc of both hairs.
    float s=clamp(span/f.root.w,0.f,3.f);
    return (f.a.xyz*min(1.f,s)+f.b.xyz*saturate(s-1.f)+f.c.xyz*saturate(s-2.f))*f.root.w;
}
SolvedFiber tuftCorrect(uint k,FreeFiber f,device const FreeFiber* predicted,uint4 near,float enabled){
    float3 shift=float3(0.f);
    float links=0.f;
    if(enabled>0.f && f.root.w>1.e-6f){
        for(uint t=0;t<4;t++){
            uint j=near[t];
            if(j==k)continue;
            FreeFiber peer=predicted[j];
            float step=min(f.root.w,peer.root.w);
            float3 base=f.root.xyz-peer.root.xyz;
            if(step<=1.e-6f || dot(base,base)<1.e-16f)continue;
            float wet=min(f.c.w,peer.c.w);
            // A sample represents a bundle, with a dry air gap between
            // its visible ribbons. Compression drains that extra space.
            float gap=min(.45f*step,(f.a.w+peer.a.w)*(3.1f-1.95f*wet));
            float reach=gap+1.9f*step;
            float3 middle=base+(tuftAt(f,1.57f*step)-tuftAt(peer,1.57f*step));
            float3 tip=base+(tuftAt(f,2.68f*step)-tuftAt(peer,2.68f*step));
            // The entire middle-to-tip interval is tested as a chord;
            // interpolation finds its closest approach at equal arc length.
            float3 line=tip-middle;
            float s=saturate(-dot(middle,line)/max(dot(line,line),1.e-14f));
            float3 close=middle+s*line;
            float3 repel=tuftContact(close,base,gap,gap,0.f);
            float3 bridge=tuftContact(tip,base,gap,reach,wet);
            // A shorter lever at the middle requires a larger rotation.
            // The first link and its attachment remain fixed.
            float arm=.57f+s*1.11f;
            shift+=repel/arm+(dot(tip,tip)>gap*gap ? bridge : float3(0.f));
            links+=1.f;
        }
    }
    // Paired opposite corrections are relaxed as one Jacobi step. Tilt
    // only the unsupported links, preserving root orientation and length.
    float3 b=f.b.xyz,c=f.c.xyz;
    if(dot(shift,shift)>0.f){
        float3 tilt=shift*(2.f/((links+1.f)*f.root.w));
        // Later constraint passes enforce clearance without adding
        // another soft contact displacement to the predictor.
        float radius=f.a.w*(1.f-smoothstep(.88f,2.12f,f.rest.y));
        b=fiberLink(b,.83f*tilt,f.normal.xyz,f.root.w,f.root.y+f.a.y*f.root.w,radius,0.f);
        c=fiberLink(c,1.24f*tilt,f.normal.xyz,f.root.w,f.root.y+(f.a.y+b.y)*f.root.w,radius,0.f);
    }
    return SolvedFiber{float4(b,0.f),float4(c,0.f)};
}
// Equilibrium of two competing quadratic penalties, bridge extension
// versus shaft bending. Mirrors the portable Blood wick_pull function.
// The actual guide is an independently integrated, longer hair.
float wickPull(float d,float gap,float reach,float wet,float compliance){
    float u=saturate((reach-d)/(reach-gap));
    float k=wet*compliance*u*u*(3.f-2.f*u);
    return max(d-gap,0.f)*(k/(1.f+k));
}
SolvedFiber wetLock(FreeFiber f,FreeFiber guide,SolvedFiber pair){
    float wet=min(f.c.w,guide.c.w);
    float step=f.root.w;
    if(wet<=0.f || min(step,guide.root.w)<=1.e-6f)return pair;
    // Slide the contact along the moving guide instead of pulling every
    // tip to one point. Use the local chord to estimate axial slip.
    float span=2.87f*step;
    float3 tip=f.root.xyz+(f.a.xyz+pair.b.xyz+.87f*pair.c.xyz)*step;
    float3 at=guide.root.xyz+tuftAt(guide,span);
    float3 tangent=tuftAt(guide,span+.36f*step)-tuftAt(guide,span-.36f*step);
    tangent*=rsqrt(max(dot(tangent,tangent),1.e-12f));
    float slide=dot(tip-at,tangent);
    float3 delta=guide.root.xyz+tuftAt(guide,span+slide)-tip;
    float d=length(delta);
    float gap=1.27f*(f.a.w+guide.a.w);
    float reach=gap+min(1.55f,4.55f*step);
    if(d<=gap || d>=reach)return pair;
    // Deflection of a slender circular cantilever scales as L^3/R^4.
    // Width is a rendering proxy for a shaft, so use relative values.
    float lengthRatio=step/.18f;
    float thickness=.0066f/max(.0038f,f.a.w);
    float t2=thickness*thickness;
    float compliance=11.f*lengthRatio*lengthRatio*lengthRatio*t2*t2;
    float pull=wickPull(d,gap,reach,wet,compliance);
    float3 tilt=delta*(pull/(d*step));
    // Preserve the anchored first segment. Distribute the transverse
    // impulse over the two mobile links, respecting the tangent floor.
    float y=f.root.y+step*f.a.y;
    float radius=f.a.w*(1.f-smoothstep(.88f,2.12f,f.rest.y));
    float3 b=fiberLink(pair.b.xyz,.45f*tilt,f.normal.xyz,step,y,radius,0.f);
    float3 c=fiberLink(pair.c.xyz,.71f*tilt,f.normal.xyz,step,y+step*b.y,radius,0.f);
    // Fade the shading contribution at the excluded radius too. The
    // relative contraction alone can be large even at vanishing force.
    float packed=smoothstep(0.f,max(gap,.03f*step),d-gap)*saturate(pull/(d-gap));
    return SolvedFiber{float4(b,pull),float4(c,packed)};
}
kernel void tuftSolve(uint rank [[thread_position_in_grid]],constant View& v [[buffer(1)]],
                      device const uint4* graph [[buffer(9)]],device const FreeFiber* predicted [[buffer(10)]],
                      device SolvedFiber* solved [[buffer(11)]],constant uint2& indices [[buffer(12)]],
                      device const uint* guides [[buffer(13)]]){
    uint k=rank*indices.y;
    if(rank>=indices.x){
        k=(rank-indices.x)*19u;
        if(k%indices.y==0u)return;
    }
    FreeFiber f=predicted[k];
    SolvedFiber pair=tuftCorrect(k,f,predicted,graph[k],v.climate.y);
    if(f.c.w>0.f && v.climate.y>0.f && guides[k]!=k)
        pair=wetLock(f,predicted[guides[k]],pair);
    solved[k]=pair;
}
// Keep a cylindrical core over the first links before tapering the
// distal shaft. Camera and shadow passes use exactly the same profile.
float fibreRadius(float t,float guard){
    return mix(1.f,.045f,smoothstep(-.12f+.17f*guard,1.04f,t));
}
// The fine underfur hides the base of the shaft.
float napRadius(Fiber f,float t){
    return fibreRadius(t,f.shade.x)*vellus_emergence(t/.39,orbitalNap(f.rest)*(.78-.20*f.shade.x));
}
vertex TuftVertex hair(uint ix [[vertex_id]],uint k [[instance_id]],constant View& v [[buffer(1)]],
                   constant uint& spacing [[buffer(9)]],device const FreeFiber* predicted [[buffer(10)]],
                   device const SolvedFiber* solved [[buffer(11)]]){
    FreeFiber source=predicted[k*spacing];
    SolvedFiber bound=solved[k*spacing];
    Fiber f=tuftResult(source,bound);
    f.radius*=sqrt(float(spacing));
    uint i=ix>>1u;
    float t=float(i)/3.f;
    float3 p=globalPoint(fiberKnot(f,i),v);
    float3 axis=rotateY(fiberAxis(f,i),v.motion.y);
    p=fiberEdge(p,axis,viewDir(p,v),f.radius*napRadius(f,t),ix);
    // The force toward the center of each wet lock defines its transverse
    // cross-section. Tilt the shading normal towards its outer rim. A packed
    // shaft receives less diffuse fill near the tip than an isolated one.
    float3 curved=f.normal;
    if(bound.c.w>0.f){
        float3 away=source.b.xyz+source.c.xyz-f.b-f.c;
        float3 along=fiberAxis(f,i);
        away-=along*dot(away,along);
        float packed=bound.c.w*t*sqrt(f.wet);
        curved=normalize(curved+away*(packed*.72f*rsqrt(.020f+dot(away,away))));
        f.tint*=1.f-.49f*packed;
    }
    return TuftVertex{project(p,v),p,rotateY(curved,v.motion.y),f.shade,.035+.965*t,f.tint,f.rest,axis,f.wet};
}
vertex float4 hairShadow(uint ix [[vertex_id]],uint k [[instance_id]],constant View& v [[buffer(1)]],
                   device const FreeFiber* predicted [[buffer(10)]],device const SolvedFiber* solved [[buffer(11)]]){
    Fiber f=tuftResult(predicted[k*6u],solved[k*6u]);
    uint i=ix>>1u;
    float3 p=globalPoint(fiberKnot(f,i),v);
    float3 axis=rotateY(fiberAxis(f,i),v.motion.y);
    p=fiberEdge(p,axis,v.key.xyz,2.35f*f.radius*napRadius(f,float(i)/3.f),ix);
    return shadowClip(p,v);
}
