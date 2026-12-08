# A kind of block that this file defines, with levels of abstraction of its
# own. A code block in the language `car` shows a car that finds its way along
# a road with a bend:
#
#     ```car
#     level: time
#     time: 100
#     turn: 2°
#     bend: 40°
#     ```
#
# The car has one rule. At each step it moves forward by 1. If it's then off
# the road on its left, it turns right by its turning rate, and if it's off
# the road on its right, it turns left by as much. `time` is the step that the
# car is at, `turn` is its turning rate and `bend` is how far the road bends.
#
# Those three numbers and the rule are the model: a `Car`. The block shows it
# at one of five levels of abstraction, which are above the two that every
# block has, its lines and its graphics. Each level is a component of its own,
# and each draws the same `Car`:
#
#     Graphics     the car at one time                           OneMoment
#     Time         its path through all time                     WholeTrip
#     Algorithm    the paths for every turning rate              EveryRate, StepsPlot
#     Data         the paths for every bend of the road          EveryBend, StepsPlot
#     Everything   every turning rate and every bend at once     Everything
#
# Algorithm and Data are side by side: each leaves one more number out, and
# neither is over the other. At a level, a slider sets each number that the
# level still has. A number that the level has left out is under the mouse:
# point at a path, a bar or a square to see the car that it stands for, and
# click to keep that car. So a step down a level shows the one that you chose.
#
# Ladder asks this file for the levels, as it asks for the lines with
# `written`. The file has `levels`, `level` and `level!`, and `ways`, `way`
# and `way!` for the two that are side by side. While the block is selected,
# the ladder in the top bar goes up and down them. See welcome.md.
#
# The road, the car, its rule and each of these pictures are from the essay
# "Up and Down the Ladder of Abstraction" by Bret Victor, 2011, at
# worrydream.com/LadderOfAbstraction. Its code has the MIT licence. The page
# ladder-of-abstraction.md goes through the essay with this block.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl" Keys KeyPress MouseMove onkey onmouse
@use "github.com/jkroso/MiniFB.jl/skia" sk_color measure_text
@use "github.com/jkroso/Font.jl/units" px
@use "github.com/jkroso/UI.jl" padding background radius Box Column Row Text width height GrowType Alignment WrapMode SemanticUI ConcreteRect describe draw theme handled rect cursor changed! ishovered redraw_in! skia_font Slider
@use Colors: RGB, RGBA
@use Skia

# --- the world ---------------------------------------------------------------------------------

const WIDE = 400.0   # how wide the car's world is, in steps of the car
const TALL = 110.0   # how tall it is
const LANE = 30.0    # how wide the road is
const EDGE = 20.0    # the room over the road at its highest, and under it at its lowest
const MOST = 1000    # the car stops after this many steps, at the finish line or not

"""
A road from the left edge of the world to its right edge, with one bend: it
turns up by `bend`, comes over the top, and turns down to its old line. `low`
is how far down the world the middle of the road is before the bend, and
`high` is that at the top of the bend. The bend is three arcs of one
`radius`: about a point over `left`, a point under `middle` and a point over
`right`. `slope` is the tangent of `bend`.
"""
struct Road
  bend::Float64   # in radians
  low::Float64
  high::Float64
  radius::Float64
  left::Float64
  middle::Float64
  right::Float64
  slope::Float64
end

"The road that bends by `degrees`"
Road(degrees::Real) = begin
  bend = deg2rad(clamp(degrees, 0, 89.5))
  low, high = TALL - LANE / 2 - EDGE, LANE / 2 + EDGE
  radius = bend == 0 ? 0.0 : (low - high) / 2 / (1 - cos(bend))
  # A road with no bend is straight to the end of the world
  left = bend == 0 ? WIDE : 20.0
  reach = 2radius * sin(bend)
  Road(bend, low, high, radius, left, left + reach, left + 2reach, tan(bend))
end

"How far the place (x, y) is from the middle of the road `r`: over 0 on the right of a car that goes along the road, and under 0 on its left"
offset(r::Road, x, y) = begin
  (x <= r.left || x >= r.right) && return y - r.low
  dx, dy = x - r.left, y - (r.low - r.radius)
  dx < dy * r.slope && return hypot(dx, dy) - r.radius
  dx, dy = x - r.middle, y - (r.high + r.radius)
  dx < -dy * r.slope && return r.radius - hypot(dx, dy)
  hypot(x - r.right, y - (r.low - r.radius)) - r.radius
end

"How far along the road `r` the place (x, y) is, when the bend is drawn out straight over half the width of the world"
along(r::Road, x, y) = begin
  half = WIDE / 2
  x <= r.left && return x
  x >= r.right && return r.left + half + x - r.right
  dx, dy = x - r.left, y - (r.low - r.radius)
  dx < dy * r.slope && return r.left + half * atan(dx, dy) / 4r.bend
  dx, dy = x - r.middle, y - (r.high + r.radius)
  dx < -dy * r.slope && return r.left + half * (0.5 + atan(dx, -dy) / 4r.bend)
  r.left + half * (1 - atan(r.right - x, y - (r.low - r.radius)) / 4r.bend)
end

"The middle of the road `r` as places of the world, from its left end to its right end"
middle(r::Road) = begin
  xs, ys = [0.0, r.left], [r.low, r.low]
  r.bend == 0 && return xs, ys
  arc(x, y, from, to) = for a in range(from, to, length=40)
    push!(xs, x + r.radius * cos(a))
    push!(ys, y + r.radius * sin(a))
  end
  arc(r.left, r.low - r.radius, π / 2, π / 2 - r.bend)
  arc(r.middle, r.high + r.radius, -π / 2 - r.bend, -π / 2 + r.bend)
  arc(r.right, r.low - r.radius, π / 2 + r.bend, π / 2)
  push!(xs, max(WIDE, r.right))
  push!(ys, r.low)
  xs, ys
