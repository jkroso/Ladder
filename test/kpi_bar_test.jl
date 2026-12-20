# Tests for the page's KPIs (page/kpi_bar.jl): the rows of a ```sheet kpi
# show in a bar at the foot of the window while the sheet is off the screen,
# each with how much it went up or down with the last change. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/kpi_bar_test.jl`. They click in a
# window that isn't on the screen. LADDER_SHOTS=dir saves pictures.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

const dir = mktempdir()
const page = joinpath(dir, "boat.md")
const filler = join(("Paragraph $i of the page, which is here so that the sheet of KPIs is far under the top of the window." for i in 1:40), "\n\n")
write(page, """
# Boat

```sheet
Length = 22m
Beam = 3.2m
Area = length * beam
Speed = 9km/hr
Journey = 8927km
Days at sea = convert(day, journey / speed)
```

The boat goes at !`cruise = 2.5m/s` on a calm day.

$filler

```sheet kpi
Speed
Days at sea
Area > 50m^2
Cruise
Missing name
```
""")

const e = K.build_editor(page)
const w = Window(e, size=(1000px, 700px))
const (; frames, at, click, key, shot) = drive(w, pressed=1)
frames(4)
st() = K.kpi_state(e)
bar() = get(e.nodes, :kpi_bar, nothing)
number(label) = e.nodes[(:kpi_number, label)]
row(label) = st().rows[findfirst(r -> r.label == label, st().rows)]
line_of(text) = findfirst(==(text), e.buf.lines)
"Write `text` in the place of line `i`"
rewrite!(i, text) = (K.edit!(e.buf, (i, 0), (i, length(e.buf.lines[i])), text); frames(4))

@testset "the bar shows the rows of the sheet of KPIs while the sheet is off the screen" begin
  s = line_of("```sheet kpi")
  @test K.kpi_sheet(e) == (s, s + 6)
  @test [r.label for r in st().rows] == ["Speed", "Days at sea", "Area > 50m^2", "Cruise", "Missing name"]
  @test row("Speed").text == "9km/hr"
  @test startswith(row("Days at sea").text, "41.3") && endswith(row("Days at sea").text, "day")
  @test row("Cruise").text == "2.5m/s"
  @test row("Area > 50m^2").text == "true" && K.check_result(row("Area > 50m^2")) === true
  @test row("Missing name").failed && K.check_result(row("Missing name")) === nothing
  # A row that's only a name knows it, so a click can go to where the page gives it
  @test row("Days at sea").name == "days_at_sea" && row("Area > 50m^2").name == ""
  @test st().shown
  r = rect(bar())
  @test r !== nothing
  # At the foot of the window, in the middle of the page's text
  @test abs(K.num(r.top + r.height) - (700 - K.num(K.KPI_GAP))) <= 1
  @test abs(K.num(r.left + r.width / 2) - K.num(K.text_left(e) + K.text_width(e) / 2)) <= 1
  @test K.num(r.height) == K.num(K.KPI_HIGH)
  @test K.kpi_room(e) == K.KPI_HIGH + K.KPI_GAP
  shot("kpi-bar")
end

@testset "a change shows how much each number went up or down, until the next change" begin
  K.KPI_CHANGE_GAP[] = 0.0
  # Before any change there's nothing to compare with
  @test all(r -> isempty(K.kpi_change(st(), r)), st().rows)
  rewrite!(line_of("Speed = 9km/hr"), "Speed = 10km/hr")
  @test row("Speed").text == "10km/hr"
  @test number("Speed").change == "▲1"
  @test startswith(number("Days at sea").change, "▼4.")
  @test number("Cruise").change == ""
  @test number("Area > 50m^2").change == ""
  shot("kpi-bar-change")
  # It stays while the window draws
  frames(4)
  @test number("Speed").change == "▲1"
  # The next change starts again from what each number is now
  rewrite!(line_of("The boat goes at !`cruise = 2.5m/s` on a calm day."), "The boat goes at !`cruise = 3m/s` on a calm day.")
  @test number("Speed").change == ""
  @test number("Cruise").change == "▲0.5"
  # Edits closer together than KPI_CHANGE_GAP are one change, like the steps of a drag
  K.KPI_CHANGE_GAP[] = 60.0
  rewrite!(line_of("Speed = 10km/hr"), "Speed = 11km/hr")
  rewrite!(line_of("Speed = 11km/hr"), "Speed = 12km/hr")
  @test number("Speed").change == "▲2"
  K.KPI_CHANGE_GAP[] = 1.5
end

@testset "the bar hides while the sheet of KPIs is on the screen" begin
  e.scroll.offset = 100000px
  frames(4)
  @test !st().shown && isempty(K.kpi_over(e))
  @test K.kpi_room(e) == 0px
  e.scroll.offset = 0px
  frames(4)
  @test st().shown
end

@testset "a click on a number goes to where the page gives it its value" begin
  click(number("Speed"))
  @test e.buf.caret[1] == line_of("Speed = 12km/hr")
  # A row that's more than a name goes to the row itself
  e.scroll.offset = 0px
  frames(4)
  @test st().shown
  click(number("Area > 50m^2"))
  @test e.buf.caret[1] == line_of("Area > 50m^2")
  e.buf.caret = e.buf.anchor = (1, 0)
  e.scroll.offset = 0px
  frames(4)
end

