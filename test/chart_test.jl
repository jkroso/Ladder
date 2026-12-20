# Tests for chart.jl. Run them with `julia -O0 --project=. test/chart_test.jl`.

@use Test: @test, @testset
@use "../blocks/chart" => C
@use "github.com/jkroso/Units.jl/Money" USD
@use "github.com/jkroso/Units.jl" Percent yr

const TABLE = [["Month", "Sales", "Costs", "Note"],
               ["Jan", "\$1,200", "\$800", "slow"],
               ["Feb", "\$1,500.50", "\$900", ""],
               ["Mar", "-", "\$1,000", "wet"]]

@testset "numbers" begin
  @test C.number("12") == (12.0, "", "") && C.number(" 1,234.5 ") == (1234.5, "", "")
  @test C.number("\$1,200") == (1200.0, "\$", "") && C.number("45%") == (45.0, "", "%") && C.number("2.4 m") == (2.4, "", " m")
  @test C.number("-3") == (-3.0, "", "") && C.number("−\$3") == (-3.0, "\$", "") && C.number("**7**") == (7.0, "", "")
  @test C.number("3 days") == (3.0, "", " days") && C.number(".5") == (0.5, "", "")
  # Julia writes a very small or big number with an e, as a sheet shows it
  @test C.number("2.57816e-8%") == (2.57816e-8, "", "%") && C.number("1e6") == (1e6, "", "") && C.number("3E+2 m") == (300.0, "", " m")
  @test C.number("-1.5e-3") == (-1.5e-3, "", "") && C.number("2 eggs") == (2.0, "", " eggs") && C.number("2e") == (2.0, "", " e")
  @test C.number("Jan") === nothing && C.number("") === nothing && C.number("2026-11-16") === nothing && C.number("12 of 14") === nothing
  @test C.words(54.0) == "54" && C.words(14285.714) == "14,285.7" && C.words(0.256) == "0.26" && C.words(-1200) == "−1,200"
  @test C.words(1234567.5) == "1,234,567.5" && C.words(-0.001) == "0"
  @test C.short(20000, 40000) == "20K" && C.short(2.5e6, 5e6) == "2.5M" && C.short(2000, 8000) == "2,000"
  @test C.short(22.4e9, 24e9) == "22.4B"
  # A million and a billion are different amounts, not two small numbers with different words after them
  @test C.number("22.4 billion USD") == (22.4 * 1e9, "", " USD") && C.number("100 million USD") == (100e6, "", " USD")
  @test C.number("€2.5 million") == (2.5e6, "€", "") && C.number("-3 billion USD") == (-3e9, "", " USD")
  @test C.number("1.2 trillion USD")[1] == 1.2e12
  # The unit is on the value. The words in the cell are not what the chart measures.
  @test C.reading(22.4e9USD)[1] == Float64((22.4e9USD).value) && C.reading(100e6USD) == (1.0e8, "", " USD")
  @test C.reading(100e6USD)[1] < C.reading(22.4e9USD)[1] / 100
  # A rate goes right after its number, as the page writes it
  @test C.reading(1.0Percent/yr) == (1.0, "", "%/yr") && C.reading(0.5/yr) == (0.5, "", "/yr")
  @test C.number("1%/yr") == (1.0, "", "%/yr") && C.number("0.5/yr") == (0.5, "", "/yr")
end

@testset "the numbers beside a chart" begin
  @test C.ticks(0, 100) == [0, 20, 40, 60, 80, 100]
  @test C.ticks(0, 1500.5) == [0, 500, 1000, 1500, 2000]
  @test C.ticks(-30, 70) == [-40, -20, 0, 20, 40, 60, 80]
  @test C.ticks(0, 0.9) == [0, 0.2, 0.4, 0.6, 0.8, 1.0]
  @test first(C.ticks(5, 5)) < 5 < last(C.ticks(5, 5)) && first(C.ticks(0, 0)) < 0 < last(C.ticks(0, 0))
end

@testset "reading and writing" begin
  c = C.chart(["kind: lines", "title: Sales and costs", "by: Month", "show: Sales, Costs", "from: Budget", "stacked: yes"])
  @test c.kind == :lines && c.title == "Sales and costs" && c.by == "Month" && c.show == ["Sales", "Costs"] && c.from == "Budget"
  @test c.other == ["stacked: yes"] && isempty(c.rows)
  @test C.written(c) == ["kind: lines", "title: Sales and costs", "by: Month", "show: Sales, Costs", "from: Budget", "stacked: yes"]
  # `colour` is the colours line too, so the one column of a chart can have a colour
  @test C.chart(["colour: red"]).colours == ["" => "red"] && isempty(C.chart(["colour: red"]).other)
  # A block with nothing in it has bars, and the kind can stand by itself
  @test C.chart(String[]).kind == :bars && C.chart(["pie"]).kind == :pie && C.chart(["kind: line"]).kind == :lines
  @test C.written(C.chart(String[])) == ["kind: bars"]
  own = C.chart(["kind: pie", "", "Room | Area", "| Kitchen | 14 m² |", "Lounge | 22 m²"])
  @test own.rows == [["Room", "Area"], ["Kitchen", "14 m²"], ["Lounge", "22 m²"]]
  @test C.written(own) == ["kind: pie", "", "Room | Area", "Kitchen | 14 m²", "Lounge | 22 m²"]
  @test C.chart(C.written(own)).rows == own.rows
end

@testset "the unit of a sheet's rows" begin
  # The unit is what the row writes after its number, or the mark before it
  @test C.unit_of("5,457.94 USD") == "USD" && C.unit_of("1,500USD/ton") == "USD/ton" && C.unit_of("3,638.63kg") == "kg"
  @test C.unit_of("94.128m²") == "m²" && C.unit_of("\$1,200") == "\$" && C.unit_of("8%") == "%"
  @test C.unit_of("20") == C.NO_UNIT && C.unit_of("ƒ") === nothing && C.unit_of("") === nothing
  # The unit of the most rows comes first. Units of as many rows keep the order of the sheet.
  texts = ["94.128m²", "3,638.63kg", "1,500USD/ton", "5,457.94 USD", "3,682.56 USD", "500 USD", "ƒ"]
  @test C.units_of(texts) == ["USD" => 3, "m²" => 1, "kg" => 1, "USD/ton" => 1]
  @test C.unit_drawn(C.Chart(), texts) == "USD" && C.unit_drawn(C.chart(["unit: kg"]), texts) == "kg"
  @test C.unit_drawn(C.Chart(), ["ƒ"]) == ""
  # A unit line is read and written
  c = C.chart(["kind: pie", "unit: kg"])
  @test c.unit == "kg" && isempty(c.other) && C.written(c) == ["kind: pie", "unit: kg"]
  @test C.written(C.chart(["kind: pie"])) == ["kind: pie"]
end

@testset "what a chart shows" begin
  d = C.data(C.Chart(), TABLE, headed=true)
  @test d.problem == "" && d.labels == ["Jan", "Feb", "Mar"]
  @test [s.name for s in d.series] == ["Sales", "Costs"]
  @test d.series[1].values == [1200.0, 1500.5, nothing] && d.series[2].values == [800.0, 900.0, 1000.0]
  @test d.before == "\$" && d.after == "" && C.amount(d, 1500.5) == "\$1,500.5" && C.amount(d, -20) == "−\$20"
  @test C.extent(d) == (800.0, 1500.5) && C.scale(d, :bars) == [0, 500, 1000, 1500, 2000]
  # The first row is the names of the columns when it has no numbers
  @test C.data(C.Chart(), TABLE).labels == d.labels
  @test C.data(C.Chart(), [["Jan", "3"], ["Feb", "5"]]).labels == ["Jan", "Feb"]
  @test C.data(C.Chart(), [["3"], ["5"], ["4"]]).labels == ["1", "2", "3"]
  # `show` and `by` choose the columns
  c = C.chart(["show: costs", "by: Note"])
  d = C.data(c, TABLE, headed=true)
  @test [s.name for s in d.series] == ["Costs"] && d.labels == ["slow", "", "wet"]
  @test occursin("Profit", C.data(C.chart(["show: Profit"]), TABLE, headed=true).problem)
  @test occursin("Week", C.data(C.chart(["by: Week"]), TABLE, headed=true).problem)
  @test occursin("no numbers", C.data(C.chart(["show: Note"]), TABLE, headed=true).problem)
  @test !isempty(C.data(C.Chart(), Vector{String}[]).problem) && !isempty(C.data(C.Chart(), [["a", "b"], ["c", "d"]]).problem)
  # Lines that are far from 0 don't show it
  far = C.data(C.Chart(), [["a", "90"], ["b", "100"]])
  @test first(C.scale(far, :lines)) > 0 && first(C.scale(far, :bars)) == 0
end

@testset "a pie" begin
  rows = vcat([["Room", "Area"]], [[string("Room ", k), string(k, " m²")] for k in 1:10], [["Hall", "0 m²"], ["Shed", "-"]])
  d = C.data(C.chart(["pie"]), rows)
  @test C.SLICES == C.MOST == 8
  @test length(d.labels) == C.SLICES && d.labels[1] == "Room 10" && d.labels[end] == "Other"
  @test d.series[1].values[end] == 1 + 2 + 3 && sum(d.series[1].values) == 55 && d.after == " m²"
  # A pie of 8 parts shows each of them, with no Other
  eight = C.data(C.chart(["pie"]), rows[1:9])
  @test length(eight.labels) == 8 && !("Other" in eight.labels)
  @test !isempty(C.data(C.chart(["pie"]), [["a", "0"], ["b", "-2"]]).problem)
end

# Each character is 6 wide at size 11, and wider in proportion at any other size
measure(text, size) = 6.0 * length(text) * size / 11

