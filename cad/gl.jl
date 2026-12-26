# The picture of a design, drawn by the graphics card.
#
# A `Stage` is an OpenGL context of macOS that draws off the screen, as
# UI.jl/Interface/Web/gl.jl has one for each WebGL canvas. The editor gives it the eye and a
# list of things to draw, and gets back the pixels:
#
#     stage = Stage()
#     pixels = picture!(stage, 1600, 1000, eye, [Solid(...), Lines(...), Sheet(...)], background)
#
# A `Solid` is a body's triangles with light on them. `Lines` are the edges of
# bodies, the grid and the axes: each line is drawn as a thin rectangle that
# faces the eye, because OpenGL on a Mac draws no line wider than a pixel. A
# `Sheet` is flat triangles of one colour that show what's behind them: a
# plane, or a closed region of a sketch. A body in front hides it.
#
# The pixels come as red, green, blue and alpha bytes, a row at a time from the
# top. A stage that shares the context of the window it's shown in, as
# `Stage(share)` does, can leave them on the graphics card instead
# (`picture!(...; read=false)`), and the window's context shows them from
# there: see `over!`. Each thing keeps its corners on the graphics card under its `key`, so a
# body that didn't change costs nothing to draw again. Give a thing a new key
# when its corners change.
#
# The context that was current, like the window's, is current again when
# `picture!` returns, because the editor calls it in the middle of drawing
# the window.

@use ModernGL...
@use "./scene" Eye axes place Vec3 dot scale

const GL = "/System/Library/Frameworks/OpenGL.framework/OpenGL"

current() = Sys.isapple() ? ccall((:CGLGetCurrentContext, GL), Ptr{Cvoid}, ()) : C_NULL
setcurrent(c) = Sys.isapple() ? ccall((:CGLSetCurrentContext, GL), Int32, (Ptr{Cvoid},), c) : Int32(-1)

# The OpenGL contexts of stages that Julia has freed, and the framebuffers of
# `over!` that are no longer needed, each with the context it was made in.
# Julia can run a finalizer in the middle of drawing the window, or on another
# thread, so the finalizer only lists what's gone. `destroy_gone!` frees it
# later, as UI.jl/Interface/Web/gl.jl does.
const GONE = Ptr{Cvoid}[]
const GONE_STAGES = Tuple{Ptr{Cvoid},UInt32,UInt32,UInt32,UInt32,UInt32,UInt32,UInt32,UInt32,Vector{UInt32},Vector{UInt32}}[]
const GONE_FBOS = Tuple{Ptr{Cvoid},UInt32}[]
const GOING = Threads.SpinLock()

"Destroy the framebuffers, stage GL objects, and contexts that Julia has freed, each in its own context and never a context that's current"
destroy_gone!() = begin
  Sys.isapple() || return
  isempty(GONE_FBOS) && isempty(GONE_STAGES) && isempty(GONE) && return
  lock(GOING)
  fbos = copy(GONE_FBOS)
  empty!(GONE_FBOS)
  stages = copy(GONE_STAGES)
  empty!(GONE_STAGES)
  gone = copy(GONE)
  empty!(GONE)
  unlock(GOING)
  now = current()
  for (c, fbo) in fbos
    if c == now
      glDeleteFramebuffers(1, Ref(fbo))
      if ccall((:CGLGetContextRetainCount, GL), UInt32, (Ptr{Cvoid},), c) > 1
        ccall((:CGLReleaseContext, GL), Cvoid, (Ptr{Cvoid},), c)
      else
        push!(gone, c)
      end
    else
      if setcurrent(c) == 0
        try
          glDeleteFramebuffers(1, Ref(fbo))
        finally
          setcurrent(now)
        end
      end
      ccall((:CGLReleaseContext, GL), Cvoid, (Ptr{Cvoid},), c)
    end
  end
  for st in stages
    c, fbo, colour, msfbo, mscolour, msdepth, msid, solid, lines, vaos, vbos = st
    if c == now
      lock(GOING)
      push!(GONE_STAGES, st)
      unlock(GOING)
      continue
    end
    if setcurrent(c) == 0
      try
        fbo == 0 || glDeleteFramebuffers(1, Ref(fbo))
        msfbo == 0 || glDeleteFramebuffers(1, Ref(msfbo))
        colour == 0 || glDeleteRenderbuffers(1, Ref(colour))
        mscolour == 0 || glDeleteRenderbuffers(1, Ref(mscolour))
        msdepth == 0 || glDeleteRenderbuffers(1, Ref(msdepth))
        msid == 0 || glDeleteTextures(1, Ref(msid))
        solid == 0 || glDeleteProgram(solid)
        lines == 0 || glDeleteProgram(lines)
        isempty(vaos) || glDeleteVertexArrays(length(vaos), vaos)
        isempty(vbos) || glDeleteBuffers(length(vbos), vbos)
      finally
        setcurrent(now)
      end
    end
    push!(gone, c)
  end
  for c in gone
    if c == now
      lock(GOING)
      push!(GONE, c)
      unlock(GOING)
    else
      filter!(kv -> kv.first[1] != c, PLACES)
      ccall((:CGLDestroyContext, GL), Int32, (Ptr{Cvoid},), c)
    end
  end
  nothing
end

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
Solid(key, data, colour; painted=Pair{Int,Colour}[], lit=Pair{Int,Colour}[], through=colour[4] < 1, bare=false) = Solid(key, data, colour, painted, lit, through, bare)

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
  width::Float32                  # in pixels of the picture
  hidden::Bool                    # false: it shows through the bodies in front of it
  depth::Symbol                   # :less (visible), :greater (occluded/hidden), or :none (unoccluded)
  dash::NTuple{2,Float32}         # (on_px, off_px) screen-space dash pattern, or (0, 0) for solid
  fade::NTuple{5,Float32}         # it fades out between two distances from a point: the point, then the distances. (0, 0, 0, 0, 0) for none.
  cut::Bool                       # the picture's cut takes away the part of it that's on the eye's side, as it does of every solid
  owner::Any                      # the Solid.key whose edges these are, or nothing for grid/sketches/axes
  faces::Vector{Float32}          # two face ids per segment (2 floats per 6 floats of data), or empty
end
Lines(key, data, colour, width; hidden=true, depth=hidden ? :less : :none, dash=(0f0, 0f0),
      fade=(0f0, 0f0, 0f0, 0f0, 0f0), cut=false, owner=nothing, faces=Float32[]) =
  Lines(key, data, colour, Float32(width), depth != :none, depth, (Float32(dash[1]), Float32(dash[2])), fade, cut, owner, faces)

