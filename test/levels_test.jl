# Tests for the menu of the levels: it drops down from the ladder in the top
# bar while the mouse is over the ladder. See "the menu of the levels" in
# code/levels_view.jl. Run them with `julia -O0 --project=. test/levels_test.jl`. They
# write a page, a JSON file, a file of text and a CSV file into a temporary folder, and click in a window
# that isn't on the screen. Set `LADDER_SHOTS` to a folder, and they save
# pictures of the menu there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse
@use "github.com/jkroso/UI.jl"...
@use GeometryBasics: Vec2
@use "./drive" drive middle

const dir = mktempdir()
file(name, text) = (path = joinpath(dir, name); write(path, text); path)

const page = file("index.md", "# Files\n\nSome **bold** words.\n")
const job = file("job.json", """{"job": "Kitchen", "rooms": 3, "client": {"name": "Sam Lee"}}\n""")
const notes = file("notes.txt", "Some notes.\n")
const prices = file("prices.csv", "Item,Price\nPaint,42.50\nTimber,8\nNails,3.20\n")
const blob = joinpath(dir, "blob.bin")
write(blob, UInt8[0x00, 0x01, 0x02, 0xff, 0xfe, 0x00])
const code = file("sums.jl", "1 + 1\n")

const e = K.build_editor(page)
const w = Window(e, size=(1000px, 800px))
const (; frames, at, press, release, click, shot) = drive(w, pressed=1)
frames()

"Where a rectangle is, as numbers that a later frame doesn't change"
place(r) = (r.left, r.top, r.width, r.height)
"Press ⌘E"
other() = (w.keys |= Keys.cmd; onkey(w, KeyPress{Keys.e}(0, w)); w.keys ⊻= Keys.cmd; frames())

"The picture in the top bar"
mode() = e.nodes[:mode]
"The menu, or nothing while it's closed"
slider() = (l = get(e.nodes, K.LEVELS_KEY, nothing); l !== nothing && l.open ? l : nothing)
"Put the mouse over the picture, and wait until the menu has opened all the way"
hover() = (at(middle(rect(mode()))); sleep(2K.OPENS_IN); frames(); slider())
"Take the mouse off the menu"
away() = (at((500, 400)); frames())
"Take the mouse off the menu, and wait until it has closed all the way"
leave() = (away(); sleep(2K.OPENS_IN); frames())
"The row of level `i`"
stop(i) = slider().stops[i]
# An icon is in the button as the box that it draws in, and the box knows the icon that it came from
icons(node, out=String[]) = begin
  (node isa K.GeometricUI && !(node isa K.Text)) || return out
  hasproperty(node, :from) && node.from isa K.Icon && push!(out, node.from.name)
  foreach(n -> icons(n, out), node.children)
  out
end
"Each box of the layout `n`, and of what's in it"
laid_all(n, out=[]) = (push!(out, n); n isa K.ConcreteRect && foreach(c -> laid_all(c, out), n.children); out)
"The rungs of the ladder in the top bar, from the top: how far the middle of each is from the top of the picture, and whether it's coloured"
picture() = begin
  laid = K.describe(K.describe(mode()), (K.MODE_W, 28px))
  sort([(r.top + r.height / 2 - laid.top, r.height == 2px) for r in laid_all(laid) if r isa K.ConcreteRect && r.width == 8px])
end
"What the top bar shows while the menu is closed: \"ladder\" for a ladder with its rungs as far apart as the menu's are"
icon() = first.(picture()) == [6px, 10px, 14px, 18px, 22px] ? "ladder" : nothing
"The words in `node`'s layout"
words(node, out=String[]) = (node isa K.Text ? push!(out, node.content) : node isa K.GeometricUI && foreach(n -> words(n, out), node.children); out)
"The name in the row of level `i`"
name(i) = join(words(K.describe(stop(i))))
"The menu's height with `n` rows"
menu_h(n) = n * 28px
"True when the right end of the rectangle `r` is the right end of the picture"
under(r) = (m = rect(mode()); r.left + r.width == m.left + m.width)
"The Box of `node`'s layout that's called `name`, or nothing"
named(node, name) = begin
  node isa K.GeometricUI || return nothing
  hasproperty(node, :name) && node.name == name && return node
  for n in node.children
    (found = named(n, name)) === nothing || return found
  end
  nothing
