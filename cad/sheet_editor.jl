# The editor of a SolidCraft design's drawing: the sheets that a workshop
# works from, with views of the part, their dimensions and notes, a border
# and a title block.
#
# A design's file keeps its drawings as well as the design, so the editor of
# a design shows either one. It's the same `DesignView` with `sheet` on, and
# it uses the same hidden SolidCraft program: a change to the drawing is one
# more step that ⌘Z takes back, and ⌘S writes the design and its drawings to
# the file together.
#
# It's laid out as SolidCraft's own Drawing workspace is:
#
#   - The sheet fills the editor. A drag of two fingers moves it, and a
#     pinch, or the wheel with ⌘ held, makes it bigger or smaller, round the
#     mouse. The middle button moves it too, and so does a drag while Pan is
#     on in the bar at the bottom. Fit shows all of it.
#   - The toolbar at the top has the tabs Layout, Annotate, Parts & Tables
#     and Review, each with SolidCraft's tools, and the buttons that undo,
#     redo and save.
#   - The browser at the left lists the drawing's sheets and what's on the
#     sheet that shows. A click on a line selects the thing, and two clicks
#     open its settings. Source design goes to the design in 3D.
#   - A tool's form is at the right. It says what to click: a view, a line of
#     a view, or a place on the sheet. As soon as it has what it needs,
#     SolidCraft adds the thing, and the form waits for the next one. Esc
#     closes it.
#   - The bar at the bottom chooses the sheet, and has Pan, the size of the
#     sheet and Fit.
#
# A click on a thing selects it, and ⇧ with a click selects one more. A drag
# selects what's in its box, or moves what's selected. The arrows move what's
# selected by a mm, and with ⇧ held by 10. Delete takes it away. Two clicks,
# or Return, open its settings. A right click has a menu.
#
# SolidCraft draws the sheet: it's asked for the sheet as SVG after each
# change, and cad/drawing.jl reads the lines out of that and draws them, in
# the colour of the page's text on the colour of the page.
#
# A place on a sheet has two ways to be written here. The editor uses mm from
# the sheet's top left corner, down the page, as SVG does. SolidCraft's
# commands take mm from its bottom left corner, up the page: `up` gives that.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl" Keys KeyPress KeyRelease MouseMove Typed onkey onmouse ontype onscroll flt
@use "github.com/jkroso/Font.jl" ["units" px]
@use "github.com/jkroso/UI.jl" padding background border shadow px Box Stack Column Row Scroll Text width height GrowType Alignment radius ConcreteRect SemanticUI WrapMode describe draw rect handled cursor redraw_in! MouseScroll Pinch onpinch window_of focus theme ishovered hide_tooltip! show_tooltip! reuse!
@use "github.com/jkroso/UI.jl/Interface/Specific" text_width
@use Colors: Colorant, RGBA, RGB, @colorant_str
@use Dates: today, format as date_format
@use Skia
@use "github.com/jkroso/JSON.jl" => JSON
@use "./view" => Views
@use "./view" DesignView Press Card press! card! icon_button word_button words menu! right_menu! menu_width side_card labelled choice tick field_look input! text_of set_text! panel_look panel_colour panel_gap panel_round corner_round tab_round tab_room corner_room button_line levels_button outside_button grip! said dark num fitted ROW_H ROW_END BROWSER_W SIDE_W LABEL_W FIELD_H held_keys plain
@use "./design" => Models
@use "./engine" => Engines
@use "./drawing" => Drawings
@use "./ink" => Ink
@use "./ink" Glyph Spinner

const grow = GrowType.Grow
const clear = RGBA(0.0, 0.0, 0.0, 0.0)
const Spot = NTuple{2,Float64}

# --- hooks -------------------------------------------------------------------------------

"""
Go to the design in 3D, from the editor of its drawing `v`. Here it shows the
design in the same editor. Ladder adds a method that chooses the tag 3D of
the file's ladder.
"""
show_model!(v) = (v.sheet = false; v)

"""
Ask which file goes on the sheet, with the kinds of file `kinds`, like
["png", "jpg"]: its path, or nothing. Here there's nothing to ask with.
Ladder adds a method that shows the Mac's own panel.
"""
choose_file(v, kinds) = nothing

"Ask where to write a file called `name`: its path, or nothing. Ladder adds a method that shows the Mac's own panel."
choose_save(v, name) = nothing

"Show the Mac's print panel with the PDF `bytes` of the drawing. Ladder adds a method that does."
print_sheets!(v, window, bytes, title) = nothing

# --- what the editor keeps ---------------------------------------------------------------

"A thing on the sheet that a click selects: what kind it is, SolidCraft's id of it, its groups of the sheet's marks, and the box round them in mm, `(left, top, right, bottom)`"
struct Thing
  kind::String
  id::String
  groups::Vector{Int}
  box::NTuple{4,Float64}
end

"The kinds of thing on a sheet that can't be selected"
const FIXED = ("drawing_border", "")

"What the editor of a design's drawing keeps"
@def mutable struct Sheets
  drawing::String = ""                    # the id of the drawing that's open in SolidCraft's program, or ""
  doc::Any = nothing                      # the drawing, as `drawing.inspect` gives it
  sheet::String = ""                      # the id of the sheet that shows, or "" for the first
  marks::Any = nothing                    # the sheet's lines, a `Drawings.Sheet`
  things::Vector{Thing} = Thing[]
  seen::Any = nothing                     # what the sheet that shows was read for: the design's revision, the sheet and the drawing
  asked::Int = 0                          # the number of the last time the drawing was asked for. An older answer is dropped.
  reading::Bool = false
  problem::String = ""                    # why there's no sheet, or ""
  none::Bool = false                      # the design has no drawing
  wanted::Any = nothing                   # the drawing and the sheet that a page asked for, by name or place, until they're shown
  picked::Vector{String} = String[]       # what's selected: things' ids, and "label:" and a view's id for a view's name
  hover::Union{Nothing,String} = nothing  # what the mouse is over
  line::Any = nothing                     # the line of a view under the mouse, while a tool wants one: `(group, mark)`
  zoom::Float64 = 0.0                     # px of the window for a mm of paper, or 0 until the sheet is fitted
  at::Spot = (0.0, 0.0)                   # where the sheet's top left corner is, in px from the canvas's
  area::NTuple{4,Float64} = (0.0, 0.0, 1.0, 1.0)   # where the canvas is in the window
  zoomed::Float64 = 0.0                   # when the size last changed
  tab::String = "Layout"
  form::Any = nothing                     # the form at the right: a `Form`, or nothing
  drag::Any = nothing                     # what a held button is doing
  pan::Bool = false                       # Pan is on: a drag moves the sheet
  shot::Any = nothing                     # the picture of the sheet that's drawn: what it's of, Skia's picture, its size and the process
  edges::Dict{String,Any} = Dict{String,Any}()    # the edges and the faces of each body, as `body_topology` gives them
  edges_of::Any = nothing                 # the design's revision that they're of
  views::Dict{String,Any} = Dict{String,Any}()    # each view, as `drawing.view.inspect` gives it
  views_of::Any = nothing                 # the design's revision that they're of
  closed::Set{String} = Set{String}()     # the folders of the browser that are closed
  browsing::Bool = true                   # the browser shows its list
  clicked::Float64 = 0.0                  # when the sheet was last clicked, to tell two clicks
  clicked_at::Spot = (-99.0, -99.0)
  mouse::Spot = (0.0, 0.0)                # where the mouse is, in mm of the sheet
  cards::Vector{Symbol} = Symbol[]        # the panels that show, over the sheet
  ghost::Any = nothing                    # how far what's selected was moved, in mm, until the sheet comes again
  drawings::Vector{Any} = Any[]           # the design's drawings, as `drawing.list` gives them
end

"A tool's click: a view, a line of a view, or a place on the sheet. `at` is in mm from the sheet's top left corner."
struct Pick
  kind::Symbol      # :view, :line or :place
  view::String      # the view that was clicked, or ""
  at::Spot
  mark::Any         # the line's `(group, mark)` of the sheet's marks, or nothing
  edge::Any         # the design's edge that the line draws, as `body_topology` lists it with its body, or the face that it outlines (see `outline`), or nothing
end

"The form at the right: a tool while it's in use, or the settings of a thing"
@def mutable struct Form
  tool::Symbol = :none
  values::Dict{Symbol,Any} = Dict{Symbol,Any}()
  picks::Vector{Pick} = Pick[]
  problem::String = ""      # why the last thing it tried didn't work
  said::String = ""         # what the last thing it did says, like how many dimensions came
  object::String = ""       # the thing whose settings it has
  record::Any = nothing     # what SolidCraft says of that thing, once it has said it
  asking::Bool = false      # SolidCraft is asked which line was clicked
  serial::Int = 0           # the fields of each form are its own
  preview::Any = nothing    # what a dimension would look like with its number at the mouse, as SolidCraft's dry run says it
  previewing::Bool = false  # SolidCraft is asked for that
end

const SERIAL = Ref(0)

"What a held button does: :press until the mouse moves, then :move, :band or :pan"
mutable struct Drag
  kind::Symbol
  from::Spot        # where it started, in mm of the sheet
  at::Spot          # where the mouse last was, in px of the window
  what::Any         # the thing that was pressed, or nothing
  more::Bool        # ⇧ was held: what's clicked joins what's selected
  by::Spot          # how far what's selected has moved, in mm
end

"What the editor of the design `v` keeps of its drawing"
sheets(v::DesignView) = get!(Sheets, v.parts, :sheets)

"The design's model, which the editor of its drawing shares with the editor in 3D"
model(v::DesignView) = Views.load!(v)

"A place on the sheet `s` in mm from its bottom left corner, up the page, as SolidCraft's commands take it"
up(s::Sheets, p) = [round(p[1], digits=4), round(sheet_size(s)[2] - p[2], digits=4)]

"A place that SolidCraft gives, in mm from the sheet's bottom left corner, in mm from its top left corner"
down(s::Sheets, p) = (Float64(p[1]), sheet_size(s)[2] - Float64(p[2]))

"How big the sheet is: its width and height in mm"
sheet_size(s::Sheets) = s.marks === nothing ? (420.0, 297.0) : s.marks.size

"The sheet that shows, as `drawing.inspect` has it, or nothing"
sheet_doc(s::Sheets) = begin
  s.doc === nothing && return nothing
  list = get(s.doc, "sheets", Any[])
  i = findfirst(x -> x isa JSON.Object && get(x, "id", "") == s.sheet, list)
  i === nothing ? nothing : list[i]
end

"The sheets of the drawing, as `drawing.inspect` has them"
sheet_list(s::Sheets) = s.doc === nothing ? Any[] : [x for x in get(s.doc, "sheets", Any[]) if x isa JSON.Object]

"The views of the sheet that shows, as `drawing.inspect` has them"
view_list(s::Sheets) = (d = sheet_doc(s); d === nothing ? Any[] : [x for x in get(d, "views", Any[]) if x isa JSON.Object])

"The view with the id `id`, as `drawing.inspect` has it, or nothing"
view_doc(s::Sheets, id) = (i = findfirst(x -> get(x, "id", "") == id, view_list(s)); i === nothing ? nothing : view_list(s)[i])

"What the editor calls the view `id`: its name in the drawing"
view_name(s::Sheets, id) = (d = view_doc(s, id); d === nothing ? "View" : String(get(d, "label", "View")))

"The thing with the id `id` on the sheet, or nothing"
thing(s::Sheets, id) = (i = findfirst(t -> t.id == id, s.things); i === nothing ? nothing : s.things[i])

# --- reading the drawing -----------------------------------------------------------------

"""
Ask SolidCraft for the drawing and the sheet again, when the design has
changed since they were read, or another sheet is wanted. The design's
revision goes up with each change to it or to its drawings, and with each
undo.
"""
keep_up!(v::DesignView, m, s::Sheets) = begin
  (m.engine === nothing || s.reading) && return
  rev = get(m.doc, "revision", nothing)
  rev === nothing && return
  (rev, s.sheet, s.drawing) == s.seen && return
  read!(v, m, s, rev)
end

"Read the drawing and the sheet that shows, as the design's revision `rev` has them"
read!(v::DesignView, m, s::Sheets, rev) = begin
  s.reading = true
  n = (s.asked += 1)
  stop(problem="") = n == s.asked && (s.reading = false; s.problem = problem; s.seen = (rev, s.sheet, s.drawing); redraw_in!(v, 0))
  Models.ask!(m, "drawing.list") do answer, problem
    n == s.asked || return
    problem === nothing || return stop(String(problem))
    list = Any[d for d in get(answer, "drawings", Any[]) if d isa JSON.Object]
    s.drawings = list
    if isempty(list)
      s.none, s.drawing, s.doc, s.marks, s.things = true, "", nothing, nothing, Thing[]
      return stop()
    end
    s.none = false
    wanted = s.wanted === nothing ? "" : lowercase(strip(s.wanted[1]))
    k = findfirst(d -> !isempty(wanted) && lowercase(String(get(d, "name", ""))) == wanted, list)
    k === nothing && (k = findfirst(d -> get(d, "id", "") == s.drawing, list))
    k === nothing && (k = 1)
    d = list[k]
    id = String(d["id"])
    if s.drawing != id
      s.drawing = id
      s.sheet = ""
    end
    Models.ask!(m, get(d, "open", false) === true ? "drawing.inspect" : "drawing.open", JSON.Object("drawing" => id)) do doc, trouble
      n == s.asked || return
      trouble === nothing || return stop(String(trouble))
      s.doc = doc
      sheets = sheet_list(s)
      isempty(sheets) && return stop("The drawing has no sheet.")
      # The sheet that a page asked for, by its name or its place, then the one that showed, then the first
      if s.wanted !== nothing
        want = lowercase(strip(s.wanted[2]))
        place = tryparse(Int, want)
        i = findfirst(x -> lowercase(String(get(x, "name", ""))) == want, sheets)
        i === nothing && place !== nothing && 1 <= place <= length(sheets) && (i = place)
        i === nothing || (s.sheet = String(sheets[i]["id"]))
        s.wanted = nothing
      end
      any(x -> get(x, "id", "") == s.sheet, sheets) || (s.sheet = String(sheets[1]["id"]))
      Models.ask!(m, "drawing.export", JSON.Object("sheet" => s.sheet, "format" => "svg")) do drawn, again
        n == s.asked || return
        again === nothing || return stop(String(again))
        svg = drawn isa JSON.Object ? get(drawn, "svg", nothing) : nothing
        made = svg isa AbstractString ? Drawings.read_svg(svg) : nothing
        made === nothing && return stop("SolidCraft gave no picture of the sheet.")
        was = s.marks
        s.marks = made
        s.things = things_of(made)
        # What was selected and is gone isn't selected
        filter!(p -> thing(s, picked_id(p)) !== nothing, s.picked)
        was === nothing || was.size == made.size || (s.zoom = 0.0)
        s.ghost = nothing
        # Where each view is, and what it draws at what scale, for the tools that click in a view
        fresh = Dict{String,Any}()
        s.views = fresh
        for x in view_list(s)
          local view = String(x["id"])
          Models.ask!(m, "drawing.view.inspect", JSON.Object("view" => view)) do info, _
            info isa JSON.Object && s.views === fresh && (fresh[view] = info)
          end
        end
        stop()
      end
    end
  end
end

"The id of the thing that `p`, a part of what's selected, is: a view's name is of the view"
picked_id(p) = startswith(p, "label:") ? p[7:end] : p

"""
The things on the sheet `sheet` that a click selects, from the groups of its
marks: one for each id, with the box round all its groups. A view's name is
a thing of its own, so that it can be moved away from its view.
"""
things_of(sheet) = begin
  Drawings.ready!(sheet)
  out = Dict{Tuple{String,String},Thing}()
  order = Tuple{String,String}[]
  for (k, g) in enumerate(sheet.groups)
    (g.kind in FIXED || isempty(g.object)) && continue
    b = sheet.boxes[k]
    b === nothing && continue
    id = Drawings.id_of(g.object)
    isempty(id) && continue
    key = (g.kind == "view_label" ? "view_label" : g.kind, id)
    if haskey(out, key)
      t = out[key]
      out[key] = Thing(t.kind, t.id, vcat(t.groups, k), (min(t.box[1], b[1]), min(t.box[2], b[2]), max(t.box[3], b[3]), max(t.box[4], b[4])))
    else
      out[key] = Thing(key[1], id, [k], Float64.(b))
      push!(order, key)
    end
  end
  Thing[out[k] for k in order]
end

"What selecting the thing `t` puts in what's selected"
pick_key(t::Thing) = t.kind == "view_label" ? "label:" * t.id : t.id

"The things whose `pick_key` is in what's selected"
picked_things(s::Sheets) = Thing[t for t in s.things if pick_key(t) in s.picked]

# --- what's under the mouse --------------------------------------------------------------

"How far from a thing's box, in px of the window, a click still selects it"
const REACH = 5.0

"The thing on the sheet at `p`, in mm from its top left corner: the smallest of those whose box is round the point, or nothing"
thing_at(s::Sheets, p) = begin
  reach = REACH / max(s.zoom, 1e-3)
  best, least = nothing, Inf
  for t in s.things
    b = t.box
    (b[1] - reach <= p[1] <= b[3] + reach && b[2] - reach <= p[2] <= b[4] + reach) || continue
    area = (b[3] - b[1] + 2reach) * (b[4] - b[2] + 2reach)
    # The title block is behind everything that's on it
    t.kind == "title_block" && (area *= 100)
    area < least && ((best, least) = (t, area))
  end
  best
end

"The view on the sheet at `p`: the id of the view whose box is round the point, or nothing"
view_at(s::Sheets, p) = begin
  reach = REACH / max(s.zoom, 1e-3)
  best, least = nothing, Inf
  for t in s.things
    t.kind == "view" || continue
    b = t.box
    (b[1] - reach <= p[1] <= b[3] + reach && b[2] - reach <= p[2] <= b[4] + reach) || continue
    area = (b[3] - b[1]) * (b[4] - b[2])
    area < least && ((best, least) = (t.id, area))
  end
  best
end

"The line of a view that's at `p`: `(group, mark)` of the sheet's marks, or nothing"
line_at(s::Sheets, p) = begin
  s.marks === nothing && return nothing
  id = view_at(s, p)
  id === nothing && return nothing
  t = thing(s, id)
  reach = 6.0 / max(s.zoom, 1e-3)
  for g in t.groups
    s.marks.groups[g].kind == "view" || continue
    k = Drawings.near_mark(s.marks, g, p[1], p[2], reach)
    k === nothing || return (g, k)
  end
  nothing
end

# --- the sheet ---------------------------------------------------------------------------

"The part of the editor that the sheet is drawn in, under the panels"
@def mutable struct SheetCanvas <: SemanticUI
  of::Any = nothing    # the DesignView
end

describe(::SheetCanvas) = Box(width(grow=grow), height(grow=grow))

"The place on the sheet, in mm from its top left corner, that's at `w`, a place in the window"
on_sheet(s::Sheets, w) = ((num(w[1]) - s.area[1] - s.at[1]) / max(s.zoom, 1e-6), (num(w[2]) - s.area[2] - s.at[2]) / max(s.zoom, 1e-6))

"Where the sheet is in the window: its left, top, width and height in px"
sheet_box(s::Sheets) = begin
  w, h = sheet_size(s)
  (s.area[1] + s.at[1], s.area[2] + s.at[2], w * s.zoom, h * s.zoom)
end

