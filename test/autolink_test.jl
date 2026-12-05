# Tests for autolinks, an address between < and > like <https://julialang.org>,
# as markdown.jl reads them and as `html` writes them. A Readme of GitHub has
# many of them. Run them with `julia -O0 --project=. test/autolink_test.jl`.

@use Test: @test, @testset
@use "../markdown" spans
@use "../html" html

"The spans of `text` as (text, markup, link)"
parts(text) = [(s.text, s.markup, s.link) for s in spans(text)]

@testset "markdown.jl reads an autolink" begin
  @test parts("See <https://julialang.org> now") ==
    [("See ", false, ""), ("<", true, ""), ("https://julialang.org", false, "https://julialang.org"), (">", true, ""), (" now", false, "")]
  # An email address links to mailto: it
  @test parts("<me@example.com>")[2] == ("me@example.com", false, "mailto:me@example.com")
  # Any scheme of two letters or more
  @test parts("<ftp://x.org/a>")[2][3] == "ftp://x.org/a"
  # In bold it's bold
  @test all(s -> s.bold, filter(s -> !isempty(s.link), spans("**<https://a.org>**")))
  # These aren't autolinks
  for text in ("a < b > c", "<b>", "<br/>", "<a:b>", "<https://a b>", "<>", "x <- y", "<img src=\"x.png\">", "<https://a.org")
    @test all(s -> isempty(s.link), spans(text))
  end
  # In code it's code
  @test all(s -> isempty(s.link), spans("`<https://a.org>`"))
  # The columns of the spans add up to the line
  @test join(s.text for s in spans("A <https://a.org>.")) == "A <https://a.org>."
end

@testset "html writes an autolink" begin
  out = html(["See <https://julialang.org>."])
  @test occursin("<a href=\"https://julialang.org\">https://julialang.org</a>", out)
end
