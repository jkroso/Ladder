# The caret on a part of the page as a whole: the line round it, and what Return does there

@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font SemanticUI GeometricUI describe window_of focus tabstop tabbed! scene rect VideoPlayer
@use "../markdown" MATTER TOML_MATTER MATH
@use "../blocks/columns" => Columns
@use "../base" exports...
@use "../blocks/sketch_view" exports...
@use "../blocks/takeoff_view" exports...
@use "../window/fill_view" exports...
@use "../blocks/schedule_view" exports...
@use "./transclusion" exports...
@use "./page_mouse" holds
@use "./block_band" BLOCK_OUT
@use "../agent/page" typing_to_agent
@use Colors: RGBA, alpha

export nodes_in, shown_pick, card_round

# --- the caret on a part of the page as a whole ------------------------------------------------
#
# In rich text the caret doesn't go into a part of the page that shows as one
# thing, like a form, a diagram or a picture. It goes onto the part, and
# marks show at the part's four corners. See `picked`. A click on a live
# block puts the caret there too, and so does a click or a drag that a part of
# the block takes for itself, like a click on a button or a drag of a model.
# See `pick_clicked!` and `ontaken`. From there:
#
#   - Return gives the part the keyboard. A form's first field takes it, and
#     Tab goes to the next field. A plan, a schedule and a sketch take their
#     own keys. A picture, a diagram and a page of a PDF fill the window. The
#     front matter and a formula show as they're written. esc gives the
#     keyboard back to the page, with the caret still on the part.
#   - esc takes the caret off the part, as it takes the caret out of text, so
#     the part isn't selected. A part that has the keyboard and no caret of its
#     own, like a model that a drag turned, stops being selected at the first
#     esc: being selected stands for the caret that it doesn't have.
#   - ↑ and ← go to the line before the part, and ↓ and → to the line after.
#   - ⌫ and ⌦ take the part away, and the commands that move, copy and delete
#     a line do that to all of its lines.
#   - ⌘E shows its code, with the caret in it.
#   - A drag of the handle of six dots in the margin beside it moves it: see
#     `handle_lines` in code_thing.jl.

"""
The item of the part of the page of `e` that shows as selected, with marks at
its corners, or nothing. It's the part that the caret is on as a whole, while the
page has the keyboard, a part of that part has it, or the agent's pane beside
the page has it: see `typing_to_agent`.
"""
shown_pick(e) = begin
  b = e.buf
  w = window_of(e)
  # The top of an email that has the keyboard shows as selected too
  held = w !== nothing && w.focus isa SemanticUI && head_in_charge(e) === w.focus
  run = held ? (1, 1) : picked(b)
  # A block that took the last click for itself took the caret off the page. While ⌘E is about it, it shows as selected.
  run === nothing && caretless(b) && (v = block_in_charge(e)) !== nothing && (run = view_lines(e, v))
  (run === nothing || isempty(e.layout)) && return nothing
  it = item(e, run[1])
  it.first <= run[1] <= it.last || return nothing
  # It shows as selected while the page has the keyboard, and while a part of it has, like a model that a drag
  # turned. It does while you type to the agent too, since the agent is told what's selected. While anything else
  # has the keyboard, that shows itself.
  mine = w !== nothing && it.content isa Live && w.focus isa SemanticUI && holds(it.content.node, w.focus)
  w === nothing || w.focus === e || held || mine || typing_to_agent(e) ? it : nothing
end

# A node inside a part, like a button of a block, is selected with the part. A node with no editor above it, like one that's measured before it joins a page, isn't.
shown_picked(node) = begin
  e = node
  while e !== nothing && !(e isa Editor)
    e = hasproperty(e, :parent) ? e.parent : nothing
  end
  e === nothing && return false
  it = shown_pick(e)
  (it === nothing || !(it.content isa Live)) && return false
  while node !== e
    node === it.content.node && return true
    node = node.parent
  end
  false
end

