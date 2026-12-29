# Parts for maths in a video: a plane with axes, graphs, arrows, dots and labels
#
# A Plane is a part that the layout places, like a Box. It has numbers across
# and up, and the parts inside it are drawn by those numbers:
#
#     Plane(x=(-1, 7), y=(-1.4, 1.4), width=520px,
#       Axes(x_name=raw"\theta"),
#       Graph(sin, to=4.2, colour=:blue),
#       Dot((4.2, sin(4.2))))
#
# A plane with a width and no height is as tall as makes 1 as long up as
# across. The parts are Axes, Grid, Graph, Curve, Area, Bars, Line, Arrow, Dot,
# Circle, Polygon and Label. Most take `draw` or `show`, from 0 to 1: how
# much of the part is drawn, or how much it shows. A step of a video gives that
# number, so each part is drawn in as the video plays. A colour is one of the
# names of `COLOURS`, like :blue, or any colour.
#
# `Maths(raw"y = \sin\theta", size=44px)` is a formula as a part of its own,
# for a Row or a Column. A Label with `tex` sets a formula at a point of a
# plane. Ladder's own maths sets both: see blocks/math.jl.

@use Skia
@use Random: Xoshiro
@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl/skia" sk_color
@use "github.com/jkroso/Font.jl" ["units" px]
@use "github.com/jkroso/UI.jl/Interface/fonts" skia_font
@use "github.com/jkroso/UI.jl" Box width height SemanticUI ConcreteRect describe draw
@use Colors: Colorant, RGBA, red, green, blue, alpha, @colorant_str
@use "../blocks/math" => TeX

export Plane, RadialGradient, Axes, Grid, Graph, Curve, Area, Bars, Line, Arrow, Dot, Circle, Polygon, Label, Maths, COLOURS, riemann, shade

"The colours that a part can name. They're made for a dark stage."
const COLOURS = Dict{Symbol,Colorant}(
  :background => colorant"#0c0d10", :white => colorant"#ffffff", :grey => colorant"#888888", :faint => colorant"#444444",
  :blue => colorant"#58C4DD", :deep_blue => colorant"#29ABCA", :teal => colorant"#5CD0B3", :green => colorant"#83C167",
  :yellow => colorant"#FFFF00", :gold => colorant"#F0AC5F", :red => colorant"#FC6255", :maroon => colorant"#C55F73",
  :purple => colorant"#9A72AC", :pink => colorant"#D147BD", :brown => colorant"#CD853F")

"The colour that `c` means: a name of `COLOURS`, a colour as text like \"#58C4DD\", or a colour as it is. `opacity` makes it fainter."
shade(c::Symbol, opacity::Real=1) = shade(get(() -> error("No colour is called $c. The names are $(join(sort!(collect(keys(COLOURS))), ", "))."), COLOURS, c), opacity)
shade(c::AbstractString, opacity::Real=1) = shade(parse(Colorant, c), opacity)
shade(c::Colorant, opacity::Real=1) = RGBA{Float64}(red(c), green(c), blue(c), alpha(c) * clamp(opacity, 0, 1))

num(x) = Float64(x isa Real ? x : x.value)

# --- the plane ---------------------------------------------------------------------------

"A part with numbers across and up, which draws the parts in it by those numbers: see the top of this file"
@def mutable struct Plane <: SemanticUI
  x::Tuple{Float64,Float64} = (-1.0, 1.0)
  y::Tuple{Float64,Float64} = (-1.0, 1.0)
  width::Any = 400px
  height::Any = nothing      # nothing makes 1 as long up as it is across
  parts::Vector{Any} = Any[]
end

Plane(first, rest...; kwargs...) = begin
  parts = Any[p for p in (first, rest...) if p !== nothing && p !== false]
  # Said here, where the page's code runs, and not while the plane is drawn
  for p in parts
    p isa Part || error("A plane draws Axes, Grid, Graph, Curve, Area, Bars, Line, Arrow, Dot, Circle, Polygon and Label. It can't draw a $(typeof(p)).")
  end
  Plane(; parts, kwargs...)
end

