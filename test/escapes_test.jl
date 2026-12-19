# Tests for a \ in a line of text, as markdown.jl reads it. As in CommonMark, a
# \ before one of ASCII's marks makes the mark plain, and the \ doesn't show. A
# \ before anything else, like a letter or a curly quote, is a \. A mark with a
# \ before it never closes bold or slanted words. Run them with
# `julia -O0 --project=. test/escapes_test.jl`. They draw no window.

@use Test: @test, @testset
@use "../markdown" spans escapable

"The text of `text` that shows: each span but its markup"
shown(text) = join(s.text for s in spans(text) if !s.markup)
"The markup of `text`, span by span"
marks(text) = [s.text for s in spans(text) if s.markup]

@testset "a \\ before each of ASCII's marks makes it plain" begin
  all_marks = "!\"#\$%&'()*+,-./:;<=>?@[\\]^_`{|}~"
  @test all(escapable, all_marks) && length(all_marks) == 32
  for c in all_marks
    @test shown("a \\$(c) b") == "a $(c) b"
    @test marks("a \\$(c) b") == ["\\"]
  end
end

@testset "a \\ before anything else shows" begin
  for c in ('a', '7', ' ', '“', '—', '€', 'é')
    @test !escapable(c)
    @test shown("a \\$(c)b") == "a \\$(c)b" && isempty(marks("a \\$(c)b"))
  end
  # A \ at the end of the text shows
  @test shown("a \\") == "a \\"
end

@testset "a mark with a \\ before it starts nothing" begin
  # These marks used to start a run with a \ before them
  @test !any(s -> s.strike, spans("\\~~not struck~~"))
  @test shown("\\~~not struck~~") == "~~not struck~~"
  @test !any(s -> s.code, spans("\\`not code`"))
  @test shown("\\`not code`") == "`not code`"
  @test !any(s -> s.math, spans("\\\$x\$ and more"))
  @test shown("\\\$x\$ and more") == "\$x\$ and more"
  @test shown("a \\| b") == "a | b"
  @test !any(s -> s.highlit, spans("\\==not lit=="))
  # A \ before a \ shows one \, and what comes after it reads as ever
  @test shown("\\\\*slanted*") == "\\slanted" && any(s -> s.italic, spans("\\\\*slanted*"))
end

@testset "a mark with a \\ before it closes nothing" begin
  ss = spans("*a \\* b*")
  @test join(s.text for s in ss if s.italic && !s.markup) == "a * b"
  @test count(s -> s.markup && s.text == "*", ss) == 2
  ss = spans("**bold \\** still**")
  @test join(s.text for s in ss if s.bold && !s.markup) == "bold ** still"
  @test join(s.text for s in spans("~~a \\~~ b~~") if s.strike && !s.markup) == "a ~~ b"
  # Two \ before a mark are one \ that shows, so the mark closes
  ss = spans("*a \\\\*")
  @test join(s.text for s in ss if s.italic && !s.markup) == "a \\"
end
