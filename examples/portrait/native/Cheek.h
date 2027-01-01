// Inside Renderer. Use the original surface for root selection even when
// shutter samples, frame order, and the visible fur density change.
struct Follicle {uint a,b,c; F3 weights;};
Follicle whiskerBind[24]={};
id<MTLBuffer> whiskerRoots;
vector<uint> cheekVertices;
vector<float> cheekModes;
static F3 whiskerTarget(int k){
    int row=k/8,col=(k/2)%4;
    float side=k%2?1.f:-1.f;
    return {side*(.348f+.173f*col+.046f*(row%2))+.018f*sinf(7.f*k),
            -.862f-.165f*row+.030f*cosf(1.87f*k)-.018f*col,0.f};
}
void bindCheeks(){
    vector<float> restPoints;
    auto snout=[&](uint i){
        return i<solidCount && uv[2*i]>.375f && uv[2*i]<.5f && uv[2*i+1]<.125f;
    };
    for(uint i=0;i<solidCount;i++)if(snout(i)){
        check(raw[14*i+6]==1.f && raw[14*i+10]==5.f,@"Non-rigid muzzle attachment");
        cheekVertices.push_back(i);
        restPoints.insert(restPoints.end(),raw.data()+14*i,raw.data()+14*i+3);
    }
    cheekModes.resize(24*cheekVertices.size());
    bloodOK(portrait_cheek_modes(restPoints.data(),restPoints.size(),cheekModes.data(),cheekModes.size()));
    // Cast along the bridge for three staggered rows on each side. Save
    // barycentrics on the frontmost triangle, never a distance to the skin.
    auto local=[&](uint i){
        F3 q=point(i)-F3{0.f,9.9f,5.335f};
        return F3{q.x,.9781476f*q.y-.2079117f*q.z,.2079117f*q.y+.9781476f*q.z};
    };
    for(int k=0;k<24;k++){
        F3 target=whiskerTarget(k);
        float best=0;
        for(int i=0;i<3*solidFaces;i+=3){
            auto a=idx[i],b=idx[i+1],c=idx[i+2];
            if(!snout(a) || !snout(b) || !snout(c))continue;
            F3 p=local(a), u=local(b)-p, v=local(c)-p, t=target-p;
            float det=u.x*v.y-u.y*v.x;
            if(fabsf(det)<1e-7f)continue;
            float s=(t.x*v.y-t.y*v.x)/det, r=(u.x*t.y-u.y*t.x)/det;
            if(s<0 || r<0 || s+r>1.f)continue;
            float depth=p.z+s*u.z+r*v.z;
            if(depth>best){best=depth;whiskerBind[k]={a,b,c,{1.f-s-r,s,r}};}
        }
        check(best>3.f,@"Unbound whisker");
    }
    whiskerPaths=[gpu newBufferWithLength:24*(whiskerSteps+1)*sizeof(F4) options:MTLResourceStorageModeShared];
    whiskerRoots=[gpu newBufferWithLength:48*sizeof(F4) options:MTLResourceStorageModeShared];
}
void poseCheeks(bool fur){
    float f=0;
    auto joint=palette.data()+5*12;
    bloodOK(rig_flex(joint,24,2,.02f,.66f,&f,1));
    auto posed=(float*)mesh.contents;
    auto hair=(float*)guide.contents;
    simd_float3x3 head;
    for(int i=0;i<3;i++)head.columns[i]={joint[i],joint[4+i],joint[8+i]};
    auto inv=simd_transpose(head);
    for(size_t j=0;j<cheekVertices.size();j++){
        auto r=cheekModes.data()+j*24;
        auto mode=[&](int k){return (1.f-f)*fromBuffer(r+k)+f*fromBuffer(r+k+12);};
        auto i=cheekVertices[j];
        auto p=posed+6*i;
        toBuffer(p,fromBuffer(p)+simd_mul(head,mode(0)));
        F3 a=mode(3)+F3{1.f,0,0}, b=mode(6)+F3{0,1.f,0}, c=mode(9)+F3{0,0,1.f};
        F3 n=simd_mul(inv,fromBuffer(p+3));
        F3 dst=n.x*simd_cross(b,c)+n.y*simd_cross(c,a)+n.z*simd_cross(a,b);
        toBuffer(p+3,simd_normalize(simd_mul(head,dst)));
        if(fur){
            F3 d=simd_mul(inv,fromBuffer(hair+6*i));
            F3 q=simd_mul(head,d.x*a+d.y*b+d.z*c);
            if(simd_length_squared(q)>1.e-12f)toBuffer(hair+6*i,simd_normalize(q)*simd_length(d));
        }
    }
    if(!fur)return;
    auto roots=(F4*)whiskerRoots.contents;
    for(int k=0;k<24;k++){
        auto &f=whiskerBind[k];
        auto at=[&](int h){return f.weights.x*fromBuffer(posed+f.a*6+h)
                                  +f.weights.y*fromBuffer(posed+f.b*6+h)
                                  +f.weights.z*fromBuffer(posed+f.c*6+h);};
        roots[2*k]=simd_make_float4(at(0),1.f);
        roots[2*k+1]=simd_make_float4(simd_normalize(at(3)),0.f);
    }
}

