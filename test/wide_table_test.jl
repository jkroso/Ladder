# Tests for a table that's wider than the page's text. A table is as wide as
# the text, unless a line `%%wide%%` is just above it. Then, when its columns
# don't fit across the text and the window has room beside the text, the table
# takes that room. A button beside a table puts that line in or takes it out.
# See `grid`, `table_room`, `widened` and page/wide_table.jl. Run them with
# `julia -O0 --project=. test/wide_table_test.jl`. They use a window that isn't
# on the screen. Set `LADDER_SHOTS` to a folder, and they save pictures of it there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")

"A window that isn't on the screen, on a page with `text` in it"
window(text; size=(1800px, 900px), name="page.md") = begin
  path = joinpath(dir, name)
  write(path, text)
  e = K.build_editor(path)
  e.right = false   # the outline at the right of the page is not part of these tests: see test/outline_test.jl
  w = Window(e, size=size)
  frame(w); frame(w)
  K.focus(e)
  e, w
end
const (; frames, at, click, key, shot) = drive()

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

"The same page, with a line just above the table that lets it be wider than the page's text"
const WIDE = replace(CRAMPED, "| # |" => "%%wide%%\n| # |"; count=1)

@testset "a cramped table is as wide as the page's text, though the window has room" begin
  e, w = window(CRAMPED; name="plain.md")
  @test e.width < K.text_room(e)
  i = findfirst(startswith("| # |"), e.buf.lines)
  g = K.item(e, i).content
  @test g.left == 0px && isapprox(K.num(across(g)), K.num(e.width), atol=0.01)
  # Its words wrap in their columns instead
  @test length(g.flows[2][4].lines) > 3
end

@testset "a cramped table with %%wide%% above it takes the room beside the page's text" begin
  e, w = window(WIDE)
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
  e, w = window(WIDE)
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
  # In a window with no room beside the page's text, the cramped table is as wide as the text, though it may be wider
  e, w = window(WIDE; size=(800px, 700px), name="narrow.md")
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

@testset "the line %%wide%% takes no room in the page" begin
  plain, _ = window(CRAMPED; name="plain.md")
  wide, _ = window(WIDE; name="wide.md")
  top(e) = K.item(e, findfirst(startswith("| # |"), e.buf.lines)).top
  @test top(wide) == top(plain)
  @test K.widened(wide.buf, findfirst(startswith("| # |"), wide.buf.lines))
  @test !K.widened(plain.buf, findfirst(startswith("| # |"), plain.buf.lines))
end

"The button beside a table, which shows while the mouse is over the table"
wide_button(e) = K.node!(() -> K.WideButton(), e, :wide_table)

"A place over the text of row `r`, column `c` of the table that starts on line `i`"
over_cell(e, i, r, c) = begin
  it = K.item(e, i)
  x, y = K.cell_origin(it.content, r, c)
  (K.num(e.origin[1] + x) + 6, K.num(e.origin[2] + it.top + y) + 8)
end

@testset "a button beside a cramped table lets it be wider, and makes it as wide as the page again" begin
  e, w = window(CRAMPED; name="button.md")
  i = findfirst(startswith("| # |"), e.buf.lines)
  # No button while the mouse is over the text above the table
  at(w, (K.num(e.origin[1]) + 20, K.num(e.origin[2] + K.item(e, 3).top) + 8))
  @test K.wide_table(e) === nothing
  # Over the table, the button shows beside its top right corner
  at(w, over_cell(e, i, 2, 4))
  it = K.item(e, i)
  g = it.content
  found = K.wide_table(e)
  @test found !== nothing && found[1].first == i
  r = rect(wide_button(e))
  @test isapprox(K.num(r.left), K.num(e.origin[1] + g.left + across(g) + K.FILL_OUT), atol=0.5)
  @test isapprox(K.num(r.top), K.num(e.origin[2] + it.top + K.TABLE_GAP), atol=0.5)
  shot(w, "wide button")
  # The caret is in the text below the table
  below = findfirst(==("Text below the table."), e.buf.lines)
  e.buf.caret = e.buf.anchor = (below, 4)
  # A click puts the line %%wide%% above the table, and the table takes the room beside the text
  click(w, wide_button(e))
  @test e.buf.lines[i] == "%%wide%%" && startswith(e.buf.lines[i+1], "| # |")
  wide = K.item(e, i + 1).content
  @test wide.left < 0px && across(wide) > e.width + 100px
  # The caret stays where it was in the text
  @test e.buf.caret == e.buf.anchor == (below + 1, 4)
  # With no move of the mouse, the button goes beside the wider table's corner, as near it as the window's edge makes it
  r = rect(wide_button(e))
  @test isapprox(K.num(r.left), K.num(e.origin[1] + wide.left + across(wide) + K.FILL_GAP), atol=0.5)
  # The button is still there, beside the table's new corner, for the table that now starts a line lower
  at(w, over_cell(e, i + 1, 2, 4))
  found = K.wide_table(e)
  @test found !== nothing && found[1].first == i + 1
  r = rect(wide_button(e))
  @test isapprox(K.num(r.left), K.num(e.origin[1] + wide.left + across(wide) + K.FILL_GAP), atol=0.5)
  shot(w, "wide button on")
  # ⌘Z takes the line out again, and ⇧⌘Z puts it back
  key(w, Keys.z, Keys.cmd)
  @test startswith(e.buf.lines[i], "| # |") && K.item(e, i).content.left == 0px
  key(w, Keys.z, Keys.cmd, Keys.shft)
  @test e.buf.lines[i] == "%%wide%%"
  # A second click takes the line out, and the table is as wide as the page's text again
  at(w, over_cell(e, i + 1, 2, 4))
  e.buf.caret = e.buf.anchor = (below + 1, 4)
  click(w, wide_button(e))
  @test startswith(e.buf.lines[i], "| # |") && !any(==("%%wide%%"), e.buf.lines)
  g = K.item(e, i).content
  @test g.left == 0px && isapprox(K.num(across(g)), K.num(e.width), atol=0.01)
  @test e.buf.caret == e.buf.anchor == (below, 4)
end

@testset "a table that fits across the page has no button" begin
  e, w = window("""
    # Prices

    | Name | Price |
    | --- | --- |
    | Pipe | 420 |
    """; name="fits.md")
  at(w, over_cell(e, 3, 2, 1))
  @test K.wide_table(e) === nothing
  @test rect(wide_button(e)) === nothing
end

@testset "a click on the button doesn't scroll the page to the caret" begin
  filler = join(("Paragraph $k above the table, with enough words in it to take a line or two of the page." for k in 1:40), "\n\n")
  # There's text below the table too, so the page stays long enough for the scroll when the table gets shorter
  e, w = window(filler * "\n\n" * CRAMPED * "\n" * filler; name="long.md")
  caret = e.buf.caret
  i = findfirst(startswith("| # |"), e.buf.lines)
  # The caret is at the top of the page, and the page is scrolled down to the table, far from the caret
  e.scroll.offset = K.item(e, i).top - 200px
  frames(w)
  before = e.scroll.offset
  @test before > 1000px
  at(w, over_cell(e, i, 2, 4))
  click(w, wide_button(e))
  @test e.buf.lines[i] == "%%wide%%"
  @test e.scroll.offset == before && e.buf.caret == caret
  shot(w, "wide button long page")
  # The button is beside the wide table's corner, and a click on it there doesn't scroll the page either
  click(w, wide_button(e))
  @test !any(==("%%wide%%"), e.buf.lines)
  @test e.scroll.offset == before && e.buf.caret == caret
end
