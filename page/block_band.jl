# Blocks that a drag in the margin selects: the box that the drag draws, and the colour of the blocks that it touches

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" px ConcreteRect GeometricUI rect redraw_in! window_of
@use "../markdown" front_matter
@use "../blocks/columns" => Columns
@use "../base" exports...
@use "../blocks/columns_view" item_under column_groups
@use "./slides_view" slideshow

export PageBand, page_band, takes_band, start_band!, band_move!, end_band!, stop_band!, band_box, band_lines,
       block_places, fill_blocks, draw_band, moves_blocks, BLOCK_OUT, on_text

# --- blocks that a drag in the margin selects ---------------------------------------------------
#
# Press the mouse button in the margin of a page, beside its text or under
# it, and drag. The drag draws a box, and each block that the box touches is
# selected as a whole block: a paragraph, a heading, a whole list, a table, a
# block of code, a board. Each has the colour of selected text behind it. The
# blocks between the first and the last that the box touches are selected
# too, so the selection is one run of the page's lines. Let go, and the blocks
# stay selected.
#
# The selection is the page's own selection, from the start of the first
# block to the end of the last: see `block_selection` in buffer.jl. So ⌘C
# copies the blocks and ⌘V puts them somewhere else. ⌘X and ⌫ take them away,
# with one of the two empty lines that they would leave together. A click, an
# arrow key or Esc ends the selection. No block shows its markup while it's
# selected like this, and the page has no caret.
#
# The first of the blocks has a handle of six dots beside it, in the margin.
# Drag the handle, and all of the blocks move to the gap that the blue line
# shows: see "move a block by its handle" in code_thing.jl. A drag of one
# block can make columns too. A drag of several can't.
#
# A block that the caret is on as a whole, like a picture that you clicked,
# has the same handle. The block under the mouse has none.
#
# A click in the margin with no drag does what it did before: the caret goes
# to the nearest place in the text. The front matter and a `columns` block
# are never selected this way. A page that shows as slides, a page that you
# can't change and a file of code have no such drag.

"How far the colour behind a selected block goes past the block at each side, in px"
const BLOCK_OUT = 8.0

"How far the mouse moves from where its button went down, in px, before the drag draws a box"
const BAND_START = 4.0

"""
A drag in the margin of a window's page. `from` is where the button went
down, across and down from the top left of the page's text, so the place
stays with the text when the page scrolls. It's nothing while there's no such
drag. `drawn` is true once the mouse has moved far enough to draw the box.
`scrolled` is how far the page was scrolled when the blocks were last chosen.
`handle` is where the handle of the selected blocks was drawn in the last
frame, or nothing when they have none.
"""
@def mutable struct PageBand
  from::Any = nothing
  drawn::Bool = false
  scrolled::Any = nothing
  handle::Any = nothing
end

page_band(e) = state_of(e, PageBand)

"True when a drag in the margin of the page of `e` selects blocks: in a page of Markdown that shows as rich text, and not as slides or as one of its parts"
takes_band(e) = (b = e.buf; b.view == :markdown && rich(b) && !b.fixed && !isempty(e.layout) && slideshow(e) === nothing && lowered(e) === nothing)

"True when `pos`, a place in the window, is on the text of the page of `e`, or on a table or another part that's wider than the text"
on_text(e, pos) = begin
  r = rect(node!(Document, e, :document))
  r === nothing && return true
  x, y = pos
  # The box of the text takes in the room at its sides for the parts that are wider than the text: see `spill`
  r.left + e.spill <= x <= r.left + r.width - e.spill && r.top <= y <= r.top + r.height && return true
  # A table that's wider than the page's text sticks out at each side of it: see `cursor(::Page)`. So does a part like a model.
  dx, dy = x - e.origin[1], y - e.origin[2]
  it = e.layout[item_under(e, dx, dy)]
  it.top <= dy < it.top + it.tall || return false
  # A sheet whose names are in the margin sticks out at the text's left, and its results at the right
  it.content isa Sheet && return it.content.left <= dx < e.width + it.content.right
  # And so does a block of code that's wider than the text
  code = it.content isa Flow ? wide_code_at(e, it.first) : nothing
  left = it.content isa Union{Grid,Live} ? min(it.content.left, 0px) : code === nothing ? 0px : code.left
  left < 0px && left <= dx < e.width - left
end

"""
Note a press of the mouse button at `pos` in the window of `e`, when a drag
from there would select blocks: with no key held, in the margin of a page
that `takes_band`. It's true when it did.
"""
start_band!(e, pos) = begin
  s = page_band(e)
  s.from, s.drawn = nothing, false
  (takes_band(e) && unmodified(e) && !on_text(e, pos)) || return false
  s.from = (num(pos[1] - e.origin[1]), num(pos[2] - e.origin[2]))
  true
end

"The box that the drag in the margin of the page of `e` draws, with the mouse at `pos`: its left, top, right and bottom in the window"
band_box(e, pos) = begin
  s = page_band(e)
  x, y = num(e.origin[1]) + s.from[1], num(e.origin[2]) + s.from[2]
  (min(x, num(pos[1])), min(y, num(pos[2])), max(x, num(pos[1])), max(y, num(pos[2])))
end

