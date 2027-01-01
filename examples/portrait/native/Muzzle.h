// Included inside Renderer. Keep the original vertex numbering intact.
static constexpr uint oralCols=128, oralRows=49, oralCount=2*oralCols*oralRows;
static constexpr uint gumCols=16, gumRows=81, gumCount=2*gumCols*gumRows;
uint oralStart=0;
bool replacedMuzzle(float u,float v,F3 p) const {
    if(v<=.125f || v>=.25f)return false;
    // The legacy tongue and rigid floor both cut through the lower lip
    // on a shut jaw. The new fold returns all the way into the chin.
    if(u>.625f && u<.875f)return true;
    // Also remove the legacy rigid lip disk. It poked through the living
    // fold in profile and left a straight ledge in an open mouth.
    if(u>.375f && u<.5f)return true;
    if(u<=.5f || u>=.625f)return false;
    // All inked mouth and nose overlays, including the palate. The original
    // elastic lining underneath still connects the roof to the jaw.
    float h=(p.y-9.9f)*.9781476f-(p.z-5.335f)*.2079117f;
    return h<-.4f;
}
void muzzle(vector<uint32_t>& visible){
    // Seat the furred chin behind the returning lower lip, before skinning.
    bloodOK(portrait_chin(raw.data(),solidCount*14,uv.data(),solidCount*2));
    // Recess the original red lining behind the tongue, keeping its
    // outside border in contact with the cheek. Do this once in bind pose.
    for(uint i=0;i<solidCount;i++){
        const float u=uv[2*i],v=uv[2*i+1];
        if(v>=.125f || u<=.5f || u>=.625f)continue;
        const F3 p=point(i);
        const float z=(p.y-9.9f)*.2079117f+(p.z-5.335f)*.9781476f;
        const float edge=clamp((fabs(p.x)-.24f)/.3f,0.f,1.f);
        const float jaw=raw[14*i+10]==6.f?raw[14*i+6]:raw[14*i+7];
        const float mix=clamp((jaw-.23f)*2.5f,0.f,1.f);
        const float shift=max(0.f,z-3.05f)*.82f*(1.f-edge*edge*(3.f-2.f*edge))*mix;
        // The widest two rings of the elastic lining used to peek out
        // below the corners. Keep those rings behind the returning lip.
        const float side=clamp((fabs(p.x)-.30f)/.23f,0.f,1.f);
        raw[14*i]*=1.f-.168f*side*side*(3.f-2.f*side);
        raw[14*i+1]-=shift*.2079117f;
        raw[14*i+2]-=shift*.9781476f;
    }
    oralStart=count;
    count+=oralCount+gumCount;
    raw.resize(count*14);uv.resize(count*2);
    bloodOK(portrait_muzzle(oralCols,oralRows,raw.data()+oralStart*14,oralCount*14,uv.data()+oralStart*2,oralCount*2));
    uint base=oralStart+oralCount;
    bloodOK(portrait_gingiva(gumCols,gumRows,raw.data()+base*14,gumCount*14,uv.data()+base*2,gumCount*2));
    addRings(visible,gumCols,gumRows,base,4);
    addRings(visible,gumCols,gumRows,base+gumRows*gumCols,0);
    addRings(visible,oralCols,oralRows,oralStart,0);
    addRings(visible,oralCols,oralRows,oralStart+oralRows*oralCols,3);
}
// Hinge and protraction are distinct muscle commands on the same
// animation clock. Let the teeth separate before feeding soft tissue
// forward. On closing, unload the lip before bringing the teeth together.
float pantDrive(NSDictionary *clip,const float* state,float breath){
    if(![clip[@"key"] isEqual:@"head_tilt"])
        return [clip[@"key"] isEqual:@"curious"] ? 1.f : 0.f;
    float since=state[0]-[clip[@"start"] intValue]+state[2];
    float until=[clip[@"frames"] intValue]-since;
    auto ease=[](float phase){
        float u=clamp(phase,0.f,1.f);
        return u*u*(3.f-2.f*u);
    };
    float opening=ease(min(since/11.f,until/12.f));
    bloodOK(portrait_pant_hinge(opening,clamp(breath,0.f,1.f),palette.data()+72,12));
    return ease(min((since-3.f)/15.f,(until-4.f)/15.f));
}
vector<float> freeLoad;
void animateMuzzle(float sustain,const float* state){
    // Projection onto the posed jaw axis, independent of camera and
    // world yaw. The body draw transform contains no additional roll.
    float lateral=clamp(freeLoad[int(state[0])]*(1.f-state[2])+
                        freeLoad[int(state[1])]*state[2],-1.f,1.f);
    bloodOK(portrait_muzzle_loaded(oralCols,oralRows,sustain,lateral,palette.data()+5*12,24,
        raw.data()+oralStart*14,oralCount*14,(float*)mesh.contents+oralStart*6,oralCount*6));
    bloodOK(portrait_gingiva_pose(palette.data()+5*12,24,(float*)mesh.contents+(oralStart+oralCount)*6,gumCount*6));
}
