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

@use "./metal" Card Row Program Solid Work card traces program row numbers clear! triangles start! run! done took close!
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
  zenith::F4
  horizon::F4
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
  more::F4     # how rough, how much of a clear coat, how much of the light goes through, how much it bends that light
  glow::F4     # red, green, blue light that the surface gives off itself, and in w how densely a clear body scatters light inside
end

"One triangle of the part that gives off light, as the shader's `Emitter` has it"
struct Emitter
  triangle::UInt32
  cdf::Float32
  power::Float32
  spare::UInt32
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
  resolve::Program
end

"The shader's source with the code for clear bodies in it, or left out, which is faster"
source(glass::Bool) = "#define GLASS $(Int(glass))\n" * SHADER

const TOOLS = Ref{Union{Tools,Nothing}}(nothing)
const MAKING = ReentrantLock()

"The card and the compiled shader. The first call compiles it, which takes about a second."
tools() = lock(MAKING) do
  TOOLS[] === nothing || return TOOLS[]
  Sys.isapple() || error("Ladder's ray tracer needs a Mac")
  gpu = card()
  traces(gpu) || error("This Mac's graphics card can't trace rays")
  TOOLS[] = Tools(gpu, program(gpu, source(false), "trace"), nothing, program(gpu, source(false), "resolve"))
end

"A model on the card, ready for pictures of it"
struct Part
  solid::Solid
  ways::Row{Float32}
  made_of::Row{UInt32}
  materials::Row{Material}
  emitters::Row{Emitter}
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
normalised to unit perceptual luminance so brightness scales predictably.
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
  r = max(0.0,  3.2406 * X - 1.5372 * Y - 0.4986 * Z)
  g = max(0.0, -0.9689 * X + 1.8758 * Y + 0.0415 * Z)
  b = max(0.0,  0.0557 * X - 0.2040 * Y + 1.0570 * Z)
  lum = max(1e-6, 0.2126 * r + 0.7152 * g + 0.0722 * b)
  (Float32(r / lum), Float32(g / lum), Float32(b / lum))
end

"The model in the .glb or .gltf file at `path`, on the card"
Part(path::AbstractString; coat=0.0, lights=()) = Part(model(path); coat, lights)

Part(m::Model; coat=0.0, lights=()) = begin
  isempty(m.points) && error("The model has no triangles")
  t = tools()
  points = collect(reinterpret(Float32, m.points))
  ways = isempty(m.normals) ? zeros(Float32, length(points)) : collect(reinterpret(Float32, m.normals))
  xyz = reshape(points, 3, :)
  lo, hi = Float64.(vec(minimum(xyz, dims=2))), Float64.(vec(maximum(xyz, dims=2)))
  r = max(1e-6, norm(hi - lo) / 2)
  materials = [Material(four(x.colour, x.metal), (smooth(x), Float32(coat), x.clear, x.bends),
                        four(x.glow, opal_scatter(x, r))) for x in m.materials]
  made_of = copy(m.made_of)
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
          base = materials[mi]
          push!(materials, Material(base.colour, base.more, four(g, base.glow[4])))
          Int32(length(materials))
        end
        made_of[ti] = new_mi
      end
    end
  end
  # Build power-weighted CDF of triangles that give off light, for direct sampling in the shader
  emit_list = Emitter[]
  emit_power = 0.0
  for ti in eachindex(made_of)
    gl = materials[made_of[ti]].glow
    lum = 0.2126 * gl[1] + 0.7152 * gl[2] + 0.0722 * gl[3]
    lum > 0 || continue
    o = 9 * (ti - 1)
    ax, ay, az = points[o+1], points[o+2], points[o+3]
    bx, by, bz = points[o+4] - ax, points[o+5] - ay, points[o+6] - az
    cx, cy, cz = points[o+7] - ax, points[o+8] - ay, points[o+9] - az
    area = 0.5 * sqrt((by * cz - bz * cy)^2 + (bz * cx - bx * cz)^2 + (bx * cy - by * cx)^2)
    pw = area * lum
    pw > 0 || continue
    emit_power += pw
    push!(emit_list, Emitter(UInt32(ti - 1), Float32(emit_power), Float32(pw), UInt32(0)))
  end
  emit_count = UInt32(length(emit_list))
  if emit_count > 0
    for i in eachindex(emit_list)
      e = emit_list[i]
      emit_list[i] = Emitter(e.triangle, i == length(emit_list) ? 1f0 : Float32(e.cdf / emit_power), e.power, UInt32(0))
    end
  else
    push!(emit_list, Emitter(UInt32(0), 1f0, 0f0, UInt32(0)))
  end
  # A ray of light on its way to a lamp is stopped by a solid triangle, and only loses some light at a clear one.
  # The card answers the first question fast, and the second slowly. So the two kinds are kept apart for it.
  clear = findall(i -> materials[i].more[3] > 0, made_of)
  corners = reshape(points, 9, :)
  some(kept) = triangles(t.gpu, isempty(kept) ? zeros(Float32, 9) : vec(corners[:, kept]))
  glass = !isempty(clear)
  Part(triangles(t.gpu, points), row(t.gpu, ways), row(t.gpu, UInt32.(made_of .- 1)), row(t.gpu, materials),
       row(t.gpu, emit_list), emit_count, Float32(emit_power),
       glass, glass ? some(setdiff(1:length(made_of), clear)) : nothing, glass ? some(clear) : nothing,
       glass ? row(t.gpu, UInt32.(clear .- 1)) : nothing,
       outside(points), lo, hi)
