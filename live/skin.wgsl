// A mesh that bends with a skeleton. rig_pose makes the matrices, three rows of 3x4 a joint. They lie in a
// uniform buffer: in WebGPU's compatibility mode a vertex stage may have no storage buffer at all.
const JOINTS = 128u; // as in body.blood and frame.c
@group(1) @binding(0) var<uniform> bones: array<vec4f, 3u*JOINTS>;

struct Bent { at: vec3f, normal: vec3f }
// The same as rig.skin. The four weights add up to one.
fn bend(p: vec3f, n: vec3f, weights: vec4f, joints: vec4u) -> Bent {
  var x = vec4f();
  var y = vec4f();
  var z = vec4f();
  for (var i = 0u; i < 4u; i++) {
    let row = 3u*joints[i];
    x += weights[i]*bones[row];
    y += weights[i]*bones[row+1u];
    z += weights[i]*bones[row+2u];
  }
  let q = vec4f(p, 1);
  return Bent(vec3f(dot(x,q), dot(y,q), dot(z,q)),
              normalize(vec3f(dot(x.xyz,n), dot(y.xyz,n), dot(z.xyz,n))));
}
@vertex fn vs_bent(@location(0) p: vec3f, @location(1) n: vec3f,
                   @location(2) x: vec4f, @location(3) y: vec4f,
                   @location(4) z: vec4f, @location(5) rgb: vec3f,
                   @location(6) surface: vec3f,
                   @location(7) weights: vec4f, @location(8) joints: vec4u) -> Vertex {
  let b = bend(p, n, weights, joints);
  return stand(b.at, b.normal, x, y, z, rgb, surface);
}
