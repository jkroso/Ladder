# Tests for the ridgeline of chart.jl. Run them with `julia -O0 --project=. test/chart_ridgeline_test.jl`.

@use Test: @test, @testset
@use "../blocks/chart" => C

# Each character is 6 wide at size 11, and wider in proportion at any other size
measure(text, size) = 6.0 * length(text) * size / 11

# The highest temperature of some days, with the month that each is in
const JAN = [2, 4, 3, 5, 1, 3, 4, 6]
const JUL = [24, 26, 25, 28, 23, 27, 25, 26]
const DAYS = [[["Day", "Month", "High"]];
              [["2025-01-0$d", "Jan", "$(v)°"] for (d, v) in enumerate(JAN)];
              [["2025-07-0$d", "Jul", "$(v)°"] for (d, v) in enumerate(JUL)]]
# And of another town on the same days
const BOTH = [[["Day", "Month", "Zurich", "Lisbon"]]; [[r[1], r[2], r[3], "$(parse(Int, chop(r[3])) + 10)°"] for r in DAYS[2:end]]]

@testset "reading and writing a ridgeline" begin
  @test C.chart(["kind: ridgeline"]).kind == :ridgeline && C.chart(["ridges"]).kind == :ridgeline && C.chart(["kind: joyplot"]).kind == :ridgeline
  @test C.written(C.chart(["ridges"])) == ["kind: ridgeline"]
end

@testset "the groups of a ridgeline" begin
  c = C.chart(["kind: ridgeline"])
  d = C.data(c, DAYS, headed=true)
  # The months repeat, so they're the groups, and not the days. The numbers are along the bottom, and the months over them.
  @test d.problem == "" && C.grouped(d) && C.ridge_lines(d) == ["Jan", "Jul"] && [s.name for s in d.series] == ["High"]
  @test (d.x, d.y) == ("High", "Month") && d.after == "°"
  g = C.ridge_groups(d)
  @test [(x.line, x.series, x.row) for x in g] == [(1, 1, 1), (2, 1, 9)] && g[1].values == sort(Float64.(JAN))
  # `x` and `y` still name the axes
  named = C.data(C.chart(["kind: ridgeline", "x: Degrees", "y: none"]), DAYS, headed=true)
  @test (named.x, named.y) == ("Degrees", "")
  # A table with no column of words that repeat has a ridge for each column of numbers, even the first
  wide = [["Mon", "Tue"], ["31", "36"], ["29", "33"], ["34", "38"]]
  w = C.data(c, wide, headed=true)
  @test w.problem == "" && !C.grouped(w) && C.ridge_lines(w) == ["Mon", "Tue"] && (w.x, w.y) == ("", "")
  @test [(x.line, x.series, x.row) for x in C.ridge_groups(w)] == [(1, 1, 0), (2, 2, 0)]
  # Bars of the same table still take the first column as the names under them
  @test [s.name for s in C.data(C.Chart(), wide, headed=true).series] == ["Tue"]
  # `by` names the groups
  @test C.ridge_lines(C.data(C.chart(["kind: ridgeline", "by: Day"]), DAYS, headed=true)) == ["High"]
end

@testset "quartiles and how thick the numbers are" begin
  @test C.quantile([1.0, 2, 3, 4, 5], 0.5) == 3 && C.quantile([1.0, 2, 3, 4], 0.5) == 2.5 && C.quantile([1.0, 2, 3, 4, 5], 0.25) == 2
  @test C.quantile([7.0], 0.75) == 7
  @test C.bandwidth([5.0], 0.5) == 0.5 && C.bandwidth([5.0, 5, 5], 0.5) == 0.5 && C.bandwidth(collect(1.0:10), 0.1) > 1
  xs = range(-5, 5, length=101)
  f = C.density([0.0], xs, 1.0)
  @test f[51] ≈ 1 / sqrt(2π) && f[1] < 1e-5 && isapprox(sum(f) * 0.1, 1, atol=1e-3)
  # Many numbers go in bins first, and come to nearly the same
  many = sort([3sin(k) + cos(3k) for k in 1:2000])
  exact = [sum(exp(-0.5 * (x - v)^2 / 0.25) for v in many) / (length(many) * 0.5 * sqrt(2π)) for x in xs]
  @test maximum(abs.(C.density(many, xs, 0.5) .- exact)) < 0.01maximum(exact)
end

