# The picture of a design, drawn by the Mac's graphics card through Metal.
#
# A native Metal counterpart to `cad/gl.jl` with the same types, shaders,
# multi-pass edge occlusion, logarithmic depth, section caps, and buffer cache,
# running on the shared `MTLDevice` and `MTLCommandQueue` from `cad/metal.jl`.
#
#     stage = Stage()
#     pixels = picture!(stage, 1600, 1000, eye, [Solid(...), Lines(...), Sheet(...)], background)
#
# With `read=false` the resolved 1x RGBA8 `MTLTexture` stays on the GPU in
# `stage.colour` so Skia on Metal can wrap it zero-copy on the same command queue.

@use "github.com/jkroso/UI.jl/Interface/objc" libobjc cls sel msg send get_value nsstring with_pool
@use "./metal" Card Id card said close!
@use "./scene" Eye axes place Vec3 dot scale

# Metal constants verified against MacOSX.sdk/System/Library/Frameworks/Metal.framework/Headers/
const MTL_PIXEL_FORMAT_INVALID = UInt(0)
const MTL_PIXEL_FORMAT_RGBA8_UNORM = UInt(70)
const MTL_PIXEL_FORMAT_DEPTH32_STENCIL8 = UInt(260)
const MTL_TEXTURE_TYPE_2D = UInt(2)
const MTL_TEXTURE_TYPE_2D_MS = UInt(4)
const MTL_TEXTURE_USAGE_SHADER_READ = UInt(0x0001)
const MTL_TEXTURE_USAGE_RENDER_TARGET = UInt(0x0004)
const MTL_STORAGE_MODE_SHARED = UInt(0)
const MTL_STORAGE_MODE_MANAGED = UInt(1)
const MTL_STORAGE_MODE_PRIVATE = UInt(2)
const MTL_RESOURCE_STORAGE_MODE_SHARED = UInt(0)
const MTL_LOAD_ACTION_DONT_CARE = UInt(0)
const MTL_LOAD_ACTION_LOAD = UInt(1)
const MTL_LOAD_ACTION_CLEAR = UInt(2)
const MTL_STORE_ACTION_DONT_CARE = UInt(0)
const MTL_STORE_ACTION_STORE = UInt(1)
const MTL_STORE_ACTION_MS_RESOLVE = UInt(2)
const MTL_COMPARE_EQUAL = UInt(2)
const MTL_COMPARE_LESS_EQUAL = UInt(3)
const MTL_COMPARE_GREATER = UInt(4)
const MTL_COMPARE_ALWAYS = UInt(7)
const MTL_STENCIL_KEEP = UInt(0)
const MTL_STENCIL_ZERO = UInt(1)
const MTL_STENCIL_INVERT = UInt(5)
const MTL_BLEND_FACTOR_ONE = UInt(1)
const MTL_BLEND_FACTOR_SRC_ALPHA = UInt(4)
const MTL_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA = UInt(5)
const MTL_BLEND_OP_ADD = UInt(0)
const MTL_COLOR_WRITE_NONE = UInt(0)
const MTL_COLOR_WRITE_ALL = UInt(0xf)
const MTL_PRIMITIVE_TRIANGLE = UInt(3)
const MTL_VERTEX_FORMAT_FLOAT = UInt(28)
const MTL_VERTEX_FORMAT_FLOAT2 = UInt(29)
const MTL_VERTEX_FORMAT_FLOAT3 = UInt(30)
const MTL_VERTEX_STEP_PER_VERTEX = UInt(1)
const MTL_CULL_NONE = UInt(0)

struct MTLClearColor
  r::Float64
  g::Float64
  b::Float64
  a::Float64
end

struct MTLViewport
  origin_x::Float64
  origin_y::Float64
  width::Float64
  height::Float64
  znear::Float64
  zfar::Float64
end

struct MTLOrigin
  x::UInt
  y::UInt
  z::UInt
end

struct MTLSize
  width::UInt
  height::UInt
  depth::UInt
end

struct MTLRegion
  origin::MTLOrigin
  size::MTLSize
end

# Objective-C helpers for Metal types not covered by `UI.jl/Interface/objc`'s `send`
at(arr::Id, i::Integer) = ccall((:objc_msgSend, libobjc), Id, (Id, Id, UInt), arr, sel("objectAtIndexedSubscript:"), UInt(i))
send_u32(obj::Id, name, arg::UInt32) = ccall((:objc_msgSend, libobjc), Cvoid, (Id, Id, UInt32), obj, sel(name), arg)
set_clear_color(att::Id, r, g, b, a) = ccall((:objc_msgSend, libobjc), Cvoid, (Id, Id, MTLClearColor), att, sel("setClearColor:"),
                                             MTLClearColor(Float64(r), Float64(g), Float64(b), Float64(a)))
set_viewport(enc::Id, w, h) = ccall((:objc_msgSend, libobjc), Cvoid, (Id, Id, MTLViewport), enc, sel("setViewport:"),
                                    MTLViewport(0.0, 0.0, Float64(w), Float64(h), 0.0, 1.0))
set_vertex_buffer(enc::Id, buf::Id, index::Integer) =
  ccall((:objc_msgSend, libobjc), Cvoid, (Id, Id, Id, UInt, UInt), enc, sel("setVertexBuffer:offset:atIndex:"), buf, UInt(0), UInt(index))
set_vertex_bytes(enc::Id, data::Ref{T}, index::Integer) where T =
  GC.@preserve data ccall((:objc_msgSend, libobjc), Cvoid, (Id, Id, Ptr{Cvoid}, UInt, UInt),
                          enc, sel("setVertexBytes:length:atIndex:"), Base.unsafe_convert(Ptr{Cvoid}, data), UInt(sizeof(T)), UInt(index))
set_vertex_bytes(enc::Id, data::Vector{Float32}, index::Integer) =
  GC.@preserve data ccall((:objc_msgSend, libobjc), Cvoid, (Id, Id, Ptr{Cvoid}, UInt, UInt),
                          enc, sel("setVertexBytes:length:atIndex:"), pointer(data), UInt(sizeof(data)), UInt(index))
set_fragment_bytes(enc::Id, data::Ref{T}, index::Integer) where T =
  GC.@preserve data ccall((:objc_msgSend, libobjc), Cvoid, (Id, Id, Ptr{Cvoid}, UInt, UInt),
                          enc, sel("setFragmentBytes:length:atIndex:"), Base.unsafe_convert(Ptr{Cvoid}, data), UInt(sizeof(T)), UInt(index))
set_fragment_texture(enc::Id, tex::Id, index::Integer) =
  ccall((:objc_msgSend, libobjc), Cvoid, (Id, Id, Id, UInt), enc, sel("setFragmentTexture:atIndex:"), tex, UInt(index))
draw_tris(enc::Id, first::Integer, count::Integer) =
  ccall((:objc_msgSend, libobjc), Cvoid, (Id, Id, UInt, UInt, UInt),
        enc, sel("drawPrimitives:vertexStart:vertexCount:"), MTL_PRIMITIVE_TRIANGLE, UInt(first), UInt(count))
release!(x::Id) = (x == C_NULL || msg(x, "release"); C_NULL)

const Colour = NTuple{4,Float32}

