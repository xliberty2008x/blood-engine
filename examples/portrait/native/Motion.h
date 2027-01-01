// Inside Renderer. Keys are equally spaced and looping clips duplicate the
// first pose at the end. Sample four keys, use declared seam neighbours at gait transitions.
vector<float> motionRow,motionFeet;
float pawBind[48];

void cacheMotion(int j){
    if(motionFeet.empty())motionFeet.resize(total*40);
    simd_quatf yaw=simd_quaternion(float(root[2*j+1]*M_PI/180.),simd_make_float3(0,1,0));
    for(int i=0;i<4;i++){
        if(j==0)copy_n(bind.data()+feet[i]*12,12,pawBind+12*i);
        const float *m=world.data()+12*feet[i];
        simd_float3x3 basis;
        for(int k=0;k<3;k++)basis.columns[k]=simd_make_float3(m[k],m[k+4],m[k+8]);
        auto r=simd_mul(yaw,simd_quaternion(basis));
        auto p=simd_act(yaw,simd_make_float3(m[3],m[7],m[11]));
        float *out=motionFeet.data()+40*j+10*i;
        out[0]=p.x;out[1]=p.y;out[2]=p.z+root[2*j];
        for(int h=0;h<4;h++)out[3+h]=r.vector[h];
        out[7]=out[8]=out[9]=1;
    }
}

void referencePose(NSDictionary *clip,float *state) {
    const int b=int(state[0]),c=int(state[1]);
    const float t=state[2];
    if(t==0 || b==c){
        bloodOK(rig_pose(parents.data(),parents.size(),bind.data(),bind.size(),
                         keys.data(),keys.size(),b,b,0,world.data(),world.size(),
                         palette.data(),palette.size()));
        return;
    }
    const int start=[clip[@"start"] intValue],last=start+[clip[@"frames"] intValue];
    const bool loop=[clip[@"loop"] boolValue];
    int a=b>start?b-1:loop?last-1:b;
    int d=c<last?c+1:loop?start+1:c;
    const float stride=root[2*last]-root[2*start];
    float lo=loop && b==start?-stride:0;
    float hi=loop && c==last?stride:0;
    // Same phase boundaries as the authored transitions.
    // Repeating the endpoint would brake a running body to zero speed at
    // both ends. Sample the neighbouring gait in the transition's space.
    if(!loop && (b==start || c==last)){
        NSString *key=clip[@"key"];
        auto join=[&](bool entry,NSString *gait,int phase){
            if((entry && b!=start) || (!entry && c!=last))return;
            for(NSDictionary *other in clips)if([other[@"key"] isEqual:gait]){
                int base=[other[@"start"] intValue],period=[other[@"frames"] intValue];
                int knot=base+phase;
                float offset=root[2*(entry?start:last)]-root[2*knot];
                if(entry){
                    a=phase==0?base+period-1:knot-1;
                    lo=offset-(phase==0?[other[@"distance"] floatValue]:0.f);
                }else{
                    d=knot+1;
                    hi=offset;
                }
                return;
            }
        };
        if([key isEqual:@"start_walk"]){join(true,@"idle",0);join(false,@"walk",1);}
        if([key isEqual:@"stop_walk"]){join(true,@"walk",8);join(false,@"idle",0);}
        if([key isEqual:@"to_run"]){join(true,@"walk",12);join(false,@"run",1);}
        if([key isEqual:@"to_walk"]){join(true,@"run",2);join(false,@"walk",8);}
        // The four head-tracking takes wrap their breathing curves but
        // play once. Preserve that tangent instead of forcing a pause.
        if([key isEqual:@"aside"]||[key isEqual:@"follow"]||[key isEqual:@"curious"]||[key isEqual:@"answer"]){
            if(b==start)a=last-1;
            if(c==last)d=start+1;
        }
    }
    const size_t w=10*bones;
    motionRow.resize(w);
    auto row=[&](int j){return keys.data()+w*j;};
    bloodOK(rig_curve(row(a),w,row(b),w,row(c),w,row(d),w,t,motionRow.data(),w));
    bloodOK(rig_pose(parents.data(),parents.size(),bind.data(),bind.size(),
                     motionRow.data(),w,0,0,0,world.data(),world.size(),
                     palette.data(),palette.size()));

    // Interpolate paw targets in floor coordinates. In a moving clip a
    // planted foot travels backwards in model coordinates. Interpolating
    // those directly would drag it towards the first frame of the upswing.
    // Repeating gaits advance by exactly one stride at the wrap.
    float ra[2]={root[2*a]+lo,root[2*a+1]},rd[2]={root[2*d]+hi,root[2*d+1]};
    bloodOK(rig_curve_values(ra,2,root.data()+2*b,2,root.data()+2*c,2,rd,2,t,state+3,2));

    // Keep the foot orientation in floor coordinates too. Otherwise the
    // parent's interpolated rotation can push the toe through the ground
    // even while its ankle remains perfectly stationary.
    float fa[40],fd[40],paws[40],pw[48],pp[48];
    auto at=[&](int j){return motionFeet.data()+40*j;};
    copy_n(at(a),40,fa);copy_n(at(d),40,fd);
    for(int i=2;i<40;i+=10){fa[i]+=lo;fd[i]+=hi;}
    bloodOK(rig_curve(fa,40,at(b),40,at(c),40,fd,40,t,paws,40));
    simd_quatf undo=simd_quaternion(float(-state[4]*M_PI/180.),simd_make_float3(0,1,0));
    for(int i=0;i<40;i+=10){
        float *o=paws+i;
        auto pos=simd_act(undo,simd_make_float3(o[0],o[1],o[2]-state[3]));
        auto q=simd_mul(undo,simd_quaternion(o[3],o[4],o[5],o[6]));
        for(int k=0;k<3;k++)o[k]=pos[k];
        for(int k=0;k<4;k++)o[3+k]=q.vector[k];
    }
    const int32_t leaf[4]={-1,-1,-1,-1};
    bloodOK(rig_pose(leaf,4,pawBind,48,paws,40,0,0,0,pw,48,pp,48));
    for(int i=0;i<4;i++){
        copy_n(pw+12*i,12,world.data()+12*feet[i]);
        copy_n(pp+12*i,12,palette.data()+12*feet[i]);
    }
}