end

# --- the rule ----------------------------------------------------------------------------------

"""
Drive the car along `road`, and give the number of steps that it takes to the
finish line, which is the right edge of the world. A car that never gets
there stops after `MOST` steps. The car sets out from the left edge, a little
to the right of the middle of the road, and turns by `turn` degrees at a
step. Before each step, `see(x, y, angle, off)` gets where the car is, the way
that it faces, and how far it is from the middle of the road.
"""
drive(see, turn, road::Road) = begin
  by = deg2rad(turn)
  x, y, angle = 0.0, road.low + LANE / 4, 0.0
  off = offset(road, x, y)
  for step in 1:MOST
    see(x, y, angle, off)
    x += cos(angle)
    y += sin(angle)
    off = offset(road, x, y)
    # Off the road on its right, the car turns left. Off the road on its left, it turns right.
    off > LANE / 2 ? (angle -= by) : off < -LANE / 2 && (angle += by)
    x > WIDE && return step
  end
  MOST
end

"One drive, step by step: where the car is, the way that it faces, how far it is from the middle of the road, and how far along the road"
struct Trip
  road::Road
  x::Vector{Float64}
  y::Vector{Float64}
  angle::Vector{Float64}
  offset::Vector{Float64}
  along::Vector{Float64}
end

Trip(turn, bend) = begin
  road = Road(bend)
  t = Trip(road, Float64[], Float64[], Float64[], Float64[], Float64[])
  drive(turn, road) do x, y, angle, off
    push!(t.x, x); push!(t.y, y); push!(t.angle, angle); push!(t.offset, off); push!(t.along, along(road, x, y))
  end
  t
end

Base.length(t::Trip) = length(t.x)

const TRIPS = Dict{Tuple{Float64,Float64},Trip}()   # by the turning rate and the bend
const STEPS = Dict{Tuple{Float64,Float64},Int}()

"A turning rate and a bend as the two tables name them. A rate from a range, like 0.30000000000000004, is 0.3."
key(turn, bend) = (round(Float64(turn), digits=3), round(Float64(bend), digits=3))

"The drive of the car that turns by `turn` degrees at a step, along the road that bends by `bend` degrees. It's kept, so each view of one car draws one drive."
trip(turn, bend) = begin
  length(TRIPS) > 600 && empty!(TRIPS)
  get!(() -> Trip(turn, bend), TRIPS, key(turn, bend))
end

"How many steps that car takes to the finish line"
steps(turn, bend) = get!(() -> drive((_...) -> nothing, turn, Road(bend)), STEPS, key(turn, bend))

# --- the model ---------------------------------------------------------------------------------

"""
A car on a road, which is what every level shows. `time` is the step that the
car is at. `turn` is how far it turns at a step and `bend` is how far the road
bends, both in degrees. `level` is the level of abstraction that the block
shows it at, from 1 for the car at one time to 4 for everything, and `way` is
which of the two ways level 3 shows in: 1 for every turning rate, 2 for every
bend.
"""
@def mutable struct Car <: SemanticUI
  time::Int = 0
  turn::Float64 = 2.0
  bend::Float64 = 40.0
  level::Int = 1
  way::Int = 1
  other::Vector{String} = String[]                         # the lines that this file doesn't know, kept as they are
  pointed::Dict{Symbol,Float64} = Dict{Symbol,Float64}()   # the time, the turn or the bend that the mouse points at, while it does
  began::Float64 = 0.0                                     # when the car set out, while it drives by itself, or 0
  from::Int = 0                                            # the step that it set out from then
  parts::Dict{Any,Any} = Dict{Any,Any}()                   # its views and its sliders, kept between frames
end

# What each level is called on a `level` line of the block. The third level shows in two ways.
const WORDS = (("graphics",), ("time",), ("algorithm", "data"), ("everything",))

"Read a Car from the lines of its block"
car(lines) = begin
  c = Car()
  for line in lines
    m = match(r"^\s*(level|time|turn|bend)\s*:\s*(.*?)\s*°?\s*$"i, line)
    name, said = m === nothing ? ("", "") : (lowercase(m[1]), lowercase(m[2]))
    n = tryparse(Float64, said)
    at = name == "level" ? findfirst(ws -> said in ws, WORDS) : nothing
    if at !== nothing
      c.level, c.way = at, findfirst(==(said), WORDS[at])
    elseif name == "time" && n !== nothing
      c.time = max(0, round(Int, n))
    elseif name == "turn" && n !== nothing
      c.turn = clamp(n, 0, 10)
    elseif name == "bend" && n !== nothing
      c.bend = clamp(n, 0, 90)
    elseif !isempty(strip(line))
      push!(c.other, line)
    end
  end
  c
end

"An angle as the block writes it and the views say it: 2° or 6.5°"
degrees(x) = (x == round(x) ? string(round(Int, x)) : string(round(x, digits=1))) * "°"

"The lines of a Car's block"
written(c::Car) = ["level: $(WORDS[c.level][c.level == 3 ? c.way : 1])"; "time: $(c.time)"; "turn: $(degrees(c.turn))"; "bend: $(degrees(c.bend))"; c.other]

# --- the levels --------------------------------------------------------------------------------
#
# Ladder asks for these by name. Each level, and each way of a level, is the
# name on its tag and what shows there. Level 1 here is the block's graphics:
# Ladder puts the block's lines under it itself.

