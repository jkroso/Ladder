# Tests for the treemap and the sunburst of chart_view.jl, in a window that
# isn't on the screen. Run them with `julia -O0 --project=. test/chart_tree_test.jl`.
# Set `LADDER_SHOTS` to a folder, and they save a picture of each chart there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive middle
const C = K.Charts

const dir = mktempdir()
const page = joinpath(dir, "book.md")
write(page, """
# Book of business

| Region | Country | ARR | Growth |
|---|---|---|---|
| North America | United States | \$18.4 | 12% |
| | Canada | \$2.0 | 20% |
| | Mexico | \$1.0 | 30% |
| Europe | Germany | \$4.1 | 40% |
| | France | \$2.2 | 8% |
| | United Kingdom | \$3.9 | 22% |
| | Nordics | \$1.6 | 50% |
| | Netherlands | \$1.3 | 64% |
| Asia Pacific | Japan | \$2.8 | 30% |
| | Australia | \$1.7 | 15% |
| | India | \$1.5 | 60% |
| Latin America | Brazil | \$1.2 | 35% |
| | Chile | \$0.5 | 10% |

```chart
kind: treemap
title: Book of business
```

```chart
kind: sunburst
title: ARR by region
show: ARR
```

```chart
kind: doughnut
title: Visits by source

Source | Visits
Search | 16,840
Direct | 8,120
Newsletter | 5,260
Referrals | 6,430
Social | 2,910
Other | 1,050
```

```chart
kind: doughnut
title: ARR by region
show: ARR
```
""")

const e = K.build_editor(page)
const w = Window(e, size=(1000px, 1100px))
const (; frames, at, press, release, click, shot) = drive(w)
frames()
chart(n) = e.nodes[(:block, K.CHART, page, n)]
"Scroll the page until the `n`th chart has been laid out and drawn"
show_chart(n) = (K.show_line!(e, K.block_lines(e.buf, K.CHART, n)[2] + 1); frames(3); chart(n))
"The place in the window of `(x, y)` in the chart `v`"
on(v, (x, y)) = (v.box[1] + x, v.box[2] + y)
"Let the chart's move to its group end"
settle() = (sleep(0.5); frames(2))

@testset "a treemap of regions and countries" begin
  v = show_chart(1)
  d = K.shown!(v)
  @test d.problem == "" && length(d.labels) == 13 && d.within[2] == ["North America"]
  @test K.plot_height(v) == px(C.TREE_TALL) && v.box[4] == C.TREE_TALL
  groups = [m for m in v.marks if m.kind == :tile && m.style == :group]
  @test length(groups) == 4 && count(m -> m.kind == :tile && m.style == :tile, v.marks) == 13
  @test count(m -> m.kind == :tile && m.style == :key, v.marks) == 5
  shot("treemap.png")
  # The mouse over a box says its number, its share and how much it grew
  us = first(m for m in v.marks if m.kind == :tile && startswith(m.text, "North America › United States"))
  at(on(v, (us.at[1] + 20, us.at[2] + 60)))
  @test K.chart_hit(v).text == us.text == "North America › United States:  \$18.4  ·  43.6%  ·  Growth 12%"
  @test K.cursor(v.parts[:area]) == :hand
  # A click on Europe opens it: its countries fill the chart, and the name of the whole goes back out
  europe = first(m for m in groups if m.path == ["Europe"])
  click(on(v, (europe.at[1] + europe.at[3] / 2, europe.at[2] + 8)))
  @test v.focus == ["Europe"] && v.flight !== nothing
  shot("treemap opening.png")
  settle()
  @test v.flight === nothing && count(m -> m.kind == :tile && m.style == :tile, v.marks) == 5
  @test all(in([m.text for m in v.marks if m.kind == :words]), ["All regions", "Europe", "Germany", "\$13.1"])
  shot("treemap europe.png")
  # The block doesn't change, so nothing is written to the page
  @test !K.dirty(e.buf)
  # A press that moves off before the release does nothing
  top = first(m for m in v.marks if m.kind == :words && m.text == "All regions")
  press(on(v, (top.at[1] + 5, top.at[2] - 4))); at(on(v, (300, 200))); release()
  @test v.focus == ["Europe"]
  # A click on All regions goes back out
  click(on(v, (top.at[1] + 5, top.at[2] - 4)))
  settle()
  @test v.focus == String[] && count(m -> m.kind == :tile && m.style == :group, v.marks) == 4
end

@testset "a sunburst of regions and countries" begin
  v = show_chart(2)
  arcs = [m for m in v.marks if m.kind == :arc]
  @test length(arcs) == 17 && K.plot_height(v) == px(C.TREE_TALL)
  shot("sunburst.png")
  europe = first(m for m in arcs if m.path == ["Europe"])
  at(on(v, C.arc_middle(europe)))
  @test K.chart_hit(v).path == ["Europe"] && startswith(C.said(K.shown!(v), europe), "Europe:  \$13.1")
  click(on(v, C.arc_middle(europe)))
  sleep(0.2); frames()
  shot("sunburst opening.png")
  settle()
  @test v.focus == ["Europe"] && count(m -> m.kind == :arc, v.marks) == 5
  @test "31% of all" in [m.text for m in v.marks if m.kind == :words]
  shot("sunburst europe.png")
  # A click on the middle goes back out
  hole = first(m for m in v.marks if m.kind == :hole)
  click(on(v, hole.at[1:2]))
  settle()
  @test v.focus == String[] && count(m -> m.kind == :arc, v.marks) == 17
  # The page as HTML has a picture of the whole
  html = K.page_html(e)
  @test occursin(">North America</text>", html) && occursin("fill-opacity", html)
end

@testset "a doughnut of the chart's own rows, and of regions" begin
  v = show_chart(3)
  arcs = [m for m in v.marks if m.kind == :arc]
  @test length(arcs) == 6 && K.plot_height(v) == px(C.DOUGHNUT_TALL) && all(m -> m.path === nothing, arcs)
  @test all(in([m.text for m in v.marks if m.kind == :words]), ["Visits", "40,610", "Search", "16,840  ·  41.5%"])
  shot("doughnut.png")
  at(on(v, C.arc_middle(arcs[2])))
  @test K.chart_hit(v).text == "Direct:  8,120  ·  20%" && K.cursor(v.parts[:area]) == :arrow
  shot("doughnut hover.png")
  # A doughnut of a table with groups opens a group as a sunburst does
  v = show_chart(4)
  europe = first(m for m in v.marks if m.kind == :arc && m.path == ["Europe"])
  click(on(v, C.arc_middle(europe)))
  settle()
  @test v.focus == ["Europe"] && count(m -> m.kind == :arc, v.marks) == 5
  shot("doughnut europe.png")
end

@testset "the list of kinds has a treemap, a sunburst and a doughnut" begin
  @test all(k -> any(x -> x[1] == k, K.CHART_KINDS), (:treemap, :sunburst, :doughnut))
  @test K.CHART_KINDS[findfirst(x -> x[1] == :pie, K.CHART_KINDS) + 1][3] == "Doughnut"
  @test all(in(K.BLOCK_ICONS), ["grid-1x2", "bullseye", "life-preserver"])
end
