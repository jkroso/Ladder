# Tests for code that's indented by four spaces or a tab, with no ``` lines: which
# lines are code in markdown.jl, how the page draws them, what the keys do in
# them, and how a page that has them is exported. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/indented_code_test.jl`. The windows aren't on the screen.

@use Test: @test, @testset
@use "../markdown" => MD
@use "../markdown" Kind classify indented_code opens_indented closes_indented
@use "../typst/markup" markup
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window Keys Typed ontype
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

"The numbers of the lines of `text` that are code because they're indented"
code(text) = findall(indented_code, classify(split(text, '\n')))

@testset "which lines are code" begin
  @test code("Text\n\n    a\n    b\n\nMore") == [3, 4]
  @test code("Text\n\n\ta\n  \tb") == [3, 4]
  @test code("    a") == [1] && code("# Head\n    a") == [2] && code("```\nx\n```\n    a") == [4]
  # Three spaces are too few, and a line straight under text is more of the text
  @test isempty(code("Text\n\n   a")) && isempty(code("Text\n    a\n    b"))
  # Nothing in code is markup, whatever it looks like
  @test code("Run:\n\n    # a comment\n    - x\n    ```\n    %% y\n    \$\$\n\nText") == 3:7
  # An empty line between two lines of code is code, and one after the last isn't
  @test code("    a\n\n\n    b\n\nText") == 1:4
end

@testset "the first and the last line, and the indent" begin
  ks = classify(["Text", "", "    a", "", "      b", "", "Text"])
  @test findall(opens_indented, ks) == [3] && findall(closes_indented, ks) == [5]
  @test [ks[i].prefix for i in 3:5] == [4, 0, 4]
  @test all(k -> k.lang == "", ks[3:5]) && ks[6].kind == Kind.blank
end

@testset "a line in an item of a list is more of the item" begin
  @test isempty(code("- a\n\n    more\n\n    - b\n\n        more of b"))
  @test isempty(code("1. a\n\n    more\n\n10. b\n\n       more"))
  # Four spaces further in than the item's text is code
  @test code("- a\n\n      code") == [3] && code("1. a\n\n       code\n\n   more") == [3]
  # A list ends at a line that's at the left edge, under an empty one
  @test code("- a\n\nText\n\n    code") == [5] && isempty(code("- a\nmore\n\n    more"))
  @test isempty(code("Text[^1]\n\n[^1]: A note.\n\n    More of the note."))
end

@testset "a line in HTML that goes on over empty lines isn't code" begin
  @test isempty(code("<pre>\na\n\n    b\n</pre>")) && isempty(code("<!-- a\n\n    b\n-->"))
  @test code("<pre>\na\n</pre>\n\n    b") == [5]
end

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")

window(text; name="page.md", plain=false) = begin
  path = joinpath(dir, name)
  write(path, text)
  e = K.build_editor(path)
  w = Window(e, size=(900px, 700px))
  frame(w); frame(w)
  K.focus(e)
  plain && (K.plain!(e, true); frame(w))
  e, w
end
const (; click, key) = drive()
type(e, w, text) = (foreach(c -> ontype(e, Typed(c, w)), text); frame(w))
caret!(e, w, line, col=0) = (e.buf.caret = e.buf.anchor = (line, col); K.touch!(e); frame(w))
select!(e, w, lo, hi) = (e.buf.anchor = lo; e.buf.caret = hi; K.touch!(e); frame(w))
content(e, i) = K.item(e, i).content
drawn(e, i) = join(seg.text for vl in content(e, i).lines for seg in vl.segs)

const PAGE = "Run these:\n\n    tsci check index.tsx\n      tsci build\n\n    ls\n\nDone."

@testset "it's drawn as code, without its indent" begin
  e, w = window(PAGE)
  fenced, _ = window("Run these:\n\n```\ntsci check index.tsx\n```", name="fenced.md")
  mine, theirs = first(content(e, 3).lines).segs[1], first(content(fenced, 4).lines).segs[1]
  @test drawn(e, 3) == "tsci check index.tsx" && drawn(e, 4) == "  tsci build" && drawn(e, 6) == "ls"
  @test (mine.face.family, mine.face.size, mine.x) == (theirs.face.family, theirs.face.size, theirs.x)
  @test mine.face.family != first(content(e, 1).lines).segs[1].face.family
  # The block has the room at its top and bottom that the hidden ``` lines leave
  @test content(e, 3).above == K.tall(content(fenced, 3)) == content(e, 6).below
  @test content(e, 3).below == content(e, 4).above == content(e, 6).above == 0px
  @test K.codeblock(e.buf, 4) == (3, 6) && K.code_span(e.buf, 4) == (3, 6)
end

