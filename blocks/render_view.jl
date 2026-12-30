# The view of a `render` block: a picture of a SolidCraft design's bodies, as a photograph of the real part would be
#
# A code block in the language `render` shows some of the bodies of a
# SolidCraft design, or all of them, lit and shaded as a photographer would
# light the real part: soft light, reflections in metal and in paint, edges
# that catch the light, and a shadow on the page under it. Its first line
# names the design, and its line `bodies:` names the bodies to show:
#
#     ```render
#     downlight.sc
#     bodies: Housing, Diffuser, Clip, Clip (2)
#     ```
#
# Without the line `bodies:`, it shows every body that the design shows. A
# body's name is what SolidCraft calls it in the design's list of bodies, in
# any capitals. A `*` in a name stands for any letters, so `LED*` is every
# body whose name starts with LED. A name with a comma in it is in double
# quotes, or on a line `body:` of its own, which holds one whole name. The picture can't be changed. The design's file can: the
# block's second button goes to it, and when the file changes, Ladder renders
# the picture again. While it does, a spinner turns in the top right corner
# of the picture that shows. The picture has a block's round corners.
#
# A drag on the picture turns the part freely, as a trackball turns it. While
# it turns, the picture follows the camera: the card sends it straight to the
# window, with the few rays that it can send in a frame's time, so it's a
# little grainy. When the mouse lets go, the block gets a line like
# `view: -35°, 22°` (or with a third roll angle when rolled), which says where
# the camera is: degrees round the part from its front, degrees up from level,
# and degrees rolled round the line of sight. Ladder then renders the whole
# picture from there. A double click takes the line out, so the camera goes
# back where it starts. A line `aspect: 16:9` gives the picture another shape:
# 3:2 is its own.
#
# With ⌘ held, the wheel or two fingers on the trackpad zoom the picture round
# the place under the mouse, and so does a pinch. The picture follows the
# camera while they do. When the wheel rests, the block gets a line like
# `zoom: 250% at 12%, -30%`: how much bigger than the picture that fits all
# of the part, and where the middle of the picture is in that one, across and
# up, as shares of half its width and height. A zoom is a longer lens: the
# camera stays where it is. It goes no further out than the picture that fits
# all, and a double click takes the line out too.
#
# The button beside the block's top right corner turns motion mode on. The
# picture then goes on following the camera when the mouse lets go, and Ladder
# renders no whole picture between the drags. A camera that stands still gets
# more rays in each frame, so the picture gets clean. The button turns motion
# mode off again: the block gets its line `view:`, and Ladder renders the
# whole picture.
#
# The design takes the page's numbers, as a design in a `view` block does: a
# parameter of the design that has the name of a sum on the page gets the
# sum's value. The file keeps its own values.
#
# How the picture is made, and where it's kept, is in cad/render.jl. SolidCraft
# gives the bodies, and Ladder's own ray tracer (cad/trace.jl) renders them on
# the Mac's graphics card. A page that opens again shows the picture that each
# block showed last at once, and Ladder renders a new one only when the design
# or the page's numbers have changed since.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl" Keys KeyPress KeyRelease MouseMove onkey onmouse onscroll
@use "github.com/jkroso/UI.jl" padding background px Box Stack Column Row Text Image width height GrowType Alignment radius SemanticUI ConcreteRect describe draw handled cursor redraw_in! window_of forget_image! with_round_clip rect MouseScroll Pinch onpinch
@use Colors: RGBA
@use Skia
@use "../cad/render" => Renders
@use "../cad/trace" => Tracer
@use "../cad/design" => Models
@use "../html" escape
@use Base64: base64encode
@use "../base" exports...
@use "../window/fill_view" exports...
@use "./live_view" exports...
@use "./view_block" exports...
@use "../window/showed_before" in_tab!

export RENDER, RenderView, RenderShot, render_html, FIRST_VIEW

const RENDER = "render"

push!(BLOCK_ICONS, "camera", "camera-video")

"Where the camera starts: degrees round the part from its front, to the left, and degrees up from level"
const FIRST_VIEW = (-35.0, 22.0)

"The picture's width over its height, when the block has no line `aspect:`"
const FIRST_ASPECT = 1.5

"How many px wide the picture is rendered: enough for a page's text on a screen with two px for each of the page's"
const PICTURE_WIDE = 1600

"Degrees that a drag turns the part for each px that the mouse moves"
const TURN = 0.4

"The most that the picture zooms in, as times the picture that fits all of the part. It zooms out no further than that picture."
const MOST_RENDER_ZOOM = 20.0

"How many seconds the wheel rests before the block's line `zoom:` says where it zoomed to"
const ZOOM_REST = 0.4

