# The caret's glide: the caret moves to its new place in a short time, and doesn't jump there

@use "github.com/jkroso/MiniFB.jl/skia" rectangle
@use "github.com/jkroso/MiniFB.jl"... onfiledrop onscroll
@use "github.com/jkroso/UI.jl" padding background border shadow Shadow BorderSide BorderStyle Radius rgb pt mm px Container Box Stack Column Row Scroll ScrollbarMode scroll_into_view! Image Wedge Text TextAlign width height GrowType Alignment radius ConcreteText ConcreteRect font describe window_of draw ui paint_key paint_bounds paint_dirty
@use "github.com/jkroso/UI.jl/Interface/objc" sel
@use "../markdown" Kind
@use Colors: RGBA
@use "../base" exports...
@use "../code/julia_levels" exports...
@use "../files/file_view" exports...
@use "../blocks/sleep" snap_blocks! snaps_waiting
@use "../blocks/sheet_view" exports...
@use "../blocks/check_view" exports...
@use "../folders/git_page" exports...
@use "./page_extras" exports...
@use "../code/check_fails" exports...
@use "./drag_number" exports...
@use "../blocks/day_view" exports...
@use "../blocks/day_view" page_then
@use "./marked_things" pointed_marks
@use "../code/givers" exports...
@use "./editing" exports...
@use "./block_band" exports...
@use "../files/bytes_view" draw_bytes
@use "../agent/page" typing_to_agent

export GLIDE_TIME, SHADE, carets, glide!, glide_to!, glided, gliding, margin, selection_boxes,
       shade_line, within_code

# --- the caret's glide ------------------------------------------------------------------
#
# When you type, or press a key that takes the caret a step, the caret doesn't
# jump to its new place. It moves there in a short time, fast at first and then
# slower, and its height changes on the way. A caret that's sent somewhere else
# before it arrives goes on from where it is. A step is a character, a word or
# a line: what the arrow keys do, with ⌥ or without.
#
# Anything else that moves the caret puts it at its new place at once: a click,
# a drag, a key that goes to the end of the line or of the page, a link to a
# heading. So does a page that's laid out again, because the window changed
# its width, say, and a page that has just opened. The settings page turns the
# glide off.

const GLIDE_TIME = 0.07   # seconds the caret takes to get to a new place

"Where a caret is at the time `now`: its left, its top and its height"
glided(g::Glide, now) = begin
  t = clamp((now - g.left_at) / GLIDE_TIME, 0.0, 1.0)
  g.from .+ (g.to .- g.from) .* (1 - (1 - t)^3)   # fast at first, then slower
end

"True while a caret of the page is on its way to a new place"
gliding(e, now=time()) = any(g -> g.from != g.to && now - g.left_at < GLIDE_TIME, values(e.glides))

"""
Where to draw the caret numbered `slot` at the time `now`, when its place in
the text is at `to` on the page. A caret that a step or a change to the text
gave a new place sets off for it from where it's drawn now.
"""
glide_to!(e, slot, to, now=time()) = begin
  b = e.buf
  key = (b.caret, b.version)
  g = get(e.glides, slot, nothing)
  if g !== nothing && e.glide && g.buf == objectid(b)
    if g.key == key
      # The same place in the text, at the same place on the page: it goes on with its move
      maximum(abs, g.to .- to) < 0.01 && return glided(g, now)
    elseif e.by_step || g.key[2] != b.version
      g.from, g.to, g.left_at, g.key = glided(g, now), to, now, key
      return g.from
    end
  end
  e.glides[slot] = Glide(to, to, now, objectid(b), key)
  to
end

"Turn the caret's glide on or off"
glide!(e, on::Bool) = (e.glide = on; save_settings!(e); rerun!(e, :glide); e)

const GHOST = 0.4   # how much of its colour the caret and the selection keep while you type to the agent

"""
The colour of what's selected on the page of `e`. While you type to the agent
beside the page, the selection is a ghost of itself: it goes to the agent
with your words, but keys don't reach it.
"""
selected_colour(e) = (c = colours.select; typing_to_agent(e) ? RGBA(c.r, c.g, c.b, c.alpha * GHOST) : c)

