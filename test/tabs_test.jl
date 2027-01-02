# Tests for the tabs at the top of the sidebar: each file that shows stays open
# as a tab until ⌘W closes it. See "the files that are open, as tabs" and
# "closing a file" in windows.jl. Run them with `julia -O0 --project=. test/tabs_test.jl`.
# They click and press keys in windows that aren't on the screen.

@use "../main" => K
@use Test: @test, @testset
@use "github.com/jkroso/MiniFB.jl" KeyPress MouseMove Keys onkey onmouse
@use "github.com/jkroso/UI.jl" rect frame save_png
@use "github.com/jkroso/UI.jl/Interface/testing" pixels
@use GeometryBasics: Vec2
@use "./drive" drive middle
@use "../folders/file_changes" => Changes
const HOLD_CMD = Sys.isapple() ? Keys.cmd : Keys.ctrl   # ⌘, which is Ctrl on Windows and Linux

const px = K.px
const cmd, opt = Keys.cmd, Keys.opt

const dir = mktempdir()
# The settings and the place that these tests keep go to files of their own, not to the ones that Ladder uses
K.SETTINGS_FILE[] = joinpath(dir, "settings")
K.PLACE_FILE[] = joinpath(dir, "place")
# A file that goes to the Trash here is only deleted
K.trasher[] = p -> (rm(p, recursive=true); true)

const (; frames, at, press, release, click, key, shot) = drive(moved=2)

"A folder of its own with the pages `names` in it"
folder(names...) = begin
  f = mktempdir(dir)
  foreach(name -> write(joinpath(f, name), "# $name\n\nThe text of $name.\n"), names)
  f
end
"A window that isn't on the screen on the first of the pages `names`, in a folder of its own, with the sidebar open"
window(names...; size=(900px, 700px)) = begin
  f = folder(names...)
  e = K.build_editor(joinpath(f, first(names)))
  w = K.window!(e, size=size)
  frames(w)
  sidebar!(e, w)
  e, w, f
end
"Open the sidebar and draw the window until it has finished its slide"
sidebar!(e, w) = begin
  e.panel || K.toggle_panel!(e)
  while K.opened(e) != 1
    frame(w)
  end
  frames(w)
end
"Show the files `names` of the folder `f`, one after another"
show!(e, w, f, names...) = foreach(n -> (K.open!(e, joinpath(f, n)); frames(w)), names)
"The names of the files of the tabs"
names(e) = basename.(K.tab_paths(e))
"Click the window at `place` with the mouse's middle button"
middle_click(w, place) = (at(w, place); w.keys |= Keys.mouse_middle; onkey(w, KeyPress{Keys.mouse_middle}(0, w)); w.keys ⊻= Keys.mouse_middle; frames(w))
"The key of the number `n` at the top of the keyboard"
digit(n) = getproperty(Keys, Symbol(n))
"The item of the tab of the file `name`"
tab(e, name) = only(item for item in K.tab_tree(e).children if basename(item.firstchild.path) == name)
"Every piece of text that a node shows"
texts(node, out=String[]) = begin
  node isa K.Text ? push!(out, node.content) : node isa K.SemanticUI ? texts(K.describe(node), out) :
  node isa K.GeometricUI && foreach(n -> texts(n, out), node.children)
  out
end

@testset "each file that shows stays open as a tab, in the order that it opened" begin
  e, w, f = window("a.md", "b.md", "c.md")
  @test names(e) == ["a.md"]
  show!(e, w, f, "c.md", "b.md", "a.md")
  # A file that's open already keeps its place
  @test names(e) == ["a.md", "c.md", "b.md"]
  # A folder that shows in the page has a tab of its own, so the active tab matches the page
  K.open_folder!(e, f); frames(w)
  @test e.buf.path == f && names(e) == ["a.md", "c.md", "b.md", basename(f)]
  @test K.tab_tree(e).focused === tab(e, basename(f))
  show!(e, w, f, "b.md")
  shot(w, "tabs.png")
  # The tabs are at the top of the sidebar, one under another. The tab of the file that shows holds the folder's files,
  # under its row, once the name of its folder opens them.
  K.state_of(e, K.TabsState).files = true; frames(w)
  rows = [rect(tab(e, n)) for n in ("a.md", "c.md", "b.md")]
  @test all(r -> r !== nothing, rows)
  @test rows[1].top < rows[2].top < rows[3].top
  @test rows[3].top < rect(K.file_tree(e)).top
  K.state_of(e, K.TabsState).files = false; frames(w)
  @test rows[1].left < K.panel_w(e)
  # The tab of the file that shows is the one that's shaded
  @test K.tab_tree(e).focused === tab(e, "b.md")
  # A click on a folder's tab shows that folder again
  click(w, middle(rect(tab(e, basename(f)))))
  @test e.buf.path == f && K.tab_tree(e).focused === tab(e, basename(f))
  close(w)
end

@testset "a click on a tab shows its file" begin
  e, w, f = window("a.md", "b.md")
  show!(e, w, f, "b.md")
  K.type!(e, "words"); frames(w)
  click(w, middle(rect(tab(e, "a.md"))))
  @test basename(e.buf.path) == "a.md"
  # The text has the keyboard again
  @test K.window_of(e).focus === e
  # A file's changes stay while another file shows, and its tab has a dot
  @test K.dirty(e.buffers[joinpath(f, "b.md")])
  @test K.tab_tree(e).focused === tab(e, "a.md")
  click(w, middle(rect(tab(e, "b.md"))))
  @test basename(e.buf.path) == "b.md" && K.dirty(e.buf)
  close(w)
end

@testset "a click anywhere on the tab of the file that shows opens the folder's files in it, and another closes them" begin
  e, w, f = window("a.md", "b.md")
  show!(e, w, f, "b.md")
  s = K.state_of(e, K.TabsState)
  slid() = (sleep(K.SLIDE_TIME); frames(w))
  "A place on the row of the tab of `name` that's over its name, and one in the room at its left end"
  on_name(name) = (r = rect(tab(e, name)); (K.num(r.left + r.width / 2), K.num(r.top) + 16))
  corner(name) = (r = rect(tab(e, name)); (K.num(r.left) + 3, K.num(r.top) + 3))
  @test basename(e.buf.path) == "b.md" && K.tab_holds_files(e) && !s.files
  was = rect(tab(e, "b.md"))
  click(w, on_name("b.md")); slid()
  @test s.files && K.files_open(e) == 1 && basename(e.buf.path) == "b.md" && K.window_of(e).focus === e
  @test rect(K.file_tree(e)) !== nothing && rect(tab(e, "b.md")).top == was.top
  click(w, corner("b.md")); slid()
  @test !s.files && K.files_open(e) == 0 && basename(e.buf.path) == "b.md"
  # It acts when the mouse button comes up over the row. A press that leaves the row first does nothing.
  press(w, on_name("b.md")); at(w, (600, 500)); release(w); slid()
  @test !s.files
  # A click on another tab shows its file, as it did, and leaves its files closed
  click(w, on_name("a.md")); slid()
  @test basename(e.buf.path) == "a.md" && !s.files
  # A click on the tab's × closes the tab, and opens nothing
  at(w, on_name("a.md"))
  click(w, middle(rect(tab(e, "a.md").firstchild.close))); slid()
  @test names(e) == ["b.md"] && basename(e.buf.path) == "b.md" && !s.files
  close(w)
end

@testset "⌘W closes the tab and shows the tab that you were on before it" begin
  e, w, f = window("a.md", "b.md", "c.md", "d.md")
  show!(e, w, f, "b.md", "c.md", "d.md", "a.md", "c.md")
  # c.md's tab is between b.md's and d.md's, but a.md's showed before it
  key(w, Keys.w, cmd)
  @test names(e) == ["a.md", "b.md", "d.md"] && basename(e.buf.path) == "a.md"
  # Then the tab that showed before a.md's, and not c.md's, which closed
  key(w, Keys.w, cmd)
  @test names(e) == ["b.md", "d.md"] && basename(e.buf.path) == "d.md"
  key(w, Keys.w, cmd)
  @test names(e) == ["b.md"] && basename(e.buf.path) == "b.md"
  # The last tab of all shows its folder, with the folder as the active tab
  key(w, Keys.w, cmd)
  @test names(e) == [basename(f)] && e.buf.path == f && !K.nofile(e)
  @test K.tab_tree(e).focused === tab(e, basename(f))
  # Then the folder closes, and then the window
  key(w, Keys.w, cmd)
  @test isempty(K.tabs(e)) && K.nofile(e) && e in K.editors
  key(w, Keys.w, cmd)
  @test !(e in K.editors)