@testset "where the bars go" begin
  d = C.data(C.Chart(), TABLE, headed=true)
  marks = C.plot(d, :bars, 600, 260, measure)
  bars = filter(m -> m.kind == :bar, marks)
  @test length(bars) == 5   # March has no sales
  @test all(m -> m.at[3] <= C.BAR_MOST && m.at[1] >= 0 && m.at[1] + m.at[3] <= 600 && m.at[2] >= 0 && m.at[2] + m.at[4] <= 260, bars)
  # Every bar stands on the line of 0, and a bigger number has a taller bar
  zero = only(m for m in marks if m.kind == :rule && m.style == :strong).at[2]
  @test all(m -> m.at[2] + m.at[4] ≈ zero, bars)
  jan, feb = bars[1], bars[3]
  @test (jan.label, jan.series, feb.label, feb.series) == (1, 1, 2, 1) && feb.at[4] > jan.at[4]
  # Two bars of one month are side by side, with a gap between them
  @test bars[2].at[1] ≈ jan.at[1] + jan.at[3] + C.BAR_GAP
  # Two columns have their names over the chart, and the months are under it
  texts = [m.text for m in marks if m.kind == :words]
  @test all(in(texts), ["Sales", "Costs", "Jan", "Feb", "Mar", "\$0", "\$2,000"])
  @test count(m -> m.kind == :swatch, marks) == 2
  @test C.hit(marks, jan.at[1] + 2, 20).label == 1 && C.hit(marks, 2, 20) === nothing
  @test C.said(d, feb) == "Feb  ·  Sales:  \$1,500.5"
  # One column of numbers has no names over it, and each number is over its bar
  one = C.data(C.chart(["show: Costs"]), TABLE, headed=true)
  marks = C.plot(one, :bars, 600, 260, measure)
  @test count(m -> m.kind == :swatch, marks) == 0 && "\$900" in [m.text for m in marks if m.kind == :words]
  @test C.said(one, first(m for m in marks if m.kind == :bar)) == "Jan:  \$800"
  # A bar of a number under 0 hangs from the line of 0
  under = C.plot(C.data(C.Chart(), [["a", "5"], ["b", "-3"]]), :bars, 400, 200, measure)
  down = only(m for m in under if m.kind == :bar && m.style == :down)
  zero = only(m for m in under if m.kind == :rule && m.style == :strong).at[2]
  @test down.at[2] ≈ zero && down.at[4] > 0
  # A lot of bars have a name under only some of them
  many = C.data(C.Chart(), [[string("Week ", k), string(k)] for k in 1:60])
  marks = C.plot(many, :bars, 400, 200, measure)
  @test count(m -> m.kind == :bar, marks) == 60 && count(m -> m.kind == :words && startswith(m.text, "Week"), marks) < 20
  @test isempty(C.plot(C.data(C.Chart(), Vector{String}[]), :bars, 400, 200, measure))
end

@testset "where the lines and the slices go" begin
  d = C.data(C.Chart(), TABLE, headed=true)
  marks = C.plot(d, :lines, 600, 260, measure)
  lines = filter(m -> m.kind == :line, marks)
  @test length(lines) == 2 && length(lines[1].points) == 2 && length(lines[2].points) == 3
  dots = filter(m -> m.kind == :dot, marks)
  @test length(dots) == 5 && all(m -> m.at[3] == 4, dots)
  @test C.hit(marks, dots[1].at[1] + 3, dots[1].at[2] - 3) === dots[1] && C.hit(marks, dots[1].at[1] + 40, dots[1].at[2] - 40) === nothing
  pie = C.data(C.chart(["pie"]), [["Kitchen", "10 m²"], ["Lounge", "30 m²"]])
  marks = C.plot(pie, :pie, 600, 240, measure)
  slices = filter(m -> m.kind == :slice, marks)
  @test length(slices) == 2 && slices[1].label == 1 && slices[1].at[3] ≈ -π / 2 && slices[1].at[4] ≈ π && slices[2].at[4] ≈ 3π / 2
  cx, cy, r = slices[1].at[1], slices[1].at[2], slices[1].size
  # The first slice starts at the top and goes round by the right
  @test C.hit(marks, cx + r / 2, cy) === slices[1] && C.hit(marks, cx - r / 2, cy - r / 2) === slices[2] && C.hit(marks, cx + 2r, cy) === nothing
  @test C.said(pie, slices[1]) == "Lounge:  30 m²  ·  75%"
  @test "30 m²  ·  75%" in [m.text for m in marks if m.kind == :words]
  # A narrow pie has no room for the shares too, so its names get all the room
  parts = C.data(C.chart(["pie"]), [["Part", "Cost"], ["Converters", "74,996.25 USD"], ["Attitude control", "54,750 USD"],
                                    ["What holds the cells out", "5,109.62 USD"]], headed=true)
  texts = [m.text for m in C.plot(parts, :pie, 420, 204, measure) if m.kind == :words]
  @test texts == ["Converters", "Attitude control", "What holds the cells out"]
  texts = [m.text for m in C.plot(parts, :pie, 900, 204, measure) if m.kind == :words]
  @test "What holds the cells out" in texts && any(t -> endswith(t, "%"), texts)
  # The total is not a slice. A million stays a million, and a billion stays a billion.
  costs = [["Part", "Cost"], ["The satellites", "22.4 billion USD"], ["The launches", "1.65 billion USD"],
           ["The design", "100 million USD"], ["Deorbit", "21 million USD"], ["In all", "24.2 billion USD"]]
  d = C.data(C.chart(["pie"]), costs, headed=true)
  @test d.labels == ["The satellites", "The launches", "The design", "Deorbit"]
  @test d.apart == ("In all", 24.2 * 1e9) && d.after == " USD"
  @test d.series[1].values == [22.4 * 1e9, 1.65 * 1e9, 100e6, 21e6]
  @test C.amount(d, 22.4 * 1e9) == "22.4 billion USD" && C.amount(d, 100e6) == "100 million USD"
  marks = C.plot(d, :pie, 700, 280, measure)
  @test count(m -> m.kind == :slice, marks) == 4
  texts = [m.text for m in marks if m.kind == :words]
  @test all(t -> any(s -> occursin(t, s), texts), ["In all", "24.2 billion USD", "22.4 billion USD", "100 million USD", "21 million USD"])
  bars = C.data(C.Chart(), costs, headed=true)
  @test bars.labels == ["The satellites", "The launches", "The design", "Deorbit"] && bars.apart[1] == "In all"
  @test C.data(C.Chart(), TABLE, headed=true).apart === nothing
  # The cell text says 1 and 2. The amounts are in USD, so the pie uses those.
  money = [["Part", "Cost"], ["Satellites", "1"], ["Design", "2"], ["In all", "3"]]
  amounts = Any[Any[nothing, nothing], Any[nothing, 22.4e9USD], Any[nothing, 100e6USD], Any[nothing, 22.5e9USD]]
  paid = C.data(C.chart(["pie"]), money, headed=true, values=amounts)
  @test paid.series[1].values == [Float64((22.4e9USD).value), 1.0e8]
  @test paid.apart == ("In all", Float64((22.5e9USD).value)) && paid.after == " USD"
end

@testset "a chart as a picture" begin
  d = C.data(C.Chart(), TABLE, headed=true)
  look = (colours=["#2a78d6", "#eb6834"], ink="#222", dim="#777", line="#ddd", surface="#fff")
  for kind in (:bars, :lines)
    picture = C.svg(C.plot(d, kind, 600, 260, measure), 600, 260; look...)
    @test startswith(picture, "<svg") && endswith(picture, "</svg>") && occursin("#eb6834", picture) && occursin(">Feb</text>", picture)
    @test occursin(kind == :bars ? "<path" : "<polyline", picture)
  end
  amp = C.data(C.chart(["pie"]), [["Nuts & bolts", "3"], ["<Glue>", "1"]])
  picture = C.svg(C.plot(amp, :pie, 600, 240, measure), 600, 240; look...)
  @test occursin("Nuts &amp; bolts", picture) && occursin("&lt;Glue&gt;", picture) && occursin("<polygon", picture)
  @test C.fit("A long name of a thing", 60, measure) == "A long na…" && C.fit("Short", 60, measure) == "Short"
end

@testset "the colours of a pie" begin
  # Each slice has the colour of its row in the table, so two pies of one table show a row in the same colour
  parts = [[["Part", "Cost", "Weight"]]; [[string("Part ", k), string(k), string(12 - k)] for k in 1:11]]
  cost = C.data(C.chart(["kind: pie", "show: Cost"]), parts, headed=true)
  weight = C.data(C.chart(["kind: pie", "show: Weight"]), parts, headed=true)
  @test cost.labels[1] == "Part 11" && cost.colours[1] == 11 && weight.labels[1] == "Part 1" && weight.colours[1] == 1
  # Other is a different set of rows in each pie, so it has the colour of no row
  @test cost.labels[end] == weight.labels[end] == "Other" && cost.colours[end] == weight.colours[end] == 0
  both = setdiff(intersect(cost.labels, weight.labels), ["Other"])
  @test both == ["Part 7", "Part 6", "Part 5"]
  @test all(l -> cost.colours[findfirst(==(l), cost.labels)] == weight.colours[findfirst(==(l), weight.labels)], both)
  marks = C.plot(cost, :pie, 600, 240, measure)
  @test [m.colour for m in marks if m.kind == :slice] == [m.colour for m in marks if m.kind == :swatch] == cost.colours
  # A total row and an empty row don't move the colours of the rows after them
  @test C.data(C.chart(["pie"]), [["a", "1"], ["", ""], ["b", "5"], ["Total", "6"]]).colours == [2, 1]
  # Past the last colour, the colours come round again darker, then lighter
  @test C.shade(3, 8) == (3, 0.0) && C.shade(11, 8) == (3, -0.35) && C.shade(19, 8) == (3, 0.4) && C.shade(27, 8) == (3, 0.0)
  two = ["#2a78d6", "#eb6834"]
  @test C.coloured(two, 2) == "#eb6834" && C.coloured(two, 3) == "#1b4e8b" && C.coloured(two, 5) == "#7faee6"
  @test C.coloured(["red", "blue"], 3) == "red"
  eight = ["#2a78d6", "#eb6834", "#1baf7a", "#eda100", "#e87ba4", "#008300", "#6250d6", "#e34948"]
  picture = C.svg(marks, 600, 240, colours=eight, ink="#222", dim="#777", line="#ddd", surface="#fff")
  @test occursin("fill=\"#1b4e8b\"", picture) && occursin("fill=\"#777\"", picture)
  # Bars and lines still have a colour for each column
  @test C.data(C.Chart(), TABLE, headed=true).colours == Int[]
end

