# The shader of Ladder's own ray tracer (cad/trace.jl), in Metal's shading language
#
# `trace` runs once for each pixel and follows a few rays of light backwards,
# from the camera into the scene. `resolve` turns the sums that `trace` keeps
# into the colours of a picture. The rows of numbers that the two read and
# write are listed at `trace`. Julia fills `Uniforms`, `Material` and `Lamp`:
# their fields are in the same order in cad/trace.jl.

const SHADER = raw"""
#include <metal_stdlib>
using namespace metal;
using namespace raytracing;

struct Uniforms {
  float4 eye;      // where the camera is
  float4 right;    // a step of half the picture's width, one unit ahead of the camera
  float4 up;       // a step of half its height
  float4 forward;  // the way the camera looks
  float4 ground;   // the colour of the ground, and in w the height it lies at
  float4 zenith;   // the light of the studio's walls straight up
  float4 horizon;  // and at the height of the part
  uint width, height;
  uint done;       // rays that each pixel has had before this run
  uint samples;    // rays for each pixel in this run
  uint lamps, bounces, probes;
  uint glass;      // 1 if any of the materials lets light through. The shader is then compiled with GLASS as 1.
  float bevel;     // how round an edge is: the radius, in the model's units
  float nudge;     // how far a new ray starts off the surface it leaves
  float exposure;  // how bright the picture is
  float shadow;    // how dark the shadow on the page is, from 0 to 1
  uint salt;       // other random numbers for the rays, so that two pictures needn't have the same grain
  uint weighted;   // 1 for a picture whose colours are multiplied by how solid they are, as a window draws fastest
  uint emitters;   // how many triangles of the part give off light
  float emit_power; // their total power, weighted by area and brightness
};

struct Material {
  float4 colour;   // red, green, blue, and how much a metal
  float4 more;     // how rough, how much of a clear coat, how much of the light goes through, how much it bends that light
  float4 glow;     // red, green, blue light that the surface gives off itself, and in w how densely a clear body scatters light inside
};

struct Emitter {
  uint triangle;   // which triangle of the part gives off light
  float cdf;       // cumulative share of emit_power, up to 1 for the last
  float power;     // area times brightness of its light
  uint spare;
};

struct Lamp {
  float4 centre;
  float4 across;   // from the centre to the middle of its right edge
  float4 down;     // from the centre to the middle of its bottom edge
  float4 light;    // how much red, green and blue light each bit of it gives, and in w how much of the shadow on the page is its
};

constant float PI = 3.14159265358979f;
constant float FAR = 1e30f;

// --- chance ------------------------------------------------------------------------------

static inline uint mixed(uint x) {
  x ^= x >> 16; x *= 0x7feb352du; x ^= x >> 15; x *= 0x846ca68bu; x ^= x >> 16;
  return x;
}

// A number from 0 to 1 that's different each time, from a state that it changes
static inline float chance(thread uint &s) {
  s = s * 747796405u + 2891336453u;
  uint w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u;
  w = (w >> 22u) ^ w;
  return float(w >> 8) * (1.0f / 16777216.0f);
}

// --- directions --------------------------------------------------------------------------

// Two directions at right angles to n and to each other
static inline void sides(float3 n, thread float3 &t, thread float3 &b) {
  float s = n.z >= 0 ? 1.0f : -1.0f;
  float a = -1.0f / (s + n.z), c = n.x * n.y * a;
  t = float3(1 + s * n.x * n.x * a, s * c, -s * n.x);
  b = float3(c, s + n.y * n.y * a, -n.y);
}

// A direction away from a surface that faces n, more often near n: as a matt surface sends light
static inline float3 scattered(float3 n, float2 u) {
  float3 t, b; sides(n, t, b);
  float r = sqrt(u.x), a = 2 * PI * u.y;
  return normalize(t * (r * cos(a)) + b * (r * sin(a)) + n * sqrt(max(0.0f, 1 - u.x)));
}

static inline float brightness(float3 c) { return dot(c, float3(0.2126f, 0.7152f, 0.0722f)); }

// --- the studio --------------------------------------------------------------------------

// The light of the studio's walls and ceiling in the direction d: pale above, dimmer low down
static inline float3 walls(constant Uniforms &u, float3 d) {
  float h = saturate(d.z * 0.5f + 0.5f);
  return mix(u.horizon.xyz, u.zenith.xyz, smoothstep(0.35f, 1.0f, h));
}

// The light that a lamp gives from the place (a, b) on it, each from -1 to 1. It fades at the edges, as a softbox does.
static inline float3 glow(Lamp l, float a, float b) {
  float edge = max(abs(a), abs(b));
  return l.light.xyz * (1 - smoothstep(0.72f, 1.0f, edge));
}

static inline float3 facing(Lamp l) { return normalize(cross(l.across.xyz, l.down.xyz)); }
static inline float area(Lamp l) { return 4 * length(l.across.xyz) * length(l.down.xyz); }
// How much light a lamp gives in all
static inline float strength(Lamp l) { return brightness(l.light.xyz) * area(l); }

// How far along a ray a lamp's lit side is, or FAR. a and b say where on the lamp.
static inline float reach(Lamp l, float3 from, float3 d, thread float &a, thread float &b) {
  float3 n = facing(l);
  float along = dot(d, n);
  if (along >= -1e-6f) return FAR;
  float t = dot(l.centre.xyz - from, n) / along;
  if (t <= 0) return FAR;
  float3 p = from + t * d - l.centre.xyz;
  a = dot(p, l.across.xyz) / dot(l.across.xyz, l.across.xyz);
  b = dot(p, l.down.xyz) / dot(l.down.xyz, l.down.xyz);
  return (abs(a) <= 1 && abs(b) <= 1) ? t : FAR;
}

// --- how a surface sends light on --------------------------------------------------------

struct Surface {
  float3 n;       // the way it faces, for its shine
  float3 flat;    // the way its triangle truly faces
  float3 matt;    // the colour of the light it scatters
  float3 mirror;  // the colour of the light it reflects, seen straight on
  float rough;    // 0 for a mirror, 1 for chalk
  float coat;     // how much of a clear, smooth coat lies over it
};

static inline float spread(float nh, float a) {
  float a2 = a * a, d = nh * nh * (a2 - 1) + 1;
  return a2 / (PI * d * d);
}
static inline float seen(float nx, float a) {
  float a2 = a * a;
  return 2 * nx / (nx + sqrt(a2 + (1 - a2) * nx * nx));
}
static inline float3 mirrored(float3 f0, float c) {
  float k = 1 - saturate(c); float k2 = k * k;
  return f0 + (1 - f0) * (k2 * k2 * k);
}
constant float COAT_ROUGH = 0.03f;
static inline float coated(float coat, float c) {
  float k = 1 - saturate(c); float k2 = k * k;
  return coat * (0.04f + 0.96f * k2 * k2 * k);
}

// How often a ray that leaves s towards the eye (v) goes on as a reflection, not as scattered light
static inline float shine_share(Surface s, float nv) {
  float f = brightness(mirrored(s.mirror, nv));
  float m = brightness(s.matt) * (1 - f);
  return clamp(f / max(f + m, 1e-4f), 0.08f, 1.0f);
}
static inline float coat_share(Surface s, float nv) { return s.coat > 0 ? clamp(coated(s.coat, nv), 0.1f, 0.5f) : 0.0f; }

// The share of the light from l that s sends towards v, and in `odds` how likely `sent` is to pick l
static inline float3 passed(Surface s, float3 v, float3 l, thread float &odds) {
  odds = 0;
  float nl = dot(s.n, l), nv = dot(s.n, v);
  if (nl <= 0 || nv <= 0) return float3(0);
  float3 h = normalize(v + l);
  float nh = saturate(dot(s.n, h)), vh = saturate(dot(v, h));
  float a = max(s.rough * s.rough, 0.002f);
  float3 f = mirrored(s.mirror, vh);
  float d = spread(nh, a);
  float3 shine = f * (d * seen(nl, a) * seen(nv, a) / (4 * nl * nv));
  float3 matt = (1 - f) * s.matt / PI;
  float share = shine_share(s, nv);
  odds = share * seen(nv, a) * d / (4 * nv) + (1 - share) * nl / PI;
  float3 all = shine + matt;
  if (s.coat > 0) {
    float fc = coated(s.coat, vh), dc = spread(nh, COAT_ROUGH), over = coat_share(s, nv);
    all = all * (1 - fc) + fc * dc * seen(nl, COAT_ROUGH) * seen(nv, COAT_ROUGH) / (4 * nl * nv);
    odds = odds * (1 - over) + over * seen(nv, COAT_ROUGH) * dc / (4 * nv);
  }
  return all;
}

// A direction in which a tiny mirror of a surface with roughness a could face, given the eye in v. z is the surface's own way.
static inline float3 facet(float3 v, float a, float2 u) {
  float3 vh = normalize(float3(a * v.x, a * v.y, v.z));
  float phi = 2 * PI * u.x;
  float z = (1 - u.y) * (1 + vh.z) - vh.z;
  float r = sqrt(saturate(1 - z * z));
  float3 h = float3(r * cos(phi), r * sin(phi), z) + vh;
  return normalize(float3(a * h.x, a * h.y, max(1e-6f, h.z)));
}

// A direction for the next ray from s, picked as s would send light
static inline float3 sent(Surface s, float3 v, thread uint &seed) {
  float nv = dot(s.n, v);
  float pick = chance(seed);
  float2 u = float2(chance(seed), chance(seed));
  float over = coat_share(s, nv);
  bool on_coat = pick < over;
  if (!on_coat) pick = (pick - over) / (1 - over);
  if (on_coat || pick < shine_share(s, nv)) {
    float a = on_coat ? COAT_ROUGH : max(s.rough * s.rough, 0.002f);
    float3 t, b; sides(s.n, t, b);
    float3 local = float3(dot(v, t), dot(v, b), nv);
    float3 h = facet(local, a, u);
    float3 world = t * h.x + b * h.y + s.n * h.z;
    return reflect(-v, world);
  }
  return scattered(s.n, u);
}

// --- the part ----------------------------------------------------------------------------

struct Hit {
  float far;      // how far along the ray, or FAR
  uint triangle;
  float2 where;   // where in the triangle
};

static inline Hit nearest(primitive_acceleration_structure solid, float3 from, float3 d, float least, float most) {
  intersector<triangle_data> finder;
  finder.assume_geometry_type(geometry_type::triangle);
  finder.force_opacity(forced_opacity::opaque);
  ray r(from, d, least, most);
  intersection_result<triangle_data> found = finder.intersect(r, solid);
  Hit h;
  h.far = found.type == intersection_type::none ? FAR : found.distance;
  h.triangle = found.primitive_id;
  h.where = found.triangle_barycentric_coord;
  return h;
}

static inline bool blocked(primitive_acceleration_structure solid, float3 from, float3 d, float most) {
  intersector<triangle_data> finder;
  finder.assume_geometry_type(geometry_type::triangle);
  finder.force_opacity(forced_opacity::opaque);
  finder.accept_any_intersection(true);
  ray r(from, d, 0.0f, most);
  return finder.intersect(r, solid).type != intersection_type::none;
}

// The way a triangle truly faces, and its cross product (twice its area)
static inline float3 tri_cross(const device packed_float3 *corners, uint triangle) {
  float3 a = corners[3 * triangle], b = corners[3 * triangle + 1], c = corners[3 * triangle + 2];
  return cross(b - a, c - a);
}
static inline float3 flat_way(const device packed_float3 *corners, uint triangle) {
  return normalize(tri_cross(corners, triangle));
}

// Pick one of the part's light-giving triangles by its share of their total power
static inline uint pick_emitter(const device Emitter *emitters, uint count, float pick) {
  uint lo = 0, hi = count - 1;
  while (lo < hi) {
    uint mid = (lo + hi) >> 1;
    if (emitters[mid].cdf < pick) lo = mid + 1;
    else hi = mid;
  }
  return lo;
}

// How a milky or frosted body scatters light inside: mostly forward (Henyey-Greenstein)
constant float OPAL_G = 0.35f;
static inline float hg_phase(float c, float g) {
  float g2 = g * g;
  float d = max(1e-4f, 1 + g2 - 2 * g * c);
  return (1 - g2) / (4 * PI * d * sqrt(d));
}
static inline float3 sample_hg(float3 dir, float g, float2 u) {
  float s = (1 - g * g) / (1 - g + 2 * g * u.x);
  float c = clamp((1 + g * g - s * s) / (2 * g), -1.0f, 1.0f);
  float sin_t = sqrt(max(0.0f, 1 - c * c));
  float phi = 2 * PI * u.y;
  float3 t, b; sides(dir, t, b);
  return normalize(t * (sin_t * cos(phi)) + b * (sin_t * sin(phi)) + dir * c);
}

// The way the surface faces at a place in a triangle, as the file says for a curve that looks smooth
static inline float3 smooth_way(const device packed_float3 *ways, uint triangle, float2 where, float3 flat) {
  float3 a = ways[3 * triangle], b = ways[3 * triangle + 1], c = ways[3 * triangle + 2];
  float3 n = a * (1 - where.x - where.y) + b * where.x + c * where.y;
  float len = length(n);
  if (len < 1e-6f) return flat;
  n /= len;
  return dot(n, flat) < 0 ? -n : n;
}

// The share of the light that a clear surface reflects, and doesn't let through. c is the cosine of the angle that
// the light meets it at, and eta is how much the stuff it leaves bends light, over how much the stuff past it does.
static inline float thrown_back(float c, float eta) {
  float s2 = eta * eta * (1 - c * c);
  if (s2 >= 1) return 1;   // light that leaves glass at a glancing angle is all reflected back in
  float ct = sqrt(1 - s2);
  float rs = (eta * c - ct) / (eta * c + ct), rp = (eta * ct - c) / (eta * ct + c);
  return 0.5f * (rs * rs + rp * rp);
}

static inline float least_of(float3 c) { return min(c.x, min(c.y, c.z)); }
static inline float most_of(float3 c) { return max(c.x, max(c.y, c.z)); }

// What a shadow ray needs to know of the part: `stops` is its solid triangles alone, `panes` its clear ones alone,
// and `pane_of` says which triangle of the part each of those is. A part with no clear body has only `solid`.
struct Shade {
  primitive_acceleration_structure solid, stops, panes;
  const device uint *pane_of;
  const device packed_float3 *corners;
  const device uint *made_of;
  const device Material *materials;
};

// How much of the light gets from a lamp to `from`, where d is the way to the lamp and `most` is how far it is. A
// solid body stops it all. A clear one lets through its colour's share, as coloured glass does. Real glass also
// bends that light into bright lines and patches. That's left out: here the light goes straight through.
static float3 let_through(constant Uniforms &u, Shade part, float3 from, float3 d, float most) {
#if !GLASS
  return blocked(part.solid, from, d, most) ? float3(0) : float3(1);
#else
  if (blocked(part.stops, from, d, most)) return float3(0);
  // The nearest clear face in the light's way, if there's one. The light is taken to go through that one body, in
  // at this face and out at another like it. To find each face that it truly meets takes the card three times as long.
  Hit h = nearest(part.panes, from, d, 0.0f, most);
  if (h.far >= FAR) return float3(1);
  uint triangle = part.pane_of[h.triangle];
  Material m = part.materials[part.made_of[triangle]];
  float c = abs(dot(flat_way(part.corners, triangle), d));
  float face = m.more.z * (1 - thrown_back(c, 1 / max(m.more.w, 1.0001f)));
  float opal = m.glow.w > 0 ? 0.25f : 1.0f;
  return face * face * opal * m.colour.xyz;
#endif
}

// The way the surface faces at p, with its sharp edges made a little round. It asks what's near p, within
// the radius u.bevel, with short rays from three sides, and leans towards the faces it finds.
static float3 rounded(constant Uniforms &u, primitive_acceleration_structure solid, const device packed_float3 *corners,
                      const device packed_float3 *ways, float3 p, float3 n, float3 flat, thread uint &seed) {
  float radius = u.bevel;
  float3 t, b; sides(flat, t, b);
  float turn = 2 * PI * chance(seed);
  float3 t2 = t * cos(turn) + b * sin(turn), b2 = b * cos(turn) - t * sin(turn);
  float3 sum = float3(0);
  for (uint i = 0; i < u.probes; i++) {
    float pick = chance(seed);
    float3 axis = flat, s1 = t2, s2 = b2;
    if (pick >= 0.5f) {
      // Half of the rays come from the sides, since a ray from above never meets the face past a sharp edge
      bool first = pick < 0.75f;
      float sign = chance(seed) < 0.5f ? 1.0f : -1.0f;
      axis = (first ? t2 : b2) * sign; s1 = first ? b2 : t2; s2 = flat;
    }
    float r = radius * sqrt(chance(seed)), a = 2 * PI * chance(seed);
    float3 off = s1 * (r * cos(a)) + s2 * (r * sin(a));
    float high = sqrt(max(0.0f, radius * radius - r * r));
    float3 from = p + axis * high + off;
    Hit h = nearest(solid, from, -axis, 0.0f, 2 * high);
    if (h.far >= FAR) continue;
    float3 there = flat_way(corners, h.triangle);
    if (dot(there, axis) < 0) there = -there;
    float3 way = smooth_way(ways, h.triangle, h.where, there);
    float3 gap = from - axis * h.far - p;
    float near = max(0.0f, 1 - dot(gap, gap) / (radius * radius));
    sum += way * (near * near);
  }
  // Far from any edge every ray finds p's own face, and the surface faces as it did
  return dot(sum, sum) > 1e-8f ? normalize(sum + n * 0.05f) : n;
}

// --- one picture -------------------------------------------------------------------------

// Buffers: 0 the settings, 1 the light that each pixel has had so far (red, green, blue, and how many rays the
// part stopped), 2 what the ground under the part got (its light with the part in the way, its light with no
// part, how many rays met the ground), 3 the corners of the triangles, 4 the way the surface faces at each
// corner, 5 which material each triangle is, 6 the materials, 7 the lamps, 8 the triangles for rays, 9 the
// triangles that give off light. A part with clear bodies has three more: 10 its solid triangles alone,
// 11 its clear ones alone, 12 which triangle each of those is.
kernel void trace(uint2 at [[thread_position_in_grid]],
                  constant Uniforms &u [[buffer(0)]],
                  device float4 *light [[buffer(1)]],
                  device float4 *floor_light [[buffer(2)]],
                  const device packed_float3 *corners [[buffer(3)]],
                  const device packed_float3 *ways [[buffer(4)]],
                  const device uint *made_of [[buffer(5)]],
                  const device Material *materials [[buffer(6)]],
                  const device Lamp *lamps [[buffer(7)]],
                  primitive_acceleration_structure solid [[buffer(8)]],
                  const device Emitter *emitters [[buffer(9)]]
#if GLASS
                  , primitive_acceleration_structure stops [[buffer(10)]],
                  primitive_acceleration_structure panes [[buffer(11)]],
                  const device uint *pane_of [[buffer(12)]]
#endif
                  ) {
  if (at.x >= u.width || at.y >= u.height) return;
  uint pixel = at.y * u.width + at.x;
  float4 total = float4(0), floor_total = float4(0);
  float all_lamps = 0;
  for (uint i = 0; i < u.lamps; i++) all_lamps += strength(lamps[i]);
  Shade part;
  part.solid = solid; part.corners = corners; part.made_of = made_of; part.materials = materials;
#if GLASS
  part.stops = stops; part.panes = panes; part.pane_of = pane_of;
#endif
  float level = u.ground.w;

  for (uint ray_no = 0; ray_no < u.samples; ray_no++) {
    uint seed = mixed(pixel * 9781u + mixed((u.salt + u.done + ray_no) * 6271u + 1u));
    // A ray through a place near the pixel's middle, most often close to it: this is what makes edges smooth
    float jx = chance(seed) + chance(seed) - 1, jy = chance(seed) + chance(seed) - 1;
    float sx = (float(at.x) + 0.5f + jx * 0.75f) / float(u.width) * 2 - 1;
    float sy = 1 - (float(at.y) + 0.5f + jy * 0.75f) / float(u.height) * 2;
    float3 from = u.eye.xyz;
    float3 d = normalize(u.forward.xyz + sx * u.right.xyz + sy * u.up.xyz);
    float3 carried = float3(1);   // how much of the light that this ray finds will reach the eye
    float3 got = float3(0);
    float odds = 0;               // how likely the surface before was to send the ray this way
    bool one_lamp = false;        // that surface took the light of one lamp, picked by chance, and not of each
    bool nee_lamps = false;       // that step took direct light from the studio's lamps
    bool nee_emits = false;       // that step took direct light from the part's own glowing triangles
    bool straight = true;         // the ray has come straight from the eye, but for clear bodies that it went through
    bool met = false;             // the first thing in the ray's way was the part
    float open = 0;               // how much of the page shows along this ray: all of it beside the part, some through a clear body
    uint bounce = 0;              // how many times the ray has been turned back. Going through a clear face doesn't count.

        for (uint step = 0; step < u.bounces + 16 && bounce <= u.bounces; step++) {
      Hit h = nearest(solid, from, d, 0.0f, FAR);
      float far = h.far;
      bool on_ground = false;
      if (d.z < -1e-7f) {
        float g = (level - from.z) / d.z;
        if (g > 0 && g < far) { far = g; on_ground = true; }
      }
      // A lamp in the ray's way. The eye doesn't see the lamps themselves, nor through glass: only their light on the part.
      if (!straight && all_lamps > 0) {
        float best = far; float3 lit = float3(0);
        for (uint i = 0; i < u.lamps; i++) {
          float a, b;
          float t = reach(lamps[i], from, d, a, b);
          if (t < best) {
            best = t;
            float chosen = t * t / (max(1e-6f, -dot(d, facing(lamps[i]))) * area(lamps[i]));
            if (one_lamp) chosen *= strength(lamps[i]) / all_lamps;
            lit = glow(lamps[i], a, b) * (nee_lamps ? odds * odds / (odds * odds + chosen * chosen) : 1.0f);
          }
        }
        if (best < far) { got += carried * lit; break; }
      }
      if (far >= FAR) {
        // Past the part there's the page, for a ray from the eye, and the studio's walls for any other
        if (straight) { open = least_of(carried); got += u.ground.xyz * (carried - open); }
        else got += carried * walls(u, d);
        break;
      }
      float3 p = from + far * d;

      if (on_ground && straight) {
        // The ground shows only the shadow on it. So find how much of the light that would fall here does.
        float3 n = float3(0, 0, 1), start = p + n * u.nudge;
        float with_part = 0, alone = 0;
        for (uint i = 0; i < u.lamps; i++) {
          float a = chance(seed) * 2 - 1, b = chance(seed) * 2 - 1;
          float3 on_lamp = lamps[i].centre.xyz + a * lamps[i].across.xyz + b * lamps[i].down.xyz;
          float3 l = on_lamp - start; float dist = length(l); l /= dist;
          float tilt = -dot(l, facing(lamps[i]));
          if (l.z <= 0 || tilt <= 0) continue;
          float falls = lamps[i].light.w * brightness(glow(lamps[i], a, b)) * l.z * tilt * area(lamps[i]) / (dist * dist * PI);
          if (falls <= 0) continue;
          alone += falls;
          with_part += falls * brightness(let_through(u, part, start, l, dist));
        }
        float3 l = scattered(n, float2(chance(seed), chance(seed)));
        float falls = brightness(walls(u, l));
        alone += falls;
        with_part += falls * brightness(let_through(u, part, start, l, FAR));
        // Through a clear body the page shows as much as the body lets light through, with the body's colour over it
        open = least_of(carried);
        got += u.ground.xyz * (carried - open);
        floor_total += open * float4(with_part, alone, 1, 0);
        break;
      }

      Surface s;
      float clear = 0, bends = 1.5f, scatter = 0;
      bool entering = true;
      float3 tint = float3(1);
      if (on_ground) {
        s.flat = float3(0, 0, 1); s.n = s.flat;
        s.matt = u.ground.xyz; s.mirror = float3(0.02f); s.rough = 0.6f; s.coat = 0;
      } else {
        Material m = materials[made_of[h.triangle]];
        s.flat = flat_way(corners, h.triangle);
        // A body's triangles face out of it. So a ray that meets one from behind is inside the body, and leaves it.
        entering = dot(s.flat, d) < 0;
        if (!entering) s.flat = -s.flat;
        s.n = smooth_way(ways, h.triangle, h.where, s.flat);
        if (step == 0 && u.probes > 0 && u.bevel > 0) s.n = rounded(u, solid, corners, ways, p, s.n, s.flat, seed);
        s.matt = m.colour.xyz * (1 - m.colour.w);
        s.mirror = mix(float3(0.04f), m.colour.xyz, m.colour.w);
        s.rough = clamp(m.more.x, 0.02f, 1.0f);
        s.coat = m.more.y;
        clear = m.more.z; bends = max(m.more.w, 1.0001f); tint = m.colour.xyz; scatter = m.glow.w;
        if (step == 0) met = true;
        // Light that this surface gives off itself
        if (entering && most_of(m.glow.xyz) > 0) {
          float w = 1.0f;
          if (nee_emits && u.emitters > 0) {
            float tri_area = 0.5f * length(tri_cross(corners, h.triangle));
            float tri_power = tri_area * brightness(m.glow.xyz);
            float cos_e = max(1e-6f, -dot(d, s.flat));
            float chosen = (tri_power / u.emit_power) * (far * far) / (cos_e * max(tri_area, 1e-12f));
            w = odds * odds / (odds * odds + chosen * chosen);
          }
          got += carried * m.glow.xyz * w;
        }
      }
      float3 v = -d;
      // A surface that leans away from the eye, as a round edge can, is seen as if edge on
      float nv = dot(s.n, v);
      if (nv < 0.02f) s.n = normalize(s.n + v * (0.02f - nv));

#if GLASS
      // A ray travelling inside a milky or frosted body may scatter before it reaches the far wall
      if (!on_ground && !entering && scatter > 0) {
        float t_s = -log(max(1e-6f, chance(seed))) / scatter;
        if (t_s < far) {
          float3 sp = from + t_s * d;
          carried *= tint;
          if (all_lamps > 0) {
            float pick = chance(seed) * all_lamps, sum = 0;
            uint li = 0;
            for (uint i = 0; i < u.lamps; i++) {
              li = i; sum += strength(lamps[i]);
              if (pick < sum) break;
            }
            float a = chance(seed) * 2 - 1, b = chance(seed) * 2 - 1;
            float3 on_lamp = lamps[li].centre.xyz + a * lamps[li].across.xyz + b * lamps[li].down.xyz;
            float3 l = on_lamp - sp; float dist = length(l); l /= dist;
            float tilt = -dot(l, facing(lamps[li]));
            if (tilt > 0 && !blocked(part.stops, sp, l, dist)) {
              Hit pe = nearest(part.panes, sp, l, 0.0f, dist);
              float tin = min(pe.far, dist);
              float tr = exp(-scatter * tin);
              float phase = hg_phase(dot(d, l), OPAL_G);
              float chosen = (strength(lamps[li]) / all_lamps) * (dist * dist) / (tilt * area(lamps[li]));
              float3 add = carried * tr * phase * glow(lamps[li], a, b) / chosen * (chosen * chosen / (chosen * chosen + phase * phase));
              got += min(add, float3(12));
            }
          }
          if (u.emitters > 0) {
            uint e_tries = bounce == 0 ? 2u : 1u;
            float inv_tries = 1.0f / float(e_tries);
            for (uint ei = 0; ei < e_tries; ei++) {
              Emitter e = emitters[pick_emitter(emitters, u.emitters, chance(seed))];
              float3 a = corners[3 * e.triangle], b = corners[3 * e.triangle + 1], c = corners[3 * e.triangle + 2];
              float r1 = sqrt(chance(seed)), r2 = chance(seed);
              float3 ep = a * (1 - r1) + b * (r1 * (1 - r2)) + c * (r1 * r2);
              float3 cr = cross(b - a, c - a);
              float len = length(cr);
              float tri_area = 0.5f * len;
              float3 en = len > 1e-12f ? cr / len : float3(0, 0, 1);
              float3 l = ep - sp;
              float dist = length(l);
              if (dist > u.nudge * 4 && tri_area > 0) {
                l /= dist;
                float tilt = -dot(l, en);
                if (tilt > 0 && !blocked(part.stops, sp, l, max(0.0f, dist - u.nudge * 2))) {
                  Hit pe = nearest(part.panes, sp, l, 0.0f, dist);
                  float tin = min(pe.far, dist);
                  float tr = exp(-scatter * tin);
                  float phase = hg_phase(dot(d, l), OPAL_G);
                  float chosen = (e.power / u.emit_power) * (dist * dist) / (tilt * tri_area);
                  Material em = materials[made_of[e.triangle]];
                  float3 add = carried * tr * phase * em.glow.xyz / chosen * (chosen * chosen / (chosen * chosen + phase * phase));
                  got += min(add, float3(40)) * inv_tries;
                }
              }
            }
          }
          float3 next = sample_hg(d, OPAL_G, float2(chance(seed), chance(seed)));
          odds = hg_phase(dot(d, next), OPAL_G);
          if (bounce >= 2) {
            float keep = clamp(most_of(carried), 0.05f, 1.0f);
            if (chance(seed) > keep) break;
            carried /= keep;
          }
          from = sp; d = next;
          one_lamp = true; nee_lamps = all_lamps > 0; nee_emits = u.emitters > 0; straight = false; bounce++;
          continue;
        }
      }
      if (scatter > 0 || (clear > 0 && chance(seed) < clear)) {
        // A clear face reflects a little of the light, more at a glancing angle, and bends the rest on its way through
        float a = s.rough * s.rough;
        float3 facet_way = s.n;
        if (s.rough > 0.03f) {
          // One that isn't smooth, as frosted glass, is many tiny faces that lean each a little its own way
          float3 t, b; sides(s.n, t, b);
          float3 local = facet(float3(dot(v, t), dot(v, b), dot(s.n, v)), a, float2(chance(seed), chance(seed)));
          facet_way = t * local.x + b * local.y + s.n * local.z;
          if (dot(facet_way, v) <= 0) facet_way = s.n;
        }
        float eta = entering ? 1 / bends : bends;
        float3 next;
        if (chance(seed) < thrown_back(dot(facet_way, v), eta)) {
          next = reflect(d, facet_way);
          if (dot(next, s.flat) <= 0) break;
          from = p + s.flat * u.nudge;
          nee_lamps = false; nee_emits = false; straight = false; bounce++;
        } else {
          next = refract(d, facet_way, eta);
          if (dot(next, s.flat) >= 0) break;
          // The light takes the body's colour once on its way through the body: so half at each of the two faces
          carried *= sqrt(tint);
          from = p - s.flat * u.nudge;
        }
        if (s.rough > 0.03f) carried *= seen(abs(dot(s.n, next)), a);
        d = normalize(next);
        continue;
      }
#endif
      float3 start = p + s.flat * u.nudge;

      // The light that comes straight from the lamps. The first surface that the eye sees takes the light of each
      // lamp. A surface that the ray meets later takes the light of one, picked by how bright the lamps are: such a
      // surface adds little to the picture, and a ray to each lamp from it would take most of the card's time.
      bool each = bounce == 0;
      if (all_lamps > 0) {
        uint first = 0, last = u.lamps;
        float picked = 1;
        if (!each) {
          float pick = chance(seed) * all_lamps, sum = 0;
          for (uint i = 0; i < u.lamps; i++) {
            first = i; sum += strength(lamps[i]);
            if (pick < sum) break;
          }
          last = first + 1;
          picked = strength(lamps[first]) / all_lamps;
        }
        for (uint i = first; i < last; i++) {
          float a = chance(seed) * 2 - 1, b = chance(seed) * 2 - 1;
          float3 on_lamp = lamps[i].centre.xyz + a * lamps[i].across.xyz + b * lamps[i].down.xyz;
          float3 l = on_lamp - start; float dist = length(l); l /= dist;
          float tilt = -dot(l, facing(lamps[i]));
          if (tilt <= 0 || dot(l, s.flat) <= 0) continue;
          float mine;
          float3 share = passed(s, v, l, mine);
          if (mine <= 0) continue;
          float chosen = picked * dist * dist / (tilt * area(lamps[i]));
          float3 through = let_through(u, part, start, l, dist);
          if (most_of(through) <= 0) continue;
          float3 add = carried * through * share * dot(s.n, l) * glow(lamps[i], a, b) / chosen * (chosen * chosen / (chosen * chosen + mine * mine));
          got += bounce > 0 ? min(add, float3(12)) : add;
        }
      }

      // Direct light from the part's own glowing triangles, picked by power (skipped on the invisible virtual ground)
      if (!on_ground && u.emitters > 0) {
        uint e_tries = bounce == 0 ? 8u : 1u;
        float inv_tries = 1.0f / float(e_tries);
        for (uint ei = 0; ei < e_tries; ei++) {
          Emitter e = emitters[pick_emitter(emitters, u.emitters, chance(seed))];
          float3 a = corners[3 * e.triangle], b = corners[3 * e.triangle + 1], c = corners[3 * e.triangle + 2];
          float r1 = sqrt(chance(seed)), r2 = chance(seed);
          float3 ep = a * (1 - r1) + b * (r1 * (1 - r2)) + c * (r1 * r2);
          float3 cr = cross(b - a, c - a);
          float len = length(cr);
          float tri_area = 0.5f * len;
          float3 en = len > 1e-12f ? cr / len : float3(0, 0, 1);
          float3 l = ep - start;
          float dist = length(l);
          if (dist > u.nudge * 4 && tri_area > 0) {
            l /= dist;
            float tilt = -dot(l, en);
            if (tilt > 0 && dot(l, s.flat) > 0) {
              float mine;
              float3 share = passed(s, v, l, mine);
              if (mine > 0) {
                float chosen = (e.power / u.emit_power) * (dist * dist) / (tilt * tri_area);
                float3 through = let_through(u, part, start, l, max(0.0f, dist - u.nudge * 2));
                if (most_of(through) > 0) {
                  Material em = materials[made_of[e.triangle]];
                  float3 add = carried * through * share * dot(s.n, l) * em.glow.xyz / chosen * (chosen * chosen / (chosen * chosen + mine * mine));
                  got += (bounce > 0 ? min(add, float3(12)) : min(add, float3(20))) * inv_tries;
                }
              }
            }
          }
        }
      }

      // The invisible virtual ground only bounces studio light; don't let it act like a mirror under a glowing part
      if (on_ground) {
        got += carried * s.matt * walls(u, float3(0, 0, 1));
        break;
      }

      // The ray goes on, the way the surface would send light
      float3 next = sent(s, v, seed);
      if (dot(next, s.flat) <= 0) break;
      float3 share = passed(s, v, next, odds);
      if (odds <= 1e-8f) break;
      carried *= share * dot(s.n, next) / odds;
      if (bounce >= 2) {
        // A ray that carries little light is often dropped. The ones kept count for more, so the sum stays right.
        float keep = clamp(most_of(carried), 0.05f, 1.0f);
        if (chance(seed) > keep) break;
        carried /= keep;
      }
      from = start; d = next;
      one_lamp = !each; nee_lamps = all_lamps > 0; nee_emits = !on_ground && u.emitters > 0; straight = false; bounce++;
    }
    // A ray's light is odd now and then, from a number divided by nearly nothing. Leave such a ray out.
    if (!all(isfinite(got))) got = float3(0);
    if (met) total += float4(got, 1 - open);
  }
  // The first rays of a picture start it again, so a camera that has moved needs no cleared rows
  if (u.done == 0) {
    light[pixel] = total;
    floor_light[pixel] = floor_total;
  } else {
    light[pixel] += total;
    floor_light[pixel] += floor_total;
  }
}

// Bright light pressed into what a screen can show, with its colour kept: the top of the Khronos "PBR Neutral"
// curve. That curve also makes dark greys black, which hides the shape of a black part, so its low end is left out.
static inline float3 pressed(float3 c) {
  float peak = max(c.x, max(c.y, c.z));
  if (peak < 0.76f) return c;
  float d = 0.24f;
  float now = 1 - d * d / (peak + d - 0.76f);
  c *= now / peak;
  float grey = 1 - 1 / (0.15f * (peak - now) + 1);
  return mix(c, float3(now), grey);
}

static inline float3 screen(float3 c) {
  c = saturate(c);
  return mix(12.92f * c, 1.055f * pow(c, float3(1 / 2.4f)) - 0.055f, float3(c > 0.0031308f));
}

// Buffers: 0 the settings, 1 and 2 the sums that `trace` keeps, 3 the picture: one number for each pixel, with
// red in its lowest 8 bits, then green, blue, and how solid the pixel is
kernel void resolve(uint2 at [[thread_position_in_grid]],
                    constant Uniforms &u [[buffer(0)]],
                    const device float4 *light [[buffer(1)]],
                    const device float4 *floor_light [[buffer(2)]],
                    device uint *picture [[buffer(3)]]) {
  if (at.x >= u.width || at.y >= u.height) return;
  uint pixel = at.y * u.width + at.x;
  // After `trace` in the same piece of work, the rays of that run count too
  float rays = max(1.0f, float(u.done + u.samples));
  float4 l = light[pixel], f = floor_light[pixel];
  // The light that the part sends to this pixel. A pixel is as solid as the share of its rays that the part stopped.
  // A clear body stops few, but a lamp's reflection in it is bright: such a pixel is as solid as that light needs.
  float3 own = saturate(pressed(l.xyz / rays * u.exposure));
  float part = max(saturate(l.w / rays), most_of(own));
  float3 colour = part > 0 ? screen(own / part) : float3(0);
  // The shadow is black, and as solid as the share of the ground's light that the part keeps off it
  float lit = f.y > 0 ? saturate(f.x / f.y) : 1.0f;
  float dark = saturate(f.z / rays) * (1 - lit) * u.shadow;
  // The shadow is faint far from the part, but it's not nothing. It fades out towards the picture's edges, so that
  // it never stops in a straight line on the page.
  float2 place = float2(at) + 0.5f, size = float2(u.width, u.height);
  float edge = min(min(place.x, size.x - place.x), min(place.y, size.y - place.y));
  dark *= smoothstep(0.0f, 0.2f * min(size.x, size.y), edge);
  float solid = saturate(part + dark);
  float3 out = u.weighted == 1 ? colour * part : solid > 0 ? colour * (part / solid) : float3(0);
  uint3 c = uint3(round(saturate(out) * 255));
  picture[pixel] = c.x | (c.y << 8) | (c.z << 16) | (uint(round(solid * 255)) << 24);
}
"""

export SHADER
