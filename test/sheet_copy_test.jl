# Tests of ⌘C, ⌘X and ⌘V with rows of a sheet: they paste as a sheet. See "rows
# that are copied from a sheet paste as a sheet" in page/copied_blocks.jl. Run
# them with `KIP_FROZEN=1 julia -O0 --project=. test/sheet_copy_test.jl`. They
# press keys in a window that isn't on the screen, and leave the Mac's
# clipboard as it is.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
# ⌘V reads a clipboard that only this test uses
K.Pasteboard.other[] = K.Pasteboard.private_board()

const page = joinpath(dir, "page.md")
const ROWS = ["Height = 2.4", "Width = 3", "Area = height * width", "Cost = area * 20"]
const LINES = ["# Wall"; ""; "Some words."; ""; "```sheet"; ROWS; "```"; ""; "More words."; ""; "```julia"; "x = 1"; "```"; ""; "The end."]
write(page, join(LINES, "\n"))

const e = K.build_editor(page)
const w = Window(e, size=(900px, 900px))
const b = e.buf
const (; frames, key) = drive(w)
frames()
K.focus(e)

fresh!() = (K.edit!(b, (1, 0), K.line_end(b, length(b.lines)), join(LINES, "\n")); b.caret = b.anchor = (3, 0); K.touch!(e); frames())
line(text) = findfirst(==(text), b.lines)
caret!(i, col) = (b.caret = b.anchor = (i, col); K.touch!(e); frames())
"Select from `from` to `to`, and press ⌘C, or ⌘X. The window keeps the text, so the test puts it on its own clipboard."
copy!(from, to, k=Keys.c) = begin
  b.anchor, b.caret = from, to
  K.touch!(e); frames()
  key(k, Keys.cmd)
  K.Pasteboard.set_text!(clipboard(w))
end
paste() = key(Keys.v, Keys.cmd)
"Copy the rows Width and Area, from the middle of one to the middle of the other, as a drag does"
two!() = (fresh!(); copy!((7, 2), (8, 9)))

@testset "rows paste in the text as a sheet" begin
  two!()
  @test clipboard(w) == "Width = 3\nArea = height * width"   # another app gets the rows as text
  caret!(line("More words."), 4)
  paste()
  i = line("More words.")
  @test b.lines[i:i+6] == ["More words.", "", "```sheet", "Width = 3", "Area = height * width", "```", ""]
  @test b.lines[i+7] == "```julia"
  @test b.caret == b.anchor == (i + 4, 21) && K.insheet(b, i + 3)
  key(Keys.z, Keys.cmd)
  @test b.lines == LINES
end

@testset "on an empty line the sheet takes the line's place" begin
  two!()
  K.edit!(b, K.line_end(b, length(b.lines)), K.line_end(b, length(b.lines)), "\n\n"); frames()
  caret!(length(b.lines), 0)
  paste()
  @test b.lines[end-5:end] == ["The end.", "", "```sheet", "Width = 3", "Area = height * width", "```"]
end

@testset "a selection that goes past the sheet's last row, to the empty line under it" begin
  fresh!()
  copy!((8, 0), (11, 0))
  caret!(line("The end."), 8)
  paste()
  @test b.lines[end-5:end] == ["The end.", "", "```sheet", ROWS[3:4]..., "```"]
  @test count(startswith("```"), b.lines) == 6
end

@testset "one whole row is a row, and part of a row is text" begin
  fresh!()
  copy!((7, 0), (7, 9))
  caret!(line("The end."), 8)
  paste()
  @test b.lines[end-2:end] == ["```sheet", "Width = 3", "```"]
  fresh!()
  copy!((8, 7), (8, 21))   # only the expression
  caret!(line("The end."), 8)
  paste()
  @test b.lines[end] == "The end.height * width" && length(b.lines) == length(LINES)
end

@testset "rows paste in a sheet as rows of it" begin
  # Under the caret's row
  two!(); caret!(6, 3); paste()
  @test b.lines[5:12] == ["```sheet", ROWS[1], ROWS[2:3]..., ROWS[2:4]..., "```"] && b.caret == (8, 21)
  # Over it, when the caret is at its very start
  two!(); caret!(6, 0); paste()
  @test b.lines[5:12] == ["```sheet", ROWS[2:3]..., ROWS..., "```"] && b.caret == (7, 21)
  # In place of an empty row
  for c in (1, 2)
    two!(); K.edit!(b, (6, 0), (6, 0), " = \n"); frames()
    caret!(6, K.sheetcells(b.lines[6])[c].lo); paste()
    @test b.lines[5:12] == ["```sheet", ROWS[2:3]..., ROWS..., "```"] && b.caret == (7, 21)
  end
  # In place of the rows that are selected
  two!(); b.anchor, b.caret = (6, 2), (7, 4); K.touch!(e); frames(); paste()
  @test b.lines[5:10] == ["```sheet", ROWS[2:3]..., ROWS[3:4]..., "```"] && b.caret == (7, 21)
end

@testset "rows that are cut paste as a sheet too" begin
  fresh!()
  copy!((7, 2), (8, 9), Keys.x)
  @test !("Width = 3" in b.lines)
  caret!(line("The end."), 8)
  paste()
  @test b.lines[end-3:end] == ["```sheet", ROWS[2:3]..., "```"]
end

@testset "in a block of code, rows are text" begin
  two!()
  caret!(line("x = 1"), 5)
  paste()
  i = line("```julia")
  @test b.lines[i:i+3] == ["```julia", "x = 1Width = 3", "Area = height * width", "```"]
  @test count(==("```sheet"), b.lines) == 1
end

@testset "in another page" begin
  two!()
  other = joinpath(dir, "other.md")
  write(other, "# Other\n\nWords.\n")
  e2 = K.build_editor(other)
  e2.buf.caret = e2.buf.anchor = (3, 6)
  K.paste!(e2)
  @test e2.buf.lines[1:7] == ["# Other", "", "Words.", "", "```sheet", "Width = 3", "Area = height * width"]
  @test e2.buf.lines[8] == "```"
end

@testset "text that was copied after the rows is text" begin
  two!()
  copy!((3, 0), (3, 10))
  caret!(line("The end."), 8)
  paste()
  @test b.lines[end] == "The end.Some words"
  # ... and so is text from another app
  two!()
  K.Pasteboard.set_text!("a = 1\nb = 2")
  caret!(line("The end."), 8)
  paste()
  @test b.lines[end-1:end] == ["The end.a = 1", "b = 2"]
end