"How wide and how tall the plane `p` is, as plain numbers of pixels"
extent(p::Plane) = begin
  wide = num(p.width)
  (wide, p.height === nothing ? wide * (p.y[2] - p.y[1]) / (p.x[2] - p.x[1]) : num(p.height))
end

describe(p::Plane) = ((w, h) = extent(p); Box(width(px(w)), height(px(h))))

"Where a plane is on the canvas, and its numbers"
struct Spot
  left::Float64
  top::Float64
  wide::Float64
  high::Float64
  x::Tuple{Float64,Float64}
  y::Tuple{Float64,Float64}
end

"How many pixels 1 is across, and up"
units(s::Spot) = (s.wide / (s.x[2] - s.x[1]), s.high / (s.y[2] - s.y[1]))
"The place on the canvas of the point `at` of the plane"
place(s::Spot, at) = (s.left + (at[1] - s.x[1]) * units(s)[1], s.top + (s.y[2] - at[2]) * units(s)[2])

draw(ctx, size, ui::ConcreteRect, p::Plane) = begin
  spot = Spot(num(ui.left), num(ui.top), num(ui.width), num(ui.height), p.x, p.y)
  foreach(part -> put(ctx, spot, part), p.parts)
end

# --- lines and shapes on the canvas ------------------------------------------------------

"Skia's path through `points`, places on the canvas"
path(points; closed=false) = begin
  made = Skia.sk_path_new()
  for (i, (x, y)) in enumerate(points)
    i == 1 ? Skia.sk_path_move_to(made, Float32(x), Float32(y)) : Skia.sk_path_line_to(made, Float32(x), Float32(y))
  end
  closed && Skia.sk_path_close(made)
  made
end

"The first `part` of the line through `points`, by its length: 0 is none of it and 1 is all"
first_part(points, part::Real) = begin
  (part >= 1 || length(points) < 2) && return points
  part <= 0 && return empty(points)
  lengths = [hypot(points[i+1][1] - points[i][1], points[i+1][2] - points[i][2]) for i in 1:length(points)-1]
  left = sum(lengths) * part
  out = [points[1]]
  for (i, long) in enumerate(lengths)
    if long >= left
      k = long > 0 ? left / long : 0.0
      push!(out, (points[i][1] + (points[i+1][1] - points[i][1]) * k, points[i][2] + (points[i+1][2] - points[i][2]) * k))
      break
    end
    push!(out, points[i+1])
    left -= long
  end
  out
end

"Draw the line through `points` on the canvas"
stroke(ctx, points, colour; wide=3, dash=nothing, closed=false, round=true) = begin
  length(points) < 2 && return
  paint = Skia.sk_paint_new()
  Skia.sk_paint_set_antialias(paint, true)
  Skia.sk_paint_set_color(paint, sk_color(colour))
  Skia.sk_paint_set_style(paint, Skia.SK_PAINT_STYLE_STROKE)
  Skia.sk_paint_set_stroke_width(paint, Float32(wide))
  Skia.sk_paint_set_stroke_join(paint, Skia.SK_STROKE_JOIN_ROUND)
  Skia.sk_paint_set_stroke_cap(paint, round ? Skia.SK_STROKE_CAP_ROUND : Skia.SK_STROKE_CAP_BUTT)
  if dash !== nothing
    lengths = Float32[dash...]
    effect = Skia.sk_path_effect_create_dash(lengths, Cint(length(lengths)), 0f0)
    Skia.sk_paint_set_path_effect(paint, effect)
    Skia.sk_path_effect_unref(effect)
  end
  made = path(points; closed)
  Skia.sk_canvas_draw_path(ctx, made, paint)
  Skia.sk_path_delete(made)
  Skia.sk_paint_delete(paint)
end

"Fill the shape with the corners `points` on the canvas"
fill_shape(ctx, points, colour) = begin
  length(points) < 3 && return
  paint = Skia.sk_paint_new()
  Skia.sk_paint_set_antialias(paint, true)
  Skia.sk_paint_set_color(paint, sk_color(colour))
  made = path(points, closed=true)
  Skia.sk_canvas_draw_path(ctx, made, paint)
  Skia.sk_path_delete(made)
  Skia.sk_paint_delete(paint)
end

