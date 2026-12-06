# The ladder beside a block that has levels of its own
#
# Any kind of block can have levels of its own: a block that a file defines,
# a `check` block, a block of Julia code. See "the levels of a block" in
# sum_functions.jl. The ladder in the top bar goes up and down them while the
# block is selected. That ladder is about one part of the page at a time, and
# it's far from the block. So while the mouse is over such a block, the block
# has a ladder of its own beside it, at its right, level with its top. It has
# a row for each level, with the highest at its top, as the menu of the levels
# in the top bar has. The rung of the level that the block shows at is
# coloured.
#
# While the mouse is over that ladder, each rung has a tag with the name of
# its level, at the right of the ladder. A level that shows in more than one
# way has a tag for each way. A click on a row or on a tag takes the block to
# that level. Only the block changes: the caret and the rest of the page stay
# as they are, but for a level that is the block's lines. The page shows a
# block's lines while the caret is in them, so the caret goes there. The
# ladder stays beside the lines, to go up again.
#
# Where the window has no room for the tags at the right of the ladder, they
# are at its left, over the block. In a window with no room at the right of
# the block at all, the ladder is in the block's top right corner.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow px Box Stack Column Row width height GrowType Alignment radius ConcreteRect SemanticUI describe draw window_of focus handled rect show_tooltip! hide_tooltip! ishovered cursor redraw_in!
@use "../base" exports...
@use "../window/fill_view" FillState zooming fills fill_rect fill_spot buttons_tall button_above FILL_GAP
@use "./levels_view" exports...
@use "./sum_functions" exports...

export SideLadder, SideRung, SideTag, LADDER_OUT, ladder_over, block_box, ladder_box, line_under, side_names, side_tip, climb!

const LADDER_OUT = 16px   # between a block's right edge and its ladder: the line round a selected block is in that room
const LADDER_IN = 4px     # between the ladder and the edge of the page, and of the block where the ladder is in the block's corner
const SIDE_W = FILL_SIDE   # how wide the ladder's strip is: as wide as the buttons over it that make a picture fill the window

