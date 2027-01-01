// What a smooth coat mirrors besides the lamp: the nearest sphere or box along the mirror ray,
// lit by the same lamp and in the same shadows. One bounce, no random samples, no maps.

struct Meet { way: f32, thing: u32, n: vec3f }

fn nearest(p: vec3f, d: vec3f, spheres: u32) -> Meet {
  var best = Meet(1e9, 0u, vec3f(0.0));
  for (var i = 0u; i < spheres; i++) {
    let c = blockers[i].xyz - p;
    let b = dot(c, d);
    // Distance from the centre to the ray, exact when the centre is far from the point.
    let side = c - b * d;
    let deep = blockers[i].w * blockers[i].w - dot(side, side);
    if (b <= 0.0 || deep <= 0.0) { continue; }
    let way = b - sqrt(deep);
    if (way > 0.0 && way < best.way) { best = Meet(way, i, (way * d - c) / blockers[i].w); }
  }
  let turn = 1.0 / select(d, vec3f(1e-9), abs(d) < vec3f(1e-9));
  for (var i = 0u; i < boxes_after(spheres); i++) {
    if (blockers[spheres + 2u * i].w > 0.0) { continue; } // a rod gives only a shadow
    let c = blockers[spheres + 2u * i].xyz - p;
    let half = blockers[spheres + 2u * i + 1u].xyz;
    let enter = c * turn - half * abs(turn);
    let leave = c * turn + half * abs(turn);
    let way = max(enter.x, max(enter.y, enter.z));
    // A box around the point or under it is the surface itself.
    if (way <= 1e-4 * length(half) || way >= min(leave.x, min(leave.y, leave.z)) || way >= best.way) { continue; }
    best = Meet(way, spheres + i, -sign(d) * vec3f(enter == vec3f(way)));
  }
  return best;
}

// Light that comes to p along -d from the spheres and boxes, for a lamp of unit radiance.
fn mirrored(lamp: Lamp, p: vec3f, d: vec3f, spheres: u32) -> vec3f {
  let hit = nearest(p, d, spheres);
  if (hit.way >= 1e9) { return vec3f(0.0); }
  let q = p + hit.way * d;
  let row = spheres + 2u * (boxes_after(spheres) + hit.thing);
  let surface = blockers[row + 1u].xyz;
  let seen = vec2f(lamp_seen(lamp, q, hit.n, spheres, 3u), glare_seen(lamp, q, hit.n, -d, surface.z, spheres));
  return lit(lamp, q, hit.n, -d, blockers[row].rgb, surface, seen);
}

// Share of the mirror ray. A rough surface blurs its surroundings, one ray cannot show that, so it fades out.
fn mirror_share(c: f32, surface: vec3f) -> f32 {
  return mix(coat(c, surface.y), 1.0, surface.x) * (1.0 - smoothstep(0.25, 0.5, surface.z));
}