"Triangles with light on them. `data` has 7 numbers for each corner: where it is, the way the surface faces there, and the number of its face."
struct Solid
  key::Any
  data::Vector{Float32}
  colour::Colour
  painted::Vector{Pair{Int,Colour}}   # the faces that have a colour of their own in place of the body's
  lit::Vector{Pair{Int,Colour}}       # the faces that have a colour over their own, like the face under the mouse
  through::Bool                       # is it drawn so that what's behind it shows through?
  bare::Bool                          # only its `lit` faces are drawn: the body itself doesn't show
end
Solid(key, data, colour; painted=Pair{Int,Colour}[], lit=Pair{Int,Colour}[], through=colour[4] < 1, bare=false) =
  Solid(key, data, colour, painted, lit, through, bare)

"Flat triangles of one colour, with no light on them. `data` has 3 numbers for each corner: where it is."
struct Sheet
  key::Any
  data::Vector{Float32}
  colour::Colour
end

"Lines. `data` has 6 numbers for each: where it starts and where it ends. Optional `owner` names the `Solid.key` of the body they belong to, and `faces` has the two face numbers on each side of each segment (2 numbers per segment), so edges of a visible face get lifted while edges hidden behind a thin sheet stay strictly occluded. `depth` is `:less` (normal depth-tested), `:greater` (occluded/hidden edges only), or `:none` (unoccluded). `dash` is `(on_px, off_px)` in screen pixels, or `(0, 0)` for solid."
struct Lines
  key::Any
  data::Vector{Float32}
  colour::Colour
  width::Float32
  hidden::Bool
  depth::Symbol
  dash::NTuple{2,Float32}
  fade::NTuple{5,Float32}
  cut::Bool
  owner::Any
  faces::Vector{Float32}
end
Lines(key, data, colour, width; hidden=true, depth=hidden ? :less : :none, dash=(0f0, 0f0),
      fade=(0f0, 0f0, 0f0, 0f0, 0f0), cut=false, owner=nothing, faces=Float32[]) =
  Lines(key, data, colour, Float32(width), depth != :none, depth, (Float32(dash[1]), Float32(dash[2])), fade, cut, owner, faces)

mutable struct Kept
  buffer::Id
  count::Int32
  used::Int
  faces::Dict{Int,NTuple{2,Int32}}
end

# Uniform structs use exclusively 16-byte aligned 4-tuples / float4x4 so Julia and MSL layouts match byte-for-byte.
struct SolidUniforms
  mvp::NTuple{16,Float32}
  look0::NTuple{4,Float32}
  look1::NTuple{4,Float32}
  look2::NTuple{4,Float32}
  cut0::NTuple{4,Float32}
  cut1::NTuple{4,Float32}
  tint::NTuple{4,Float32}
  depth_only::NTuple{4,Float32}   # xyz = depth, w = only
  cap_plain::NTuple{4,Float32}    # xy = cap, z = plain
  ids::NTuple{4,UInt32}           # x = body_id
end

struct LinesUniforms
  mvp::NTuple{16,Float32}
  cut0::NTuple{4,Float32}
  cut1::NTuple{4,Float32}
  tint::NTuple{4,Float32}
  view_width::NTuple{4,Float32}   # xy = view, z = width
  lift::NTuple{4,Float32}         # xyz = lift
  depth::NTuple{4,Float32}        # xyz = depth
  fade_at::NTuple{4,Float32}      # xyz = fade_at, w = fade.x
  dash_fade::NTuple{4,Float32}    # xyz = dash, w = fade.y
  mode::NTuple{4,UInt32}          # x = owner, y = depth_mode
end

struct Pipelines
  solid_mrt::Id
  solid_lit_mrt::Id
  solid_stencil::Id
  solid_through::Id
  lines::Id
  ds_solid_write::Id
  ds_solid_nowrite::Id
  ds_line_greater::Id
  ds_line_none::Id
  ds_cap_count::Id
  ds_cap_draw::Id
end

mutable struct Stage
  gpu::Card
  pipelines::Pipelines
  unified::Bool
  wide::Int
  high::Int
  colour::Id         # 1x RGBA8Unorm MTLTexture (resolved output; zero-copy wrap in Skia)
  mscolour::Id       # 4x MSAA RGBA8Unorm
  msdepth::Id        # 4x MSAA Depth32Float_Stencil8
  msid::Id           # 4x MSAA RGBA8Unorm (body_id, face_id)
  cap_buf::Vector{Float32}
  kept::Dict{Any,Kept}
  frame::Int
  pixels::Vector{UInt8}
  retired::Threads.Atomic{Bool}
end