@testset "a colours line chooses the colour of a column or a row" begin
  c = C.chart(["kind: bars", "colours: Sales = red, Costs = #00aa88", "title: Money"])
  @test c.colours == ["Sales" => "red", "Costs" => "#00aa88"] && c.title == "Money" && isempty(c.other)
  @test C.written(c) == ["kind: bars", "title: Money", "colours: Sales = red, Costs = #00aa88"]
  @test C.chart(["colors: red, Costs=blue"]).colours == ["" => "red", "Costs" => "blue"]
  @test C.written(C.chart(["colors: red, Costs=blue"]))[2] == "colours: red, Costs = blue"
  d = C.data(C.Chart(), TABLE, headed=true)
  @test C.colour_names(d, :bars) == [1 => "Sales", 2 => "Costs"] && C.colour_names(d, :lines) == C.colour_names(d, :bars)
  @test C.colour_names(d, :heatmap) == [1 => ""] && isempty(C.colour_names(d, :kanban))
  @test C.paint(c, d, :bars) == Dict(1 => "red", 2 => "#00aa88") && isempty(C.paint(C.Chart(), d, :bars))
  # A name is the same in capitals, and a name of no column gives nothing
  @test C.paint(C.chart(["colours: sales = red, Profit = blue"]), d, :bars) == Dict(1 => "red")
  # A colour with no name goes to the first column that no name takes
  @test C.paint(C.chart(["colours: blue, Sales = red"]), d, :bars) == Dict(1 => "red", 2 => "blue")
  @test C.paint(C.chart(["colours: red, blue"]), d, :bars) == Dict(1 => "red", 2 => "blue")
  # A pie's colours are its rows'
  rooms = C.data(C.chart(["kind: pie"]), [["Room", "Area"], ["Kitchen", "14"], ["Lounge", "22"]], headed=true)
  @test C.colour_names(rooms, :pie) == [2 => "Lounge", 1 => "Kitchen"]
  @test C.paint(C.chart(["kind: pie", "colours: Kitchen = green"]), rooms, :pie) == Dict(1 => "green")

  # A new colour takes the place of the one that the column had in the line
  @test C.recoloured(c, d, :bars, 2, "Costs", "green").colours == ["Sales" => "red", "Costs" => "green"]
  @test c.colours[2] == ("Costs" => "#00aa88")
  @test C.recoloured(C.Chart(), d, :bars, 2, "Costs", "green").colours == ["Costs" => "green"]
  # The chart's own colour takes the column out of the line, and the line goes when it names nothing
  @test C.recoloured(c, d, :bars, 1, "Sales", nothing).colours == ["Costs" => "#00aa88"]
  alone = C.recoloured(C.chart(["colours: Sales = red"]), d, :bars, 1, "Sales", nothing)
  @test isempty(alone.colours) && C.written(alone) == ["kind: bars"]
  # A colour with no name keeps its place, so the colours after it keep theirs
  plain = C.chart(["colours: red, blue"])
  @test C.recoloured(plain, d, :bars, 1, "Sales", "green").colours == ["Sales" => "green", "" => "blue"]
  @test C.paint(C.recoloured(plain, d, :bars, 1, "Sales", "green"), d, :bars) == Dict(1 => "green", 2 => "blue")
  @test C.paint(C.recoloured(plain, d, :bars, 1, "Sales", nothing), d, :bars) == Dict(1 => "blue", 2 => "blue")
  @test C.paint(C.recoloured(C.chart(["colours: Sales = green, red"]), d, :bars, 1, "Sales", nothing), d, :bars) == Dict(1 => "blue", 2 => "red")

  # The swatch of a name over the chart is where a click chooses its colour. A click on the name does nothing.
  marks = C.plot(d, :bars, 600, 260, measure)
  picks = filter(m -> m.kind == :pick, marks)
  @test [m.colour for m in picks] == [1, 2]
  swatch = first(m for m in marks if m.kind == :swatch && m.colour == 2)
  name = first(m for m in marks if m.kind == :words && m.text == "Costs")
  @test C.pick_at(marks, swatch.at[1] + 5, swatch.at[2] + 5) === picks[2] && C.pick_at(marks, name.at[1] + 10, name.at[2] - 4) === nothing
  @test C.pick_at(marks, 300, 200) === nothing && C.hit(marks, swatch.at[1] + 5, swatch.at[2] + 5) === nothing
  # The card of colours points at the middle of the swatch
  middle(m) = (m.at[1] + m.at[3] / 2, m.at[2] + m.at[4] / 2)
  on_swatches(marks) = all(p -> any(s -> s.kind == :swatch && s.colour == p.colour && all(middle(s) .≈ middle(p)), marks), filter(m -> m.kind == :pick, marks))
  on_names(marks) = any(m -> m.kind == :words && C.pick_at(marks, m.at[1] + 6, m.at[2] - 4) !== nothing, marks)
  @test on_swatches(marks) && !on_names(marks)
  # So is the swatch of a row beside a pie, and beside a waffle. Other has no colour of its own to choose.
  pie = C.plot(rooms, :pie, 600, 240, measure)
  @test [m.colour for m in pie if m.kind == :pick] == [2, 1] && on_swatches(pie) && !on_names(pie)
  many = C.data(C.chart(["kind: pie"]), [[string("Part ", k), string(k)] for k in 1:11])
  @test count(m -> m.kind == :pick, C.plot(many, :pie, 600, 240, measure)) == C.SLICES - 1
  waffle = C.plot(C.data(C.chart(["kind: waffle"]), [["Room", "Area"], ["Kitchen", "14"], ["Lounge", "22"]], headed=true), :waffle, 600, 300, measure)
  @test [m.colour for m in waffle if m.kind == :pick] == [1, 2] && on_swatches(waffle) && !on_names(waffle)
  # One column has no names over it, so nothing to click there
  @test !any(m -> m.kind == :pick, C.plot(C.data(C.chart(["show: Sales"]), TABLE, headed=true), :bars, 600, 260, measure))

  # A picture of the chart has the colours of its line. A name of the chart's own colours is its colour.
  eight = ["#2a78d6", "#eb6834", "#1baf7a", "#eda100", "#e87ba4", "#008300", "#6250d6", "#e34948"]
  look = (colours=eight, ink="#222", dim="#777", line="#ddd", surface="#fff")
  picture = C.svg(marks, 600, 260; look..., paint=C.paint(c, d, :bars))
  @test occursin("fill=\"#e34948\"", picture) && occursin("fill=\"#00aa88\"", picture) && !occursin("#2a78d6", picture) && !occursin("#eb6834", picture)
  @test C.css_paint("Teal", eight) == "#1baf7a" && C.css_paint("#ABC", eight) == "#abc" && C.css_paint("navy", eight) == "navy"
  @test C.css_paint("url(x)", eight) === nothing
  # A colour that CSS can't read leaves the chart's own
  @test occursin("fill=\"#2a78d6\"", C.svg(marks, 600, 260; look..., paint=Dict(1 => "\"><script>")))
  @test length(C.PALETTE) == length(eight)
end