@testset "where the ridges go" begin
  d = C.data(C.chart(["kind: ridgeline"]), DAYS, headed=true)
  tall = C.ridge_height(d)
  marks = C.plot(d, :ridgeline, 600, tall, measure)
  ridges = filter(m -> m.kind == :ridge, marks)
  @test length(ridges) == 2
  jan, jul = ridges
  # July's ridge is on the line under January's and further right, and its colour is the strongest
  step = jul.at[2] - jan.at[2]
  @test step > 0 && jul.at[1] > jan.at[1] && jan.size ≈ C.RIDGE_FAINT && jul.size == 1
  @test jan.at[3] < jan.at[1] < jan.at[4] && all(p -> p[2] <= jan.at[2], jan.points) && length(jan.points) == C.RIDGE_STEPS
  # The tallest ridge rises RIDGE_RISE rows over its line, and every mark is in the chart
  @test maximum(r -> maximum(p -> r.at[2] - p[2], r.points), ridges) ≈ C.RIDGE_RISE * step
  @test all(m -> 0 <= m.at[1] <= 600 && 0 <= m.at[2] <= tall, marks)
  texts = [m.text for m in marks if m.kind == :words]
  @test all(in(texts), ["Jan", "Jul", "Month", "High", "Median", "0°", "3.5°", "25.5°"])
  @test count(m -> m.kind == :swatch && m.style == :ramp, marks) == 5
  # The mouse on a ridge's row picks it, up to a row over its line, or the height of a ridge over the first
  @test C.hit(marks, jul.at[1], jul.at[2] - 2) === jul && C.hit(marks, jan.at[1], jan.at[2] - step / 2) === jan
  @test C.hit(marks, 300, jul.at[2] - step / 2) === jul && C.hit(marks, 300, jan.at[2] - 1.5step) === jan
  @test C.hit(marks, 300, jan.at[2] - 2step) === nothing && C.hit(marks, 300, jul.at[2] + 20) === nothing
  @test C.said(d, jan) == "Jan:  median 3.5°  ·  middle half 2.75° to 4.25°  ·  8 numbers"
  @test C.ridge_y(jan, jan.points[3][1]) == jan.points[3][2] && C.ridge_y(jan, -10) == jan.at[2]
end

@testset "several columns of a ridgeline" begin
  d = C.data(C.chart(["kind: ridgeline"]), BOTH, headed=true)
  @test C.ridge_lines(d) == ["Jan", "Jul"] && (d.x, d.y) == ("", "Month")
  # Each column has a tab, and the chart draws the ridges of one column at a time
  @test C.tabs(d, :ridgeline) == [("Zurich", [1]), ("Lisbon", [2])]
  zurich, lisbon = (filter(m -> m.kind == :ridge, C.plot(d, :ridgeline, 600, C.ridge_height(d), measure; tab=k)) for k in 1:2)
  @test length(zurich) == length(lisbon) == 2 && all(r -> r.series == 1, zurich) && all(r -> r.series == 2, lisbon)
  @test C.said(d, lisbon[1]) == "Jan:  median 13.5°  ·  middle half 12.75° to 14.25°  ·  8 numbers"
  # A ridge is where it is in the other tab, and as tall and as strong, but further right by as much as its numbers are
  @test [r.at[2] for r in zurich] == [r.at[2] for r in lisbon] && lisbon[1].at[1] > zurich[1].at[1]
  @test isapprox(maximum(p -> zurich[1].at[2] - p[2], zurich[1].points), maximum(p -> lisbon[1].at[2] - p[2], lisbon[1].points), rtol=0.02)
  @test lisbon[2].size == 1 && zurich[1].size ≈ C.RIDGE_FAINT && lisbon[1].size < zurich[2].size < 1
  # The rows of the same name keep their place, so the ridges slide from one tab to the other
  @test [r.label for r in zurich] == [r.label for r in lisbon] == [1, 9]
  # A ridgeline of one column, or of a table that isn't in groups, has no tabs
  @test length(C.tabs(C.data(C.chart(["kind: ridgeline"]), DAYS, headed=true), :ridgeline)) == 1
  @test length(C.tabs(C.data(C.chart(["kind: ridgeline"]), [["Mon", "Tue"], ["31", "36"], ["29", "33"]], headed=true), :ridgeline)) == 1
  # The numbers along the bottom have no name, as they're of two columns: their tabs name them
  @test C.ridge_height(d) == C.ridge_height(C.data(C.chart(["kind: ridgeline"]), DAYS, headed=true)) - C.AXIS_H
