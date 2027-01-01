# Tests for the text of a file that isn't Markdown or Julia, like HTML, CSS, a
# script or a file of settings, which the page changes as code. See "a file
# that isn't Markdown, in the page" in files/file_view.jl. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/text_edit_test.jl`. They type and
# press keys in a window that isn't on the screen.

@use Test: @test, @testset, @test_throws
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress Keys onkey Typed ontype
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

const dir = mktempdir()
const css = joinpath(dir, "look.css")
write(css, "body {\n\tmargin: 0;\n}\n")
const page = joinpath(dir, "site.html")
write(page, "<!DOCTYPE html><title>Old</title>\n<body>\n<p>Words</p>\n</body>\n")
const json = joinpath(dir, "data.json")
write(json, "{\"rooms\": 3}\n")
const svg = joinpath(dir, "dot.svg")
write(svg, "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"20\" height=\"20\">\n<circle cx=\"10\" cy=\"10\" r=\"8\"/>\n</svg>\n")
const windows = joinpath(dir, "windows.txt")
write(windows, "one\r\ntwo\r\n")
const empty = joinpath(dir, "new.js")
touch(empty)
const locked = joinpath(dir, "locked.cfg")
write(locked, "name = \"Ladder\"\n")
chmod(locked, 0o444)
const bytes = joinpath(dir, "data.bin")
write(bytes, UInt8[0x00, 0x01, 0xff, 0xfe])

const e = K.build_editor(css)
const w = Window(e, size=(1000px, 800px))
const (; frames, typed, key, shot) = drive(w, frames=3)
frames()
K.focus(e)

caret!(line, col=0) = (e.buf.caret = e.buf.anchor = (line, col); frames())
"True when the top bar has the lock of a file that's only shown"
locked_bar() = (lock_in(node) = (hasproperty(node, :from) && node.from isa K.ReadOnly) || (node isa K.GeometricUI && any(lock_in, node.children)); lock_in(K.describe(e.nodes[:topbar])))
save() = key(Keys.s, Keys.cmd)
open!(path) = (K.open!(e, path); frames(); K.focus(e))
"The page that an HTML file makes, and its Browser"
browser() = e.nodes[(:html, e.buf.path)].browser
"Draw frames until the page has had its last layout"
settle() = (b = browser(); while time() < b.rest || K.Browsers.loading(b); sleep(0.02); frames(1) end; frames())

@testset "a CSS file opens as text that the page changes" begin
  b = e.buf
  @test b.view == :text && K.text_source(b) && !K.readonly(b) && K.writes(b) && !b.fixed
  # Its lines are the file's, with its tabs
  @test b.lines == ["body {", "\tmargin: 0;", "}", ""]
  @test all(k -> k.kind == K.Kind.code && k.lang == "css", K.kinds(b))
  # A tab is as wide as a step of indentation, and the caret steps over it as one character
  segs = K.item(e, 2).content.lines[1].segs
  f = K.face(e, K.kinds(b)[2])
  @test segs[1].atomic && segs[1].n == 1 && segs[1].w == K.measure(f, " "^e.indent) && segs[2].text == "margin" && segs[2].x == segs[1].w
  fl = K.item(e, 2).content
  tab = segs[1].w
  @test K.spot(fl, 0)[2] == 0px && K.spot(fl, 1)[2] == tab && abs(K.num(K.spot(fl, 11)[2] - tab - K.measure(f, "margin: 0;"))) < 0.01
  # A click on the left half of the tab puts the caret before it, and on the right half after it
  @test K.colat(fl, 1, tab / 2 - 1px) == 0 && K.colat(fl, 1, tab / 2 + 1px) == 1
  # The top bar has no lock
  @test !locked_bar()
  caret!(2, 10)
  typed(" auto")
  @test b.lines[2] == "\tmargin: 0 auto;" && K.dirty(b)
  save()
  @test read(css, String) == "body {\n\tmargin: 0 auto;\n}\n" && !K.dirty(b)
  # ⌘Z takes the change back
  key(Keys.z, Keys.cmd)
  @test b.lines[2] == "\tmargin: 0;"
  save()
  @test read(css, String) == "body {\n\tmargin: 0;\n}\n" && !K.dirty(b)
  shot("text-edit-css")
end