"A picture of some of a SolidCraft design's bodies, in the page"
@def mutable struct RenderView <: SemanticUI
  n::Int = 0                               # its place among the page's `render` blocks
  first::Int = 0                           # the lines of its block, when the page was last laid out
  last::Int = 0
  lines::Any = nothing                     # the lines that it was last read from
  parts::Dict{Any,Any} = Dict{Any,Any}()
  target::String = ""                      # the whole path of the design that its first line names, or ""
  bodies::Vector{String} = String[]        # what its line `bodies:` names, or none for every body that the design shows
  view::Union{NTuple{2,Float64},NTuple{3,Float64}} = FIRST_VIEW   # what its line `view:` says
  zoom::Tracer.Zoom = Tracer.NO_ZOOM       # what its line `zoom:` says: see `Tracer.Zoom`
  aspect::Float64 = FIRST_ASPECT           # what its line `aspect:` says
  lights::Vector{Renders.Light} = Renders.Light[]   # what its `light:` lines say
  studio::Union{Float64,Nothing} = nothing # what its line `studio:` says, or nothing for default
  job::Any = nothing                       # the picture that's asked for now, a `Renders.Job`, or nothing
  made::Any = nothing                      # the `Renders.Job` whose picture shows, or which says why none does
  asked::Any = nothing                     # what the last picture was asked for: see `wanted`
  turning::Any = nothing                   # where a drag has turned the camera to, until the block's line says so, or nothing
  zooming::Any = nothing                   # where ⌘ and the wheel, or a pinch, have zoomed the camera to, until the block's line says so, or nothing
  zoomed::Float64 = 0.0                    # when they last zoomed it
  moving::Bool = false                     # motion mode is on: the picture follows the camera between the drags too
  live::Any = nothing                      # the picture that follows the camera, a `Renders.Live`, while a drag or motion mode goes on
  followed::Any = nothing                  # its last picture, a `Followed`, which shows until the whole picture from there comes
end

"A picture that followed the camera, as the window draws it"
mutable struct Followed
  image::Ptr{Cvoid}                        # Skia's image of it
  size::Tuple{Int,Int}                     # its width and height in px
  view::Tracer.Quat                        # where the camera was
  zoom::Tracer.Zoom                        # how it zoomed
  rays::Int                                # how many rays each pixel had
end

"The picture of a `render` block, which a drag turns"
@def mutable struct RenderShot <: SemanticUI
  of::Any = nothing
  grab::Any = nothing                      # where the mouse was on the last move of a drag
  clicked::Float64 = 0.0                   # when it was last pressed, to know two clicks
end

"A line of a `render` block that says what shows, like `bodies: Pin`: its name and what it says, or nothing"
render_option(line) = begin
  m = match(r"^\s*(bodies|body|view|zoom|aspect|light|lights|studio)\s*:\s*(.*?)\s*$"i, line)
  m === nothing ? nothing : (lowercase(m[1]), String(m[2]))
end

"Default colour and brightness for a `light:` line that leaves them out: 3000 K warm white"
const FIRST_LIGHT_TEMP = 3000.0
const FIRST_LIGHT_POWER = 300.0

srgb_linear(x::Float64) = x <= 0.04045 ? x / 12.92 : ((x + 0.055) / 1.055)^2.4

"Parse a hex colour like `#ffcc66` to linear RGB, or nothing"
hex_colour(s::AbstractString) = begin
  m = match(r"^#([0-9a-fA-F]{6})$", strip(s))
  m === nothing && return nothing
  h = m[1]
  rgb = ntuple(i -> srgb_linear(parse(Int, h[2i-1:2i]; base=16) / 255.0), 3)
  lum = max(1e-6, 0.2126 * rgb[1] + 0.7152 * rgb[2] + 0.0722 * rgb[3])
  (Float32(rgb[1] / lum), Float32(rgb[2] / lum), Float32(rgb[3] / lum))
end

"""
Parse a `light:` line such as `*phosphor*, 3000K, 300` or `LED*, #ffaa44, 150`.
Returns `(pattern, linear_rgb)` or nothing when no body name is given.
"""
light_of(text) = begin
  parts = bodies_of(text)
  isempty(parts) && return nothing
  pat = parts[1]
  colour = Tracer.kelvin(FIRST_LIGHT_TEMP)
  power = FIRST_LIGHT_POWER
  for tok in parts[2:end]
    s = strip(tok)
    if (m = match(r"^(\d+(?:\.\d+)?)\s*k$"i, s)) !== nothing
      colour = Tracer.kelvin(parse(Float64, m[1]))
    elseif (c = hex_colour(s)) !== nothing
      colour = c
    elseif (m = match(r"^(\d+(?:\.\d+)?)$", s)) !== nothing
      power = parse(Float64, m[1])
    end
  end
  (pat, (Float32(colour[1] * power), Float32(colour[2] * power), Float32(colour[3] * power)))
end

"Parse a `studio:` brightness line such as `0.5` or `60%`, or nothing"
studio_of(text) = begin
  s = strip(text)
  if (m = match(r"^(\d+(?:\.\d+)?)\s*%$", s)) !== nothing
    return clamp(parse(Float64, m[1]) / 100.0, 0.0, 4.0)
  elseif (m = match(r"^(\d+(?:\.\d+)?)$", s)) !== nothing
    return clamp(parse(Float64, m[1]), 0.0, 4.0)
  end
  nothing
end

"""
The names that a line `bodies:` gives, like `Housing, Clip (2)`: they're
between its commas. A name with a comma of its own is in double quotes, like
`"Strap, top 1", Deck`.
"""
bodies_of(text) = String[strip(something(m[1], m[2])) for m in eachmatch(r"\"([^\"]*)\"|([^,\"]+)", text) if !isempty(strip(something(m[1], m[2])))]