end

"""
How densely a frosted or milky body scatters light inside it (in 1 / model unit).
A body that's a quarter solid or less (`clear >= 0.75`) is clear glass with no
internal scattering; one that's half solid scatters softly like opal polycarbonate.
"""
opal_scatter(x, r) = (0 < x.clear < 0.75f0) ? Float32(clamp((0.75 - x.clear) / 0.5, 0.0, 1.0) * 200.0 / r) : 0f0

"""
How rough a material's surface is. SolidCraft gives a see-through body no
roughness of its own, only how solid it is. So the more a body lets through,
the smoother it is: one that's a quarter solid or less is as clear glass, and
one that's half solid is frosted.
"""
smooth(x) = x.clear > 0 ? (x.clear < 0.75f0 ? max(x.rough * (1 - x.clear)^2, 0.25f0 * (0.75f0 - x.clear) / 0.25f0) : x.rough * (1 - x.clear)^2) : x.rough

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
  close!(p.solid); close!(p.ways); close!(p.made_of); close!(p.materials); close!(p.emitters)
  p.glass && (close!(p.stops); close!(p.panes); close!(p.pane_of))
  nothing
end

"The middle of a part, and half the length of the box round it"
middle(p::Part) = (p.lo + p.hi) / 2
reach(p::Part) = max(1e-6, norm(p.hi - p.lo) / 2)

# --- the camera ----------------------------------------------------------------------------

const Quat = NTuple{4,Float64}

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

"Half of what the camera sees across, as a slope: this is a 70 mm lens on a 36 mm film, which shows a part with little distortion"
const SLOPE = 18 / 70

"""
Where the camera stands to see all of a part from orientation `q` (or `turn`,
`tilt`, and optional `roll` in degrees), with the part filling the share `fill`
of a picture that's `aspect` times as wide as tall. It gives the eye and the
three directions that the shader wants: ahead, half the picture's width, and
half its height.
"""
camera(p::Part, q::Quat, aspect; fill=0.8) = begin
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
  (eye=c - ahead * far, ahead=ahead, right=right * SLOPE, up=up * (SLOPE / aspect), far=far, at=c)
end
camera(p::Part, turn::Real, tilt::Real, aspect; fill=0.8) = camera(p, orient(turn, tilt), aspect; fill)
camera(p::Part, turn::Real, tilt::Real, roll::Real, aspect; fill=0.8) = camera(p, orient(turn, tilt, roll), aspect; fill)

# --- the studio ----------------------------------------------------------------------------