"""
The part of the canvas that the panels leave the sheet: its left, top, width
and height in px of the window. Fit shows the whole sheet in it.
"""
free_area(v::DesignView, s::Sheets) = begin
  l, t, w, h = s.area
  edge(key, f, otherwise) = (n = get(v.parts, key, nothing); r = n === nothing ? nothing : rect(n); r === nothing ? otherwise : f(r))
  top = edge(:dwg_ribbon, r -> num(r.top + r.height) - t, 110.0)
  left = s.browsing ? edge(:dwg_browser, r -> num(r.left + r.width) - l, 8.0 + num(BROWSER_W)) : 8.0
  right = s.form !== nothing ? edge(:dwg_form, r -> l + w - num(r.left), num(SIDE_W) + 16) : 0.0
  bottom = 56.0
  (l + left, t + top, max(w - left - right, 60.0), max(h - top - bottom, 60.0))
end

"Show all of the sheet, in the room that the panels leave"
fit!(v::DesignView, s::Sheets) = begin
  W, H = sheet_size(s)
  l, t, w, h = free_area(v, s)
  s.zoom = 0.94min(w / W, h / H)
  s.at = (l - s.area[1] + (w - W * s.zoom) / 2, t - s.area[2] + (h - H * s.zoom) / 2)
  s.zoomed = time()
  s
end

"How many px of the window a mm of paper is at the sheet's true size: 100 % in the bar at the bottom"
const TRUE_SIZE = 96 / 25.4

"Make the sheet `by` times as big, keeping the place under `w`, a place in the window, where it is"
zoom!(s::Sheets, by, w) = begin
  was = s.zoom
  s.zoom = clamp(s.zoom * by, 0.05 * TRUE_SIZE, 40 * TRUE_SIZE)
  k = s.zoom / was
  x, y = num(w[1]) - s.area[1], num(w[2]) - s.area[2]
  s.at = (x - (x - s.at[1]) * k, y - (y - s.at[2]) * k)
  s.zoomed = time()
  s
end

"Where the middle of the room that the panels leave is, in the window"
middle(v::DesignView, s::Sheets) = ((l, t, w, h) = free_area(v, s); (l + w / 2, t + h / 2))

"How many seconds the sheet's size is still for before its picture is made again at the new size"
const SETTLE = 0.15

"How many pixels of the screen a picture of a sheet is at most along its longer side. A bigger one is drawn line by line."
const MOST_SHOT = 6000

"The colours of the editor of a drawing: the desk round the sheet, the paper, its lines, and what's lit"
sheet_colours(t) = (desk = Ink.mixed(t.surface, colorant"black", dark(t) ? 0.32 : 0.075), paper = t.surface, ink = t.text,
                    lit = t.accent, faint = Ink.faded(t.accent, 0.55), band = Ink.faded(t.accent, 0.12))

draw(ctx, size, ui::ConcreteRect, c::SheetCanvas) = begin
  v = c.of
  s = sheets(v)
  t = theme(c)
  colours = sheet_colours(t)
  s.area = (num(ui.left), num(ui.top), max(num(ui.width), 1.0), max(num(ui.height), 1.0))
  # A form of the 3D editor is as tall as this room lets it be
  v.area = s.area
  fill_rect(ctx, s.area, colours.desk)
  sheet = s.marks
  sheet === nothing && return nothing
  s.zoom == 0 && fit!(v, s)
  to = sheet_box(s)
  # The paper, with a shadow under it
  fill_rect(ctx, (to[1] + 1, to[2] + 2, to[3], to[4]), RGBA(0, 0, 0, dark(t) ? 0.35 : 0.12))
  fill_rect(ctx, to, colours.paper)
  d = Drawings.density(ctx)
  W, H = round(Int, to[3] * d), round(Int, to[4] * d)
  (W < 1 || H < 1) && return nothing
  if max(W, H) > MOST_SHOT
    Drawings.paint!(ctx, sheet, to, colours.ink)
  else
    of = (objectid(sheet), colours.ink, getpid())
    shot = s.shot
    # While the sheet's size changes, its last picture is drawn bigger or smaller. It's made again once the size is still.
    still = time() - s.zoomed > SETTLE
    if shot === nothing || shot.of != of || (still && (shot.w, shot.h) != (W, H))
      drop_shot!(s)
      s.shot = shot = (of=of, image=Drawings.picture(sheet, Drawings.whole(sheet), W, H, colours.ink), w=W, h=H)
    end
    still || redraw_in!(c, SETTLE)
    if shot.image == C_NULL
      Drawings.paint!(ctx, sheet, to, colours.ink)
    else
      from = Ref(Skia.sk_rect_t(0f0, 0f0, Float32(shot.w), Float32(shot.h)))
      onto = Ref(Skia.sk_rect_t(Float32(to[1]), Float32(to[2]), Float32(to[1] + to[3]), Float32(to[2] + to[4])))
      paint = Skia.sk_paint_new()
      Skia.sk_canvas_draw_image_rect(ctx, Ptr{Skia.sk_image_t}(shot.image), from, onto, Ref(Drawings.SAMPLING), paint, Skia.SRC_RECT_CONSTRAINT_FAST)
      Skia.sk_paint_delete(paint)
    end
  end
  # What's selected, what the mouse is over, and what's moved while it's dragged, and after, until the sheet comes again
  d = s.drag
  moving = d !== nothing && d.kind == :move
  ghost = moving ? d.by : s.ghost === nothing ? (0.0, 0.0) : s.ghost
  lit(groups, ink, by=(0.0, 0.0)) = isempty(groups) ||
    Drawings.paint!(ctx, sheet, (to[1] + by[1] * s.zoom, to[2] + by[2] * s.zoom, to[3], to[4]), ink, Drawings.Part(groups, (0.0, 0.0, sheet.size...)))
  picked = picked_things(s)
  hovered = s.hover === nothing || s.hover in s.picked ? nothing : (i = findfirst(t -> pick_key(t) == s.hover, s.things); i === nothing ? nothing : s.things[i])
  hovered === nothing || moving || lit(hovered.groups, colours.faint)
  lit(reduce(vcat, (t.groups for t in picked), init=Int[]), colours.lit, ghost)
  # The lines of views that a tool has, and the one under the mouse
  f = s.form
  marks = f === nothing ? Any[] : Any[x.mark for x in picks_of(f) if hasproperty(x, :mark) && x.mark !== nothing]
  Drawings.paint_marks!(ctx, sheet, marks, to, colours.lit; more=2.5)
  s.line === nothing || Drawings.paint_marks!(ctx, sheet, [s.line], to, colours.faint; more=3.5)
  # The places that a tool was clicked at
  f === nothing || for x in picks_of(f)
    hasproperty(x, :at) && x.at !== nothing || continue
    cross(ctx, to[1] + x.at[1] * s.zoom, to[2] + x.at[2] * s.zoom, colours.lit)
  end
  f === nothing || tool_marks!(ctx, v, s, f, to, colours)
  # The box of a drag that selects
  if d !== nothing && d.kind == :band
    a, b = d.from, s.mouse
    box = (to[1] + min(a[1], b[1]) * s.zoom, to[2] + min(a[2], b[2]) * s.zoom, abs(b[1] - a[1]) * s.zoom, abs(b[2] - a[2]) * s.zoom)
    fill_rect(ctx, box, colours.band)
    outline_rect(ctx, box, colours.lit)
  end
  nothing
end

"Give back the picture of the sheet"
drop_shot!(s::Sheets) = begin
  s.shot === nothing || s.shot.image == C_NULL || Skia.sk_image_unref(Ptr{Skia.sk_image_t}(s.shot.image))
  s.shot = nothing
end

fill_rect(ctx, r, colour) = begin
  p = Ink.paint(colour)
  Skia.sk_canvas_draw_rect(ctx, Ref(Skia.sk_rect_t(Float32(r[1]), Float32(r[2]), Float32(r[1] + r[3]), Float32(r[2] + r[4]))), p)
  Skia.sk_paint_delete(p)
end

outline_rect(ctx, r, colour) = begin
  p = Ink.paint(colour; width=1.0)
  Skia.sk_canvas_draw_rect(ctx, Ref(Skia.sk_rect_t(Float32(r[1]), Float32(r[2]), Float32(r[1] + r[3]), Float32(r[2] + r[4]))), p)
  Skia.sk_paint_delete(p)
end

"A small cross at `(x, y)` in the window, where a tool was clicked"
cross(ctx, x, y, colour) = (Ink.line(ctx, (x - 5, y), (x + 5, y), colour, 1.5); Ink.line(ctx, (x, y - 5), (x, y + 5), colour, 1.5))

Views.sheet_cursor(v::DesignView) = begin
  s = sheets(v)
  s.pan || (s.drag !== nothing && s.drag.kind == :pan) ? :hand : s.form !== nothing && wants_click(s.form) ? :crosshair : :arrow
end

# --- the lines and views that tools click ------------------------------------------------

"A number to 4 places, as the commands take it"
r4(x) = round(Float64(x), digits=4)

"What SolidCraft says of the view `id`: where it is, its scale and what it looks along. Nothing until it has said."
view_info(s::Sheets, id) = get(s.views, id, nothing)

"The middle of the view `id` on the sheet, in mm from its bottom left corner, as the commands that place things on a view take it"
view_centre(s::Sheets, id) = begin
  info = view_info(s, id)
  info === nothing && return nothing
  at = get(get(info, "place", JSON.Object()), "at", nothing)
  at isa AbstractVector && return (Float64(at[1]), Float64(at[2]))
  b = get(info, "boundary_mm", nothing)
  b === nothing ? nothing : ((b["min"][1] + b["max"][1]) / 2, (b["min"][2] + b["max"][2]) / 2)
end

"How big the view `id` draws the design: 1.5 for a scale of 1.5:1"
view_scale(info) = begin
  text = get(get(get(info, "settings", JSON.Object()), "scale", JSON.Object()), "value", "1:1")
  m = match(r"^\s*([\d.]+)\s*:\s*([\d.]+)\s*$", string(text))
  m === nothing ? 1.0 : parse(Float64, m[1]) / parse(Float64, m[2])
end

"""
The point of the view `id`'s plane, in mm of the design from its origin, that
is at `p` on the sheet: as a section's cutting line and a break take it.
"""
on_plane(s::Sheets, id, p) = begin
  info = view_info(s, id)
  c = view_centre(s, id)
  (info === nothing || c === nothing) && return nothing
  ext = get(info, "extents", nothing)
  ext === nothing && return nothing
  middle = ((ext["min"][1] + ext["max"][1]) / 2, (ext["min"][2] + ext["max"][2]) / 2)
  k = view_scale(info)
  q = up(s, p)
  dx, dy = (q[1] - c[1]) / k, (q[2] - c[2]) / k
  turn = -deg2rad(Float64(get(info, "rotation", 0.0)))
  (middle[1] + dx * cos(turn) - dy * sin(turn), middle[2] + dx * sin(turn) + dy * cos(turn))
end

"A place `p` on the sheet in mm from the middle of the view `id`, as notes and frames on a view take it"
from_view(s::Sheets, id, p) = (c = view_centre(s, id); c === nothing ? nothing : (q = up(s, p); [r4(q[1] - c[1]), r4(q[2] - c[2])]))

"The edge `e` as the commands take it"
ref(e) = JSON.Object("body" => e["body"], "index" => e["index"])

"Is the edge `e` straight?"
straight(e) = begin
  a, b = e["start"], e["end"]
  hypot((Float64(a[i]) - Float64(b[i]) for i in 1:3)...) >= 0.999 * Float64(e["length"]) - 1e-6
end

"Is the edge `e` a whole circle?"
circle(e) = maximum(abs(Float64(e["start"][i]) - Float64(e["end"][i])) for i in 1:3) < 1e-6 && Float64(e["length"]) > 0

"The way along the straight edge `e`, in the design"
along(e) = (d = [Float64(e["end"][i]) - Float64(e["start"][i]) for i in 1:3]; n = sqrt(sum(abs2, d)); n == 0 ? d : d ./ n)

"Do the straight edges `a` and `b` run the same way?"
parallel(a, b) = begin
  u, w = along(a), along(b)
  sqrt(sum(abs2, (u[2]w[3] - u[3]w[2], u[3]w[1] - u[1]w[3], u[1]w[2] - u[2]w[1]))) < 1e-4
end

"The box round the line `mark` of the sheet, `(left, top, right, bottom)` in mm, or nothing"
mark_box(s::Sheets, mark) = begin
  (mark === nothing || s.marks === nothing) && return nothing
  Drawings.ready!(s.marks)
  g, k = mark
  p = s.marks.made[g][k]
  p == C_NULL && return nothing
  r = Ref(Skia.sk_rect_t(0f0, 0f0, 0f0, 0f0))
  Skia.sk_path_get_bounds(Ptr{Skia.sk_path_t}(p), r)
  (Float64(r[].left), Float64(r[].top), Float64(r[].right), Float64(r[].bottom))
end

"Which way a size goes that's square to the line `pick` on the sheet: across a line up the page, horizontal"
square_to(s::Sheets, pick) = begin
  b = mark_box(s, pick.mark)
  b === nothing && return "aligned"
  w, h = b[3] - b[1], b[4] - b[2]
  w < 0.05h ? "horizontal" : h < 0.05w ? "vertical" : "aligned"
end

"Which way a size goes between the middles of the lines `a` and `b`, with its number at `at`: over or under them, horizontal"
across(s::Sheets, a, b, at) = begin
  ba, bb = mark_box(s, a.mark), mark_box(s, b.mark)
  (ba === nothing || bb === nothing) && return "aligned"
  mx = (ba[1] + ba[3] + bb[1] + bb[3]) / 4
  my = (ba[2] + ba[4] + bb[2] + bb[4]) / 4
  abs(at[2] - my) > abs(at[1] - mx) ? "horizontal" : "vertical"
end

"""
What a dimension measures between the lines `lines`, one or two, with its
number at `at`: a straight edge's length, a circle's diameter, the distance
between two lines or two circles, or the angle between two lines. Nothing for
two lines of two views.
"""
dimension_kind(s::Sheets, lines, at) = begin
  e1 = lines[1].edge
  # The outline of a round face, with no edge along it: a cylinder's diameter, or how far it is from another round face
  cylinder(e) = JSON.Object("cylinder" => JSON.Object("face" => ref(e)))
  if length(lines) == 1
    outline(e1) && return cylinder(e1)
    return straight(e1) ? JSON.Object("length" => JSON.Object("edge" => ref(e1))) : JSON.Object("radial" => JSON.Object("edge" => ref(e1)))
  end
  lines[1].view == lines[2].view || return nothing
  e2 = lines[2].edge
  if outline(e1) || outline(e2)
    (outline(e1) && outline(e2)) || return nothing
    e1["index"] == e2["index"] && return cylinder(e1)
    return JSON.Object("faces" => JSON.Object("a" => ref(e1), "b" => ref(e2), "direction" => across(s, lines[1], lines[2], at)))
  end
  linear(a, b, way) = JSON.Object("linear" => JSON.Object("a" => a, "b" => b, "direction" => way))
  middle(e) = JSON.Object("centre" => ref(e))
  if !straight(e1) && !straight(e2)
    linear(middle(e1), middle(e2), across(s, lines[1], lines[2], at))
  elseif straight(e1) && straight(e2)
    parallel(e1, e2) ? linear(e1["start"], e2["start"], square_to(s, lines[1])) : JSON.Object("angle" => JSON.Object("a" => ref(e1), "b" => ref(e2)))
  else
    round_, flat = straight(e1) ? (e2, lines[1]) : (e1, lines[2])
    linear(middle(round_), flat.edge["start"], square_to(s, flat))
  end
end

"""
The parameters of `drawing.dimension.add` for a dimension of the lines
`lines` of a view, which measures `kind`, with its number at `at` on the sheet.
"""
dimension_params(v::DesignView, s::Sheets, f::Form, lines, kind, at) = begin
  # A length or an angle in a view that sees it slanted reads as drawn, or at its true size
  if get(f.values, :reading, "projected") == "true"
    for k in ("length", "linear", "angle")
      haskey(kind, k) && (kind[k]["reading"] = "true")
    end
  end
  params = JSON.Object("view" => lines[1].view, "kind" => kind, "text_to_mm" => up(s, at), "decimals" => f.values[:decimals])
  tolerance = tolerance_of(v, f)
  tolerance === nothing || (params["tolerance"] = tolerance)
  params
end

"""
Ask SolidCraft what the dimension of the lines that the form `f` has would
look like with its number at the mouse, so the sheet shows it there. It asks
once at a time: when the answer comes and the mouse has moved, it asks again.
"""
preview!(v::DesignView, s::Sheets, f::Form) = begin
  f.tool == :dimension || return
  lines = [x for x in f.picks if x.kind == :line]
  isempty(lines) && return (f.preview = nothing)
  f.previewing && return
  at = s.mouse
  kind = dimension_kind(s, lines, at)
  kind === nothing && return (f.preview = nothing)
  params = dimension_params(v, s, f, lines, kind, at)
  params["dry_run"] = true
  f.previewing = true
  v.parts[:glances] = Views.glances(v) + 1
  Models.ask!(model(v), "drawing.dimension.add", params) do answer, problem
    v.parts[:glances] = max(0, Views.glances(v) - 1)
    f.previewing = false
    s.form === f || return
    # A click put the dimension there, or chose other lines, while SolidCraft was asked
    [x for x in f.picks if x.kind == :line] == lines || return (f.preview = nothing; preview!(v, s, f))
    # Lines that can't make a dimension show none, and the click says why
    f.preview = problem === nothing && answer isa JSON.Object ? answer : nothing
    s.mouse != at && wants(f) == :line_or_place && preview!(v, s, f)
    redraw_in!(v, 0)
  end
  nothing
end

"""
Draw the dimension that SolidCraft's dry run `answer` lays out: its extension
lines, its dimension lines, its arrows and its number. Its places are in mm of
the sheet, up the page from its bottom left corner.
"""
dimension_preview!(ctx, s::Sheets, answer, to, colour) = begin
  layout = get(answer, "layout", nothing)
  layout isa JSON.Object || return
  at(q) = (p = down(s, q); (to[1] + p[1] * s.zoom, to[2] + p[2] * s.zoom))
  for key in ("extension_lines", "dimension_lines"), l in get(layout, key, Any[])
    length(l) >= 2 && Ink.through(ctx, [at(q) for q in l], colour, 1.0)
  end
  # An arrow is 3 mm long and 1 mm wide on the paper. It points the way that `points` says, up the page.
  for a in get(layout, "arrows", Any[])
    tip, way = at(a["tip"]), a["points"]
    dx, dy = Float64(way[1]), -Float64(way[2])
    long, half = 3.0 * s.zoom, 0.5 * s.zoom
    base = (tip[1] - dx * long, tip[2] - dy * long)
    Ink.through(ctx, [tip, (base[1] - dy * half, base[2] + dx * half), (base[1] + dy * half, base[2] - dx * half)], colour; closed=true, fill=true)
  end
  # The number, along the long side of its box. The box is as tall as its capitals, and as wide as the number.
  text = string(get(answer, "text", ""))
  isempty(text) && return
  for box in get(layout, "text_boxes", Any[])
    length(box) == 4 || continue
    c = [at(q) for q in box]
    along = (c[2][1] - c[1][1], c[2][2] - c[1][2])
    wide_, tall = hypot(along...), hypot(c[3][1] - c[2][1], c[3][2] - c[2][2])
    wide_ < 2 && continue
    size = min(tall / 0.7, wide_ / max(Ink.wide(text, 100.0) / 100, 1e-6))
    middle = (sum(q[1] for q in c) / 4, sum(q[2] for q in c) / 4)
    Skia.sk_canvas_save(ctx)
    Skia.sk_canvas_translate(ctx, Float32(middle[1]), Float32(middle[2]))
    Skia.sk_canvas_rotate_radians(ctx, Float32(atan(along[2], along[1])))
    Ink.words(ctx, text, 0.0, 0.0, size, colour; at=:middle)
    Skia.sk_canvas_restore(ctx)
  end
