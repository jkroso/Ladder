# The ladder beside a block that has levels of its own
#
# Any kind of block can have levels of its own: a block that a file defines,
# a `check` block, a block of Julia code. See "the levels of a block" in
# sum_functions.jl. The ladder in the top bar is always about the page as a
# whole. So while the mouse is over such a block, the block
# has a ladder of its own beside it, at its right, level with its top, and ⌘E
# goes between the block's levels while the block is selected. The top of an
# email has levels of its own too, and a ladder beside it: see `laddered`. It's
# small and faint, so it doesn't take the eye from the block: the picture of
# the ladder in the top bar, with the rung of the level that the block shows
# at in the accent colour.
#
# While the mouse is over that small ladder, it opens. It's then a strip with
# a row for each level, as the menu of the levels in the top bar has, and each
# rung has a tag with the name of its level, at the right of the ladder. A
# level that shows in more than one way has a tag for each way. It drops down
# from the small ladder as the menu drops down from the picture in the top
# bar, and it goes up into it again in the same way when the mouse leaves. A click on a row or on a tag takes the block to
# that level. Only the block changes: the caret and the rest of the page stay
# as they are, but for a level that is the block's lines. The page shows a
# block's lines while the caret is in them, so the caret goes there. The
# ladder stays beside the lines, to go up again.
#
# Where the window has no room for the tags at the right of the ladder, they
# are at its left, over the block. In a window with no room at the right of
# the block at all, the ladder is in the block's top right corner. The room is
# the window's, not the page's: beside an agent the page is on a card, and the
# ladder goes over the card's edge, as the buttons beside a picture do.
#
# While the page shows the lines of a block as they're written, a button is
# over the ladder, where a block that shows what its lines make has the button
# that makes it fill the window. It makes the lines fill the window, as a file
# of code does, with the number of each line beside it: see `fill_lines!` in
# levels_view.jl. There, a button in the top right corner of the window puts
# the lines back in the page, as Esc does.
#
# Under that button, a block whose longest line needs more than the width of
# the page's text has the button that lets its lines be wider than the text,
# as a table has: see page/wide_code.jl. The ladder is under the two. A block
# of code with no levels of its own, like one of JavaScript, has that button
# alone, beside its top right corner: see `wide_alone`.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow px Box Stack Column Row width height GrowType Alignment radius ConcreteRect SemanticUI describe draw window_of focus handled rect show_tooltip! hide_tooltip! ishovered cursor redraw_in! click_starts! click_ends!
@use "../markdown" Kind
@use "../base" exports...
@use "../window/fill_view" FillState zooming fills fill_rect fill_spot buttons_tall button_above FILL_GAP FILL_OUT square_button ladder_block
@use "../page/wide_table" table_rect wide_page WideButton
@use "../page/page_layout" table_room
@use "../page/wide_code" code_need
@use "../page/corner_buttons" column_end
@use "../files/email_head" leveled_top
@use "./levels_view" exports...
@use "./sum_functions" exports...

export SideLadder, SideRung, SideTag, LADDER_OUT, laddered, ladder_over, block_box, ladder_box, line_under, side_names, side_tip, climb!, small_tall,
       LinesFill, LinesBack, fills_lines, lines_back_over, widens_code

const LADDER_OUT = FILL_OUT   # between a block's right edge and its ladder: the marks round a selected block are in that room, and the buttons over the ladder are as far out
const LADDER_IN = 4px     # between the ladder and the edge of the window, and of the block where the ladder is in the block's corner
const SIDE_W = FILL_SIDE   # how wide the ladder's strip is: as wide as the buttons over it that make a picture fill the window
const SMALL_PAD = 4px     # the room over and under the rails of the small ladder, which the mouse can open it from too