"""
Draw the caret at column `col` of `f`, whose top left corner is at (x, y). It
shows while the page has the keyboard. While you type to the agent beside the
page, a ghost of it shows where it is, faint and still, as the agent is told
where it is.
"""
caret(ctx, e, f::Flow, x, y, col) = begin
  w = window_of(e)
  w === nothing && return
  ghost = w.focus !== e && typing_to_agent(e)
  (w.focus === e || ghost) || return
  k, cx = spot(f, col)
  high = f.size * 1.25
  left, top = e.origin
  at = glide_to!(e, e.gliding, (num(x + cx - left), num(y + line_top(f, k) + (f.lines[k].high - high)/2 - top), num(high)))
  g = e.glides[e.gliding]
  moving = g.from != g.to && time() - g.left_at < GLIDE_TIME
  # The window draws each frame as soon as it can until the caret arrives
  moving && (w.animating = true)
  cx0, cy0, ch = left + px(at[1]) - 0.75px, top + px(at[2]), px(at[3])
  # Anchor OS IME / press-and-hold accents / emoji pickers to the active primary caret
  !ghost && e.gliding == 1 && isopen(w) && set_ime_rect!(w, cx0, cy0, 1.5px, ch)
  # A caret that's moving doesn't blink, and nor does a ghost
  since = time() - e.blink
  (ghost || moving || since < 0.5 || mod(since - 0.5, 1.0) >= 0.5) || return
  rectangle(ctx, cx0, cy0, 1.5px, ch, background=ghost ? RGBA(colours.ink, GHOST) : colours.ink, border=0px)
end

"True when the caret is currently on in its blink cycle at `now`."
@inline caret_shows_now(e, ghost::Bool, now::Float64) = begin
  ghost && return true
  since = now - e.blink
  since < 0.5 || mod(since - 0.5, 1.0) >= 0.5
end

"Compute the caret visibility, padded bounding rect, and glide state for Flow `f` at `(origin_x, origin_y)`."
flow_caret_info(e, b::Buffer, f::Flow, origin_x::px, origin_y::px, text_left::px, text_top::px, on::Bool, now::Float64) = begin
  k, cx = spot(f, b.caret[2])
  high = f.size * 1.25
  to_x = num(origin_x + cx)
  to_y = num(origin_y + line_top(f, k) + (f.lines[k].high - high) / 2)
  to_h = num(high)
  x0 = num(text_left) + to_x - 0.75
  y0 = num(text_top) + to_y
  x1, y1 = x0 + 1.5, y0 + to_h
  moving = false
  g = get(e.glides, 1, nothing)
  if g !== nothing && e.glide && g.buf == objectid(b)
    will_start = g.key != (b.caret, b.version) && (e.by_step || g.key[2] != b.version)
    in_flight = g.from != g.to && now - g.left_at < GLIDE_TIME
    if will_start || in_flight
      moving = true
      cur_at = glided(g, now)
      gx0 = num(text_left) + cur_at[1] - 0.75
      gy0 = num(text_top) + cur_at[2]
      gx1 = gx0 + 1.5
      gy1 = gy0 + cur_at[3]
      x0 = min(x0, gx0); y0 = min(y0, gy0)
      x1 = max(x1, gx1); y1 = max(y1, gy1)
      if in_flight
        tx0 = num(text_left) + g.to[1] - 0.75
        ty0 = num(text_top) + g.to[2]
        x0 = min(x0, tx0); y0 = min(y0, ty0)
        x1 = max(x1, tx0 + 1.5); y1 = max(y1, ty0 + g.to[3])
      end
    end
  end
  (on || moving, (x0 - 3.0, y0 - 3.0, (x1 - x0) + 6.0, (y1 - y0) + 6.0), moving)
end

"Compute the document caret visibility, padded bounding rect, and glide state, or `:complex` for Grid carets."
doc_caret_info(e, text_left::px, text_top::px, now::Float64) = begin
  b = e.buf
  (caretless(b) || readonly(b)) && return (false, nothing, false)
  w = window_of(e)
  w === nothing && return (false, nothing, false)
  ghost = w.focus !== e && typing_to_agent(e)
  (w.focus === e || ghost) || return (false, nothing, false)
  (isempty(e.layout) || isempty(e.shown)) && return (false, nothing, false)
  on = caret_shows_now(e, ghost, now)
  for it in @view e.layout[e.shown]
    if it.content isa Grid
      gridcell(it.content, b.caret) === nothing || return :complex
    elseif it.content isa Sheet
      s = it.content
      r = findfirst(==(b.caret[1]), s.rows)
      r === nothing && continue
      f, dx = cellflow(s, r, nearest(s.cells[r], b.caret[2]))
      return flow_caret_info(e, b, f, item_room(e, it)[1] + dx, it.top + row_top(s, r), text_left, text_top, on, now)
    elseif it.first == b.caret[1] && it.content isa Flow
      return flow_caret_info(e, b, it.content, 0px, it.top, text_left, text_top, on, now)
    end
  end
  (false, nothing, false)
