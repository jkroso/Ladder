# Tests for the `chart` block of chart_view.jl: the chart of a table's numbers. Run
# them with `julia -O0 --project=. test/chart_view_test.jl`. They click in a
# window that isn't on the screen. Set `LADDER_SHOTS` to a folder, and they
# save a picture of each kind of chart there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse
@use "github.com/jkroso/UI.jl"...
@use GeometryBasics: Vec2
@use Colors: HSV
@use "./drive" drive middle
const HOLD_CMD = Sys.isapple() ? Keys.cmd : Keys.ctrl   # ⌘, which is Ctrl on Windows and Linux
const C = K.Charts

const dir = mktempdir()
const page = joinpath(dir, "budget.md")
write(page, """
# Budget

| Month | Sales | Costs |
|---|---|---|
| Jan | \$1,200 | \$800 |
| Feb | **\$1,500** | \$900 |
| Mar | \$1,100 | \$1,000 |

```chart
title: Sales and costs
```

## Rooms

```spreadsheet
| Room | Long | Wide | Area |
| Kitchen | 4 | 3 | = B2 * C2 |
| Lounge | 6 | 5 | = B3 * C3 |
```

```chart
kind: pie
show: Area
```

```chart
from: Nowhere
```

```chart
kind: lines

Day | Rain
Mon | 3 mm
Tue | 12 mm
```

```sheet
Walls = 12 * 2.4
Floor = 4 * 5
```

```chart
```

## Cells

```sheet
Age = 0 to 10
Power = 100 - 2 * age
```

## Chips

```sheet
Age = 0 to 10
Working = 100 - 5 * age
```

```chart
kind: lines
from: Cells, Chips
```

```chart
from: Cells, Nowhere
```

## Runs

| Day | Km |
|---|---|
$(join(("| $(K.Dates.Date(2025, 1, 6) + K.Dates.Day(i)) | $(i % 7 == 6 ? 0 : (3i) % 11) |" for i in 0:2:300), "\n"))

```chart
kind: heatmap
title: Runs
```

## Ship

```sheet
Hull mass = 3600kg
Steel price = 1500USD/ton
Hull cost = 5400USD
Battery pack = 6000USD
Radar = 500USD
```

```chart
kind: pie
show: Hull mass, Steel price, Hull cost, Battery pack
```
""")

const e = K.build_editor(page)
const w = Window(e, size=(1000px, 900px))
const (; frames, at, press, release, click, shot) = drive(w)
frames()
chart(n) = e.nodes[(:block, K.CHART, page, n)]

"Put the mouse on the chart `v`, so that it shows its buttons"
hover(v) = at(middle(rect(v)))
block(n) = (s = K.block_lines(e.buf, K.CHART, n); e.buf.lines[s[1]+1:s[2]-1])
"Scroll the page until the `n`th chart has been laid out and drawn"
show_chart(n) = (K.show_line!(e, K.block_lines(e.buf, K.CHART, n)[2] + 1); frames(3); chart(n))

@testset "a chart draws the table over it" begin
  v = chart(1)
  d = K.shown!(v)
  @test d.problem == "" && d.labels == ["Jan", "Feb", "Mar"] && [s.name for s in d.series] == ["Sales", "Costs"]
  @test d.series[1].values == [1200.0, 1500.0, 1100.0] && d.before == "\$"
  bars = filter(m -> m.kind == :bar, v.marks)
  @test length(bars) == 6 && v.box[3] > 300
  @test any(en -> en.title == "Chart", K.outline(e.buf))
  @test any(x -> x isa Tuple && x[1] == "Chart", K.INSERTS)
  html = K.page_html(e)
  @test occursin("<div class=\"ld-block-bar\">Sales and costs</div>", html) && occursin("<svg", html) && occursin(">Feb</text>", html)
  # The picture is the editor's own, as wide as the page's text. Each bar says its numbers when the mouse is on it.
  @test occursin("viewBox=\"0 0 778 ", html) && occursin("<g class=\"ld-mark ld-mark-bar\" data-tip=\"", html) && !occursin("data-ladder=\"chart\"", html)
  @test !K.dirty(e.buf)
  shot("bars.png")
end

