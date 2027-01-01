// Included inside Renderer. Two hind chains. All generalized coordinates
// are offsets from a planted leg that follows the moving pelvis.
// 0 = original animation, 1 = active, 2 = higher drag, 3 = torque removed.
int driveMode=1;
static constexpr int substeps=16;
struct Motor {
    int path,group;
    float share;
};
struct Swing {
    int side,beat;
    float amplitude,release;
    vector<Motor> motor;
    vector<float> excitation; // actual activation after first-order delay
    struct Frame { F4 theta,omega,torque; };
    vector<Frame> result[3];
};
vector<Swing> sweeps;
struct CoatResponse { vector<float> quick,slow,drag; };
CoatResponse response[3];
int driveStart=-1,driveEnd=-1;
static float easeContact(float t){
    t=clamp(t,0.f,1.f);
    return t*t*t*(10+t*(-15+6*t));
}
static float freePhase(const Swing& s,float u){
    // One hind paw must be planted before releasing the other one.
    return easeContact((u-s.release)/1.30f)*easeContact((5-u)/2.00f);
}
static int groupOf(const Path& path){
    if(path.area<10)return -1;
    switch(path.drive){
        case HipOut:return 0; case HipIn:return 1;
        case KneeIn:return 2; case KneeOut:return 3;
        case Abduct:return 4; case Adduct:return 5;
        case Push:return 6; case Lift:return 7;
        default:return -1;
    }
}
// Burst centres and widths in 30 Hz frames relative to the observed
// accent. These are excitation pulses, not angle or foot-position keys.
static void recruit(float u,float a,float* goal){
    auto burst=[u](float t,float sigma){float x=(u-t)/(1.32f*sigma);return expf(-.5f*x*x);};
    goal[0]=.98f*a*burst(-1.355f,1.13f);
    goal[1]=.09f*a*burst(1.95f,.72f);
    goal[2]=.26f*burst(-4.1f,.75f)+.72f*a*burst(.87f,.76f);
    goal[3]=.81f*a*a*a*burst(-1.93f,.87f);
    goal[4]=.91f*powf(a,1.75f)*burst(-1.4f,1.12f);
    goal[5]=.07f*a*burst(1.9f,.69f);
    goal[6]=.98f*a*burst(-1.13f,1.14f);
    goal[7]=.066f*a*burst(1.85f,.67f);
}
// Normalized inertias and effective leverage. Each antagonistic group
// has a fitted capacity. Within a group, use the belly section as a
// relative contribution, with individual activation and relaxation times.
void prepareSweeps(NSDictionary* clip){
    check(driveStart==-1,@"Only one kick sequence in this rig");
    driveStart=[clip[@"start"] intValue];
    driveEnd=driveStart+[clip[@"frames"] intValue];
    const float dt=1.f/(nativeFPS*substeps);
    const float freq[4]={43,59,47,49},span[4]={1.35f,.70f,1.03f,1.86f};
    const float inertia[4]={1.f,.34f,.62f,.09f},lever[4]={.65f,.38f,.48f,.23f};
    for(NSArray* event in clip[@"kicks"]){
        int t=[event[0] intValue],side=[event[1] intValue];
        float release=sweeps.empty()?-5.f:max(-5.f,float(sweeps.back().beat+5-t));
        check(abs(side)==1&&release<0&&t>=5&&t+5<=driveEnd-driveStart,@"Invalid swing");
        Swing s={side,t,[event[2] floatValue],release};
        float area[8]={};
        for(int k=0;k<muscles.size();k++){
            const auto& p=muscles[k];
            int g=groupOf(p);
            if(g<0||p.side!=side)continue;
            float section=p.radius*p.radius*p.width;
            area[g]+=section;
            s.motor.push_back({k,g,section});
        }
        for(float a:area)check(a>0,@"Missing muscle group");
        for(auto& m:s.motor)m.share/=area[m.group];
        int n=int(s.motor.size());
        vector<float> input(5*n),prev(n),out(2*n);
        for(int j=0;j<n;j++){
            const Path& p=muscles[s.motor[j].path];
            input[j*5]=input[j*5+1]=p.L;
            input[j*5+3]=.009f+.006f*p.radius;
            input[j*5+4]=.018f+.008f*p.radius;
        }
        for(auto& seq:s.result)seq.push_back({});
        s.excitation.resize((10*substeps+1)*n);
        for(int step=1;step<=10*substeps;step++){
            float u=step/float(substeps)-5;
            float goal[8],group[8]={};
            recruit(u,s.amplitude,goal);
            for(int j=0;j<n;j++)input[5*j+2]=goal[s.motor[j].group];
            bloodOK(muscle_step(input.data(),input.size(),prev.data(),prev.size(),dt,out.data(),out.size()));
            for(int j=0;j<n;j++){
                auto& m=s.motor[j];
                prev[j]=s.excitation[step*n+j]=out[2*j];
                group[m.group]+=m.share*prev[j];
            }
            // Solve 4 coupled-to-the-pose coordinates for each experiment
            // together. No reference rotations enter the equations.
            float in[12*12],result[12*4];
            for(int mode=0;mode<3;mode++){
                auto &last=s.result[mode].back();
                for(int j=0;j<4;j++){
                    float *x=in+12*(mode*4+j);
                    float I=inertia[j],w=freq[j],k=w*w*I;
                    float strength=mode==2?0.f:k*span[j]/lever[j];
                    float speed=tanhf(last.omega[j]*.06f);
                    x[0]=last.theta[j];x[1]=last.omega[j];x[2]=0;x[3]=I;
                    x[4]=group[2*j]*strength*(1-.044f*speed);x[5]=lever[j];
                    x[6]=group[2*j+1]*strength*(1+.044f*speed);x[7]=lever[j];
                    x[8]=0;x[9]=k;x[10]=1.54f*w*I;
                    // Dissipative resistance during push-off, released as
                    // the leg folds back. Same pulse and mass in both trials.
                    x[11]=mode==1?150.f*I*easeContact(1.5f-u):0;
                }
            }
            bloodOK(drive_step(in,144,dt,result,48));
            for(int m=0;m<3;m++){
                Swing::Frame z;
                for(int k=0;k<4;k++){
                    float *y=result+16*m+4*k;
                    z.theta[k]=y[0];z.omega[k]=y[1];z.torque[k]=y[2];
                }
                s.result[m].push_back(z);
            }
        }
        sweeps.push_back(std::move(s));
    }
}
const Swing* currentSwing(float frame) const {
    for(auto& s:sweeps){
        float u=frame-s.beat;
        if(u>s.release && u<5)return &s;
    }
    return nullptr;
}
static int stepAt(float u,float& f){
    float x=clamp((u+5)*substeps,0.f,10.f*substeps);
    int i=min(int(x),10*substeps-1);
    f=x-i;return i;
}
F4 jointOffset(const Swing& s,float u)const{
    float f;
    int i=stepAt(u,f);
    const auto& seq=s.result[driveMode-1];
    return ((1-f)*seq[i].theta+f*seq[i+1].theta)*freePhase(s,u);
}
static F3 vecAt(const float* r){return F3{r[3],r[7],r[11]};}
static simd_float3x3 basisAt(const float* r){
    simd_float3x3 m;
    for(int j=0;j<3;j++)m.columns[j]=F3{r[j],r[j+4],r[j+8]};
    return m;
}
void setJoint(int joint,F3 origin,simd_float3x3 rotation){
    float *w=world.data()+12*joint,*p=palette.data()+12*joint,*b=bind.data()+12*joint;
    auto skin=simd_mul(rotation,basisAt(b));
    auto shift=origin+simd_mul(rotation,vecAt(b));
    for(int r=0;r<3;r++){
        for(int c=0;c<3;c++){
            w[4*r+c]=rotation.columns[c][r];
            p[4*r+c]=skin.columns[c][r];
        }
        w[4*r+3]=origin[r];p[4*r+3]=shift[r];
    }
}
// Analytic planted chain gives the neutral angles for the moving hip.
// Swing rotates the hip-to-ankle line, stifle flexion sets its length,
// abduction tips the plane and the hock/foot rotates about the ankle.
void limbChain(int side,F4 q,bool rear=true){
    int slot=(rear?2:0)+(side>0?0:1);
    const int foot=feet[slot],thigh=foot-2;
    const float *key=keys.data()+10*bones*driveStart;
    const float l1=key[10*(thigh+1)+1],l2=key[10*foot+1];
    const float *home=motionFeet.data()+40*driveStart+10*slot;
    F3 h=vecAt(world.data()+12*thigh),center={home[0],home[1],home[2]};
    auto v=center-h;
    float flex=acosf(clamp((simd_length_squared(v)-l1*l1-l2*l2)/(2*l1*l2),-1.f,1.f))+q[1];
    if(!rear)flex=-flex;
    float swing=atan2f(-v.z,hypotf(v.x,v.y))+q[0];
    float roll=atan2f(v.x,-v.y)+side*q[2];
    float reach=sqrtf(l1*l1+l2*l2+2*l1*l2*cosf(flex));
    // Tilt the toes only when there is room beneath them. A conservative
    // envelope from the rest mesh keeps the ball of the foot clear.
    float height=h.y-reach*cosf(swing)*cosf(roll)-center.y;
    float pitch=q[3];
    float margin=max(0.f,height);
    if(pitch>0)pitch=min(pitch,margin/1.52f+max(0.f,margin-.85f)*.65f);
    else pitch=max(pitch,-margin/.92f);
    float upper=swing-atan2f(l2*sinf(flex),l1+l2*cosf(flex))+float(M_PI);
    auto rx=[](float t){return simd_matrix3x3(simd_quaternion(t,F3{1,0,0}));};
    auto plane=simd_matrix3x3(simd_quaternion(roll,F3{0,0,1}));
    auto a=simd_mul(plane,rx(upper)),b=simd_mul(plane,rx(upper+flex));
    F3 knee=h+a.columns[1]*l1,ankle=knee+b.columns[1]*l2;
    auto paw=simd_matrix3x3(simd_quaternion(home[3],home[4],home[5],home[6]));
    setJoint(thigh,h,a);setJoint(thigh+1,knee,b);
    setJoint(foot,simd_length_squared(q)==0?center:ankle,simd_mul(rx(pitch),paw));
}
// This mass distribution is a proxy for this particular body, including
// the groom. Test the centre against the diagonal from the front foot on
// the swinging side to the rear stance foot in the horizontal plane.
struct Support {
    float before=0,after=0,shift=0,height=0;
};
Support balance;
F3 massPoint()const {
    auto at=[&](int j){return vecAt(world.data()+12*j);};
    F3 c=.21f*at(1)+.18f*at(2)+.18f*at(3)+.085f*at(4)+.135f*at(5)+.01f*at(23);
    for(int j:feet)c+=.022f*at(j-2)+.018f*at(j-1)+.010f*at(j);
    return c;
}
float supportMargin(int side) const {
    F3 c=massPoint();
    F3 front=vecAt(world.data()+12*feet[side>0?0:1]);
    F3 rear=vecAt(world.data()+12*feet[side>0?3:2]);
    float t=(c.z-front.z)/(rear.z-front.z);
    return -side*(c.x-(front.x+t*(rear.x-front.x)));
}
void applyHind(float frame){
    balance={};
    auto s=currentSwing(frame);
    F4 q=s?jointOffset(*s,frame-s->beat):F4{};
    auto place=[&]{
        for(int side:{-1,1}){
            limbChain(side,s&&s->side==side?q:F4{});
            limbChain(side,F4{},false);
        }
    };
    place();
    if(!s || driveMode==3)return;
    const int side=s->side,slot=side>0?2:3;
    balance.height=world[12*feet[slot]+7]-motionFeet[40*driveStart+10*slot+1];
    // Blend from four supports into three. Body and upper limbs translate
    // together, elbows and knees are solved again with fixed paw targets.
    // Lateral gain accounts for the part of each leg left on the ground.
    balance.before=supportMargin(side);
    float deficit=.172f-balance.before;
    float load=1-expf(-max(0.f,balance.height)/.41f);
    balance.shift=-side*load*(deficit+hypotf(deficit,.022f))*.54f;
    for(int j=1;j<bones;j++){
        world[j*12+3]+=balance.shift;
        palette[j*12+3]+=balance.shift;
    }
    place();
    balance.after=supportMargin(side);
}
void motionPose(NSDictionary* clip,float* state){
    referencePose(clip,state);
    balance={};
    if(driveMode && clip[@"kicks"])applyHind(state[0]-driveStart+state[2]);
}


// Carry the very same neural signal into the anatomy and coat views.
// Fade to the support estimate as the contact constraint engages.
void applyRecruitment(float frame){
    const Swing *s=currentSwing(frame);
    if(!s)return;
    float u=frame-s->beat,f;
    int ix=stepAt(u,f),n=int(s->motor.size());
    float blend=freePhase(*s,u);
    for(int j=0;j<n;j++){
        int k=s->motor[j].path;
        auto &p=muscles[k];
        float a=driveMode==3?0.f:((1-f)*s->excitation[ix*n+j]+f*s->excitation[(ix+1)*n+j]);
        activation[k]+=blend*(a-activation[k]);
        float r=sqrtf(p.L/lengthAt(palette.data(),p));
        float strain=tanhf((r*fiberScale(a)/fiberScale(.12f)-1)*3.8f);
        float pump=p.radius*(.38f*strain+.34f*(a-.12f));
        bulge[k]+=blend*(pump-bulge[k]);
    }
}
