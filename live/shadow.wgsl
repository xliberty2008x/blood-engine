// How much of the lamp a point sees past spheres, boxes and thin rods. No shadow map, no random samples.
// The lamp is cut into strips along X. On a strip both the light and the shadow of a convex
// thing have closed forms, across the strip a box edge gives its covered share.
@group(0) @binding(1) var<storage, read> blockers: array<vec4f>;
// Spheres first, then centre and half sizes of boxes, then colour and material of each in the same order.
// A rod stands among the boxes as its two ends, each with a radius as the last number. A box has zeros there.
fn boxes_after(spheres: u32) -> u32 { return (arrayLength(&blockers) - 3u * spheres) / 4u; }

const NEAR = 8u; // blockers that can shade one point at once

// Integral of (a + b x) / (x x + r r)^2 from u to w, the light of a part of a strip on a tilted surface.
fn strip(u: f32, w: f32, r: f32, a: f32, b: f32) -> f32 {
  let r2 = r * r;
  let p = 1.0 / (u * u + r2);
  let q = 1.0 / (w * w + r2);
  // Two arctangents make one angle.
  return a * (w * q - u * p + turn(r * (w - u), r2 + u * w) / r) / (2.0 * r2) - 0.5 * b * (q - p);
}

struct Cut { start: f32, to: f32, share: f32 } // part of the strip in shade, share of its width
const CLEAR = Cut(0.0, 0.0, 0.0);

// c is the centre from the point, the strip runs at height h and depth z.
fn sphere_cut(c: vec3f, n: vec3f, radius: f32, h: f32, z: f32) -> Cut {
  let far = dot(c, c) - radius * radius;
  if (far <= 1e-4 * radius * radius) {
    // Either the surface of the sphere itself or a surface that it touches.
    if (dot(c, n) > 0.0) { return Cut(-1e9, 1e9, 1.0); }
    return CLEAR;
  }
  let r2 = h * h + z * z;
  let m = c.y * h + c.z * z;
  // Tangent rays satisfy (c.x x + m)^2 = far (x x + r2).
  let q2 = c.x * c.x - far;
  let q1 = c.x * m;
  let q0 = m * m - far * r2;
  let disc = q1 * q1 - q2 * q0;
  if (disc <= 0.0) { return CLEAR; }
  // Roots without subtracting close numbers when the rim points along the lamp.
  let w = -(q1 + select(-1.0, 1.0, q1 >= 0.0) * sqrt(disc));
  let one = w / select(q2, 1e-12, abs(q2) < 1e-12);
  let two = q0 / select(w, 1e-12, abs(w) < 1e-12);
  let low = min(one, two);
  let high = max(one, two);
  if (q2 < 0.0) {
    if (0.5 * (low + high) * c.x + m <= 0.0) { return CLEAR; } // behind the point
    return Cut(low, high, 1.0);
  }
  if (c.x > 0.0) { return Cut(high, 1e9, 1.0); }
  return Cut(-1e9, low, 1.0);
}

fn box_cut(c: vec3f, half: vec3f, h: f32, z: f32, width: f32) -> Cut {
  let low = c - half;
  let high = c + half;
  let y0 = max(low.y, 1e-5);
  let y1 = min(high.y, h);
  if (y1 <= y0) { return CLEAR; }
  // Shadow of the YZ side on the lamp plane, then the part of the strip under it.
  let a = min(low.z / y0, low.z / y1) * h;
  let b = max(high.z / y0, high.z / y1) * h;
  let start = max(a, z - 0.5 * width);
  let to = min(b, z + 0.5 * width);
  if (to <= start) { return CLEAR; }
  // Heights at which the ray to the middle of that part is inside the side.
  let s = 0.5 * (start + to) / h;
  var u = y0;
  var v = y1;
  if (abs(s) > 1e-6) {
    u = max(u, min(low.z / s, high.z / s));
    v = min(v, max(low.z / s, high.z / s));
  }
  if (v <= u) { return CLEAR; }
  return Cut(min(low.x / u, low.x / v) * h, max(high.x / u, high.x / v) * h, (to - start) / width);
}

// Mean of max(0, u) while u goes straight from a to b.
fn ramp(a: f32, b: f32) -> f32 {
  let high = max(a, b);
  let low = min(a, b);
  if (high <= 0.0) { return 0.0; }
  if (low >= 0.0) { return 0.5 * (a + b); }
  return 0.5 * high * high / (high - low);
}

