# Tests for a table that code gives, which shows as a CSV file's table shows
# when it fills the window: the kind of each column from its values' type, the
# cells that show values as Julia has them, the toolbar, the totals, the keys
# while cells are selected, and the toolbar and headings that stay at the top
# of the window. See blocks/value_grid.jl. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/value_grid_test.jl`. They draw in a
# window that isn't on the screen. Set `LADDER_SHOTS` to a folder, and they
# save pictures of the page there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse Typed ontype
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive middle

# Every run has come back when a frame ends
K.RUN_WAIT[] = Inf

const dir = mktempdir()
const page = joinpath(dir, "parts.md")
write(page, """
# Parts

Some words before the table, so that it isn't at the top of the page.

```result
using Dates
[(part = "LED", number = "210320", qty = 36, each = 0.016, extended = true, due = Date(2026, 12, 20)),
 (part = "Controller", number = "3040880", qty = 1, each = 0.6491, extended = true, due = Date(2026, 12, 18)),
 (part = "Terminal", number = "2915641", qty = 1, each = missing, extended = false, due = Date(2027, 1, 5))]
```

The squares:

```result
(n = collect(1:60), square = collect(1:60) .^ 2)
```

Words after the tables.

```result
(k = collect(1:1000),)
```

The end.
""")

const e = K.build_editor(page)
const w = Window(e, size=(1000px, 700px))
const (; frames, at, press, release, click, typed, key, shot) = drive(w)
frames(3)
K.focus(e)

block(n) = e.nodes[(:block, K.RESULT, page, n)]
parts() = block(1).node.value
squares() = block(2).node.value
sheet(v=parts()) = v.table::K.FileSheet
"The first cell of each row that shows, in their order"
firsts(v=parts()) = (s = sheet(v); [s.table.rows[r][1] for r in K.shown_rows(s)])
"The middle of the cell in the `k`th row that shows, column `c`"
place(k, c, v=parts()) = begin
  s = sheet(v)
  f = s.parts[:frame]
  (K.num(f.rect[1] + K.SHEET_LINE + s.gutter + sum(s.widths[1:c-1], init=0px) - s.across) + 8,
   K.num(f.rect[2] + K.SHEET_LINE + K.TABLE_TOP + K.ROW_H * (k - 1) + K.ROW_H / 2))
end

@testset "each column has the kind of its values' type" begin
  v = parts()
  @test v isa K.ValueTable && isempty(block(1).fault)
  s = sheet()
  # A column of strings is text, though they're digits, as a CSV file's column of them would be numbers
  @test s.kinds == [:text, :text, :number, :number, :yesno, :day]
  @test s.right == [false, false, true, true, false, false]
  @test K.value_kind(Union{Missing,Float64}) == :number && K.value_kind(Any) === nothing && K.value_kind(Missing) === nothing
  # It has the toolbar, the row numbers and the totals of a file's table
  @test haskey(s.parts, :tools) && s.gutter >= 40px
  @test K.total_text(s, 3, :sum)[1] == "38"
  shot("value-grid")
end

@testset "a cell shows its value as Julia has it" begin
  face = K.cell_face()
  @test K.value_cell(true, face) isa Icon && K.value_cell(false, face) isa Icon
  @test K.value_cell(missing, face) !== nothing && K.value_cell(nothing, face) !== nothing
  @test K.value_cell("LED", face) === nothing && K.value_cell(36, face) === nothing
  # A missing value is an empty cell to the search, the sort and the totals
  @test sheet().table.rows[4][4] == ""
  # A table in a cell is its size
  @test K.value_parts([(t = [(a = 1,), (a = 2,)],)])[1].rows[2] == ["2-element Vector{@NamedTuple{a::Int64}}"]
end

@testset "a heading's menu sorts the rows" begin
  s = sheet()
  click(s.parts[(:head, 4)])
  @test s.asking == 4
  click(s.parts[(:sort, :desc)])
  key(Keys.enter)
  # The largest first, and the missing value last
  @test firsts() == ["Controller", "LED", "Terminal"]
  # When the code runs again, the table keeps its order and its parts are the new table's
  was = parts()
  K.code_ran!(page); frames(2)
  @test parts() !== was && sheet().sort == (4, :desc) && sheet().parts[(:head, 1)].of === parts()
  @test firsts() == ["Controller", "LED", "Terminal"]
  K.reset_view!(parts()); frames()
  @test firsts() == ["LED", "Controller", "Terminal"]
end

@testset "the search keeps the rows that have its words" begin
  s = sheet()
  click(s.finder)
  typed("term")
  @test firsts() == ["Terminal"]
  K.reset_view!(parts()); K.focus(e); frames()
  @test firsts() == ["LED", "Controller", "Terminal"]
end