@testset "a CSS file is typed as code, with its tabs" begin
  b = e.buf
  # The file is indented with tabs, so a step is a tab
  @test K.tab_indented(b) && K.code_step(e) == "\t"
  # Return after a { goes one step further in. A bracket comes with the one that closes it, and Return between the
  # two puts the closing one on a line of its own.
  caret!(3, 1)
  key(Keys.enter)
  typed("p {")
  @test b.lines[4] == "p {}"
  key(Keys.enter)
  @test b.lines[4:6] == ["p {", "\t", "}"] && b.caret == (5, 1)
  typed("color: rgb(0")
  @test b.lines[5] == "\tcolor: rgb(0)"
  # Return keeps the line's tab, and shift-Tab and Tab move the line out and in by a tab
  caret!(5, length(b.lines[5]))
  key(Keys.enter)
  @test b.lines[6] == "\t" && b.caret == (6, 1)
  key(Keys.tab, Keys.shft)
  @test b.lines[6] == ""
  caret!(5, 3)
  key(Keys.tab, Keys.shft)
  @test b.lines[5] == "color: rgb(0)"
  key(Keys.tab)
  @test b.lines[5] == "co\tlor: rgb(0)"   # with nothing selected, Tab types a tab at the caret
  foreach(_ -> key(Keys.z, Keys.cmd), 1:20)
  @test b.lines == ["body {", "\tmargin: 0;", "}", ""]
  K.save!(b)
end

@testset "Return after a tag that opens goes one step further in" begin
  @test K.opens("<div class=\"a\">", "html") && K.opens("  <ul>", "html") && K.opens("<g>", "svg")
  @test !K.opens("<br>", "html") && !K.opens("<img src=\"a.png\">", "html") && !K.opens("<circle r=\"8\"/>", "svg")
  @test !K.opens("<p>Words</p>", "html") && !K.opens("</div>", "html") && !K.opens("<div>", "markdown")
  @test K.opens("name:", "yaml") && !K.opens("name: Ladder", "yaml")
end

@testset "an HTML file's text changes, and its page shows the change" begin
  open!(page)
  @test e.buf.view == :file && K.html_shown(e) && K.readonly(e.buf)
  settle()
  @test browser().title == "Old"
  key(Keys.e, Keys.cmd)
  b = e.buf
  @test b.view == :text && K.level(e) == 2 && !K.readonly(b) && K.writes(b)
  K.focus(e)
  caret!(2, length(b.lines[2]))
  key(Keys.enter)
  @test b.lines[3] == " "^e.indent && b.caret == (3, e.indent)   # in the body, one step further in
  # Return between a tag and its end puts the end on a line of its own
  typed("<div></div>")
  caret!(3, e.indent + length("<div>"))
  key(Keys.enter)
  @test b.lines[3:5] == [" "^e.indent * "<div>", " "^2e.indent, " "^e.indent * "</div>"] && b.caret == (4, 2e.indent)
  foreach(_ -> key(Keys.z, Keys.cmd), 1:3)
  @test b.lines == ["<!DOCTYPE html><title>Old</title>", "<body>", "<p>Words</p>", "</body>", ""]
  caret!(1, length("<!DOCTYPE html><title>Old"))
  foreach(_ -> key(Keys.backspace), 1:3)
  typed("New")
  @test b.lines[1] == "<!DOCTYPE html><title>New</title>" && K.dirty(b)
  steps = length(b.undo)
  # A step up to the page writes the text first, so the page is the new one
  key(Keys.e, Keys.cmd)
  @test e.buf.view == :file && K.html_shown(e)
  @test startswith(read(page, String), "<!DOCTYPE html><title>New</title>\n")
  settle()
  @test browser().title == "New"
  # The text keeps what ⌘Z takes back while the page shows
  key(Keys.e, Keys.cmd)
  @test e.buf === b && b.view == :text && b.lines[1] == "<!DOCTYPE html><title>New</title>" && length(b.undo) == steps
  foreach(_ -> key(Keys.z, Keys.cmd), 1:steps)
  @test b.lines == ["<!DOCTYPE html><title>Old</title>", "<body>", "<p>Words</p>", "</body>", ""] && K.dirty(b)
  foreach(_ -> key(Keys.z, Keys.cmd, Keys.shft), 1:steps)
  @test b.lines[1] == "<!DOCTYPE html><title>New</title>" && !K.dirty(b)
  # A change to the file while the page shows is one more step
  key(Keys.e, Keys.cmd)
  @test e.buf.view == :file && K.html_shown(e)
  write(page, replace(read(page, String), "<p>Words</p>" => "<p>Other words</p>"))
  key(Keys.e, Keys.cmd)
  @test b.view == :text && b.lines[3] == "<p>Other words</p>" && length(b.undo) == steps + 1
  key(Keys.z, Keys.cmd)
  @test b.lines[3] == "<p>Words</p>" && b.lines[1] == "<!DOCTYPE html><title>New</title>"
  key(Keys.z, Keys.cmd, Keys.shft)
  @test b.lines[3] == "<p>Other words</p>"
  K.save!(b)
  # ⌘Z on the page takes back a change to the text, and the page shows the file as it was
  key(Keys.e, Keys.cmd)
  @test e.buf.view == :file && K.html_shown(e)
  settle()
  key(Keys.z, Keys.cmd)
  @test read(page, String) == "<!DOCTYPE html><title>New</title>\n<body>\n<p>Words</p>\n</body>\n"
  # It works while the page has the keyboard too, as after a click on it
  K.focus(browser())
  @test w.focus === browser()
  foreach(_ -> key(Keys.z, Keys.cmd), 1:steps)
  @test read(page, String) == "<!DOCTYPE html><title>Old</title>\n<body>\n<p>Words</p>\n</body>\n"
  settle()
  @test browser().title == "Old"
  # With no step left, ⌘Z leaves the file as it is
  key(Keys.z, Keys.cmd)
  @test read(page, String) == "<!DOCTYPE html><title>Old</title>\n<body>\n<p>Words</p>\n</body>\n"
  # ⇧⌘Z makes the changes again
  foreach(_ -> key(Keys.z, Keys.cmd, Keys.shft), 1:steps + 1)
  @test read(page, String) == "<!DOCTYPE html><title>New</title>\n<body>\n<p>Other words</p>\n</body>\n"
  settle()
  @test browser().title == "New"
  # The text has the page's steps when it shows again
  key(Keys.z, Keys.cmd)
  key(Keys.e, Keys.cmd)
  @test b.view == :text && b.lines[3] == "<p>Words</p>" && length(b.undo) == steps && length(b.redo) == 1
  key(Keys.z, Keys.cmd, Keys.shft)
  @test b.lines[3] == "<p>Other words</p>"
  K.save!(b)