// A shape on the lamp plane, side by side: its area over the strip and how far it reaches there.
struct Outline { area: f32, low: f32, high: f32 }
fn outline(t: Outline, a: vec2f, b: vec2f, x: vec2f, z: vec2f) -> Outline {
  let z0 = clamp(a.y, z.x, z.y);
  let z1 = clamp(b.y, z.x, z.y);
  if (z0 == z1) { return t; }
  let slope = (b.x - a.x) / (b.y - a.y);
  let p = a.x + slope * (z0 - a.y);
  let q = a.x + slope * (z1 - a.y);
  let mean = x.x + ramp(p - x.x, q - x.x) - ramp(p - x.y, q - x.y);
  return Outline(t.area + mean * (z1 - z0), min(t.low, min(p, q)), max(t.high, max(p, q)));
}

// How far an end reaches over each of the four planes through the point and the sides of the strip.
fn over(end: vec4f, h: f32, x: vec2f, z: vec2f) -> vec4f {
  return vec4f(end.x * h - x.x * end.y, x.y * end.y - end.x * h, end.z * h - z.x * end.y, z.y * end.y - end.z * h)
    / sqrt(h * h + vec4f(x * x, z * z)) + end.w;
}

const ARC = 8; // corners on each round end

// The outline of a rod while its corners come one after another. Keeping them in an array would be shorter, but on a
// graphics card any large array slows the whole shader down, also where there is no rod (measured on Apple M3 Pro).
struct Pen { t: Outline, first: vec2f, last: vec2f, begun: bool }
fn draw_to(pen: ptr<function, Pen>, direction: vec3f, h: f32, x: vec2f, z: vec2f) {
  let next = direction.xz * (h / direction.y);
  if ((*pen).begun) { (*pen).t = outline((*pen).t, (*pen).last, next, x, z); } else { (*pen).first = next; (*pen).begun = true; }
  (*pen).last = next;
}

fn horizon(a: vec3f, b: vec3f, low: f32) -> vec3f {
  let edge = mix(a, b, (low - a.y) / (b.y - a.y));
  return vec3f(edge.x, low, edge.z);
}

// A thin rod with round ends, each given as its centre from the point and its radius. Its outline is an arc of
// either end and two straight sides that touch both. Near its prolongation one end hides the other.
// x holds the two ends of the strip.
fn rod_cut(one: vec4f, two: vec4f, h: f32, z: f32, width: f32, x: vec2f) -> Cut {
  let strip_z = vec2f(z - 0.5 * width, z + 0.5 * width);
  // Wholly beyond one of those planes there is no shadow on the strip.
  if (any(max(over(one, h, x, strip_z), over(two, h, x, strip_z)) <= vec4f(0.0))) { return CLEAR; }
  // What is above the lamp gives no shadow.
  let high = 0.999 * h;
  if (min(one.y, two.y) >= high) { return CLEAR; }
  var near_end = one;
  var far_end = two;
  if (one.y > high) { near_end = mix(two, one, (high - two.y) / (one.y - two.y)); }
  if (two.y > high) { far_end = mix(one, two, (high - one.y) / (two.y - one.y)); }
  let axis = normalize(two.xyz - one.xyz);
  let across = cross(one.xyz, axis);
  let far = length(across);
  var n = across / max(far, 1e-9);
  if (far < 1e-6) { n = normalize(cross(axis, select(vec3f(1.0, 0.0, 0.0), vec3f(0.0, 0.0, 1.0), abs(axis.x) > 0.7))); }

  let low = 1e-3; // of the horizon
  var pen = Pen(Outline(0.0, 1e9, -1e9), vec2f(0.0), vec2f(0.0), false);
  var start = vec3f(0.0);
  var before = vec3f(0.0);
  for (var e = 0; e < 2; e++) {
    let end = select(near_end, far_end, e == 1);
    let side = select(-1.0, 1.0, e == 1);
    let away = max(length(end.xyz), 1.0001 * end.w);
    let view = end.xyz / away;
    // The rim of the sphere that the point sees, outwards along the rod and across it.
    let rim = sqrt(1.0 - end.w * end.w / (away * away));
    let middle = view * rim;
    let out = side * end.w / away * cross(view, n) * sign(dot(cross(view, n), axis));
    let up = end.w / away * n;
    // Where the straight sides touch the rim, exact for a rod of one thickness.
    let edge = clamp(side * dot(axis, view) * end.w / (max(far, 1e-9) * rim), -1.0, 1.0);
    let step = 2.0 * acos(edge) / f32(ARC - 1);
    let turned = vec2f(cos(step), -side * sin(step));
    // Inner corners stand out a little, so that the area of the arc is right.
    let wide = select(1.0, pow(step / sin(step), f32(ARC - 1) / f32(2 * ARC - 4)), step > 1e-3);
    var at = vec2f(edge, side * sqrt(1.0 - edge * edge)); // cosine and sine of the corner
    for (var i = 0; i < ARC; i++) {
      let corner = middle + select(1.0, wide, i > 0 && i < ARC - 1) * (out * at.x + up * at.y);
      // Keep what is above the horizon.
      if (e + i == 0) { start = corner; } else if ((corner.y >= low) != (before.y >= low)) { draw_to(&pen, horizon(before, corner, low), h, x, strip_z); }
      if (corner.y >= low) { draw_to(&pen, corner, h, x, strip_z); }
      before = corner;
      at = vec2f(at.x * turned.x - at.y * turned.y, at.x * turned.y + at.y * turned.x);
    }
  }
  if ((start.y >= low) != (before.y >= low)) { draw_to(&pen, horizon(before, start, low), h, x, strip_z); }
  if (!pen.begun) { return CLEAR; }
  let t = outline(pen.t, pen.last, pen.first, x, strip_z);
  let from_ = max(x.x, t.low);
  let to = min(x.y, t.high);
  if (to <= from_) { return CLEAR; }
  return Cut(from_, to, min(1.0, abs(t.area) / ((to - from_) * width)));
}

