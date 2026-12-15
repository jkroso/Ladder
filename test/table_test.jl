# Tests for a table in a page: how its columns share the width of the page. See
# `grid` in main.jl. Run them with `julia -O0 --project=. test/table_test.jl`.
# They use a window that isn't on the screen.

@use Test: @test, @testset
@use "../main" => K
@use "../page/caret_span" caret_span
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")

"A window that isn't on the screen, on a file with `text` in it"
window(text; name="page.md") = begin
  path = joinpath(dir, name)
  write(path, text)
  e = K.build_editor(path)
  e.right = false   # the outline at the right of the page is not part of these tests: see test/outline_test.jl
  # A window with no room beside the page's text, so a table is no wider than the text: see wide_table_test.jl
  w = Window(e, size=(800px, 700px))
  frame(w); frame(w)
  e, w
end

"The text of each line on screen of a flow"
words(flow) = [join(seg.text for seg in vl.segs) for vl in flow.lines]

"How far the text of a flow reaches across its cell. The space at the end of a line may hang past the edge, so it doesn't count."
reach(flow) = maximum(vl -> isempty(vl.segs) ? 0px : vl.segs[end].x + K.measure(vl.segs[end].face, rstrip(vl.segs[end].text)), flow.lines)

@testset "a table too wide for the page wraps its long text, and cuts no word short" begin
  # The list of a folder on a blog: a long description, and two columns of days
  e, w = window("""
    | Name | Description | Created | Modified |
    | --- | --- | --- | --- |
    | [Book Reviews](a.md) | I try and write notes on all the books I read. Sometimes I actually do, and sometimes I write a lot more than notes | 2026-03-18 | 2026-11-24 |
    | [Politics and Economics](b.md) | The allocation of resources within society | 2025-07-03 | 2026-10-04 |
    """)
  g = K.item(e, 1).content
  @test g isa K.Grid && length(g.widths) == 4
  # The columns fill the page
  @test isapprox(K.num(sum(g.widths)), K.num(e.width) - 5, atol=0.01)
  for r in 1:3, c in 1:4
    f = g.flows[r][c]
    # Each word of each cell is inside its cell
    @test reach(f) <= g.widths[c] - K.CELL_X + 0.5px
  end
  # A day is on one line, and so is the name of a column
  @test words(g.flows[2][3]) == ["2026-03-18"] && words(g.flows[2][4]) == ["2026-11-24"]
  @test words(g.flows[1][4]) == ["Modified"]
  # The description takes the room that's left, and wraps
  @test length(g.flows[2][2].lines) > 1 && g.widths[2] == maximum(g.widths)
end

@testset "a line never breaks between a number and its unit, or at a no-break space" begin
  @test K.unbreakable("about 58,880 m² of floor") == ["about ", "58,880 m² ", "of ", "floor"]
  @test K.unbreakable("20 °C, or 2 kWh/yr.") == ["20 °C, ", "or ", "2 kWh/yr."]
  # A word after a number that isn't a unit can still go onto the next line
  @test K.unbreakable("5 people") == ["5 ", "people"]
  @test K.unbreakable("Freight\u00a0&\u00a0storage bays") == ["Freight\u00a0&\u00a0storage ", "bays"]
  # Part of the table of buildings in a page about a town. Its Floor column was as wide as "64,650 m²" needs,
  # but each m² went onto a line of its own: a cell's text had one padding less room than its column gives it.
  e, w = window("""
    | Building | Modules | Floor | Retail hall | Residents |
    |---|---:|---:|---|---:|
    | Electronics tinkerers II | 5 | 30,000 m² | supermarket of 1,190 m² | 357 |
    | Readers & writers II | 2 | 13,220 m² |  | 162 |
    | Electronics tinkerers II | 11 | 64,650 m² | furniture\u00a0showroom of 2,520 m² | 774 |
    """)
  g = K.item(e, 1).content
  @test g isa K.Grid && length(g.widths) == 5
  # The table is cramped, so the longest text wraps
  @test length(g.flows[2][1].lines) > 1 && length(g.flows[4][4].lines) > 1
  @test words(g.flows[2][3]) == ["30,000 m²"] && words(g.flows[3][3]) == ["13,220 m²"] && words(g.flows[4][3]) == ["64,650 m²"]
  # In the Retail hall column, no line starts with a unit, and the no-break space keeps "furniture showroom" on one line
  for r in 2:4
    @test !any(l -> startswith(l, "m²"), words(g.flows[r][4]))
  end
  @test startswith(words(g.flows[4][4])[1], "furniture\u00a0showroom")
  # Each cell's text ends one padding from the right side of its column
  for r in 1:4, c in 1:5
    @test reach(g.flows[r][c]) <= g.widths[c] - K.CELL_X + 0.5px
  end
