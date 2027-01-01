// Included in Renderer. A lock is a small symmetric neighbourhood of
// follicles. Build it on the rest skin only. Wind, LOD and camera motion
// cannot change the contact graph. The GPU re-evaluates each actual gap.
id<MTLBuffer> tuftNeighbours,tuftFree,tuftSolved,wickGuide;
id<MTLComputePipelineState> tuftPredictPS,tuftSolvePS;
View tuftView{};
void prepareTufts(const vector<Seed>& bank,const vector<float>& coords){
    constexpr int buckets=1<<18;
    constexpr float cell=.115f;
    vector<int> heads(buckets,-1),chain(hairs);
    vector<F3> pos(hairs),normal(hairs);
    vector<bool> grouped(hairs,false);
    auto bucket=[](int x,int y,int z)->unsigned {
        return (unsigned(x)*73856093u ^ unsigned(y)*19349663u ^ unsigned(z)*83492791u)&(buckets-1);
    };
    auto axis=[](float x){return int(floorf(x/cell));};
    for(int i=0;i<hairs;++i){
        F3 p=pos[i]={coords[4*i],coords[4*i+1],coords[4*i+2]};
        unsigned key=bucket(axis(p.x),axis(p.y),axis(p.z));
        chain[i]=heads[key];heads[key]=i;
        auto n=[&](uint32_t a)->F3{return {raw[14*a+3],raw[14*a+4],raw[14*a+5]};};
        const Seed& s=bank[i];
        F3 dir=n(s.a)*s.x+n(s.b)*s.y+n(s.c)*(1.f-s.x-s.y);
        normal[i]=dir/sqrtf(max(1.e-16f,simd_dot(dir,dir)));
    }
    // A clique contains at most five members, so both directions fit in
    // four indices per root. Search all 27 cells touching the query ball.
    // Resolve hash collisions using actual distances and index equality.
    tuftNeighbours=[gpu newBufferWithLength:sizeof(simd_uint4)*hairs options:MTLResourceStorageModeShared];
    check(tuftNeighbours!=nil,@"Missing tuft graph");
    auto peers=(simd_uint4*)tuftNeighbours.contents;
    for(int i=0;i<hairs;i++){
        if(grouped[i])continue;
        F3 p=pos[i];
        int x=axis(p.x),y=axis(p.y),z=axis(p.z);
        int members[5]={i};
        float score[5]={};
        int used=1;
        grouped[i]=true;
        for(int u=x-1;u<=x+1;u++)for(int v=y-1;v<=y+1;v++)for(int w=z-1;w<=z+1;w++){
            for(int j=heads[bucket(u,v,w)];j>=0;j=chain[j]){
                if(grouped[j])continue;
                F3 delta=pos[j]-p;
                float d=simd_dot(delta,delta);
                if(d>cell*cell||d<1.e-12f||field[6*bank[i].a+5]!=field[6*bank[j].a+5])continue;
                float cosine=simd_dot(normal[i],normal[j]);
                if(cosine<.75f)continue;
                float bias=bank[j].len-bank[i].len;
                float cost=d+.006f*(1.f-cosine)+.0025f*bias*bias;
                if(used==5&&cost>=score[4])continue;
                bool duplicate=false;
                for(int t=1;t<used;++t)duplicate|=members[t]==j;
                if(duplicate)continue;
                int slot=min(used,4);
                while(slot>1&&score[slot-1]>cost){
                    if(slot<5){members[slot]=members[slot-1];score[slot]=score[slot-1];}
                    --slot;
                }
                members[slot]=j;score[slot]=cost;used=min(used+1,5);
            }
        }
        for(int t=0;t<used;t++){
            unsigned k=members[t];
            grouped[k]=true;
            simd_uint4 row={k,k,k,k};
            int col=0;
            for(int j=0;j<used;++j)if(j!=t)row[col++]=unsigned(members[j]);
            peers[k]=row;
        }
    }
    // Use the longest rest shaft of each contact clique as a candidate.
    // A wet lock can span several cliques, but a dry hair never follows it.
    // Only resting lengths and positions enter this graph. No per-frame
    // nearest-neighbour switches, including across a cut or camera change.
    wickGuide=[gpu newBufferWithLength:sizeof(uint32_t)*hairs options:MTLResourceStorageModeShared];
    check(wickGuide!=nil,@"Missing wet lock indices");
    auto guides=(uint32_t*)wickGuide.contents;
    vector<float> lengths(hairs);
    for(int i=0;i<hairs;i++){
        const Seed& s=bank[i];
        float stem=field[6*s.a+3]*s.x+field[6*s.b+3]*s.y+field[6*s.c+3]*(1.f-s.x-s.y);
        lengths[i]=stem*s.len*((const F4*)pattern.contents)[i].z;
        guides[i]=i;
    }
    auto longer=[&](int a,int b){
        if(lengths[a]!=lengths[b])return lengths[a]>lengths[b];
        return a<b;
    };
    vector<int> leaders;
    for(int i=0;i<hairs;i++){
        int leader=i;
        for(int t=0;t<4;t++)if(longer(peers[i][t],leader))leader=peers[i][t];
        if(leader==i && lengths[i]>.12f)leaders.push_back(i);
    }
    sort(leaders.begin(),leaders.end(),longer);
    fill(heads.begin(),heads.end(),-1);
    constexpr float radius=.34f;
    for(int i:leaders){
        F3 p=pos[i];
        int x=floorf(p.x/radius),y=floorf(p.y/radius),z=floorf(p.z/radius);
        const float zone=field[6*bank[i].a+5];
        float capture=clamp(.37f*lengths[i],.10f,radius);
        float best=capture*capture;
        int guide=i;
        for(int u=x-1;u<=x+1;u++)for(int v=y-1;v<=y+1;v++)for(int w=z-1;w<=z+1;w++){
            for(int j=heads[bucket(u,v,w)];j>=0;j=chain[j]){
                if(field[6*bank[j].a+5]!=zone)continue;
                F3 delta=p-pos[j];
                float d=simd_dot(delta,delta);
                if(d>=best)continue;
                float cosine=simd_dot(normal[i],normal[j]);
                if(cosine<.86f)continue;
                // Reject the far side of a fold. Prefer aligned roots on
                // a common tangent surface to overlapping mesh layers.
                float h=simd_dot(delta,normal[i]);
                float score=d+4.f*h*h+.05f*(1.f-cosine);
                if(score<best){guide=j;best=score;}
            }
        }
        if(guide==i){
            unsigned key=bucket(x,y,z);
            chain[i]=heads[key];heads[key]=i;
        }
        guides[i]=guide;
        for(int t=0;t<4;t++)guides[peers[i][t]]=guide;
    }
    tuftFree=[gpu newBufferWithLength:96*hairs options:MTLResourceStorageModePrivate];
    tuftSolved=[gpu newBufferWithLength:32*hairs options:MTLResourceStorageModePrivate];
    check(tuftFree&&tuftSolved,@"Missing tuft buffers");
}
void setupTufts(id<MTLLibrary> lib){
    NSError *problem=nil;
    tuftPredictPS=[gpu newComputePipelineStateWithFunction:[lib newFunctionWithName:@"tuftPredict"] error:&problem];
    check(tuftPredictPS!=nil,problem.description);
    tuftSolvePS=[gpu newComputePipelineStateWithFunction:[lib newFunctionWithName:@"tuftSolve"] error:&problem];
    check(tuftSolvePS!=nil,problem.description);
}
void predictTufts(id<MTLCommandBuffer> cmd,const View& v,unsigned spacing=1){
    tuftView=v;
    auto enc=[cmd computeCommandEncoder];
    [enc setComputePipelineState:tuftPredictPS];
    [enc setBuffer:mesh offset:0 atIndex:0];[enc setBytes:&v length:sizeof(v) atIndex:1];
    [enc setBuffer:guide offset:0 atIndex:2];[enc setBuffer:seeds offset:0 atIndex:3];
    [enc setBuffer:rest offset:0 atIndex:4];[enc setBuffer:pattern offset:0 atIndex:6];
    [enc setBuffer:lag offset:0 atIndex:7];[enc setBuffer:tipLag offset:0 atIndex:8];
    [enc setBuffer:tuftFree offset:0 atIndex:10];
    [enc dispatchThreads:MTLSizeMake(hairs,1,1) threadsPerThreadgroup:MTLSizeMake(tuftPredictPS.threadExecutionWidth,1,1)];
    [enc endEncoding];
    enc=[cmd computeCommandEncoder];
    [enc setComputePipelineState:tuftSolvePS];
    [enc setBytes:&v length:sizeof(v) atIndex:1];[enc setBuffer:tuftNeighbours offset:0 atIndex:9];
    [enc setBuffer:tuftFree offset:0 atIndex:10];[enc setBuffer:tuftSolved offset:0 atIndex:11];
    [enc setBuffer:wickGuide offset:0 atIndex:13];
    // One Jacobi gather only reads the immutable full prediction. At
    // reduced display density solve exactly those outputs which can be
    // drawn by a ribbon, its depth pass or a visible bead.
    if(!spacing||6%spacing)spacing=1;
    simd_uint2 indices={sampledHairs(spacing),spacing};
    [enc setBytes:&indices length:sizeof(indices) atIndex:12];
    unsigned beads=(spacing>1 && v.climate.x>0)?sampledHairs(19):0;
    [enc dispatchThreads:MTLSizeMake(indices.x+beads,1,1) threadsPerThreadgroup:MTLSizeMake(tuftSolvePS.threadExecutionWidth,1,1)];
    [enc endEncoding];
}
void bindTufts(id<MTLRenderCommandEncoder> enc){
    [enc setVertexBuffer:tuftFree offset:0 atIndex:10];
    [enc setVertexBuffer:tuftSolved offset:0 atIndex:11];
}