mutable struct Kept
  vao::UInt32
  buffer::UInt32
  count::Int32
  used::Int
  faces::Dict{Int,NTuple{2,Int32}}
end

"Cached uniform locations for the solid shader program of a `Stage`."
struct SolidUniforms
  mvp::GLint
  look::GLint
  cuts::GLint
  cap::GLint
  depth::GLint
  tint::GLint
  only::GLint
  plain::GLint
  body_id::GLint
end
const EMPTY_SOLID_UNIFORMS = SolidUniforms(-1, -1, -1, -1, -1, -1, -1, -1, -1)

"Cached uniform locations for the lines shader program of a `Stage`."
struct LinesUniforms
  mvp::GLint
  view::GLint
  width::GLint
  lift::GLint
  cuts::GLint
  depth::GLint
  tint::GLint
  fade_at::GLint
  fade::GLint
  owner::GLint
  ids::GLint
  dash::GLint
  depth_mode::GLint
end
const EMPTY_LINES_UNIFORMS = LinesUniforms(-1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1)

mutable struct Stage
  cgl::Ptr{Cvoid}
  wide::Int
  high::Int
  fbo::UInt32            # what's read
  colour::UInt32
  msfbo::UInt32          # what's drawn into, with 4 samples for each pixel
  mscolour::UInt32
  msdepth::UInt32
  msid::UInt32           # 4-sample (body_id, face_id) texture for exact edge occlusion
  solid::UInt32          # the two programs
  lines::UInt32
  su::SolidUniforms      # cached uniform locations for `solid`
  lu::LinesUniforms      # cached uniform locations for `lines`
  cap_vao::UInt32        # reusable 2-triangle quad for section caps
  cap_vbo::UInt32
  cap_buf::Vector{Float32}
  kept::Dict{Any,Kept}
  frame::Int
  pixels::Vector{UInt8}
end

const SOLID_V = """
#version 410 core
layout(location = 0) in vec3 p;
layout(location = 1) in vec3 n;
layout(location = 2) in float face;
uniform mat4 mvp;
uniform mat3 look;
out vec3 facing;
out vec3 world;
sample out float away;
sample out float z_win;
flat out float of;
void main() {
  gl_Position = mvp * vec4(p, 1.0);
  facing = look * n;
  world = p;
  away = gl_Position.w;
  z_win = gl_Position.z / gl_Position.w * 0.5 + 0.5;
  of = face;
}
"""

# How far a point is in the depth buffer. When far things look smaller, it's the logarithm of the point's distance from the eye:
# the usual depth is fine just in front of the eye and coarse far away, so faces 2 mm apart (the satellite's cells and the
# film behind them) took turns to show once the eye came close to part of a big design. `away` is the distance, along the
# eye's line of sight, and `depth.x` is 1 / log2(1 + the farthest distance), or 0 for the usual depth.
# `depth.yz` moves the depth back as `glPolygonOffset` does, which has no effect on a depth that a shader writes:
# by `depth.y` times how fast the depth changes across the pixel, and by `depth.z` of the smallest step.
const DEPTH = """
float depth_of(float away, float z_win, vec3 depth) {
  float d = depth.x > 0.0 ? log2(1.0 + max(away, 0.0)) * depth.x : z_win;
  return d + depth.y * max(abs(dFdx(d)), abs(dFdy(d))) + depth.z * 1.2e-7;
}
"""

const SOLID_F = """
#version 410 core
in vec3 facing;
in vec3 world;
sample in float away;
sample in float z_win;
flat in float of;
uniform vec4 tint;
uniform float only;
uniform float plain;
uniform vec4 cuts[2];
uniform vec2 cap;
uniform vec3 depth;
uniform uint body_id;
layout(location = 0) out vec4 colour;
layout(location = 1) out vec4 body_face;
$DEPTH
void main() {
  // Before any discard, since the slope needs the pixels round this one
  gl_FragDepth = depth_of(away, z_win, depth);
  if (only >= 0.0 && abs(of - only) > 0.5) discard;
  // What's on the side that a plane that cuts the picture faces doesn't show. A plane that cuts nothing is (0, 0, 0, -1).
  for (int i = 0; i < 2; i++) if (dot(world, cuts[i].xyz) + cuts[i].w > 0.0) discard;
  uint fi = uint(max(of, 0.0) + 0.5);
  body_face = body_id > 0u
    ? vec4(float(body_id & 255u), float((body_id >> 8u) & 255u), float(fi & 255u), float((fi >> 8u) & 255u)) / 255.0
    : vec4(0.0);
  // The face of a cut (see `cap!`) is flat, in the body's colour, with hatch lines `cap.y` pixels apart, or none for 0
  if (cap.x > 0.5) {
    float hatch = cap.y > 0.0 && mod(gl_FragCoord.x + gl_FragCoord.y, cap.y) < max(cap.y * 0.2, 1.0) ? 0.62 : 1.0;
    colour = vec4(tint.rgb * hatch, tint.a);
    return;
  }
  vec3 n = normalize(facing);
  if (n.z < 0.0) n = -n;
  // A lamp over the eye, and a weaker one to its left, so that the top of a block is brighter than its sides and the sides differ
  float light = 0.58 + 0.27 * max(dot(n, vec3(0.0, 0.898, 0.44)), 0.0) + 0.12 * max(dot(n, vec3(-0.6, 0.0, 0.8)), 0.0);
  colour = vec4(tint.rgb * mix(light, 1.0, plain), tint.a);
}
"""

