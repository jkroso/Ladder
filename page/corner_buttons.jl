# The buttons beside the top right corner of a block
#
# A block can have buttons of its own beside its top right corner, in the
# column where a picture has the button that makes it fill the window: see
# `corner_buttons` in blocks/blocks.jl. A contact block has one that adds a
# contact and one that adds a contact from the Contacts app. They show while
# the mouse is over the block, over the buttons, between them, or over the
# block's ladder, which is under them, and while
# what one of them opened shows. A block that can be wider than the text has
# them under the button that makes it so: see page/wide_table.jl.
#
# A block that shows a part that can fill the window, like a video, has one
# column: the buttons of that part, and the block's own under them. The
# column is beside that part's top right corner, and it shows while the mouse
# is over any of the block. See `top_fill`.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/UI.jl" padding px Box Row Column width height GrowType Alignment SemanticUI ConcreteRect describe draw window_of redraw_in!
@use "../base" exports...
@use "../window/fill_view" fill_spot zooming FILL_GAP Fillable fills fill_rect button_above fill_buttons buttons_tall cornered ladder_block holds_middle
@use "./wide_table" wide_page table_rect has_wide_corner widens

export CornerColumn, corner_column, corner_over, column_spot, column_tall, column_end, top_fill, block_room

"The column of buttons beside a block's top right corner, in the window's overlays"
@def mutable struct CornerColumn <: SemanticUI
  first::Int = 0                                # the first line of the block
  at::Tuple{px,px} = (0px, 0px)                 # where it was put for this frame
  buttons::Vector{Any} = Any[]
end

"How tall a column of `n` buttons is"
column_tall(n) = n * FILL_SIDE + (n - 1) * FILL_GAP

"True when `f`, a part that can fill the window, is a part of what `node` shows"
holds_fill(node, f::Fillable) = begin
  n = f.parent
  while n isa SemanticUI && !(n isa Editor)
    n === node && return true
    n = getfield(n, :parent)
  end
  false
end

"""
The part of the block of the item `it` that can fill the window and whose
buttons are at the top of the block's column, over the block's own: the
highest such part that the block shows. Nothing for a block that shows none.
"""
top_fill(e, it::Item) = begin
  node = it.content.node
  best, top = nothing, 0px
  for f in values(fills(e))
    (holds_fill(node, f) && !button_above(f)) || continue
    r = fill_rect(e, f)
    r === nothing && continue
    (best === nothing || r.top < top) && ((best, top) = (f, r.top))
  end
  best
end

"Where the block of the item `it` is in the window in this frame, with what it draws out from its room: see `corner_room`"
block_room(e, it::Item) = in_latest(corner_room, it.content.node, table_rect(e, it))

"""
Where the column of buttons of the block of the item `it` goes in this frame.
With `f`, the part of the block that can fill the window, it's beside that
part's top right corner, and the part's buttons are the first of the column.
With none, it's beside the block's top right corner, under the button that
lets the block be wider when it has that one.
"""
column_spot(e, it::Item, f=top_fill(e, it)) = begin
  f === nothing || return fill_spot(e, fill_rect(e, f))
  left, top = fill_spot(e, block_room(e, it))
  has_wide_corner(it) && widens(e, it) && (top += FILL_SIDE + FILL_GAP)
  (left, top)
end

"""
Where the buttons beside the block of the item `it` end, as their left and
their bottom, whether they show or not: the block's own, with those of its
part that can fill the window, or with the button that lets it be wider.
Nothing for a block that has no buttons beside its corner.
"""
column_end(e, it::Item) = begin
  own = length(in_latest(corner_buttons, it.content.node))
  f = own == 0 ? nothing : top_fill(e, it)
  if f !== nothing
    left, top = fill_spot(e, fill_rect(e, f))
    return (left, top + buttons_tall(f) + FILL_GAP + column_tall(own))
  end
  n = own + (has_wide_corner(it) && widens(e, it))
  n == 0 && return nothing
  left, top = fill_spot(e, block_room(e, it))
  (left, top + column_tall(n))
end

"""
The item of the block that has its buttons beside it in this frame, where they
go, the buttons, and the part of the block that can fill the window whose
buttons are the first of them, or nothing for a block with no such part. It's
the block under the mouse, or under its buttons, or between the two, or the
block whose button has opened something that still shows. Nothing when no
such block has buttons of its own, or on a page that you can't change.
"""
corner_column(e) = begin
  (wide_page(e) && zooming(e) === nothing && full_block(e) === nothing && e.popup == :none) || return nothing
  win = window_of(e)
  (win === nothing || isempty(e.layout)) && return nothing
  x, y = convert(px, win.mouse[1]), convert(px, win.mouse[2])
  above = y < above_page(e)
  # The column stays while the mouse is over the block's ladder, as on the tags of its levels at the column's right
  held = ladder_block(e, num(x), num(y))
  shown = isempty(e.shown) ? e.layout : view(e.layout, e.shown)
  for it in shown
    it.content isa Live || continue
    own = collect(Any, in_latest(corner_buttons, it.content.node))
    isempty(own) && continue
    f = top_fill(e, it)
    left, top = column_spot(e, it, f)
    buttons = f === nothing ? own : Any[fill_buttons(f)..., own...]
    # The column stays while what one of its buttons opened shows: a form of the block, or what was said in a video
    stays = any(b -> b.on, own) || (f !== nothing && f.transcript !== nothing && f.transcript.open)
    stays && return (it, (left, top), buttons, f)
    above && continue
    r = block_room(e, it)
    holds_middle(held, r) && return (it, (left, top), buttons, f)
    min(r.left, left) <= x < max(r.left + r.width, left + FILL_SIDE) || continue
    min(r.top, top) <= y < max(r.top + r.height, top + column_tall(length(buttons))) || continue
    return (it, (left, top), buttons, f)
  end
  nothing
end

cornered(e::Editor) = (found = corner_column(e); found === nothing ? nothing : found[4])

"The buttons beside the top right corner of the block under the mouse, placed in the window"
corner_over(e) = begin
  found = corner_column(e)
  found === nothing && return ()
  it, (left, top), buttons, _ = found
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
