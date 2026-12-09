# Tests for a sum in a line of text that went wrong (faces.jl, "a sum that went
# wrong"): it shows a mark in the place of Julia's words, and a click on the
# mark shows the words in a card. Run them with
# `julia -O0 --project=. test/sum_error_test.jl`. They click in a window that
# isn't on the screen. LADDER_SHOTS=dir saves pictures.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

const dir = mktempdir()
const page = joinpath(dir, "pump.md")
write(page, """
# Pump

The motor draws !`pump_current`, and its wires are !`2 + 2` mm². Its switch is !`error("first line\\nsecond line")`.

The end.
""")

const e = K.build_editor(page)
const w = Window(e, size=(1000px, 700px))
const (; frames, at, press, release, click, key, shot) = drive(w, pressed=1)
frames(4)
const line = findfirst(l -> startswith(l, "The motor"), e.buf.lines)

"The segments of the line that the page lays out for `line`"
segs() = [seg for vl in K.item(e, line).content.lines for seg in vl.segs]
"The marks of the sums that went wrong, in the order of the line"
marks() = [seg.node.node for seg in segs() if seg.node !== nothing && seg.node.node isa K.SumError]
card_shows() = any(p -> p.key == K.SUM_ERROR, popups(w))
tip_shows() = any(p -> p.key == :tooltip, popups(w))
"All the words of the card that shows, in the order that it shows them"
card_words() = begin
  p = popups(w)[findfirst(p -> p.key == K.SUM_ERROR, popups(w))]
  out = String[]
  walk(n) = (n isa Text && push!(out, n.content); foreach(walk, children(n)))
  walk(p.content.content)
  join(out, "\n")
end
children(n) = (out = []; c = n isa GeometricUI || n isa SemanticUI ? n.firstchild : nothing; while c !== nothing; push!(out, c); c = c.nextsibling end; out)

@testset "a sum that went wrong is a mark" begin
  ms = marks()
  @test length(ms) == 2
  @test [m.code for m in ms] == ["pump_current", "error(\"first line\\nsecond line\")"]
  # None of Julia's words are in the line, and the line is one line on screen
  @test !any(seg -> occursin("UndefVarError", seg.text) || occursin("not defined", seg.text), segs())
  @test length(K.item(e, line).content.lines) == 1
  # A mark is about as wide as a letter
  @test all(seg -> seg.w < 30px, (seg for seg in segs() if seg.node !== nothing))
  # A sum that worked shows its value, as it did
  @test any(seg -> seg.text == "4", segs())
  # What the sum came to keeps all of Julia's words, with each line
  @test K.made(e, "pump_current", 1)[2] && startswith(K.made(e, "pump_current", 1)[1], "UndefVarError: `pump_current` not defined in ")
  @test occursin("second line", K.made(e, "error(\"first line\\nsecond line\")", 1)[1])
  shot("sum-error-marks")
end

@testset "the mouse over a mark says what it is" begin
  at(marks()[1])
  @test tip_shows()
  @test !card_shows()
end

@testset "a click on a mark shows all of what went wrong" begin
  click(marks()[1])
  @test card_shows() && !tip_shows()
  words = card_words()
  @test startswith(words, "pump_current\n")
  # The page's module is called by the name of its file
  @test occursin("UndefVarError: `pump_current` not defined in `pump.md`", words)
  @test !occursin("⭒", words) && !occursin("Main.var", words)
  # The card stays while the window draws
  frames(4)
  @test card_shows()
  shot("sum-error-card")
  # Escape closes it
  key(Keys.escape)
  @test !card_shows()
end

@testset "a card shows each line of what went wrong" begin
  click(marks()[2])
  @test card_shows()
  @test occursin("first line\nsecond line", card_words())
  # A click on the page's text closes it
  click((60, 650))
  @test !card_shows()
end

@testset "a click with ⌥ held puts the caret in the sum's code" begin
  click(marks()[1], Keys.opt)
  @test !card_shows()
  @test e.buf.caret[1] == line
  c = findfirst("pump_current", e.buf.lines[line])
  @test length(e.buf.lines[line], 1, first(c)) - 1 <= e.buf.caret[2] <= length(e.buf.lines[line], 1, last(c))
end

@testset "a page's module is called by its file's name" begin
  @test K.readable_failure("UndefVarError: `x` not defined in `Main.var\"⭒~/notes/pump.md\"`") == "UndefVarError: `x` not defined in `pump.md`"
  @test K.readable_failure("no method matching f(::Int)\nThe function `f` exists in var\"⭒~/a b/c.md\".") == "no method matching f(::Int)\nThe function `f` exists in c.md."
  @test K.readable_failure("plain words") == "plain words"
end
