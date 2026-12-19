# Tests for the list of names in a sheet after a dot, as in house.rooms. The
# list then shows the parts of the value before the dot, and never the names
# of the sheet's rows. See "the names a sheet offers" in blocks/sheet_view.jl.
# Run them with `KIP_FROZEN=1 julia -O0 --project=. test/sheet_parts_test.jl`.
# They type and press keys in a window that isn't on the screen.

@use Test: @test, @testset
@use "../main" => K
K.RUN_WAIT[] = Inf
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

const dir = mktempdir()
const page = joinpath(dir, "house.md")
const TEXT = """
# A house

```sheet
House = (area = 10, rooms = (living = (heating = 5, cooling = 2), kitchen = (heating = 1,)), heated_area = 9)
Big shed = (wide = 2, long = 3)
Heating = 4
Heated = 1
Broken = nothing_is_called_this
Answer =
```
"""
write(page, TEXT)

const e = K.build_editor(page)
const w = Window(e, size=(1000px, 800px))
const b = e.buf
const (; frames, typed, key) = drive(w)
frames()

const ROW = findfirst(startswith("Answer"), split(TEXT, '\n'))

"Put the text back as it was, with the caret at the end of the last row"
fresh!() = begin
  b.lines = String.(split(TEXT, '\n'))
  b.version = (K.stamp[] += 1)
  b.reading = false
  K.focus(e)
  b.caret = b.anchor = (ROW, length(b.lines[ROW]))
  frames()
end
"The names in the list that shows, or nothing when no list shows"
names() = (found = K.suggestion(e); found === nothing ? nothing : found[3])

@testset "after a dot, the list shows the parts of the value" begin
  fresh!()
  typed("house.")
  @test names() == ["area", "rooms", "heated_area"]
  @test !isempty(K.suggestbox(e))
  typed("r")
  @test names() == ["rooms"]
  typed("ooms.")
  @test names() == ["living", "kitchen"]
  # A part's part is a value too
  typed("living.he")
  @test names() == ["heating"]
end

@testset "the names of rows don't show after a dot" begin
  fresh!()
  typed("house.rooms.living.heat")
  @test names() == ["heating"]
  # A whole part is typed, so there's no list, and Heating and Heated stay out of it
  typed("ing")
  @test names() === nothing
  fresh!()
  typed("house.zzz")
  @test names() === nothing
end

@testset "a part fits when one of its words starts with what's typed" begin
  fresh!()
  typed("house.are")
  @test names() == ["area", "heated_area"]
end

@testset "a row's name can have spaces" begin
  fresh!()
  typed("2 * big shed.")
  @test names() == ["wide", "long"]
end

@testset "no list when the value isn't known" begin
  for text in ("broken.", "unknown.", "2.", "\"house.", "house.area.")
    fresh!()
    typed(text)
    @test names() === nothing
  end
end

@testset "Return types the rest of the part" begin
  fresh!()
  typed("house.rooms.liv")
  before = b.lines[ROW]
  key(Keys.enter)
  @test b.lines[ROW] == before * "ing"
  @test endswith(b.lines[ROW], "house.rooms.living")
  @test b.caret == (ROW, length(b.lines[ROW]))
end

@testset "names of rows still show where there's no dot" begin
  fresh!()
  typed("hea")
  @test "Heating" in names() && "Heated" in names()
end

@testset "the list shows only after you type, not when the caret moves" begin
  fresh!()
  typed("2 * hea")
  @test "Heating" in names()
  col = b.caret[2]
  # ← and then → back to the same place
  key(Keys.left); key(Keys.right)
  @test b.caret == (ROW, col)
  @test names() === nothing && isempty(K.suggestbox(e))
  # A selection that comes back to the same place
  typed("t")
  @test "Heating" in names()
  key(Keys.left, Keys.shft); key(Keys.right, Keys.shft)
  @test b.caret == b.anchor == (ROW, col + 1)
  @test names() === nothing
  # ↑ and ↓ move the caret, as no list takes them
  key(Keys.up)
  @test b.caret[1] == ROW - 1 && names() === nothing
  key(Keys.down)
  @test b.caret[1] == ROW && names() === nothing
  # After a dot too
  fresh!()
  typed("house.")
  @test names() !== nothing
  key(Keys.left); key(Keys.right)
  @test names() === nothing
  # A character typed where the caret came to shows the list again
  typed("r")
  @test names() == ["rooms"]
end

@testset "no list while the unit after in is typed" begin
  fresh!()
  K.edit!(b, (ROW, 0), (ROW, 0), "Mass in stock = 5kg\nMetres = 3m\nLong side = 4m\n")
  text, row = copy(b.lines), ROW + 3
  ask(words) = begin
    b.lines = copy(text)
    b.version = (K.stamp[] += 1)
    b.reading = false
    K.focus(e)
    b.caret = b.anchor = (row, length(b.lines[row]))
    frames()
    typed(words)
    names()
  end
  for words in ("long side in m", "long side in mm", "(long side) in m", "mass in stock / long side in kg/m", "2 * (long side in m")
    @test (words, ask(words)) == (words, nothing)
  end
  # Return makes a new row, and the m stays
  ask("long side in m")
  key(Keys.enter)
  @test endswith(b.lines[row], "long side in m") && b.caret[1] == row + 1
  # A name is offered before the in, and after the part that the in is for
  @test "Metres" in ask("m")
  @test "Metres" in ask("min(long side in mm, m")
  # ... and a name that has the word in it, as it's typed
  @test ask("mass in s") == ["Mass in stock"]
  @test "Metres" in ask("mass in stock + m")
  @test "Metres" in ask("mass in stock / m")
end

@testset "with several carets, Return types the name at each" begin
  fresh!()
  K.edit!(b, (ROW, length(b.lines[ROW])), (ROW, length(b.lines[ROW])), "\nOther =\nThird = x")
  rows = [ROW, ROW + 1, ROW + 2]
  ends(r) = (r, length(b.lines[r]))
  b.caret = b.anchor = ends(rows[1])
  b.others = [(ends(r), ends(r)) for r in rows[2:end]]
  K.keep_others!(b)
  frames()
  typed("big")
  @test names() == ["Big shed"]
  key(Keys.enter)
  @test b.lines[rows] == ["Answer =Big shed", "Other =Big shed", "Third = xbig"]   # the big of xbig ends a longer word
  @test length(K.others(b)) == 2   # the carets stay
  key(Keys.z, Keys.cmd)
  @test b.lines[rows] == ["Answer =big", "Other =big", "Third = xbig"]   # one ⌘Z takes back each name
  # After a dot, each caret gets the part
  typed(" + house.rooms.liv")
  key(Keys.enter)
  @test all(r -> endswith(b.lines[r], "house.rooms.living"), rows)
end
