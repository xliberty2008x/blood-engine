// Camera and instance rows match the Blood 3x4 layout. Vertical tan(fov/2)
// is 0.4. WebGPU depth is 1 - 1/d with a 1 m near plane, infinite far.
struct Vertex {
  @builtin(position) clip: vec4f,
  @location(0) @interpolate(perspective, centroid) normal: vec3f,
  @location(1) color: vec3f,
  @location(2) @interpolate(perspective, centroid) at: vec3f,
  @location(3) @interpolate(flat) surface: vec3f,
}
struct View {
  rows: array<vec4f, 3>,
  lamp: vec4f, // centre, radiance
  size: vec4f, // half sizes along X and Z, exposure, number of blocking spheres
}
@group(0) @binding(0) var<uniform> view: View;
// A point of a mesh, put where its copy stands.
fn stand(p: vec3f, n: vec3f, x: vec4f, y: vec4f, z: vec4f, rgb: vec3f, surface: vec3f) -> Vertex {
  let q = vec4f(p, 1);
  let w = vec4f(dot(x,q), dot(y,q), dot(z,q), 1);
  let d = -dot(view.rows[2], w);
  let pos = vec4f(1.40625*dot(view.rows[0],w), 2.5*dot(view.rows[1],w), d-1, d);
  let normal = vec3f(dot(cross(y.xyz,z.xyz),n), dot(cross(z.xyz,x.xyz),n),
                     dot(cross(x.xyz,y.xyz),n));
  return Vertex(pos, normal, rgb, w.xyz, surface);
}
@vertex fn vs(@location(0) p: vec3f, @location(1) n: vec3f,
              @location(2) x: vec4f, @location(3) y: vec4f,
              @location(4) z: vec4f, @location(5) rgb: vec3f,
              @location(6) surface: vec3f) -> Vertex {
  return stand(p, n, x, y, z, rgb, surface);
}
fn shade(v: Vertex) -> vec3f {
  let n = normalize(v.normal);
  if (view.size.x == 0.0) {
    return v.color * (0.3 + 0.7*max(0.,dot(n,normalize(vec3f(-2,4,3)))));
  }
  let rows = view.rows;
  let eye = -(rows[0].xyz*rows[0].w + rows[1].xyz*rows[1].w + rows[2].xyz*rows[2].w);
  let lamp = Lamp(view.lamp.xyz, view.size.xy);
  let way = normalize(eye - v.at);
  let spheres = u32(view.size.w);
  // A hundredth of a percent of white, about a third of one screen level in the dark.
  let least = 1e-4 / max(view.lamp.w * view.size.z, 1e-9);
  var light = lit_past(lamp, v.at, n, way, v.color, v.surface, spheres, 8u, least);
  // The length is asked first and on its own: Mesa 25.2 lavapipe crashes when only some pixels ask for it.
  if (arrayLength(&blockers) > 1u) {
    let share = mirror_share(max(dot(n, way), 0.0), v.surface);
    if (share > 0.0) { light += share * mirrored(lamp, v.at, reflect(-way, n), spheres, least / share); }
  }
  return view.lamp.w * light;
}
@fragment fn fs(v: Vertex) -> @location(0) vec4f {
  let light = shade(v);
  return vec4f(select(screen(light * view.size.z), light, view.size.x == 0.0), 1);
}
@fragment fn linear(v: Vertex) -> @location(0) vec4f { return vec4f(shade(v), 1); }