end

@testset "⌘W on a folder's tab closes it and shows the tab that you were on before it" begin
  e, w, f = window("a.md", "b.md")
  show!(e, w, f, "b.md", "a.md")
  K.open_folder!(e, f); frames(w)
  @test e.buf.path == f && names(e) == ["a.md", "b.md", basename(f)]
  @test K.tab_tree(e).focused === tab(e, basename(f))
  # b.md's tab is above the folder's, but a.md's showed before it
  key(w, Keys.w, cmd)
  @test basename(e.buf.path) == "a.md" && names(e) == ["a.md", "b.md"]
  close(w)
end

@testset "a tab that a click or ⌘ and a number shows is one that ⌘W comes back to" begin
  e, w, f = window("a.md", "b.md", "c.md")
  show!(e, w, f, "b.md", "c.md")
  click(w, middle(rect(tab(e, "a.md"))))
  @test basename(e.buf.path) == "a.md"
  key(w, digit(2), cmd)
  @test basename(e.buf.path) == "b.md"
  key(w, Keys.w, cmd)
  @test names(e) == ["a.md", "c.md"] && basename(e.buf.path) == "a.md"
  close(w)
end

@testset "⌘W with no tab shown before it shows the tab under it, or the one above" begin
  # As with the tabs that Ladder opens with, before any other tab shows
  e, w, f = window("a.md", "b.md", "c.md")
  show!(e, w, f, "b.md", "c.md")
  empty!(K.state_of(e, K.TabsState).seen)
  K.choose_tab!(e, joinpath(f, "b.md")); frames(w)
  empty!(K.state_of(e, K.TabsState).seen)
  key(w, Keys.w, cmd)
  @test names(e) == ["a.md", "c.md"] && basename(e.buf.path) == "c.md"
  empty!(K.state_of(e, K.TabsState).seen)
  key(w, Keys.w, cmd)
  @test names(e) == ["a.md"] && basename(e.buf.path) == "a.md"
  close(w)
end

@testset "⌘⌥← after ⌘W opens the file again, in a new tab" begin
  e, w, f = window("a.md", "b.md")
  show!(e, w, f, "b.md")
  key(w, Keys.w, cmd)
  @test names(e) == ["a.md"]
  key(w, Keys.left, cmd, opt)
  @test basename(e.buf.path) == "b.md" && names(e) == ["a.md", "b.md"]
  close(w)
end

@testset "the × of a tab closes it" begin
  e, w, f = window("a.md", "b.md", "c.md")
  show!(e, w, f, "b.md", "c.md")
  # The × shows only while the mouse is over the tab
  @test tab(e, "b.md").firstchild.close === nothing || rect(tab(e, "b.md").firstchild.close) === nothing
  at(w, middle(rect(tab(e, "b.md"))))
  x = tab(e, "b.md").firstchild.close
  @test x isa K.TabClose && rect(x) !== nothing
  shot(w, "tab-close.png")
  click(w, middle(rect(x)))
  # The file that shows stays
  @test names(e) == ["a.md", "c.md"] && basename(e.buf.path) == "c.md"
  # The × of the tab of the file that shows closes it as ⌘W does
  at(w, middle(rect(tab(e, "c.md"))))
  click(w, middle(rect(tab(e, "c.md").firstchild.close)))
  @test names(e) == ["a.md"] && basename(e.buf.path) == "a.md"
  close(w)
end

"The rectangles of the boxes called `called` that the last frame drew in the rectangle `r` of a node"
drawn_at(r, called, out=Any[]) = begin
  hasproperty(r.from, :name) && r.from.name == called && push!(out, r)
  hasproperty(r, :children) && foreach(c -> drawn_at(c, called, out), r.children)
  out
end
"The dots that the last frame drew in the tab of the file `name`"
dots(e, name) = drawn_at(rect(tab(e, name)), "Dot")

"The room at the right end of the tab of the file `name` that its × has, in the last frame, or nothing"
close_room(e, name) = (ps = drawn_at(rect(tab(e, name)), "Close room"); isempty(ps) ? nothing : only(ps))
inside(a, b) = K.num(a.left) >= K.num(b.left) && K.num(a.top) >= K.num(b.top) &&
               K.num(a.left + a.width) <= K.num(b.left + b.width) && K.num(a.top + a.height) <= K.num(b.top + b.height)

@testset "the × of a tab shows in the place of its dot" begin
  e, w, f = window("a.md", "b.md")
  show!(e, w, f, "b.md")
  # An agent waits for each page, so each tab has a dot
  K.page_agents(e).waiters = (time() + 1e6, [K.Agent.Waiter("", K.truepath(joinpath(f, n)), "Claude") for n in ("a.md", "b.md")])
  frames(w)
  dot = only(dots(e, "a.md"))
  words_wide() = only(drawn_at(rect(tab(e, "a.md")), "Tab")).children[2].width
  wide = words_wide()
  at(w, middle(rect(tab(e, "a.md"))))
  x = rect(tab(e, "a.md").firstchild.close)
  # The name and the line under it keep their room, so the counts of changed lines after the name aren't cut off
  @test words_wide() == wide
  shot(w, "tab-close-dot.png")
  # The × is in the dot's place, and has its middle where the dot has its middle.
  # The dot stays where it was, so nothing in the tab moved to make room for the ×.
  @test close_room(e, "b.md") === nothing
  @test inside(only(dots(e, "a.md")), close_room(e, "a.md"))
  @test (only(dots(e, "a.md")).left, only(dots(e, "a.md")).top) == (dot.left, dot.top)
  @test middle(x)[1] ≈ middle(dot)[1] atol=0.5
  @test middle(x)[2] ≈ middle(dot)[2] atol=0.5
  # The × is all inside the tab's row
  row = rect(tab(e, "a.md"))
  @test K.num(x.left + x.width) <= K.num(row.left + row.width)
  # The tab that the mouse isn't over keeps its dot
  @test length(dots(e, "b.md")) == 1
  # A tab with no dot has its × in the same place
  K.page_agents(e).waiters = (time() + 1e6, K.Agent.Waiter[])
  at(w, middle(rect(tab(e, "b.md"))))
  @test middle(rect(tab(e, "b.md").firstchild.close))[1] ≈ middle(x)[1] atol=0.5
  close(w)
end

@testset "the × of a tab has the tab's own colour round it, also while the cutout slides to the tab" begin
  e, w, f = window("a.md", "b.md", "c.md")
  show!(e, w, f, "b.md", "c.md")
  sleep(K.SLIDE_TIME); frames(w)
  s = K.state_of(e, K.TabsState)
  file = joinpath(dir, "close-colour.png")
  picture() = (save_png(file, w); pixels(file))
  apart(a, b) = maximum(abs(Int((a >> n) & 0xff) - Int((b >> n) & 0xff)) for n in (0, 8, 16))
  "The most that the colour in the ×'s room, over and under the ×, is apart from the tab's colour beside the room, in the picture `p`"
  off(p) = begin
    r, k = close_room(e, "a.md"), size(p, 1) / 700
    l, t, b = K.num(r.left), K.num(r.top), K.num(r.top + r.height)
    maximum(apart(p[round(Int, k * y), round(Int, k * (l + 12))], p[round(Int, k * y), round(Int, k * (l - 8))]) for y in (t + 5, b - 5))
  end
  # An agent waits for the page, so the tab has a dot, whose colour is this
  K.page_agents(e).waiters = (time() + 1e6, [K.Agent.Waiter("", K.truepath(joinpath(f, "a.md")), "Claude")])
  frames(w)
  p = picture()
  (x, y) = middle(only(dots(e, "a.md")))
  k = size(p, 1) / 700
  dot = p[round(Int, k * y), round(Int, k * x)]
  "True when the dot shows under the × in the picture `p`"
  dotted(p) = (r = only(dots(e, "a.md")); any(c -> apart(c, dot) < 12, p[round(Int, k * K.num(r.top)):round(Int, k * K.num(r.top + r.height)), round(Int, k * K.num(r.left)):round(Int, k * K.num(r.left + r.width))]))
  @test dotted(p)
  spot = middle(rect(tab(e, "a.md")))
  at(w, spot)
  p = picture()
  @test off(p) <= 2 && !dotted(p)
  # The cutout is on its way from the tab of c.md to this one, and then it's there. A picture draws a frame of its own,
  # so the slide is put back to `part` of its time before each one.
  from = s.cut_was
  click(w, spot)
  @test basename(e.buf.path) == "a.md"
  part_way!(part) = (s.cut_from = from; s.cut_at = time() - part * K.SLIDE_TIME)
  for part in (0.0, 0.2, 0.4, 0.5, 0.6)
    part_way!(part)
    p = picture()
    @test s.cut_from !== nothing && off(p) <= 2 && !dotted(p)
    part_way!(part)
    shot(w, "tab-close-sliding-$part.png")
  end
  sleep(K.SLIDE_TIME); frames(w)
  p = picture()
  @test s.cut_from === nothing && off(p) <= 2 && !dotted(p)
  close(w)