levels(::Car) = ("Graphics" => "the car at one time", "Time" => "the car's path through all time",
                 "Algorithm" => "the paths for every turning rate, or for every bend",
                 "Everything" => "every turning rate and every bend at once")
ways(::Car, i::Int) = i == 3 ? ("Algorithm" => "the paths for every turning rate", "Data" => "the paths for every bend of the road") : ()
level(c::Car) = c.level
way(c::Car, i::Int) = i == 3 ? c.way : 1
level!(c::Car, i::Int) = way!(c, i, c.way)
way!(c::Car, i::Int, k::Int) = begin
  park!(c)
  c.level = clamp(i, 1, length(WORDS))
  c.level == 3 && (c.way = clamp(k, 1, 2))
  changed!(c)
  c
end

# --- what the mouse points at ------------------------------------------------------------------
#
# A level that has left a number out shows every value of it. The mouse on one
# of them shows the car that has that value, in each view, for as long as it's
# there. A click keeps it: that's the step down from the level.

"The turning rate that the views show: the one that the mouse points at, or the car's own"
turn(c::Car) = get(c.pointed, :turn, c.turn)
"The bend that the views show"
bend(c::Car) = get(c.pointed, :bend, c.bend)
"The drive that the views show"
trip(c::Car) = trip(turn(c), bend(c))
"The step that the views show the car at, which is never after the end of its drive"
moment(c::Car) = clamp(round(Int, get(c.pointed, :time, Float64(c.time))), 0, length(trip(c)) - 1)

"Show the car that has the values `at`, like `turn=6.5`, while the mouse points at them"
point!(c::Car; at...) = begin
  empty!(c.pointed)
  for (name, value) in pairs(at)
    c.pointed[name] = value
  end
  handled
end

"Keep the car that the mouse points at, and ask Ladder to write it into the block"
keep!(c::Car) = begin
  isempty(c.pointed) && return handled
  park!(c)
  haskey(c.pointed, :time) && (c.time = moment(c))
  c.turn, c.bend = turn(c), bend(c)
  changed!(c)
  handled
end

# --- the car drives by itself ------------------------------------------------------------------

const PACE = 60   # steps in a second

"Set the car off from where it is, or from the start when it's at the end of its drive. If it drives already, stop it."
go!(c::Car) = begin
  c.began > 0 && return park!(c)
  c.time >= length(trip(c)) - 1 && (c.time = 0)
  c.from, c.began = c.time, time()
  c
end

"Stop a car that drives by itself where it is, and ask Ladder to write the step that it's at"
park!(c::Car) = (c.began > 0 && (c.began = 0.0; changed!(c)); c)

"Move a car that drives by itself on to the step that it has reached by now, and ask for the next frame"
roll!(c::Car) = begin
  c.began > 0 || return c
  last = length(trip(c)) - 1
  c.time = min(last, c.from + round(Int, (time() - c.began) * PACE))
  c.time >= last ? park!(c) : redraw_in!(c, 1 / 60)
  c
end

# --- drawing -----------------------------------------------------------------------------------

num(x) = Float64(x / 1px)

"Where a view draws: Skia's canvas, where the top left corner of the world is on it, and how many px a step of the car is there"
struct Paper
  ctx::Any
  left::Float64
  top::Float64
  k::Float64
end

"How far across the canvas the world's `x` is"
across(p::Paper, x) = Float32(p.left + x * p.k)
"How far down the canvas the world's `y` is"
down(p::Paper, y) = Float32(p.top + y * p.k)

"Run `f` with a paint in `colour`: for lines `wide` px wide, or to fill with when `wide` is 0"
inked(f, colour, wide=0.0; smooth=true) = begin
  paint = Skia.sk_paint_new()
  Skia.sk_paint_set_antialias(paint, smooth)
  Skia.sk_paint_set_color(paint, sk_color(colour))
  Skia.sk_paint_set_style(paint, wide > 0 ? Skia.SK_PAINT_STYLE_STROKE : Skia.SK_PAINT_STYLE_FILL)
  if wide > 0
    Skia.sk_paint_set_stroke_width(paint, Float32(wide))
    Skia.sk_paint_set_stroke_join(paint, Skia.SK_STROKE_JOIN_ROUND)
  end
  f(paint)
  Skia.sk_paint_delete(paint)
  nothing
end

"Draw a line through the places (xs, ys) of the world, `wide` px wide. `dashes` are the lengths of its dashes and of the gaps between them, in px."
line(p::Paper, xs, ys, colour, wide; dashes=nothing) = begin
  length(xs) < 2 && return
  shape = Skia.sk_path_new()
  Skia.sk_path_move_to(shape, across(p, xs[1]), down(p, ys[1]))
  for i in 2:length(xs)
    Skia.sk_path_line_to(shape, across(p, xs[i]), down(p, ys[i]))
  end
  inked(colour, wide) do paint
    if dashes !== nothing
      effect = Skia.sk_path_effect_create_dash(Float32[dashes...], Cint(length(dashes)), 0f0)
      Skia.sk_paint_set_path_effect(paint, effect)
      Skia.sk_path_effect_unref(effect)
    end
    Skia.sk_canvas_draw_path(p.ctx, shape, paint)
  end
  Skia.sk_path_delete(shape)
end

