# Ladder's own ray tracer: a picture of a 3D model, lit as a photographer lights a product
#
# It follows rays of light backwards, from a camera into the scene, and adds up
# the light that each finds: straight from the lamps, off the studio's walls,
# and off other parts of the model. The Mac's graphics card does the work
# (cad/metal.jl runs the shader in cad/trace_shader.jl), so a picture takes a
# second or two, and it gets cleaner the longer the card works on it.
#
#     part = Part("bracket.glb")                  # the model, on the card
#     s = Shot(part; view=(-35, 22), size=(1600, 1067))
#     more!(s, 256)                               # 256 more rays for each pixel
#     advance!(s, 1024)                           # or a few rays at a time, with no wait: true while more are to come
#     save("bracket.png", s)                      # the picture so far, as a PNG
#     close!(s); close!(part)
#
# The studio is made up here, with no file. Three softboxes turn with the
# camera, so a part is lit as well from any side: a big one above and to the
# left, a dim one at the right that lifts the shadows, and one behind that
# draws a bright line along the edges. The walls and ceiling give a little
# light from everywhere. The ground shows only the part's shadow, so the page
# is seen all round the part.
#
# A body that lets light through is glass: it bends what's behind it, reflects
# the lamps, takes its colour's share of the light, and casts a pale shadow.
# The page shows through it, as it does beside the part.
#
# A model's sharp edges are made a little round, as a real part's are, and
# catch the light (`rounded` in the shader).

@use "./metal" Card Id Row Program Solid Work card shared_queue traces program row numbers clear! triangles rgba_texture release_texture! start! run! done took close!
@use "./trace_shader" SHADER
@use "github.com/jkroso/UI.jl/Interface/Semantic/GLTF" model Model
@use LinearAlgebra: cross, dot, norm, normalize
@use Skia

const F4 = NTuple{4,Float32}

"The settings of one run of the shader. Its fields are the shader's `Uniforms`, in the same order."
struct Uniforms
  eye::F4
  right::F4
  up::F4
  forward::F4
  ground::F4
  zenith::F4      # light from above, and the dither amplitude in 8-bit steps
  horizon::F4     # in w, 1 to show the environment behind the part
  width::UInt32
  height::UInt32
  done::UInt32
  samples::UInt32
  lamps::UInt32
  bounces::UInt32
  probes::UInt32
  glass::UInt32   # 1 if any of the materials lets light through
  bevel::Float32
  nudge::Float32
  exposure::Float32
  shadow::Float32
  salt::UInt32    # other random numbers for the rays
  weighted::UInt32   # 1 for a picture whose colours are multiplied by how solid they are
  emitters::UInt32   # how many triangles of the part give off light
  emit_power::Float32   # their total power, weighted by area and brightness
end

"What a surface is made of, as the shader's `Material` has it"
struct Material
  colour::F4   # red, green, blue as amounts of light, and how much a metal
  more::F4     # how rough, how much of a clear coat, how much of the light goes through, how much it bends that light (negative for a fibre radius)
  glow::F4     # red, green, blue light that the surface gives off itself, and in w how densely a clear body scatters light inside
end

"One node of the light BVH over glowing triangles, as the shader's `LightNode` has it"
struct LightNode
  bmin::F4                  # AABB min, and in w total power (area * brightness)
  bmax::F4                  # AABB max, and in w orientation cone half-angle theta_o (0..pi)
  axis::F4                  # orientation cone unit axis, and in w plane offset dot(axis, a) for leaves
  meta::NTuple{4,UInt32}    # (left_or_triangle, right, parent, leaf_flag)
end

"Maps a glowing triangle index to its leaf node in the light BVH, sorted by triangle"
struct EmitLeaf
  triangle::UInt32
  node::UInt32
end

"A softbox, as the shader's `Lamp` has it"
struct Lamp
  centre::F4
  across::F4
  down::F4
  light::F4
end

four(v, w=0) = (Float32(v[1]), Float32(v[2]), Float32(v[3]), Float32(w))

"The shader's functions, compiled for this Mac's card"
mutable struct Tools
  gpu::Card
  trace::Program                 # for a part of solid bodies
  glass::Union{Program,Nothing}  # for a part with clear bodies: compiled when the first such part comes
  prep::Program                  # prepares demodulated radiance + variance for denoising
  atrous::Program                # one edge-preserving A-Trous wavelet pass
  resolve::Program
  steps::Vector{Row{UInt32}}     # step sizes (1, 2, 4, 8) for the A-Trous passes
end

"The shader's source with the code for clear bodies in it, or left out, which is faster"
source(glass::Bool) = "#define GLASS $(Int(glass))\n" * SHADER

const TOOLS = Ref{Union{Tools,Nothing}}(nothing)
const MAKING = ReentrantLock()

__init__() = (TOOLS[] = nothing; nothing)

"The card and the compiled shader. The first call compiles it, which takes about a second."
tools() = lock(MAKING) do
  TOOLS[] === nothing || return TOOLS[]
  Sys.isapple() || error("Ladder's ray tracer needs a Mac")
  gpu = card()
  traces(gpu) || error("This Mac's graphics card can't trace rays")
  src = source(false)
  Tools_steps = [row(gpu, UInt32[s]) for s in (1, 2, 4, 8, 16)]
  TOOLS[] = Tools(gpu, program(gpu, src, "trace"), nothing, program(gpu, src, "denoise_prep"),
                  program(gpu, src, "denoise_atrous"), program(gpu, src, "resolve"), Tools_steps)
end

"A model on the card, ready for pictures of it"
struct Part
  solid::Solid
  ways::Row{Float32}
  made_of::Row{UInt32}
  materials::Row{Material}
  light_nodes::Row{LightNode}
  emit_leaves::Row{EmitLeaf}
  emit_count::UInt32
  emit_power::Float32
  glass::Bool               # some of it lets light through
  stops::Union{Solid,Nothing}       # then: only the triangles that stop light,
  panes::Union{Solid,Nothing}       # only those that let it through,
  pane_of::Union{Row{UInt32},Nothing}  # and which triangle of the part each of those is, counted from 0
  points::Vector{Float32}   # the corners that are furthest out, for placing the camera: see `outside`
  lo::Vector{Float64}       # the least x, y and z of any corner
  hi::Vector{Float64}       # and the most
end

"How many ways `outside` looks from"
const WAYS_OUT = 1024

