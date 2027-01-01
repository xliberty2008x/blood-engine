// Included inside Renderer. The pose lookup and emission decisions happen
// once, not during playback. The same age gives the same result after a seek.
#include "BodyContacts.h"
bool particles=true;
struct DustContact { float age; int sphere; F3 p,v; };
struct Mote {
    // The public Blood kernel consumes one row per live particle.
    float row[16];
    float frame,halfLength,phase,tint,opacity;
    vector<DustContact> contacts;
};
struct DustInstance { F4 center,axis,style; };
struct DustBank {
    int clip=-1,start=0;
    vector<Mote> items;
};
DustBank pawDust[4],looseCoat;
vector<float> moteIn,moteOut;
vector<const Mote*> alive;
id<MTLBuffer> dustBuffer;
id<MTLRenderPipelineState> dustPS;

struct DustSeed {
    mt19937 gen;
    float sample(){return float(gen()>>8)*(1.f/16777216.f);}
    float signedUnit(){return 2.f*sample()-1.f;}
    void add(DustBank& b,float frame,F3 p,F3 speed,bool strand,bool airborne,float ttl){
        const float size=sample();
        const float radius=strand?.0065f+.006f*size:.013f+.024f*size*size;
        const float span=strand?.065f+.102f*sample():0.f;
        const float drag=airborne?3.3f+2.f*sample():strand?4.3f:1.4f+3.1f*(1.f-size);
        // Apparent settling acceleration differs for floating fibres and heavier grit.
        const float gravity=airborne?19.f+14.f*sample():strand?72.f:96.f+113.f*size;
        const float restitution=airborne||strand?.08f:.22f+.19f*sample();
        b.items.push_back({{p.x,max(radius,p.y),p.z,speed.x,speed.y,speed.z,0,
             .72f+.19f*signedUnit(),-.62f+.34f*signedUnit(),gravity,drag,
             0,restitution,.54f+.31f*sample(),radius,ttl},
             frame,span,sample()*6.2831853f,strand?.64f+.34f*sample():sample(),
             (strand?.56f:.34f)+.21f*sample()});
    }
};
void dustPose(NSDictionary* c,float frame){
    float st[5];
    bloodOK(portrait_time(root.data(),root.size(),[c[@"start"] intValue],[c[@"frames"] intValue],frame,st,5));
    motionPose(c,st);
    check(!st[3]&&!st[4],@"Dust requires stationary root");
}
// The rig constrains an ankle, not the contact patch. Collect only the parts
// of the five soft cushions that actually squash against the ground.
vector<F3> dustPatch(int slot)const{
    vector<F3> patch;
    uint n=(padEnd-padBegin)/4,first=padBegin+(slot^1)*n;
    for(uint j=first;j<first+n;j++){
        F3 p=transform(palette.data(),{feet[slot],point(j)});
        if(p.y<=.001f)patch.push_back(F3{p.x,.001f,p.z});
    }
    return patch;
}
void bakePawDust(DustBank& b,NSDictionary* c){
    for(const auto& s:sweeps){
        int slot=s.side>0?2:3;
        float release=s.beat+s.release;
        dustPose(c,release);
        F3 restPaw=vecAt(world.data()+12*feet[slot]);
        // Use the measured rearward stroke, so the same cue with more
        // resistance launches fewer, slower flecks. No excursion, no spray.
        dustPose(c,s.beat);
        F3 velocity=(vecAt(world.data()+12*feet[slot])-restPaw)*(nativeFPS/-s.release);
        float thrust=max(0.f,-velocity.z);
        int count=int(roundf(thrust*1.56f));
        if(!count)continue;
        vector<vector<F3>> patches;
        for(float f=release;f<s.beat;f+=.125f){
            dustPose(c,f);
            auto points=dustPatch(slot);
            if(points.empty())break;
            patches.push_back(std::move(points));
        }
        if(patches.empty())continue;
        DustSeed rng{mt19937(31879+s.beat)};
        for(int i=0;i<count;i++){
            int ix=int(rng.sample()*patches.size());
            const auto& patch=patches[ix];
            F3 p=patch[rng.gen()%patch.size()];
            bool strand=i%9==0;
            float impulse=(.57f+.69f*rng.sample())*thrust;
            F3 speed={.49f*velocity.x+.39f*impulse*rng.signedUnit(),
                      (.29f+.58f*rng.sample())*impulse,-impulse};
            rng.add(b,release+ix*.125f,p,speed,strand,false,.36f+.45f*rng.sample());
        }
    }
}
F3 dustRoot(int j)const{
    F3 r={};
    const float *a=raw.data()+14*j;
    for(int k=0;k<4;k++)if(a[6+k]>0)
        r+=a[6+k]*transform(palette.data(),{int(a[10+k]),point(j)});
    return r;
}
// Select outward-moving sites on the flanks as the coat changes direction.
// Born fibres inherit the velocity of that specific patch of the skin.
void bakeShedding(DustBank& b,NSDictionary* c){
    vector<int> flank;
    for(int j=0;j<[doc[@"coat"] intValue];j++){
        F3 p=point(j);
        if(fabsf(p.x)>2.1f && p.y>6.f && fabsf(p.z)<4.f && field[6*j+3]>.1f)
            flank.push_back(j);
    }
    if(flank.empty())return;
    DustSeed rng{mt19937(29263)};
    int end=[c[@"frames"] intValue];
    for(int f=11;f<end-20;f++){
        int j=flank[rng.gen()%flank.size()];
        dustPose(c,f-1);
        F3 prev=dustRoot(j);
        dustPose(c,f);
        F3 p=dustRoot(j),vel=(p-prev)*nativeFPS;
        float side=point(j).x>0?1.f:-1.f;
        if(side*vel.x<1.5f)continue;
        float ttl=min(.71f+.45f*rng.sample(),(end-1-f)/nativeFPS);
        F3 speed=.68f*vel+F3{side*(6.f+3.f*rng.sample()),3.f+4.f*rng.sample(),3.8f*rng.signedUnit()};
        rng.add(b,f,p,speed,b.items.size()%4==0,true,ttl);
    }
}
// A contact starts another analytic Blood flight. Precompute only these
// sparse events, not per-frame history. The original launch stays immutable.
static void dustFlightInput(const Mote& m,float age,const DustContact* event,float* row){
    copy_n(m.row,16,row);
    row[6]=age;
    if(event){
        for(int j=0;j<3;j++){row[j]=event->p[j];row[j+3]=event->v[j];}
        row[6]-=event->age;
    }
}
struct DustState { F3 p,v; };
static DustState dustFlight(const Mote& m,float age,const DustContact* event){
    float in[16],out[8];dustFlightInput(m,age,event,in);
    bloodOK(mote_sample(in,16,out,8));
    return {{out[0],out[1],out[2]},{out[3],out[4],out[5]}};
}
struct DustHit { float time=2.f; int sphere=-1; F3 normal={}; };
static DustHit dustSweep(F3 p,F3 q,float r,const BodyPose& a,const BodyPose& b,float from=0,float to=1){
    DustHit first;
    for(int j=0;j<a.size();j++){
        F3 x=p-a[j].center,y=q-b[j].center;
        if(from>0)x-=from*(b[j].center-a[j].center);
        if(to<1)y+=(1.f-to)*(b[j].center-a[j].center);
        F3 d=y-x;
        float radius=r+a[j].radius;
        // Relative swept bounds before the continuous segment test.
        if(simd_any(simd_min(x,y)>radius)||simd_any(simd_max(x,y)<-radius))continue;
        float s[5];
        bloodOK(sweep_hit(x.x,x.y,x.z,d.x,d.y,d.z,radius,s,5));
        if(s[0] && s[1]<first.time)first={s[1],j,{s[2],s[3],s[4]}};
    }
    return first;
}
// Match the driven leg solver's 16 substeps per frame. Give the swept
// segment a small allowance for curvature between successive poses.
static constexpr int dustHzPerFrame=substeps;
static constexpr float contactMargin=.002f;
void bakeBodyContacts(DustBank& bank,NSDictionary* c){
    if(bank.items.empty())return;
    constexpr int rate=dustHzPerFrame; // Pad launches align with this time grid.
    float hz=nativeFPS*rate;
    int n=rate*[c[@"frames"] intValue];
    vector<BodyPose> pose(n+1);
    auto at=[&](int i)->const BodyPose&{
        if(pose[i].empty()){
            float st[5];pose[i]=bodyPoseAt(c,float(i)/rate,st);
            check(!st[3]&&!st[4],@"Dust contacts require stationary root");
        }
        return pose[i];
    };
    for(auto& m:bank.items){
        m.contacts.clear();
        int start=lroundf(rate*m.frame);
        check(float(start)==rate*m.frame && start+ceilf(m.row[15]*hz)<=n,@"Invalid dust interval");
        DustState a=dustFlight(m,0,nullptr);
        for(int i=0;i<m.row[15]*hz;i++){
            float t1=min((i+1)/hz,m.row[15]);
            float to=min(1.f,m.row[15]*hz-i);
            const auto& before=at(start+i);
            const auto& after=at(start+i+1);
            const auto *prev=m.contacts.empty()?nullptr:&m.contacts.back();
            // Settled grains stay put until a moving obstacle sweeps them.
            // Avoid replaying the elapsed floor bounces on every step.
            bool atRest=a.p.y==m.row[14] && simd_length_squared(a.v)==0.f;
            DustState b=atRest?a:dustFlight(m,t1,prev);
            // The heel and toe can both strike during a single interval.
            // Recast only what remains after each change in velocity.
            float from=0;
            while(from<to){
                DustHit hit=dustSweep(a.p,b.p,m.row[14]+contactMargin,before,after,from,to);
                int j=hit.sphere;
                if(j<0)break;
                from+=(to-from)*hit.time;
                float when=(i+from)/hz;
                // One impulse per coincident surface at the same instant.
                bool resolved=false;
                for(auto k=m.contacts.rbegin();k!=m.contacts.rend() && k->age==when;k++)
                    if(k->sphere==j)resolved=true;
                if(resolved)break;
                if(when>=m.row[15])break;
                F3 ds=after[j].center-before[j].center;
                F3 bodyV=ds*hz;
                F3 p=before[j].center+from*ds+hit.normal*(before[j].radius+m.row[14]+contactMargin+.001f);
                p.y=max(p.y,m.row[14]);
                F3 v=dustFlight(m,when,prev).v;
                F3 rel=v-bodyV;
                float normalSpeed=simd_dot(rel,hit.normal);
                if(normalSpeed<0){
                    // Restitution and tangential retention in the moving
                    // surface frame. Loose fibres shed more speed than grit.
                    float bounce=m.halfLength?.08f:.26f,slip=m.halfLength?.78f:.90f;
                    v=bodyV+slip*(rel-normalSpeed*hit.normal)-bounce*normalSpeed*hit.normal;
                }
                m.contacts.push_back({when,j,p,v});
                prev=&m.contacts.back();
                b=dustFlight(m,t1,prev);
                a={p,v};
            }
            a=b;
        }
    }
}
void loadParticles(id<MTLLibrary> lib){
    auto savedWorld=world,savedPalette=palette;
    int savedMode=driveMode;
    auto savedBalance=balance;
    size_t capacity=0;
    for(int i=0;i<clips.count;i++){
        NSDictionary* c=clips[i];
        int start=[c[@"start"] intValue];
        if(c[@"kicks"]){
            for(driveMode=0;driveMode<4;driveMode++){
                auto& b=pawDust[driveMode];
                b={i,start};bakePawDust(b,c);bakeBodyContacts(b,c);
                capacity=max(capacity,b.items.size());
            }
            driveMode=savedMode;
        }else if([c[@"key"] isEqual:@"shake_off"]){
            looseCoat={i,start};bakeShedding(looseCoat,c);bakeBodyContacts(looseCoat,c);
            capacity=max(capacity,looseCoat.items.size());
        }
    }
    balance=savedBalance;world.swap(savedWorld);palette.swap(savedPalette);
    if(!capacity)return;
    moteIn.reserve(capacity*16);moteOut.reserve(capacity*8);alive.reserve(capacity);
    dustBuffer=[gpu newBufferWithLength:capacity*sizeof(DustInstance) options:MTLResourceStorageModeShared];
    auto d=[MTLRenderPipelineDescriptor new];
    d.vertexFunction=[lib newFunctionWithName:@"driftVertex"];
    d.fragmentFunction=[lib newFunctionWithName:@"driftColor"];
    d.depthAttachmentPixelFormat=MTLPixelFormatDepth32Float;
    d.rasterSampleCount=samples;
    auto color=d.colorAttachments[0];
    color.pixelFormat=MTLPixelFormatRGBA16Float;
    color.blendingEnabled=YES;
    color.sourceRGBBlendFactor=MTLBlendFactorSourceAlpha;
    color.destinationRGBBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
    color.sourceAlphaBlendFactor=MTLBlendFactorOne;
    color.destinationAlphaBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
    NSError *err=nil;
    dustPS=[gpu newRenderPipelineStateWithDescriptor:d error:&err];
    check(dustPS!=nil,err.description);
    check(dustBuffer!=nil,@"Particle buffer unavailable");
}
size_t dustSample(int clip,const float* state,F3 eye){
    alive.clear();moteIn.clear();moteOut.clear();
    if(!particles||showInside)return 0;
    const DustBank& b=clip==looseCoat.clip?looseCoat:pawDust[driveMode];
    if(clip!=b.clip)return 0;
    float frame=state[0]-b.start+state[2];
    for(auto& m:b.items){
        float age=(frame-m.frame)/nativeFPS;
        if(age<=0 || age>=m.row[15])continue;
        alive.push_back(&m);
        auto base=moteIn.size();
        moteIn.insert(moteIn.end(),m.row,m.row+16);
        moteIn[base+6]=age;
    }
    if(alive.empty())return 0;
    moteOut.resize(8*alive.size());
    bloodOK(mote_sample(moteIn.data(),moteIn.size(),moteOut.data(),moteOut.size()));
    auto out=(DustInstance*)dustBuffer.contents;
    for(size_t i=0;i<alive.size();i++){
        const Mote& m=*alive[i];
        float *r=moteOut.data()+8*i;
        if(bodyContacts && !m.contacts.empty()){
            const float age=moteIn[16*i+6];
            auto end=upper_bound(m.contacts.begin(),m.contacts.end(),age,
                [](float t,const DustContact& hit){return t<hit.age;});
            if(end!=m.contacts.begin()){
                DustState s=dustFlight(m,age,&*(end-1));
                // Preserve the original opacity and age across every strike.
                for(int axis=0;axis<3;axis++){r[axis]=s.p[axis];r[axis+3]=s.v[axis];}
            }
        }
        F3 p={r[0],r[1],r[2]};
        // Drive tumbling by displacement. Nothing keeps spinning at rest.
        float travel=simd_distance(p,F3{m.row[0],m.row[1],m.row[2]});
        float a=m.phase+(1.07f+.43f*cosf(m.phase))*travel;
        F3 axis={cosf(a),sinf(a*.83f),sinf(a)};
        axis=simd_normalize(axis);
        // Tilt into the floor plane before landing. Keep the entire centreline above it.
        axis.y*=clamp((r[1]-m.row[14])/.18f,0.f,1.f);
        out[i]={simd_make_float4(p,m.row[14]),simd_make_float4(axis*m.halfLength,m.tint),
                {r[6]*m.opacity,simd_dot(p,eye),cosf(m.phase),a}};
    }
    stable_sort(out,out+alive.size(),[](const DustInstance& a,const DustInstance& b){
        return a.style.y<b.style.y;
    });
    return alive.size();
}
void drawParticles(id<MTLRenderCommandEncoder> e,int clip,const float* state,const View& v){
    size_t n=dustSample(clip,state,v.eye.xyz);
    if(!n)return;
    [e setDepthStencilState:transparentDepth];
    [e setRenderPipelineState:dustPS];
    [e setVertexBuffer:dustBuffer offset:0 atIndex:0];
    // Project onto the floor first, then composite the depth-tested flecks.
    if(v.horizontal.w>0)
        [e drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:4 vertexCount:4 instanceCount:n];
    [e drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4 instanceCount:n];
}