@testset "the other kinds of chart have colours to choose too" begin
  eight = ["#2a78d6", "#eb6834", "#1baf7a", "#eda100", "#e87ba4", "#008300", "#6250d6", "#e34948"]
  look = (colours=eight, ink="#222", dim="#777", line="#ddd", surface="#fff")
  only(kind, marks) = (ps = [m for m in marks if m.kind == :pick]; @test length(ps) == 1 && ps[1].colour == 1; ps[1])
  middle(m) = (m.at[1] + m.at[3] / 2, m.at[2] + m.at[4] / 2)

  # A heatmap has one colour, with no name, and a click on its key chooses it
  d = C.data(C.chart(["kind: heatmap"]), [["Day", "Commits"], ["2025-03-17", "2"], ["2025-03-18", "3"], ["2025-03-20", "6"]])
  @test C.colour_names(d, :heatmap) == [1 => ""] && C.paint(C.chart(["colours: green"]), d, :heatmap) == Dict(1 => "green")
  marks = C.plot(d, :heatmap, 600, C.heat_tall(d, 600, measure), measure)
  pick = only(:heatmap, marks)
  key = [m for m in marks if m.kind == :cell && m.label == 0]
  @test !isempty(key) && all(m -> C.pick_at(marks, middle(m)...) === pick, key)
  @test occursin("#123456", C.svg(marks, 600, 200; look..., paint=Dict(1 => "#123456")))
  # Its own colour takes it out of the line
  @test isempty(C.recoloured(C.chart(["colours: green"]), d, :heatmap, 1, "", nothing).colours)
  @test C.recoloured(C.Chart(), d, :heatmap, 1, "", "green").colours == ["" => "green"]

  # So have a ridgeline, a violin chart and a box plot, and a click on the key of how strong their colour is chooses it
  days = [[["Day", "Month", "High"]]; [["2025-01-0$k", "Jan", "$v"] for (k, v) in enumerate([2, 4, 3, 5])];
          [["2025-07-0$k", "Jul", "$v"] for (k, v) in enumerate([24, 26, 25, 28])]]
  for kind in (:ridgeline, :violin, :boxplot)
    d = C.data(C.chart(["kind: $kind"]), days, headed=true)
    @test C.colour_names(d, kind) == [1 => ""]
    marks = C.plot(d, kind, 600, 300, measure)
    pick = only(kind, marks)
    ramp = [m for m in marks if m.kind == :swatch && m.style == :ramp]
    @test length(ramp) == 5 && all(m -> C.pick_at(marks, middle(m)...) === pick, ramp)
  end

  # A slope chart's rows are in ink, and the row that went up the most is in the first colour. A colour with no name is
  # that row's. A row that the line names has a colour of its own, at the place after its own.
  teams = [["Team", "2024", "2025"], ["Red", "3", "5"], ["Blue", "4", "2"], ["Green", "1", "6"]]
  d = C.data(C.chart(["kind: slope"]), teams, headed=true)
  @test C.colour_names(d, :slope) == [1 => "", 2 => "Red", 3 => "Blue", 4 => "Green"]
  line(marks, name) = first(m for m in marks if m.kind == :line && d.labels[m.label] == name)
  marks = C.plot(d, :slope, 600, 300, measure)
  @test line(marks, "Green").colour == 1 && line(marks, "Blue").colour == 0 && line(marks, "Red").colour == 0
  @test sort([m.colour for m in marks if m.kind == :pick]) == [2, 3, 4]
  # A click on a row's name chooses its colour
  blue = first(m for m in marks if m.kind == :words && m.text == "Blue")
  @test C.pick_at(marks, blue.at[1] - 10, blue.at[2] - 4).colour == 3
  c = C.chart(["kind: slope", "colours: Blue = red, green"])
  @test C.paint(c, d, :slope) == Dict(3 => "red", 1 => "green")
  painted = C.plot(d, :slope, 600, 300, measure; painted=keys(C.paint(c, d, :slope)))
  @test line(painted, "Blue").colour == 3 && line(painted, "Green").colour == 1 && line(painted, "Red").colour == 0
  @test occursin("#e34948", C.svg(painted, 600, 300; look..., paint=C.paint(c, d, :slope)))
  # A row has no colour of its own among the chart's, so taking its colour away takes it out of the line
  @test C.own_colour(:slope, 3) == 0 && C.own_colour(:slope, 1) == 1 && C.own_colour(:bars, 2) == 2 && C.own_colour(:bars, 9) == 0
  @test C.recoloured(c, d, :slope, 3, "Blue", nothing).colours == ["" => "green"]

  # A treemap colours the parts of the whole by name, and a click on the name of a group, or on a box that opens
  # nothing, chooses its colour
  regions = [["Region", "Country", "ARR"], ["North America", "United States", "18"], ["", "Canada", "2"],
             ["Europe", "Germany", "4"], ["", "France", "2"], ["Asia", "Japan", "3"]]
  d = C.data(C.chart(["kind: treemap"]), regions, headed=true)
  @test C.colour_names(d, :treemap) == [1 => "North America", 2 => "Europe", 3 => "Asia"]
  @test C.colour_names(d, :treemap; focus=["Europe"]) == C.colour_names(d, :treemap)
  @test C.paint(C.chart(["colours: europe = red"]), d, :treemap) == Dict(2 => "red")
  marks = C.plot(d, :treemap, 600, 360, measure)
  heads = [m for m in marks if m.kind == :pick && m.style != :tile]
  @test sort([m.colour for m in heads]) == [1, 2, 3]
  europe = first(m for m in marks if m.kind == :words && m.text == "Europe")
  @test C.pick_at(marks, europe.at[1] + 4, europe.at[2] - 4).colour == 2
  # Opened at Europe, its countries have its colour
  inside = C.plot(d, :treemap, 600, 360, measure; focus=["Europe"])
  tiles = [m for m in inside if m.kind == :pick && m.style == :tile]
  @test length(tiles) == 2 && all(m -> m.colour == 2, tiles)
  # A treemap of rows in no groups colours each row as a pie does
  flat = C.data(C.chart(["kind: treemap"]), [["Room", "Area"], ["Kitchen", "14"], ["Lounge", "22"]], headed=true)
  @test sort(C.colour_names(flat, :treemap)) == sort(C.colour_names(flat, :pie))

  # A sunburst and a doughnut colour the parts of the group that they're open at, and a click on the swatch of a name
  # beside them chooses its colour
  for kind in (:sunburst, :doughnut)
    d = C.data(C.chart(["kind: $kind"]), regions, headed=true)
    @test C.colour_names(d, kind) == [1 => "North America", 2 => "Europe", 3 => "Asia"]
    @test C.colour_names(d, kind; focus=["Europe"]) == [1 => "Germany", 2 => "France"]
    @test C.paint(C.chart(["colours: France = red"]), d, kind; focus=["Europe"]) == Dict(2 => "red")
    @test isempty(C.paint(C.chart(["colours: France = red"]), d, kind))
    marks = C.plot(d, kind, 600, 300, measure)
    @test sort([m.colour for m in marks if m.kind == :pick]) == [1, 2, 3]
    @test all(p -> any(s -> s.kind == :swatch && s.colour == p.colour && all(middle(s) .≈ middle(p)), marks), filter(m -> m.kind == :pick, marks))
    @test !any(m -> m.kind == :words && m.text in ("North America", "Europe", "Asia") && C.pick_at(marks, m.at[1] + 6, m.at[2] - 4) !== nothing, marks)
    @test sort([m.colour for m in C.plot(d, kind, 600, 300, measure; focus=["Europe"]) if m.kind == :pick]) == [1, 2]
  end
end

@testset "a chart of several tables" begin
  cells = [["Age", "Power"], ["0", "100%"], ["5", "90%"], ["10", "80%"]]
  chips = [["Age", "Working"], ["0", "100%"], ["10", "60%"], ["20", "20%"]]
  c = C.chart(["kind: lines", "from: Cells, Chips"])
  parts = [C.data(c, cells, headed=true, by_first=true, part=true), C.data(c, chips, headed=true, by_first=true, part=true)]
  d = C.joined(c, parts, ["Cells", "Chips"])
  # The names of both go in the order of their numbers, and a name that a table hasn't got is a gap in its line
  @test d.problem == "" && d.labels == ["0", "5", "10", "20"] && [s.name for s in d.series] == ["Power", "Working"]
  @test d.series[1].values == [100.0, 90.0, 80.0, nothing] && d.series[2].values == [100.0, nothing, 60.0, 20.0] && d.after == "%"
  # `show` names columns of any of the tables
  c.show = ["Working"]
  d = C.joined(c, [C.data(c, t, headed=true, by_first=true, part=true) for t in (cells, chips)], ["Cells", "Chips"])
  @test [s.name for s in d.series] == ["Working"] && d.labels == ["0", "10", "20"]
  c.show = ["Heat"]
  @test C.joined(c, [C.data(c, t, headed=true, by_first=true, part=true) for t in (cells, chips)], ["Cells", "Chips"]).problem == "No table has a column called “Heat”."
  # Two columns with one name get the names of their tables, and words stay in the order the tables have them
  c = C.chart(String[])
  d = C.joined(c, [C.data(c, TABLE, headed=true, part=true), C.data(c, [["Month", "Sales"], ["Apr", "\$700"], ["Jan", "\$5"]], headed=true, part=true)], ["2025", "2026"])
  @test d.labels == ["Jan", "Feb", "Mar", "Apr"] && [s.name for s in d.series] == ["Sales (2025)", "Costs", "Sales (2026)"]
  @test d.series[3].values == [5.0, nothing, nothing, 700.0] && d.before == "\$"
  # A table's problem says which table it is
  @test C.joined(c, [C.data(c, TABLE, headed=true, part=true), C.nothing_to_draw("This table has no rows yet.")], ["2025", "2026"]).problem ==
        "The table “2026” has no rows yet."
end

@testset "the names of the axes" begin
  # The heading of the column that names the bars is under the chart. One column of numbers names the numbers on the left.
  d = C.data(C.chart(["show: Costs"]), TABLE, headed=true)
  @test (d.x, d.y) == ("Month", "Costs")
  # Several columns have their names over the chart, so the numbers on the left have none
  @test (C.data(C.Chart(), TABLE, headed=true).x, C.data(C.Chart(), TABLE, headed=true).y) == ("Month", "")
  # The block can name them, or take a name away
  c = C.chart(["x: The month", "y: none"])
  @test (c.x, c.y) == ("The month", "none") && C.written(c) == ["kind: bars", "x: The month", "y: none"]
  d = C.data(c, TABLE, headed=true)
  @test (d.x, d.y) == ("The month", "")
  @test C.data(C.chart(["y: Dollars"]), TABLE, headed=true).y == "Dollars"
  # A table with no headings has no names, and nor do rows that only have their numbers
  @test (C.data(C.Chart(), [["Jan", "3"], ["Feb", "5"]]).x, C.data(C.Chart(), [["3"], ["5"]]).x) == ("", "")
  # When every column is numbers, the first names the rows, as the sizes along the bottom of a line do
  sizes = [["Concurrent tokens (batch)", "Chip throughput (tokens/s)"], ["1", "125"], ["50", "6250"], ["100", "12500"]]
  d = C.data(C.chart(["kind: lines"]), sizes)
  @test d.labels == ["1", "50", "100"] && [s.name for s in d.series] == ["Chip throughput (tokens/s)"]
  @test (d.x, d.y) == ("Concurrent tokens (batch)", "Chip throughput (tokens/s)")
  # unless `show` draws that column
  @test [s.name for s in C.data(C.chart(["show: Concurrent tokens (batch)"]), sizes).series] == ["Concurrent tokens (batch)"]
  # The names go under the chart and at the top of the numbers on the left. The chart is taller by as much, so its lines keep their room.
  marks = C.plot(d, :lines, 600, 260 + C.axis_room(d, :lines), measure)
  words = Dict(m.text => m for m in marks if m.kind == :words)
  under, up, first_size = words["Concurrent tokens (batch)"], words["Chip throughput (tokens/s)"], words["50"]
  @test under.style == :middle && under.at[2] > first_size.at[2] && under.at[2] <= 260 + C.axis_room(d, :lines)
  @test up.style == :start && up.at[2] < minimum(m.at[2] for m in marks if m.kind == :rule)
  plain = C.data(C.chart(["x: none", "y: none"]), sizes)
  @test C.axis_room(plain, :lines) == 0 && C.axis_room(d, :lines) == 2C.AXIS_H && C.axis_room(d, :pie) == 0
  dots(m) = sort([p.at[2] for p in m if p.kind == :dot])
  @test dots(marks) ≈ dots(C.plot(plain, :lines, 600, 260, measure)) .+ C.AXIS_H
  # A total shares its row with the name of the numbers
  costs = [["Part", "Cost"], ["Cells", "3"], ["Chips", "5"], ["In all", "8"]]
  withtotal = C.data(C.Chart(), costs)
  @test withtotal.y == "Cost" && C.axis_room(withtotal, :bars) == C.AXIS_H
  marks = C.plot(withtotal, :bars, 600, 260, measure)
  @test only(m for m in marks if m.text == "Cost").at[2] == only(m for m in marks if startswith(m.text, "In all")).at[2]
  # A picture has them too
  @test occursin(">Concurrent tokens (batch)</text>", C.svg(C.plot(d, :lines, 600, 296, measure), 600, 296, colours=["#2a78d6"], ink="#222", dim="#777", line="#ddd", surface="#fff"))
  # Several tables have a name under the chart when they agree on it
  parts = [C.data(C.chart(String[]), t, headed=true, by_first=true, part=true) for t in ([["Age", "Power"], ["0", "100"]], [["Age", "Working"], ["0", "90"]])]
  @test C.joined(C.chart(String[]), parts, ["Cells", "Chips"]).x == "Age" && C.joined(C.chart(String[]), parts, ["Cells", "Chips"]).y == ""
  parts[2] = C.data(C.chart(String[]), [["Year", "Working"], ["0", "90"]], headed=true, by_first=true, part=true)
  @test C.joined(C.chart(["y: %"]), parts, ["Cells", "Chips"]).x == "" && C.joined(C.chart(["y: %"]), parts, ["Cells", "Chips"]).y == "%"
