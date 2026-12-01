# Tests for the waffle and the slope chart of chart_view.jl, in a window that
# isn't on the screen. Run them with `KIP_FROZEN=1 julia -O0 --project=. test/waffle_slope_view_test.jl`.
# Set `LADDER_SHOTS` to a folder, and they save a picture of each chart there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress Keys onkey
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive middle
const C = K.Charts

const dir = mktempdir()
const page = joinpath(dir, "charts.md")
write(page, """
# Power

| Source | Germany | France | UK |
|---|---|---|---|
| Wind and solar | 218 TWh | 64 TWh | 110 TWh |
| Hydro | 20 TWh | 51 TWh | 5 TWh |
| Nuclear | 5 TWh | 335 TWh | 41 TWh |
| Gas | 76 TWh | 30 TWh | 99 TWh |
| Coal | 132 TWh | 0 TWh | 3 TWh |
| Other | 56 TWh | 14 TWh | 27 TWh |

```chart
kind: waffle
title: Electricity generation, 2023
```

## Channels

| Channel | Q1 | Q2 |
|---|---|---|
| Direct | 3.1% | 3.3% |
| Paid search | 2.6% | 2.1% |
| Organic search | 2.5% | 2.4% |
| Paid social | 2.3% | 2.6% |
| Email | 2.2% | 3.4% |
| Referral | 1.8% | 1.7% |

```chart
kind: slope
title: Conversion by channel
```

## Americas

| Channel | Q1 | Q2 |
|---|---|---|
| Direct | 3.1% | 3.3% |
| Email | 2.2% | 3.4% |
| Referral | 1.8% | 1.7% |

## Europe

| Channel | Q1 | Q2 |
|---|---|---|
| Direct | 2.4% | 2.0% |
| Email | 1.9% | 1.5% |
| Referral | 2.8% | 3.0% |

```chart
kind: slope
from: Americas, Europe
```
""")

const e = K.build_editor(page)
const w = Window(e, size=(1000px, 900px))
const (; frames, at, click, press, release, key, shot) = drive(w)
frames()
chart(n) = e.nodes[(:block, K.CHART, page, n)]
block(n) = (s = K.block_lines(e.buf, K.CHART, n); e.buf.lines[s[1]+1:s[2]-1])
"Scroll the page until the `n`th chart has been laid out and drawn, from its top to the line under it"
show_chart(n) = begin
  s = K.block_lines(e.buf, K.CHART, n)
  K.show_line!(e, s[1]); frames(2)
  K.show_line!(e, s[2] + 1); frames(3)
  chart(n)
end
"Draw frames until the cells or the lines of the chart `v` stop moving"
settle(v) = for _ in 1:200
  frames(1)
  v.flight === nothing || v.flight.start == 0 && return
  sleep(0.02)
end
units(v) = filter(m -> m.kind == :unit, v.marks)

@testset "a waffle has a tab for each column" begin
  v = show_chart(1)
  d = K.shown!(v)
  @test d.problem == "" && length(d.series) == 3
  @test length(units(v)) == 100 && [count(m -> m.label == i, units(v)) for i in 1:6] == [43, 4, 1, 15, 26, 11]
  @test rect(v.parts[:area]).height == K.plot_height(v) == px(C.WAFFLE_H)
  # The tabs are at the right of the bar, and the first one shows
  tabs = [v.parts[(:tab, k)] for k in 1:3]
  @test [t.name for t in tabs] == ["Germany", "France", "UK"] && K.chart_tab(v) == 1
  @test all(t -> rect(t) !== nothing && rect(t).top < rect(v.parts[:area]).top, tabs)
  @test rect(tabs[3]).left + rect(tabs[3]).width > rect(v).left + rect(v).width - 20px
  shot("waffle.png")
  # The mouse on a cell says its row's number and share
  m = first(u for u in units(v) if u.label == 5)
  at((v.box[1] + m.at[1] + 3, v.box[2] + m.at[2] + 3))
  @test K.chart_hit(v).label == 5 && C.said(d, K.chart_hit(v)) == "Coal:  132 TWh  ·  26%"
  shot("waffle hover.png")
end

