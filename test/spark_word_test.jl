# Tests for spark_view.jl: a sparkline in a line of text, made by inline code. Run them
# with `KIP_FROZEN=1 julia -O0 --project=. test/spark_word_test.jl`. Set `LADDER_SHOTS`
# to a folder, and they save a picture of the line there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive middle
K.RUN_WAIT[] = Inf   # the code runs in a thread of its own, and each result is there when the frame needs it

const dir = mktempdir()
const page = joinpath(dir, "week.md")
write(page, """
# A week

| Day | Signups | Refunds |
|---|---|---|
| Mon | 12 | 3 |
| Tue | 18 | 1 |
| Wed | 15 | 4 |
| Thu | 22 | 2 |
| Fri | 30 | 2 |
| Sat | 27 | 5 |
| Sun | 34 | 1 |

Signups rose all week !`sparkline("Signups")` to 34, and refunds !`sparkline(3, 1, 4, 2, 2, 5, 1)` stayed low.

A column that isn't there !`sparkline("Visits")` draws a dash.
""")

const e = K.build_editor(page)
const w = Window(e, size=(1000px, 700px))
const (; frames, at, shot) = drive(w)
frames(3)
"The sparkline that the inline code `code` made"
word(code) = (s = e.nodes[(:inline, page, code, 1)]; s isa K.Shown ? s.value : s)

@testset "a sparkline in a line of text draws a column of the table" begin
  s = word("sparkline(\"Signups\")")
  @test s isa K.SparkWord && s.of.column == "Signups"
  values, labels = K.spark_numbers(s)
  @test values == [12, 18, 15, 22, 30, 27, 34] && labels == ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
  # It's as tall as the text's capitals, and sits in the line among the words
  r = rect(s)
  @test r !== nothing && K.num(r.height) == round(0.8 * 17) && K.num(r.width) == round(4.5 * 17)
  own = word("sparkline(3, 1, 4, 2, 2, 5, 1)")
  @test own isa K.SparkWord && K.spark_numbers(own)[1] == [3, 1, 4, 2, 2, 5, 1]
  @test rect(own).top == r.top
  @test isempty(K.spark_numbers(word("sparkline(\"Visits\")"))[1])
  shot("spark words.png")
end

@testset "the mouse on it says the number under it" begin
  s = word("sparkline(\"Signups\")")
  r = rect(s)
  at((K.num(r.left) + K.num(r.width) - 3, K.num(r.top) + K.num(r.height) / 2))
  @test s.at == 7
  at((K.num(r.left) + 2, K.num(r.top) + K.num(r.height) / 2))
  @test s.at == 1
  shot("spark word hover.png")
end

@testset "it follows the table" begin
  i = findfirst(==("| Sun | 34 | 1 |"), e.buf.lines)
  K.edit!(e.buf, (i, 8), (i, 10), "40")
  e.buf.caret = e.buf.anchor = (1, 0)
  frames()
  @test K.spark_numbers(word("sparkline(\"Signups\")"))[1][end] == 40
end
