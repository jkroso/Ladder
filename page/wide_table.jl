# The button beside a table that lets it be wider than the page's text
#
# A table is as wide as the page's text. A line `%%wide%%` just above a table
# lets it take the room at each side of the text, as far as its columns need and
# the window has room: see `widened` and `grid`. The line is a comment, so it
# takes no room in the page, and a page of HTML leaves it out. While the mouse
# is over a table, a button beside the table's top right corner puts the line
# in, or takes it out again. The page doesn't scroll when it does.
#
# A code block says the same on the line that opens it, as ```sheet wide does,
# and that's where the button writes it: see `toggle_wide!`. The line %%wide%%
# over a block still works, as pages have it from before blocks had settings.
#
# A part of the page that can fill the window, like a picture, a diagram, a
# model, a video, a sketch or a board, can be wider than the text in the same
# way: see `widen_part`. Its button is under the one that makes it fill the window.
#
# A filter block, a load block, a query block, a board and a chart have the setting
# and the button too, and the button is beside the block's top right corner, as
# a table's is: see `wide_live`. A filter's table is then as wide as its columns
# need, and a board's columns are each up to BOARD_COLUMN wide. A chart takes
# all the room that the window has.
#
# A sheet has the same setting and the same button. With the setting, its names go in
# the margin at the left of the text: see `sheetgrid`.
#
# So has a block whose lines the page shows as they're written: see
# page/wide_code.jl. Its button is beside the block's top right corner, under
# the one that makes the lines fill the window: see code/block_ladder.jl.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/MiniFB.jl/skia" path=>skia_path move_to line_to
@use "github.com/jkroso/UI.jl" padding background border radius px Box Row width height GrowType Alignment SemanticUI ConcreteRect describe draw window_of focus ishovered cursor click_starts! click_ends! handled show_tooltip! hide_tooltip! redraw_in! STLViewer WorldView VideoPlayer
@use "../blocks/spreadsheet" moved
@use "../markdown" WIDE_SETTING fence_lang fence_settings wide_above
@use "../base" exports...
@use "../window/fill_view" fill_spot FillState zooming Fillable wide_button ladder_block holds_middle
@use "../files/media_view" Picture
@use "../blocks/map_view" MapView
@use "../blocks/sketch_view" SketchView
@use "../blocks/canvas_view" CanvasView
@use "../blocks/takeoff_view" TakeoffView
@use "../blocks/sheet_view" SHEET_GAP
@use "./slides_view" slideshow
@use "../blocks/filter_view" filter_need
@use "../blocks/board_view" BoardView board_need
@use "../blocks/result_block" ResultBlock reloading_shown shows_bare
@use "../blocks/live_view" ValueTable
@use "../blocks/value_grid" table_need
@use "./page_layout" table_room sheet_page widest

export WideButton, wide_over, wide_table, toggle_wide!, wide_tip

"The button beside a table, or another part of the page, that lets it be wider than the page's text, or makes it as wide as the text again"
@def mutable struct WideButton <: SemanticUI
  first::Int = 0                              # the first line of the part that it's beside
  code::Bool = false                          # it's beside the lines of a block of code, and the block's ladder puts it in its place
  rect::NTuple{4,px} = (0px, 0px, 0px, 0px)   # where it was last drawn, to put its tooltip beside it
end

"""
True when `node`, a part that a block of the page shows, has the button beside
its top right corner, as a table has: a filter block, a load block, a query
block, a board or a chart. A part that can fill the window, like a schedule,
has its button under the one that does that: see `wide_button`.
"""
wide_live(node) = node isa Union{FilterView,BoardView,ChartView}

"The table that the `result` block `v` shows, like a DataFrame that its code came to, or nothing"
shown_table(v::ResultBlock) = v.ready && isempty(v.fault) && !reloading_shown(v) && v.node isa Shown && isempty(v.node.fault) && v.node.value isa ValueTable ? v.node.value : nothing

# A `result` block that shows a table has the button beside its corner, as a filter has. One that names a file
# has a button that goes to the file, and its button is under that one.
wide_live(v::ResultBlock) = isempty(v.file) && shown_table(v) !== nothing