end

@testset "a ridgeline of two tables" begin
  c = C.chart(["kind: ridgeline", "from: Zurich, Lisbon"])
  lisbon = [[["Day", "Month", "Lisbon"]]; [r[[1, 2, 4]] for r in BOTH[2:end]]]
  d = C.joined(c, [C.data(c, DAYS, headed=true, part=true), C.data(c, lisbon, headed=true, part=true)], ["Zurich", "Lisbon"])
  # The rows of both stay, so each month has all its days of each table
  @test d.problem == "" && length(d.labels) == 32 && C.ridge_lines(d) == ["Jan", "Jul"] && [s.name for s in d.series] == ["High", "Lisbon"]
  @test [length(g.values) for g in C.ridge_groups(d)] == [8, 8, 8, 8] && d.y == "Month"
end

@testset "a ridgeline as a picture" begin
  d = C.data(C.chart(["kind: ridgeline"]), DAYS, headed=true)
  look = (colours=["#2a78d6", "#eb6834"], ink="#222", dim="#777", line="#ddd", surface="#fff")
  picture = C.svg(C.plot(d, :ridgeline, 600, 300, measure), 600, 300; look...)
  @test count("<path", picture) == 2 && count("<polyline", picture) == 2 && occursin("fill-opacity=\"0.28\"", picture)
  @test occursin(">Jul</text>", picture) && occursin("<rect", picture)
end

@testset "a violin chart" begin
  c = C.chart(["kind: violin"])
  @test c.kind == :violin && C.chart(["violins"]).kind == :violin && C.written(c) == ["kind: violin"]
  d = C.data(c, DAYS, headed=true)
  # The months are the groups, along the bottom, and the numbers go up the side
  @test C.ridge_lines(d) == ["Jan", "Jul"] && (d.x, d.y) == ("Month", "High")
  tall = C.own_height(d, :violin)
  @test tall == C.violin_tall(d) == C.VIOLIN_TALL + C.AXIS_H
  marks = C.plot(d, :violin, 600, tall, measure)
  jan, jul = filter(m -> m.kind == :violin, marks)
  # Side by side, with July's median higher up, and each box from the first quartile up to the third
  @test jul.at[1] > jan.at[1] && jul.at[2] < jan.at[2] && jan.at[4] < jan.at[2] < jan.at[3]
  # A violin is the same on both sides of its middle, and the widest goes VIOLIN_WIDEST to each side
  n = length(jan.points) ÷ 2
  @test all(k -> jan.points[k][1] - jan.at[1] ≈ jan.at[1] - jan.points[2n+1-k][1] && jan.points[k][2] ≈ jan.points[2n+1-k][2], 1:n)
  @test isapprox(maximum(m -> maximum(p -> abs(p[1] - m.at[1]), m.points), (jan, jul)), C.VIOLIN_WIDEST, rtol=0.03)
  # It ends a little past its least number and its most, so it's a third of the height of the numbers up the side, and not all of it
  @test all(m -> (ys = [p[2] for p in m.points]; maximum(ys) - minimum(ys) < 150) && length(m.points) == 2C.RIDGE_STEPS, (jan, jul))
  @test all(m -> 0 <= m.at[1] <= 600 && 0 <= m.at[2] <= tall, marks) && jan.size ≈ C.RIDGE_FAINT && jul.size == 1
  texts = [m.text for m in marks if m.kind == :words]
  @test all(in(texts), ["Jan", "Jul", "Month", "High", "Median", "0°"])
  # The mouse on a violin's part of the width picks it, and says its numbers
  @test C.hit(marks, jan.at[1] + 5, jan.at[2]) === jan && C.hit(marks, jul.at[1] - 40, jul.at[2]) === jul && C.hit(marks, 2, jan.at[2]) === nothing
  @test C.said(d, jan) == "Jan:  median 3.5°  ·  middle half 2.75° to 4.25°  ·  8 numbers"
  # Two towns have a tab each, and a violin keeps its place and its row from one tab to the other
  both = C.data(c, BOTH, headed=true)
  @test C.tabs(both, :violin) == [("Zurich", [1]), ("Lisbon", [2])]
  zurich, lisbon = (filter(m -> m.kind == :violin, C.plot(both, :violin, 600, 300, measure; tab=k)) for k in 1:2)
  @test [m.at[1] for m in zurich] == [m.at[1] for m in lisbon] && all(k -> lisbon[k].at[2] < zurich[k].at[2], 1:2)
  @test [m.label for m in zurich] == [m.label for m in lisbon] == [1, 9]
  # A table with no column of words that repeat has a violin for each column of numbers
  wide = C.data(c, [["Mon", "Tue"], ["31", "36"], ["29", "33"], ["34", "38"]], headed=true)
  @test C.ridge_lines(wide) == ["Mon", "Tue"] && (wide.x, wide.y) == ("", "") && length(C.tabs(wide, :violin)) == 1
  look = (colours=["#2a78d6", "#eb6834"], ink="#222", dim="#777", line="#ddd", surface="#fff")
  picture = C.svg(marks, 600, tall; look...)
  @test count("<polygon", picture) == 2 && count("<circle", picture) == 2 && occursin(">Jul</text>", picture)
