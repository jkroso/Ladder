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
const HOLD_CMD = Sys.isapple() ? Keys.cmd : Keys.ctrl   # ⌘, which is Ctrl on Windows and Linux

const dir = mktempdir()
file(name, text) = (path = joinpath(dir, name); write(path, text); path)

const page = file("index.md", "# Files\n\nSome **bold** words.\n")
const job = file("job.json", """{"job": "Kitchen", "rooms": 3, "client": {"name": "Sam Lee"}}\n""")
const notes = file("notes.txt", "Some notes.\n")
const prices = file("prices.csv", "Item,Price\nPaint,42.50\nTimber,8\nNails,3.20\n")
const orders = file("orders.json", """[{"id": 1, "customer": {"name": "Sam Lee"}, "total": 120.5}, {"id": 2, "customer": {"name": "Ana Ruiz"}, "total": 80}]\n""")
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
other() = (w.keys |= HOLD_CMD; onkey(w, KeyPress{Keys.e}(0, w)); w.keys ⊻= HOLD_CMD; frames())
"Press ⌘⌥E"
beside() = (w.keys |= HOLD_CMD | Keys.opt; onkey(w, KeyPress{Keys.e}(0, w)); w.keys ⊻= HOLD_CMD | Keys.opt; frames(2))
"Show a file's bytes in hexadecimal the next time that the window goes down to them, whatever an earlier test left"
hex_next() = (K.state_of(e, K.BytesWay).view = :hex)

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
"The tag of way `k` in the row of level `i`, for a level that shows in more than one way"
tag(i, k) = stop(i).ways[k]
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
"True when each rung of the ladder in the top bar is as wide as the rails are apart, so none runs on past a rail, even the rung of a level that shows in more than one way"
even_rungs() = begin
  laid = K.describe(K.describe(mode()), (K.MODE_W, 28px))
  rungs = [(r.left, r.width) for r in laid_all(laid) if r isa K.ConcreteRect && r.height <= 2px]
  length(rungs) == K.RUNGS && all(==(first(rungs)), rungs)
end
"What the top bar shows while the menu is closed: \"ladder\" for a ladder with its rungs as far apart as the menu's are"
icon() = first.(picture()) == [6px, 10px, 14px, 18px, 22px] ? "ladder" : nothing
"The words in `node`'s layout"
words(node, out=String[]) = (node isa K.Text ? push!(out, node.content) : node isa K.GeometricUI && foreach(n -> words(n, out), node.children); out)
"The name in the row of level `i`"
name(i) = join(words(K.describe(stop(i))))
"The names on the tags in the row of level `i`, from the rung: one, or one for each way that the level shows in"
names(i) = isempty(stop(i).ways) ? [name(i)] : [join(words(K.describe(t))) for t in stop(i).ways]
"The menu's height with `n` rows"
menu_h(n) = n * 28px
"The menu's width. K.menu_w is the sidebar's width, which window/tabs.jl exports with the same name."
menu_w(e) = parentmodule(K.level_rung).menu_w(e)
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
"True when the tag of way `k` in the row of level `i` is filled with the accent colour"
filled(i, k) = named(K.describe(tag(i, k)), "Tag").background.color == K.colours.accent
"True when a tag in the row of level `i` is filled with the accent colour, as the tag of the window's level is"
filled(i) = isempty(stop(i).ways) ? named(K.describe(stop(i)), "Tag").background.color == K.colours.accent : any(k -> filled(i, k), eachindex(stop(i).ways))
"True when the tag of way `k` in the row of level `i` has the ring round it, as the tag of the level of the part under the caret has"
ringed(i, k) = named(K.describe(tag(i, k)), "Tag").shadow.spread > 0px
"True when a tag in the row of level `i` has the ring round it"
ringed(i) = isempty(stop(i).ways) ? named(K.describe(stop(i)), "Tag").shadow.spread > 0px : any(k -> ringed(i, k), eachindex(stop(i).ways))
"The coloured rung of the ladder in the top bar that's for the part under the caret, counted from the top, or nothing when none is: there's one while that part is under the view"
caret_rung() = begin
  laid = K.describe(K.describe(mode()), (K.MODE_W, 28px))
  findfirst(last, sort([(r.top + r.height / 2 - laid.top, r.from.name == "Caret rung") for r in laid_all(laid) if r isa K.ConcreteRect && r.width == 8px]))