end
"The box of the layout `n` that came from the Box called `name`, or nothing"
laid_named(n, name) = begin
  hasproperty(n, :from) && n.from isa K.GeometricUI && n.from.name == name && return n
  n isa K.ConcreteRect || return nothing
  for c in n.children
    (found = laid_named(c, name)) === nothing || return found
  end
  nothing
end
"How far the middle of each rung of the ladder in the row of level `i` is from the top of the row, from the top"
rungs(i) = begin
  laid = K.describe(K.describe(stop(i)), (rect(stop(i)).width, 28px))
  sort([r.top + r.height / 2 - laid.top for r in laid_all(laid) if r isa K.ConcreteRect && r.width == 8px])
end
"True when the tag in the row of level `i` is filled with the accent colour, as the tag of the window's level is"
filled(i) = named(K.describe(stop(i)), "Tag").background.color == K.colours.accent
"The rung of the ladder in the top bar that's coloured, counted from the top, or nothing when none is"
rung() = (r = findfirst(last.(picture())); r === nothing || @assert r == K.level_rung(e); r)
"True while the menu is in the window, as it is while it closes"
dropped() = any(p -> p.key == K.LEVELS_KEY, popups(w))
"What the tooltip says, or nothing when there's none"
tip() = (found = [p for p in popups(w) if p.key == :tooltip]; isempty(found) ? nothing : only(found).content.content.children[1].content)

# A button that code from the startup page puts in the top bar. It's before the picture.
K.BAR_PARTS[:levels_test] = e -> (K.button(e, :levels_test, "star"),)
frames()
"Where the button before the picture is"
before() = rect(e.nodes[:levels_test])

@testset "a Markdown file has five levels, and the menu has a row for each" begin
  @test slider() === nothing && !dropped() && icon() == "ladder"
  @test K.levels(e) == K.MD_LEVELS && K.level(e) == 5
  # At the highest level, no rung of the ladder is coloured
  @test rung() === nothing
  m, b = place(rect(mode())), place(before())
  # The outline is open, so the ladder is at the page's right edge, 8px from the outline, and its menu drops down over
  # the page. The button lies over the outline.
  edge = 1000px - K.right_w(e)
  @test K.outline_side(e) && K.right_opened(e) == 1 && m[1] + m[3] == edge - 8px && b[1] >= edge
  l = hover()
  @test l isa K.Levels && length(l.stops) == 5 && dropped()
  # The menu drops down from the picture over the page. Its right end is the picture's, and its top row is on the
  # picture. Nothing in the bar moves: the button before the picture stays.
  s = rect(l)
  @test s.left + s.width == m[1] + m[3] && s.top == m[2] && s.width == K.menu_w(e) && s.height == menu_h(5)
  @test rect(stop(5)).top == m[2] && rect(stop(5)).height == m[4] && under(rect(stop(5)))
  @test rect(stop(4)).top == m[2] + m[4] && all(i -> under(rect(stop(i))), 1:4)
  @test issorted([rect(stop(i)).top for i in 1:5], rev=true)
  @test place(before()) == b
  # Each row has a tag with the name of its level. The tag of the window's level is filled.
  @test [name(i) for i in 5:-1:1] == ["Graphics", "Symbols", "Text", "Hex", "Bits"]
  @test filled(5) && !any(filled, 1:4) && isempty(icons(K.describe(stop(5))))
  # Each tag is against its rung, and the widest tag is at the menu's left end
  tag(i) = begin
    laid = K.describe(K.describe(stop(i)), (s.width, 28px))
    t = laid_named(laid, "Tag")
    (t.left - laid.left, t.left + t.width - laid.left)
  end
  @test all(i -> tag(i)[2] == s.width - K.MODE_W - K.TAG_LINK, 1:5) && tag(5)[1] == 0px
  # The rungs are 4px apart. The tags hang from the rungs in the middles of the rows, and the six rungs between
  # those have no tag. The top row has the rungs that the picture has, where it has them, so nothing moves as the
  # menu opens. The ladder ends two rungs past the bottom rung with a tag too.
  @test rungs(5) == [6px, 10px, 14px, 18px, 22px, 26px] && rungs(5)[1:K.RUNGS] == first.(picture())
  @test rungs(4) == rungs(3) == rungs(2) == [2px, 6px, 10px, 14px, 18px, 22px, 26px]
  @test rungs(1) == [2px, 6px, 10px, 14px, 18px, 22px]
  shot("levels-page.png")
  # The mouse is over the ladder. The window is at its level, so its tip says what the window shows, and what a click on it does.
  @test K.stop_tip(e, 5) == "The window shows the graphics that the symbols make. A click goes down a level  ⌘E"
  # The row under it is of the page's symbols, and the rows under that are of the file
  @test K.stop_tip(e, 4) == "Go down a level, to the symbols of the part with the caret  ⌘E" == K.tip(mode())
  @test K.stop_tip(e, 3) == "Go down 2 levels, to the file's text"
  @test K.stop_tip(e, 1) == "Go down 4 levels, to the file's bits"
  # A click where the picture was goes down a level, as a click on the picture did
  click(middle(m))
  @test e.plain && e.buf.view == :markdown && K.level(e) == 4 && K.low(e) && w.focus === e
  @test slider() === l   # the mouse is still over it
  # One level down of five, so the second rung of the ladder is coloured
  @test icon() == "ladder" && rung() == 2
  @test K.stop_tip(e, 5) == "Go up a level, to the graphics that the symbols make  ⌘E" == K.tip(mode())
  @test K.stop_tip(e, 4) == "The window shows the symbols of the part with the caret"
  click(middle(m))
  @test !e.plain && K.level(e) == 5
  # A click on the row of the symbols goes down. Another does nothing, since the window is at its level.
  click(middle(rect(stop(4))))
  @test e.plain
  click(middle(rect(stop(4))))
  @test e.plain && K.level(e) == 4
  click(middle(rect(stop(5))))
  @test !e.plain
  # The menu closes when the mouse leaves it, and goes once it has closed
  away()
  @test slider() === nothing
  sleep(2K.OPENS_IN); frames()
  @test !dropped() && icon() == "ladder" && rung() === nothing && place(rect(mode())) == m && place(before()) == b
  # With the outline hidden, the ladder is at the right end of the bar, after the button
  K.toggle_right!(e); sleep(0.6); frames()
  @test K.right_opened(e) == 0 && before().left + before().width <= rect(mode()).left && rect(mode()).left > edge
  K.toggle_right!(e); sleep(0.6); frames()
  @test K.right_opened(e) == 1 && place(rect(mode())) == m