end

@testset "a click goes to the row under it, even under a tall row whose first cell is short" begin
  # The table of tools in a page about heat loss. Its second row is four lines tall, but its first cell is one line,
  # in the middle of the row. A click on the last row put the caret in the second row.
  e, w = window("""
    | Tool | What it is | Why not first |
    | --- | --- | --- |
    | EnergyPlus | The standard program for building energy. It models the sun on every surface, the ground and real weather files. | It is a large install, and each run needs a long input file. |
    | ISO 52016-1 | The standard hourly method, which is simpler than EnergyPlus. | It needs the layers of each wall, roof and floor, which a plan does not have yet. A wall model could replace the "one lump" here later. |
    | ModelingToolkit | The open Julia library under Dyad. | It is heavy for a linear model, as above. |
    """)
  it = K.item(e, 1)
  g = it.content
  @test g isa K.Grid && length(g.rows) == 4
  # The first cell of the second row of tools is shorter than its row
  @test K.tall(g.flows[3][1]) < g.heights[3] / 2
  # A point near the top or the bottom of each cell is on that cell's row
  for r in eachindex(g.rows), c in eachindex(g.widths)
    x = e.origin[1] + K.cell_origin(g, r, c)[1] + 4px
    top = e.origin[2] + it.top + K.TABLE_GAP + g.head + 1px * r + sum(g.heights[1:r-1], init=0px)
    for y in (top + 3px, top + g.heights[r] - 3px)
      @test K.locate(e, (x, y))[1] == g.rows[r]
    end
  end
end

@testset "selecting text in a table taller than the window keeps the page still" begin
  above = join(("Paragraph $i above the table." for i in 1:12), "\n\n")
  rows = join(("| R$i | 1 | 0.83 USD | Vishay MB6S-E3/80 | Description of part $i, with enough words to take two lines in the table. |" for i in 1:25), "\n")
  e, w = window(above * "\n\n| Ref | Qty | Each | Buy this | What matches |\n| --- | --- | --- | --- | --- |\n" * rows * "\n"; name="tall.md")
  (; frames, at, press, release) = drive(w, pressed=1)
  first_row = findfirst(startswith("| Ref |"), e.buf.lines)
  it = K.item(e, first_row)
  g = it.content
  @test g isa K.Grid && it.tall > e.scroll.viewport
  # Start scrolled to the top of the table, then drag across one cell's text
  start_scroll = K.PAGE_TOP + it.top - 30px
  e.scroll.offset = start_scroll
  frames()
  r, c = 5, 4
  x, y = K.cell_origin(g, r, c)
  sx = K.num(e.origin[1] + x) + 12
  sy = K.num(e.origin[2] + it.top + y) + 8
  press((sx, sy))
  @test e.scroll.offset == start_scroll
  @test e.buf.caret[1] == g.rows[r]
  for dx in (20, 40, 60, 80)
    at((sx + dx, sy))
    @test e.scroll.offset == start_scroll
    @test e.buf.caret[1] == g.rows[r] && e.buf.anchor[1] == g.rows[r]
  end
  release()
  # caret_span gives the caret's line inside the cell, not the whole table
  lo, hi = caret_span(e)
  @test hi - lo < g.heights[r] && lo >= it.top + K.TABLE_GAP + g.row_y[r] && hi <= it.top + K.TABLE_GAP + g.row_y[r] + g.heights[r]
  # Clicking a row near the bottom of the tall table keeps the page scrolled there instead of jumping back to the top
  e.scroll.offset = K.PAGE_TOP + it.top + it.tall - e.scroll.viewport + 40px
  frames()
  scrolled = e.scroll.offset
  @test scrolled > start_scroll + 200px
  r2 = 22
  x2, y2 = K.cell_origin(g, r2, c)
  press((K.num(e.origin[1] + x2) + 12, K.num(e.origin[2] + it.top + y2) + 8))
  release()
  @test e.buf.caret[1] == g.rows[r2]
  @test e.scroll.offset == scrolled