"Fill the box of the world that's `w` wide and `h` tall, with its top left corner at (x, y). Its corners have the radius `r` px."
box(p::Paper, x, y, w, h, colour; r=0.0) = inked(colour, smooth=r > 0) do paint
  sides = Ref(Skia.sk_rect_t(across(p, x), down(p, y), across(p, x + w), down(p, y + h)))
  r > 0 || return Skia.sk_canvas_draw_rect(p.ctx, sides, paint)
  shape = Skia.sk_path_new()
  Skia.sk_path_add_rounded_rect(shape, sides, Float32(r), Float32(r), Skia.SK_PATH_DIRECTION_CW)
  Skia.sk_canvas_draw_path(p.ctx, shape, paint)
  Skia.sk_path_delete(shape)
end

"Draw a dot of the radius `r` px at the place (x, y) of the world, with a line `edge` px wide round it"
dot(p::Paper, x, y, r, colour; edge=0.0, around=colour) = begin
  inked(paint -> Skia.sk_canvas_draw_circle(p.ctx, across(p, x), down(p, y), Float32(r), paint), colour)
  edge > 0 && inked(paint -> Skia.sk_canvas_draw_circle(p.ctx, across(p, x), down(p, y), Float32(r), paint), around, edge)
end

const SMALL = 11   # the size of the words in a picture, in px

"""
Write `words` with the line that they stand on at `y` of the world. `x` is
their left end, or with `align` 0.5 their middle, or with 1 their right end.
Words that would go past the left or the right edge of the world move in to
it. With `behind`, a box of that colour goes behind the words, so that they
show on what's drawn there.
"""
say(p::Paper, words, x, y, colour, family; align=0.0, behind=nothing) = begin
  face = skia_font(family, SMALL)
  wide = measure_text(face, words)[1]
  left = clamp(across(p, x) - align * wide, p.left, max(p.left, p.left + WIDE * p.k - wide))
  behind === nothing || inked(behind) do paint
    Skia.sk_canvas_draw_rect(p.ctx, Ref(Skia.sk_rect_t(Float32(left - 3), down(p, y) - Float32(SMALL), Float32(left + wide + 3), down(p, y) + 4f0)), paint)
  end
  inked(colour) do paint
    s = String(words)
    blob = GC.@preserve s Skia.sk_textblob_make_from_text(pointer(s), Csize_t(ncodeunits(s)), face.raw, Skia.SK_TEXT_ENCODING_UTF8)
    Skia.sk_canvas_draw_text_blob(p.ctx, blob, Float32(left), down(p, y), paint)
    Skia.sk_textblob_unref(blob)
  end
end

const DENSE = 2   # the pixels to a px in a kept picture, as many as a Mac's screen has

"How a kept picture is drawn at another size: by straight lines between its pixels"
const SAMPLING = Skia.sk_sampling_options_t(0, false, Skia.sk_cubic_resampler_t(0f0, 0f0), Skia.SK_FILTER_MODE_LINEAR, Skia.SK_MIPMAP_MODE_NONE)

"""
A picture that a view draws once, and shows in each frame until what it's a
picture `of` changes. The paths of every turning rate are eighty lines, and
they change only with the bend. So they're kept, and a frame draws only the
one car over them.
"""
mutable struct Kept
  of::Any
  image::Any   # Skia's picture, or nothing before the first
end

"Let go of Skia's picture of `kept`"
free!(kept::Kept) = (kept.image === nothing || Skia.sk_image_unref(kept.image); kept.image = nothing)

"""
Draw the kept picture of the view `v` at `ui`. When it isn't a picture of `of`
at that size, `paint(paper)` draws it again first, on a Paper whose steps are
`k` px.
"""
show!(paint, ctx, v, of, ui::ConcreteRect, k) = begin
  kept = get!(() -> finalizer(free!, Kept(nothing, nothing)), v.of.parts, (Kept, v))
  w, h = max(1, round(Int, num(ui.width) * DENSE)), max(1, round(Int, num(ui.height) * DENSE))
  if kept.of != (of, w, h)
    free!(kept)
    info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_RGBA_8888, Skia.SK_ALPHA_TYPE_PREMUL, Int32(w), Int32(h)))
    surface = GC.@preserve info Skia.sk_surface_make_raster_n32_premul(pointer_from_objref(info), C_NULL)
    canvas = Skia.sk_surface_get_canvas(surface)
    Skia.sk_canvas_clear(canvas, 0x00000000)
    Skia.sk_canvas_scale(canvas, Float32(DENSE), Float32(DENSE))
    paint(Paper(canvas, 0.0, 0.0, k))
    kept.image = Skia.sk_surface_make_image_snapshot(surface)
    Skia.sk_surface_unref(surface)
    kept.of = (of, w, h)
  end
  from = Ref(Skia.sk_rect_t(0f0, 0f0, Float32(w), Float32(h)))
  to = Ref(Skia.sk_rect_t(Float32(num(ui.left)), Float32(num(ui.top)), Float32(num(ui.left + ui.width)), Float32(num(ui.top + ui.height))))
  inked(RGB(0, 0, 0)) do ink
    Skia.sk_canvas_draw_image_rect(ctx, kept.image, from, to, Ref(SAMPLING), ink, Skia.SRC_RECT_CONSTRAINT_FAST)
  end
end

"Draw what `paint` draws, but only the part of it that's in the rectangle `ui`: a car that swings wide leaves its picture, and its path must not cross the words over it"
inside(paint, ctx, ui::ConcreteRect) = begin
  Skia.sk_canvas_save(ctx)
  sides = Ref(Skia.sk_rect_t(Float32(num(ui.left)), Float32(num(ui.top)), Float32(num(ui.left + ui.width)), Float32(num(ui.top + ui.height))))
  Skia.sk_canvas_clip_rect_with_operation(ctx, sides, Skia.SK_CLIP_OP_INTERSECT, false)
  paint()
  Skia.sk_canvas_restore(ctx)