"The ladder beside the block that the mouse is over, for a block with levels of its own. A window has one, and it goes to the block that has the mouse."
@def mutable struct SideLadder <: SemanticUI
  of::Any = nothing            # the part with the levels of the block that it's beside: see `laddered`
  lines::Tuple{Int,Int} = (0, 0)   # the first and the last line of that block
  rungs::Vector{Any} = Any[]   # the SideRung of each level, from the lowest
  open::Bool = false           # the mouse is over it, so it's open, or opening, with its tags
  since::Float64 = 0.0         # when it started to open or to close
  from::Float64 = 0.0          # how far open it was then, from 0 to 1: see `openness`
  left::Bool = false           # its tags are at the left of its rungs, where the window has no room at the right
  past::Bool = false           # it's over the edge of the card that the page is on, so the small ladder has a strip under it too
  at::Any = nothing            # where the block was when the ladder was put beside it
  fills::Bool = false          # the page shows the block's lines, and they can fill the window: a button is over the ladder
  fill::Any = nothing          # that button, its LinesFill, once it has shown
  wides::Bool = false          # those lines can be wider than the page's text, or are: a second button is under the first
  wide::Any = nothing          # that button, its WideButton, once it has shown
end

"The button over the ladder of a block whose lines the page shows as they're written. It makes those lines fill the window, as a file of code does."
@def mutable struct LinesFill <: SemanticUI
  rect::NTuple{4,px} = (0px, 0px, 0px, 0px)   # where it was last drawn, to put its tooltip beside it
  quiet::Bool = false                         # clicked, so no tooltip until the mouse leaves it
end

"The button in the top right corner of the window while the lines of a block fill it. It puts the lines back among the lines of the page."
@def mutable struct LinesBack <: SemanticUI
  rect::NTuple{4,px} = (0px, 0px, 0px, 0px)
  quiet::Bool = false
end

"A row of the ladder beside a block: the rung of one level, and its tags while the ladder is open. A click on it takes the block to its level."
@def mutable struct SideRung <: SemanticUI
  level::Int = 1
  tags::Vector{Any} = Any[]    # its SideTags: one, or one for each way that its level shows in
  quiet::Bool = false          # clicked, so no tooltip until the mouse leaves it
end

"A tag of a row of the ladder beside a block. A click on it shows the block at its level, in its way."
@def mutable struct SideTag <: SemanticUI
  level::Int = 1
  way::Int = 0                 # the way of its level that it's for, or 0 for a level that shows in one way
  quiet::Bool = false
end

"The names on the tags of level `i` of the block of `v`: the short name of the level, or of each way that it shows in"
side_names(v, i::Int) = (ws = ways(v, i); isempty(ws) ? (short_name(levels(v)[i]),) : map(short_name, ws))

"How wide the tags of the ladder beside the block of `v` are, with the line from each tag to its rung: as wide as its widest row needs"
tags_wide(v) = maximum(row_w(side_names(v, i)) for i in eachindex(levels(v))) - MODE_W

"How far the page of `e` has scrolled since the last layout put its parts where they are: see `fill_rect`"
moved(e) = something(state_of(e, FillState).laid_scroll, e.scroll.offset) - e.scroll.offset

"""
Where the block of the lines `span`, its first and its last, is in the window
of `e` in this frame, or nothing for a block that the page doesn't show. It's
what the block shows, without the room over it and under it, or the block's
lines while the page shows those.
"""
block_box(e, span) = begin
  (span === nothing || isempty(e.layout)) && return nothing
  a, z = item(e, span[1]), item(e, span[2])
  (a.first <= span[1] <= a.last && z.first <= span[2] <= z.last) || return nothing
  across, wide = item_room(e, a)
  gap = a.content isa Live ? LIVE_GAP : 0px
  (left=e.origin[1] + across, top=e.origin[2] + a.top + gap + moved(e), width=wide, height=z.top + z.tall - a.top - 2gap)
end

"The line of the page of `e` that shows at the height `y` of the window, in px, or 0 where the page shows none"
line_under(e, y) = begin
  items = e.layout
  isempty(items) && return 0
  dy = y - num(e.origin[2] + moved(e))
  lo, hi = 1, length(items)
  while lo < hi
    mid = (lo + hi + 1) >>> 1
    num(items[mid].top) <= dy ? (lo = mid) : (hi = mid - 1)
  end
  it = items[lo]
  num(it.top) <= dy < num(it.top + it.tall) ? it.first : 0
end