// All rays from the point to the lamp: the middle and the half width of what they cover on the plane
// of the lamp together with the point itself, and the height of that plane.
struct Beam { middle: vec2f, reach: vec2f, h: f32 }

// Whether a box can be in the beam. Up to the top of the box the beam covers no more than there.
fn meets(beam: Beam, c: vec3f, half: vec3f) -> bool {
  let top = c.y + half.y;
  let up = min(top / beam.h, 1.0);
  return top > 1e-5 && c.y - half.y < beam.h && all(abs(c.xz - up * beam.middle) <= up * beam.reach + half.xz);
}

// The box around a blocker, its centre from the point.
struct Bulk { c: vec3f, half: vec3f }
fn bulk(i: u32, p: vec3f, spheres: u32) -> Bulk {
  if (i < spheres) { return Bulk(blockers[i].xyz - p, blockers[i].www); }
  let one = blockers[2u * i - spheres];
  let two = blockers[2u * i - spheres + 1u];
  if (one.w > 0.0) { return Bulk(0.5 * (two.xyz + one.xyz) - p, 0.5 * abs(two.xyz - one.xyz) + max(two.w, one.w)); }
  return Bulk(one.xyz - p, two.xyz);
}

// Numbers of the near blockers, sixteen bits each. Not an array, for the same reason as Pen.
struct Near { things: vec4u, count: u32 }
fn thing(near: Near, j: u32) -> u32 { return (near.things[j >> 1u] >> (16u * (j & 1u))) & 0xffffu; }
fn put(near: ptr<function, Near>, j: u32, i: u32) {
  let shift = 16u * (j & 1u);
  (*near).things[j >> 1u] = ((*near).things[j >> 1u] & ~(0xffffu << shift)) | (i << shift);
}

// A full list gives up its farthest blocker, near ones shade the most.
fn keep(near: ptr<function, Near>, i: u32, b: Bulk, p: vec3f, spheres: u32) {
  if ((*near).count < NEAR) {
    put(near, (*near).count, i);
    (*near).count++;
    return;
  }
  var at = NEAR;
  var gap = length(max(abs(b.c) - b.half, vec3f(0.0)));
  for (var j = 0u; j < NEAR; j++) {
    let other = bulk(thing(*near, j), p, spheres);
    let its = length(max(abs(other.c) - other.half, vec3f(0.0)));
    if (its > gap) { gap = its; at = j; }
  }
  if (at < NEAR) { put(near, at, i); }
}

