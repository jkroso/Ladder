# A 3D part of a Video. Coordinates are (right, up, towards the viewer).
# The CAD tracer uses Z up, so convert at the boundary.
@use "github.com/jkroso/Prospects.jl" @def
@use "../cad/trace" => Trace
@use "../cad/trace" four
@use "./metal_surface" => MetalSurface
@use "github.com/jkroso/MiniFB.jl/skia" => MiniFBSkia
@use "github.com/jkroso/UI.jl" Box width height GrowType SemanticUI ConcreteRect describe draw
@use "github.com/jkroso/UI.jl/Interface/objc" with_pool
@use GeometryBasics: Vec
@use Random: Xoshiro
@use LinearAlgebra: cross, dot, norm, normalize
@use Skia

export Scene, Camera, Material, Lathe, Fur, Floor, AreaLight

const Point = NTuple{3,Float64}
world((x,y,z)) = Vec{3,Float64}(x, -z, y)

"Vertical field of view in degrees. A nonzero lens radius focuses on the plane through focus."
struct Camera
  position::Point
  target::Point
  fov::Float64
  lens::Float64
  focus::Float64
end
Camera(; position, target=(0,0,0), fov=30, lens=0, focus=target) = begin
  0 < fov < 180 || throw(ArgumentError("fov must be between 0 and 180 degrees"))
  forward, _, _ = basis(position, target)
  distance = dot(world(focus) - world(position), forward)
  distance > 0 && lens >= 0 || throw(ArgumentError("Focus in front of the camera with a nonnegative lens radius"))
  Camera(position, target, fov, lens, distance)
end

"Opaque surface with a linear RGB colour and a clear coat over the base finish."
Material(colour; roughness=0.4, metal=0, coat=0) = begin
  all(x -> 0 <= x <= 1, (colour..., roughness, metal, coat)) ||
    throw(ArgumentError("Material components must lie between 0 and 1"))
  Trace.Material(four(colour, metal), (roughness, coat, 0, 1.5), four((0,0,0)))
end

abstract type Shape end

"Turn (radius, height) pairs around the vertical axis, travelling up the outside and down the inside."
struct Lathe <: Shape
  profile::Tuple
  material::Trace.Material
  segments::Int
end
Lathe(profile; material, segments=144) = begin
  points = Tuple((Float64(r), Float64(h)) for (r,h) in profile)
  length(points) >= 2 && segments >= 3 || throw(ArgumentError("A lathe needs two points and at least three segments"))
  all(p -> p[1] >= 0 && all(isfinite, p), points) || throw(ArgumentError("Invalid lathe profile"))
  any(p -> p[1] > 0, points) || throw(ArgumentError("The profile lies on the axis"))
  Lathe(points, material, segments)
end

"A lock of tapered hairs per guide. Each guide gives the root, halfway point and tip in scene coordinates."
struct Fur <: Shape
  guides::Vector{NTuple{3,Point}}
  material::Trace.Material
  strands::Int
  spread::Float64
  clump::Float64
  frizz::Float64
  taper::Float64
  seed::UInt32
end

function Fur(guide, count::Integer; material, radius, spread, strands=8, clump=0.36, frizz=0.11, taper=0.32, seed=71)
  count > 0 && strands > 0 && 0 < Float32(radius) < Inf && 0 <= spread < Inf ||
    throw(ArgumentError("Use positive guide and strand counts, a positive radius and a nonnegative spread"))
  all(x -> 0 <= x <= 1, (clump,frizz,taper)) || throw(ArgumentError("Clump, frizz and taper must be between 0 and 1"))
  guides = NTuple{3,Point}[guide(i) for i in 1:count]
  for (a,b,c) in guides
    all(isfinite, (a...,b...,c...)) && a != b && b != c && a != c || throw(ArgumentError("Invalid fur guide"))
  end
  # For opaque fibres the tracer uses the refraction slot for the negative strand radius.
  fibre = Trace.Material(material.colour, Base.setindex(material.more, -Float32(radius), 4), material.glow)
  Fur(guides, fibre, strands, spread, clump, frizz, taper, seed)
end

"A floor centred at the origin. A positive sweep radius curves the back edge up into a studio backdrop."
struct Floor <: Shape
  material::Trace.Material
  width::Float64
  depth::Float64
  sweep::Float64
end
Floor(; material, width=60, depth=width, sweep=0) = begin
  width > 0 && 0 <= sweep < depth/2 || throw(ArgumentError("Use a positive floor size and a sweep radius that fits on the floor"))
  Floor(material, width, depth, sweep)
end