"Fill the circle round (`x`, `y`) on the canvas. `glow` is how far a soft light goes round it."
disc(ctx, x, y, r, colour; glow=0, blur=0) = begin
  paint = Skia.sk_paint_new()
  Skia.sk_paint_set_antialias(paint, true)
  if glow > 0
    Skia.sk_paint_set_color(paint, sk_color(shade(colour, 0.55)))
    halo = Skia.sk_maskfilter_new_blur_with_flags(Skia.SK_BLUR_STYLE_NORMAL, Float32(glow / 2), true)
    Skia.sk_paint_set_maskfilter(paint, halo)
    Skia.sk_canvas_draw_circle(ctx, Float32(x), Float32(y), Float32(r * 1.2), paint)
    Skia.sk_paint_set_maskfilter(paint, C_NULL)
    Skia.sk_maskfilter_unref(halo)
  end
  if blur > 0
    mask = Skia.sk_maskfilter_new_blur_with_flags(Skia.SK_BLUR_STYLE_NORMAL, Float32(blur), true)
    Skia.sk_paint_set_maskfilter(paint, mask)
    Skia.sk_maskfilter_unref(mask)
  end
  Skia.sk_paint_set_color(paint, sk_color(colour))
  Skia.sk_canvas_draw_circle(ctx, Float32(x), Float32(y), Float32(r), paint)
  Skia.sk_paint_delete(paint)
end

"The places on the canvas of `f(t)`, a point of the plane, for `n` + 1 values of `t` from `a` to `b`"
sampled(s::Spot, f, a, b, n) = [place(s, f(a + (b - a) * i / n)) for i in 0:n]

# --- the parts of a plane ----------------------------------------------------------------

"What each part with a line has: its colour, how wide the line is, its dashes, how faint it is, and how much of it is drawn"
abstract type Part end

put(ctx, s::Spot, ::Nothing) = nothing

const GRAIN_LOCK = ReentrantLock()
const GRAIN_IMAGES = Dict{Float64,Ptr{Skia.sk_image_t}}()
const GRAIN_CACHE_MAX = 32

function clear_grain_cache!()
  lock(GRAIN_LOCK) do
    for img in values(GRAIN_IMAGES)
      img != C_NULL && Skia.sk_image_unref(img)
    end
    empty!(GRAIN_IMAGES)
  end
  nothing
end

__init__() = (empty!(GRAIN_IMAGES); nothing)

function grain_image_locked(level::Float64)::Ptr{Skia.sk_image_t}
  cached = get(GRAIN_IMAGES, level, Ptr{Skia.sk_image_t}(C_NULL))
  cached != C_NULL && return cached
  # Overlay blends symmetrically around mid-grey. Seed the tile once so
  # rebuilding a backdrop each frame doesn't make its texture flicker.
  rng = Xoshiro(17)
  tile = [round(UInt8, 127.5 + 127.5 * level * (rand(rng) - rand(rng))) for _ in 1:256^2]
  info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_GRAY_8, Skia.SK_ALPHA_TYPE_OPAQUE, 256, 256))
  data = GC.@preserve tile Skia.sk_data_new_with_copy(pointer(tile), Csize_t(sizeof(tile)))
  data == C_NULL && error("Skia couldn't copy the grain tile")
  image = Skia.sk_image_new_raster_data(info, data, Csize_t(256))
  Skia.sk_data_unref(data)
  image == C_NULL && error("Skia couldn't make the grain tile")
  if length(GRAIN_IMAGES) >= GRAIN_CACHE_MAX
    for old in values(GRAIN_IMAGES)
      old != C_NULL && Skia.sk_image_unref(old)
    end
    empty!(GRAIN_IMAGES)
  end
  GRAIN_IMAGES[level] = image
  image
end

grain_image(level::Real) = lock(() -> grain_image_locked(Float64(level)), GRAIN_LOCK)