end

@testset "a Markdown file's text is the page's lines, and its bytes are the file's" begin
  l = hover()
  b = e.buf
  b.caret = b.anchor = (3, 2)
  was = place(rect(mode()))
  click(middle(rect(stop(3))))
  # The text has no outline. While the menu is open, the ladder stays where it was, so the menu stays under the mouse.
  @test !K.outline_side(e) && slider() === l && place(rect(mode())) == was
  # The page's text is the file's lines as code, with their numbers. It's the same lines, with the caret where it was.
  @test e.buf === b && b.view == :text && K.level(e) == 3 && K.numbered(b) && K.levels(e) == K.MD_LEVELS
  @test b.lines == ["# Files", "", "Some **bold** words.", ""] && b.caret == (3, 2) && K.writes(b) && !K.dirty(b)
  @test icon() == "ladder" && rung() == 3 && filled(3) && !any(filled, (1, 2, 4, 5))
  @test K.stop_tip(e, 3) == "The window shows the file's text"
  @test K.stop_tip(e, 4) == "Go up a level, to the symbols of the part with the caret"
  # ⌘E goes up to the graphics from any level under them
  @test K.stop_tip(e, 5) == "Go up 2 levels, to the graphics that the symbols make  ⌘E" == K.tip(mode())
  shot("levels-md-text.png")
  # A change to the text is a change to the page. It isn't written to the file until the page writes it.
  K.edit!(b, (3, 0), (3, 0), "Very "); frames()
  @test K.dirty(b) && b.lines[3] == "Very Some **bold** words."
  click(middle(rect(stop(4))))
  @test b.view == :markdown && e.plain && K.level(e) == 4 && K.dirty(b) && b.lines[3] == "Very Some **bold** words."
  # ⌘Z undoes it there, and ⌘⇧Z does it again
  K.undo!(b)
  @test b.lines[3] == "Some **bold** words."
  K.redo!(b); frames()
  @test b.lines[3] == "Very Some **bold** words."
  # The bytes are the file's, so the page writes its change first
  click(middle(rect(stop(2))))
  @test b.view == :hex && K.level(e) == 2 && !K.dirty(b) && rung() == 4
  @test read(page, String) == "# Files\n\nVery Some **bold** words.\n"
  @test startswith(b.lines[1], "00000000  23 20 46 69 6c 65 73 0a")
  click(middle(rect(stop(1))))
  @test b.view == :bits && K.level(e) == 1 && rung() == K.RUNGS && startswith(b.lines[1], "00000000  00100011 00100000")
  shot("levels-md-bits.png")
  # From the bytes, the page reads the file again, at the level that was clicked
  click(middle(rect(stop(4))))
  @test b.view == :markdown && e.plain && K.level(e) == 4 && b.lines == ["# Files", "", "Very Some **bold** words.", ""] && !K.dirty(b)
  K.level!(e, 2); frames()
  other()
  @test b.view == :markdown && !e.plain && K.level(e) == 5
  # A click on the top row from there goes down to the symbols, not to the text
  click(middle(rect(stop(5))))
  @test b.view == :markdown && e.plain
  click(middle(rect(stop(5))))
  @test !e.plain
  leave()
  # Once the menu has closed, the ladder of the text goes to the right end of the bar, as there's no outline
  K.level!(e, 3); frames(2)
  @test rect(mode()).left > 1000px - K.right_w(e)
  K.level!(e, 5); frames(2)
  @test place(rect(mode())) == was