const LINES_V = """
#version 410 core
layout(location = 0) in vec3 a;
layout(location = 1) in vec3 b;
layout(location = 2) in vec2 corner;
layout(location = 3) in vec2 faces;
layout(location = 4) in vec2 arc;
uniform mat4 mvp;
uniform vec2 view;
uniform float width;
out vec3 world;
out float away;
noperspective out vec2 center_px;
out float arc_dist;
flat out uvec2 ef;
void main() {
  vec4 ca = mvp * vec4(a, 1.0), cb = mvp * vec4(b, 1.0);
  float eps = 1e-4;
  if (ca.w < eps && cb.w < eps) { gl_Position = vec4(2.0, 2.0, 2.0, 1.0); world = a; away = 1.0; center_px = vec2(-1.0); arc_dist = 0.0; ef = uvec2(0u); return; }
  float aa = arc.x, ab = arc.y;
  if (ca.w < eps) { float t = (cb.w - eps) / (cb.w - ca.w); ca = mix(cb, ca, t); aa = mix(ab, aa, t); }
  if (cb.w < eps) { float t = (ca.w - eps) / (ca.w - cb.w); cb = mix(ca, cb, t); ab = mix(aa, ab, t); }
  vec2 sa = ca.xy / ca.w * view * 0.5, sb = cb.xy / cb.w * view * 0.5;
  vec2 d = sb - sa;
  float l = length(d);
  d = l > 0.0 ? d / l : vec2(1.0, 0.0);
  vec2 across = vec2(-d.y, d.x);
  vec4 c = corner.x < 0.5 ? ca : cb;
  center_px = (c.xy / c.w * 0.5 + 0.5) * view;
  c.xy += across * corner.y * width * 0.5 / (view * 0.5) * c.w;
  gl_Position = c;
  away = c.w;
  world = corner.x < 0.5 ? a : b;
  arc_dist = corner.x < 0.5 ? aa : ab;
  ef = uvec2(max(faces.x, 0.0) + 0.5, max(faces.y, 0.0) + 0.5);
}
"""

const LINES_F = """
#version 410 core
in vec3 world;
in float away;
noperspective in vec2 center_px;
in float arc_dist;
flat in uvec2 ef;
uniform vec4 tint;
uniform vec3 fade_at;
uniform vec2 fade;
uniform vec4 cuts[2];
uniform vec3 depth;
uniform vec3 lift;
uniform uint owner;
uniform sampler2DMS ids;
uniform vec3 dash;
uniform int depth_mode;
out vec4 colour;
$DEPTH
bool has_owner_face(ivec2 q, out bool occupied) {
  occupied = false;
  for (int s = 0; s < 4; s++) {
    uvec4 b4 = uvec4(texelFetch(ids, q, s) * 255.0 + 0.5);
    uint bid = b4.r | (b4.g << 8u);
    uint fid = b4.b | (b4.a << 8u);
    if (bid != 0u) occupied = true;
    if (bid == owner && ((ef.x == 0u && ef.y == 0u) || fid == ef.x || fid == ef.y)) return true;
  }
  return false;
}
void main() {
  // Body edges are lifted only where their own body (and adjacent face, when known) is the frontmost surface at this pixel.
  // In :less mode (depth_mode == 1), if neither this pixel nor the edge's own centerline exposes the edge's body/face and another
  // solid occupies the centerline, the edge is occluded behind that solid.
  // In :greater mode (depth_mode == 2), visible edges still take lift.z so they fail GL_GREATER, while occluded edges keep
  // zero bias and pass GL_GREATER to draw as dashed hidden lines.
  float bias = 0.0;
  if (depth_mode == 0 || owner == 0u) {
    bias = lift.x;
  } else {
    ivec2 px = ivec2(gl_FragCoord.xy);
    ivec2 cx = clamp(ivec2(center_px), ivec2(0), textureSize(ids) - ivec2(1));
    bool occ_px = false, occ_cx = false;
    if (has_owner_face(px, occ_px)) {
      bias = lift.z;
    } else if (depth_mode == 1 && !has_owner_face(cx, occ_cx) && occ_cx) {
      discard;
    }
  }
  gl_FragDepth = lift.y > 0.5 ? depth_of(away * (1.0 - bias), gl_FragCoord.z, depth) : max(0.0, gl_FragCoord.z - bias);
  for (int i = 0; i < 2; i++) if (dot(world, cuts[i].xyz) + cuts[i].w > 0.0) discard;
  if (dash.x > 0.0 && mod(arc_dist * dash.z, dash.x + dash.y) > dash.x) discard;
  colour = tint;
  if (fade.y > 0.0) colour.a *= 1.0 - smoothstep(fade.x, fade.y, distance(world, fade_at));
}
"""

shader(kind, source) = begin
  s = glCreateShader(kind)
  glShaderSource(s, 1, [pointer(source)], C_NULL)
  glCompileShader(s)
  ok = Ref{GLint}(0)
  glGetShaderiv(s, GL_COMPILE_STATUS, ok)
  if ok[] == 0
    log = Vector{UInt8}(undef, 2048)
    n = Ref{GLsizei}(0)
    glGetShaderInfoLog(s, 2048, n, log)
    error("A shader of the design's picture didn't compile: " * String(log[1:n[]]))
  end
  s
end

program(vertex, fragment) = begin
  p = glCreateProgram()
  glAttachShader(p, shader(GL_VERTEX_SHADER, vertex))
  glAttachShader(p, shader(GL_FRAGMENT_SHADER, fragment))
  glLinkProgram(p)
  ok = Ref{GLint}(0)
  glGetProgramiv(p, GL_LINK_STATUS, ok)
  ok[] == 0 && error("The shaders of the design's picture didn't link.")
  p
end

made(f) = (n = Ref{GLuint}(0); f(1, n); n[])