end

const RED = RGB(0.86, 0.14, 0.1)        # the car, and its path
const TARMAC = RGB(0.39, 0.39, 0.39)    # the road
const YELLOW = RGB(1.0, 0.86, 0.1)      # the line down its middle

"Draw the road `r`, and the line down its middle"
road!(p::Paper, r::Road, tarmac, paint) = begin
  xs, ys = middle(r)
  line(p, xs, ys, tarmac, LANE * p.k)
  line(p, xs, ys, paint, 1.0, dashes=(6, 5))
end

"Draw the car at the place (x, y) of the world. It faces `angle`."
car!(p::Paper, x, y, angle) = begin
  Skia.sk_canvas_save(p.ctx)
  Skia.sk_canvas_translate(p.ctx, across(p, x), down(p, y))
  Skia.sk_canvas_rotate_radians(p.ctx, Float32(angle))
  body = Paper(p.ctx, 0.0, 0.0, p.k)
  box(body, -8.2, -5.2, 16.4, 10.4, RGB(1, 1, 1), r=3.4 * p.k)   # a white edge, so that it shows on its own path
  box(body, -7, -4, 14, 8, RED, r=2.6 * p.k)
  box(body, 0.5, -3, 3.4, 6, RGB(0.26, 0.05, 0.04), r=1.0 * p.k)   # its windscreen, towards its front
  Skia.sk_canvas_restore(p.ctx)
end

"Draw the car where it is at step `i` of the drive `t`, counted from 0"
car!(p::Paper, t::Trip, i::Int) = car!(p, t.x[i+1], t.y[i+1], t.angle[i+1])

# --- the views ---------------------------------------------------------------------------------
#
# Each view is a component with the car as `of`. It has a `tall`, how tall its
# picture is in the world, where every picture is `WIDE` wide. `aim!` gets
# the place of the world that the mouse is at, and points the car at what's
# drawn there.

"A picture of a car"
abstract type View <: SemanticUI end

"How many px a step of the car is on the screen. The world is as wide as the block was in the last frame."
zoom(c::Car) = (r = rect(c); r === nothing ? 1.6 : clamp(num(r.width) / WIDE, 0.5, 2.4))

describe(v::View) = Box(width(grow=GrowType.Grow), height(px(round(tall(v) * zoom(v.of)))))

"The Paper of the view `v`, as it's drawn at `ui`: the world's top left corner is the view's"
Paper(ctx, ui::ConcreteRect, v::View) = Paper(ctx, num(ui.left), num(ui.top), min(num(ui.width) / WIDE, num(ui.height) / tall(v)))

"The place of the world of `v` that the mouse is at, when the window says the mouse is at `position`. It's nothing before the first frame."
spot(v::View, position) = begin
  r = rect(v)
  r === nothing && return nothing
  k = min(num(r.width) / WIDE, num(r.height) / tall(v))
  (num(position[1] - r.left) / k, num(position[2] - r.top) / k)
end

aim!(v::View, at) = handled

cursor(::View) = :crosshair
onmouse(v::View, ev::MouseMove) = begin
  at = spot(v, ev.position)
  at === nothing && return handled
  aim!(v, at)
  # A drag keeps each car that it goes over
  Keys.mouse_left in ev.window.keys && keep!(v.of)
  handled
end
onkey(v::View, ev::KeyPress{Keys.mouse_left}) = begin
  at = spot(v, ev.window.mouse)
  at === nothing && return handled
  aim!(v, at)
  keep!(v.of)
end

"The step of the drive `t` at which the car is nearest to the place `at` of a picture, or nothing when it's never near. `xs` and `ys` are where the picture draws each step."
nearest(xs, ys, at; within=32.0) = begin
  best, found = within, nothing
  for i in eachindex(xs)
    d = hypot(xs[i] - at[1], ys[i] - at[2])
    d < best && ((best, found) = (d, i - 1))
  end
  found
end

"Point the car of `v` at the step when it's nearest to the place `at`, or at none when it's never near"
aim_time!(v::View, xs, ys, at) = (i = nearest(xs, ys, at); i === nothing ? point!(v.of) : point!(v.of, time=i))

"Graphics: the car at one time, on its road. A click sets it off, and stops it."
@def mutable struct OneMoment <: View
  of::Any = nothing
end

tall(::OneMoment) = TALL
cursor(::OneMoment) = :hand
onmouse(v::OneMoment, ::MouseMove) = point!(v.of)
onkey(v::OneMoment, ::KeyPress{Keys.mouse_left}) = (go!(v.of); handled)

draw(ctx, size, ui::ConcreteRect, v::OneMoment) = begin
  c, p = v.of, Paper(ctx, ui, v)
  show!(paper -> road!(paper, trip(c).road, TARMAC, YELLOW), ctx, v, bend(c), ui, p.k)
  car!(p, trip(c), moment(c))
end

"Time: the path of the car through all time, with the car on it at one time. The mouse on the path puts the car there."
@def mutable struct WholeTrip <: View
  of::Any = nothing
end

tall(::WholeTrip) = TALL
aim!(v::WholeTrip, at) = (t = trip(v.of); aim_time!(v, t.x, t.y, at))

draw(ctx, size, ui::ConcreteRect, v::WholeTrip) = begin
  c, p = v.of, Paper(ctx, ui, v)
  t = trip(c)
  show!(ctx, v, (turn(c), bend(c)), ui, p.k) do paper
    road!(paper, t.road, TARMAC, YELLOW)
    line(paper, t.x, t.y, RED, 1.6)
  end
  car!(p, t, moment(c))