end

@testset "the shade of a tab under the mouse goes out to the sidebar's edge" begin
  e, w, f = window("a.md", "b.md")
  show!(e, w, f, "b.md")
  at(w, middle(rect(tab(e, "a.md")))); frames(w)
  row, other = rect(tab(e, "a.md")), rect(tab(e, "b.md"))
  @test length(drawn_at(row, "Hover shade")) == 1 && isempty(drawn_at(other, "Hover shade"))
  # The shade is as far out as the sidebar's edge, and the row is as wide as the others, so its × stays where it was
  out = row.children[1]
  @test K.num(out.left + out.width) >= K.num(row.left + row.width + K.TAB_LIST_X) && row.width == other.width
  close(w)
end

@testset "a tab's icon and words are in the middle of its row" begin
  e, w, f = window("a.md", "b.md")
  show!(e, w, f, "b.md")
  # Words that aren't saved give the tab of a.md a dot
  K.open!(e, joinpath(f, "a.md")); frames(w); K.type!(e, "x"); show!(e, w, f, "b.md")
  row = rect(tab(e, "a.md"))
  inner = only(drawn_at(row, "Tab"))
  icon, words = inner.children[1], inner.children[2]
  room_above(r) = K.num(r.top - row.top)
  room_under(r) = K.num(row.top + row.height - r.top - r.height)
  # The name and the line under it have as much room above them as under them, and `TAB_OVER - TAB_UNDER` more above
  first, last = words.children[1], words.children[end]
  more = K.num(K.TAB_OVER - K.TAB_UNDER)
  @test K.num(first.top - row.top) - more ≈ K.num(row.top + row.height - last.top - last.height) atol=1
  @test room_above(icon) - more ≈ room_under(icon) atol=1
  # The icon is as far in from the row's left edge as the dot is from its right edge
  dot = only(dots(e, "a.md"))
  glyph = only(icon.children)
  @test K.num(glyph.left - row.left) ≈ K.num(row.left + row.width - dot.left - dot.width) atol=1
  close(w)
end

@testset "a click with the middle button closes a tab" begin
  e, w, f = window("a.md", "b.md")
  show!(e, w, f, "b.md")
  middle_click(w, middle(rect(tab(e, "a.md"))))
  @test names(e) == ["b.md"] && basename(e.buf.path) == "b.md"
  close(w)
end

@testset "two tabs with one name show their folders" begin
  e, w, f = window("a.md")
  other = joinpath(f, "Other")
  mkdir(other)
  write(joinpath(other, "a.md"), "# Another a\n")
  K.open!(e, joinpath(other, "a.md")); frames(w)
  said = texts(K.tab_tree(e))
  @test count(==("a.md"), said) == 2
  @test "Other" in said && basename(f) in said
  shot(w, "tabs-twins.png")
  # A name that only one tab has shows no folder
  close(w)
  e, w, f = window("a.md", "b.md")
  show!(e, w, f, "b.md")
  @test !(basename(f) in texts(K.tab_tree(e)))
  close(w)
end

@testset "a renamed file keeps its tab, and one that goes to the Trash loses it" begin
  e, w, f = window("a.md", "b.md", "c.md")
  show!(e, w, f, "b.md", "c.md", "b.md")
  K.move!(e, joinpath(f, "c.md"), joinpath(f, "see.md")); frames(w)
  @test names(e) == ["a.md", "b.md", "see.md"]
  # The file that shows goes, and the tab under it shows
  K.trash!(e, joinpath(f, "b.md")); frames(w)
  @test names(e) == ["a.md", "see.md"] && basename(e.buf.path) == "see.md"
  # Another file goes, and the file that shows stays
  K.trash!(e, joinpath(f, "a.md")); frames(w)
  @test names(e) == ["see.md"] && basename(e.buf.path) == "see.md"
  close(w)
end

@testset "a tab whose file has gone closes" begin
  e, w, f = window("a.md", "b.md")
  show!(e, w, f, "b.md", "a.md")
  delete!(e.buffers, joinpath(f, "b.md"))
  rm(joinpath(f, "b.md"))
  K.choose_tab!(e, joinpath(f, "b.md")); frames(w)
  @test names(e) == ["a.md"] && basename(e.buf.path) == "a.md"
  close(w)
end

@testset "many tabs scroll, and the tab of the file that shows is in sight" begin
  many = ["page $i.md" for i in 1:30]
  e, w, f = window(many...)
  show!(e, w, f, many[2:end]...)
  frames(w, 3)
  shot(w, "tabs-many.png")
  @test length(K.tabs(e)) == 30
  # The tab of the file that shows holds the folder's files, so the tabs take the whole sidebar under the top bar
  last_row = rect(tab(e, "page 30.md"))
  @test last_row !== nothing
  # The last tab, which shows, is in the part of the list that's in sight
  scroll = e.nodes[:tabs_scroll]
  @test scroll.offset > 0px
  @test last_row.top + last_row.height <= 700px + 1px
  # Opening a folder gives it a tab at the bottom too, scrolled into sight
  K.open_folder!(e, f); frames(w, 3)
  @test K.tab_holds_files(e) && K.tab_tree(e).focused === tab(e, basename(f))
  K.open!(e, joinpath(f, "page 30.md")); frames(w, 3)
  # The first one shows, and the list scrolls back to it
  K.open!(e, joinpath(f, "page 1.md")); frames(w, 3)
  @test scroll.offset == 0px
  close(w)
end

@testset "Ladder opens again with the tabs that were open" begin
  e, w, f = window("a.md", "b.md", "c.md")
  show!(e, w, f, "c.md", "b.md")
  K.keep_place!(e)
  close(w)
  # A file that has gone since has no tab
  rm(joinpath(f, "c.md"))
  p = K.take_place!()
  again = K.place_editor(p)
  @test basename(again.buf.path) == "b.md"
  @test names(again) == ["a.md", "b.md"]
  aw = K.window!(again, size=(900px, 700px)); frames(aw)
  close(aw)
end

@testset "the pages of the settings share one tab, at the bottom" begin
  e, w, f = window("a.md", "b.md")
  show!(e, w, f, "b.md")
  key(w, Keys.comma, cmd); frames(w)
  @test names(e) == ["a.md", "b.md", "settings.md"] && K.issettings(e)
  K.follow!(e, "code-editor.md"); frames(w)
  @test names(e) == ["a.md", "b.md", "code-editor.md"]
  key(w, Keys.comma, cmd); frames(w)
  @test names(e) == ["a.md", "b.md"] && basename(e.buf.path) == "b.md"
  close(w)
end

