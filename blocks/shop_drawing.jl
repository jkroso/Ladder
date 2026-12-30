# The view of a `shopdrawing` block: a 2D shop drawing of a SolidCraft design
#
# A code block in the language `shopdrawing` shows a sheet of a SolidCraft
# design's drawing in the document: the views of the part with their
# dimensions, the border and the title block, as a workshop gets them. Its
# first line names the design:
#
#     ```shopdrawing
#     bracket.sc
#     ```
#
# The name is of a file beside the document, or a path like ~/Parts/bracket.sc.
# SolidCraft draws the sheet from the design as it is now, so the drawing
# follows the design: when the file changes, the sheet is drawn again. Ladder
# draws the sheet's lines itself, in the colour of the page's text, so they're
# sharp at any size.
#
# A design with no drawing of its own shows SolidCraft's standard views of
# it: front, top, right and a pictorial view, on an A3 sheet. Make a drawing
# in SolidCraft to choose the views and to add dimensions.
#
# Lines under the name choose what shows:
#
#   - `sheet: Sheet 2`, or `sheet: 2`, shows another sheet than the first.
#   - `view: Front` shows only that view of the sheet, with its dimensions
#     and without the border and the title block, so it's bigger in the page.
#     `view: Front, Detail of Front` shows two. A view's name is what
#     SolidCraft calls it in the drawing's list of views.
#   - `drawing: Welds` chooses one of a design's drawings by its name, when
#     the design has more than one.
#
# The design takes the page's numbers, as a design in a `view` block does: a
# parameter of the design that has the name of a sum on the page gets the
# sum's value, and the dimensions say what the part then measures. The file
# keeps its own values.
#
# While the mouse is over the block, buttons show beside its top right
# corner. The first makes the sheet fill the window, where a pinch, or a
# scroll with ⌘ held, makes it bigger and a drag moves it. The second goes to
# the design's file at its drawing, with the same sheet in the whole window:
# the tag 3D in the ladder shows the design in SolidCraft's editor. The
# third lets the block be wider than the page's text.

@use "github.com/jkroso/Prospects.jl" @def
@use Skia
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border px Box Stack Column Row Text width height GrowType Alignment radius ConcreteRect SemanticUI describe draw rect handled cursor redraw_in! Pinch onpinch window_of
@use "../cad/drawing" => Drawings
@use "../cad/design" => Models
@use "../html" escape
@use "../base" exports...
@use "../window/fill_view" exports...
@use "./live_view" exports...
@use "./view_block" exports...
@use "../files/file_view" top_way!
@use "../window/showed_before" in_tab!
@use "../files/long_file" file_about sheet_size_key!
@use "../cad/design_view" drawing_page design_part
@use "../cad/view" => Designs
@use "../cad/sheet_editor" => SheetEditor
@use "../page/printing" print_panel! print_drawing!
@use "github.com/jkroso/UI.jl/Interface/objc" libobjc cls sel msg nsstring jstring with_pool

export SHOPDRAWING, ShopDrawingView, SheetArea, drawing_sheet, drawing_part, drawing_html, SheetsShown

const SHOPDRAWING = "shopdrawing"

push!(BLOCK_ICONS, "rulers")

"A sheet of a SolidCraft design's drawing, in the page"
@def mutable struct ShopDrawingView <: SemanticUI
  n::Int = 0                               # its place among the page's `shopdrawing` blocks
  first::Int = 0                           # the lines of its block, when the page was last laid out
  last::Int = 0
  lines::Any = nothing                     # the lines that it was last read from
  parts::Dict{Any,Any} = Dict{Any,Any}()
  target::String = ""                      # the whole path of the design that its first line names, or ""
  drawing::String = ""                     # what its line `drawing:` says: one of the design's drawings, by its name
  sheet::String = ""                       # what its line `sheet:` says: a sheet's name, or its place
  views::Vector{String} = String[]         # what its line `view:` says: the names of the views that show, or none for the whole sheet
  job::Any = nothing                       # the sheet that SolidCraft is asked for now, a `Drawings.Job`, or nothing
  made::Any = nothing                      # the `Drawings.Job` whose sheet shows, or which says why none does
  asked::Any = nothing                     # what the last sheet was asked for: see `wanted`
  note::String = ""                        # why the sheet that shows isn't what the block asks for now, or ""
  shot::Any = nothing                      # the picture of the sheet that the page draws: what it's of, Skia's picture, and the process that made it