@testset "the drop-down chooses the kind of chart" begin
  v = chart(1)
  hover(v)
  b = v.parts[:kind]
  # The button shows only the icon of the chart's kind, so it's narrow
  @test K.CHART_KINDS[K.chart_kind_place(v)][3] == "Bars" && rect(b).width < 50px
  # A click opens the list of kinds under the button, with the chart's own kind picked
  click(middle(rect(b)))
  m = v.parts[(:menu, :kind)]
  @test b.open && m.pick == 1 && rect(m.rows[2]) !== nothing
  @test rect(m.rows[1]).top > rect(b).top + rect(b).height
  shot("kinds.png")
  click(middle(rect(m.rows[2])))
  @test v.spec.kind == :lines && block(1) == ["kind: lines", "title: Sales and costs"] && !b.open
  @test count(m -> m.kind == :line, v.marks) == 2 && K.dirty(e.buf)
  # The arrows pick a kind, and Return takes it
  hover(v); click(middle(rect(b)))
  @test v.parts[(:menu, :kind)].pick == 2
  onkey(w, KeyPress{Keys.down}(0, w)); onkey(w, KeyPress{Keys.enter}(0, w)); frames()
  @test block(1)[1] == "kind: pie" && count(m -> m.kind == :slice, v.marks) == 3 && !b.open
  # Esc closes the list and changes nothing
  hover(v); click(middle(rect(b)))
  onkey(w, KeyPress{Keys.up}(0, w)); onkey(w, KeyPress{Keys.escape}(0, w)); frames()
  @test !b.open && block(1)[1] == "kind: pie"
  # ⌘Z takes the change back
  K.undo!(e.buf); frames()
  @test block(1)[1] == "kind: lines" && chart(1).spec.kind == :lines
  K.undo!(e.buf); frames()
  @test block(1) == ["title: Sales and costs"] && chart(1).spec.kind == :bars
end

@testset "the list of columns ticks the columns that the chart draws" begin
  v = chart(1)
  hover(v)
  b = v.parts[:columns]
  @test rect(b).width < 50px
  click(middle(rect(b)))
  m = v.parts[(:menu, :columns)]
  @test b.open && m.names == ["Sales", "Costs"] && all(n -> K.column_shown(v, n), m.names)
  shot("columns.png")
  # A click unticks Costs, and the list stays open for the next column
  click(middle(rect(m.rows[2])))
  @test "show: Sales" in block(1) && b.open
  @test [s.name for s in K.shown!(chart(1)).series] == ["Sales"]
  # The last column that's ticked stays ticked
  click(middle(rect(m.rows[1])))
  @test "show: Sales" in block(1) && m.pick == 1
  # Return ticks the picked column. Every column is ticked again, so the show line goes.
  onkey(w, KeyPress{Keys.down}(0, w)); onkey(w, KeyPress{Keys.enter}(0, w)); frames()
  @test block(1) == ["kind: bars", "title: Sales and costs"] && b.open
  @test [s.name for s in K.shown!(chart(1)).series] == ["Sales", "Costs"]
  onkey(w, KeyPress{Keys.escape}(0, w)); frames()
  @test !b.open
  K.undo!(e.buf); frames()
  @test "show: Sales" in block(1)
  K.undo!(e.buf); frames()
  @test block(1) == ["title: Sales and costs"]
end