"""
Where the ladder of a block at `r` goes, as `(left, top, inside)`, for a
ladder that's `tall`. It's beside the block's right edge, level with its top.
While the block's top is under the top bar, the ladder stays in sight under
the bar, for as long as the block has room for it. In a window with no room
at the right of the block, it's `inside`: in the block's top right corner.
`fills` and `wides` say which buttons are over it: see `SideLadder`.
"""
ladder_spot(e, r, tall, fills=false, wides=false) = begin
  top = max(r.top, min(above_page(e) + LADDER_IN, r.top + r.height - tall))
  left = r.left + r.width + LADDER_OUT
  # A block whose picture has buttons beside it, like a `view` block, has the ladder under them, in line with them
  under = buttons_end(e, r)
  # So has a block whose lines show, under the button that makes them fill the window
  if fills
    spot = fill_spot(e, r)
    # And under the button that lets them be wider than the text, when they have that one too
    low = spot[2] + FILL_SIDE + (wides ? FILL_GAP + FILL_SIDE : 0px)
    spot[1] > r.left + r.width / 2 && (under === nothing || low > under[2]) && (under = (spot[1], low))
  end
  under === nothing || ((left, top) = (under[1], max(top, under[2] + FILL_GAP)))
  # The window's edge is the limit, as it is for those buttons: see `fill_spot`. The page's card, beside an agent, ends before it.
  left + SIDE_W + LADDER_IN <= window_size(e)[1] && return (left, top, false)
  (r.left + r.width - SIDE_W - LADDER_IN, top + LADDER_IN, true)
end

"""
Where the buttons beside a picture in the block at `r` are, as their left and
their bottom, or nothing when it has no picture with buttons: the button that
makes it fill the window, and those under it. They're beside the block's top
right corner, where its ladder would be. They're found whether they show or
not, so the ladder stays where it is as the mouse goes from the block to it.
"""
buttons_end(e, r) = begin
  low = nothing
  for f in values(fills(e))
    p = fill_rect(e, f)
    (p === nothing || button_above(f)) && continue
    x, y = num(p.left + p.width / 2), num(p.top + p.height / 2)
    (num(r.left) <= x <= num(r.left + r.width) && num(r.top) <= y <= num(r.top + r.height)) || continue
    left, top = fill_spot(e, p)
    # Buttons at the block's left, where the window has no room at its right, leave the ladder where it was
    left > r.left + r.width / 2 || continue
    (low === nothing || top + buttons_tall(f) > low[2]) && (low = (left, top + buttons_tall(f)))
  end
  # A block with buttons of its own beside its corner, like a contact block, or the one that lets a filter or a chart be
  # wider than the text, has the ladder under them too. Its own buttons are under those of its picture, when it has one.
  for it in (isempty(e.shown) ? e.layout : view(e.layout, e.shown))
    it.content isa Live || continue
    p = table_rect(e, it)
    x, y = num(p.left + p.width / 2), num(p.top + p.height / 2)
    (num(r.left) <= x <= num(r.left + r.width) && num(r.top) <= y <= num(r.top + r.height)) || continue
    found = column_end(e, it)
    found === nothing && continue
    left, bottom = found
    left > r.left + r.width / 2 || continue
    (low === nothing || bottom > low[2]) && (low = (left, bottom))
  end
  low
end

"How high the small ladder beside the block of `v` is: the picture of the ladder in the top bar, with `SMALL_PAD` over it and under it. See `small_ladder`."
small_tall(@nospecialize(v)) = (RUNGS - 1) * RUNG_GAP + 2RAIL_END + 2SMALL_PAD

"""
Where the ladder `l` of a block at `r` is in the window, as a rectangle, with
`open` saying whether it's open, with its tags. Shut, it's the small ladder,
at the top of the room that it opens into. The tags are at the right of its
rungs where the window has room for them, and at the left where it has none.
Sets which side that is.
"""
ladder_box(e, l::SideLadder, r, open) = begin
  v = l.of
  tall = length(levels(v)) * LEVEL_ROW_H
  left, top, inside = ladder_spot(e, r, tall, l.fills, l.wides)
  open || return (left=left, top=top, width=SIDE_W, height=small_tall(v))
  wide = tags_wide(v)
  l.left = inside || left + SIDE_W + wide + LADDER_IN > window_size(e)[1]
  (left=l.left ? left - wide : left, top=top, width=SIDE_W + wide, height=tall)
end