"Fill the plane from centre to radius. A little grain softens banding on opaque backgrounds."
struct RadialGradient <: Part
  centre::Tuple{Float64,Float64}
  radius::Float64
  colours::Vector{UInt32}
  grain::Float64
  function RadialGradient(centre, radius, colours...; opacity=1, grain=0)
    radius > 0 && length(colours) >= 2 || throw(ArgumentError("A radial gradient needs a positive radius and at least two colours"))
    0 <= grain <= 1 || throw(ArgumentError("Grain must be between 0 and 1"))
    stops = UInt32[sk_color(shade(c, opacity)) for c in colours]
    grain > 0 && any(c -> c >> 24 != 255, stops) && throw(ArgumentError("Grain requires opaque gradient colours"))
    new(centre, radius, stops, Float64(grain))
  end
end

function textured(shader, level::Float64)
  repeat = Skia.sk_tile_mode_t(1)
  sampling = Ref(Skia.sk_sampling_options_t(0, false, Skia.sk_cubic_resampler_t(0,0), Skia.SK_FILTER_MODE_NEAREST, Skia.SK_MIPMAP_MODE_NONE))
  noise = lock(GRAIN_LOCK) do
    image = grain_image_locked(level)
    Skia.sk_image_make_shader(image, repeat, repeat, sampling, C_NULL)
  end
  noise == C_NULL && error("Skia couldn't tile the grain")
  result = Skia.sk_shader_new_blend(Skia.SK_BLEND_MODE_OVERLAY, shader, noise)
  Skia.sk_shader_unref(noise)
  result == C_NULL && error("Skia couldn't blend the grain")
  result
end

function put(ctx, s::Spot, g::RadialGradient)
  x, y = place(s, g.centre)
  sx, sy = units(s)
  centre = Ref(Skia.sk_point_t(0,0))
  colours = g.colours
  shader = GC.@preserve colours Skia.sk_shader_new_radial_gradient(
    centre, Float32(g.radius), pointer(colours), C_NULL, Cint(length(colours)), Skia.SK_TILE_MODE_CLAMP, C_NULL)
  shader == C_NULL && error("Skia couldn't make the radial gradient")
  paint = Skia.sk_paint_new()
  Skia.sk_canvas_save(ctx)
  try
    if g.grain > 0
      blended = textured(shader, g.grain)
      Skia.sk_shader_unref(shader)
      shader = blended
    end
    Skia.sk_paint_set_shader(paint, shader)
    Skia.sk_paint_set_dither(paint, true)
    Skia.sk_canvas_translate(ctx, Float32(x), Float32(y))
    Skia.sk_canvas_scale(ctx, Float32(sx), Float32(sy))
    left, top = (s.left-x)/sx, (s.top-y)/sy
    Skia.sk_canvas_draw_rect(ctx, Ref(Skia.sk_rect_t(left, top, left+s.wide/sx, top+s.high/sy)), paint)
  finally
    Skia.sk_canvas_restore(ctx)
    Skia.sk_paint_delete(paint)
    Skia.sk_shader_unref(shader)
  end
end

"The graph of `f` from `from` to `to`, which are all of the plane across unless you give them"
@def struct Graph <: Part
  f::Any
  from::Any = nothing
  to::Any = nothing
  colour::Any = :blue
  width::Float64 = 3.0
  dash::Any = nothing
  opacity::Float64 = 1.0
  draw::Float64 = 1.0
  samples::Int = 240
end
Graph(f; kwargs...) = Graph(; f, kwargs...)

put(ctx, s::Spot, g::Graph) = begin
  a, b = something(g.from, s.x[1]), something(g.to, s.x[2])
  b > a || return
  n = max(2, ceil(Int, g.samples * (b - a) / (s.x[2] - s.x[1])))
  stroke(ctx, first_part(sampled(s, x -> (x, g.f(x)), a, b, n), g.draw), shade(g.colour, g.opacity), wide=g.width, dash=g.dash)
end

"The curve of the points `f(t)` for `t` from `from` to `to`. With `fill`, the shape that it goes round has that colour."
@def struct Curve <: Part
  f::Any
  from::Float64 = 0.0
  to::Float64 = 1.0
  colour::Any = :blue
  width::Float64 = 3.0
  dash::Any = nothing
  opacity::Float64 = 1.0
  draw::Float64 = 1.0
  samples::Int = 240
  fill::Any = nothing
end
Curve(f; kwargs...) = Curve(; f, kwargs...)