# How wide each can be: a filter as wide as its table's columns need, and a board as wide as its columns are at most.
# A table that code gives is as wide as its columns need, and a video or a frame that code gives is as wide as its
# picture. So the block is in the middle of the text, with no empty room at the picture's right. A chart and a
# schedule take all the room, as `widest` says of any other part.
widest(v::FilterView, room) = min(room, filter_need(v))
widest(v::BoardView, room) = min(room, board_need(v))
widest(v::ResultBlock, room) = begin
  t = shown_table(v)
  t === nothing || return min(room, table_need(t))
  shows_bare(v) ? widest(v.node, room) : room
end

"True when the item `it` is a table, a sheet, or a block that has the button beside its top right corner"
has_wide_corner(it::Item) = it.content isa Union{Grid,Sheet} || it.content isa Live && wide_live(it.content.node)

"""
Where the table, the sheet or the block of the item `it` is in the window in
this frame: where the last frame drew the page's text, moved as far as the
page has scrolled since
"""
table_rect(e, it::Item) = begin
  scrolled = something(state_of(e, FillState).laid_scroll, e.scroll.offset) - e.scroll.offset
  if it.content isa Live
    # A block that's wider than the text sticks out as far at each side of it
    across, wide = item_room(e, it)
    return (left=e.origin[1] + across, top=e.origin[2] + scrolled + it.top + LIVE_GAP, width=wide, height=it.content.tall - 2LIVE_GAP)
  end
  if it.content isa Sheet
    # A sheet's results in the margin count, so the button is past them
    across, wide = item_room(e, it)
    return (left=e.origin[1] + across, top=e.origin[2] + scrolled + it.top + SHEET_GAP, width=wide + it.content.right, height=it.tall - 2SHEET_GAP)
  end
  g = it.content::Grid
  (left=e.origin[1] + item_room(e, it)[1] + g.left, top=e.origin[2] + scrolled + it.top + TABLE_GAP,
   width=sum(g.widths) + 1px * (length(g.widths) + 1), height=sum(g.heights) + 1px * (length(g.heights) + 1))
end

"""
True when the table or the other part of the item `it` has a button that lets
it be wider than the page's text: when it would be wider with the room beside
the text, or when it already may be. A filter's table would be wider when its
columns need more room than the text has. A sheet has one while the window has
room beside the text. A spreadsheet and a part in a column have none.
"""
widens(e, it::Item) = begin
  g = it.content
  column_at(e, it.first) === nothing || return false
  g isa Live && return widened(e.buf, it.first) || widest(g.node, table_room(e)) > e.width + 0.5px
  g isa Sheet && return widened(e.buf, it.first) || table_room(e) > e.width + 0.5px
  (g isa Grid && !isspread(g)) || return false
  widened(e.buf, it.first) || grid(e, it.first, it.last, table_room(e)).left < 0px
end

"True when a part of the page of `e` can have a button that lets it be wider than the text: not on a page that you can't change, nor in a part of another page or a slide"
# A page with no caret still has the button: Escape takes the caret away, and so does a click on a button of a block
wide_page(e) = (b = e.buf; b.view == :markdown && !readonly(b) && !b.fixed && !sheet_page(b) && hosted(e) === nothing && slideshow(e) === nothing)

"""
The item of the table, the sheet or the block that has the button beside it in
this frame, and where the button goes: the one under the mouse, or under the
button, or between the two, or whose ladder the mouse is over. Nothing when
the mouse is on none that can be wider, or on a page that you can't change.
See `has_wide_corner`.
"""
wide_table(e) = begin
  (wide_page(e) && zooming(e) === nothing && full_block(e) === nothing && e.popup == :none) || return nothing
  win = window_of(e)
  (win === nothing || isempty(e.layout)) && return nothing
  x, y = convert(px, win.mouse[1]), convert(px, win.mouse[2])
  y < above_page(e) && return nothing
  # The button stays while the mouse is over the block's ladder, which is under it, as on the tags of its levels at its right
  held = ladder_block(e, num(x), num(y))
  shown = isempty(e.shown) ? e.layout : view(e.layout, e.shown)
  for it in shown
    has_wide_corner(it) || continue
    r = table_rect(e, it)
    spot = fill_spot(e, r)
    if !holds_middle(held, r)
      min(r.left, spot[1]) <= x < max(r.left + r.width, spot[1] + FILL_SIDE) || continue
      min(r.top, spot[2]) <= y < max(r.top + r.height, spot[2] + FILL_SIDE) || continue
    end
    return widens(e, it) ? (it, spot) : nothing
  end
  nothing