end

"""
What `body_topology` says of the body `body`, its edges and its faces: `then`
gets it, or nothing. It's asked for once for each revision of the design.
"""
topology!(then, v::DesignView, s::Sheets, body) = begin
  m = model(v)
  rev = get(m.doc, "revision", nothing)
  s.edges_of == rev || (empty!(s.edges); s.edges_of = rev)
  haskey(s.edges, body) && return then(s.edges[body])
  Models.free(m) do
    m.engine === nothing && return then(nothing)
    Engines.call!(m.engine, "body_topology", JSON.Object("body" => body)) do answer, problem
      topo = answer isa JSON.Object ? answer : nothing
      topo === nothing || (s.edges[body] = topo)
      then(topo)
    end
  end
end

"The edge or the face (`key` is edges or faces) number `index` of the body `body` in `topo`, with its body, or nothing"
listed(topo, key, body, index) = begin
  topo === nothing && return nothing
  list = get(topo, key, Any[])
  i = findfirst(e -> e isa JSON.Object && get(e, "index", -1) == index, list)
  i === nothing ? nothing : (e = copy(list[i]); e["body"] = body; e)
end

"The edge `index` of the body `body`, as `body_topology` lists it, with its body: `then` gets it, or nothing"
edge_of!(then, v::DesignView, s::Sheets, body, index) = topology!(topo -> then(listed(topo, "edges", body, index)), v, s, body)

"""
The straight edge of the body `body` that the view `view` draws along the
line `mark`, which is at `p` on the sheet: `then` gets it, or nothing. Of
several, it's the longest in the view. SolidCraft names some lines as the
outline of a curved face, as where a rounded corner seen side on meets a flat
face, though an edge is drawn there too.
"""
edge_along!(then, v::DesignView, s::Sheets, view, body, p, mark) = begin
  info = view_info(s, view)
  frame = info === nothing ? nothing : get(info, "direction", nothing)
  q = on_plane(s, view, p)
  (frame isa JSON.Object && q !== nothing) || return then(nothing)
  o, X, Y, d = (Float64.(frame[k]) for k in ("origin", "x", "y", "direction"))
  flat(P) = (P = Float64.(P) .- o; (sum(P .* X), sum(P .* Y)))
  # How near the line the click may be, in mm of the design, as SolidCraft was asked
  near = 8 / max(s.zoom, 1e-3) / view_scale(info) + 0.05
  # The line's box, in mm of the view's plane: an edge along it is in it
  b = mark_box(s, mark)
  box = b === nothing ? nothing : (cs = [on_plane(s, view, c) for c in ((b[1], b[2]), (b[3], b[2]), (b[1], b[4]), (b[3], b[4]))];
    any(c -> c === nothing, cs) ? nothing : (minimum(first, cs) - near, minimum(last, cs) - near, maximum(first, cs) + near, maximum(last, cs) + near))
  inside(a) = box === nothing || (box[1] <= a[1] <= box[3] && box[2] <= a[2] <= box[4])
  topology!(v, s, body) do topo
    best, longest, depth = nothing, 0.0, Inf
    for e in (topo === nothing ? Any[] : get(topo, "edges", Any[]))
      e isa JSON.Object && straight(e) || continue
      a, z = flat(e["start"]), flat(e["end"])
      long = hypot(z[1] - a[1], z[2] - a[2])
      long < 1e-3 && continue
      inside(a) && inside(z) || continue
      t = clamp(((q[1] - a[1]) * (z[1] - a[1]) + (q[2] - a[2]) * (z[2] - a[2])) / long^2, 0.0, 1.0)
      hypot(a[1] + t * (z[1] - a[1]) - q[1], a[2] + t * (z[2] - a[2]) - q[2]) <= near || continue
      # Of two as long, the one nearer the eye
      deep = sum((Float64.(get(e, "mid", e["start"])) .- o) .* d)
      if long > longest + 1e-6 || (abs(long - longest) <= 1e-6 && deep < depth)
        best, longest, depth = e, long, deep
      end
    end
    then(best === nothing ? nothing : (e = copy(best); e["body"] = body; e))
  end
end

"Is the line `e` of a pick the outline of a round face, with no edge along it?"
outline(e) = e isa JSON.Object && get(e, "outline", false) == true

"""
Ask SolidCraft which line of a view is at `p` on the sheet: `then` gets a pick
of it, or nothing. A line that's the outline of a curved face is the edge
drawn along it. With no such edge, it's the face's outline, marked by
`outline`, when `outlines` is true, as a dimension can measure it.
"""
line_pick!(then, v::DesignView, s::Sheets, f, p; outlines=false) = begin
  m = model(v)
  f.asking = true
  reach = r4(8 / max(s.zoom, 1e-3))
  Models.ask!(m, "drawing.scene.line", JSON.Object("sheet" => s.sheet, "point_mm" => up(s, p), "band_mm" => reach)) do answer, problem
    line = answer isa JSON.Object ? get(answer, "line", nothing) : nothing
    source = line isa JSON.Object ? get(line, "source", nothing) : nothing
    kind = source isa JSON.Object ? get(source, "kind", "") : ""
    kind in ("edge", "silhouette") || return (f.asking = false; then(nothing))
    view, body, mark = String(line["view"]), String(line["body"]), line_at(s, p)
    done(edge) = (f.asking = false; then(edge === nothing ? nothing : Pick(:line, view, p, mark, edge)); redraw_in!(v, 0))
    kind == "edge" && return edge_of!(done, v, s, body, Int(source["edge"]))
    edge_along!(v, s, view, body, p, mark) do edge
      (edge !== nothing || !outlines) && return done(edge)
      topology!(v, s, body) do topo
        face = listed(topo, "faces", body, Int(source["face"]))
        face === nothing || (face["outline"] = true)
        done(face)
      end
    end
  end
end

# --- changes ---------------------------------------------------------------------------

"""
Run the command `command` of SolidCraft, which changes the drawing. What goes
wrong is said in the form `f`, or under the toolbar when there's no form.
`then` gets the answer when it works.
"""
run!(v::DesignView, f, command, params; then=nothing) = begin
  m = model(v)
  Models.change!(m, command, params; quiet=f !== nothing, then=(answer, problem) -> begin
    if problem !== nothing
      f === nothing || (f.problem = String(problem))
    else
      f === nothing || (f.problem = "")
      then === nothing || then(answer)
    end
    redraw_in!(v, 0)
  end)
end

"Move what's selected by `by`, in mm of the sheet"
move!(v::DesignView, s::Sheets, by) = begin
  hypot(by...) < 1e-6 && return
  objects, labels = String[], String[]
  for k in s.picked
    if startswith(k, "label:")
      push!(labels, k[7:end])
    else
      t = thing(s, k)
      t === nothing || t.kind == "title_block" || push!(objects, k)
    end
  end
  isempty(objects) && isempty(labels) && return
  # It's drawn where it was moved to until the sheet comes again, or the move fails
  s.ghost = by
  params = JSON.Object("objects" => objects, "labels" => labels, "by_mm" => [r4(by[1]), r4(-by[2])])
  Models.change!(model(v), "drawing.object.move", params; then=(answer, problem) -> (problem === nothing || (s.ghost = nothing); redraw_in!(v, 0)))
end

"""
Take what's selected off the drawing, as one step that ⌘Z takes back. A view's
name is hidden. The title block stays. SolidCraft deletes tables and revision
tags with their own commands, and the rest with one: they all go, or none do.
"""
remove!(v::DesignView, s::Sheets) = begin
  plain = JSON.Object[]
  steps = Pair{String,JSON.Object}[]
  for k in s.picked
    if startswith(k, "label:")
      push!(steps, "drawing.view.edit" => JSON.Object("view" => k[7:end], "set" => JSON.Object("label" => JSON.Object("shown" => false))))
    else
      t = thing(s, k)
      (t === nothing || t.kind == "title_block") && continue
      t.kind in ("parts_list", "revision_table") ? push!(steps, "drawing.table.delete" => JSON.Object("table" => k)) :
      t.kind == "revision_tag" ? push!(steps, "drawing.revision.tag.delete" => JSON.Object("tag" => k)) :
      push!(plain, JSON.Object("type" => "drawing", "drawing" => s.drawing, "object" => k))
    end
  end
  # The name of a view that goes goes with it
  gone = Set(x["object"] for x in plain)
  filter!(x -> !(x.first == "drawing.view.edit" && x.second["view"] in gone), steps)
  isempty(plain) || pushfirst!(steps, "selection.delete" => JSON.Object("items" => plain))
  isempty(steps) && return v
  empty!(s.picked)
  steps!(v, steps)
end

"""
Run the commands `steps`, each `command => params`, as one change: they all
work, or none of them do, and ⌘Z takes them all back.
"""
steps!(v::DesignView, steps) = begin
  length(steps) == 1 && return run!(v, nothing, steps[1]...)
  m = model(v)
  before = Models.undos(m)
  Models.batch!(m, steps; then=(_, problem) -> begin
    problem === nothing && Models.refresh!(m; then=() -> Models.together!(m, before))
    redraw_in!(v, 0)
  end)
  v
end

# --- the tools -------------------------------------------------------------------------

"Each tool: its name, its icon, and what its tip says"
const TOOLS = Dict{Symbol,NamedTuple{(:name, :icon, :tip),NTuple{3,String}}}(
  :base => (name="Base View", icon="dwg_base", tip="A view of the design, looking from one side (B)"),
  :projected => (name="Projected", icon="dwg_projected", tip="A view that looks at another view from beside it, over it or under it (P)"),
  :section => (name="Section", icon="dwg_section", tip="A view of the design cut along a line"),
  :detail => (name="Detail", icon="dwg_detail", tip="A part of a view, bigger"),
  :breaks => (name="Break", icon="dwg_break", tip="Leave out a band of a long view"),
  :auxiliary => (name="Auxiliary", icon="dwg_auxiliary", tip="A view that looks square to a sloping line of another view"),
  :flat => (name="Flat Pattern", icon="layers", tip="The flat shape of a sheet-metal part, with its bend lines"),
  :symbol => (name="Symbol", icon="asterisk", tip="A symbol that the drawing has, like a mark of a surface's finish"),
  :template => (name="Template", icon="file-earmark-ruled", tip="Give the sheets the paper, border and title block of a template, or save the drawing as one"),
  :move_sheet => (name="To Sheet", icon="box-arrow-right", tip="Move the selected views to another sheet"),
  :copy_sheet => (name="Copy", icon="copy", tip="Copy the selected views to another sheet"),
  :image => (name="Image", icon="image", tip="A picture from a PNG or JPEG file"),
  :dimension => (name="Dimension", icon="dimension", tip="A length, a diameter, a distance or an angle (D)"),
  :model_dims => (name="Model Dims.", icon="dwg_model_dims", tip="The design's own dimensions, on a view"),
  :hole => (name="Hole Callout", icon="dwg_hole", tip="What drilled a hole, like Ø6.00 THRU"),
  :frame => (name="GD&T", icon="dwg_frame", tip="A feature control frame: a tolerance of form, place or direction"),
  :datum => (name="Datum", icon="dwg_datum", tip="A datum feature: a letter that frames measure from"),
  :note => (name="Note", icon="dwg_note", tip="Text on the sheet (N)"),
  :leader => (name="Leader Note", icon="dwg_leader", tip="Text with a line to a line of a view"),
  :centre_mark => (name="Centre Mark", icon="dwg_centre_mark", tip="The cross at the middle of a circle"),
  :centre_line => (name="Centre Line", icon="dwg_centre_line", tip="The line between two circles or two lines"),
  :parts_list => (name="Parts List", icon="dwg_parts_list", tip="A table of the parts that the sheet shows"),
  :balloon => (name="Balloon", icon="dwg_balloon", tip="A balloon names a part of an assembly. This design is one part."),
  :revision_table => (name="Revision Tbl.", icon="dwg_revision_table", tip="A table of the drawing's revisions"),
  :update => (name="Update", icon="arrow-repeat", tip="Draw the views again from the design as it is now"),
  :check => (name="Check", icon="clipboard-check", tip="Find what's wrong or missing in the drawing"),
  :add_revision => (name="Add Revision", icon="dwg_revision", tip="A row of the revision table"),
  :issue => (name="Issue Rev.", icon="dwg_issue", tip="Add a revision and issue it"),
  :rev_tag => (name="Revision Tag", icon="dwg_rev_tag", tip="A triangle with a revision, at what it changed"),
  :export => (name="Export", icon="box-arrow-up", tip="Write the drawing to a PDF, SVG, PNG or DXF file"),
  :print => (name="Print", icon="printer", tip="Print the drawing"),
  :new_sheet => (name="New Sheet", icon="file-earmark-plus", tip="Add a sheet to the drawing"),
  :sheet_settings => (name="Sheet", icon="dwg_sheet", tip="The sheet's name, paper and title block"),
  :drawing_settings => (name="Drawing", icon="gear", tip="The drawing's name, projection, units and lines"),
)

"The toolbar's tabs, each with its groups of tools, as SolidCraft's Drawing workspace has them"
const TABS = [
  "Layout" => ["Views" => [:base, :projected, :section, :detail, :breaks, :auxiliary, :flat], "Arrange" => [:move_sheet, :copy_sheet], "Insert" => [:image]],
  "Annotate" => ["Measure" => [:dimension, :model_dims, :hole], "GD&T" => [:frame, :datum], "Notes" => [:note, :leader],
                 "Symbols" => [:centre_mark, :centre_line, :symbol]],
  "Parts & Tables" => ["Assembly" => [:parts_list, :balloon], "Tables" => [:revision_table]],
  "Review" => ["Changes" => [:update, :check], "Revision" => [:add_revision, :issue, :rev_tag], "Output" => [:export, :print],
               "Sheets" => [:new_sheet, :sheet_settings, :template, :drawing_settings]],
]

"The letter that starts a tool, while the editor has the keyboard"
const LETTERS = Dict('b' => :base, 'p' => :projected, 'd' => :dimension, 'n' => :note)

"The forms of a thing's settings: what each is called, and its icon"
const SETTINGS = Dict(:edit_view => ("View", "dwg_base"), :edit_dimension => ("Dimension", "dimension"), :edit_note => ("Note", "dwg_note"),
                      :edit_title => ("Title Block", "dwg_sheet"), :edit_table => ("Table", "dwg_parts_list"), :edit_frame => ("GD&T", "dwg_frame"),
                      :edit_datum => ("Datum", "dwg_datum"), :edit_mark => ("Centre Mark", "dwg_centre_mark"),
                      :edit_tag => ("Revision Tag", "dwg_rev_tag"), :edit_symbol => ("Symbol", "asterisk"), :edit_revision => ("Revision", "dwg_revision"))

form_name(f::Form) = haskey(TOOLS, f.tool) ? TOOLS[f.tool].name : f.tool == :check_results ? "Check Drawing" : first(get(SETTINGS, f.tool, ("", "")))
form_icon(f::Form) = haskey(TOOLS, f.tool) ? TOOLS[f.tool].icon : f.tool == :check_results ? "clipboard-check" : last(get(SETTINGS, f.tool, ("", "feature")))

"Is the tool `tool` off, as Balloon is for a design that's one part?"
off(v::DesignView, s::Sheets, tool) = tool == :balloon || (s.doc === nothing && tool != :drawing_settings) || (tool == :symbol && isempty(symbol_list(s))) ||
  (tool in (:move_sheet, :copy_sheet) && (length(sheet_list(s)) < 2 || !any(k -> (t = thing(s, k); t !== nothing && t.kind == "view"), s.picked)))

"What the next click of the form `f` is for: :view, :line, :line_or_place, :place, or :none when it takes no clicks"
wants(f::Form) = begin
  t, n = f.tool, length(f.picks)
  t == :base ? (get(f.values, :standard, false) ? :none : :place) :
  t == :projected ? (n == 0 ? :view : :place) :
  t in (:section, :detail) ? (n == 0 ? :view : :place) :
  t == :breaks ? (n == 0 ? :view : :place) :
  t in (:auxiliary, :hole, :frame, :datum, :leader) ? (n == 0 ? :line : :place) :
  t == :dimension ? (n == 0 ? :line : :line_or_place) :
  t == :model_dims ? :view :
  t in (:note, :rev_tag, :flat, :symbol) ? :place :
  t in (:centre_mark, :centre_line) ? :line :
  t == :image ? (get(f.values, :file, "") == "" ? :none : :place) : :none
end

wants_click(f) = f !== nothing && wants(f) != :none
picks_of(f::Form) = f.picks

"What the form `f` asks for next"
prompt(f::Form) = begin
  t, n = f.tool, length(f.picks)
  f.asking && return "SolidCraft is finding which line that is…"
  rect_ = get(f.values, :shape, "circle") == "rectangle"
  t == :base ? (get(f.values, :standard, false) ? "Press Place to put the front, top, right and iso views on the sheet." :
                "Choose which way it looks, then click the sheet where it goes.") :
  t == :projected ? (n == 0 ? "Click the view to look from." : "Click where the new view goes: beside, over or under the view, or at a corner for an iso view.") :
  t == :section ? ("Click in a view where the cutting line starts.", "Click where the cutting line ends.", "Click where the section view goes.")[min(n + 1, 3)] :
  t == :detail ? (rect_ ? ("Click in a view at a corner of the part to show.", "Click the opposite corner.", "Click where the detail view goes.") :
                  ("Click in a view at the middle of the part to show.", "Click how far the circle goes.", "Click where the detail view goes."))[min(n + 1, 3)] :
  t == :breaks ? (iseven(n) ? (n == 0 ? "Click in a view where a break starts." : "Click where another break starts, or press Finish.") : "Click where the break ends.") :
  t == :auxiliary ? (n == 0 ? "Click a straight line of a view. The new view looks square to it." : "Click where the new view goes.") :
  t == :dimension ? (n == 0 ? "Click a line of a view: a straight edge, a circle or an arc." : "Click another line, or click where the number goes.") :
  t == :model_dims ? "Click a view. The design's own dimensions go on it." :
  t == :hole ? (n == 0 ? "Click the circle of a hole in a view." : "Click where the callout goes.") :
  t == :frame ? (n == 0 ? "Click the line of the face that the frame controls." : "Click where the frame goes.") :
  t == :datum ? (n == 0 ? "Click the line of the face that the datum is on." : "Click where the datum goes.") :
  t == :note ? "Type the text, then click the sheet where it goes." :
  t == :leader ? (n == 0 ? "Type the text, then click the line that the note points to." : "Click where the note goes.") :
  t == :centre_mark ? "Click a circle of a view. Each click adds a centre mark." :
  t == :centre_line ? (n == 0 ? "Click a circle or a straight line of a view." : "Click a second one. The centre line goes between them.") :
  t == :rev_tag ? "Click where the revision tag goes." :
  t == :flat ? "Click where the flat pattern goes." :
  t == :symbol ? "Choose the symbol, then click where it goes." :
  t == :image ? (get(f.values, :file, "") == "" ? "Choose a PNG or JPEG file." : n == 0 ? "Click where a corner of the picture goes." : "Click the opposite corner.") : ""
end

"A field of the form `f`, kept under `name`: `text` is what it holds when it's first shown"
field(v::DesignView, f::Form, name; text="", placeholder="") = input!(v, (:dwg_field, f.serial, name); text=string(text), placeholder)

"The text of the field `name` of the form `f`, without spaces at its ends"
typed(v::DesignView, f::Form, name) = (box = get(v.parts, (:dwg_field, f.serial, name), nothing); box === nothing ? "" : strip(text_of(box)))

