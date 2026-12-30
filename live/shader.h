// Camera and instance rows match the Blood 3x4 layout. Vertical tan(fov/2)
// is 0.4. WebGPU depth is 1 - 1/d with a 1 m near plane, infinite far.
static const char wgsl[] =
"struct Vertex {\n"
"  @builtin(position) clip: vec4f,\n"
"  @location(0) normal: vec3f,\n"
"  @location(1) color: vec3f,\n"
"}\n"
"@group(0) @binding(0) var<uniform> view: array<vec4f, 3>;\n"
"@vertex fn vs(@location(0) p: vec3f, @location(1) n: vec3f,\n"
"              @location(2) x: vec4f, @location(3) y: vec4f,\n"
"              @location(4) z: vec4f, @location(5) rgb: vec3f) -> Vertex {\n"
"  let q = vec4f(p, 1);\n"
"  let w = vec4f(dot(x,q), dot(y,q), dot(z,q), 1);\n"
"  let d = -dot(view[2], w);\n"
"  let pos = vec4f(1.40625*dot(view[0],w), 2.5*dot(view[1],w), d-1, d);\n"
"  let normal = vec3f(dot(cross(y.xyz,z.xyz),n), dot(cross(z.xyz,x.xyz),n),\n"
"                     dot(cross(x.xyz,y.xyz),n));\n"
"  return Vertex(pos, normal, rgb);\n"
"}\n"
"@fragment fn fs(v: Vertex) -> @location(0) vec4f {\n"
"  let k = 0.3 + 0.7*max(0.,dot(normalize(v.normal),normalize(vec3f(-2,4,3))));\n"
"  return vec4f(v.color*k, 1);\n"
"}\n";
