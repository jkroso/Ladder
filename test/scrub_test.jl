# Tests for a number that a drag changes, or that you click and type, in
# page/drag_number.jl, page/type_number.jl and sheet.jl: a sum in a line of
# text and a row of a sheet. Run them with
# `julia -O0 --project=. test/scrub_test.jl`. They drag in a window that isn't
# on the screen.

@use Test: @test, @testset
@use "../main" => K
@use "../blocks/sheet" number_at nudged retyped
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse
@use "github.com/jkroso/UI.jl"...
@use GeometryBasics: Vec2
@use "./drive" drive

@testset "the one number of a piece of code" begin
  @test number_at("16") == (0, 2) && number_at("16m") == (0, 2) && number_at(" 2.4m ") == (1, 4)
  @test number_at("l = 16m") == (4, 6) && number_at("coverage=16m^2 / litre") == (9, 11) && number_at("x = -3.50") == (4, 9)
  @test number_at("16m²") == (0, 2) && number_at("150km / hr") == (0, 3)
  # Code that works something out has no one number to drag
  @test number_at("l * h") === nothing && number_at("12 * 2.4") === nothing && number_at("area = l * 2") === nothing
  # A name after a number isn't a unit
  @test number_at("2area") === nothing && number_at("x = 3wall") === nothing && number_at("16m * litre") == (0, 2)
  @test number_at("x == 3") === nothing && number_at("1e5") === nothing && number_at("ceil(3)") === nothing && number_at("") === nothing
end

@testset "a number after some steps" begin
  @test nudged("16", 1) == "17" && nudged("16", -20) == "0" && nudged("-3", -2) == "-5" && nudged("-3", 5) == "2"
  @test nudged("2.4", 3) == "2.7" && nudged("2.40", 1) == "2.41" && nudged("0.5", -9) == "0.0" && nudged("9.9", 1) == "10.0"
end

@testset "a number that's typed" begin
  @test retyped("1800mm", "2000mm") == "2000mm" && retyped("1800mm", " 2.4m ") == "2.4m" && retyped("4", "12") == "12"
  # A number with no unit keeps the unit that was there
  @test retyped("1800mm", "2000") == "2000mm" && retyped("16m^2 / litre", "18.5") == "18.5m^2 / litre" && retyped("16 m", "-3") == "-3 m"
  # Commas, as the page shows a number with them, and a number that starts with its point
  @test retyped("1800mm", "2,400") == "2400mm" && retyped("1800mm", "1,250,000.5mm") == "1250000.5mm" && retyped("0.5m", ".75") == "0.75m"
  @test retyped("1800mm", "max(1,200) * mm") == "max(1,200) * mm" && retyped("1800mm", "h * 9") == "h * 9"
  @test retyped("1800mm", "") === nothing && retyped("1800mm", "  ") === nothing
end

const dir = mktempdir()
const page = joinpath(dir, "paint.md")
write(page, """
# Paint

A wall that is !`l = 16m` long and !`h = 2.4m` high has an area of !`area = l * h`. Twice that is !`2area`.

```sheet
Wall length = 12m
Wall height = 2.4m
Area = wall length * wall height
```

| Part | Size |
|---|---|
| Door | !`door = 2m` wide, !`2door` for two |

The end.
""")

const e = K.build_editor(page)
const w = Window(e, size=(1000px, 700px))
const (; frames, at, press, release, click, typed, key, shot) = drive(w, pressed=1)
frames()
const prose = findfirst(l -> startswith(l, "A wall"), e.buf.lines)
text() = e.buf.lines[prose]
said(code) = K.made(e, code, 1)[1]
"The middle of the `k`th sum of the line of prose, in the window, which can be a field that its number is typed in"
sum_at(k) = begin
  it = K.item(e, prose)
  found = [(seg, vl) for vl in it.content.lines for seg in vl.segs if seg.atomic]
  seg, vl = found[k]
  (K.num(e.origin[1] + seg.x + seg.w / 2), K.num(e.origin[2] + it.top + it.content.above + vl.top + vl.high / 2))