const SHADERS = """
#include <metal_stdlib>
using namespace metal;

struct SolidIn {
  float3 p [[attribute(0)]];
  float3 n [[attribute(1)]];
  float face [[attribute(2)]];
};

struct SolidUniforms {
  float4x4 mvp;
  float4 look0;
  float4 look1;
  float4 look2;
  float4 cut0;
  float4 cut1;
  float4 tint;
  float4 depth_only; // xyz = depth, w = only
  float4 cap_plain;  // xy = cap, z = plain
  uint4 ids;         // x = body_id
};

struct SolidOut {
  float4 position [[position]];
  float3 facing;
  float3 world;
  float away [[sample_perspective]];
  float z_win [[sample_perspective]];
  float of [[flat]];
};

struct SolidMRTOut {
  float4 colour [[color(0)]];
  float4 body_face [[color(1)]];
  float depth [[depth(any)]];
};

struct SolidColorOut {
  float4 colour [[color(0)]];
  float depth [[depth(any)]];
};

inline float gl_mod(float x, float y) {
  return x - y * floor(x / y);
}

inline float depth_of(float away, float z_win, float3 depth) {
  float d = depth.x > 0.0 ? log2(1.0 + max(away, 0.0)) * depth.x : z_win;
  float slope = depth.y != 0.0 ? depth.y * max(abs(dfdx(d)), abs(dfdy(d))) : 0.0;
  return clamp(d + slope + depth.z * 1.2e-7, 0.0, 1.0);
}

vertex SolidOut solid_vert(SolidIn in [[stage_in]], constant SolidUniforms& u [[buffer(1)]]) {
  SolidOut out;
  float4 clip = u.mvp * float4(in.p, 1.0);
  out.position = clip;
  out.facing = u.look0.xyz * in.n.x + u.look1.xyz * in.n.y + u.look2.xyz * in.n.z;
  out.world = in.p;
  out.away = clip.w;
  out.z_win = clip.z / clip.w;
  out.of = in.face;
  return out;
}

inline float4 shade_solid(SolidOut in, constant SolidUniforms& u) {
  float2 cap = u.cap_plain.xy;
  if (cap.x > 0.5) {
    float hatch = cap.y > 0.0 && gl_mod(in.position.x + in.position.y, cap.y) < max(cap.y * 0.2, 1.0) ? 0.62 : 1.0;
    return float4(u.tint.rgb * hatch, u.tint.a);
  }
  float3 n = normalize(in.facing);
  if (n.z < 0.0) n = -n;
  float light = 0.58 + 0.27 * max(dot(n, float3(0.0, 0.898, 0.44)), 0.0) + 0.12 * max(dot(n, float3(-0.6, 0.0, 0.8)), 0.0);
  return float4(u.tint.rgb * mix(light, 1.0, u.cap_plain.z), u.tint.a);
}

fragment SolidMRTOut solid_frag_mrt(SolidOut in [[stage_in]], constant SolidUniforms& u [[buffer(1)]]) {
  float d = depth_of(in.away, in.z_win, u.depth_only.xyz);
  float only = u.depth_only.w;
  if (only >= 0.0 && abs(in.of - only) > 0.5) discard_fragment();
  if (dot(in.world, u.cut0.xyz) + u.cut0.w > 0.0) discard_fragment();
  if (dot(in.world, u.cut1.xyz) + u.cut1.w > 0.0) discard_fragment();
  uint body_id = u.ids.x;
  uint fi = uint(max(in.of, 0.0) + 0.5);
  SolidMRTOut out;
  out.depth = d;
  out.body_face = body_id > 0u
    ? float4(float(body_id & 255u), float((body_id >> 8u) & 255u), float(fi & 255u), float((fi >> 8u) & 255u)) / 255.0
    : float4(0.0);
  out.colour = shade_solid(in, u);
  return out;
}

fragment SolidColorOut solid_frag_color(SolidOut in [[stage_in]], constant SolidUniforms& u [[buffer(1)]]) {
  float d = depth_of(in.away, in.z_win, u.depth_only.xyz);
  float only = u.depth_only.w;
  if (only >= 0.0 && abs(in.of - only) > 0.5) discard_fragment();
  if (dot(in.world, u.cut0.xyz) + u.cut0.w > 0.0) discard_fragment();
  if (dot(in.world, u.cut1.xyz) + u.cut1.w > 0.0) discard_fragment();
  SolidColorOut out;
  out.depth = d;
  out.colour = shade_solid(in, u);
  return out;
}

fragment void solid_frag_stencil(SolidOut in [[stage_in]], constant SolidUniforms& u [[buffer(1)]]) {
  if (dot(in.world, u.cut0.xyz) + u.cut0.w > 0.0) discard_fragment();
  if (dot(in.world, u.cut1.xyz) + u.cut1.w > 0.0) discard_fragment();
}

struct LinesIn {
  float3 a [[attribute(0)]];
  float3 b [[attribute(1)]];
  float2 corner [[attribute(2)]];
  float2 faces [[attribute(3)]];
  float2 arc [[attribute(4)]];
};

struct LinesUniforms {
  float4x4 mvp;
  float4 cut0;
  float4 cut1;
  float4 tint;
  float4 view_width; // xy = view, z = width
  float4 lift;       // xyz = lift
  float4 depth;      // xyz = depth
  float4 fade_at;    // xyz = fade_at, w = fade.x
  float4 dash_fade;  // xyz = dash, w = fade.y
  uint4 mode;        // x = owner, y = depth_mode
};

struct LinesOut {
  float4 position [[position]];
  float3 world;
  float away;
  float2 center_px [[center_no_perspective]];
  float arc_dist;
  uint2 ef [[flat]];
};

struct LinesFragOut {
  float4 colour [[color(0)]];
  float depth [[depth(any)]];
};

vertex LinesOut lines_vert(LinesIn in [[stage_in]], constant LinesUniforms& u [[buffer(1)]]) {
  LinesOut out;
  float4 ca = u.mvp * float4(in.a, 1.0);
  float4 cb = u.mvp * float4(in.b, 1.0);
  float eps = 1e-4;
  if (ca.w < eps && cb.w < eps) {
    out.position = float4(2.0, 2.0, 2.0, 1.0);
    out.world = in.a;
    out.away = 1.0;
    out.center_px = float2(-1.0);
    out.arc_dist = 0.0;
    out.ef = uint2(0u);
    return out;
  }
  float aa = in.arc.x, ab = in.arc.y;
  if (ca.w < eps) { float t = (cb.w - eps) / (cb.w - ca.w); ca = mix(cb, ca, t); aa = mix(ab, aa, t); }
  if (cb.w < eps) { float t = (ca.w - eps) / (ca.w - cb.w); cb = mix(ca, cb, t); ab = mix(aa, ab, t); }
  float2 view = u.view_width.xy;
  float width = u.view_width.z;
  float2 sa = (ca.xy / ca.w) * view * 0.5;
  float2 sb = (cb.xy / cb.w) * view * 0.5;
  float2 d = sb - sa;
  float l = length(d);
  d = l > 0.0 ? d / l : float2(1.0, 0.0);
  float2 across = float2(-d.y, d.x);
  float4 c = in.corner.x < 0.5 ? ca : cb;
  float2 ndc = c.xy / c.w;
  out.center_px = float2((ndc.x * 0.5 + 0.5) * view.x, (0.5 - ndc.y * 0.5) * view.y);
  c.xy += across * in.corner.y * width * 0.5 / (view * 0.5) * c.w;
  out.position = c;
  out.away = c.w;
  out.world = in.corner.x < 0.5 ? in.a : in.b;
  out.arc_dist = in.corner.x < 0.5 ? aa : ab;
  out.ef = uint2(uint(max(in.faces.x, 0.0) + 0.5), uint(max(in.faces.y, 0.0) + 0.5));
  return out;
}

inline bool has_owner_face(texture2d_ms<float> ids, int2 q, uint owner, uint2 ef, thread bool& occupied) {
  occupied = false;
  for (uint s = 0; s < 4; s++) {
    uint4 b4 = uint4(ids.read(uint2(q), s) * 255.0 + 0.5);
    uint bid = b4.r | (b4.g << 8u);
    uint fid = b4.b | (b4.a << 8u);
    if (bid != 0u) occupied = true;
    if (bid == owner && ((ef.x == 0u && ef.y == 0u) || fid == ef.x || fid == ef.y)) return true;
  }
  return false;
}

fragment LinesFragOut lines_frag(LinesOut in [[stage_in]],
                                 constant LinesUniforms& u [[buffer(1)]],
                                 texture2d_ms<float> ids [[texture(0)]]) {
  uint owner = u.mode.x;
  uint depth_mode = u.mode.y;
  float3 lift = u.lift.xyz;
  float bias = 0.0;
  if (depth_mode == 0u || owner == 0u) {
    bias = lift.x;
  } else {
    int2 sz = int2(int(ids.get_width()), int(ids.get_height()));
    int2 px = clamp(int2(in.position.xy), int2(0), sz - int2(1));
    int2 cx = clamp(int2(in.center_px), int2(0), sz - int2(1));
    bool occ_px = false, occ_cx = false;
    if (has_owner_face(ids, px, owner, in.ef, occ_px)) {
      bias = lift.z;
    } else if (depth_mode == 1u && !has_owner_face(ids, cx, owner, in.ef, occ_cx) && occ_cx) {
      discard_fragment();
    }
  }
  float d = lift.y > 0.5 ? depth_of(in.away * (1.0 - bias), in.position.z, u.depth.xyz) : clamp(in.position.z - bias, 0.0, 1.0);
  if (dot(in.world, u.cut0.xyz) + u.cut0.w > 0.0) discard_fragment();
  if (dot(in.world, u.cut1.xyz) + u.cut1.w > 0.0) discard_fragment();
  float3 dash = u.dash_fade.xyz;
  if (dash.x > 0.0 && gl_mod(in.arc_dist * dash.z, dash.x + dash.y) > dash.x) discard_fragment();
  float4 colour = u.tint;
  float fade_y = u.dash_fade.w;
  if (fade_y > 0.0) colour.a *= 1.0 - smoothstep(u.fade_at.w, fade_y, distance(in.world, u.fade_at.xyz));
  LinesFragOut out;
  out.colour = colour;
  out.depth = d;
  return out;
}
"""