"The two or three angles that a line `view:` says, like -35°, 22° or -35°, 22°, 15°, in degrees, or nothing"
view_of(text) = begin
  numbers = [parse(Float64, replace(m.match, '−' => '-')) for m in eachmatch(r"[-−]?\d+(?:\.\d+)?", text)]
  length(numbers) == 2 ? (numbers[1], numbers[2]) :
  length(numbers) == 3 ? (numbers[3] == 0 ? (numbers[1], numbers[2]) : (numbers[1], numbers[2], numbers[3])) :
  nothing
end

"Whole degrees in (-180, 180]"
whole_deg(a) = (d = round(Int, mod(a + 180, 360) - 180); d == -180 ? 180 : d)

"The line `view:` for the camera at `view`, in whole degrees, omitting roll when level"
view_line(view) = begin
  turn, tilt, roll = Tracer.angles(Tracer.orient(view))
  p = round(Int, tilt)
  t = p == 90 ? whole_deg(turn - roll) : p == -90 ? whole_deg(turn + roll) : whole_deg(turn)
  r = abs(p) == 90 ? 0 : whole_deg(roll)
  r == 0 ? "view: $(t)°, $(p)°" : "view: $(t)°, $(p)°, $(r)°"
end

"""
`zoom` as far as it can go: no further in than `MOST_RENDER_ZOOM`, no further out
than the picture that fits all of the part, and only as far to a side as
that picture goes.
"""
fit_zoom((z, x, y)) = begin
  z = clamp(Float64(z), 1.0, MOST_RENDER_ZOOM)
  room = 1 - 1 / z
  (z, clamp(Float64(x), -room, room), clamp(Float64(y), -room, room))
end

"""
The zoom that a line `zoom:` says, like `250%`, or `250% at 12%, -30%` for a
picture whose middle is 12% of the way to the right edge and 30% of the way
to the bottom edge of the picture that fits all, or nothing
"""
zoom_of(text) = begin
  numbers = [parse(Float64, replace(m.match, '−' => '-')) for m in eachmatch(r"[-−]?\d+(?:\.\d+)?", text)]
  length(numbers) == 1 ? fit_zoom((numbers[1] / 100, 0.0, 0.0)) :
  length(numbers) == 3 ? fit_zoom((numbers[1] / 100, numbers[2] / 100, numbers[3] / 100)) :
  nothing
end

"A share as a percentage with no more than one place after the point, like `12%` or `-30.5%`"
percent(x) = (p = round(100x, digits=1) + 0.0; p == round(p) ? "$(round(Int, p))%" : "$(p)%")

"The line `zoom:` for `zoom`, or nothing for the picture that fits all of the part"
zoom_line(zoom) = begin
  whole = round(Int, 100fit_zoom(zoom)[1])
  whole == 100 && return nothing
  # The middle goes no further to a side than the zoom that the line says lets it
  _, x, y = fit_zoom((whole / 100, zoom[2], zoom[3]))
  round(1000x) == 0 && round(1000y) == 0 ? "zoom: $(whole)%" : "zoom: $(whole)% at $(percent(x)), $(percent(y))"
end

reread!(v::RenderView, lines) = begin
  lines == v.lines && return v
  v.lines = lines
  e = editor(v)
  v.target = view_target(e, String[l for l in lines if render_option(l) === nothing])
  v.bodies, v.view, v.zoom, v.aspect, v.lights, v.studio = String[], FIRST_VIEW, Tracer.NO_ZOOM, FIRST_ASPECT, Renders.Light[], nothing
  for l in lines
    o = render_option(l)
    o === nothing && continue
    name, text = o
    if name == "body"
      isempty(strip(text)) || push!(v.bodies, strip(text))
    elseif name == "bodies"
      append!(v.bodies, bodies_of(text))
    elseif name == "view"
      view = view_of(text)
      view === nothing || (v.view = view)
    elseif name == "zoom"
      zoom = zoom_of(text)
      zoom === nothing || (v.zoom = zoom)
    elseif name == "light" || name == "lights"
      lt = light_of(text)
      lt === nothing || push!(v.lights, lt)
    elseif name == "studio"
      st = studio_of(text)
      st === nothing || (v.studio = st)
    else
      a = aspect_of(text)
      a > 0 && (v.aspect = clamp(a, 0.25, 4.0))
    end
  end
  v
end

"The parameters that the design of `v` names in its file, read again only when the file has changed"
design_params(v::RenderView) = begin
  at = isfile(v.target) ? mtime(v.target) : 0.0
  had = get(v.parts, :params, nothing)
  had !== nothing && had[1] == (v.target, at) && return had[2]
  list = Models.file_params(v.target)
  v.parts[:params] = ((v.target, at), list)
  list
end

"How big the picture of `v` is rendered, in px"
picture_size(v::RenderView) = (PICTURE_WIDE, round(Int, PICTURE_WIDE / v.aspect))