@testset "a click on the swatch of a name over the chart chooses its colour" begin
  v = chart(1)
  @test block(1) == ["title: Sales and costs"]
  # A click on the name opens nothing
  name = first(m for m in v.marks if m.kind == :words && m.text == "Costs")
  click((v.box[1] + name.at[1] + 12, v.box[2] + name.at[2] - 4))
  @test !haskey(v.parts, :colours) && !any(q -> q.content isa K.ChartColours, K.popups(w))
  swatch = first(m for m in v.marks if m.kind == :swatch && m.colour == 2)
  spot = (v.box[1] + swatch.at[1] + 5, v.box[2] + swatch.at[2] + 5)
  at(spot)
  @test K.cursor(v.parts[:area]) == :hand && any(q -> q.key == :tooltip, K.popups(w))
  click(spot)
  card = v.parts[:colours].content
  @test card isa K.ChartColours && card.name == "Costs" && card.place == 2 && length(card.swatches) == 8
  # The card is under the swatch and points at its middle, and the chart's colours are on it
  left, top, wide, tall = v.parts[:colours].anchor
  @test K.num(left + wide / 2) ≈ spot[1] && K.num(top + tall / 2) ≈ spot[2]
  @test rect(card) !== nothing && rect(card).top > px(v.box[2] + swatch.at[2] + swatch.at[4]) && rect(card.picker) !== nothing
  @test K.chart_hex(card.picker.color) == K.chart_hex(K.series_colours()[2])
  shot("colours.png")
  # A swatch gives its colour to the column. The line names it, and the bars and the swatch over the chart have it.
  click(middle(rect(card.swatches[8])))
  @test "colours: Costs = red" in block(1)
  @test K.chart_hue(chart(1), 2) == K.series_colours()[8] && K.chart_hue(chart(1), 1) == K.series_colours()[1]
  @test K.chart_hex(card.picker.color) == K.chart_hex(K.series_colours()[8])
  @test any(q -> q.content === card, K.popups(w))
  # The picker gives it any colour
  cp = card.picker
  cp.color = HSV(120, 1, 0.5); cp.onchange(cp); frames()
  @test "colours: Costs = #008000" in block(1) && K.chart_hex(K.chart_hue(chart(1), 2)) == "#008000"
  # The keyboard is the page's again, so ⌘Z gets to it
  @test w.focus === e
  # The chart's own colour takes the column out of the line
  click(middle(rect(card.swatches[2])))
  @test block(1) == ["kind: bars", "title: Sales and costs"]
  onkey(w, KeyPress{Keys.escape}(0, w)); frames()
  @test !any(q -> q.content isa K.ChartColours, K.popups(w))
  # ⌘Z takes each colour back
  K.undo!(e.buf); frames()
  @test "colours: Costs = #008000" in block(1)
  K.undo!(e.buf); frames()
  @test "colours: Costs = red" in block(1)
  K.undo!(e.buf); frames()
  @test block(1) == ["title: Sales and costs"]
  # A colour that the page has written by hand shows too. One that names no colour leaves the chart's own.
  @test K.chart_paint("Teal") == K.series_colours()[3] && K.chart_hex(K.chart_paint("#00aa88")) == "#00aa88"
  @test K.chart_paint("navy") !== nothing && K.chart_paint("no such colour") === nothing
end

@testset "the list of columns has the colour of each column" begin
  v = chart(1)
  hover(v)
  b = v.parts[:columns]
  click(middle(rect(b)))
  m = v.parts[(:menu, :columns)]
  square = m.rows[1].square
  @test square isa K.ColumnColour && square.place == 1 && rect(square) !== nothing
  # A click on the square opens the card beside the list, and leaves the list open with Sales ticked
  click(middle(rect(square)))
  card = v.parts[:colours].content
  @test card.name == "Sales" && card.from === square && b.open && K.column_shown(v, "Sales")
  @test rect(card).left >= rect(square).left + rect(square).width
  shot("column colours.png")
  click(middle(rect(card.swatches[6])))
  @test "colours: Sales = green" in block(1) && b.open
  # Esc closes the card, then the list
  onkey(w, KeyPress{Keys.escape}(0, w)); frames()
  @test b.open && !any(q -> q.content isa K.ChartColours, K.popups(w))
  onkey(w, KeyPress{Keys.escape}(0, w)); frames()
  @test !b.open
  K.undo!(e.buf); frames()
  @test block(1) == ["title: Sales and costs"]
end

@testset "the mouse over a bar says its number" begin
  v = chart(1)
  bar = first(m for m in v.marks if m.kind == :bar && m.label == 2 && m.series == 1)
  at((v.box[1] + bar.at[1] + bar.at[3] / 2, v.box[2] + bar.at[2] + 4))
  @test K.chart_hit(v) === first(m for m in chart(1).marks if m.kind == :bar && m.label == 2 && m.series == 1)
  @test C.said(K.shown!(v), K.chart_hit(v)) == "Feb  ·  Sales:  \$1,500"
end

@testset "the page changes, and the chart with it" begin
  i = findfirst(==("| Jan | \$1,200 | \$800 |"), e.buf.lines)
  K.edit!(e.buf, (i, 9), (i, 14), "2,400")
  e.buf.caret = e.buf.anchor = (1, 0)
  frames()
  @test K.shown!(chart(1)).series[1].values[1] == 2400.0