@testset "⌘T always opens a new tab, on the folder of the file that shows, without opening the file finder" begin
  e, w, f = window("a.md", "b.md", "c.md")
  show!(e, w, f, "b.md")
  key(w, Keys.t, cmd); frames(w)
  # The folder's page shows, in a new tab at the bottom of the tabs, without opening the finder
  @test e.buf.path == f && e.nodes[(:folder_page, f)] isa K.FolderPage && e.popup == :none
  @test K.tab_rows(e) == [joinpath(f, "a.md"), joinpath(f, "b.md"), f] && !K.new_tab(e)
  @test K.tab_tree(e).focused === tab(e, basename(f))
  @test basename.(e.files) == ["a.md", "b.md", "c.md"]
  shot(w, "new-tab.png")
  # ⌘T on the folder's page opens another tab on the same folder
  first_tab = K.active_tab(e)
  key(w, Keys.t, cmd); frames(w)
  @test e.buf.path == f && !K.new_tab(e) && e.popup == :none
  @test K.tab_rows(e) == [joinpath(f, "a.md"), joinpath(f, "b.md"), f, f] && basename.(e.files) == ["a.md", "b.md", "c.md"]
  @test K.active_tab(e) === K.tabs(e)[4] !== first_tab
  # ⌘W on it shows the folder's first tab again
  key(w, Keys.w, cmd); frames(w)
  @test e.buf.path == f && K.active_tab(e) === first_tab && names(e) == ["a.md", "b.md", basename(f)]
  # ⌘T on a file whose folder has a tab opens another on the folder too
  K.choose_tab!(e, joinpath(f, "a.md")); frames(w)
  key(w, Keys.t, cmd); frames(w)
  @test e.buf.path == f && e.popup == :none && names(e) == ["a.md", "b.md", basename(f), basename(f)]
  @test K.tabs(e)[3] === first_tab && K.active_tab(e) === K.tabs(e)[4] !== first_tab
  close(w)
end

@testset "a folder can have two tabs, each with its own agent, and each goes its own way" begin
  e, w, f = window("a.md", "b.md")
  K.open_folder!(e, f); frames(w)
  key(w, Keys.t, cmd); frames(w)
  file, one, two = K.tabs(e)
  row(t) = only(item for item in K.tab_tree(e).children if item.firstchild.tab === t)
  @test K.tab_path(one) == K.tab_path(two) == f && K.active_tab(e) === two && K.tab_tree(e).focused === row(two)
  # The page's colour slides to the second one's row, and not to the first's
  K.state_of(e, K.TabsState).cut_at = 0.0; frames(w)
  @test K.joined_rect(e) == rect(row(two)) && K.cutout(e).top == rect(row(two)).top != rect(row(one)).top
  shot(w, "tabs-one-folder.png")
  # Their names don't need the folder's name to tell them apart: it's the same folder
  @test K.tab_folder(e, f) === nothing
  # Each has an agent of its own, and only the one in agent mode shows it
  K.agent_mode!(e); frames(w)
  @test two.agent_mode && !one.agent_mode && K.agent_shows(e)
  click(w, middle(rect(row(one)))); frames(w)
  @test K.active_tab(e) === one && e.buf.path == f && !K.agent_shows(e) && K.tab_tree(e).focused === row(one)
  @test K.agent_pane(e) === one.agent !== two.agent
  key(w, digit(3), cmd); frames(w)
  @test K.active_tab(e) === two && K.agent_shows(e) && K.agent_pane(e) === two.agent
  K.agent_mode!(e); frames(w)
  # A file opened in the second leaves the first as it was, and ⌘⌥← comes back in the second
  K.in_tab!(() -> K.open!(e, joinpath(f, "b.md")), e); frames(w)
  @test names(e) == ["a.md", basename(f), "b.md"] && K.active_tab(e) === two
  K.go_back!(e); frames(w)
  @test names(e) == ["a.md", basename(f), basename(f)] && K.active_tab(e) === two
  # The list that ⌥Tab drops down has both, and shows the one that's chosen
  key(w, Keys.tab, opt); frames(w)
  @test [item.firstchild.tab for item in K.drop_tree(e).children] == [file, one, two] && K.drop_tree(e).focused.firstchild.tab === two
  key(w, Keys.up); key(w, Keys.enter); frames(w)
  @test K.active_tab(e) === one
  # A click on the notification of the second's agent shows the second
  W = parentmodule(K.agents_done_tick!)   # the module of windows.jl, for the names that it does not export
  W.told_of!(K.state_of(e, W.AgentsWorking), two)
  W.show_agent_tab!(e, f); frames(w)
  @test K.active_tab(e) === two
  # A tab that doesn't show closes, and the one that shows stays
  K.close_tab!(e, one); frames(w)
  @test K.tabs(e) == [file, two] && K.active_tab(e) === two && e.buf.path == f
  close(w)
end

@testset "an agent goes on in its own tab of a folder while another tab of that folder shows" begin
  was = K.SESSION_COMMAND[]
  K.SESSION_COMMAND[] = `sh -c 'cat > /dev/null'`   # a program that says nothing, like an agent that thinks for long
  e, w, f = window("a.md", "b.md")
  try
    K.open_folder!(e, f); frames(w)
    K.agent_mode!(e); frames(w)
    one = K.active_tab(e)
    p = K.agent_pane(e)
    K.session!(p, e)
    p.session.busy = true
    key(w, Keys.t, cmd); frames(w)
    two = K.active_tab(e)
    @test two !== one && !K.agent_mode(e) && e.popup == :none && K.tab_editor(p) === e
    mark(t) = [m.name for m in K.tab_marks(e, f, tab=t)]
    @test mark(one) == ["Working"] && isempty(mark(two))
    # The new tab shows a file, so the folder's page goes behind the window for the first tab's agent
    K.in_tab!(() -> K.open!(e, joinpath(f, "b.md")), e); frames(w)
    @test K.active_tab(e) === two && K.tab_editor(p) !== e && K.tab_editor(p).buf.path == f
    # Back in the folder, the second tab closes, and the first shows with its agent still at work
    K.go_back!(e); frames(w)
    @test K.active_tab(e) === two && K.tab_editor(p) === e
    key(w, Keys.w, cmd); frames(w)
    @test K.active_tab(e) === one && K.agent_pane(e) === p && K.running(p.session)
    p.session.busy = false
  finally
    K.SESSION_COMMAND[] = was
    K.close_agent!(e)
    close(w)
  end
end

@testset "a session that starts while another tab shows is of its own tab's page and folder" begin
  was = K.SESSION_COMMAND[]
  K.SESSION_COMMAND[] = `sh -c 'cat > /dev/null'`
  e, w, f = window("a.md")
  other = folder("x.md")
  try
    show!(e, w, f, "a.md")
    p = K.agent_pane(e)
    K.open!(e, joinpath(other, "x.md")); frames(w)
    @test K.active_tab(e).agent !== p && K.pane_dir(p) == f
    s = K.session!(p, e)
    @test s.dir == f && s.page == realpath(joinpath(f, "a.md"))
    # The tab that shows has its own page and folder
    q = K.agent_pane(e)
    @test q !== p && K.pane_dir(q) == other
    s = K.session!(q, e)
    @test s.dir == other && s.page == realpath(joinpath(other, "x.md"))
  finally
    K.SESSION_COMMAND[] = was
    K.close_agent!(e)
    close(w)
  end
end

@testset "⌘O after ⌘T opens a file in a tab of its own on a folder, or in an empty new tab" begin
  e, w, f = window("a.md", "b.md", "c.md")
  show!(e, w, f, "b.md")
  key(w, Keys.t, cmd); frames(w)
  @test e.buf.path == f && e.popup == :none && names(e) == ["a.md", "b.md", basename(f)]
  # ⌘O opens the finder, and the file chosen gets a tab of its own, keeping the folder tab
  key(w, Keys.o, cmd); frames(w)
  @test e.popup == :finder
  K.picker_open!(e, joinpath(f, "c.md")); frames(w)
  @test e.buf.path == joinpath(f, "c.md") && e.popup == :none && names(e) == ["a.md", "b.md", basename(f), "c.md"]
  close(w)
end

@testset "⌘W on a new tab shows the tab that ⌘T was pressed on" begin
  e, w, f = window("a.md", "b.md")
  show!(e, w, f, "b.md", "a.md")
  key(w, Keys.t, cmd); frames(w)
  @test e.buf.path == f && names(e) == ["a.md", "b.md", basename(f)]
  # The tab above the new one is b.md's, but a.md's tab is the one that it came from
  key(w, Keys.w, cmd)
  @test basename(e.buf.path) == "a.md" && names(e) == ["a.md", "b.md"] && !K.new_tab(e)
  @test e in K.editors
  close(w)
end