"""
The corners of `points`, three numbers each, that are furthest out: for each
of `WAYS_OUT` ways, spread evenly, the corner that's furthest that way. Only
these can be at the edge of a picture, so the camera is placed by them. A
window places it for each picture while it turns, and a part can have a
million corners. A corner that's left out is at most 0.05% of the part's
size further out than one that's kept.
"""
outside(points::Vector{Float32}) = begin
  # Of a part with many corners, every few: SolidCraft gives so many to a curve that these still follow it
  skip = 3max(1, length(points) ÷ 180_000)
  kept = Set{Int}()
  for k in 1:WAYS_OUT
    # A spiral round a ball, which spreads the ways evenly
    z = 1 - (2k - 1) / WAYS_OUT
    wide, turn = sqrt(1 - z^2), k * Float32(π * (3 - sqrt(5)))
    x, y, z = Float32(wide * cos(turn)), Float32(wide * sin(turn)), Float32(z)
    best, most = 1, -Inf32
    @inbounds for i in 1:skip:length(points)-2
      far = points[i] * x + points[i+1] * y + points[i+2] * z
      far > most && ((best, most) = (i, far))
    end
    push!(kept, best)
  end
  out = Float32[]
  for i in sort!(collect(kept))
    push!(out, points[i], points[i+1], points[i+2])
  end
  out
end

"True when `name` matches wildcard `pattern` (case-insensitive; `*` matches any letters)"
body_fits(name::AbstractString, pattern::AbstractString) = begin
  w = lowercase(strip(pattern))
  occursin('*', w) || return lowercase(name) == w
  rx = Regex("^" * join(map(p -> replace(p, r"[\\^$.|?+()\[\]{}]" => s -> "\\" * s), split(w, '*')), ".*") * "\$")
  occursin(rx, lowercase(name))
end

"""
Linear RGB colour of a blackbody light at temperature `T` kelvin (1700–25000 K),
chromatically adapted to D50 viewing white (matching perceptual indoor light and
Blender's Cycles blackbody) and normalised to unit perceptual luminance.
"""
kelvin(T::Real)::NTuple{3,Float32} = begin
  t = clamp(Float64(T), 1700.0, 25000.0)
  # Kang et al. (2002) Planckian locus chromaticity
  x = t <= 4000.0 ? (-0.2661239e9 / t^3 - 0.2343589e6 / t^2 + 0.8776956e3 / t + 0.179910) :
                    (-3.0258469e9 / t^3 + 2.1070379e6 / t^2 + 0.2226347e3 / t + 0.240390)
  y = t <= 2222.0 ? (-1.1063814 * x^3 - 1.34811020 * x^2 + 2.18555832 * x - 0.20219683) :
      t <= 4000.0 ? (-0.9549476 * x^3 - 1.37418593 * x^2 + 2.09137015 * x - 0.16748867) :
                    ( 3.0817580 * x^3 - 5.87338670 * x^2 + 3.75112997 * x - 0.37001483)
  X, Y, Z = x / y, 1.0, (1.0 - x - y) / y
  # Bradford chromatic adaptation from D50 to D65 so 3000K warm lamps look creamy white rather than orange
  Xa =  0.9555766 * X - 0.0230393 * Y + 0.0631636 * Z
  Ya = -0.0282895 * X + 1.0099416 * Y + 0.0210077 * Z
  Za =  0.0122982 * X - 0.0204830 * Y + 1.3299098 * Z
  r = max(0.0,  3.2406 * Xa - 1.5372 * Ya - 0.4986 * Za)
  g = max(0.0, -0.9689 * Xa + 1.8758 * Ya + 0.0415 * Za)
  b = max(0.0,  0.0557 * Xa - 0.2040 * Ya + 1.0570 * Za)
  lum = max(1e-6, 0.2126 * r + 0.7152 * g + 0.0722 * b)
  (Float32(r / lum), Float32(g / lum), Float32(b / lum))
end

"""
Physical PBR finish `(metal, rough, coat, bends, clear)` for a named SolidCraft
material (or `nothing` when unknown / `"Default"`). `clear` is `nothing` unless
the material itself is inherently transparent (like Glass) and the body's
appearance left opacity at 1.0.
"""
material_finish(name::AbstractString) = begin
  s = lowercase(strip(name))
  isempty(s) && return nothing
  s == "default" && return nothing
  # Metals
  if occursin("aluminum", s) || occursin("aluminium", s) || occursin("6061", s) || occursin("7075", s)
    (metal=0.72f0, rough=0.36f0, coat=0.0f0, bends=1.5f0, clear=nothing)
  elseif occursin("stainless", s)
    (metal=0.92f0, rough=0.24f0, coat=0.0f0, bends=1.5f0, clear=nothing)
  elseif occursin("cast iron", s)
    (metal=0.78f0, rough=0.58f0, coat=0.0f0, bends=1.5f0, clear=nothing)
  elseif occursin("steel", s) || occursin("iron", s)
    (metal=0.90f0, rough=0.30f0, coat=0.0f0, bends=1.5f0, clear=nothing)
  elseif occursin("brass", s)
    (metal=0.95f0, rough=0.25f0, coat=0.0f0, bends=1.5f0, clear=nothing)
  elseif occursin("copper", s)
    (metal=0.95f0, rough=0.24f0, coat=0.0f0, bends=1.5f0, clear=nothing)
  elseif occursin("bronze", s)
    (metal=0.92f0, rough=0.30f0, coat=0.0f0, bends=1.5f0, clear=nothing)
  elseif occursin("titanium", s)
    (metal=0.88f0, rough=0.34f0, coat=0.0f0, bends=1.5f0, clear=nothing)
  elseif occursin("chrome", s) || occursin("silver", s) || occursin("gold", s)
    (metal=0.98f0, rough=0.14f0, coat=0.0f0, bends=1.5f0, clear=nothing)
  elseif occursin("nickel", s) || occursin("zinc", s)
    (metal=0.92f0, rough=0.28f0, coat=0.0f0, bends=1.5f0, clear=nothing)
  # Transparent / glossy polymers & glass
  elseif occursin("polycarbonate", s) || s == "pc"
    (metal=0.0f0, rough=0.26f0, coat=0.25f0, bends=1.585f0, clear=nothing)
  elseif occursin("acrylic", s) || occursin("pmma", s) || occursin("plexiglass", s)
    (metal=0.0f0, rough=0.15f0, coat=0.35f0, bends=1.49f0, clear=nothing)
  elseif occursin("glass", s)
    (metal=0.0f0, rough=0.04f0, coat=0.0f0, bends=1.52f0, clear=0.92f0)
  # Engineering & 3D-printed plastics
  elseif occursin("abs", s)
    (metal=0.0f0, rough=0.38f0, coat=0.15f0, bends=1.54f0, clear=nothing)
  elseif occursin("petg", s)
    (metal=0.0f0, rough=0.28f0, coat=0.20f0, bends=1.57f0, clear=nothing)
  elseif s == "pla" || occursin("pla ", s) || occursin(" pla", s)
    (metal=0.0f0, rough=0.42f0, coat=0.10f0, bends=1.47f0, clear=nothing)
  elseif occursin("nylon", s) || occursin("polyamide", s)
    (metal=0.0f0, rough=0.52f0, coat=0.0f0, bends=1.53f0, clear=nothing)
  elseif occursin("delrin", s) || occursin("acetal", s) || s == "pom"
    (metal=0.0f0, rough=0.36f0, coat=0.10f0, bends=1.48f0, clear=nothing)
  elseif occursin("ptfe", s) || occursin("teflon", s)
    (metal=0.0f0, rough=0.45f0, coat=0.0f0, bends=1.35f0, clear=nothing)
  elseif occursin("plastic", s) || occursin("polymer", s) || occursin("resin", s)
    (metal=0.0f0, rough=0.38f0, coat=0.12f0, bends=1.50f0, clear=nothing)
  # Elastomers, wood, composites, ceramics
  elseif occursin("rubber", s) || occursin("silicone", s) || occursin("tpu", s) || occursin("elastomer", s)
    (metal=0.0f0, rough=0.78f0, coat=0.0f0, bends=1.45f0, clear=nothing)
  elseif occursin("oak", s) || occursin("wood", s) || occursin("plywood", s) || occursin("mdf", s) || occursin("birch", s) || occursin("walnut", s) || occursin("maple", s)
    (metal=0.0f0, rough=0.68f0, coat=0.05f0, bends=1.50f0, clear=nothing)
  elseif occursin("ceramic", s) || occursin("porcelain", s)
    (metal=0.0f0, rough=0.18f0, coat=0.40f0, bends=1.54f0, clear=nothing)
  elseif occursin("carbon", s)
    (metal=0.15f0, rough=0.28f0, coat=0.45f0, bends=1.50f0, clear=nothing)
  else
    nothing
  end
