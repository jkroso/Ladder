# Where the caret is on a page, from the top of its line to the bottom. The
# page scrolls to show it, and the outline puts its dot there, till you scroll
# the page.

@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/UI.jl" px
@use "../base" exports...
@use "../blocks/sheet_view" row_top

export caret_span, caret_left, leave_caret!, keep_caret!, to_caret!

"""
What a window keeps to tell a scroll of yours from a move of the caret. `left`
is true from when you scroll the page till the caret next moves: you look at
another place then, so the outline's dot doesn't stay at the caret. `caret`
and `offset` are the caret and the scroll as the last frame left them.
"""
@def mutable struct CaretLeft
  left::Bool = false
  caret::Any = nothing
  offset::px = 0px
end

"The text that the window of `e` shows, with its caret and its anchor"
caret_place(e) = (objectid(e.buf), e.buf.caret, e.buf.anchor)

"True when you've scrolled the page of `e` since its caret last moved"
caret_left(e) = state_of(e, CaretLeft).left

"""
See, as a frame starts, if you scrolled the page since the last frame. Ladder
scrolls the page itself only while it makes a frame, as when it shows the
caret or glides to a heading, so a scroll between two frames is yours.
"""
leave_caret!(e) = begin
  s = state_of(e, CaretLeft)
  s.caret == caret_place(e) && s.offset != e.scroll.offset && (s.left = true)
  nothing
end

"Keep the caret and the scroll of `e` for `leave_caret!`, after all in a frame that moves either"
keep_caret!(e) = begin
  s = state_of(e, CaretLeft)
  now = caret_place(e)
  s.caret == now || (s.left = false)
  s.caret, s.offset = now, e.scroll.offset
  nothing
end

"You typed or clicked at the caret of `e`, so you're there again, even when it was there before"
to_caret!(e) = begin
  s = state_of(e, CaretLeft)
  s.left, s.offset = false, e.scroll.offset
  nothing
end

"""
How far down the text of the page of `e` the caret is, from the top of its
line to the bottom, in px. In a table or a sheet, that's the caret's line or
row. A part that has no lines of text, or that the caret picks as a whole,
is all of it.
"""
caret_span(e) = begin
  line, col = e.buf.caret
  it = item(e, line)
  c = it.content
  if c isa Flow && !isempty(c.lines)
    k = spot(c, col)[1]
    top = it.top + line_top(c, k)
    (top, top + c.lines[k].high)
  elseif c isa Grid && !isempty(c.rows)
    at = gridcell(c, (line, col))
    if at !== nothing
      r, col_i = at
      f = c.flows[r][col_i]
      k = spot(f, col)[1]
      top = it.top + cell_origin(c, r, col_i)[2] + line_top(f, k)
      (top, top + f.lines[k].high)
    else
      r = clamp(searchsortedfirst(c.rows, line), 1, length(c.rows))
      top = it.top + TABLE_GAP + c.row_y[r]
      (top, top + c.heights[r])
    end
  elseif c isa Sheet && !isempty(c.rows)
    r = clamp(line - it.first, 1, length(c.rows))
    top = it.top + row_top(c, r)
    (top, top + c.heights[r])
  else
    (it.top, it.top + it.tall)
  end
end