"""
What the picture of `v` is asked for: the design's file and when it last
changed, the bodies, where the camera is, the picture's size, the values
that the page's numbers give the design's parameters, its lights and studio,
and the camera's zoom. Ladder renders it again when any of them changes.
Nothing while the page hasn't given the block its numbers yet.
"""
wanted(v::RenderView, e) = begin
  given = page_changes(v, e)
  given === nothing && return nothing
  (v.target, mtime(v.target), copy(v.bodies), v.view, picture_size(v), given, copy(v.lights), v.studio, v.zoom)
end

"True while a drag, the wheel or motion mode moves the camera of `v`, and the picture follows it"
camera_moves(v::RenderView) = v.moving || v.turning !== nothing || v.zooming !== nothing

"""
The values that the page's numbers give the parameters of the design of `v`,
as `Models.changes` makes them, or nothing while the page's run hasn't given
the block its numbers yet. A page that runs from the top down gives them
with `block_take!`. Any other page has them as its lines are laid out.
"""
page_changes(v::RenderView, e) = begin
  e.buf.path == v.target && return Dict{String,String}()
  if page_runs(e)
    isempty(param_names(v.target)) && return Dict{String,String}()
    got = get(v.parts, :given, nothing)
    # Numbers given to the block that had this place before don't count
    (got === nothing || got.lines != v.lines) && return nothing
    params = design_params(v)
    hit = get(v.parts, :page_changes, nothing)
    hit !== nothing && hit[1] === got && hit[2] === params && return hit[3]
    out = Models.changes(params, got.values)
    v.parts[:page_changes] = (got, params, out)
    return out
  end
  sums = design_sums(e, v.target)
  isempty(sums) ? Dict{String,String}() : Models.changes(design_params(v), sums)
end

"True when the camera of `v` has moved since the picture of the job `j` was asked for"
left_behind(v::RenderView, j) =
  camera_moves(v) || j.view != Renders.canonical_view(v.view) || j.zoom != Renders.canonical_zoom(v.zoom)

"""
Keep the picture of `v` as its block and its design are now. Ladder renders
one picture at a time, and the picture that shows stays until the next has
come. A picture that can't be made leaves the last one, and the block says
why. A picture that's on its way when the camera moves is of where the camera
was, so it stops and never shows. The bodies that SolidCraft is still writing
for it are the same from anywhere, so it goes on until it has them.
"""
keep_up!(v::RenderView, e) = begin
  j = v.job
  if j !== nothing
    Renders.tick!(j)
    if j.stage != :design && isempty(j.problem) && left_behind(v, j)
      Renders.close!(j)
      v.job = v.asked = nothing
    elseif j.done
      v.job = nothing
      made!(v, j, e)
    end
  end
  if v.job === nothing && !camera_moves(v)
    want = wanted(v, e)
    if want === nothing
      # Until the page's numbers come, the block shows the picture that it showed last
      v.made === nothing && recall!(v, e)
    elseif want != v.asked
      v.asked = want
      v.job = Renders.start(v.target; bodies=want[3], view=want[4], size=want[5], changes=want[6], lights=want[7], studio=want[8], zoom=want[9])
      v.job.done && (made!(v, v.job, e); v.job = nothing)
    end
  end
  follow!(v, e)
  v.job === nothing || redraw_in!(v, 0.05)
  v
end

"""
Show the picture that the page of `v` showed last of its bodies, from where
its camera is, if Ladder still has it. It's looked for once for each set of
bodies, camera and size.
"""
recall!(v::RenderView, e) = begin
  key = (v.target, copy(v.bodies), v.view, v.zoom, picture_size(v), copy(v.lights), v.studio)
  get(v.parts, :recalled, nothing) == key && return v
  v.parts[:recalled] = key
  j = Renders.recall(e.buf.path, v.target, v.bodies, v.view, picture_size(v); lights=v.lights, studio=v.studio, zoom=v.zoom)
  j === nothing || (v.made = j)
  v
end

"""
Show the picture of the finished job `j` in `v`. A job that failed leaves the
picture that showed, and says why. The picture that it replaces gives back
its pixels, which a page with many turns would else keep. The page notes the
picture, to show it at once when it opens again.
"""
made!(v::RenderView, j, e) = begin
  old = v.made
  v.made = j
  if !isempty(j.out)
    Renders.remember!(e.buf.path, j)
    forget_followed!(v)
    old === nothing || isempty(old.out) || old.out == j.out || try forget_image!(old.out) catch end
  elseif old !== nothing && !isempty(old.out)
    # The picture that showed stays, under the reason for the new one
    v.made = old
    v.parts[:problem] = j.problem
  end
  isempty(j.out) || delete!(v.parts, :problem)
  redraw_in!(v, 0)
  v
end

"""
The glTF file of the bodies that `v` shows now, with the page's numbers, when
Ladder has it. Else SolidCraft is asked for the bodies, and it's nothing
until they come.
"""
followed_bodies(v::RenderView, e) = begin
  want = wanted(v, e)
  want === nothing && return nothing
  model = Renders.model_path(want[1], want[3], want[6])
  isfile(model) && (delete!(v.parts, :bodies); return model)
  j = get(v.parts, :bodies, nothing)
  if j === nothing || j.model != model
    j === nothing || Renders.close!(j)
    j = v.parts[:bodies] = Renders.bodies(v.target; bodies=want[3], changes=want[6])
  end
  Renders.tick!(j)
  j.done ? (isempty(j.problem) || (v.parts[:problem] = j.problem)) : redraw_in!(v, 0.05)
  nothing
