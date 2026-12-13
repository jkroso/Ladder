# Tests of Return in a row of a sheet. At the start of the row's name or its
# expression, it puts a new row above, and the caret goes into the same cell of
# the new row. Anywhere else it puts a row under. See
# `next_row!` in blocks/sheet_view.jl. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/sheet_return_test.jl`. They press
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

"Put `lines` in the page, with the caret at column `col` of line `i`"
start!(lines, i, col) = begin
  K.edit!(b, (1, 0), K.line_end(b, length(b.lines)), join(lines, "\n"))
  b.caret = b.anchor = (i, col)
  K.touch!(e)
  frames()
end

"Column of the start of cell `c` of `row`: 1 is the name and 2 is the expression"
lo(row, c) = K.sheetcells(row)[c].lo

"`lines` with `row` as line `i`"
with_row(lines, i, row) = [lines[1:i-1]; row; lines[i:end]]

@testset "at the start of a name or an expression, the new row goes above" begin
  for i in (6, 7, 8), c in (1, 2)   # the first row, one in the middle, and the last
    col = lo(LINES[i], c)
    start!(LINES, i, col)
    key(Keys.enter)
    @test b.lines == with_row(LINES, i, " = ")
    @test b.caret == b.anchor == (i, lo(" = ", c))
  end
end

@testset "a row with no name, and a row with no =" begin
  for row in (" = 5", "5"), c in 1:length(K.sheetcells(row))
    lines = with_row(LINES, 7, row)
    start!(lines, 7, lo(row, c))
    key(Keys.enter)
    @test b.lines == with_row(lines, 7, " = ")
    @test b.caret == (7, lo(" = ", c))
  end
end

@testset "in a sheet that starts the page" begin
  start!(SHEET, 2, 0)
  key(Keys.enter)
  @test b.lines == with_row(SHEET, 2, " = ")
  @test b.caret == (2, 0)
end

@testset "anywhere else, the new row goes under" begin
  # In a name, at the end of a name, in an expression, and at the end of the row: "Height = 2.4"
  for col in (3, 6, 10, 12)
    start!(LINES, 6, col)
    key(Keys.enter)
    @test b.lines == with_row(LINES, 7, " = ")
    @test b.caret == (7, 0)
  end
  # At the start of an expression that's empty
  lines = with_row(LINES, 7, "Length = ")
  start!(lines, 7, lo("Length = ", 2))
  key(Keys.enter)
  @test b.lines == with_row(lines, 8, " = ")
  @test b.caret == (8, 0)
end

@testset "an empty last row still ends the sheet" begin
  lines = with_row(LINES, 9, " = ")
  start!(lines, 9, 0)
  key(Keys.enter)
  @test b.lines[9] == "```"
  @test b.caret == (10, 0)
end

@testset "⌘Z takes the new row away" begin
  start!(LINES, 7, 0)
  key(Keys.enter)
  key(Keys.z, Keys.cmd)
  @test b.lines == LINES
end
