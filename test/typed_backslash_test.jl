# Tests for a \ that's typed in a line of text. As rich text, each \ that you
# type shows: before a mark that means nothing, like @, a second \ goes before
# it in the file, and Markdown reads the two as one \. A \ before a mark like *
# still hides and makes the mark plain. As plain text, a \ before a mark shows
# while the caret is just after the mark. The words that you type to an agent
# go as you typed them. See `as_typed` and `marked_runs` in rich.jl. Run them
# with `KIP_FROZEN=1 julia -O0 --project=. test/typed_backslash_test.jl`. They
# use windows that aren't on the screen, and no agent runs.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window Keys Typed ontype
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

const dir = realpath(mktempdir())
K.SETTINGS_FILE[] = joinpath(dir, "settings")

"A window that isn't on the screen, on a file with `text` in it, written as rich text or with `plain` as plain text"
window(text; plain=false, name="page.md") = begin
  path = joinpath(dir, name)
  write(path, text)
  e = K.build_editor(path)
  w = Window(e, size=(900px, 700px))
  frame(w); frame(w)
  K.focus(e)
  K.plain!(e, plain)
  frame(w); frame(w)
  e, w
end

const (; key, frames) = drive()
type(e, w, text) = (foreach(c -> ontype(e, Typed(c, w)), text); frame(w); frame(w))
caret!(e, w, line, col=0) = (e.buf.caret = e.buf.anchor = (line, col); K.touch!(e); frame(w); frame(w))
"The text that line `i` is drawn as"
drawn(e, i) = join(seg.text for vl in K.item(e, i).content.lines for seg in vl.segs)

@testset "as rich text, a \\ that's typed before @ shows" begin
  e, w = window("Words\n")
  @test !e.buf.plain
  caret!(e, w, 1, 5)
  type(e, w, " \\")
  @test e.buf.lines[1] == "Words \\" && drawn(e, 1) == "Words \\"
  # The @ would hide the \ before it, so a second \ goes before that \
  type(e, w, "@use")
  @test e.buf.lines[1] == "Words \\\\@use"
  @test drawn(e, 1) == "Words \\@use"
  @test e.buf.caret == (1, length(e.buf.lines[1]))
  # ⌫ takes the letters, then the @, then the \ that shows, with the \ that's hidden before it
  foreach(_ -> key(w, Keys.backspace), 1:4)
  @test e.buf.lines[1] == "Words \\\\" && drawn(e, 1) == "Words \\"
  key(w, Keys.backspace)
  @test e.buf.lines[1] == "Words "
end

@testset "as rich text, a \\ that's typed before an @ that's there shows" begin
  e, w = window("Send to @team now\n", name="before.md")
  caret!(e, w, 1, 8)
  type(e, w, "\\")
  @test e.buf.lines[1] == "Send to \\\\@team now"
  @test drawn(e, 1) == "Send to \\@team now"
  @test e.buf.caret == (1, 10)
end

@testset "as rich text, each of the \\ that are typed one after another shows" begin
  e, w = window("A\n", name="many.md")
  caret!(e, w, 1, 1)
  type(e, w, " \\\\\\")
  @test drawn(e, 1) == "A \\\\\\"
  type(e, w, "@")
  @test drawn(e, 1) == "A \\\\\\@"
  # Another Markdown app reads the file the same way: each \\ is one \
  @test e.buf.lines[1] == "A \\\\\\\\\\\\@"
end

@testset "as rich text, other marks that mean nothing keep their \\ too" begin
  e, w = window("Q\n", name="quotes.md")
  caret!(e, w, 1, 1)
  type(e, w, " \\\" \\' \\? \\/ \\, \\;")
  @test drawn(e, 1) == "Q \\\" \\' \\? \\/ \\, \\;"
end

@testset "as rich text, a \\ before a mark like * still makes the mark plain" begin
  e, w = window("Stars\n", name="stars.md")
  caret!(e, w, 1, 5)
  type(e, w, " \\*not slanted*")
  @test e.buf.lines[1] == "Stars \\*not slanted*"
  @test drawn(e, 1) == "Stars *not slanted*"
  # So does a \ before ~ or `, as in CommonMark
  type(e, w, " \\~~not struck~~ \\`not code`")
  @test e.buf.lines[1] == "Stars \\*not slanted* \\~~not struck~~ \\`not code`"
  @test drawn(e, 1) == "Stars *not slanted* ~~not struck~~ `not code`"
  # An escaped \ that shows: what's typed after it reads as it always did
  e2, w2 = window("Path \\\\\n", name="escaped.md")
  @test drawn(e2, 1) == "Path \\"
  caret!(e2, w2, 1, 7)
  type(e2, w2, "@")
  @test e2.buf.lines[1] == "Path \\\\@" && drawn(e2, 1) == "Path \\@"
end

@testset "as rich text, a \\ in code or in a wiki link is only a \\" begin
  e, w = window("Run `x` and [[Notes]] here\n", name="code.md")
  caret!(e, w, 1, 6)   # in the code, after x
  type(e, w, "\\@")
  @test e.buf.lines[1] == "Run `x\\@` and [[Notes]] here"
  at = findfirst("]]", e.buf.lines[1]).start - 1
  caret!(e, w, 1, at)
  type(e, w, "\\@")
  @test occursin("[[Notes\\@]]", e.buf.lines[1])
end

@testset "as plain text, a \\ before a mark shows while the caret is just after the mark" begin
  e, w = window("Mail\n", plain=true, name="plain.md")
  @test e.buf.plain
  caret!(e, w, 1, 4)
  type(e, w, " \\@")
  # As plain text you see the markup, so the file has what you typed
  @test e.buf.lines[1] == "Mail \\@"
  @test drawn(e, 1) == "Mail \\@"
  caret!(e, w, 1, 0)
  @test drawn(e, 1) == "Mail @"
end

@testset "the words that you type to an agent go as you typed them" begin
  e, w = window("# The plan\n", name="agent.md")
  K.agent_mode!(e); frames(w, 4)
  pane = K.agent_pane(e)
  K.focus(pane.field); frames(w)
  K.field!(pane, ""); frames(w)
  type(pane.field, w, "use \\@use")
  @test pane.field.buf.lines == ["use \\@use"]
end
