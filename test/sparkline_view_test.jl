# Tests for the sparklines of chart_view.jl, in a window that isn't on the screen. Run
# them with `KIP_FROZEN=1 julia -O0 --project=. test/sparkline_view_test.jl`. Set
# `LADDER_SHOTS` to a folder, and they save a picture of the sparklines there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress Keys onkey
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive middle
const C = K.Charts

const dir = mktempdir()
const page = joinpath(dir, "users.md")
write(page, """
# Users

| Day | Daily active users | Signups | Refunds |
|---|---|---|---|
| Mon | 2,120 | 12 | 3 |
| Tue | 2,310 | 18 | 1 |
| Wed | 2,250 | 15 | 4 |
| Thu | 2,400 | 22 | 2 |
| Fri | 2,380 | 30 | 2 |
| Sat | 2,190 | 27 | 5 |
| Sun | 2,486 | 34 | 1 |

```chart
kind: sparkline
title: This week
```

```chart
kind: sparkline
show: Daily active users
```
""")

const e = K.build_editor(page)
e.right = false   # the outline at the right of the page is not part of these tests: see test/outline_test.jl
const w = Window(e, size=(1000px, 900px))
const (; frames, at, click, key, shot) = drive(w)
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
said(v) = [m.text for m in v.marks if m.kind == :words]

@testset "a sparkline for each column, side by side" begin
  v = show_chart(1)
  d = K.shown!(v)
  @test d.problem == "" && length(d.series) == 3
  @test count(m -> m.kind == :line, v.marks) == 3 && C.spark_columns(d, v.box[3]) == 3
  @test rect(v.parts[:area]).height == K.plot_height(v) == px(C.spark_tall(d, v.box[3]))
  @test all(in(said(v)), ["Daily active users", "2,486", "+17.3%", "Signups", "34", "Refunds", "1", "−66.7%"])
  shot("sparklines.png")
end

@testset "the mouse along a sparkline reads every sparkline at that row" begin
  v = show_chart(1)
  spot = first(m for m in v.marks if m.kind == :spot && m.series == 2 && m.label == 3)
  at((v.box[1] + spot.at[1] + spot.at[3] / 2, v.box[2] + spot.at[2] + 50))
  frames()
  @test K.spark_row(v, v.parts[:area]) == 3
  @test all(in(said(v)), ["2,250", "15", "4", "Wed"]) && !any(==("+17.3%"), said(v))
  @test count(m -> m.kind == :line && m.style == :after, v.marks) == 3
  # The row of the table is marked, as a bar's is
  @test K.marked(v, "Wed")
  shot("sparklines reading.png")
  # The mouse off the chart puts the last numbers back
  at((10, 10)); frames()
  @test K.spark_row(v, v.parts[:area]) == 0 && "+17.3%" in said(v)
end

@testset "one sparkline is as wide as the chart" begin
  v = show_chart(2)
  @test count(m -> m.kind == :line, v.marks) == 1 && "This week" ∉ said(v) && "Daily active users" in said(v)
  line = first(m for m in v.marks if m.kind == :line)
  @test line.points[end][1] - line.points[1][1] > v.box[3] - 40
  shot("sparkline.png")
end

@testset "the list of kinds has a sparkline" begin
  k = findfirst(x -> x[1] == :sparkline, K.CHART_KINDS)
  @test K.CHART_KINDS[k][3] == "Sparkline"
  html = K.page_html(e)
  @test occursin(">Daily active users</text>", html) && occursin("fill-opacity=\"0.12\"", html)
end
