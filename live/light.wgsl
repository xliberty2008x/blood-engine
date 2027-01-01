// Direct light of one rectangle that faces down, without textures or random samples.
// Lengths in metres, unit radiance, no occlusion. Sources of the formulas are in README.md.
const PI = 3.14159265359;

struct Lamp { at: vec3f, half: vec2f } // centre, half sizes along X and Z

// Part of the edge a-b above the horizon z = 0. The last two fields say what was cut.
struct Edge { a: vec3f, b: vec3f, enters: bool, leaves: bool, below: bool }
fn above(a: vec3f, b: vec3f) -> Edge {
  let low = 1e-4;
  let up = a.z > low;
  let stays = b.z > low;
  let cut = mix(a, b, (a.z - low) / select(1.0, a.z - b.z, up != stays));
  return Edge(select(cut, a, up), select(cut, b, stays), !up && stays, up && !stays, !up && !stays);
}

fn corner(i: u32, lamp: Lamp, p: vec3f, axes: mat3x3f) -> vec3f {
  let x = select(-1.0, 1.0, i == 1u || i == 2u);
  let z = select(-1.0, 1.0, i < 2u);
  return (lamp.at + vec3f(x * lamp.half.x, 0.0, z * lamp.half.y) - p) * axes;
}

// Any two directions that complete the unit normal n.
fn frame_of(n: vec3f) -> mat3x3f {
  let s = select(-1.0, 1.0, n.z >= 0.0);
  let a = -1.0 / (s + n.z);
  let b = n.x * n.y * a;
  return mat3x3f(vec3f(1.0 + s * n.x * n.x * a, s * b, -s * n.x), vec3f(b, s + n.y * n.y * a, -n.y), n);
}

// Angle of the point (x, y) above the X axis for y >= 0, from 0 to pi. It is atan2 to 2e-6 for less work.
fn turn(y: f32, x: f32) -> f32 {
  let side = abs(x);
  let t = min(y, side) / max(max(y, side), 1e-30);
  let u = t * t;
  let a = t * (0.99997722 + u * (-0.33262283 + u * (0.19354036 + u * (-0.11642644 + u * (0.05264731 + u * -0.01171912)))));
  let b = select(a, 0.5 * PI - a, y > side);
  return select(b, PI - b, x < 0.0);
}

fn arc(a: vec3f, b: vec3f) -> f32 {
  let c = cross(a, b);
  let s = length(c);
  return select(0.0, c.z * turn(s, dot(a, b)) / s, s > 1e-12);
}

// Radiance of a white matte point under the lamp: irradiance divided by pi.
fn lamp_matte(lamp: Lamp, p: vec3f, n: vec3f) -> f32 {
  if (p.y >= lamp.at.y) { return 0.0; }
  let h = lamp.at.y - p.y;
  let low = lamp.at.xz - lamp.half - p.xz;
  let high = lamp.at.xz + lamp.half - p.xz;
  let least = min(n.xz * low, n.xz * high);
  if (n.y * h + least.x + least.y > 1e-4) {
    // The whole lamp is above the horizon. Its sides run along X and Z, which makes the same sum short.
    // Sides at the low and the high Z, then at the low and the high X, each with the axis it is offset along.
    let side = vec4f(low.y, high.y, low.x, high.x);
    let r2 = h * h + side * side;
    let r = sqrt(r2);
    let size = (high - low).xxyy;
    let ends = (low * high).xxyy;
    let weight = vec4f(-1.0, 1.0, -1.0, 1.0) * (n.y * side - n.zzxx * h) / r;
    let y = r * size;
    let x = r2 + ends;
    return max(dot(weight, vec4f(turn(y.x, x.x), turn(y.y, x.y), turn(y.z, x.z), turn(y.w, x.w))), 0.0) / (2.0 * PI);
  }
  let axes = frame_of(n);
  var sum = 0.0;
  var first = vec3f(0.0);
  var last = vec3f(0.0);
  for (var i = 0u; i < 4u; i++) {
    let e = above(corner(i, lamp, p, axes), corner((i + 1u) % 4u, lamp, p, axes));
    if (e.below) { continue; }
    if (e.enters) { first = e.a; }
    if (e.leaves) { last = e.b; }
    sum += arc(e.a, e.b);
  }
  sum += arc(last, first); // the horizon closes what it has cut
  return max(sum, 0.0) / (2.0 * PI);
}

// Slope of the microfacet that mirrors l into v, in units of alpha.
fn slope(l: vec3f, v: vec3f, alpha: f32) -> vec2f {
  let h = normalize(l) + v;
  return h.xy / (h.z * alpha);
}