"""
A place to draw designs, or nothing when macOS can't make an OpenGL context.

`share` is another context, like the one that a window is drawn with. The
stage then uses that context's own kind of pixels, and the two have the
same renderbuffers: the window can show the stage's picture with no copy
through the CPU. See `over!`.
"""
Stage(share::Ptr{Cvoid}=C_NULL) = begin
  Sys.isapple() || return nothing
  destroy_gone!()
  ctx = Ref{Ptr{Cvoid}}(C_NULL)
  if share == C_NULL
    attrs = Int32[99, 0x4100, 73, 96, 0]   # OpenGL 4.1, on the graphics card, which can be one that shows no screen
    pix, n = Ref{Ptr{Cvoid}}(C_NULL), Ref{Int32}(0)
    ccall((:CGLChoosePixelFormat, GL), Int32, (Ptr{Int32}, Ref{Ptr{Cvoid}}, Ref{Int32}), attrs, pix, n) == 0 && pix[] != C_NULL || return nothing
    failed = ccall((:CGLCreateContext, GL), Int32, (Ptr{Cvoid}, Ptr{Cvoid}, Ref{Ptr{Cvoid}}), pix[], C_NULL, ctx)
    ccall((:CGLReleasePixelFormat, GL), Cvoid, (Ptr{Cvoid},), pix[])
  else
    # The other context keeps its kind of pixels, so it isn't released here
    pix = ccall((:CGLGetPixelFormat, GL), Ptr{Cvoid}, (Ptr{Cvoid},), share)
    pix == C_NULL && return nothing
    failed = ccall((:CGLCreateContext, GL), Int32, (Ptr{Cvoid}, Ptr{Cvoid}, Ref{Ptr{Cvoid}}), pix, share, ctx)
  end
  (failed == 0 && ctx[] != C_NULL) || return nothing
  # A context that was destroyed can leave its address to this one, with places of uniforms that aren't this one's
  filter!(p -> p.first[1] != ctx[], PLACES)
  s = Stage(ctx[], 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, EMPTY_SOLID_UNIFORMS, EMPTY_LINES_UNIFORMS, 0, 0, Vector{Float32}(undef, 42), Dict{Any,Kept}(), 0, UInt8[])
  was = current()
  setcurrent(s.cgl)
  try
    s.solid = program(SOLID_V, SOLID_F)
    s.lines = program(LINES_V, LINES_F)
    p = s.solid
    s.su = SolidUniforms(
      glGetUniformLocation(p, "mvp"),
      glGetUniformLocation(p, "look"),
      glGetUniformLocation(p, "cuts"),
      glGetUniformLocation(p, "cap"),
      glGetUniformLocation(p, "depth"),
      glGetUniformLocation(p, "tint"),
      glGetUniformLocation(p, "only"),
      glGetUniformLocation(p, "plain"),
      glGetUniformLocation(p, "body_id"),
    )
    lp = s.lines
    s.lu = LinesUniforms(
      glGetUniformLocation(lp, "mvp"),
      glGetUniformLocation(lp, "view"),
      glGetUniformLocation(lp, "width"),
      glGetUniformLocation(lp, "lift"),
      glGetUniformLocation(lp, "cuts"),
      glGetUniformLocation(lp, "depth"),
      glGetUniformLocation(lp, "tint"),
      glGetUniformLocation(lp, "fade_at"),
      glGetUniformLocation(lp, "fade"),
      glGetUniformLocation(lp, "owner"),
      glGetUniformLocation(lp, "ids"),
      glGetUniformLocation(lp, "dash"),
      glGetUniformLocation(lp, "depth_mode"),
    )
  finally
    setcurrent(was)
  end
  finalizer(retire!, s)
end

"List `s`'s GL objects and context to be deleted by `destroy_gone!`. Safe in a finalizer."
retire!(s::Stage) = begin
  s.cgl == C_NULL && return nothing
  vaos = UInt32[k.vao for k in values(s.kept)]
  vbos = UInt32[k.buffer for k in values(s.kept)]
  s.cap_vao == 0 || push!(vaos, s.cap_vao)
  s.cap_vbo == 0 || push!(vbos, s.cap_vbo)
  lock(GOING)
  c = s.cgl
  if c != C_NULL
    push!(GONE_STAGES, (c, s.fbo, s.colour, s.msfbo, s.mscolour, s.msdepth, s.msid, s.solid, s.lines, vaos, vbos))
    s.cgl = C_NULL
    s.fbo = s.colour = s.msfbo = s.mscolour = s.msdepth = s.msid = s.solid = s.lines = s.cap_vao = s.cap_vbo = 0
    s.wide = s.high = 0
    empty!(s.kept)
    empty!(s.pixels)
  end
  unlock(GOING)
  nothing
end

"Let go of `s`'s GL objects and context and delete them now"
drop!(s::Stage) = (retire!(s); destroy_gone!(); nothing)

"Give the stage a picture of `w` by `h` pixels"
size!(s::Stage, w, h) = begin
  (s.wide, s.high) == (w, h) && return
  s.wide, s.high = w, h
  s.fbo == 0 && (s.fbo = made(glGenFramebuffers); s.colour = made(glGenRenderbuffers);
                 s.msfbo = made(glGenFramebuffers); s.mscolour = made(glGenRenderbuffers);
                 s.msdepth = made(glGenRenderbuffers); s.msid = made(glGenTextures))
  glBindRenderbuffer(GL_RENDERBUFFER, s.colour)
  glRenderbufferStorage(GL_RENDERBUFFER, GL_RGBA8, w, h)
  glBindFramebuffer(GL_FRAMEBUFFER, s.fbo)
  glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, s.colour)
  glBindRenderbuffer(GL_RENDERBUFFER, s.mscolour)
  glRenderbufferStorageMultisample(GL_RENDERBUFFER, 4, GL_RGBA8, w, h)
  glBindRenderbuffer(GL_RENDERBUFFER, s.msdepth)
  # With a stencil, which counts the faces of a body in front of each pixel: see `cap!`
  glRenderbufferStorageMultisample(GL_RENDERBUFFER, 4, GL_DEPTH32F_STENCIL8, w, h)
  glBindTexture(GL_TEXTURE_2D_MULTISAMPLE, s.msid)
  glTexImage2DMultisample(GL_TEXTURE_2D_MULTISAMPLE, 4, GL_RGBA8, w, h, GL_TRUE)
  glBindTexture(GL_TEXTURE_2D_MULTISAMPLE, 0)
  glBindFramebuffer(GL_FRAMEBUFFER, s.msfbo)
  glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, s.mscolour)
  glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_STENCIL_ATTACHMENT, GL_RENDERBUFFER, s.msdepth)
  nothing
end