end

"The button beside the table, the sheet or the block under the mouse that lets it be wider than the page's text, placed in the window"
wide_over(e) = begin
  found = wide_table(e)
  found === nothing && return ()
  it, spot = found
  button = node!(() -> WideButton(), e, :wide_table)
  button.first = it.first
  (Row(width(grow=grow), height(grow=grow), Alignment.Start, padding(spot[2], 0px, 0px, spot[1]), button),)
end

"""
The item of the page that shows `f`, a part that can fill the window, when
the part has a button that lets it be wider than the text, or nothing
"""
wide_item(e, f::Fillable) = begin
  wide_page(e) || return nothing
  n = f.parent
  while n isa SemanticUI && !(n isa Document) && !(n isa Editor)
    for it in e.layout
      it.content isa Live && it.content.node === n && return widens(e, it) ? it : nothing
    end
    n = getfield(n, :parent)
  end
  nothing
end

wide_button(f::Fillable) = begin
  it = wide_item(editor(f), f)
  it === nothing && return nothing
  f.wide === nothing && (f.wide = own!(f, WideButton()))
  f.wide.first = it.first
  f.wide
end

# It looks like the button that makes a picture fill the window. Its picture is drawn by `draw`.
describe(b::WideButton) =
  Box(width(FILL_SIDE), height(FILL_SIDE), radius(6px), name="Button",
      background(ishovered(b) ? colours.hover : colours.float), border(1px, :solid, colours.line))

cursor(::WideButton) = :hand

# The button is put in place before the frame's layout, from where the last frame drew the page's text. When
# its table is somewhere else now, as when a click made the table wider, the window draws again at once, and
# the button goes beside the table's new corner.
#
# Its picture shows how wide a click makes the table: a short upright line,
# with an arrow at each side of it. On a table that a click makes wider, the
# arrows point away from the line. On a table that a click makes as wide as the
# text again, they point at it. The tooltip says the same in words.
draw(ctx, size, ui::ConcreteRect, b::WideButton) = begin
  b.rect = (ui.left, ui.top, ui.width, ui.height)
  e = editor(b)
  x, y = ui.left + ui.width / 2, ui.top + ui.height / 2
  stroke(f) = skia_path(f, ctx, color=colours.dim, width=1.25px)
  stroke(p -> (move_to(p, (x, y - 6.5px)); line_to(p, (x, y + 6.5px))))
  # Each arrow runs between 2.75 px and 8 px from the line, with its head at the end that it points to
  apart = !widened(e.buf, b.first)
  for side in (-1, 1)
    near, far = x + side * 2.75px, x + side * 8px
    tip = apart ? far : near
    back = tip - side * (apart ? 2.75px : -2.75px)
    stroke(p -> (move_to(p, (near, y)); line_to(p, (far, y))))
    stroke(p -> (move_to(p, (back, y - 2.75px)); line_to(p, (tip, y)); line_to(p, (back, y + 2.75px))))
  end
  # Beside a part that can fill the window, it's in the column of that part's buttons, which goes where the part is.
  # Beside the lines of a block of code, it's over the block's ladder, which goes where the block is.
  (b.parent isa Fillable || b.code) && return
  k = findfirst(it -> it.first == b.first && has_wide_corner(it), e.layout)
  spot = k === nothing ? nothing : fill_spot(e, table_rect(e, e.layout[k]))
  (spot === nothing || abs(num(ui.left - spot[1])) + abs(num(ui.top - spot[2])) > 0.5) && redraw_in!(b, 0)
  nothing
end