end

@testset "a heatmap" begin
  # The kind has a name of its own, and is written back with it
  @test C.chart(["kind: heatmap"]).kind == :heatmap && C.chart(["heat map"]).kind == :heatmap
  @test C.written(C.chart(["heatmap"])) == ["kind: heatmap"]
  # Rows named by days are a calendar. The rows of one day add up, a day with no row has no number, and the days are each
  # day from the first to the last. A time of day after a day is the same day.
  rows = [["Day", "Commits"], ["2025-03-17", "2"], ["2025-03-18", "3"], ["2025-03-18 4:30 pm", "1"], ["2025-03-20", "6"]]
  d = C.data(C.chart(["kind: heatmap"]), rows)
  @test d.problem == "" && d.days_from == C.Date(2025, 3, 17) && d.labels == ["Mon 17 Mar 2025", "Tue 18 Mar 2025", "Wed 19 Mar 2025", "Thu 20 Mar 2025"]
  @test d.series[1].values == [2.0, 4.0, nothing, 6.0] && d.y == "Commits"
  # Days written in words and with slashes are days too, and 3/4/2025 has the day first unless a day says otherwise
  @test C.data(C.chart(["heatmap"]), [["When", "Km"], ["18 Mar 2025", "5"], ["3/4/2025", "2"]]).days_from == C.Date(2025, 3, 18)
  @test length(C.data(C.chart(["heatmap"]), [["When", "Km"], ["18 Mar 2025", "5"], ["3/4/2025", "2"]]).labels) == 17
  # Days further apart than 53 weeks have every day of their years, in a band for each year
  far = C.data(C.chart(["heatmap"]), [["Day", "Hours"], ["2024-06-01", "3"], ["2025-08-01", "5"]])
  @test far.days_from == C.Date(2024, 1, 1) && length(far.labels) == 366 + 365
  @test C.bands(far) == [(C.Date(2024, 1, 1), C.Date(2024, 12, 31)), (C.Date(2025, 1, 1), C.Date(2025, 12, 31))]
  @test C.bands(d) == [(C.Date(2025, 3, 17), C.Date(2025, 3, 20))]
  # A shade for each quarter of the way to the most, and none for no number or nothing
  @test [C.level(v, 0, 8) for v in (nothing, 0, 1, 2, 2.1, 6, 8)] == [0, 0, 1, 1, 2, 3, 4]
  @test C.level(5, 5, 5) == 0
  # The calendar has a square for each day, Monday at the top, and its line says what the numbers add up to
  marks = C.plot(d, :heatmap, 600, C.heat_tall(d, 600, measure), measure)
  cells = filter(m -> m.kind == :cell && m.label > 0, marks)
  @test length(cells) == 4 && [c.label for c in cells] == 1:4
  @test cells[1].at[1] == cells[4].at[1] && cells[1].at[2] < cells[2].at[2] < cells[4].at[2]
  @test [c.size for c in cells] == [0.5, 0.75, 0.0, 1.0]
  @test any(m -> m.text == "Commits:  12 in 2025", marks) && any(m -> m.text == "Mar", marks)
  @test all(in([m.text for m in marks]), ["Mon", "Wed", "Fri", "0", "6"])
  # The key has a square of each shade, which the mouse doesn't point at
  @test count(m -> m.kind == :cell && m.label == 0, marks) == C.LEVELS + 1
  @test C.hit(marks, cells[3].at[1] + 2, cells[3].at[2] + 2) === cells[3]
  @test C.said(d, cells[2]) == "Tue 18 Mar 2025:  4" && C.said(d, cells[3]) == "Wed 19 Mar 2025:  none"
  # A year has a column for each week and fits the width. Several years have a band each, named by its year.
  marks = C.plot(far, :heatmap, 700, C.heat_tall(far, 700, measure), measure)
  cells = filter(m -> m.kind == :cell && m.label > 0, marks)
  @test length(cells) == 731 && maximum(m -> m.at[1] + m.at[3], cells) <= 700
  @test any(m -> m.text == "2024", marks) && any(m -> m.text == "2025", marks) && any(m -> m.text == "Hours:  8 from 2024 to 2025", marks)
  @test maximum(m -> m.at[2] + m.at[4], marks) <= C.heat_tall(far, 700, measure)
  @test C.heat_tall(far, 360, measure) < C.heat_tall(far, 700, measure)
  @test C.axis_room(d, :heatmap) == 0
  # Any other table has a square for each cell of numbers, with its number in it where it fits
  g = C.data(C.chart(["heatmap"]), TABLE, headed=true)
  @test g.days_from === nothing && g.labels == ["Jan", "Feb", "Mar"]
  marks = C.plot(g, :heatmap, 600, C.heat_tall(g, 600, measure), measure)
  cells = filter(m -> m.kind == :cell && m.label > 0, marks)
  @test length(cells) == 6 && (cells[1].label, cells[1].series) == (1, 1) && (cells[2].label, cells[2].series) == (1, 2)
  @test any(m -> m.text == "\$1,200", marks) && any(m -> m.text == "Sales" && m.tone == :ink, marks)
  @test C.said(g, cells[1]) == "Jan  ·  Sales:  \$1,200" && C.said(g, cells[5]) == "Mar  ·  Sales:  none"
  # The number on the darkest square is in the page's colour
  @test only(m for m in marks if m.text == "\$1,500.5" && m.style == :middle).tone == :surface
  # A picture of it
  svg = C.svg(C.plot(d, :heatmap, 600, 160, measure), 600, 160, colours=["#2a78d6"], ink="#222", dim="#777", line="#ddd", surface="#fff")
  @test occursin("fill-opacity=\"0.5\"", svg) && occursin("fill=\"#ddd\"", svg) && occursin(">Commits:  12 in 2025</text>", svg)
end

const POWER = [["Source", "Germany", "France"],
               ["Wind and solar", "218 TWh", "64 TWh"],
               ["Hydro", "20 TWh", "51 TWh"],
               ["Nuclear", "5 TWh", "335 TWh"],
               ["Gas", "76 TWh", "30 TWh"],
               ["Coal", "132 TWh", "0 TWh"],
               ["Other", "56 TWh", "14 TWh"]]

@testset "a waffle" begin
  # A cell for each hundredth, shared out by the biggest parts left over, so the cells always add up to 100
  @test C.allocate([218, 20, 5, 76, 132, 56]) == [43, 4, 1, 15, 26, 11]
  @test C.allocate([1, 1, 1]) == [34, 33, 33] && sum(C.allocate([0.3, 0.3, 99.4])) == 100
  @test C.allocate([nothing, -5, 10]) == [0, 0, 100] && C.allocate([0, 0]) == [0, 0]
  # The first row fills from the bottom left, up each column
  @test C.unit_at(1, 0, 0, 10) == (0, 9 * 13) && C.unit_at(10, 0, 0, 10) == (0, 0) && C.unit_at(11, 0, 0, 10) == (13, 9 * 13)
  @test [C.unit_shape(k) for k in 1:8] == [:square, :square, :round, :framed, :square, :round, :framed, :square]
  @test C.share_words(1, 100) == "1%" && C.share_words(0.2, 100) == "<1%" && C.share_words(0, 100) == "0%" && C.share_words(43.4, 100) == "43%"
  d = C.data(C.chart(["kind: waffle"]), POWER, headed=true)
  @test d.problem == "" && d.labels == POWER[2:end] .|> first && length(d.series) == 2
  # Each column of numbers is a tab
  @test C.tabs(d, :waffle) == [("Germany", [1]), ("France", [2])] && C.tabs(d, :bars) == [("", [1, 2])]
  @test C.own_height(d, :waffle) == C.WAFFLE_H && C.own_height(d, :bars) === nothing && C.axis_room(d, :waffle) == 0
  marks = C.plot(d, :waffle, 600, C.WAFFLE_H, measure)
  units = filter(m -> m.kind == :unit, marks)
  @test length(units) == 100 && [count(m -> m.label == i, units) for i in 1:6] == [43, 4, 1, 15, 26, 11]
  @test units[1].style == :square && units[44].colour == 2 && first(m for m in units if m.label == 3).style == :round
  @test any(m -> m.text == "Germany, 507 TWh", marks) && any(m -> m.text == "43%" && m.tone == :strong, marks)
  # The mouse on a cell or on a row of the list says the row's number and its share
  @test C.hit(marks, units[50].at[1] + 2, units[50].at[2] + 2) === units[50]
  key = first(m for m in marks if m.kind == :key && m.label == 5)
  @test C.hit(marks, key.at[1] + 20, key.at[2] + 5) === key
  @test C.said(d, units[1]) == "Wind and solar:  218 TWh  ·  43%" && C.said(d, key) == "Coal:  132 TWh  ·  26%"
  # The second tab: France has no coal, but the row stays in the list with its colour
  marks = C.plot(d, :waffle, 600, C.WAFFLE_H, measure, tab=2)
  units = filter(m -> m.kind == :unit, marks)
  @test count(m -> m.label == 5, units) == 0 && count(m -> m.label == 3, units) == 68 && all(m -> m.series == 2, units)
  @test any(m -> m.text == "France, 494 TWh", marks) && any(m -> m.kind == :words && m.text == "Coal", marks)
  seen(marks) = [(m.kind, m.at, m.text, m.label, m.series) for m in marks]
  @test seen(C.plot(d, :waffle, 600, C.WAFFLE_H, measure, tab=9)) == seen(C.plot(d, :waffle, 600, C.WAFFLE_H, measure, tab=2))
  # Many rows make it taller, so that each has a row of the list
  many = C.data(C.chart(["waffle"]), [Vector{String}[["Room", "Area"]]; [["Room $k", "$k"] for k in 1:12]], headed=true)
  @test C.waffle_tall(many) > C.WAFFLE_H && maximum(m -> m.at[2] + m.at[4], C.plot(many, :waffle, 600, C.waffle_tall(many), measure)) <= C.waffle_tall(many)
  @test C.data(C.chart(["waffle"]), [["Room", "Area"], ["Kitchen", "0"]], headed=true).problem == "A waffle needs numbers that are more than nothing."
  # Cells keep their rows: a row that grows takes the cells that another gave up, and the rest stay where they are
  keys = ["a", "b", "c"]
  before = C.reassign([("", s) for s in 1:10], keys, [5, 3, 2])
  @test before == [("a", 1), ("a", 2), ("a", 3), ("a", 4), ("a", 5), ("b", 6), ("b", 7), ("b", 8), ("c", 9), ("c", 10)]
  after = C.reassign(before, keys, [3, 3, 4])
  @test count(c -> c[1] == "a", after) == 3 && count(c -> c[1] == "c", after) == 4 && sort(last.(after)) == 1:10
  @test after[1:3] == before[1:3] && all(c -> c[1] == "c", after[4:5])
  @test C.reassign(before, keys, [0, 0, 0]) == [("", s) for s in 1:10]
  @test C.row_keys(["a", "b", "a"]) == ["a", "b", "a\0002"]
  # A picture of it has round and framed cells, and its shares a little heavier
  svg = C.svg(C.plot(d, :waffle, 600, C.WAFFLE_H, measure), 600, C.WAFFLE_H, colours=["#2a78d6", "#eb6834", "#1baf7a", "#eda100"],
              ink="#222", dim="#777", line="#ddd", surface="#fff")
  @test occursin("stroke=\"#fff\" stroke-width=\"0.8\"", svg) && occursin("font-weight=\"500\">43%</text>", svg)