"""
The 16 numbers that take a point of the design to its place in a picture of
`w` by `h` pixels, as OpenGL reads them, the 9 that turn a way of facing
to the eye's own axes, and what the lines' shader needs to draw a line a little nearer. `reach` is how far from the eye's target things can be
and still show. The picture's rows come out from the top.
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
    # The depth is a logarithm (see DEPTH), so a near plane close to the eye costs nothing far away
    near = max(e.distance - reach, e.distance * 0.02, far * 1e-7)
    f = 1 / tand(e.wide / 2)
    proj = [f/aspect 0 0 0; 0 -f 0 0; 0 0 (far+near)/(near-far) 2far*near/(near-far); 0 0 -1 0]
  else
    near = e.distance - reach
    proj = [2/(e.distance*aspect) 0 0 0; 0 -2/e.distance 0 0; 0 0 -2/(far-near) -(far+near)/(far-near); 0 0 0 1.0]
  end
  # A loop of its own multiplies the two. `*` would call BLAS, which isn't there while the app is built, so
  # the build crashed as it drew the welcome page's design.
  both = [sum(proj[i, k] * view[k, j] for k in 1:4) for i in 1:4, j in 1:4]
  (Float32.(vec(both)), Float32[right[1], up[1], back[1], right[2], up[2], back[2], right[3], up[3], back[3]],
   (LIFT, e.wide > 0 ? 1f0 : 0f0, LIFT_OWN, e.wide > 0 ? Float32(1 / log2(1 + far)) : 0f0))
end

"Give the program `p` its depth: `lift[4]` from `matrices`, then how far back it goes, as `glPolygonOffset` takes it"
depth!(p, lift, slope=0f0, steps=0f0) = glUniform3f(uniform(p, "depth"), lift[4], slope, steps)

const LIFT = 4f-4       # how much nearer than it is a non-body line (sketch, grid) is drawn
const LIFT_OWN = 1.5f-3 # lift for a body's own edge on a pixel where its own face is frontmost

const CORNERS = Float32[0 -1; 1 -1; 1 1; 0 -1; 1 1; 0 1]

"The corners of `t` on the graphics card, made when its key is first seen"
kept!(s::Stage, t) = begin
  k = get(s.kept, t.key, nothing)
  if k === nothing
    vao, buffer = made(glGenVertexArrays), made(glGenBuffers)
    glBindVertexArray(vao)
    glBindBuffer(GL_ARRAY_BUFFER, buffer)
    if t isa Solid
      glBufferData(GL_ARRAY_BUFFER, sizeof(t.data), t.data, GL_STATIC_DRAW)
      for (i, (n, from)) in enumerate(((3, 0), (3, 12), (1, 24)))
        glEnableVertexAttribArray(i - 1)
        glVertexAttribPointer(i - 1, n, GL_FLOAT, GL_FALSE, 28, Ptr{Cvoid}(from))
      end
      nverts = length(t.data) ÷ 7
      faces = Dict{Int,NTuple{2,Int32}}()
      for v in 0:3:nverts-3
        f = round(Int, t.data[7v + 7])
        prev = get(faces, f, nothing)
        faces[f] = prev === nothing ? (Int32(v), Int32(3)) : (prev[1], Int32(v + 3) - prev[1])
      end
      k = Kept(vao, buffer, nverts, s.frame, faces)
    elseif t isa Sheet
      # As a solid's corners are, each with a way of facing and a face that the shader makes no use of
      n = length(t.data) ÷ 3
      data = zeros(Float32, 7n)
      for i in 0:n-1
        copyto!(data, 7i + 1, t.data, 3i + 1, 3)
        data[7i+6] = 1f0
      end
      glBufferData(GL_ARRAY_BUFFER, sizeof(data), data, GL_STATIC_DRAW)
      for (i, (m, from)) in enumerate(((3, 0), (3, 12), (1, 24)))
        glEnableVertexAttribArray(i - 1)
        glVertexAttribPointer(i - 1, m, GL_FLOAT, GL_FALSE, 28, Ptr{Cvoid}(from))
      end
      k = Kept(vao, buffer, n, s.frame, Dict{Int,NTuple{2,Int32}}())
    else
      # Each line is two triangles, whose six corners each know both ends, its two adjacent faces, and cumulative polyline arc length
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
          at = 72i + 12(c - 1)
          copyto!(data, at + 1, t.data, 6i + 1, 6)
          data[at+7], data[at+8] = CORNERS[c, 1], CORNERS[c, 2]
          data[at+9], data[at+10] = f1, f2
          data[at+11], data[at+12] = a0, a1
        end
      end
      glBufferData(GL_ARRAY_BUFFER, sizeof(data), data, GL_STATIC_DRAW)
      for (i, (m, from)) in enumerate(((3, 0), (3, 12), (2, 24), (2, 32), (2, 40)))
        glEnableVertexAttribArray(i - 1)
        glVertexAttribPointer(i - 1, m, GL_FLOAT, GL_FALSE, 48, Ptr{Cvoid}(from))
      end
      k = Kept(vao, buffer, 6n, s.frame, Dict{Int,NTuple{2,Int32}}())
    end
    s.kept[t.key] = k
  end
  k.used = s.frame
  k
end

"Where each uniform of each program is, by the context, the program and the uniform's name. OpenGL took a third of a µs to find one, and a design with 80 bodies asked 1,300 times a picture."
const PLACES = Dict{Tuple{Ptr{Cvoid},UInt32,String},GLint}()

uniform(p, name) = get!(() -> glGetUniformLocation(p, name), PLACES, (current(), UInt32(p), name))

const NO_CUT = (0f0, 0f0, 0f0, -1f0)

"""
How the picture is cut: the planes that cut it, two at most (the plane of a
sketch's Slice, and a Section's), and the one whose cut shows a face where it
opens a body. A plane is `(a, b, c, d)`, and what has `a x + b y + c z + d > 0`
doesn't show.
"""
struct Cutting
  planes::Vector{Float32}       # two planes, four numbers each
  list::Vector{Any}             # the same planes, each as a point on it and the way it faces
  capped::Any                   # the one of them whose cut has a face, or nothing
  hatch::Float32                # how far apart the hatch lines of that face are, in pixels, or 0 for none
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

"Give the program `p` the planes that cut the picture"
cuts!(p, c::Cutting) = glUniform4fv(uniform(p, "cuts"), 2, c.planes)

draw!(s::Stage, t::Solid, mvp, look, lift, cut=UNCUT, body_id::UInt32=UInt32(0)) = begin
  k = kept!(s, t)
  k.count == 0 && return
  u = s.su
  glUseProgram(s.solid)
  glUniform4fv(u.cuts, 2, cut.planes)
  glUniform2f(u.cap, 0f0, 0f0)
  glUniformMatrix4fv(u.mvp, 1, GL_FALSE, mvp)
  glUniformMatrix3fv(u.look, 1, GL_FALSE, look)
  glUniform1ui(u.body_id, body_id)
  glBindVertexArray(k.vao)
  glEnable(GL_DEPTH_TEST)
  glDepthFunc(GL_LEQUAL)
  # Opaque solids write exact true depth (zero slope bias) so thin sheets hide edges immediately behind them;
  # translucent bodies go further back so solids on their surface show in front.
  glUniform3f(u.depth, lift[4], t.through ? 3f0 : 0f0, t.through ? 4f0 : 0f0)
  glDepthMask(t.through ? GL_FALSE : GL_TRUE)
  glUniform1f(u.plain, 0f0)
  if !t.bare
    glUniform4f(u.tint, t.colour...)
    glUniform1f(u.only, -1f0)
    glDrawArrays(GL_TRIANGLES, 0, k.count)
    # A face with a colour of its own is drawn again on the exact same triangles (GL_LEQUAL passes with zero bias)
    for (face, colour) in t.painted
      span = get(k.faces, face, nothing)
      span === nothing && continue
      glUniform4f(u.tint, colour...)
      glUniform1f(u.only, Float32(face))
      glDrawArrays(GL_TRIANGLES, span[1], span[2])
    end
  end
  # A face with a colour over its own is drawn once more, blending onto colour without changing the ID buffer
  if !isempty(t.lit)
    glDepthMask(GL_FALSE)
    body_id > 0 && glDrawBuffers(1, UInt32[GL_COLOR_ATTACHMENT0])
    glUniform3f(u.depth, lift[4], 0f0, 0f0)
    for (face, colour) in t.lit
      span = get(k.faces, face, nothing)
      span === nothing && continue
      glUniform4f(u.tint, colour...)
      glUniform1f(u.only, Float32(face))
      glUniform1f(u.plain, 0.55f0)
      glDrawArrays(GL_TRIANGLES, span[1], span[2])
    end
    body_id > 0 && glDrawBuffers(2, UInt32[GL_COLOR_ATTACHMENT0, GL_COLOR_ATTACHMENT1])
  end
  glDepthMask(GL_TRUE)
end

draw!(s::Stage, t::Sheet, mvp, look, lift, cut=UNCUT) = begin
  k = kept!(s, t)
  k.count == 0 && return
  u = s.su
  glUseProgram(s.solid)
  glUniform4fv(u.cuts, 2, UNCUT.planes)
  glUniform2f(u.cap, 0f0, 0f0)
  glUniformMatrix4fv(u.mvp, 1, GL_FALSE, mvp)
  glUniformMatrix3fv(u.look, 1, GL_FALSE, look)
  glUniform1ui(u.body_id, UInt32(0))
  glUniform3f(u.depth, lift[4], 0f0, 0f0)
  glBindVertexArray(k.vao)
  glEnable(GL_DEPTH_TEST)
  glDepthFunc(GL_LEQUAL)
  glDepthMask(GL_FALSE)
  glUniform4f(u.tint, t.colour...)
  glUniform1f(u.only, -1f0)
  glUniform1f(u.plain, 1f0)
  glDrawArrays(GL_TRIANGLES, 0, k.count)
  glDepthMask(GL_TRUE)
end

draw!(s::Stage, t::Lines, mvp, look, lift, cut=UNCUT, owner_id::UInt32=UInt32(0), px_per_mm::Float32=1f0) = begin
  k = kept!(s, t)
  k.count == 0 && return
  u = s.lu
  glUseProgram(s.lines)
  glUniform4fv(u.cuts, 2, (t.cut ? cut : UNCUT).planes)
  glUniformMatrix4fv(u.mvp, 1, GL_FALSE, mvp)
  glUniform2f(u.view, Float32(s.wide), Float32(s.high))
  glUniform1f(u.width, t.width)
  glUniform3f(u.lift, lift[1], lift[2], lift[3])
  glUniform3f(u.depth, lift[4], 0f0, 0f0)
  glUniform4f(u.tint, t.colour...)
  glUniform3f(u.fade_at, t.fade[1], t.fade[2], t.fade[3])
  glUniform2f(u.fade, t.fade[4], t.fade[5])
  glUniform1ui(u.owner, owner_id)
  glUniform1i(u.ids, 0)
  glUniform3f(u.dash, t.dash[1], t.dash[2], px_per_mm)
  glUniform1i(u.depth_mode, Int32(t.depth == :none ? 0 : t.depth == :greater ? 2 : 1))
  glBindVertexArray(k.vao)
  if t.depth == :none
    glDisable(GL_DEPTH_TEST)
  else
    glEnable(GL_DEPTH_TEST)
    glDepthFunc(t.depth == :greater ? GL_GREATER : GL_LEQUAL)
  end
  glDepthMask(GL_FALSE)
  glDrawArrays(GL_TRIANGLES, 0, k.count)
  glDepthMask(GL_TRUE)
end

"""
Draw the face of the cut that the plane `cut.capped` makes in the body `t`,
as SolidCraft's Section does: flat, in the body's colour, a little darker,
and hatched. The stencil counts the faces of what's left of the body in
front of each pixel. Where that's odd, the plane is inside the body there, so
a square on the plane is drawn there, as wide as `reach` round the point of
the plane nearest `target`. The square is as far away as the plane is, so
what's behind it, like the edges inside the body, doesn't show through.