end

@testset "a spreadsheet, a heading, the chart's own rows and a sheet" begin
  v = show_chart(2)
  d = K.shown!(v)
  @test d.problem == "" && d.labels == ["Lounge", "Kitchen"] && d.series[1].values == [30.0, 12.0]
  @test count(m -> m.kind == :slice, v.marks) == 2
  shot("pie.png")
  @test occursin("Nowhere", K.shown!(show_chart(3)).problem)
  v = show_chart(4)
  @test K.shown!(v).labels == ["Mon", "Tue"] && K.shown!(v).after == " mm" && count(m -> m.kind == :dot, v.marks) == 2
  shot("lines.png")
  v = show_chart(5)
  @test K.shown!(v).labels == ["Walls", "Floor"] && K.shown!(v).series[1].values == [28.8, 20.0]
end

@testset "a chart of two sheets" begin
  v = show_chart(6)
  d = K.shown!(v)
  @test d.problem == "" && [s.name for s in d.series] == ["Power", "Working"] && d.labels[[1, end]] == ["0", "10"]
  @test d.series[1].values[end] == 80.0 && d.series[2].values[end] == 50.0
  @test count(m -> m.kind == :line, v.marks) == 2 && K.source_words(v) == "2 tables"
  shot("two sheets.png")
  @test occursin("“Nowhere”", K.shown!(show_chart(7)).problem)
end

@testset "⌘-click in a chart's list of tables adds a table" begin
  K.show_line!(e, 1); frames(3)   # from below, show_chart would leave the chart's top over the window
  v = chart(1)
  hover(v); click(middle(rect(v.parts[:source])))
  c = v.parts[:sources]
  @test c.asking == :source
  row(name) = c.parts[(:choice_row, findfirst(r -> r.name == name, c.rows))]
  cmd_click(r) = (w.keys |= HOLD_CMD; click(middle(rect(r))); w.keys ⊻= HOLD_CMD)
  cmd_click(row("Rooms"))
  # The chart drew the table above it, so it names that table and the new one
  @test "from: Budget, Rooms" in block(1) && c.asking == :source
  d = K.shown!(chart(1))
  @test d.labels == ["Jan", "Feb", "Mar", "Kitchen", "Lounge"] && [s.name for s in d.series] == ["Sales", "Costs", "Long", "Wide", "Area"]
  @test K.chosen(c, row("Budget").of.rows[row("Budget").k]) && K.chosen(c, c.rows[row("Rooms").k])
  @test K.source_words(chart(1)) == "2 tables"
  # ⌘Return takes the picked table away again
  c.pick = row("Rooms").k
  w.keys |= HOLD_CMD; onkey(w, KeyPress{Keys.enter}(0, w)); w.keys ⊻= HOLD_CMD; frames()
  @test "from: Budget" in block(1) && c.asking == :source
  # A plain click picks one table and closes the list
  click(middle(rect(row("The table above"))))
  @test !any(l -> startswith(l, "from:"), block(1)) && c.asking === nothing
end

@testset "a chart's list of columns has those of its table" begin
  v = show_chart(2)   # the pie of the spreadsheet's Area
  @test K.chart_columns(v) == ["Long", "Wide", "Area"]
  @test [K.column_shown(v, n) for n in K.chart_columns(v)] == [false, false, true]
  # A chart of two sheets lists the columns of both
  @test K.chart_columns(show_chart(6)) == ["Power", "Working"]
end

@testset "the list of a chart of a sheet ticks the sheet's rows" begin
  # From below, show_chart would leave the chart's top over the window
  K.show_line!(e, K.block_lines(e.buf, K.CHART, 5)[1] - 3); frames(3)
  v = chart(5)
  @test K.chart_columns(v) == ["Walls", "Floor"]
  hover(v)
  b = v.parts[:columns]
  click(middle(rect(b)))
  m = v.parts[(:menu, :columns)]
  @test b.open && m.sheet && m.names == ["Walls", "Floor"] && all(n -> K.column_shown(v, n), m.names)
  shot("sheet rows.png")
  # A click unticks Floor, so the show line names Walls and the chart draws only that row
  click(middle(rect(m.rows[2])))
  @test "show: Walls" in block(5) && b.open
  d = K.shown!(chart(5))
  @test d.problem == "" && d.labels == ["Walls"] && d.series[1].values == [28.8]
  # A row that the sheet doesn't have is a problem, as a column that a table doesn't have is
  @test K.chart_data(e, v, C.Chart(:bars, "", "", ["Roof"], "", Vector{String}[], String[])).problem == "The sheet has no row called “Roof”."
  onkey(w, KeyPress{Keys.escape}(0, w)); frames()
  K.undo!(e.buf); frames()
  @test block(5) == String[]