const PIPELINES = Dict{Id,Pipelines}()
const PIPELINES_LOCK = ReentrantLock()

__init__() = (empty!(PIPELINES); nothing)

vertex_desc(attrs, stride::Int) = begin
  vd = msg(cls("MTLVertexDescriptor"), "vertexDescriptor")
  as = msg(vd, "attributes")
  for (i, (fmt, off)) in enumerate(attrs)
    a = at(as, i - 1)
    send(a, "setFormat:", fmt)
    send(a, "setOffset:", UInt(off))
    send(a, "setBufferIndex:", UInt(0))
  end
  l0 = at(msg(vd, "layouts"), 0)
  send(l0, "setStride:", UInt(stride))
  send(l0, "setStepFunction:", MTL_VERTEX_STEP_PER_VERTEX)
  send(l0, "setStepRate:", UInt(1))
  vd
end

configure_blend!(ca::Id) = begin
  send(ca, "setBlendingEnabled:", true)
  send(ca, "setSourceRGBBlendFactor:", MTL_BLEND_FACTOR_SRC_ALPHA)
  send(ca, "setDestinationRGBBlendFactor:", MTL_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA)
  send(ca, "setRgbBlendOperation:", MTL_BLEND_OP_ADD)
  send(ca, "setSourceAlphaBlendFactor:", MTL_BLEND_FACTOR_ONE)
  send(ca, "setDestinationAlphaBlendFactor:", MTL_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA)
  send(ca, "setAlphaBlendOperation:", MTL_BLEND_OP_ADD)
end

make_pipeline(device::Id, vfn::Id, ffn::Id, vd::Id;
              mrt::Bool=false, mask0=MTL_COLOR_WRITE_ALL, mask1=MTL_COLOR_WRITE_ALL,
              blend0::Bool=true, stencil::Bool=mrt) = begin
  desc = msg(cls("MTLRenderPipelineDescriptor"), "new")
  msg(desc, "setVertexFunction:", vfn)
  msg(desc, "setFragmentFunction:", ffn)
  msg(desc, "setVertexDescriptor:", vd)
  send(desc, "setRasterSampleCount:", UInt(4))
  cas = msg(desc, "colorAttachments")
  c0 = at(cas, 0)
  send(c0, "setPixelFormat:", MTL_PIXEL_FORMAT_RGBA8_UNORM)
  send(c0, "setWriteMask:", mask0)
  blend0 && configure_blend!(c0)
  if mrt
    c1 = at(cas, 1)
    send(c1, "setPixelFormat:", MTL_PIXEL_FORMAT_RGBA8_UNORM)
    send(c1, "setBlendingEnabled:", false)
    send(c1, "setWriteMask:", mask1)
  end
  send(desc, "setDepthAttachmentPixelFormat:", MTL_PIXEL_FORMAT_DEPTH32_STENCIL8)
  send(desc, "setStencilAttachmentPixelFormat:", stencil ? MTL_PIXEL_FORMAT_DEPTH32_STENCIL8 : MTL_PIXEL_FORMAT_INVALID)
  err = Ref{Id}(C_NULL)
  pso = ccall((:objc_msgSend, libobjc), Id, (Id, Id, Id, Ptr{Id}), device,
              sel("newRenderPipelineStateWithDescriptor:error:"), desc, err)
  msg(desc, "release")
  pso == C_NULL && error("Metal pipeline creation failed: $(said(err[]))")
  pso
end

make_depth_stencil(device::Id, cmp::UInt, write::Bool; stencil=nothing) = begin
  desc = msg(cls("MTLDepthStencilDescriptor"), "new")
  send(desc, "setDepthCompareFunction:", cmp)
  send(desc, "setDepthWriteEnabled:", write)
  if stencil !== nothing
    scmp, sfail, dfail, dpass, rmask, wmask = stencil
    sd = msg(cls("MTLStencilDescriptor"), "new")
    send(sd, "setStencilCompareFunction:", scmp)
    send(sd, "setStencilFailureOperation:", sfail)
    send(sd, "setDepthFailureOperation:", dfail)
    send(sd, "setDepthStencilPassOperation:", dpass)
    send_u32(sd, "setReadMask:", UInt32(rmask))
    send_u32(sd, "setWriteMask:", UInt32(wmask))
    msg(desc, "setFrontFaceStencil:", sd)
    msg(desc, "setBackFaceStencil:", sd)
    msg(sd, "release")
  end
  ds = msg(device, "newDepthStencilStateWithDescriptor:", desc)
  msg(desc, "release")
  ds == C_NULL && error("Metal depth-stencil state creation failed")
  ds
end

pipelines_for(device::Id) = lock(PIPELINES_LOCK) do
  p = get(PIPELINES, device, nothing)
  p === nothing || return p
  p = with_pool() do
    err = Ref{Id}(C_NULL)
    lib = ccall((:objc_msgSend, libobjc), Id, (Id, Id, Id, Id, Ptr{Id}), device,
                sel("newLibraryWithSource:options:error:"), nsstring(SHADERS), C_NULL, err)
    lib == C_NULL && error("Metal stage shader didn't compile: $(said(err[]))")
    fns = Id[]
    try
      fn(name) = begin
        f = msg(lib, "newFunctionWithName:", nsstring(name))
        f == C_NULL && error("Metal stage shader missing function $name")
        push!(fns, f)
        f
      end
      sv, sfm, sfc, sfs, lv, lf = fn("solid_vert"), fn("solid_frag_mrt"), fn("solid_frag_color"),
                                  fn("solid_frag_stencil"), fn("lines_vert"), fn("lines_frag")
      solid_vd = vertex_desc(((MTL_VERTEX_FORMAT_FLOAT3, 0), (MTL_VERTEX_FORMAT_FLOAT3, 12), (MTL_VERTEX_FORMAT_FLOAT, 24)), 28)
      lines_vd = vertex_desc(((MTL_VERTEX_FORMAT_FLOAT3, 0), (MTL_VERTEX_FORMAT_FLOAT3, 12),
                              (MTL_VERTEX_FORMAT_FLOAT2, 24), (MTL_VERTEX_FORMAT_FLOAT2, 32), (MTL_VERTEX_FORMAT_FLOAT2, 40)), 48)
      Pipelines(
        # Opaque solids and caps never need alpha blending; keeping blending off on MRT also avoids an
        # Apple Silicon TBDR bug where programmable blending + [[depth(any)]] + [[sample_perspective]]
        # allows depth-rejected fragments to overwrite color attachment 1 (msid).
        make_pipeline(device, sv, sfm, solid_vd; mrt=true, mask0=MTL_COLOR_WRITE_ALL, mask1=MTL_COLOR_WRITE_ALL, blend0=false),
        make_pipeline(device, sv, sfm, solid_vd; mrt=true, mask0=MTL_COLOR_WRITE_ALL, mask1=MTL_COLOR_WRITE_NONE),
        make_pipeline(device, sv, sfs, solid_vd; mrt=true, mask0=MTL_COLOR_WRITE_NONE, mask1=MTL_COLOR_WRITE_NONE, blend0=false),
        make_pipeline(device, sv, sfc, solid_vd; mrt=false, stencil=false),
        make_pipeline(device, lv, lf, lines_vd; mrt=false, stencil=false),
        make_depth_stencil(device, MTL_COMPARE_LESS_EQUAL, true),
        make_depth_stencil(device, MTL_COMPARE_LESS_EQUAL, false),
        make_depth_stencil(device, MTL_COMPARE_GREATER, false),
        make_depth_stencil(device, MTL_COMPARE_ALWAYS, false),
        make_depth_stencil(device, MTL_COMPARE_ALWAYS, false;
                           stencil=(MTL_COMPARE_ALWAYS, MTL_STENCIL_KEEP, MTL_STENCIL_KEEP, MTL_STENCIL_INVERT, 0xff, 0xff)),
        make_depth_stencil(device, MTL_COMPARE_LESS_EQUAL, true;
                           stencil=(MTL_COMPARE_EQUAL, MTL_STENCIL_KEEP, MTL_STENCIL_ZERO, MTL_STENCIL_ZERO, 0x01, 0xff)),
      )
    finally
      for f in fns
        msg(f, "release")
      end
      msg(lib, "release")
    end
  end
  PIPELINES[device] = p
  p
