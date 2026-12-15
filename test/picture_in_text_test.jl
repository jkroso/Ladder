# Tests for a picture in a line of text, like "The lid ![before](before.png)
# now", which shows as the picture in the line: see `pictures_in` in faces.jl
# and `picture_piece` in files/media_view.jl. A picture in a table's cell is in
# test/table_test.jl. Run them with `julia -O0 --project=. test/picture_in_text_test.jl`.
# They use a window that isn't on the screen. Set `LADDER_SHOTS` to a folder, and
# they save pictures of it there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
const roof = joinpath(K.pages_dir[], "photos", "3 roof.png")
run(pipeline(`sips -z 200 300 $roof --out $(joinpath(dir, "before.png"))`, stdout=devnull, stderr=devnull))
run(pipeline(`sips -z 20 90 $roof --out $(joinpath(dir, "badge.png"))`, stdout=devnull, stderr=devnull))
run(pipeline(`sips -z 1000 2000 $roof --out $(joinpath(dir, "big.png"))`, stdout=devnull, stderr=devnull))

"A window that isn't on the screen, on a file with `text` in it"
window(text; name="page.md") = begin
  path = joinpath(dir, name)
  write(path, text)
  e = K.build_editor(path)
  e.right = false   # the outline at the right of the page is not part of these tests: see test/outline_test.jl
  w = Window(e, size=(1000px, 900px))
  frame(w); frame(w)
  e, w
end

"The line of `e` that starts with `words`"
line(e, words) = findfirst(startswith(words), e.buf.lines)

"The pieces of line `i` as they're on screen"
segs(e, i) = [s for vl in K.item(e, i).content.lines for s in vl.segs]

"The pictures that line `i` shows in its text"
pictures(e, i) = [s.node.node for s in segs(e, i) if s.node !== nothing && s.node.node isa K.Picture]

"The words that line `i` shows"
words(e, i) = join(s.text for s in segs(e, i) if s.node === nothing)

@testset "a picture in a line of text shows as the picture" begin
  e, w = window("""
    # Lids

    The lid before ![before](before.png) and after.

    - ![passing](badge.png) The build passes
    - [![build](badge.png)](https://example.com/ci) links to the builds

    ![before](before.png)
    """)
  para = line(e, "The lid")
  pic = only(pictures(e, para))
  @test pic.path == joinpath(dir, "before.png") && (pic.w, pic.h) == (300px, 200px)
  # The words round it show, and its Markdown doesn't
  @test words(e, para) == "The lid before  and after."
  # The line is as tall as the picture
  @test K.item(e, para).tall >= 200px
  # A list item can start with a picture
  item = line(e, "- ![passing]")
  @test only(pictures(e, item)).path == joinpath(dir, "badge.png") && occursin("The build passes", words(e, item))
  # A picture that's the text of a link goes where the link goes, and the link's markup doesn't show
  linked = line(e, "- [![build]")
  seg = only(s for s in segs(e, linked) if s.node !== nothing && s.node.node isa K.Picture)
  @test seg.link == "https://example.com/ci" && !occursin("[", words(e, linked)) && !occursin("](", words(e, linked))
  # A line that holds only a picture shows it as a part of the page, as before
  lone = findlast(==("![before](before.png)"), e.buf.lines)
  @test K.item(e, lone).content isa K.Live && K.item(e, lone).content.node isa K.Picture
  # In rich text, the caret steps over a picture as a whole, and over a linked picture with its link
  from = findfirst("![before]", e.buf.lines[para])[1] - 1
  @test (from, from + length("![before](before.png)")) in K.wholes(e.buf, para)
  text = e.buf.lines[linked]
  @test (2, length(text) - length(" links to the builds")) in K.wholes(e.buf, linked)
  drive(w).shot("picture in text")
end

@testset "a picture wider than the page's text is as wide as the text" begin
  e, w = window("""
    A big one: ![roof](big.png)

    - In a list: ![roof](big.png)
    """; name="big.md")
  for i in (1, 3)
    p = only(pictures(e, i))
    @test p.w <= e.width && isapprox(K.num(p.h), K.num(p.w) / 2, atol=0.5)
    @test all(s -> s.x + s.w <= e.width + 0.5px, segs(e, i))
  end
  # The list item's picture leaves room for its bullet
  @test only(pictures(e, 3)).w < only(pictures(e, 1)).w
end

@testset "a picture whose file isn't there shows its Markdown, and shows once the file is there" begin
  e, w = window("Soon: ![later](later.png) here.\n"; name="later.md")
  @test isempty(pictures(e, 1)) && occursin("later", words(e, 1))
  cp(joinpath(dir, "before.png"), joinpath(dir, "later.png"))
  frame(w); frame(w)
  @test only(pictures(e, 1)).path == joinpath(dir, "later.png")
end

@testset "as plain text, a picture shows its Markdown while the caret is in it" begin
  e, w = window("The lid ![before](before.png) now.\n"; name="plain.md")
  e.plain = true
  K.focus(e)
  e.buf.caret = e.buf.anchor = (1, 0)
  frame(w); frame(w)
  # The caret at the start of the line leaves the picture as it shows
  @test length(pictures(e, 1)) == 1
  at = findfirst("![before]", e.buf.lines[1])[1] + 3
  e.buf.caret = e.buf.anchor = (1, at)
  frame(w); frame(w)
  @test K.raw_part(e.buf, 1) !== nothing
  @test isempty(pictures(e, 1)) && occursin("before.png", words(e, 1))
end

@testset "a click on a picture that's the text of a link follows the link" begin
  write(joinpath(dir, "notes.md"), "# Notes\n")
  e, w = window("Builds: [![build](badge.png)](notes.md) here.\n"; name="linked.md")
  (; click, frames) = drive(w)
  pic = only(pictures(e, 1))
  r = rect(pic)
  click((K.num(r.left + r.width / 2), K.num(r.top + r.height / 2)))
  frames()
  @test e.buf.path == joinpath(dir, "notes.md")
end

@testset "a page saved as HTML keeps the link round a picture" begin
  made = K.html(["Builds: [![build](badge.png)](https://example.com/ci) and ![roof](before.png) here."])
  @test occursin("Builds: <a href=\"https://example.com/ci\"><img src=\"badge.png\" alt=\"build\"></a> and <img src=\"before.png\" alt=\"roof\"> here.", made)
end

@testset "a picture's Markdown in inline code stays code" begin
  e, w = window("Write `![roof](before.png)` for a picture, and \$x\$ ![roof](before.png) here.\n"; name="code.md")
  # The one in code is code, and the one after it is a picture
  @test only(pictures(e, 1)).path == joinpath(dir, "before.png")
  @test occursin("![roof](before.png)", words(e, 1))
  made = K.html(["Write `![roof](before.png)` for a picture."])
  @test occursin("<code>![roof](before.png)</code>", made) && !occursin("<img", made)
end
