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
# block's second button goes to it, and when the file changes, Blender renders
# the picture again.
#
# A drag on the picture turns the part. While it turns, Blender renders small
# quick pictures, and when the mouse lets go, the block gets a line like
# `view: -35°, 22°`, which says where the camera is: degrees round the part
# from its front, and degrees up from level. Blender then renders the whole
# picture from there. A double click takes the line out, so the camera goes
# back where it starts. A line `aspect: 16:9` gives the picture another shape:
# 3:2 is its own.
#
# The design takes the page's numbers, as a design in a `view` block does: a
# parameter of the design that has the name of a sum on the page gets the
# sum's value. The file keeps its own values.
#
# How the picture is made, and where it's kept, is in cad/render.jl. It needs
# SolidCraft, and Blender through Baku's program `ba`. A page that opens again
# shows the picture that each block showed last at once, and Blender renders
# a new one only when the design or the page's numbers have changed since.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl" Keys KeyPress KeyRelease MouseMove onkey onmouse
@use "github.com/jkroso/UI.jl" padding background px Box Stack Column Row Text Image width height GrowType Alignment SemanticUI describe handled cursor redraw_in! window_of forget_image!
@use "../cad/render" => Renders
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

push!(BLOCK_ICONS, "camera")

"Where the camera starts: degrees round the part from its front, to the left, and degrees up from level"
const FIRST_VIEW = (-35.0, 22.0)

"The picture's width over its height, when the block has no line `aspect:`"
const FIRST_ASPECT = 1.5

"How many px wide Blender renders the picture: enough for a page's text on a screen with two px for each of the page's"
const PICTURE_WIDE = 1600

"Degrees that a drag turns the part for each px that the mouse moves"
const TURN = 0.4

"How many seconds Blender may take before the block says why the first picture can take minutes"
const SLOW = 8.0

"A picture of some of a SolidCraft design's bodies, in the page"
@def mutable struct RenderView <: SemanticUI
  n::Int = 0                               # its place among the page's `render` blocks
  first::Int = 0                           # the lines of its block, when the page was last laid out
  last::Int = 0
  lines::Any = nothing                     # the lines that it was last read from
  parts::Dict{Any,Any} = Dict{Any,Any}()
  target::String = ""                      # the whole path of the design that its first line names, or ""
  bodies::Vector{String} = String[]        # what its line `bodies:` names, or none for every body that the design shows
  view::Tuple{Float64,Float64} = FIRST_VIEW   # what its line `view:` says
  aspect::Float64 = FIRST_ASPECT           # what its line `aspect:` says
  job::Any = nothing                       # the picture that Blender is asked for now, a `Renders.Job`, or nothing
  made::Any = nothing                      # the `Renders.Job` whose picture shows, or which says why none does
  asked::Any = nothing                     # what the last picture was asked for: see `wanted`
  turning::Any = nothing                   # where a drag has turned the camera to, while it goes on, or nothing
  look::Any = nothing                      # the quick picture that Blender renders for the drag now, or nothing
  quick::Any = nothing                     # the quick picture that shows, and the view that it's from, until the whole picture from there comes
end

"The picture of a `render` block, which a drag turns"
@def mutable struct RenderShot <: SemanticUI
  of::Any = nothing
  grab::Any = nothing                      # where the mouse was on the last move of a drag
  clicked::Float64 = 0.0                   # when it was last pressed, to know two clicks
end

"A line of a `render` block that says what shows, like `bodies: Pin`: its name and what it says, or nothing"
render_option(line) = begin
  m = match(r"^\s*(bodies|body|view|aspect)\s*:\s*(.*?)\s*$"i, line)
  m === nothing ? nothing : (lowercase(m[1]), String(m[2]))
end

"""
The names that a line `bodies:` gives, like `Housing, Clip (2)`: they're
between its commas. A name with a comma of its own is in double quotes, like
`"Strap, top 1", Deck`.
"""
bodies_of(text) = String[strip(something(m[1], m[2])) for m in eachmatch(r"\"([^\"]*)\"|([^,\"]+)", text) if !isempty(strip(something(m[1], m[2])))]

"The two angles that a line `view:` says, like -35°, 22°, in degrees, or nothing when it doesn't say two"
view_of(text) = begin
  numbers = [parse(Float64, replace(m.match, '−' => '-')) for m in eachmatch(r"[-−]?\d+(?:\.\d+)?", text)]
  length(numbers) == 2 ? (numbers[1], clamp(numbers[2], -89.0, 89.0)) : nothing