end

@testset "a ridgeline's height is its own, for a published page too" begin
  d = C.data(C.chart(["kind: ridgeline"]), DAYS, headed=true)
  @test C.own_height(d, :ridgeline) == C.ridge_height(d)
end

@testset "a box plot" begin
  c = C.chart(["kind: box plot"])
  @test c.kind == :boxplot && C.chart(["boxplot"]).kind == :boxplot && C.chart(["kind: box"]).kind == :boxplot && C.written(c) == ["kind: box plot"]
  # Tukey's whiskers: the least number and the most within one and a half times the height of the middle half
  @test C.whiskers([1.0, 2, 3, 4, 5]) == (1.0, 5.0) && C.whiskers([1.0, 2, 3, 4, 20]) == (1.0, 4.0)
  d = C.data(c, DAYS, headed=true)
  @test C.ridge_lines(d) == ["Jan", "Jul"] && (d.x, d.y) == ("Month", "High") && C.own_height(d, :boxplot) == C.violin_tall(d)
  marks = C.plot(d, :boxplot, 600, C.violin_tall(d), measure)
  jan, jul = filter(m -> m.kind == :box, marks)
  # A box goes from its third quartile at the top down to its first, with its median between and its whiskers outside
  @test jan.at[2] < jan.points[1][2] < jan.at[2] + jan.at[4] && jan.points[3][2] <= jan.at[2] && jan.points[2][2] >= jan.at[2] + jan.at[4]
  @test jul.points[1][2] < jan.points[1][2] && jan.at[3] == C.BOX_WIDE && !any(m -> m.style == :far, marks)
  @test C.said(d, jan) == "Jan:  median 3.5°  ·  middle half 2.75° to 4.25°  ·  8 numbers"
  @test C.hit(marks, jan.at[1] + 2, jan.points[1][2]) === jan && C.hit(marks, 2, jan.points[1][2]) === nothing
  # A number far from the others is a dot of its own, over its box, and the mouse can point at it
  far = C.data(c, [["Mon", "Tue"], ["31", "36"], ["29", "33"], ["34", "38"], ["33", "35"], ["30", "37"], ["60", "34"]], headed=true)
  marks = C.plot(far, :boxplot, 600, 300, measure)
  dot = only(m for m in marks if m.style == :far)
  mon = first(m for m in marks if m.kind == :box)
  @test dot.series == 1 && dot.at[1] ≈ mon.at[1] + mon.at[3] / 2 && dot.at[2] < mon.points[3][2]
  @test C.hit(marks, dot.at[1] + 2, dot.at[2] + 2) === dot && C.said(far, dot) == "Mon:  60, far from the others"
  @test C.said(far, mon) == "Mon:  median 32  ·  middle half 30.25 to 33.75  ·  6 numbers  ·  1 far from the others"
  # Two towns have a tab each, and a box keeps its place from one tab to the other
  both = C.data(c, BOTH, headed=true)
  @test C.tabs(both, :boxplot) == [("Zurich", [1]), ("Lisbon", [2])]
  zurich, lisbon = (filter(m -> m.kind == :box, C.plot(both, :boxplot, 600, 300, measure; tab=k)) for k in 1:2)
  @test [m.at[1] for m in zurich] == [m.at[1] for m in lisbon] && all(k -> lisbon[k].points[1][2] < zurich[k].points[1][2], 1:2)
  look = (colours=["#2a78d6", "#eb6834"], ink="#222", dim="#777", line="#ddd", surface="#fff")
  picture = C.svg(marks, 600, 300; look...)
  @test count("<rect", picture) >= 2 && occursin("<circle", picture) && occursin(">Mon</text>", picture)
end
