// Inside Renderer, after transform(). Return the same contractile length
// for baking and live inspection. The points are the effective fibre path,
// not a rewrite of either the bone transforms or the skin's anchors.
static float fiberPath(const float* mat,const Path& f,F3& a,F3& b,F3& c){
    a=transform(mat,f.a);
    b=transform(mat,f.b);
    c=transform(mat,f.c);
    const float length=simd_length(a-b)+simd_length(c-b);
    // Tight hinges can demand more excursion than a short belly can
    // deliver. This occurs both across the neck and across the sternum
    // during a reach. Assign excess to the sliding ends, exposing the
    // original path in the diagnostic report as well.
    float strain=length/f.L-1.f;
    float excess=fabsf(strain)-.24f;
    if(excess<=0.f || length<=0.f)return length;
    // Continuous slope through the transition; both constants are rig
    // tuning, not canine strain measurements. Compression permits less
    // excursion so the belly does not collapse on a tight fold.
    float u=excess/(strain>0.f ? .35f : .20f);
    float radius=1.f+copysignf(.24f+excess/sqrtf(1.f+u*u),strain);
    float ratio=radius*f.L/length;
    F3 centre=(a+c)*.25f+b*.5f;
    a=centre+ratio*(a-centre);
    b=centre+ratio*(b-centre);
    c=centre+ratio*(c-centre);
    return radius*f.L;
}