end

"The line `view:` for the camera at `view`, in whole degrees, round the part from -180° to 180°"
view_line(view) = begin
  turn = mod(view[1] + 180, 360) - 180
  "view: $(round(Int, turn))°, $(round(Int, view[2]))°"
end

reread!(v::RenderView, lines) = begin
  lines == v.lines && return v
  v.lines = lines
  e = editor(v)
  v.target = view_target(e, String[l for l in lines if render_option(l) === nothing])
  v.bodies, v.view, v.aspect = String[], FIRST_VIEW, FIRST_ASPECT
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

"How big Blender renders the picture of `v`, in px"
picture_size(v::RenderView) = (PICTURE_WIDE, round(Int, PICTURE_WIDE / v.aspect))

"""
What the picture of `v` is asked for: the design's file and when it last
changed, the bodies, where the camera is, the picture's size, and the values
that the page's numbers give the design's parameters. Blender renders it
again when any of them changes. Nothing while the page hasn't given the
block its numbers yet.
"""
wanted(v::RenderView, e) = begin
  given = page_changes(v, e)
  given === nothing && return nothing
  (v.target, mtime(v.target), copy(v.bodies), v.view, picture_size(v), given)
end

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
    return Models.changes(design_params(v), got.values)
  end
  sums = design_sums(e, v.target)
  isempty(sums) ? Dict{String,String}() : Models.changes(design_params(v), sums)
end

"""
Keep the picture of `v` as its block and its design are now. Blender renders
one picture at a time, and the picture that shows stays until the next has
come. A picture that can't be made leaves the last one, and the block says
why.
"""
keep_up!(v::RenderView, e) = begin
  j = v.job
  if j !== nothing
    Renders.tick!(j)
    j.done && (v.job = nothing; made!(v, j, e))
  end
  if v.job === nothing && v.turning === nothing
    want = wanted(v, e)
    if want === nothing
      # Until the page's numbers come, the block shows the picture that it showed last
      v.made === nothing && recall!(v, e)
    elseif want != v.asked
      v.asked = want
      v.job = Renders.start(v.target; bodies=want[3], view=want[4], size=want[5], changes=want[6])
      v.job.done && (made!(v, v.job, e); v.job = nothing)
    end
  end
  look_on!(v)
  (v.job === nothing && v.look === nothing) || redraw_in!(v, 0.05)
  v
end

"""
Show the picture that the page of `v` showed last of its bodies, from where
its camera is, if Ladder still has it. It's looked for once for each set of
bodies, camera and size.
"""
recall!(v::RenderView, e) = begin
  key = (v.target, copy(v.bodies), v.view, picture_size(v))
  get(v.parts, :recalled, nothing) == key && return v
  v.parts[:recalled] = key
  j = Renders.recall(e.buf.path, v.target, v.bodies, v.view, picture_size(v))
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
    forget_quick!(v)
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

"While a drag turns the camera, ask Blender for a quick picture from where it's turned to, one at a time"
look_on!(v::RenderView) = begin
  q = v.look
  if q !== nothing
    Renders.tick!(q)
    q.done || return v
    v.look = nothing
    if !isempty(q.out)
      forget_quick!(v)
      v.quick = (q.out, q.view)
      redraw_in!(v, 0)
    end
  end
  base = v.made
  (v.turning === nothing || base === nothing || isempty(base.out) || v.job !== nothing) && return v
  # Each view is asked for once, so one that Blender can't render isn't asked for again on each frame
  get(v.parts, :looked, nothing) == v.turning && return v
  v.parts[:looked] = v.turning
  v.look = Renders.look(base, v.turning)
  v
end

"Drop the quick picture that shows, and its file"
forget_quick!(v::RenderView) = begin
  q = v.quick
  v.quick = nothing
  q === nothing && return v
  try forget_image!(q[1]) catch end
  rm(q[1], force=true)
  v
end

"The PNG that `v` shows now, or nothing: the quick one while a drag turns it, else the whole one"
shown_picture(v::RenderView) = v.quick !== nothing ? v.quick[1] : v.made === nothing || isempty(v.made.out) ? nothing : v.made.out

block_close!(v::RenderView) = begin
  v.job === nothing || Renders.close!(v.job)
  v.look === nothing || Renders.close!(v.look)
  v.job = v.look = v.asked = nothing
  forget_quick!(v)
  empty!(v.parts)
  nothing
end

