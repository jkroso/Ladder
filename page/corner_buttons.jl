# The buttons beside the top right corner of a block
#
# A block can have buttons of its own beside its top right corner, in the
# column where a picture has the button that makes it fill the window: see
# `corner_buttons` in blocks/blocks.jl. A contact block has one that adds a
# contact and one that adds a contact from the Contacts app. They show while
# the mouse is over the block, over the buttons, or between them, and while
# what one of them opened shows. A block that can be wider than the text has
# them under the button that makes it so: see page/wide_table.jl.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/UI.jl" padding px Box Row Column width height GrowType Alignment SemanticUI ConcreteRect describe draw window_of redraw_in!
@use "../base" exports...
@use "../window/fill_view" fill_spot zooming FILL_GAP
@use "./wide_table" wide_page table_rect has_wide_corner widens

export CornerColumn, corner_column, corner_over, column_spot, column_tall

"The column of buttons beside a block's top right corner, in the window's overlays"
@def mutable struct CornerColumn <: SemanticUI
  first::Int = 0                                # the first line of the block
  at::Tuple{px,px} = (0px, 0px)                 # where it was put for this frame
  buttons::Vector{Any} = Any[]
end

"How tall a column of `n` buttons is"
column_tall(n) = n * FILL_SIDE + (n - 1) * FILL_GAP

"Where the column of buttons of the block of the item `it` goes in this frame: beside its top right corner, under the button that lets it be wider when it has that one"
column_spot(e, it::Item) = begin
  left, top = fill_spot(e, table_rect(e, it))
  has_wide_corner(it) && widens(e, it) && (top += FILL_SIDE + FILL_GAP)
  (left, top)
end

"""
The item of the block that has its buttons beside it in this frame, where they
go, and the buttons: the block under the mouse, or under its buttons, or
between the two, or the block whose button has opened something that still
shows. Nothing when no such block has buttons, or on a page that you can't change.
"""
corner_column(e) = begin
  (wide_page(e) && zooming(e) === nothing && full_block(e) === nothing && e.popup == :none) || return nothing
  win = window_of(e)
  (win === nothing || isempty(e.layout)) && return nothing
  x, y = convert(px, win.mouse[1]), convert(px, win.mouse[2])
  above = y < above_page(e)
  shown = isempty(e.shown) ? e.layout : view(e.layout, e.shown)
  for it in shown
    it.content isa Live || continue
    buttons = collect(Any, corner_buttons(it.content.node))
    isempty(buttons) && continue
    left, top = column_spot(e, it)
    any(b -> b.on, buttons) && return (it, (left, top), buttons)
    above && continue
    r = table_rect(e, it)
    min(r.left, left) <= x < max(r.left + r.width, left + FILL_SIDE) || continue
    min(r.top, top) <= y < max(r.top + r.height, top + column_tall(length(buttons))) || continue
    return (it, (left, top), buttons)
  end
  nothing
end

"The buttons beside the top right corner of the block under the mouse, placed in the window"
corner_over(e) = begin
  found = corner_column(e)
  found === nothing && return ()
  it, (left, top), buttons = found
  c = node!(() -> CornerColumn(), e, :corner_column)
  c.first, c.at, c.buttons = it.first, (left, top), buttons
  (Row(width(grow=grow), height(grow=grow), Alignment.Start, padding(top, 0px, 0px, left), c),)
end

describe(c::CornerColumn) = Column(Alignment.Start, child_gap=FILL_GAP, c.buttons...)

# The column is put in place before the frame's layout, from where the last frame drew the page's text. When
# its block is somewhere else now, as when a block above it grew, the window draws again at once, and the
# column goes beside the block's new corner.
draw(ctx, size, ui::ConcreteRect, c::CornerColumn) = begin
  e = editor(c)
  k = findfirst(it -> it.first == c.first && it.content isa Live, e.layout)
  spot = k === nothing ? nothing : column_spot(e, e.layout[k])
  (spot === nothing || abs(num(ui.left - spot[1])) + abs(num(ui.top - spot[2])) > 0.5) && redraw_in!(c, 0)
  nothing
end