end

"""
A Metal place to draw designs, or nothing when macOS has no Metal device.

`share` is accepted and ignored for drop-in compatibility with `cad/gl.jl`'s
`Stage(share)`: `cad/metal.jl`'s `card()` always shares MiniFB's `MTLDevice`
and `MTLCommandQueue`.
"""
Stage(share=C_NULL) = begin
  Sys.isapple() || return nothing
  gpu = try card() catch; return nothing end
  pipes = try
    pipelines_for(gpu.device)
  catch
    with_pool() do
      close!(gpu)
    end
    rethrow()
  end
  unified = get_value(Bool, gpu.device, "hasUnifiedMemory")
  s = Stage(gpu, pipes, unified, 0, 0, C_NULL, C_NULL, C_NULL, C_NULL,
            Vector{Float32}(undef, 42), Dict{Any,Kept}(), 0, UInt8[], Threads.Atomic{Bool}(false))
  finalizer(retire!, s)
end

"Release `s`'s Metal textures, buffers, and device/queue references. Safe in a finalizer."
retire!(s::Stage) = begin
  Threads.atomic_cas!(s.retired, false, true) && return nothing
  gpu = s.gpu
  s.gpu = Card(C_NULL, C_NULL)
  s.wide = s.high = 0
  with_pool() do
    s.colour = release!(s.colour)
    s.mscolour = release!(s.mscolour)
    s.msdepth = release!(s.msdepth)
    s.msid = release!(s.msid)
    for k in values(s.kept)
      k.buffer = release!(k.buffer)
    end
    empty!(s.kept)
    empty!(s.pixels)
    gpu.device == C_NULL || close!(gpu)
  end
  nothing
end

"Let go of `s`'s Metal textures, buffers, and device/queue references now."
drop!(s::Stage) = retire!(s)

texture_2d(device::Id, fmt::UInt, w::Int, h::Int;
           samples::Int=1, storage::UInt=MTL_STORAGE_MODE_PRIVATE, usage::UInt=MTL_TEXTURE_USAGE_RENDER_TARGET) = begin
  desc = msg(cls("MTLTextureDescriptor"), "new")
  send(desc, "setTextureType:", samples > 1 ? MTL_TEXTURE_TYPE_2D_MS : MTL_TEXTURE_TYPE_2D)
  send(desc, "setPixelFormat:", fmt)
  send(desc, "setWidth:", UInt(w))
  send(desc, "setHeight:", UInt(h))
  send(desc, "setSampleCount:", UInt(samples))
  send(desc, "setStorageMode:", storage)
  send(desc, "setUsage:", usage)
  tex = msg(device, "newTextureWithDescriptor:", desc)
  msg(desc, "release")
  tex == C_NULL && error("Metal couldn't allocate a $(w)x$(h) texture")
  tex
end

"Give the stage a picture of `w` by `h` pixels"
size!(s::Stage, w::Int, h::Int) = begin
  (s.wide, s.high) == (w, h) && return
  s.wide = s.high = 0
  dev = s.gpu.device
  s.colour = release!(s.colour)
  s.mscolour = release!(s.mscolour)
  s.msdepth = release!(s.msdepth)
  s.msid = release!(s.msid)
  colour_storage = s.unified ? MTL_STORAGE_MODE_SHARED : MTL_STORAGE_MODE_MANAGED
  s.colour = texture_2d(dev, MTL_PIXEL_FORMAT_RGBA8_UNORM, w, h;
                        samples=1, storage=colour_storage,
                        usage=MTL_TEXTURE_USAGE_RENDER_TARGET | MTL_TEXTURE_USAGE_SHADER_READ)
  s.mscolour = texture_2d(dev, MTL_PIXEL_FORMAT_RGBA8_UNORM, w, h; samples=4)
  s.msdepth = texture_2d(dev, MTL_PIXEL_FORMAT_DEPTH32_STENCIL8, w, h; samples=4)
  s.msid = texture_2d(dev, MTL_PIXEL_FORMAT_RGBA8_UNORM, w, h;
                      samples=4, usage=MTL_TEXTURE_USAGE_RENDER_TARGET | MTL_TEXTURE_USAGE_SHADER_READ)
  s.wide, s.high = w, h
  nothing
end

const LIFT = 4f-4       # how much nearer than it is a non-body line (sketch, grid) is drawn
const LIFT_OWN = 1.5f-3 # lift for a body's own edge on a pixel where its own face is frontmost

"""
The 16 numbers that take a point of the design to its place in a picture of
`w` by `h` pixels in Metal clip space (`z ∈ [0, 1]`, top-left texture origin),
the 9 that turn a way of facing to the eye's own axes, and what the lines'
shader needs to draw a line a little nearer. `reach` is how far from the eye's
target things can be and still show. The picture's rows come out from the top.
"""
matrices(e::Eye, w, h, reach) = begin
  right, up, back = axes(e)
  eye = place(e)
  view = [right[1] right[2] right[3] -dot(right, eye);
          up[1] up[2] up[3] -dot(up, eye);
          back[1] back[2] back[3] -dot(back, eye);
          0 0 0 1.0]
  aspect = w / h
  far = e.distance + reach
  if e.wide > 0
    near = max(e.distance - reach, e.distance * 0.02, far * 1e-7)
    f = 1 / tand(e.wide / 2)
    proj = [f/aspect 0 0 0; 0 f 0 0; 0 0 far/(near-far) far*near/(near-far); 0 0 -1 0]
  else
    near = e.distance - reach
    proj = [2/(e.distance*aspect) 0 0 0; 0 2/e.distance 0 0; 0 0 -1/(far-near) -near/(far-near); 0 0 0 1.0]
  end
  both = [sum(proj[i, k] * view[k, j] for k in 1:4) for i in 1:4, j in 1:4]
  (Float32.(vec(both)), Float32[right[1], up[1], back[1], right[2], up[2], back[2], right[3], up[3], back[3]],
   (LIFT, e.wide > 0 ? 1f0 : 0f0, LIFT_OWN, e.wide > 0 ? Float32(1 / log2(1 + far)) : 0f0))
end

const CORNERS = Float32[0 -1; 1 -1; 1 1; 0 -1; 1 1; 0 1]