"A number in the field `name` of the form `f`, or `otherwise`"
typed_number(v::DesignView, f::Form, name, otherwise=nothing) = something(tryparse(Float64, typed(v, f, name)), Some(otherwise))

"Start the tool `tool`, or end it when it's in use. Some tools do what they do at once."
start!(v::DesignView, s::Sheets, tool::Symbol, window) = begin
  focus(v)
  s.form !== nothing && s.form.tool == tool && return (s.form = nothing; v)
  off(v, s, tool) && return v
  m = model(v)
  tool == :update && return (run!(v, nothing, "drawing.update", JSON.Object()); v)
  tool == :parts_list && return (run!(v, nothing, "drawing.table.add", JSON.Object("sheet" => s.sheet, "kind" => "parts_list")); v)
  tool == :revision_table && return (run!(v, nothing, "drawing.table.add", JSON.Object("sheet" => s.sheet, "kind" => "revision")); v)
  tool == :new_sheet && return (new_sheet!(v, s); v)
  tool == :print && return (print!(v, s, window); v)
  tool == :export && return (export_menu!(v, s, window); v)
  tool in (:move_sheet, :copy_sheet) && return (sheet_menu!(v, s, window, tool == :copy_sheet); v)
  tool == :check && return (check!(v, s); v)
  f = Form(tool=tool, serial=(SERIAL[] += 1))
  defaults!(v, s, f)
  if tool == :image
    path = choose_file(v, ["png", "jpg", "jpeg"])
    path === nothing && return v
    f.values[:file] = path
  end
  s.form = f
  # The templates that SolidCraft has, and the drawing's standard of GD&T
  tool == :template && Models.ask!(m, "drawing.template.list") do answer, _
    list = answer isa JSON.Object ? [x for x in get(answer, "templates", Any[]) if x isa JSON.Object] : Any[]
    f.values[:templates] = list
    k = findfirst(x -> get(x, "default", false) === true, list)
    isempty(list) || (f.values[:template] = String(list[something(k, 1)]["name"]))
    redraw_in!(v, 0)
  end
  tool == :drawing_settings && Models.ask!(m, "drawing.gdt.choices", JSON.Object("pick" => "surface", "characteristic" => "flatness")) do answer, _
    standard = answer isa JSON.Object ? get(answer, "standard", nothing) : nothing
    standard isa AbstractString && (f.values[:gdt] = f.values[:gdt_was] = String(standard))
    redraw_in!(v, 0)
  end
  v
end

"The symbols that the drawing has, as `drawing.inspect` has them: each has its id, name and prompts"
symbol_list(s::Sheets) = s.doc === nothing ? Any[] : [x for x in get(s.doc, "symbols", Any[]) if x isa JSON.Object]

"The symbol with the id `id`, or nothing"
symbol_of(s::Sheets, id) = (k = findfirst(x -> get(x, "id", "") == id, symbol_list(s)); k === nothing ? nothing : symbol_list(s)[k])

"What the drawing keeps of the symbol `id` placed on a sheet, or nothing"
placed_of(s::Sheets, id) = s.doc === nothing ? nothing : (l = [x for x in get(s.doc, "placed_symbols", Any[]) if x isa JSON.Object && get(x, "id", "") == id]; isempty(l) ? nothing : l[1])

"What the drawing keeps of the revision tag `id`, or nothing"
tag_of(s::Sheets, id) = s.doc === nothing ? nothing :
  (l = [x for x in get(get(s.doc, "revisions", JSON.Object()), "tags", Any[]) if x isa JSON.Object && get(x, "tag", "") == id]; isempty(l) ? nothing : l[1])

"The answers to the prompts of the symbol `symbol` that the form `f` has: `prompt => text`"
answers_of(v::DesignView, f::Form, symbol) =
  JSON.Object(String(p) => typed(v, f, Symbol("answer_" * String(p))) for p in get(symbol, "prompts", Any[]))

"Put in the form `f` what it starts with"
defaults!(v::DesignView, s::Sheets, f::Form) = begin
  t = f.tool
  t == :base && (f.values[:view] = "front"; f.values[:scale] = ""; f.values[:style] = "visible")
  t == :section && (f.values[:arrows] = "left")
  t == :detail && (f.values[:shape] = "circle"; f.values[:scale] = "")
  t == :breaks && (f.values[:lines] = "vertical"; f.values[:bands] = Any[])
  t == :dimension && (f.values[:decimals] = 2; f.values[:tolerance] = "none")
  t == :frame && (f.values[:characteristic] = "position"; f.values[:material] = "none"; f.values[:diameter] = false)
  t in (:note, :leader) && (f.values[:align] = "left")
  if t == :rev_tag
    rows = revision_rows(s)
    f.values[:row] = isempty(rows) ? "" : String(rows[end]["row"])
  end
  t == :symbol && !isempty(symbol_list(s)) && (f.values[:symbol] = String(symbol_list(s)[1]["id"]))
  f
end

"The rows of the drawing's revision table, as `drawing.inspect` has them"
revision_rows(s::Sheets) = s.doc === nothing ? Any[] : [r for r in get(get(s.doc, "revisions", JSON.Object()), "rows", Any[]) if r isa JSON.Object]

"A click on the sheet at `p` while the form `f` takes clicks"
tool_click!(v::DesignView, s::Sheets, f::Form, p) = begin
  f.asking && return
  f.problem = ""
  w = wants(f)
  if w == :place
    view = isempty(f.picks) ? "" : f.picks[1].view
    push!(f.picks, Pick(:place, view, p, nothing, nothing))
    went!(v, s, f)
  elseif w == :view
    id = view_at(s, p)
    id === nothing && return (f.problem = "Click inside a view.")
    # SolidCraft breaks only a view of its own, and not one that looks from another
    f.tool == :breaks && !base_view(s, id) && return (f.problem = "SolidCraft breaks only a base view. Click a view that the Base View tool made.")
    push!(f.picks, Pick(:view, id, p, nothing, nothing))
    went!(v, s, f)
  elseif w in (:line, :line_or_place)
    if line_at(s, p) === nothing && w == :line_or_place
      push!(f.picks, Pick(:place, f.picks[1].view, p, nothing, nothing))
      return went!(v, s, f)
    end
    line_pick!(v, s, f, p; outlines=f.tool == :dimension) do pick
      s.form === f || return
      if pick === nothing
        w == :line_or_place ? (push!(f.picks, Pick(:place, f.picks[1].view, p, nothing, nothing)); went!(v, s, f)) :
          (f.problem = "Click a line of a view.")
        return
      end
      # A dimension measures one line or two: a third starts again from the one before it
      f.tool == :dimension && length(f.picks) == 2 && popfirst!(f.picks)
      push!(f.picks, pick)
      went!(v, s, f)
      preview!(v, s, f)
    end
  end
  nothing
end

"Is the view `id` a base view: one that looks at the design from a side, and not from another view?"
base_view(s::Sheets, id) = any(x -> get(x, "id", "") == id && get(x, "kind", "") == "base", view_list(s))

"Say that SolidCraft hasn't said where a view is yet, and forget the last `n` clicks"
not_yet!(f::Form, n=1) = (for _ in 1:min(n, length(f.picks)); pop!(f.picks) end; f.problem = "SolidCraft hasn't said where that view is yet. Click again."; nothing)

"Forget all the clicks of the form `f` but the first `keep`"
keep!(f::Form, keep=0) = (length(f.picks) > keep && deleteat!(f.picks, keep+1:length(f.picks)); f)

"Which side of a view a place is, from how far `d` it is from the view's middle: right, above_left and so on"
side_of(d) = begin
  x, y = d
  abs(x) > 2abs(y) ? (x > 0 ? "right" : "left") : abs(y) > 2abs(x) ? (y > 0 ? "above" : "below") :
    (y > 0 ? "above_" : "below_") * (x > 0 ? "right" : "left")
end

"""
What a tool does once a click has given it what it asked for: it runs its
command when it has all that it needs, and waits for the next one.
"""
went!(v::DesignView, s::Sheets, f::Form) = begin
  t, P = f.tool, f.picks
  last_ = P[end]
  if t == :base
    params = JSON.Object("sheet" => s.sheet, "view" => f.values[:view], "position_mm" => up(s, last_.at))
    isempty(f.values[:scale]) || (params["scale"] = f.values[:scale])
    params["visual_style"] = f.values[:style]
    run!(v, f, "drawing.view.base", params)
    keep!(f)
  elseif t == :projected
    length(P) < 2 && return
    c = view_centre(s, P[1].view)
    c === nothing && return not_yet!(f)
    at = up(s, last_.at)
    side = side_of((at[1] - c[1], at[2] - c[2]))
    # A view beside its view stays in line with it, at the place along that line that was clicked
    place = side in ("left", "right") ? JSON.Object("aligned" => r4(at[1])) : side in ("above", "below") ? JSON.Object("aligned" => r4(at[2])) :
            JSON.Object("at" => at)
    run!(v, f, "drawing.view.projected", JSON.Object("parent" => P[1].view, "side" => side, "place" => place))
    keep!(f, 1)
  elseif t == :section
    length(P) < 3 && return
    a, b = on_plane(s, P[1].view, P[1].at), on_plane(s, P[1].view, P[2].at)
    (a === nothing || b === nothing) && return (keep!(f); f.problem = "SolidCraft hasn't said where that view is yet. Click again.")
    line = JSON.Object("kind" => "full", "points" => [[r4(a[1]), r4(a[2])], [r4(b[1]), r4(b[2])]], "arrows" => f.values[:arrows])
    run!(v, f, "drawing.view.section", JSON.Object("parent" => P[1].view, "line" => line, "place" => JSON.Object("at" => up(s, last_.at))))
    keep!(f)
  elseif t == :detail
    length(P) < 3 && return
    a, b = P[1].at, P[2].at
    boundary = f.values[:shape] == "circle" ?
      JSON.Object("circle" => JSON.Object("centre" => up(s, a), "radius" => r4(hypot(b[1] - a[1], b[2] - a[2])))) :
      (A = up(s, a); B = up(s, b); JSON.Object("rectangle" => JSON.Object("min" => min.(A, B), "max" => max.(A, B))))
    params = JSON.Object("parent" => P[1].view, "boundary_mm" => boundary, "place" => JSON.Object("at" => up(s, last_.at)))
    isempty(f.values[:scale]) || (params["scale"] = f.values[:scale])
    run!(v, f, "drawing.view.detail", params)
    keep!(f)
  elseif t == :breaks
    isodd(length(P)) && return
    a, b = on_plane(s, P[1].view, P[end-1].at), on_plane(s, P[1].view, P[end].at)
    (a === nothing || b === nothing) && return not_yet!(f, 2)
    θ = break_angle(f)
    n = (-sin(θ), cos(θ))
    x, y = a[1] * n[1] + a[2] * n[2], b[1] * n[1] + b[2] * n[2]
    push!(f.values[:bands], (min(x, y), max(x, y)))
  elseif t == :auxiliary
    length(P) < 2 && return
    straight(P[1].edge) || return (keep!(f); f.problem = "Click a straight line.")
    run!(v, f, "drawing.view.auxiliary", JSON.Object("parent" => P[1].view, "edge" => ref(P[1].edge), "place" => JSON.Object("at" => up(s, last_.at))))
    keep!(f)
  elseif t == :dimension
    last_.kind == :place || return
    lines = [x for x in P if x.kind == :line]
    keep!(f)
    f.preview = nothing
    kind = dimension_kind(s, lines, last_.at)
    kind === nothing && return (f.problem = length(lines) == 2 && lines[1].view == lines[2].view ?
      "SolidCraft measures from the outline of a round face only to another round face. Click the outline of one." : "Click two lines of one view.")
    run!(v, f, "drawing.dimension.add", dimension_params(v, s, f, lines, kind, last_.at))
  elseif t == :model_dims
    view = last_.view
    keep!(f)
    run!(v, f, "drawing.dimension.from_model", JSON.Object("view" => view); then=answer -> begin
      added = length(get(answer, "added", Any[]))
      skipped = length(get(answer, "skipped", Any[]))
      f.said = (added == 1 ? "1 dimension came" : "$added dimensions came") * (skipped == 0 ? "." : ". SolidCraft left out $skipped that the view can't show or that are there already.")
    end)
  elseif t == :hole
    length(P) < 2 && return
    line, at = P[1], from_view(s, P[1].view, last_.at)
    keep!(f)
    at === nothing && return (f.problem = "SolidCraft hasn't said where that view is yet. Click again.")
    straight(line.edge) && return (f.problem = "Click the circle of a hole.")
    features = reverse([parse(Int, x[1]) for x in eachmatch(r"F(\d+)", string(line.edge["name"]))])
    isempty(features) && return (f.problem = "SolidCraft doesn't say which step made that circle.")
    callout!(v, s, f, features, line, at)
  elseif t in (:frame, :datum, :leader)
    length(P) < 2 && return
    line, at = P[1], from_view(s, P[1].view, last_.at)
    keep!(f)
    at === nothing && return (f.problem = "SolidCraft hasn't said where that view is yet. Click again.")
    if t == :leader
      text = typed(v, f, :text)
      isempty(text) && return (f.problem = "Type the note's text first.")
      anchor = JSON.Object("edge" => JSON.Object("view" => line.view, "edge" => ref(line.edge)))
      run!(v, f, "drawing.note.add", JSON.Object("anchor" => anchor, "at" => at, "content" => text, "align" => f.values[:align]))
    elseif t == :frame
      tolerance = typed_number(v, f, :tolerance)
      tolerance === nothing && return (f.problem = "Type the tolerance in mm.")
      params = JSON.Object("view" => line.view, "controls" => JSON.Object("edge" => ref(line.edge)), "at" => at,
                           "characteristic" => f.values[:characteristic], "tolerance_mm" => tolerance, "diameter" => f.values[:diameter],
                           "material" => f.values[:material])
      datums = [JSON.Object("letters" => uppercase(typed(v, f, k))) for k in (:primary, :secondary, :tertiary) if !isempty(typed(v, f, k))]
      isempty(datums) || (params["datums"] = datums)
      run!(v, f, "drawing.gdt.frame.add", params)
    else
      params = JSON.Object("view" => line.view, "controls" => JSON.Object("edge" => ref(line.edge)), "at" => at)
      letters = uppercase(typed(v, f, :letters))
      isempty(letters) || (params["letters"] = letters)
      run!(v, f, "drawing.gdt.datum.add", params)
    end
  elseif t == :note
    keep!(f)
    text = typed(v, f, :text)
    isempty(text) && return (f.problem = "Type the note's text first.")
    params = JSON.Object("anchor" => JSON.Object("sheet" => s.sheet), "at" => up(s, last_.at), "content" => text, "align" => f.values[:align])
    height = typed_number(v, f, :height)
    height === nothing || (params["cap_mm"] = height)
    run!(v, f, "drawing.note.add", params)
  elseif t == :centre_mark
    keep!(f)
    straight(last_.edge) && return (f.problem = "Click a circle or an arc.")
    run!(v, f, "drawing.center_mark.add", JSON.Object("view" => last_.view, "edge" => ref(last_.edge), "overshoot_mm" => typed_number(v, f, :overshoot, 2.0)))
  elseif t == :centre_line
    length(P) < 2 && return
    a, b = P[1], P[2]
    keep!(f)
    a.view == b.view || return (f.problem = "Click two lines of one view.")
    ends = centre_line_ends(a.edge, b.edge)
    ends === nothing && return (f.problem = "Click two circles, or two straight lines that run the same way.")
    run!(v, f, "drawing.center_line.add", JSON.Object("view" => a.view, "a" => ends[1], "b" => ends[2], "overshoot_mm" => typed_number(v, f, :overshoot, 2.0)))
  elseif t == :flat
    keep!(f)
    run!(v, f, "drawing.view.flat", JSON.Object("sheet" => s.sheet, "position_mm" => up(s, last_.at)))
  elseif t == :symbol
    keep!(f)
    symbol = symbol_of(s, get(f.values, :symbol, ""))
    symbol === nothing && return (f.problem = "Choose a symbol.")
    run!(v, f, "drawing.symbol.place", JSON.Object("symbol" => symbol["id"], "anchor" => JSON.Object("sheet" => s.sheet), "at" => up(s, last_.at),
                                                    "answers" => answers_of(v, f, symbol)))
  elseif t == :rev_tag
    keep!(f)
    isempty(f.values[:row]) && return (f.problem = "The drawing has no revision yet. Add one first.")
    run!(v, f, "drawing.revision.tag.add", JSON.Object("row" => f.values[:row], "sheet" => s.sheet, "at" => up(s, last_.at)))
  elseif t == :image
    length(P) < 2 && return
    a, b = up(s, P[1].at), up(s, P[2].at)
    keep!(f)
    run!(v, f, "drawing.image.add", JSON.Object("sheet" => s.sheet, "file" => f.values[:file], "rect_mm" => [min(a[1], b[1]), min(a[2], b[2]), max(a[1], b[1]), max(a[2], b[2])]))
  end
  nothing
end

"Which way a break's lines go: π/2 for lines up the page"
break_angle(f::Form) = f.values[:lines] == "vertical" ? π / 2 : 0.0

"The two ends of a center line between the edges `a` and `b`: the middles of two circles, or the middle of two lines that run the same way"
centre_line_ends(a, b) = begin
  !straight(a) && !straight(b) && return (JSON.Object("centre" => ref(a)), JSON.Object("centre" => ref(b)))
  (straight(a) && straight(b) && parallel(a, b)) || return nothing
  p(e, k) = [Float64(x) for x in e[k]]
  # The ends of `b` that are nearer each end of `a`
  as, ae, bs, be = p(a, "start"), p(a, "end"), p(b, "start"), p(b, "end")
  sum(abs2, as .- bs) > sum(abs2, as .- be) && ((bs, be) = (be, bs))
  (r4.((as .+ bs) ./ 2), r4.((ae .+ be) ./ 2))
end

"The tolerance that the form `f` of a dimension has, as the commands take it, or nothing"
tolerance_of(v::DesignView, f::Form) = begin
  kind = get(f.values, :tolerance, "none")
  kind == "plus_minus" && return (p = typed_number(v, f, :plus); m = typed_number(v, f, :minus);
    p === nothing && m === nothing ? nothing : JSON.Object("plus" => something(p, 0.0), "minus" => something(m, something(p, 0.0))))
  kind == "limits" && return (u = typed_number(v, f, :upper); l = typed_number(v, f, :lower);
    u === nothing || l === nothing ? nothing : JSON.Object("upper" => u, "lower" => l))
  kind == "fit" && return (code = typed(v, f, :fit); isempty(code) ? nothing : JSON.Object("fit" => code))
  nothing
end

"Put a hole's callout at `at`, from the first of the steps `features` that made a hole"
callout!(v::DesignView, s::Sheets, f::Form, features, line, at) = begin
  isempty(features) && return (f.problem = "That circle isn't a hole that a Hole step made.")
  m = model(v)
  Models.ask!(m, "drawing.hole_callout", JSON.Object("feature" => features[1])) do answer, problem
    text = answer isa JSON.Object && get(answer, "status", "") == "resolved" ? get(answer, "text", "") : ""
    isempty(text) && return callout!(v, s, f, features[2:end], line, at)
    anchor = JSON.Object("edge" => JSON.Object("view" => line.view, "edge" => ref(line.edge)))
    run!(v, f, "drawing.note.add", JSON.Object("anchor" => anchor, "at" => at, "content" => text))
  end
end