end

@testset "a Markdown file stays at its place in the file from one level to the next" begin
  long = file("long.md", join(("Line " * lpad(k, 4, '0') for k in 1:200), "\n\n") * "\n")
  K.open!(e, long)
  frames(3)
  top() = e.layout[findfirst(it -> it.top + it.tall > e.scroll.offset, e.layout)].first
  e.scroll.offset = K.item(e, 101).top; frames()
  @test e.buf.view == :markdown && top() == 101 && e.buf.lines[101] == "Line 0051"
  K.level!(e, 3); frames()
  @test e.buf.view == :text && top() == 101
  K.level!(e, 2); frames()
  # Line 101 starts 550 bytes into the file, in line 35 of the bytes
  @test e.buf.view == :hex && top() == 35
  K.level!(e, 5); frames()
  @test e.buf.view == :markdown && top() in 99:101
  K.level!(e, 3); frames()
  K.level!(e, 4); frames()
  @test e.buf.view == :markdown && e.plain && top() in 99:101
  K.level!(e, 5); frames()
  K.open!(e, page); frames(3)
end

@testset "the menu closes into the picture, and opens again from where it is" begin
  b = place(before())
  l = hover()
  away()
  # Half way through the closing, the menu is still there, shorter, and nothing in the bar has moved
  sleep(K.OPENS_IN / 2); frames()
  full = menu_h(5)
  @test 0 < K.openness(l) < 1 && 28px < rect(l).height < full && dropped()
  @test place(before()) == b
  # The mouse comes back over it, and it opens again from there
  part = K.openness(l)
  at(middle(rect(l.stops[end]))); frames()
  @test l.open && K.openness(l) >= part
  sleep(2K.OPENS_IN); frames()
  @test K.openness(l) == 1 && rect(l).height == full
  leave(); sleep(2K.OPENS_IN); frames()
  @test K.openness(l) == 0 && place(before()) == b && !dropped()
  delete!(K.BAR_PARTS, :levels_test); frames()
end