@testset "⌘T in a window with no file opens an empty new tab, and ⌘W twice closes the window" begin
  e, w, f = window("a.md")
  key(w, Keys.w, cmd)   # the last file tab closes, and the folder shows in a tab
  @test names(e) == [basename(f)] && e.buf.path == f
  key(w, Keys.w, cmd)   # the folder tab closes, leaving no tabs
  @test isempty(K.tabs(e)) && K.nofile(e)
  # With no page, there's no folder to open: the window shows no file, and New Tab is
  # at the bottom of the tabs, shaded, without opening the finder
  key(w, Keys.t, cmd)
  @test K.nofile(e) && K.new_tab(e) && K.tab_rows(e) == [""] && e.popup == :none
  @test K.tab_tree(e).focused === tab(e, "") && "New Tab" in texts(K.tab_tree(e))
  frames(w)
  # The empty page says that ⌘W closes the tab, not the window
  @test texts(e.nodes[:page])[end] == K.key_tip("⌘W closes the tab")
  key(w, Keys.w, cmd)   # the new tab closes, and the window shows no file
  @test K.nofile(e) && !K.new_tab(e) && e in K.editors
  @test texts(e.nodes[:page])[end] == K.key_tip("⌘W closes the window")
  key(w, Keys.w, cmd)
  @test !(e in K.editors)
end

@testset "⌘T on a web page, or on the page of a site's folder like x.com's, opens an empty new tab" begin
  was = K.BROWSER_FOLDER[]
  browser = K.BROWSER_FOLDER[] = mktempdir(dir)
  site = mkpath(joinpath(browser, "example.com"))
  page = joinpath(site, "guide.md")
  write(page, "# Guide\n\nSome words.\n")
  e, w, f = window("a.md")
  try
    # The folder of a web page is the site's folder in ~/web, not a folder of your own, so no folder opens
    K.open!(e, page); frames(w)
    key(w, Keys.t, cmd); frames(w)
    @test K.new_tab(e) && K.nofile(e) && e.popup == :none && K.tab_rows(e)[end] == ""
    key(w, Keys.w, cmd); frames(w)
    @test !K.new_tab(e)
    # A site with a viewer of its own, like x.com, shows its pages as folders of the site's folder. Such a
    # folder has a tab already, so ⌘T used to show that same tab, and nothing seemed to happen.
    K.open!(e, site); frames(w)
    @test e.buf.path == site && K.has_tab(e, site)
    key(w, Keys.t, cmd); frames(w)
    @test K.new_tab(e) && K.nofile(e) && e.popup == :none && K.tab_rows(e)[end] == ""
  finally
    K.BROWSER_FOLDER[] = was
    close(w)
  end
end

@testset "⌥Tab drops a list of all the tabs down, to go to one" begin
  e, w, f = window("a.md", "b.md", "c.md")
  show!(e, w, f, "b.md", "c.md", "a.md")
  # It drops down with the sidebar hidden too
  K.toggle_panel!(e)
  while K.opened(e) != 0; frame(w); end
  key(w, Keys.tab, opt)
  @test K.tabs_dropped(w)
  tree = K.drop_tree(e)
  rows() = [basename(item.firstchild.path) for item in tree.children]
  picked() = basename(tree.focused.firstchild.path)
  @test rows() == ["a.md", "b.md", "c.md"] && picked() == "a.md"
  # It's at the top left, under the top bar's button that shows the sidebar
  list, button = rect(e.nodes[:tabs_drop]), rect(e.nodes[:panel])
  @test K.num(list.left) < 20 && K.num(list.top) >= K.num(button.top + button.height)
  # Each row has a picture of its page, as it looked when it last showed, under its name. It keeps its shape, and a
  # page that's taller than 10/16 of its width shows its top.
  @test all(item -> item.firstchild isa K.TabPreview && length(drawn_at(rect(item), "Preview")) == 1, tree.children)
  @test all(item -> K.has_image(K.preview_key(item.firstchild.path)), tree.children)
  shape(item) = K.image_aspect(K.preview_key(item.firstchild.path))
  @test all(item -> (p = only(drawn_at(rect(item), "Preview")); abs(p.width / p.height - shape(item)) < 0.02 && shape(item) > 1.59), tree.children)
  # Each row shows the keys that show its tab, at its right end, with ⌘ held or not
  keys_of(item) = only(texts(item.firstchild)[end:end])
  @test [keys_of(item) for item in tree.children] == map(K.key_tip, ["⌘1", "⌘2", "⌘3"])
  @test all(item -> K.num(only(drawn_at(rect(item), "Keys")).left) > K.num(rect(item).left + rect(item).width) - (Sys.isapple() ? 40 : 60), tree.children)
  shot(w, "tabs-drop.png")
  # Tab goes down, with ⌥ held or not, round to the top. ⇧Tab and ↑ go up.
  key(w, Keys.tab, opt); @test picked() == "b.md"
  key(w, Keys.tab); @test picked() == "c.md"
  key(w, Keys.tab); @test picked() == "a.md"
  key(w, Keys.tab, Keys.shft); @test picked() == "c.md"
  key(w, Keys.up); @test picked() == "b.md"
  # Return shows the tab, and closes the list. The page had none of those keys.
  key(w, Keys.enter)
  @test basename(e.buf.path) == "b.md" && !K.tabs_dropped(w) && !K.dirty(e.buf) && !K.dirty(e.buffers[joinpath(f, "a.md")])
  # Esc closes it, and the page stays
  key(w, Keys.tab, opt); @test K.tabs_dropped(w) && picked() == "b.md"
  key(w, Keys.escape)
  @test !K.tabs_dropped(w) && basename(e.buf.path) == "b.md"
  # A click on a row shows its tab
  key(w, Keys.tab, opt)
  click(w, middle(rect(tree.children[3])))
  @test basename(e.buf.path) == "c.md" && !K.tabs_dropped(w)
  # Another key closes it, and goes on to the page
  key(w, Keys.tab, opt)
  key(w, Keys.right)
  @test !K.tabs_dropped(w)
  # The sidebar's tabs are as they were, and the tab of the file that shows can still hold its folder's files
  K.toggle_panel!(e)
  while K.opened(e) != 1; frame(w); end
  K.state_of(e, K.TabsState).files = true
  frames(w)
  @test tab(e, "c.md").firstchild.files !== nothing && rect(tab(e, "a.md")).height == K.TAB_H
  # A tab that hasn't shown since Ladder opened, like one that it opened again, has its icon in the picture's place
  d = joinpath(f, "d.md"); write(d, "# d\n")
  push!(K.tabs(e), K.Tab(d))
  key(w, Keys.tab, opt); frames(w)
  row = only(item for item in tree.children if item.firstchild.path == d)
  @test isempty(drawn_at(rect(row), "Preview")) && length(drawn_at(rect(row), "No preview")) == 1
  @test rect(row).height < rect(tree.children[1]).height
  shot(w, "tabs-drop-none.png")
  key(w, Keys.escape)
  # The picture of a tab that closes goes
  K.choose_tab!(e, joinpath(f, "b.md")); frames(w)
  K.close_file!(e); frames(w)
  key(w, Keys.tab, opt); frames(w)
  @test !K.has_image(K.preview_key(joinpath(f, "b.md"))) && K.has_image(K.preview_key(joinpath(f, "a.md")))
  key(w, Keys.escape)
  close(w)
end