"What the form `f` does when its button is pressed, or Return"
finish!(v::DesignView, s::Sheets, f::Form, window=nothing) = begin
  t = f.tool
  if t == :base && get(f.values, :standard, false)
    params = JSON.Object("sheet" => s.sheet, "view" => f.values[:view])
    isempty(f.values[:scale]) || (params["scale"] = f.values[:scale])
    run!(v, f, "drawing.view.standard", params; then=_ -> (s.form === f && (s.form = nothing)))
  elseif t == :breaks
    isempty(f.picks) && return (s.form = nothing)
    gap = typed_number(v, f, :gap, 3.0)
    θ = break_angle(f)
    bands = [JSON.Object("start" => r4(a), "end" => r4(b), "gap_mm" => gap) for (a, b) in f.values[:bands]]
    run!(v, f, "drawing.view.break", JSON.Object("view" => f.picks[1].view, "angle_rad" => r4(θ), "shortening_axis" => θ == 0 ? [0, 1] : [1, 0], "breaks" => bands);
         then=_ -> (s.form === f && (s.form = nothing)))
  elseif t in (:add_revision, :issue)
    set = JSON.Object()
    for (k, name) in ((:revision, "revision"), (:description, "description"), (:designer, "designer"), (:checker, "checker"), (:date, "date"))
      text = typed(v, f, k)
      isempty(text) || (set[name] = text)
    end
    run!(v, f, t == :issue ? "drawing.revise" : "drawing.revision.add", JSON.Object("set" => set); then=_ -> (s.form === f && (s.form = nothing)))
  elseif t == :template
    template = get(f.values, :file, get(f.values, :template, ""))
    isempty(template) && return (f.problem = "Choose a template.")
    run!(v, f, "drawing.template.apply", JSON.Object("template" => template); then=_ -> (s.form === f && (s.form = nothing); s.zoom = 0.0))
  elseif t == :sheet_settings
    sheet_settings!(v, s, f)
  elseif t == :drawing_settings
    drawing_settings!(v, s, f)
  elseif t == :check_results
    check!(v, s)
  elseif haskey(SETTINGS, t)
    apply!(v, s, f)
  else
    s.form = nothing
  end
  nothing
end

"Add a sheet after the last one, and show it"
new_sheet!(v::DesignView, s::Sheets) = run!(v, nothing, "drawing.sheet.add", JSON.Object(); then=answer -> begin
  id = get(answer, "sheet", nothing)
  id isa JSON.Object && (id = get(id, "id", nothing))
  id isa AbstractString && (s.sheet = String(id); s.zoom = 0.0)
end)

"Take the sheet `id` out of the drawing, with all that's on it"
delete_sheet!(v::DesignView, s::Sheets, id) = begin
  length(sheet_list(s)) > 1 || return
  run!(v, nothing, "drawing.sheet.delete", JSON.Object("sheet" => id, "contents" => "delete"))
end

"The menu of the sheets that the selected views can go to"
sheet_menu!(v::DesignView, s::Sheets, window, copy) = begin
  others = [x for x in sheet_list(s) if get(x, "id", "") != s.sheet]
  isempty(others) && return
  views = [k for k in s.picked if (t = thing(s, k); t !== nothing && t.kind == "view")]
  isempty(views) && return
  menu!(window, ["" => String(get(x, "name", "Sheet")) for x in others], i -> to_sheet!(v, s, views, String(others[i]["id"]), copy); anchor=something(get(v.parts, (:dwg_tool, copy ? :copy_sheet : :move_sheet), nothing), window.mouse), width=200px,
     title=copy ? "Copy to" : "Move to", t=theme(v))
end

"Move the views `views` to the sheet `to`, or copy them there with what's on them"
to_sheet!(v::DesignView, s::Sheets, views, to, copy) = begin
  steps!(v, [copy ? "drawing.view.copy_to_sheet" => JSON.Object("view" => id, "sheet" => to, "with_linked" => true) :
                    "drawing.view.move_to_sheet" => JSON.Object("view" => id, "sheet" => to, "break_alignment" => true) for id in views])
  copy || empty!(s.picked)
  v
end

"Ask what's wrong with the drawing, and show it in a form"
check!(v::DesignView, s::Sheets) = begin
  m = model(v)
  Models.ask!(m, "drawing.check", JSON.Object()) do answer, problem
    f = s.form !== nothing && s.form.tool == :check_results ? s.form : Form(tool=:check_results, serial=(SERIAL[] += 1))
    f.record = answer isa JSON.Object ? answer : nothing
    f.problem = problem === nothing ? "" : String(problem)
    s.form = f
    redraw_in!(v, 0)
  end
end

"The kinds of file that Export writes"
const EXPORTS = ("pdf" => "PDF, every sheet", "svg" => "SVG, this sheet", "png" => "PNG, this sheet", "dxf" => "DXF, this sheet")

"Ask which kind of file, then where, and write the drawing there"
export_menu!(v::DesignView, s::Sheets, window) =
  menu!(window, ["" => last(x) for x in EXPORTS], i -> export_to!(v, s, first(EXPORTS[i])); anchor=something(get(v.parts, (:dwg_tool, :export), nothing), window.mouse),
        width=200px, title="Export", t=theme(v))

"Ask where to write the drawing as a file of the kind `kind`, \"pdf\", \"svg\", \"png\" or \"dxf\", and write it there"
export_to!(v::DesignView, s::Sheets, kind) = begin
  name = splitext(basename(v.path))[1] * (kind == "pdf" ? "" : " " * sheet_name(s)) * "." * kind
  path = choose_save(v, name)
  path === nothing && return
  params = JSON.Object("format" => kind, "path" => path)
  kind == "pdf" || (params["sheet"] = s.sheet)
  Models.ask!(model(v), "drawing.export", params) do answer, problem
    problem === nothing || return (model(v).said = String(problem))
    # SolidCraft may give the text of an SVG or a DXF, and not write it: then Ladder writes it
    text = answer isa JSON.Object ? get(answer, kind, nothing) : nothing
    text isa AbstractString && !isfile(path) && write(path, text)
    redraw_in!(v, 0)
  end
end

"The name of the sheet that shows"
sheet_name(s::Sheets) = (d = sheet_doc(s); d === nothing ? "Sheet" : String(get(d, "name", "Sheet")))

"Print every sheet of the drawing, with the Mac's print panel"
print!(v::DesignView, s::Sheets, window) = begin
  m = model(v)
  path = joinpath(m.room, "print.pdf")
  rm(path, force=true)
  Models.ask!(m, "drawing.export", JSON.Object("format" => "pdf", "path" => path)) do answer, problem
    problem === nothing || return (m.said = String(problem))
    isfile(path) && print_sheets!(v, window, read(path), splitext(basename(v.path))[1])
  end
end

# --- the settings of things -------------------------------------------------------------

"Open the settings of the thing `t`, as two clicks on it do"
open_settings!(v::DesignView, s::Sheets, t::Thing) = begin
  kind = t.kind
  tool = kind in ("view", "view_label") ? :edit_view : kind == "dimension" ? :edit_dimension : kind == "note" ? :edit_note :
         kind == "title_block" ? :edit_title : kind in ("parts_list", "revision_table") ? :edit_table : kind == "feature_frame" ? :edit_frame :
         kind == "datum_feature" ? :edit_datum : kind == "centre_mark" ? :edit_mark : kind == "revision_tag" ? :edit_tag :
         kind == "placed_symbol" ? :edit_symbol : nothing
  tool === nothing && return
  f = Form(tool=tool, object=t.id, serial=(SERIAL[] += 1))
  s.form = f
  if tool == :edit_view
    f.record = view_info(s, t.id)
  elseif tool == :edit_title
    f.record = sheet_doc(s)
  elseif tool == :edit_table
    f.record = JSON.Object()
    f.values[:heading] = "top"
    f.values[:kind] = kind
  elseif tool == :edit_tag
    f.record = tag_of(s, t.id)
  elseif tool == :edit_symbol
    f.record = placed_of(s, t.id)
  else
    command, key = tool == :edit_dimension ? ("drawing.dimension.inspect", "dimension") : tool == :edit_note ? ("drawing.note.inspect", "note") :
                   tool == :edit_frame ? ("drawing.gdt.frame.inspect", "frame") : tool == :edit_datum ? ("drawing.gdt.datum.inspect", "datum") :
                   ("drawing.center_mark.inspect", "mark")
    Models.ask!(model(v), command, JSON.Object(key => t.id)) do answer, problem
      s.form === f || return
      problem === nothing || return (f.problem = String(problem))
      f.record = answer
      read_record!(f)
      redraw_in!(v, 0)
    end
  end
  f.record === nothing || read_record!(f)
  v
end

"The record that SolidCraft keeps of the thing of the form `f`"
kept(f::Form) = (r = f.record; r isa JSON.Object ? get(r, "record", r) : JSON.Object())

"Put in the form `f` the choices that its thing has now"
read_record!(f::Form) = begin
  r = kept(f)
  if f.tool == :edit_view
    settings = get(f.record, "settings", JSON.Object())
    value(k, otherwise) = (x = get(get(settings, k, JSON.Object()), "value", nothing); x === nothing ? otherwise : x)
    f.values[:scale] = string(value("scale", "1:1"))
    f.values[:style] = string(value("visual_style", "visible"))
    f.values[:tangent] = string(value("tangent_edges", "hide"))
    label = get(f.record, "label", JSON.Object())
    f.values[:label_shown] = get(label, "shown", true) === true
    f.values[:show_scale] = get(label, "show_scale", true) === true
    f.values[:was] = copy(f.values)
  elseif f.tool == :edit_dimension
    f.values[:decimals] = Int(get(r, "decimals", 2))
    tol = get(r, "tolerance", nothing)
    f.values[:tolerance] = !(tol isa JSON.Object) ? "none" : haskey(tol, "fit") ? "fit" : haskey(tol, "upper") ? "limits" : "plus_minus"
    kind = get(r, "kind", JSON.Object())
    radial = kind isa JSON.Object ? get(kind, "radial", nothing) : nothing
    # A radial dimension that doesn't say reads a diameter of a whole circle, and a radius of an arc: its text says which
    radial isa JSON.Object && (f.values[:diameter] = something(get(radial, "diameter", nothing), startswith(string(get(f.record, "text", "")), "Ø")) === true)
  elseif f.tool == :edit_note
    f.values[:align] = string(get(r, "align", "left"))
  elseif f.tool == :edit_frame
    f.values[:characteristic] = string(get(r, "characteristic", "position"))
    f.values[:material] = string(something(get(r, "material", "none"), "none"))
    f.values[:diameter] = get(r, "diameter", false) === true
  end
  f
end

"The text of a note, from its record's content"
note_text(r) = begin
  c = get(r, "content", "")
  c isa AbstractString && return String(c)
  join((get(x, "text", "") for x in c if x isa JSON.Object && get(x, "text", nothing) isa AbstractString), "")
end

"Make the changes of the form `f` of a thing's settings"
apply!(v::DesignView, s::Sheets, f::Form) = begin
  f.record === nothing && return
  t, id = f.tool, f.object
  done = _ -> (s.form === f && (s.form = nothing))
  if t == :edit_view
    was = get(f.values, :was, Dict{Symbol,Any}())
    set = JSON.Object()
    f.values[:scale] == get(was, :scale, nothing) || (set["scale"] = f.values[:scale])
    f.values[:style] == get(was, :style, nothing) || (set["visual_style"] = f.values[:style])
    f.values[:tangent] == get(was, :tangent, nothing) || (set["tangent_edges"] = f.values[:tangent])
    turn = typed_number(v, f, :rotation)
    turn === nothing || turn == Float64(get(f.record, "rotation", 0.0)) || (set["rotation"] = turn)
    label = JSON.Object()
    old = get(f.record, "label", JSON.Object())
    f.values[:label_shown] == get(was, :label_shown, nothing) || (label["shown"] = f.values[:label_shown])
    f.values[:show_scale] == get(was, :show_scale, nothing) || (label["show_scale"] = f.values[:show_scale])
    for (k, name) in ((:words, "words"), (:letter, "letter"), (:name, "name"))
      text = typed(v, f, k)
      text == string(get(old, name, "")) || (label[name] = k == :letter ? uppercase(text) : text)
    end
    isempty(label) || (set["label"] = label)
    isempty(set) && return (s.form = nothing)
    run!(v, f, "drawing.view.edit", JSON.Object("view" => id, "set" => set); then=done)
  elseif t == :edit_dimension
    set = JSON.Object("decimals" => f.values[:decimals])
    text = typed(v, f, :text)
    set["override_text"] = isempty(text) ? nothing : text
    set["tolerance"] = tolerance_of(v, f)
    haskey(f.values, :diameter) && (set["diameter"] = f.values[:diameter])
    run!(v, f, "drawing.dimension.edit", JSON.Object("dimension" => id, "set" => set); then=done)
  elseif t == :edit_note
    set = JSON.Object("content" => typed(v, f, :text), "align" => f.values[:align])
    height = typed_number(v, f, :height)
    set["cap_mm"] = height
    run!(v, f, "drawing.note.edit", JSON.Object("note" => id, "set" => set); then=done)
  elseif t == :edit_title
    overrides = JSON.Object()
    for cell in get(f.record, "title_block_cells", Any[])
      name = String(cell["name"])
      text = typed(v, f, Symbol("cell_" * name))
      isempty(text) || (overrides[name] = text)
    end
    run!(v, f, "drawing.sheet.set", JSON.Object("sheet" => s.sheet, "title_block_overrides" => overrides); then=done)
  elseif t == :edit_table
    set = JSON.Object("heading" => f.values[:heading])
    height = typed_number(v, f, :row_height)
    height === nothing || (set["row_height_mm"] = height)
    run!(v, f, "drawing.table.edit", JSON.Object("table" => id, "set" => set); then=done)
  elseif t == :edit_frame
    tolerance = typed_number(v, f, :tolerance)
    set = JSON.Object("characteristic" => f.values[:characteristic], "diameter" => f.values[:diameter], "material" => f.values[:material])
    tolerance === nothing || (set["tolerance_mm"] = tolerance)
    set["datums"] = [JSON.Object("letters" => uppercase(typed(v, f, k))) for k in (:primary, :secondary, :tertiary) if !isempty(typed(v, f, k))]
    run!(v, f, "drawing.gdt.frame.edit", JSON.Object("frame" => id, "set" => set); then=done)
  elseif t == :edit_datum
    letters = uppercase(typed(v, f, :letters))
    isempty(letters) && return (f.problem = "Type a letter.")
    run!(v, f, "drawing.gdt.datum.edit", JSON.Object("datum" => id, "set" => JSON.Object("letters" => letters)); then=done)
  elseif t == :edit_mark
    run!(v, f, "drawing.center_mark.edit", JSON.Object("mark" => id, "overshoot_mm" => typed_number(v, f, :overshoot, 2.0)); then=done)
  elseif t == :edit_tag
    set = JSON.Object()
    size = typed_number(v, f, :size)
    size === nothing || (set["size_mm"] = size)
    text = typed(v, f, :text)
    # No text shows the revision of its row again
    set["text"] = isempty(text) ? nothing : text
    run!(v, f, "drawing.revision.tag.edit", JSON.Object("tag" => id, "set" => set); then=done)
  elseif t == :edit_symbol
    set = JSON.Object()
    scale = typed_number(v, f, :scale)
    scale === nothing || (set["scale"] = scale)
    angle = typed_number(v, f, :angle)
    angle === nothing || (set["angle"] = angle)
    symbol = symbol_of(s, string(get(f.record, "symbol", "")))
    symbol === nothing || isempty(get(symbol, "prompts", Any[])) || (set["answers"] = answers_of(v, f, symbol))
    run!(v, f, "drawing.symbol.placed.edit", JSON.Object("placement" => id, "set" => set); then=done)
  elseif t == :edit_revision
    set = JSON.Object("hidden" => get(f.values, :hidden, false) === true)
    for (k, name) in ((:revision, "revision"), (:description, "description"), (:designer, "designer"), (:checker, "checker"), (:date, "date"))
      set[name] = typed(v, f, k)
    end
    run!(v, f, "drawing.revision.edit", JSON.Object("row" => id, "set" => set); then=done)
  end
  nothing
end

"Open the form that edits the row `row` of the revision table"
edit_revision!(v::DesignView, s::Sheets, row) = begin
  f = Form(tool=:edit_revision, object=String(row["row"]), record=row, serial=(SERIAL[] += 1))
  f.values[:hidden] = get(row, "hidden", false) === true
  s.form = f
  v
end

"The sizes of paper that a sheet can have"
const PAPERS = ("a4" => "A4", "a3" => "A3", "a2" => "A2", "a1" => "A1", "a0" => "A0", "letter" => "US Letter", "tabloid" => "Tabloid")

"Make the changes of the form of the sheet's settings"
sheet_settings!(v::DesignView, s::Sheets, f::Form) = begin
  set = JSON.Object("sheet" => s.sheet)
  name = typed(v, f, :name)
  isempty(name) || name == sheet_name(s) || (set["name"] = name)
  haskey(f.values, :paper) && (set["size"] = JSON.Object("standard" => f.values[:paper]))
  haskey(f.values, :orientation) && (set["orientation"] = f.values[:orientation])
  run!(v, f, "drawing.sheet.set", set; then=_ -> (s.form === f && (s.form = nothing); s.zoom = 0.0))
end

"Make the changes of the form of the drawing's settings"
drawing_settings!(v::DesignView, s::Sheets, f::Form) = begin
  set = JSON.Object()
  name = typed(v, f, :name)
  isempty(name) || name == String(get(s.doc, "name", "")) || (set["name"] = name)
  for k in (:projection, :units, :line_group, :tangent_edges)
    haskey(f.values, k) && (set[String(k)] = f.values[k])
  end
  steps = Pair{String,JSON.Object}[]
  isempty(set) || push!(steps, "drawing.set" => set)
  gdt = get(f.values, :gdt, nothing)
  gdt === nothing || gdt == get(f.values, :gdt_was, nothing) || push!(steps, "drawing.gdt.standard" => JSON.Object("standard" => gdt))
  isempty(steps) && return (s.form = nothing)
  s.form = nothing
  steps!(v, steps)
end

# --- the mouse ---------------------------------------------------------------------------

"Is `w`, a place in the window, over one of the panels that show over the sheet?"
over_panel(v::DesignView, s::Sheets, w) = begin
  x, y = num(w[1]), num(w[2])
  for key in s.cards
    node = get(v.parts, key, nothing)
    r = node === nothing ? nothing : rect(node)
    r === nothing && continue
    num(r.left) <= x <= num(r.left + r.width) && num(r.top) <= y <= num(r.top + r.height) && return true
  end
  false
end

xy(w) = (num(w[1]), num(w[2]))

Views.sheet_key!(v::DesignView, e::KeyPress{Keys.mouse_left}) = begin
  s = sheets(v)
  focus(v)
  hide_tooltip!(e.window)
  s.marks === nothing && return handled
  w = e.window.mouse
  p = on_sheet(s, w)
  # Two clicks are one after the other at one place
  now = time()
  twice = now - s.clicked < 0.4 && hypot(p[1] - s.clicked_at[1], p[2] - s.clicked_at[2]) * s.zoom < 5
  s.clicked = twice ? 0.0 : now
  s.clicked_at = p
  s.pan && return (s.drag = Drag(:pan, p, xy(w), nothing, false, (0.0, 0.0)); handled)
  f = s.form
  wants_click(f) && return (tool_click!(v, s, f, p); handled)
  t = thing_at(s, p)
  if twice && t !== nothing
    s.picked = [pick_key(t)]
    open_settings!(v, s, t)
    return handled
  end
  s.drag = Drag(:press, p, xy(w), t, Keys.shft in e.window.keys, (0.0, 0.0))
  handled
end