@testset "a JSON file has four levels" begin
  K.open!(e, job)
  frames(3)
  @test e.buf.view == :file && K.levels(e) == (K.FILE_LEVELS..., "the tree of the file's values") && K.level(e) == 4 && icon() == "ladder"
  @test rung() === nothing   # the highest level has no mark
  l = hover()
  @test length(l.stops) == 4
  @test rect(l).width == K.menu_w(e) && rect(l).height == menu_h(4)
  # The rows are in the order of their levels, from the highest at the top down to the lowest
  @test issorted([rect(stop(i)).top for i in 1:4], rev=true) && all(i -> under(rect(stop(i))), 1:4)
  @test [name(i) for i in 4:-1:1] == ["Tree", "Text", "Hex", "Bits"]
  @test filled(4) && !any(filled, 1:3)
  @test rungs(4) == [6px, 10px, 14px, 18px, 22px, 26px] && rungs(3) == rungs(2) == [2px, 6px, 10px, 14px, 18px, 22px, 26px]
  @test rungs(1) == [2px, 6px, 10px, 14px, 18px, 22px]
  shot("levels-json-tree.png")
  @test K.stop_tip(e, 1) == "Go down 3 levels, to the file's bits"
  @test K.stop_tip(e, 2) == "Go down 2 levels, to the file's bytes in hexadecimal"
  @test K.stop_tip(e, 3) == "Go down a level, to the file's text  ⌘E"
  @test K.stop_tip(e, 4) == "The window shows the tree of the file's values. A click goes down a level  ⌘E"
  # The mouse over a row shows its tip
  at(middle(rect(stop(1))))
  @test tip() == K.stop_tip(e, 1)
  at(middle(rect(stop(2))))
  @test tip() == K.stop_tip(e, 2)
  # The tip is at the left of the row, so it covers none of the rows under it
  t = only(p for p in popups(w) if p.key == :tooltip).scene
  @test t.left + t.width <= rect(stop(2)).left
  shot("levels-json-tip.png")
  # A click on a row goes to its level
  click(middle(rect(stop(2))))
  @test e.buf.view == :hex && K.level(e) == 2 && K.json_page(e.buf)
  @test startswith(e.buf.lines[1], "00000000  7b 22 6a 6f 62 22 3a 20")
  @test K.stop_tip(e, 2) == "The window shows the file's bytes in hexadecimal"
  @test K.stop_tip(e, 4) == "Go up 2 levels, to the tree of the file's values  ⌘E"
  shot("levels-json-hex.png")
  # The words beside the picture are longer at one level than at another. The menu stays where it is, under the mouse.
  @test slider() === l && rect(stop(4)).top == rect(mode()).top && under(rect(stop(4)))
  # The level is two rows down a menu of four, so the coloured rung is two thirds of the way down the ladder
  @test rung() == 4
  click(middle(rect(stop(1))))
  @test e.buf.view == :bits && K.level(e) == 1 && rung() == K.RUNGS
  # Each line has 6 bytes as bits, then the same bytes as characters
  @test e.buf.lines[1] == "00000000  01111011 00100010 01101010 01101111 01100010 00100010  {\"job\""
  @test e.buf.lines[2] == "00000006  00111010 00100000 00100010 01001011 01101001 01110100  : \"Kit"
  @test length(e.buf.lines) == cld(filesize(job), K.BITS_ROW)
  shot("levels-json-bits.png")
  # A click on the bottom row at the lowest level does nothing
  @test K.stop_tip(e, 1) == "The window shows the file's bits"
  click(middle(rect(stop(1))))
  @test e.buf.view == :bits
  click(middle(rect(stop(3))))
  @test e.buf.view == :text && startswith(e.buf.lines[1], "{\"job\"")
  shot("levels-json-text.png")
  click(middle(rect(stop(4))))
  @test e.buf.view == :file && K.level(e) == 4
  # A click on the top row at the highest level goes one level down
  click(middle(rect(stop(4))))
  @test e.buf.view == :text
  leave()
  # Between the highest level and the lowest, the top bar shows the ladder, with the rung of the level coloured
  @test slider() === nothing && icon() == "ladder" && rung() == 2
  shot("levels-json-rung.png")
  # The coloured rung is 2 high, in the accent colour, as the menu's is
  lit = named(K.describe(mode()), "Rung")
  @test lit !== nothing && lit.background.color == K.colours.accent && picture()[2] == (10px, true)
  # At the lowest level, the bottom rung is coloured
  K.file_level!(e, :bits); frames()
  @test K.level(e) == 1 && icon() == "ladder" && rung() == K.RUNGS
end

@testset "⌘E goes down from the tree, and up to it from any other level" begin
  K.file_level!(e, :file); frames()
  other()
  @test e.buf.view == :text
  other()
  @test e.buf.view == :file
  K.level!(e, 1); frames()
  @test e.buf.view == :bits
  other()
  @test e.buf.view == :file