put(ctx, s::Spot, c::Curve) = begin
  points = sampled(s, c.f, c.from, c.to, c.samples)
  c.fill === nothing || fill_shape(ctx, points, shade(c.fill, c.opacity * c.draw))
  stroke(ctx, first_part(points, c.draw), shade(c.colour, c.opacity), wide=c.width, dash=c.dash)
end

"The area between the graph of `f` and the line y = 0, from `from` to `to`"
@def struct Area <: Part
  f::Any
  from::Float64 = 0.0
  to::Float64 = 1.0
  colour::Any = :blue
  opacity::Float64 = 0.35
  samples::Int = 240
end
Area(f; kwargs...) = Area(; f, kwargs...)

put(ctx, s::Spot, a::Area) = begin
  a.to > a.from || return
  fill_shape(ctx, [place(s, (a.from, 0)); sampled(s, x -> (x, a.f(x)), a.from, a.to, a.samples); place(s, (a.to, 0))], shade(a.colour, a.opacity))
end

"""
`n` rectangles under the graph of `f` from `from` to `to`, each as tall as the
graph is at its middle. `grow` from 0 to 1 makes them rise from the line y = 0.
"""
@def struct Bars <: Part
  f::Any
  from::Float64 = 0.0
  to::Float64 = 1.0
  n::Int = 8
  colour::Any = :blue
  line::Any = :background
  opacity::Float64 = 0.75
  grow::Float64 = 1.0
end
Bars(f; kwargs...) = Bars(; f, kwargs...)

put(ctx, s::Spot, b::Bars) = begin
  (b.n > 0 && b.grow > 0) || return
  wide = (b.to - b.from) / b.n
  for i in 1:b.n
    x = b.from + (i - 1) * wide
    tall = b.f(x + wide / 2) * b.grow
    corners = [place(s, (x, 0)), place(s, (x, tall)), place(s, (x + wide, tall)), place(s, (x + wide, 0))]
    fill_shape(ctx, corners, shade(b.colour, b.opacity))
    # A thin line between two rectangles, while they're wide enough to tell apart
    wide * units(s)[1] > 3 && stroke(ctx, corners, shade(b.line, b.opacity), wide=1, closed=true)
  end
end

"The sum of `n` rectangles under the graph of `f` from `from` to `to`, each as tall as the graph is at its middle"
riemann(f, from, to, n::Integer) = (wide = (to - from) / n; sum(f(from + (i - 0.5) * wide) for i in 1:n) * wide)

"A straight line from one point of the plane to another: `Line((0, 0) => (1, 2))`"
@def struct Line <: Part
  ends::Any
  colour::Any = :white
  width::Float64 = 3.0
  dash::Any = nothing
  opacity::Float64 = 1.0
  draw::Float64 = 1.0
end
Line(ends::Pair; kwargs...) = Line(; ends, kwargs...)

put(ctx, s::Spot, l::Line) =
  stroke(ctx, first_part([place(s, l.ends[1]), place(s, l.ends[2])], l.draw), shade(l.colour, l.opacity), wide=l.width, dash=l.dash)

"An arrow from one point of the plane to another, `Arrow((0, 0) => (1, 2))`, or from the origin: `Arrow((1, 2))`"
@def struct Arrow <: Part
  ends::Any
  colour::Any = :yellow
  width::Float64 = 4.0
  dash::Any = nothing
  opacity::Float64 = 1.0
  draw::Float64 = 1.0
  tip::Any = nothing        # how long its head is in pixels, or nothing for a head that suits the line
end
Arrow(ends::Pair; kwargs...) = Arrow(; ends, kwargs...)
Arrow(to; kwargs...) = Arrow(; ends=((0.0, 0.0) => to), kwargs...)

put(ctx, s::Spot, a::Arrow) = begin
  a.draw > 0 || return
  from = place(s, a.ends[1])
  full = place(s, a.ends[2])
  to = (from[1] + (full[1] - from[1]) * min(a.draw, 1), from[2] + (full[2] - from[2]) * min(a.draw, 1))
  long = hypot(to[1] - from[1], to[2] - from[2])
  long < 0.5 && return
  colour = shade(a.colour, a.opacity)
  # The head is never longer than a third of the arrow
  tip = min(something(a.tip, a.width * 3.2), long / 3 + 2)
  ux, uy = (to[1] - from[1]) / long, (to[2] - from[2]) / long
  base = (to[1] - ux * tip, to[2] - uy * tip)
  half = tip * 0.42
  stroke(ctx, [from, (base[1] + ux, base[2] + uy)], colour, wide=a.width, dash=a.dash, round=false)
  fill_shape(ctx, [to, (base[1] - uy * half, base[2] + ux * half), (base[1] + uy * half, base[2] - ux * half)], colour)