end

paint_bounds(d::Document, ui::ConcreteRect) = begin
  e = editor(d)
  (0.0, num(ui.top), num(window_size(e)[1]), num(ui.height))
end

"Full-width horizontal band covering source line `line` (or the edited row of its sheet) in `d`, or nothing if unavailable."
doc_line_band(e::Editor, text_top::px, line::Int) = begin
  (isempty(e.layout) || !(1 <= line <= length(e.buf.lines))) && return nothing
  it = item(e, line)
  w, _ = window_size(e)
  if it.first == line && it.last == line
    return (0.0, num(text_top + it.top) - 2.0, num(w), num(it.tall) + 4.0)
  elseif it.content isa Sheet
    s = it.content
    r = findfirst(==(line), s.rows)
    r === nothing && return (0.0, num(text_top + it.top) - 2.0, num(w), num(it.tall) + 4.0)
    return (0.0, num(text_top + it.top + row_top(s, r)) - 2.0, num(w), num(s.heights[r]) + 4.0)
  end
  nothing
end

"Sheet layout geometry signature for the caret's sheet (if any), so column-width or height changes trigger a full repaint."
doc_sheet_geom(e::Editor, line::Int) = begin
  (isempty(e.layout) || !(1 <= line <= length(e.buf.lines))) && return nothing
  it = item(e, line)
  it.content isa Sheet || return nothing
  s = it.content
  (it.first, it.last, it.tall, s.name_w, s.left, s.right, length(s.rows))
end

folder_document(e) = e.buf.view == :file && haskey(e.nodes, (:folder_table, e.buf.path))

# Keep the paint key's type stable as the caret leaves or enters the
# viewport. Otherwise Julia compiles a new paint_dirty for each transition.
struct CaretBounds
  rect::Union{Nothing,NTuple{4,Float64}}
end

paint_key(d::Document, ui::ConcreteRect) = begin
  e = editor(d)
  b = e.buf
  text_left = ui.left + e.spill
  text_top = ui.top
  e.origin = (text_left, text_top)
  b.view == :markdown && note_peek!(e)
  now = time()
  if !isempty(fresh(e)) || snaps_waiting(e) || !isempty(b.others) ||
     bytes_page(b) || block_selection(b) !== nothing || picked(b) !== nothing ||
     gone_now(e) !== nothing || page_band(e).from !== nothing ||
     page_then(e) !== nothing || shown_steps(e) !== nothing ||
     !isempty(state_of(e, ChecksState).found) || has_comments(e) ||
     !isempty(found(e))
    return :always
  end
  # The folder paints its own rows and selection. Leave the document
  # transparent so a scroll can match the rows that remain in view.
  folder_document(e) && !selecting(b) && sideways(e) == 0px && return :none
  ci = doc_caret_info(e, text_left, text_top, now)
  ci === :complex && return :always
  caret_on, caret_rect, moving = ci
  w = window_of(e)
  win_focus = w !== nothing && w.focus === e
  ghost = w !== nothing && !win_focus && typing_to_agent(e)
  # Of all that's drawn here, only the mark on the words under the mouse while ⌘ is held follows the mouse and the keys:
  # see `mark_clickable`. What else does, like the byte under the mouse, is drawn on every frame, as the test above says.
  # So a mouse that moves over the page, or a key that goes down, draws nothing of the page again.
  pointing = w !== nothing && only_held(w, Keys.cmd) ? (w.mouse, e.popup) : nothing
  has_pair = !(caretless(b) || readonly(b)) && win_focus && caret_pair(e) !== nothing
  # The band is kept from the top of the text, not of the window. A part of the page that only moved, as in a list
  # that scrolls, keeps its key then, so the window can move what it drew and not draw it again. See `paint_dirty`.
  line_rect = doc_line_band(e, 0px, b.caret[1])
  sheet_geom = doc_sheet_geom(e, b.caret[1])
  ks_id = objectid(kinds(b))
  (env=(objectid(b), b.path, b.view, b.reading, b.plain,
        e.width, e.theme, e.look, e.spill, sideways(e), e.shade, e.numbers, e.guide,
        e.spelling, SPELL_EPOCH[], win_focus, ghost, pointing,
        colours.bg, colours.ink, colours.select, colours.line, colours.dim, colours.accent),
   ver=b.version,
   nlines=length(b.lines),
   caret=b.caret,
   anchor=b.anchor,
   has_pair=has_pair,
   ks_id=ks_id,
   opens=Same(string_opens(b)),
   line_rect=line_rect,
   sheet_geom=sheet_geom,
   scroll=e.scroll.offset,
   marks=pointed_marks(e),
   caret_on=caret_on,
   caret_bounds=CaretBounds(caret_rect),
   glide_t=moving ? now : 0.0)