end
"The rungs of the ladder in the top bar that are coloured, counted from the top"
lit() = findall(last.(picture()))
"Press the right button of the mouse at `place`, and let it go"
right(place) = (at(place); w.keys |= Keys.mouse_right; onkey(w, KeyPress{Keys.mouse_right}(0, w)); w.keys ⊻= Keys.mouse_right; onkey(w, KeyRelease{Keys.mouse_right}(0, w)); frames())
"The rung of the ladder in the top bar that's coloured, counted from the top, or nothing when none is"
rung() = (r = findfirst(last.(picture())); r === nothing || @assert r == K.level_rung(e); r)
"True while the menu is in the window, as it is while it closes"
dropped() = any(p -> p.key == K.LEVELS_KEY, popups(w))
"What the page shows the file at `path` with"
fileview(path) = only(n for n in values(e.nodes) if n isa K.FileView && n.path == path)
"What the window made to show the file at `path` as a :tree or as a :chart"
made(kind, path) = K.state_of(e, K.WaysMade).parts[(kind, path)]
"What the tooltip says, or nothing when there's none"
tip() = (found = [p for p in popups(w) if p.key == :tooltip]; isempty(found) ? nothing : only(found).content.content.children[1].content)

# A button that code from the startup page puts in the top bar. It's before the picture.
K.BAR_PARTS[:levels_test] = e -> (K.button(e, :levels_test, "star"),)
frames()
"Where the button before the picture is"
before() = rect(e.nodes[:levels_test])