"""
The first and last line of the blocks of the page of `e` that the box
`(l, t, r, b)` of the window touches, with the blocks between them, or
nothing when it touches none. The front matter and a `columns` block don't
count. When the box takes in every column of a group, the lines have the
group's `columns` block too, so that the group moves as it is.
"""
band_lines(e, (l, t, r, b)) = begin
  buf = e.buf
  ks, matter = kinds(buf), front_matter(buf.lines)
  s = z = 0
  for p in shown_parts(e)
    (p isa Block && p.first > matter && !Columns.opens(ks[p.first])) || continue
    q = try rect(p) catch; nothing end
    q === nothing && continue
    (num(q.left) - BLOCK_OUT < r && num(q.left + q.width) + BLOCK_OUT > l && num(q.top) < b && num(q.top + q.height) > t) || continue
    s = s == 0 ? p.first : min(s, p.first)
    z = max(z, p.last)
  end
  s == 0 && return nothing
  for g in column_groups(e)
    isempty(g.spans) && continue
    s <= first(first(g.spans)) && last(last(g.spans)) <= z && (s = min(s, g.first))
  end
  (s, z)
end

"Select the blocks that the box of the drag in the margin touches, with the mouse at `pos`. A box that touches none leaves nothing selected."
choose_blocks!(e, pos) = begin
  s, b = page_band(e), e.buf
  lines = band_lines(e, band_box(e, pos))
  s.scrolled = e.scroll.offset
  if lines === nothing
    block_selection(b) === nothing || (b.anchor = b.caret)
  elseif block_selection(b) != lines
    select_blocks!(b, lines...)
  end
  b.reading = false
  redraw_in!(e, 0)
  nothing
end

"""
The mouse moved to `pos` in the window of `e`. While a drag in the margin is
on, the blocks that its box touches are selected. It's true when the move was
that drag's, so that the page selects no text with it.
"""
band_move!(e, pos) = begin
  s = page_band(e)
  s.from === nothing && return false
  held(e, Keys.mouse_left) || return true   # the button is up, and the release comes next
  at = (num(pos[1] - e.origin[1]), num(pos[2] - e.origin[2]))
  s.drawn || hypot(at[1] - s.from[1], at[2] - s.from[2]) > BAND_START || return true
  s.drawn = true
  choose_blocks!(e, pos)
  true
end

"End the drag in the margin of the page of `e`. The blocks that it selected stay selected. It's true when the drag drew a box."
end_band!(e) = begin
  s = page_band(e)
  drew = s.drawn
  s.from, s.drawn, s.scrolled = nothing, false, nothing
  drew && redraw_in!(e, 0)
  drew
end

"""
Stop the drag in the margin of the page of `e`, as Esc does. The mouse then
selects nothing until its button goes down again: no blocks, and no text.
"""
stop_band!(e) = begin
  page_band(e).from === nothing || (e.clicked = (e.clicked[1], e.clicked[2], 0))
  end_band!(e)
end

"""
True when the blocks that are selected as whole blocks in the page of `e` can
move: the page is one that you can change. They then have a handle.
"""
moves_blocks(e) = block_selection(e.buf) !== nothing && takes_band(e) && !readonly(e.buf)

"""
Where each block of the page that starts on lines `s` to `t` is in this
frame, under `ui`, the place of the page's text or of a part of it. A block
in a column of the page is inside the place of its column.
"""
block_places(ui, s::Int, t::Int, out=ConcreteRect[]) = begin
  for c in ui.children
    c isa ConcreteRect || continue
    node = c.from isa GeometricUI ? c.from.from : nothing
    node isa Block ? (s <= node.first <= t && push!(out, c)) : block_places(c, s, t, out)
  end
  out
end

"""
Fill the room of each block of the page of `e` that's selected as a whole
block with `colour`, the colour of selected text. The page's text is at `ui`. Each
block has its own box, with a little room between two of them. It's true when
blocks are selected like this, so the page draws no other selection.
"""
fill_blocks(ctx, e, ui, colour=colours.select) = begin
  lines = block_selection(e.buf)
  lines === nothing && return false
  for c in block_places(ui, lines...)
    tall = num(c.height)
    tall > 3 && round_box(ctx, num(c.left) - BLOCK_OUT, num(c.top) + 1, num(c.width) + 2BLOCK_OUT, tall - 2, 6.0; fill=colour)
  end
  true
end

"""
Draw the box of the drag in the margin of the page of `e`, as the box that
selects rows in a folder's table. A drag whose button came up where the
window didn't hear it ends here. When the page scrolled under a mouse that
stayed where it was, the box touches other blocks, so they're selected.
"""
draw_band(ctx, e) = begin
  s = page_band(e)
  s.from === nothing && return nothing
  w = window_of(e)
  (w === nothing || !(Keys.mouse_left in w.keys)) && return (end_band!(e); nothing)
  s.drawn || return nothing
  s.scrolled == e.scroll.offset || choose_blocks!(e, w.mouse)
  l, t, r, b = band_box(e, w.mouse)
  round_box(ctx, l + 0.5, t + 0.5, max(1.0, r - l - 1), max(1.0, b - t - 1), 2.0; fill=colours.select, line=tint(colours.accent, 0.6), wide=1.0)
  nothing
end