upload(device::Id, data::Vector{Float32}) = begin
  isempty(data) && return C_NULL
  buf = GC.@preserve data ccall((:objc_msgSend, libobjc), Id, (Id, Id, Ptr{Cvoid}, UInt, UInt),
                                device, sel("newBufferWithBytes:length:options:"),
                                pointer(data), UInt(sizeof(data)), MTL_RESOURCE_STORAGE_MODE_SHARED)
  buf == C_NULL && error("Metal couldn't allocate a $(sizeof(data))-byte vertex buffer")
  buf
end

"The corners of `t` on the graphics card, made when its key is first seen"
kept!(s::Stage, t) = begin
  k = get(s.kept, t.key, nothing)
  if k === nothing
    dev = s.gpu.device
    if t isa Solid
      nverts = length(t.data) ÷ 7
      buf = nverts == 0 ? C_NULL : upload(dev, t.data)
      faces = Dict{Int,NTuple{2,Int32}}()
      for v in 0:3:nverts-3
        f = round(Int, t.data[7v + 7])
        prev = get(faces, f, nothing)
        faces[f] = prev === nothing ? (Int32(v), Int32(3)) : (prev[1], Int32(v + 3) - prev[1])
      end
      k = Kept(buf, Int32(nverts), s.frame, faces)
    elseif t isa Sheet
      n = length(t.data) ÷ 3
      data = zeros(Float32, 7n)
      for i in 0:n-1
        copyto!(data, 7i + 1, t.data, 3i + 1, 3)
        data[7i+6] = 1f0
      end
      k = Kept(upload(dev, data), Int32(n), s.frame, Dict{Int,NTuple{2,Int32}}())
    else
      n = length(t.data) ÷ 6
      has_faces = length(t.faces) == 2n
      data = Vector{Float32}(undef, 72n)
      run = 0f0
      px, py, pz = NaN32, NaN32, NaN32
      for i in 0:n-1
        ax, ay, az = t.data[6i+1], t.data[6i+2], t.data[6i+3]
        bx, by, bz = t.data[6i+4], t.data[6i+5], t.data[6i+6]
        if i == 0 || ax != px || ay != py || az != pz
          run = 0f0
        end
        seg = sqrt((bx - ax)^2 + (by - ay)^2 + (bz - az)^2)
        a0, a1 = run, run + seg
        run = a1
        px, py, pz = bx, by, bz
        f1, f2 = has_faces ? (t.faces[2i+1], t.faces[2i+2]) : (0f0, 0f0)
        for c in 1:6
          at_i = 72i + 12(c - 1)
          copyto!(data, at_i + 1, t.data, 6i + 1, 6)
          data[at_i+7], data[at_i+8] = CORNERS[c, 1], CORNERS[c, 2]
          data[at_i+9], data[at_i+10] = f1, f2
          data[at_i+11], data[at_i+12] = a0, a1
        end
      end
      k = Kept(upload(dev, data), Int32(6n), s.frame, Dict{Int,NTuple{2,Int32}}())
    end
    s.kept[t.key] = k
  end
  k.used = s.frame
  k
end

const NO_CUT = (0f0, 0f0, 0f0, -1f0)

"""
How the picture is cut: the planes that cut it, two at most (the plane of a
sketch's Slice, and a Section's), and the one whose cut shows a face where it
opens a body. A plane is `(a, b, c, d)`, and what has `a x + b y + c z + d > 0`
doesn't show.
"""
struct Cutting
  planes::Vector{Float32}
  list::Vector{Any}
  capped::Any
  hatch::Float32
end
const UNCUT = Cutting(Float32[NO_CUT..., NO_CUT...], Any[], nothing, 0f0)

"The planes of `planes`, four numbers each, as the shaders take two of them"
plane_numbers(planes) = begin
  out = Float32[]
  for c in planes
    length(out) < 8 && append!(out, (Float32.(c[2])..., Float32(-dot(c[1], c[2]))))
  end
  while length(out) < 8
    append!(out, NO_CUT)
  end
  out
end

cut_pair(planes::Vector{Float32}) =
  ((planes[1], planes[2], planes[3], planes[4]), (planes[5], planes[6], planes[7], planes[8]))

bind_solid_uniforms!(enc::Id, u::SolidUniforms) = begin
  r = Ref(u)
  set_vertex_bytes(enc, r, 1)
  set_fragment_bytes(enc, r, 1)
end

bind_lines_uniforms!(enc::Id, u::LinesUniforms) = begin
  r = Ref(u)
  set_vertex_bytes(enc, r, 1)
  set_fragment_bytes(enc, r, 1)
end

draw!(enc::Id, s::Stage, t::Solid, mvp::NTuple{16,Float32}, looks, lift, cut::Cutting, body_id::UInt32=UInt32(0)) = begin
  k = kept!(s, t)
  k.count == 0 && return
  p = s.pipelines
  cut0, cut1 = cut_pair(cut.planes)
  set_vertex_buffer(enc, k.buffer, 0)
  if !t.bare
    msg(enc, "setRenderPipelineState:", t.through ? p.solid_through : p.solid_mrt)
    msg(enc, "setDepthStencilState:", t.through ? p.ds_solid_nowrite : p.ds_solid_write)
    slope, steps = t.through ? (3f0, 4f0) : (0f0, 0f0)
    bind_solid_uniforms!(enc, SolidUniforms(mvp, looks[1], looks[2], looks[3], cut0, cut1, t.colour,
                                            (lift[4], slope, steps, -1f0), (0f0, 0f0, 0f0, 0f0), (body_id, 0, 0, 0)))
    draw_tris(enc, 0, k.count)
    for (face, colour) in t.painted
      span = get(k.faces, face, nothing)
      span === nothing && continue
      bind_solid_uniforms!(enc, SolidUniforms(mvp, looks[1], looks[2], looks[3], cut0, cut1, colour,
                                              (lift[4], slope, steps, Float32(face)), (0f0, 0f0, 0f0, 0f0), (body_id, 0, 0, 0)))
      draw_tris(enc, span[1], span[2])
    end
  end
  if !isempty(t.lit)
    msg(enc, "setRenderPipelineState:", t.through ? p.solid_through : p.solid_lit_mrt)
    msg(enc, "setDepthStencilState:", p.ds_solid_nowrite)
    for (face, colour) in t.lit
      span = get(k.faces, face, nothing)
      span === nothing && continue
      bind_solid_uniforms!(enc, SolidUniforms(mvp, looks[1], looks[2], looks[3], cut0, cut1, colour,
                                              (lift[4], 0f0, 0f0, Float32(face)), (0f0, 0f0, 0.55f0, 0f0), (UInt32(0), 0, 0, 0)))
      draw_tris(enc, span[1], span[2])
    end
  end
end

draw!(enc::Id, s::Stage, t::Sheet, mvp::NTuple{16,Float32}, looks, lift) = begin
  k = kept!(s, t)
  k.count == 0 && return
  p = s.pipelines
  cut0, cut1 = NO_CUT, NO_CUT
  msg(enc, "setRenderPipelineState:", p.solid_through)
  msg(enc, "setDepthStencilState:", p.ds_solid_nowrite)
  set_vertex_buffer(enc, k.buffer, 0)
  bind_solid_uniforms!(enc, SolidUniforms(mvp, looks[1], looks[2], looks[3], cut0, cut1, t.colour,
                                          (lift[4], 0f0, 0f0, -1f0), (0f0, 0f0, 1f0, 0f0), (UInt32(0), 0, 0, 0)))
  draw_tris(enc, 0, k.count)