// One centerline per follicle. All render samples use this same physical
// path. The view vector is needed only to expand the projected ribbon.
static constexpr unsigned whiskerSteps=12;
id<MTLBuffer> whiskerPaths;
static float follicleNoise(unsigned x){
    x^=x>>16;x*=0x7feb352du;x^=x>>15;x*=0x846ca68bu;x^=x>>16;
    return float(x>>8)*5.96046448e-8f;
}
static float whiskerSpan(int k){
    return .57f+.178f*((k/2)%4)+.30f*follicleNoise(k+87);
}
// The same skin-space catchment weights used by coatWet() in Scene.metal.
static float padWater(F3 p,F3 n,const View& v){
    if(v.climate.x<=0)return 0;
    F4 a=simd_max(F4{n.y,n.x,-n.x,-n.y},F4{});
    a+=F4{.12f,.07f,.07f,.025f}+n.z*n.z*F4{.14f,.32f,.32f,.04f};
    F4 sum={};float den=0;
    for(int i=0;i<15;i++){
        F3 d=p-v.catchment[i].xyz;
        float r=v.catchment[i].w;
        float w=r/(simd_dot(d,d)+.62f*r);
        w*=w;w*=w;sum+=w*v.water[i];den+=w;
    }
    return clamp(simd_dot(sum,a)/(simd_reduce_add(a)*max(1.e-6f,den)),0.f,1.f);
}
void bendWhiskers(const View& v){
    auto roots=(const F4*)whiskerRoots.contents;
    auto out=(F4*)whiskerPaths.contents;
    auto orient=[&](F3 a){return F3{simd_dot(v.face[0].xyz,a),simd_dot(v.face[1].xyz,a),simd_dot(v.face[2].xyz,a)};};
    F3 up=orient(F3{0,.9781476f,-.2079117f}), fw=orient(F3{0,.2079117f,.9781476f});
    F3 wind=wetRotate(F3{v.weather.x,0,v.weather.z}/42.f,-v.motion.y);
    for(int k=0;k<24;k++){
        F3 root=roots[2*k].xyz, normal=roots[2*k+1].xyz;
        const Follicle& f=whiskerBind[k];
        auto inertia=[&](id<MTLBuffer> buffer){
            auto m=(const float*)buffer.contents;
            return f.weights.x*fromBuffer(m+6*f.a)+f.weights.y*fromBuffer(m+6*f.b)+f.weights.z*fromBuffer(m+6*f.c);
        };
        float wet=padWater(root,normal,v), span=whiskerSpan(k);
        F3 side=orient(F3{k%2?1.f:-1.f,0,0});
        float splay=.155f*(1-k/8)+.33f*(follicleNoise(k+77)-.53f);
        F3 axis=simd_normalize(.56f*normal+side*.76f+up*splay+fw*(.43f-.20f*follicleNoise(k+981)));
        F3 U=simd_normalize(simd_cross(up,axis)), V=simd_cross(axis,U);
        F3 natural=-fw*(.49f+.33f*follicleNoise(k+34))+side*.17f-up*(.021f+.13f*follicleNoise(k+83));
        // qL^3 / (6EI). Gravity is in world up, air pressure acts across
        // the shaft and head acceleration is sampled from the two springs.
        F3 air=wind-axis*simd_dot(wind,axis);
        F3 load={0,-.084f-.121f*wet,0};
        if(physics){
            F3 lagged=.64f*inertia(lag)+.36f*inertia(tipLag);
            load+=.068f*air*simd_length(air)+.118f*lagged/sqrtf(.17f+simd_length_squared(lagged));
        }
        load*=span*span*span;
        float angles[]={simd_dot(natural,U),simd_dot(natural,V),simd_dot(load,U),simd_dot(load,V)};
        float tangents[3*whiskerSteps],links[4*whiskerSteps],knots[3*(whiskerSteps+1)];
        bloodOK(reed_tangents(angles,4,tangents,3*whiskerSteps));
        for(int i=0;i<whiskerSteps;i++){
            F3 d=fromBuffer(tangents+3*i);
            toBuffer(links+4*i,axis*d.x+U*d.y+V*d.z);
            links[4*i+3]=span/whiskerSteps;
        }
        bloodOK(groom_strand(max(0.f,root.y-.005f),links,4*whiskerSteps,knots,3*(whiskerSteps+1)));
        for(int i=0;i<=whiskerSteps;i++)
            *out++=simd_make_float4(root+fromBuffer(knots+3*i),wet);
    }
}