end

@testset "a drag along the menu goes to each row that the mouse comes to" begin
  hover()
  press(middle(rect(stop(4))))
  @test e.buf.view == :text   # the click on the top row
  # The mouse moves a little on the top row, and the level stays
  at(middle(rect(stop(4))) .+ (2, 0))
  @test e.buf.view == :text
  at(middle(rect(stop(2))))
  @test e.buf.view == :hex
  at(middle(rect(stop(1))))
  @test e.buf.view == :bits
  at(middle(rect(stop(4))))
  @test e.buf.view == :file
  release()
  # With the button up, the mouse over a row changes nothing
  at(middle(rect(stop(2))))
  @test e.buf.view == :file
  leave()
end

@testset "a file that's read again stays at its level" begin
  K.level!(e, 2); frames()
  write(job, """{"job": "Bathroom"}\n""")
  K.READ[job] = 0.0   # as if the file's time had changed
  K.refresh!(e.buf); frames()
  @test e.buf.view == :hex && startswith(e.buf.lines[1], "00000000  7b 22 6a 6f 62 22 3a 20  22 42 61 74")
  K.level!(e, 1); frames()
  write(job, """{"job": "Laundry"}\n""")
  K.READ[job] = 0.0
  K.refresh!(e.buf); frames()
  @test e.buf.view == :bits && endswith(e.buf.lines[2], ": \"Lau")
end

@testset "the window stays at its place in the file from one level to the next" begin
  # 400 lines of 16 bytes each: line k of the text starts at byte 16(k - 1)
  long = file("long.json", "[\n" * join(("\"" * lpad(k, 12, '0') * "\"" for k in 2:399), ",\n") * "\n]\n")
  K.open!(e, long)
  frames(3)
  K.level!(e, 3); frames()
  @test e.buf.view == :text && e.buf.lines[101] == "\"000000000101\","
  top() = e.layout[findfirst(it -> it.top + it.tall > e.scroll.offset, e.layout)].first
  # Line 101 of the text is at the top of the window. It starts 1,586 bytes into the file.
  e.scroll.offset = K.item(e, 101).top; frames()
  @test top() == 101
  K.level!(e, 2); frames()
  @test e.buf.view == :hex && top() == 100 && startswith(e.buf.lines[100], "00000630") && endswith(e.buf.lines[100], ",.\"000000000101\"")
  K.level!(e, 1); frames()
  # Byte 1,584 is the first of a line of 6 bytes too
  @test e.buf.view == :bits && top() == 265 && startswith(e.buf.lines[265], "00000630")
  # That line starts two bytes before line 101 of the text, in line 100
  K.level!(e, 3); frames()
  @test e.buf.view == :text && top() == 100
  # In a narrow window the lines of bytes keep their columns, and the page scrolls sideways
  K.level!(e, 1); frames()
  @test !K.wraps(e) && all(it -> length(it.content.lines) == 1, e.layout[1:20])
  @test K.text_left(e) == K.PAGE_X
  # The tree shows from its top
  K.level!(e, 4); frames()
  @test e.buf.view == :file && e.scroll.offset == 0px
end

@testset "a file of text has three levels, and its text is the highest" begin
  K.open!(e, notes)
  frames(3)
  @test e.buf.view == :text && K.file_views(e.buf) == (:bits, :hex, :text)
  @test K.levels(e) == K.FILE_LEVELS && K.level(e) == 3 && !K.low(e) && icon() == "ladder"
  l = hover()
  @test length(l.stops) == 3 && rect(l).height == menu_h(3)
  @test K.stop_tip(e, 2) == "Go down a level, to the file's bytes in hexadecimal  ⌘E"
  @test K.stop_tip(e, 3) == "The window shows the file's text. A click goes down a level  ⌘E"
  shot("levels-text.png")
  click(middle(rect(stop(1))))
  @test e.buf.view == :bits && startswith(e.buf.lines[1], "00000000  01010011 01101111")
  click(middle(rect(stop(2))))
  @test e.buf.view == :hex && K.level(e) == 2 && length(l.stops) == 3
  # ⌘E goes back up to the text, and down again to the bytes
  other()
  @test e.buf.view == :text && e.buf.lines == ["Some notes.", ""]   # the file's lines, which the page changes
  other()
  @test e.buf.view == :hex
  click(middle(rect(stop(3))))
  @test e.buf.view == :text
  leave()