end

@testset "a JSON file's text changes, and its tree shows the change" begin
  open!(json)
  @test e.buf.view == :file
  key(Keys.e, Keys.cmd)
  b = e.buf
  @test b.view == :text && !K.readonly(b) && b.lines == ["{\"rooms\": 3}", ""]
  K.focus(e)
  caret!(1, length("{\"rooms\": 3"))
  key(Keys.backspace)
  typed("4")
  @test b.lines[1] == "{\"rooms\": 4}"
  key(Keys.e, Keys.cmd)
  @test e.buf.view == :file && read(json, String) == "{\"rooms\": 4}\n"
  @test K.json_of(json).values[1].text == "4"
end

@testset "an SVG picture has its text under it, which the page changes" begin
  open!(svg)
  @test e.buf.view == :file && K.file_views(e.buf) == K.FILE_VIEWS
  K.level!(e, 2); frames(); K.focus(e)
  b = e.buf
  @test b.view == :text && K.text_source(b) && b.lines[2] == "<circle cx=\"10\" cy=\"10\" r=\"8\"/>"
  caret!(2, length("<circle cx=\"10\" cy=\"10\" r=\"8"))
  key(Keys.backspace)
  typed("5")
  save()
  @test occursin("r=\"5\"", read(svg, String))
  K.level!(e, 3); frames()
  @test e.buf.view == :file
end

@testset "a file whose lines end as Windows ends them keeps them so" begin
  open!(windows)
  b = e.buf
  @test b.view == :text && b.lines == ["one", "two", ""]
  caret!(2, 3)
  typed("!")
  save()
  @test read(windows, String) == "one\r\ntwo!\r\n"
end

@testset "an empty file opens as text to write in" begin
  open!(empty)
  b = e.buf
  @test b.view == :text && !K.readonly(b) && b.lines == [""]
  typed("let x = [1")
  @test b.lines == ["let x = [1]"]
  save()
  @test read(empty, String) == "let x = [1]"
end