"""
True when the lines `span` of the block of `v` show in the page of `e` as
they're written, and can fill the window: see `fill_lines!`. A page that's
never changed, and a part of a page that another page shows, keep them where
they are.
"""
fills_lines(e, @nospecialize(v), span) = begin
  b = e.buf
  (!b.fixed && hosted(e) === nothing && !isempty(e.layout)) || return false
  item(e, span[1]).content isa Live && return false
  block_span(b, v) == span
end

"""
True when the block of code on the lines `span`, which the page of `e` shows
as they're written, has the button that lets them be wider than the page's
text: when its longest line needs more than the text's width and the window
has room beside the text, or when the block is a wide one already. A block in
a column of the page has none, nor has a page that you can't change.
"""
widens_code(e, span) = begin
  s, t = span
  (wide_page(e) && column_at(e, s) === nothing) || return false
  widened(e.buf, s) && return true
  table_room(e) > e.width + 0.5px && code_need(e, s, t) > e.width + 0.5px
end

"True when the place (x, y) of the window, in px, is in the rectangle `r`, or within `out` of it"
holds_place(r, x, y, out=0px) = num(r.left - out) <= x < num(r.left + r.width + out) && num(r.top - out) <= y < num(r.top + r.height + out)

"""
Where the block is in the window whose ladder the mouse, at (x, y) in px, is
over, as the last frame drew the ladder, or nothing. The buttons beside the
block's corner, over the ladder, stay while the mouse is on its tags, which
are at the right of those buttons: see `fill_over`.
"""
ladder_block(e::Editor, x, y) = begin
  l = get(e.nodes, :side_ladder, nothing)
  (l isa SideLadder && l.of !== nothing && l.at !== nothing) || return nothing
  r = rect(l)
  r !== nothing && holds_place(r, x, y) ? l.at : nothing
end

"""
The part of the page of `e` with a ladder beside it that line `i` is in, as
`(part, first, last)`, or nothing: a block with levels of its own, or what shows
the front matter, like the top of an email.
"""
laddered(e, i::Int) = begin
  found = leveled_block(e, i)
  found === nothing || return found
  top = leveled_top(e)
  top !== nothing && top[2] <= i <= top[3] ? top : nothing
end

"""
The ladder beside the block of the page that the mouse is over, for the
window's overlays, or nothing where no block with levels of its own has the
mouse. Any kind of block can have one: see `laddered`. It shows while
the mouse is over the block, over the ladder, or between them. While the
mouse is over the block, it's the small ladder. The mouse over the small
ladder opens it, and it stays open while the mouse is over its rows or tags.
"""
ladder_over(e) = begin
  l = get!(() -> own!(e, SideLadder()), e.nodes, :side_ladder)
  was, line, now = l.of, l.lines[1], openness(l)
  l.of, l.at = nothing, nothing
  (e.buf.view == :markdown && lowered(e) === nothing && zooming(e) === nothing && full_block(e) === nothing && e.popup == :none) || return gone!(l)
  win = window_of(e)
  win === nothing && return gone!(l)
  page = rect(node!(Page, e, :page))
  page === nothing && return gone!(l)
  # A ladder with no other room is over the edge of the panel at the right, like the outline: in the block's corner, it would cover
  # what the block has there, like the button that runs a `check` block again. So the mouse can be anywhere from the page's left to
  # the window's right edge. The page's room goes under that panel, but beside an agent it's a card that ends before it.
  x, y = num(win.mouse[1]), num(win.mouse[2])
  # A mouse over the top bar, or out of that room, is over no block, but a ladder that's going up into the small one still goes up
  room = (left=page.left, top=page.top, width=max(page.width, window_size(e)[1] - page.left), height=page.height)
  inpage = holds_place(room, x, y) && y >= num(above_page(e))
  going = nothing
  # The block that has the ladder keeps it while the mouse is over the ladder, which can reach under a short block. Any other mouse is asked for the block under it.
  for i in (was === nothing ? 0 : line, inpage ? line_under(e, y) : 0)
    found = i == 0 ? nothing : laddered(e, i)
    found === nothing && continue
    v, s, t = found
    r = block_box(e, (s, t))
    r === nothing && continue
    l.of, l.lines = v, (s, t)
    l.fills = fills_lines(e, v, (s, t))
    l.wides = l.fills && widens_code(e, (s, t))
    # The ladder of another block starts small
    v === was || ((l.open, l.from, l.since) = (false, 0.0, 0.0))
    shut = ladder_box(e, l, r, false)
    l.past = shut.left + shut.width > page.left + page.width
    # It opens when the mouse comes over the small ladder, and stays open while the mouse is over its rows or its tags
    open = inpage && (holds_place(shut, x, y) || (l.open && holds_place(ladder_box(e, l, r, true), x, y)))
    # It opens or shuts from as far open as it is, so a mouse that comes back while it shuts opens it again from there
    open == l.open || ((l.from, l.since, l.open) = (now, time(), open))
    box = openness(l) > 0 ? ladder_box(e, l, r, true) : shut
    # The rows of the window that the block is in, from the block to the far side of its ladder
    left = min(r.left, box.left)
    rows = (left=left, top=r.top, width=max(r.left + r.width, box.left + box.width) - left, height=r.height)
    inpage && (holds_place(box, x, y) || holds_place(rows, x, y)) && return placed!(l, r, box)
    # A ladder that's going up into the small one stays until it's there, unless the mouse is over another block with levels
    v === was && openness(l) > 0 && (going = (at=r, box=box, lines=l.lines, left=l.left, from=l.from, since=l.since))
    l.of = nothing
  end
  if going === nothing
    gone!(l)
    return inpage && rich(e.buf) ? wide_alone(e, l, line_under(e, y), x, y) : ()
  end
  l.of, l.open, l.lines, l.left, l.from, l.since = was, false, going.lines, going.left, going.from, going.since
  l.fills = l.wides = false   # the mouse has left the block, so the buttons over its ladder have gone
  placed!(l, going.at, going.box)