@testset "a Markdown file has three levels, and the menu has a row for each" begin
  @test slider() === nothing && !dropped() && icon() == "ladder"
  # The view and the part under the caret are both at the highest level
  @test K.levels(e) == K.MD_LEVELS && K.level(e) == 3 && K.caret_level(e) == 3 && !K.low(e)
  # At the highest level, no rung of the ladder is coloured
  @test rung() === nothing && caret_rung() === nothing && isempty(lit())
  # The file's bytes show in two ways, but the bottom rung of the ladder is as wide as the others
  @test even_rungs()
  m, b = place(rect(mode())), place(before())
  # The outline is open, so the ladder is at the page's right edge, 8px from the outline, and its menu drops down over
  # the page. The button lies over the outline.
  edge = 1000px - K.right_w(e)
  @test K.outline_side(e) && K.right_opened(e) == 1 && m[1] + m[3] == edge - 8px && b[1] >= edge
  l = hover()
  @test l isa K.Levels && length(l.stops) == 3 && dropped()
  # The menu drops down from the picture over the page. Its right end is the picture's, and its top row is on the
  # picture. Nothing in the bar moves: the button before the picture stays.
  s = rect(l)
  @test s.left + s.width == m[1] + m[3] && s.top == m[2] && s.width == menu_w(e) && s.height == menu_h(3)
  @test rect(stop(3)).top == m[2] && rect(stop(3)).height == m[4] && under(rect(stop(3)))
  @test rect(stop(2)).top == m[2] + m[4] && all(i -> under(rect(stop(i))), 1:2)
  @test issorted([rect(stop(i)).top for i in 1:3], rev=true)
  @test place(before()) == b
  # Each row has a tag with the name of its level. The file's bytes are one level that shows in two ways, so its
  # row has a tag for each, side by side. The tag of the view's level is filled. The tag of the level of the part
  # under the caret has a ring round it, and that's the same tag.
  @test [names(i) for i in 3:-1:1] == [["Graphics"], ["Text"], ["Hex", "Bits"]]
  @test filled(3) && !any(filled, 1:2) && isempty(icons(K.describe(stop(3))))
  @test ringed(3) && !any(ringed, 1:2)
  # Each tag is against its rung, and the widest row of tags is at the menu's left end
  ends(i) = begin
    laid = K.describe(K.describe(stop(i)), (s.width, 28px))
    t = laid_named(laid, "Tag")
    (t.left - laid.left, t.left + t.width - laid.left)
  end
  @test all(i -> ends(i)[2] == s.width - K.MODE_W - K.TAG_LINK, 2:3) && ends(1)[1] == 0px
  # The first way is nearest the rung, and the line from the rung runs on to the tag of the next way
  hex, bits, row = rect(tag(1, 1)), rect(tag(1, 2)), rect(stop(1))
  @test hex.left + hex.width == row.left + row.width - K.MODE_W - K.TAG_LINK
  @test bits.left + bits.width == hex.left - K.TAG_LINK && bits.left == s.left && bits.top == hex.top
  # The rungs are 4px apart. The tags hang from the rungs in the middles of the rows, and the six rungs between
  # those have no tag. The top row has the rungs that the picture has, where it has them, so nothing moves as the
  # menu opens. The ladder ends two rungs past the bottom rung with a tag too.
  @test rungs(3) == [6px, 10px, 14px, 18px, 22px, 26px] && rungs(3)[1:K.RUNGS] == first.(picture())
  @test rungs(2) == [2px, 6px, 10px, 14px, 18px, 22px, 26px]
  @test rungs(1) == [2px, 6px, 10px, 14px, 18px, 22px]
  shot("levels-page.png")
  # The mouse is over the ladder. The view is at its level, so its tip says what the window shows, and what a click on it does:
  # it takes the whole page down. ⌘E takes only the part under the caret down, so neither tip names it.
  @test K.stop_tip(e, 3) == "The window shows the graphics that the text makes. A click goes down a level, to the file's text"
  @test K.tip(mode()) == "Go down a level, to the file's text"
  # The row under it is of the file's text. A click takes the view there, and a right click only the part under the caret, as ⌘E does.
  @test K.stop_tip(e, 2) == "Go down a level, to the file's text. A right click shows only the text of the part with the caret  ⌘E"
  # The row of the bytes says the way that they would show in, and the tag of each way says its own
  @test K.stop_tip(e, 1) == "Go down 2 levels, to the file's bytes in hexadecimal" == K.way_tip(e, 1, 1)
  @test K.way_tip(e, 1, 2) == "Go down 2 levels, to the file's bits"
  # A click where the picture was takes the whole page down to the file's text, as a click on the picture does, and another brings it up
  click(middle(m))
  @test !e.plain && e.buf.view == :text && K.level(e) == 2 && K.caret_level(e) == 2 && w.focus === e
  click(middle(m))
  @test !e.plain && e.buf.view == :markdown && K.level(e) == 3 && K.caret_level(e) == 3 && w.focus === e
  # ⌘E takes only the part under the caret down a level, and the view stays
  other()
  @test e.plain && e.buf.view == :markdown && K.level(e) == 3 && K.caret_level(e) == 2 && K.low(e) && w.focus === e
  @test slider() === l   # the mouse is still over it
  # The view's tag is still the filled one, and the ring is round the tag of the text. Two levels are chosen, so two
  # rungs are coloured: the top one, for the view, and the middle one, for the text, as it's the middle level of three.
  @test icon() == "ladder" && rung() == 1 && caret_rung() == 3 == K.level_rung(e, 2) && lit() == [1, 3]
  @test filled(3) && !filled(2) && ringed(2) && !ringed(3) && !ringed(1)
  shot("levels-page-caret.png")
  @test K.stop_tip(e, 3) == "The part with the caret shows its text. A click shows it as graphics again  ⌘E"
  @test K.tip(mode()) == "Show the part with the caret as graphics again  ⌘E"
  @test K.stop_tip(e, 2) == "The part with the caret shows its text. A click goes down a level, to the file's text"
  click(middle(m))
  @test !e.plain && K.level(e) == 3 && K.caret_level(e) == 3 && isempty(lit()) && ringed(3)
  # A right click on the row of the text takes only the part under the caret there. Another does nothing, since it's there.
  right(middle(rect(stop(2))))
  @test e.plain && e.buf.view == :markdown && K.level(e) == 3 && K.caret_level(e) == 2 && w.focus === e
  right(middle(rect(stop(2))))
  @test e.plain && e.buf.view == :markdown && K.caret_level(e) == 2
  # A right click on the top row brings it up again
  right(middle(rect(stop(3))))
  @test !e.plain && K.caret_level(e) == 3
  # A part of a page has no bytes of its own to show, so a right click on the row of the bytes does nothing
  right(middle(rect(tag(1, 1))))
  @test !e.plain && e.buf.view == :markdown && K.caret_level(e) == 3
  # A click on the top row brings up a part that a right click took down
  right(middle(rect(stop(2))))
  click(middle(rect(stop(3))))
  @test !e.plain && K.caret_level(e) == 3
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
  click(middle(rect(stop(2))))
  # The text has no outline. While the menu is open, the ladder stays where it was, so the menu stays under the mouse.
  @test !K.outline_side(e) && slider() === l && place(rect(mode())) == was
  # The page's text is the file's lines as code, with their numbers. It's the same lines, with the caret where it was.
  # The part under the caret went down with the view.
  @test e.buf === b && b.view == :text && K.level(e) == 2 && K.caret_level(e) == 2 && K.numbered(b) && K.levels(e) == K.MD_LEVELS
  @test b.lines == ["# Files", "", "Some **bold** words.", ""] && b.caret == (3, 2) && K.writes(b) && !K.dirty(b)
  # One level down of three, so the middle rung of the ladder is coloured, and no other. The tag of the text is filled, with the ring round it.
  @test icon() == "ladder" && rung() == 3 && caret_rung() === nothing && lit() == [3] && filled(2) && !any(filled, (1, 3)) && ringed(2) && !ringed(3)
  @test K.stop_tip(e, 2) == "The window shows the file's text"
  # ⌘E goes up to the graphics from any level under them
  @test K.stop_tip(e, 3) == "Go up a level, to the graphics that the text makes  ⌘E" == K.tip(mode())
  # The part under the caret is never over the view, so a right click on the top row does nothing
  right(middle(rect(stop(3))))
  @test b.view == :text && K.level(e) == 2 && K.caret_level(e) == 2
  shot("levels-md-text.png")
  # A change to the text is a change to the page. It isn't written to the file until the page writes it.
  K.edit!(b, (3, 0), (3, 0), "Very "); frames()
  @test K.dirty(b) && b.lines[3] == "Very Some **bold** words."
  # A click on the top row takes the view up, and the part under the caret with it
  click(middle(rect(stop(3))))
  @test b.view == :markdown && !e.plain && K.level(e) == 3 && K.caret_level(e) == 3 && K.dirty(b) && b.lines[3] == "Very Some **bold** words."
  # ⌘Z undoes it there, and ⌘⇧Z does it again
  K.undo!(b)
  @test b.lines[3] == "Some **bold** words."
  K.redo!(b); frames()
  @test b.lines[3] == "Very Some **bold** words."
  # The bytes are the file's, so the page writes its change first
  click(middle(rect(tag(1, 1))))
  @test b.view == :hex && K.level(e) == 1 && !K.dirty(b) && rung() == K.RUNGS && filled(1, 1) && !filled(1, 2)
  @test ringed(1, 1) && !ringed(1, 2) && K.caret_level(e) == 1
  @test read(page, String) == "# Files\n\nVery Some **bold** words.\n"
  @test startswith(b.lines[1], "23 20 46 69 6c 65 73 0a")
  # The bits are the same level, so the same rung is coloured
  click(middle(rect(tag(1, 2))))
  @test b.view == :bits && K.level(e) == 1 && rung() == K.RUNGS && startswith(b.lines[1], "00100011 00100000")
  @test filled(1, 2) && !filled(1, 1) && ringed(1, 2) && !ringed(1, 1)
  shot("levels-md-bits.png")
  # From the bytes, the page reads the file again, and all of it shows as graphics
  click(middle(rect(stop(3))))
  @test b.view == :markdown && !e.plain && K.level(e) == 3 && b.lines == ["# Files", "", "Very Some **bold** words.", ""] && !K.dirty(b)
  # A step down to the bytes shows them as they last showed
  K.level!(e, 1); frames()
  @test b.view == :bits
  other()
  @test b.view == :markdown && !e.plain && K.level(e) == 3
  # A right click on the row of the text takes the part under the caret down, not the view
  right(middle(rect(stop(2))))
  @test b.view == :markdown && e.plain && K.level(e) == 3 && K.caret_level(e) == 2
  # With that part down, a click on the row of the text takes the view down to it
  click(middle(rect(stop(2))))
  @test b.view == :text && K.level(e) == 2 && K.caret_level(e) == 2
  # And a click on the top row brings both up, though the part under the caret was down before
  click(middle(rect(stop(3))))
  @test b.view == :markdown && !e.plain && K.caret_level(e) == 3
  # ⌘E takes the part under the caret down and up again, and the view stays
  other()
  @test e.plain && b.view == :markdown && K.level(e) == 3
  other()
  @test !e.plain && b.view == :markdown
  leave()
  # Once the menu has closed, the ladder of the text goes to the right end of the bar, as there's no outline
  K.level!(e, 2); frames(2)
  @test rect(mode()).left > 1000px - K.right_w(e)
  K.level!(e, 3); frames(2)
  @test place(rect(mode())) == was