"A rectangular light facing target. Power is total RGB flux across its face."
AreaLight(position; width, height=width, target=(0,0,0), power=(100,100,100)) = begin
  width > 0 && height > 0 || throw(ArgumentError("Light dimensions must be positive"))
  _, across, vertical = basis(position, target)
  Trace.Lamp(four(world(position)), four(across * (width/2)), four(-vertical * (height/2)),
             four(power ./ (π * width * height), 1))
end

basis(position, target) = begin
  direction = world(target) - world(position)
  norm(direction) > 0 || throw(ArgumentError("Position and target must be different"))
  forward = normalize(direction)
  up = abs(forward[3]) > 0.999999 ? Vec(0.,1.,0.) : Vec(0.,0.,1.)
  right = normalize(cross(forward, up))
  forward, right, cross(right, forward)
end

@def mutable struct Scene <: SemanticUI
  camera::Camera
  shapes::Tuple
  lights::Tuple
  samples::Int
  exposure::Float64
  bounces::Int
  environment::Union{Nothing,Point}
  seed::UInt32
end
Scene(camera::Camera, parts::Union{Shape,Trace.Lamp}...; samples=16, exposure=1, bounces=5, environment=nothing, seed=0) = begin
  shapes = filter(p -> p isa Shape, parts)
  lights = filter(p -> p isa Trace.Lamp, parts)
  isempty(shapes) && throw(ArgumentError("A scene needs a surface"))
  isempty(lights) && throw(ArgumentError("A scene needs an area light"))
  samples > 0 || throw(ArgumentError("Use at least one sample per pixel"))
  bounces >= 0 || throw(ArgumentError("Use a nonnegative bounce count"))
  environment === nothing || all(x -> isfinite(x) && x >= 0, environment) || throw(ArgumentError("Invalid environment colour"))
  Scene(; camera, shapes, lights, samples, exposure, bounces, environment, seed=UInt32(seed))
end

# Each vertex carries its own normal, so the highlights cross triangle edges smoothly.
function mesh!(points, normals, shape::Lathe)
  profile = collect(shape.profile)
  tangent(i) = normalize(Vec(profile[i+1]...) - Vec(profile[i]...))
  changes = [tangent(i) for i in 1:length(profile)-1]
  all(t -> all(isfinite,t), changes) || throw(ArgumentError("Repeated point in lathe profile"))
  slopes = [normalize(changes[max(1,i-1)] + changes[min(i,end)]) for i in eachindex(profile)]
  all(t -> all(isfinite,t), slopes) || throw(ArgumentError("Lathe profile doubles back on itself"))
  function vertex(i, j)
    r, h = profile[i]
    dr, dh = slopes[i]
    s, c = sincospi(2j / shape.segments)
    push!(points, r*s, -r*c, h)
    push!(normals, dh*s, -dh*c, -dr)
  end
  for i in eachindex(changes), j in 0:shape.segments-1
    if profile[i][1] > 0
      vertex(i,j); vertex(i,j+1); vertex(i+1,j)
    end
    if profile[i+1][1] > 0
      vertex(i+1,j); vertex(i,j+1); vertex(i+1,j+1)
    end
  end
end

function mesh!(points, normals, fur::Fur)
  rng = Xoshiro(fur.seed)
  radius = -fur.material.more[4]
  # Four spans of a quadratic through the guide points, with smooth normals
  # around each four-sided tube. Adjacent spans share the exact same ring.
  size = length(points) + length(fur.guides) * fur.strands * 4 * 4 * 2 * 9
  sizehint!(points, size)
  sizehint!(normals, size)
  function vertex(p, n)
    for i in 1:3
      push!(points, p[i])
      push!(normals, n[i])
    end
  end
  for guide in fur.guides
    a,b,c = world.(guide)
    axis = normalize(c-a)
    u = normalize(cross(axis, abs(axis[3]) < 0.9 ? Vec(0.,0.,1.) : Vec(1.,0.,0.)))
    v = cross(axis,u)
    for j in 1:fur.strands
      angle = 2π * rand(rng)
      offset = fur.spread * sqrt(rand(rng)) * (cos(angle)*u + sin(angle)*v)
      curl = fur.frizz * fur.spread * ((2rand(rng)-1)*u + (2rand(rng)-1)*v)
      bend = b - (a+c)/2 + curl
      width = radius * (0.74 + 0.36rand(rng))
      length_scale = 0.90 + 0.12rand(rng)
      function ring(fraction)
        t = fraction * length_scale
        centre = (1-t)*a + t*c + 4t*(1-t)*bend + (1-t*fur.clump)*offset
        direction = c-a + 4(1-2t)*bend - fur.clump*offset
        along = norm(direction) > 0 ? normalize(direction) : axis
        across = abs(dot(v,along)) < 0.999 ? v : u
        side = normalize(cross(across,along))
        up = cross(along,side)
        taper = fur.taper == 0 ? 0.0 : max(0.0, 1 - (1-fraction)/fur.taper)
        centre, width*(1-0.9taper), (side,up,-side,-up)
      end
      p,r,around = ring(0.)
      for k in 1:4
        q,s,next = ring(k/4)
        for i in 1:4
          h = mod1(i+1,4)
          vertex(p+r*around[i], around[i])
          vertex(p+r*around[h], around[h])
          vertex(q+s*next[i], next[i])
          vertex(q+s*next[h], next[h])
          vertex(q+s*next[i], next[i])
          vertex(p+r*around[h], around[h])
        end
        p,r,around = q,s,next
      end
    end
  end
