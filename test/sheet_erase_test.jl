# Tests of ⌫ in a row of a sheet that has nothing in it: it takes the row away,
# from the row's name and from its expression. See `emptyrow` and `backrow!` in
# page/table_bar.jl and `erase_row!` in blocks/sheet_view.jl. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/sheet_erase_test.jl`. They press
# keys in a window that isn't on the screen.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
const page = joinpath(dir, "page.md")
const SHEET = ["```sheet", "Height = 2.4", "Width = 3", "Depth = 4", "```"]
const LINES = ["# Wall"; ""; "Some words."; ""; SHEET; ""; "More words."]
write(page, join(LINES, "\n"))

const e = K.build_editor(page)
const w = Window(e, size=(900px, 700px))
const b = e.buf
const (; frames, key) = drive(w)
frames()
K.focus(e)

"Put `lines` in the page, with the caret at the start of cell `c` of line `i`: 1 is the name and 2 is the expression"
start!(lines, i, c) = begin
  K.edit!(b, (1, 0), K.line_end(b, length(b.lines)), join(lines, "\n"))
  b.caret = b.anchor = (i, K.sheetcells(b.lines[i])[c].lo)
  K.touch!(e)
  frames()
end

"`lines` with `row` as line `i`"
with_row(lines, i, row) = [lines[1:i-1]; row; lines[i:end]]

@testset "⌫ in an empty row takes the row away, from its name and from its expression" begin
  for c in (1, 2), (i, caret) in ((6, (6, 0)), (7, (6, 12)), (9, (8, 9)))   # the first row, one in the middle, and the last
    start!(with_row(LINES, i, " = "), i, c)
    key(Keys.backspace)
    @test b.lines == LINES
    @test b.caret == b.anchor == caret
  end
end

@testset "a row with no = in it goes too" begin
  for i in (6, 7)
    start!(with_row(LINES, i, ""), i, 1)
    key(Keys.backspace)
    @test b.lines == LINES
  end
end

@testset "in a sheet that starts the page" begin
  for c in (1, 2)
    start!(with_row(SHEET, 2, " = "), 2, c)
    key(Keys.backspace)
    @test b.lines == SHEET
    @test b.caret == (2, 0)
  end
end

@testset "the last row takes the sheet with it" begin
  for c in (1, 2)
    start!(["Some words."; ""; "```sheet"; " = "; "```"; ""; "More words."], 4, c)
    key(Keys.backspace)
    @test !any(contains("```"), b.lines)
    @test "Some words." in b.lines && "More words." in b.lines
  end
end

@testset "⌘Z brings the row back" begin
  lines = with_row(LINES, 6, " = ")
  start!(lines, 6, 1)
  key(Keys.backspace)
  key(Keys.z, Keys.cmd)
  @test b.lines == lines
end

@testset "a row with something in it stays" begin
  # At the start of the first row's name, the caret goes out of the sheet
  start!(LINES, 6, 1)
  key(Keys.backspace)
  @test b.lines == LINES && b.caret == (4, 0)
  # With a name and no expression, the caret goes back to the name
  lines = with_row(LINES, 6, "Length = ")
  start!(lines, 6, 2)
  key(Keys.backspace)
  @test b.lines == lines && b.caret == (6, 6)
  # With an expression and no name
  lines = with_row(LINES, 6, " = 5")
  start!(lines, 6, 1)
  key(Keys.backspace)
  @test b.lines == lines
end