end

"The model in the .glb or .gltf file at `path`, on the card"
Part(path::AbstractString; coat=0.0, lights=(), materials=()) = Part(model(path); coat, lights, materials)

Part(m::Model; coat=0.0, lights=(), materials=()) = begin
  isempty(m.points) && error("The model has no triangles")
  points = collect(reinterpret(Float32, m.points))
  ways = isempty(m.normals) ? zeros(Float32, length(points)) : collect(reinterpret(Float32, m.normals))
  xyz = reshape(points, 3, :)
  lo, hi = Float64.(vec(minimum(xyz, dims=2))), Float64.(vec(maximum(xyz, dims=2)))
  r = max(1e-6, norm(hi - lo) / 2)
  mats = [Material(four(x.colour, x.metal), (smooth(x), Float32(coat), x.clear, x.bends),
                   four(x.glow, opal_scatter(x.clear, r))) for x in m.materials]
  made_of = copy(m.made_of)
  # Per-body physical material overrides (e.g. SolidCraft's Aluminum, Steel, Polycarbonate) match node names from the glTF file
  if !isempty(materials) && !isempty(m.from) && !isempty(m.nodes)
    mat_lookup = Dict(lowercase(strip(string(k))) => string(v) for (k, v) in materials)
    node_finish = Dict{Int,NamedTuple{(:metal, :rough, :coat, :bends, :clear),Tuple{Float32,Float32,Float32,Float32,Union{Float32,Nothing}}}}()
    for (ni, node) in enumerate(m.nodes)
      nm = node isa AbstractDict ? lowercase(strip(string(get(node, "name", "")))) : ""
      isempty(nm) && continue
      mname = get(mat_lookup, nm, nothing)
      mname === nothing && continue
      fin = material_finish(mname)
      fin === nothing || (node_finish[ni] = fin)
    end
    if !isempty(node_finish)
      phys_mat = Dict{Tuple{Int32,Any},Int32}()
      for ti in eachindex(made_of)
        fin = get(node_finish, Int(m.from[ti]), nothing)
        fin === nothing && continue
        mi = made_of[ti]
        key = (mi, fin)
        new_mi = get!(phys_mat, key) do
          base = mats[mi]
          cl = base.more[3] > 0 ? base.more[3] : something(fin.clear, 0f0)
          rg = cl > 0 ? smooth_clear(fin.rough, cl) : fin.rough
          ct = cl > 0 ? Float32(coat) : max(Float32(coat), fin.coat)
          sc = opal_scatter(cl, r)
          # Unpainted neutral-grey CAD colours are darker than true metallic F0; lift bare metals toward realistic silver reflectance
          c1, c2, c3 = base.colour[1], base.colour[2], base.colour[3]
          if fin.metal >= 0.7f0 && max(c1, c2, c3) - min(c1, c2, c3) < 0.12f0 && (0.2126f0 * c1 + 0.7152f0 * c2 + 0.0722f0 * c3) > 0.25f0
            lift = 0.45f0
            c1 = c1 + (0.86f0 - c1) * lift
            c2 = c2 + (0.88f0 - c2) * lift
            c3 = c3 + (0.90f0 - c3) * lift
          end
          col = (c1, c2, c3, fin.metal)
          push!(mats, Material(col, (rg, ct, cl, fin.bends), (base.glow[1], base.glow[2], base.glow[3], sc)))
          Int32(length(mats))
        end
        made_of[ti] = new_mi
      end
    end
  end
  # Per-body light overrides match node names from the glTF file
  if !isempty(lights) && !isempty(m.from) && !isempty(m.nodes)
    node_glow = Dict{Int,NTuple{3,Float32}}()
    for (ni, node) in enumerate(m.nodes)
      nm = node isa AbstractDict ? string(get(node, "name", "")) : ""
      isempty(nm) && continue
      for (pat, rgb) in lights
        if body_fits(nm, pat)
          node_glow[ni] = (Float32(rgb[1]), Float32(rgb[2]), Float32(rgb[3]))
        end
      end
    end
    if !isempty(node_glow)
      glow_mat = Dict{Tuple{Int32,NTuple{3,Float32}},Int32}()
      for ti in eachindex(made_of)
        g = get(node_glow, Int(m.from[ti]), nothing)
        g === nothing && continue
        mi = made_of[ti]
        key = (mi, g)
        new_mi = get!(glow_mat, key) do
          base = mats[mi]
          push!(mats, Material(base.colour, base.more, four(g, base.glow[4])))
          Int32(length(mats))
        end
        made_of[ti] = new_mi
      end
    end
  end
  Part(points, ways, made_of, mats, lo, hi)
end

"Upload packed triangles and their vertex normals, with one material index per triangle."
Part(points::Vector{Float32}, ways::Vector{Float32}, made_of::Vector{Int32}, mats::Vector{Material}, lo, hi) = begin
  t = tools()
  # Build a spatial + orientation Light BVH over glowing triangles for importance sampling in the shader
  light_nodes, emit_leaves, emit_count, emit_power = build_light_bvh(points, made_of, mats)
  # A ray of light on its way to a lamp is stopped by a solid triangle, and only loses some light at a clear one.
  # The card answers the first question fast, and the second slowly. So the two kinds are kept apart for it.
  clear = findall(i -> mats[i].more[3] > 0, made_of)
  corners = reshape(points, 9, :)
  some(kept) = triangles(t.gpu, isempty(kept) ? zeros(Float32, 9) : vec(corners[:, kept]))
  glass = !isempty(clear)
  Part(triangles(t.gpu, points), row(t.gpu, ways), row(t.gpu, UInt32.(made_of .- 1)), row(t.gpu, mats),
       row(t.gpu, light_nodes), row(t.gpu, emit_leaves), emit_count, Float32(emit_power),
       glass, glass ? some(setdiff(1:length(made_of), clear)) : nothing, glass ? some(clear) : nothing,
       glass ? row(t.gpu, UInt32.(clear .- 1)) : nothing,
       outside(points), lo, hi)