The stencil is 0 everywhere before the first body: the square puts it back
to 0 wherever it was odd, so the next body needs no clear of its own. (A
square that the plane can't reach is inside no body: everything is within
`reach` of `target`.) Only when another plane cuts the square too is the
stencil cleared for each body.
"""
cap!(s::Stage, t::Solid, mvp, look, lift, cut::Cutting, target, reach) = begin
  k = kept!(s, t)
  k.count == 0 && return
  origin, n = cut.capped
  u = s.su
  glUseProgram(s.solid)
  glUniformMatrix4fv(u.mvp, 1, GL_FALSE, mvp)
  glUniformMatrix3fv(u.look, 1, GL_FALSE, look)
  glUniform1ui(u.body_id, UInt32(0))
  glUniform3f(u.depth, lift[4], 0f0, 0f0)
  glUniform1f(u.only, -1f0)
  # Count the faces: each one flips the stencil, so its lowest bit is 1 where there's an odd number
  glEnable(GL_STENCIL_TEST)
  glStencilMask(0xff)
  length(cut.list) > 1 && glClear(GL_STENCIL_BUFFER_BIT)
  glStencilFunc(GL_ALWAYS, 0, 0xff)
  glStencilOp(GL_KEEP, GL_KEEP, GL_INVERT)
  glColorMask(GL_FALSE, GL_FALSE, GL_FALSE, GL_FALSE)
  glDepthMask(GL_FALSE)
  glDisable(GL_DEPTH_TEST)
  glUniform4fv(u.cuts, 2, cut.planes)
  glUniform2f(u.cap, 0f0, 0f0)
  glBindVertexArray(k.vao)
  glDrawArrays(GL_TRIANGLES, 0, k.count)
  # The square, where the count is odd. The other plane still cuts it, but not its own.
  glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE)
  glDepthMask(GL_TRUE)
  glEnable(GL_DEPTH_TEST)
  glDepthFunc(GL_LEQUAL)
  glStencilFunc(GL_EQUAL, 1, 1)
  glStencilOp(GL_KEEP, GL_ZERO, GL_ZERO)
  glUniform4fv(u.cuts, 2, plane_numbers([c for c in cut.list if c !== cut.capped]))
  glUniform2f(u.cap, 1f0, cut.hatch)
  glUniform4f(u.tint, (t.colour[1:3] .* 0.8f0)..., 1f0)
  square_on!(s.cap_buf, origin, n, target, reach)
  if s.cap_vao == 0
    s.cap_vao = made(glGenVertexArrays)
    s.cap_vbo = made(glGenBuffers)
    glBindVertexArray(s.cap_vao)
    glBindBuffer(GL_ARRAY_BUFFER, s.cap_vbo)
    for (i, (m, from)) in enumerate(((3, 0), (3, 12), (1, 24)))
      glEnableVertexAttribArray(i - 1)
      glVertexAttribPointer(i - 1, m, GL_FLOAT, GL_FALSE, 28, Ptr{Cvoid}(from))
    end
  else
    glBindVertexArray(s.cap_vao)
    glBindBuffer(GL_ARRAY_BUFFER, s.cap_vbo)
  end
  glBufferData(GL_ARRAY_BUFFER, sizeof(s.cap_buf), s.cap_buf, GL_DYNAMIC_DRAW)
  glDrawArrays(GL_TRIANGLES, 0, 6)
  glDisable(GL_STENCIL_TEST)
end

"""
Fill `data` (42 Float32s) with two triangles that make a square on the plane
through `origin` that faces `n`, `reach` from its middle to each side, round
the point of the plane nearest `target`: corners as a `Solid` has them
"""
square_on!(data::Vector{Float32}, origin, n, target, reach) = begin
  middle = target .- n .* dot(target .- origin, n)
  # Two ways along the plane, at right angles
  other = abs(n[1]) < 0.9 ? (1.0, 0.0, 0.0) : (0.0, 1.0, 0.0)
  u = (n[2] * other[3] - n[3] * other[2], n[3] * other[1] - n[1] * other[3], n[1] * other[2] - n[2] * other[1])
  u = u ./ sqrt(dot(u, u))
  w = (n[2] * u[3] - n[3] * u[2], n[3] * u[1] - n[1] * u[3], n[1] * u[2] - n[2] * u[1])
  r = 1.05 * reach
  corner(a, b) = middle .+ u .* (a * r) .+ w .* (b * r)
  nf = Float32.(n)
  at = 0
  for c in (corner(-1, -1), corner(1, -1), corner(1, 1), corner(-1, -1), corner(1, 1), corner(-1, 1))
    data[at+1], data[at+2], data[at+3] = Float32(c[1]), Float32(c[2]), Float32(c[3])
    data[at+4], data[at+5], data[at+6] = nf[1], nf[2], nf[3]
    data[at+7] = 0f0
    at += 7
  end
  data
end

square_on(origin, n, target, reach) = square_on!(Vector{Float32}(undef, 42), origin, n, target, reach)

"""
Draw `things` as the eye `e` sees them, in a picture of `w` by `h` pixels on
the colour `background`, and give its pixels: red, green, blue and alpha
bytes, a row at a time from the top. `reach` is how far from the eye's target
the things go. `cut` is a plane, as a point on it and the way it faces, or a
list of two at most: the part of each body that's on the side that a plane
faces doesn't show. `capped` is one of those planes, whose cut shows a face
where it opens a body, as SolidCraft's Section does, with hatch lines `hatch`
pixels apart (0 for none).