end

"What two keys share when they hold the same thing, which isn't compared part by part"
struct Same{T}
  it::T
end

"True when the lines of a file but line `i` have the colours that they had: `was` and `now` are what `string_opens` gave"
same_colours(was, now, i::Int) = was === now || begin
  a, b = was.it, now.it
  length(a) == length(b) && same_chars(a, 1, b, 1, i - 1) && same_chars(a, i + 1, b, i + 1, length(a) - i)
end

# The mouse over a row of a table marks the same thing in the rest of the page: only the marks that come and go are
# drawn again, so a page that scrolls under the mouse doesn't draw all of itself as each table goes by.
paint_dirty(d::Document, ui::ConcreteRect, prev, cur) = begin
  out = text_dirty(d, ui, prev, cur)
  (out === nothing || prev.marks == cur.marks) && return out
  left, top = num(ui.left + editor(d).spill), num(ui.top)
  [out; [(left + x, top + y, wide, tall) for ((x, y, wide, tall), _) in symdiff(prev.marks, cur.marks)]]
end

"What of the page's text is to be drawn again, less its marks of `pointed_marks`, or nothing when that's all of it"
text_dirty(d::Document, ui::ConcreteRect, prev, cur) = begin
  (prev isa NamedTuple && cur isa NamedTuple && prev.env == cur.env) || return nothing
  was, now = prev.caret_bounds.rect, cur.caret_bounds.rect
  same_doc_state = prev.ver == cur.ver && prev.caret == cur.caret && prev.anchor == cur.anchor && prev.has_pair == cur.has_pair
  if same_doc_state
    if prev.scroll == cur.scroll
      out = NTuple{4,Float64}[]
      was !== nothing && push!(out, was)
      now !== nothing && now != was && push!(out, now)
      return out
    end
    if prev.caret_on == cur.caret_on && prev.glide_t == 0.0 && cur.glide_t == 0.0
      if now !== nothing
        e = editor(d)
        w = window_of(e)
        if w !== nothing && isopen(w) && w.focus === e
          r = now
          set_ime_rect!(w, px(r[1] + 3.0), px(r[2] + 3.0), px(max(1.5, r[3] - 6.0)), px(max(1.0, r[4] - 6.0)))
        end
      end
      return NTuple{4,Float64}[]
    end
    out = NTuple{4,Float64}[]
    now !== nothing && push!(out, now)
    if was !== nothing
      dy = num(prev.scroll - cur.scroll)
      shifted = (was[1], was[2] + dy, was[3], was[4])
      shifted != now && push!(out, shifted)
    end
    return out
  end
  # Line-scoped dirty rects for collapsed-caret moves, caret glides, and single-line edits without height/scroll/syntax shifts
  (prev.scroll == cur.scroll && prev.caret == prev.anchor && cur.caret == cur.anchor &&
   !prev.has_pair && !cur.has_pair && prev.nlines == cur.nlines &&
   prev.ks_id == cur.ks_id && same_colours(prev.opens, cur.opens, cur.caret[1]) &&
   prev.line_rect !== nothing && cur.line_rect !== nothing) || return nothing
  e = editor(d)
  b = e.buf
  if prev.ver != cur.ver
    # Single-line edit whose height and syntax state did not shift any other line
    (prev.caret[1] == cur.caret[1] && prev.line_rect[4] == cur.line_rect[4] && prev.sheet_geom == cur.sheet_geom) || return nothing
    ch = change_since(b, prev.ver, prev.nlines)
    (ch !== nothing && !ch.lookback && ch.head + ch.tail >= cur.nlines - 1) || return nothing
  end
  out = NTuple{4,Float64}[]
  was !== nothing && push!(out, was)
  now !== nothing && now != was && push!(out, now)
  if prev.ver != cur.ver || prev.caret[1] != cur.caret[1]
    # The bands are kept from the top of the text: see `paint_key`. A page that moved has its whole box drawn again anyway.
    on_screen((x, y, wide, tall)) = (x, y + num(ui.top), wide, tall)
    push!(out, on_screen(prev.line_rect))
    cur.line_rect != prev.line_rect && push!(out, on_screen(cur.line_rect))
  end
  out