Views.sheet_key!(v::DesignView, e::KeyRelease{Keys.mouse_left}) = begin
  s = sheets(v)
  d = s.drag
  s.drag = nothing
  d === nothing && return handled
  if d.kind == :press
    pick!(s, d.what, d.more)
  elseif d.kind == :move
    move!(v, s, d.by)
  elseif d.kind == :band
    band!(s, d.from, s.mouse, d.more)
  end
  handled
end

"Select the thing `t`, or with `more` add it to what's selected or take it out. A click on nothing selects nothing."
pick!(s::Sheets, t, more) = begin
  if t === nothing
    more || empty!(s.picked)
  else
    k = pick_key(t)
    if more
      k in s.picked ? filter!(!=(k), s.picked) : push!(s.picked, k)
    else
      s.picked = [k]
    end
  end
  s
end

"Select what's wholly in the box from `a` to `b`, or with `more` add it to what's selected"
band!(s::Sheets, a, b, more) = begin
  l, r = minmax(a[1], b[1])
  t, u = minmax(a[2], b[2])
  inside = [pick_key(x) for x in s.things if x.kind != "title_block" && l <= x.box[1] && x.box[3] <= r && t <= x.box[2] && x.box[4] <= u]
  s.picked = more ? unique(vcat(s.picked, inside)) : inside
  s
end

Views.sheet_key!(v::DesignView, e::MouseMove) = begin
  s = sheets(v)
  w = e.position
  p = on_sheet(s, w)
  s.mouse = p
  d = s.drag
  held = Keys.mouse_left in e.window.keys || Keys.mouse_middle in e.window.keys
  d === nothing || held || (s.drag = d = nothing)
  if d === nothing
    if s.marks === nothing || over_panel(v, s, w)
      s.hover = nothing
      s.line = nothing
      return handled
    end
    f = s.form
    want = wants_click(f) ? wants(f) : nothing
    s.line = want in (:line, :line_or_place) ? line_at(s, p) : nothing
    s.hover = want === nothing ? (t = thing_at(s, p); t === nothing ? nothing : pick_key(t)) : want == :view ? view_at(s, p) : nothing
    # The dimension follows the mouse until a click puts its number there
    want == :line_or_place && preview!(v, s, f)
    return handled
  end
  at = xy(w)
  if d.kind == :pan
    s.at = (s.at[1] + at[1] - d.at[1], s.at[2] + at[2] - d.at[2])
    d.at = at
    return handled
  end
  if d.kind == :press
    hypot(at[1] - d.at[1], at[2] - d.at[2]) < 4 && return handled
    if d.what === nothing || d.what.kind == "title_block"
      d.kind = :band
    else
      k = pick_key(d.what)
      k in s.picked || (s.picked = d.more ? vcat(s.picked, k) : [k])
      d.kind = :move
    end
    s.hover = nothing
  end
  # A move goes by half millimetres of the sheet, and with ⇧ held only across or only up and down
  if d.kind == :move
    by = (round(2(p[1] - d.from[1])) / 2, round(2(p[2] - d.from[2])) / 2)
    Keys.shft in e.window.keys && (by = abs(by[1]) >= abs(by[2]) ? (by[1], 0.0) : (0.0, by[2]))
    d.by = by
  end
  handled
end

# The middle button moves the sheet. Two clicks of it show all of the sheet.
Views.sheet_key!(v::DesignView, e::KeyPress{Keys.mouse_middle}) = begin
  s = sheets(v)
  focus(v)
  now = time()
  if now - get(v.parts, :dwg_middle, 0.0) < 0.4
    delete!(v.parts, :dwg_middle)
    fit!(v, s)
    return handled
  end
  v.parts[:dwg_middle] = now
  s.drag = Drag(:pan, s.mouse, xy(e.window.mouse), nothing, false, (0.0, 0.0))
  handled
end
Views.sheet_key!(v::DesignView, e::KeyRelease{Keys.mouse_middle}) = (sheets(v).drag = nothing; handled)

# The right button has a menu of what's under the mouse
Views.sheet_key!(v::DesignView, e::KeyPress{Keys.mouse_right}) = begin
  s = sheets(v)
  focus(v)
  s.marks === nothing && return handled
  p = on_sheet(s, e.window.mouse)
  t = thing_at(s, p)
  t === nothing || pick_key(t) in s.picked || (s.picked = [pick_key(t)])
  t === nothing && empty!(s.picked)
  context_menu!(v, s, t, e.window)
  handled
end

"The menu of the thing `t` that a right click is on, or of the sheet when it's nothing"
context_menu!(v::DesignView, s::Sheets, t, window) = begin
  items, acts = Any[], Function[]
  add(icon, words, act) = (push!(items, icon => words); push!(acts, act))
  rule() = (isempty(items) || items[end] == "-") || (push!(items, "-"); push!(acts, () -> nothing))
  if t === nothing
    add("dwg_base", "Base View", () -> start!(v, s, :base, window))
    add("dwg_note", "Note", () -> start!(v, s, :note, window))
    rule()
    add("fit", "Show All of the Sheet", () -> fit!(v, s))
    add("dwg_sheet", "Sheet Settings", () -> sheet_form!(v, s))
  else
    has_settings = t.kind in ("view", "view_label", "dimension", "note", "title_block", "parts_list", "revision_table", "feature_frame", "datum_feature", "centre_mark")
    has_settings && add("gear", t.kind == "title_block" ? "Edit Title Block" : "Settings", () -> open_settings!(v, s, t))
    if t.kind == "view"
      rule()
      # A projected view from this one waits only for where it goes. The others start as their buttons do.
      add(TOOLS[:projected].icon, "Projected View", () -> begin
        start!(v, s, :projected, window)
        f = s.form
        f !== nothing && f.tool == :projected && push!(f.picks, Pick(:view, t.id, ((t.box[1] + t.box[3]) / 2, (t.box[2] + t.box[4]) / 2), nothing, nothing))
      end)
      add(TOOLS[:section].icon, "Section View", () -> start!(v, s, :section, window))
      add(TOOLS[:detail].icon, "Detail View", () -> start!(v, s, :detail, window))
      base_view(s, t.id) && add(TOOLS[:breaks].icon, "Break View", () -> start!(v, s, :breaks, window))
      add(TOOLS[:model_dims].icon, "Model Dimensions", () -> run!(v, nothing, "drawing.dimension.from_model", JSON.Object("view" => t.id)))
      add(TOOLS[:centre_mark].icon, "Automatic Centre Marks", () -> run!(v, nothing, "drawing.auto_center_mark.set", JSON.Object("view" => t.id, "enabled" => true)))
      add("x-lg", "No Automatic Centre Marks", () -> run!(v, nothing, "drawing.auto_center_mark.set", JSON.Object("view" => t.id, "enabled" => false)))
      if length(sheet_list(s)) > 1
        add("box-arrow-right", "Move to Sheet", () -> sheet_menu!(v, s, window, false))
        add("copy", "Copy to Sheet", () -> sheet_menu!(v, s, window, true))
      end
    end
    if t.kind != "title_block"
      rule()
      add("trash", t.kind == "view_label" ? "Hide" : "Delete", () -> remove!(v, s))
    end
  end
  isempty(items) && return
  right_menu!(window, items, i -> acts[i]())
end

# Two fingers move the sheet. The wheel of a mouse, or two fingers with ⌘ held, make it bigger or smaller round the mouse.
Views.sheet_key!(v::DesignView, e::MouseScroll) = begin
  s = sheets(v)
  (s.marks === nothing || over_panel(v, s, e.window.mouse)) && return nothing
  dx, dy = num(e.delta[1]), num(e.delta[2])
  if e.wheel || (Sys.isapple() ? Keys.cmd : Keys.ctrl) in e.window.keys
    zoom!(s, exp(dy / (e.wheel ? 6 : 60)), e.window.mouse)
  else
    s.at = (s.at[1] + 30dx, s.at[2] + 30dy)
  end
  handled
end

Views.sheet_key!(v::DesignView, e::Pinch) = begin
  s = sheets(v)
  (s.marks === nothing || over_panel(v, s, e.window.mouse)) && return nothing
  zoom!(s, e.scale, e.window.mouse)
  handled
end

# --- the keys ----------------------------------------------------------------------------

"Is the keyboard the editor's own, and not a field's?"
keys_mine(v::DesignView, e) = e.window.focus === v

# Esc ends the tool, then forgets what's selected
Views.sheet_key!(v::DesignView, e::KeyPress{Keys.escape}) = begin
  s = sheets(v)
  f = s.form
  if f !== nothing
    if !isempty(f.picks) && wants_click(f)
      empty!(f.picks)
      f.tool == :breaks && empty!(f.values[:bands])
    else
      s.form = nothing
    end
  elseif !isempty(s.picked)
    empty!(s.picked)
  else
    return nothing
  end
  focus(v)
  handled
end

# Return does what the form's button does, or opens the settings of what's selected
Views.sheet_key!(v::DesignView, e::KeyPress{Keys.enter}) = begin
  s = sheets(v)
  f = s.form
  f === nothing || return (finish!(v, s, f, e.window); handled)
  length(s.picked) == 1 || return nothing
  t = thing(s, picked_id(s.picked[1]))
  t === nothing || open_settings!(v, s, startswith(s.picked[1], "label:") ? Thing("view_label", t.id, t.groups, t.box) : t)
  handled
end

Views.sheet_key!(v::DesignView, e::KeyPress{Keys.tab}) = nothing

for K in (Keys.backspace, Keys.delete)
  @eval Views.sheet_key!(v::DesignView, e::KeyPress{$K}) = keys_mine(v, e) && !isempty(sheets(v).picked) ? (remove!(v, sheets(v)); handled) : nothing
end

# A letter starts a tool
Views.sheet_key!(v::DesignView, e::Typed) = begin
  keys_mine(v, e) || return nothing
  (Keys.cmd in e.window.keys || Keys.ctrl in e.window.keys) && return nothing
  tool = get(LETTERS, lowercase(e.char), nothing)
  tool === nothing && return nothing
  start!(v, sheets(v), tool, e.window)
  handled
end

# The arrows move what's selected by a mm, and with ⇧ held by 10
for (K, by) in ((Keys.left, (-1.0, 0.0)), (Keys.right, (1.0, 0.0)), (Keys.up, (0.0, -1.0)), (Keys.down, (0.0, 1.0)))
  @eval onkey(v::DesignView, e::KeyPress{$K}) = begin
    v.sheet && keys_mine(v, e) || return nothing
    s = sheets(v)
    isempty(s.picked) && return nothing
    k = Keys.shft in e.window.keys ? 10.0 : 1.0
    move!(v, s, ($by[1] * k, $by[2] * k))
    handled
  end
end

# ⌘A selects all that's on the sheet
onkey(v::DesignView, e::KeyPress{Keys.a}) = begin
  v.sheet && keys_mine(v, e) && held_keys(e.window) == (true, false, false, false) || return nothing
  s = sheets(v)
  s.picked = [pick_key(t) for t in s.things if t.kind != "title_block"]
  handled
end

"What a key that changes the size of a picture does to the sheet: :bigger, :smaller or :usual_size, which shows all of it"
size_key!(v::DesignView, command) = begin
  s = sheets(v)
  s.marks === nothing && return nothing
  command == :bigger && return (zoom!(s, 1.25, middle(v, s)); handled)
  command == :smaller && return (zoom!(s, 0.8, middle(v, s)); handled)
  command == :usual_size && return (fit!(v, s); handled)
  nothing
end

"Show the drawing called `drawing`, at its sheet `sheet`, by name or place: a page's `shopdrawing` block names them"
want!(v::DesignView, drawing, sheet) = begin
  s = sheets(v)
  s.wanted = (String(drawing), String(sheet))
  s.seen = nothing
  s.zoom = 0.0
  v
end

# --- the panels --------------------------------------------------------------------------

"A button of the toolbar, for the tool `tool`"
tool_button(v::DesignView, s::Sheets, tool) = begin
  t = theme(v)
  spec = TOOLS[tool]
  on = s.form !== nothing && s.form.tool == tool
  dim = off(v, s, tool)
  press!(v, (:dwg_tool, tool); act=e -> start!(v, s, tool, e.window), tip=spec.tip) do hovered
    Column(width(min=56px), height(60px), padding(7px, 5px), radius(7px), child_gap=5px,
           background(on ? t.select : hovered && !dim ? t.hover : clear),
      Glyph(spec.icon, size=25px, color=dim ? Ink.faded(t.dim, 0.5) : t.text),
      Box(words(spec.name, 11.5px, color=dim ? Ink.faded(t.dim, 0.7) : t.text)))
  end
end

"The toolbar: the tabs, the file's name, Undo, Redo and Save, the ladder, and under them the tools of the tab"
ribbon(v::DesignView, s::Sheets) = begin
  t = theme(v)
  m = model(v)
  tab(name) = begin
    on = s.tab == name
    press!(v, (:dwg_tab, name); act=e -> (s.tab = name)) do hovered
      Box(padding(0px, 1px),
        Box(height(26px), padding(11px, 0px), radius(tab_round(v)), background(on ? t.select : hovered ? t.hover : clear),
          words(name, 12.5px, color=t.text, weight=on ? "Semibold" : "")))
    end
  end
  groups = last(TABS[something(findfirst(p -> p.first == s.tab, TABS), 1)])
  shown = Any[]
  for (i, (name, tools)) in enumerate(groups)
    i > 1 && push!(shown, Box(width(1px), height(66px), background(Ink.faded(t.line, 0.8))))
    push!(shown, Column(padding(4px, 0px), child_gap=2px,
      Row(child_gap=2px, (tool_button(v, s, k) for k in tools)...),
      Box(height(18px), words(name, 11px, color=t.dim))))
  end
  doc = get(m.doc, "undo", 0) isa Number ? m.doc : JSON.Object()
  corner = max(corner_room(v) - Views.ribbon_inset(v) - 2px, 0px)
  line = button_line(v)
  side = tab_room(v)
  over = line === nothing ? (side == 3px ? 2px : 6px) : max(line - panel_gap(v) - 1px - Views.RIBBON_ROW / 2, 0px)
  card!(v, :dwg_ribbon) do
    Column(width(grow=grow), panel_look(t, (corner_round(v, 1), corner_round(v, 2), panel_round(v), panel_round(v)))...,
           padding(over, 0px, 6px, 0px), child_gap=6px, Alignment.Start,
      Row(width(grow=grow), padding(0px, side, 0px, side), child_gap=2px,
        (corner > 0px ? (Box(width(corner), height(28px)),) : ())...,
        (tab(name) for (name, _) in TABS)...,
        grip!(v, panel_colour(t)),
        icon_button(v, :dwg_undo, "arrow-counterclockwise", "Undo (⌘Z)"; act=e -> Views.undo!(v), off=get(doc, "undo", 0) == 0),
        icon_button(v, :dwg_redo, "arrow-clockwise", "Redo (⇧⌘Z)"; act=e -> Views.redo!(v), off=Models.redoable(m) == 0),
        icon_button(v, :dwg_save, "save", "Save (⌘S)"; act=e -> Views.save!(v), off=!Models.edited(m)),
        ((o = outside_button(v)) === nothing ? () : (o,))...,
        ((l = levels_button(v)) === nothing ? () :
          (Box(height(28px), Alignment.Center, Box(width(1px), height(18px), background(Ink.faded(t.line, 0.8)))), l))...),
      Row(width(grow=grow), padding(0px, 8px, 0px, 8px), Alignment.Start, child_gap=8px, clip_x=true, shown...))
  end
end

"What the browser calls a thing on the sheet, and its icon"
thing_words(s::Sheets, kind, id, n) =
  kind == "view" ? (view_name(s, id), "dwg_base") : kind == "dimension" ? ("Dimension $n", "dimension") : kind == "note" ? ("Note $n", "dwg_note") :
  kind == "parts_list" ? ("Parts list", "dwg_parts_list") : kind == "revision_table" ? ("Revision table", "dwg_revision_table") :
  kind == "centre_mark" ? ("Centre mark $n", "dwg_centre_mark") : kind == "feature_frame" ? ("GD&T frame $n", "dwg_frame") :
  kind == "centre_line" ? ("Centre line $n", "dwg_centre_line") : kind == "view_label" ? ("View name", "dwg_note") :
  kind == "datum_feature" ? ("Datum $n", "dwg_datum") : kind == "title_block" ? ("Title block", "dwg_sheet") :
  kind in ("image", "sheet_image") ? ("Image $n", "image") :
  kind == "placed_symbol" ? (string(get(something(symbol_of(s, string(get(something(placed_of(s, id), JSON.Object()), "symbol", ""))), JSON.Object()), "name", "Symbol"), " $n"), "asterisk") : kind == "revision_tag" ? ("Revision tag $n", "dwg_rev_tag") :
  kind == "balloon" ? ("Balloon $n", "dwg_balloon") : (uppercasefirst(replace(kind, "_" => " ")) * " $n", "feature")

"""
What's on the sheet that shows, as the browser lists it: `(thing, depth, name,
icon)`. What's on a view is under the view. The drawing says which dimensions,
notes and balloons are a view's.
"""
browser_lines(s::Sheets) = begin
  out = Tuple{Thing,Int,String,String}[]
  counts = Dict{String,Int}()
  of_view = Dict{String,String}()
  for x in view_list(s), key in ("dimensions", "notes", "balloons")
    for id in get(x, key, Any[])
      id isa AbstractString && (of_view[id] = String(x["id"]))
    end
  end
  add(th, depth) = (n = (counts[th.kind] = get(counts, th.kind, 0) + 1); push!(out, (th, depth, thing_words(s, th.kind, th.id, n)...)))
  for th in s.things
    (th.kind == "view_label" || haskey(of_view, th.id)) && continue
    add(th, 2)
    th.kind == "view" || continue
    for under in s.things
      get(of_view, under.id, "") == th.id && under.kind != "view" && add(under, 3)
    end
  end
  out
end

"What the browser calls the thing `id` on the sheet that shows, or nothing"
thing_name(s::Sheets, id) = (k = findfirst(x -> x[1].id == id, browser_lines(s)); k === nothing ? nothing : browser_lines(s)[k][3])

"What a finding of SolidCraft's check says, with the name of what it's about"
finding_words(s::Sheets, x) = begin
  object = get(x, "object", nothing)
  id = object isa JSON.Object ? string(get(object, "id", "")) : ""
  cell = get(x, "cell", nothing)
  get(x, "kind", "") == "empty_field" && cell isa AbstractString && return "The title block's $(uppercasefirst(replace(cell, "_" => " "))) is empty."
  why = string(get(x, "why", get(x, "kind", "")))
  # SolidCraft names other things by their ids: the browser's names say which
  why = replace(why, r"\b[0-9a-hjkmnp-tv-z]{13}\b" => m -> something(thing_name(s, m), m))
  name = thing_name(s, id)
  name === nothing ? uppercasefirst(why) * "." : "$name: $why."
end