end

const RATES = 0:0.125:10   # the turning rates whose paths the Algorithm level draws
const BENDS = 4:2:60       # the bends whose paths the Data level draws

"The colour of one path among many: where more of them lie, the picture is darker"
faint(v::View) = RGBA(RGB(theme(v).accent), 0.14)

"Algorithm: the path for every turning rate, on the one road. The car's own path is red among them."
@def mutable struct EveryRate <: View
  of::Any = nothing
end

tall(::EveryRate) = TALL
aim!(v::EveryRate, at) = (t = trip(v.of); aim_time!(v, t.x, t.y, at))

draw(ctx, size, ui::ConcreteRect, v::EveryRate) = begin
  c, p = v.of, Paper(ctx, ui, v)
  look = theme(v)
  show!(ctx, v, (bend(c), look.track, look.accent), ui, p.k) do paper
    road!(paper, Road(bend(c)), look.track, look.surface)
    for rate in RATES
      t = trip(rate, bend(c))
      line(paper, t.x, t.y, faint(v), 1.0)
    end
  end
  t = trip(c)
  inside(() -> line(p, t.x, t.y, RED, 1.6), ctx, ui)
  car!(p, t, moment(c))
end

"The path of the drive `t` on a road that's drawn out straight: how far along the road the car is, and how far from its middle"
straight(t::Trip) = begin
  xs, ys = Float64[], Float64[]
  for i in 1:length(t)
    # A car that's far off the road can be nearer to another part of the bend than to its own. Such a step would draw a line back across the picture.
    isempty(xs) || t.along[i] - xs[end] >= -80 || continue
    push!(xs, t.along[i])
    push!(ys, t.offset[i] + TALL / 2)
  end
  xs, ys
end

"Data: the path for every bend, each on its own road drawn out straight, so that they lie on one another. The car's own path is red."
@def mutable struct EveryBend <: View
  of::Any = nothing
end

tall(::EveryBend) = TALL
aim!(v::EveryBend, at) = (t = trip(v.of); aim_time!(v, t.along, t.offset .+ TALL / 2, at))

draw(ctx, size, ui::ConcreteRect, v::EveryBend) = begin
  c, p = v.of, Paper(ctx, ui, v)
  look = theme(v)
  show!(ctx, v, (turn(c), look.track, look.accent), ui, p.k) do paper
    box(paper, 0, TALL / 2 - LANE / 2, WIDE, LANE, look.track)
    line(paper, [0, WIDE], [TALL / 2, TALL / 2], look.surface, 1.0, dashes=(6, 5))
    # The bend of every road is drawn over the same half of the picture
    for (x, name) in ((20, "the bend begins"), (20 + WIDE / 4, "its top"), (20 + WIDE / 2, "the bend ends"))
      line(paper, [x, x], [TALL / 2 + LANE / 2 + 2, TALL / 2 + LANE / 2 + 8], look.dim, 1.0)
      say(paper, name, x, TALL / 2 + LANE / 2 + 8 + (SMALL + 2) / paper.k, look.dim, look.family, align=0.5)
    end
    for b in BENDS
      line(paper, straight(trip(turn(c), b))..., faint(v), 1.0)
    end
  end
  t = trip(c)
  inside(() -> line(p, straight(t)..., RED, 1.6), ctx, ui)
  i = moment(c) + 1
  dot(p, t.along[i], t.offset[i] + TALL / 2, 4.5, RED, edge=1.5, around=RGB(1, 1, 1))
end

const PLOT_RATES = 0:0.1:10   # the turning rates that have a bar, and a row of squares
const PLOT_BENDS = 0:1:90     # the bends that have a bar, and a column of squares
const BARS = 360.0            # how wide the bars are together, in the world
const BAR_TOP = 18.0          # how far down the world the top of the tallest bar is
const BAR_FOOT = 112.0        # how far down the bars stand
const QUICK = 350             # a bar is this many steps at its foot

"""
The steps to the finish line as a bar for each value of one number, with the
other as the car has it. `over` says which number has the bars: `:turn` for
every turning rate, or `:bend` for every bend. The car's own bar is red. The
mouse on a bar shows the car that the bar stands for.
"""
@def mutable struct StepsPlot <: View
  of::Any = nothing
  over::Symbol = :turn
end

tall(::StepsPlot) = 130.0
"The values that have a bar in `v`"
spread(v::StepsPlot) = v.over == :turn ? PLOT_RATES : PLOT_BENDS
"The most steps that a bar of `v` shows: a car on a tight bend takes longer than any car on the bend that the block starts with"
slow(v::StepsPlot) = v.over == :turn ? 750 : 1000
"The steps of the car that bar `i` of `v` stands for"
steps(v::StepsPlot, i::Int) = v.over == :turn ? steps(spread(v)[i], bend(v.of)) : steps(turn(v.of), spread(v)[i])
"The bar of `v` that stands for the car as it shows now"
own(v::StepsPlot) = (vs = spread(v); clamp(round(Int, ((v.over == :turn ? turn(v.of) : bend(v.of)) - first(vs)) / step(vs)) + 1, 1, length(vs)))
"How far down the world the top of a bar for `n` steps is"
bar_top(v::StepsPlot, n) = BAR_FOOT - (BAR_FOOT - BAR_TOP) * clamp((n - QUICK) / (slow(v) - QUICK), 0.02, 1)