@testset "the tab of the file that shows is a part of the page" begin
  e, w, f = window("a.md", "b.md", "c.md")
  show!(e, w, f, "c.md", "b.md")
  s = K.state_of(e, K.TabsState)
  "Where the cutout is, from the top of the tab of `name`, and as tall as that tab"
  cut_on(name) = (t = K.cutout(e); r = rect(tab(e, name)); t !== nothing && (t.left, t.top, t.height) == (r.left, r.top, r.height))
  "Draw the window till the cutout has slid"
  slid() = (sleep(K.SLIDE_TIME); frames(w))
  "Where the tab of `name` is"
  place(name) = (r = rect(tab(e, name)); (r.left, r.top, r.width, r.height))
  # The cutout gives it the page's colour, out to the sidebar's edge. The tabs are a.md, c.md, b.md.
  slid()
  @test names(e) == ["a.md", "c.md", "b.md"]
  @test K.joined_rect(e) == rect(tab(e, "b.md")) && cut_on("b.md")
  # Every tab is as tall, with more room over its words than under them
  @test all(rect(tab(e, n)).height == K.TAB_H for n in ("a.md", "b.md", "c.md"))
  for n in ("a.md", "b.md")
    words = drawn_at(rect(tab(e, n)), "Tab")[1]
    @test K.num(words.top - rect(tab(e, n)).top) == 10
  end
  # When another tab shows, no tab moves, and the cutout slides up to it: the line at the sidebar's edge goes round it
  was = Dict(n => place(n) for n in ("a.md", "b.md", "c.md"))
  key(w, digit(2), cmd)
  @test all(place(n) == was[n] for n in ("a.md", "b.md", "c.md"))
  @test K.joined_rect(e) == rect(tab(e, "c.md")) && s.cut_from !== nothing && !cut_on("c.md") && !cut_on("b.md")
  s.cut_at = time() - K.SLIDE_TIME / 2; frames(w)
  t, b, c = K.cutout(e), was["b.md"], was["c.md"]
  @test K.num(c[2]) < K.num(t.top) < K.num(b[2]) && t.height == c[4]
  slid()
  @test cut_on("c.md") && s.cut_from === nothing
  # A click on a tab slides it too, from where it was, though the list marks the pressed tab before its file shows
  was = s.cut_was
  click(w, middle(rect(tab(e, "a.md"))))
  @test basename(e.buf.path) == "a.md" && s.cut_from == was && !cut_on("a.md")
  slid()
  @test cut_on("a.md")
  # A tab that shows another file in its place keeps it where it is
  d = joinpath(f, "d.md"); write(d, "# d\n")
  K.in_tab!(() -> K.open!(e, d), e); frames(w)
  @test names(e) == ["d.md", "c.md", "b.md"] && s.cut_from === nothing && cut_on("d.md")
  # While it holds the folder's files, the line goes round the whole card, with the tab's row at its top, where it was
  was = rect(tab(e, "d.md"))
  s.files = true; frames(w)
  card, row = K.joined_rect(e), rect(tab(e, "d.md"))
  @test card !== nothing && (row.left, row.top) == (was.left, was.top) && (card.left, card.top) == (row.left, row.top)
  @test K.num(card.height) > K.num(row.height) + 40 && K.cutout(e) == (left=card.left, top=card.top, width=card.width, height=card.height)
  # The files go with it to another tab: they slide shut under the one as they slide open under the other, so the
  # tabs under them move with them and don't jump
  full = K.num(card.height - row.height)
  gap() = K.num(rect(tab(e, "c.md")).top - rect(tab(e, "d.md")).top - K.TAB_H)
  key(w, digit(2), cmd)
  @test K.tab_path(s.left_files) == d && K.files_open(e) < 0.2 && gap() > 0.8full
  s.files_at = s.cut_at = time() - K.SLIDE_TIME / 2; frames(w)
  @test 0.3full < gap() < 0.7full
  slid()
  @test gap() == 0 && K.files_open(e) == 1 && cut_on("c.md") == false && K.cutout(e).top == K.joined_rect(e).top
  # After that, the files close and open under the tab that shows. No room opens under the tab that they left, at any
  # point of either slide.
  K.toggle_tab_files!(e); frames(w)
  @test gap() == 0
  slid()
  @test !s.files && gap() == 0
  K.toggle_tab_files!(e); frames(w)
  @test s.files && K.files_open(e) < 0.2 && gap() == 0
  s.files_at = time() - K.SLIDE_TIME / 2; frames(w)
  @test 0.2 < K.files_open(e) < 0.8 && gap() == 0
  slid()
  @test K.files_open(e) == 1 && gap() == 0
  close(w)
end

@testset "the tab of a page that paints its own colour, as a model's does, has the page's colour beside it" begin
  e, w, f = window("a.md")
  slid() = (sleep(K.SLIDE_TIME); frames(w))
  "The colours of the window in the tab of the file that shows, by the sidebar's edge, and in the page beside it"
  beside() = begin
    file = joinpath(dir, "beside.png")
    save_png(file, w)
    p = pixels(file)
    s = size(p, 2) / K.num(K.window_size(e)[1])   # the picture can have more than one pixel for each point
    r, edge = K.joined_rect(e), K.num(K.side_w(e))
    y = round(Int, K.num(r.top + r.height / 2) * s)
    rgb(q) = (Int(q >> 16 & 0xff), Int(q >> 8 & 0xff), Int(q & 0xff))
    rgb(p[y, round(Int, (edge - 3) * s)]), rgb(p[y, round(Int, (edge + 12) * s)])
  end
  near(a, b) = all(abs.(a .- b) .< 3)
  slid()
  # A page of Markdown is in the window's own colour, so the tab is too, with the window's own words
  @test K.tab_side(e) === nothing
  tab, page = beside()
  @test near(tab, page)
  # A model's page is a little lighter than the window, and so is its tab
  model = joinpath(f, "knot.stl")
  cp(joinpath(K.pages_dir[], "knot.stl"), model)
  K.open!(e, model); frames(w); slid()
  @test K.model_shown(e)
  side = K.tab_side(e)
  tab, page = beside()
  @test side !== nothing && side != K.colours.bg && K.TAB_COLOURS.bg == side
  @test near(tab, page) && !near(page, round.(Int, 255 .* (K.colours.bg.r, K.colours.bg.g, K.colours.bg.b)))
  shot(w, "tab-beside-model.png")
  # Back on the page of Markdown, the tab is in the window's colour again
  K.open!(e, joinpath(f, "a.md")); frames(w); slid()
  @test K.tab_side(e) === nothing && near(beside()...)
  close(w)
end

@testset "the shade of a row that's selected, or that the mouse is over, isn't the page's colour beside the tab" begin
  own, blue = convert(K.RGBA{Float64}, K.colours.bg), convert(K.RGBA{Float64}, K.colorant"rgb(20,40,70)")
  shades = (convert(K.RGBA{Float64}, K.colours.hover), convert(K.RGBA{Float64}, K.colours.active))
  ys = [10.0, 50.0, 90.0]
  "What a box of the colour `c` that covers every point paints there, with a blue box in it over the middle point"
  painted(c, shades) = begin
    inner = K.ConcreteRect(top=40px, left=0px, width=100px, height=20px, from=K.Box(K.background(blue)))
    box = K.ConcreteRect(top=0px, left=0px, width=100px, height=100px, from=K.Box(K.background(c)), children=[inner])
    K.paint_points!(Union{Nothing,K.RGBA{Float64}}[own for _ in 0:3], box, 5.0, ys, nothing, -Inf, Inf, 1.0, shades)
  end
  # Any other colour is the page's, at each point and behind them all
  @test painted(K.colorant"rgb(200,10,10)", shades)[[1, 3, 4]] == fill(convert(K.RGBA{Float64}, K.colorant"rgb(200,10,10)"), 3)
  # A shade paints nothing, and the boxes in it still paint
  for c in (K.colours.hover, K.colours.active)
    @test painted(c, shades) == [own, blue, own, own]
    @test painted(c, ())[1] == convert(K.RGBA{Float64}, c)
  end
end

@testset "in agent mode the tab of the file that shows is a part of the agent's pane" begin
  e, w, f = window("a.md", "b.md")
  show!(e, w, f, "b.md")
  K.agent_mode!(e); frames(w); sleep(K.SLIDE_TIME); frames(w)
  @test K.agent_shows(e) && basename(e.buf.path) == "b.md"
  # The agent's pane is beside the sidebar, not the page, so the tab joins the pane: it has no shade of its own
  @test K.joined_rect(e) == rect(tab(e, "b.md")) && K.cutout(e) !== nothing
  "The colour of the window at the middle of the line between the sidebar and the agent's pane, beside the tab of `name`"
  line_beside(name) = begin
    file = joinpath(dir, "agent-tabs.png")
    save_png(file, w)
    p = pixels(file)
    s = size(p, 2) / K.num(K.window_size(e)[1])   # the picture can have more than one pixel for each point. Agent mode widened the window.
    r = rect(tab(e, name))
    p[round(Int, K.num(r.top + r.height / 2) * s), round(Int, (K.num(K.menu_w(e)) - 0.5) * s)]
  end
  # The line goes round the tab, so it isn't there beside it, as it is beside the other tab
  @test line_beside("a.md") != line_beside("b.md")
  shot(w, "agent-mode-tabs.png")
  close(w)
end

