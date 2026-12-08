# Tests for the lines round the other places that have the word that's
# selected. See `same_word` in page_extras.jl. Run them with
# `julia -O0 --project=. test/same_word_test.jl`. They select text in a window
# that isn't on the screen. With `LADDER_SHOTS` set to a folder, they save
# pictures of the window there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

const dir = mktempdir()
const file = joinpath(dir, "progress.jl")
write(file, """
progress(lines) = begin
  for line in lines
    m = match(r"done", line)
    isempty(strip(line)) || push!(other, line)
  end
  outline = lines
end
""")
const page = joinpath(dir, "notes.md")
write(page, """
# Notes on a line

Each line of the page has a **line** under it, and [a line](https://line.example) to read.

```julia
line = 1
other = line + 2
```

| Part | Size |
| ---- | ---- |
| line | 2 |
| a line, and lines | 3 |
""")

open!(path) = begin
  e = K.build_editor(path)
  w = Window(e, size=(1000px, 600px))
  foreach(_ -> frame(w), 1:2)
  (e, w)
end
select!(e, w, lo, hi) = (e.buf.anchor = lo; e.buf.caret = hi; foreach(_ -> frame(w), 1:2))
"The line and the columns of each place that has a line round it"
outlined(e) = [(i, from, to) for (i, from, to) in K.same_word(e)]
const (; shot) = drive()

@testset "a word that's selected in a file of code" begin
  e, w = open!(file)
  @test isempty(outlined(e))                    # nothing is selected
  select!(e, w, (2, 6), (2, 10))                # `line` in `for line in lines`
  @test K.selected_word(e.buf) == "line"
  # Each other `line` that's a word by itself. Not `lines`, not `outline`, and not the one that's selected.
  @test outlined(e) == [(3, 23, 27), (4, 18, 22), (4, 41, 45)]
  shot(w, "word")
  # A word that's selected from its end to its start
  select!(e, w, (2, 10), (2, 6))
  @test length(outlined(e)) == 3
  # Part of a word is only found where it's a word by itself, as ⌘D finds it
  select!(e, w, (2, 6), (2, 9))
  @test isempty(outlined(e))
  # More than a word, and more than a line
  select!(e, w, (2, 2), (2, 10))
  @test isempty(outlined(e))
  select!(e, w, (2, 6), (3, 3))
  @test isempty(outlined(e))
end

@testset "a place that ⌘D selected has no line round it" begin
  e, w = open!(file)
  select!(e, w, (2, 6), (2, 10))
  K.select_word!(e)
  frame(w)
  @test e.buf.caret == (3, 27)
  @test outlined(e) == [(4, 18, 22), (4, 41, 45)]
  shot(w, "two-selected")
end

@testset "in a page, every kind of line has them" begin
  e, w = open!(page)
  # `line` in the first line of the code block. The heading, the paragraph, the code and the table each have it.
  select!(e, w, (6, 0), (6, 4))
  @test outlined(e) == [(1, 13, 17), (3, 5, 9), (3, 30, 34), (3, 54, 58), (3, 68, 72), (7, 8, 12), (12, 2, 6), (13, 4, 8)]
  shot(w, "page")
  # A word that's selected in the paragraph
  select!(e, w, (3, 5), (3, 9))
  @test K.selected_word(e.buf) == "line"
  @test (6, 0, 4) in outlined(e) && !((3, 5, 9) in outlined(e))
  shot(w, "paragraph")
  # A word that's selected in a cell of the table
  select!(e, w, (12, 2), (12, 6))
  @test length(outlined(e)) == 8 && (13, 4, 8) in outlined(e) && !((12, 2, 6) in outlined(e))
  shot(w, "cell")
  # The line round a word of the table is inside the table
  table = K.item(e, 13)
  inside = [y for (i, _, _, _, _, y) in K.same_word(e) if i == 13]
  @test length(inside) == 1 && table.top < inside[1] < table.top + table.tall
end

const sheet_page = joinpath(dir, "wall.md")
write(sheet_page, """
# Wall

```sheet
Wall length = 16m
Height = 2.4m
Area = wall length * height
Twice = Area * 2 + max(height, 1m)
Spare = wall_length - 1m
```

Height in words.
""")