@testset "a file that the Mac marks as read-only, a file that isn't text, and a terminal's are only shown" begin
  open!(locked)
  b = e.buf
  @test b.view == :text && b.fixed && !K.writes(b)
  typed("x")
  @test b.lines[1] == "name = \"Ladder\""
  @test locked_bar()
  open!(bytes)
  @test K.readonly(e.buf)
  # A file with a very long line, like a script on one line, shows its lines cut short, and says so
  squeezed = joinpath(dir, "app.min.js")
  write(squeezed, "var a=1;" ^ 1000 * "\nvar b=2;\n")
  open!(squeezed)
  b = e.buf
  @test b.view == :text && K.readonly(b) && !K.writes(b) && b.about == "Lines over 2,000 characters are cut short"
  @test length(b.lines[1]) == K.MOST_LINE + 1 && endswith(b.lines[1], "…") && locked_bar()
  typed("x")
  @test b.lines[2] == "var b=2;"
  # A terminal's file and a session's file are written by their shell and their agent
  vt, chat = joinpath(dir, "shell.vt"), joinpath(dir, "talk.chat")
  write(vt, "text\n"); write(chat, "text\n")
  @test !K.editable_text(vt) && !K.editable_text(chat) && K.editable_text(css)
end

@testset "a change that something else makes to the file shows" begin
  open!(css)
  b = e.buf
  sleep(1.1)   # so that the file's time changes
  write(css, "body {\n\tmargin: 1px;\n}\n")
  K.refresh!(b); frames()
  @test b.lines[2] == "\tmargin: 1px;" && !K.dirty(b)
  # What you type after that, and don't save, stays when the file changes again
  K.edit!(b, (3, 0), (3, 1), "};")
  sleep(1.1)
  write(css, "body {\n\tmargin: 3px;\n}\n")
  K.refresh!(b); frames()
  @test b.lines[2:3] == ["\tmargin: 3px;", "};"] && K.dirty(b)
  K.save!(b)
end

@testset "what one window saves shows in another window on the file" begin
  open!(css)
  b = e.buf
  e2 = K.build_editor(css)
  w2 = Window(e2, size=(1000px, 800px))
  frames(w2)
  b2 = e2.buf
  @test b2 !== b && b2.lines == b.lines
  # The first window has a change that isn't saved. It keeps it, and gets the other window's change too.
  K.edit!(b, (1, 0), (1, 4), "html")
  sleep(1.1)   # so that the file's time changes
  K.edit!(b2, (2, 0), (2, length(b2.lines[2])), "\tmargin: 2px;")
  K.save!(b2)
  frames()
  @test b.lines[1:2] == ["html {", "\tmargin: 2px;"] && K.dirty(b)
  # What the first window saves shows in the second, and the second has nothing left to save
  sleep(1.1)
  K.save!(b)
  frames(w2)
  @test b2.lines == b.lines && !K.dirty(b2)
  close(w2)
end

close(w)
chmod(locked, 0o644)

@testset "large file history across line groups and grouped typing" begin
  original = string.(1:800)
  b = K.Buffer(lines=copy(original))
  K.edit!(b, (256, 1), (257, 2), "é\n語")
  @test b.caret == (257, 1)
  changed = copy(b.lines)
  K.edit!(b, (600, 0), (600, 0), "x"; typing=true)
  K.edit!(b, (600, 1), (600, 1), "y"; typing=true)
  final = copy(b.lines)
  @test b.undo[1][1].chunks[3] === b.undo[2][1].chunks[3]
  K.undo!(b)
  @test b.lines == changed
  K.undo!(b)
  @test b.lines == original
  K.redo!(b)
  K.redo!(b)
  @test b.lines == final
end

@testset "undo history shares rows shifted by newlines" begin
  original = string.(1:2048)
  b = K.Buffer(lines=copy(original))
  K.edit!(b, (513, 0), (513, 0), "\n")
  inserted = copy(b.lines)
  K.edit!(b, (513, 0), (514, 0), "")
  before, after = b.undo[1][1], b.undo[2][1]
  @test first(before.chunks) === first(after.chunks)
  @test last(before.chunks) === last(after.chunks)
  @test after == inserted
  @test_throws BoundsError after[0]
  @test_throws BoundsError after[end+1]
  K.undo!(b)
  @test b.lines == inserted
  K.undo!(b)
  @test b.lines == original
  K.redo!(b)
  @test b.lines == inserted
  K.redo!(b)
  @test b.lines == original
end