"A quiet line of words under the picture"
render_note(words) = Box(width(grow=grow), padding(6px, 2px), Text(words, size=12px, family=SANS, color=colours.dim))

"What the block says while Blender renders the first picture of `v`"
rendering_words(v::RenderView) = begin
  j = v.job
  of = isempty(v.bodies) ? basename(v.target) : "$(Renders.listed(v.bodies)) of $(basename(v.target))"
  j === nothing && return "Blender is rendering $of…"
  j.stage == :design && return "SolidCraft is opening $(basename(v.target))…"
  j.stage == :waiting && return "Blender is rendering another picture. Then it renders $of."
  took = time() - j.rendering
  took < SLOW ? "Blender is rendering $of…" :
    "Blender is rendering $of: $(round(Int, took)) seconds so far. The first picture of a new kind of scene can take a few minutes, while Blender makes code for the graphics card. It keeps that code for the next time."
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
  if path === nothing
    words = v.made === nothing ? rendering_words(v) : v.made.problem
    # The room is as big as the picture will be, so the page doesn't move when it comes
    still = v.made === nothing ? (height(px(high)),) : ()
    return Column(block_look()..., still..., justify=Alignment.Center, name="Render", block_note(words))
  end
  shot = part!(() -> RenderShot(of=v), v, :shot)
  notes = Any[]
  m = v.made
  haskey(v.parts, :problem) && push!(notes, render_note(v.parts[:problem]))
  m !== nothing && !isempty(m.said) && push!(notes, render_note(m.said))
  v.job === nothing || v.turning !== nothing || push!(notes, render_note(rendering_words(v)))
  content = Column(width(grow=grow), name="Render", Box(width(grow=grow), height(px(high)), shot), notes...)
  f = fillable(v, (:go, v.target), content, wide=:grow)
  # The first button shows the picture in the whole window
  f.also = (:picture, path)
  Box(width(grow=grow), Alignment.Start, f)
end

describe(s::RenderShot) = begin
  v = s.of
  path = shown_picture(v)
  path === nothing ? Box(width(grow=grow), height(grow=grow)) : Image(path, width(grow=grow), height(grow=grow))
end

"True when a drag can turn the part of `v`: Blender has rendered it, and has its bodies"
turns(v::RenderView) = v.made !== nothing && !isempty(v.made.out)

cursor(s::RenderShot) = turns(s.of) ? :hand : :arrow

onkey(s::RenderShot, ev::KeyPress{Keys.mouse_left}) = begin
  v = s.of
  turns(v) || return nothing
  now = time()
  if now - s.clicked < 0.4
    # Two clicks put the camera back where it starts
    s.clicked = 0.0
    s.grab = nothing
    set_view!(v, nothing)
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
  if v.turning !== nothing
    view = v.turning
    v.turning = nothing
    set_view!(v, view)
  end
  nothing
end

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
  from = v.turning === nothing ? v.view : v.turning
  # The part turns as a hand would turn it: a drag to the right shows its left side, and a drag down shows its top
  v.turning = (from[1] - TURN * dx, clamp(from[2] + TURN * dy, -89.0, 89.0))
  redraw_in!(v, 0)
  handled
end

"""
Write where the camera of `v` is in its block's line `view:`, or take the
line out for `nothing`, so the camera is where it starts. Blender then
renders the picture from there.
"""
set_view!(v::RenderView, view) = begin
  lines = String[l for l in something(v.lines, String[]) if (o = render_option(l); o === nothing || o[1] != "view")]
  if view !== nothing
    # The line goes under the name of the design and the line of bodies
    at = something(findlast(l -> (o = render_option(l); o !== nothing && o[1] in ("bodies", "body")), lines),
                   findfirst(l -> !isempty(strip(l)) && render_option(l) === nothing, lines), Some(0))
    insert!(lines, at + 1, view_line(view))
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
  "<img class=\"ladder-widget\" style=\"display:block;width:100%;height:auto\" alt=\"$(escape(what))\" src=\"data:image/png;base64,$(base64encode(read(path)))\">"
end

# --- the page's numbers ---------------------------------------------------------------------
#
# A page runs from the top down: see code/page_run.jl. A `render` block of a
# design that has parameters is a step of that run, as a `view` block of a
# design is. It takes the page's numbers over it, and a sum under it that gives
# one of its parameters runs before it. Until the run has given the block its
# numbers, the block asks Blender for nothing. A picture of the design with its
# own values would be thrown away once the numbers came. Blender renders one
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
