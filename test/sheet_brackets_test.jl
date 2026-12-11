# Tests that the two brackets that the caret is between glow in a row of a
# sheet, as they do in a block of code. See `bracket_pair` and
# `glow_bracket_pair` in page/editing.jl. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/sheet_brackets_test.jl`. They use a
# window that isn't on the screen. Set `LADDER_SHOTS` to a folder, and they
# save pictures of it there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")

const page = joinpath(dir, "page.md")
write(page, """
# Wall

```sheet
Height = 2.4
Soil unit weight = 18
Bar #1 = max(Height, [1, 2][1])
Three post max wall height = height / 2 + (max(soil unit weight * 2, height) / (height + 1) - min(soil unit weight, height)) / soil unit weight
Open = (height + 1
(height + 1) * 2
Text = length("a) b (c)")
```
""")

const e = K.build_editor(page)
const w = Window(e, size=(900px, 700px))
const (; frames, typed, key, shot) = drive(w)
frames()
K.focus(e)

const b = e.buf
caret!(i, col) = (b.caret = b.anchor = (i, col); frames())
pair(i, col) = (caret!(i, col); K.caret_pair(e))
"The column just before the `n`th `c` of line `i`"
col(i, c, n=1) = findall(==(c), collect(b.lines[i]))[n] - 1

@testset "the brackets round the caret in a row's expression" begin
  @test K.item(e, 7).content isa K.Sheet
  # The caret in `max(`, and after it
  open, close = col(7, '('), col(7, ')', 4)
  @test pair(7, open + 2) == ((7, open), (7, close))
  @test pair(7, col(7, '(', 2) + 1) == ((7, col(7, '(', 2)), (7, col(7, ')', 1)))
  @test pair(7, close) == ((7, open), (7, close))     # just before the ) the caret is still between the two
  @test pair(7, close + 1) === nothing                 # ... and after it, it's outside
  @test pair(7, open) === nothing
  # In the name of a row there's no code
  @test pair(7, 3) === nothing
  # A # in a row's name doesn't make a comment of the expression
  @test pair(6, col(6, 'H')) == ((6, col(6, '(')), (6, col(6, ')')))
  @test pair(6, col(6, '1', 2)) == ((6, col(6, '[')), (6, col(6, ']')))
  # A row with no name is all expression
  @test pair(9, 3) == ((9, 0), (9, 11))
  # A bracket in a string isn't one of the code's
  @test pair(10, col(10, '"')) == ((10, col(10, '(')), (10, col(10, ')', 3)))
end

@testset "a row's brackets are its own" begin
  # The ( of Open has no ), and the ) of the next row doesn't close it
  @test pair(8, length(b.lines[8])) === nothing
end

@testset "nothing glows while text is selected" begin
  b.anchor, b.caret = (9, 1), (9, 5); frames()
  @test K.caret_pair(e) === nothing
end

"`r` and each part of the laid out window that's in it"
flat(r, out=[]) = (push!(out, r); r isa K.ConcreteText || foreach(c -> flat(c, out), r.children); out)

"The place of the caret's bracket lights, and for each the nearest place that the sheet has text that holds the bracket"
lights() = begin
  texts = filter(r -> r isa K.ConcreteText, flat(rect(K.node!(K.Document, e, :document))))
  map(K.bracket_glyphs(e, K.caret_pair(e))) do (words, face, x, y)
    x, y = K.num(e.origin[1] + x), K.num(e.origin[2] + y)
    near = [(K.num(t.left + K.measure(face, first(t.from.content, k - 1))) - x, K.num(t.top + t.height) - y)
            for t in texts for k in findall(==(only(words)), collect(t.from.content))]
    (words, near[argmin(hypot.(first.(near), last.(near)))])
  end
end

@testset "each light is on its bracket, at a text size of $size px" for size in (14, 17, 20)
  K.zoom!(e, K.zoom_for(size)); frames()
  # The expression wraps, and the two brackets are on different lines of it
  caret!(7, col(7, '(') + 2)
  flow = K.item(e, 7).content.exprs[4]
  @test length(flow.lines) > 1
  found = lights()
  @test first.(found) == ["(", ")"]
  @test all(((_, off),) -> maximum(abs, off) < 0.6, found)
  shot("sheet brackets $size")
end

@testset "in a wide sheet, whose names are in the margin at the left, each light is on its bracket" begin
  K.edit!(b, (3, 0), (3, 0), "%%wide%%\n"); K.touch!(e)
  K.zoom!(e, K.zoom_for(17))
  w.size = typeof(w.size)(1800px, 700px); frames()
  caret!(8, col(8, '(') + 2)
  @test K.item(e, 8).content.left < 0px
  found = lights()
  @test first.(found) == ["(", ")"]
  @test all(((_, off),) -> maximum(abs, off) < 0.6, found)
  shot("sheet brackets wide")
  K.edit!(b, (3, 0), (4, 0), ""); K.touch!(e); frames()
end

@testset "a bracket glows as soon as it's typed" begin
  kept = copy(b.lines)
  caret!(4, length(b.lines[4]))
  typed(" * (1)")
  key(Keys.left)
  @test K.caret_pair(e) == ((4, col(4, '(')), (4, col(4, ')')))
  shot("sheet brackets typed")
end