"The browser: the drawing's sheets, and what's on the sheet that shows, with the design at the end"
browser(v::DesignView, s::Sheets) = begin
  t = theme(v)
  title = press!(v, :dwg_browser_title; act=e -> (s.browsing = !s.browsing), tip=s.browsing ? "Hide the list" : "Show the list") do hovered
    Row(width(grow=grow), height(36px), padding(12px, 0px), child_gap=7px,
        (s.browsing ? (border(1px, :solid, Ink.faded(t.line, 0.7))[:bottom],) : ())...,
      Glyph(s.browsing ? "chevron-down" : "chevron-right", size=10px, color=hovered ? t.text : t.dim),
      Box(words("Browser", 13px, weight="Semibold")), Box(width(grow=grow)))
  end
  s.browsing || return card!(v, :dwg_browser) do
    Column(width(BROWSER_W), panel_look(t, panel_round(v))..., Alignment.Start, title)
  end
  rows = Any[]
  row(key, depth, icon, name; kw...) = push!(rows, Views.browser_row(v, (:dwg_row, key...), depth, icon, name; kw...))
  if s.doc !== nothing
    row((:drawing,), 0, "dwg_drawing", String(get(s.doc, "name", "Drawing")); twice=e -> start!(v, s, :drawing_settings, e.window),
        other=e -> drawing_menu!(v, s, e.window))
    for x in sheet_list(s)
      id = String(x["id"])
      here = id == s.sheet
      row((:sheet, id), 1, "dwg_sheet", String(get(x, "name", "Sheet")); on=here && isempty(s.picked),
          act=e -> (here || (s.sheet = id; s.zoom = 0.0; empty!(s.picked); s.form = nothing)),
          twice=e -> sheet_form!(v, s), other=e -> sheet_menu_of!(v, s, id, e.window))
      here || continue
      for (th, depth, name, icon) in browser_lines(s)
        row((:thing, th.kind, th.id), depth, icon, name; on=pick_key(th) in s.picked,
            act=e -> pick!(s, th, Keys.shft in e.window.keys), twice=e -> (s.picked = [pick_key(th)]; open_settings!(v, s, th)),
            other=e -> (pick_key(th) in s.picked || (s.picked = [pick_key(th)]); context_menu!(v, s, th, e.window)))
      end
    end
  end
  row((:source,), 0, "body", "Source design"; act=e -> show_model!(v))
  room = max(120.0, s.area[4] - 300)
  tall = min(room, length(rows) * num(ROW_H) + 8)
  scroll = get!(() -> Scroll(width(grow=grow), height(grow=grow)), v.parts, :dwg_browser_scroll)
  card!(v, :dwg_browser) do
    Column(width(BROWSER_W), panel_look(t, panel_round(v))..., Alignment.Start,
      title,
      Box(width(grow=grow), height(px(tall)), Alignment.Start,
        reuse!(scroll, Column(width(grow=grow), padding(4px), Alignment.Start, Views.in_sight(rows, num(scroll.offset), tall)...))))
  end
end

"The menu of the drawing's line in the browser"
drawing_menu!(v::DesignView, s::Sheets, window) = begin
  items, acts = Any[], Function[]
  add(icon, words, act) = (push!(items, icon => words); push!(acts, act))
  add("gear", "Drawing Settings", () -> start!(v, s, :drawing_settings, window))
  add("file-earmark-plus", "New Sheet", () -> new_sheet!(v, s))
  add("file-earmark-ruled", "Template", () -> start!(v, s, :template, window))
  push!(items, "-"); push!(acts, () -> nothing)
  # The design's other drawings, and a new one
  others = [d for d in s.drawings if get(d, "id", "") != s.drawing]
  for (i, d) in enumerate(others)
    name = String(get(d, "name", "Drawing"))
    count(x -> get(x, "name", "") == name, s.drawings) > 1 && (name *= " ($(findfirst(x -> x === d, s.drawings)))")
    add("dwg_drawing", "Open " * name, () -> (s.drawing = String(d["id"]); s.sheet = ""; s.zoom = 0.0; empty!(s.picked); s.form = nothing))
  end
  add("journal-plus", "New Drawing", () -> new_drawing!(v, s))
  push!(items, "-"); push!(acts, () -> nothing)
  add("trash", "Delete Drawing", () -> delete_drawing!(v, s))
  right_menu!(window, items, i -> acts[i]())
end

"Make a new drawing of the design, with a sheet, and show it"
new_drawing!(v::DesignView, s::Sheets) = run!(v, nothing, "drawing.create", JSON.Object(); then=answer -> begin
  id = answer isa JSON.Object ? get(answer, "id", nothing) : nothing
  id isa AbstractString && (s.drawing = String(id); s.sheet = ""; s.zoom = 0.0; empty!(s.picked))
end)

"Take the drawing that shows out of the design, with its sheets. ⌘Z brings it back."
delete_drawing!(v::DesignView, s::Sheets) = begin
  isempty(s.drawing) && return
  id = s.drawing
  run!(v, nothing, "drawing.delete", JSON.Object("drawing" => id); then=_ -> (s.drawing == id && (s.drawing = ""; s.sheet = ""; s.zoom = 0.0); empty!(s.picked); s.form = nothing))
end

"The menu of a sheet's line in the browser, or of the sheet in the bar at the bottom"
sheet_menu_of!(v::DesignView, s::Sheets, id, window; anchor=window.mouse) = begin
  items, acts = Any[], Function[]
  add(icon, words, act) = (push!(items, icon => words); push!(acts, act))
  add("dwg_sheet", "Sheet Settings", () -> (s.sheet = id; sheet_form!(v, s)))
  add("file-earmark-plus", "New Sheet", () -> new_sheet!(v, s))
  order = [String(x["id"]) for x in sheet_list(s)]
  k = findfirst(==(id), order)
  if k !== nothing && length(order) > 1
    k > 1 && add("arrow-up", "Move Sheet Earlier", () -> reorder!(v, s, id, -1))
    k < length(order) && add("arrow-down", "Move Sheet Later", () -> reorder!(v, s, id, 1))
    add("trash", "Delete Sheet", () -> delete_sheet!(v, s, id))
  end
  anchor === window.mouse ? right_menu!(window, items, i -> acts[i]()) : menu!(window, items, i -> acts[i](); anchor, width=200px, t=theme(v))
end

"Move the sheet `id` one place earlier among the drawing's sheets, with `by` -1, or later with 1"
reorder!(v::DesignView, s::Sheets, id, by) = begin
  order = [String(x["id"]) for x in sheet_list(s)]
  k = findfirst(==(id), order)
  (k === nothing || !(1 <= k + by <= length(order))) && return
  order[k], order[k+by] = order[k+by], order[k]
  run!(v, nothing, "drawing.sheet.reorder", JSON.Object("sheets" => order))
end

"Open the form of the sheet's settings"
sheet_form!(v::DesignView, s::Sheets) = (s.form = Form(tool=:sheet_settings, serial=(SERIAL[] += 1)); v)

"The bar at the bottom: the sheet, Pan, the sheet's size and Fit"
bar(v::DesignView, s::Sheets) = begin
  t = theme(v)
  sheets_ = sheet_list(s)
  name = sheet_name(s)
  label = length(sheets_) > 1 ? "$name  ($(something(findfirst(x -> get(x, "id", "") == s.sheet, sheets_), 1)) of $(length(sheets_)))" : name
  chooser = press!(v, :dwg_sheet_menu; tip="Choose a sheet", act=e -> begin
    items = Any["" => String(get(x, "name", "Sheet")) for x in sheets_]
    push!(items, "-", "file-earmark-plus" => "New Sheet", "dwg_sheet" => "Sheet Settings")
    now = something(findfirst(x -> get(x, "id", "") == s.sheet, sheets_), 0)
    menu!(e.window, items, i -> begin
      if i <= length(sheets_)
        s.sheet = String(sheets_[i]["id"]); s.zoom = 0.0; empty!(s.picked); s.form = nothing
      elseif items[i].second == "New Sheet"
        new_sheet!(v, s)
      else
        sheet_form!(v, s)
      end
    end; anchor=v.parts[:dwg_sheet_menu], placement=:top, width=220px, now, t)
  end) do hovered
    Row(height(28px), padding(10px, 0px), radius(6px), child_gap=6px, background(hovered ? t.hover : clear),
      Glyph("dwg_sheet", size=15px, color=t.dim), Box(words(label, 12px)), Glyph("chevron-up", size=9px, color=t.dim))
  end
  percent = round(Int, 100 * s.zoom / TRUE_SIZE)
  card!(v, :dwg_bar) do
    Row(height(38px), panel_look(t, panel_round(v))..., padding(6px, 0px), child_gap=2px,
      chooser,
      Box(width(1px), height(20px), background(t.line)),
      icon_button(v, :dwg_pan, "arrows-move", s.pan ? "Stop moving the sheet with a drag" : "Move the sheet with a drag"; on=s.pan, act=e -> (s.pan = !s.pan)),
      icon_button(v, :dwg_smaller, "dash-lg", "Smaller (⌘-)"; act=e -> zoom!(s, 0.8, middle(v, s))),
      press!(v, :dwg_percent; tip="Show it at its true size", act=e -> zoom!(s, TRUE_SIZE / s.zoom, middle(v, s))) do hovered
        Box(width(48px), height(28px), radius(6px), background(hovered ? t.hover : clear), words("$percent %", 11.5px, color=t.dim))
      end,
      icon_button(v, :dwg_bigger, "plus-lg", "Bigger (⌘+)"; act=e -> zoom!(s, 1.25, middle(v, s))),
      icon_button(v, :dwg_fit, "fit", "Show all of the sheet (⌘0)"; act=e -> fit!(v, s)))
  end
end

"A row of a form that says something in the colour `colour`, on as many lines as it needs"
form_words(text, colour; size=12px) = Box(width(grow=grow), Alignment.Start, Text(String(text), size=size, color=colour))

"Small buttons in rows, for a choice of a few: each of `options` is `value => words`"
choice_buttons(v::DesignView, f::Form, key, options; per_row=4) = begin
  rows_ = Any[]
  for part in Iterators.partition(collect(options), per_row)
    push!(rows_, Row(width(grow=grow), child_gap=4px, (begin
      value, label = o
      on = get(f.values, key, nothing) == value
      Views.word_button(v, (:dwg_choice, f.serial, key, value), label; act=e -> (f.values[key] = value), on, wide=true)
    end for o in part)...))
  end
  Column(width(grow=grow), child_gap=4px, rows_...)
end

"A choice of the form `f` in a menu"
pick_one(v::DesignView, f::Form, key, label, options) =
  labelled(v, label, choice(v, (:dwg_menu, f.serial, key), collect(options), get(f.values, key, first(first(options))), x -> (f.values[key] = x)))

"A box to tick of the form `f`"
tick_one(v::DesignView, f::Form, key, label) = tick(v, (:dwg_tick, f.serial, key), label, get(f.values, key, false) === true, x -> (f.values[key] = x))

"A field of the form `f` with its label"
field_row(v::DesignView, f::Form, key, label; text="", placeholder="") = labelled(v, label, field(v, f, key; text, placeholder))

"How a view can draw the design"
const STYLES = ("visible" => "Visible lines", "visible_hidden" => "Visible and hidden", "shaded" => "Shaded", "shaded_visible" => "Shaded with lines",
                "shaded_visible_hidden" => "Shaded, all lines", "unlit_visible" => "Flat colours")

"The scales that a new view can have, as SolidCraft offers them"
const SCALES = ("" => "To fit the sheet", "10:1" => "10:1", "5:1" => "5:1", "2:1" => "2:1", "1.5:1" => "1.5:1", "1:1" => "1:1", "1:2" => "1:2",
                "1:5" => "1:5", "1:10" => "1:10", "1:20" => "1:20", "1:50" => "1:50", "1:100" => "1:100")

const CHARACTERISTICS = ("straightness" => "Straightness", "flatness" => "Flatness", "roundness" => "Roundness", "cylindricity" => "Cylindricity",
  "line_profile" => "Profile of a line", "surface_profile" => "Profile of a surface", "parallelism" => "Parallelism",
  "perpendicularity" => "Perpendicularity", "angularity" => "Angularity", "position" => "Position", "concentricity" => "Concentricity",
  "symmetry" => "Symmetry", "circular_runout" => "Circular runout", "total_runout" => "Total runout")

const MATERIALS = ("none" => "None", "maximum" => "Maximum material Ⓜ", "least" => "Least material Ⓛ")
const TOLERANCES = ("none" => "None", "plus_minus" => "Plus and minus", "limits" => "Limits", "fit" => "Fit, like H7")
const ALIGNS = ("left" => "Left", "centre" => "Centre", "right" => "Right")

"The rows of a dimension's tolerance in the form `f`"
tolerance_rows(v::DesignView, f::Form, had=nothing) = begin
  rows_ = Any[pick_one(v, f, :tolerance, "Tolerance", TOLERANCES)]
  kind = f.values[:tolerance]
  was(k) = had isa JSON.Object && haskey(had, k) ? string(had[k]) : ""
  kind == "plus_minus" && push!(rows_, field_row(v, f, :plus, "Plus (mm)"; text=was("plus")), field_row(v, f, :minus, "Minus (mm)"; text=was("minus")))
  kind == "limits" && push!(rows_, field_row(v, f, :upper, "Upper (mm)"; text=was("upper")), field_row(v, f, :lower, "Lower (mm)"; text=was("lower")))
  kind == "fit" && push!(rows_, field_row(v, f, :fit, "Fit"; text=was("fit"), placeholder="H7"))
  rows_
end