end

@testset "a chart shows its buttons only while the mouse is on it" begin
  K.show_line!(e, 1); frames(3)
  v = chart(1)
  r = rect(v)
  off, on = (K.num(r.left) - 60, K.num(r.top) + 100), (K.num(r.left) + 60, K.num(r.top) + 100)
  # Off the chart, the title has the whole bar
  at(off); frames()
  @test all(k -> rect(v.parts[k]) === nothing, (:kind, :source, :columns))
  shot("title.png")
  # The mouse on the chart brings the buttons back
  at(on); frames()
  @test all(k -> rect(v.parts[k]) !== nothing, (:kind, :source, :columns))
  # A list keeps its button while the mouse is on the list, off the chart
  click(middle(rect(v.parts[:kind])))
  m = v.parts[(:menu, :kind)]
  at(middle(rect(m.rows[2]))); frames()
  @test v.parts[:kind].open && rect(v.parts[:kind]) !== nothing
  onkey(w, KeyPress{Keys.escape}(0, w)); frames()
  at(off); frames()
  @test rect(v.parts[:kind]) === nothing
  # A chart with no title keeps no room for its bar. The buttons lie over the top of the chart while the mouse is on it,
  # so the page doesn't move when the mouse comes
  K.write_block!(v, K.CHART, String[]); frames()
  top, tall = rect(v.parts[:area]).top, rect(v).height
  @test rect(v.parts[:kind]) === nothing && top - rect(v).top < 5px
  at(on); frames()
  @test rect(v.parts[:kind]) !== nothing && rect(v.parts[:area]).top == top && rect(v).height == tall
  @test rect(v.parts[:kind]).top < top + 38px
  shot("no-title.png")
  K.write_block!(v, K.CHART, ["title: Sales and costs"]); frames()
end

@testset "a chart with its own rows says so, and its axes have names" begin
  v = show_chart(4)
  @test K.source_words(v) == "Its own rows"
  # The column of the days is under the chart, and the one column of numbers names them. The chart is taller by as much.
  d = K.shown!(v)
  @test (d.x, d.y) == ("Day", "Rain")
  @test rect(v.parts[:area]).height == K.plot_height(v) == K.PLOT_H + px(2C.AXIS_H)
  @test all(in([m.text for m in v.marks if m.kind == :words]), ["Day", "Rain"])
  # Its rows are what the list has picked, not the table above
  hover(v); click(middle(rect(v.parts[:source])))
  c = v.parts[:sources]
  @test c.rows[1].name == "Its own rows" && K.chosen(c, c.rows[1]) && count(r -> K.chosen(c, r), c.rows) == 1
  shot("own rows.png")
  # Another table takes the place of the rows, and ⌘Z puts them back
  click(middle(rect(c.parts[(:choice_row, findfirst(r -> r.name == "The table above", c.rows))])))
  @test block(4) == ["kind: lines"] && K.source_words(chart(4)) == "The table above" && c.asking === nothing
  K.undo!(e.buf); frames()
  @test block(4) == ["kind: lines", "", "Day | Rain", "Mon | 3 mm", "Tue | 12 mm"] && K.source_words(chart(4)) == "Its own rows"
end