// Share of the lamp's light on a matte surface that arrives, from 0 to 1.
fn lamp_seen(lamp: Lamp, p: vec3f, n: vec3f, spheres: u32, strips: u32) -> f32 {
  let h = lamp.at.y - p.y;
  if (h <= 0.0) { return 1.0; }
  let boxes = boxes_after(spheres);
  let low = min(lamp.at.xz - p.xz - lamp.half, vec2f(0.0));
  let high = max(lamp.at.xz - p.xz + lamp.half, vec2f(0.0));
  let beam = Beam(0.5 * (low + high), 0.5 * (high - low), h);
  var near = Near();
  for (var i = 0u; i < spheres; i++) {
    let ball = blockers[i];
    let c = ball.xyz - p;
    if (meets(beam, c, ball.www) && dot(c, n) + 0.999 * ball.w > 0.0) { keep(&near, i, Bulk(c, ball.www), p, spheres); }
  }
  for (var i = spheres; i < spheres + boxes; i++) {
    // The box around a rod is enough to choose what is near.
    let b = bulk(i, p, spheres);
    if (meets(beam, b.c, b.half) && dot(b.c, n) + 0.999 * dot(b.half, abs(n)) > 0.0) { keep(&near, i, b, p, spheres); }
  }
  if (near.count == 0u) { return 1.0; }
  let step = 2.0 * lamp.half.y / f32(strips);
  let middle = lamp.at.x - p.x;
  var whole = 0.0;
  var shade = 0.0;
  for (var s = 0u; s < strips; s++) {
    let z = lamp.at.z - p.z - lamp.half.y + (f32(s) + 0.5) * step;
    let r = sqrt(h * h + z * z);
    let a = n.y * h + n.z * z;
    // Only the part above the horizon of the surface gives light.
    var start = middle - lamp.half.x;
    var to = middle + lamp.half.x;
    if (n.x > 1e-5) { start = max(start, -a / n.x); } else if (n.x < -1e-5) { to = min(to, -a / n.x); } else if (a <= 0.0) { continue; }
    if (to <= start) { continue; }
    var cuts: array<Cut, NEAR>;
    var found = 0;
    for (var j = 0u; j < near.count; j++) {
      let i = thing(near, j);
      var cut: Cut;
      if (i < spheres) {
        let ball = blockers[i];
        cut = sphere_cut(ball.xyz - p, n, ball.w, h, z);
      } else {
        let k = spheres + 2u * (i - spheres);
        let one = blockers[k];
        let two = blockers[k + 1u];
        if (one.w > 0.0) { cut = rod_cut(one - vec4f(p, 0.0), two - vec4f(p, 0.0), h, z, step, vec2f(start, to)); }
        else { cut = box_cut(one.xyz - p, two.xyz, h, z, step); }
      }
      cut.start = max(cut.start, start);
      cut.to = min(cut.to, to);
      if (cut.to <= cut.start || cut.share <= 0.0) { continue; }
      // In order of their start, so that overlapping shadows count once.
      var at = found;
      for (; at > 0 && cuts[at - 1].start > cut.start; at--) { cuts[at] = cuts[at - 1]; }
      cuts[at] = cut;
      found++;
    }
    whole += strip(start, to, r, a, n.x);
    var done = start;
    for (var i = 0; i < found; i++) {
      let begin = max(cuts[i].start, done);
      if (cuts[i].to <= begin) { continue; }
      shade += cuts[i].share * strip(begin, cuts[i].to, r, a, n.x);
      done = cuts[i].to;
    }
  }
  if (whole <= 0.0) { return 1.0; }
  return clamp(1.0 - shade / whole, 0.0, 1.0);
}

// The glare looks at the part of the lamp around the mirror direction, wider on a rough surface.
fn glare_seen(lamp: Lamp, p: vec3f, n: vec3f, v: vec3f, roughness: f32, spheres: u32) -> f32 {
  let r = reflect(-v, n);
  let h = lamp.at.y - p.y;
  let way = h / max(r.y, 0.05);
  let low = lamp.at.xz - lamp.half;
  let high = lamp.at.xz + lamp.half;
  let spread = vec2f(max(roughness * roughness, 0.002) * way);
  let aim = clamp(p.xz + r.xz * way, low, high);
  let start = max(aim - spread, low);
  let to = min(aim + spread, high);
  let part = Lamp(vec3f(0.5 * (start.x + to.x), lamp.at.y, 0.5 * (start.y + to.y)), max(0.5 * (to - start), vec2f(1e-4)));
  return lamp_seen(part, p, n, spheres, 3u);
}

// Light of the lamp at a point with the shadows in it. What gives less than least has no shadow worth its time.
fn lit_past(lamp: Lamp, p: vec3f, n: vec3f, v: vec3f, albedo: vec3f, surface: vec3f, spheres: u32, strips: u32, least: f32) -> vec3f {
  let light = lit(lamp, p, n, v, albedo, surface);
  var seen = vec2f(1.0);
  if (max(light.matte.r, max(light.matte.g, light.matte.b)) > least) { seen.x = lamp_seen(lamp, p, n, spheres, strips); }
  if (light.glare > least) { seen.y = glare_seen(lamp, p, n, v, surface.z, spheres); }
  return light.matte * seen.x + light.glare * seen.y;
}