end

"""
While a drag turns the camera of `v`, the wheel zooms it, and in motion mode,
keep a picture that follows the camera, and show each picture that the card
makes of it. The window draws again at once while the card works, so the
camera moves at the window's full speed.
"""
follow!(v::RenderView, e) = begin
  l = v.live
  if !camera_moves(v)
    l === nothing || (Renders.close!(l); v.live = nothing)
    return v
  end
  model = followed_bodies(v, e)
  size = picture_size(v)
  # The design or the page's numbers have changed, or the picture's shape or lights have
  if l !== nothing && model !== nothing && (l.model != model || l.size != size || l.lights != v.lights || l.studio != v.studio)
    Renders.close!(l)
    v.live = l = nothing
  end
  l === nothing && model !== nothing && (v.live = l = Renders.Live(model, size; lights=v.lights, studio=v.studio, materials=Renders.design_materials(v.target)))
  l === nothing && return v
  view = v.turning === nothing ? Tracer.orient(v.view) : v.turning
  Renders.step!(l, view, something(v.zooming, v.zoom)) do pixels, size, rays
    forget_followed!(v)
    v.followed = Followed(image_of(pixels, size), size, l.view, l.zoom, rays)
  end
  isempty(l.problem) || (v.parts[:problem] = l.problem)
  Renders.busy(l) && redraw_in!(v, 0)
  v
end

"Skia's image of the pixels of a picture `size` px, as the ray tracer gives them to a window. It copies them."
image_of(pixels, size) = begin
  w, h = size
  info = Ref(Skia.sk_image_info_t(C_NULL, Skia.SK_COLOR_TYPE_RGBA_8888, Skia.SK_ALPHA_TYPE_PREMUL, Int32(w), Int32(h)))
  GC.@preserve info pixels begin
    data = Skia.sk_data_new_with_copy(pointer(pixels), UInt64(4w * h))
    image = Skia.sk_image_new_raster_data(info, data, Csize_t(4w))
    Skia.sk_data_unref(data)
    image
  end
end

"Drop the picture that followed the camera"
forget_followed!(v::RenderView) = begin
  f = v.followed
  v.followed = nothing
  f === nothing || f.image == C_NULL || Skia.sk_image_unref(f.image)
  v
end

"The PNG of the whole picture of `v`, or nothing"
shown_picture(v::RenderView) = v.made === nothing || isempty(v.made.out) ? nothing : v.made.out

"True when `v` has a picture to show: the whole one, or one that followed the camera"
has_picture(v::RenderView) = v.followed !== nothing || shown_picture(v) !== nothing

block_close!(v::RenderView) = begin
  v.job === nothing || Renders.close!(v.job)
  v.live === nothing || Renders.close!(v.live)
  j = get(v.parts, :bodies, nothing)
  j === nothing || Renders.close!(j)
  v.job = v.live = v.asked = v.turning = v.zooming = nothing
  v.moving = false
  forget_followed!(v)
  empty!(v.parts)
  nothing
end

"""
Turn the motion mode of `v` on or off. While it's on, the picture follows the
camera, and Ladder renders no whole picture. When it goes off, the block's
lines `view:` and `zoom:` get where the camera is, and Ladder renders the
whole picture from there.
"""
motion!(v::RenderView, on::Bool) = begin
  v.moving == on && return v
  v.moving = on
  if on
    # A whole picture that's on its way would be of where the camera was
    v.job === nothing || Renders.close!(v.job)
    v.job = v.asked = nothing
  else
    keep_view!(v)
  end
  redraw_in!(v, 0)
  v
end

"""
The camera of `v` stays where a drag turned it to and the wheel zoomed it to:
the block's lines `view:` and `zoom:` get the place, and Ladder then renders
the whole picture from there. When the lines say that place already, Ladder
shows the whole picture that it has.
"""
keep_view!(v::RenderView) = begin
  view, zoom = something(v.turning, v.view), something(v.zooming, v.zoom)
  v.turning = v.zooming = nothing
  if view_line(view) == view_line(v.view) && zoom_line(zoom) == zoom_line(v.zoom)
    # The whole picture is asked for again. Ladder has it, unless the design has changed meanwhile.
    v.followed === nothing || v.job !== nothing || (v.asked = nothing)
    redraw_in!(v, 0)
  else
    set_view!(v, view_line(view) == view_line(FIRST_VIEW) ? nothing : view, zoom)
  end
  v
end

"""
Once the wheel has rested for `ZOOM_REST` seconds, the block's line `zoom:`
says where it zoomed the camera to. A drag that goes on writes it when the
mouse lets go, and motion mode when it goes off.
"""
block_tick!(v::RenderView) = begin
  if v.job !== nothing
    e = editor(v)
    j = v.job
    Renders.tick!(j)
    if j.stage != :design && isempty(j.problem) && left_behind(v, j)
      Renders.close!(j)
      v.job = v.asked = nothing
    elseif j.done
      v.job = nothing
      made!(v, j, e)
    else
      redraw_in!(e, 0.05)
    end
  end
  (v.zooming === nothing || v.moving) && return v
  rest = ZOOM_REST - (time() - v.zoomed)
  rest > 0 && (redraw_in!(v, rest); return v)
  s = get(v.parts, :shot, nothing)
  s isa RenderShot && s.grab !== nothing && return v
  keep_view!(v)