@testset "a heatmap of days is a calendar" begin
  v = show_chart(8)
  d = K.shown!(v)
  @test d.problem == "" && d.days_from == K.Dates.Date(2025, 1, 6) && d.y == "Km"
  cells = filter(m -> m.kind == :cell && m.label > 0, v.marks)
  @test length(cells) == 301 && count(m -> m.size > 0, cells) > 100
  # The calendar is as tall as its squares make it at the chart's width
  @test rect(v.parts[:area]).height == K.plot_height(v) == px(C.heat_tall(d, K.plot_wide(v), K.chart_measure))
  @test maximum(m -> m.at[1] + m.at[3], cells) <= v.box[3]
  shot("heatmap.png")
  # The mouse on a square says its day and its number
  m = cells[3]
  at((v.box[1] + m.at[1] + 2, v.box[2] + m.at[2] + 2))
  # The chart makes its marks again each time it draws, so the one under the mouse is a new mark of the same day
  hit = K.chart_hit(v)
  @test hit !== nothing && hit.kind == :cell && (hit.label, hit.series) == (3, 1)
  @test C.said(d, m) == "Wed 8 Jan 2025:  6"
  @test C.said(d, cells[2]) == "Tue 7 Jan 2025:  none"
  html = K.page_html(e)
  @test occursin(">Km:  ", html) && occursin("fill-opacity=", html)
end

@testset "a chart of a sheet draws the rows in one unit" begin
  v = show_chart(9)
  d = K.shown!(v)
  # Most of the sheet's rows are in USD, so the chart draws the rows in USD that its show line names, and not those in kg or USD/ton
  @test d.problem == "" && sort(d.labels) == ["Battery pack", "Hull cost"] && d.after == " USD"
  @test K.chart_unit(v) == "USD" && K.chart_units(v) == ["USD" => 3, "kg" => 1, "USD/ton" => 1]
  # The list of rows has the rows in USD
  @test K.chart_columns(v) == ["Hull cost", "Battery pack", "Radar"]
  @test [K.column_shown(v, n) for n in K.chart_columns(v)] == [true, true, false]
  # The unit's button says USD, and its list chooses kg
  hover(v); frames()
  b = v.parts[:unit]
  click(middle(rect(b)))
  m = v.parts[(:menu, :unit)]
  @test b.open && m.names == ["USD", "kg", "USD/ton"] && m.counts == [3, 1, 1] && m.pick == 1
  shot("units.png")
  click(middle(rect(m.rows[2])))
  @test "unit: kg" in block(9) && !b.open
  v = chart(9)
  @test K.shown!(v).labels == ["Hull mass"] && K.chart_columns(v) == ["Hull mass"] && K.chart_unit(v) == "kg"
  # The unit of the most rows needs no unit line
  K.choose_unit!(v, "USD"); frames()
  @test block(9) == ["kind: pie", "show: Hull mass, Steel price, Hull cost, Battery pack"]
  # A show line that names no row in the unit draws each row in it
  K.write_block!(chart(9), K.CHART, ["kind: pie", "show: Hull mass"]); frames()
  @test sort(K.shown!(chart(9)).labels) == ["Battery pack", "Hull cost", "Radar"]
  @test all(n -> K.column_shown(chart(9), n), K.chart_columns(chart(9)))
  # A unit that no row has is a problem
  K.write_block!(chart(9), K.CHART, ["kind: pie", "unit: m"]); frames()
  @test K.shown!(chart(9)).problem == "The sheet has no row in m."
  # A chart of a sheet in one unit has no unit button
  @test length(K.chart_units(show_chart(5))) == 1
  K.undo!(e.buf); frames(); K.undo!(e.buf); frames()
  @test block(9) == ["kind: pie", "show: Hull mass, Steel price, Hull cost, Battery pack"]
end

@testset "the list of kinds makes a heatmap of any table" begin
  K.show_line!(e, 1); frames(3)
  v = chart(1)
  hover(v); click(middle(rect(v.parts[:kind])))
  m = v.parts[(:menu, :kind)]
  k = findfirst(x -> x[1] == :heatmap, K.CHART_KINDS)
  @test length(m.rows) == length(K.CHART_KINDS) && K.CHART_KINDS[k][3] == "Heatmap"
  click(middle(rect(m.rows[k])))
  @test block(1) == ["kind: heatmap", "title: Sales and costs"] && chart(1).spec.kind == :heatmap
  v = chart(1)
  d = K.shown!(v)
  @test d.days_from === nothing && count(m -> m.kind == :cell && m.label > 0, v.marks) == 6
  @test rect(v.parts[:area]).height == K.plot_height(v)
  shot("heatmap grid.png")
  K.undo!(e.buf); frames()
  @test block(1) == ["title: Sales and costs"]
end