end

"A dot at a point of the plane, with a soft light round it unless `glow` is false"
@def struct Dot <: Part
  at::Any
  colour::Any = :yellow
  r::Float64 = 5.0
  opacity::Float64 = 1.0
  show::Float64 = 1.0
  glow::Bool = true
  blur::Float64 = 0.0
end
Dot(at; kwargs...) = Dot(; at, kwargs...)

put(ctx, s::Spot, d::Dot) = begin
  d.show > 0 || return
  x, y = place(s, d.at)
  disc(ctx, x, y, d.r * min(d.show, 1), shade(d.colour, d.opacity), glow=d.glow ? d.r * 3 : 0, blur=d.blur)
end

"A circle round `at` with the radius `r`, both in the plane's numbers, or the part of it from the angle `from` to `to`, in radians"
@def struct Circle <: Part
  at::Any = (0.0, 0.0)
  r::Float64 = 1.0
  from::Float64 = 0.0
  to::Float64 = 2π
  colour::Any = :white
  width::Float64 = 3.0
  dash::Any = nothing
  opacity::Float64 = 1.0
  draw::Float64 = 1.0
  fill::Any = nothing
end

put(ctx, s::Spot, c::Circle) = begin
  c.to > c.from || return
  n = max(8, ceil(Int, 120 * (c.to - c.from) / 2π))
  points = sampled(s, t -> (c.at[1] + c.r * cos(t), c.at[2] + c.r * sin(t)), c.from, c.to, n)
  c.fill === nothing || fill_shape(ctx, points, shade(c.fill, c.opacity * c.draw))
  stroke(ctx, first_part(points, c.draw), shade(c.colour, c.opacity), wide=c.width, dash=c.dash)
end

"The shape with these corners, points of the plane. `fill` is its colour inside, `fill_opacity` of the way to solid."
@def struct Polygon <: Part
  points::Any
  colour::Any = :yellow
  width::Float64 = 3.0
  dash::Any = nothing
  opacity::Float64 = 1.0
  draw::Float64 = 1.0
  fill::Any = nothing
  fill_opacity::Float64 = 0.3
end
Polygon(points; kwargs...) = Polygon(; points, kwargs...)

put(ctx, s::Spot, p::Polygon) = begin
  points = [place(s, at) for at in p.points]
  p.fill === nothing || fill_shape(ctx, points, shade(p.fill, p.fill_opacity * p.opacity))
  isempty(points) || stroke(ctx, first_part([points; points[1:1]], p.draw), shade(p.colour, p.opacity), wide=p.width, dash=p.dash)
end

"""
The lines of the plane at each `step`, and the two through 0. With `matrix`,
(a, b, c, d), each point (x, y) is drawn at (ax + by, cx + dy), so the grid
shows what the matrix does to the plane.
"""
@def struct Grid <: Part
  step::Float64 = 1.0
  matrix::Any = nothing
  colour::Any = :deep_blue
  axis_colour::Any = :white
  width::Float64 = 1.5
  opacity::Float64 = 0.6
  draw::Float64 = 1.0
  reach::Float64 = 2.0      # how far past the plane's edges the lines go, as a part of the plane, so that a turned grid still fills it
end