end

const CHANNELS = [["Channel", "Q1", "Q2"],
                  ["Direct", "3.1%", "3.3%"],
                  ["Paid search", "2.6%", "2.1%"],
                  ["Organic search", "2.5%", "2.4%"],
                  ["Paid social", "2.3%", "2.6%"],
                  ["Email", "2.2%", "3.4%"],
                  ["Referral", "1.8%", "1.7%"]]

@testset "a slope chart" begin
  d = C.data(C.chart(["kind: slope"]), CHANNELS, headed=true)
  @test d.problem == "" && d.after == "%" && C.tabs(d, :slope) == [("", [1, 2])]
  rows, r0, r1 = C.ranks(d, 1, 2)
  @test rows == 1:6 && r0 == [1, 2, 3, 4, 5, 6] && r1 == [2, 5, 4, 3, 1, 6]
  @test [C.move_words(m) for m in (4, -1, 0)] == ["↑4", "↓1", "="]
  tall = C.slope_tall(d)
  @test C.own_height(d, :slope) == tall && tall == C.SLOPE_HEAD + 6 * C.SLOPE_ROW + 10
  marks = C.plot(d, :slope, 640, tall, measure)
  lines = filter(m -> m.kind == :line, marks)
  @test length(lines) == 6 && all(m -> m.style == :slope, lines)
  # Email went up the most places, so its line has the first colour, and the others are quiet
  @test [m.colour for m in lines] == [0, 0, 0, 0, 1, 0]
  @test all(in([m.text for m in marks]), ["Q1", "Q2", "Email", "2.2%", "3.4%", "↑4", "↓3", "="])
  # A line goes down from Direct's 3.1% to its 3.3%, as a bigger number is higher
  @test lines[1].at[4] < lines[1].at[2] && lines[2].at[4] > lines[2].at[2]
  # Names that would touch move apart
  starts = sort([m.at[2] for m in marks if m.kind == :words && m.style == :end && endswith(m.text, "%")])
  @test all(diff(starts) .>= C.NAME_GAP - 1e-9)
  @test C.spread([10.0, 12.0, 50.0], 18, 0, 100) == [2.0, 20.0, 50.0]
  @test C.spread([0.0, 1.0], 18, 5, 100) == [5.0, 23.0]
  # The mouse near a line says what its row did
  mid = ((lines[5].at[1] + lines[5].at[3]) / 2, (lines[5].at[2] + lines[5].at[4]) / 2)
  @test C.hit(marks, mid[1], mid[2] + 3) === lines[5]
  @test C.said(d, lines[5]) == "Email:  2.2% → 3.4%  ·  +1.2%  ·  up 4 to place 1"
  @test C.said(d, lines[2]) == "Paid search:  2.6% → 2.1%  ·  −0.5%  ·  down 3 to place 5"
  # One column of numbers isn't enough
  @test C.data(C.chart(["slope", "show: Q1"]), CHANNELS, headed=true).problem ==
        "A slope chart needs two columns of numbers: where each row starts, and where it ends."
  # Several tables with two columns each have a tab each, and their columns keep their own names
  part(rows) = C.data(C.chart(["slope"]), rows, headed=true, part=true)
  europe = [["Channel", "Q1", "Q2"], ["Direct", "2%", "2.5%"], ["Email", "1%", "0.5%"]]
  both = C.joined(C.chart(["slope", "from: Americas, Europe"]), [part(CHANNELS), part(europe)], ["Americas", "Europe"])
  @test both.tables == ["Americas", "Americas", "Europe", "Europe"]
  @test C.tabs(both, :slope) == [("Americas", [1, 2]), ("Europe", [3, 4])] && C.column_name(both, 3) == "Q1"
  marks = C.plot(both, :slope, 640, C.slope_tall(both), measure, tab=2)
  @test count(m -> m.kind == :line, marks) == 2 && any(m -> m.text == "0.5%", marks) && !any(m -> m.text == "3.4%", marks)
  email = findfirst(==("Email"), both.labels)
  @test C.said(both, first(m for m in marks if m.kind == :line && m.label == email)) == "Email:  1% → 0.5%  ·  −0.5%  ·  same place"
  # Two tables of one column each are where the rows start and where they end
  before = [["Channel", "Rate"], ["Direct", "2"], ["Email", "1"]]
  after = [["Channel", "Rate"], ["Direct", "1"], ["Email", "3"]]
  two = C.joined(C.chart(["slope", "from: Before, After"]), [part(before), part(after)], ["Before", "After"])
  @test C.tabs(two, :slope) == [("", [1, 2])] && C.column_name(two, 1) == "Before" && C.column_name(two, 2) == "After"
  # A slide goes part of the way
  a, b = lines[1], lines[2]
  @test C.tween(a, b, 0.5).at == (a.at .+ b.at) ./ 2 && C.tween(a, b, 1).points == b.points
  svg = C.svg(C.plot(d, :slope, 640, tall, measure), 640, tall, colours=["#2a78d6"], ink="#222", dim="#777", line="#ddd", surface="#fff")
  @test occursin("<polyline", svg) && occursin(">↑4</text>", svg) && occursin("stroke=\"#2a78d6\"", svg)
end

const BOOK = [["Region", "Country", "ARR", "Growth"],
              ["North America", "United States", "18.4", "12%"],
              ["", "Canada", "2", "20%"],
              ["", "Mexico", "1", "30%"],
              ["Europe", "Germany", "4.1", "40%"],
              ["", "France", "2.2", "8%"],
              ["", "United Kingdom", "3.9", "22%"],
              ["Asia Pacific", "Japan", "2.8", "30%"],
              ["", "India", "1.5", "64%"],
              ["Total", "", "35.9", ""]]

@testset "a treemap" begin
  c = C.chart(["kind: tree map", "show: ARR"])
  @test c.kind == :treemap && C.written(c)[1] == "kind: treemap" && C.chart(["sunburst"]).kind == :sunburst
  d = C.data(c, BOOK, headed=true)
  # The columns of words at the left are the groups. An empty cell is in the group of the row over it, and the total goes.
  @test d.problem == "" && d.labels[1:3] == ["United States", "Canada", "Mexico"] && length(d.labels) == 8
  @test d.within[2] == ["North America"] && d.within[4] == ["Europe"] && d.x == "Region" && C.everything(d) == "All regions"
  root = C.tree(d)
  @test [p.name for p in root.parts] == ["North America", "Europe", "Asia Pacific"] && root.value ≈ 35.9
  @test root.parts[2].value ≈ 10.2 && [p.name for p in root.parts[2].parts] == ["Germany", "France", "United Kingdom"]
  marks = C.plot(d, :treemap, 700, C.TREE_TALL, measure)
  groups = filter(m -> m.kind == :tile && m.style == :group, marks)
  tiles = filter(m -> m.kind == :tile && m.style == :tile, marks)
  @test length(groups) == 3 && length(tiles) == 8
  # Each box is as big as its number, and the boxes of a group are inside its box. The name over a group takes some of its room.
  us, mexico, india = (first(m for m in tiles if startswith(m.text, n)) for n in ("North America › United States", "North America › Mexico", "Asia Pacific › India"))
  area(m) = m.at[3] * m.at[4]
  @test area(us) / area(mexico) ≈ 18.4 rtol=0.1
  na, asia = (first(m for m in groups if m.path == [n]) for n in ("North America", "Asia Pacific"))
  @test area(na) / area(asia) ≈ 21.4 / 4.3 rtol=0.1
  @test na.at[1] <= us.at[1] && us.at[1] + us.at[3] <= na.at[1] + na.at[3] && na.at[2] < us.at[2]
  @test all(m -> 0 <= m.at[1] && m.at[1] + m.at[3] <= 700 && C.CRUMB_H <= m.at[2] && m.at[2] + m.at[4] <= C.TREE_TALL, [groups; tiles])
  # Each group has a colour, and its parts have the same colour
  @test us.colour == na.colour == 1 && india.colour == 3
  texts = [m.text for m in marks if m.kind == :words]
  @test "All regions" in texts && "35.9" in texts && "North America" in texts && "United States" in texts && "18.4" in texts
  @test C.said(d, us) == "North America › United States:  18.4  ·  51.3%" && C.hit(marks, us.at[1] + 5, us.at[2] + 5) === us
  # A click on a part of a group opens the group, and the name of the whole goes back out
  @test C.opens(marks, us.at[1] + 5, us.at[2] + 5) == ["North America"] && C.opens(marks, 2, 2) === nothing
  inside = C.plot(d, :treemap, 700, C.TREE_TALL, measure, focus=["Europe"])
  top = first(m for m in inside if m.kind == :words && m.text == "All regions")
  @test top.path == String[] && C.opens(inside, top.at[1] + 3, top.at[2] - 4) == String[] && count(m -> m.kind == :chevron, inside) == 1
  @test count(m -> m.kind == :tile && m.style == :tile, inside) == 3 && "Europe" in [m.text for m in inside if m.kind == :words]
  # The parts of an open group keep its colour, and their shares are of the group
  @test all(m -> m.colour == 2, filter(m -> m.kind == :tile, inside))
  @test any(m -> m.kind == :tile && m.text == "Germany:  4.1  ·  40.2%", inside)
  # A group that's gone opens the whole
  @test count(m -> m.kind == :tile && m.style == :group, C.plot(d, :treemap, 700, C.TREE_TALL, measure, focus=["Antarctica"])) == 3
  # A second column shades the boxes, and the key under the chart says how
  shaded = C.data(C.chart(["kind: treemap"]), BOOK, headed=true)
  @test [s.name for s in shaded.series] == ["ARR", "Growth"] && shaded.series[2].after == "%" && shaded.series[1].after == ""
  marks = C.plot(shaded, :treemap, 700, C.TREE_TALL, measure)
  india, france = (first(m for m in marks if m.kind == :tile && startswith(m.text, n)) for n in ("Asia Pacific › India", "Europe › France"))
  @test india.size > france.size && endswith(india.text, "·  Growth 64%")
  @test count(m -> m.kind == :tile && m.style == :key, marks) == 5 && all(in([m.text for m in marks if m.kind == :words]), ["Growth", "8%", "64%"])
  # `by` names the groups
  @test C.data(C.chart(["treemap", "by: Region, Country"]), BOOK, headed=true).within == d.within
  @test occursin("Area", C.data(C.chart(["treemap", "by: Region, Area"]), BOOK, headed=true).problem)
  # A table with no groups has a box for each row, in the colour of its row, as a pie's slice has
  flat = C.data(C.chart(["treemap"]), [["Room", "Area"], ["Kitchen", "14"], ["Lounge", "22"], ["Bed", "12"]], headed=true)
  boxes = [m for m in C.plot(flat, :treemap, 500, 300, measure) if m.kind == :tile]
  @test isempty(flat.within) && length(boxes) == 3 && [m.colour for m in boxes] == [2, 1, 3] && all(m -> m.path === nothing, boxes)
  @test occursin("more than nothing", C.data(C.chart(["treemap"]), [["a", "-1"], ["b", "0"]]).problem)
  # Bars of the same table name their bars by the last column of `by`
  @test C.data(C.chart(["bars", "by: Region, Country"]), BOOK, headed=true).labels[2] == "Canada"
  svg = C.svg(marks, 700, C.TREE_TALL, colours=["#2a78d6", "#eb6834", "#1baf7a"], ink="#222", dim="#777", line="#ddd", surface="#fff")
  @test occursin("fill=\"#2a78d6\" fill-opacity=", svg) && occursin(">United States</text>", svg)
