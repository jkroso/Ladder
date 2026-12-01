# Tests for a table that's wider than the page's text: when its columns don't
# fit across the text and the window has room beside the text, the table takes
# that room. See `grid` and `table_room`. Run them with
# `julia -O0 --project=. test/wide_table_test.jl`. They use a window that isn't
# on the screen. Set `LADDER_SHOTS` to a folder, and they save pictures of it there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")

"A window that isn't on the screen, on a page with `text` in it"
window(text; size=(1800px, 900px), name="page.md") = begin
  path = joinpath(dir, name)
  write(path, text)
  e = K.build_editor(path)
  w = Window(e, size=size)
  frame(w); frame(w)
  K.focus(e)
  e, w
end
const (; frames, at, click, shot) = drive()

"How far the text of a flow reaches across its cell"
reach(flow) = maximum(vl -> isempty(vl.segs) ? 0px : vl.segs[end].x + vl.segs[end].w, flow.lines)

"How wide a table is drawn, with the line at each side of each column"
across(g) = sum(g.widths) + 1px * (length(g.widths) + 1)

const LONG = "Every call from the script into Julia looks up the context and the function, makes a list of the arguments and splats them into the call, so each call costs far more than the work that it does."

const CRAMPED = """
# Bottlenecks

Text above the table.

| # | Bottleneck | Location | Root Cause | Proposed Fix | Expected Impact |
| --- | --- | --- | --- | --- | --- |
| A1 | Slow generic callback trampoline | `web/jsc.jl:310` | $LONG | Make a class with a function to call, and keep the function in the object, so a call goes straight to it. | Three to ten times faster calls, with nothing made on the heap |
| A2 | Strings change their encoding at every crossing | `web/jsc.jl:190` | $LONG | Keep the names that come up again and again, like length and stack, so they're made once. | Strings cross two to four times faster |

Text below the table.
"""

@testset "a cramped table takes the room beside the page's text" begin
  e, w = window(CRAMPED)
  shot(w, "wide table")
  i = findfirst(startswith("| # |"), e.buf.lines)
  g = K.item(e, i).content
  @test g isa K.Grid
  # The window is wider than the page's text, so the table has room at each side of the text
  @test e.width < K.text_room(e)
  # The table is wider than the text, and no wider than the room
  @test across(g) > e.width + 100px
  @test across(g) <= K.text_room(e) + 0.01px
  # It sticks out as far at its left as at its right
  @test g.left < 0px && isapprox(K.num(g.left), K.num(e.width - across(g)) / 2, atol=0.01)
  # Each word of each cell is still inside its cell
  for r in eachindex(g.rows), c in eachindex(g.widths)
    @test reach(g.flows[r][c]) <= g.widths[c] - K.CELL_X + 0.5px
  end
  # Its block is drawn where the table is: from the left of the text, less what sticks out
  t = only(c for c in K.node!(K.Document, e, :document).children if c isa K.Table)
  r = rect(t)
  @test isapprox(K.num(r.left), K.num(e.origin[1] + g.left), atol=0.5)
  @test isapprox(K.num(r.width), K.num(across(g)), atol=0.5)
  # Its edges keep the room that the text keeps from the window's edges
  side, space = K.page_span(e)
  @test r.left >= side + K.page_x(e) - 0.5px && r.left + r.width <= side + space - K.page_x(e) + 0.5px
  # The text above and below the table keeps the page's width
  para = K.item(e, findfirst(==("Text above the table."), e.buf.lines)).content
  @test para isa K.Flow && reach(para) < e.width
end

@testset "a click on the part of a table that sticks out puts the caret in that cell" begin
  e, w = window(CRAMPED)
  i = findfirst(startswith("| A1 |"), e.buf.lines)
  it = K.item(e, i)
  g = it.content
  r = findfirst(==(i), g.rows)
  x, y = K.cell_origin(g, r, 1)
  spot = (K.num(e.origin[1] + x) + 6, K.num(e.origin[2] + it.top + y) + 8)
  # That point is left of the page's text
  @test spot[1] < K.num(e.origin[1])
  at(w, spot)
  # The mouse is over the page there, not its text, and shows what it shows over the text
  @test hittest(w) isa K.Page
  @test cursor(hittest(w)) == :ibeam
  click(w, spot)
  @test e.buf.caret[1] == i && K.cellat(e.buf, e.buf.caret) == K.tablecells(e.buf.lines[i])[1]
  # The bar over the table is at the table's left corner, not the text's
  bar = rect(K.node!(() -> K.TableButton(action=:addrow), e, (:table, :addrow)))
  @test abs(K.num(bar.left) - K.num(e.origin[1] + g.left)) < 8
  shot(w, "wide table caret")
end

@testset "a table that fits, and a window with no room beside the text, keep the page's width" begin
  # A small table fills the width of the text, as it did
  e, w = window("""
    | Name | Price |
    | --- | --- |
    | Pipe | 420 |
    """; name="small.md")
  g = K.item(e, 1).content
  @test g.left == 0px && isapprox(K.num(across(g)), K.num(e.width), atol=0.01)
  # In a window with no room beside the page's text, the cramped table is as wide as the text
  e, w = window(CRAMPED; size=(800px, 700px), name="narrow.md")
  @test e.width == K.text_room(e)
  g = K.item(e, findfirst(startswith("| # |"), e.buf.lines)).content
  @test g.left == 0px && isapprox(K.num(across(g)), K.num(e.width), atol=0.01)
  @test length(g.flows[2][4].lines) > 3
  # The window grows, and the table takes the room that it gains, though the text keeps its width
  w.size = typeof(w.size)(1800px, 700px)
  frames(w)
  wide = K.item(e, findfirst(startswith("| # |"), e.buf.lines)).content
  @test wide.left < 0px && across(wide) > e.width + 100px
  @test length(wide.flows[2][4].lines) < length(g.flows[2][4].lines)
  # It shrinks back when the window does
  w.size = typeof(w.size)(800px, 700px)
  frames(w)
  @test K.item(e, findfirst(startswith("| # |"), e.buf.lines)).content.left == 0px
end

@testset "a table in a column keeps to the column" begin
  e, w = window("""
    # Two columns

    ```columns
    2
    ```

    | # | Root Cause | Proposed Fix |
    | --- | --- | --- |
    | A1 | $LONG | $LONG |

    The second column.
    """; name="columns.md")
  i = findfirst(startswith("| # |"), e.buf.lines)
  g = K.item(e, i).content
  s = K.laid_columns(e)
  # Laid out for its column, and placed at the column's left edge
  @test g.left >= 0px
  @test isapprox(K.num(across(g)), K.num(s.columns[1].wide), atol=0.01)
end