end

# The button beside the block's top right corner, under the two that every block of a file has
corner_buttons(v::RenderView) = begin
  (isempty(v.target) || !isfile(v.target)) && return ()
  (corner_button!(v, :motion, (:motion,), icon="camera-video", on=v.moving,
                  tip=v.moving ? "Render in full detail" : "Motion mode: turn the part at full speed"),)
end

act!(v::RenderView, action, w) = (motion!(v, !v.moving); handled)

"A quiet line of words under the picture"
render_note(words) = Box(width(grow=grow), padding(6px, 2px), Text(words, size=12px, family=SANS, color=colours.dim))

"True while Ladder makes a new whole picture for `v`, and no drag or wheel moves its camera"
rendering(v::RenderView) = v.job !== nothing && !camera_moves(v)

"How many seconds the ring of the spinner takes to go round once, as the spinner of a code block's outcome does"
const SPIN_TURN = 0.9

"The radius of the spinner in the picture's top right corner, and how far it is from the picture's top and right edges"
const SPIN_R = 7.0
const SPIN_INSET = 12.0

"A faint ring of radius `r` round (`x`, `y`), with a quarter of it in full colour that goes round once in `SPIN_TURN` seconds"
spin_ring(ctx, x, y, r, colour; wide=1.75) = begin
  ring = ink(RGBA(colour, 0.35), wide)
  Skia.sk_canvas_draw_circle(ctx, Float32(x), Float32(y), Float32(r), ring)
  Skia.sk_paint_delete(ring)
  oval = Ref(Skia.sk_rect_t(Float32(x - r), Float32(y - r), Float32(x + r), Float32(y + r)))
  arc = ink(colour, wide)
  Skia.sk_canvas_draw_arc(ctx, oval, Float32(360 * mod(time(), SPIN_TURN) / SPIN_TURN), 90f0, false, arc)
  Skia.sk_paint_delete(arc)
end

"What the block says while the picture of `v` is made, when it has no picture to show yet"
rendering_words(v::RenderView) = begin
  j = v.job
  of = isempty(v.bodies) ? basename(v.target) : "$(Renders.listed(v.bodies)) of $(basename(v.target))"
  j !== nothing && j.stage == :design && return "SolidCraft is opening $(basename(v.target))…"
  j !== nothing && j.stage == :waiting && return "Ladder is rendering another picture. Then it renders $of."
  "Ladder is rendering $of…"
end

describe(v::RenderView) = begin
  e = editor(v)
  isempty(v.target) &&
    return Column(block_look()..., name="Render", block_note("Write the name of a SolidCraft design in this block, like bracket.sc, and under it the bodies to show, like bodies: Bracket"))
  (has_scheme(v.target) || !(lowercase(splitext(v.target)[2]) in DESIGNS)) &&
    return Column(block_look()..., name="Render", block_note("A render is of a SolidCraft design: a file like bracket.sc"))
  isfile(v.target) || return Column(block_look()..., name="Render", block_note("$(basename(v.target)) isn't there"))
  keep_up!(v, e)
  wide = num(e.width)
  high = round(wide / v.aspect)
  path = shown_picture(v)
  if !has_picture(v)
    words = v.made !== nothing ? v.made.problem : haskey(v.parts, :problem) ? v.parts[:problem] : rendering_words(v)
    # The room is as big as the picture will be, so the page doesn't move when it comes
    still = v.made === nothing ? (height(px(high)),) : ()
    return Column(block_look()..., still..., justify=Alignment.Center, name="Render", block_note(words, centred=v.made === nothing))
  end
  shot = part!(() -> RenderShot(of=v), v, :shot)
  notes = Any[]
  m = v.made
  haskey(v.parts, :problem) && push!(notes, render_note(v.parts[:problem]))
  m !== nothing && !isempty(m.said) && push!(notes, render_note(m.said))
  content = Column(width(grow=grow), name="Render", Box(width(grow=grow), height(px(high)), shot), notes...)
  f = fillable(v, (:go, v.target), content, wide=:grow)
  # The first button shows the picture in the whole window
  path === nothing || (f.also = (:picture, path))
  Box(width(grow=grow), Alignment.Start, f)
end

# A picture that followed the camera is drawn by `draw`, from the card's pixels. The whole picture is a PNG.
describe(s::RenderShot) = begin
  v = s.of
  path = shown_picture(v)
  v.followed !== nothing || path === nothing ? Box(width(grow=grow), height(grow=grow)) : Image(path, width(grow=grow), height(grow=grow), radius(BLOCK_ROUND))
end

