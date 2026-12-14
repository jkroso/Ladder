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

@use "./metal" Card Row Program Solid Work card traces program row numbers clear! triangles start! run! done close!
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
end

"What a surface is made of, as the shader's `Material` has it"
struct Material
  colour::F4   # red, green, blue as amounts of light, and how much a metal
  more::F4     # how rough, how much of a clear coat, how much of the light goes through, how much it bends that light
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
  glass::Bool               # some of it lets light through
  stops::Union{Solid,Nothing}       # then: only the triangles that stop light,
  panes::Union{Solid,Nothing}       # only those that let it through,
  pane_of::Union{Row{UInt32},Nothing}  # and which triangle of the part each of those is, counted from 0
  points::Vector{Float32}   # the corners, for placing the camera
  lo::Vector{Float64}       # the least x, y and z of any corner
  hi::Vector{Float64}       # and the most
end

"The model in the .glb or .gltf file at `path`, on the card"
Part(path::AbstractString; coat=0.0) = Part(model(path); coat)

Part(m::Model; coat=0.0) = begin
  isempty(m.points) && error("The model has no triangles")
  t = tools()
  points = collect(reinterpret(Float32, m.points))
  ways = isempty(m.normals) ? zeros(Float32, length(points)) : collect(reinterpret(Float32, m.normals))
  materials = [Material(four(x.colour, x.metal), (smooth(x), Float32(coat), x.clear, x.bends)) for x in m.materials]
  xyz = reshape(points, 3, :)
  # A ray of light on its way to a lamp is stopped by a solid triangle, and only loses some light at a clear one.
  # The card answers the first question fast, and the second slowly. So the two kinds are kept apart for it.
  clear = findall(i -> m.materials[i].clear > 0, m.made_of)
  corners = reshape(points, 9, :)
  some(kept) = triangles(t.gpu, isempty(kept) ? zeros(Float32, 9) : vec(corners[:, kept]))
  glass = !isempty(clear)
  Part(triangles(t.gpu, points), row(t.gpu, ways), row(t.gpu, UInt32.(m.made_of .- 1)), row(t.gpu, materials),
       glass, glass ? some(setdiff(1:length(m.made_of), clear)) : nothing, glass ? some(clear) : nothing,
       glass ? row(t.gpu, UInt32.(clear .- 1)) : nothing,
       points, Float64.(vec(minimum(xyz, dims=2))), Float64.(vec(maximum(xyz, dims=2))))
end

"""
How rough a material's surface is. SolidCraft gives a see-through body no
roughness of its own, only how solid it is. So the more a body lets through,
the smoother it is: one that's a quarter solid or less is as clear glass, and
one that's half solid is frosted.
"""
smooth(x) = x.clear > 0 ? x.rough * (1 - x.clear)^2 : x.rough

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
  close!(p.solid); close!(p.ways); close!(p.made_of); close!(p.materials)
  p.glass && (close!(p.stops); close!(p.panes); close!(p.pane_of))
  nothing
end

"The middle of a part, and half the length of the box round it"
middle(p::Part) = (p.lo + p.hi) / 2
reach(p::Part) = max(1e-6, norm(p.hi - p.lo) / 2)

# --- the camera ----------------------------------------------------------------------------

"A place `far` from `c`, `turn` round it and `tilt` up, both in radians. At no turn it's in front, which is towards -y."
round_about(c, turn, tilt, far) = c + far * [sin(turn) * cos(tilt), -cos(turn) * cos(tilt), sin(tilt)]

"Half of what the camera sees across, as a slope: this is a 70 mm lens on a 36 mm film, which shows a part with little distortion"
const SLOPE = 18 / 70