end

draw!(enc::Id, s::Stage, t::Lines, mvp::NTuple{16,Float32}, lift, cut::Cutting, owner_id::UInt32, px_per_mm::Float32) = begin
  k = kept!(s, t)
  k.count == 0 && return
  p = s.pipelines
  cut0, cut1 = cut_pair((t.cut ? cut : UNCUT).planes)
  mode = UInt32(t.depth == :none ? 0 : t.depth == :greater ? 2 : 1)
  ds = t.depth == :none ? p.ds_line_none : t.depth == :greater ? p.ds_line_greater : p.ds_solid_nowrite
  msg(enc, "setRenderPipelineState:", p.lines)
  msg(enc, "setDepthStencilState:", ds)
  set_vertex_buffer(enc, k.buffer, 0)
  bind_lines_uniforms!(enc, LinesUniforms(
    mvp, cut0, cut1, t.colour,
    (Float32(s.wide), Float32(s.high), t.width, 0f0),
    (lift[1], lift[2], lift[3], 0f0),
    (lift[4], 0f0, 0f0, 0f0),
    (t.fade[1], t.fade[2], t.fade[3], t.fade[4]),
    (t.dash[1], t.dash[2], px_per_mm, t.fade[5]),
    (owner_id, mode, 0, 0),
  ))
  draw_tris(enc, 0, k.count)
end

"""
Draw the face of the cut that the plane `cut.capped` makes in the body `t`,
using the stencil buffer to mark pixels with an odd number of faces in front
of them, then filling and zeroing those pixels with a hatched square on the
cut plane.
"""
cap!(enc::Id, s::Stage, t::Solid, mvp::NTuple{16,Float32}, looks, lift, cut::Cutting, target, reach) = begin
  k = kept!(s, t)
  k.count == 0 && return
  origin, n = cut.capped
  p = s.pipelines
  # Pass A: count faces of the body in front of each pixel by inverting stencil bits
  cut0, cut1 = cut_pair(cut.planes)
  msg(enc, "setRenderPipelineState:", p.solid_stencil)
  msg(enc, "setDepthStencilState:", p.ds_cap_count)
  set_vertex_buffer(enc, k.buffer, 0)
  bind_solid_uniforms!(enc, SolidUniforms(mvp, looks[1], looks[2], looks[3], cut0, cut1, (0f0, 0f0, 0f0, 1f0),
                                          (lift[4], 0f0, 0f0, -1f0), (0f0, 0f0, 0f0, 0f0), (UInt32(0), 0, 0, 0)))
  draw_tris(enc, 0, k.count)
  # Pass B: draw the hatched square where stencil is odd, clearing stencil back to 0 and zeroing msid
  other0, other1 = cut_pair(plane_numbers([c for c in cut.list if c !== cut.capped]))
  msg(enc, "setRenderPipelineState:", p.solid_mrt)
  msg(enc, "setDepthStencilState:", p.ds_cap_draw)
  send_u32(enc, "setStencilReferenceValue:", UInt32(1))
  square_on!(s.cap_buf, origin, n, target, reach)
  set_vertex_bytes(enc, s.cap_buf, 0)
  tint = (t.colour[1] * 0.8f0, t.colour[2] * 0.8f0, t.colour[3] * 0.8f0, 1f0)
  bind_solid_uniforms!(enc, SolidUniforms(mvp, looks[1], looks[2], looks[3], other0, other1, tint,
                                          (lift[4], 0f0, 0f0, -1f0), (1f0, cut.hatch, 0f0, 0f0), (UInt32(0), 0, 0, 0)))
  draw_tris(enc, 0, 6)
end

"""
Fill `data` (42 Float32s) with two triangles that make a square on the plane
through `origin` that faces `n`, `reach` from its middle to each side, round
the point of the plane nearest `target`: corners as a `Solid` has them.
"""
square_on!(data::Vector{Float32}, origin, n, target, reach) = begin
  middle = target .- n .* dot(target .- origin, n)
  other = abs(n[1]) < 0.9 ? (1.0, 0.0, 0.0) : (0.0, 1.0, 0.0)
  u = (n[2] * other[3] - n[3] * other[2], n[3] * other[1] - n[1] * other[3], n[1] * other[2] - n[2] * other[1])
  u = u ./ sqrt(dot(u, u))
  w = (n[2] * u[3] - n[3] * u[2], n[3] * u[1] - n[1] * u[3], n[1] * u[2] - n[2] * u[1])
  r = 1.05 * reach
  corner(a, b) = middle .+ u .* (a * r) .+ w .* (b * r)
  nf = Float32.(n)
  at_i = 0
  for c in (corner(-1, -1), corner(1, -1), corner(1, 1), corner(-1, -1), corner(1, 1), corner(-1, 1))
    data[at_i+1], data[at_i+2], data[at_i+3] = Float32(c[1]), Float32(c[2]), Float32(c[3])
    data[at_i+4], data[at_i+5], data[at_i+6] = nf[1], nf[2], nf[3]
    data[at_i+7] = 0f0
    at_i += 7
  end
  data
end

square_on(origin, n, target, reach) = square_on!(Vector{Float32}(undef, 42), origin, n, target, reach)

