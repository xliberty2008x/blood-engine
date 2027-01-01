// How much of the lamp a point sees past spheres, boxes and thin rods. No shadow map, no random samples.
// The lamp is cut into strips along X. On a strip both the light and the shadow of a convex
// thing have closed forms, across the strip a box edge gives its covered share.
@group(0) @binding(1) var<storage, read> blockers: array<vec4f>;
// Spheres first, then centre and half sizes of boxes, then colour and material of each in the same order.
// A rod stands among the boxes as its two ends, each with a radius as the last number. A box has zeros there.
fn boxes_after(spheres: u32) -> u32 { return (arrayLength(&blockers) - 3u * spheres) / 4u; }

const NEAR = 8; // blockers that can shade one point at once

// Integral of (a + b x) / (x x + r2)^2, the light of a strip on a tilted surface.
fn strip(x: f32, r2: f32, a: f32, b: f32) -> f32 {
  let r = sqrt(r2);
  let q = 1.0 / (x * x + r2);
  return a * (x * q + atan(x / r) / r) / (2.0 * r2) - 0.5 * b * q;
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

// Mean length that the segment left to right shares with low to high, while its ends go straight from .x to .y.
fn overlap(left: vec2f, right: vec2f, low: f32, high: f32) -> f32 {
  return max(0.0, ramp(right.x - low, right.y - low) - ramp(right.x - high, right.y - high)
                - ramp(left.x - low, left.y - low) + ramp(left.x - high, left.y - high));
}

// The part of a range where value + slope * t is positive.
fn where_positive(range: vec2f, value: f32, slope: f32) -> vec2f {
  if (abs(slope) < 1e-9) { return select(vec2f(1.0, 0.0), range, value > 0.0); }
  let root = -value / slope;
  return select(vec2f(range.x, min(range.y, root)), vec2f(max(range.x, root), range.y), slope > 0.0);
}

// Between the two planes that touch the rod: q points to its axis, n is square to both, sine is radius over distance.
// Edges of the shadow on the lamp plane where the first coordinate is x. One may lie beyond the horizon.
fn rod_edges(q: vec3f, n: vec3f, sine: f32, x: f32, h: f32) -> vec2f {
  let cosine = sqrt(1.0 - sine * sine);
  var edges = vec2f(-1e6, 1e6);
  for (var i = 0; i < 2; i++) {
    let g = q * sine + n * select(-cosine, cosine, i == 1);
    edges = where_positive(edges, g.x * x + g.y * h, g.z);
  }
  return edges;
}

// A thin rod between two ends with a radius at each, both from the point. Seen from there it covers a straight
// band on the lamp plane. The share is its exact area over the strip, between from_x and to_x.
fn rod_cut(one: vec4f, two: vec4f, h: f32, z: f32, width: f32, from_x: f32, to_x: f32) -> Cut {
  let axis = normalize(two.xyz - one.xyz);
  // Round ends cover as much as a rod longer by this.
  let a = one.xyz - 0.785 * one.w * axis;
  let b = two.xyz + 0.785 * two.w * axis;
  // Only the part between the point and the lamp.
  let low = 1e-3 * h;
  let high = 0.999 * h;
  if (max(a.y, b.y) <= low || min(a.y, b.y) >= high) { return CLEAR; }
  let d = b - a;
  var t0 = 0.0;
  var t1 = 1.0;
  if (abs(d.y) > 1e-6) {
    let s = (low - a.y) / d.y;
    let t = (high - a.y) / d.y;
    t0 = max(t0, min(s, t));
    t1 = min(t1, max(s, t));
  }
  let first = a + d * t0;
  let last = a + d * t1;
  let A = first.xz * (h / first.y);
  let B = last.xz * (h / last.y);
  let e = B - A;
  let side = a - dot(a, axis) * axis;
  let far = length(side);
  if (length(e) < 1e-5 || far < 1e-6) { return CLEAR; }
  let q = side / far;
  let n = cross(q, axis);
  let sine = min(mix(vec2f(one.w), vec2f(two.w), vec2f(t0, t1)) / far, vec2f(0.999));
  let z0 = z - 0.5 * width;
  let z1 = z + 0.5 * width;
  if (abs(e.x) >= abs(e.y)) {
    // Mostly along the strip: first only the part where the band lies over it, both conditions are straight.
    let p = rod_edges(q, n, sine.x, A.x, h);
    let r = rod_edges(q, n, sine.y, B.x, h);
    var part = where_positive(vec2f(0.0, 1.0), p.y - z0, r.y - p.y);
    part = where_positive(part, z1 - p.x, p.x - r.x);
    let ends = A.x + e.x * part;
    let start = max(from_x, min(ends.x, ends.y));
    let to = min(to_x, max(ends.x, ends.y));
    if (part.y <= part.x || to <= start) { return CLEAR; }
    let at = (vec2f(start, to) - A.x) / e.x;
    return Cut(start, to, overlap(mix(p.xx, r.xx, at), mix(p.yy, r.yy, at), z0, z1) / width);
  }
  // Mostly across it.
  let s0 = max(z0, min(A.y, B.y));
  let s1 = min(z1, max(A.y, B.y));
  if (s1 <= s0) { return CLEAR; }
  let p = rod_edges(q.zyx, n.zyx, sine.x, A.y, h);
  let r = rod_edges(q.zyx, n.zyx, sine.y, B.y, h);
  let at = (vec2f(s0, s1) - A.y) / e.y;
  let left = mix(p.xx, r.xx, at);
  let right = mix(p.yy, r.yy, at);
  let start = max(from_x, min(left.x, left.y));
  let to = min(to_x, max(right.x, right.y));
  if (to <= start) { return CLEAR; }
  return Cut(start, to, min(1.0, overlap(left, right, start, to) / (to - start) * (s1 - s0) / width));
}

// Share of the lamp's light on a matte surface that arrives, from 0 to 1.
fn lamp_seen(lamp: Lamp, p: vec3f, n: vec3f, spheres: u32, strips: u32) -> f32 {
  let h = lamp.at.y - p.y;
  if (h <= 0.0) { return 1.0; }
  let boxes = boxes_after(spheres);
  // Keep only the blockers that some ray to the lamp can meet. At the height of its centre
  // such a ray passes within the radius times the slant of the longest ray.
  let away = lamp.at - p;
  let slant = length(vec3f(abs(away.xz) + lamp.half, h).xzy) / h;
  var close: array<u32, NEAR>;
  var gaps: array<f32, NEAR>;
  var kept = 0u;
  for (var i = 0u; i < spheres + boxes; i++) {
    let k = select(spheres + 2u * (i - spheres), i, i < spheres);
    var c = blockers[k].xyz - p;
    var half = select(blockers[k + 1u].xyz, blockers[k].www, i < spheres);
    if (i >= spheres && blockers[k].w > 0.0) {
      // The box around the rod is enough to choose what is near.
      let end = blockers[k + 1u];
      half = 0.5 * abs(end.xyz - blockers[k].xyz) + max(end.w, blockers[k].w);
      c = 0.5 * (end.xyz + blockers[k].xyz) - p;
    }
    let size = select(length(half), half.x, i < spheres);
    let t = clamp(c.y / h, 0.0, 1.0);
    if (c.y + half.y <= 1e-5 || any(abs(c.xz - t * away.xz) > t * lamp.half + size * slant)) { continue; }
    // A full list gives up its farthest blocker, near ones shade the most.
    let gap = length(max(abs(c) - half, vec3f(0.0)));
    var at = kept;
    if (kept == NEAR) {
      at = 0u;
      for (var j = 1u; j < NEAR; j++) { if (gaps[j] > gaps[at]) { at = j; } }
      if (gaps[at] <= gap) { continue; }
    } else {
      kept++;
    }
    close[at] = i;
    gaps[at] = gap;
  }
  if (kept == 0u) { return 1.0; }
  let step = 2.0 * lamp.half.y / f32(strips);
  let middle = lamp.at.x - p.x;
  var whole = 0.0;
  var shade = 0.0;
  for (var s = 0u; s < strips; s++) {
    let z = lamp.at.z - p.z - lamp.half.y + (f32(s) + 0.5) * step;
    let r2 = h * h + z * z;
    let a = n.y * h + n.z * z;
    // Only the part above the horizon of the surface gives light.
    var start = middle - lamp.half.x;
    var to = middle + lamp.half.x;
    if (n.x > 1e-5) { start = max(start, -a / n.x); } else if (n.x < -1e-5) { to = min(to, -a / n.x); } else if (a <= 0.0) { continue; }
    if (to <= start) { continue; }
    var cuts: array<Cut, NEAR>;
    var found = 0;
    for (var j = 0u; j < kept; j++) {
      let i = close[j];
      var cut: Cut;
      if (i < spheres) {
        let ball = blockers[i];
        cut = sphere_cut(ball.xyz - p, n, ball.w, h, z);
      } else {
        let k = spheres + 2u * (i - spheres);
        let one = blockers[k];
        let two = blockers[k + 1u];
        if (one.w > 0.0) { cut = rod_cut(one - vec4f(p, 0.0), two - vec4f(p, 0.0), h, z, step, start, to); }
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
    whole += strip(to, r2, a, n.x) - strip(start, r2, a, n.x);
    var done = start;
    for (var i = 0; i < found; i++) {
      let begin = max(cuts[i].start, done);
      if (cuts[i].to <= begin) { continue; }
      shade += cuts[i].share * (strip(cuts[i].to, r2, a, n.x) - strip(begin, r2, a, n.x));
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