put(ctx, s::Spot, g::Grid) = begin
  g.draw > 0 || return
  a, b, c, d = something(g.matrix, (1.0, 0.0, 0.0, 1.0))
  moved(at) = place(s, (a * at[1] + b * at[2], c * at[1] + d * at[2]))
  far = max(abs.(s.x)..., abs.(s.y)...) * (1 + g.reach)
  count = floor(Int, far / g.step)
  Skia.sk_canvas_save(ctx)
  Skia.sk_canvas_clip_rect_with_operation(ctx, Ref(Skia.sk_rect_t(Float32(s.left), Float32(s.top), Float32(s.left + s.wide), Float32(s.top + s.high))), Skia.SK_CLIP_OP_INTERSECT, true)
  for k in -count:count
    v = k * g.step
    colour = k == 0 ? shade(g.axis_colour, g.opacity) : shade(g.colour, g.opacity)
    wide = k == 0 ? g.width * 1.4 : g.width
    reach = far * g.draw
    stroke(ctx, [moved((v, -reach)), moved((v, reach))], colour; wide)
    stroke(ctx, [moved((-reach, v)), moved((reach, v))], colour; wide)
  end
  Skia.sk_canvas_restore(ctx)
end

# --- words and formulas ------------------------------------------------------------------

"The TeX that sets `text` as plain words"
plain(text::AbstractString) = "\\text{" * replace(text, r"[\\{}]" => "") * "}"

"""
A formula, or words, at a point of the plane. Its middle is at the point,
moved `dx` right and `dy` down in pixels. `anchor` is :left or :right to put
that end of it at the point, and `edge` is :top or :bottom.
"""
@def struct Label <: Part
  at::Any
  font::String = ""
  tex::String = ""
  text::String = ""
  dx::Float64 = 0.0
  dy::Float64 = 0.0
  size::Float64 = 20.0
  colour::Any = :white
  show::Float64 = 1.0
  anchor::Symbol = :centre
  edge::Symbol = :middle
end
Label(at; kwargs...) = Label(; at, kwargs...)

"Draw the formula `tex` on the canvas with its top left corner at (`x`, `y`), `show` of the way to solid"
set(ctx, tex, size, x, y, colour, show) = begin
  (show > 0 && TeX.available()) || return
  f = TeX.formula(tex, size, false)
  show < 1 && Skia.sk_canvas_save_layer_alpha(ctx, C_NULL, UInt8(round(255 * show)))
  TeX.paint(ctx, f, x, y + TeX.height(f), colour)
  show < 1 && Skia.sk_canvas_restore(ctx)
  nothing
end

"How wide and how tall the formula `tex` is at `size`, or (0, 0) on a Mac that can't set maths"
measure(tex, size) = TeX.available() ? (f = TeX.formula(tex, size, false); (TeX.wide(f), TeX.height(f) + TeX.depth(f))) : (0.0, 0.0)

put(ctx, s::Spot, l::Label) = begin
  l.show > 0 || return
  isempty(l.tex) && !isempty(l.font) && return words(ctx, s, l)
  tex = isempty(l.tex) ? plain(l.text) : l.tex
  wide, tall = measure(tex, l.size)
  x, y = place(s, l.at)
  left = x + l.dx - (l.anchor === :left ? 0.0 : l.anchor === :right ? wide : wide / 2)
  top = y + l.dy - (l.edge === :top ? 0.0 : l.edge === :bottom ? tall : tall / 2)
  set(ctx, tex, l.size, left, top, shade(l.colour), min(l.show, 1))
end

function words(ctx, s::Spot, l::Label)
  font = skia_font(l.font, px(l.size))
  text = l.text
  n = Csize_t(ncodeunits(text))
  encoding = Skia.SK_TEXT_ENCODING_UTF8
  bounds = Ref{Skia.sk_rect_t}()
  GC.@preserve font text begin
    w = Skia.sk_font_measure_text(font.raw, pointer(text), n, encoding, bounds, C_NULL)
    x, y = place(s, l.at)
    x += l.dx - (l.anchor === :left ? 0 : l.anchor === :right ? w : w/2)
    b = bounds[]
    y += l.dy - (l.edge === :top ? b.top : l.edge === :bottom ? b.bottom : (b.top+b.bottom)/2)
    paint = Skia.sk_paint_new()
    try
      Skia.sk_paint_set_color(paint, sk_color(shade(l.colour, l.show)))
      Skia.sk_canvas_draw_simple_text(ctx, pointer(text), n, encoding, Float32(x), Float32(y), font.raw, paint)
    finally
      Skia.sk_paint_delete(paint)
    end
  end
end