end

@testset "a sunburst" begin
  d = C.data(C.chart(["kind: sunburst", "show: ARR"]), BOOK, headed=true)
  marks = C.plot(d, :sunburst, 700, C.TREE_TALL, measure)
  arcs = filter(m -> m.kind == :arc, marks)
  @test length(arcs) == 11
  # The groups are the inner ring, in the order of the table from the top, each as long as its number
  inner = filter(m -> m.size == 1.0, arcs)
  @test [m.path for m in inner] == [["North America"], ["Europe"], ["Asia Pacific"]] && inner[1].at[3] ≈ -π / 2
  @test (inner[1].at[4] - inner[1].at[3]) / 2π ≈ 21.4 / 35.9
  # Their parts are paler, in the next ring, and a leaf opens nothing
  us = first(m for m in arcs if startswith(m.text, "North America › United States"))
  @test us.colour == 1 && us.size < 1 && us.path === nothing && us.at[3] ≈ inner[1].at[3]
  @test C.said(d, us) == "North America › United States:  18.4  ·  51.3%"
  middle = C.arc_middle(us)
  @test C.hit(marks, middle...) === us && C.opens(marks, C.arc_middle(inner[2])...) == ["Europe"]
  texts = [m.text for m in marks if m.kind == :words]
  @test all(in(texts), ["All regions", "35.9", "3 regions", "North America", "21.4  ·  59.6%"])
  # The middle of an open sunburst goes back out, and says the share of the whole
  open = C.plot(d, :sunburst, 700, C.TREE_TALL, measure, focus=["Europe"])
  # The parts of the group that a sunburst is open at each have a colour, as the names beside it do
  @test sort([m.colour for m in open if m.kind == :arc]) == [1, 2, 3]
  hole = first(m for m in open if m.kind == :hole)
  @test hole.path == String[] && count(m -> m.kind == :arc, open) == 3 && "28.4% of all" in [m.text for m in open if m.kind == :words]
  @test C.opens(open, hole.at[1], hole.at[2]) == String[] && first(m for m in marks if m.kind == :hole).path === nothing
  # As it opens a group, the whole ring starts where that group's arc was
  start = C.start_of(:sunburst, String[], ["Europe"], marks, open)
  @test start == (inner[2].at[3], inner[2].at[4])
  half = C.opening(open, :sunburst, start, 0.0)
  @test all(m -> inner[2].at[3] - 1e-9 <= m.at[3] && m.at[4] <= inner[2].at[4] + 1e-9, filter(m -> m.kind == :arc, half))
  @test C.opening(open, :sunburst, start, 1.0)[1].at == open[1].at
  # Going back out, the group that it was in starts as the whole ring
  back = C.start_of(:sunburst, ["Europe"], String[], open, marks)
  @test back[2] - back[1] ≈ 2π * 35.9 / 10.2
  # A treemap's boxes grow out of the group's box
  t0 = C.plot(d, :treemap, 700, C.TREE_TALL, measure)
  t1 = C.plot(d, :treemap, 700, C.TREE_TALL, measure, focus=["Europe"])
  box = C.start_of(:treemap, String[], ["Europe"], t0, t1)
  @test box == first(m for m in t0 if m.kind == :tile && m.path == ["Europe"]).at
  @test all(C.bounds(filter(m -> m.kind == :tile, C.opening(t1, :treemap, box, 0.0))) .≈ box)
  @test !any(m -> m.kind == :words && m.text == "Germany", C.opening(t1, :treemap, box, 0.5))
end

@testset "a doughnut" begin
  @test C.chart(["kind: donut"]).kind == :doughnut && C.written(C.chart(["donut"]))[1] == "kind: doughnut"
  # A table with no groups is a ring of its rows, in the colours of their rows, with no names over it
  rooms = C.data(C.chart(["doughnut"]), [["Room", "Area"], ["Kitchen", "14"], ["Lounge", "22"], ["Bed", "12"]], headed=true)
  marks = C.plot(rooms, :doughnut, 600, C.DOUGHNUT_TALL, measure)
  arcs = filter(m -> m.kind == :arc, marks)
  @test length(arcs) == 3 && [m.colour for m in arcs] == [1, 2, 3] && all(m -> m.style == :apart && m.size == 1 && m.path === nothing, arcs)
  @test C.arc_gap(arcs[1]) > C.arc_gap(C.Mark(:arc, (0, 0, 0, 1)))
  # The ring is thin: its hole is most of it
  outer, inner = C.radii(arcs[1])
  @test inner / outer ≈ 0.7
  texts = [m.text for m in marks if m.kind == :words]
  @test texts[1:2] == ["Area", "48"] && !any(t -> startswith(t, "All"), texts) && "Lounge" in texts && "22  ·  45.8%" in texts
  @test C.said(rooms, arcs[2]) == "Lounge:  22  ·  45.8%" && C.hit(marks, C.arc_middle(arcs[2])...) === arcs[2]
  @test C.own_height(rooms, :doughnut) == C.DOUGHNUT_TALL && C.axis_room(rooms, :doughnut) == 0
  # A table with groups is a ring of its groups, and a click on one opens it
  d = C.data(C.chart(["kind: doughnut", "show: ARR"]), BOOK, headed=true)
  marks = C.plot(d, :doughnut, 700, C.DOUGHNUT_TALL, measure)
  arcs = filter(m -> m.kind == :arc, marks)
  @test [m.path for m in arcs] == [["North America"], ["Europe"], ["Asia Pacific"]] && "All regions" in [m.text for m in marks if m.kind == :words]
  europe = C.plot(d, :doughnut, 700, C.DOUGHNUT_TALL, measure, focus=["Europe"])
  @test [m.text for m in europe if m.kind == :arc] == ["Germany:  4.1  ·  40.2%", "France:  2.2  ·  21.6%", "United Kingdom:  3.9  ·  38.2%"]
  @test "28.4% of all" in [m.text for m in europe if m.kind == :words]
  svg = C.svg(marks, 700, C.DOUGHNUT_TALL, colours=["#2a78d6", "#eb6834", "#1baf7a"], ink="#222", dim="#777", line="#ddd", surface="#fff")
  @test occursin("stroke-width=\"3.0\"", svg) && occursin(">North America</text>", svg)
end

"How far right the words and the boxes of `marks` go"
right_end(marks) = maximum(marks) do m
  m.kind == :words ? (m.style == :end ? m.at[1] : m.style == :middle ? m.at[1] + measure(m.text, m.size) / 2 : m.at[1] + measure(m.text, m.size)) :
  m.kind in (:swatch, :cell, :unit) ? m.at[1] + m.at[3] : -Inf
end