end

function mesh!(points, normals, floor::Floor)
  w, r, bend = floor.width / 2, floor.depth / 2, floor.sweep
  rows = [(-r,0.,0.,1.), (r-bend,0.,0.,1.)]
  if bend > 0
    for i in 1:24
      s, c = sincospi(i/48)
      push!(rows, (r-bend+bend*s, bend*(1-c), -s, c))
    end
    push!(rows, (r,r,-1.,0.))
  end
  for (a,b) in zip(rows, Iterators.drop(rows,1))
    for (x, (y,z,ny,nz)) in ((-w,a),(w,a),(w,b),(-w,a),(w,b),(-w,b))
      push!(points, x,y,z)
      push!(normals, 0,ny,nz)
    end
  end
end

function model(shapes)
  points, normals, indices = Float32[], Float32[], Int32[]
  for (i, shape) in enumerate(shapes)
    mesh!(points, normals, shape)
    append!(indices, fill(Int32(i), length(points) ÷ 9 - length(indices)))
  end
  isempty(indices) && throw(ArgumentError("The scene has no triangles"))
  xyz = reshape(points, 3, :)
  lo, hi = vec(minimum(xyz, dims=2)), vec(maximum(xyz, dims=2))
  Trace.Part(points, normals, indices, [s.material for s in shapes], lo, hi)
end

function scene_settings(scene, w, h)
  cam = scene.camera
  forward, right, up = basis(cam.position, cam.target)
  half = tand(cam.fov / 2)
  sky = something(scene.environment, (0.032,0.038,0.043))
  # Keep the CAD shadow catcher below the actual floor.
  Trace.Uniforms(four(world(cam.position), cam.lens), four(right * (half*w/h)), four(up * half),
    four(forward, cam.focus), four((0,0,0), -Inf32), four(sky,2), four(sky,scene.environment !== nothing),
    w,h, 0,0, length(scene.lights), scene.bounces,0,0, 0, 0.00005, scene.exposure, 0,scene.seed,0,0,0)
end

# A moving camera uses the same triangles and GPU shot buffers throughout. Keep
# the last model, shot, and picture so a paused player needs no more rays or GPU work.
const drawing = ReentrantLock()
const previous = Ref{Union{Nothing,Tuple{Tuple,Trace.Part}}}(nothing)
const previous_shot = Ref{Union{Nothing,Tuple{Trace.Part,Int,Int,Trace.Shot}}}(nothing)
const last_shot_key = Ref{Any}(nothing)
const last_resolved_key = Ref{Any}(nothing)
const last_picture = Ref{Union{Nothing,Tuple{Tuple,Vector{UInt32}}}}(nothing)

function __init__()
  previous[] = nothing
  previous_shot[] = nothing
  last_shot_key[] = nothing
  last_resolved_key[] = nothing
  last_picture[] = nothing
  nothing
end

scene_key(scene, w, h, samples) =
  (scene.camera, scene.shapes, scene.lights, scene.exposure, scene.bounces, scene.environment, scene.seed, w, h, samples)

function trace_shot!(scene, w, h, samples)
  key = scene_key(scene, w, h, samples)
  if previous[] === nothing || first(previous[]) != scene.shapes
    part = model(scene.shapes)
    if previous_shot[] !== nothing
      Trace.close!(previous_shot[][4])
      previous_shot[] = nothing
      last_shot_key[] = nothing
      last_resolved_key[] = nothing
    end
    previous[] === nothing || Trace.close!(last(previous[]))
    previous[] = (scene.shapes, part)
  end
  part = last(previous[])
  cached = previous_shot[]
  if cached !== nothing && cached[1] === part && cached[2] == w && cached[3] == h && last_shot_key[] == key
    return cached[4], key
  end
  settings = scene_settings(scene, w, h)
  lamps = collect(scene.lights)
  shot = if cached !== nothing && cached[1] === part && cached[2] == w && cached[3] == h
    Trace.reset!(cached[4], settings, lamps)
  else
    if cached !== nothing
      Trace.close!(cached[4])
      previous_shot[] = nothing
    end
    s = Trace.Shot(part, settings, lamps, 0.0)
    previous_shot[] = (part, w, h, s)
    s
  end
  last_shot_key[] = nothing
  last_resolved_key[] = nothing
  Trace.more!(shot, samples)
  last_shot_key[] = key
  shot, key