"""
The two axes of the plane, with an arrow at the end of each, a mark at each
`step` and its number. `x_marks` and `y_marks` are marks of your own, each a
number and the TeX that it shows: `[π => raw"\\pi"]`.
"""
@def struct Axes <: Part
  colour::Any = :white
  width::Float64 = 2.0
  draw::Float64 = 1.0
  numbers::Bool = true
  ticks::Bool = true
  step::Float64 = 1.0
  size::Float64 = 15.0
  x_name::String = ""
  y_name::String = ""
  x_marks::Any = nothing
  y_marks::Any = nothing
end

"The marks of an axis from `lo` to `hi`: each step but 0, and none where the arrow's head or the start of the axis is"
marks(lo, hi, step, unit) = begin
  digits = isinteger(step) ? 0 : 1
  [v => replace(string(round(v; digits) == round(Int, v) ? round(Int, v) : round(v; digits)), "-" => "−")
   for v in (k * step for k in ceil(Int, lo / step):floor(Int, hi / step)) if abs(v) > 1e-9 && (hi - v) * unit > 14 && (v - lo) * unit > 14]
end

put(ctx, s::Spot, a::Axes) = begin
  a.draw > 0 || return
  colour = shade(a.colour)
  ux, uy = units(s)
  x0, y0 = clamp(0.0, s.x...), clamp(0.0, s.y...)
  put(ctx, s, Arrow(ends=((s.x[1], y0) => (s.x[2], y0)), colour=a.colour, width=a.width, draw=a.draw, tip=9.0))
  put(ctx, s, Arrow(ends=((x0, s.y[1]) => (x0, s.y[2])), colour=a.colour, width=a.width, draw=a.draw, tip=9.0))
  # A mark shows as the axis gets to it
  reached(v, lo, hi) = clamp((a.draw - (v - lo) / (hi - lo)) * 6, 0.0, 1.0)
  tick = 4
  for (v, words) in something(a.x_marks, marks(s.x..., a.step, ux))
    k = reached(v, s.x...)
    k > 0 || continue
    x, y = place(s, (v, y0))
    a.ticks && stroke(ctx, [(x, y - tick * k), (x, y + tick * k)], colour, wide=a.width * 0.75, round=false)
    a.numbers && put(ctx, s, Label(at=(v, y0), tex=String(words), dy=a.size * 0.5, edge=:top, size=a.size, colour=a.colour, show=k))
  end
  for (v, words) in something(a.y_marks, marks(s.y..., a.step, uy))
    k = reached(v, s.y...)
    k > 0 || continue
    x, y = place(s, (x0, v))
    a.ticks && stroke(ctx, [(x - tick * k, y), (x + tick * k, y)], colour, wide=a.width * 0.75, round=false)
    a.numbers && put(ctx, s, Label(at=(x0, v), tex=String(words), dx=-a.size * 0.8, anchor=:right, size=a.size, colour=a.colour, show=k))
  end
  named = clamp(a.draw * 6 - 5, 0.0, 1.0)
  isempty(a.x_name) || put(ctx, s, Label(at=(s.x[2], y0), tex=a.x_name, dx=-a.size * 0.4, dy=-a.size * 1.1, size=a.size * 1.25, colour=a.colour, show=named))
  isempty(a.y_name) || put(ctx, s, Label(at=(x0, s.y[2]), tex=a.y_name, dx=a.size * 1.1, dy=a.size * 0.5, size=a.size * 1.25, colour=a.colour, show=named))
end

"A formula as a part of its own, for a Row or a Column: `Maths(raw\"e^{i\\pi} = -1\", size=44px)`"
@def mutable struct Maths <: SemanticUI
  tex::String = ""
  size::Any = 28px
  colour::Any = :white
  show::Float64 = 1.0
end
Maths(tex::AbstractString; kwargs...) = Maths(; tex=String(tex), kwargs...)

describe(m::Maths) = ((w, h) = measure(m.tex, num(m.size)); Box(width(px(ceil(w))), height(px(ceil(h)))))
draw(ctx, size, ui::ConcreteRect, m::Maths) = set(ctx, m.tex, num(m.size), num(ui.left), num(ui.top), shade(m.colour), min(m.show, 1.0))
