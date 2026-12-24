# Tests for "a selection that grows" (page/select_more.jl): ⌘A selects a little
# more of the page each time, and Esc steps back. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/select_more_test.jl`. They use windows
# that aren't on the screen. Set `LADDER_SHOTS` to a folder, and they save
# pictures of the steps.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress Keys onkey Typed ontype
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")

"A window that isn't on the screen, on a file with `text` in it"
window(text; name="page.md", size=(900px, 900px)) = begin
  path = joinpath(dir, name)
  write(path, text)
  e = K.build_editor(path)
  w = Window(e, size=size)
  frame(w); frame(w)
  K.focus(e)
  e, w
end

const (; click, key, typed) = drive()
caret!(e, w, line, col=0) = (e.buf.caret = e.buf.anchor = (line, col); K.touch!(e); frame(w); frame(w))
more(w) = key(w, Keys.a, Keys.cmd)
less(w) = key(w, Keys.escape)
"The two ends of what's selected, or nothing"
picked(e) = K.selecting(e.buf) ? minmax(e.buf.anchor, e.buf.caret) : nothing
"What's selected, as text"
words(e) = (p = picked(e); p === nothing ? "" : K.excerpt(e.buf, p...))

shot(w, name) = haskey(ENV, "LADDER_SHOTS") &&
  save_png(joinpath(ENV["LADDER_SHOTS"], name), w.size) do ctx, size
    draw(ctx, size, scene(w))
    draw_tool(ctx, w, window_tool(w), scene(w))
  end

const PAGE = """
# Go further

Some words to start.

## In the editor

- **Zoom in** on a line
- Growing selections
  - the line
    - then what's under it
  - then the section

  and more of it
- Backlinks

First line of a paragraph
and its second line

```julia
x = 1
  y = 2
```

| Route | Distance |
| --- | --- |
| Lands End | 2.8 mi |

### Deeper

Deep words.

## Journal

- On a task"""

const LAST = (34, 11)

@testset "a list item grows to what's under it, its list, its section and the page" begin
  e, w = window(PAGE)
  b = e.buf
  caret!(e, w, 9, 7)
  more(w)
  @test words(e) == "the line"
  shot(w, "more-1-line.png")
  more(w)
  @test picked(e) == ((9, 0), (10, 26))
  shot(w, "more-2-under.png")
  more(w)
  @test picked(e) == ((8, 0), (13, 16))
  more(w)
  @test picked(e) == ((7, 0), (14, 11))
  shot(w, "more-4-list.png")
  more(w)
  @test picked(e) == ((5, 0), (30, 11))
  shot(w, "more-5-section.png")
  more(w)
  @test picked(e) == ((1, 0), LAST)
  # With the whole page selected, another press changes nothing
  more(w)
  @test picked(e) == ((1, 0), LAST)
  # Esc steps back through each of them, and then the caret is where it was
  less(w)
  @test picked(e) == ((5, 0), (30, 11))
  less(w); less(w)
  @test picked(e) == ((8, 0), (13, 16))
  less(w); less(w)
  @test words(e) == "the line"
  less(w)
  @test picked(e) === nothing && b.caret == (9, 7) && !b.reading
  # With nothing left to step back to, Esc takes the caret away, as it does at any other time
  less(w)
  @test b.reading
end

@testset "the page stays where it is while the selection grows" begin
  e, w = window(PAGE * "\n\n" * join(("Line $i of a long page." for i in 1:200), "\n\n"), name="long.md")
  caret!(e, w, 3, 2)
  at = e.scroll.offset
  more(w); more(w); more(w)
  @test picked(e)[2][1] > 400
  @test e.scroll.offset == at
  less(w); less(w); less(w)
  @test picked(e) === nothing && e.buf.caret == (3, 2) && e.scroll.offset == at
end