end

"Orientation cone measure M_omega(theta_o) from Conty Estevez & Kulla (2018)"
cone_measure(th::Real) = begin
  t = Float64(th)
  tw = min(t + Float64(π) / 2, Float64(π))
  2π * (1 - cos(t)) + (π / 2) * (2tw * sin(t) - cos(t - 2tw) - 2t * sin(t) + cos(t))
end

"Any unit vector perpendicular to unit vector `a`"
perp_unit((x, y, z)::NTuple{3,Float64}) = begin
  u = abs(z) < 0.9 ? (-y, x, 0.0) : (0.0, -z, y)
  l = sqrt(u[1]^2 + u[2]^2 + u[3]^2)
  (u[1] / l, u[2] / l, u[3] / l)
end

"Smallest orientation cone containing `(a1, th1)` and `(a2, th2)`"
merge_cones(a1::NTuple{3,Float64}, th1::Float64, a2::NTuple{3,Float64}, th2::Float64) = begin
  th1 < th2 && return merge_cones(a2, th2, a1, th1)
  cd = clamp(a1[1] * a2[1] + a1[2] * a2[2] + a1[3] * a2[3], -1.0, 1.0)
  d = acos(cd)
  min(d + th2, Float64(π)) <= th1 && return (a1, th1)
  th = (th1 + d + th2) / 2
  th >= Float64(π) && return ((0.0, 0.0, 1.0), Float64(π))
  sd = sin(d)
  if sd < 1e-6
    a = d > 1.5 ? perp_unit(a1) : a1
    return (a, th)
  end
  tr = th - th1
  s1, s2 = sin(d - tr), sin(tr)
  nx, ny, nz = a1[1] * s1 + a2[1] * s2, a1[2] * s1 + a2[2] * s2, a1[3] * s1 + a2[3] * s2
  l = sqrt(nx^2 + ny^2 + nz^2)
  l > 1e-12 ? ((nx / l, ny / l, nz / l), th) : (perp_unit(a1), th)
end

"Bounding box surface area (with a tiny floor so flat coplanar sets still prefer normal splits)"
box_area(lo::NTuple{3,Float64}, hi::NTuple{3,Float64}) = begin
  dx, dy, dz = max(0.0, hi[1] - lo[1]), max(0.0, hi[2] - lo[2]), max(0.0, hi[3] - lo[3])
  2 * (dx * dy + dy * dz + dz * dx) + 1e-8
end

"Build a spatial + orientation Light BVH over glowing triangles of a model"
build_light_bvh(points::Vector{Float32}, made_of::Vector{Int32}, materials::Vector{Material}) = begin
  Item = @NamedTuple{tri::UInt32, lo::NTuple{3,Float64}, hi::NTuple{3,Float64}, c::NTuple{3,Float64}, n::NTuple{3,Float64}, d::Float64, pw::Float64}
  items = Item[]
  total_power = 0.0
  for ti in eachindex(made_of)
    gl = materials[made_of[ti]].glow
    lum = 0.2126 * gl[1] + 0.7152 * gl[2] + 0.0722 * gl[3]
    lum > 0 || continue
    o = 9 * (ti - 1)
    ax, ay, az = Float64(points[o+1]), Float64(points[o+2]), Float64(points[o+3])
    bx, by, bz = Float64(points[o+4]), Float64(points[o+5]), Float64(points[o+6])
    cx, cy, cz = Float64(points[o+7]), Float64(points[o+8]), Float64(points[o+9])
    ex, ey, ez = bx - ax, by - ay, bz - az
    fx, fy, fz = cx - ax, cy - ay, cz - az
    nx, ny, nz = ey * fz - ez * fy, ez * fx - ex * fz, ex * fy - ey * fx
    len = sqrt(nx^2 + ny^2 + nz^2)
    area = 0.5 * len
    pw = area * lum
    (pw > 0 && len > 1e-18) || continue
    n = (nx / len, ny / len, nz / len)
    lo = (min(ax, bx, cx), min(ay, by, cy), min(az, bz, cz))
    hi = (max(ax, bx, cx), max(ay, by, cy), max(az, bz, cz))
    c = ((ax + bx + cx) / 3, (ay + by + cy) / 3, (az + bz + cz) / 3)
    d = n[1] * ax + n[2] * ay + n[3] * az
    total_power += pw
    push!(items, (tri=UInt32(ti - 1), lo=lo, hi=hi, c=c, n=n, d=d, pw=pw))
  end
  isempty(items) && return ([LightNode((0f0, 0f0, 0f0, 0f0), (0f0, 0f0, 0f0, 0f0), (0f0, 0f0, 1f0, 0f0), (UInt32(0), UInt32(0), typemax(UInt32), UInt32(1)))],
                            [EmitLeaf(UInt32(0), UInt32(0))], UInt32(0), 0.0)
  nodes = LightNode[]
  leaves = EmitLeaf[]
  sizehint!(nodes, 2 * length(items))
  sizehint!(leaves, length(items))

  function stats(s::Int, e::Int)
    lo = items[s].lo; hi = items[s].hi
    ax = items[s].n; th = 0.0; pw = items[s].pw
    for i in s+1:e
      it = items[i]
      lo = (min(lo[1], it.lo[1]), min(lo[2], it.lo[2]), min(lo[3], it.lo[3]))
      hi = (max(hi[1], it.hi[1]), max(hi[2], it.hi[2]), max(hi[3], it.hi[3]))
      ax, th = merge_cones(ax, th, it.n, 0.0)
      pw += it.pw
    end
    (lo, hi, ax, th, pw)
  end

  function build(s::Int, e::Int, parent::UInt32)::UInt32
    idx = UInt32(length(nodes))
    if s == e
      it = items[s]
      push!(nodes, LightNode(four(it.lo, it.pw), four(it.hi, 0.0), four(it.n, it.d), (it.tri, UInt32(0), parent, UInt32(1))))
      push!(leaves, EmitLeaf(it.tri, idx))
      return idx
    end
    lo, hi, ax, th, pw = stats(s, e)
    push!(nodes, LightNode(four(lo, pw), four(hi, th), four(ax, 0.0), (UInt32(0), UInt32(0), parent, UInt32(0))))
    # Choose best SAH + orientation split across 3 spatial axes and 3 normal axes
    best_cost = Inf
    best_axis = 0
    best_thresh = 0.0
    for dim in 1:6
      k = dim <= 3 ? dim : dim - 3
      vmin, vmax = Inf, -Inf
      for i in s:e
        v = dim <= 3 ? items[i].c[k] : items[i].n[k]
        v < vmin && (vmin = v)
        v > vmax && (vmax = v)
      end
      vmax - vmin < 1e-7 && continue
      nbins = dim <= 3 ? 8 : 4
      inv_span = nbins / (vmax - vmin)
      blo = fill((Inf, Inf, Inf), nbins)
      bhi = fill((-Inf, -Inf, -Inf), nbins)
      bax = fill((0.0, 0.0, 1.0), nbins)
      bth = zeros(Float64, nbins)
      bpw = zeros(Float64, nbins)
      bcnt = zeros(Int, nbins)
      for i in s:e
        it = items[i]
        v = dim <= 3 ? it.c[k] : it.n[k]
        bi = clamp(floor(Int, (v - vmin) * inv_span) + 1, 1, nbins)
        if bcnt[bi] == 0
          blo[bi] = it.lo; bhi[bi] = it.hi; bax[bi] = it.n; bth[bi] = 0.0
        else
          blo[bi] = (min(blo[bi][1], it.lo[1]), min(blo[bi][2], it.lo[2]), min(blo[bi][3], it.lo[3]))
          bhi[bi] = (max(bhi[bi][1], it.hi[1]), max(bhi[bi][2], it.hi[2]), max(bhi[bi][3], it.hi[3]))
          bax[bi], bth[bi] = merge_cones(bax[bi], bth[bi], it.n, 0.0)
        end
        bpw[bi] += it.pw
        bcnt[bi] += 1
      end
      for split in 1:nbins-1
        lc, rc = 0, 0
        llo, lhi, lax, lth, lpw = (Inf, Inf, Inf), (-Inf, -Inf, -Inf), (0.0, 0.0, 1.0), 0.0, 0.0
        rlo, rhi, rax, rth, rpw = (Inf, Inf, Inf), (-Inf, -Inf, -Inf), (0.0, 0.0, 1.0), 0.0, 0.0
        for bi in 1:split
          bcnt[bi] == 0 && continue
          if lc == 0
            llo, lhi, lax, lth = blo[bi], bhi[bi], bax[bi], bth[bi]
          else
            llo = (min(llo[1], blo[bi][1]), min(llo[2], blo[bi][2]), min(llo[3], blo[bi][3]))
            lhi = (max(lhi[1], bhi[bi][1]), max(lhi[2], bhi[bi][2]), max(lhi[3], bhi[bi][3]))
            lax, lth = merge_cones(lax, lth, bax[bi], bth[bi])
          end
          lpw += bpw[bi]; lc += bcnt[bi]
        end
        for bi in split+1:nbins
          bcnt[bi] == 0 && continue
          if rc == 0
            rlo, rhi, rax, rth = blo[bi], bhi[bi], bax[bi], bth[bi]
          else
            rlo = (min(rlo[1], blo[bi][1]), min(rlo[2], blo[bi][2]), min(rlo[3], blo[bi][3]))
            rhi = (max(rhi[1], bhi[bi][1]), max(rhi[2], bhi[bi][2]), max(rhi[3], bhi[bi][3]))
            rax, rth = merge_cones(rax, rth, bax[bi], bth[bi])
          end
          rpw += bpw[bi]; rc += bcnt[bi]
        end
        (lc == 0 || rc == 0) && continue
        cost = lpw * box_area(llo, lhi) * cone_measure(lth) + rpw * box_area(rlo, rhi) * cone_measure(rth)
        if cost < best_cost
          best_cost = cost
          best_axis = dim
          best_thresh = vmin + split * (vmax - vmin) / nbins
        end
      end
    end
    mid = if best_axis > 0
      k = best_axis <= 3 ? best_axis : best_axis - 3
      i, j = s, e
      while i <= j
        v = best_axis <= 3 ? items[i].c[k] : items[i].n[k]
        if v < best_thresh
          i += 1
        else
          items[i], items[j] = items[j], items[i]
          j -= 1
        end
      end
      clamp(j, s, e - 1)
    else
      (s + e) ÷ 2
    end
    left = build(s, mid, idx)
    right = build(mid + 1, e, idx)
    nd = nodes[idx + 1]
    nodes[idx + 1] = LightNode(nd.bmin, nd.bmax, nd.axis, (left, right, parent, UInt32(0)))
    idx
  end

  build(1, length(items), typemax(UInt32))
  sort!(leaves, by=x -> x.triangle)
  (nodes, leaves, UInt32(length(items)), total_power)
