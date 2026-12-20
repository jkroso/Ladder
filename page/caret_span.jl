# Where the caret is on a page, from the top of its line to the bottom. The
# page scrolls to show it, and the outline puts its dot there.

@use "../base" exports...
@use "../blocks/sheet_view" row_top

export caret_span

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
