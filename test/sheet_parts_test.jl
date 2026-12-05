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
