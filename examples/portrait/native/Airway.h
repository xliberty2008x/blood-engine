// Renderer member methods. Use the same time base as the motion solver.
// The input audio is not resampled or examined here. Intake events belong
// to Clips.json and are available for silent rendering as well.
uint noseFirst=0;
vector<float> noseRest,noseMax,airwayKeys;

void prepareNose(uint first,uint sides,uint rings){
    noseFirst=first;
    noseRest.assign(raw.begin()+14*first,raw.begin()+14*(first+sides*rings));
    noseMax=noseRest;
    bloodOK(portrait_nose_open(sides,rings,noseMax.data(),noseMax.size()));
    airwayKeys.resize(total);
}
void bakeAirway(NSDictionary *clip,int first,int n,bool loop){
    vector<float> intakes;
    for(NSDictionary *e in clip[@"events"])if([e[@"name"] isEqual:@"sniff_inhale"])
        intakes.push_back([e[@"seconds"] floatValue]*nativeFPS);
    for(int j=0;j<=(loop?n-1:n);++j){
        float in=0,out=0,sniff=0;
        int ni=0,no=0;
        auto a=signal.data()+(first+j)*muscles.size();
        for(size_t k=0;k<muscles.size();k++){
            if(muscles[k].drive==Inhale){in+=a[k];++ni;}
            if(muscles[k].drive==Exhale){out+=a[k];++no;}
        }
        check(ni>0 && no>0,@"Missing respiratory drive");
        for(float onset:intakes){
            float d=j-onset;
            if(loop)d=remainderf(d,n);
            // Follow the authored dip, with a slower relaxation than attack.
            float t=clamp(d/(nativeFPS*(d<0?.13333333f:.2f)),-1.f,1.f);
            float pulse=1.f-t*t;
            sniff=max(sniff,pulse*pulse);
        }
        airwayKeys[first+j]=portrait_airway(in/ni,out/no,sniff,effort[first+j]);
    }
    if(loop)airwayKeys[first+n]=airwayKeys[first];
}
float applyAirway(NSDictionary *clip,const float* state){
    int a=int(state[0]),b=int(state[1]),first=[clip[@"start"] intValue],n=[clip[@"frames"] intValue];
    bool loop=[clip[@"loop"] boolValue];
    int l=a>first?a-1:(loop?first+n-1:first);
    int r=b<first+n?b+1:(loop?first+1:first+n);
    float w=airwayKeys[a];
    if(state[2]){
        auto p=airwayKeys.data();
        bloodOK(rig_curve_values(p+l,1,p+a,1,p+b,1,p+r,1,state[2],&w,1));
        w=clamp(w,0.f,1.f);
    }
    bloodOK(portrait_nose_pose(noseRest.data(),noseRest.size(),noseMax.data(),noseMax.size(),w,
        raw.data()+14*noseFirst,noseRest.size()));
    return w;
}
