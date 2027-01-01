// Included inside Renderer. A path is a curve through three points on the
// existing rig. All simulation history is baked per clip to allow random seeks.
struct Site { int joint; F3 p; };
struct Path {
    Site a,b,c;
    int area,drive,side;
    float radius,width,reach,gain,L;
};
struct Ribbon { F4 a,b,c,style; };
struct Influence { int path; float weight; };
struct Link { int v,first,end; F3 normal; };
enum Drive { Open,Close,Blink,Ear,Face,Tongue,Neck,Extend,Flex,Inhale,Exhale,Wag,Core,
    Forward,Back,Brace,Abduct,Adduct,ElbowOut,ElbowIn,HipOut,HipIn,KneeOut,KneeIn,
    Push,Lift,Grip,Spread,Up,Down,In,Out,Unblink };
vector<Path> muscles;
NSArray *muscleNames;
vector<Influence> linkage;
vector<Link> skinLinks;
vector<float> signal,pressure,bulge,activation;
bool showInside=false,tissue=true;
int isolate=-1;
id<MTLBuffer> fibers;
id<MTLRenderPipelineState> fasciclePS,outlinePS,backdropPS;
static F3 transform(const float* mat,Site pt){
    auto a=mat+pt.joint*12;
    F3 q;
    for(int r=0;r<3;r++,a+=4)q[r]=a[0]*pt.p.x+a[1]*pt.p.y+a[2]*pt.p.z+a[3];
    return q;
}
#include "Neck.h"
// As excitation rises the contractile portion shortens and the compliant
// ends lengthen. Preserve the product of the belly length and cross-section.
static float bellyFraction(float a){return .86f-.176f*a;}
static float fiberScale(float a){return sqrtf(bellyFraction(0)/bellyFraction(a));}
static float lengthAt(const float* mat,const Path& f){
    F3 a,b,c;return fiberPath(mat,f,a,b,c);
}
void loadMuscles(){
    NSError *error=nil;
    NSData *packet=[NSData dataWithContentsOfFile:asset(@"Muscles.json")];
    check(packet!=nil,@"Missing muscle paths");
    NSDictionary *d=[NSJSONSerialization JSONObjectWithData:packet options:0 error:&error];
    check(d!=nil,error.description);
    check([[d[@"roles"] componentsJoinedByString:@" "] isEqual:@"open close blink ear face tongue neck extend flex inhale exhale wag core protract retract brace abduct adduct elbow_extend elbow_flex hip_extend hip_flex knee_extend knee_flex plantar dorsal grip spread gaze_up gaze_down gaze_in gaze_out unblink"],@"Drive map changed");
    check([[d[@"regions"] componentsJoinedByString:@" "] isEqual:@"head neck spine tail chest belly sling arm forearm manus hip thigh crus pes"],@"Region map changed");
    auto site=[&](NSArray* a){
        Site r={[a[0] intValue],{[a[1] floatValue],[a[2] floatValue],[a[3] floatValue]}};
        check(r.joint>0 && r.joint<bones,@"Bad muscle attachment");
        return r;
    };
    auto names=[NSMutableArray array];
    for(NSArray* m in d[@"paths"]){
        Path f={site(m[4]),site(m[5]),site(m[6]),[m[1] intValue],[m[2] intValue],[m[3] intValue],
            [m[7] floatValue],[m[8] floatValue],[m[9] floatValue],[m[10] floatValue]};
        f.L=simd_length(f.a.p-f.b.p)+simd_length(f.b.p-f.c.p);
        check(f.L>0 && f.radius>0 && f.reach>0,@"Degenerate muscle");
        muscles.push_back(f); [names addObject:m[0]];
    }
    muscleNames=[names copy];
    int size=(int)muscles.size();
    check(size>0 && !(size%2),@"Expected paired muscle paths");
    fibers=[gpu newBufferWithLength:sizeof(Ribbon)*(size+2*bones) options:MTLResourceStorageModeShared];
    signal.resize(total*size);pressure.resize(total*size);
    bulge.resize(size);activation.resize(size);
    // Cache a continuous compact field on the fur hull and its wisp cards.
    // Exclude rigid facial inserts, lids, teeth, floor contacts, and the
    // plume's free end. Never pull the opposite leg through the pelvis.
    int coatN=[doc[@"coat"] intValue],all=[doc[@"vertices"] intValue];
    for(int i=0;i<all;i++){
        auto p=raw.data()+14*i;
        F3 q=point(i);
        if((i>=coatN && i<solidCount)||q.y<.95f)continue;
        float fade=clamp((q.y-.95f)/1.1f,0.f,1.f);
        fade*=fade*(3-2*fade);
        if(q.z>5.8f){
            float r=clamp((8.12f-q.z)/1.33f,0.f,1.f);
            fade*=r*r*(3.f-2.f*r);
        }
        int limb=0;float primary=0;
        for(int h=0;h<4;h++)if(p[6+h]>primary){limb=int(p[10+h]);primary=p[6+h];}
        if(limb>=23 || fade<.001f)continue;
        bool onLeg=limb>=11;
        int begin=(int)linkage.size();
        float denom=.31f; F3 n={0,0,0};
        for(int k=0;k<size;k++){
            const Path& f=muscles[k];
            if(!f.gain || (f.area==3 && q.y<7.f) || (onLeg && (f.side*q.x<0 || f.area<6)))continue;
            F3 delta=q-f.b.p;
            float radius2=f.reach*f.reach;
            float r2=simd_length_squared(delta)/radius2;
            if(r2>=7.5f)continue;
            float w=expf(-.5f*r2)-.02352f;
            if(f.area>=6)w*=clamp(.53f+q.x*f.side*.62f,0.f,1.f);
            if(w<.004f)continue;
            w*=f.gain;
            n+=w*delta;denom+=w;
            linkage.push_back({k,w});
        }
        if(begin==(int)linkage.size())continue;
        for(int j=begin;j<linkage.size();j++)linkage[j].weight*=fade/denom;
        // Use a shared field direction rather than the normals of a wisp
        // quad. This also gives equal offsets on duplicate texture seams.
        F3 radial={q.x,(q.y-6.65f)*.65f,q.z*.29f};
        n+=radial*.13f;
        if(simd_length_squared(n)<1.e-9f)n=F3{0,1,0};
        skinLinks.push_back({i,begin,(int)linkage.size(),simd_normalize(n)});
    }
}
// Infer excitation from movement of a path, paw support, and local
// kinematics. No force data is available. Contraction precedes push-off.
void bakeMuscles(int start,int last,bool loop,const vector<float>& lengths,const vector<float>& jaw){
    int m=(int)muscles.size(), steps=loop?last:last+1;
    vector<float> inputs(steps*m*5),previous(m),result(2*m);
    auto timeIndex=[&](int j){return loop?(j+last)%last:clamp(j,0,last);};
    auto unit=[](float t){return clamp(t,0.f,1.f);};
    for(int j=0;j<steps;j++){
        int x=start+j, prev=timeIndex(j-1),next=timeIndex(j+1);
        float phase=j*6.283185307f/last;
        // Short, non-repeating transitions do not contain a whole breath.
        float cycles=last/(nativeFPS*2.9f);
        float breath=loop?sinf(phase*max(1.f,roundf(cycles))):sinf(phase*cycles);
        float g[8];bloodOK(portrait_look(gaze.data(),gaze.size(),x,x,0,g,8));
        for(int i=0;i<m;i++){
            const auto &f=muscles[i];
            float length=lengths[j*m+i];
            float rest=f.L;
            float velocity=(lengths[next*m+i]-lengths[prev*m+i])*(nativeFPS*.5f)/rest;
            float shorten=unit((rest-length)/rest*3.8f),pull=unit(-velocity*.46f);
            bool rear=f.area>=10;
            int foot=3*((f.side<0)+2*int(rear));
            const auto paw=[&](int index){return anchors.data()+12*(start+index)+foot;};
            float lift=unit((paw(j)[1]-1.15f)*1.35f);
            float ground=1-unit((paw(j)[1]-1.155f)*5.2f);
            float stride=(paw(next)[2]-paw(prev)[2])*.73f;
            float z=paw(j)[2]-(rear?-4.58f:4.22f);
            float forward=unit(stride+.13f*z),back=unit(-stride-.13f*z);
            float load=unit(.32f*ground+.56f*ground*(fabsf(stride)+effort[x]));
            float gx=g[f.side<0?0:4],gy=g[f.side<0?1:5],lid=g[f.side<0?2:6];
            float drive=0;
            switch(f.drive){
                case Open: case Tongue: drive=.80f*jaw[j]+.34f*unit((jaw[next]-jaw[prev])*2.f);break;
                case Close: drive=.81f*unit((jaw[prev]-jaw[next])*2.4f)+.13f*(1-jaw[j]);break;
                case Blink: drive=lid;break;
                case Unblink: drive=1-lid;break;
                case Up:drive=unit(gy*7);break;
                case Down:drive=unit(-gy*7);break;
                case In:drive=unit(-gx*5);break;
                case Out:drive=unit(gx*5);break;
                case Ear:drive=.34f*unit(fabsf(velocity));break;
                case Face:drive=.36f*effort[x]+.21f*lid+.46f*jaw[j];break;
                case Neck:drive=.22f*effort[x]+.15f*unit(fabsf(velocity));break;
                case Inhale:drive=.48f+.46f*breath;break;
                case Exhale:drive=.43f-.40f*breath+.37f*effort[x];break;
                case Extend: case Flex: case Core:drive=.08f+.43f*effort[x]+.12f*unit(fabsf(velocity));break;
                case Wag:drive=.53f*unit(fabsf(velocity));break;
                case Forward: case HipIn: drive=.79f*forward+.2f*lift;break;
                case Back: case HipOut: drive=.78f*back+.34f*load;break;
                case Brace:drive=.84f*load+.26f*unit(fabsf(stride));break;
                case Abduct: case Adduct:drive=.34f*load+.56f*unit((paw(j)[0]*f.side-(rear?1.84f:1.64f))*(f.drive==Abduct?2.f:-2.f));break;
                case ElbowOut: case KneeOut:drive=.66f*load+.49f*back;break;
                case ElbowIn: case KneeIn:drive=.61f*lift+.22f*forward;break;
                case Push:drive=.64f*back+.52f*load;break;
                case Lift: drive=.59f*lift+.24f*forward;break;
                case Grip: drive=.65f*load+.29f*ground;break;
                case Spread: drive=.67f*lift+.15f*forward;break;
            }
            float excite=unit(.02f+.74f*drive+.44f*shorten+.38f*pull);
            float *in=inputs.data()+5*(j*m+i);
            in[0]=rest;in[1]=length;in[2]=excite;
            in[3]=.014f+.033f*f.radius;in[4]=.041f+.072f*f.radius;
        }
    }
    for(int i=0;i<m;i++)previous[i]=inputs[i*5+2];
    // Settle an entire cycle until its seam agrees, then record one pass.
    auto cycle=[&](bool save){
        for(int j=0;j<steps;j++){
            const float *data=inputs.data()+5*m*j;
            bloodOK(muscle_step(data,5*m,previous.data(),m,1.f/nativeFPS,result.data(),result.size()));
            for(int i=0;i<m;i++){
                float a=result[2*i],r=result[2*i+1];
                previous[i]=a;
                if(save){
                    int k=(start+j)*m+i;signal[k]=a;
                    const Path &f=muscles[i];
                    // Compress the contractile portion, allow the compliant
                    // ends to take up slack, and smooth out extreme folds.
                    float strain=tanhf((r*fiberScale(a)/fiberScale(.12f)-1)*3.8f);
                    float pump=f.radius*(.38f*strain+.34f*(a-.12f));
                    if(f.drive==Inhale)pump+=.32f*(a-.39f);
                    if(f.drive==Exhale)pump-=.22f*(a-.35f);
                    pressure[k]=pump;
                }
            }
        }
    };
    if(loop){
        float err;
        do{
            auto before=previous;cycle(false);err=0;
            for(int i=0;i<m;i++)err=max(err,fabsf(before[i]-previous[i]));
        }while(err>1.e-6f);
    }
    cycle(true);
    if(loop)for(auto &v:{&pressure,&signal})
        copy_n(v->data()+start*m,m,v->data()+(start+last)*m);
}
void muscleSample(NSDictionary *clip,const float *state) {
    const int m=(int)muscles.size();
    int a=int(state[0]),b=int(state[1]),first=[clip[@"start"] intValue],n=[clip[@"frames"] intValue];
    bool loop=[clip[@"loop"] boolValue];
    int l=a>first?a-1:(loop?first+n-1:first);
    int r=b<first+n?b+1:(loop?first+1:first+n);
    auto sample=[&](const vector<float>& data,vector<float>& dst){
        const float *p=data.data();
        if(!state[2])copy_n(p+a*m,m,dst.data());
        else bloodOK(rig_curve_values(p+l*m,m,p+a*m,m,p+b*m,m,p+r*m,m,state[2],dst.data(),m));
    };
    sample(signal,activation);sample(pressure,bulge);
    if(driveMode && clip[@"kicks"])applyRecruitment(a-first+state[2]);
    if(!tissue)return;
    auto dst=(float*)mesh.contents;
    for(auto &link:skinLinks){
        float val=0;
        for(int k=link.first;k<link.end;k++){
            auto &w=linkage[k];val+=w.weight*bulge[w.path];
        }
        // Transform the rest-space displacement using each skin influence.
        auto p=raw.data()+14*link.v;
        F3 delta={0,0,0};
        for(int j=0;j<4;j++)if(p[6+j]>0){
            auto mat=palette.data()+12*int(p[10+j]);
            for(int r=0;r<3;r++,mat+=4)
                delta[r]+=p[6+j]*(link.normal.x*mat[0]+link.normal.y*mat[1]+link.normal.z*mat[2]);
        }
        float amount=.23f*tanhf(val*5.4f);
        float *v=dst+link.v*6;
        // Fade deformation where the coat rests on the floor (including
        // the low reach). Do not slide a contacting wisp sideways.
        float h=clamp((v[1]-.014f)/.36f,0.f,1.f);
        amount*=h*h*(3-2*h);
        for(int k=0;k<3;k++)v[k]+=amount*delta[k];
    }
}
int anatomyDraw(){
    int countLines=0;
    auto data=(Ribbon*)fibers.contents;
    for(int j=1;j<bones;j++){
        int parent=parents[j];
        if(parent<1 || j==7||j==9)continue;
        auto joint=[&](int index){auto p=world.data()+12*index;return F3{p[3],p[7],p[11]};};
        F3 a=joint(parent),b=joint(j);
        float r=j<5?.23f:j>=23?.087f:.126f;
        data[countLines++]={simd_make_float4(a,r),simd_make_float4((a+b)*.5f,1),simd_make_float4(b,-1),{0,0,0,0}};
    }
    for(int i=0;i<muscles.size();i++){
        if(isolate>=0 && i!=isolate)continue;
        const auto& f=muscles[i];
        F3 a,b,c;float len=fiberPath(palette.data(),f,a,b,c);
        float active=activation[i];

        float ratio=sqrtf(f.L/max(len,.01f*f.L));
        float r=f.radius*ratio*fiberScale(active);
        // A body-fixed transverse reference avoids flipping flattened
        // profiles when a leg passes through the vertical.
        auto M=palette.data()+12*f.b.joint;
        F3 v=simd_normalize(f.c.p-f.a.p+F3{0,.00001f,0});
        int t=fabs(v.x)>.8f?2:0;
        data[countLines++]={simd_make_float4(a,r),simd_make_float4(b,f.width),simd_make_float4(c,active),
            {M[t],M[t+4],M[t+8],bellyFraction(active)}};
    }
    return countLines;
}