end

# The caret and the selection are drawn over the text, once it has been placed
draw(ctx, size, ui::ConcreteRect, d::Document) = begin
  e = editor(d)
  b = e.buf
  snap_blocks!(ctx, e, ui)   # the picture of a costly block, drawn again by itself: see blocks/sleep.jl
  # The box takes in the parts that are wider than the text: see `spill`. What's drawn here goes by the text's own box.
  e.spill > 0px && (ui = ConcreteRect(left=ui.left + e.spill, top=ui.top, width=ui.width - 2e.spill, height=ui.height, children=ui.children, from=ui.from))
  e.origin = (ui.left, ui.top)
  tint_new(ctx, e, ui)
  draw_bytes(ctx, e, ui)   # what a page of bytes marks: the byte under the mouse, the bytes that changed, and so on
  # Blocks that are selected as whole blocks each have a box of their own, and the text in them has none
  colour = selected_colour(e)
  fill_blocks(ctx, e, ui, colour) || fill_selection(ctx, selection_boxes(ctx, e, ui), colour)
  with_others(() -> fill_selection(ctx, selection_boxes(ctx, e, ui), colour), b)
  outline_same_word(ctx, e, ui)
  mark_pointed(ctx, e, ui)
  underline_scrubs(ctx, e, ui)
  mark_clickable(ctx, e, ui)
  note_peek!(e)   # the card of a footnote whose number the mouse is on
  mark_checks(ctx, e, ui)
  mark_steps(ctx, e, ui)
  ring_part(ctx, e, ui)
  annotate(ctx, e, ui)
  mark_commented(ctx, e, ui)
  glow_bracket_pair(ctx, e, ui)
  # A file that's only shown has a selection and no caret. So has a page that's never changed.
  if !(caretless(b) || readonly(b))
    # Each caret has a number, so that it moves from its own last place. When there are more carets or fewer, the others start again.
    n = 1 + length(others(b))
    n == e.carets || (filter!(kv -> kv.first == 1, e.glides); e.carets = n)
    e.gliding = 1
    carets(ctx, e, ui)
    with_others(() -> (e.gliding += 1; carets(ctx, e, ui)), b)
    e.gliding = 1
  end
  e.by_step = false   # the step has been drawn. What moves the caret next may be a click.
  veil_later(ctx, e, ui)
  margin(ctx, e, ui)
  draw_band(ctx, e)   # the box of a drag in the margin, over the text
end

"""
True when the selection is all in one code block, or in a file of code. The
space to the left of the code is the block's padding. There's no line outside
the block for the selection to line up with, so that space gets no colour.
"""
within_code(b::Buffer) = begin
  lo, hi = selection(b)
  kinds(b)[lo[1]].kind in (Kind.code, Kind.fence) && hi[1] <= codeblock(b, lo[1])[2]
end