// Integral over a triangle (origin, a, b): x is the GGX slope density
// 1 / (pi (1 + s^2)^2), yz its first moment. Edges add up to the polygon.
fn wedge(a: vec2f, b: vec2f) -> vec3f {
  let e = b - a;
  let size = length(e);
  if (size < 1e-9) { return vec3f(0.0); }
  let t = e / size;
  let n = vec2f(t.y, -t.x);
  let d = dot(a, n);
  let q = sqrt(1.0 + d * d);
  let angle = turn(size * q, q * q + dot(a, t) * dot(b, t));
  return vec3f(d, -n) * angle / (2.0 * PI * q);
}

fn smith(c: f32, alpha: f32) -> f32 {
  return 0.5 * sqrt(1.0 + alpha * alpha * (1.0 - c * c) / (c * c)) - 0.5;
}

struct Gloss { light: f32, facing: f32 } // share of the mirror lobe on the lamp, cosine for Fresnel

// GGX with height-correlated Smith masking. v points to the eye.
fn lamp_gloss(lamp: Lamp, p: vec3f, n: vec3f, v: vec3f, roughness: f32) -> Gloss {
  let axes = frame_of(n);
  var eye = v * axes;
  eye = normalize(vec3f(eye.xy, max(eye.z, 1e-3)));
  let ray = vec3f(-eye.xy, eye.z);
  let alpha = max(roughness * roughness, 1e-3);
  var sum = vec3f(0.0);
  if (p.y < lamp.at.y) {
    var first = vec3f(0.0);
    var last = vec3f(0.0);
    var closed = true;
    for (var i = 0u; i < 5u; i++) {
      var e: Edge;
      if (i < 4u) {
        e = above(corner(i, lamp, p, axes), corner((i + 1u) % 4u, lamp, p, axes));
        if (e.below) { continue; }
        if (e.enters) { first = e.a; }
        if (e.leaves) { last = e.b; closed = false; }
      } else {
        if (closed) { break; }
        e.a = last;
        e.b = first;
      }
      // Lines bend in slope space. Split the edge where it passes closest to the mirror ray,
      // there the lobe is, so a sharp glare keeps the exact outline of the lamp.
      let across = cross(e.a, e.b);
      let from_a = dot(cross(e.a, ray), across);
      let from_b = dot(cross(ray, e.b), across);
      let part = select(0.5, clamp(from_a / (from_a + from_b), 0.0, 1.0), from_a + from_b > 0.0);
      let a = slope(e.a, eye, alpha);
      let m = slope(mix(e.a, e.b, part), eye, alpha);
      let b = slope(e.b, eye, alpha);
      sum += wedge(a, m) + wedge(m, b);
    }
  }
  if (sum.x < 1e-7) { return Gloss(0.0, eye.z); }
  // The mean facet stands for the whole lobe in masking and Fresnel.
  let h = normalize(vec3f(alpha * sum.yz / sum.x, 1.0));
  let facing = clamp(dot(h, eye), 0.0, 1.0);
  let out = max((2.0 * facing * h - eye).z, 0.01);
  let seen = sum.x + alpha * dot(sum.yz, eye.xy) / eye.z;
  return Gloss(clamp(seen, 0.0, 1.0) / (1.0 + smith(eye.z, alpha) + smith(out, alpha)), facing);
}

// Unpolarised reflection of a clear coat with refractive index ior.
fn coat(c: f32, ior: f32) -> f32 {
  let g = sqrt(ior * ior - 1.0 + c * c);
  let a = (g - c) / (g + c);
  let b = (c * (g + c) - 1.0) / (c * (g - c) + 1.0);
  return 0.5 * a * a * (1.0 + b * b);
}

// surface: mirror share, refractive index, roughness, as in reference/.
struct Light { matte: vec3f, glare: f32 }
// A program for things without a coat and a mirror sets it to false and loses the whole glare.
override COAT: bool = true;

fn lit(lamp: Lamp, p: vec3f, n: vec3f, v: vec3f, albedo: vec3f, surface: vec3f) -> Light {
  // Without a coat and a mirror there is nothing to glare.
  if (!COAT || (surface.x == 0.0 && surface.y == 1.0)) { return Light(albedo * lamp_matte(lamp, p, n), 0.0); }
  let gloss = lamp_gloss(lamp, p, n, v, surface.z);
  let mirror = mix(coat(gloss.facing, surface.y), 1.0, surface.x);
  let base = 1.0 - mix(coat(max(dot(n, v), 0.0), surface.y), 1.0, surface.x);
  return Light(albedo * base * lamp_matte(lamp, p, n), mirror * gloss.light);
}

// Linear light to an sRGB screen. Bright spots keep their gradient, dark cloth stays above black.
fn screen(light: vec3f) -> vec3f {
  let c = light / (1.0 + light);
  return select(1.055 * pow(c, vec3f(1.0 / 2.4)) - 0.055, 12.92 * c, c <= vec3f(0.0031308));
}
