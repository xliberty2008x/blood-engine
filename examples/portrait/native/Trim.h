// Inside Renderer. Work on the rest surface once. The fitted hull, wisps,
// follicles and shadow caster then share the fitted hip and thigh weights.
vector<unsigned> locks;
vector<float> lockSkin,lockRoots,softness,lockLag,lockPoints;
void trim(){
    check([doc[@"joints"][23] isEqual:@"tail1"] && [doc[@"joints"][26] isEqual:@"tail4"],@"Tail binding changed");
    // Author-specific sculpt brushes belong to the input, not the renderer.
    auto brushes=[&](NSString *key){
        vector<float> values;
        for(NSNumber *v in doc[@"trim"][key])values.push_back(v.floatValue);
        check(values.size()%9==0,@"Invalid sculpt brush width");
        return values;
    };
    auto cut=brushes(@"mantle"),hock=brushes(@"hock");
    vector<float> cuffs;vector<uint> shins;
    vector<float> sample;vector<uint> selection;
    for(int i=0;i<count;i++){
        float *p=raw.data()+14*i;
        float tail=0;
        for(int j=0;j<4;j++)if(p[10+j]>=23)tail+=p[6+j];
        if(tail>.1f){
            if(i>=solidCount){
                // Tighten the disconnected ends of the outer veil against the
                // denser core. Do this before sampling the response palettes.
                float t=clamp((p[1]-9.14f)/4.75f,0.f,1.f);
                float u=t*t*(3-2*t);
                p[1]-=u*(.17f+.39f*max(0.f,p[1]-13.14f));
                p[0]*=1.f-.116f*u;
                p[2]+=(p[2]+3.63f)*(-.114f*u);
            }
            locks.push_back(i);
            lockSkin.insert(lockSkin.end(),p+6,p+14);
            lockRoots.insert(lockRoots.end(),p,p+3);
            float free=clamp((p[1]-9.15f)/4.54f+(p[2]+5.5f)*.061f,0.f,1.f);
            float u=free*free*(3-2*free);
            softness.push_back(tail*u*(i>=solidCount?.90f:.58f));
            lockRoots.push_back(.36f+.60f*u);
        }else if(p[2]<4.15f && p[1]<10.6f){
            bool leg=false;
            for(int j=0;j<4;j++)if(p[6+j]>0 && p[10+j]>=11 && p[10+j]<23)leg=true;
            if(leg){
                // The independent leg ribbons already reach the heel. Pulling
                // them back with the shin would drag their tips through the
                // floor when the hip flexes in a seated pose.
                if(i<solidCount && p[2]<-1){
                    shins.push_back(i);
                    cuffs.insert(cuffs.end(),p,p+6);
                }
                continue;
            }
            selection.push_back(i); sample.insert(sample.end(),p,p+6);
        }
    }
    if(!cut.empty())bloodOK(sculpt_apply(cut.data(),cut.size(),6,sample.data(),sample.size()));
    for(size_t j=0;j<selection.size();j++)copy_n(sample.data()+6*j,6,raw.data()+14*selection[j]);
    if(!hock.empty())bloodOK(sculpt_apply(hock.data(),hock.size(),6,cuffs.data(),cuffs.size()));
    for(size_t j=0;j<shins.size();j++)copy_n(cuffs.data()+6*j,6,raw.data()+14*shins[j]);
    // Carry the base of the trim with the corresponding upper leg.
    // The fixed centre and upper coat keep the pelvis and tail silhouette.
    check([doc[@"joints"][17] isEqual:@"Hind.R"] && [doc[@"joints"][20] isEqual:@"Hind.L"],@"Hind joint order changed");
    auto ease=[](float a,float b,float v){float u=clamp((v-a)/(b-a),0.f,1.f);return u*u*(3.f-2.f*u);};
    for(uint i:selection){
        float *p=raw.data()+14*i;
        // A few longer mantle tips overlap the leg. Comb the overhang
        // inward before binding the lower edge to the moving thigh.
        if(i>=solidCount){
            float hem=ease(4.63f,3.26f,p[1])*ease(-4.0f,-6.06f,p[2]);
            p[1]+=.27f*hem;
            p[2]+=.20f*hem;
        }
        float w=.34f*ease(.22f,1.46f,fabsf(p[0]))*ease(6.6f,3.42f,p[1])
                   *ease(-1.94f,-4.1f,p[2])*ease(-8.f,-5.7f,p[2]);
        if(w<=0)continue;
        int slot=0;
        while(slot<4 && p[6+slot]>0)slot++;
        check(slot<4,@"Unexpected full hind weights");
        for(int j=0;j<4;j++)p[j+6]*=1.f-w;
        p[slot+6]=w;
        p[slot+10]=p[0]<0?17:20;
    }
    lockLag.resize(locks.size()*3);lockPoints.resize(lockLag.size());
}
void loft(){
    // Secondary motion of the large locks, evaluated on the same clock as
    // the tip bends. Starts from the fresh skin result, including after seek.
    bloodOK(groom_offsets(lockSkin.data(),lockSkin.size(),lockRoots.data(),lockRoots.size(),
                          fast.data(),fast.size(),slow.data(),slow.size(),lockLag.data(),lockLag.size()));
    auto pos=(float*)mesh.contents;
    for(size_t i=0;i<locks.size();i++)copy_n(pos+6*locks[i],3,lockPoints.data()+3*i);
    bloodOK(groom_follow(lockLag.data(),lockLag.size(),softness.data(),softness.size(),.94f,
                         3,lockPoints.data(),lockPoints.size()));
    for(size_t i=0;i<locks.size();i++)copy_n(lockPoints.data()+3*i,3,pos+6*locks[i]);
}

