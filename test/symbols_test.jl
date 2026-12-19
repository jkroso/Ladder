# Tests for typing a character by its name, as in Julia's REPL: \pi then Tab
# or Return types π. See page/symbols.jl, and `symbols_offered` in
# blocks/sheet_view.jl. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/symbols_test.jl`. They type and
# press keys in a window that isn't on the screen.

@use Test: @test, @testset
@use "../main" => K
K.RUN_WAIT[] = Inf
@use "../page/symbols" symbol_start symbols_for SYMBOLS_SHOWN
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

@testset "the names are Julia's" begin
  @test first(symbols_for("\\pi")) == ("\\pi" => "π")
  @test "⋔" in last.(symbols_for("\\pi"))   # \pitchfork starts with \pi too
  @test first(symbols_for("\\degree")) == ("\\degree" => "°")
  @test first(symbols_for("\\pm")) == ("\\pm" => "±")
  @test first(symbols_for("\\:smile:")) == ("\\:smile:" => "😄")
  # A run of small digits has no name of its own
  @test symbols_for("\\_12") == ["\\_12" => "₁₂"]
  @test first(symbols_for("\\^23")) == ("\\^23" => "²³")
  @test first(symbols_for("\\_1")) == ("\\_1" => "₁")
  # Two names of one character show once
  @test count(==("≠"), last.(symbols_for("\\ne"))) == 1
  # The shorter names come first, and the list has a limit
  @test first(symbols_for("\\al"), 2) == ["\\aleph" => "ℵ", "\\alpha" => "α"]
  @test length(symbols_for("\\a")) == SYMBOLS_SHOWN
  # After \? any part of a name fits
  @test all(p -> occursin("arrow", first(p)), symbols_for("\\?arrow"))
  @test !isempty(symbols_for("\\?arrow"))
  # Names are in upper and lower case, as in Julia
  @test first(symbols_for("\\Gamma")) == ("\\Gamma" => "Γ")
  @test isempty(symbols_for("\\nothingiscalledthis"))
end

@testset "where a name starts" begin
  start(text; lo=0, prose=false) = symbol_start(collect(text), lo, length(text); prose)
  @test start("x = \\pi") == 4
  @test start("x\\_1") == 1
  @test start("\\pi") == 0
  # A \ alone, a space after the \, and a \ after a \ start no name
  @test start("x = \\") === nothing
  @test start("x = \\pi r") === nothing
  @test start("\"a\\\\b") === nothing
  @test start("x = pi") === nothing
  # A quote mark ends the name, as in Julia's REPL
  @test start("\"\\n\"") === nothing
  # In the words of a page, the two \ that Ladder writes before a : are one
  @test start("Hi \\\\:smile"; prose=true) == 3
  @test start("Hi \\\\:smile") === nothing
  @test start("Hi \\\\pi"; prose=true) === nothing
  # In a cell, the name starts in the cell
  @test start("a\\pi"; lo=1) == 1
  @test start("\\pi"; lo=1) === nothing
end

const dir = mktempdir()
const page = joinpath(dir, "ship.md")
const TEXT = """
# A ship

The roof tilts

```sheet
Cable size = 12mm
Pitch = 2
Area =
```

```julia
x = 1
```

```math
a
```
"""
write(page, TEXT)

const e = K.build_editor(page)
const w = Window(e, size=(1000px, 800px))
const b = e.buf
const (; frames, typed, key) = drive(w)
frames()

const LINES = split(TEXT, '\n')
const WORDS = findfirst(startswith("The roof"), LINES)
const AREA = findfirst(startswith("Area"), LINES)
const CODE = findfirst(==("x = 1"), LINES)
const MATHS = findfirst(==("a"), LINES)

"Put the text back as it was, with the caret at the end of line `i`"
fresh!(i) = begin
  b.lines = String.(LINES)
  b.version = (K.stamp[] += 1)
  b.reading = false
  K.focus(e)
  b.caret = b.anchor = (i, length(b.lines[i]))
  frames()
end
"The characters in the list that shows, or nothing when no list shows"
listed() = (found = K.suggestion(e); found === nothing ? nothing : found[3])

@testset "in a sheet, Tab types the character in place of its name" begin
  fresh!(AREA)
  typed(" \\pi")
  @test first(listed()) == "π"
  @test !isempty(K.suggestbox(e))
  # The names of the sheet's rows aren't in the list, though "pi" starts one
  @test !("Pitch" in listed())
  key(Keys.tab)
  @test b.lines[AREA] == "Area = π"
  @test b.caret == (AREA, length("Area = π"))
  @test listed() === nothing
  # ⌘Z gives the name back
  key(Keys.z, Keys.cmd)
  @test b.lines[AREA] == "Area = \\pi"
end

@testset "in a sheet, ↓ and Return choose another" begin
  fresh!(AREA)
  typed(" \\pi")
  key(Keys.down)
  chosen = listed()[2]
  key(Keys.enter)
  @test b.lines[AREA] == "Area = " * chosen
end

@testset "a row's name can have a character by its name" begin
  fresh!(AREA)
  b.caret = b.anchor = (AREA, length("Area"))
  frames()
  typed(" \\rho")
  @test first(listed()) == "ρ"
  @test !isempty(K.suggestbox(e))
  key(Keys.tab)
  @test b.lines[AREA] == "Area ρ ="
end

@testset "esc hides the list, and a space ends the name" begin
  fresh!(AREA)
  typed(" \\deg")
  @test listed() !== nothing
  key(Keys.escape)
  @test listed() === nothing
  fresh!(AREA)
  typed(" \\pi r")
  @test listed() === nothing
  # A name that nothing starts with shows no list, and no names of rows
  fresh!(AREA)
  typed(" \\cabl")
  @test listed() === nothing
end

@testset "in Julia code, after a letter too" begin
  fresh!(CODE)
  typed(" + x\\_1")
  @test first(listed()) == "₁"
  @test !isempty(K.suggestbox(e))
  key(Keys.tab)
  @test b.lines[CODE] == "x = 1 + x₁"
  fresh!(CODE)
  typed(" + \\alpha")
  key(Keys.enter)
  @test b.lines[CODE] == "x = 1 + α"
end

@testset "in the words of a page" begin
  fresh!(WORDS)
  typed(" 20\\degree")
  @test first(listed()) == "°"
  @test !isempty(K.suggestbox(e))
  key(Keys.tab)
  @test b.lines[WORDS] == "The roof tilts 20°"
  # Ladder writes \\: for the \: that you type, and both go
  fresh!(WORDS)
  typed(" \\:smile:")
  @test first(listed()) == "😄"
  key(Keys.tab)
  @test b.lines[WORDS] == "The roof tilts 😄"
  # No ]] comes after it, as it would after the name of a page
  @test !occursin("]]", b.lines[WORDS])
end

@testset "a formula's own \\ names have no list" begin
  fresh!(MATHS)
  typed(" + \\alpha")
  @test listed() === nothing
end