@testset "the folder's files slide open under the tab that shows, and slide shut" begin
  e, w, f = window("a.md", "b.md", "c.md")
  show!(e, w, f, "c.md", "b.md")
  s = K.state_of(e, K.TabsState)
  row = rect(tab(e, "b.md"))
  open_at(t) = (s.files_at = time() - t * K.SLIDE_TIME; frame(w); K.joined_rect(e))
  K.toggle_tab_files!(e); frame(w)   # the first frame of the slide finds how tall the files are
  @test s.files && 0 <= K.files_open(e) < 0.1
  part = open_at(0.5)
  full = open_at(1.0); frame(w)
  @test part.height > row.height && part.height < full.height - 20px
  # While it slides, the tab's row stays where it was, and the line goes round the card as far as it's open
  @test (part.left, part.top) == (row.left, row.top) && K.files_open(e) == 1
  K.toggle_tab_files!(e); frame(w)
  @test !s.files && K.files_open(e) > 0.9
  part = open_at(0.5)
  @test part.height < full.height - 20px && part.height > row.height
  # Shut, the tab is a row again
  @test open_at(1.0) == rect(tab(e, "b.md")) && rect(tab(e, "b.md")).height == row.height
  close(w)
end

@testset "⌘1 to ⌘9 show the tabs" begin
  e, w, f = window("a.md", "b.md", "c.md")
  show!(e, w, f, "b.md", "c.md")
  key(w, digit(1), cmd)
  @test basename(e.buf.path) == "a.md"
  key(w, digit(3), cmd)
  @test basename(e.buf.path) == "c.md"
  key(w, digit(2), cmd)
  @test basename(e.buf.path) == "b.md"
  # A tab that isn't there does nothing
  key(w, digit(9), cmd)
  @test basename(e.buf.path) == "b.md" && names(e) == ["a.md", "b.md", "c.md"]
  # A plain number is typed, and shows no tab
  key(w, digit(1))
  @test basename(e.buf.path) == "b.md"
  # They show from a new tab too, which ⌘T opened on the folder, as a fourth tab.
  key(w, Keys.t, cmd)
  @test e.buf.path == f && names(e) == ["a.md", "b.md", "c.md", basename(f)] && e.popup == :none
  key(w, digit(1), cmd)
  @test basename(e.buf.path) == "a.md" && !K.new_tab(e) && e.popup == :none
  # And they close the file finder when ⌘O is open
  key(w, Keys.o, cmd)
  @test e.popup == :finder
  key(w, digit(2), cmd)
  @test basename(e.buf.path) == "b.md" && e.popup == :none
  # The palette lists a tab's command only while the window has that tab
  @test K.works_here(e, Val(:tab_4)) && !K.works_here(e, Val(:tab_5))
  close(w)
end

"The boxes called `called` that the last frame drew in the rectangle `r` of a node. A Spinner draws a box called Spinner."
drawn(r, called, out=Any[]) = begin
  hasproperty(r.from, :name) && r.from.name == called && push!(out, r.from)
  hasproperty(r, :children) && foreach(c -> drawn(c, called, out), r.children)
  out
end
"Every ring that the last frame drew in the tab of the file `name`"
spinners(e, name) = (r = rect(tab(e, name)); r === nothing ? Any[] : drawn(r, "Spinner"))

@testset "a tab shows git's letter for a file with changes" begin
  repo = mktempdir(dir)
  git(args...) = run(pipeline(setenv(`git -C $repo -c user.name=Test -c user.email=test@example.com -c commit.gpgsign=false $args`,
                                     merge(ENV, Dict("GIT_CONFIG_GLOBAL" => "/dev/null"))), stdout=devnull, stderr=devnull))
  git("init", "-b", "main")
  foreach(n -> write(joinpath(repo, n), "# $n\n"), ("kept.md", "changed.md"))
  git("add", "-A")
  git("commit", "-m", "First")
  write(joinpath(repo, "changed.md"), "# changed.md\n\nMore.\n")
  write(joinpath(repo, "new.md"), "# new.md\n")
  e = K.build_editor(joinpath(repo, "kept.md"))
  w = K.window!(e, size=(900px, 700px))
  sidebar!(e, w)
  show!(e, w, repo, "changed.md", "new.md")
  # git's answer comes on another task
  t = time()
  while time() - t < 10 && !("M" in texts(tab(e, "changed.md").firstchild))
    sleep(0.05); frame(w)
  end
  shot(w, "tab-git.png")
  @test "M" in texts(tab(e, "changed.md").firstchild)
  @test "U" in texts(tab(e, "new.md").firstchild)
  @test !any(in(("M", "U")), texts(tab(e, "kept.md").firstchild))
  close(w)
end

@testset "the parts of a file that changed are named" begin
  @test Changes.part_start("describe(l::TabLabel) = begin", "jl") == "describe(::TabLabel)"
  @test Changes.part_start("tab_dots(e, path) = begin", "jl") == "tab_dots"
  @test Changes.part_start("@def mutable struct TabsState", "jl") == "TabsState"
  @test Changes.part_start("export TABS_MOST, TAB_H", "jl") == "exports"
  @test Changes.part_start("# --- the files that are open, as tabs -----", "jl") == "the files that are open, as tabs"
  @test Changes.part_start("end", "jl") === nothing && Changes.part_start("  x = 1", "jl") === nothing
  @test Changes.part_start("for f in files", "jl") == ""   # starts code that isn't a part
  @test Changes.part_start("export async function load(a) {", "js") == "load"
  @test Changes.part_start("int main(void) {", "c") == "main"
  @test Changes.part_start(".tab > .name {", "css") == ".tab > .name"
  code = ["f(x) = begin", "  x + 1", "end", "", "g(x) = begin", "  x * 2", "end"]
  @test Changes.changed_parts(code, [(2:2, 2:2)], "a.jl") == ["f"]
  @test Changes.changed_parts(code, [(2:2, 2:2), (6:5, 6:7)], "a.jl") == ["f", "g"]
  # A change that only took lines away counts for the line that's now where they were
  @test Changes.changed_parts(code, [(4:6, 4:3)], "a.jl") == ["f"]
  page = ["# Title", "", "## Alpha", "a", "## Beta", "b"]
  @test Changes.changed_parts(page, [(6:6, 6:6)], "a.md") == ["Beta"]
  @test Changes.changed_parts(page, [(4:5, 4:6)], "a.md") == ["Alpha", "Beta"]
  # Imports and exports come last
  @test Changes.changed_parts(["@use \"./a\" b", "", "f(x) = x"], [(1:1, 1:1), (3:3, 3:3)], "a.jl") == ["f", "imports"]
  # Plain text has no parts to name
  @test isempty(Changes.changed_parts(["a", "b"], [(1:1, 1:1)], "a.txt"))
end