// The outer guard coat sits above the body in the imported mesh. Keep
// the skeletal surface and short facial patches out of this softer layer.
struct MantleSample {uint index;F3 tuck;float free,spread,shear;size_t patch;};
vector<float> twistXY,twistDelta;
vector<MantleSample> mantle;
vector<float> mantleWeights,mantleBases,mantleOffsets,mantleRows,mantleShift,mantleDrag;
void bindMantle(){
    auto fade=[](float a,float b,float x){float q=clamp((x-a)/(b-a),0.f,1.f);return q*q*(3-2*q);};
    for(int i=0;i<[doc[@"vertices"] intValue];i++){
        const bool card=i>=solidCount;
        if(!card && field[6*i+5]!=1.f)continue;
        const float* b=raw.data()+14*i;
        float tail=0.f;
        for(int j=0;j<4;j++)if(b[10+j]>=23.f)tail+=b[6+j];
        if(tail>.1f)continue;
        float x=b[0],y=b[1],z=b[2];
        float rim=fade(3.1f,4.9f,y)*(1.f-fade(10.25f,11.45f,y))
                  *fade(-5.4f,-2.1f,z)*(1.f-fade(6.9f,8.03f,z));
        // Leave the socket, fringe of each ear and lip margin fixed.
        // A short compliance gradient transfers shear into the outer cheek.
        float shear=fade(1.36f,2.06f,fabsf(x))*fade(7.2f,9.64f,y)*(1.f-fade(11.0f,11.94f,y))
                    *fade(2.9f,5.45f,z)*(1.f-fade(7.76f,8.63f,z));
        if(rim<=0 && shear<=0)continue;
        float side=fade(.8f,3.21f,fabsf(x));
        float ruff=fade(1.55f,4.8f,z),front=fade(4.55f,7.22f,z);
        float bib=(1.f-side)*front*(1.f-fade(6.82f,8.55f,y));
        float weight=rim*(.17f+.83f*max(side,bib));
        float waist=1.f-fade(.52f,3.28f,abs(z+.38f));
        float relief=.91f+.09f*cosf(y*2.17f+z*.71f+x*.33f);
        F3 tuck=F3{-x*(.085f+.049f*waist+.032f*ruff)*side,-.036f*(y-6.4f)*waist,
                   -.31f*bib-.10f*side*front}*(rim*relief);
        float free=weight*(.36f+.54f*ruff);
        mantle.push_back({uint(i),tuck,free,card?1.16f:1.f,shear,twistXY.size()/3});
        if(shear>0.f)twistXY.insert(twistXY.end(),{x,y-10.32f,shear});
        mantleWeights.insert(mantleWeights.end(),b+6,b+14);
        mantleBases.insert(mantleBases.end(),{x,y,z,.28f+.51f*free});
    }
    twistDelta.resize(2*(twistXY.size()/3));
    mantleOffsets.resize(mantle.size()*3);
    mantleRows.resize(mantle.size()*18);
    mantleDrag.resize(mantle.size()*3);
    mantleShift.resize(mantle.size()*6);
}
void settleMantle(){
    if(physics)bloodOK(groom_offsets(mantleWeights.data(),mantleWeights.size(),
        mantleBases.data(),mantleBases.size(),fast.data(),fast.size(),slow.data(),slow.size(),
        mantleOffsets.data(),mantleOffsets.size()));
    float* pos=(float*)mesh.contents;
    if(physics)bloodOK(groom_offsets(mantleWeights.data(),mantleWeights.size(),
        mantleBases.data(),mantleBases.size(),drag.data(),drag.size(),drag.data(),drag.size(),
        mantleDrag.data(),mantleDrag.size()));
    // Reuse the first half of the output buffer until mantle_sample.
    if(physics)bloodOK(groom_offsets(mantleWeights.data(),mantleWeights.size(),
        mantleBases.data(),mantleBases.size(),fast.data(),fast.size(),fast.data(),fast.size(),
        mantleShift.data(),mantleDrag.size()));
    // The lag of the head's local up vector along world up estimates
    // loading of the ruff against the shoulder. Smoothly lose freedom
    // as it tilts down. No direction, clip index or time key is supplied.
    float separation=physics?drag[5*12+5]:0.f;
    float freedom=.5f-.5f*separation/sqrtf(.000025f+separation*separation);
    // The antisymmetric part of the chest-to-head rotation measures
    // torsion about the local longitudinal axis. Common rigid rotations
    // cancel. Reflecting the rig reverses the twist, not the response gain.
    auto column=[&](int joint,int axis){
        const float* m=palette.data()+12*joint+axis;
        return F3{m[0],m[4],m[8]};
    };
    constexpr int chest=3,head=5;
    const F3 up=column(head,1),across=column(head,0);
    const F3 cx=column(chest,0),cy=column(chest,1);
    // The lag matrix approximates a small change of orientation.
    // Its squared Frobenius norm is twice the squared angle to first
    // order. As the support slips, it transmits progressively less load.
    float angularLag2=0.f;
    if(physics)for(int i:{0,1,2,4,5,6,8,9,10})
        angularLag2+=drag[head*12+i]*drag[head*12+i];
    float coupling=1.f, recovery=0.f, inner=0.f, outer=0.f, transmission=1.f;
    if(physics){
        // Subtract the chest's axial lag from the head's. The difference
        // between viscous and elastic rotation measures how much shear
        // is still stored during recovery. Use the full local bases so
        // reflecting the rig also reflects this term.
        auto spin=[&](const vector<float>& channel){
            auto lag=[&](int joint,int axis){
                const float* v=channel.data()+12*joint+axis;
                return F3{v[0],v[4],v[8]};
            };
            return .5f*(simd_dot(lag(head,0),up)-simd_dot(lag(head,1),across)
                       -simd_dot(lag(chest,0),cy)+simd_dot(lag(chest,1),cx));
        };
        // All three signed lags are measured about the same local axis.
        // Recover the stored angle as motion dies away. The reference
        // norm includes both spring lags and the viscous lag, so
        // crossing zero in just one of them cannot trigger a snap.
        const float quick=spin(fast),stored=spin(slow),viscous=spin(drag);
        const float angularLag=sqrtf(.5f*angularLag2);
        constexpr float slipWidth=.075f, releaseWidth=.008f, limit=.021f;
        const float channels[]={
            1.f,0,0, angularLag,0,0, 0,1,0, 1.f/(slipWidth*slipWidth),0,
            stored,0,0, quick,stored,viscous, 0,1,0, 1.f/(releaseWidth*releaseWidth),0};
        float response[6];
        bloodOK(canopy_sample(channels,22,response,6));
        coupling=response[0];

        // Contact transfers more of the fast flex and still permits
        // limited tangential slip. Keep the radius correction in the
        // same rotation as the elastic and dissipative contributions.
        const float contact=1.f-freedom;
        const float braking=quick-stored;
        const float slip=viscous-stored;
        const float recoil=.5f*braking+(1.6f*freedom+.4f*contact)*slip
                          +.7f*contact*quick-.05f*viscous+.95f*response[3];
        const float resistance=60.f*angularLag*freedom*quick;
        const float bounded[]={recoil,0,0, recoil,resistance,0, 0,1,0, 1.f/(limit*limit),0};
        float correction[3];
        bloodOK(canopy_sample(bounded,11,correction,3));
        recovery=coupling*correction[0];
        // Shorter fibres near the muzzle oppose fast rotation more strongly
        // than the outside of the ruff. A pressed outer layer loses viscous
        // travel, transferring more of the immediate spring response.
        // Large support motion breaks transfer between layers. Apply this
        // soft limit only to the incremental angular response.
        // Near a reversal the support can slow down while the two elastic
        // layers are still out of phase. Limit transfer with the sum of
        // the normalized slip and stored-mode resistance terms.
        const float slip2=angularLag*angularLag/(.032f*.032f);
        const float energy=(quick*quick+stored*stored+viscous*viscous)/(.055f*.055f);
        transmission=1.f/(1.f+slip2*slip2*slip2+energy*energy*energy);
        inner=-3.f*quick+.9f*stored-.3f*viscous+.95f*recovery;
        outer=.5f*quick-.4f*stored+.9f*viscous
              +contact*(.35f*quick-.4f*recovery-.7f*viscous);
    }
    const float torsion[]={across.x,across.y,across.z,up.x,up.y,up.z,
        cx.x,cx.y,cx.z,cy.x,cy.y,cy.z,physics?fast[head*12+5]:0.f,
        physics?slow[head*12+5]:0.f,freedom,.45f,.27f,.14f,.004f,coupling*11.5f,.14f};
    float shearAngle=0.f;
    bloodOK(twist_sample(torsion,21,&shearAngle,1));
    shearAngle+=recovery;
    // Transfer shear by material position in the rest surface. Cap only
    // the extra differential angle, then apply a single radius-preserving
    // turn per patch. No second offset or frame-to-frame accumulation.
    constexpr float maxShear=.024f;
    for(size_t j=0;j<twistXY.size()/3;j++){
        float* point=twistXY.data()+3*j;
        const float x=clamp((fabsf(point[0])-1.83f)/.62f,0.f,1.f);
        const float p=x*x*(3.f-2.f*x);
        const float flex=inner+(outer-inner)*p;
        const float load=flex/maxShear;
        const float angle=shearAngle+transmission*flex/sqrtf(1.f+load*load);
        bloodOK(twist_rotate(angle,point,3,twistDelta.data()+2*j,2));
    }
    // Blood separates normal compression from tangential sliding.
    // Gravity biases the resting coat even with motion switched off.
    for(size_t j=0;j<mantle.size();j++){
        const auto& q=mantle[j];
        F3 n=fromBuffer(pos+6*q.index+3);
        F3 d=physics?fromBuffer(mantleOffsets.data()+3*j):F3{0,0,0};
        if(physics) {
            // As the nap compresses, viscous slip is increasingly limited
            // by neighbouring fibres. The underlying spring remains active.
            F3 slip=fromBuffer(mantleDrag.data()+3*j);
            float side=abs(mantleBases[4*j]);
            float rim=clamp((side-2.15f)/.93f,0.f,1.f);
            float gain=(6.4f-5.5f*rim)*(1.13f*(1.f-rim)+rim);
            // Both the moving skin and the patch sliding over it lose
            // freedom under contact. This only limits the extra glide.
            float glide=freedom*freedom;
            F3 elastic=fromBuffer(mantleShift.data()+3*j);
            d+=q.shear*gain*.6f*glide*(elastic+.035f*slip)/sqrtf(1.f+simd_length_squared(elastic)/(.033f*.033f));
        }
        d.y-=.20f;
        float *row=mantleRows.data()+9*j;
        for(int c=0;c<3;c++){row[c]=d[c];row[3+c]=n[c];}
        row[6]=.53f;row[7]=1.f;row[8]=sqrtf(.188f);
        float* gravity=row+9*mantle.size();
        gravity[1]=-.20f;
        copy_n(row+3,6,gravity+3);
    }
    if(!mantle.empty())bloodOK(mantle_sample(mantleRows.data(),mantleRows.size(),
                                             mantleShift.data(),mantleShift.size()));
    for(size_t j=0;j<mantle.size();j++){
        const auto& q=mantle[j];
        auto skin=mantleWeights.data()+8*j;
        F3 delta={0,0,0};
        // Tuck in bind axes. The gravitational bias always points down.
        for(int k=0;k<4;k++)if(skin[k]>0){
            auto m=palette.data()+12*int(skin[4+k]);
            for(int c=0;c<3;c++)delta[c]+=skin[k]*simd_dot(fromBuffer(m+4*c),q.tuck);
        }
        float* p=pos+6*q.index;
        auto shift=fromBuffer(mantleShift.data()+3*j);
        delta+=q.free*q.spread*shift;
        // Extra slip of the clipped cheek over its own resting base.
        auto g=fromBuffer(mantleShift.data()+3*(j+mantle.size()));
        if(physics)delta+=q.shear*max(0.f,.91f-q.free)*q.spread*(shift-g);
        // Rotate each attached patch about its head-space centre. The
        // radial correction avoids inflation during a change of twist.
        if(q.shear>0.f){
            delta+=twistDelta[2*q.patch]*across+twistDelta[2*q.patch+1]*up;
        }
        for(int c=0;c<3;c++)p[c]+=delta[c];
    }
}