end

@testset "a Markdown file stays at its place in the file from one level to the next" begin
  long = file("long.md", join(("Line " * lpad(k, 4, '0') for k in 1:200), "\n\n") * "\n")
  K.open!(e, long)
  frames(3)
  top() = e.layout[findfirst(it -> it.top + it.tall > e.scroll.offset, e.layout)].first
  e.scroll.offset = K.item(e, 101).top; frames()
  @test e.buf.view == :markdown && top() == 101 && e.buf.lines[101] == "Line 0051"
  K.level!(e, 2); frames()
  @test e.buf.view == :text && top() == 101
  K.way!(e, 1, 1); frames()
  # Line 101 starts 550 bytes into the file, in line 35 of the bytes
  @test e.buf.view == :hex && top() == 35
  K.level!(e, 3); frames()
  @test e.buf.view == :markdown && top() in 99:101
  # The part under the caret goes down and up, and the page stays at its place
  K.caret_level!(e, 2); frames()
  @test e.buf.view == :markdown && e.plain && top() in 99:101
  K.level!(e, 3); frames()
  @test !e.plain && top() in 99:101
  K.open!(e, page); frames(3)
end

@testset "the menu closes into the picture, and opens again from where it is" begin
  b = place(before())
  l = hover()
  away()
  # Half way through the closing, the menu is still there, shorter, and nothing in the bar has moved
  sleep(K.OPENS_IN / 2); frames()
  full = menu_h(3)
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

