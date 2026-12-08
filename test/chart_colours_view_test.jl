# Tests for choosing the colours of a slope chart, a treemap, a sunburst and a
# heatmap, in chart_view.jl. Run them with
# `julia -O0 --project=. test/chart_colours_view_test.jl`. They click in a
# window that isn't on the screen. Set `LADDER_SHOTS` to a folder, and they save
# a picture of each card of colours there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress Keys onkey
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive middle
const C = K.Charts
const V = parentmodule(K.ColourReset)

const dir = mktempdir()
const page = joinpath(dir, "colours.md")
write(page, """
# Colours

| Team | 2024 | 2025 |
|---|---|---|
| Red | 3 | 5 |
| Blue | 4 | 2 |
| Green | 1 | 6 |

```chart
kind: slope
```

| Region | Country | ARR |
|---|---|---|
| North America | United States | 18 |
| | Canada | 2 |
| Europe | Germany | 4 |
| | France | 2 |
| Asia | Japan | 3 |

```chart
kind: treemap
```

```chart
kind: sunburst
```

| Day | Commits |
|---|---|
| 2025-03-17 | 2 |
| 2025-03-18 | 3 |
| 2025-03-20 | 6 |

```chart
kind: heatmap
```
""")

const e = K.build_editor(page)
const w = Window(e, size=(1000px, 900px))
const (; frames, at, click, shot) = drive(w)
frames()
chart(n) = e.nodes[(:block, K.CHART, page, n)]
block(n) = (s = K.block_lines(e.buf, K.CHART, n); e.buf.lines[s[1]+1:s[2]-1])
"Scroll the page until the `n`th chart has been laid out and drawn"
show_chart(n) = (K.show_line!(e, K.block_lines(e.buf, K.CHART, n)[2] + 1); frames(3); chart(n))
"The middle of the mark `m` of the chart `v`, in the window"
spot(v, m) = (v.box[1] + m.at[1] + m.at[3] / 2, v.box[2] + m.at[2] + m.at[4] / 2)
"The place in the chart `v` where a click chooses the colour at place `k`"
pick(v, k) = first(m for m in v.marks if m.kind == :pick && m.colour == k)
card(v) = v.parts[:colours].content
close!() = (onkey(w, KeyPress{Keys.escape}(0, w)); frames())

@testset "a click on the name of a row of a slope chart chooses its colour" begin
  v = show_chart(1)
  line(name) = first(m for m in v.marks if m.kind == :line && K.shown!(v).labels[m.label] == name)
  # Blue went down, so it's in ink. Green went up the most, so it's in the first colour.
  @test line("Blue").colour == 0 && line("Green").colour == 1
  at(spot(v, pick(v, 3)))
  @test K.cursor(v.parts[:area]) == :hand && any(q -> q.key == :tooltip, K.popups(w))
  click(spot(v, pick(v, 3)))
  m = card(v)
  @test m isa K.ChartColours && m.name == "Blue" && K.colour_title(v, m.place) == "Blue"
  # The card shows the colour that the row has now, ink, and no swatch of the chart's colours is its
  @test K.chart_hex(m.picker.color) == K.chart_hex(K.colours.ink) && V.chosen(m) == 0
  shot("slope colours.png")
  click(middle(rect(m.swatches[8])))
  @test block(1) == ["kind: slope", "colours: Blue = red"] && line("Blue").colour == 3
  @test K.chart_hex(K.chart_hue(chart(1), 3)) == K.chart_hex(K.series_colours()[8])
  # Reset gives it the colour that it has by itself again, and the line goes
  @test V.given(m) == "red" && rect(m.reset) !== nothing
  click(middle(rect(m.reset)))
  @test block(1) == ["kind: slope"] && line("Blue").colour == 0 && V.given(m) === nothing
  close!()
  # The card of the row that went up the most has the first colour picked
  click(spot(v, pick(v, 4)))
  @test card(v).name == "Green" && V.chosen(card(v)) == 1
  close!()
  @test !any(q -> q.content isa K.ChartColours, K.popups(w))
end

@testset "a click on the name of a group of a treemap chooses its colour, and on the rest of its box opens it" begin
  v = show_chart(2)
  europe = first(m for m in v.marks if m.kind == :words && m.text == "Europe")
  click((v.box[1] + europe.at[1] + 6, v.box[2] + europe.at[2] - 4))
  @test card(v).name == "Europe" && card(v).place == 2 && isempty(v.focus)
  shot("treemap colours.png")
  click(middle(rect(card(v).swatches[6])))
  @test block(2) == ["kind: treemap", "colours: Europe = green"]
  close!()
  # A click on a country of Europe opens it, and its countries keep its colour
  france = first(m for m in v.marks if m.kind == :tile && occursin("France", m.text))
  click(spot(v, france))
  @test v.focus == ["Europe"]
  # A box that opens nothing chooses the colour of its group. The mouse over it says its number.
  tile = first(m for m in v.marks if m.kind == :pick && m.style == :tile)
  @test tile.colour == 2
  click(spot(v, tile))
  @test card(v).name == "Europe" && V.given(card(v)) == "green"
  close!()
end

@testset "a click on the swatch of a name beside a sunburst chooses its colour" begin
  v = show_chart(3)
  click(spot(v, pick(v, 3)))
  @test card(v).name == "Asia"
  # Teal is Asia's own colour, so the line doesn't name it
  @test V.chosen(card(v)) == 3
  click(middle(rect(card(v).swatches[3])))
  @test block(3) == ["kind: sunburst"]
  click(middle(rect(card(v).swatches[5])))
  @test block(3) == ["kind: sunburst", "colours: Asia = pink"]
  close!()
end

@testset "a click on the key of a heatmap chooses its colour" begin
  v = show_chart(4)
  p = pick(v, 1)
  at(spot(v, p))
  @test K.cursor(v.parts[:area]) == :hand
  click(spot(v, p))
  m = card(v)
  @test m.name == "" && K.colour_title(v, 1) == "The squares" && V.chosen(m) == 1
  shot("heatmap colours.png")
  click(middle(rect(m.swatches[6])))
  @test block(4) == ["kind: heatmap", "colours: green"]
  @test K.chart_hex(K.chart_hue(chart(4), 1)) == K.chart_hex(K.series_colours()[6])
  click(middle(rect(m.reset)))
  @test block(4) == ["kind: heatmap"]
  close!()
end