aim!(v::StepsPlot, at) = begin
  vs = spread(v)
  value = vs[clamp(floor(Int, at[1] / (BARS / length(vs))) + 1, 1, length(vs))]
  v.over == :turn ? point!(v.of, turn=value) : point!(v.of, bend=value)
end

draw(ctx, size, ui::ConcreteRect, v::StepsPlot) = begin
  c, p = v.of, Paper(ctx, ui, v)
  look = theme(v)
  vs = spread(v)
  wide = BARS / length(vs)
  bar(paper, i, colour) = (y = bar_top(v, steps(v, i)); box(paper, (i - 1) * wide, y, wide - 1 / paper.k, BAR_FOOT - y, colour))
  show!(ctx, v, (v.over, v.over == :turn ? bend(c) : turn(c), look.line, look.dim), ui, p.k) do paper
    foreach(i -> bar(paper, i, look.line), eachindex(vs))
    note(args...; kw...) = say(paper, args..., look.dim, look.family; kw...)
    # The numbers of steps are at the right of the bars, and each tenth value has its angle under its bar
    for n in 400:(v.over == :turn ? 100 : 200):slow(v)
      note(string(n), BARS + 6, bar_top(v, n) + SMALL * 0.36 / paper.k)
    end
    for i in 1:10:length(vs)
      note(degrees(vs[i]), (i - 0.5) * wide, BAR_FOOT + (SMALL + 3) / paper.k, align=0.5)
    end
    note("steps to the finish line, for each " * (v.over == :turn ? "turning rate" : "bend"), WIDE, (SMALL - 1) / paper.k, align=1)
  end
  i = own(v)
  bar(p, i, RED)
  # Over the car's own bar, what it stands for
  n = steps(v, i)
  told = "$(degrees(vs[i])): " * (n < MOST ? "$n steps" : "never there")
  say(p, told, (i - 0.5) * wide, bar_top(v, n) - 6 / p.k, look.text, look.family, align=0.5, behind=look.surface)
end

const GRID = zeros(Int, length(PLOT_RATES), length(PLOT_BENDS))   # the steps to the finish line for each turning rate and each bend
const COLUMNS = Ref(0)                                            # how many of its columns are worked out
const CELL = (4.0, 2.0)                                           # how wide and how tall a square is, in the world
const GRID_AT = (34.0, 16.0)                                      # where the top left corner of the squares is

"Work out more columns of the grid, for `spend` seconds at the most, so that the window never waits. True when every column is done."
fill_grid!(spend=0.008) = begin
  from = time()
  while COLUMNS[] < size(GRID, 2) && time() - from < spend
    j = COLUMNS[] + 1
    for (i, rate) in enumerate(PLOT_RATES)
      GRID[i, j] = steps(rate, PLOT_BENDS[j])
    end
    COLUMNS[] = j
  end
  COLUMNS[] == size(GRID, 2)
end

"The colour of a square for a car that takes `n` steps: from red for the quickest, through black, to white for one that never gets there"
heat(n) = begin
  mix(a, b, from, to) = a + (b - a) * clamp((n - from) / (to - from), 0, 1)
  n < 460 ? RGB(mix(1, 0, 400, 460), 0, 0) : n < 580 ? (g = mix(0, 0.78, 460, 580); RGB(g, g, g)) : (g = mix(0.78, 1, 580, MOST); RGB(g, g, g))
end

"Everything: a square for each turning rate and each bend, coloured by the steps to the finish line. The car's own square has a ring."
@def mutable struct Everything <: View
  of::Any = nothing
end

tall(::Everything) = GRID_AT[2] + CELL[2] * length(PLOT_RATES) + 32

describe(v::Everything) = begin
  # The grid is worked out a few columns in each frame
  fill_grid!() || redraw_in!(v, 0)
  Box(width(grow=GrowType.Grow), height(px(round(tall(v) * zoom(v.of)))))
end

aim!(v::Everything, at) = begin
  column = clamp(floor(Int, (at[1] - GRID_AT[1]) / CELL[1]) + 1, 1, length(PLOT_BENDS))
  row = clamp(length(PLOT_RATES) - floor(Int, (at[2] - GRID_AT[2]) / CELL[2]), 1, length(PLOT_RATES))
  point!(v.of, turn=PLOT_RATES[row], bend=PLOT_BENDS[column])
end

draw(ctx, size, ui::ConcreteRect, v::Everything) = begin
  c, p = v.of, Paper(ctx, ui, v)
  look = theme(v)
  rows = length(PLOT_RATES)
  foot = GRID_AT[2] + CELL[2] * rows
  # The slowest turning rate is the bottom row
  corner(i, j) = (GRID_AT[1] + (j - 1) * CELL[1], foot - i * CELL[2])
  show!(ctx, v, (COLUMNS[], look.dim), ui, p.k) do paper
    for j in 1:COLUMNS[], i in 1:rows
      box(paper, corner(i, j)..., CELL..., heat(GRID[i, j]))
    end
    note(args...; kw...) = say(paper, args..., look.dim, look.family; kw...)
    for i in 11:10:rows
      note(degrees(PLOT_RATES[i]), GRID_AT[1] - 5, corner(i, 1)[2] + CELL[2] / 2 + SMALL * 0.36 / paper.k, align=1)
    end
    for j in 11:10:length(PLOT_BENDS)
      note(degrees(PLOT_BENDS[j]), corner(1, j)[1] + CELL[1] / 2, foot + (SMALL + 3) / paper.k, align=0.5)
    end
    note("turning rate, up the side", 0, (SMALL - 1) / paper.k)
    note("bend, along the foot", WIDE, foot + (2SMALL + 6) / paper.k, align=1)
  end
  i = clamp(round(Int, turn(c) / step(PLOT_RATES)) + 1, 1, rows)
  j = clamp(round(Int, bend(c) / step(PLOT_BENDS)) + 1, 1, length(PLOT_BENDS))
  x, y = corner(i, j) .+ CELL ./ 2
  dot(p, x, y, 6.0, RGBA(0, 0, 0, 0), edge=3.0, around=RGB(1, 1, 1))
  dot(p, x, y, 6.0, RGBA(0, 0, 0, 0), edge=1.4, around=RGB(0.1, 0.1, 0.1))
