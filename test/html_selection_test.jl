# Tests for the words selected in the page of an HTML file, which stay
# selected when ⌘E shows the file's text: see `file_view_bytes` in
# files/webpage_view.jl. Run them with
# `julia -O0 --project=. test/html_selection_test.jl`. The file's line breaks
# are \r\n, which its text shows as one line break.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

const dir = mktempdir()
const site = joinpath(dir, "site.html")
write(site, join(["<!DOCTYPE html>",
                  "<title>Picks</title>",
                  "<style>h2 { text-transform: uppercase }</style>",
                  "<body style=\"margin:0;font:16px/20px Helvetica\">",
                  "<h2>How does it do it?</h2>",
                  "<p>It brings the files &amp; folders on",
                  "   your computer to life and gives them a way to talk.</p>",
                  "<p id=made></p>",
                  "<script>document.getElementById('made').textContent = 'Words that a script wrote'</script>",
                  "</body>"], "\r\n"))

const e = K.build_editor(site)
const w = Window(e, size=(1000px, 800px))
const (; frames, key, press, at, release, click) = drive(w, frames=3)
frames()

browser() = e.nodes[(:html, e.buf.path)].browser
"Draw frames until the page has had its last layout"
settle() = (b = browser(); while time() < b.rest; sleep(0.02); frames(1) end; frames())
"The page's words as one string of letters, where a letter's index less 1 is its place"
letters() = String(reduce(vcat, [w.letters for w in K.Browsers.page_words(browser())]; init=Char[]))
"The place before the `n`th `what` in the page's words"
place(what, n=1) = (t = letters(); r = findall(what, t)[n]; length(SubString(t, 1, prevind(t, first(r)))))
"Where the place `k` of the page's words is in the window: the left edge of the letter after it, halfway down its line"
point(k) = begin
  b = browser()
  ws = K.Browsers.page_words(b)
  piece = ws[findlast(p -> p.from <= k, ws)]
  r = rect(b)
  (K.num(r.left) + piece.edges[k - piece.from + 1], K.num(r.top) + piece.top + piece.tall / 2 - K.Browsers.scrolled(b))
end
"Select the page's words from the place `lo` to the place `hi` with a drag, as a person does"
pick!(lo, hi) = (press(point(lo)); at(point(hi)); release(); frames())
"The text that's selected in the file's text"
selected() = begin
  b = e.buf
  lo, hi = minmax(b.anchor, b.caret)
  lines = [b.lines[lo[1]:hi[1]-1]; first(b.lines[hi[1]], hi[2])]
  chop(join(lines, "\n"), head=lo[2], tail=0)
end
"Go down to the file's text with ⌘E, and back up with it"
down() = (key(Keys.e, Keys.cmd); @test e.buf.view == :text)
up() = (key(Keys.e, Keys.cmd); @test K.html_shown(e); settle())

settle()

@testset "the page has its words" begin
  @test K.html_shown(e) && occursin("DO IT?", letters()) && occursin("Words that a script wrote", letters())
end

@testset "words in capitals that CSS made are selected in the text as the file has them" begin
  pick!(place("DO IT?"), place("DO IT?") + 6)
  down()
  @test e.buf.anchor[1] == e.buf.caret[1] == 5 && selected() == "do it?"
  up()
end

@testset "an entity and a line break of the file" begin
  pick!(place("files & folders"), place("your computer") + 13)
  down()
  @test selected() == "files &amp; folders on\n   your computer"
  @test e.buf.anchor[1] == 6 && e.buf.caret[1] == 7
  up()
end

@testset "a selection backwards is selected from its start to its end" begin
  pick!(place("gives") + 5, place("to life"))
  @test K.Browsers.selection(browser()) == (place("to life"), place("gives") + 5)
  down()
  @test selected() == "to life and gives"
  up()
end

@testset "words that a script wrote are left out of the text's selection" begin
  pick!(place("a way to talk."), place("a script") + 8)
  down()
  @test selected() == "a way to talk."
  up()
end

@testset "a click with nothing selected puts the caret at its place" begin
  click(point(place("computer")))
  @test K.Browsers.selection(browser()) == (place("computer"), place("computer"))
  down()
  @test e.buf.anchor == e.buf.caret == (7, 8)
  up()
end

@testset "with nothing clicked, the text starts at its top" begin
  b = browser()
  b.picked, b.clicks = (0, 0), (0.0, -1, 0)
  down()
  @test e.buf.anchor == e.buf.caret == (1, 0)
  up()
end

@testset "the bytes of the selection are selected in the file's bytes too" begin
  pick!(place("DO IT?"), place("DO IT?") + 6)
  K.file_level!(e, :hex)
  frames()
  b = e.buf
  start = first(findfirst("do it?", read(site, String))) - 1
  @test b.view == :hex && K.byte_at(b, b.anchor) == start && K.byte_at(b, b.caret) == start + 5
  K.file_level!(e, :file)
  settle()
end

rm(dir, recursive=true, force=true)
