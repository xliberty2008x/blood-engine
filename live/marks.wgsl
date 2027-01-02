// Only for reading back what bend() made, a program of its own has no use for it. Every vertex lands on
// one pixel, 256 to a row and 256 rows, and leaves its place and normal there.
struct Mark {
  @builtin(position) clip: vec4f,
  @location(0) @interpolate(flat) at: vec3f,
  @location(1) @interpolate(flat) normal: vec3f,
}
struct Marks { @location(0) at: vec4f, @location(1) normal: vec4f }
@vertex fn vs_mark(@builtin(vertex_index) i: u32, @location(0) p: vec3f, @location(1) n: vec3f,
                   @location(7) weights: vec4f, @location(8) joints: vec4u) -> Mark {
  let b = bend(p, n, weights, joints);
  let pixel = vec2f(f32(i%256u), f32(i/256u%256u)) + 0.5;
  return Mark(vec4f(pixel.x/128 - 1, 1 - pixel.y/128, 0, 1), b.at, b.normal);
}
@fragment fn fs_mark(m: Mark) -> Marks { return Marks(vec4f(m.at, 1), vec4f(m.normal, 1)); }