@testset "a chart in the middle of its room" begin
  # A pie and its names have as much room on their left as on their right
  pie = C.data(C.chart(["pie"]), [["Kitchen", "10 m²"], ["Lounge", "30 m²"]])
  marks = C.plot(pie, :pie, 1200, 240, measure)
  slice = first(m for m in marks if m.kind == :slice)
  left = slice.at[1] - slice.size
  @test left > 100 && left ≈ 1200 - right_end(marks)
  # A narrow pie has little room to spare, so it starts near the left
  narrow = C.data(C.chart(["pie"]), [["Part", "Cost"], ["Converters", "74,996.25 USD"], ["What holds the cells out", "5,109.62 USD"]], headed=true)
  marks = C.plot(narrow, :pie, 420, 204, measure)
  slice = first(m for m in marks if m.kind == :slice)
  @test 16 <= slice.at[1] - slice.size < 30 && slice.at[1] - slice.size ≈ 420 - right_end(marks)
  # A sunburst's rings stay where they are as a group opens. Its names take the room of the group with the widest,
  # and that much room is on each side.
  d = C.data(C.chart(["kind: sunburst", "show: ARR"]), BOOK, headed=true)
  levels = [C.plot(d, :sunburst, 1200, C.TREE_TALL, measure, focus=f) for f in (String[], ["North America"], ["Europe"], ["Asia Pacific"])]
  holes = [first(m for m in l if m.kind == :hole) for l in levels]
  @test allequal(h.at[1] for h in holes) && allequal(h.at[2] for h in holes)
  r = maximum(m -> C.radii(m)[1], filter(m -> m.kind == :arc, levels[1]))
  left = holes[1].at[1] - r
  @test left > 100 && left ≈ 1200 - maximum(right_end, levels)
  # The names over a sunburst have their middle over it
  for l in levels[2:end]
    names = filter(m -> m.kind == :words && m.at[2] == 19, l)
    @test first(names).text == "All regions" && (first(names).at[1] + last(names).at[1] + last(names).at[3]) / 2 ≈ 600
  end
  # So do the names over a treemap, and what its parts add up to stays at the right end
  for f in (String[], ["Europe"])
    t = C.plot(d, :treemap, 1200, C.TREE_TALL, measure, focus=f)
    names = filter(m -> m.kind == :words && m.at[2] == 19 && m.style == :start, t)
    total = only(m for m in t if m.kind == :words && m.at[2] == 19 && m.style == :end)
    @test first(names).text == "All regions" && (first(names).at[1] + last(names).at[1] + last(names).at[3]) / 2 ≈ 600 && total.at[1] == 1200 - 12
  end
  # A long name stops before the total
  long = C.plot(d, :treemap, 300, C.TREE_TALL, measure, focus=["North America"])
  names = filter(m -> m.kind == :words && m.at[2] == 19 && m.style == :start, long)
  total = only(m for m in long if m.kind == :words && m.at[2] == 19 && m.style == :end)
  @test last(names).at[1] + last(names).at[3] <= total.at[1] - measure(total.text, total.size) - 16 + 1e-9
  # So does a doughnut of rows
  rooms = C.data(C.chart(["doughnut"]), [["Room", "Area"], ["Kitchen", "14"], ["Lounge", "22"], ["Bed", "12"]], headed=true)
  marks = C.plot(rooms, :doughnut, 1200, C.DOUGHNUT_TALL, measure)
  hole = first(m for m in marks if m.kind == :hole)
  r = maximum(m -> C.radii(m)[1], filter(m -> m.kind == :arc, marks))
  @test hole.at[1] - r > 100 && hole.at[1] - r ≈ 1200 - right_end(marks)
  # A waffle's cells and names are in the middle, and stay there from tab to tab. So does the line over them.
  power = C.data(C.chart(["kind: waffle"]), POWER, headed=true)
  tabs = [C.plot(power, :waffle, 1200, C.WAFFLE_H, measure, tab=k) for k in 1:2]
  lefts = [minimum(m -> m.at[1], filter(m -> m.kind == :unit, t)) for t in tabs]
  @test lefts[1] == lefts[2] && lefts[1] > 100 && lefts[1] ≈ 1200 - right_end(filter(m -> m.at[2] > C.WAFFLE_TOP, tabs[1]))
  @test tabs[1][1].style == tabs[2][1].style == :middle && tabs[1][1].at[1] ≈ tabs[2][1].at[1] ≈ 600 && tabs[1][1].text != tabs[2][1].text
  # A waffle that fills the chart starts at the left
  @test minimum(m -> m.at[1], filter(m -> m.kind == :unit, C.plot(power, :waffle, 500, C.WAFFLE_H, measure))) == 16
  # A calendar of a few days is in the middle, and so is the line over it
  days = C.data(C.chart(["kind: heatmap"]), [["Day", "Commits"], ["2025-03-17", "2"], ["2025-03-18", "3"], ["2025-03-20", "6"]])
  marks = C.plot(days, :heatmap, 600, C.heat_tall(days, 600, measure), measure)
  monday = first(m for m in marks if m.text == "Mon")
  @test monday.at[1] > 100 && monday.at[1] ≈ 600 - right_end(marks[2:end])
  @test marks[1].text == "Commits:  11 in 2025" && marks[1].style == :middle && marks[1].at[1] ≈ 300
  # A line too long for the middle of the chart moves in from the edge
  line = C.over_line("x"^100, 10, 18, 300, 16, measure)
  @test endswith(line.text, "…") && line.at[1] - measure(line.text, 12.0) / 2 ≈ 16 && right_end([line]) <= 300 - 16
  # A calendar of a year fills the chart
  year = C.data(C.chart(["heatmap"]), [["Day", "Hours"], ["2025-01-01", "3"], ["2025-12-31", "5"]])
  marks = C.plot(year, :heatmap, 700, C.heat_tall(year, 700, measure), measure)
  @test first(m for m in marks if m.text == "Mon").at[1] < 20
end

const USERS = [["Day", "Users", "Signups"],
               ["Mon", "2,120", "12"],
               ["Tue", "2,310", "18"],
               ["Wed", "2,250", "15"],
               ["Thu", "2,400", "22"],
               ["Fri", "2,380", "30"],
               ["Sat", "2,190", "27"],
               ["Sun", "2,486", "34"]]

@testset "a sparkline" begin
  # The smooth line goes through each number and never past the numbers on either side of it
  xs, ys = [0.0, 1, 2, 3, 4], [0.0, 10, 10, 2, 8]
  line = C.smooth(xs, ys)
  @test all(p -> any(q -> q == p, line), zip(xs, ys)) && issorted(first.(line))
  @test all(p -> 0 <= p[2] <= 10, line) && all(p -> p[2] <= 10 + 1e-9, filter(p -> 1 <= p[1] <= 2, line))
  @test C.smooth([0.0, 1.0], [3.0, 4.0]) == [(0.0, 3.0), (1.0, 4.0)]
  d = C.data(C.chart(["kind: sparkline"]), USERS, headed=true)
  @test d.problem == "" && length(d.series) == 2 && C.axis_room(d, :sparkline) == 0
  # The change is a share of the first number, or the difference when the numbers are shares themselves
  @test C.change_words(d, 2120, 2486) == "+17.3%" && C.change_words(d, 34, 30) == "−11.8%" && C.change_words(d, 0, 5) == "+5"
  shares = C.data(C.chart(["sparkline"]), [["Week", "Rate"], ["1", "2.1%"], ["2", "3.4%"]], headed=true)
  @test C.change_words(shares, 2.1, 3.4) == "+1.3%"
  # Two columns go side by side when there's room, and one above the other when there isn't
  @test C.spark_columns(d, 700) == 2 && C.spark_columns(d, 300) == 1 && C.spark_tall(d, 300) > C.spark_tall(d, 700)
  marks = C.plot(d, :sparkline, 700, C.spark_tall(d, 700), measure)
  @test count(m -> m.kind == :line, marks) == 2 && count(m -> m.kind == :area, marks) == 2 && count(m -> m.kind == :spot, marks) == 14
  @test all(in([m.text for m in marks]), ["Users", "2,486", "+17.3%", "Signups", "34", "+183.3%"])
  @test only(m for m in marks if m.text == "+17.3%").tone == :colour
  # The end of each line is its last number, at the right
  users = first(m for m in marks if m.kind == :line && m.colour == 1)
  @test users.points[end][1] ≈ maximum(m.at[1] + m.at[3] / 2 for m in marks if m.kind == :spot && m.series == 1)
  # The mouse on a row: the number and the name of that row, a dot there, and the line after it pale
  spot = first(m for m in marks if m.kind == :spot && m.series == 2 && m.label == 3)
  @test C.hit(marks, spot.at[1] + 2, spot.at[2] + 40) === spot
  marks = C.plot(d, :sparkline, 700, C.spark_tall(d, 700), measure, at=3)
  @test all(in([m.text for m in marks]), ["2,250", "15", "Wed"]) && !any(m -> m.text == "+17.3%", marks)
  @test count(m -> m.kind == :line && m.style == :after, marks) == 2 && count(m -> m.kind == :dot && m.at[3] == 4, marks) == 2
  @test C.data(C.chart(["sparkline"]), [["Day", "Users"], ["Mon", "3"]], headed=true).problem == "A sparkline needs two numbers or more, one after the other."
  svg = C.svg(marks, 700, 200, colours=["#2a78d6", "#eb6834"], ink="#222", dim="#777", line="#ddd", surface="#fff")
  @test occursin("fill-opacity=\"0.12\"", svg) && occursin("stroke-opacity=\"0.3\"", svg) && occursin(">Wed</text>", svg)
end

@testset "a sparkline in a line of text" begin
  # Numbers of its own, with what's written before and after them
  s = C.sparkline(12, 18, nothing, 22)
  @test s.values == [12, 18, nothing, 22] && isempty(s.column)
  @test C.sparkline([2USD, 3USD]).after == " USD" && C.sparkline([2USD, 3USD]).values == [2, 3]
  # Or a column of a table
  s = C.sparkline("Signups")
  @test s.column == "Signups" && isempty(s.values) && C.sparkline("Signups", from="Users").from == "Users"
  @test C.has_column(s, USERS) && !C.has_column(C.sparkline("Visits"), USERS)
  values, labels = C.spark_column(s, USERS)
  @test values == [12, 18, 15, 22, 30, 27, 34] && labels[[1, end]] == ["Mon", "Sun"]
  @test isempty(C.spark_column(C.sparkline("Visits"), USERS)[1])
  # As a picture it's as big as the text around it, with a dot at its last number
  svg = C.spark_svg(values, colour="#2a78d6", dim="#777", label="A sparkline of Signups")
  @test occursin("width=\"4.5em\" height=\"0.8em\"", svg) && occursin("<polyline", svg) && occursin("<circle", svg)
  @test occursin("aria-label=\"A sparkline of Signups\"", svg)
  # Too few numbers are a quiet dash
  @test occursin("<line", C.spark_svg([3.0], colour="#2a78d6", dim="#777")) && !occursin("<polyline", C.spark_svg(Union{Nothing,Float64}[], colour="#2a78d6", dim="#777"))
end