"""
The boxes that cover the selection on the page, whose text is at `ui`. The
part of it that's in the cells of a table is filled here, a cell at a time.
"""
selection_boxes(ctx, e, ui) = begin
  b = e.buf
  selecting(b) || return Rect[]
  # A source selection is independent of the caret blink. Keep only one
  # visible set of rectangles. Grids also paint cells here and must always run.
  key = if (e.layout isa FileLayout || (e.layout isa PageLayout && e.layout.all_static)) && isempty(b.others)
    (b.version, b.anchor, b.caret, e.shown, e.width, ui.left, ui.top)
  end
  pc = page_cache(e, b)
  if key !== nothing
    old = pc.selection_boxes
    old !== nothing && old.layout.value === e.layout && old.key == key && return old.rects::Vector{Rect}
  end
  # A line takes in the space left of its text only when the selection came into it from the line above
  margins = !within_code(b)
  # The selection goes under the caret, as one shape for each run of lines that touch
  rects = Rect[]
  for it in @view e.layout[e.shown]
    top = ui.top + it.top
    across, wide = item_room(e, it)   # an item in a column of the page starts at the column's left edge, and is as wide as the column
    left = ui.left + across
    if it.content isa Grid
      g = it.content
      if b.caret[1] != b.anchor[1]
        # A selection that covers several lines takes each row whole
        lo, hi = selection(b)
        y = top + TABLE_GAP
        lo[1] < it.first && hi[1] >= it.first && push!(rects, (num(left), num(top), num(left + 7px), num(y)))
        y += g.head   # a spreadsheet's row of letters isn't part of the text, so it's never selected
        for (r, i) in enumerate(g.rows)
          h = g.heights[r] + (r == length(g.rows) ? 2px : 1px)
          lo[1] <= i <= hi[1] && push!(rects, (num(left), num(y), num(left + wide), num(y + h)))
          y += h
        end
        lo[1] <= it.last && hi[1] > it.last && push!(rects, (num(left), num(y), num(left + 7px), num(y + TABLE_GAP)))
        continue
      end
      for (r, i) in enumerate(g.rows), (c, cell) in enumerate(g.cells[r])
        sel = selected(b, i)
        (sel !== nothing && sel[1] < cell.limit && sel[2] > cell.lo) || continue
        x, y = cell_origin(g, r, c)
        fill_selection(ctx, marks(g.flows[r][c], ui.left + x, top + y, (max(sel[1], cell.lo), min(sel[2], cell.limit), false), margin=false), selected_colour(e))
      end
    elseif it.content isa Sheet
      append!(rects, marks(e, it, it.content, left, top))
    elseif it.content isa Live
      # A live block is selected whole
      lo, hi = selection(b)
      selecting(b) && lo[1] <= it.first && hi[1] >= it.last &&
        push!(rects, (num(left), num(top), num(left + wide), num(top + it.tall)))
    else
      sel = selected(b, it.first)
      sel === nothing || append!(rects, marks(it.content, ui.left, top, sel, margin=margins && selection(b)[1][1] < it.first, edge=across))
    end
  end
  key === nothing || (pc.selection_boxes = (layout=WeakRef(e.layout), key=key, rects=rects, path=b.path))
  rects
end

"""
Draw the numbers of the lines, and the bars beside the lines that just changed,
in the room on the left of the text. The text of a page that's scrolled to the
right goes under that room, so the room is filled with the page's colour first.
"""
margin(ctx, e, ui) = begin
  across = sideways(e)
  left = ui.left + across   # where the text starts when it isn't scrolled
  room = PAGE_X + gutter(e)
  across > 0px && rectangle(ctx, left - room, ui.top, room, ui.height, background=colours.bg, border=0px)
  shade_line(ctx, e, left - room, ui.top)
  draw_numbers(ctx, e, left, ui.top)
  draw_fresh(ctx, e, left, ui.top)
  draw_diff_bars(ctx, e, left, ui.top)
end

const SHADE = 0.05   # how much of the colour of the text the shade of the caret's line has

"""
Shade the line that the caret is on, from `x` to the right edge of the window,
in a file of code whose settings ask for it. The shade is faint, so the text
shows through it. There's none while text is selected.
"""
shade_line(ctx, e, x, top) = begin
  b = e.buf
  (e.shade && numbered(b) && !caretless(b) && !readonly(b) && !selecting(b) && !isempty(e.layout)) || return
  it = item(e, b.caret[1])
  w, _ = window_size(e)
  rectangle(ctx, x, top + it.top, w - x, it.tall, background=RGBA(colours.ink, SHADE), border=0px)
end

"Draw the caret on the page, whose text is at `ui`"
carets(ctx, e, ui) = begin
  b = e.buf
  picked(b) === nothing || return   # a line round the part shows where the caret is
  block_selection(b) === nothing || return   # blocks that are selected as whole blocks have no caret in them
  for it in @view e.layout[e.shown]
    top = ui.top + it.top
    if it.content isa Grid
      g = it.content
      at = gridcell(g, b.caret)
      at === nothing && continue
      isspread(g) && b.caret[1] == b.anchor[1] && ring(ctx, g, at, ui.left, top)
      r, c = at
      x, y = cell_origin(g, r, c)
      caret(ctx, e, g.flows[r][c], ui.left + x, top + y, b.caret[2])
      continue
    end
    it.content isa Sheet && caret(ctx, e, it.content, ui.left + item_room(e, it)[1], top)
    it.first == b.caret[1] && it.content isa Flow && caret(ctx, e, it.content, ui.left, top, b.caret[2])
  end
end