end

"""
Put the ladder `l` at `box`, beside its block, which is at `r`: what the
window's overlays get. A block whose lines show has the button that makes them
fill the window too, beside its top right corner, over the ladder. Under that
button is the one that lets the lines be wider than the page's text, for a
block that has it: see `widens_code`.
"""
placed!(l::SideLadder, r, box) = begin
  l.at = r
  at(left, top, node) = Row(width(grow=grow), height(grow=grow), Alignment.Start, padding(top, 0px, 0px, left), node)
  ladder = at(box.left, box.top, l)
  l.fills || return (ladder,)
  l.fill === nothing && (l.fill = own!(l, LinesFill()))
  left, top = fill_spot(editor(l), r)
  l.wides || return (at(left, top, l.fill), ladder)
  l.wide === nothing && (l.wide = own!(l, WideButton(code=true)))
  l.wide.first = l.lines[1]
  (at(left, top, l.fill), at(left, top + FILL_SIDE + FILL_GAP, l.wide), ladder)
end

"""
The button that lets the lines of a block of code be wider than the page's
text, for a block with no levels of its own, and so with no ladder: for the
window's overlays, while the mouse, at (x, y), is over the block or the
button. Line `i` of the page is at the mouse's height. The window's ladder,
`l`, keeps the button. Gives nothing for any other line.
"""
wide_alone(e, l::SideLadder, i::Int, x, y) = begin
  b = e.buf
  1 <= i <= length(b.lines) || return ()
  ks = kinds(b)
  ks[i].kind in (Kind.fence, Kind.code) || return ()
  s, t = codeblock(b, i)
  (t > s && ks[s].kind == Kind.fence && ks[s].level == 0 && item(e, s).content isa Flow && widens_code(e, (s, t))) || return ()
  r = block_box(e, (s, t))
  r === nothing && return ()
  left, top = fill_spot(e, r)
  num(min(r.left, left)) <= x < num(max(r.left + r.width, left + FILL_SIDE)) || return ()
  l.wide === nothing && (l.wide = own!(l, WideButton(code=true)))
  l.wide.first = s
  (Row(width(grow=grow), height(grow=grow), Alignment.Start, padding(top, 0px, 0px, left), l.wide),)
end

"Take the ladder `l` away from its block, shut, with nothing for the window's overlays"
gone!(l::SideLadder) = ((l.of, l.at, l.open, l.from, l.since, l.fills, l.wides) = (nothing, nothing, false, 0.0, 0.0, false, false); ())

