# Tests for the address of a Markdown link, as markdown.jl reads it: between
# < and >, with spaces and brackets, or without them, with brackets that pair
# up. A file's name can have brackets, like "Board (no camera).tsx", and the
# link to it must still read as one link. Run them with
# `julia -O0 --project=. test/link_address_test.jl`. They draw no window.

@use Test: @test, @testset
@use "../markdown" spans PICTURE_ADDRESS
@use "../html" html PICTURE LINK_END

"The spans of `text` as (text, markup, link)"
parts(text) = [(s.text, s.markup, s.link) for s in spans(text)]

"The links of `text`, each once"
links(text) = unique(s.link for s in spans(text) if !isempty(s.link))

@testset "an address between < and > can hold spaces and brackets" begin
  line = "[Board](<../LED Downlight (no camera).circuit.tsx>)"
  @test parts(line) == [("[", true, ""), ("Board", false, "../LED Downlight (no camera).circuit.tsx"),
                        ("](<../LED Downlight (no camera).circuit.tsx>)", true, "")]
  # The text after the link is text
  @test parts("[a](<b (c).md>) and more")[end] == (" and more", false, "")
  # A title can follow the >
  @test links("[a](<b c.md> \"The title\")") == ["b c.md"]
  @test links("[a](<b c.md> 'The title')") == ["b c.md"]
  @test links("[a](<b c.md> (The title))") == ["b c.md"]
  # Something else after the > isn't a link
  @test isempty(links("[a](<b>c)"))
  @test isempty(links("[a](<b (c).md)"))
end

@testset "an address without < and > can hold brackets that pair up" begin
  @test links("[Board](Board_(old).tsx) after") == ["Board_(old).tsx"]
  @test links("[a](x(1)(2).md)") == ["x(1)(2).md"]
  # A bracket after a \ is only that bracket
  @test links("[a](x\\(1.md)") == ["x(1.md"]
  # The link ends at the bracket that pairs with its (
  @test parts("(see [this](a.md))") == [("(see ", false, ""), ("[", true, ""), ("this", false, "a.md"), ("](a.md)", true, ""), (")", false, "")]
  # A bracket that doesn't pair up leaves no link
  @test isempty(links("[a](x(1.md"))
  # Spaces are part of the address, as Ladder's pages have always had them
  @test links("[plan](My Plan.md)") == ["My Plan.md"]
  # A title in quotes isn't part of it
  @test links("[h](f.md#top \"Title\") x") == ["f.md#top"]
  @test links("[h](My Plan.md 'Title')") == ["My Plan.md"]
end

@testset "the words of a link can hold brackets that pair up" begin
  @test parts("[see [1]](notes.md)")[2] == ("see [1]", false, "notes.md")
  # A ] that a ( doesn't follow ends no link, so this is one link, [b](c)
  @test parts("[a] and [b](c)") == [("[a] and ", false, ""), ("[", true, ""), ("b", false, "c"), ("](c)", true, "")]
  @test links("Tick [x] then see [doc](d.md).") == ["d.md"]
  # A ] in code doesn't end the words
  @test links("[`a]b`](x.md)") == ["x.md"]
  # The columns of the spans add up to the line
  line = "A [b [c]](<d (e).md>) and [f](g(h).md)."
  @test join(s.text for s in spans(line)) == line
end

@testset "a picture's address follows the same rules" begin
  m = match(PICTURE, "![plan](plan (old).png)")
  @test m !== nothing && m[2] == "plan (old).png"
  @test match(PICTURE, "![plan](<plan (old).png>)")[2] == "plan (old).png"
  @test match(PICTURE, "![plan](../images/air transport.png \"Air\")")[2] == "../images/air transport.png"
  # A picture's address with a bracket that doesn't pair up ends where it always did
  @test match(PICTURE, "![a](b.png) (c)")[2] == "b.png"
  # The link round a picture can be between < and >
  @test match(LINK_END, "](<My Plan.md>)")[1] == "My Plan.md"
  @test match(LINK_END, "](https://ci.example.com)")[1] == "https://ci.example.com"
end

@testset "the HTML of a link with spaces and brackets" begin
  out = html(["[Board](<../LED Downlight (no camera).circuit.tsx>)"])
  @test occursin("<a href=\"../LED%20Downlight%20(no%20camera).circuit.tsx\">Board</a>", out)
end