end
"The middle of what row `r` of the sheet comes to"
chip_at(r) = begin
  it = K.item(e, findfirst(==("```sheet"), e.buf.lines) + 1)
  s = it.content
  wide = K.chip_w(K.Face(K.SHEET_FONT, K.SHEET_WEIGHT, s.size, K.colours.ink, false), s.results[r])
  (K.num(e.origin[1] + e.width - K.SHEET_X - wide / 2), K.num(e.origin[2] + it.top + K.row_top(s, r) + s.heights[r] / 2))
end
row(r) = e.buf.lines[findfirst(==("```sheet"), e.buf.lines) + r]
const door = findfirst(l -> startswith(l, "| Door"), e.buf.lines)
"The middle of the `k`th sum in the row of the table"
cell_sum_at(k) = begin
  it = K.item(e, door)
  g = it.content
  r = findfirst(==(door), g.rows)
  found = [(c, vl, seg) for c in eachindex(g.flows[r]) for vl in g.flows[r][c].lines for seg in vl.segs if seg.atomic && seg.node === nothing]
  c, vl, seg = found[k]
  x, y = K.cell_origin(g, r, c)
  f = g.flows[r][c]
  (K.num(e.origin[1] + x + seg.x + seg.w / 2), K.num(e.origin[2] + it.top + y + f.above + vl.top + vl.high / 2))
end
results() = [r.text for r in K.item(e, findfirst(==("```sheet"), e.buf.lines) + 1).content.results]

@testset "a sum in a line of text" begin
  @test said("area = l * h") == "38.4m²" && said("2area") == "76.8m²"
  first_sum, second_sum = sum_at(1), sum_at(2)   # where they are before a drag makes one wider
  @test K.scrub_at(e, px.(first_sum)) == (prose, 21, 23) && K.scrub_at(e, px.(sum_at(3))) === nothing
  at(first_sum)
  @test cursor(K.node!(K.Document, e, :document)) == :resize_x
  caret = e.buf.caret
  press(first_sum)
  @test K.scrubbing(e) && e.buf.caret == caret
  at(first_sum .+ (10, 0))
  @test occursin("!`l = 18m`", text())
  at(first_sum .+ (20, 3)); frames()
  @test occursin("!`l = 20m`", text()) && e.buf.caret == caret
  # The sums that use the name follow while the mouse moves
  @test said("l = 20m") == "20m" && said("area = l * h") == "48m²" && said("2area") == "96m²"
  at(first_sum .- (500, 0)); frames()
  @test occursin("!`l = 0m`", text()) && said("area = l * h") == "0m²"
  at(first_sum .+ (20, 0))
  release()
  @test !K.scrubbing(e) && occursin("!`l = 20m`", text())
  # The mouse has let go, so a move changes nothing more
  at(first_sum .+ (60, 0))
  @test occursin("!`l = 20m`", text())
  # One ⌘Z takes the whole drag back, and the sums follow it back
  K.undo!(e.buf); frames()
  @test occursin("!`l = 16m`", text()) && said("area = l * h") == "38.4m²" && said("2area") == "76.8m²"
  # A number with a digit after its point moves by that digit, and ⇧ makes each step ten times as big
  second_sum = sum_at(2)
  press(second_sum); at(second_sum .+ (15, 0))
  @test occursin("!`h = 2.7m`", text())
  w.keys |= Keys.shft
  at(second_sum .+ (20, 0))
  w.keys ⊻= Keys.shft
  @test occursin("!`h = 6.4m`", text())
  release()
  @test said("area = l * h") == "102.4m²"
end

"The field that a number is typed in, or nothing"
field() = (f = K.number_field(e); f === nothing ? nothing : f.input)
"A click on the place `p` that puts a field there"
open_field(p) = (press(p); release(); field())

