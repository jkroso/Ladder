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
  float4 eye;      // camera position and lens radius (zero for a pinhole)
  float4 right;    // a step of half the picture's width, one unit ahead of the camera
  float4 up;       // a step of half its height
  float4 forward;  // the way the camera looks and focus distance
  float4 ground;   // the colour of the ground, and in w the height it lies at
  float4 zenith;   // studio light straight up, and in w the dither amplitude in 8-bit steps
  float4 horizon;  // and at the height of the part. Set w to 1 to show this colour behind the part.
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

struct LightNode {
  float4 bmin;     // AABB min, and in w total power (area * brightness)
  float4 bmax;     // AABB max, and in w orientation cone half-angle theta_o (0..pi)
  float4 axis;     // orientation cone unit axis, and in w plane offset dot(axis, a) for leaves
  uint4 meta;      // x = left or triangle, y = right, z = parent, w = leaf flag (1 = leaf)
};

struct EmitLeaf {
  uint triangle;
  uint node;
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

// Clamp brightness without shifting hue
static inline float3 clamp_lum(float3 c, float limit) {
  float m = max(c.x, max(c.y, c.z));
  return m > limit ? c * (limit / m) : c;
}

// Cranley-Patterson shifted R2 low-discrepancy 2D point for sample index k
static inline float2 r2_point(uint k, float2 shift) {
  float2 p = shift + float2(float(k) * 0.7548776662466927f, float(k) * 0.5698402909980532f);
  return fract(p);
}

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

// A direction for the next ray from s, picked as s would send light (using 3 random numbers pick, u.x, u.y)
static inline float3 sent_u(Surface s, float3 v, float pick, float2 u) {
  float nv = dot(s.n, v);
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

static inline float3 sent(Surface s, float3 v, thread uint &seed) {
  float pick = chance(seed);
  float2 u = float2(chance(seed), chance(seed));
  return sent_u(s, v, pick, u);
}

// Forward-peaked cosine-power lobe around unit axis `t0` with exponent `k`, for frosted opal transmission
static inline float fwd_lobe_pdf(float3 t0, float3 l, float k) {
  float c = dot(t0, l);
  return c > 0.0f ? (k + 1.0f) / (2.0f * PI) * pow(c, k) : 0.0f;
}
static inline float3 sample_fwd_lobe(float3 t0, float k, float2 u) {
  float cos_a = pow(max(1e-6f, u.x), 1.0f / (k + 1.0f));
  float sin_a = sqrt(max(0.0f, 1.0f - cos_a * cos_a));
  float phi = 2.0f * PI * u.y;
  float3 t, b; sides(t0, t, b);
  return normalize(t * (sin_a * cos(phi)) + b * (sin_a * sin(phi)) + t0 * cos_a);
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

// Importance of a LightNode as seen from shading point p (with optional geometric normal n and medium scatter)
static inline float node_importance(LightNode nd, float3 p, float3 n, bool has_n, float scatter) {
  float energy = nd.bmin.w;
  if (energy <= 0.0f) return 0.0f;
  float3 bmin = nd.bmin.xyz, bmax = nd.bmax.xyz;
  float3 axis = nd.axis.xyz;
  float theta_o = nd.bmax.w;
  if (nd.meta.w == 1u) {
    // Exact plane cull for a single-triangle leaf: a planar one-sided triangle emits nothing behind its plane
    if (dot(axis, p) <= nd.axis.w) return 0.0f;
  }
  float3 c = 0.5f * (bmin + bmax);
  float radius = 0.5f * length(bmax - bmin);
  float3 to_p = p - c;
  float dist_c = length(to_p);
  float3 q = clamp(p, bmin, bmax);
  float d_min = length(p - q);
  float cos_emit = 1.0f;
  if (dist_c > radius + 1e-6f && theta_o < PI - 1e-4f) {
    float3 w_out = to_p / dist_c;
    float theta = acos(clamp(dot(axis, w_out), -1.0f, 1.0f));
    float theta_u = asin(clamp(radius / dist_c, 0.0f, 1.0f));
    float theta_p = max(0.0f, theta - theta_o - theta_u);
    if (theta_p >= 0.5f * PI) return 0.0f;
    cos_emit = cos(theta_p);
  }
  float cos_surf = 1.0f;
  if (has_n && dist_c > radius + 1e-6f) {
    float3 w_in = -to_p / dist_c;
    float theta_i = acos(clamp(dot(n, w_in), -1.0f, 1.0f));
    float theta_u = asin(clamp(radius / dist_c, 0.0f, 1.0f));
    float theta_ip = max(0.0f, theta_i - theta_u);
    if (theta_ip >= 0.5f * PI) return 0.0f;
    cos_surf = cos(theta_ip);
  }
  float d2 = d_min * d_min + 0.25f * radius * radius + 1e-7f;
  float atten = 1.0f / d2;
  if (scatter > 0.0f) {
    atten *= exp(-min(scatter * d_min, 16.0f));
  }
  return energy * cos_emit * cos_surf * atten;
}

// Probability of descending into the left child of node `nd`; returns -1 if neither child can illuminate p
static inline float left_prob(const device LightNode *nodes, LightNode nd, float3 p, float3 n, bool has_n, float scatter) {
  float il = node_importance(nodes[nd.meta.x], p, n, has_n, scatter);
  float ir = node_importance(nodes[nd.meta.y], p, n, has_n, scatter);
  float sum = il + ir;
  return sum > 0.0f ? il / sum : -1.0f;
}

// Sample a glowing triangle from the Light BVH; returns triangle index and discrete selection probability in `pmf`
static inline bool sample_light_tree(const device LightNode *nodes, float3 p, float3 n, bool has_n, float scatter,
                                     float u, thread uint &triangle, thread float &pmf) {
  uint cur = 0u;
  pmf = 1.0f;
  for (uint depth = 0; depth < 64u; depth++) {
    LightNode nd = nodes[cur];
    if (nd.meta.w == 1u) {
      if (node_importance(nd, p, n, has_n, scatter) <= 0.0f) return false;
      triangle = nd.meta.x;
      return pmf > 0.0f;
    }
    float pl = left_prob(nodes, nd, p, n, has_n, scatter);
    if (pl < 0.0f) return false;
    if (u < pl) {
      cur = nd.meta.x;
      pmf *= pl;
      u = pl > 1e-7f ? min(u / pl, 0.999999f) : 0.0f;
    } else {
      float pr = 1.0f - pl;
      cur = nd.meta.y;
      pmf *= pr;
      u = pr > 1e-7f ? min((u - pl) / pr, 0.999999f) : 0.0f;
    }
  }
  return false;
}

// Exact discrete selection probability of `triangle` from shading point p (for unbiased MIS)
static inline float light_tree_pmf(const device LightNode *nodes, const device EmitLeaf *leaves, uint count,
                                   uint triangle, float3 p, float3 n, bool has_n, float scatter) {
  uint lo = 0u, hi = count;
  while (lo < hi) {
    uint mid = (lo + hi) >> 1;
    if (leaves[mid].triangle < triangle) lo = mid + 1u;
    else hi = mid;
  }
  if (lo >= count || leaves[lo].triangle != triangle) return 0.0f;
  uint cur = leaves[lo].node;
  if (node_importance(nodes[cur], p, n, has_n, scatter) <= 0.0f) return 0.0f;
  float pmf = 1.0f;
  for (uint depth = 0; depth < 64u; depth++) {
    uint parent = nodes[cur].meta.z;
    if (parent == 0xffffffffu) break;
    LightNode pnd = nodes[parent];
    float pl = left_prob(nodes, pnd, p, n, has_n, scatter);
    if (pl < 0.0f) return 0.0f;
    pmf *= (pnd.meta.x == cur) ? pl : (1.0f - pl);
    cur = parent;
  }
  return pmf;
}

// How a milky or frosted body scatters light inside: mostly forward (Henyey-Greenstein)
constant float OPAL_G = 0.55f;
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
  // Milky opal bodies scatter light diffusely through their translucent surfaces rather than transmitting unscattered rays
  if (m.glow.w > 0.0f) return float3(0);
  float c = abs(dot(flat_way(part.corners, triangle), d));
  float face = m.more.z * (1 - thrown_back(c, 1 / max(m.more.w, 1.0001f)));
  return face * face * m.colour.xyz;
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

// Buffers: 0 settings, 1 light sums, 2 floor sums, 3 primary normal+depth, 4 primary albedo+lum²,
// 5 corners, 6 vertex normals, 7 material ids, 8 materials, 9 lamps, 10 solid BVH, 11 light BVH nodes,
// 12 emitter leaf map. With GLASS: 13 solid-only BVH, 14 clear-only BVH, 15 pane triangle ids.
kernel void trace(uint2 at [[thread_position_in_grid]],
                  constant Uniforms &u [[buffer(0)]],
                  device float4 *light [[buffer(1)]],
                  device float4 *floor_light [[buffer(2)]],
                  device float4 *gbuf [[buffer(3)]],
                  device float4 *albedo_m2 [[buffer(4)]],
                  const device packed_float3 *corners [[buffer(5)]],
                  const device packed_float3 *ways [[buffer(6)]],
                  const device uint *made_of [[buffer(7)]],
                  const device Material *materials [[buffer(8)]],
                  const device Lamp *lamps [[buffer(9)]],
                  primitive_acceleration_structure solid [[buffer(10)]],
                  const device LightNode *light_nodes [[buffer(11)]],
                  const device EmitLeaf *emit_leaves [[buffer(12)]]
#if GLASS
                  , primitive_acceleration_structure stops [[buffer(13)]],
                  primitive_acceleration_structure panes [[buffer(14)]],
                  const device uint *pane_of [[buffer(15)]]
#endif
                  ) {
  if (at.x >= u.width || at.y >= u.height) return;
  uint pixel = at.y * u.width + at.x;
  float4 total = float4(0), floor_total = float4(0), gbuf_total = float4(0), alb_total = float4(0);
  float all_lamps = 0;
  for (uint i = 0; i < u.lamps; i++) all_lamps += strength(lamps[i]);
  Shade part;
  part.solid = solid; part.corners = corners; part.made_of = made_of; part.materials = materials;
#if GLASS
  part.stops = stops; part.panes = panes; part.pane_of = pane_of;
#endif
  float level = u.ground.w;
  // Only place a virtual ground table beneath the part when the camera is above it (not looking up at a ceiling part)
  bool has_ground = u.eye.z >= level;

  // Screen-space R2 low-discrepancy shifts push Monte Carlo error into high frequencies (avoiding blotchy clumps)
  float salt_a = float(u.salt) * 0.6180339887f, salt_b = float(u.salt) * 0.3247179572f;
  float2 jitter_shift = fract(float2(0.7548776662f * float(at.x) + 0.5698402910f * float(at.y) + salt_a,
                                     0.5698402910f * float(at.x) + 0.4301597090f * float(at.y) + salt_b));
  float2 bsdf_shift = fract(float2(0.6180339887f * float(at.x) + 0.7548776662f * float(at.y) + salt_b + 0.137f,
                                   0.3247179572f * float(at.x) + 0.5698402910f * float(at.y) + salt_a + 0.419f));
  float2 lamp_shift = fract(float2(0.4301597090f * float(at.x) + 0.6180339887f * float(at.y) + salt_a + 0.713f,
                                   0.7548776662f * float(at.x) + 0.3247179572f * float(at.y) + salt_b + 0.281f));

  for (uint ray_no = 0; ray_no < u.samples; ray_no++) {
    uint sample_idx = u.done + ray_no;
    uint seed = mixed(pixel * 9781u + mixed((u.salt + sample_idx) * 6271u + 1u));
    // A ray through a place near the pixel's middle, most often close to it: this is what makes edges smooth
    float2 u_pix = r2_point(sample_idx, jitter_shift);
    float jx = (u_pix.x < 0.5f ? sqrt(2.0f * u_pix.x) - 1.0f : 1.0f - sqrt(2.0f - 2.0f * u_pix.x));
    float jy = (u_pix.y < 0.5f ? sqrt(2.0f * u_pix.y) - 1.0f : 1.0f - sqrt(2.0f - 2.0f * u_pix.y));
    float sx = (float(at.x) + 0.5f + jx * 0.75f) / float(u.width) * 2 - 1;
    float sy = 1 - (float(at.y) + 0.5f + jy * 0.75f) / float(u.height) * 2;
    float3 from = u.eye.xyz;
    float3 d = normalize(u.forward.xyz + sx * u.right.xyz + sy * u.up.xyz);
    if (u.eye.w > 0) {
      // All rays for the same image point meet on the focal plane.
      float2 lens = r2_point(sample_idx, fract(jitter_shift.yx + float2(0.37f, 0.73f)));
      float angle = 2 * PI * lens.y;
      float3 axis = cos(angle) * normalize(u.right.xyz) + sin(angle) * normalize(u.up.xyz);
      float3 offset = u.eye.w * sqrt(lens.x) * axis;
      from += offset;
      d = normalize(d * (u.forward.w / dot(d, u.forward.xyz)) - offset);
    }
    float3 carried = float3(1);   // how much of the light that this ray finds will reach the eye
    float3 got = float3(0);
    float odds = 0;               // how likely the surface before was to send the ray this way
    bool one_lamp = false;        // that surface took the light of one lamp, picked by chance, and not of each
    bool nee_lamps = false;       // that step took direct light from the studio's lamps
    bool nee_emits = false;       // that step took direct light from the part's own glowing triangles
    float3 emit_n = float3(0);    // geometric normal at the previous NEE point (for exact Light BVH MIS)
    bool emit_has_n = false;
    float emit_scatter = 0.0f;    // medium scatter at the previous NEE point (for exact Light BVH MIS)
    bool straight = true;         // the ray has come straight from the eye, but for clear bodies that it went through
    bool met = false;             // the first thing in the ray's way was the part
    bool had_opaque = false;      // the ray has bounced off an opaque surface (for indirect firefly clamping)
    float3 hit_n = float3(0), hit_alb = float3(1);
    float hit_z = 0.0f;
    float open = 0;               // how much of the page shows along this ray: all of it beside the part, some through a clear body
    uint bounce = 0;              // how many times the ray has been turned back. Going through a clear face doesn't count.

        for (uint step = 0; step < u.bounces + 16 && bounce <= u.bounces; step++) {
      Hit h = nearest(solid, from, d, 0.0f, FAR);
      float far = h.far;
      bool on_ground = false;
      if (has_ground && d.z < -1e-7f) {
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
      float clear = 0, bends = 1.5f, scatter = 0, fibre_radius = 0;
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
        fibre_radius = max(0.0f, -m.more.w);
        if (step == 0) {
          met = true;
          hit_n = s.n;
          hit_z = far;
          hit_alb = most_of(m.glow.xyz) > 0 ? float3(1.0f) : max(m.colour.xyz, float3(0.05f));
        }
        // Light that this surface gives off itself
        if (entering && most_of(m.glow.xyz) > 0) {
          float w = 1.0f;
          if (nee_emits && u.emitters > 0) {
            float tri_area = 0.5f * length(tri_cross(corners, h.triangle));
            float cos_e = max(1e-6f, -dot(d, s.flat));
            float pmf = light_tree_pmf(light_nodes, emit_leaves, u.emitters, h.triangle, from, emit_n, emit_has_n, emit_scatter);
            float chosen = pmf * (far * far) / (cos_e * max(tri_area, 1e-12f));
            w = odds * odds / (odds * odds + chosen * chosen);
          }
          float3 add = carried * m.glow.xyz * w;
          if (had_opaque || bounce >= 4) add = clamp_lum(add, 24.0f);
          got += add;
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
          // High single-scattering albedo for opal diffusers (avoids muddy exponential darkening across bounces)
          carried *= pow(max(tint, float3(0.01f)), float3(0.15f));
          if (u.emitters > 0) {
            uint e_tri; float pmf;
            if (sample_light_tree(light_nodes, sp, float3(0), false, scatter, chance(seed), e_tri, pmf)) {
              float3 a = corners[3 * e_tri], b = corners[3 * e_tri + 1], c = corners[3 * e_tri + 2];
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
                // Only directly sample emitters inside the same medium (not across opaque/translucent walls, avoiding double-counting)
                if (tilt > 0 && !blocked(part.solid, sp, l, max(0.0f, dist - u.nudge * 2))) {
                  float tr = exp(-scatter * dist);
                  float phase = hg_phase(dot(d, l), OPAL_G);
                  float chosen = pmf * (dist * dist) / (tilt * tri_area);
                  Material em = materials[made_of[e_tri]];
                  float3 add = carried * tr * phase * em.glow.xyz / chosen * (chosen * chosen / (chosen * chosen + phase * phase));
                  got += clamp_lum(add, bounce == 0 ? 40.0f : 16.0f);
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
          one_lamp = true; nee_lamps = false; nee_emits = u.emitters > 0;
          emit_n = float3(0); emit_has_n = false; emit_scatter = scatter;
          straight = false; bounce++;
          continue;
        }
      }
      // Opal translucent body: glossy Fresnel + milky diffuse + two-lobe frosted/translucent transmission with exact two-sided NEE
      if (!on_ground && scatter > 0) {
        float t_share = clamp(clear / 0.78f, 0.15f, 0.78f);
        float f_nv = brightness(mirrored(s.mirror, dot(s.n, v)));
        float p_trans = (1.0f - f_nv) * t_share;
        float p_refl = 1.0f - p_trans;
        // Real white opal polycarbonate has very high albedo (>96%) so multiple bounces stay bright and creamy, not grey/dirty
        float3 opal_col = least_of(tint) > 0.75f ? mix(tint, float3(0.97f, 0.965f, 0.95f), 0.65f) : tint;
        Surface sr = s;
        sr.matt = opal_col * (1.0f - t_share);
        float3 wall_tint = least_of(tint) > 0.75f ? mix(float3(1.0f), opal_col, 0.35f) : sqrt(max(tint, float3(0.0f)));
        float3 start_front = p + s.flat * u.nudge;
        float3 start_back = p - s.flat * u.nudge;
        bool each = bounce == 0;
        // Blend wide creamy Lambertian translucency (52%) and soft frosted forward transmission (48%)
        float w_fwd = 0.48f, w_diff = 1.0f - w_fwd;
        float eta = entering ? 1.0f / bends : bends;
        float3 refr = refract(d, s.n, eta);
        float3 t0 = (dot(refr, refr) > 1e-6f && dot(refr, -s.flat) > 0.02f) ? normalize(refr) : -s.n;
        float r_eff = clamp(s.rough, 0.24f, 0.55f);
        float fwd_k = clamp(1.8f / (r_eff * r_eff) - 2.0f, 8.0f, 36.0f);

        // Front-side NEE: studio lamps (on outer faces)
        if (entering && all_lamps > 0) {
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
            float2 ul = each ? r2_point(sample_idx + i * 193u, lamp_shift) : float2(chance(seed), chance(seed));
            float a = ul.x * 2 - 1, b = ul.y * 2 - 1;
            float3 on_lamp = lamps[i].centre.xyz + a * lamps[i].across.xyz + b * lamps[i].down.xyz;
            float3 l = on_lamp - start_front; float dist = length(l); l /= dist;
            float tilt = -dot(l, facing(lamps[i]));
            if (tilt <= 0 || dot(l, s.flat) <= 0) continue;
            float mine;
            float3 share = passed(sr, v, l, mine);
            mine *= p_refl;
            if (mine <= 0) continue;
            float chosen = picked * dist * dist / (tilt * area(lamps[i]));
            float3 through = let_through(u, part, start_front, l, dist);
            if (most_of(through) <= 0) continue;
            float3 add = carried * through * share * dot(s.n, l) * glow(lamps[i], a, b) / chosen * (chosen * chosen / (chosen * chosen + mine * mine));
            got += bounce > 0 ? clamp_lum(add, 12.0f) : add;
          }
        }
        // Front-side NEE: emitters on the reflection side
        if (u.emitters > 0) {
          uint e_tri; float pmf;
          float front_sc = entering ? 0.0f : scatter;
          if (sample_light_tree(light_nodes, start_front, s.flat, true, front_sc, chance(seed), e_tri, pmf)) {
            float3 a = corners[3 * e_tri], b = corners[3 * e_tri + 1], c = corners[3 * e_tri + 2];
            float r1 = sqrt(chance(seed)), r2 = chance(seed);
            float3 ep = a * (1 - r1) + b * (r1 * (1 - r2)) + c * (r1 * r2);
            float3 cr = cross(b - a, c - a);
            float len = length(cr);
            float tri_area = 0.5f * len;
            float3 en = len > 1e-12f ? cr / len : float3(0, 0, 1);
            float3 l = ep - start_front;
            float dist = length(l);
            if (dist > u.nudge * 4 && tri_area > 0) {
              l /= dist;
              float tilt = -dot(l, en);
              if (tilt > 0 && dot(l, s.flat) > 0) {
                float mine;
                float3 share = passed(sr, v, l, mine);
                mine *= p_refl;
                if (mine > 0 && !blocked(part.solid, start_front, l, max(0.0f, dist - u.nudge * 2))) {
                  float tr = entering ? 1.0f : exp(-scatter * dist);
                  float chosen = pmf * (dist * dist) / (tilt * tri_area);
                  Material em = materials[made_of[e_tri]];
                  float3 add = carried * tr * share * dot(s.n, l) * em.glow.xyz / chosen * (chosen * chosen / (chosen * chosen + mine * mine));
                  got += bounce > 0 ? clamp_lum(add, 12.0f) : clamp_lum(add, 24.0f);
                }
              }
            }
          }
        }
        // Back-side (translucent + frosted forward) NEE: emitters behind the translucent wall
        if (u.emitters > 0) {
          float3 back_n = -s.flat;
          float back_sc = entering ? scatter : 0.0f;
          uint e_tries = (!entering && bounce <= 2) ? 2u : 1u;
          float inv_tries = 1.0f / float(e_tries);
          for (uint ei = 0; ei < e_tries; ei++) {
            uint e_tri; float pmf;
            if (!sample_light_tree(light_nodes, start_back, back_n, true, back_sc, chance(seed), e_tri, pmf)) break;
            float3 a = corners[3 * e_tri], b = corners[3 * e_tri + 1], c = corners[3 * e_tri + 2];
            float r1 = sqrt(chance(seed)), r2 = chance(seed);
            float3 ep = a * (1 - r1) + b * (r1 * (1 - r2)) + c * (r1 * r2);
            float3 cr = cross(b - a, c - a);
            float len = length(cr);
            float tri_area = 0.5f * len;
            float3 en = len > 1e-12f ? cr / len : float3(0, 0, 1);
            float3 l = ep - start_back;
            float dist = length(l);
            if (dist > u.nudge * 4 && tri_area > 0) {
              l /= dist;
              float tilt = -dot(l, en);
              float nl_back = dot(-s.n, l);
              if (tilt > 0 && dot(l, back_n) > 0 && nl_back > 0) {
                if (!blocked(part.solid, start_back, l, max(0.0f, dist - u.nudge * 2))) {
                  float tr = entering ? exp(-scatter * dist) : 1.0f;
                  float lobe = w_diff * (nl_back / PI) + w_fwd * fwd_lobe_pdf(t0, l, fwd_k);
                  float mine = p_trans * lobe;
                  float chosen = pmf * (dist * dist) / (tilt * tri_area);
                  Material em = materials[made_of[e_tri]];
                  float3 add = carried * tr * (p_trans * wall_tint * lobe) * em.glow.xyz / chosen * (chosen * chosen / (chosen * chosen + mine * mine));
                  got += clamp_lum(add, (had_opaque || bounce >= 4) ? 20.0f : 120.0f) * inv_tries;
                }
              }
            }
          }
        }
        // Back-side NEE to studio lamps when exiting into air
        if (!entering && all_lamps > 0) {
          float pick = chance(seed) * all_lamps, sum = 0;
          uint li = 0;
          for (uint i = 0; i < u.lamps; i++) {
            li = i; sum += strength(lamps[i]);
            if (pick < sum) break;
          }
          float a = chance(seed) * 2 - 1, b = chance(seed) * 2 - 1;
          float3 on_lamp = lamps[li].centre.xyz + a * lamps[li].across.xyz + b * lamps[li].down.xyz;
          float3 l = on_lamp - start_back; float dist = length(l); l /= dist;
          float tilt = -dot(l, facing(lamps[li]));
          float nl_back = dot(-s.n, l);
          if (tilt > 0 && dot(l, -s.flat) > 0 && nl_back > 0 && !blocked(part.solid, start_back, l, dist)) {
            float lobe = w_diff * (nl_back / PI) + w_fwd * fwd_lobe_pdf(t0, l, fwd_k);
            float mine = p_trans * lobe;
            float chosen = (strength(lamps[li]) / all_lamps) * dist * dist / (tilt * area(lamps[li]));
            float3 add = carried * (p_trans * wall_tint * lobe) * glow(lamps[li], a, b) / chosen * (chosen * chosen / (chosen * chosen + mine * mine));
            got += clamp_lum(add, 12.0f);
          }
        }

        // Continue ray: either two-lobe translucent/frosted transmission or surface reflection
        if (chance(seed) < p_trans) {
          float2 ut = each ? r2_point(sample_idx, bsdf_shift) : float2(chance(seed), chance(seed));
          float3 next = (chance(seed) < w_fwd) ? sample_fwd_lobe(t0, fwd_k, ut) : scattered(-s.n, ut);
          float nl_back = dot(-s.n, next);
          if (dot(next, -s.flat) <= 0 || nl_back <= 0) break;
          odds = p_trans * (w_diff * (nl_back / PI) + w_fwd * fwd_lobe_pdf(t0, next, fwd_k));
          carried *= wall_tint;
          if (bounce >= 3) {
            float keep = clamp(most_of(carried), 0.05f, 1.0f);
            if (chance(seed) > keep) break;
            carried /= keep;
          }
          from = start_back; d = next;
          one_lamp = true; nee_lamps = !entering && all_lamps > 0; nee_emits = u.emitters > 0;
          emit_n = -s.flat; emit_has_n = true; emit_scatter = entering ? scatter : 0.0f;
          straight = false; bounce++;
        } else {
          float2 ur = each ? r2_point(sample_idx, bsdf_shift) : float2(chance(seed), chance(seed));
          float3 next = sent_u(sr, v, chance(seed), ur);
          if (dot(next, s.flat) <= 0) break;
          float3 share = passed(sr, v, next, odds);
          odds *= p_refl;
          if (odds <= 1e-8f) break;
          carried *= share * dot(s.n, next) / odds;
          if (bounce >= 3) {
            float keep = clamp(most_of(carried), 0.05f, 1.0f);
            if (chance(seed) > keep) break;
            carried /= keep;
          }
          from = start_front; d = next;
          one_lamp = !each; nee_lamps = entering && all_lamps > 0; nee_emits = u.emitters > 0;
          emit_n = s.flat; emit_has_n = true; emit_scatter = entering ? 0.0f : scatter;
          straight = false; bounce++;
        }
        continue;
      }
      if (clear > 0 && chance(seed) < clear) {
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
          nee_lamps = false; nee_emits = false;
          if (s.rough > 0.03f) straight = false;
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
          float2 ul = each ? r2_point(sample_idx + i * 193u, lamp_shift) : float2(chance(seed), chance(seed));
          float a = ul.x * 2 - 1, b = ul.y * 2 - 1;
          float3 on_lamp = lamps[i].centre.xyz + a * lamps[i].across.xyz + b * lamps[i].down.xyz;
          float3 l = on_lamp - start; float dist = length(l); l /= dist;
          float tilt = -dot(l, facing(lamps[i]));
          // Forward scattering through a strand. The first and third corners
          // run along the hair. Start the shadow ray beyond its own diameter.
          if (fibre_radius > 0 && tilt > 0 && dot(l, v) < 0) {
            uint base = 3 * h.triangle;
            float3 tangent = normalize(float3(corners[base+2]) - float3(corners[base]));
            float across = length(cross(l, tangent));
            float skip = min(2.4f * fibre_radius / max(across, 0.1f), 0.99f * dist);
            float width = max(s.rough, 0.10f);
            float longitudinal = dot(tangent, l + v) / width;
            float lobe = across * exp(-0.5f * longitudinal * longitudinal) * smoothstep(0.0f, 0.8f, -dot(l,v));
            float3 through = let_through(u, part, p + skip*l, l, dist - skip);
            got += carried * through * pow(tint, float3(0.25f)) * glow(lamps[i], a, b)
              * (lobe * tilt * area(lamps[i]) / (2.5066f * width * picked * dist * dist));
          }
          if (tilt <= 0 || dot(l, s.flat) <= 0) continue;
          float mine;
          float3 share = passed(s, v, l, mine);
          if (mine <= 0) continue;
          float chosen = picked * dist * dist / (tilt * area(lamps[i]));
          float3 through = let_through(u, part, start, l, dist);
          if (most_of(through) <= 0) continue;
          float3 add = carried * through * share * dot(s.n, l) * glow(lamps[i], a, b) / chosen * (chosen * chosen / (chosen * chosen + mine * mine));
          got += bounce > 0 ? clamp_lum(add, 12.0f) : add;
        }
      }

      // Direct light from the part's own glowing triangles via the Light BVH (skipped on the invisible virtual ground)
      if (!on_ground && u.emitters > 0) {
        uint e_tries = bounce == 0 ? 2u : 1u;
        float inv_tries = 1.0f / float(e_tries);
        for (uint ei = 0; ei < e_tries; ei++) {
          uint e_tri; float pmf;
          if (!sample_light_tree(light_nodes, start, s.flat, true, 0.0f, chance(seed), e_tri, pmf)) break;
          float3 a = corners[3 * e_tri], b = corners[3 * e_tri + 1], c = corners[3 * e_tri + 2];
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
                float chosen = pmf * (dist * dist) / (tilt * tri_area);
                float3 through = let_through(u, part, start, l, max(0.0f, dist - u.nudge * 2));
                if (most_of(through) > 0) {
                  Material em = materials[made_of[e_tri]];
                  float3 add = carried * through * share * dot(s.n, l) * em.glow.xyz / chosen * (chosen * chosen / (chosen * chosen + mine * mine));
                  got += (bounce > 0 ? clamp_lum(add, 12.0f) : clamp_lum(add, 24.0f)) * inv_tries;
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

      // The ray goes on, the way the surface would send light (QMC stratified on bounce 0)
      float2 ub = each ? r2_point(sample_idx, bsdf_shift) : float2(chance(seed), chance(seed));
      float3 next = sent_u(s, v, chance(seed), ub);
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
      one_lamp = !each; nee_lamps = all_lamps > 0; nee_emits = !on_ground && u.emitters > 0;
      emit_n = s.flat; emit_has_n = true; emit_scatter = 0.0f;
      had_opaque = true; straight = false; bounce++;
    }
    // A ray's light is odd now and then, from a number divided by nearly nothing. Leave such a ray out.
    if (!all(isfinite(got))) got = float3(0);
    if (met) {
      float w_cov = 1.0f - open;
      float lum = brightness(got);
      total += float4(got, w_cov);
      gbuf_total += float4(hit_n * w_cov, hit_z * w_cov);
      alb_total += float4(hit_alb * w_cov, lum * lum);
    }
  }
  // The first rays of a picture start it again, so a camera that has moved needs no cleared rows
  if (u.done == 0) {
    light[pixel] = total;
    floor_light[pixel] = floor_total;
    gbuf[pixel] = gbuf_total;
    albedo_m2[pixel] = alb_total;
  } else {
    light[pixel] += total;
    floor_light[pixel] += floor_total;
    gbuf[pixel] += gbuf_total;
    albedo_m2[pixel] += alb_total;
  }
}

// --- edge-preserving variance-guided A-Trous denoiser ------------------------------------

static inline float3 safe_normal(float3 n) {
  float l = length(n);
  return l > 1e-6f ? n / l : float3(0, 0, 1);
}

// Prepare demodulated radiance + per-pixel variance of the mean, with gentle firefly suppression
kernel void denoise_prep(uint2 at [[thread_position_in_grid]],
                         constant Uniforms &u [[buffer(0)]],
                         const device float4 *light [[buffer(1)]],
                         const device float4 *gbuf [[buffer(2)]],
                         const device float4 *albedo_m2 [[buffer(3)]],
                         device float4 *out_buf [[buffer(4)]]) {
  if (at.x >= u.width || at.y >= u.height) return;
  uint pixel = at.y * u.width + at.x;
  float rays = max(1.0f, float(u.done + u.samples));
  float4 lp = light[pixel];
  float cov = saturate(lp.w / rays);
  if (cov < 0.01f) { out_buf[pixel] = float4(0); return; }

  float3 mean_rgb = lp.xyz / rays;
  float4 ap = albedo_m2[pixel];
  float3 mean_alb = max(ap.xyz / max(lp.w, 1e-4f), float3(0.05f));
  float mean_l = brightness(mean_rgb);
  float mean_l2 = ap.w / rays;
  float var_sample = max(0.0f, mean_l2 - mean_l * mean_l);
  float var_mean = var_sample / rays;

  // Suppress isolated single-pixel fireflies on opaque regions before wavelet filtering
  if (cov >= 0.85f && rays >= 8.0f && var_mean > 1e-4f) {
    float3 np = safe_normal(gbuf[pixel].xyz);
    float sum_l = 0.0f;
    float cnt = 0.0f;
    for (int dy = -1; dy <= 1; dy++) {
      int ny = int(at.y) + dy;
      if (ny < 0 || ny >= int(u.height)) continue;
      for (int dx = -1; dx <= 1; dx++) {
        if (dx == 0 && dy == 0) continue;
        int nx = int(at.x) + dx;
        if (nx < 0 || nx >= int(u.width)) continue;
        uint q = uint(ny) * u.width + uint(nx);
        float4 lq = light[q];
        if (saturate(lq.w / rays) < 0.85f) continue;
        float3 nq = safe_normal(gbuf[q].xyz);
        if (dot(np, nq) < 0.8f) continue;
        sum_l += brightness(lq.xyz / rays);
        cnt += 1.0f;
      }
    }
    if (cnt >= 3.0f) {
      float nbr_l = sum_l / cnt;
      // Trigger only when sample variance is huge relative to mean² (true rare-ray firefly, never a real highlight)
      float cap = nbr_l * 1.8f + 0.08f;
      if (mean_l > cap && var_sample > 2.0f * mean_l * mean_l) {
        mean_rgb *= cap / mean_l;
        mean_l = cap;
        var_mean = min(var_mean, cap * cap / rays);
      }
    }
  }

  float alb_lum = max(brightness(mean_alb), 0.05f);
  float3 demod = mean_rgb / mean_alb;
  float var_demod = var_mean / (alb_lum * alb_lum);
  out_buf[pixel] = float4(demod, var_demod);
}

// One 5x5 A-Trous wavelet pass guided by primary normal, depth, albedo, and per-pixel variance
kernel void denoise_atrous(uint2 at [[thread_position_in_grid]],
                           constant Uniforms &u [[buffer(0)]],
                           constant uint &step_size [[buffer(1)]],
                           const device float4 *light [[buffer(2)]],
                           const device float4 *gbuf [[buffer(3)]],
                           const device float4 *albedo_m2 [[buffer(4)]],
                           const device float4 *src [[buffer(5)]],
                           device float4 *dst [[buffer(6)]]) {
  if (at.x >= u.width || at.y >= u.height) return;
  uint pixel = at.y * u.width + at.x;
  float rays = max(1.0f, float(u.done + u.samples));
  float4 lp = light[pixel];
  float cov_p = saturate(lp.w / rays);
  float4 center = src[pixel];
  // Leave background and partial-coverage silhouette / clear-glass pixels untouched for crisp edges
  if (cov_p < 0.85f) { dst[pixel] = center; return; }

  float4 gp = gbuf[pixel];
  float3 n_p = safe_normal(gp.xyz);
  float z_p = gp.w / max(lp.w, 1e-4f);
  float3 alb_p = albedo_m2[pixel].xyz / max(lp.w, 1e-4f);
  float l_p = brightness(center.xyz);

  // Local depth gradient (dz/dx, dz/dy) so tilted flat surfaces and curved walls aren't cut off by raw |z_p - z_q|
  float dz_dx = 0.0f, dz_dy = 0.0f;
  if (at.x + 1u < u.width && at.x > 0u) {
    uint ql = pixel - 1u, qr = pixel + 1u;
    float4 ll = light[ql], lr = light[qr];
    bool vl = saturate(ll.w / rays) >= 0.85f && dot(n_p, safe_normal(gbuf[ql].xyz)) > 0.85f;
    bool vr = saturate(lr.w / rays) >= 0.85f && dot(n_p, safe_normal(gbuf[qr].xyz)) > 0.85f;
    if (vl && vr) dz_dx = 0.5f * (gbuf[qr].w / max(lr.w, 1e-4f) - gbuf[ql].w / max(ll.w, 1e-4f));
    else if (vr) dz_dx = gbuf[qr].w / max(lr.w, 1e-4f) - z_p;
    else if (vl) dz_dx = z_p - gbuf[ql].w / max(ll.w, 1e-4f);
  }
  if (at.y + 1u < u.height && at.y > 0u) {
    uint qu = pixel - u.width, qd = pixel + u.width;
    float4 lu = light[qu], ld = light[qd];
    bool vu = saturate(lu.w / rays) >= 0.85f && dot(n_p, safe_normal(gbuf[qu].xyz)) > 0.85f;
    bool vd = saturate(ld.w / rays) >= 0.85f && dot(n_p, safe_normal(gbuf[qd].xyz)) > 0.85f;
    if (vu && vd) dz_dy = 0.5f * (gbuf[qd].w / max(ld.w, 1e-4f) - gbuf[qu].w / max(lu.w, 1e-4f));
    else if (vd) dz_dy = gbuf[qd].w / max(ld.w, 1e-4f) - z_p;
    else if (vu) dz_dy = z_p - gbuf[qu].w / max(lu.w, 1e-4f);
  }

  // Smooth the variance estimate over 3x3 valid neighbors (SVGF) for stable luminance stopping
  float var_sum = 0.0f, var_w = 0.0f;
  float g3[3] = { 0.25f, 0.5f, 0.25f };
  for (int dy = -1; dy <= 1; dy++) {
    int ny = int(at.y) + dy;
    if (ny < 0 || ny >= int(u.height)) continue;
    for (int dx = -1; dx <= 1; dx++) {
      int nx = int(at.x) + dx;
      if (nx < 0 || nx >= int(u.width)) continue;
      uint q = uint(ny) * u.width + uint(nx);
      if (saturate(light[q].w / rays) < 0.85f) continue;
      float w = g3[dx + 1] * g3[dy + 1];
      var_sum += w * src[q].w;
      var_w += w;
    }
  }
  float var_p = var_w > 0.0f ? var_sum / var_w : center.w;
  float sigma_l = 4.0f * sqrt(max(var_p, 1e-8f)) + 1e-3f;
  float z_floor = 0.006f * max(z_p, 1e-4f);

  float k5[5] = { 0.0625f, 0.25f, 0.375f, 0.25f, 0.0625f };
  float3 sum_c = center.xyz * (k5[2] * k5[2]);
  float sum_v = center.w * (k5[2] * k5[2]) * (k5[2] * k5[2]);
  float sum_w = k5[2] * k5[2];
  int st = int(step_size);

  for (int dy = -2; dy <= 2; dy++) {
    int ny = int(at.y) + dy * st;
    if (ny < 0 || ny >= int(u.height)) continue;
    float ky = k5[dy + 2];
    for (int dx = -2; dx <= 2; dx++) {
      if (dx == 0 && dy == 0) continue;
      int nx = int(at.x) + dx * st;
      if (nx < 0 || nx >= int(u.width)) continue;
      uint q = uint(ny) * u.width + uint(nx);
      float4 lq = light[q];
      if (saturate(lq.w / rays) < 0.85f) continue;
      float4 gq = gbuf[q];
      float3 n_q = safe_normal(gq.xyz);
      float nd = dot(n_p, n_q);
      if (nd <= 0.0f) continue;
      float w_n = pow(nd, 28.0f);
      float z_q = gq.w / max(lq.w, 1e-4f);
      float z_pred = z_p + float(dx * st) * dz_dx + float(dy * st) * dz_dy;
      float z_tol = 1.5f * (abs(float(dx * st) * dz_dx) + abs(float(dy * st) * dz_dy)) + z_floor;
      float w_z = exp(-abs(z_q - z_pred) / (z_tol + 1e-6f));
      float3 alb_q = albedo_m2[q].xyz / max(lq.w, 1e-4f);
      float3 da = alb_p - alb_q;
      float w_a = exp(-dot(da, da) / 0.015f);
      float4 sq = src[q];
      float l_q = brightness(sq.xyz);
      float diff = max(abs(l_p - l_q), 0.5f * length(center.xyz - sq.xyz));
      float w_l = exp(-diff / sigma_l);
      float w = ky * k5[dx + 2] * w_n * w_z * w_a * w_l;
      sum_c += w * sq.xyz;
      sum_v += w * w * sq.w;
      sum_w += w;
    }
  }
  // Damped correlated variance propagation so wider wavelet scales keep smoothing low-frequency mottle
  float next_v = max(sum_v / (sum_w * sum_w), center.w * 0.45f);
  dst[pixel] = float4(sum_c / sum_w, next_v);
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

// Buffers: 0 settings, 1 light sums, 2 floor sums, 3 primary albedo+lum², 4 denoised demodulated rgb, 5 picture
kernel void resolve(uint2 at [[thread_position_in_grid]],
                    constant Uniforms &u [[buffer(0)]],
                    const device float4 *light [[buffer(1)]],
                    const device float4 *floor_light [[buffer(2)]],
                    const device float4 *albedo_m2 [[buffer(3)]],
                    const device float4 *denoised [[buffer(4)]],
                    device uint *picture [[buffer(5)]]) {
  if (at.x >= u.width || at.y >= u.height) return;
  uint pixel = at.y * u.width + at.x;
  // After `trace` in the same piece of work, the rays of that run count too
  float rays = max(1.0f, float(u.done + u.samples));
  float4 l = light[pixel], f = floor_light[pixel];
  float cov = saturate(l.w / rays);
  float3 rgb = l.xyz / rays;
  if (cov >= 0.85f) {
    float3 alb = max(albedo_m2[pixel].xyz / max(l.w, 1e-4f), float3(0.05f));
    rgb = denoised[pixel].xyz * alb;
  }
  // The light that the part sends to this pixel. A pixel is as solid as the share of its rays that the part stopped.
  // A clear body stops few, but a lamp's reflection in it is bright: such a pixel is as solid as that light needs.
  if (u.horizon.w > 0) {
    rgb += (1.0f - cov) * u.horizon.xyz;
    cov = 1.0f;
  }
  float3 own = saturate(pressed(rgb * u.exposure));
  float part = max(cov, most_of(own));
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
  // Break up contours before rounding. A fixed triangular dither at each
  // pixel keeps still frames still, and a shared RGB offset avoids colour noise.
  uint bits = mixed(pixel);
  float noise = (float(bits & 65535u) - float(bits >> 16)) / 65536.0f;
  float dither = u.zenith.w * noise * solid;
  uint3 c = uint3(round(clamp(out * 255.0f + dither, 0.0f, 255.0f)));
  picture[pixel] = c.x | (c.y << 8) | (c.z << 16) | (uint(round(solid * 255)) << 24);
}
"""

export SHADER