With `read=false` the pixels stay on the graphics card, in the stage's
renderbuffer, and this gives nothing. A context that shares with the stage
shows them: see `over!`. Reading them took longer than drawing them: the CPU
waited for the graphics card to finish, then for the bytes, and then sent
them back to the card to draw the window.
"""
picture!(s::Stage, w::Int, h::Int, e::Eye, things, background; reach=1000.0, cut=nothing, capped=nothing, hatch=0.0, read=true) = begin
  was = current()
  setcurrent(s.cgl)
  try
    size!(s, w, h)
    s.frame += 1
    mvp, look, lift = matrices(e, w, h, reach)
    planes = cut === nothing ? () : cut isa Tuple ? (cut,) : cut
    plane = Cutting(plane_numbers(planes), collect(Any, planes), capped, Float32(hatch))
    glBindFramebuffer(GL_FRAMEBUFFER, s.msfbo)
    glViewport(0, 0, w, h)
    glDisable(GL_SCISSOR_TEST)
    glDisable(GL_CULL_FACE)
    glEnable(GL_MULTISAMPLE)
    glDepthMask(GL_TRUE)
    glClearColor(background[1], background[2], background[3], 1f0)
    glClearDepth(1.0)
    glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT)
    glEnable(GL_BLEND)
    glBlendFuncSeparate(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA, GL_ONE, GL_ONE_MINUS_SRC_ALPHA)
    # Attach the 4x MSAA (body_id, face_id) texture during the opaque solid pass so each pixel records which body & face won depth.
    # Because SOLID_F writes gl_FragDepth (logarithmic depth), per-sample shading ensures all 4 MSAA samples get their exact
    # sub-pixel depth so partial-coverage hidden triangles behind a thin grazing sheet cannot beat the sheet on individual samples.
    glEnable(GL_SAMPLE_SHADING)
    glMinSampleShading(1f0)
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT1, GL_TEXTURE_2D_MULTISAMPLE, s.msid, 0)
    glDrawBuffers(2, UInt32[GL_COLOR_ATTACHMENT0, GL_COLOR_ATTACHMENT1])
    glDisablei(GL_BLEND, 1)
    glClearBufferfv(GL_COLOR, 1, Float32[0f0, 0f0, 0f0, 0f0])
    owners = Dict{Any,UInt32}()
    next_id = UInt32(0)
    # What's solid first, then the lines over it, then what shows through: the sheets, and the bodies that do
    for t in things
      if t isa Solid && !t.through && !t.bare
        next_id = next_id < UInt32(0xfffe) ? next_id + UInt32(1) : UInt32(1)
        owners[t.key] = next_id
        draw!(s, t, mvp, look, lift, plane, next_id)
      end
    end
    glDrawBuffers(1, UInt32[GL_COLOR_ATTACHMENT0])
    for t in things
      t isa Solid && !t.through && t.bare && draw!(s, t, mvp, look, lift, plane)
    end
    if capped !== nothing
      glDrawBuffers(2, UInt32[GL_COLOR_ATTACHMENT0, GL_COLOR_ATTACHMENT1])
      glStencilMask(0xff)
      glClearStencil(0)
      glClear(GL_STENCIL_BUFFER_BIT)
      for t in things
        t isa Solid && !t.through && !t.bare && cap!(s, t, mvp, look, lift, plane, e.target, reach)
      end
      glDrawBuffers(1, UInt32[GL_COLOR_ATTACHMENT0])
    end
    glDisable(GL_SAMPLE_SHADING)
    # Detach the ID texture from the FBO and flush writes before sampling it in the lines pass
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT1, GL_TEXTURE_2D_MULTISAMPLE, 0, 0)
    glFlush()
    glActiveTexture(GL_TEXTURE0)
    glBindTexture(GL_TEXTURE_2D_MULTISAMPLE, s.msid)
    px_per_mm = Float32(scale(e, (w, h)))
    for t in things
      if t isa Lines
        oid = t.owner === nothing ? UInt32(0) : get(owners, t.owner, UInt32(0))
        draw!(s, t, mvp, look, lift, plane, oid, px_per_mm)
      end
    end
    glBindTexture(GL_TEXTURE_2D_MULTISAMPLE, 0)
    for t in things
      t isa Sheet && draw!(s, t, mvp, look, lift, plane)
    end
    for t in things
      t isa Solid && t.through && draw!(s, t, mvp, look, lift, plane)
    end
    glBindVertexArray(0)
    glDisable(GL_STENCIL_TEST)
    glBindFramebuffer(GL_READ_FRAMEBUFFER, s.msfbo)
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, s.fbo)
    glBlitFramebuffer(0, 0, w, h, 0, 0, w, h, GL_COLOR_BUFFER_BIT, GL_NEAREST)
    if read
      length(s.pixels) == 4w * h || resize!(s.pixels, 4w * h)
      glBindFramebuffer(GL_READ_FRAMEBUFFER, s.fbo)
      glPixelStorei(GL_PACK_ALIGNMENT, 4)
      glReadPixels(0, 0, w, h, GL_RGBA, GL_UNSIGNED_BYTE, s.pixels)
    else
      # Another context sees what this one drew once it has gone to the graphics card
      glFlush()
      # Drop any CPU readback buffer left over from an earlier `read=true` call (e.g. an agent look)
      isempty(s.pixels) || (empty!(s.pixels); sizehint!(s.pixels, 0))
    end
    # What wasn't drawn in this picture leaves the graphics card right away
    for (key, k) in collect(s.kept)
      k.used == s.frame && continue
      glDeleteBuffers(1, Ref(k.buffer))
      glDeleteVertexArrays(1, Ref(k.vao))
      delete!(s.kept, key)
    end
  finally
    setcurrent(was)
  end
  destroy_gone!()
  read ? s.pixels : nothing
end

"Immediately delete GPU buffers in `s.kept` whose key satisfies `pred(key)`."
drop_keys!(s::Stage, pred) = begin
  (s.cgl == C_NULL || isempty(s.kept)) && return nothing
  was = current()
  setcurrent(s.cgl)
  try
    for (key, k) in collect(s.kept)
      pred(key) || continue
      glDeleteBuffers(1, Ref(k.buffer))
      glDeleteVertexArrays(1, Ref(k.vao))
      delete!(s.kept, key)
    end
  finally
    setcurrent(was)
  end
  nothing
end

"A framebuffer of another context that shows a stage's last picture: see `over!`."
mutable struct Over
  cgl::Ptr{Cvoid}
  fbo::UInt32
  size::Tuple{Int,Int}
end

"List `o`'s framebuffer to be deleted by `destroy_gone!`. Safe in a finalizer."
retire!(o::Over) = begin
  lock(GOING)
  c, fbo = o.cgl, o.fbo
  if fbo != 0 && c != C_NULL
    push!(GONE_FBOS, (c, fbo))
    o.cgl, o.fbo = C_NULL, UInt32(0)
  end
  unlock(GOING)
  nothing
end

"Let go of `o`'s framebuffer and delete it now, in the context it was made in"
drop!(o::Over) = (retire!(o); destroy_gone!(); nothing)

"""
A framebuffer of the current context that has the stage's last picture, for
a context that shares with the stage: see `Stage(share)`. `o` is the `Over`
that `over!` gave before, or nothing for none. Call it again when the picture
changes size, since a context sees a change that another made to a
renderbuffer only when it's attached again. What's bound is bound again
after, so Skia, which draws with the context, finds it as it left it.
"""
over!(s::Stage, o::Union{Over,Nothing}=nothing) = begin
  Sys.isapple() || return nothing
  destroy_gone!()
  now = current()
  now == C_NULL && return nothing
  if o !== nothing && o.cgl != now
    drop!(o)
    o = nothing
  end
  draw, read = Ref{GLint}(0), Ref{GLint}(0)
  glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING, draw)
  glGetIntegerv(GL_READ_FRAMEBUFFER_BINDING, read)
  fbo = o === nothing || o.fbo == 0 ? made(glGenFramebuffers) : o.fbo
  glBindFramebuffer(GL_FRAMEBUFFER, fbo)
  glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, s.colour)
  complete = glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE
  glBindFramebuffer(GL_DRAW_FRAMEBUFFER, draw[])
  glBindFramebuffer(GL_READ_FRAMEBUFFER, read[])
  if !complete
    glDeleteFramebuffers(1, Ref(fbo))
    if o !== nothing
      o.fbo = UInt32(0)
      c = o.cgl
      o.cgl = C_NULL
      if c != C_NULL
        if ccall((:CGLGetContextRetainCount, GL), UInt32, (Ptr{Cvoid},), c) > 1
          ccall((:CGLReleaseContext, GL), Cvoid, (Ptr{Cvoid},), c)
        else
          lock(GOING)
          push!(GONE, c)
          unlock(GOING)
        end
      end
    end
    return nothing
  end
  if o === nothing
    ccall((:CGLRetainContext, GL), Ptr{Cvoid}, (Ptr{Cvoid},), now)
    o = Over(now, fbo, (s.wide, s.high))
    finalizer(retire!, o)
  else
    o.fbo = fbo
    o.size = (s.wide, s.high)
  end
  o
end