end

"The part of a ShopDrawingView that the sheet is drawn in"
@def mutable struct SheetArea <: SemanticUI
  of::Any = nothing
end

"A line of a `shopdrawing` block that chooses what shows, like `sheet: 2`: its name and what it says, or nothing"
drawing_option(line) = begin
  m = match(r"^\s*(drawing|sheet|views?)\s*:\s*(.*?)\s*$"i, line)
  m === nothing ? nothing : (lowercase(m[1]), String(m[2]))
end

reread!(v::ShopDrawingView, lines) = begin
  lines == v.lines && return v
  v.lines = lines
  e = editor(v)
  named = String[l for l in lines if drawing_option(l) === nothing]
  v.target = view_target(e, named)
  v.drawing, v.sheet = "", ""
  v.views = String[]
  for l in lines
    o = drawing_option(l)
    o === nothing && continue
    o[1] == "drawing" ? (v.drawing = o[2]) : o[1] == "sheet" ? (v.sheet = o[2]) :
      (v.views = String[strip(n) for n in split(o[2], ',') if !isempty(strip(n))])
  end
  v
end

"The parameters that the design of `v` names in its file, read again only when the file has changed"
design_params(v::ShopDrawingView) = begin
  at = isfile(v.target) ? mtime(v.target) : 0.0
  had = get(v.parts, :params, nothing)
  had !== nothing && had[1] == (v.target, at) && return had[2]
  list = Models.file_params(v.target)
  v.parts[:params] = ((v.target, at), list)
  list
end

"""
What the sheet of `v` is asked for: the design's file and when it last
changed, the drawing and the sheet that the block's lines name, and the values
that the page's numbers give the design's parameters. A sheet is drawn again
when any of them changes.
"""
wanted(v::ShopDrawingView, e) = begin
  # The design's own page gives it no numbers
  sums = e.buf.path == v.target ? nothing : design_sums(e, v.target)
  given = sums === nothing || isempty(sums) ? Dict{String,String}() : Models.changes(design_params(v), sums)
  (v.target, mtime(v.target), v.drawing, v.sheet, given)
end

"""
Keep the sheet of `v` as its block and its design are now. SolidCraft's
program draws one sheet at a time, and the sheet that shows stays until the
next has come. A sheet that can't be drawn leaves the last one, with a note.
"""
keep_up!(v::ShopDrawingView, e) = begin
  j = v.job
  if j !== nothing
    Drawings.tick!(j)
    if j.done
      v.job = nothing
      if j.sheet === nothing && sheet_of(v) !== nothing
        v.note = j.problem
      else
        drop_sheet!(v)
        v.made, v.note = j, ""
      end
      redraw_in!(v, 0)
    end
  end
  if v.job === nothing
    want = wanted(v, e)
    if want != v.asked
      v.asked = want
      v.job = Drawings.start(v.target; drawing=v.drawing, sheet=v.sheet, changes=want[5])
    end
  end
  v.job === nothing || redraw_in!(v, 0.03)
  v
end

block_tick!(v::ShopDrawingView) = begin
  j = v.job
  j === nothing && return v
  Drawings.tick!(j)
  if j.done
    v.job = nothing
    if j.sheet === nothing && sheet_of(v) !== nothing
      v.note = j.problem
    else
      drop_sheet!(v)
      v.made, v.note = j, ""
    end
    redraw_in!(editor(v), 0)
  else
    redraw_in!(editor(v), 0.03)
  end
  v
end

"The sheet that `v` shows, or nothing"
sheet_of(v::ShopDrawingView) = v.made === nothing ? nothing : v.made.sheet
drawing_sheet(v::ShopDrawingView) = sheet_of(v)

"Give back what Skia keeps of the sheet that `v` shows, and of its picture"
drop_sheet!(v::ShopDrawingView) = begin
  drop_shot!(v)
  delete!(v.parts, :part)
  v.made === nothing || Drawings.free!(v.made.sheet)
  v
end

drop_shot!(v::ShopDrawingView) = begin
  s = v.shot
  v.shot = nothing
  # A picture that another process made, like the build of the app, was never this one's
  s === nothing || s[2] == C_NULL || s[3] != getpid() || Skia.sk_image_unref(Ptr{Skia.sk_image_t}(s[2]))
  v
end

