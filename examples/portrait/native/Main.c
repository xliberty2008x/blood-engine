#include "Render.h"
#include <climits>
#include <chrono>
static int offline(int argc,const char **argv){
    bool duel=!strcmp(argv[1],"--duel");
    bool paired=!strcmp(argv[1],"--paired");
    bool test=!strcmp(argv[1],"--verify"),small=!strcmp(argv[1],"--small-film"),demo=duel||paired||small||!strcmp(argv[1],"--film");
    Renderer engine;
    if(auto v=getenv("PORTRAIT_DRIVE")){
        check(v[0]>='0'&&v[0]<='3'&&!v[1],@"Expected PORTRAIT_DRIVE 0..3");
        engine.driveMode=v[0]-'0';
    }
    if(auto v=getenv("PORTRAIT_LIGHT")){
        check(v[0]>='0'&&v[0]<='2'&&!v[1],@"Expected PORTRAIT_LIGHT 0..2");
        engine.light=v[0]-'0';
    }
    engine.raining=getenv("PORTRAIT_RAIN")!=nullptr;
    engine.windy=!getenv("PORTRAIT_NO_WIND");
    engine.bodyContacts=!getenv("PORTRAIT_NO_CONTACTS");
    engine.interaction=!getenv("PORTRAIT_NO_TUFT");
    if(auto p=getenv("PORTRAIT_PREROLL"))engine.preRain=max(0,atoi(p));
    if(auto p=getenv("PORTRAIT_SEQUENCE")){
        NSArray* list=[[NSString stringWithUTF8String:p] componentsSeparatedByString:@","];
        for(NSString* s in list){
            int j=s.intValue;check(j>=0&&j<engine.clips.count,@"Invalid sequence");engine.rainSequence.push_back(j);
        }
    }
    engine.particles=!getenv("PORTRAIT_NO_PARTICLES");
    engine.shadows=!getenv("PORTRAIT_NO_SHADOW");
    engine.strandShadows=!getenv("PORTRAIT_NO_CAST");
    engine.showInside=getenv("PORTRAIT_ANATOMY")!=nullptr;
    engine.tissue=getenv("PORTRAIT_PASSIVE")==nullptr;
    engine.physics=!getenv("PORTRAIT_NO_INERTIA");
    engine.calibrate=!strcmp(argv[1],"--align");
    if (!strcmp(argv[1],"--pinhole")) engine.optical=false;
    bool studio=!strcmp(argv[1],"--studio"),inspect=!strcmp(argv[1],"--inspect");
    int w=1152,h=720;
    if(studio){w=1920;h=1080;}
    if(studio||inspect){
        if(getenv("PORTRAIT_HERO")){w=2560;h=1600;}
        if(auto p=getenv("PORTRAIT_APERTURE_SAMPLES")){
            char* end=nullptr;
            auto n=strtoull(p,&end,10);
            check(*p && !*end && n>=1 && n<=UINT32_MAX,@"Invalid sample count");
            engine.opticalSamples=uint32_t(n);
        }
        if(auto p=getenv("PORTRAIT_RADIUS")){
            char* end=nullptr;
            engine.pupilRadius=strtof(p,&end);
            check(*p&&!*end&&isfinite(engine.pupilRadius)&&engine.pupilRadius>=0,@"Invalid pupil radius");
        }
    }
    if(demo){w=small?640:1600;h=small?400:1000;}
    if(paired||duel){w=960;h=832;}
    if(studio||inspect) {
        auto dimension=[](const char *key,int fallback) {
            const char *p=getenv(key);
            if(!p)return fallback;
            char *end=nullptr;
            long x=strtol(p,&end,10);
            check(*p&&!*end&&x>0&&x<=INT_MAX,@"Invalid output dimensions");
            return int(x);
        };
        w=dimension("PORTRAIT_WIDTH",w); h=dimension("PORTRAIT_HEIGHT",h);
    }
    auto d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm_sRGB width:w height:h mipmapped:NO];
    d.storageMode=MTLStorageModeShared;d.usage=MTLTextureUsageRenderTarget;
    auto dst=[engine.gpu newTextureWithDescriptor:d];
    check(dst!=nil,@"Unsupported target size");
    vector<uint8_t> px(size_t(w)*h*4);
    auto capture=[&](int i,float t,float az,float el,float zoom,bool fur) {
        for(uint32_t k=0;k<engine.opticalSamples;k++)@autoreleasepool{
            engine.pupilIndex=k;
            engine.draw(dst,i,t,az,el,zoom,fur);
        }
        [dst getBytes:px.data() bytesPerRow:size_t(w)*4 fromRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0];
        if(!test)check(fwrite(px.data(),1,px.size(),stdout)==px.size(),@"Video output closed");
    };
    if(test){
        auto start=chrono::steady_clock::now();int frames=0;
        for(NSDictionary *rec in engine.clips)@autoreleasepool{
            int i=(int)[engine.clips indexOfObject:rec];
            for(float f:{.0f,.33f,.72f,1.f}){
                capture(i,f*[rec[@"frames"] intValue]/30,.48,.19,1,true);frames++;
                auto minmax=minmax_element(px.begin(),px.end());
                check(*minmax.first<75 && *minmax.second==255,@"Flat render");
            }
            fprintf(stderr,"%s ok\n",[rec[@"key"] UTF8String]);
        }
        double elapsed=chrono::duration<double>(chrono::steady_clock::now()-start).count();
        fprintf(stderr,"%d frames rendered with readback in %.2f seconds\n",frames,elapsed);
    }else if(studio||inspect){
        int i,light;float f,a,e,span,x,y,z;
        while(scanf("%d%f%f%f%f%f%f%f%d",&i,&f,&a,&e,&span,&x,&y,&z,&light)==9)@autoreleasepool{
            check(i>=0 && i<engine.clips.count && light>=0 && light<=2 && isfinite(f) && f>=0 && f<=[engine.clips[i][@"frames"] intValue] && isfinite(a) && isfinite(e) && isfinite(span) && isfinite(x) && isfinite(y) && isfinite(z) && span>0,@"Bad studio shot");
            F3 center={x,y,z},eye={sinf(a)*cosf(e),sinf(e),cosf(a)*cosf(e)};
            float D=clamp(23.f+span*1.65f,31.f,88.f);
            CameraShot cam={center+D*eye,center,float(2*atanf(span/(2*D))*180/M_PI)};
            engine.shot=&cam;engine.light=light;engine.focusTarget=!getenv("PORTRAIT_FOCUS_EYES");
            capture(i,f/30.f,a,e,1,true);
            engine.shot=nullptr;
        }
    }else if(duel){
        int i,inside;float f,a,e,z;
        engine.optical=false;
        while(scanf("%d%f%f%f%f%d",&i,&f,&a,&e,&z,&inside)==6)@autoreleasepool{
            check(i>=0 && i<engine.clips.count && engine.clips[i][@"kicks"] && z>0,@"Bad comparison shot");
            F3 center={0,4.40f,-5.1f},eye={sinf(a)*cosf(e),sinf(e),cosf(a)*cosf(e)};
            CameraShot shot={center+58.f*eye,center,float(2*atanf(11.f/(116.f*z))*180/M_PI)};
            engine.shot=&shot;engine.showInside=inside;
            float pivots[12];int index=0;
            for(int mode:{1,2}){
                engine.driveMode=mode;
                capture(i,f/30.f,a,e,z,true);
                for(int j:{2,3})for(int k:{3,7,11})
                    pivots[index++]=engine.world[12*engine.feet[j]+k];
            }
            engine.shot=nullptr;
            check(fwrite(pivots,sizeof(float),12,stdout)==12,@"Pivot output closed");
        }
    }else if(demo){
        int i;float f,a,e,z;
        while(scanf("%d%f%f%f%f",&i,&f,&a,&e,&z)==5)@autoreleasepool{
            check(i>=0 && i<engine.clips.count,@"Unknown animation");
            if(paired)engine.showInside=false;
            capture(i,f/30.f,a,e,z,true);
            if(paired){
                engine.showInside=true;capture(i,f/30.f,a,e,z,true);
                auto &track=engine.activation;
                check(fwrite(track.data(),sizeof(float),track.size(),stdout)==track.size(),@"Activation output closed");
            }
        }
    }else if(argc>=7){
        capture(atoi(argv[2]),atof(argv[3]),atof(argv[4]),atof(argv[5]),atof(argv[6]),argc<8);
    }else return 1;
    return 0;
}
int main(int argc,const char **argv){
    @autoreleasepool{
        if(argc>=2 && (!strcmp(argv[1],"--studio")||!strcmp(argv[1],"--inspect")||!strcmp(argv[1],"--duel")||!strcmp(argv[1],"--paired")||!strcmp(argv[1],"--verify")||!strcmp(argv[1],"--small-film")||!strcmp(argv[1],"--frame")||!strcmp(argv[1],"--film")||!strcmp(argv[1],"--align")||!strcmp(argv[1],"--pinhole")))return offline(argc,argv);
        fprintf(stderr,"Use --studio or --inspect with a shot stream on stdin, or --verify.\n");
        return 1;
    }
}