@testset "a click that doesn't move puts a field there, to type the number in" begin
  K.undo!(e.buf); frames()   # the drag of the test before
  was, before = text(), e.buf.version
  shot("before")
  input = open_field(sum_at(1))
  shot("open")
  # All of the number and its unit is selected, and the page's text is as it was
  @test w.focus === input && input.text == "16m" && (input.anchor, input.cursor) == (0, 3)
  @test text() == was && e.buf.version == before
  # The words round it stay in their line, at their height
  it = K.item(e, prose)
  @test any(seg -> seg.node !== nothing && seg.node.node === input, (seg for vl in it.content.lines for seg in vl.segs))
  @test all(vl -> vl.high == it.content.lh, it.content.lines)
  typed("20")
  shot("typed")
  @test input.text == "20" && text() == was && said("area = l * h") == "38.4m²"
  key(Keys.enter)
  shot("after")
  # The unit stays, the sums follow, and the caret is after the number
  @test field() === nothing && w.focus === e && occursin("!`l = 20m` long", text())
  @test said("l = 20m") == "20m" && said("area = l * h") == "48m²"
  @test e.buf.caret == e.buf.anchor == (prose, length("A wall that is !`l = 20m`"))
  typed("!")
  @test occursin("!`l = 20m`! long", text())
  key(Keys.backspace)
  # One ⌘Z takes the whole number back
  K.undo!(e.buf); K.undo!(e.buf); K.undo!(e.buf); frames()
  @test text() == was && said("area = l * h") == "38.4m²"
end

@testset "a number typed with another unit, or as a sum" begin
  was = text()
  open_field(sum_at(1)); typed("1,650cm"); key(Keys.enter)
  @test occursin("!`l = 1650cm`", text()) && said("l = 1650cm") == "1,650cm"
  open_field(sum_at(2)); typed("l / 5"); key(Keys.tab)
  @test occursin("!`h = l / 5`", text()) && field() === nothing && w.focus === e
  K.undo!(e.buf); K.undo!(e.buf); frames()
  @test text() == was
end

@testset "a number that's left as it was" begin
  was, before = text(), e.buf.version
  open_field(sum_at(1)); typed("99"); key(Keys.escape)
  @test field() === nothing && w.focus === e && text() == was && e.buf.version == before
  # Return with nothing changed is no change to the page
  open_field(sum_at(1)); key(Keys.enter)
  @test field() === nothing && e.buf.version == before
end

@testset "what can't be read stays in the field, with a red line under it" begin
  was = text()
  input = open_field(sum_at(1))
  for wrong in ("20mmm", "", "20 *", "wat", "x = 3", "2`")
    input.anchor, input.cursor = 0, length(input.text)
    isempty(wrong) ? key(Keys.backspace) : typed(wrong)
    @test K.state_of(e, K.NumberField).wrong != input.text
    key(Keys.enter)
    @test field() === input && w.focus === input && text() == was && K.state_of(e, K.NumberField).wrong == wrong
  end
  shot("wrong")
  # A click anywhere else then leaves the number as it was
  click((500, 600))
  @test field() === nothing && text() == was && said("l = 16m") == "16m"
end

@testset "a click anywhere else writes the number" begin
  was = text()
  open_field(sum_at(1)); typed("12000")
  # The press on the next number of the line takes hold of that one, though the first is longer now
  second = sum_at(2)
  press(second)
  @test occursin("!`l = 12000m`", text())
  at(second .+ (10, 0)); release()
  @test occursin("!`l = 12000m`", text()) && occursin("!`h = 2.6m`", text())
  K.undo!(e.buf); K.undo!(e.buf); frames()
  @test text() == was
  # And a click on it puts a field there
  open_field(sum_at(1)); typed("8")
  @test open_field(sum_at(2)).text == "2.4m" && occursin("!`l = 8m`", text())
  key(Keys.escape); K.undo!(e.buf); frames()
  @test text() == was
end

@testset "two clicks leave all of the number selected" begin
  p = sum_at(2)
  input = open_field(p)
  click(p)
  @test field() === input && (input.anchor, input.cursor) == (0, 4)
  # A later click puts the caret in the number, and so does one just over its letters
  input.last_click = 0.0
  click(p .- (0, 8))
  @test field() === input && input.anchor == input.cursor
  key(Keys.escape)
end

@testset "the page changes while a number is typed" begin
  was = copy(e.buf.lines)
  input = open_field(sum_at(1)); typed("20")
  # An agent writes a line over the number: the field stays, and what's typed goes where the number is now
  K.edit!(e.buf, (1, 0), (1, 0), "New\n\n", keep_caret=true); frames()
  @test field() === input
  key(Keys.enter)
  @test occursin("!`l = 20m`", e.buf.lines[prose+2])
  K.undo!(e.buf); K.undo!(e.buf); frames()
  @test e.buf.lines == was
  # The number itself goes from the page, and so does its field
  open_field(sum_at(1)); typed("20")
  K.edit!(e.buf, (prose, 0), (prose, length(text())), "No numbers here.", keep_caret=true); frames()
  @test field() === nothing && text() == "No numbers here."
  K.undo!(e.buf); frames()
  @test e.buf.lines == was