block_close!(v::ShopDrawingView) = begin
  v.job === nothing || Drawings.close!(v.job)
  v.job = nothing
  drop_sheet!(v)
  v.made = v.asked = nothing
  empty!(v.parts)
  nothing
end

"""
What `v` shows of its sheet: all of it, or the views that its line `view:`
names, with what's measured on them. With a name that the sheet has no view
for, it's the whole sheet, and `v.parts[:unknown]` has the names.
"""
drawing_part(v::ShopDrawingView) = begin
  j = v.made
  s = j.sheet
  had = get(v.parts, :part, nothing)
  had !== nothing && had[1] === s && had[2] == v.views && return had[3]
  p, unknown = Drawings.whole(s), String[]
  if !isempty(v.views)
    found = Drawings.views_named(j, v.views)
    unknown = String[n for n in v.views if !any(f -> lowercase(f.name) == lowercase(n), found)]
    cut = isempty(found) || !isempty(unknown) ? nothing : Drawings.part(s, found, j.views)
    cut === nothing || (p = cut)
  end
  v.parts[:unknown] = unknown
  v.parts[:part] = (s, copy(v.views), p)
  p
end

const PAPER_PX = 96 / 25.4   # px to a mm of paper, at the paper's own size
const MOST_PART = 1.25       # the biggest that a view alone is drawn in the page: this many times its size on paper, so its numbers are about as big as the page's text

"A quiet line of words under a sheet"
sheet_note(words) = Box(width(grow=grow), padding(6px, 2px), Text(words, size=12px, family=SANS, color=colours.dim))

describe(v::ShopDrawingView) = begin
  e = editor(v)
  isempty(v.target) &&
    return Column(block_look()..., name="Shop Drawing", block_note("Write the name of a SolidCraft design in this block, like bracket.sc"))
  (has_scheme(v.target) || !(lowercase(splitext(v.target)[2]) in DESIGNS)) &&
    return Column(block_look()..., name="Shop Drawing", block_note("A shop drawing is of a SolidCraft design: a file like bracket.sc"))
  isfile(v.target) || return Column(block_look()..., name="Shop Drawing", block_note("$(basename(v.target)) isn't there"))
  keep_up!(v, e)
  if sheet_of(v) === nothing
    words = v.made === nothing ? "SolidCraft is drawing $(basename(v.target))…" : v.made.problem
    # A whole sheet is as tall as most are, so that the page moves little when it has come
    still = v.made === nothing && isempty(v.views) ? (height(px(round(num(e.width) / sqrt(2)))),) : ()
    return Column(block_look()..., still..., justify=Alignment.Center, name="Shop Drawing", block_note(words, centred=v.made === nothing))
  end
  p = drawing_part(v)
  wide = isempty(v.views) ? num(e.width) : min(num(e.width), p.box[3] * PAPER_PX * MOST_PART * Float64(e.zoom))
  high = wide * p.box[4] / p.box[3]
  area = part!(() -> SheetArea(of=v), v, :area)
  unknown = get(v.parts, :unknown, String[])
  notes = Any[]
  isempty(unknown) || push!(notes, sheet_note("The sheet has no view called $(join(unknown, ", ", " or ")). It has $(Drawings.listed([w.name for w in v.made.views]))."))
  isempty(v.note) || push!(notes, sheet_note(v.note))
  isempty(v.made.said) || push!(notes, sheet_note(v.made.said))
  content = Column(width(grow=grow), Alignment.Center, name="Shop Drawing", Box(width(px(round(wide))), height(px(round(high))), area), notes...)
  f = fillable(v, (:go, v.target), content, wide=:grow)
  f.also = (:drawn, v)
  Box(width(grow=grow), Alignment.Start, f)
end

describe(::SheetArea) = Box(width(grow=grow), height(grow=grow))

"How many pixels of the screen a picture of a sheet is at most along its longer side. A bigger one is drawn line by line."
const MOST_SHOT = 6000

