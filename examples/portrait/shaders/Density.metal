// Sample the same solved centre lines for the key light at every LOD.
// Deposit projected cylinder area at segment midpoints with trilinear
// weights. Integer accumulation is independent of GPU scheduling.
kernel void depositCoat(uint rank [[thread_position_in_grid]],constant View& v [[buffer(1)]],
                        device atomic_uint *field [[buffer(0)]],
                        device const FreeFiber *free [[buffer(10)]],
                        device const SolvedFiber *solved [[buffer(11)]],
                        constant uint &count [[buffer(2)]]) {
    uint k=rank*6u;
    Fiber f=tuftResult(free[k],solved[k]);
    float3 light=rotateY(v.key.xyz,-v.motion.y);
    float scale=2.f*f.radius*float(min(6u,count-k))*cellsPerUnit*cellsPerUnit*fixedCoverage;
    for(uint j=0;j<3;j++){
        float3 a=fiberKnot(f,j), b=fiberKnot(f,j+1);
        float3 index=lightGrid(globalPoint(.5f*(a+b),v),v)*float(volumeN)-.5f;
        float3 w=fract(index);
        int3 base=int3(floor(index));
        float area=scale*length(cross(b-a,light))*fibreRadius((float(j)+.5f)/3.f,f.shade.x);
        for(int z=0;z<2;z++)for(int y=0;y<2;y++)for(int x=0;x<2;x++){
            int3 cell=base+int3(x,y,z);
            if(any(cell<0)||any(cell>=int(volumeN)))continue;
            float factor=(x?w.x:1.f-w.x)*(y?w.y:1.f-w.y)*(z?w.z:1.f-w.z);
            uint fixed=uint(round(factor*area));
            uint idx=uint(cell.x)+volumeN*(uint(cell.y)+volumeN*uint(cell.z));
            if(fixed){
                atomic_fetch_add_explicit(field+2u*idx,fixed,memory_order_relaxed);
                // Accumulate shared film in the same quantised units, before
                // interpolation. Even in mixed cells the wet fraction stays bounded.
                uint water=uint(round(fixed*saturate(f.wet)));
                if(water)atomic_fetch_add_explicit(field+2u*idx+1u,water,memory_order_relaxed);
            }
        }
    }
}

// Texels contain incoming coverage up to the middle of the cell.
// This leaves the air in front of a strand transparent.
kernel void integrateCoat(uint2 xy [[thread_position_in_grid]],
                          device const uint2 *field [[buffer(0)]],
                          texture3d<half,access::write> density [[texture(0)]]) {
    uint idx=xy.x+xy.y*volumeN;
    float2 sum=0;
    for(uint z=0;z<volumeN;z++,idx+=volumeN*volumeN){
        float2 a=float2(field[idx])/fixedCoverage;
        density.write(half4(half2(sum+.5f*a),0.h,0.h),uint3(xy,z));
        sum+=a;
    }
}