end

@testset "a page that leaves the window has the number that was typed" begin
  other = joinpath(dir, "other.md"); write(other, "Another page.\n")
  open_field(sum_at(1)); typed("30")
  K.open!(e, other); frames()
  @test field() === nothing && e.buf.lines[1] == "Another page."
  K.open!(e, page); frames()
  @test occursin("!`l = 30m`", text())
  K.undo!(e.buf); frames()
  @test occursin("!`l = 16m`", text())
end

@testset "where the page shows as text, a click puts the caret there" begin
  e.plain = true; frames()
  press(sum_at(1)); release()
  @test field() === nothing && e.buf.caret[1] == prose && occursin("!`l = 16m`", text())
  e.plain = false; key(Keys.escape); frames()
end

@testset "a row of a sheet" begin
  @test results() == ["12m", "2.4m", "28.8m²"]
  @test K.scrub_at(e, px.(chip_at(1))) == (findfirst(==("```sheet"), e.buf.lines) + 1, 14, 16) && K.scrub_at(e, px.(chip_at(3))) === nothing
  chip = chip_at(1)
  press(chip)
  at(chip .- (10, 0)); frames()
  @test row(1) == "Wall length = 10m" && results() == ["10m", "2.4m", "24m²"]
  release()
  chip = chip_at(2)
  press(chip); at(chip .+ (30, 0)); release()
  @test row(2) == "Wall height = 3.0m" && results()[3] == "30m²"
  K.undo!(e.buf); K.undo!(e.buf); frames()
  @test row(1) == "Wall length = 12m" && row(2) == "Wall height = 2.4m"
  @test e.buf.lines[end-1] == "The end."
end

@testset "a sum in a cell of a table" begin
  @test said("door = 2m") == "2m" && said("2door") == "4m"
  @test K.scrub_at(e, px.(cell_sum_at(1))) == (door, 18, 19) && K.scrub_at(e, px.(cell_sum_at(2))) === nothing
  at(cell_sum_at(1))
  @test cursor(K.node!(K.Document, e, :document)) == :resize_x
  first_sum = cell_sum_at(1)
  press(first_sum); at(first_sum .+ (10, 0)); frames()
  @test occursin("!`door = 4m`", e.buf.lines[door]) && said("2door") == "8m"
  release()
  K.undo!(e.buf); frames()
  @test occursin("!`door = 2m`", e.buf.lines[door]) && said("2door") == "4m"
end

@testset "a number typed in a cell of a table" begin
  input = open_field(cell_sum_at(1))
  shot("cell")
  @test w.focus === input && input.text == "2m"
  typed("3 | 4"); key(Keys.enter)   # a | would end the cell
  @test field() === input
  input.anchor, input.cursor = 0, length(input.text)
  typed("3"); key(Keys.enter)
  @test occursin("!`door = 3m` wide", e.buf.lines[door]) && said("2door") == "6m"
  K.undo!(e.buf); frames()
  @test occursin("!`door = 2m`", e.buf.lines[door])
end

@testset "a click on what a row of a sheet comes to puts the caret in the row" begin
  press(chip_at(1)); release()
  @test field() === nothing && e.buf.caret[1] == findfirst(==("```sheet"), e.buf.lines) + 1
end

@testset "a long drag speeds up" begin
  # Near where the drag starts, a step is 5px. Further away, the steps come faster and faster.
  @test K.scrub_steps(5) == 1 && K.scrub_steps(20) == 4 && K.scrub_steps(-20) == -4 && K.scrub_steps(0) == 0
  @test K.scrub_steps(1000) > 10 * K.scrub_steps(100) > 0
  @test K.scrub_steps(-1000) == -K.scrub_steps(1000)
  first_sum = sum_at(1)
  press(first_sum); at(first_sum .+ (400, 0))
  @test occursin("!`l = $(16 + K.scrub_steps(400))m`", text()) && K.scrub_steps(400) > 200
  release(); K.undo!(e.buf); frames()
  @test occursin("!`l = 16m`", text())
end

close(w)
