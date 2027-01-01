// A reproducible 60 Hz precipitation experiment. Positions are in model
// units. Source points are a low-discrepancy sequence over an upstream plane.
// All visibility, spray and liquid storage downstream derive from contacts.
bool raining=false,windy=true,interaction=true;
int preRain=0;
vector<int> rainSequence;
static constexpr float rainDt=1.f/60.f;
struct Drop { F3 p,v; float r; };
struct Splash { F3 p,v; float age,life,r; int kind; };
struct Streak { F4 p,q,style; };
struct Storm {
    vector<Drop> falls;
    vector<Splash> spray;
    BodyPose previous;
    vector<F3> speed;
    float patch[60]={},cap[60]={};
    int tick=0,last=-1,mode=-1,seq=-1,previousClip=-1;
    bool flow=true,touch=true;
    uint64_t serial=0,hits=0,floor=0;
    double caught=0,shed=0,runoff=0,vapor=0,paved=0;
    double mass()const{double sum=0;for(auto x:patch)sum+=x;return sum;}
} storm;
vector<Streak> rainInk;
id<MTLBuffer> rainBuffer;
id<MTLRenderPipelineState> rainPS,beadPS;
void loadRain(id<MTLLibrary> lib){
    auto d=[MTLRenderPipelineDescriptor new];
    d.vertexFunction=[lib newFunctionWithName:@"rainVertex"];
    d.fragmentFunction=[lib newFunctionWithName:@"rainPixel"];
    d.depthAttachmentPixelFormat=MTLPixelFormatDepth32Float;
    d.rasterSampleCount=samples;
    auto c=d.colorAttachments[0];
    c.pixelFormat=MTLPixelFormatRGBA16Float;
    c.blendingEnabled=YES;
    c.sourceRGBBlendFactor=MTLBlendFactorSourceAlpha;
    c.destinationRGBBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
    c.sourceAlphaBlendFactor=MTLBlendFactorOne;
    c.destinationAlphaBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
    NSError *err=nil;
    rainPS=[gpu newRenderPipelineStateWithDescriptor:d error:&err];check(rainPS!=nil,err.description);
    d.vertexFunction=[lib newFunctionWithName:@"beadVertex"];
    d.fragmentFunction=[lib newFunctionWithName:@"beadColor"];
    beadPS=[gpu newRenderPipelineStateWithDescriptor:d error:&err];check(beadPS!=nil,err.description);
}
static F3 airAt(float seconds,bool blow){
    if(!blow)return F3{};
    float x=28+13*sinf(2.45f*seconds-1.1f)+8*sinf(4.9f*seconds+.21f);
    float z=-10.f+11.f*sinf(1.69f*seconds+.64f);
    return {x,0,z};
}
static F3 wetRotate(F3 q,float a){
    return {cosf(a)*q.x+sinf(a)*q.z,q.y,-sinf(a)*q.x+cosf(a)*q.z};
}
static float phaseRain(uint64_t i,double v){double n=i*v;return float(n-floor(n));}
static int rainSlot(int k){return k<11?k:11+(k-11)/5;}
static float wetRadius(int k,float r){return r+(k>=7&&k<=10?.74f:k<4?.51f:k<=6?.16f:.08f);}
static void sprayFrom(Storm& s,F3 p,F3 v,float age,float life,float size,int kind){
    if(size>0&&age<life)s.spray.push_back({p,v,age,life,size,kind});
}
// Piecewise constant angular forcing and exact integration of linear drag
// against the air on each step. Emit at terminal vertical speed (g/k).
void rainStep(Storm& s,int clip,float frame,float dt) {
    NSDictionary* item=clips[clip];
    float state[5];
    auto pose=bodyPoseAt(item,frame,state);
    float yaw=state[4]*float(M_PI/180.);
    bool leap=[item[@"key"] isEqual:@"pounce"];
    float travel=leap?state[3]-.5f*[item[@"distance"] floatValue]:0;
    for(int i=0;i<pose.size();i++){
        pose[i].center=wetRotate(pose[i].center,yaw)+F3{0,0,travel};
        pose[i].radius=wetRadius(i,pose[i].radius);
    }
    bool cut=clip!=s.last;
    if(cut){s.previous=pose;s.speed.assign(pose.size(),F3{});s.last=clip;}
    F3 wind=airAt((s.tick+.5f)*rainDt,windy);
    // A constant emission rate in world area. Time of birth and center
    // are derived from the index, never from a frame or GPU noise texture.
    const int rate=9360;
    double time=s.tick/60.;
    uint64_t target=uint64_t(floor((time+double(dt))*rate+.0001));
    for(auto& sp:s.spray)sp.age+=dt;
    erase_if(s.spray,[](const Splash& x){return x.age>=x.life;});
    auto old=s.falls.size();
    uint64_t start=s.serial;
    while(s.serial<target){
        auto i=++s.serial;
        float r=.014f+.022f*phaseRain(i,.4142135623730951);
        float terminal=137.f+1740.f*r;
        F3 p={(phaseRain(i,.7548776662466927)-.5f)*55.f,26.f,(phaseRain(i,.5698402909980532)-.5f)*54.f};
        s.falls.push_back({p,wind+F3{0,-terminal,0},r});
    }
    vector<float> moving,paths,result;
    vector<F3> velocity(pose.size());
    float impulse[15]={};
    int active[15]={};
    auto path=[](vector<float>& a,F3 p,F3 d,float r){a.insert(a.end(),{p.x,p.y,p.z,d.x,d.y,d.z,r});};
    for(int j=0;j<pose.size();j++){
        F3 d=pose[j].center-s.previous[j].center;
        path(moving,s.previous[j].center,d,pose[j].radius);
        velocity[j]=d/dt;
        int area=rainSlot(j);
        // Excess acceleration over the adhesive threshold strips water.
        float a=simd_length(velocity[j]-s.speed[j])/dt;
        if(!cut && s.tick>1 && s.previousClip==clip && a>impulse[area]){impulse[area]=a;active[area]=j;}
    }
    float deposited[60]={};
    paths.reserve(s.falls.size()*7);
    for(size_t j=0;j<s.falls.size();j++){
        auto& d=s.falls[j];
        float age=j<old?dt:clamp(float(time+dt-double(start+j-old+1)/rate),0.f,dt);
        float k=420.f/(-d.v.y);
        F3 terminal=wind+F3{0,d.v.y,0};
        F3 delta=terminal*age+(d.v-terminal)*(-expm1f(-k*age)/k);
        d.v+=(terminal-d.v)*(-expm1f(-k*age));
        path(paths,d.p,delta,d.r);
    }
    result.resize(s.falls.size()*6);
    if(bodyContacts&&!paths.empty())bloodOK(sweep_batch(paths.data(),paths.size(),moving.data(),moving.size(),result.data(),result.size()));
    size_t live=0;
    for(size_t j=0;j<s.falls.size();j++){
        auto d=s.falls[j];auto q=paths.data()+7*j;auto o=result.data()+6*j;
        F3 step={q[3],q[4],q[5]};
        float down=step.y<0?(d.p.y-d.r)/-step.y:2.f;
        float at=o[0]>0?o[1]:2.f;
        float mass=d.r*d.r*d.r*64000.f;
        if(at<=1 && at<=down){
            int k=int(o[5]),g=rainSlot(k);
            F3 n={o[2],o[3],o[4]},local=wetRotate(n,-yaw);
            float weights[]={max(0.f,local.y)+.055f,max(0.f,local.x)+.28f*abs(local.z),max(0.f,-local.x)+.28f*abs(local.z),max(0.f,-local.y)};
            float sum=weights[0]+weights[1]+weights[2]+weights[3];
            for(int a=0;a<4;a++)deposited[g*4+a]+=mass*weights[a]/sum;
            s.hits++;s.caught+=mass;
        }else if(down<=1){
            F3 p=d.p+down*step;
            s.floor++;s.paved+=mass;
            // Wave radius from impact age, energy from normal momentum.
            sprayFrom(s,p,F3{},dt*(1-down),.184f,d.r,1);
            if(d.r>.030f){
                float speed=-.075f*d.v.y;
                F3 kick=simd_normalize(F3{d.v.x+5.f,0,d.v.z})*(.65f*speed);
                for(int sign:{-1,1})
                    sprayFrom(s,p,kick*float(sign)+F3{0,speed,0},dt*(1-down),2*speed/420.f,d.r*.88f,2);
            }
        }else{
            d.p+=step;s.falls[live++]=d;
        }
    }
    s.falls.resize(live);
    float rows[300],out[240];
    for(int g=0;g<15;g++){
        float r=pose[g<11?g:11+(g-11)*5].radius;
        for(int a=0;a<4;a++){
            int j=4*g+a;
            // Representative packet units. Capacity scales with patch area.
            s.cap[j]=r*r*(g<11?10.f:21.f);
            auto x=rows+5*j;
            x[0]=s.patch[j];x[1]=deposited[j];x[2]=s.cap[j];
            x[3]=.028f+.00065f*simd_length(wind);
            x[4]=.0042f*max(0.f,impulse[g]-165.f);
        }
    }
    bloodOK(wetfilm_step(rows,300,dt,out,240));
    for(int g=0;g<15;g++)for(int a=0;a<4;a++){
        int j=4*g+a;
        auto y=out+4*j;
        s.patch[j]=y[0];s.runoff+=y[1];s.vapor+=y[2];s.shed+=y[3];
        if(y[3]>.016f){
            int k=active[g];
            F3 radial=wetRotate(a==0?F3{0,1,0}:a==1?F3{1,0,0}:a==2?F3{-1,0,0}:F3{0,-1,0},yaw);
            F3 speed=velocity[k]-.29f*(velocity[k]-s.speed[k]);
            F3 n=simd_normalize(radial*19.f+speed);
            F3 p=pose[k].center+n*(pose[k].radius+.03f);
            F3 v=speed+radial*3.f;
            float life=(v.y+sqrtf(max(0.f,v.y*v.y+840.f*p.y)))/420.f;
            if(p.y>0) sprayFrom(s,p,v,0,life,min(.086f,.029f*cbrtf(y[3])),3);
        }
    }
    s.previousClip=cut?-1:clip;
    s.previous.swap(pose);s.speed.swap(velocity);s.tick++;
}


