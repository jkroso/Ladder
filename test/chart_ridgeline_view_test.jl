# Tests for a ridgeline, a violin chart and a box plot in a window: their height, the shape under the mouse, and their tabs. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/chart_ridgeline_view_test.jl`. Set `LADDER_SHOTS` to a folder,
# and they save a picture of each ridgeline there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive middle
const C = K.Charts

months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
warm = [3, 5, 10, 14, 19, 23, 25, 24, 20, 14, 8, 4]
rows = ["| 2025-$(lpad(m, 2, '0'))-$(lpad(d, 2, '0')) | $(months[m]) | $(round(warm[m] + 4sin(7d + m), digits=1))° | $(round(warm[m] + 9 + 3sin(5d + 2m), digits=1))° |"
        for m in 1:12 for d in 1:12]

const dir = mktempdir()
const page = joinpath(dir, "ridges.md")
write(page, """
# Ridges

```chart
kind: ridgeline
title: Minutes to get to work
x: Minutes

Mon | Tue | Wed
32 | 38 | 35
35 | 41 | 33
30 | 36 | 37
34 | 44 | 34
33 | 39 | 39
```

## Highs

| Day | Month | Zurich | Lisbon |
|---|---|---|---|
$(join(rows, "\n"))

```chart
kind: ridgeline
title: Daily highs
```

```chart
kind: violin
title: Daily highs
```

```chart
kind: box plot
title: Daily highs
```
""")

const e = K.build_editor(page)
const w = Window(e, size=(1000px, 900px))
const (; frames, at, click, shot) = drive(w)
frames()
chart(n) = e.nodes[(:block, K.CHART, page, n)]
show_chart(n) = (K.show_line!(e, K.block_lines(e.buf, K.CHART, n)[2] + 1); frames(3); chart(n))
ridges(v) = filter(m -> m.kind == :ridge, v.marks)

@testset "a ridgeline of the columns of its own rows" begin
  v = show_chart(1)
  d = K.shown!(v)
  @test d.problem == "" && C.ridge_lines(d) == ["Mon", "Tue", "Wed"] && length(ridges(v)) == 3
  @test K.plot_height(v) == px(C.ridge_height(d)) && K.num(rect(v.parts[:area]).height) ≈ C.ridge_height(d)
  @test isempty(K.chart_tabs(v, d))
  # The mouse on Tuesday's ridge lifts it, and says its median
  tue = ridges(v)[2]
  at((v.box[1] + tue.at[1], v.box[2] + tue.at[2] - 4)); frames(2)
  hot = K.chart_hit(v)
  @test hot !== nothing && hot.series == 2 && startswith(C.said(d, hot), "Tue:  median 39")
  shot("ridgeline")
  # The kind's button shows the ridgeline's icon
  @test K.CHART_KINDS[K.chart_kind_place(v)][2] == "water"
end

@testset "a ridgeline of rows in groups has a tab for each column" begin
  v = show_chart(2)
  d = K.shown!(v)
  @test C.ridge_lines(d) == months && d.y == "Month" && length(ridges(v)) == 12 && all(r -> r.series == 1, ridges(v))
  at((5, 5)); frames(2)
  tabs = K.chart_tabs(v, d)
  @test !isempty(tabs) && K.chart_tab(v) == 1
  zurich = ridges(v)
  click(middle(rect(v.parts[(:tab, 2)]))); frames(2)
  @test K.chart_tab(v) == 2 && all(r -> r.series == 2, ridges(v))
  # Each ridge is on the line it was on, and further right, as Lisbon is warmer
  @test [r.at[2] for r in ridges(v)] == [r.at[2] for r in zurich] && all(k -> ridges(v)[k].at[1] > zurich[k].at[1], 1:12)
  sleep(1); frames(2)
  shot("ridgeline tabs")
end

@testset "a violin chart has a violin for each group, side by side" begin
  v = show_chart(3)
  d = K.shown!(v)
  violins(v) = filter(m -> m.kind == :violin, v.marks)
  @test d.problem == "" && length(violins(v)) == 12 && K.plot_height(v) == px(C.violin_tall(d))
  @test K.CHART_KINDS[K.chart_kind_place(v)][2] == "symmetry-vertical"
  # The mouse on July's violin picks it, and says its median
  jul = violins(v)[7]
  at((v.box[1] + jul.at[1], v.box[2] + jul.at[2])); frames(2)
  hot = K.chart_hit(v)
  @test hot !== nothing && hot.kind == :violin && startswith(C.said(d, hot), "Jul:  median")
  shot("violin")
  # Lisbon's tab puts each violin higher, as Lisbon is warmer
  zurich = violins(v)
  at((5, 5)); frames(2)
  click(middle(rect(v.parts[(:tab, 2)]))); frames(2)
  @test K.chart_tab(v) == 2 && all(m -> m.series == 2, violins(v)) && all(k -> violins(v)[k].at[2] < zurich[k].at[2], 1:12)
  sleep(1); frames(2)
  shot("violin tabs")
end

@testset "a box plot has a box for each group, side by side" begin
  v = show_chart(4)
  d = K.shown!(v)
  boxes(v) = filter(m -> m.kind == :box, v.marks)
  @test d.problem == "" && length(boxes(v)) == 12 && K.plot_height(v) == px(C.violin_tall(d))
  @test K.CHART_KINDS[K.chart_kind_place(v)][2] == "align-center"
  # The mouse on July's box picks it, and says its median
  jul = boxes(v)[7]
  at((v.box[1] + jul.at[1] + jul.at[3] / 2, v.box[2] + jul.points[1][2])); frames(2)
  hot = K.chart_hit(v)
  @test hot !== nothing && hot.kind == :box && startswith(C.said(d, hot), "Jul:  median")
  shot("box plot")
  # Lisbon's tab puts each box higher, as Lisbon is warmer
  zurich = boxes(v)
  at((5, 5)); frames(2)
  click(middle(rect(v.parts[(:tab, 2)]))); frames(2)
  @test K.chart_tab(v) == 2 && all(m -> m.series == 2, boxes(v)) && all(k -> boxes(v)[k].points[1][2] < zurich[k].points[1][2], 1:12)
  sleep(1); frames(2)
  shot("box plot tabs")
end
