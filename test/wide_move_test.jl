# Tests that a wide part stays wide when a drag of its handle moves it, or when
# it's cut or copied and pasted. The line `%%wide%%` just above a table goes
# with it, and so does one above a block, as pages have it from before. A block
# that opens with ```sheet wide has the word with it wherever it goes. See
# "move a block by its handle" in code/code_thing.jl, and `copy_selection!` and
# `delete_blocks!` in page/editing.jl. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/wide_move_test.jl`. They use a
# window that isn't on the screen.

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
const WIDE = "%%wide%%"
const SHEET = ["```sheet", "Height = 2.4", "Width = 3", "```"]
const NOW = ["```sheet wide", SHEET[2:end]...]   # the same sheet, with the setting on the line that opens it
const TABLE = ["| Item | Cost |", "|---|---|", "| Milk | 3 |"]
const LINES = ["# Wall", "", "First words.", "", WIDE, SHEET..., "", "Second words.", "", WIDE, TABLE..., "", "Last words."]
write(page, join(LINES, "\n"))

const e = K.build_editor(page)
const w = Window(e, size=(1500px, 900px))
const b = e.buf
const (; frames, press, release, at, key) = drive(w, latest=true)
frames(4)
K.focus(e)

line(text, n=1) = findall(==(text), b.lines)[n]
fresh!(lines=LINES) = (K.edit!(b, (1, 0), K.line_end(b, length(b.lines)), join(lines, "\n")); b.caret = b.anchor = (1, 0); K.touch!(e); frames(3))
"The block that starts on line `i`, as its place in the window"
place(i) = rect(only(p for p in K.shown_parts(e) if p isa K.Block && p.first == i))
grip() = (h = K.page_band(e).handle; (h[1] + h[3] / 2, h[2] + h[4] / 2))
"Drag the handle of the blocks on lines `s` to `t` to the point `to` of the window, as a person does"
drag!(s, t, to; whole=true) = begin
  whole ? K.select_blocks!(b, s, t) : (b.caret = b.anchor = (s, 0))
  K.touch!(e); frames(3)
  press(grip())
  at(to); at((to[1], to[2] + 1))
  release(); frames(3)
end
top(i) = K.num(place(i).top)
bottom(i) = K.num(place(i).top + place(i).height)
left(i) = K.num(place(i).left)
wide(i) = K.widened(b, i)

@testset "a wide sheet that's dragged down stays wide" begin
  fresh!()
  @test wide(6)
  drag!(6, 9, (left(6), bottom(line("Last words.")) + 10))
  @test b.lines == ["# Wall", "", "First words.", "", "Second words.", "", WIDE, TABLE..., "", "Last words.", "", WIDE, SHEET...]
  s = line("```sheet")
  @test wide(s) && K.item(e, s + 1).content.left < 0px
  @test K.block_selection(b) == (s, s + 3)   # it stays selected
  key(Keys.z, Keys.cmd)
  @test b.lines == LINES
end

@testset "and one that's dragged up" begin
  fresh!()
  drag!(6, 9, (left(6), top(3) - 6))
  @test b.lines == ["# Wall", "", WIDE, SHEET..., "", "First words.", "", "Second words.", "", WIDE, TABLE..., "", "Last words."]
  @test wide(line("```sheet"))
  # Again, from its new place: the mark still goes with it
  s = line("```sheet")
  drag!(s, s + 3, (left(s), bottom(line("Last words.")) + 10))
  @test count(==(WIDE), b.lines) == 2 && wide(line("```sheet")) && b.lines[end-4:end] == [WIDE, SHEET...]
end

@testset "a wide table too, and several blocks" begin
  fresh!()
  t = line(TABLE[1])
  drag!(t, t + 2, (left(t), top(3) - 6))
  @test b.lines == ["# Wall", "", WIDE, TABLE..., "", "First words.", "", WIDE, SHEET..., "", "Second words.", "", "Last words."]
  fresh!()
  drag!(6, line("Second words."), (left(6), top(3) - 6))
  @test b.lines == ["# Wall", "", WIDE, SHEET..., "", "Second words.", "", "First words.", "", WIDE, TABLE..., "", "Last words."]
end

@testset "a block that's dropped just above a wide one goes above its mark" begin
  fresh!()
  i = line("Last words.")
  drag!(i, i, (left(3), top(6) - 6))
  @test b.lines == ["# Wall", "", "First words.", "", "Last words.", "", WIDE, SHEET..., "", "Second words.", "", WIDE, TABLE...]
  @test wide(line("```sheet")) && wide(line(TABLE[1]))
