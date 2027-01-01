#pragma once
#import <Cocoa/Cocoa.h>
#import <MetalKit/MetalKit.h>
#import <AVFoundation/AVFoundation.h>
#include <simd/simd.h>
#include <algorithm>
#include <vector>
#include <random>
#include <cmath>
#include "portrait.h"
using namespace std;
using F3=simd_float3;
using F4=simd_float4;
static NSString* asset(NSString *name){
    NSString *base=NSProcessInfo.processInfo.environment[@"PORTRAIT_RESOURCES"];
    if(!base)base=NSBundle.mainBundle.resourcePath;
    return [base stringByAppendingPathComponent:name];
}
static void check(bool ok,NSString *msg){if(!ok){fprintf(stderr,"%s\n",msg.UTF8String);exit(2);}}
static void bloodOK(int n){
    int err=blood_last_trap_code();
    if(n!=1||err){fprintf(stderr,"Blood returned %d, trap %d %s\n",n,err,err?blood_last_trap_msg():"");exit(3);}
}
struct View {F4 right,up,eye,aim,motion,paws[4],face[3],gaze[2],lens,mouth[2],key,lightColor,sky,horizontal,vertical,weather,climate,catchment[15],water[15],pupil,seat[2],coatTint;};
struct Seed {uint32_t a,b,c;float x,y,len,phase,tone;};
// Optional film camera in the same world units as the skeleton.
struct CameraShot {F3 eye,target;float verticalFOV;};
struct Renderer{
    float nativeFPS;
    const CameraShot* shot=nullptr;
    id<MTLDevice> gpu;
    id<MTLCommandQueue> queue;
    id<MTLRenderPipelineState> floorPS,meshPS,fringePS,hairPS,lightPS,eyePS,browPS,cornerPS,whiskerPS,finishPS,furDepthPS,undersidePS;
    id<MTLBuffer> triangles,mesh,guide,texcoords,seeds,rest,pattern;
    id<MTLTexture> atlas,coatNorm,fringe,fringeNorm,depth,color,shadow,plate,zbuffer,underside;
    id<MTLDepthStencilState> depthMode,transparentDepth;
    id<MTLComputePipelineState> heightPS;
    id<MTLTexture> occluders;
    bool pawsCamera=false, portraitOnly=false;
    F4 coatTint{};
    NSDictionary *doc;
    NSArray *clips;
    int solidCount,solidFaces,shadowFaces,count,faces,bones,total,width=0,height=0;
    static constexpr int baseHairs=344000,pawHairs=28000,ruffHairs=22000,padHairs=18432;
    int samples=4, hairs=baseHairs+pawHairs+ruffHairs+padHairs;
    // Rank zero is included. Use the same cardinality for every consumer
    // when the last group is only partly populated.
    unsigned sampledHairs(unsigned step) const {
        return unsigned(hairs)/step + (unsigned(hairs)%step!=0u);
    }
    bool calibrate=false, optical=true, physics=true;
    vector<float> field,influences;
    uint padBegin=0,padEnd=0;
    float toeState[140]={};
    // Sample in the floor frame, including root translation and yaw. Use
    // a centred fit on immutable authored keys so seeking and looping
    // never depend on presentation FPS or on the previously drawn clip.
    static constexpr float gravity=9.81f*50.f; // 0.5 model units per cm
    static constexpr int supportRadius=4;
    vector<F3> centerAccel,kickAccel[3];
    F3 currentAccel{},supportTarget{};
    float normalWeight=0;
    F3 centerInWorld(int j)const{
        auto rot=simd_quaternion(float(root[j*2+1]*M_PI/180.),simd_make_float3(0,1,0));
        return simd_act(rot,massPoint())+simd_make_float3(0,0,root[2*j]);
    }
    void cacheSupport(const vector<F3>& track,bool loop,vector<F3>& output,int base){
        int n=int(track.size())-1;
        check(n>0,@"Short mass track");
        F3 travel=track[n]-track[0];
        auto at=[&](int j)->F3{
            if(j>=0 && j<=n)return track[j];
            if(loop){
                int cycle=int(floor(double(j)/n));
                return track[j-cycle*n]+float(cycle)*travel;
            }
            return j<0 ? track[0]+float(j)*(track[1]-track[0])
                       : track[n]+float(j-n)*(track[n]-track[n-1]);
        };
        for(int i=0;i<=n;i++){
            float points[(supportRadius*2+1)*3],a[3];
            for(int j=-supportRadius;j<=supportRadius;j++){
                F3 p=at(i+j);
                for(int k=0;k<3;k++)points[(j+supportRadius)*3+k]=p[k];
            }
            bloodOK(inertial_accel(points,sizeof(points)/sizeof(float),1.f/nativeFPS,a,3));
            output[base+i]={a[0],a[1],a[2]};
        }
    }
    void articulateFeet(NSDictionary *clip,const float *state){
        bool driven=driveMode && clip[@"kicks"];
        const auto& curve=driven?kickAccel[driveMode-1]:centerAccel;
        int bias=driven?driveStart:0;
        F3 a=curve[int(state[0])-bias],b=curve[int(state[1])-bias];
        auto undo=simd_quaternion(float(-state[4]*M_PI/180.),simd_make_float3(0,1,0));
        currentAccel=simd_act(undo,a+state[2]*(b-a));
        F3 point=massPoint();
        float center[]={point.x,point.y,point.z};
        float accel[]={currentAccel.x,currentAccel.y,currentAccel.z};
        float target[3]={};
        int rc=inertial_target(center,3,accel,3,gravity,target,3);
        check((rc==1 || rc==0) && !blood_last_trap_code(),@"Invalid inertial load");
        supportTarget={target[0],point.y,target[1]};
        bloodOK(portrait_toes(raw.data(),raw.size(),palette.data(),palette.size(),
                        (float*)mesh.contents,count*6,padBegin,(padEnd-padBegin)/20,target,3,toeState,140));
        normalWeight=0;
        for(int i=0;i<20;i++)if(toeState[7*i+4]>0){normalWeight=target[2];break;}
    }
    int feet[4];
    vector<int32_t> parents;
    vector<float> bind,keys,raw,root,world,palette;
    static constexpr int cols=81, rows=25, eyeSize=6*cols*rows*8;
    vector<float> gaze,effort;
    id<MTLBuffer> eyeMesh,eyeIndex,orbitVertices,orbitIndices;
    id<MTLRenderPipelineState> orbitPS;
    F4 sockets[2]={};
    struct SeatBinding {uint vertex;F3 offset;};
    vector<SeatBinding> seatBindings;
    void recessSkin(){
        float* fitted=(float*)mesh.contents;
        auto m=palette.data()+60;
        for(const auto& entry:seatBindings){
            auto p=fitted+entry.vertex*6;
            for(int j=0;j<3;j++)p[j]+=simd_dot(fromBuffer(m+4*j),entry.offset);
        }
    }
    void buildOrbits(){
        float shapes[10];
        bloodOK(portrait_seats(shapes,10));
        constexpr uint nx=80,ny=41,points=nx*ny;
        // Skinned cranial surface behind the brows. Keep the authored
        // rest data and follicle distribution unchanged, move skin with
        // its roots after skinning. Exclude the moving muzzle and fringe.
        for(uint i=0;i<solidCount;i++){
            if(uv[2*i+1]<.5f || raw[14*i+10]!=5)continue;
            F3 p=point(i)-F3{0,9.9f,5.335f};
            float side=p.x<0?-1.f:1.f;
            float x=fabsf(p.x)-1.001f, y=p.y*.9781476f-p.z*.2079117f-.088f;
            float z=p.y*.2079117f+p.z*.9781476f-3.124f;
            if(z<-.48f || fabsf(y)>.91f || fabsf(x)>.88f)continue;
            const auto* eye=shapes+(side>0?5:0);
            float r=hypotf(x/eye[0],y/eye[1])/eye[3];
            float mask=clamp((1.35f-r)/.93f,0.f,1.f);
            float depth=mask*mask*(3-2*mask)*.166f;
            F3 inward={-.253f*side,-.310617f,-.95632f};
            if(depth>0)seatBindings.push_back({i,simd_normalize(inward)*depth});
        }
        check(!seatBindings.empty(),@"No skin bound to sockets");
        vector<float> surface(12*points);
        vector<F4> data;
        vector<uint32_t> ids;
        for(int i=0;i<2;i++){
            auto s=shapes+5*i;
            sockets[i]={s[0],s[1],s[2],s[4]};
            bloodOK(orbit_mesh(s,5,nx,ny,surface.data(),surface.size()));
            for(int layer=0;layer<2;layer++){
                addRings(ids,nx,ny,uint(data.size()/2),layer==0?3:5);
                for(uint j=0;j<points;j++){
                    auto p=surface.data()+6*(j+layer*points);
                    data.push_back(F4{p[0],p[1],p[2]-s[4],i?1.f:-1.f});
                    data.push_back(F4{p[3],p[4],p[5],float(layer)});
                }
            }
        }
        // A cranial vault, bridge, paired supraorbital and zygomatic
        // buttresses. These are anatomical proxies, not a scan. Their
        // common cross sections are generated by Blood and rigged to
        // the same head space as the lids. They only appear in anatomy.
        auto support=[&](F3 center,F3 radii,float slope){
            const float shape[]={radii.x,radii.y,radii.z,1.001f,0};
            bloodOK(orbit_mesh(shape,5,nx,ny,surface.data(),surface.size()));
            addRings(ids,nx,ny,uint(data.size()/2),3);
            auto basis=[&](F3 q){
                q=wetRotate(q,slope);
                return F3{q.x,.9781476f*q.y+.2079117f*q.z,-.2079117f*q.y+.9781476f*q.z};
            };
            F3 o=F3{0,9.9f,5.335f}+F3{center.x,.9781476f*center.y+.2079117f*center.z,
                                        -.2079117f*center.y+.9781476f*center.z};
            for(uint j=0;j<points;j++){
                auto p=surface.data()+6*j;
                data.push_back(simd_make_float4(o+basis(fromBuffer(p)),0.f));
                data.push_back(simd_make_float4(basis(fromBuffer(p+3)),2.f));
            }
        };
        support(F3{0,.36f,.24f},F3{1.97f,1.81f,1.94f},0);
        support(F3{0,-.13f,2.25f},F3{.29f,.46f,1.08f},0);
        for(float sign:{-1.f,1.f}){
            support(F3{.92f,.72f,2.05f},F3{.49f,.24f,1.02f},.085f*sign);
            support(F3{1.54f,-.26f,1.66f},F3{.28f,.26f,1.14f},-.17f*sign);
        }
        orbitVertices=[gpu newBufferWithBytes:data.data() length:data.size()*sizeof(F4) options:MTLResourceStorageModeShared];
        orbitIndices=[gpu newBufferWithBytes:ids.data() length:ids.size()*sizeof(uint32_t) options:MTLResourceStorageModeShared];
        check(orbitVertices && orbitIndices,@"Missing orbital surfaces");
    }
    vector<float> uv;
    vector<uint32_t> idx;
    template<typename T> void read(FILE* f,vector<T>& arr,size_t n){
        arr.resize(n);check(fread(arr.data(),sizeof(T),n,f)==n,@"Invalid packed mesh");
    }
    F3 point(unsigned i) const{
        return F3{raw[14*i],raw[14*i+1],raw[14*i+2]};
    }
    id<MTLBuffer> lag,tipLag;
    int light=0;
    float sensor[3][7]={};
    // An offline exposure. Live draws do not allocate a history surface.
    uint32_t opticalSamples=1, pupilIndex=0;
    float pupilRadius=.43f;
    id<MTLComputePipelineState> sumPS;
    id<MTLBuffer> exposureSum;
    id<MTLTexture> exposed;
    void prepareCamera(){
        // Linear exposure, RGB white balance, two grey anchors, toe slope.
        const float settings[3][9]={
            {1.f,1.01f,1.0f,.987f,.18f,.16f,1.f,.69f,.58f},
            {1.12f,.937f,1.0f,1.075f,.18f,.16f,1.f,.69f,.58f},
            {1.27f,1.046f,1.012f,1.f,.18f,.16f,1.f,.69f,.58f}
        };
        for(int i=0;i<3;i++){
            bloodOK(photometry_fit(settings[i],9,sensor[i],6));
            sensor[i][6]=.028f;
        }
    }
    bool shadows=true, strandShadows=true, focusTarget=false;
    vector<float> leverWeights,roots,flex,plume,anchors,fast,slow,dragCurve,drag;
    // Precompute the three response palettes, not per-frame geometry. A seek
    // samples exactly the same state as continuous playback, even on a loop.
    void dynamics(){
        lag=[gpu newBufferWithLength:solidCount*24 options:MTLResourceStorageModeShared];
        tipLag=[gpu newBufferWithLength:solidCount*24 options:MTLResourceStorageModeShared];
        // The same transform acts on the follicle and a unit lever.
        // Their difference keeps rotation even at a stationary pivot.
        roots.resize(solidCount*8);leverWeights.resize(solidCount*16);
        for(int i=0;i<solidCount;i++){
            F3 axis=fromBuffer(field.data()+6*i);
            float norm=simd_length(axis);
            if(norm>1e-6f)axis/=norm;
            for(int end=0;end<2;end++){
                int k=2*i+end;
                copy_n(influences.data()+i*8,8,leverWeights.data()+k*8);
                for(int j=0;j<3;j++)roots[4*k+j]=raw[i*14+j]+end*axis[j];
                roots[4*k+3]=0.f;
            }
        }
        const size_t w=12*bones;
        centerAccel.resize(total);
        freeLoad.resize(total);
        dragCurve.resize(total*w);flex.resize(total*w);plume.resize(total*w);anchors.resize(total*12);
        for(NSDictionary* clip in clips){
            int start=[clip[@"start"] intValue],n=[clip[@"frames"] intValue];
            bool loop=[clip[@"loop"] boolValue];
            vector<F3> massKeys(n+1);
            vector<float> bases((n+1)*w),lengths((n+1)*muscles.size()),jaw(n+1);
            for(int i=0;i<=n;i++){
                int j=i+start;
                bloodOK(rig_pose(parents.data(),parents.size(),bind.data(),bind.size(),keys.data(),keys.size(),
                    j,j,0,world.data(),world.size(),palette.data(),palette.size()));
                for(int l=0;l<4;l++)for(int axis=0;axis<3;axis++)
                    anchors[j*12+l*3+axis]=world[12*feet[l]+axis*4+3];
                cacheMotion(j);
                massKeys[i]=centerInWorld(j);
                F3 tip={0,8.81f,9.49f};
                jaw[i]=clamp(simd_length(transform(palette.data(),{6,tip})-transform(palette.data(),{5,tip}))/.82f,0.f,1.f);
                for(int k=0;k<muscles.size();k++)
                    lengths[i*muscles.size()+k]=lengthAt(palette.data(),muscles[k]);
                float *dst=bases.data()+i*w;
                float yaw=root[2*j+1]*M_PI/180, sn=sinf(yaw), cs=cosf(yaw);
                for(int k=0;k<bones;k++)for(int c=0;c<4;c++){
                    int a=12*k+c;
                    dst[a]=cs*palette[a]+sn*palette[a+8];
                    dst[a+4]=palette[a+4];
                    // Remove constant forward speed on repeating gaits.
                    dst[a+8]=cs*palette[a+8]-sn*palette[a]+(c==3&&!loop?root[2*j]:0.f);
                }
            }
            // A held soft tip follows the gravity projected onto its
            // local transverse axis. Root yaw and the jaw hinge keep that axis.
            vector<float> load(n+1);
            for(int i=0;i<=n;i++)load[i]=clamp(-bases[i*w+6*12+4],-1.f,1.f);
            if(loop)load[n]=load[0];
            bloodOK(loadlag_sample(load.data(),load.size(),1.f/nativeFPS,5.8f,.64f,loop,
                                  freeLoad.data()+start,load.size()));
            auto bake=[&](float *begin,float hz,float damping){
                if(hz==0.f){
                    // Periodic matrices can differ slightly at the closing
                    // key. Match the first transform after validating the seam.
                    if(loop)for(size_t j=0;j<w;j++){
                        check(fabsf(bases[n*w+j]-bases[j])<.0002f,@"Unclosed coat loop");
                        bases[n*w+j]=bases[j];
                    }
                    bloodOK(canopy_drag(bases.data(),bases.size(),w,1.f/nativeFPS,damping,loop,begin,bases.size()));
                }else bloodOK(groom_spring(bases.data(),bases.size(),w,1.f/nativeFPS,hz,damping,loop,begin,bases.size()));
                for(int i=0;i<=n;i++){
                    // Rotate the displacement back to local axes. The vertex
                    // stage applies the controller's yaw once to the whole strand.
                    float yaw=root[2*(start+i)+1]*M_PI/180, sn=sinf(yaw), cs=cosf(yaw);
                    float u=loop?1.f:clamp((n-i)/5.f,0.f,1.f);
                    float fade=u*u*(3-2*u);
                    float *b=begin+i*w;
                    for(int k=0;k<bones;k++)for(int c=0;c<4;c++){
                        int j=12*k+c;
                        float x=b[j],z=b[j+8];
                        b[j]=(cs*x-sn*z)*fade;b[j+4]*=fade;b[j+8]=(sn*x+cs*z)*fade;
                    }
                }
            };
            cacheSupport(massKeys,loop,centerAccel,start);
            bakeMuscles(start,n,loop,lengths,jaw);
            bakeAirway(clip,start,n,loop);
            bake(flex.data()+start*w,6.3f,.68f);bake(plume.data()+start*w,3.25f,.47f);
            bake(dragCurve.data()+start*w,0.f,.019f);
            if(clip[@"kicks"]){
                prepareSweeps(clip);
                int saved=driveMode;
                for(driveMode=1;driveMode<=3;driveMode++){
                    // This action is stationary. Re-evaluate strand inertia
                    // for the driven limb rather than reusing the old kick.
                    for(int i=0;i<=n;i++){
                        int j=start+i;
                        check(!root[2*j]&&!root[2*j+1],@"Moving ground in hind drive");
                        bloodOK(rig_pose(parents.data(),parents.size(),bind.data(),bind.size(),keys.data(),keys.size(),
                            j,j,0,world.data(),world.size(),palette.data(),palette.size()));
                        applyHind(float(i));
                        massKeys[i]=centerInWorld(j);
                        copy_n(palette.data(),w,bases.data()+w*i);
                    }
                    kickAccel[driveMode-1].resize(n+1);
                    cacheSupport(massKeys,loop,kickAccel[driveMode-1],0);
                    auto& d=response[driveMode-1];
                    d.quick.resize(bases.size());d.slow.resize(bases.size());d.drag.resize(bases.size());
                    bake(d.quick.data(),6.3f,.68f);bake(d.slow.data(),3.25f,.47f);bake(d.drag.data(),0.f,.019f);
                }
                driveMode=saved;
            }
        }
    }
    void updateLag(int a,int b,float mix){
        size_t w=bones*12;
        fast.resize(w);slow.resize(w);drag.resize(w);
        bool active=driveMode && a>=driveStart && b<=driveEnd;
        const auto& quick=active?response[driveMode-1].quick:flex;
        const auto& viscous=active?response[driveMode-1].drag:dragCurve;
        const auto& plumeCurve=active?response[driveMode-1].slow:plume;
        if(active){a-=driveStart;b-=driveStart;}
        for(size_t j=0;j<w;j++){
            drag[j]=viscous[a*w+j]+(viscous[b*w+j]-viscous[a*w+j])*mix;
            fast[j]=quick[a*w+j]+(quick[b*w+j]-quick[a*w+j])*mix;
            slow[j]=plumeCurve[a*w+j]+(plumeCurve[b*w+j]-plumeCurve[a*w+j])*mix;
        }
        bloodOK(groom_offsets(leverWeights.data(),leverWeights.size(),roots.data(),roots.size(),fast.data(),w,
                              fast.data(),w,(float*)lag.contents,solidCount*6));
        bloodOK(groom_offsets(leverWeights.data(),leverWeights.size(),roots.data(),roots.size(),slow.data(),w,
                              slow.data(),w,(float*)tipLag.contents,solidCount*6));
    }
    void seedCoat(){
        field.resize(6*solidCount);
        influences.resize(8*solidCount);
        for(int i=0;i<solidCount;i++)copy_n(raw.data()+14*i+6,8,influences.data()+8*i);
        bloodOK(portrait_coat(raw.data(),solidCount*14,uv.data(),solidCount*2,[doc[@"coat"] intValue],field.data(),field.size()));
        guide=[gpu newBufferWithBytes:field.data() length:field.size()*4 options:MTLResourceStorageModeShared];
        mt19937 gen(1388);uniform_real_distribution<float> rng(0,1);
        vector<float> areas,pawAreas,ruffAreas,padAreas;
        for(int i=0;i<solidFaces && idx[i*3]<solidCount;i++){
            uint a=idx[i*3],b=idx[i*3+1],c=idx[i*3+2];
            float area=simd_length(simd_cross(point(a)-point(b),point(a)-point(c)));
            auto zone=field[6*a+5];
            float factor=(zone==2?.74f:zone==3?1.32f:zone==4?3.4f:zone==5?6.3f:1.f);
            F3 p=point(a);
            if(p.y>7.7 && p.z>5.85)factor*=5.35f;
            areas.push_back(zone==0?0.f:area*factor);
            // Retain the existing root distribution on the head and trunk.
            // A second draw from the same surface adds short, finer fleece
            // only on the feet and lower legs. Bare pad geometry is excluded.
            F3 centre=(p+point(b)+point(c))/3.f;
            float y=centre.y;
            // The underside of the skull becomes exposed during a bark.
            // Add roots on both sides of the neck seam without reseeding
            // the other two populations or changing their rest positions.
            float ruff=clamp((centre.z-3.95f)/1.47f,0.f,1.f)
                      *clamp((y-4.85f)/1.31f,0.f,1.f)
                      *clamp((8.50f-y)/1.04f,0.f,1.f)
                      *clamp((3.26f-fabsf(centre.x))/1.80f,0.f,1.f);
            // Use the actual muzzle and chin triangles, never the adjacent
            // nose, lips or teeth. Feather the distribution into the cheeks.
            auto muzzlePatch=[&](uint j){
                float u=uv[2*j];
                if(uv[2*j+1]>=.125f)return 0;
                return u>.375f && u<.5f ? 1 : u>.625f && u<.6875f ? 2 : 0;
            };
            int patch=muzzlePatch(a);
            float prob=0;
            if(zone==4 && patch && muzzlePatch(b)==patch && muzzlePatch(c)==patch){
                float h=.9781476f*(centre.y-9.9f)-.2079117f*(centre.z-5.335f);
                float ax=fabsf(centre.x);
                float side=clamp((1.38f-ax)/.72f,0.f,1.f);
                float edge=patch==1?clamp((h+1.375f)/.148f,0.f,1.f)*clamp((.016f-h)/.54f,0.f,1.f)
                                   :.56f*clamp((-1.42f-h)/.22f,0.f,1.f);
                prob=area*edge*side*clamp((centre.z-7.83f)/.94f,0.f,1.f);
            }
            padAreas.push_back(prob);
            ruffAreas.push_back(zone==1 ? area*ruff*ruff : 0.f);
            pawAreas.push_back(zone==3?area*clamp((2.4f-y)/1.4f,0.f,1.f)*clamp((y-.03f)*8.f,0.f,1.f):0.f);
        }
        // Retain the root budget on a head-only rig. Never feed an empty
        // probability distribution to the sampler when a patch is absent.
        auto populated=[](const vector<float>& v){
            return any_of(v.begin(),v.end(),[](float x){return x>0;});
        };
        check(populated(areas),@"Empty coat");
        if(!populated(pawAreas))pawAreas=areas;
        if(!populated(ruffAreas))ruffAreas=areas;
        discrete_distribution<> face(areas.begin(),areas.end()),paw(pawAreas.begin(),pawAreas.end());
        discrete_distribution<> ruff(ruffAreas.begin(),ruffAreas.end());
        check(*max_element(padAreas.begin(),padAreas.end())>0,@"Missing muzzle patches");
        discrete_distribution<> pad(padAreas.begin(),padAreas.end());
        vector<Seed> bank;bank.reserve(hairs);
        vector<float> coords(4*hairs);
        for(int i=0;i<hairs;i++){
            bool down=i>=hairs-padHairs;
            unsigned tri=(down?pad(gen):i<baseHairs+(portraitOnly?pawHairs:0)?face(gen):i<baseHairs+pawHairs?paw(gen):ruff(gen))*3;
            float x=rng(gen),y=rng(gen);if(x+y>1){x=1-x;y=1-y;}
            float len=.37f+.72f*rng(gen)+.48f*powf(rng(gen),8);
            // An extra revolution tags down without changing the original
            // 32-byte record or consuming random numbers in older populations.
            float phase=rng(gen)*6.283185f,tone=.77f+.41f*rng(gen);
            if(down){
                len=.34f+.51f*len;
                phase+=6.2831855f;
                F3 p=point(idx[tri])*x+point(idx[tri+1])*y+point(idx[tri+2])*(1.f-x-y);
                if(uv[2*idx[tri]]<.5f){
                    float nearRoot=1.f;
                    F3 local={p.x,.9781476f*(p.y-9.9f)-.2079117f*(p.z-5.335f),0};
                    for(int j=0;j<24;j++){
                        F3 d=local-whiskerTarget(j);
                        nearRoot=min(nearRoot,d.x*d.x+.84f*d.y*d.y);
                    }
                    tone*=1.f-.53f*expf(-nearRoot/.00165f);
                }
            }
            bank.push_back({idx[tri],idx[tri+1],idx[tri+2],x,y,len,phase,tone});
        }
        // Put roots on the same patch next to each other. Adjacent instances
        // can then reuse skinned vertices, lag and guide vectors on the GPU.
        // Random attributes are already assigned and travel with their root.
        auto order=[](const Seed& a,const Seed& b){return a.a<b.a;};
        stable_sort(bank.begin(),bank.end()-padHairs,order);
        stable_sort(bank.end()-padHairs,bank.end(),order);
        for(int i=0;i<hairs;i++){
            const auto& f=bank[i];
            F3 p=point(f.a)*f.x+point(f.b)*f.y+point(f.c)*(1-f.x-f.y);
            float zone=field[6*f.a+5];
            float rate=zone>=4?4.65f:zone==3?1.92f:zone==2?.82f:1.07f;
            if(zone==1)rate+=1.78f*clamp((p.z-5.5f)*.42f,0.f,1.f)*clamp((p.y-7.5f)*.66f,0.f,1.f);
            for(int j=0;j<3;j++)coords[i*4+j]=p[j];
            coords[i*4+3]=rate;
        }
        pattern=[gpu newBufferWithLength:coords.size()*4 options:MTLResourceStorageModeShared];
        bloodOK(groom_field(coords.data(),coords.size(),(float*)pattern.contents,coords.size()));
        seeds=[gpu newBufferWithBytes:bank.data() length:sizeof(Seed)*hairs options:MTLResourceStorageModeShared];
        prepareTufts(bank,coords);
    }
    id<MTLTexture> target(int w,int h,MTLPixelFormat fmt,int ms,bool sample=false){
        auto d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fmt width:w height:h mipmapped:NO];
        d.storageMode=MTLStorageModePrivate;
        d.usage=MTLTextureUsageRenderTarget|(sample?MTLTextureUsageShaderRead:MTLTextureUsageUnknown);
        if(ms>1){d.textureType=MTLTextureType2DMultisample;d.sampleCount=ms;}
        return [gpu newTextureWithDescriptor:d];
    }
    // Periodic rings have no duplicate longitude. Omit one degenerate
    // triangle at each pole. The two masks use the reserved nose tile.
    void addRings(vector<uint32_t>& dst,uint sides,uint rows,uint first,uint flags){
        size_t start=dst.size(),n=3*sides*(2*(rows-1)-(flags&1)-((flags>>1)&1));
        dst.resize(start+n);
        bloodOK(rings_indices(sides,rows,first,flags,dst.data()+start,n));
    }
    void nose(vector<uint32_t>& visible){
        constexpr uint sides=160,rings=65,n=sides*rings;
        const uint first=count;
        count+=n;
        raw.resize(14*count);uv.resize(2*count);
        bloodOK(portrait_nose(sides,rings,raw.data()+14*first,14*n,uv.data()+2*first,2*n));
        prepareNose(first,sides,rings);
        addRings(visible,sides,rings,first,3);
    }
    void cushions(vector<uint32_t>& visible){
        constexpr uint sides=32,rings=11,n=20*sides*rings;
        for(int i=0;i<4;i++){
            // The GLB names are listed L/R in 'feet' but the native layout
            // of the additional surfaces follows the R/L order in the GLB.
            check(feet[i^1]==13+3*i,@"Changed pad joint order");
        }
        padBegin=count;
        count+=n;padEnd=count;
        raw.resize(14*count);uv.resize(2*count);
        bloodOK(portrait_pads(sides,rings,raw.data()+14*padBegin,14*n,uv.data()+2*padBegin,2*n));
        for(uint i=0;i<20;i++)addRings(visible,sides,rings,padBegin+i*rings*sides,1+4*((i/5)%2==0));
    }
    // Keep the verified GLB packet intact. The procedural crowns use the
    // same rig_skin pass as the face, after the last authored vertex.
    void teeth(vector<uint32_t>& visible){
        check([doc[@"joints"][5] isEqual:@"head"] && [doc[@"joints"][6] isEqual:@"jaw"],@"Unknown jaw binding");
        constexpr uint sides=12, rows=8, n=20*sides*rows;
        uint start=count;
        count+=n;
        raw.resize(14*count);uv.resize(2*count);
        bloodOK(portrait_dentition(sides,rows,raw.data()+14*start,14*n,uv.data()+2*start,2*n));
        for(uint i=0;i<20;i++)addRings(visible,sides,rows,start+i*rows*sides,2+4*(i>=10));
    }
    #include "Motion.h"
    #include "Muscles.h"
    #include "Drive.h"
    #include "Airway.h"
    #include "Particles.h"
    #include "Coat.h"
    #include "Rain.h"
    #include "Trim.h"
    #include "Muzzle.h"
    #include "Ears.h"
    #include "Flex.h"
    #include "Cheek.h"
    #include "Transfer.h"
    explicit Renderer(float fps=30.f):nativeFPS(fps){
        prepareCamera();
        gpu=MTLCreateSystemDefaultDevice();check(gpu!=nil,@"Metal GPU unavailable");
        queue=[gpu newCommandQueue];
        NSError *err=nil;
        NSData *data=[NSData dataWithContentsOfFile:asset(@"Clips.json")];check(data!=nil,@"Missing model manifest");
        doc=[NSJSONSerialization JSONObjectWithData:data options:0 error:&err];check(doc!=nil,err.description);
        portraitOnly=[doc[@"portraitOnly"] boolValue];
        if(NSArray *t=doc[@"coatTint"]){
            check(t.count==3,@"Expected linear coat RGB");
            for(int j=0;j<3;j++){
                float channel=[t[j] floatValue];
                check(channel>=0 && channel<=1,@"Invalid linear reflectance");
                coatTint[j]=channel;
            }
            coatTint.w=1;
        }
        clips=doc[@"clips"];count=[doc[@"vertices"] intValue];faces=[doc[@"triangles"] intValue];
        bones=(int)[doc[@"joints"] count];total=[doc[@"frames"] intValue];
        effort.assign(total,0.f);
        for(NSDictionary* c in clips)if(c[@"kicks"]){
            NSArray* curve=c[@"effort"];
            int offset=[c[@"start"] intValue],len=[c[@"frames"] intValue]+1;
            check(curve.count==len && offset>=0 && offset+len<=total,@"Missing growl curve");
            for(int i=0;i<len;i++)effort[offset+i]=[curve[i] floatValue];
        }
        int n=0;
        for(NSString *key in @[@"Fore.L.paw",@"Fore.R.paw",@"Hind.L.paw",@"Hind.R.paw"]){
            NSUInteger ix=[doc[@"joints"] indexOfObject:key];check(ix!=NSNotFound,@"No paw joint");feet[n++]=(int)ix;
        }
        FILE* file=fopen(asset(@"Portrait.bin").fileSystemRepresentation,"rb");check(file,@"No mesh data");
        read(file,parents,bones);read(file,bind,bones*12);read(file,raw,count*14);read(file,uv,count*2);read(file,idx,faces*3);
        read(file,keys,total*bones*10);read(file,root,total*2);check([doc[@"gazeStride"] intValue]==8,@"Unexpected eye track");read(file,gaze,total*8);fclose(file);
        // Discard old painted lenses and the two rigid lid shells from both passes.
        solidCount=[doc[@"coat"] intValue]+[doc[@"parts"][@"Face"] intValue];
        check(solidCount>0&&solidCount<=count,@"Invalid solid/fringe layout");
        if(!portraitOnly){trim();shapePinnae();}
        bindFlex();
        vector<uint32_t> visible,cards;
        for(int i=0;i<faces;i++){
            if(idx[i*3]>=solidCount){
                cards.insert(cards.end(),idx.data()+i*3,idx.data()+i*3+3);continue;
            }
            if(portraitOnly){visible.insert(visible.end(),idx.data()+i*3,idx.data()+i*3+3);continue;}
            unsigned k=2*idx[i*3];float x=uv[k],y=uv[k+1];
            if(replacedMuzzle(x,y,point(idx[i*3])))continue;
            if(x>.25f && x<.375f && y>.125f && y<.25f)continue; // replaced by the curved nasal surface
            if(x>.875f && y>.125f && y<.25f)continue; // replace the eight original dots
            if(x>.75f && (y<.125f || (y>.25f&&y<.50f)))continue;
            // v4 contains a second solid rim over each original lens, two
            // nostril dots and a separate wire marking the philtrum. Replace
            // these overlays with the moving lids and the nose material.
            if(y>.125f&&y<.25f&&x>.5f&&x<.625f){
                F3 p=point(idx[i*3]);
                if(p.y>9.64f)continue;
            }
            if(y>.125f&&y<.25f&&x>.375f&&x<.5f){
                bool wire=true;
                for(int j=0;j<3;j++)wire &= fabs(point(idx[i*3+j]).x)<.04f;
                if(wire)continue;
            }
            visible.insert(visible.end(),idx.data()+i*3,idx.data()+i*3+3);
        }
        nose(visible);
        if(!portraitOnly)cushions(visible);
        muzzle(visible);
        shadowFaces=int(visible.size()/3);
        teeth(visible);
        solidFaces=int(visible.size()/3);
        visible.insert(visible.end(),cards.begin(),cards.end());
        idx.swap(visible);faces=(int)idx.size()/3;
        vector<uint32_t> grid;
        for(uint part=0;part<6;part++)for(uint y=0;y<rows-1;y++)for(uint x=0;x<cols-1;x++){
            uint a=(part*rows+y)*cols+x;
            grid.insert(grid.end(),{a,a+1,a+cols,a+cols,a+1,a+cols+1});
        }
        buildOrbits();
        eyeMesh=[gpu newBufferWithLength:eyeSize*4 options:MTLResourceStorageModeShared];
        eyeIndex=[gpu newBufferWithBytes:grid.data() length:grid.size()*4 options:MTLResourceStorageModeShared];
        world.resize(12*bones);palette.resize(world.size());
        mesh=[gpu newBufferWithLength:count*24 options:MTLResourceStorageModeShared];
        triangles=[gpu newBufferWithBytes:idx.data() length:idx.size()*4 options:MTLResourceStorageModeShared];
        texcoords=[gpu newBufferWithBytes:uv.data() length:uv.size()*4 options:MTLResourceStorageModeShared];
        rest=[gpu newBufferWithBytes:raw.data() length:raw.size()*4 options:MTLResourceStorageModeShared];
        seedCoat();bindMantle();loadMuscles();dynamics();bindCheeks();
        MTKTextureLoader *loader=[[MTKTextureLoader alloc] initWithDevice:gpu];
        auto texture=[&](NSString *name,bool srgb) {
            NSError *problem=nil;
            auto t=[loader newTextureWithContentsOfURL:[NSURL fileURLWithPath:asset(name)]
                options:@{MTKTextureLoaderOptionSRGB:@(srgb),MTKTextureLoaderOptionGenerateMipmaps:@YES} error:&problem];
            check(t!=nil,problem.description);return t;
        };
        atlas=texture(@"CoatColor.png",true);coatNorm=texture(@"CoatNormal.png",false);
        fringe=texture(@"FringeColor.png",true);fringeNorm=texture(@"FringeNormal.png",false);
        NSString *source=[NSString stringWithContentsOfFile:asset(@"Fur.metal") encoding:NSUTF8StringEncoding error:&err];
        check(source!=nil,err.description);
        id<MTLLibrary> lib=[gpu newLibraryWithSource:source options:nil error:&err];check(lib!=nil,err.description);
        auto pipeline=[&](NSString *vert,NSString *frag){
            MTLRenderPipelineDescriptor *d=[MTLRenderPipelineDescriptor new];d.vertexFunction=[lib newFunctionWithName:vert];
            d.depthAttachmentPixelFormat=MTLPixelFormatDepth32Float;d.label=vert;
            if(frag){d.fragmentFunction=[lib newFunctionWithName:frag];d.rasterSampleCount=samples;d.colorAttachments[0].pixelFormat=MTLPixelFormatRGBA16Float;}
            if([frag isEqual:@"fringeColor"])d.alphaToCoverageEnabled=YES;
            if([frag isEqual:@"vibrissa"]||[frag isEqual:@"eyebrow"]){
                auto a=d.colorAttachments[0];
                a.blendingEnabled=YES;
                a.sourceRGBBlendFactor=MTLBlendFactorSourceAlpha;
                a.destinationRGBBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
                a.sourceAlphaBlendFactor=MTLBlendFactorZero;
                a.destinationAlphaBlendFactor=MTLBlendFactorOne;
            }
            NSError *problem=nil;
            auto p=[gpu newRenderPipelineStateWithDescriptor:d error:&problem];check(p!=nil,problem.description);return p;
        };
        {
            auto d=[MTLRenderPipelineDescriptor new];
            d.vertexFunction=[lib newFunctionWithName:@"background"];
            d.fragmentFunction=[lib newFunctionWithName:@"lensResolve"];
            d.colorAttachments[0].pixelFormat=MTLPixelFormatBGRA8Unorm_sRGB;
            finishPS=[gpu newRenderPipelineStateWithDescriptor:d error:&err];check(finishPS!=nil,err.description);
        }
        fasciclePS=pipeline(@"fiberPatch",@"fiberInk");
        outlinePS=pipeline(@"shellVertex",@"shellColor");
        backdropPS=pipeline(@"background",@"atlasBack");
        orbitPS=pipeline(@"orbitVertex",@"orbitInk");
        whiskerPS=pipeline(@"whiskers",@"vibrissa");browPS=pipeline(@"brows",@"eyebrow");cornerPS=pipeline(@"cornerDown",@"eyebrow");eyePS=pipeline(@"cornea",@"ocular");floorPS=pipeline(@"background",@"studio");meshPS=pipeline(@"body",@"surface");
        fringePS=pipeline(@"body",@"fringeColor");hairPS=pipeline(@"hair",@"strands");lightPS=pipeline(@"lightVertex",nil);
        MTLDepthStencilDescriptor *z=[MTLDepthStencilDescriptor new];
        z.depthCompareFunction=MTLCompareFunctionLess;z.depthWriteEnabled=YES;depthMode=[gpu newDepthStencilStateWithDescriptor:z];
        // Lashes, whiskers and lip down use the opaque depth buffer even
        // when there are no clips that allocate particles.
        z.depthWriteEnabled=NO;
        transparentDepth=[gpu newDepthStencilStateWithDescriptor:z];
        check(depthMode && transparentDepth,@"Cannot create depth states");
        furDepthPS=pipeline(@"hairShadow",nil);
        undersidePS=pipeline(@"undersideVertex",nil);
        shadow=target(2048,2048,MTLPixelFormatDepth32Float,1,true);
        underside=target(512,512,MTLPixelFormatDepth32Float,1,true);
        heightPS=[gpu newComputePipelineStateWithFunction:[lib newFunctionWithName:@"heightFalloff"] error:&err];
        check(heightPS!=nil,err.description);
        auto occ=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR16Float width:512 height:512 mipmapped:YES];
        occ.storageMode=MTLStorageModePrivate;
        occ.usage=MTLTextureUsageShaderWrite|MTLTextureUsageShaderRead;
        occluders=[gpu newTextureWithDescriptor:occ];
        loadParticles(lib);
        setupTufts(lib);setupTransfer(lib);loadRain(lib);
        sumPS=[gpu newComputePipelineStateWithFunction:[lib newFunctionWithName:@"accumulateRadiance"] error:&err];
        check(sumPS!=nil,err.description);
    }
    void resize(int w,int h){
        if(width==w&&height==h&&(opticalSamples==1||exposureSum))return;
        width=w;height=h;
        auto hdr=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Float width:w height:h mipmapped:YES];
        hdr.storageMode=MTLStorageModePrivate;
        hdr.usage=MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead;
        plate=[gpu newTextureWithDescriptor:hdr];check(plate!=nil,@"Cannot allocate HDR target");
        if(opticalSamples>1){
            hdr.usage=MTLTextureUsageShaderRead|MTLTextureUsageShaderWrite;
            exposed=[gpu newTextureWithDescriptor:hdr];
            exposureSum=[gpu newBufferWithLength:size_t(w)*h*sizeof(F4) options:MTLResourceStorageModePrivate];
            check(exposed!=nil && exposureSum!=nil,@"Cannot allocate exposure surface");
        }else{exposed=nil;exposureSum=nil;}
        zbuffer=target(w,h,MTLPixelFormatDepth32Float,1,true);
        depth=target(w,h,MTLPixelFormatDepth32Float,samples);
        color=target(w,h,MTLPixelFormatRGBA16Float,samples);
    }
    void draw(id<MTLTexture> dst,int clip,double t,float az,float el,float zoom,bool fur=true,id<CAMetalDrawable> drawable=nil,unsigned spacing=1){
        resize((int)dst.width,(int)dst.height);
        NSDictionary *c=clips[clip];
        float state[5];
        bloodOK(portrait_time(root.data(),root.size(),[c[@"start"] intValue],[c[@"frames"] intValue],t*nativeFPS,state,5));
        motionPose(c,state);
        float breath=applyAirway(c,state);
        float sustain=pantDrive(c,state,breath);
        bloodOK(rig_skin(raw.data(),raw.size(),palette.data(),palette.size(),(float*)mesh.contents,count*6));
        muscleSample(c,state);
        animateMuzzle(sustain,state);
        // Preserve the authoring keys. The circular arc between two contacts
        // can dip through the ground. Translate the entire rig, including eyes.
        if(!c[@"kicks"] && state[2]!=0.f) {
            float low=0;float *p=(float*)mesh.contents;
            for(int j=1;j<padBegin*6;j+=6)low=min(low,p[j]);
            if(low<-.00015f){
                for(int j=1;j<count*6;j+=6)p[j]-=low;
                for(int j=7;j<bones*12;j+=12){palette[j]-=low;world[j]-=low;}
            }
        }
        if(!portraitOnly){
            articulateFeet(c,state);
            bloodOK(portrait_compress((float*)mesh.contents+6*padBegin,6*(padEnd-padBegin)));
        }
        if(fur) bloodOK(groom_transport(influences.data(),influences.size(),palette.data(),palette.size(),field.data(),field.size(),
                                         (float*)guide.contents,field.size()));
        if(physics)updateLag(state[0],state[1],state[2]);
        else if(fur){memset(lag.contents,0,lag.length);memset(tipLag.contents,0,tipLag.length);}
        if(fur && physics && !locks.empty())loft();
        if(fur)settleMantle();
        poseCheeks(fur);
        recessSkin();
        float yaw=state[4]*M_PI/180.;
        float dist=[c[@"distance"] floatValue];
        bool leap=[c[@"key"] isEqual:@"pounce"];
        float travel=leap?state[3]-dist*.5f:0;
        float scale=max(leap?24.7f:21.3f,(leap?32.f:22.f)*height/width)/zoom;
        F3 eye={sinf(az)*cosf(el),sinf(el),cosf(az)*cosf(el)};
        F3 right={cosf(az),0,-sinf(az)},up=simd_cross(eye,right);
        F3 center={0,leap?9.3f:7.6f,0};
        float close=clamp((zoom-1.f)*.68f,0.f,1.f);
        float focus=clamp((zoom-1.35f)*.62f,0.f,1.f);
        F3 head={world[5*12+3],world[5*12+7],world[5*12+11]+1.6f};
        for(int i=0;i<3;i++){
            int j=60+4*i;
            float target=palette[j+1]*10.32f+palette[j+2]*8.17f+palette[j+3];
            head[i]+=(target-head[i])*focus;
        }
        head={cosf(yaw)*head.x+sinf(yaw)*head.z,head.y,-sinf(yaw)*head.x+cosf(yaw)*head.z+travel};
        center+=close*(head-center);
        F3 targetPoint;
        for(int j=0;j<3;j++) {
            int p=60+4*j;
            targetPoint[j]=palette[p+1]*10.64f+palette[p+2]*8.57f+palette[p+3];
        }
        targetPoint={cosf(yaw)*targetPoint.x+sinf(yaw)*targetPoint.z,targetPoint.y,
                     -sinf(yaw)*targetPoint.x+cosf(yaw)*targetPoint.z+travel};
        if(!calibrate)scale*=1.f+.055f*(1.f-close);
        float distance=clamp(23.f+scale*1.65f,31.f,88.f);
        if(pawsCamera&&!shot){
            center={0,2.52f,-5.82f};
            scale=7.85f/zoom;
            distance=34.f;
            close=1.f;
        }
        if(shot){
            center=shot->target;
            distance=simd_length(shot->eye-center);
            eye=(shot->eye-center)/distance;
            right=simd_normalize(simd_cross(F3{0,1,0},eye));
            up=simd_cross(eye,right);
            scale=2.f*distance*tanf(shot->verticalFOV*(M_PI/360.f));
            close=1.f;
        }
        View v={simd_make_float4(right,2.f*height/(scale*width)),simd_make_float4(up,2.f/scale),
                simd_make_float4(eye,t),simd_make_float4(center,leap?0.f:state[3]),{travel,yaw,(float)width,1.f}};
        // Directions point from the receiver to the window. The last channel
        // stores intensity, light half-width / distance and room fill respectively.
        constexpr F3 sources[]={{-.85f,.68f,.49f},{.84f,.46f,-.54f},{-.61f,.52f,-.81f}};
        constexpr F4 lamps[]={{1.f,.923f,.812f,.202f},{1.f,.674f,.374f,.096f},{.64f,.819f,1.f,.132f}};
        constexpr F4 sky[]={{.22f,.274f,.348f,.84f},{.19f,.232f,.32f,.81f},{.084f,.135f,.199f,.57f}};
        F3 key=simd_normalize(sources[light]), U=simd_normalize(simd_cross(F3{0,1,0},key));
        v.key=simd_make_float4(key,light==0?1.69f:light==1?2.54f:1.82f);
        v.lightColor=lamps[light]; v.sky=sky[light];
        v.horizontal=simd_make_float4(U,shadows?1.f:0.f);
        v.vertical=simd_make_float4(simd_cross(key,U),float(light));
        v.motion.w=effort[int(state[0])]*(1.f-state[2])+effort[int(state[1])]*state[2];
        // The lip boundaries move with the skull and lower jaw independently.
        // Keep each crown rigid. Only the part between these planes is visible.
        for(int i=0;i<2;i++){
            F3 origin,normal;
            for(int k=0;k<3;k++){
                const float* r=palette.data()+12*(5+i)+4*k;
                origin[k]=r[1]*9.9f+r[2]*5.335f+r[3];
                normal[k]=r[1]*.9781476f-r[2]*.2079117f;
            }
            float boundary=i?-1.366f:-1.388f;
            v.mouth[i]=simd_make_float4(normal,-simd_dot(normal,origin)-boundary);
        }
        for(int i=0;i<3;i++){
            int p=5*12+i*4;
            v.face[i]={palette[p],palette[p+1],palette[p+2],palette[p+3]};
        }
        v.coatTint=coatTint;v.seat[0]=sockets[0];v.seat[1]=sockets[1];
        float focalDepth=(focusTarget||pawsCamera)?0.f:simd_dot(eye,targetPoint-center);
        float aperture=(optical&&!showInside)?(.125f+.178f*close):0.f;
        bloodOK(lens_params(scale,distance,focalDepth,aperture,(float)height,(float*)&v.lens,4));
        if(opticalSamples>1){
            bloodOK(aperture_sample(pupilIndex,opticalSamples,pupilRadius,distance,focalDepth,(float*)&v.pupil,4));
            v.lens.z=-1.f; // no second depth-of-field or single-sample cavity filter
        }
        if(calibrate)v.lens={0,0,0,height/scale};
        float control[8];
        bloodOK(portrait_look(gaze.data(),gaze.size(),state[0],state[1],state[2],control,8));
        // Static light preset per shot. No history-dependent dilation on a seek.
        for(int j:{3,7})control[j]+=light==0?0.f:(light==1?.006f:.012f);
        bloodOK(portrait_eyes(control,8,cols,rows,(float*)eyeMesh.contents,eyeSize));
        memcpy(v.gaze,control,sizeof(control));
        for(int i=0;i<4;i++){
            // Project the moving sole, not the ankle pivot, onto the ground.
            F3 sole;
            for(int k=0;k<3;k++){
                const float* m=palette.data()+12*feet[i]+k*4;
                sole[k]=m[0]*((i%2?-1:1)*(i<2?1.679f:1.877f))+m[1]*.043f+m[2]*(i<2?4.56f:-4.02f)+m[3];
            }
            v.paws[i]={cosf(yaw)*sole.x+sinf(yaw)*sole.z,sole.y,-sinf(yaw)*sole.x+cosf(yaw)*sole.z+travel,0};
        }
        rainFrame(clip,t,v);
        bendEars(v,fur);
        if(fur)bendWhiskers(v);
        auto strands=[&](id<MTLRenderCommandEncoder> e,bool cast){
            [e setVertexBuffer:guide offset:0 atIndex:2];
            [e setVertexBuffer:seeds offset:0 atIndex:3];
            [e setVertexBuffer:rest offset:0 atIndex:4];
            [e setVertexBuffer:pattern offset:0 atIndex:6];
            [e setVertexBuffer:lag offset:0 atIndex:7];
            [e setVertexBuffer:tipLag offset:0 atIndex:8];
            // All live subsets contain the original shadow casters (6k).
            // Capture, UI stills and all scientific probes use spacing 1.
            if(!cast){
                [e setVertexBytes:&spacing length:sizeof(spacing) atIndex:9];
                [e setFragmentTexture:columnDensity atIndex:4];
                [e setFragmentTexture:skinDepth atIndex:5];
                uint32_t transfer=useTransfer && strandShadows && shadows;
                [e setFragmentBytes:&transfer length:sizeof(transfer) atIndex:6];
            }
            bindTufts(e);
            [e setRenderPipelineState:cast?furDepthPS:hairPS];
            [e drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:8 instanceCount:sampledHairs(cast?6:spacing)];
        };
        id<MTLCommandBuffer> cmd=[queue commandBuffer];
        if(fur&&!showInside){predictTufts(cmd,v,spacing);buildTransfer(cmd,v);}
        auto pass=[&](id<MTLTexture> dep,id<MTLTexture> col){
            auto d=[MTLRenderPassDescriptor renderPassDescriptor];
            d.depthAttachment.texture=dep;d.depthAttachment.loadAction=MTLLoadActionClear;d.depthAttachment.clearDepth=1.;
            d.depthAttachment.storeAction=col?MTLStoreActionMultisampleResolve:MTLStoreActionStore;
            if(col){
                d.depthAttachment.resolveTexture=zbuffer;
                d.depthAttachment.depthResolveFilter=MTLMultisampleDepthResolveFilterMin;
                auto output=d.colorAttachments[0];output.texture=col;output.loadAction=MTLLoadActionClear;
                output.resolveTexture=plate;output.storeAction=MTLStoreActionMultisampleResolve;
            }
            id<MTLRenderCommandEncoder> enc=[cmd renderCommandEncoderWithDescriptor:d];
            [enc setDepthStencilState:depthMode];[enc setVertexBuffer:mesh offset:0 atIndex:0];
            [enc setVertexBytes:&v length:sizeof(v) atIndex:1];
            return enc;
        };
        auto body=[&](id<MTLRenderCommandEncoder> e,id<MTLRenderPipelineState> ps){
            [e setRenderPipelineState:ps];[e drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:((ps==lightPS||ps==undersidePS)?shadowFaces:solidFaces)*3
                indexType:MTLIndexTypeUInt32 indexBuffer:triangles indexBufferOffset:0];
        };
        id<MTLRenderCommandEncoder> e;
        if(shadows&&!showInside){
            // Separate opaque blockers from fibre extinction. The floor and
            // other surfaces still receive the full strand shadow map.
            if(useTransfer&&fur&&strandShadows){
                e=pass(skinDepth,nil);
                body(e,lightPS);
                [e endEncoding];
            }
            e=pass(shadow,nil);
            body(e,lightPS);
            if(fur&&strandShadows)strands(e,true);
            [e endEncoding];
            e=pass(underside,nil);
            body(e,undersidePS);
            [e endEncoding];
            auto kernel=[cmd computeCommandEncoder];
            [kernel setComputePipelineState:heightPS];
            [kernel setTexture:underside atIndex:0];
            [kernel setTexture:occluders atIndex:1];
            [kernel dispatchThreadgroups:MTLSizeMake(32,32,1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];
            [kernel endEncoding];
            auto mip=[cmd blitCommandEncoder];
            [mip generateMipmapsForTexture:occluders];
            [mip endEncoding];
        }
        e=pass(depth,color);
        [e setFragmentTexture:occluders atIndex:3];
        [e setFragmentBytes:&v length:sizeof(v) atIndex:1];[e setFragmentTexture:shadow atIndex:1];
        [e setFragmentTexture:atlas atIndex:0];[e setVertexBuffer:texcoords offset:0 atIndex:2];
        [e setVertexBuffer:rest offset:0 atIndex:4];
        [e setFragmentTexture:coatNorm atIndex:2];
        if(showInside){
            body(e,outlinePS);
            int n=anatomyDraw();
            [e setVertexBuffer:fibers offset:0 atIndex:2];
            [e setRenderPipelineState:fasciclePS];
            [e drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:30 instanceCount:n*18];
            [e setVertexBuffer:orbitVertices offset:0 atIndex:5];
            [e setRenderPipelineState:orbitPS];
            [e drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:orbitIndices.length/4 indexType:MTLIndexTypeUInt32 indexBuffer:orbitIndices indexBufferOffset:0];
            [e setRenderPipelineState:backdropPS];[e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        }else{
        body(e,meshPS);
        if(fur && solidFaces<faces){
            [e setFragmentTexture:fringe atIndex:0];[e setFragmentTexture:fringeNorm atIndex:2];
            [e setRenderPipelineState:fringePS];
            [e drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:3*(faces-solidFaces)
                indexType:MTLIndexTypeUInt32 indexBuffer:triangles indexBufferOffset:solidFaces*12];
        }
        [e setVertexBuffer:eyeMesh offset:0 atIndex:5];
        [e setRenderPipelineState:eyePS];
        [e drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:eyeIndex.length/4 indexType:MTLIndexTypeUInt32 indexBuffer:eyeIndex indexBufferOffset:0];
        if(fur){
            strands(e,false);
        }
        [e setRenderPipelineState:floorPS];[e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        if(fur){
            [e setDepthStencilState:transparentDepth];
            [e setVertexBuffer:eyeMesh offset:0 atIndex:5];
            [e setRenderPipelineState:browPS];[e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:12 instanceCount:36000];
            const uint lipGrid[2]={oralCols,oralRows};
            [e setVertexBuffer:mesh offset:oralStart*24 atIndex:5];
            [e setVertexBytes:lipGrid length:sizeof(lipGrid) atIndex:6];
            [e setRenderPipelineState:cornerPS];
            [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:12 instanceCount:5600];
            [e setVertexBuffer:whiskerPaths offset:0 atIndex:5];
            [e setRenderPipelineState:whiskerPS];[e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6*whiskerSteps instanceCount:24];
        }
        drawParticles(e,clip,state,v);
        if(fur&&v.climate.x>0){
            [e setDepthStencilState:transparentDepth];[e setRenderPipelineState:beadPS];bindTufts(e);
            [e drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4 instanceCount:sampledHairs(19)];
        }
        drawRain(e,v);
        }
        [e endEncoding];
        auto sensorInput=plate;
        if(opticalSamples>1){
            auto sum=[cmd computeCommandEncoder];
            [sum setComputePipelineState:sumPS];
            [sum setTexture:plate atIndex:0];
            [sum setTexture:exposed atIndex:1];
            [sum setBuffer:exposureSum offset:0 atIndex:0];
            const uint32_t pass[2]={pupilIndex,opticalSamples};
            [sum setBytes:pass length:sizeof(pass) atIndex:1];
            [sum dispatchThreads:MTLSizeMake(width,height,1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];
            [sum endEncoding];
            if(pupilIndex+1<opticalSamples){
                [cmd commit];[cmd waitUntilCompleted];check(cmd.error==nil,cmd.error.description);
                return;
            }
            sensorInput=exposed;
        }
        auto bloom=[cmd blitCommandEncoder];
        [bloom generateMipmapsForTexture:sensorInput];[bloom endEncoding];
        auto post=[MTLRenderPassDescriptor renderPassDescriptor];
        post.colorAttachments[0].texture=dst;
        post.colorAttachments[0].loadAction=MTLLoadActionDontCare;
        post.colorAttachments[0].storeAction=MTLStoreActionStore;
        e=[cmd renderCommandEncoderWithDescriptor:post];
        [e setRenderPipelineState:finishPS];
        [e setFragmentBytes:sensor[light] length:sizeof(sensor[0]) atIndex:2];
        [e setFragmentTexture:sensorInput atIndex:0];[e setFragmentTexture:zbuffer atIndex:1];
        [e setFragmentBytes:&v length:sizeof(v) atIndex:1];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [e endEncoding];
        if(drawable)[cmd presentDrawable:drawable];[cmd commit];[cmd waitUntilCompleted];check(cmd.error==nil,cmd.error.description);
    }
};