"""
Draw `things` as the eye `e` sees them, in a picture of `w` by `h` pixels on
the colour `background`, and give its pixels: red, green, blue and alpha bytes,
a row at a time from the top.

With `read=false` the resolved 1x RGBA8 pixels stay on the graphics card in
`s.colour` without waiting on the GPU, and this returns `nothing`.
"""
picture!(s::Stage, w::Int, h::Int, e::Eye, things, background;
         reach=1000.0, cut=nothing, capped=nothing, hatch=0.0, read=true) = with_pool() do
  size!(s, w, h)
  s.frame += 1
  mvp_vec, look_vec, lift = matrices(e, w, h, reach)
  mvp = NTuple{16,Float32}(mvp_vec)
  looks = ((look_vec[1], look_vec[2], look_vec[3], 0f0),
           (look_vec[4], look_vec[5], look_vec[6], 0f0),
           (look_vec[7], look_vec[8], look_vec[9], 0f0))
  planes = cut === nothing ? () : cut isa Tuple ? (cut,) : cut
  plane = Cutting(plane_numbers(planes), collect(Any, planes), capped, Float32(hatch))

  cb = msg(s.gpu.queue, "commandBuffer")

  # Pass 1: Opaque solids + bare solids (+ single-plane section caps) into 4x MSAA colour, ID, and depth/stencil
  rpd1 = msg(cls("MTLRenderPassDescriptor"), "renderPassDescriptor")
  cas1 = msg(rpd1, "colorAttachments")
  c0 = at(cas1, 0)
  msg(c0, "setTexture:", s.mscolour)
  send(c0, "setLoadAction:", MTL_LOAD_ACTION_CLEAR)
  send(c0, "setStoreAction:", MTL_STORE_ACTION_STORE)
  set_clear_color(c0, background[1], background[2], background[3], 1.0)
  c1 = at(cas1, 1)
  msg(c1, "setTexture:", s.msid)
  send(c1, "setLoadAction:", MTL_LOAD_ACTION_CLEAR)
  send(c1, "setStoreAction:", MTL_STORE_ACTION_STORE)
  set_clear_color(c1, 0.0, 0.0, 0.0, 0.0)
  da1 = msg(rpd1, "depthAttachment")
  msg(da1, "setTexture:", s.msdepth)
  send(da1, "setLoadAction:", MTL_LOAD_ACTION_CLEAR)
  send(da1, "setStoreAction:", MTL_STORE_ACTION_STORE)
  send(da1, "setClearDepth:", 1.0)
  sa1 = msg(rpd1, "stencilAttachment")
  msg(sa1, "setTexture:", s.msdepth)
  send(sa1, "setLoadAction:", MTL_LOAD_ACTION_CLEAR)
  send(sa1, "setStoreAction:", MTL_STORE_ACTION_DONT_CARE)
  send_u32(sa1, "setClearStencil:", UInt32(0))

  enc1 = msg(cb, "renderCommandEncoderWithDescriptor:", rpd1)
  set_viewport(enc1, w, h)
  send(enc1, "setCullMode:", MTL_CULL_NONE)
  owners = Dict{Any,UInt32}()
  next_id = UInt32(0)
  for t in things
    if t isa Solid && !t.through && !t.bare
      next_id = next_id < UInt32(0xfffe) ? next_id + UInt32(1) : UInt32(1)
      owners[t.key] = next_id
      draw!(enc1, s, t, mvp, looks, lift, plane, next_id)
    end
  end
  for t in things
    t isa Solid && !t.through && t.bare && draw!(enc1, s, t, mvp, looks, lift, plane)
  end
  if capped !== nothing && length(plane.list) <= 1
    for t in things
      t isa Solid && !t.through && !t.bare && cap!(enc1, s, t, mvp, looks, lift, plane, e.target, reach)
    end
  end
  msg(enc1, "endEncoding")

  # When two cut planes are active, the second plane can discard part of the cap square leaving
  # non-zero stencil bits behind; give each solid its own stencil-clear sub-pass.
  if capped !== nothing && length(plane.list) > 1
    for t in things
      (t isa Solid && !t.through && !t.bare) || continue
      rpdc = msg(cls("MTLRenderPassDescriptor"), "renderPassDescriptor")
      casc = msg(rpdc, "colorAttachments")
      cc0 = at(casc, 0)
      msg(cc0, "setTexture:", s.mscolour)
      send(cc0, "setLoadAction:", MTL_LOAD_ACTION_LOAD)
      send(cc0, "setStoreAction:", MTL_STORE_ACTION_STORE)
      cc1 = at(casc, 1)
      msg(cc1, "setTexture:", s.msid)
      send(cc1, "setLoadAction:", MTL_LOAD_ACTION_LOAD)
      send(cc1, "setStoreAction:", MTL_STORE_ACTION_STORE)
      dac = msg(rpdc, "depthAttachment")
      msg(dac, "setTexture:", s.msdepth)
      send(dac, "setLoadAction:", MTL_LOAD_ACTION_LOAD)
      send(dac, "setStoreAction:", MTL_STORE_ACTION_STORE)
      sac = msg(rpdc, "stencilAttachment")
      msg(sac, "setTexture:", s.msdepth)
      send(sac, "setLoadAction:", MTL_LOAD_ACTION_CLEAR)
      send(sac, "setStoreAction:", MTL_STORE_ACTION_DONT_CARE)
      send_u32(sac, "setClearStencil:", UInt32(0))
      encc = msg(cb, "renderCommandEncoderWithDescriptor:", rpdc)
      set_viewport(encc, w, h)
      send(encc, "setCullMode:", MTL_CULL_NONE)
      cap!(encc, s, t, mvp, looks, lift, plane, e.target, reach)
      msg(encc, "endEncoding")
    end
  end

  # Pass 2: Lines (reading s.msid), Sheets, and Translucent Solids, resolving 4x MSAA colour into s.colour
  rpd2 = msg(cls("MTLRenderPassDescriptor"), "renderPassDescriptor")
  c20 = at(msg(rpd2, "colorAttachments"), 0)
  msg(c20, "setTexture:", s.mscolour)
  send(c20, "setLoadAction:", MTL_LOAD_ACTION_LOAD)
  msg(c20, "setResolveTexture:", s.colour)
  send(c20, "setStoreAction:", MTL_STORE_ACTION_MS_RESOLVE)
  da2 = msg(rpd2, "depthAttachment")
  msg(da2, "setTexture:", s.msdepth)
  send(da2, "setLoadAction:", MTL_LOAD_ACTION_LOAD)
  send(da2, "setStoreAction:", MTL_STORE_ACTION_DONT_CARE)

  enc2 = msg(cb, "renderCommandEncoderWithDescriptor:", rpd2)
  set_viewport(enc2, w, h)
  send(enc2, "setCullMode:", MTL_CULL_NONE)
  set_fragment_texture(enc2, s.msid, 0)
  px_per_mm = Float32(scale(e, (w, h)))
  for t in things
    if t isa Lines
      oid = t.owner === nothing ? UInt32(0) : get(owners, t.owner, UInt32(0))
      draw!(enc2, s, t, mvp, lift, plane, oid, px_per_mm)
    end
  end
  for t in things
    t isa Sheet && draw!(enc2, s, t, mvp, looks, lift)
  end
  for t in things
    t isa Solid && t.through && draw!(enc2, s, t, mvp, looks, lift, plane)
  end
  msg(enc2, "endEncoding")

  if read && !s.unified
    blit = msg(cb, "blitCommandEncoder")
    msg(blit, "synchronizeResource:", s.colour)
    msg(blit, "endEncoding")
  end

  msg(cb, "commit")

  # What wasn't drawn in this picture leaves the graphics card right away
  for (key, k) in collect(s.kept)
    k.used == s.frame && continue
    k.buffer = release!(k.buffer)
    delete!(s.kept, key)
  end

  if read
    msg(cb, "waitUntilCompleted")
    err = msg(cb, "error")
    err == C_NULL || error("Metal render failed: $(said(err))")
    length(s.pixels) == 4w * h || resize!(s.pixels, 4w * h)
    pixels = s.pixels
    region = MTLRegion(MTLOrigin(UInt(0), UInt(0), UInt(0)), MTLSize(UInt(w), UInt(h), UInt(1)))
    GC.@preserve s pixels ccall((:objc_msgSend, libobjc), Cvoid, (Id, Id, Ptr{Cvoid}, UInt, MTLRegion, UInt),
                                s.colour, sel("getBytes:bytesPerRow:fromRegion:mipmapLevel:"),
                                pointer(pixels), UInt(4w), region, UInt(0))
    return pixels
  else
    isempty(s.pixels) || (empty!(s.pixels); sizehint!(s.pixels, 0))
    return nothing
  end
end

"Immediately release GPU buffers in `s.kept` whose key satisfies `pred(key)`."
drop_keys!(s::Stage, pred) = begin
  (s.retired[] || s.gpu.device == C_NULL || isempty(s.kept)) && return nothing
  with_pool() do
    for (key, k) in collect(s.kept)
      pred(key) || continue
      k.buffer = release!(k.buffer)
      delete!(s.kept, key)
    end
  end
  nothing
end

export Colour, Solid, Sheet, Lines, Stage, picture!, drop!, drop_keys!, matrices, square_on!, square_on, plane_numbers, Cutting, UNCUT