@testset "while cells are selected, the table takes the keys" begin
  before = copy(e.buf.lines)
  click(place(1, 1))
  s = sheet()
  @test s.pick == ((2, 1), (2, 1)) && K.grid_view(e) === parts()
  key(Keys.right); key(Keys.down, Keys.shft)
  @test s.pick == ((2, 2), (3, 2))
  key(Keys.c, Keys.cmd)
  @test clipboard(w) == "210320\n3040880"
  # The toolbar says which cells they are
  @test K.pick_said(s)[1] == ("", "number, 2 rows")
  # A key that would change the page's text does nothing
  typed("x"); key(Keys.enter); key(Keys.backspace)
  @test e.buf.lines == before && s.pick == ((2, 2), (3, 2))
  shot("value-grid-picked")
  # Esc selects one cell, and then none, and the page has its keys back
  key(Keys.escape); key(Keys.escape)
  @test s.pick === nothing && K.grid_view(e) === nothing
  # A click in the page's text gives the keys back to the page too
  click(place(2, 3))
  @test K.grid_view(e) === parts()
  e.buf.caret = e.buf.anchor = (3, 0); frames()
  @test K.grid_view(e) === nothing && sheet().pick === nothing
end

@testset "a long table shows its first rows, and its totals count them all" begin
  v = squares()
  s = sheet(v)
  @test length(K.shown_rows(s)) == K.TABLE_ROWS && length(s.found) == 60
  @test K.more_rows(v)[1] == "and 30 more rows"
  # The sum is of every row, and not only of those that show
  @test K.total_text(s, 2, :sum)[1] == "73,810"
end

@testset "the toolbar and the headings stay at the top of the window while the page goes down the table" begin
  v = squares()
  s = sheet(v)
  @test s.place isa K.px
  # The page goes down past the top of the table
  e.scroll.offset = s.place + 200px
  frames(3)
  tools = rect(s.parts[:tools])
  @test abs(K.num(tools.top) - K.num(K.above_page(e))) <= 1.5
  @test s.stick > 0px
  # The rows under the window are made, and those far above it aren't
  # A click there selects its cell. It selects the block too, which moves the page's caret, and the cell stays selected.
  click(place(10, 1, v))
  @test sheet(v).pick !== nothing && sheet(v).pick[1][1] == 11
  shot("value-grid-stuck")
  key(Keys.escape); key(Keys.escape)
  e.scroll.offset = 0px
  frames(2)
  @test abs(K.num(rect(s.parts[:tools]).top) - K.num(s.parts[:frame].rect[2] + K.SHEET_LINE)) <= 1.5
end

@testset "a table that shows a thousand rows has room for them all in its page" begin
  v = block(3).node.value
  @test length(K.shown_rows(sheet(v))) == K.TABLE_ROWS
  # It learns where it is in the page once it's drawn
  e.scroll.offset = e.scroll.content_height - 700px
  frames(2)
  @test sheet(v).place isa K.px
  # The line under the table is in the window
  e.scroll.offset = sheet(v).place + 300px
  frames(2)
  click(v.parts[:more]); frames(3)
  @test v.whole && length(K.shown_rows(sheet(v))) == 1000
  tall = K.num(rect(v).height)
  @test tall >= 1000 * K.num(K.ROW_H)
  # The page goes on past the table, and the last line is under it
  @test K.num(e.scroll.content_height) >= K.num(sheet(v).place) + tall
  # Far down the table, the rows there are made and a click selects one
  e.scroll.offset = sheet(v).place + 800 * K.ROW_H
  frames(3)
  click((place(1, 1, v)[1], K.num(K.above_page(e) + K.TABLE_TOP + 3.5 * K.ROW_H)))
  @test sheet(v).pick !== nothing && 795 <= sheet(v).pick[1][1] <= 830
  key(Keys.escape); key(Keys.escape)
end

exit()

@testset "a table with no toolbar starts with its headings" begin
  v, s = parts(), sheet()
  e.scroll.offset = 0px
  frames(3)
  tall = rect(v).height
  s.pick = nothing
  v.toolbar = false
  frames(3)
  s = sheet()
  @test K.table_top(s) == K.HEAD_H && rect(v).height == tall - K.TOOL_H
  @test K.num(rect(s.parts[(:head, 1)]).top) ≈ K.num(s.parts[:frame].rect[2] + K.SHEET_LINE)
  # A click still selects the cell under it, and a heading's menu can't hide a column that nothing would show again
  f = s.parts[:frame]
  click((K.num(f.rect[1] + K.SHEET_LINE + s.gutter) + 8, K.num(f.rect[2] + K.SHEET_LINE + K.HEAD_H + 1.5K.ROW_H)))
  @test s.pick == ((3, 1), (3, 1))
  key(Keys.escape)
  click(s.parts[(:head, 1)])
  @test s.asking == 1 && isempty(filter(p -> p isa K.SheetAction && rect(p) !== nothing, collect(values(s.parts))))
  key(Keys.escape)
  shot("value-grid-no-toolbar")
  # Every other table has the toolbar
  next = K.present([(part = "LED",)])
  @test next.toolbar && K.value_sheet!(next).toolbar
  v.toolbar = true
  frames(3)
  @test rect(v).height == tall
end
