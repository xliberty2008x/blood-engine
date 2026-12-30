# Шейдер кадру

Браузер може передати текст файла `.work/live/frame.wgsl` у `createShaderModule`.
`run.sh` дістає єдиний блок WGSL нижче перед збіркою. C23 вбудовує той самий файл без змін.

Група 0, прив’язка 0 містить три рядки матриці камери. Атрибути 0 і 1 — положення
і нормаль вершини. Атрибути 2–4 — рядки матриці копії, 5 — її колір RGB.
Вектор нормалі перетворюється матрицею алгебраїчних доповнень.

```wgsl
// Camera and instance rows match the Blood 3x4 layout. Vertical tan(fov/2)
// is 0.4. WebGPU depth is 1 - 1/d with a 1 m near plane, infinite far.
struct Vertex {
  @builtin(position) clip: vec4f,
  @location(0) normal: vec3f,
  @location(1) color: vec3f,
}
@group(0) @binding(0) var<uniform> view: array<vec4f, 3>;
@vertex fn vs(@location(0) p: vec3f, @location(1) n: vec3f,
              @location(2) x: vec4f, @location(3) y: vec4f,
              @location(4) z: vec4f, @location(5) rgb: vec3f) -> Vertex {
  let q = vec4f(p, 1);
  let w = vec4f(dot(x,q), dot(y,q), dot(z,q), 1);
  let d = -dot(view[2], w);
  let pos = vec4f(1.40625*dot(view[0],w), 2.5*dot(view[1],w), d-1, d);
  let normal = vec3f(dot(cross(y.xyz,z.xyz),n), dot(cross(z.xyz,x.xyz),n),
                     dot(cross(x.xyz,y.xyz),n));
  return Vertex(pos, normal, rgb);
}
@fragment fn fs(v: Vertex) -> @location(0) vec4f {
  let k = 0.3 + 0.7*max(0.,dot(normalize(v.normal),normalize(vec3f(-2,4,3))));
  return vec4f(v.color*k, 1);
}
```