"""
Show which part of the page is selected, as `pick_look` says: a little shadow
round a tall part with a line round it, whose line gets sharper too, or round a
video's picture, a mark at each corner of any other part, or nothing for a part
that shows it itself. The page's text is at `ui`.
"""
ring_part(ctx, e, ui) = begin
  it = shown_pick(e)
  it === nothing && return
  # Only draw when the part is among the items built for this frame
  isempty(e.shown) || any(x -> x === it, view(e.layout, intersect(e.shown, eachindex(e.layout)))) || return
  across, wide = item_room(e, it)   # a part in a column of the page is as wide as the column
  top, high = num(ui.top + it.top) + 1, max(4.0, num(it.tall) - 2)
  # What a live block shows starts LIVE_GAP under the top of its room and ends LIVE_GAP over its bottom
  it.content isa Live && ((top, high) = (num(ui.top + it.top + LIVE_GAP), num(it.tall - 2LIVE_GAP)))
  node = it.content isa Live ? it.content.node : nothing
  look = in_latest(pick_look, node, high)
  if look == :corners
    # The marks are a little out from the part, as far as a block that a drag in the margin selects: out at the sides,
    # and into the gaps over and under a live block
    out = it.content isa Live ? num(LIVE_GAP) - 2 : 0.0
    x, y, w, h = in_latest(pick_room, node, (num(ui.left + across) - BLOCK_OUT, top - out, num(wide) + 2BLOCK_OUT, high + 2out))
    corner_marks(ctx, x, y, w, h, colours.accent)
  elseif look == :shadow
    # The shadow goes round the line that the part draws round itself, with the same corners. A part with no line
    # that chose the shadow has it round its room, or round the part of its room that it says it fills.
    card = card_round(node)
    x, y, w, h, r = card === nothing ? (in_latest(pick_room, node, (num(ui.left + across), top, num(wide), high))..., PICK_ROUND) :
                    (num(card.left), num(card.top), num(card.width), num(card.height), card_corner(card))
    dark = dark_page()
    shadow_box(ctx, x, y, w, h, r, RGBA(0, 0, 0, dark ? PICK_DARK_SHADE : PICK_SHADE); blur=PICK_BLUR, fall=PICK_FALL)
    # The shadow is about as dark as the card's line, which would then be lost in it. So some of the ink's colour goes
    # over the line, exactly where the card drew it.
    line = card === nothing ? 0.0 : card_line(card)
    line > 0 && round_box(ctx, x + line / 2, y + line / 2, w - line, h - line, max(0.0, r - line / 2);
                          line=RGBA(colours.ink, dark ? PICK_DARK_LINE : PICK_LINE), wide=line)
  end
end

pick_look(@nospecialize(node), high) = high > THIN_PART && card_round(node) !== nothing ? :shadow : :corners

"""
The box that `node` draws a line round, all the way round, which is about as
tall and as wide as `node` is: a card, like a chart's. A box whose node says
it's a card (`own_card`), like a table's frame or a rendered picture, counts
too, and so does the picture of a video: it has round corners and its controls
lie over it. It's nothing for a node that has none, or that has a few, like a
row of contacts' cards.
"""
card_round(@nospecialize(node)) = begin
  node isa SemanticUI || return nothing
  r = rect(node)
  r isa ConcreteRect || return nothing
  card = card_in(r, 0.9num(r.height), 0.9num(r.width))
  card === nothing ? video_card(r, 0.9num(r.height)) : card
end

"""
The picture of the one video in the box `r`, if the picture is at least `high`
px tall. It can be narrower than `r`, since a video is only as wide as its
shape makes it. It's nothing when `r` has no video, or more than one.
"""
video_card(r::ConcreteRect, high) = begin
  found = ConcreteRect[]
  walk(x) = begin
    x isa ConcreteRect || return
    player = x.from isa GeometricUI ? x.from.from : nothing
    if player isa VideoPlayer
      # Its first box is its picture, with round corners and no line round it
      player.over && !isempty(x.children) && x.children[1] isa ConcreteRect && push!(found, x.children[1])
      return
    end
    foreach(walk, x.children)
  end
  walk(r)
  length(found) == 1 && num(found[1].height) >= high ? found[1] : nothing
end
card_in(r::ConcreteRect, high, wide) = begin
  (num(r.height) < high || num(r.width) < wide) && return nothing
  (edged(r) || in_latest(own_card, laid_for(r)) !== nothing) && return r
  for c in r.children
    c isa ConcreteRect && (card = card_in(c, high, wide)) !== nothing && return card
  end
  nothing
end
card_in(_, high, wide) = nothing

"The node that the box `r` was laid out for, like a table's frame, or nothing"
laid_for(r::ConcreteRect) = r.from isa GeometricUI ? r.from.from : nothing

"How round the corners of the card `card` are, in px"
card_corner(card::ConcreteRect) = num(something(in_latest(own_card, laid_for(card)), card.radii[1]))

"How wide the line round the card `card` is, in px, or 0 for a card with no line, like a picture"
card_line(card::ConcreteRect) = edged(card) ? num(card.border_widths[1]) : num(something(in_latest(own_line, laid_for(card)), 0px))

"True when the box `r` has a line on each of its four sides"
edged(r::ConcreteRect) = begin
  hasproperty(r.from, :border) || return false
  b = r.from.border
  all(s -> s.style != BorderStyle.none && alpha(s.color) > 0, (b.top, b.right, b.bottom, b.left)) && all(>(0px), r.border_widths)
end