@testset "a JSON file has three levels, and its tree is the highest" begin
  K.open!(e, job)
  frames(3)
  hex_next()
  @test e.buf.view == :file && K.levels(e) == (K.FILE_LEVELS..., "the tree of the file's values") && K.level(e) == 3 && icon() == "ladder"
  @test rung() === nothing   # the highest level has no mark
  # Its values show in three ways and its bytes in two, but no rung is longer than the others
  @test even_rungs()
  l = hover()
  @test length(l.stops) == 3
  @test rect(l).width == menu_w(e) && rect(l).height == menu_h(3)
  # The rows are in the order of their levels, from the highest at the top down to the lowest
  @test issorted([rect(stop(i)).top for i in 1:3], rev=true) && all(i -> under(rect(stop(i))), 1:3)
  @test [names(i) for i in 3:-1:1] == [["Tree", "Table", "Chart"], ["Text"], ["Hex", "Bits"]]
  @test filled(3, 1) && !filled(3, 2) && !filled(3, 3) && !any(filled, 1:2)
  # The top row lies on the top bar, so its tags have the page's colour behind them, and the words of the bar don't
  # show in the gaps between the tags. The row of the bytes lies on the page, with nothing behind its tags.
  top = K.describe(K.describe(stop(3)), (rect(l).width, 28px))
  back = laid_named(top, "Tags")
  @test back.from.background.color == K.colours.bg && back.left == top.left && back.height == 28px
  @test back.width == rect(l).width - K.MODE_W
  @test named(K.describe(stop(1)), "Tags") === nothing
  @test rungs(3) == [6px, 10px, 14px, 18px, 22px, 26px] && rungs(2) == [2px, 6px, 10px, 14px, 18px, 22px, 26px]
  @test rungs(1) == [2px, 6px, 10px, 14px, 18px, 22px]
  shot("levels-json-tree.png")
  @test K.way_tip(e, 1, 2) == "Go down 2 levels, to the file's bits"
  @test K.stop_tip(e, 1) == "Go down 2 levels, to the file's bytes in hexadecimal"
  @test K.stop_tip(e, 2) == "Go down a level, to the file's text  ⌘E"
  @test K.stop_tip(e, 3) == "The window shows the tree of the file's values. A click goes down a level  ⌘E" == K.way_tip(e, 3, 1)
  # The mouse over a tag shows its tip
  at(middle(rect(tag(1, 2))))
  @test tip() == K.way_tip(e, 1, 2)
  at(middle(rect(tag(1, 1))))
  @test tip() == K.stop_tip(e, 1)
  # The tip is at the left of the row's tags, so it covers none of the rows under it
  t = only(p for p in popups(w) if p.key == :tooltip).scene
  @test t.left + t.width <= rect(tag(1, 2)).left
  shot("levels-json-tip.png")
  at(middle(rect(stop(2))))
  @test tip() == K.stop_tip(e, 2)
  # A click on a tag goes to its level, in its way
  click(middle(rect(tag(1, 1))))
  @test e.buf.view == :hex && K.level(e) == 1 && K.json_page(e.buf)
  @test startswith(e.buf.lines[1], "7b 22 6a 6f 62 22 3a 20")
  @test K.stop_tip(e, 1) == "The window shows the file's bytes in hexadecimal"
  @test K.way_tip(e, 1, 2) == "Show the file's bits  ⌘⌥E"
  @test K.stop_tip(e, 3) == "Go up 2 levels, to the tree of the file's values  ⌘E"
  @test K.way_tip(e, 3, 2) == "Go up 2 levels, to the file's values as a table"
  shot("levels-json-hex.png")
  # The words beside the picture are longer at one level than at another. The menu stays where it is, under the mouse.
  @test slider() === l && rect(stop(3)).top == rect(mode()).top && under(rect(stop(3)))
  # The bytes are the lowest level, so the bottom rung is coloured
  @test rung() == K.RUNGS
  click(middle(rect(tag(1, 2))))
  @test e.buf.view == :bits && K.level(e) == 1 && rung() == K.RUNGS
  # Each line has 6 bytes as bits, then the same bytes as characters
  @test e.buf.lines[1] == "01111011 00100010 01101010 01101111 01100010 00100010  {\"job\""
  @test e.buf.lines[2] == "00111010 00100000 00100010 01001011 01101001 01110100  : \"Kit"
  @test length(e.buf.lines) == cld(filesize(job), K.BITS_ROW)
  shot("levels-json-bits.png")
  # A click on the tag of what the window shows does nothing under the highest level
  @test K.stop_tip(e, 1) == "The window shows the file's bits" == K.way_tip(e, 1, 2)
  click(middle(rect(tag(1, 2))))
  @test e.buf.view == :bits
  click(middle(rect(stop(2))))
  @test e.buf.view == :text && startswith(e.buf.lines[1], "{\"job\"")
  shot("levels-json-text.png")
  click(middle(rect(tag(3, 1))))
  @test e.buf.view == :file && K.level(e) == 3
  # A click on the tag of what the window shows at the highest level goes one level down, as a click on the picture does
  click(middle(rect(tag(3, 1))))
  @test e.buf.view == :text
  leave()
  # Between the highest level and the lowest, the top bar shows the ladder, with the rung of the level coloured
  @test slider() === nothing && icon() == "ladder" && rung() == 3
  shot("levels-json-rung.png")
  # The coloured rung is 2 high, in the accent colour, as the menu's is
  lit = named(K.describe(mode()), "Rung")
  @test lit !== nothing && lit.background.color == K.colours.accent && picture()[3] == (14px, true)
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