end

"""
How densely a frosted or milky body scatters light inside it (in 1 / model unit).
A body that's a quarter solid or less (`clear >= 0.75`) is clear glass with no
internal scattering; one that's half solid scatters softly like opal polycarbonate.
"""
opal_scatter(clear::Real, r) = (0 < clear < 0.75f0) ? Float32(clamp((0.75 - clear) / 0.5, 0.0, 1.0) * 50.0 / r) : 0f0
opal_scatter(x, r) = opal_scatter(x.clear, r)

"""
How rough a material's surface is. SolidCraft gives a see-through body no
roughness of its own, only how solid it is. So the more a body lets through,
the smoother it is: one that's a quarter solid or less is as clear glass, and
one that's half solid is frosted.
"""
smooth_clear(rough::Real, clear::Real) = clear > 0 ? (clear < 0.75f0 ? max(Float32(rough) * (1 - Float32(clear))^2, 0.30f0 * (0.75f0 - Float32(clear)) / 0.25f0) : Float32(rough) * (1 - Float32(clear))^2) : Float32(rough)
smooth(x) = smooth_clear(x.rough, x.clear)

"How many times a ray can be turned back in a part with clear bodies. Light is reflected many times inside glass before it leaves."
const GLASS_BOUNCES = 12

"The function that follows rays through `p`"
tracer(t::Tools, p::Part) = begin
  p.glass || return t.trace
  lock(MAKING) do
    t.glass === nothing && (t.glass = program(t.gpu, source(true), "trace"))
    t.glass
  end
end

close!(p::Part) = begin
  close!(p.solid); close!(p.ways); close!(p.made_of); close!(p.materials); close!(p.light_nodes); close!(p.emit_leaves)
  p.glass && (close!(p.stops); close!(p.panes); close!(p.pane_of))
  nothing
end

"The middle of a part, and half the length of the box round it"
middle(p::Part) = (p.lo + p.hi) / 2
reach(p::Part) = max(1e-6, norm(p.hi - p.lo) / 2)

# --- the camera ----------------------------------------------------------------------------

const Quat = NTuple{4,Float64}

"""
How much bigger a picture shows the part than the picture that fits all of
it, and where the middle of that picture is in the one that fits: across and
up, as shares of half its width and of half its height. It's a longer lens,
so the camera stays where it is and sees no less of the part's depth.
"""
const Zoom = NTuple{3,Float64}

"The picture that fits all of the part"
const NO_ZOOM = (1.0, 0.0, 0.0)

"Normalise a unit quaternion `q` with a canonical sign so `q` and `-q` compare equal"
qnorm((w, x, y, z)::Quat)::Quat = begin
  n = sqrt(w * w + x * x + y * y + z * z)
  n > 0 || return (1.0, 0.0, 0.0, 0.0)
  w, x, y, z = w / n, x / n, y / n, z / n
  flip = w < 0 || (w == 0 && (x < 0 || (x == 0 && (y < 0 || (y == 0 && z < 0)))))
  flip ? (-w, -x, -y, -z) : (w, x, y, z)