end

@testset "a CSV file has four levels, and its table is the highest" begin
  K.open!(e, prices)
  frames(3)
  @test e.buf.view == :file && K.sheet_page(e.buf) && K.file_views(e.buf) == K.FILE_VIEWS
  @test K.levels(e)[4] == "the file's table" && K.level(e) == 4 && icon() == "ladder"
  sheet = only(n for n in values(e.nodes) if n isa K.FileView && n.path == prices)
  sheet.table.sort = (2, :desc); frames()
  l = hover()
  @test length(l.stops) == 4
  @test K.stop_tip(e, 3) == "Go down a level, to the file's text  ⌘E"
  @test K.stop_tip(e, 4) == "The window shows the file's table. A click goes down a level  ⌘E"
  shot("levels-csv.png")
  click(middle(rect(stop(3))))
  @test e.buf.view == :text && e.buf.lines[1] == "Item,Price" && K.numbered(e.buf)
  @test K.stop_tip(e, 4) == "Go up a level, to the file's table  ⌘E"
  shot("levels-csv-text.png")
  click(middle(rect(stop(2))))
  @test e.buf.view == :hex && startswith(e.buf.lines[1], "00000000  49 74 65 6d 2c 50 72 69")
  click(middle(rect(stop(1))))
  @test e.buf.view == :bits
  # Back at the table, the rows are in the order that they were put in
  click(middle(rect(stop(4))))
  @test e.buf.view == :file && sheet.table.sort == (2, :desc)
  # A file that's read again while it shows its text goes on showing its text
  K.level!(e, 3); frames()
  write(prices, "Item,Price\nPaint,45\n")
  K.READ[prices] = 0.0
  K.refresh!(e.buf); frames()
  # A CSV file's text is yours to change, so it's the file's text exactly, with the line after its last line break
  @test e.buf.view == :text && e.buf.lines == ["Item,Price", "Paint,45", ""]
  leave()
end

@testset "a file with one way to show has no menu" begin
  # A file of bytes, and its bytes after the button showed them
  K.open!(e, blob)
  frames(3)
  @test e.buf.view == :file && isempty(K.file_views(e.buf)) && isempty(K.mode_part(e))
  K.hex!(e); frames()
  @test e.buf.view == :hex && isempty(K.file_views(e.buf)) && isempty(K.mode_part(e))
  # A file of code in a language that Ladder doesn't change shows as text, so it has the levels of a file of text.
  # A file of Julia code has levels of its own: test/julia_levels_test.jl has those.
  K.open!(e, code)
  frames(3)
  @test e.buf.view == :code && isempty(K.file_views(e.buf)) && K.levels(e) == K.CODE_LEVELS
end

close(w)

@testset "in a narrow window the top row of the menu stays under the mouse" begin
  # A closed window's editor draws nothing, so the narrow window has an editor of its own
  o = K.build_editor(file("prices-with-a-long-name.csv", "Item,Price\n" * join(("Thing $i,$i.50" for i in 1:400), "\n") * "\n"))
  n = Window(o, size=(640px, 600px))
  draw(k=2) = foreach(_ -> frame(n), 1:k)
  draw(3)
  r = rect(o.nodes[:mode])
  was = (r.left, r.top, r.width)
  spot = Vec2{px}(r.left + r.width / 2, r.top + r.height / 2)
  n.mouse = typeof(n.mouse)(spot...); onmouse(n, MouseMove(spot, n)); draw(1)
  sleep(2K.OPENS_IN); draw()
  l = o.nodes[K.LEVELS_KEY]
  @test l.open && K.openness(l) == 1 && length(l.stops) == 4
  row = rect(l.stops[end])
  @test (row.left + row.width, row.top) == (was[1] + was[3], was[2])
  # The menu is all in the window, under the bar
  s = rect(l)
  @test s.left + s.width <= 640px && s.top + s.height <= 600px
  # The right end of the bar is still in the window, with the button that opens the file in another app
  out = rect(o.nodes[:outside])
  @test out.left + out.width <= 640px
  close(n)
end