# The page draws a picture of the sheet, which it makes again only when the sheet, its size or the colour of the text
# changes. A sheet has thousands of lines, so drawing them in each frame would make the page slow to scroll.
draw(ctx, size, ui::ConcreteRect, a::SheetArea) = begin
  v = a.of
  s = sheet_of(v)
  s === nothing && return nothing
  p = drawing_part(v)
  to = (num(ui.left), num(ui.top), num(ui.width), num(ui.height))
  d = Drawings.density(ctx)
  W, H = round(Int, to[3] * d), round(Int, to[4] * d)
  (W < 1 || H < 1) && return nothing
  max(W, H) > MOST_SHOT && return Drawings.paint!(ctx, s, to, colours.ink, p)
  of = (objectid(s), p.box, p.groups, W, H, colours.ink)
  shot = v.shot
  if shot === nothing || shot[1] != of || shot[3] != getpid()
    drop_shot!(v)
    shot = v.shot = (of, Drawings.picture(s, p, W, H, colours.ink), getpid())
  end
  shot[2] == C_NULL ? Drawings.paint!(ctx, s, to, colours.ink, p) : paint_picture(ctx, Ptr{Skia.sk_image_t}(shot[2]), (0, 0, W, H), to)
  nothing
end

# The sheet fills the window as something that draws itself: see `drawn_size` in window/fill_view.jl. There it's
# drawn line by line at each size, so it's sharp however big it is.
drawn_size(v::ShopDrawingView) = begin
  sheet_of(v) === nothing && return nothing
  p = drawing_part(v)
  (p.box[3] * PAPER_PX, p.box[4] * PAPER_PX)
end

draw_at(ctx, v::ShopDrawingView, x, y, zoom) = begin
  s = sheet_of(v)
  s === nothing && return nothing
  p = drawing_part(v)
  Drawings.paint!(ctx, s, (x, y, p.box[3] * PAPER_PX * zoom, p.box[4] * PAPER_PX * zoom), colours.ink, p)
end

# A pinch outwards on the sheet makes it fill the window, as one on a picture does
onpinch(v::ShopDrawingView, ev::Pinch) = begin
  (ev.scale > 1 && sheet_of(v) !== nothing) || return nothing
  r = rect(part!(() -> SheetArea(of=v), v, :area))
  x, y = num(ev.window.mouse[1]), num(ev.window.mouse[2])
  (r !== nothing && num(r.left) <= x < num(r.left + r.width) && num(r.top) <= y < num(r.top + r.height)) || return nothing
  fill_window!(editor(v), (:drawn, v), v)
end

own_button(::ShopDrawingView) = true
cursor(::ShopDrawingView) = :arrow

# The block's second button goes to the design's file at its drawing, with the sheet that the block shows, in the page's tab, as a link does. ⌘⌥← comes back.
go_view!(v::ShopDrawingView) = begin
  isfile(v.target) || return handled
  e = top_editor(editor(v))
  top_way!(e, :drawing, v.target)
  state_of(e, SheetsShown).of[v.target] = (v.drawing, v.sheet)
  in_tab!(() -> show_path!(e, v.target), e)
  handled
end

go_tip(::ShopDrawingView, target) = "Go to the drawing in " * view_name(target)

# --- the page of a design at its drawing -------------------------------------------------------
#
# A design's file holds its drawings as well as the design. Its page shows
# the design in SolidCraft's editor, or its drawing in the same editor, which
# edits the drawing as SolidCraft's Drawing workspace does: see
# cad/sheet_editor.jl. They're the tags Model and Drawing of the file's
# highest level in the ladder.

"What a window keeps of the drawing and the sheet that the page of each design shows next: what the `shopdrawing` block that last went there named"
@def mutable struct SheetsShown
  of::Dict{String,Tuple{String,String}} = Dict{String,Tuple{String,String}}()
end

"""
What covers the page of the design at `path` at its drawing: the design's
editor, showing its drawing. It opens at the sheet that the `shopdrawing`
block that went there named, or the first sheet of the design's first
drawing.
"""
drawing_page(e, path) = begin
  v = design_part(e, path)
  v.sheet = true
  wanted = pop!(state_of(e, SheetsShown).of, path, nothing)
  wanted === nothing || SheetEditor.want!(v, wanted...)
  v
end

# The Source design line of the drawing's browser goes to the tag 3D of the file's ladder
SheetEditor.show_model!(v::Designs.DesignView) = (top_way!(editor(v), :model, v.path); v.sheet = false; v)

# The keys that change the size of a picture change the sheet's
sheet_size_key!(e, command::Symbol) = begin
  v = get(e.nodes, (:design, e.buf.path), nothing)
  v isa Designs.DesignView && v.sheet ? SheetEditor.size_key!(v, command) : nothing
end