end

"Hamilton product of two quaternions"
qmul((aw, ax, ay, az)::Quat, (bw, bx, by, bz)::Quat)::Quat =
  (aw * bw - ax * bx - ay * by - az * bz,
   aw * bx + ax * bw + ay * bz - az * by,
   aw * by - ax * bz + ay * bw + az * bx,
   aw * bz + ax * by - ay * bx + az * bw)

"Unit quaternion for a rotation of `deg` degrees round the unit axis `(ax, ay, az)`"
qaxis((ax, ay, az), deg::Real)::Quat = begin
  s, c = sincosd(Float64(deg) / 2)
  qnorm((c, ax * s, ay * s, az * s))
end

"""
Unit quaternion turning the reference camera frame (`right = (1, 0, 0)`,
`ahead = (0, 1, 0)`, `up = (0, 0, 1)`, camera at `-y` looking towards `+y`)
by `turn` degrees round world z, `tilt` degrees up over the part, and `roll`
degrees round the viewing axis.
"""
orient(turn::Real, tilt::Real, roll::Real=0.0)::Quat =
  qnorm(qmul(qmul(qaxis((0.0, 0.0, 1.0), Float64(turn)), qaxis((1.0, 0.0, 0.0), -Float64(tilt))),
             qaxis((0.0, 1.0, 0.0), Float64(roll))))
orient(q::Quat)::Quat = qnorm(q)
orient(view::NTuple{2,Real})::Quat = orient(view[1], view[2])
orient(view::NTuple{3,Real})::Quat = orient(view[1], view[2], view[3])

"The camera's three unit axes for `q`: `(right, ahead, up)`"
frame((w, x, y, z)::Quat) = (
  (1 - 2 * (y * y + z * z), 2 * (x * y + w * z), 2 * (x * z - w * y)),
  (2 * (x * y - w * z), 1 - 2 * (x * x + z * z), 2 * (y * z + w * x)),
  (2 * (x * z + w * y), 2 * (y * z - w * x), 1 - 2 * (x * x + y * y)),
)

"Spherical `(turn, tilt, roll)` in degrees matching `q`, so `orient(angles(q)...) ≈ q`"
angles(q::Quat) = begin
  right, ahead, up = frame(qnorm(q))
  tilt = asind(clamp(-ahead[3], -1.0, 1.0))
  if hypot(ahead[1], ahead[2]) > 1e-6
    turn = atand(-ahead[1], ahead[2])
    roll = atand(-right[3], up[3])
  else
    turn = atand(right[2], right[1])
    roll = 0.0
  end
  (turn, tilt, roll)
end

"Turn camera orientation `q` by `turn` degrees round its current up and `tilt` degrees round its current right"
turned(q::Quat, turn::Real, tilt::Real)::Quat = begin
  angle = hypot(Float64(turn), Float64(tilt))
  angle > 0 ? qnorm(qmul(q, qaxis((-Float64(tilt) / angle, 0.0, Float64(turn) / angle), angle))) : qnorm(q)
end

"Horizontal azimuth in degrees for the studio lamps from camera orientation `q`, smooth across the poles"
lamp_turn(q::Quat) = begin
  right, ahead, _ = frame(qnorm(q))
  hypot(right[1], right[2]) > 1e-6 ? atand(right[2], right[1]) : atand(-ahead[1], ahead[2])
end

"A place `far` from `c`, `turn` round it and `tilt` up, both in radians. At no turn it's in front, which is towards -y."
round_about(c, turn, tilt, far) = c + far * [sin(turn) * cos(tilt), -cos(turn) * cos(tilt), sin(tilt)]

"Half of what the camera sees across, as a slope: a 100 mm studio lens on 36 mm film keeps perspective clean and restrained"
const SLOPE = 18 / 100

"""
Where the camera stands to see all of a part from orientation `q` (or `turn`,
`tilt`, and optional `roll` in degrees), with the part filling the share `fill`
of a picture that's `aspect` times as wide as tall. It gives the eye and the
three directions that the shader wants: to the picture's middle (`forward`),
half the picture's width, and half its height. `ahead` is the way the camera
faces. With a `zoom`, the picture is that part of the one that fits all.
"""
camera(p::Part, q::Quat, aspect; fill=0.8, zoom::Zoom=NO_ZOOM) = begin
  c = middle(p)
  r, a, u = frame(qnorm(q))
  right, ahead, up = [r[1], r[2], r[3]], [a[1], a[2], a[3]], [u[1], u[2], u[3]]
  sx, sy = SLOPE * fill, SLOPE / aspect * fill
  points = p.points
  rx, ry, rz = r; ux, uy, uz = u; ax, ay, az = a
  far = 0.0
  # Stand back until every corner is in the picture, then move sideways until the part is in its middle
  for _ in 1:4
    cx, cy, cz = c
    far = 0.0
    @inbounds for i in 1:3:length(points)-2
      qx, qy, qz = points[i] - cx, points[i+1] - cy, points[i+2] - cz
      x, y, z = qx * rx + qy * ry + qz * rz, qx * ux + qy * uy + qz * uz, qx * ax + qy * ay + qz * az
      far = max(far, abs(x) / sx - z, abs(y) / sy - z)
    end
    left, low, most_x, most_y = Inf, Inf, -Inf, -Inf
    @inbounds for i in 1:3:length(points)-2
      qx, qy, qz = points[i] - cx, points[i+1] - cy, points[i+2] - cz
      deep = far + (qx * ax + qy * ay + qz * az)
      x, y = (qx * rx + qy * ry + qz * rz) / deep, (qx * ux + qy * uy + qz * uz) / deep
      left, low, most_x, most_y = min(left, x), min(low, y), max(most_x, x), max(most_y, y)
    end
    c += right * (left + most_x) / 2 * far + up * (low + most_y) / 2 * far
  end
  across, high = right * SLOPE, up * (SLOPE / aspect)
  z, x, y = zoom
  (eye=c - ahead * far, ahead=ahead, forward=ahead + across * x + high * y, right=across / z, up=high / z, far=far, at=c)
end
camera(p::Part, turn::Real, tilt::Real, aspect; fill=0.8, zoom::Zoom=NO_ZOOM) = camera(p, orient(turn, tilt), aspect; fill, zoom)
camera(p::Part, turn::Real, tilt::Real, roll::Real, aspect; fill=0.8, zoom::Zoom=NO_ZOOM) = camera(p, orient(turn, tilt, roll), aspect; fill, zoom)

# --- the studio ----------------------------------------------------------------------------