// A seek recomputes only the path from the requested clip or named edit.
// The fractional display step never becomes the seed for the next clock tick.
void rainFrame(int clip,double t,View& v){
    v.climate.y=interaction;rainInk.clear();
    if(!raining || showInside)return;
    auto savedWorld=world,savedPalette=palette;
    auto savedBalance=balance;
    int first=rainSequence.empty()?clip:rainSequence[0], prior=preRain;
    for(int c:rainSequence){
        if(c==clip)break;
        prior+=2*[clips[c][@"frames"] intValue];
    }
    double at=max(0.,prior+t*60.);
    if(abs(at-round(at))<.00005)at=round(at);
    int target=int(floor(at));
    if(storm.seq!=first||storm.mode!=driveMode||storm.flow!=windy||storm.touch!=bodyContacts||storm.tick>target){
        storm=Storm{};storm.seq=first;storm.mode=driveMode;storm.touch=bodyContacts;storm.flow=windy;
    }
    auto stepAt=[&](Storm& s,float part){
        float pos=s.tick+part-preRain;
        if(pos<=0){rainStep(s,first,0,part*rainDt);return;}
        for(auto c:rainSequence){
            float len=2*[clips[c][@"frames"] intValue];
            if(pos<=len){rainStep(s,c,pos*.5f,part*rainDt);return;}
            pos-=len;
        }
        rainStep(s,clip,pos*.5f,part*rainDt);
    };
    while(storm.tick<target)stepAt(storm,1);
    Storm fraction;
    if(at>target){fraction=storm;stepAt(fraction,float(at-target));}
    const Storm& s=at>target?fraction:storm;
    balance=savedBalance;world.swap(savedWorld);palette.swap(savedPalette);
    auto pose=bodyPose();
    auto wind=airAt(at*rainDt,windy);
    v.weather={wind.x,1.f,wind.z,float(at*rainDt)};
    float cap=0;
    for(int g=0;g<15;g++){
        int j=g<11?g:13+(g-11)*5;
        float r=wetRadius(j,pose[j].radius);
        v.catchment[g]=simd_make_float4(pose[j].center,g<11?r*r:4.8f);
        for(int a=0;a<4;a++){
            int i=4*g+a;
            v.water[g][a]=s.cap[i]>0?s.patch[i]/s.cap[i]:0;
            cap+=s.cap[i];
        }
    }
    v.climate.x=cap>0?s.mass()/cap:0;
    v.climate.z=1;
    v.climate.w=1-expf(-float(s.paved)/15000.f);
    v.sky={.151f,.211f,.285f,.73f};
    v.lightColor={.893f,.944f,1.f,.125f};
    v.key.w=1.34f;
    auto ink=[&](F3 p,F3 q,float r,float kind,float alpha,float age){
        rainInk.push_back({simd_make_float4(p,r),simd_make_float4(q,kind),{alpha,age,0,0}});
    };
    for(const auto& d:s.falls){
        F3 end=d.p-d.v*(1.f/163.f);
        ink(d.p,end,d.r,0,.18f+.14f*d.r/.036f,0);
    }
    for(const auto& sp:s.spray){
        float a=sp.age,u=a/sp.life;
        if(sp.kind==1){
            ink(sp.p,sp.p,.03f+3.1f*a,1,.26f*(1-u)*(1-u),u);
        }else{
            F3 p=sp.p+sp.v*a-F3{0,210*a*a,0};
            F3 q=p-(sp.v-F3{0,420*a,0})*min(a,.005f);
            if(p.y>=0)ink(p,q,sp.r,sp.kind,.76f*(1-u*u),u);
        }
    }
    if(pupilIndex+1==opticalSamples && getenv("PORTRAIT_RAIN_LOG")){
        float up=0,down=0;
        for(int i=0;i<11;i++){up+=v.water[i].x;down+=v.water[i].w;}
        fprintf(stderr,"water %d %.5f %llu %llu %llu %zu %.7f %.7f %.7f %.7f %.7f %.5f %.5f %.5f %.5f %.5f\n",
            clip,at,s.serial,s.hits,s.floor,s.falls.size(),s.caught,s.mass(),s.runoff,s.vapor,s.shed,
            up/11,down/11,wind.x,wind.z,v.climate.x);
    }
}
void drawRain(id<MTLRenderCommandEncoder> e,const View& v){
    if(rainInk.empty())return;
    size_t size=rainInk.size()*sizeof(Streak);
    if(!rainBuffer||rainBuffer.length<size)rainBuffer=[gpu newBufferWithLength:size*2 options:MTLResourceStorageModeShared];
    check(rainBuffer!=nil,@"Rain buffer allocation failed");
    memcpy(rainBuffer.contents,rainInk.data(),size);
    [e setDepthStencilState:transparentDepth];[e setRenderPipelineState:rainPS];
    [e setVertexBuffer:rainBuffer offset:0 atIndex:0];
    [e drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4 instanceCount:rainInk.size()];
}