end

# Pictures in a table's cells, like a table of a part before and after a change
const roof = joinpath(K.pages_dir[], "photos", "3 roof.png")
run(pipeline(`sips -z 200 300 $roof --out $(joinpath(dir, "before.png"))`, stdout=devnull, stderr=devnull))
run(pipeline(`sips -z 200 300 $roof --out $(joinpath(dir, "after shot.png"))`, stdout=devnull, stderr=devnull))
run(pipeline(`sips -z 600 1200 $roof --out $(joinpath(dir, "big.png"))`, stdout=devnull, stderr=devnull))

"The pictures that a cell's flow shows"
pictures(f) = [seg.node.node for vl in f.lines for seg in vl.segs if seg.node !== nothing && seg.node.node isa K.Picture]

@testset "a picture in a table's cell shows as the picture" begin
  e, w = window("""
    | Before | After |
    | --- | --- |
    | ![before](before.png) | Now: ![after](<after shot.png>) |
    """; name="pictures.md")
  g = K.item(e, 1).content
  @test g isa K.Grid
  before, after = only(pictures(g.flows[2][1])), only(pictures(g.flows[2][2]))
  @test before.path == joinpath(dir, "before.png") && after.path == joinpath(dir, "after shot.png")
  # Each is at its own size, as it fits in its column
  @test (before.w, before.h) == (300px, 200px) && (after.w, after.h) == (300px, 200px)
  # Its Markdown doesn't show, and the words before it do
  @test !any(t -> occursin("!", t) || occursin("before.png", t), words(g.flows[2][1]))
  @test startswith(words(g.flows[2][2])[1], "Now:")
  # The row is as tall as the pictures
  @test g.heights[2] >= 200px
  # In rich text, the caret steps over a picture as a whole, as it does over a formula
  row = e.buf.lines[3]
  from = findfirst("![before]", row)[1] - 1
  @test (from, from + length("![before](before.png)")) in K.wholes(e.buf, 3)
  drive(w).shot("table pictures")
end

@testset "a picture wider than its column is made as wide as the column" begin
  e, w = window("""
    | Part | Picture |
    | --- | --- |
    | Lid | ![lid](big.png) |
    """; name="big.md")
  g = K.item(e, 1).content
  p = only(pictures(g.flows[2][2]))
  @test p.w <= g.widths[2] - 2K.CELL_X && p.w < 1200px
  @test isapprox(K.num(p.h), K.num(p.w) / 2, atol=0.5)
  @test reach(g.flows[2][2]) <= g.widths[2] - K.CELL_X + 0.5px
end

@testset "a picture in a cell that can't show shows its Markdown" begin
  e, w = window("""
    | Before |
    | --- |
    | ![gone](missing.png) |
    """; name="missing.md")
  g = K.item(e, 1).content
  @test isempty(pictures(g.flows[2][1]))
  @test occursin("gone", join(words(g.flows[2][1])))
end