end

picture(scene, w, h, samples) = lock(drawing) do
  key = scene_key(scene, w, h, samples)
  last_picture[] !== nothing && first(last_picture[]) == key && return last(last_picture[])
  shot, _ = trace_shot!(scene, w, h, samples)
  px = Trace.pixels(shot)
  last_picture[] = (key, px)
  px
end

const preview = Base.ScopedValues.ScopedValue(false)
describe(::Scene) = Box(width(grow=GrowType.Grow), height(grow=GrowType.Grow))
num(x) = Float32(x isa Real ? x : x.value)

function draw_image(ctx, image, x, y, wide, high, w, h)
  paint = Skia.sk_paint_new()
  try
    from = Ref(Skia.sk_rect_t(0,0,w,h))
    to = Ref(Skia.sk_rect_t(x,y,x+wide,y+high))
    sampling = Ref(Skia.sk_sampling_options_t(0, false, Skia.sk_cubic_resampler_t(0,0), Skia.SK_FILTER_MODE_LINEAR, Skia.SK_MIPMAP_MODE_NONE))
    Skia.sk_canvas_draw_image_rect(ctx, image, from, to, sampling, paint, Skia.SRC_RECT_CONSTRAINT_FAST)
  finally
    Skia.sk_paint_delete(paint)
    Skia.sk_image_unref(image)
  end
end

function draw_metal(ctx, x, y, wide, high, scene, w, h, nsamples)
  mctx = MetalSurface.active_context[]
  use_export = mctx != C_NULL && ctx == MetalSurface.active_canvas[]
  gctx = use_export ? Ptr{Skia.gr_direct_context_t}(C_NULL) : MiniFBSkia.current_gpu_ctx[]
  use_window = if !use_export && gctx != C_NULL && MiniFBSkia.is_metal_context(gctx)
    surf = Skia.sk_canvas_get_surface(ctx)
    surf != C_NULL && any(g -> g.backend === :metal && g.context == gctx && (g.surface == surf || g.retained == surf),
                          values(MiniFBSkia.gpus))
  else
    false
  end
  (use_export || use_window) || return false
  Trace.shared_queue(Trace.tools().gpu) || return false
  active_ctx = use_export ? mctx : gctx
  lock(drawing) do
    shot, key = trace_shot!(scene, w, h, nsamples)
    tex = if shot.texture != C_NULL && last_resolved_key[] == key
      shot.texture
    else
      t = Trace.resolve_to_texture!(shot; weighted=true)
      last_resolved_key[] = key
      t
    end
    image = use_export ?
      MetalSurface.wrap_texture(mctx, tex, w, h; srgb=false, is_bgra=false) :
      MiniFBSkia.wrap_metal_texture(gctx, tex, w, h; srgb=false, is_bgra=false)
    image == C_NULL && return false
    draw_image(ctx, image, x, y, wide, high, w, h)
    # Flush & submit asynchronously on the shared FIFO queue before releasing the lock
    # so another Scene sharing shot.texture in the same frame cannot overwrite it first.
    with_pool() do
      Skia.gr_direct_context_flush_and_submit(active_ctx, false)
    end
    true
  end
end

function draw(ctx, size, ui::ConcreteRect, scene::Scene)
  x, y, wide, high = num(ui.left), num(ui.top), num(ui.width), num(ui.height)
  wide > 0 && high > 0 || return
  matrix = Ref(Skia.sk_matrix_t(1,0,0,0,1,0,0,0,1))
  Skia.sk_canvas_get_total_matrix(ctx, matrix)
  scale = abs(matrix[].scaleX)
  preview[] && (scale = min(scale, 480/wide))
  w, h = max(1, round(Int, wide*scale)), max(1, round(Int, high*scale))
  nsamples = preview[] ? min(2, scene.samples) : scene.samples
  draw_metal(ctx, x, y, wide, high, scene, w, h, nsamples) && return
  pixels = picture(scene, w, h, nsamples)
  info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_RGBA_8888, Skia.SK_ALPHA_TYPE_UNPREMUL, Int32(w), Int32(h)))
  data = GC.@preserve pixels Skia.sk_data_new_with_copy(pointer(pixels), UInt64(4w*h))
  image = Skia.sk_image_new_raster_data(info, data, Csize_t(4w))
  Skia.sk_data_unref(data)
  image == C_NULL && error("Skia couldn't make the scene image")
  draw_image(ctx, image, x, y, wide, high, w, h)
end