@testset "a drag along the menu goes to each row and each tag that the mouse comes to" begin
  hover()
  press(middle(rect(tag(3, 1))))
  @test e.buf.view == :text   # the click on the tag of the tree, at the highest level
  # The mouse moves a little on the tag, and the level stays
  at(middle(rect(tag(3, 1))) .+ (2, 0))
  @test e.buf.view == :text
  at(middle(rect(tag(1, 1))))
  @test e.buf.view == :hex
  # Along the row of the bytes, the drag goes from one way to the other
  at(middle(rect(tag(1, 2))))
  @test e.buf.view == :bits
  at(middle(rect(tag(1, 1))))
  @test e.buf.view == :hex
  at(middle(rect(stop(2))))
  @test e.buf.view == :text
  at(middle(rect(tag(3, 2))))
  @test e.buf.view == :file && K.top_way(e) == :table
  at(middle(rect(tag(3, 1))))
  @test e.buf.view == :file && K.top_way(e) == :tree
  release()
  # With the button up, the mouse over a tag changes nothing
  at(middle(rect(tag(1, 1))))
  @test e.buf.view == :file
  leave()
end

@testset "a file that's read again stays at its level" begin
  K.way!(e, 1, 1); frames()
  write(job, """{"job": "Bathroom"}\n""")
  e.buf.disk_at = 0.0   # as if the file's time had changed
  K.refresh!(e.buf); frames()
  @test e.buf.view == :hex && startswith(e.buf.lines[1], "7b 22 6a 6f 62 22 3a 20  22 42 61 74")
  K.way!(e, 1, 2); frames()
  write(job, """{"job": "Laundry"}\n""")
  e.buf.disk_at = 0.0
  K.refresh!(e.buf); frames()
  @test e.buf.view == :bits && endswith(e.buf.lines[2], ": \"Lau")
end

@testset "the window stays at its place in the file from one level to the next" begin
  # 400 lines of 16 bytes each: line k of the text starts at byte 16(k - 1)
  long = file("long.json", "[\n" * join(("\"" * lpad(k, 12, '0') * "\"" for k in 2:399), ",\n") * "\n]\n")
  K.open!(e, long)
  frames(3)
  K.level!(e, 2); frames()
  @test e.buf.view == :text && e.buf.lines[101] == "\"000000000101\","
  top() = e.layout[findfirst(it -> it.top + it.tall > e.scroll.offset, e.layout)].first
  # Line 101 of the text is at the top of the window. It starts 1,586 bytes into the file.
  e.scroll.offset = K.item(e, 101).top; frames()
  @test top() == 101
  K.way!(e, 1, 1); frames()
  @test e.buf.view == :hex && top() == 100 && endswith(e.buf.lines[100], ",.\"000000000101\"")
  K.way!(e, 1, 2); frames()
  # Byte 1,584 is the first of a line of 6 bytes too
  @test e.buf.view == :bits && top() == 265
  # That line starts two bytes before line 101 of the text, in line 100
  K.level!(e, 2); frames()
  @test e.buf.view == :text && top() == 100
  # In a narrow window the lines of bytes keep their columns, and the page scrolls sideways
  K.level!(e, 1); frames()
  @test !K.wraps(e) && all(it -> length(it.content.lines) == 1, e.layout[1:20])
  @test K.text_left(e) == K.PAGE_X
  # The tree shows from its top
  K.level!(e, 3); frames()
  @test e.buf.view == :file && e.scroll.offset == 0px
end

@testset "a file of text has two levels, and its text is the higher" begin
  K.open!(e, notes)
  frames(3)
  hex_next()
  @test e.buf.view == :text && K.file_views(e.buf) == (:bits, :hex, :text)
  @test K.levels(e) == K.FILE_LEVELS && K.level(e) == 2 && !K.low(e) && icon() == "ladder"
  @test even_rungs()
  l = hover()
  @test length(l.stops) == 2 && rect(l).height == menu_h(2)
  @test [names(i) for i in 2:-1:1] == [["Text"], ["Hex", "Bits"]]
  @test K.stop_tip(e, 1) == "Go down a level, to the file's bytes in hexadecimal  ⌘E"
  @test K.stop_tip(e, 2) == "The window shows the file's text. A click goes down a level  ⌘E"
  shot("levels-text.png")
  click(middle(rect(tag(1, 2))))
  @test e.buf.view == :bits && startswith(e.buf.lines[1], "01010011 01101111")
  click(middle(rect(tag(1, 1))))
  @test e.buf.view == :hex && K.level(e) == 1 && length(l.stops) == 2
  # ⌘E goes back up to the text, and down again to the bytes
  other()
  @test e.buf.view == :text && e.buf.lines == ["Some notes.", ""]   # the file's lines, which the page changes
  other()
  @test e.buf.view == :hex
  click(middle(rect(stop(2))))
  @test e.buf.view == :text
  leave()