describe(b::LinesFill) = (ishovered(b) || (b.quiet = false); square_button("arrows-fullscreen", ishovered(b)))
cursor(::LinesFill) = :hand
draw(ctx, size, ui::ConcreteRect, b::LinesFill) = (b.rect = (ui.left, ui.top, ui.width, ui.height); nothing)

# The tooltip is at the right of the button, so that it doesn't cover the ladder under it
onmouse(b::LinesFill, ev::MouseMove) = begin
  b.quiet || show_tooltip!(ev.window, tip_label("Fill the window with the code"), b.rect..., placement=:right, gap=6px)
  handled
end
onkey(b::LinesFill, ev::KeyPress{Keys.mouse_left}) = (click_starts!(b, ev); handled)
onkey(b::LinesFill, ev::KeyRelease{Keys.mouse_left}) = click_ends!(b, ev) do
  b.quiet = true
  hide_tooltip!(ev.window)
  l = b.parent::SideLadder
  l.of === nothing || fill_lines!(editor(l), l.of)
  handled
end
onkey(::LinesFill, ::KeyPress{Keys.mouse_right}) = handled

"""
The button that puts the lines of a block back in the page, while they fill
the window: in the top right corner of the page's room, for the window's
overlays. Esc does the same.
"""
lines_back_over(e) = begin
  (lowered(e) !== nothing && zooming(e) === nothing && e.popup == :none) || return ()
  page = rect(node!(Page, e, :page))
  page === nothing && return ()
  b = node!(() -> LinesBack(), e, :lines_back)
  top = max(page.top, above_page(e)) + 2FILL_GAP
  left = page.left + page.width - FILL_SIDE - 3FILL_GAP
  (Row(width(grow=grow), height(grow=grow), Alignment.Start, padding(top, 0px, 0px, left), b),)
end

describe(b::LinesBack) = (ishovered(b) || (b.quiet = false); square_button("fullscreen-exit", ishovered(b)))
cursor(::LinesBack) = :hand
draw(ctx, size, ui::ConcreteRect, b::LinesBack) = (b.rect = (ui.left, ui.top, ui.width, ui.height); nothing)
onmouse(b::LinesBack, ev::MouseMove) = begin
  b.quiet || show_tooltip!(ev.window, tip_label("Back to the page  esc"), b.rect..., placement=:bottom, gap=6px)
  handled
end
onkey(b::LinesBack, ev::KeyPress{Keys.mouse_left}) = (click_starts!(b, ev); handled)
onkey(b::LinesBack, ev::KeyRelease{Keys.mouse_left}) = click_ends!(b, ev) do
  b.quiet = true
  hide_tooltip!(ev.window)
  e = editor(b)
  widen!(e)
  focus(e)
  touch!(e)
  handled
end

describe(l::SideLadder) = begin
  v = l.of
  v === nothing && return Box(width(0px), height(0px))
  n = length(levels(v))
  length(l.rungs) == n || (l.rungs = Any[own!(l, SideRung(level=i)) for i in 1:n])
  time() - l.since < OPENS_IN && redraw_in!(l, 1/60)
  k = openness(l)
  k > 0 || return small_ladder(v, l.past)
  full = n * LEVEL_ROW_H
  wide = SIDE_W + tags_wide(v)
  # It drops down from the small ladder, so its top stays where the small ladder's is
  now = small_tall(v) + (full - small_tall(v)) * k
  # The strip of the ladder is under its rungs, at the end of the rows that the rungs are at
  at_end(strip, tall) = Row(fixed(wide), height(tall), Alignment.Start, (l.left ? (Box(width(grow=grow), height(1px)),) : ())..., strip)
  strip = Box(fixed(SIDE_W), height(full), radius(6px), background(colours.float), border(1px, :solid, colours.line))
  # It's cut off at its foot while it drops down. Open, it's whole, so the shadows of its tags are too.
  ladder = Column(width(wide), height(now), Alignment.Start, clip=k < 1,
    Stack(fixed(wide), height(preferred=full, grow=GrowType.None), Alignment.Start, at_end(strip, full),
      Column(fixed(wide), height(full), Alignment.Start, reverse(l.rungs)...)))
  # The strip's shadow is under the ladder, as tall as the part that has dropped down, so the cut doesn't cut it off
  under = at_end(Box(fixed(SIDE_W), height(now), radius(6px), background(colours.float), strip_shadow()), now)
  Stack(width(wide), height(now), Alignment.Start, name="Side ladder", under, ladder)
