// Live surface bending after the head and muscle solve, before the light pass.
// Use the two exact damped responses of the driving joint, not display history.
vector<uint32_t> auricle[2];
vector<float> arcInput,arcOutput;
float tipShift[2]={}, earAngle[2]={};
void bindFlex(){
    for(int j=0;j<count;j++){
        float b=raw[14*j+10];
        if(b==8 || b==10)auricle[b==10].push_back(j);
    }
    check(!auricle[0].empty() && !auricle[1].empty(),@"No flexible ear attachment");
}
static F3 fromBuffer(const float *x){return {x[0],x[1],x[2]};}
static void toBuffer(float *p,F3 v){for(int k=0;k<3;k++)p[k]=v[k];}
void bendEars(const View& v,bool fur){
    tipShift[0]=tipShift[1]=earAngle[0]=earAngle[1]=0;
    if(!physics||getenv("PORTRAIT_FIXED_EARS"))return;
    auto posed=(float*)mesh.contents;
    auto guides=(float*)guide.contents;
    for(int side=0;side<2;side++){
        int bone=side?10:8;
        const auto& ids=auricle[side];
        F3 foot={side?1.75f:-1.75f,11.64f,6.18f};
        F3 tip={side?2.25f:-2.25f,13.79f,5.60f};
        F3 pivot=transform(palette.data(),{bone,foot});
        F3 end=transform(palette.data(),{bone,tip});
        const F3 axis=simd_normalize(end-pivot);
        const float span=simd_length(end-pivot);
        F3 gust=wetRotate(F3{v.weather.x,0.f,v.weather.z}/42.f,-v.motion.y);
        const float wet=v.climate.x;
        // A wet flexible edge carries extra mass and is moved by the wind.
        F3 slowTip=transform(slow.data(),{bone,tip});
        F3 fastTip=transform(fast.data(),{bone,tip});
        F3 demand=(.74f*fastTip+.26f*slowTip)*(side?.93f:1.07f)*(1.f+.41f*wet);
        demand+=.077f*simd_length(gust)*gust+F3{0.f,-.079f*wet,0.f};
        F3 lateral=demand-axis*simd_dot(demand,axis);
        float movement=simd_length(lateral);
        if(movement<1.e-7f)continue;
        F3 cross=lateral/movement;
        F3 binormal=simd_normalize(simd_cross(cross,axis));
        // For small bending angles the tip travels span * angle/2.
        // Limit curvature smoothly as cartilage resists further deformation.
        float a=.48f*tanhf(2.f*movement/(span*.48f));
        earAngle[side]=a;
        auto basis=[&](F3 q)->F3{return {simd_dot(q,cross),simd_dot(q,axis),simd_dot(q,binormal)};};
        auto restore=[&](F3 q){return q.x*cross+q.y*axis+q.z*binormal;};
        arcInput.resize(ids.size()*6);arcOutput.resize(arcInput.size());
        for(size_t j=0;j<ids.size();j++){
            float* row=arcInput.data()+6*j;
            auto p=posed+6*ids[j];
            toBuffer(row,basis(fromBuffer(p)-pivot));
            toBuffer(row+3,basis(fromBuffer(p+3)));
        }
        bloodOK(flexure_bend(arcInput.data(),arcInput.size(),span,a,arcOutput.data(),arcOutput.size()));
        for(size_t j=0;j<ids.size();j++){
            float* row=arcInput.data()+6*j;
            if(row[1]<=0)continue;
            auto p=posed+6*ids[j];
            const float* moved=arcOutput.data()+6*j;
            F3 dst=pivot+restore(fromBuffer(moved));
            tipShift[side]=max(tipShift[side],simd_length(dst-fromBuffer(p)));
            toBuffer(p,dst);toBuffer(p+3,restore(fromBuffer(moved+3)));
            if(fur&&ids[j]<solidCount){
                float* g=guides+6*ids[j];
                F3 d=basis(fromBuffer(g));
                float u=a*min(1.f,row[1]/span),c=cosf(u),s=sinf(u);
                if(row[1]<=span)d.y*=1.f-a*row[0]/span;
                F3 t=restore(F3{c*d.x+s*d.y,c*d.y-s*d.x,d.z});
                if(simd_length_squared(t)>1.e-12f)toBuffer(g,simd_normalize(t)*simd_length(fromBuffer(g)));
            }
        }
    }
}