@testset "a tab says what changed in its file since the last commit" begin
  repo = mktempdir(dir)
  git(args...) = run(pipeline(setenv(`git -C $repo -c user.name=Test -c user.email=test@example.com -c commit.gpgsign=false $args`,
                                     merge(ENV, Dict("GIT_CONFIG_GLOBAL" => "/dev/null"))), stdout=devnull, stderr=devnull))
  git("init", "-b", "main")
  write(joinpath(repo, "kept.md"), "# kept.md\n")
  write(joinpath(repo, "page.md"), "# Page\n\n## Alpha\n\nOne.\n\n## Beta\n\nTwo.\n")
  write(joinpath(repo, "code.jl"), "first(x) = x\n\nsecond(x) = begin\n  x * 2\nend\n")
  long = "site_survey_of_the_hillside_parcel.md"
  write(joinpath(repo, long), "# Survey\n\nOne.\n")
  git("add", "-A")
  git("commit", "-m", "First")
  write(joinpath(repo, long), "# Survey\n\nTwo.\n\nThree.\n")
  write(joinpath(repo, "page.md"), "# Page\n\n## Alpha\n\nOne.\n\n## Beta\n\nTwo, and more.\n")
  write(joinpath(repo, "code.jl"), "first(x) = x\n\nsecond(x) = begin\n  y = x * 2\n  y\nend\n\nthird(x) = x\n")
  write(joinpath(repo, "new.md"), "# new.md\n\nNew.\n")
  write(joinpath(repo, "data.bin"), UInt8[0x89, 0x00, 0x0a, 0x01, 0x0a])
  e = K.build_editor(joinpath(repo, "kept.md"))
  w = K.window!(e, size=(900px, 700px))
  sidebar!(e, w)
  show!(e, w, repo, "page.md", "code.jl", "new.md", "data.bin", long)
  said(name) = texts(tab(e, name).firstchild)
  # git's answer and the count come on other tasks
  until(done; seconds=10) = (t = time(); while !done() && time() - t < seconds; sleep(0.05); frame(w); end; frame(w); done())
  @test until(() -> "+1" in said("page.md") && "+4" in said("code.jl") && "+3" in said("new.md"))
  shot(w, "tab-changes.png")
  @test "+1" in said("page.md") && "−1" in said("page.md")
  @test "+4" in said("code.jl") && "−1" in said("code.jl")
  @test "+3" in said("new.md")
  # A name too long for its tab loses letters from its middle, and the counts after it show whole
  @test until(() -> any(startswith("−"), said(long)))
  frames(w)
  r = rect(tab(e, long))
  line, name = only(drawn_at(r, "Tab words")), only(drawn_at(r, "Tab name"))
  @test any(t -> startswith(t, "site_") && occursin("…", t) && endswith(t, "l.md"), said(long))
  counts = line.children[1].children[end-1:end]
  @test all(c -> K.num(c.left + c.width) <= K.num(line.left + line.width) + 0.5, counts)
  @test K.num(name.left + name.width) <= K.num(counts[1].left)
  shot(w, "tab-long-name.png")
  # The counts are on the line of the file's name, and the line under it has only the folder
  lines(name) = (col = K.describe(tab(e, name).firstchild).children[2]; (texts(col.children[1]), texts(col.children[end])))
  top, under = lines("page.md")
  @test "page.md" in top && "+1" in top && "−1" in top
  @test under == [basename(repo)]
  @test lines("code.jl")[2] == [basename(repo)] && lines("new.md")[2] == [basename(repo)]
  # A file with no changes says where it is, and so does one that isn't text
  @test basename(repo) in said("kept.md")
  @test basename(repo) in said("data.bin") && !any(startswith("+"), said("data.bin"))
  @test !any(startswith("+"), said("kept.md"))
  # Each tab is two lines tall
  @test rect(tab(e, "kept.md")).height ≈ K.TAB_H
  # A change that isn't saved counts too, once the text has stayed the same for a moment
  K.open!(e, joinpath(repo, "page.md")); frames(w)
  K.edit!(e.buf, (5, length(e.buf.lines[5])), (5, length(e.buf.lines[5])), "\nThree.")
  frames(w)
  @test until(() -> "+2" in said("page.md"))
  close(w)
end

@testset "a tab counts the lines of its file, and not what covers its page or the lines of its bytes" begin
  repo = mktempdir(dir)
  git(args...) = run(pipeline(setenv(`git -C $repo -c user.name=Test -c user.email=test@example.com -c commit.gpgsign=false $args`,
                                     merge(ENV, Dict("GIT_CONFIG_GLOBAL" => "/dev/null"))), stdout=devnull, stderr=devnull))
  git("init", "-b", "main")
  tree, page = joinpath(repo, "tree.json"), joinpath(repo, "page.md")
  json(ns) = "{\n" * join(("  \"n$n\": $n" for n in ns), ",\n") * "\n}\n"
  write(tree, json(1:20))
  write(page, "# Page\n\nOne.\n")
  git("add", "-A")
  git("commit", "-m", "First")
  write(tree, json(0:20))
  write(page, "# Page\n\nOne.\n\nTwo.\n")
  e = K.build_editor(tree)
  w = K.window!(e, size=(900px, 700px))
  sidebar!(e, w)
  counts(name) = filter(t -> startswith(t, "+") || startswith(t, "−"), texts(tab(e, name).firstchild))
  until(done; seconds=10) = (t = time(); while !done() && time() - t < seconds; sleep(0.05); frame(w); end; frame(w); done())
  # The tree of its values covers the page of a JSON file, so the page has no lines of its own
  @test e.buf.view == :file && e.buf.lines == [""]
  until(() -> !isempty(counts("tree.json")))
  @test counts("tree.json") == ["+1"]
  # A change that something else saves in the file is counted again, though the page's lines are the same
  write(tree, json(-2:20))
  @test until(() -> counts("tree.json") == ["+3"])
  # The lines of a file's bytes aren't lines of the file
  K.open!(e, page); frames(w)
  @test until(() -> counts("page.md") == ["+2"])
  K.md_level!(e, :hex); frames(w)
  @test e.buf.view == :hex
  sleep(2Changes.QUIET); frames(w)
  sleep(0.5); frames(w)
  @test counts("page.md") == ["+2"]
  close(w)
end

@testset "the tab of a repository's folder has its branch under its name, so a long branch doesn't push the name out" begin
  repo = joinpath(mktempdir(dir), "Smart Home System")
  mkpath(repo)
  git(args...) = run(pipeline(setenv(`git -C $repo -c user.name=Test -c user.email=test@example.com -c commit.gpgsign=false $args`,
                                     merge(ENV, Dict("GIT_CONFIG_GLOBAL" => "/dev/null"))), stdout=devnull, stderr=devnull))
  branch = "tidy-folders-and-downlight-and-the-rotary-encoder"
  git("init", "-b", branch)
  write(joinpath(repo, "idea.md"), "# Idea\n")
  git("add", "-A")
  git("commit", "-m", "First")
  write(joinpath(repo, "idea.md"), "# Idea\n\nMore.\n")
  e = K.build_editor(joinpath(repo, "idea.md"))
  w = K.window!(e, size=(900px, 700px))
  sidebar!(e, w)
  K.open_folder!(e, repo); frames(w)
  name = basename(repo)
  said() = texts(tab(e, name).firstchild)
  # git's answer comes on another task
  until(done; seconds=10) = (t = time(); while !done() && time() - t < seconds; sleep(0.05); frame(w); end; frames(w); done())
  @test until(() -> branch in said())
  shot(w, "tab-branch.png")
  # The name has the top line to itself, whole, and the branch is on the line under it, after the folder that holds the repository
  col = K.describe(tab(e, name).firstchild).children[2]
  @test texts(col.children[1]) == [name]
  @test texts(col.children[end]) == [K.tab_place(repo), branch]
  # At the right end there's only the count of files with changes
  @test !any(m -> m isa K.GitBranch, K.tab_marks(e, repo))
  @test "1" in reduce(vcat, texts.(K.tab_marks(e, repo)), init=String[])
  close(w)
end

@testset "a terminal's tab has a ring that turns while a command runs" begin
  K.Terms.USUAL[] = ["/bin/sh"]
  e, w, f = window("a.md")
  term = joinpath(f, "Terminal.vt")
  write(term, "")
  K.open!(e, term); frames(w)
  v = e.nodes[(:term, term)]
  until(done; seconds=10) = (t = time(); while !done() && time() - t < seconds; sleep(0.02); frame(w); end; frame(w); done())
  started = until(() -> K.Terms.running(v) && occursin("\$", K.Terms.Screens.words(v.term)))
  @test started
  # The shell waits for a command
  @test isempty(spinners(e, "Terminal.vt"))
  K.Terms.Ptys.send!(v.shell, "sleep 4\r")
  busy = until(() -> K.Terms.busy(v), seconds=3)
  @test busy
  # The tab shows the ring while another file shows too
  K.open!(e, joinpath(f, "a.md")); frames(w)
  @test length(spinners(e, "Terminal.vt")) == 1
  shot(w, "tab-terminal.png")
  idle = until(() -> !K.Terms.busy(v), seconds=10)
  @test idle
  @test isempty(spinners(e, "Terminal.vt"))
  close(w)
end

@testset "while ⌘ is held, each tab shows its keys" begin
  e, w, f = window("a.md", "b.md", "c.md")
  show!(e, w, f, "b.md", "c.md")
  said(name) = texts(tab(e, name).firstchild)
  hold!(held) = (w.keys |= held; onkey(w, KeyPress{HOLD_CMD}(0, w)); frames(w))
  # They show as soon as ⌘ goes down, with no wait
  hold!(HOLD_CMD)
  @test all(((k, name),) -> K.key_tip("⌘$k") in said(name), enumerate(("a.md", "b.md", "c.md")))
  shot(w, "tab-keys.png")
  # They go when ⌘ comes up
  w.keys ⊻= HOLD_CMD; frames(w)
  @test !any(((k, name),) -> K.key_tip("⌘$k") in said(name), enumerate(("a.md", "b.md", "c.md")))
  # ⌘ with another key held shows none
  hold!(HOLD_CMD | Keys.shft)
  @test !(K.key_tip("⌘1") in said("a.md"))
  w.keys ⊻= HOLD_CMD | Keys.shft; frames(w)
  close(w)
end