@testset "the arrow opens the bar into a card with a line of each row's values" begin
  click(e.nodes[:kpi_open])
  @test st().open
  frames(2)
  r = rect(bar())
  @test K.num(r.height) == K.num(K.kpi_card_high(st()))
  @test K.kpi_room(e) == K.kpi_card_high(st()) + K.KPI_GAP
  # The page has room under its last line for the card
  @test K.page_bottom(e) >= K.kpi_room(e)
  @test st().past["Speed"] == [9.0, 10.0, 11.0, 12.0]
  @test e.nodes[(:kpi_line, "Speed")].values == [9.0, 10.0, 11.0, 12.0]
  @test number("Speed").card
  shot("kpi-card")
  click(e.nodes[:kpi_open])
  @test !st().open
  frames(2)
  @test K.num(rect(bar()).height) == K.num(K.KPI_HIGH)
end

@testset "a right-click adds a row of another sheet or a sum to the KPIs, or takes it out" begin
  b = e.buf
  beam = line_of("Beam = 3.2m")
  b.caret = b.anchor = (beam, 0)
  items = K.kpi_items(e)
  @test [i.name for i in items] == ["Add to KPIs"]
  items[1].act()
  frames(2)
  s, t = K.kpi_sheet(e)
  @test b.lines[t-1] == "Beam"
  @test K.has_kpi(e, "Beam")
  @test b.caret == (beam, 0)
  @test [i.name for i in K.kpi_items(e)] == ["Remove from KPIs"]
  K.kpi_items(e)[1].act()
  frames(2)
  @test !K.has_kpi(e, "Beam")
  @test K.kpi_sheet(e) == (s, t - 1)
  # A row of the sheet of KPIs has no such item
  b.caret = b.anchor = (s + 1, 0)
  @test isempty(K.kpi_items(e))
  # A sum that gives a name: it's in the KPIs already, as Cruise
  i = findfirst(l -> occursin("!`cruise", l), b.lines)
  col = findfirst("cruise", b.lines[i]).start
  @test [x.name for x in K.kpi_sum_items(e, i, col)] == ["Remove from KPIs"]
  # Words that aren't a sum have none
  @test isempty(K.kpi_sum_items(e, i, 2))
  b.caret = b.anchor = (1, 0)
end

@testset "the first KPI makes the sheet at the end of the page, over its footnotes" begin
  other = joinpath(dir, "notes.md")
  text = "# Notes\n\nThe area is !`area = 4m^2`.[^1]\n\n[^1]: Measured on site.\n"
  write(other, text)
  e2 = K.build_editor(other)
  w2 = Window(e2, size=(800px, 600px))
  frames(w2, 3)
  K.add_kpi!(e2, "Area")
  @test e2.buf.lines[1:9] == ["# Notes", "", "The area is !`area = 4m^2`.[^1]", "", "```sheet kpi", "Area", "```", "", "[^1]: Measured on site."]
  # The sheet is on the screen, so there's no bar
  frames(w2, 3)
  @test isempty(K.kpi_over(e2))
  K.remove_kpi!(e2, "Area")
  @test join(e2.buf.lines, "\n") == text
  @test K.kpi_sheet(e2) === nothing
end

@testset "the number at the start of a value as a row shows it" begin
  @test K.amount_of("1,287.5N") == (1287.5, "N", 1)
  @test K.amount_of("-35°") == (-35.0, "°", 0)
  @test K.amount_of("€22") == (22.0, "€", 0)
  @test K.amount_of("28.3 billion USD") == (28.3, " billion USD", 1)
  @test K.amount_of("1.2e16") == (1.2e16, "", 1)
  @test K.amount_of("true") === nothing
  @test K.amount_of("[1, 2]") === nothing
  @test K.kpi_label("days_at_sea") == "Days at sea"
  @test K.kpi_label("Area > 50m^2") == "Area > 50m^2"
end

@testset "a page that works its numbers out in the background shows them when they come" begin
  was = K.CALC_ASYNC[]
  K.CALC_ASYNC[] = true
  try
    path = joinpath(dir, "run.md")
    write(path, "# Run\n\n```sheet\nSpeed = 9km/hr\nJourney = 900km\nHours = journey / speed\n```\n\n$filler\n\n```sheet kpi\nHours\n```\n")
    e3 = K.build_editor(path)
    w3 = Window(e3, size=(1000px, 700px))
    settle() = (t = time(); while time() - t < 120; frames(w3, 1); K.page_busy(e3) || return true; sleep(0.01) end; false)
    @test K.page_runs(e3)
    @test settle()
    frames(w3, 2)
    s3 = K.kpi_state(e3)
    @test [r.text for r in s3.rows] == ["100hr"]
    @test s3.shown
    K.KPI_CHANGE_GAP[] = 0.0
    K.edit!(e3.buf, (4, 0), (4, length(e3.buf.lines[4])), "Speed = 10km/hr")
    @test settle()
    frames(w3, 2)
    @test [r.text for r in s3.rows] == ["90hr"]
    @test K.kpi_change(s3, s3.rows[1]) == "▼10"
    @test s3.past["Hours"] == [100.0, 90.0]
    shot("kpi-bar-run")
  finally
    K.CALC_ASYNC[] = was
    K.KPI_CHANGE_GAP[] = 1.5
  end
end

@testset "a number in another unit starts the line of its values again, and shows no arrow" begin
  s4 = K.KpiState()
  page4 = (buf = (version = 1,),)
  row(text) = K.KpiRow("Ship itself", text, false, 1, "ship_itself")
  K.kpi_track!(page4, s4, [row("900kg")], true)
  K.kpi_track!(page4, s4, [row("950kg")], true)
  @test s4.past["Ship itself"] == [900.0, 950.0]
  s4.before = copy(s4.now)
  K.kpi_track!(page4, s4, [row("1.2ton")], true)
  @test s4.past["Ship itself"] == [1.2]
  @test K.kpi_change(s4, row("1.2ton")) == ""
end