end

@testset "a file's bytes show in hexadecimal or as bits, and ⌘⌥E goes from one to the other" begin
  @test K.ways(e, 1) == K.BYTE_WAYS && K.ways(e, 2) == () && K.way(e, 2) == 1
  K.level!(e, 1); frames()
  b = e.buf
  @test b.view == :hex && K.way(e, 1) == 1
  # The mark is on byte 5 of the file, counted from 0. It stays on that byte as the bytes show the other way.
  b.caret = b.anchor = K.byte_place(b, 5)
  beside()
  @test b.view == :bits && K.way(e, 1) == 2 && K.level(e) == 1 && K.byte_at(b, b.caret) == 5 && !K.selecting(b)
  beside()
  @test b.view == :hex && K.way(e, 1) == 1 && b.caret == K.byte_place(b, 5)
  # Bytes that are selected stay selected
  b.anchor, b.caret = K.byte_place(b, 2), K.byte_place(b, 9, after=true)
  beside()
  @test b.view == :bits && b.anchor == K.byte_place(b, 2) && b.caret == K.byte_place(b, 9, after=true)
  # A step up and a step down again shows the bits, as the bytes last showed. So does a window that reads another file.
  other()
  @test b.view == :text
  other()
  @test b.view == :bits
  K.open!(e, job); frames(3)
  K.level!(e, 1); frames()
  @test e.buf.view == :bits
  K.way!(e, 1, 1); frames()
  @test e.buf.view == :hex
  # A level with one way to show stays as it is
  K.level!(e, 2); frames()
  beside()
  @test e.buf.view == :text
  K.open!(e, notes); frames(3)
end

@testset "a CSV file has three levels, and its table is the highest" begin
  K.open!(e, prices)
  frames(3)
  @test e.buf.view == :file && K.sheet_page(e.buf) && K.file_views(e.buf) == K.FILE_VIEWS
  @test K.levels(e)[3] == "the file's table" && K.level(e) == 3 && icon() == "ladder"
  sheet = fileview(prices)
  sheet.table.sort = (2, :desc); frames()
  l = hover()
  @test length(l.stops) == 3
  # Its table is the second of its three ways, so the second tag from the rung is the filled one
  @test names(3) == ["Tree", "Table", "Chart"] && filled(3, 2) && !filled(3, 1) && !filled(3, 3)
  @test K.stop_tip(e, 2) == "Go down a level, to the file's text  ⌘E"
  @test K.stop_tip(e, 3) == "The window shows the file's table. A click goes down a level  ⌘E"
  shot("levels-csv.png")
  click(middle(rect(stop(2))))
  @test e.buf.view == :text && e.buf.lines[1] == "Item,Price" && K.numbered(e.buf)
  @test K.stop_tip(e, 3) == "Go up a level, to the file's table  ⌘E"
  shot("levels-csv-text.png")
  click(middle(rect(tag(1, 1))))
  @test e.buf.view == :hex && startswith(e.buf.lines[1], "49 74 65 6d 2c 50 72 69")
  click(middle(rect(tag(1, 2))))
  @test e.buf.view == :bits
  # Back at the table, the rows are in the order that they were put in
  click(middle(rect(tag(3, 2))))
  @test e.buf.view == :file && sheet.table.sort == (2, :desc)
  # A file that's read again while it shows its text goes on showing its text
  K.level!(e, 2); frames()
  write(prices, "Item,Price\nPaint,45\n")
  e.buf.disk_at = 0.0
  K.refresh!(e.buf); frames()
  # A CSV file's text is yours to change, so it's the file's text exactly, with the line after its last line break
  @test e.buf.view == :text && e.buf.lines == ["Item,Price", "Paint,45", ""]
  leave()
  write(prices, "Item,Price\nPaint,42.50\nTimber,8\nNails,3.20\n")
  e.buf.disk_at = 0.0
  K.refresh!(e.buf); frames()
end