@testset "as plain text, the indent shows while the caret is in the block" begin
  e, w = window(PAGE, name="plain.md", plain=true)
  caret!(e, w, 1)
  @test drawn(e, 3) == "tsci check index.tsx"
  caret!(e, w, 4, 6)
  @test drawn(e, 3) == "    tsci check index.tsx" && drawn(e, 6) == "    ls"
  caret!(e, w, 8)
  @test drawn(e, 3) == "tsci check index.tsx" && drawn(e, 6) == "ls"
end

@testset "the caret stays out of the indent" begin
  e, w = window(PAGE, name="caret.md")
  caret!(e, w, 3, 0)
  @test e.buf.caret == (3, 4)
  key(w, Keys.left)
  @test e.buf.caret[1] == 2
  key(w, Keys.right)
  @test e.buf.caret == (3, 4)
end

@testset "typing, Return and backspace keep the block as code" begin
  e, w = window(PAGE, name="typing.md")
  b = e.buf
  caret!(e, w, 3, 24)
  key(w, Keys.enter); type(e, w, "x")
  @test b.lines[3:4] == ["    tsci check index.tsx", "    x"] && b.caret == (4, 5)
  key(w, Keys.backspace); key(w, Keys.backspace)
  @test b.lines[3:4] == ["    tsci check index.tsx", "      tsci build"] && b.caret == (3, 24)
  # An empty line in the block has no spaces. What's typed there is code too.
  caret!(e, w, 5); type(e, w, "y")
  @test b.lines[5] == "    y" && b.caret == (5, 5) && indented_code(K.kinds(b)[5])
  key(w, Keys.backspace)
  caret!(e, w, 6, 4); key(w, Keys.backspace)
  @test b.lines[5:6] == ["    ls", ""] && b.caret == (5, 4)
  # Text that's deleted over two lines leaves one line of code
  select!(e, w, (3, 8), (4, 11)); key(w, Keys.backspace)
  @test b.lines[3:4] == ["    tscibuild", "    ls"]
end

@testset "backspace takes the caret out of the block at its end, and makes text of it at its start" begin
  e, w = window("Run:\n\n    a\n    b", name="leave.md")
  b = e.buf
  caret!(e, w, 4, 5); key(w, Keys.enter); key(w, Keys.backspace)
  @test b.lines[3:5] == ["    a", "    b", ""] && b.caret == (5, 0) && K.kinds(b)[5].kind == Kind.blank
  caret!(e, w, 3, 4); key(w, Keys.backspace)
  @test b.lines[3:4] == ["a", "b"] && b.caret == (3, 0)
end

@testset "code that's copied has no indent, and code that's pasted gets it" begin
  e, w = window(PAGE, name="copy.md")
  b = e.buf
  @test K.copied_text(b, (3, 4), (4, 16)) == "tsci check index.tsx\n  tsci build"
  @test K.copied_text(b, (1, 0), (3, 8)) == "Run these:\n\n    tsci"   # more than the code is copied as it's written
  caret!(e, w, 6, 6)
  @test K.pasted_code(b, "\none\n\n  two") == "\n    one\n\n      two"
  caret!(e, w, 8, 5)
  @test K.pasted_code(b, "\none") == "\none"
end

@testset "moving lines in and out keeps them code" begin
  e, w = window(PAGE, name="shift.md")
  b = e.buf
  select!(e, w, (3, 4), (4, 10))
  K.indent_lines!(e, true); frame(w)
  @test b.lines[3:4] == ["    tsci check index.tsx", "    tsci build"]
  K.indent_lines!(e, false); frame(w)
  @test all(i -> startswith(b.lines[i], "    " * K.code_step(e) * "tsci"), 3:4)
end

@testset "a selection that grows takes the code and no more" begin
  e, w = window(PAGE, name="grow.md")
  spans = K.grown_spans(e.buf, 3, 10)
  @test spans[1] == ((3, 4), (3, 24)) && spans[2] == ((3, 4), (6, 6))
end

@testset "an email's lines are text" begin
  mail = joinpath(dir, "mail.eml")
  write(mail, "From: a@example.com\r\nTo: b@example.com\r\nSubject: Hi\r\nContent-Type: text/plain\r\n\r\nHello,\r\n\r\n    See you soon.\r\n")
  b = K.build_editor(mail).buf
  @test "    See you soon." in b.lines && !any(indented_code, K.kinds(b))
end

@testset "HTML and Typst show it as code" begin
  lines = split("Run:\n\n    a <b>\n\n      c\n\nDone", '\n')
  @test occursin("<pre><code>a &lt;b&gt;\n\n  c</code></pre>", K.html(lines))
  @test occursin("#raw(block: true, \"a <b>\\n\\n  c\")", markup(MD, lines).code)
end