@testset "a click on a tab flies the cells to their new rows" begin
  v = show_chart(1)
  before = copy(v.flight.to)
  click(middle(rect(v.parts[(:tab, 2)])))
  @test K.chart_tab(v) == 2 && !K.dirty(e.buf) && block(1) == ["kind: waffle", "title: Electricity generation, 2023"]
  f = v.flight
  @test f.start > 0 && f.from == before
  # Only the cells that change rows move: Wind and solar keeps 13 of its 43 cells
  @test count(c -> c[1] == "Wind and solar", f.to) == 13 && count(i -> before[i][1] == f.to[i][1] == "Wind and solar", eachindex(before)) == 13
  @test count(c -> c[1] == "Coal", f.to) == 0 && count(c -> c[1] == "Nuclear", f.to) == 68
  sleep(0.3); frames(1)
  shot("waffle flying.png")
  settle(v)
  @test v.flight.start == 0 && [count(m -> m.label == i, units(v)) for i in 1:6] == [13, 10, 68, 6, 0, 3]
  @test any(m -> m.text == "France, 494 TWh", v.marks)
  shot("waffle france.png")
  # The mouse comes up off the tab, so the tab doesn't change
  press(middle(rect(v.parts[(:tab, 3)]))); at((10, 10)); release()
  @test K.chart_tab(v) == 2
end

@testset "a slope chart" begin
  v = show_chart(2)
  d = K.shown!(v)
  @test d.problem == "" && !haskey(v.parts, (:tab, 1))
  lines = filter(m -> m.kind == :line, v.marks)
  @test length(lines) == 6 && [m.colour for m in lines] == [0, 0, 0, 0, 1, 0]
  @test rect(v.parts[:area]).height == K.plot_height(v) == px(C.slope_tall(d))
  shot("slope.png")
  # The mouse near a line says what its row did
  m = lines[2]
  at((v.box[1] + (m.at[1] + m.at[3]) / 2, v.box[2] + (m.at[2] + m.at[4]) / 2 + 2))
  @test (K.chart_hit(v).kind, K.chart_hit(v).label) == (:line, 2) && C.said(d, m) == "Paid search:  2.6% → 2.1%  ·  −0.5%  ·  down 3 to place 5"
  shot("slope hover.png")
end

@testset "a slope chart of two tables has a tab for each, and its lines slide" begin
  v = show_chart(3)
  d = K.shown!(v)
  @test d.problem == "" && [v.parts[(:tab, k)].name for k in 1:2] == ["Americas", "Europe"]
  first_lines = [m.at for m in v.marks if m.kind == :line]
  @test length(first_lines) == 3 && any(m -> m.text == "Q1", v.marks)
  shot("slope tabs.png")
  click(middle(rect(v.parts[(:tab, 2)])))
  @test K.chart_tab(v) == 2 && v.flight.start > 0
  sleep(0.2); frames(1)
  shot("slope sliding.png")
  settle(v)
  @test v.flight.start == 0 && any(m -> m.text == "3%", v.marks) && [m.at for m in v.marks if m.kind == :line] != first_lines
end

@testset "the list of kinds has a waffle and a slope chart" begin
  v = show_chart(2)
  at(middle(rect(v)))
  click(middle(rect(v.parts[:kind])))
  m = v.parts[(:menu, :kind)]
  k = findfirst(x -> x[1] == :waffle, K.CHART_KINDS)
  @test K.CHART_KINDS[k][3] == "Waffle" && K.CHART_KINDS[findfirst(x -> x[1] == :slope, K.CHART_KINDS)][3] == "Slope"
  # The list may be too long to show every kind, so the arrows pick it, as they can
  m.pick = k; frames()
  key(Keys.enter)
  @test block(2) == ["kind: waffle", "title: Conversion by channel"] && chart(2).spec.kind == :waffle
  @test [chart(2).parts[(:tab, j)].name for j in 1:2] == ["Q1", "Q2"]
  K.undo!(e.buf); frames()
  @test block(2) == ["kind: slope", "title: Conversion by channel"]
end

@testset "a published page has a picture of each" begin
  html = K.page_html(e)
  @test occursin(">Germany, 507 TWh</text>", html) && occursin(">↑4</text>", html) && occursin("<polyline", html)
end