@testset "in a sheet, the places that read the name that's selected" begin
  e, w = open!(sheet_page)
  b = e.buf
  col(i, text) = (r = findfirst(text, b.lines[i]); length(b.lines[i], 1, first(r)) - 1)
  pick!(i, text) = (lo = col(i, text); select!(e, w, (i, lo), (i, lo + length(text))))
  @test K.item(e, 6).content isa K.Sheet
  # `height` in the expression of Area: the name of the row Height, whatever its capitals, and `height` in Twice.
  # Not the "Height" of the paragraph, which isn't in the sheet.
  pick!(6, "height")
  @test outlined(e) == [(5, 0, 6), (7, col(7, "height"), col(7, "height") + 6)]
  shot(w, "sheet")
  # A name with a space in it, and the same name as Julia knows it
  pick!(6, "wall length")
  @test outlined(e) == [(4, 0, 11), (8, 8, 19)]
  # The name of a row, selected in its own cell
  pick!(6, "Area")
  @test outlined(e) == [(7, 8, 12)]
  # What isn't a name of the sheet is found where it's a word by itself, as in a code block
  pick!(7, "1m")
  @test outlined(e) == [(8, col(8, "1m"), col(8, "1m") + 2)]
  # The lines round the places are inside the sheet
  sheet = K.item(e, 6)
  pick!(6, "height")
  @test all(y -> sheet.top < y < sheet.top + sheet.tall, [y for (_, _, _, _, _, y) in K.same_word(e)])
end

@testset "two clicks on a name in a sheet select all of it" begin
  e, w = open!(sheet_page)
  b = e.buf
  (; click) = drive(w)
  col(i, text) = (r = findfirst(text, b.lines[i]); length(b.lines[i], 1, first(r)) - 1)
  "Where column `c` of line `i`, a row of the sheet, is in the window"
  point(i, c) = begin
    it = K.item(e, i)
    s = it.content
    r = findfirst(==(i), s.rows)
    k = findfirst(cell -> cell.lo <= c <= cell.limit, s.cells[r])
    f, dx = K.cellflow(s, r, k)
    l, cx = K.spot(f, c)
    (e.origin[1] + K.item_room(e, it)[1] + dx + cx + 1px, e.origin[2] + it.top + K.row_top(s, r) + K.line_top(f, l) + f.lines[l].high / 2)
  end
  twice!(i, c) = (click(point(i, c)); e.clicked = (time(), e.clicked[2], e.clicked[3]); click(point(i, c)))
  picked() = (b.anchor, b.caret)
  # "length" in the name of the row Wall length
  twice!(4, col(4, "length") + 2)
  @test picked() == ((4, 0), (4, 11))
  # "wall" of `wall length` in the expression of Area
  at = col(6, "wall length")
  twice!(6, at + 1)
  @test picked() == ((6, at), (6, at + 11))
  # The name as Julia knows it
  at = col(8, "wall_length")
  twice!(8, at + 6)
  @test picked() == ((8, at), (8, at + 11))
  # What isn't a name of the sheet is a word
  at = col(7, "max")
  twice!(7, at + 1)
  @test picked() == ((7, at), (7, at + 3))
  # Outside the sheet, two clicks select a word as before
  @test K.sheet_name_at(e, 11, 1) === nothing
end

@testset "⌘D in a sheet selects all of a name, then the places that read it" begin
  e, w = open!(sheet_page)
  b = e.buf
  col(i, text) = (r = findfirst(text, b.lines[i]); length(b.lines[i], 1, first(r)) - 1)
  d!() = (K.select_word!(e); frame(w))
  picked() = sort!([(b.anchor, b.caret); K.others(b)])
  # A new selection, as a click or a drag makes, with no others beside it
  select!(e, w, lo, hi) = (empty!(b.others); b.anchor = lo; b.caret = hi; frame(w))
  # The caret in "length" of the row Wall length: ⌘D selects the whole name
  select!(e, w, (4, 7), (4, 7))
  d!()
  @test (b.anchor, b.caret) == ((4, 0), (4, 11))
  # Again: `wall length` in Area, then `wall_length` in Spare, whatever the capitals
  at = col(6, "wall length")
  d!()
  @test (b.anchor, b.caret) == ((6, at), (6, at + 11))
  d!()
  @test picked() == [((4, 0), (4, 11)), ((6, at), (6, at + 11)), ((8, 8), (8, 19))]
  # They're all selected now, so ⌘D adds no other
  d!()
  @test length(picked()) == 3
  # A selection that ends inside a name goes out to the ends of the name
  select!(e, w, (6, at + 2), (6, at + 8))
  d!()
  @test (b.anchor, b.caret) == ((6, at), (6, at + 11))
  # `height` in Area: `height` in Twice, then from the top the row Height
  h = col(6, "height")
  select!(e, w, (6, h), (6, h + 6))
  d!()
  @test picked() == [((6, h), (6, h + 6)), ((7, col(7, "height")), (7, col(7, "height") + 6))]
  d!()
  @test (b.anchor, b.caret) == ((5, 0), (5, 6))
  # Outside a sheet, ⌘D finds the same text exactly, as before: "Height", not `height`
  select!(e, w, (11, 0), (11, 6))
  d!()
  @test picked() == [((5, 0), (5, 6)), ((11, 0), (11, 6))]
end