"""
What the button beside `f`, a part that can fill the window, makes wider, in a
word or two, for its tooltip. A `view` block and a `result` block that name a
file say what they show.
"""
part_name(f::Fillable) = begin
  o = f.parent
  what = f.what[1] == :go && f.also !== nothing ? f.also : f.what
  kind, x = what[1], what[2]
  o isa Picture ? "picture" : o isa MapView ? "map" : o isa SketchView ? "sketch" : o isa CanvasView ? "canvas" : o isa TakeoffView ? "takeoff" :
  # Any other block that fills the window, like a schedule or a stress study, goes by the name of its kind
  kind == :block ? lowercase(in_latest(block_name, typeof(o))) :
  kind == :diagram ? "diagram" : kind == :pdf ? "page" : kind == :picture ? "picture" : kind == :drawn ? "shop drawing" :
  x isa STLViewer ? "model" : x isa WorldView ? "3D world" : x isa VideoPlayer ? "video" : "view"
end

"What the button beside the block `node` makes wider, in a word, for its tooltip"
live_name(node) = node isa BoardView ? "board" : node isa ChartView ? "chart" : "table"   # a filter's and a result's table too

"What a click on `b` does, for its tooltip"
wide_tip(b::WideButton) = begin
  e = editor(b)
  k = findfirst(it -> it.first == b.first, e.layout)
  x = k === nothing ? nothing : e.layout[k].content
  name = b.code ? "code" : b.parent isa Fillable ? part_name(b.parent) : x isa Sheet ? "sheet" : x isa Live ? live_name(x.node) : "table"
  widened(e.buf, b.first) ? "Force the $name to fit the page" : "Let the $name expand"
end

# Beside a part that can fill the window, and beside the lines of a block of code, the tooltip is at the right,
# so that it covers none of the other buttons
onmouse(b::WideButton, ev::MouseMove) =
  (show_tooltip!(ev.window, tip_label(wide_tip(b)), b.rect..., placement=b.parent isa Fillable || b.code ? :right : :bottom, gap=6px); handled)
onkey(b::WideButton, ev::KeyPress{Keys.mouse_left}) = (click_starts!(b, ev); handled)
onkey(b::WideButton, ev::KeyRelease{Keys.mouse_left}) = click_ends!(b, ev) do
  hide_tooltip!(ev.window)
  e = editor(b)
  b.first = toggle_wide!(e, b.first)
  focus(e)
end

"""
Let the part that starts on line `first` be wider than the page's text, or no
longer, as one change that ⌘Z undoes. A code block gets the setting `wide` after
its language, on the line that opens it. A table, a picture and a code block
that names no language get a line `%%wide%%` just above them. A block that has
the line from before loses it here. The caret stays where it was in the text,
and the page doesn't scroll to it. Gives the line that the part starts on
after the change.
"""
toggle_wide!(e, first::Int) = begin
  b = e.buf
  caret, anchor = b.caret, b.anchor
  on = picked(b) !== nothing && picked(b)[1] == first   # the caret is on the part as a whole, as after a click on the button
  text, above = b.lines[first], wide_above(b.lines, first)
  said = filter(s -> s[1] == WIDE_SETTING, fence_settings(text))
  at = first
  if above || !isempty(said)
    _, from, to = isempty(said) ? ("", 0, 0) : said[1]
    lo, hi, new = (first, from), (first, to), ""
    # The line above goes too, in the same change
    above && ((lo, new) = ((first - 1, 0), head(text, from)); at -= 1)
  elseif !isempty(fence_lang(text))
    lo = hi = (first, length(rstrip(text)))
    new = " " * WIDE_SETTING
  else
    lo = hi = (first, 0)
    new = WIDE_MARK * "\n"
    at += 1
  end
  v = b.version
  edit!(b, lo, hi, new)
  b.version == v && return first   # a page that can't change stays as it is
  b.caret, b.anchor = moved(caret, lo, hi, b.caret), moved(anchor, lo, hi, b.caret)
  # The caret stays on the part, and doesn't go onto the line %%wide%%
  on && (b.caret = b.anchor = (at, 0))
  redraw_in!(e, 0)
  at
end