end

"""
The ladder beside the block of `v` while the mouse is over the block but not
over the ladder: the picture of the ladder in the top bar, with its `RUNGS`
rungs, whatever number of levels the block has. A block with two levels had
two rungs once, and they looked like a ladder that was cut off. It's in the
faint colour of the page's markup, with no strip under it. The rung of the
level that the block shows at is in the accent colour and 2 high, as the
coloured rungs of the other ladders are. It's as far down the ladder as the
level's row is down the open ladder, as in the top bar: see `level_rung`. The
top rung is the highest level's, and it's coloured too, as the block's level
is always one of its own. With `strip`, it's on a strip like the open
ladder's: over the edge of the page's card, the card's line runs through it,
and a rail on that line would be lost.
"""
small_ladder(@nospecialize(v), strip=false) = begin
  now = level_rung(v)
  rung(r) = Box(width(8px), height(r == now ? 2px : 1px), offset_y=(r - (RUNGS + 1) ÷ 2) * RUNG_GAP, name=r == now ? "Rung" : "",
                background(r == now ? colours.accent : colours.faint))
  Stack(width(SIDE_W), height(small_tall(v)), Alignment.Center, name="Small ladder",
    (strip ? (Box(width(SIDE_W), height(small_tall(v)), radius(6px), background(colours.float), border(1px, :solid, colours.line), name="Small strip"),) : ())...,
    Box(width(SIDE_W), height((RUNGS - 1) * RUNG_GAP + 2RAIL_END), rails(colours.faint, SIDE_W)),
    (rung(r) for r in 1:RUNGS)...)
end

# A block that isn't where the ladder was put for it has moved for another reason than a scroll, like a block over it that grew. The next frame puts the ladder right.
draw(ctx, size, ui::ConcreteRect, l::SideLadder) = begin
  (l.of === nothing || l.at === nothing) && return nothing
  r = block_box(editor(l), l.lines)
  r === nothing && return nothing
  abs(num(r.left - l.at.left)) + abs(num(r.top - l.at.top)) + abs(num(r.width - l.at.width)) > 0.5 && redraw_in!(l, 0)
  nothing
end

describe(s::SideRung) = begin
  l = s.parent::SideLadder
  v = l.of
  (v === nothing || s.level > length(levels(v))) && return Box(width(0px), height(0px))
  over = ishovered(s)
  over || (s.quiet = false)
  names = side_names(v, s.level)
  # A level that shows in one way has one tag, with no way of its own
  kinds = length(names) > 1 ? collect(1:length(names)) : [0]
  map(t -> t.way, s.tags) == kinds || (s.tags = Any[own!(s, SideTag(level=s.level, way=k)) for k in kinds])
  rung = ladder_part(s.level, length(levels(v)), s.level == level(v), over=over, wide=SIDE_W)
  link() = Box(width(TAG_LINK), height(1px), background(colours.line))
  # The first way's tag is the nearest to the rung, and a line runs from the rung through each tag to the next
  tags = collect(Any, Iterators.flatten((link(), t) for t in s.tags))
  l.left ? Row(width(grow=grow), height(LEVEL_ROW_H), Alignment.Center, name="Side rung", Box(width(grow=grow), height(1px)), reverse(tags)..., rung) :
           Row(width(grow=grow), height(LEVEL_ROW_H), Alignment.Center, name="Side rung", rung, tags...)
end

describe(t::SideTag) = begin
  s = t.parent::SideRung
  v = (s.parent::SideLadder).of
  v === nothing && return Box(width(0px), height(0px))
  ishovered(t) || (t.quiet = false)
  names = side_names(v, t.level)
  k = max(t.way, 1)
  k <= length(names) || return Box(width(0px), height(0px))
  # The tag of the way that the level shows in, or last showed in
  mine = t.way == 0 || t.way == way(v, t.level)
  # While the mouse is on the row beside its tags, the tag of the way that a click there goes to is the darker one
  over = ishovered(t) || (mine && ishovered(s) && !any(ishovered, s.tags))
  level_tag(names[k], mine && t.level == level(v), over, wide=tag_w(names[k], "Medium"))