"""
Where the camera stands to see all of a part from `turn` round it and `tilt`
up, in degrees, with the part filling the share `fill` of a picture that's
`aspect` times as wide as tall. It gives the eye and the three directions that
the shader wants: ahead, half the picture's width, and half its height.
"""
camera(p::Part, turn, tilt, aspect; fill=0.8) = begin
  c = middle(p)
  ahead = normalize(c - round_about(c, deg2rad(turn), deg2rad(tilt), 1.0))
  right = normalize(cross(ahead, [0.0, 0, 1]))
  up = cross(right, ahead)
  sx, sy = SLOPE * fill, SLOPE / aspect * fill
  corners = reshape(p.points, 3, :)
  skip = max(1, size(corners, 2) ÷ 60_000)
  far = 0.0
  # Stand back until every corner is in the picture, then move sideways until the part is in its middle
  for _ in 1:4
    far, least, most = 0.0, [Inf, Inf], [-Inf, -Inf]
    for i in 1:skip:size(corners, 2)
      q = Float64.(@view corners[:, i]) - c
      x, y, z = dot(q, right), dot(q, up), dot(q, ahead)
      far = max(far, abs(x) / sx - z, abs(y) / sy - z)
    end
    for i in 1:skip:size(corners, 2)
      q = Float64.(@view corners[:, i]) - c
      x, y, z = dot(q, right) / (far + dot(q, ahead)), dot(q, up) / (far + dot(q, ahead)), 0.0
      least .= min.(least, (x, y)); most .= max.(most, (x, y))
    end
    c += right * (least[1] + most[1]) / 2 * far + up * (least[2] + most[2]) / 2 * far
  end
  (eye=c - ahead * far, ahead=ahead, right=right * SLOPE, up=up * (SLOPE / aspect), far=far, at=c)
end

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
lamp(c, r, turn, box) = begin
  at = round_about(c, deg2rad(turn + box.turn), deg2rad(box.tilt), r * box.far)
  facing = normalize(c - at)
  side = cross(facing, [0.0, 0, 1])
  across = (norm(side) < 1e-6 ? [1.0, 0, 0] : normalize(side)) * (r * box.wide / 2)
  down = normalize(cross(facing, across)) * (r * box.tall / 2)
  Lamp(four(at), four(across), four(down), four(box.light, box.casts))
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
end

"""
A picture of `part` from `view`, which is how far round the part the camera is
and how far up, in degrees. `size` is in pixels. `ground` is the colour of
what the part stands on, as amounts of light: the part is lit a little from
below by it. `bevel` is how round the edges are, as a share of the part's
reach, and `edge` is the most that can be, in the model's units (metres).
"""
Shot(part::Part; view=(-35.0, 22.0), size=(1600, 1067), ground=(0.8, 0.8, 0.8), exposure=1.0, shadow=0.85,
     bevel=0.008, edge=0.0006, bounces=6, probes=4) = begin
  t = tools()
  w, h = size
  cam, c, r = camera(part, view[1], view[2], w / h), middle(part), reach(part)
  lamps = [lamp(c, r, view[1], box) for box in SOFTBOXES]
  settings = Uniforms(four(cam.eye), four(cam.right), four(cam.up), four(cam.ahead),
                      four(ground, part.lo[3]), four((0.36, 0.37, 0.39)), four((0.17, 0.17, 0.18)),
                      w, h, 0, 0, length(lamps), part.glass ? max(bounces, GLASS_BOUNCES) : bounces, probes, part.glass,
                      min(edge, bevel * r), 2e-5 * r, exposure, shadow)
  Shot(part, (w, h), settings, row(t.gpu, lamps), row(t.gpu, Float32, 4w * h), row(t.gpu, Float32, 4w * h), row(t.gpu, UInt32, w * h), 0, 0, nothing, nothing)
end

close!(s::Shot) = (settle!(s); close!(s.lamps); close!(s.light); close!(s.floor); close!(s.picture); nothing)

"The settings with some of them changed"
with(u::Uniforms; changes...) = Uniforms((get(changes, f, getfield(u, f)) for f in fieldnames(Uniforms))...)

"""
Give the card the next few rays of `s`, when it's free and each pixel has had
fewer than `wanted`. It doesn't wait for the card, so a window can call it in
every frame and draw meanwhile. It gives true while there's more to come.
"""
advance!(s::Shot, wanted::Integer; each=8) = begin
  if s.work !== nothing
    done(s.work) || return true
    close!(s.work); close!(s.asked)
    s.work = nothing
    s.rays += s.coming
  end
  s.rays >= wanted && return false
  t = tools()
  s.coming = min(wanted - s.rays, each)
  s.asked = row(t.gpu, [with(s.settings, done=UInt32(s.rays), samples=UInt32(s.coming))])
  p = s.part
  rows = Any[s.asked, s.light, s.floor, p.solid.points, p.ways, p.made_of, p.materials, s.lamps, p.solid]
  p.glass && push!(rows, p.stops, p.panes, p.pane_of)
  s.work = start!(t.gpu, tracer(t, p), s.size, rows)
  true
end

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
  settings = row(t.gpu, [with(s.settings, done=UInt32(s.rays))])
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

export Part, Shot, more!, advance!, settle!, pixels, save, close!, camera, tools