@testset "other kinds of line" begin
  e, w = window(PAGE, name="kinds.md")
  # A paragraph: the line, the paragraph, then its section
  caret!(e, w, 16, 3)
  more(w)
  @test words(e) == "First line of a paragraph"
  more(w)
  @test picked(e) == ((16, 0), (17, 19))
  more(w)
  @test picked(e) == ((5, 0), (30, 11))
  # A heading: its words, then its section
  caret!(e, w, 28, 6)
  more(w)
  @test words(e) == "Deeper"
  more(w)
  @test picked(e) == ((28, 0), (30, 11))
  more(w)
  @test picked(e) == ((5, 0), (30, 11))
  more(w)
  @test picked(e) == ((1, 0), LAST)
  # A line of code: the line without its indent, then the block's code
  caret!(e, w, 21, 4)
  more(w)
  @test words(e) == "y = 2"
  more(w)
  @test words(e) == "x = 1\n  y = 2"
  shot(w, "more-code.png")
  more(w)
  @test picked(e) == ((5, 0), (30, 11))
  # A cell of a table: its words, then the table
  caret!(e, w, 26, 4)
  more(w)
  @test words(e) == "Lands End"
  more(w)
  @test picked(e) == ((24, 0), (26, 22))
  shot(w, "more-table.png")
  # An empty line has no words, so its section comes first
  caret!(e, w, 29, 0)
  more(w)
  @test picked(e) == ((28, 0), (30, 11))
end

@testset "a selection that's there grows from where it is" begin
  e, w = window(PAGE, name="there.md")
  b = e.buf
  # Two words of a line grow to the line
  b.anchor, b.caret = (3, 5), (3, 13)
  K.touch!(e); frame(w)
  more(w)
  @test words(e) == "Some words to start."
  # A selection over two items of a list grows to the list
  b.anchor, b.caret = (7, 4), (9, 6)
  K.touch!(e); frame(w)
  more(w)
  @test picked(e) == ((7, 0), (14, 11))
  # After the caret moves, Esc has nothing to step back to
  key(w, Keys.left)
  @test picked(e) === nothing
  less(w)
  @test b.reading
  # A page with no caret has all of it selected, and Esc takes that away again
  more(w)
  @test picked(e) == ((1, 0), LAST) && !b.reading
  less(w)
  @test picked(e) === nothing && b.reading
end

@testset "typing and ⌫ work on what's selected" begin
  e, w = window(PAGE, name="typed.md")
  b = e.buf
  caret!(e, w, 8, 5)
  more(w)
  typed(w, "Bigger")
  @test b.lines[8] == "- Bigger"
  caret!(e, w, 9, 6)
  more(w); more(w)
  key(w, Keys.backspace)
  @test b.lines[8:10] == ["- Bigger", "", "  - then the section"]
end

@testset "a file of code: the line, the lines round it, then the file" begin
  e, w = window("f(x) = begin\n  x + 1\nend\n\ng(x) = 2x\n", name="code.jl")
  caret!(e, w, 2, 3)
  more(w)
  @test words(e) == "x + 1"
  more(w)
  @test picked(e) == ((1, 0), (3, 3))
  more(w)
  @test picked(e) == ((1, 0), (6, 0))
end

@testset "Select All in the page's menu still selects all of it at once" begin
  e, w = window(PAGE, name="all.md")
  caret!(e, w, 9, 7)
  K.page_act!(e, findfirst(==("Select All"), K.PAGE_MENU))
  @test picked(e) == ((1, 0), LAST)
end

@testset "a block that the caret is on as a whole grows to its section" begin
  e, w = window("# Top\n\n## A\n\nwords\n\n```board\n```\n\n## B\n\nmore", name="whole.md")
  b = e.buf
  caret!(e, w, 7, 0)
  @test K.picked(b) == (7, 8)
  more(w)
  @test picked(e) == ((3, 0), (8, 3))
  shot(w, "more-whole.png")
  less(w)
  @test K.picked(b) == (7, 8)
end

@testset "in a part of another page, no step reaches past the part's lines" begin
  b = K.Buffer()
  b.lines = String.(split(PAGE, "\n"))
  b.view = :markdown
  spans = K.grown_spans(b, 9, 7, 7, 14)
  @test spans[1] == ((9, 4), (9, 12)) && spans[end] == ((7, 0), (14, 11))
  @test all(((lo, hi),) -> 7 <= lo[1] && hi[1] <= 14, spans)
  # Each step holds the one before it
  @test all(i -> spans[i+1][1] <= spans[i][1] && spans[i][2] <= spans[i+1][2] && spans[i] != spans[i+1], 1:length(spans)-1)
end

@testset "the commands: Select More has ⌘A, and Select All has no key" begin
  e, w = window(PAGE, name="commands.md")
  caret!(e, w, 9, 7)
  @test K.caps.(K.keys_now(e).of[:select_more]) == ["⌘A"] && isempty(K.keys_now(e).of[:select_all])
  @test K.palette_name(:select_more) == "Select More"
  K.run!(e, w, :select_all)
  @test picked(e) == ((1, 0), LAST)
end