"""
Draw a short mark at each corner of the box at (`x`, `y`), `w` by `h` px: two
lines of `PICK_ARM` px that meet at the corner. In a small box they're shorter,
so that two marks don't meet.
"""
corner_marks(ctx, x, y, w, h, colour) = begin
  a = max(2.0, min(PICK_ARM, w / 2 - 2, h / 2 - 2))
  for (cx, cy, dx, dy) in ((x, y, 1, 1), (x + w, y, -1, 1), (x, y + h, 1, -1), (x + w, y + h, -1, -1))
    trace(ctx, [(cx + dx * a, cy), (cx, cy), (cx, cy + dy * a)], colour, PICK_WIDE)
  end
end

const PICK_ARM = 10.0   # px, how long each line of a mark at a corner of a selected part is
const PICK_WIDE = 2.0   # px, how wide those lines are
const THIN_PART = 72.0  # px, how tall a part is at most to have the marks even with a line round it: about two lines of text
const PICK_ROUND = 8.0        # px, the radius of the corners of the shadow round a part with no box of its own
const PICK_BLUR = 16.0        # px, how far that shadow fades out
const PICK_FALL = 4.0         # px, how far down it falls
const PICK_SHADE = 0.24       # how dark it is at the part's edge on a light page
const PICK_DARK_SHADE = 0.55  # and on a dark page
const PICK_LINE = 0.2         # how much of the ink's colour goes over the line round that part on a light page
const PICK_DARK_LINE = 0.14   # and on a dark page, where the ink is light and the shadow is darker than the line

"The part of a component that takes the keys when the component has the keyboard, or nothing for a node that has none"
keyboard_part(node) = nothing
keyboard_part(v::TakeoffView) = part!(() -> PlanArea(of=v), v, :area)
keyboard_part(v::ScheduleView) = chart(v)
keyboard_part(v::SketchView) = sketch_area(v)

"The nodes that `pick` is true for among those that the window last drew in the part of the page that `it` shows, in the order of the layout"
nodes_in(pick, e, it::Item) = begin
  out = SemanticUI[]
  w = window_of(e)
  drawn = w === nothing ? nothing : scene(w)
  drawn === nothing && return out
  page = node!(Document, e, :document)
  top, bottom = e.origin[2] + it.top, e.origin[2] + it.top + it.tall
  left = e.origin[1] + item_room(e, it)[1]   # a part in a column of the page has other parts beside it
  right = left + item_room(e, it)[2]
  walk(ui, inpage) = begin
    ui isa ConcreteRect || return
    node = ui.from isa GeometricUI ? ui.from.from : nothing
    inpage |= node === page
    inpage && node isa SemanticUI && node !== page && top <= ui.top + ui.height / 2 < bottom && left - 1px <= ui.left + ui.width / 2 <= right + 1px && pick(node) &&
      !any(n -> n === node, out) && push!(out, node)
    foreach(child -> walk(child, inpage), ui.children)
  end
  walk(drawn, false)
  out
end

"""
What Return does while the caret is on a part of the page as a whole: it gives
the part the keyboard, in the way that suits the part. A part with nothing to
give it to, like a line across the page, stays as it is.
"""
enter_part!(e) = begin
  b = e.buf
  run = picked(b)
  (run === nothing || isempty(e.layout)) && return e
  it = item(e, run[1])
  # A part of another page has an editor of its own, with the caret at its start
  it.content isa Live && it.content.node isa Transclusion && return (enter_shown!(it.content.node); e)
  # A plan, a schedule and a sketch have keys of their own
  views = nodes_in(n -> keyboard_part(n) !== nothing, e, it)
  isempty(views) || return (focus(keyboard_part(first(views))); e)
  # A field to type in takes the keyboard, with its text selected, as Tab gives it
  fields = nodes_in(tabstop, e, it)
  isempty(fields) || return (focus(first(fields)); tabbed!(first(fields)); e)
  # A picture, a diagram or a page of a PDF fills the window
  fills = nodes_in(n -> n isa Fillable, e, it)
  isempty(fills) || return (zoom_in!(e, first(fills).what, first(fills).parent); e)
  # Front matter shows as it's written, with the caret after its first key
  if run[1] == 1 && kinds(b)[1].lang in (MATTER, TOML_MATTER)
    b.caret = b.anchor = line_end(b, min(2, run[2]))
    touch!(e)
  elseif (kinds(b)[run[1]].lang == MATH || kinds(b)[run[1]].lang in Columns.LANGS) && run[2] > run[1]
    # A formula shows its TeX, and a `columns` block its number, with the caret at the end of its first line
    b.caret = b.anchor = line_end(b, run[1] + 1)
    touch!(e)
  elseif maths_line(b, run[1])
    # The caret goes to the end of the TeX, before the $$ that closes it
    b.caret = b.anchor = (run[1], length(rstrip(b.lines[run[1]])) - 2)
    touch!(e)
  end
  e
end
