# The button beside a table that lets it be wider than the page's text
#
# A table is as wide as the page's text. A line `%%wide%%` just above a table
# lets it take the room at each side of the text, as far as its columns need and
# the window has room: see `widened` and `grid`. The line is a comment, so it
# takes no room in the page, and a page of HTML leaves it out. While the mouse
# is over a table, a button beside the table's top right corner puts the line
# in, or takes it out again. The page doesn't scroll when it does.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/MiniFB.jl/skia" path=>skia_path move_to line_to
@use "github.com/jkroso/UI.jl" padding background border radius px Box Row width height GrowType Alignment SemanticUI ConcreteRect describe draw window_of focus ishovered cursor click_starts! click_ends! handled show_tooltip! hide_tooltip! redraw_in!
@use "../blocks/spreadsheet" moved
@use "../base" exports...
@use "../window/fill_view" fill_spot FillState zooming
@use "./slides_view" slideshow
@use "./page_layout" table_room sheet_page

export WideButton, wide_over, wide_table, toggle_wide!

"The button beside a table that lets it be wider than the page's text, or makes it as wide as the text again"
@def mutable struct WideButton <: SemanticUI
  first::Int = 0                              # the first line of the table that it's beside
  rect::NTuple{4,px} = (0px, 0px, 0px, 0px)   # where it was last drawn, to put its tooltip beside it
end

"""
Where the table of the item `it` is in the window in this frame: where the
last frame drew the page's text, moved as far as the page has scrolled since
"""
table_rect(e, it::Item) = begin
  g = it.content::Grid
  scrolled = something(state_of(e, FillState).laid_scroll, e.scroll.offset) - e.scroll.offset
  (left=e.origin[1] + item_room(e, it)[1] + g.left, top=e.origin[2] + scrolled + it.top + TABLE_GAP,
   width=sum(g.widths) + 1px * (length(g.widths) + 1), height=sum(g.heights) + 1px * (length(g.heights) + 1))
end

"""
True when the table of the item `it` has a button that lets it be wider than
the page's text: when it would be wider with the room beside the text, or when
it already may be. A spreadsheet and a table in a column have none.
"""
widens(e, it::Item) = begin
  g = it.content
  (g isa Grid && !isspread(g) && column_at(e, it.first) === nothing) || return false
  widened(e.buf, it.first) || grid(e, it.first, it.last, table_room(e)).left < 0px
end

"""
The item of the table that has the button beside it in this frame, and where
the button goes: the table under the mouse, or under the button, or between the
two. Nothing when the mouse is on no table that can be wider, or on a page that
you can't change.
"""
wide_table(e) = begin
  b = e.buf
  (b.view == :markdown && !readonly(b) && !caretless(b) && !sheet_page(b) && hosted(e) === nothing && slideshow(e) === nothing &&
   zooming(e) === nothing && full_block(e) === nothing && e.popup == :none) || return nothing
  win = window_of(e)
  (win === nothing || isempty(e.layout)) && return nothing
  x, y = convert(px, win.mouse[1]), convert(px, win.mouse[2])
  y < above_page(e) && return nothing
  for it in e.layout
    it.content isa Grid || continue
    r = table_rect(e, it)
    spot = fill_spot(e, r)
    min(r.left, spot[1]) <= x < max(r.left + r.width, spot[1] + FILL_SIDE) || continue
    min(r.top, spot[2]) <= y < max(r.top + r.height, spot[2] + FILL_SIDE) || continue
    return widens(e, it) ? (it, spot) : nothing
  end
  nothing
end

"The button beside the table under the mouse that lets it be wider than the page's text, placed in the window"
wide_over(e) = begin
  found = wide_table(e)
  found === nothing && return ()
  it, spot = found
  button = node!(() -> WideButton(), e, :wide_table)
  button.first = it.first
  (Row(width(grow=grow), height(grow=grow), Alignment.Start, padding(spot[2], 0px, 0px, spot[1]), button),)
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
  k = findfirst(it -> it.first == b.first && it.content isa Grid, e.layout)
  spot = k === nothing ? nothing : fill_spot(e, table_rect(e, e.layout[k]))
  (spot === nothing || abs(num(ui.left - spot[1])) + abs(num(ui.top - spot[2])) > 0.5) && redraw_in!(b, 0)
  nothing
end

"What a click on `b` does, for its tooltip"
wide_tip(b::WideButton) = widened(editor(b).buf, b.first) ? "Force the table to fit the page" : "Let the table expand"

onmouse(b::WideButton, ev::MouseMove) = (show_tooltip!(ev.window, tip_label(wide_tip(b)), b.rect..., placement=:bottom, gap=6px); handled)
onkey(b::WideButton, ev::KeyPress{Keys.mouse_left}) = (click_starts!(b, ev); handled)
onkey(b::WideButton, ev::KeyRelease{Keys.mouse_left}) = click_ends!(b, ev) do
  hide_tooltip!(ev.window)
  e = editor(b)
  b.first = toggle_wide!(e, b.first)
  focus(e)
end

"""
Put a line `%%wide%%` just above the table that starts on line `first`, or
take it out, as one change that ⌘Z undoes. The caret stays where it was in the
text, and the page doesn't scroll to it. Gives the line that the table starts
on after the change.
"""
toggle_wide!(e, first::Int) = begin
  b = e.buf
  caret, anchor = b.caret, b.anchor
  wide = widened(b, first)
  lo, hi, new = wide ? ((first - 1, 0), (first, 0), "") : ((first, 0), (first, 0), WIDE_MARK * "\n")
  v = b.version
  edit!(b, lo, hi, new)
  b.version == v && return first   # a page that can't change stays as it is
  b.caret, b.anchor = moved(caret, lo, hi, b.caret), moved(anchor, lo, hi, b.caret)
  redraw_in!(e, 0)
  wide ? first - 1 : first + 1
end