# The picture has the round corners of a block. While Ladder makes a new whole picture, a spinner turns in its top right corner.
draw(ctx, size, ui::ConcreteRect, s::RenderShot) = begin
  v = s.of
  f = v.followed
  x, y, wide, high = Float32(num(ui.left)), Float32(num(ui.top)), Float32(num(ui.width)), Float32(num(ui.height))
  if f !== nothing && f.image != C_NULL
    with_round_clip(ctx, ui.left, ui.top, ui.width, ui.height, BLOCK_ROUND) do
      from = Ref(Skia.sk_rect_t(0f0, 0f0, Float32(f.size[1]), Float32(f.size[2])))
      to = Ref(Skia.sk_rect_t(x, y, x + wide, y + high))
      sampling = Ref(Skia.sk_sampling_options_t(0, false, Skia.sk_cubic_resampler_t(0f0, 0f0), Skia.SK_FILTER_MODE_LINEAR, Skia.SK_MIPMAP_MODE_NONE))
      paint = Skia.sk_paint_new()
      Skia.sk_canvas_draw_image_rect(ctx, f.image, from, to, sampling, paint, Skia.SRC_RECT_CONSTRAINT_FAST)
      Skia.sk_paint_delete(paint)
    end
  end
  rendering(v) && spin_ring(ctx, x + wide - SPIN_INSET - SPIN_R, y + SPIN_INSET + SPIN_R, SPIN_R, colours.dim)
  nothing
end

# The block is a card while it's selected: its picture, with a block's round corners, or the frame of what it says
pick_look(::RenderView, high) = :shadow
own_card(s::RenderShot) = shown_picture(s.of) === nothing ? nothing : BLOCK_ROUND

"True when a drag can turn the part of `v`: it has a picture, or motion mode is on"
turns(v::RenderView) = v.moving || has_picture(v)

cursor(s::RenderShot) = turns(s.of) ? :hand : :arrow

onkey(s::RenderShot, ev::KeyPress{Keys.mouse_left}) = begin
  v = s.of
  turns(v) || return nothing
  now = time()
  if now - s.clicked < 0.4
    # Two clicks put the camera back where it starts, and the picture fits all of the part again
    s.clicked = 0.0
    s.grab = nothing
    if v.moving
      v.turning, v.zooming = Tracer.orient(FIRST_VIEW), Tracer.NO_ZOOM
      redraw_in!(v, 0)
    else
      v.zooming = nothing
      set_view!(v, nothing, Tracer.NO_ZOOM)
    end
    return handled
  end
  s.clicked = now
  s.grab = ev.window.mouse
  handled
end

# The release goes on to the nodes above, so that a click selects the block
onkey(s::RenderShot, ::KeyRelease{Keys.mouse_left}) = begin
  s.grab = nothing
  v = s.of
  # In motion mode the camera stays where it is, and the picture goes on following it
  v.moving || v.turning === nothing || keep_view!(v)
  nothing
end

"""
Zoom the picture of `v`, which `s` shows, by `by` round the place that's under
the mouse at `mouse`: that place stays under it. The picture follows the
camera until the wheel rests.
"""
zoom_round!(v::RenderView, s::RenderShot, by, mouse) = begin
  r = rect(s)
  wide, high = num(r.width), num(r.height)
  (wide > 0 && high > 0) || return handled
  # Where the mouse is in the picture: -1 at its left and bottom edges, and 1 at its right and top edges
  x = clamp(2(num(mouse[1]) - num(r.left)) / wide - 1, -1.0, 1.0)
  y = clamp(1 - 2(num(mouse[2]) - num(r.top)) / high, -1.0, 1.0)
  z, mx, my = something(v.zooming, v.zoom)
  # The same place in the picture that fits all of the part
  ax, ay = mx + x / z, my + y / z
  z = clamp(z * by, 1.0, MOST_RENDER_ZOOM)
  v.zooming = fit_zoom((z, ax - x / z, ay - y / z))
  v.zoomed = time()
  redraw_in!(v, 0)
  handled
end

# With ⌘ held, the wheel or two fingers zoom the picture round the mouse. Without it, they scroll the page.
onscroll(s::RenderShot, ev::MouseScroll) = begin
  w = ev.window
  (only_held(w, Keys.cmd) && turns(s.of)) || return nothing
  zoom_round!(s.of, s, exp(num(ev.delta[2]) / 10), w.mouse)
end

# Two fingers that move apart or together on the trackpad zoom the picture round the mouse
onpinch(s::RenderShot, ev::Pinch) = turns(s.of) ? zoom_round!(s.of, s, ev.scale, ev.window.mouse) : nothing

onmouse(s::RenderShot, ev::MouseMove) = begin
  w = window_of(s)
  (w !== nothing && Keys.mouse_left in w.keys && s.grab !== nothing) || (s.grab = nothing; return nothing)
  dx, dy = num(ev.position[1] - s.grab[1]), num(ev.position[2] - s.grab[2])
  s.grab = ev.position
  (dx == 0 && dy == 0) && return handled
  # A press that moved isn't half of two clicks
  s.clicked = 0.0
  v = s.of
  turns(v) || return handled
  from = v.turning === nothing ? Tracer.orient(v.view) : v.turning
  # The part turns as a hand would turn it: a drag to the right shows its left side, and a drag down shows its top
  v.turning = Tracer.turned(from, -TURN * dx, TURN * dy)
  redraw_in!(v, 0)
  handled
end