end

@testset "a drop in its own place moves nothing" begin
  fresh!()
  drag!(6, 9, (left(6), top(6) - 10))
  @test b.lines == LINES
  drag!(6, 9, (left(6), bottom(6) + 10))
  @test b.lines == LINES
end

@testset "a wide block that becomes a column leaves no mark behind" begin
  # A column has its own width, and a line %%wide%% would be a column by itself
  fresh!()
  r = place(line("Second words."))
  drag!(6, 9, (K.num(r.left + r.width) - 10, K.num(r.top + r.height / 2)))
  @test b.lines == ["# Wall", "", "First words.", "", "```columns", "2", "```", "", "Second words.", "", SHEET..., "", WIDE, TABLE..., "", "Last words."]
  # ... nor does one that a block goes beside
  fresh!()
  i = line("Last words.")
  r = place(line(TABLE[1]))
  drag!(i, i, (K.num(r.left + r.width) - 10, K.num(r.top + r.height / 2)))
  @test b.lines == ["# Wall", "", "First words.", "", WIDE, SHEET..., "", "Second words.", "", "```columns", "2", "```", "", TABLE..., "", "Last words."]
end

@testset "a wide block under a heading that's a column" begin
  lines = ["Top.", "", "```columns", "2", "```", "", "# A", "", "Words.", "", WIDE, SHEET..., "", "# B", "", "More.", "", "---", "", "End."]
  "What the lines are after lines `s` to `t` go to `drop`"
  moved(s, t, drop) = begin
    ks = K.classify(lines)
    gs = K.Columns.groups(lines, ks, alone=i -> K.alone_line(lines, ks, i))
    doc = K.rearranged(lines, ks, gs, s, t, drop)
    doc === nothing ? nothing : last.(doc)
  end
  gap(line; inner=false) = K.Drop(:gap, line, false, inner, 0.0, 0.0, 0.0)
  # Out of the column, to the end of the page, and up in its own column
  @test moved(12, 15, gap(23)) == ["Top.", "", "```columns", "2", "```", "", "# A", "", "Words.", "", "# B", "", "More.", "", "---", "", WIDE, SHEET..., "", "End."]
  @test moved(12, 15, gap(9, inner=true)) == ["Top.", "", "```columns", "2", "```", "", "# A", "", WIDE, SHEET..., "", "Words.", "", "# B", "", "More.", "", "---", "", "End."]
  # The words above it go under it, and don't come between it and its mark
  @test moved(9, 9, gap(12, inner=true)) === nothing
  # Beside a block of the page, as a column
  @test !(WIDE in moved(12, 15, K.Drop(:right, 1, false, false, 0.0, 0.0, 0.0)))
end

"Press ⌘ with `k`, then put the text that the window keeps on the test's own clipboard"
copy!(k) = (key(k, Keys.cmd); K.Pasteboard.set_text!(clipboard(w)))
whole!(s, t) = (K.select_blocks!(b, s, t); K.touch!(e); frames(3))
"Put the caret on an empty line at the end of the page"
end!() = (at = K.line_end(b, length(b.lines)); K.edit!(b, at, at, "\n\n"); b.caret = b.anchor = K.line_end(b, length(b.lines)); K.touch!(e); frames(3))

@testset "a wide sheet that's cut and pasted stays wide" begin
  fresh!()
  whole!(6, 9)
  copy!(Keys.x)
  # Its mark goes with it, and doesn't stay in the page
  @test b.lines == ["# Wall", "", "First words.", "", "Second words.", "", WIDE, TABLE..., "", "Last words."]
  end!()
  key(Keys.v, Keys.cmd); frames(3)
  @test b.lines[end-4:end] == ["", NOW...]
  s = line("```sheet wide")
  @test wide(s) && K.item(e, s + 1).content.left < 0px && b.caret == (s + 2, 9)
end

@testset "so does a board that the caret is on as a whole" begin
  board = ["```board", "```"]
  fresh!(["First words.", "", WIDE, board..., "", "Last words."])
  b.caret = b.anchor = (4, 0); K.touch!(e); frames(3)
  @test K.picked(b) == (4, 5)
  copy!(Keys.x)
  @test b.lines == ["First words.", "", "", "Last words."]
  end!()
  key(Keys.v, Keys.cmd); frames(3)
  @test b.lines[end-2:end] == [WIDE, board...]
  # ⌫ takes it away with its mark too
  b.caret = b.anchor = (length(b.lines) - 1, 0); K.touch!(e); frames(3)
  key(Keys.backspace); frames(3)
  @test !(WIDE in b.lines)