@testset "a JSON file's values show as a tree, as a table or as a chart" begin
  K.open!(e, orders)
  frames(3)
  @test K.ways(e, 3) == K.JSON_WAYS && K.way(e, 3) == 1 && K.top_way(e) == :tree
  v = fileview(orders)
  @test v.viewer isa K.JSONTree && rect(v.viewer) !== nothing
  l = hover()
  @test K.way_tip(e, 3, 2) == "Show the file's values as a table  ⌘⌥E" && K.way_tip(e, 3, 3) == "Show the file's values as a chart"
  # A click on Table shows a row for each thing in the file's list, with a column for each key
  click(middle(rect(tag(3, 2)))); frames(2)
  @test e.buf.view == :file && K.level(e) == 3 && K.way(e, 3) == 2 && filled(3, 2) && !filled(3, 1)
  @test v.table isa K.FileSheet && v.table.table.rows == [["id", "customer.name", "total"], ["1", "Sam Lee", "120.5"], ["2", "Ana Ruiz", "80"]]
  @test rect(v.viewer) === nothing && endswith(e.buf.about, "2 rows")
  @test K.stop_tip(e, 3) == "The window shows the file's values as a table. A click goes down a level  ⌘E"
  # The table is only shown: a JSON file is changed in its text
  @test !K.sheet_edits(v)
  shot("levels-json-table.png")
  # A click on Chart draws the columns of numbers
  click(middle(rect(tag(3, 3)))); frames(2)
  c = made(:chart, orders)
  @test K.way(e, 3) == 3 && c isa K.ChartView && rect(c) !== nothing && filled(3, 3)
  @test [s.name for s in K.shown!(c).series] == ["id", "total"] && K.shown!(c).labels == ["Sam Lee", "Ana Ruiz"]
  shot("levels-json-chart.png")
  leave()
  # ⌘⌥E goes to the next way, and from the last to the first
  beside()
  @test K.top_way(e) == :tree && rect(v.viewer) !== nothing
  beside()
  @test K.top_way(e) == :table
  # A step down and a step up again shows the table, as the values last showed
  other()
  @test e.buf.view == :text
  other()
  @test e.buf.view == :file && K.top_way(e) == :table && K.level(e) == 3
  # From a level under them, a tag of the top row goes up to the values in its way
  K.level!(e, 2); frames()
  K.way!(e, 3, 3); frames(2)
  @test e.buf.view == :file && K.top_way(e) == :chart
  # The chart keeps a change to its settings, as it has no block of a page to write it in
  K.act!(c, (:kind, :lines), w); frames(2)
  @test c.spec.kind == :lines && made(:chart, orders) === c && isempty(K.shown!(c).problem)
  # The window keeps the way of each file. Another file starts in the way of its kind.
  K.open!(e, job); frames(3)
  @test K.top_way(e) == :tree
  K.open!(e, orders); frames(3)
  @test K.top_way(e) == :chart
  # A file that changes shows its new values
  write(orders, """[{"id": 7, "customer": {"name": "Jo Park"}, "total": 9}]\n""")
  frames(2)
  @test [s.name for s in K.shown!(made(:chart, orders)).series] == ["id", "total"] && K.shown!(made(:chart, orders)).labels == ["Jo Park"]
  K.way!(e, 3, 2); frames(2)
  @test v.table.table.rows == [["id", "customer.name", "total"], ["7", "Jo Park", "9"]]
  K.way!(e, 3, 1); frames(2)
end

@testset "a CSV file's rows show as a tree or as a chart, and its table changes the file" begin
  K.open!(e, prices)
  frames(3)
  @test K.ways(e, 3) == K.TABLE_WAYS && K.way(e, 3) == 2 && K.top_way(e) == :table
  v = fileview(prices)
  # The tree has a thing for each row under the headings. A cell that's written as a number is a number.
  K.way!(e, 3, 1); frames(2)
  t = made(:tree, prices)
  @test t isa K.JSONTree && rect(t) !== nothing && length(t.root) == 3 && endswith(e.buf.about, "3 items")
  @test t.root[1].keys == ["Item", "Price"] && t.root[1].values[1] == "Paint" && K.json_copy(t.root[1].values[2]) == "42.50"
  @test K.stop_tip(e, 3) == "The window shows the file's rows as a tree. A click goes down a level  ⌘E"
  shot("levels-csv-tree.png")
  # A change to the table shows in the tree and in the chart
  K.way!(e, 3, 2); frames(2)
  K.put_cell!(v, 2, 2, "50"); frames(2)
  K.way!(e, 3, 1); frames(2)
  @test K.json_copy(made(:tree, prices).root[1].values[2]) == "50"
  K.way!(e, 3, 3); frames(2)
  c = made(:chart, prices)
  d = K.shown!(c)
  @test rect(c) !== nothing && [s.name for s in d.series] == ["Price"] && d.labels == ["Paint", "Timber", "Nails"] && d.series[1].values[1] == 50
  shot("levels-csv-chart.png")
  # ⌘Z takes the change back, in whichever way the rows show
  K.undo_page!(e); frames(2)
  @test K.shown!(c).series[1].values[1] == 42.5
  K.way!(e, 3, 2); frames(2)
  @test v.table.table.rows[2] == ["Paint", "42.50"]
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
  @test l.open && K.openness(l) == 1 && length(l.stops) == 3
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