"""
The softboxes: for each, how far round from the camera it is and how far up,
in degrees, how far from the part and how wide and tall, in units of the
part's reach, how bright, and how much of the shadow on the page is its.
"""
const SOFTBOXES = (
  (turn=-40.0, tilt=50.0, far=4.6, wide=3.4, tall=2.6, light=(5.2, 5.1, 4.9), casts=1.0),   # key: the main light, a little warm
  (turn=75.0, tilt=16.0, far=4.2, wide=4.2, tall=3.2, light=(0.45, 0.48, 0.54), casts=0.0), # fill: dim and a little cool
  (turn=-158.0, tilt=24.0, far=4.4, wide=2.0, tall=3.2, light=(6.5, 6.5, 6.8), casts=0.0),  # rim: from behind, along the edges
  (turn=10.0, tilt=86.0, far=4.0, wide=5.0, tall=5.0, light=(0.5, 0.5, 0.5), casts=0.0),    # top: a broad sheen on flat faces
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
  picture::Row{UInt32}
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
and how far up, in degrees. `size` is in pixels. `ground` is the colour of
what the part stands on, as amounts of light: the part is lit a little from
below by it. `bevel` is how round the edges are, as a share of the part's
reach, and `edge` is the most that can be, in the model's units (metres).
`studio` scales the studio's lamps and walls; when omitted it dims automatically
for parts with glowing surfaces.
"""
Shot(part::Part; view=(-35.0, 22.0), size=(1600, 1067), ground=(0.8, 0.8, 0.8), exposure=1.0, shadow=0.85,
     bevel=0.008, edge=0.0006, bounces=6, probes=4, studio=nothing) = begin
  t = tools()
  w, h = size
  q = orient(view)
  st = Float64(studio === nothing ? (part.emit_count > 0 ? 0.6 : 1.0) : max(0.0, studio))
  cam, c, r, lt = camera(part, q, w / h), middle(part), reach(part), lamp_turn(q)
  lamps = [lamp(c, r, lt, box, st) for box in SOFTBOXES]
  settings = Uniforms(four(cam.eye), four(cam.right), four(cam.up), four(cam.ahead),
                      four(ground, part.lo[3]), four((0.36, 0.37, 0.39) .* st), four((0.17, 0.17, 0.18) .* st),
                      w, h, 0, 0, length(lamps), part.glass ? max(bounces, GLASS_BOUNCES) : bounces, probes, part.glass,
                      min(edge, bevel * r), 2e-5 * r, exposure, shadow, 0, 0, part.emit_count, part.emit_power)
  Shot(part, (w, h), settings, row(t.gpu, lamps), row(t.gpu, Float32, 4w * h), row(t.gpu, Float32, 4w * h), row(t.gpu, UInt32, w * h), 0, 0, nothing, nothing, 0.0, 0, st)
end

"""
Turn the camera of `s` to `view` and start its picture again. The lamps turn
with the camera. `salt` gives the rays other random numbers, so that the
grain of one picture isn't the grain of the next. It waits for rays that the
card is working on.
"""
aim!(s::Shot, view; salt=0) = begin
  settle!(s)
  p, (w, h) = s.part, s.size
  q = orient(view)
  cam, c, r, lt = camera(p, q, w / h), middle(p), reach(p), lamp_turn(q)
  lamps = numbers(s.lamps)
  for (i, box) in enumerate(SOFTBOXES)
    lamps[i] = lamp(c, r, lt, box, s.studio)
  end
  s.settings = with(s.settings, eye=four(cam.eye), right=four(cam.right), up=four(cam.up), forward=four(cam.ahead), salt=UInt32(salt))
  s.rays = 0
  s
end

close!(s::Shot) = (settle!(s); close!(s.lamps); close!(s.light); close!(s.floor); close!(s.picture); nothing)

"The settings with some of them changed"
with(u::Uniforms; changes...) = Uniforms((get(changes, f, getfield(u, f)) for f in fieldnames(Uniforms))...)

"""
True when the card has finished the rays that it was given for `s`, or was
given none. It doesn't wait for the card.
"""
ready!(s::Shot) = begin
  s.work === nothing && return true
  done(s.work) || return false
  s.spent, s.last = took(s.work), s.coming
  close!(s.work); close!(s.asked)
  s.work = nothing
  s.rays += s.coming
  true
end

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
  rows = Any[s.asked, s.light, s.floor, p.solid.points, p.ways, p.made_of, p.materials, s.lamps, p.solid, p.emitters]
  p.glass && push!(rows, p.stops, p.panes, p.pane_of)
  steps = Any[(tracer(t, p), rows)]
  show && push!(steps, (t.resolve, Any[s.asked, s.light, s.floor, s.picture]))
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
  s.work = nothing
  try wait(work) finally close!(s.asked) end
  s.rays += s.coming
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
  settings = row(t.gpu, [with(s.settings, done=UInt32(s.rays), samples=UInt32(0), weighted=UInt32(0))])
  run!(t.gpu, t.resolve, s.size, [settings, s.light, s.floor, s.picture])
  close!(settings)
  copy(numbers(s.picture))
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

export Part, Shot, Quat, orient, frame, angles, turned, lamp_turn, more!, advance!, ready!, aim!, picture, settle!, pixels, save, close!, camera, tools, tracer, kelvin