end

# --- the block ---------------------------------------------------------------------------------

"The view of the kind `T` of the car `c`, kept between frames. `settings` are its own, like which number a plot is over."
part(c::Car, T; settings...) = get!(() -> T(; of=c, settings...), c.parts, (T, values(settings)))

"The views that show the car `c` at its level, from the top down. A level over the car's path shows the path too, so that a step down is in sight."
views(c::Car) =
  c.level == 1 ? (part(c, OneMoment),) :
  c.level == 2 ? (part(c, WholeTrip),) :
  c.level == 4 ? (part(c, Everything), part(c, WholeTrip)) :
  c.way == 1 ? (part(c, EveryRate), part(c, StepsPlot, over=:turn)) :
               (part(c, WholeTrip), part(c, EveryBend), part(c, StepsPlot, over=:bend))

"The numbers that the level of `c` still has, which a slider sets. The others are left out there, and the mouse points at them."
held(c::Car) = c.level == 1 ? (:time, :turn, :bend) : c.level == 2 ? (:turn, :bend) : c.level == 4 ? () : c.way == 1 ? (:bend,) : (:turn,)

"What the car `c` is, in words: each number that has no slider at its level, and how long the drive is"
words(c::Car) = begin
  n, has = length(trip(c)), held(c)
  said = String[]
  :time in has || push!(said, "Step $(moment(c)) of $(n - 1).")
  :turn in has || push!(said, "The car turns by $(degrees(turn(c))) at a step.")
  :bend in has || push!(said, "The road bends by $(degrees(bend(c))).")
  push!(said, n < MOST ? "The drive is $n steps long." : "The car never gets to the finish line.")
  join(said, " ")
end

"The button that sets the car off and stops it"
@def mutable struct GoButton <: SemanticUI
  of::Any = nothing
end

describe(b::GoButton) = Box(width(24px), height(24px), radius(12px), background(ishovered(b) ? theme(b).hover : theme(b).track))
cursor(::GoButton) = :hand
onkey(b::GoButton, ::KeyPress{Keys.mouse_left}) = (go!(b.of); handled)

# A triangle while the car stands, and two bars while it drives
draw(ctx, size, ui::ConcreteRect, b::GoButton) = begin
  p = Paper(ctx, num(ui.left + ui.width / 2), num(ui.top + ui.height / 2), 1.0)
  ink = theme(b).text
  b.of.began > 0 && return (box(p, -4.5, -5, 3.2, 10, ink); box(p, 1.3, -5, 3.2, 10, ink))
  shape = Skia.sk_path_new()
  Skia.sk_path_move_to(shape, across(p, -3.5), down(p, -5.5))
  Skia.sk_path_line_to(shape, across(p, 5.5), down(p, 0))
  Skia.sk_path_line_to(shape, across(p, -3.5), down(p, 5.5))
  Skia.sk_path_close(shape)
  inked(paint -> Skia.sk_canvas_draw_path(ctx, shape, paint), ink)
  Skia.sk_path_delete(shape)
end

"The slider of the car `c` for the number `name`, with what it's called. A change goes into the car, and Ladder writes it into the block."
slider(c::Car, name::Symbol) = begin
  s = get!(c.parts, name) do
    name == :time ? Slider(min=0.0, step=1.0, format=v -> "step $(round(Int, v))", onchange=s -> (park!(c); c.time = round(Int, s.value); changed!(c))) :
    name == :turn ? Slider(min=0.0, max=10.0, step=0.1, format=degrees, onchange=s -> (c.turn = round(s.value, digits=1); changed!(c))) :
                    Slider(min=0.0, max=90.0, step=1.0, format=degrees, onchange=s -> (c.bend = round(s.value); changed!(c)))
  end
  name == :time && (s.max = Float64(length(trip(c)) - 1))
  s.value = name == :time ? Float64(moment(c)) : name == :turn ? c.turn : c.bend
  called = name == :time ? "Time" : name == :turn ? "Turning rate" : "Bend"
  Row(width(grow=GrowType.Grow), height(28px), child_gap=10px, Alignment.Center,
      Box(width(112px), Alignment.Start, Text(called, size=13px, color=theme(c).dim)),
      (name == :time ? (get!(() -> GoButton(of=c), c.parts, GoButton),) : ())...,
      s)
end

describe(c::Car) = begin
  # Nothing is pointed at once the mouse has left the block
  ishovered(c) || empty!(c.pointed)
  roll!(c)
  Column(width(grow=GrowType.Grow), Alignment.Start, padding(0px, 6px), child_gap=8px,
         views(c)...,
         Box(width(grow=GrowType.Grow), Alignment.Start, Text(words(c), size=13px, color=theme(c).dim, wrap=WrapMode.words)),
         (slider(c, name) for name in held(c))...)
end

# The mouse on the sliders, or on the words, points at nothing
onmouse(c::Car, ::MouseMove) = (empty!(c.pointed); nothing)