"""
The softboxes: for each, how far round from the camera it is and how far up,
in degrees, how far from the part and how wide and tall, in units of the
part's reach, how bright, and how much of the shadow on the page is its.
"""
const SOFTBOXES = (
  (turn=-40.0, tilt=50.0, far=4.6, wide=3.4, tall=2.6, light=(5.2, 5.1, 4.9), casts=1.0),    # key: the main light, a little warm
  (turn=75.0, tilt=16.0, far=4.2, wide=4.2, tall=3.2, light=(0.45, 0.48, 0.54), casts=0.0),  # fill: dim and a little cool
  (turn=-158.0, tilt=24.0, far=4.4, wide=2.0, tall=3.2, light=(6.5, 6.5, 6.8), casts=0.0),   # rim: from behind, along the edges
  (turn=10.0, tilt=86.0, far=4.0, wide=5.0, tall=5.0, light=(0.5, 0.5, 0.5), casts=0.0),     # top: a broad sheen on flat faces
  (turn=150.0, tilt=-42.0, far=4.0, wide=6.5, tall=5.5, light=(1.45, 1.45, 1.5), casts=0.0),  # under: broad studio reflection for undersides
)

"A softbox that faces `c`, as the shader has it"
lamp(c, r, turn, box, scale=1.0) = begin
  at = round_about(c, deg2rad(turn + box.turn), deg2rad(box.tilt), r * box.far)
  facing = normalize(c - at)
  side = cross(facing, [0.0, 0, 1])
  across = (norm(side) < 1e-6 ? [1.0, 0, 0] : normalize(side)) * (r * box.wide / 2)
  down = normalize(cross(facing, across)) * (r * box.tall / 2)
  Lamp(four(at), four(across), four(down), four(box.light .* scale, box.casts))
end

# --- a picture -----------------------------------------------------------------------------

"A picture of a part that the card is making. More rays make it cleaner."
mutable struct Shot
  part::Part
  size::Tuple{Int,Int}
  settings::Uniforms
  lamps::Row{Lamp}
  light::Row{Float32}     # what each pixel has had from the part: red, green, blue, and how many rays met the part
  floor::Row{Float32}     # what the ground got at each pixel: see the shader
  gbuf::Row{Float32}      # primary hit normal (xyz) and depth (w), summed over rays
  albedo_m2::Row{Float32} # primary hit albedo (xyz) and squared luminance (w), summed over rays
  ping::Row{Float32}      # denoiser working buffer A: demodulated rgb + variance
  pong::Row{Float32}      # denoiser working buffer B
  picture::Row{UInt32}
  resolve_settings::Row{Uniforms}
  texture::Id             # lazily allocated GPU-only RGBA8 MTLTexture for zero-copy Skia display
  rays::Int               # rays that each pixel has had
  coming::Int             # rays that the card is working on now
  work::Union{Work,Nothing}
  asked::Union{Row{Uniforms},Nothing}   # the settings of that work
  spent::Float64          # seconds that the card took for the rays it was given last
  last::Int               # how many rays for each pixel that was
  studio::Float64         # brightness of the studio's softboxes and walls (1.0 normal, lower when the part lights itself)
end

"""
A picture of `part` from `view`, which is how far round the part the camera is
and how far up, in degrees, with the camera's `zoom`. `size` is in pixels.
`ground` is the colour of what the part stands on, as amounts of light: the
part is lit a little from below by it. `bevel` is how round the edges are, as
a share of the part's reach, and `edge` is the most that can be, in the
model's units (metres). `studio` scales the studio's lamps and walls; when
omitted it dims automatically for parts with glowing surfaces.
"""
Shot(part::Part; view=(-35.0, 22.0), zoom::Zoom=NO_ZOOM, size=(1600, 1067), ground=(0.8, 0.8, 0.8), exposure=1.0, shadow=0.85,
     bevel=0.008, edge=0.0006, bounces=6, probes=4, studio=nothing) = begin
  w, h = size
  q = orient(view)
  st = Float64(studio === nothing ? (part.emit_count > 0 ? 0.75 : 1.0) : max(0.0, studio))
  cam, c, r, lt = camera(part, q, w / h; zoom), middle(part), reach(part), lamp_turn(q)
  lamps = [lamp(c, r, lt, box, st) for box in SOFTBOXES]
  settings = Uniforms(four(cam.eye), four(cam.right), four(cam.up), four(cam.forward),
                      four(ground, part.lo[3]), four((0.36, 0.37, 0.39) .* st), four((0.24, 0.24, 0.25) .* st),
                      w, h, 0, 0, length(lamps), part.glass ? max(bounces, GLASS_BOUNCES) : bounces, probes, part.glass,
                      min(edge, bevel * r), 2e-5 * r, exposure, shadow, 0, 0, part.emit_count, part.emit_power)
  Shot(part, settings, lamps, st)
end

Shot(part::Part, settings::Uniforms, lamps::Vector{Lamp}, st) = begin
  t = tools()
  w, h = Int(settings.width), Int(settings.height)
  Shot(part, (w, h), settings, row(t.gpu, lamps), row(t.gpu, Float32, 4w * h), row(t.gpu, Float32, 4w * h),
       row(t.gpu, Float32, 4w * h), row(t.gpu, Float32, 4w * h), row(t.gpu, Float32, 4w * h), row(t.gpu, Float32, 4w * h),
       row(t.gpu, UInt32, w * h), row(t.gpu, [settings]), C_NULL, 0, 0, nothing, nothing, 0.0, 0, st)
end

"Reuse `s`'s GPU buffers for new `settings` and `lamps`, starting from 0 rays."
reset!(s::Shot, settings::Uniforms, lamps::Vector{Lamp}) = begin
  settle!(s)
  (Int(settings.width), Int(settings.height)) == s.size ||
    error("reset! requires matching size $(s.size), got ($(Int(settings.width)), $(Int(settings.height)))")
  if length(lamps) != s.lamps.length
    new_lamps = row(tools().gpu, lamps)
    close!(s.lamps)
    s.lamps = new_lamps
  elseif !isempty(lamps)
    copyto!(numbers(s.lamps), lamps)
  end
  s.settings = settings
  s.rays = 0
  s
end

"""
Turn the camera of `s` to `view`, with its `zoom`, and start its picture
again. The lamps turn with the camera. `salt` gives the rays other random
numbers, so that the grain of one picture isn't the grain of the next. It
waits for rays that the card is working on.
"""
aim!(s::Shot, view; zoom::Zoom=NO_ZOOM, salt=0) = begin
  settle!(s)
  p, (w, h) = s.part, s.size
  q = orient(view)
  cam, c, r, lt = camera(p, q, w / h; zoom), middle(p), reach(p), lamp_turn(q)
  lamps = numbers(s.lamps)
  length(lamps) == length(SOFTBOXES) || error("aim! needs the studio lights")
  for (i, box) in enumerate(SOFTBOXES)
    lamps[i] = lamp(c, r, lt, box, s.studio)
  end
  s.settings = with(s.settings, eye=four(cam.eye), right=four(cam.right), up=four(cam.up), forward=four(cam.forward), salt=UInt32(salt))
  s.rays = 0
  s
end