"The rows of the form `f`, and the buttons under them"
form_rows(v::DesignView, s::Sheets, f::Form) = begin
  t = theme(v)
  rows_ = Any[]
  foot = Any[]
  said_ = prompt(f)
  isempty(said_) || push!(rows_, form_words(said_, t.dim))
  done_button(label="Finish"; strong=true) = push!(foot, Row(width(grow=grow), child_gap=8px, Box(width(grow=grow)),
    Views.word_button(v, (:dwg_cancel, f.serial), "Cancel"; act=e -> (s.form = nothing)),
    Views.word_button(v, (:dwg_done, f.serial), label; act=e -> finish!(v, s, f, e.window), strong)))
  tool = f.tool
  waiting = haskey(SETTINGS, tool) && f.record === nothing
  if waiting
    push!(rows_, form_words("Reading its settings…", t.dim))
  elseif tool == :base
    push!(rows_, form_words("ORIENTATION", t.dim; size=10.5px))
    push!(rows_, choice_buttons(v, f, :view, ("front" => "Front", "top" => "Top", "right" => "Right", "left" => "Left", "bottom" => "Bottom",
                                               "back" => "Back", "iso" => "Iso")))
    push!(rows_, pick_one(v, f, :scale, "Scale", SCALES))
    push!(rows_, pick_one(v, f, :style, "Visual style", STYLES))
    push!(rows_, tick_one(v, f, :standard, "Place standard views"))
    done_button(get(f.values, :standard, false) ? "Place" : "Finish")
  elseif tool == :section
    push!(rows_, pick_one(v, f, :arrows, "Looks toward", ("left" => "The left of the line", "right" => "The right of the line")))
    done_button()
  elseif tool == :detail
    push!(rows_, pick_one(v, f, :shape, "Shape", ("circle" => "Circle", "rectangle" => "Rectangle")))
    push!(rows_, pick_one(v, f, :scale, "Scale", ("" => "Twice its view's", Iterators.drop(SCALES, 1)...)))
    done_button()
  elseif tool == :breaks
    push!(rows_, pick_one(v, f, :lines, "Break lines", ("vertical" => "Up the page", "horizontal" => "Across the page")))
    push!(rows_, field_row(v, f, :gap, "Gap (mm)"; text="3"))
    n = length(f.values[:bands])
    push!(rows_, form_words(n == 0 ? "No breaks yet." : n == 1 ? "1 break." : "$n breaks.", t.text))
    n > 0 && push!(rows_, Views.word_button(v, (:dwg_unbreak, f.serial), "Remove these breaks"; act=e -> (empty!(f.picks); empty!(f.values[:bands]))))
    isempty(f.picks) && push!(rows_, Views.word_button(v, (:dwg_nobreaks, f.serial), "Remove all breaks of a view";
      act=e -> begin
        id = length(s.picked) == 1 ? picked_id(s.picked[1]) : ""
        th = thing(s, id)
        th !== nothing && th.kind == "view" ? run!(v, f, "drawing.view.break", JSON.Object("view" => id, "angle_rad" => 0, "breaks" => Any[])) :
          (f.problem = "Select the view first.")
      end))
    done_button()
  elseif tool == :dimension
    # A view that sees the line slanted, as an iso view does, draws it shorter than it is
    f.preview !== nothing && get(f.preview, "foreshortened", false) == true &&
      push!(rows_, pick_one(v, f, :reading, "Length", ("projected" => "As drawn", "true" => "True length")))
    push!(rows_, pick_one(v, f, :decimals, "Decimals", Tuple(i => string(i) for i in 0:4)))
    append!(rows_, tolerance_rows(v, f))
    done_button()
  elseif tool == :frame
    push!(rows_, pick_one(v, f, :characteristic, "Type", CHARACTERISTICS))
    push!(rows_, field_row(v, f, :tolerance, "Tolerance (mm)"; placeholder="0.1"))
    push!(rows_, tick_one(v, f, :diameter, "Diameter zone (⌀)"))
    push!(rows_, pick_one(v, f, :material, "Modifier", MATERIALS))
    push!(rows_, field_row(v, f, :primary, "Primary"; placeholder="A"))
    push!(rows_, field_row(v, f, :secondary, "Secondary"))
    push!(rows_, field_row(v, f, :tertiary, "Tertiary"))
    done_button()
  elseif tool == :datum
    push!(rows_, field_row(v, f, :letters, "Letter"; placeholder="The next one"))
    done_button()
  elseif tool in (:note, :leader)
    push!(rows_, field_row(v, f, :text, "Text"))
    tool == :note && push!(rows_, field_row(v, f, :height, "Height (mm)"; placeholder="3.5"))
    push!(rows_, pick_one(v, f, :align, "Alignment", ALIGNS))
    done_button()
  elseif tool in (:centre_mark, :centre_line)
    push!(rows_, field_row(v, f, :overshoot, "Past the line (mm)"; text="2"))
    done_button()
  elseif tool == :rev_tag
    rows = revision_rows(s)
    isempty(rows) ? push!(rows_, form_words("The drawing has no revision yet. Add one with Add Revision.", t.dim)) :
      push!(rows_, pick_one(v, f, :row, "Revision", Tuple(String(r["row"]) => string(get(r, "revision", "?"), "  ", get(r, "description", "")) for r in rows)))
    done_button()
  elseif tool == :image
    push!(rows_, form_words(basename(get(f.values, :file, "")), t.text))
    done_button()
  elseif tool in (:projected, :auxiliary, :model_dims, :hole, :flat)
    done_button()
  elseif tool == :symbol
    symbols = symbol_list(s)
    push!(rows_, pick_one(v, f, :symbol, "Symbol", Tuple(String(x["id"]) => String(get(x, "name", "Symbol")) for x in symbols)))
    symbol = symbol_of(s, get(f.values, :symbol, ""))
    if symbol !== nothing
      for p in get(symbol, "prompts", Any[])
        push!(rows_, field_row(v, f, Symbol("answer_" * String(p)), String(p)))
      end
    end
    done_button()
  elseif tool == :template
    list = get(f.values, :templates, nothing)
    if list === nothing
      push!(rows_, form_words("Asking SolidCraft for its templates…", t.dim))
    else
      push!(rows_, pick_one(v, f, :template, "Template",
        Tuple(String(x["name"]) => string(get(x, "title", x["name"]), get(x, "assembly", false) === true ? ", assembly" : "") for x in list)))
    end
    file = get(f.values, :file, "")
    isempty(file) || push!(rows_, form_words("From the file " * basename(file) * ".", t.text))
    push!(rows_, Views.word_button(v, (:dwg_template_file, f.serial), isempty(file) ? "Use a Template File…" : "Use Another File…"; wide=true,
      act=e -> (path = choose_file(v, ["scdwgt", "scdwg", "json"]); path === nothing || (f.values[:file] = path))))
    push!(rows_, form_words("Each sheet takes the paper, border and title block of the template's sheet. Nothing on it moves.", t.dim; size=11px))
    push!(rows_, Views.word_button(v, (:dwg_template_save, f.serial), "Save This Drawing as a Template…"; wide=true,
      act=e -> begin
        path = choose_save(v, String(get(s.doc, "name", "drawing")) * ".scdwgt")
        path === nothing && return
        Models.ask!(model(v), "drawing.template.save", JSON.Object("path" => path)) do answer, problem
          problem === nothing ? (f.said = "SolidCraft saved the template as " * basename(string(get(answer, "path", path))) * ".") : (f.problem = String(problem))
          redraw_in!(v, 0)
        end
      end))
    done_button("Apply")
  elseif tool in (:add_revision, :issue)
    next = s.doc === nothing ? "" : string(get(get(s.doc, "revisions", JSON.Object()), "next", ""))
    push!(rows_, field_row(v, f, :revision, "Revision"; placeholder=next))
    push!(rows_, field_row(v, f, :description, "Description"))
    push!(rows_, field_row(v, f, :designer, "Drawn by"))
    push!(rows_, field_row(v, f, :checker, "Checked by"))
    push!(rows_, field_row(v, f, :date, "Date"; text=date_format(today(), "yyyy-mm-dd")))
    done_button(tool == :issue ? "Issue" : "Add")
  elseif tool == :sheet_settings
    d = sheet_doc(s)
    push!(rows_, field_row(v, f, :name, "Name"; text=sheet_name(s)))
    size_ = d === nothing ? (420.0, 297.0) : Tuple(Float64.(get(d, "size_mm", [420, 297])))
    push!(rows_, form_words("The paper is $(round(Int, size_[1])) × $(round(Int, size_[2])) mm.", t.dim))
    push!(rows_, pick_one(v, f, :paper, "Paper", ("" => "As it is", PAPERS...)))
    get(f.values, :paper, "") == "" && delete!(f.values, :paper)
    push!(rows_, pick_one(v, f, :orientation, "Orientation", ("landscape" => "Landscape", "portrait" => "Portrait")))
    haskey(f.values, :orientation) || (f.values[:orientation] = d === nothing ? "landscape" : String(get(d, "orientation", "landscape")))
    push!(rows_, Views.word_button(v, (:dwg_title, f.serial), "Edit the title block"; wide=true,
      act=e -> (th = findfirst(x -> x.kind == "title_block", s.things); th === nothing || open_settings!(v, s, s.things[th]))))
    done_button("Apply")
  elseif tool == :drawing_settings
    d = s.doc === nothing ? JSON.Object() : s.doc
    push!(rows_, field_row(v, f, :name, "Name"; text=string(get(d, "name", ""))))
    haskey(f.values, :projection) || (f.values[:projection] = string(get(d, "projection", "third")))
    push!(rows_, pick_one(v, f, :projection, "Projection", ("third" => "Third angle", "first" => "First angle")))
    haskey(f.values, :line_group) || (f.values[:line_group] = string(get(d, "line_group", "0.5")))
    push!(rows_, pick_one(v, f, :line_group, "Lines", Tuple(g => "$g mm wide" for g in ("0.25", "0.35", "0.5", "0.7", "1", "1.4", "2"))))
    push!(rows_, pick_one(v, f, :units, "Units", ("follow_model" => "The design's", "mm" => "mm", "in" => "Inches")))
    push!(rows_, pick_one(v, f, :tangent_edges, "Smooth edges", ("hide" => "Hidden", "show" => "Shown")))
    haskey(f.values, :gdt) && push!(rows_, pick_one(v, f, :gdt, "GD&T standard", ("iso" => "ISO", "asme" => "ASME")))
    done_button("Apply")
  elseif tool == :check_results
    r = f.record
    if r isa JSON.Object
      findings = [x for x in get(r, "findings", Any[]) if x isa JSON.Object]
      isempty(findings) && push!(rows_, form_words("SolidCraft found nothing wrong.", t.text))
      for (i, x) in enumerate(findings)
        object = get(x, "object", JSON.Object())
        id = object isa JSON.Object ? string(get(object, "id", "")) : ""
        push!(rows_, press!(v, (:dwg_finding, f.serial, i); act=e -> (thing(s, id) === nothing || (s.picked = [id]))) do hovered
          Box(width(grow=grow), padding(6px, 4px), radius(5px), background(hovered ? t.hover : clear), Alignment.Start,
            Text(finding_words(s, x), size=12px, color=t.text))
        end)
      end
      covered = [x for x in get(r, "coverage", Any[]) if x isa JSON.Object && get(x, "state", "") != "covered"]
      if !isempty(covered)
        push!(rows_, form_words("STEPS THAT NO DIMENSION SHOWS", t.dim; size=10.5px))
        for x in covered
          push!(rows_, form_words(string(get(x, "name", "?"), ": ", get(x, "why", get(x, "state", ""))), t.text))
        end
      end
    end
    done_button("Check again"; strong=false)
  elseif tool == :edit_view
    r = f.record
    choices = get(r, "choices", JSON.Object())
    scales = [string(x) for x in get(choices, "scale", Any[])]
    f.values[:scale] in scales || push!(scales, f.values[:scale])
    push!(rows_, pick_one(v, f, :scale, "Scale", Tuple(x => x for x in scales)))
    push!(rows_, pick_one(v, f, :style, "Visual style", STYLES))
    push!(rows_, pick_one(v, f, :tangent, "Smooth edges", ("hide" => "Hidden", "show" => "Shown")))
    push!(rows_, field_row(v, f, :rotation, "Turned (°)"; text=string(round(Float64(get(r, "rotation", 0.0)), digits=2))))
    label = get(r, "label", JSON.Object())
    push!(rows_, form_words("LABEL", t.dim; size=10.5px))
    push!(rows_, tick_one(v, f, :label_shown, "Show the label"))
    push!(rows_, field_row(v, f, :words, "Words"; text=string(get(label, "words", ""))))
    push!(rows_, field_row(v, f, :letter, "Letter"; text=string(get(label, "letter", ""))))
    push!(rows_, field_row(v, f, :name, "Name"; text=string(get(label, "name", ""))))
    push!(rows_, tick_one(v, f, :show_scale, "Show its scale"))
    done_button("Apply")
  elseif tool == :edit_dimension
    r = kept(f)
    push!(rows_, form_words("It reads " * string(get(f.record, "text", "")) * ".", t.dim))
    push!(rows_, pick_one(v, f, :decimals, "Decimals", Tuple(i => string(i) for i in 0:6)))
    push!(rows_, field_row(v, f, :text, "Text"; text=something(get(r, "override_text", ""), ""), placeholder="{value}"))
    push!(rows_, form_words("{value} in the text is the measured number.", t.dim; size=11px))
    haskey(f.values, :diameter) && push!(rows_, tick_one(v, f, :diameter, "Diameter, not radius"))
    append!(rows_, tolerance_rows(v, f, get(r, "tolerance", nothing)))
    done_button("Apply")
  elseif tool == :edit_note
    r = kept(f)
    push!(rows_, field_row(v, f, :text, "Text"; text=note_text(r)))
    push!(rows_, field_row(v, f, :height, "Height (mm)"; text=(h = get(r, "cap_mm", nothing); h === nothing ? "" : string(h)), placeholder="The drawing's"))
    push!(rows_, pick_one(v, f, :align, "Alignment", ALIGNS))
    done_button("Apply")
  elseif tool == :edit_title
    d = f.record
    overrides = get(d, "title_block_overrides", JSON.Object())
    for cell in get(d, "title_block_cells", Any[])
      name = String(cell["name"])
      push!(rows_, field_row(v, f, Symbol("cell_" * name), uppercasefirst(replace(name, "_" => " "));
                             text=string(get(overrides, name, "")), placeholder=string(get(cell, "text", ""))))
    end
    push!(rows_, form_words("An empty field shows what the drawing gives, in grey.", t.dim; size=11px))
    # A picture can show in a cell in place of its text, on every sheet whose title block has the cell
    cells = [String(c["name"]) for c in get(d, "title_block_cells", Any[])]
    if !isempty(cells)
      push!(rows_, form_words("LOGO", t.dim; size=10.5px))
      haskey(f.values, :logo_cell) || (f.values[:logo_cell] = "legal_owner" in cells ? "legal_owner" : cells[1])
      push!(rows_, pick_one(v, f, :logo_cell, "Cell", Tuple(c => uppercasefirst(replace(c, "_" => " ")) for c in cells)))
      logo = file -> run!(v, f, "drawing.title_block.logo", JSON.Object("cell" => f.values[:logo_cell], "file" => file))
      push!(rows_, Row(width(grow=grow), child_gap=8px,
        Views.word_button(v, (:dwg_logo, f.serial), "Choose a Picture…"; act=e -> (path = choose_file(v, ["png", "jpg", "jpeg"]); path === nothing || logo(path))),
        Views.word_button(v, (:dwg_no_logo, f.serial), "Text Again"; act=e -> logo(nothing))))
    end
    done_button("Apply")
  elseif tool == :edit_table
    push!(rows_, pick_one(v, f, :heading, "Heading", ("top" => "At the top", "bottom" => "At the bottom")))
    push!(rows_, field_row(v, f, :row_height, "Row height (mm)"; placeholder="As it is"))
    if get(f.values, :kind, "") == "revision_table"
      rows = revision_rows(s)
      push!(rows_, form_words("REVISIONS", t.dim; size=10.5px))
      isempty(rows) && push!(rows_, form_words("The drawing has no revision yet.", t.dim))
      for r in rows
        id = String(r["row"])
        words_ = string(get(r, "revision", "?"), "   ", get(r, "description", ""), get(r, "hidden", false) === true ? "   (left out)" : "")
        push!(rows_, Row(width(grow=grow), child_gap=2px, Alignment.Center,
          Box(width(grow=grow), Alignment.Start, Text(words_, size=12px, color=t.text)),
          icon_button(v, (:dwg_rev_edit, f.serial, id), "pencil", "Change this revision"; act=e -> edit_revision!(v, s, r), size=13px),
          icon_button(v, (:dwg_rev_delete, f.serial, id), "trash3", "Delete this revision"; size=13px,
                      act=e -> run!(v, f, "drawing.revision.delete", JSON.Object("row" => id)))))
      end
    end
    done_button("Apply")
  elseif tool == :edit_tag
    r = something(f.record, JSON.Object())
    # The tag shows its row's revision, or the text that was typed for it
    k = findfirst(x -> get(x, "row", "") == get(r, "row", nothing), revision_rows(s))
    revision = k === nothing ? "" : string(get(revision_rows(s)[k], "revision", ""))
    shows = string(get(r, "shows", ""))
    isempty(revision) || push!(rows_, form_words("It marks revision $revision.", t.dim))
    push!(rows_, field_row(v, f, :size, "Size (mm)"; text=string(get(r, "size_mm", ""))))
    push!(rows_, field_row(v, f, :text, "Text"; text=shows == revision ? "" : shows, placeholder=isempty(revision) ? "Its revision" : revision))
    done_button("Apply")
  elseif tool == :edit_symbol
    r = something(f.record, JSON.Object())
    push!(rows_, field_row(v, f, :scale, "Size (×)"; text=string(get(r, "scale", 1.0))))
    push!(rows_, field_row(v, f, :angle, "Turned (°)"; text=string(round(rad2deg(Float64(get(r, "angle", 0.0))), digits=2))))
    symbol = symbol_of(s, string(get(r, "symbol", "")))
    answers = get(r, "answers", JSON.Object())
    if symbol !== nothing
      for p in get(symbol, "prompts", Any[])
        push!(rows_, field_row(v, f, Symbol("answer_" * String(p)), String(p); text=string(get(answers, String(p), ""))))
      end
    end
    done_button("Apply")
  elseif tool == :edit_revision
    r = f.record
    for (k, label, name) in ((:revision, "Revision", "revision"), (:description, "Description", "description"), (:designer, "Drawn by", "designer"),
                             (:checker, "Checked by", "checker"), (:date, "Date", "date"))
      push!(rows_, field_row(v, f, k, label; text=string(get(r, name, ""))))
    end
    push!(rows_, tick_one(v, f, :hidden, "Leave it out of the revision table"))
    done_button("Apply")
  elseif tool == :edit_frame
    r = kept(f)
    push!(rows_, pick_one(v, f, :characteristic, "Type", CHARACTERISTICS))
    push!(rows_, field_row(v, f, :tolerance, "Tolerance (mm)"; text=string(get(r, "tolerance_mm", ""))))
    push!(rows_, tick_one(v, f, :diameter, "Diameter zone (⌀)"))
    push!(rows_, pick_one(v, f, :material, "Modifier", MATERIALS))
    datums = [d for d in get(r, "datums", Any[]) if d isa JSON.Object]
    for (i, (k, label)) in enumerate(((:primary, "Primary"), (:secondary, "Secondary"), (:tertiary, "Tertiary")))
      push!(rows_, field_row(v, f, k, label; text=i <= length(datums) ? string(get(datums[i], "letters", "")) : ""))
    end
    done_button("Apply")
  elseif tool == :edit_datum
    push!(rows_, field_row(v, f, :letters, "Letter"; text=string(get(kept(f), "letters", ""))))
    done_button("Apply")
  elseif tool == :edit_mark
    push!(rows_, field_row(v, f, :overshoot, "Past the line (mm)"; text=string(get(kept(f), "overshoot_mm", 2))))
    done_button("Apply")
  end
  isempty(f.said) || push!(rows_, form_words(f.said, t.text))
  isempty(f.problem) || push!(rows_, form_words(f.problem, dark(t) ? colorant"rgb(240,130,120)" : colorant"rgb(190,50,40)"))
  rows_, foot
end

"The form at the right"
form_card(v::DesignView, s::Sheets) = begin
  f = s.form
  rows_, foot = form_rows(v, s, f)
  side_card(v, :dwg_form, form_icon(f), form_name(f), e -> (s.form = nothing), rows_...; foot)
end

"What shows in the middle while there's no sheet: SolidCraft is drawing it, it has no drawing, or what went wrong"
middle_card(v::DesignView, s::Sheets) = begin
  t = theme(v)
  s.marks === nothing || return nothing
  if s.none
    return card!(v, :dwg_none) do
      Column(width(360px), panel_look(t, panel_round(v))..., padding(22px), child_gap=14px, Alignment.Center,
        Glyph("dwg_sheet", size=34px, color=t.dim),
        Box(words("This design has no drawing yet.", 14px, weight="Semibold")),
        form_words("A drawing has sheets with views of the design, their dimensions and notes, for a workshop to make it from.", t.dim),
        Row(child_gap=8px,
          Views.word_button(v, :dwg_new_empty, "Empty Drawing"; act=e -> run!(v, nothing, "drawing.create", JSON.Object())),
          Views.word_button(v, :dwg_new_views, "With Standard Views"; strong=true, act=e -> run!(v, nothing, "drawing.create", JSON.Object("standard_views" => true)))))
    end
  end
  words_ = isempty(s.problem) ? "SolidCraft is drawing the sheet…" : s.problem
  card!(v, :dwg_none) do
    Row(panel_look(t, panel_round(v))..., padding(16px, 12px), child_gap=10px,
      (isempty(s.problem) ? (Spinner(size=14px, color=t.dim),) : ())..., Box(words(words_, 12.5px, color=t.dim)))
  end
end

"""
What the editor of the design `v` shows of its drawing: the sheet, and over it
the toolbar, the browser, the form of the tool that's in use, and the bar at
the bottom.
"""
Views.sheet_layout(v::DesignView) = begin
  m = model(v)
  t = theme(v)
  if !isempty(m.problem)
    return Column(width(grow=grow), height(grow=grow), padding(40px), child_gap=18px, background(t.surface),
      grip!(v, t.surface), Box(width(max=460px), Text(m.problem, size=13px, color=t.text)))
  end
  Models.tick!(m)
  v.model === m || return Box(width(grow=grow), height(grow=grow))
  s = sheets(v)
  keep_up!(v, m, s)
  (Models.busy(m) || s.reading) && redraw_in!(v, 0.016)
  if !haskey(v.parts, :met) && window_of(v) !== nothing
    v.parts[:met] = true
    focus(v)
  end
  # A form that edits a thing that's gone closes
  f = s.form
  f !== nothing && !isempty(f.object) && s.marks !== nothing && !(f.tool in (:edit_title, :edit_revision)) && thing(s, f.object) === nothing && !s.reading && (s.form = nothing)
  canvas = Views.part!(() -> SheetCanvas(of=v), v, :dwg_canvas)
  gap = panel_gap(v)
  middle_ = middle_card(v, s)
  said_ = Views.said(v)
  s.cards = Symbol[:dwg_ribbon, :dwg_browser, :dwg_bar]
  isempty(said_) || push!(s.cards, :said)
  middle_ === nothing || push!(s.cards, :dwg_none)
  s.form === nothing || push!(s.cards, :dwg_form)
  Stack(width(grow=grow), height(grow=grow), Alignment.Start,
    canvas,
    Column(width(grow=grow), height(grow=grow), padding(gap), child_gap=gap, Alignment.Start,
      ribbon(v, s),
      said_...,
      Row(width(grow=grow), height(grow=grow), Alignment.Start, child_gap=gap,
        browser(v, s),
        Column(width(grow=grow), height(grow=grow), Alignment.Center, justify=Alignment.Center,
          (middle_ === nothing ? () : (middle_,))...),
        (s.form === nothing ? () : (form_card(v, s),))...),
      Row(width(grow=grow), justify=Alignment.Center, bar(v, s))))
end

"""
Draw what a tool shows on the sheet before it's done: a section's cutting
line, a detail's circle or box, the bands of breaks, and a picture's box.
"""
tool_marks!(ctx, v::DesignView, s::Sheets, f::Form, to, colours) = begin
  P = f.picks
  isempty(P) && return
  at(p) = (to[1] + p[1] * s.zoom, to[2] + p[2] * s.zoom)
  mouse = at(s.mouse)
  t = f.tool
  if t == :section && length(P) <= 2
    a = at(P[1].at)
    b = length(P) == 2 ? at(P[2].at) : mouse
    Ink.line(ctx, a, b, colours.lit, 2.0; dash=[10.0, 4.0, 2.0, 4.0])
  elseif t == :detail && length(P) <= 2
    a = at(P[1].at)
    b = length(P) == 2 ? at(P[2].at) : mouse
    if f.values[:shape] == "circle"
      Ink.circle(ctx, a, hypot(b[1] - a[1], b[2] - a[2]), colours.lit, 1.5)
    else
      outline_rect(ctx, (min(a[1], b[1]), min(a[2], b[2]), abs(b[1] - a[1]), abs(b[2] - a[2])), colours.lit)
    end
  elseif t == :breaks
    view = thing(s, P[1].view)
    view === nothing && return
    top, bottom = to[2] + view.box[2] * s.zoom - 6, to[2] + view.box[4] * s.zoom + 6
    left, right = to[1] + view.box[1] * s.zoom - 6, to[1] + view.box[3] * s.zoom + 6
    for p in vcat([x.at for x in P], isodd(length(P)) ? [s.mouse] : [])
      q = at(p)
      f.values[:lines] == "vertical" ? Ink.line(ctx, (q[1], top), (q[1], bottom), colours.lit, 1.5) : Ink.line(ctx, (left, q[2]), (right, q[2]), colours.lit, 1.5)
    end
  elseif t == :image && length(P) == 1
    a = at(P[1].at)
    outline_rect(ctx, (min(a[1], mouse[1]), min(a[2], mouse[2]), abs(mouse[1] - a[1]), abs(mouse[2] - a[2])), colours.lit)
  elseif t == :dimension
    f.preview === nothing || s.line !== nothing || dimension_preview!(ctx, s, f.preview, to, colours.lit)
  elseif t in (:projected, :auxiliary, :hole, :frame, :datum, :leader) && length(P) == 1
    Ink.line(ctx, at(P[1].at), mouse, colours.faint, 1.0; dash=[4.0, 4.0])
  end
  nothing
end