"""
Write where the camera of `v` is in its block's line `view:`, or take the
line out for `nothing`, so the camera is where it starts. The line `zoom:`
says `zoom`, or goes for the picture that fits all of the part. Ladder then
renders the picture from there.
"""
set_view!(v::RenderView, view, zoom=v.zoom) = begin
  lines = String[l for l in something(v.lines, String[]) if (o = render_option(l); o === nothing || !(o[1] in ("view", "zoom")))]
  # The lines go under the name of the design and the line of bodies: `view:` first, then `zoom:`
  at = something(findlast(l -> (o = render_option(l); o !== nothing && o[1] in ("bodies", "body")), lines),
                 findfirst(l -> !isempty(strip(l)) && render_option(l) === nothing, lines), Some(0))
  for line in (view === nothing ? nothing : view_line(view), zoom_line(zoom))
    line === nothing && continue
    insert!(lines, at + 1, line)
    at += 1
  end
  write_block!(v, RENDER, lines)
  redraw_in!(v, 0)
  v
end

own_button(::RenderView) = true
cursor(::RenderView) = :arrow

# The block's second button goes to the design's file, in the page's tab, as a link does. ⌘⌥← comes back.
go_view!(v::RenderView) = begin
  isfile(v.target) || return handled
  e = top_editor(editor(v))
  in_tab!(() -> show_path!(e, v.target), e)
  handled
end

go_tip(::RenderView, target) = "Go to " * view_name(target)

"The `render` block as HTML: its picture, in the page, or a link to the design while it has none"
render_html(e, v::RenderView) = begin
  path = shown_picture(v)
  if path === nothing || !isfile(path)
    isempty(v.target) && return nothing
    name = escape(basename(v.target))
    return "<p><a href=\"$name\">$name</a></p>"
  end
  what = isempty(v.bodies) ? basename(v.target) : "$(Renders.listed(v.bodies)) of $(basename(v.target))"
  "<img class=\"ladder-widget\" style=\"display:block;width:100%;height:auto;border-radius:$(round(Int, num(BLOCK_ROUND)))px\" alt=\"$(escape(what))\" src=\"data:image/png;base64,$(base64encode(read(path)))\">"
end

# --- the page's numbers ---------------------------------------------------------------------
#
# A page runs from the top down: see code/page_run.jl. A `render` block of a
# design that has parameters is a step of that run, as a `view` block of a
# design is. It takes the page's numbers over it, and a sum under it that gives
# one of its parameters runs before it. Until the run has given the block its
# numbers, the block asks for no picture. A picture of the design with its
# own values would be thrown away once the numbers came. Ladder renders one
# picture at a time, so the right picture would wait for it, and it would have
# another name in the cache folder from the right one.

"The lines of the `n`th `render` block of the page of `e`, between its fences, or nothing"
render_lines(e, n::Int) = begin
  span = block_lines(e.buf, RENDER, n)
  span === nothing ? nothing : e.buf.lines[span[1]+1:span[2]-1]
end

"The path of the design that the `n`th `render` block of the page of `e` names. It's read from the block's lines when the window hasn't made the block yet."
render_path(e, n::Int) = begin
  v = get(e.nodes, (:block, RENDER, e.buf.path, n), nothing)
  v isa RenderView && v.lines !== nothing && return v.target
  lines = render_lines(e, n)
  lines === nothing ? "" : view_target(e, String[l for l in lines if render_option(l) === nothing])
end

"The names of the design's parameters at `path`, as their own and in small letters, by the path, with when the file changed"
const PARAM_NAMES = Dict{String,Tuple{Float64,Vector{String}}}()

"The names that the page's numbers can give the parameters of the design at `path`, read again only when the file has changed"
param_names(path) = begin
  (!has_scheme(path) && lowercase(splitext(path)[2]) in DESIGNS && isfile(path)) || return String[]
  at = mtime(path)
  had = get(PARAM_NAMES, path, nothing)
  had !== nothing && had[1] == at && return had[2]
  names = unique!(String[x for p in Models.file_params(path) for x in (p.name, lowercase(p.name))])
  PARAM_NAMES[path] = (at, names)
  names
end

block_takes(::Type{RenderView}, e, n::Int) = param_names(render_path(e, n))

block_take!(::Type{RenderView}, e, n::Int, values) = begin
  lines = render_lines(e, n)
  lines === nothing && return nothing
  v = block_view(e, RENDER, n)
  v.parts[:given] = (lines=lines, values=Dict{String,Any}(values))
  redraw_in!(v, 0)
  nothing
end

BLOCKS[RENDER] = RenderView
block_name(::Type{RenderView}) = "Render"
block_icon(::Type{RenderView}) = "camera"
block_insert(::Type{RenderView}) = ("Render", ["```$RENDER", "", "```"], (2, 0))
block_html(e, v::RenderView) = render_html(e, v)
# While the window shows what changed since the last commit, the block is marked when its design has a change
block_file(v::RenderView) = v.target
# A picture takes seconds to render, so the block sleeps behind the last one when its page opens: see blocks/sleep.jl
block_costly(::RenderView) = true
block_ready(v::RenderView) = !rendering(v) && !camera_moves(v) && has_picture(v)
block_loading(v::RenderView) = rendering(v)