close!(s::Shot) = begin
  settle!(s)
  close!(s.lamps); close!(s.light); close!(s.floor); close!(s.gbuf); close!(s.albedo_m2)
  close!(s.ping); close!(s.pong); close!(s.picture); close!(s.resolve_settings)
  if s.texture != C_NULL
    release_texture!(s.texture)
    s.texture = C_NULL
  end
  nothing
end

"The settings with some of them changed"
with(u::Uniforms; changes...) = Uniforms((get(changes, f, getfield(u, f)) for f in fieldnames(Uniforms))...)

"""
True when the card has finished the rays that it was given for `s`, or was
given none. It doesn't wait for the card.
"""
ready!(s::Shot) = begin
  s.work === nothing && return true
  done(s.work) || return false
  if s.coming > 0
    s.spent, s.last = took(s.work), s.coming
  end
  close!(s.work)
  s.asked === nothing || close!(s.asked)
  s.work = nothing
  s.asked = nothing
  s.rays += s.coming
  s.coming = 0
  true
end

"GPU steps to denoise and tone-map `s` into `s.picture`"
resolve_steps(t::Tools, s::Shot, settings::Row{Uniforms}) = Any[
  (t.prep, Any[settings, s.light, s.gbuf, s.albedo_m2, s.ping]),
  (t.atrous, Any[settings, t.steps[1], s.light, s.gbuf, s.albedo_m2, s.ping, s.pong]),
  (t.atrous, Any[settings, t.steps[2], s.light, s.gbuf, s.albedo_m2, s.pong, s.ping]),
  (t.atrous, Any[settings, t.steps[3], s.light, s.gbuf, s.albedo_m2, s.ping, s.pong]),
  (t.atrous, Any[settings, t.steps[4], s.light, s.gbuf, s.albedo_m2, s.pong, s.ping]),
  (t.atrous, Any[settings, t.steps[5], s.light, s.gbuf, s.albedo_m2, s.ping, s.pong]),
  (t.atrous, Any[settings, t.steps[1], s.light, s.gbuf, s.albedo_m2, s.pong, s.ping]),
  (t.resolve, Any[settings, s.light, s.floor, s.albedo_m2, s.ping, s.picture]),
]

"""
Give the card the next few rays of `s`, when it's free and each pixel has had
fewer than `wanted`. It doesn't wait for the card, so a window can call it in
every frame and draw meanwhile. It gives true while there's more to come.
With `show`, the card makes the picture too, after those rays, for a window to
draw: see `picture`.
"""
advance!(s::Shot, wanted::Integer; each=8, show=false) = begin
  ready!(s) || return true
  s.rays >= wanted && return false
  t = tools()
  s.coming = min(wanted - s.rays, each)
  s.asked = row(t.gpu, [with(s.settings, done=UInt32(s.rays), samples=UInt32(s.coming), weighted=UInt32(show))])
  p = s.part
  rows = Any[s.asked, s.light, s.floor, s.gbuf, s.albedo_m2, p.solid.points, p.ways, p.made_of, p.materials, s.lamps, p.solid, p.light_nodes, p.emit_leaves]
  p.glass && push!(rows, p.stops, p.panes, p.pane_of)
  steps = Any[(tracer(t, p), rows)]
  show && append!(steps, resolve_steps(t, s, s.asked))
  s.work = start!(t.gpu, s.size, steps)
  true
end

"""
The picture that the card made after the last rays that were asked for with
`show`, as `pixels` gives it, but with each colour multiplied by how solid the
pixel is: a window draws such a picture with no more work. It's the card's
own memory: copy it before the card gets more rays.
"""
picture(s::Shot) = numbers(s.picture)

"Wait for the rays that the card is working on now"
settle!(s::Shot) = begin
  s.work === nothing && return s
  work = s.work
  asked = s.asked
  s.work = nothing
  s.asked = nothing
  try wait(work) finally asked === nothing || close!(asked) end
  s.rays += s.coming
  s.coming = 0
  s
end

"Send rays through each pixel until each has had `n` more, a few at a time so that the card stays free for the screen. It waits for the card."
more!(s::Shot, n::Integer; each=8) = begin
  wanted = settle!(s).rays + n
  while advance!(s, wanted; each) settle!(s) end
  s
end

"The picture so far: a number for each pixel, row by row from the top, with red in its lowest 8 bits, then green, blue, and how solid"
pixels(s::Shot) = begin
  t = tools()
  settle!(s)
  numbers(s.resolve_settings)[1] = with(s.settings, done=UInt32(s.rays), samples=UInt32(0), weighted=UInt32(0))
  wait(start!(t.gpu, s.size, resolve_steps(t, s, s.resolve_settings)))
  copy(numbers(s.picture))
end

"Denoise and tone-map `s` into its GPU-only RGBA8 `MTLTexture` on the shared command queue, returning the `MTLTexture` pointer."
resolve_to_texture!(s::Shot; weighted::Bool=false)::Id = begin
  t = tools()
  settle!(s)
  if s.texture == C_NULL
    s.texture = rgba_texture(t.gpu, s.size[1], s.size[2])
  end
  numbers(s.resolve_settings)[1] = with(s.settings, done=UInt32(s.rays), samples=UInt32(0), weighted=UInt32(weighted))
  work = start!(t.gpu, s.size, resolve_steps(t, s, s.resolve_settings); blit=(s.picture, s.texture))
  if shared_queue(t.gpu)
    s.coming = 0
    s.asked = nothing
    s.work = work
  else
    wait(work)
  end
  s.texture
end

"Write the picture so far to `path` as a PNG. The ground is clear but for the part's shadow."
save(path::AbstractString, s::Shot) = save(path, pixels(s), s.size)

"Write the pixels `px`, as `pixels` gives them, of a picture of `size`, to `path` as a PNG"
save(path::AbstractString, px::Vector{UInt32}, size) = begin
  w, h = size
  info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_RGBA_8888, Skia.SK_ALPHA_TYPE_UNPREMUL, Int32(w), Int32(h)))
  image = GC.@preserve info px begin
    data = Skia.sk_data_new_with_copy(pointer(px), UInt64(4w * h))
    made = Skia.sk_image_new_raster_data(info, data, Csize_t(4w))
    Skia.sk_data_unref(data)
    made
  end
  image == C_NULL && error("Skia couldn't make the picture")
  encoded = Skia.sk_encode_png(C_NULL, image, Int32(6))
  Skia.sk_image_unref(image)
  encoded == C_NULL && error("Skia couldn't write the PNG")
  write(path, unsafe_wrap(Array, Ptr{UInt8}(Skia.sk_data_get_data(encoded)), Skia.sk_data_get_size(encoded)))
  Skia.sk_data_unref(encoded)
  path
end

export Part, Shot, Quat, Zoom, NO_ZOOM, orient, frame, angles, turned, lamp_turn, more!, advance!, ready!, aim!, reset!, picture, settle!, pixels, resolve_to_texture!, save, close!, camera, tools, tracer, kelvin, material_finish