"The ladder beside the block that the mouse is over, for a block with levels of its own. A window has one, and it goes to the block that has the mouse."
@def mutable struct SideLadder <: SemanticUI
  of::Any = nothing            # the part with the levels of the block that it's beside: see `leveled_block`
  lines::Tuple{Int,Int} = (0, 0)   # the first and the last line of that block
  rungs::Vector{Any} = Any[]   # the SideRung of each level, from the lowest
  open::Bool = false           # the mouse is over it, so its tags show
  left::Bool = false           # its tags are at the left of its rungs, where the page has no room at the right
  at::Any = nothing            # where the block was when the ladder was put beside it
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
Where the ladder of a block at `r` goes, as `(left, top, inside)`, on a page
that's at `page` in the window, for a ladder that's `tall`. It's beside the
block's right edge, level with its top. While the block's top is under the
top bar, the ladder stays in sight under the bar, for as long as the block
has room for it. On a page with no room at the right of the block, it's
`inside`: in the block's top right corner.
"""
ladder_spot(e, r, page, tall) = begin
  top = max(r.top, min(above_page(e) + LADDER_IN, r.top + r.height - tall))
  left = r.left + r.width + LADDER_OUT
  # A block whose picture has buttons beside it, like a `view` block, has the ladder under them, in line with them
  under = buttons_end(e, r)
  under === nothing || ((left, top) = (under[1], max(top, under[2] + FILL_GAP)))
  left + SIDE_W + LADDER_IN <= page.left + page.width && return (left, top, false)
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
  low
end

"""
Where the ladder `l` of a block at `r` is in the window, as a rectangle, with
`open` saying whether its tags show. The tags are at the right of its rungs
where the page has room for them, and at the left where it has none. Sets
which side that is.
"""
ladder_box(e, l::SideLadder, r, page, open) = begin
  v = l.of
  tall = length(levels(v)) * LEVEL_ROW_H
  left, top, inside = ladder_spot(e, r, page, tall)
  open || return (left=left, top=top, width=SIDE_W, height=tall)
  wide = tags_wide(v)
  l.left = inside || left + SIDE_W + wide + LADDER_IN > page.left + page.width
  (left=l.left ? left - wide : left, top=top, width=SIDE_W + wide, height=tall)
end

"True when the place (x, y) of the window, in px, is in the rectangle `r`, or within `out` of it"
holds_place(r, x, y, out=0px) = num(r.left - out) <= x < num(r.left + r.width + out) && num(r.top - out) <= y < num(r.top + r.height + out)

"""
The ladder beside the block of the page that the mouse is over, for the
window's overlays, or nothing where no block with levels of its own has the
mouse. Any kind of block can have one: see `leveled_block`. It shows while
the mouse is over the block, over the ladder, or between them. While the
mouse is over the ladder itself, the ladder is open: its tags show.
"""
ladder_over(e) = begin
  l = get!(() -> own!(e, SideLadder()), e.nodes, :side_ladder)
  was, wide_open, line = l.of, l.open, l.lines[1]
  l.of, l.open, l.at = nothing, false, nothing
  (rich(e.buf) && zooming(e) === nothing && full_block(e) === nothing && e.popup == :none) || return ()
  win = window_of(e)
  win === nothing && return ()
  page = rect(node!(Page, e, :page))
  page === nothing && return ()
  # The page's room goes under the panel at the right, like the outline. A ladder with no other room is over that panel's edge:
  # in the block's corner, it would cover what the block has there, like the button that runs a `check` block again.
  x, y = num(win.mouse[1]), num(win.mouse[2])
  (holds_place(page, x, y) && y >= num(above_page(e))) || return ()
  # The block that has the ladder keeps it while the mouse is over the ladder, which can reach under a short block. Any other mouse is asked for the block under it.
  for i in (was === nothing ? 0 : line, line_under(e, y))
    found = i == 0 ? nothing : leveled_block(e, i)
    found === nothing && continue
    v, s, t = found
    r = block_box(e, (s, t))
    r === nothing && continue
    l.of, l.lines = v, (s, t)
    shut = ladder_box(e, l, r, page, false)
    # It opens when the mouse comes over its rungs, and stays open while the mouse is over its tags
    open = holds_place(shut, x, y) || (was === v && wide_open && holds_place(ladder_box(e, l, r, page, true), x, y))
    box = open ? ladder_box(e, l, r, page, true) : shut
    # The rows of the window that the block is in, from the block to the far side of its ladder
    left = min(r.left, box.left)
    rows = (left=left, top=r.top, width=max(r.left + r.width, box.left + box.width) - left, height=r.height)
    if holds_place(box, x, y) || holds_place(rows, x, y)
      l.open, l.at = open, r
      return (Row(width(grow=grow), height(grow=grow), Alignment.Start, padding(box.top, 0px, 0px, box.left), l),)
    end
    l.of = nothing
  end
  ()
end

describe(l::SideLadder) = begin
  v = l.of
  v === nothing && return Box(width(0px), height(0px))
  n = length(levels(v))
  length(l.rungs) == n || (l.rungs = Any[own!(l, SideRung(level=i)) for i in 1:n])
  full = n * LEVEL_ROW_H
  wide = l.open ? SIDE_W + tags_wide(v) : SIDE_W
  strip = Box(fixed(SIDE_W), height(full), radius(6px), background(colours.float), border(1px, :solid, colours.line), strip_shadow())
  # The strip of the ladder is under its rungs, at the end of the rows that the rungs are at
  back = Row(fixed(wide), height(full), Alignment.Start, (l.open && l.left ? (Box(width(grow=grow), height(1px)),) : ())..., strip)
  Stack(width(wide), height(full), Alignment.Start, name="Side ladder", back,
    Column(fixed(wide), height(full), Alignment.Start, reverse(l.rungs)...))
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
  l.open || return Row(width(SIDE_W), height(LEVEL_ROW_H), Alignment.Center, name="Side rung", rung)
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
click shows.
"""
side_tip(v, i::Int, k::Int=0) = begin
  now, ws = level(v), ways(v, i)
  what = isempty(ws) ? levels(v)[i] : ws[k > 0 ? k : way(v, i)]
  i == now && (isempty(ws) || k == 0 || k == way(v, i)) && return "This shows $what"
  i == now && return "Show $what"
  steps = abs(i - now)
  "Go $(i > now ? "up" : "down") $(steps == 1 ? "a level" : "$steps levels"), to $what"
end

"""
Take the block of the ladder that `row` is a part of to level `i`, in way `k`,
or with `k` 0 in the way that the level last showed in. `row` is a row of the
ladder or a tag of one. The page gets the keyboard: at a level that is the
block's lines, the caret is in them.
"""
climb!(row, i::Int, k::Int=0) = begin
  l = row isa SideTag ? row.parent.parent : row.parent
  v = l.of
  v === nothing && return handled
  k > 0 ? ((i, k) == (level(v), way(v, i)) || way!(v, i, k)) : (i == level(v) || level!(v, i))
  row.quiet = true
  w = window_of(row)
  w === nothing || hide_tooltip!(w)
  focus(editor(l))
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