end

@testset "so does a table" begin
  fresh!()
  t = line(TABLE[1])
  whole!(t, t + 2)
  copy!(Keys.x)
  @test b.lines == ["# Wall", "", "First words.", "", WIDE, SHEET..., "", "Second words.", "", "Last words."]
  end!()
  key(Keys.v, Keys.cmd); frames(3)
  @test b.lines[end-3:end] == [WIDE, TABLE...]
end

@testset "a copy is as wide as what it's a copy of" begin
  fresh!()
  whole!(6, 9)
  copy!(Keys.c)
  @test b.lines == LINES
  b.caret = b.anchor = (3, 5); K.touch!(e)
  key(Keys.v, Keys.cmd); frames(3)
  @test b.lines[3:9] == ["First words.", "", NOW..., ""] && b.lines[10:end] == LINES[5:end]
  # Rows of a wide sheet make a wide sheet too
  fresh!()
  b.anchor, b.caret = (7, 2), (8, 4); K.touch!(e); frames(3)
  copy!(Keys.c)
  @test clipboard(w) == "Height = 2.4\nWidth = 3"
  b.caret = b.anchor = (3, 5); K.touch!(e)
  key(Keys.v, Keys.cmd); frames(3)
  @test b.lines[3:9] == ["First words.", "", NOW..., ""]
  # ... and join a sheet as rows, with no mark
  fresh!()
  whole!(6, 9)
  copy!(Keys.c)
  b.caret = b.anchor = (8, 9); K.touch!(e)
  key(Keys.v, Keys.cmd); frames(3)
  @test b.lines[5:12] == [WIDE, SHEET[1:3]..., SHEET[2:3]..., "```", ""]
end

@testset "⌫ takes the mark away with the block" begin
  fresh!()
  whole!(6, 9)
  key(Keys.backspace); frames(3)
  @test b.lines == ["# Wall", "", "First words.", "", "Second words.", "", WIDE, TABLE..., "", "Last words."]
  key(Keys.z, Keys.cmd)
  @test b.lines == LINES
end

# --- a block that says it's wide on the line that opens it ------------------------------------

const SAYS = ["# Wall", "", "First words.", "", NOW..., "", "Second words."]

@testset "a block that opens with ```sheet wide is dragged as it is" begin
  fresh!(SAYS)
  @test wide(5) && K.item(e, 6).content.left < 0px
  drag!(5, 8, (left(5), bottom(line("Second words.")) + 10))
  @test b.lines == ["# Wall", "", "First words.", "", "Second words.", "", NOW...]
  @test K.item(e, line("```sheet wide") + 1).content.left < 0px
  # As a column it keeps the word, which does nothing there
  fresh!(SAYS)
  r = place(line("Second words."))
  drag!(5, 8, (K.num(r.left + r.width) - 10, K.num(r.top + r.height / 2)))
  @test b.lines == ["# Wall", "", "First words.", "", "```columns", "2", "```", "", "Second words.", "", NOW...]
  @test K.item(e, line("```sheet wide") + 1).content.left >= 0px
  @test !occursin("ld-wide", K.sheet_html(e, line("```sheet wide"), length(b.lines)))
end

@testset "⌫ and ⌘X take only the block, and not the line above it" begin
  fresh!(["First words.", NOW..., "Last words."])
  whole!(2, 5)
  key(Keys.backspace); frames(3)
  @test b.lines == ["First words.", "Last words."]
  board = ["```board wide", "```"]
  fresh!(["First words.", "", board..., "", "Last words."])
  b.caret = b.anchor = (3, 0); K.touch!(e); frames(3)
  @test K.picked(b) == (3, 4) && wide(3)
  copy!(Keys.x)
  @test clipboard(w) == join(board, "\n") && b.lines == ["First words.", "", "", "Last words."]
  end!()
  key(Keys.v, Keys.cmd); frames(3)
  @test b.lines[end-1:end] == board && wide(length(b.lines) - 1)
end

@testset "a wide sheet that's cut and pasted is as it was" begin
  fresh!(SAYS)
  whole!(5, 8)
  copy!(Keys.x)
  @test b.lines == ["# Wall", "", "First words.", "", "Second words."]
  end!()
  key(Keys.v, Keys.cmd); frames(3)
  @test b.lines[end-4:end] == ["", NOW...] && wide(line("```sheet wide"))
end