"Ask which file to put on the sheet, with the Mac's own panel: its path, or nothing"
SheetEditor.choose_file(v::Designs.DesignView, kinds) = begin
  w = window_of(v)
  (Sys.isapple() && w !== nothing && isopen(w)) || return nothing
  path = with_pool() do
    panel = msg(cls("NSOpenPanel"), "openPanel")
    msg(panel, "setDirectoryURL:", msg(cls("NSURL"), "fileURLWithPath:", nsstring(dirname(v.path))))
    # 1 is the panel's Open button
    ccall((:objc_msgSend, libobjc), Int, (Ptr{Cvoid}, Ptr{Cvoid}), panel, sel("runModal")) == 1 || return nothing
    jstring(msg(msg(panel, "URL"), "path"))
  end
  # The panel took the mouse, so the window never heard its button come up
  Keys.mouse_left in w.keys && (w.keys ⊻= Keys.mouse_left)
  path === nothing || lowercase(lstrip(splitext(path)[2], '.')) in kinds ? path : nothing
end

"Ask where to write a file called `name`, with the Mac's own panel: its path, or nothing"
SheetEditor.choose_save(v::Designs.DesignView, name) = begin
  w = window_of(v)
  (Sys.isapple() && w !== nothing && isopen(w)) || return nothing
  path = with_pool() do
    panel = msg(cls("NSSavePanel"), "savePanel")
    msg(panel, "setNameFieldStringValue:", nsstring(name))
    msg(panel, "setDirectoryURL:", msg(cls("NSURL"), "fileURLWithPath:", nsstring(dirname(v.path))))
    # 1 is the panel's Save button
    ccall((:objc_msgSend, libobjc), Int, (Ptr{Cvoid}, Ptr{Cvoid}), panel, sel("runModal")) == 1 || return nothing
    jstring(msg(msg(panel, "URL"), "path"))
  end
  Keys.mouse_left in w.keys && (w.keys ⊻= Keys.mouse_left)
  path
end

SheetEditor.print_sheets!(v::Designs.DesignView, window, bytes, title) = print_panel!(editor(v), window, bytes, title)

# The command Print, in the palette, prints the drawing that shows as the Print button of its toolbar does: every sheet
print_drawing!(e, w) = begin
  v = get(e.nodes, (:design, e.buf.path), nothing)
  v isa Designs.DesignView && v.sheet && SheetEditor.print!(v, SheetEditor.sheets(v), w)
  nothing
end

"The `shopdrawing` block as HTML: its sheet as SVG, drawn in the colour of the text round it, or a link to the design"
drawing_html(e, v::ShopDrawingView) = begin
  s = sheet_of(v)
  if s === nothing
    isempty(v.target) && return nothing
    name = escape(basename(v.target))
    return "<p><a href=\"$name\">$name</a></p>"
  end
  p = drawing_part(v)
  # A view alone is no wider than it is in the page
  most = isempty(v.views) ? "" : "max-width:$(round(Int, p.box[3] * PAPER_PX * MOST_PART))px;"
  "<div class=\"ladder-widget\" style=\"$(most)margin:0 auto\">" * Drawings.svg(s, p) * "</div>"
end

BLOCKS[SHOPDRAWING] = ShopDrawingView
block_name(::Type{ShopDrawingView}) = "Shop Drawing"
block_icon(::Type{ShopDrawingView}) = "rulers"
block_insert(::Type{ShopDrawingView}) = ("Shop Drawing", ["```$SHOPDRAWING", "", "```"], (2, 0))
block_html(e, v::ShopDrawingView) = drawing_html(e, v)
# While the window shows what changed since the last commit, the block is marked when its design has a change
block_file(v::ShopDrawingView) = v.target

# SolidCraft takes seconds to make a sheet, so the block sleeps behind a picture of it when its page opens: see blocks/sleep.jl
block_costly(::ShopDrawingView) = true
block_ready(v::ShopDrawingView) = v.job === nothing && v.made !== nothing
block_loading(v::ShopDrawingView) = v.job !== nothing

"The names of the design's parameters, as their own and in small letters: a sum by one of them wakes the block. They're read again when the file changes."
block_reads(v::ShopDrawingView) = begin
  isfile(v.target) || return String[]
  at = mtime(v.target)
  had = get(v.parts, :param_names, nothing)
  had !== nothing && had[1] == v.target && had[2] == at && return had[3]
  names = try unique!(String[x for p in Models.file_params(v.target) for x in (p.name, lowercase(p.name))]) catch; String[] end
  v.parts[:param_names] = (v.target, at, names)
  names
end
