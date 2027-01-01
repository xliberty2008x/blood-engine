// Included inside Renderer. Body proxies follow the same palette used by
// rig_skin. Positions are in pose space before the root yaw and translation.
bool bodyContacts=true;
struct BodySphere { F3 center; float radius; };
using BodyPose=vector<BodySphere>;
BodyPose bodyPose()const{
    BodyPose pose;
    pose.reserve(31);
    // Centres and radii are fitted inside the rest hull. At the joints use
    // skin blends, rather than snapping from one rigid segment to the next.
    auto sphere=[&](int bone,F3 rest,float r,int other=0,float w=0.f){
        F3 p=transform(palette.data(),{bone,rest});
        if(w>0)p+=w*(transform(palette.data(),{other,rest})-p);
        pose.push_back({p,r});
    };
    sphere(1,F3{0,7.48f,-3.43f},3.84f,2,.1f);
    sphere(2,F3{0,7.72f,-.65f},4.03f);
    sphere(3,F3{0,7.33f,2.99f},4.41f,4,.07f);
    sphere(5,F3{0,9.9f,5.36f},3.27f);
    sphere(5,F3{0,9.42f,8.38f},1.02f);
    sphere(8,F3{-1.97f,12.45f,5.87f},.79f);
    sphere(10,F3{1.97f,12.45f,5.87f},.79f);
    sphere(24,F3{-.82f,11.16f,-5.29f},1.63f,23,.31f);
    sphere(25,F3{-.22f,12.24f,-4.06f},1.48f,24,.46f);
    sphere(25,F3{1.32f,12.07f,-4.44f},1.18f,26,.26f);
    sphere(24,F3{-.92f,11.78f,-2.26f},1.1f,25,.25f);
    for(int i=0;i<4;i++){
        int foot=feet[i];
        bool hind=i>=2;
        float x=(i%2?-1.f:1.f)*(hind?1.837f:1.639f);
        float z=hind?-3.993f:4.587f;
        sphere(foot-2,F3{x,4.45f,hind?-3.9f:4.01f},1.06f,foot-1,.33f);
        sphere(foot-1,F3{x,3.12f,hind?-4.73f:4.00f},1.04f,foot-2,.38f);
        sphere(foot-1,F3{x,1.9f,hind?-4.93f:4.11f},.87f,foot-2,.1f);
        // Keep space under the rigid core for the compressed, soft pads.
        sphere(foot,F3{x,.67f,z-.46f},.54f);
        sphere(foot,F3{x,.57f,z+.34f},.45f);
    }
    return pose;
}
// Evaluating other frames intentionally changes the current skeleton and
// balance. Save/restore them around a bake, never from the middle of a draw.
BodyPose bodyPoseAt(NSDictionary *clip,float frame,float *state){
    bloodOK(portrait_time(root.data(),root.size(),[clip[@"start"] intValue],
                       [clip[@"frames"] intValue],frame,state,5));
    motionPose(clip,state);
    return bodyPose();
}