end

"""
What the tip of a row of the ladder beside the block of `v` says, for the row
of level `i`, or for its tag of way `k`: what the block shows there, or what a
click shows. While ⌘E is about the block, the tip of the level that it goes to
says so, and so does the tip of the way that ⌘⌥E goes to: see `level_part`.
"""
side_tip(v, i::Int, k::Int=0) = begin
  now, ws = level(v), ways(v, i)
  keys(name) = (e = editor(v); level_part(e) === v ? hint(e, name) : "")
  what = (isempty(ws) ? levels(v)[i] : ws[k > 0 ? k : way(v, i)]) * level_note(v, i)
  i == now && (isempty(ws) || k == 0 || k == way(v, i)) && return "This shows $what"
  i == now && return "Show $what" * (k == mod1(way(v, i) + 1, length(ws)) ? keys(:way) : "")
  steps = abs(i - now)
  "Go $(i > now ? "up" : "down") $(steps == 1 ? "a level" : "$steps levels"), to $what" *
    (i == other_level(v) && (k == 0 || k == way(v, i)) ? keys(:plain) : "")
end

"""
Take the block of the ladder that `row` is a part of to level `i`, in way `k`,
or with `k` 0 in the way that the level last showed in. `row` is a row of the
ladder or a tag of one. The page gets the keyboard: at a level that is the
block's lines, the caret is in them. The top of an email that has the keyboard
keeps it. A caret that the block leaves where it
was can be far up or down the page, and the page stays where it is.

While the page shows the text of the part under the caret, a block that the
caret is in shows its lines whatever its level is. So a step up from its lines
takes the part under the caret back up to graphics, as ⌘E does there.
"""
climb!(row, i::Int, k::Int=0) = begin
  l = row isa SideTag ? row.parent.parent : row.parent
  v = l.of
  v === nothing && return handled
  e = editor(l)
  was = (e.buf.caret, e.buf.anchor)
  k > 0 ? ((i, k) == (level(v), way(v, i)) || way!(v, i, k)) : (i == level(v) || level!(v, i))
  e.plain && i > 1 && level(v) == 1 && plain!(e, false)
  row.quiet = true
  w = window_of(row)
  w === nothing || hide_tooltip!(w)
  head_in_charge(e) === nothing && focus(e)
  # A block's `level!` shows the caret, as it moves the caret into the block's lines or onto the block
  (e.buf.caret, e.buf.anchor) == was && (e.reveal = false)
  redraw_in!(l, 0)
  handled
end

cursor(::SideRung) = :hand
cursor(::SideTag) = :hand

# The rows act on the press, as the rows of the menu of the levels do
onkey(s::SideRung, ::KeyPress{Keys.mouse_left}) = climb!(s, s.level)
onkey(t::SideTag, ::KeyPress{Keys.mouse_left}) = climb!(t, t.level, t.way)
# A click on the ladder does nothing to the page under it
onkey(::SideLadder, ::KeyPress{Keys.mouse_left}) = handled
onkey(::Union{SideLadder,SideRung,SideTag}, ::KeyPress{Keys.mouse_right}) = handled

"Show the tip of `row`, a row of the ladder beside a block or a tag of one, at the end of the row that's away from the block"
tip!(row, ev::MouseMove, i::Int, k::Int) = begin
  s = row isa SideTag ? row.parent : row
  l = s.parent::SideLadder
  r = rect(s)
  (row.quiet || r === nothing || l.of === nothing || !l.open) && return handled
  show_tooltip!(ev.window, tip_label(side_tip(l.of, i, k)), r.left, r.top, r.width, r.height, placement=l.left ? :left : :right, gap=6px)
  handled
end

onmouse(s::SideRung, ev::MouseMove) = tip!(s, ev, s.level, 0)
onmouse(t::SideTag, ev::MouseMove) = tip!(t, ev, t.level, t.way)
onmouse(::SideLadder, ::MouseMove) = handled
