# Tests for the outline at the right of the page, out of agent mode, and for
# the sidebar, which lists only files and folders. See "the panel at the
# right" in window/right_panel.jl and "the outline" in agent/pane.jl. Run them
# with `KIP_FROZEN=1 julia -O0 --project=. test/outline_test.jl`. They draw a
# window that isn't on the screen.

@use Test: @test, @testset
@use "../main" => K
@use "../page/caret_span" caret_span
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse onscroll
@use "github.com/jkroso/UI.jl"...
@use "github.com/jkroso/UI.jl/Interface/abstract" skipping
@use "./drive" drive middle
@use GeometryBasics: Vec2

const dir = realpath(mktempdir())
K.SETTINGS_FILE[] = joinpath(dir, "settings")
const page = joinpath(dir, "plan.md")
write(page, """
# The plan

Words before the first section.

## Paint

Buy paint.

### Colours

Red and blue.

## Brushes

$(join(("Line $i of the brushes, with enough words in it to fill the width of the page's text and wrap." for i in 1:40), "\n\n"))

## Done

The end.
""")
const empty = mkpath(joinpath(dir, "empty"))

const e = K.build_editor(page)
K.state_of(e, K.TabsState).files = true   # the tab of the file that shows holds the folder's files, open: see test/sidebar_test.jl
e.panel = true   # the sidebar is open, with no slide
const W = 1200
const w = Window(e, size=(W * px, 800px))
const (; frames, click, key, shot) = drive(w, frames=3)
frames()

flat(r, out=Any[]) = (push!(out, r); try foreach(c -> flat(c, out), r.children) catch end; out)
"The rows of the outline that the window drew, from the top"
rows() = [r.from.from for r in flat(K.rect(e)) if hasproperty(r.from, :from) && r.from.from isa K.OutlineRow]
"The words that the outline shows"
words() = [r.from.content for r in flat(K.rect(e.nodes[:outline_pane])) if hasproperty(r.from, :content)]
"Draw the window until `f()` is true, for up to 5 seconds"
until(f) = begin
  from = time()
  while time() - from < 5
    frames(1)
    f() && return true
    sleep(0.02)
  end
  false
end
"Where the page's text is drawn, across the window: its left edge and its right, in px"
drawn() = (r = K.rect(e.nodes[:document]); (K.num(r.left), K.num(r.left + r.width)))
"End the slide of the panel at the right, so it's all the way in or out"
slid!() = (s = K.state_of(e, K.RightSlide); s.slid = (s.slid[1], 0.0); frames())

@testset "The sidebar lists the folder's files and folders, with no headings under a file" begin
  items = collect(K.file_tree(e).children)
  @test page in [item.firstchild.path for item in items] && empty in [item.firstchild.path for item in items]
  @test all(item -> item.firstchild isa K.FileLabel && !(item isa K.Tree.ItemGroup), items)
  @test K.items(K.file_tree(e)) == items
  # The tree marks the file that shows
  @test K.file_tree(e).focused.firstchild.path == page
end

"The panel at the right of the window"
side() = only(r for r in flat(K.rect(e)) if hasproperty(r.from, :name) && r.from.name == "Side")
"The Icon that `r` was drawn from, or nothing"
icon_of(r) = r.from isa Icon ? r.from : hasproperty(r.from, :from) && r.from.from isa Icon ? r.from.from : nothing
"The fill of the button `b` in the top bar, and the colour of its icon, as they were last drawn"
button_look(b) = (rs = flat(K.rect(b));
                  (only(r.from.background.color for r in rs if r.from isa Container && r.from.name == "Button"),
                   only(i.color for i in map(icon_of, rs) if i !== nothing)))

@testset "A page of Markdown has its outline at the right, as the sidebar is at the left, and the page's text is beside it" begin
  o = K.right_view(e)
  @test o isa K.OutlinePane && K.right_on(e) && K.right_opened(e) == 1
  # The page's one biggest heading is the outline's title, and its sections are the headings a level down
  @test [r.title for r in rows()] == ["Paint", "Colours", "Brushes", "Done"]
  @test "The plan" in words() && "3 sections" in words()
  # The panel runs from the window's top to its bottom, at its right edge, and the text ends before it
  panel = side()
  @test K.num(panel.left + panel.width) == W && K.num(panel.top) == 0 && K.num(panel.height) == 800
  @test K.num(panel.width) == K.num(K.right_w(e)) == min(K.num(K.OUTLINE_W), W * 0.22)
  @test K.num(K.text_left(e) + K.text_width(e)) <= K.num(panel.left)
  @test drawn()[1] ≈ K.num(K.text_left(e)) atol=1
  @test drawn()[2] <= K.num(panel.left)
  # The outline's head is under the top bar, and the button that hides it is at the bar's right end, over the panel
  @test K.num(K.rect(o).top) >= K.num(K.above_page(e))
  b = only(K.right_part(e))
  @test b === e.nodes[:right_panel] && b.icon == "layout-sidebar-reverse"
  r = K.rect(b)
  @test K.num(r.left + r.width) ≈ W - 10 atol=1
  @test K.num(r.top) < K.num(K.TOPBAR_H) && K.tip(b) == "Hide the outline  Right ⌘\\"
  # While its panel is open, the button has no box, and its icon is brighter than a closed panel's
  @test button_look(b) == (K.clear, K.colours.ink)
  # The ladder is over the page, at its right edge, so the menu of the levels drops down over the page that it's about
  ladder = K.rect(e.nodes[:mode])
  @test K.num(ladder.left + ladder.width) == K.num(panel.left) - 8
  # The outline shows where you are in the page, so the page has no scroll bar
  @test K.outline_shows(e) && e.scroll.scrollbar == ScrollbarMode.never
  shot("outline")
end

@testset "A click on a heading in the outline puts the caret there and glides the page to it" begin
  brushes = only(r for r in rows() if r.title == "Brushes")
  at = K.rect(brushes)
  click((at.left + 60px, at.top + at.height / 2))
  @test e.buf.caret[1] == findfirst(==("## Brushes"), e.buf.lines)
  @test until(() -> K.state_of(e, K.PageGlide).line == 0)
  frames(2)
  @test brushes.now && e.scroll.offset > 0px
  @test K.top_of_line(e, brushes.line) - K.num(e.scroll.offset) ≈ K.num(K.READ_AT)
end

"Turn the wheel over the page so that it goes `by` px further down, as far as it goes, and draw a few frames"
wheel(by) = begin
  w.mouse = typeof(w.mouse)(K.text_left(e) + 40px, 400px)
  onscroll(w, Vec2{px}(0px, px(-by / 30)), true)
  frames(3)
end

"The pixels of the outline of the window `w`, as the next frame shows them. With `afresh`, the frame paints the whole window."
outline_pixels(w=w, e=e; afresh=false) = begin
  saved = skipping[]
  afresh && (skipping[] = false)
  p = try copy(frame(w)) finally skipping[] = saved end
  r, k = K.rect(e.nodes[:outline_pane]), size(p, 2) / W
  y, x = round.(Int, k .* K.num.((r.top, r.left)))
  p[y+1:end, x+1:end]
end

@testset "A row of the outline keeps its words as the mouse comes to it and leaves" begin
  frames()
  before = outline_pixels()
  for row in rows()   # one a level in, "Colours", is clear of the line at the left, so only its words are painted
    x, y = middle(row)
    w.mouse = Vec2{px}(x * px, y * px); onmouse(w, MouseMove(w.mouse, w))
    over = outline_pixels()
    @test frame_stats(w).dirty_area < 0.3
    @test (over == before) == (row.now && !row.opens)   # the row that you're reading has the colour already
    @test over == outline_pixels(afresh=true)
    frames(1)
    w.mouse = Vec2{px}(500px, 400px); onmouse(w, MouseMove(w.mouse, w))
    @test outline_pixels() == before
  end
end

# An outline of more than 40 rows draws only the ones that show, so it's tried with a few rows and with many
@testset "As you scroll, the outline's dot leaves nothing behind on the line, however far in the line is: $n parts" for n in (3, 15)
  file = joinpath(dir, "deep $n.md")
  lines = join(("Line $i, which is here to be scrolled past." for i in 1:6), "\n\n")
  write(file, "# Deep\n\n" * join(("## Part $i\n\n$lines\n\n### Piece $i\n\n$lines\n\n#### Bit $i\n\n$lines\n" for i in 1:n), "\n"))
  e = K.build_editor(file)
  w = Window(e, size=(W * px, 800px))
  for _ in 1:3; frame(w) end
  l = K.outline_line(e)
  @test length(l.rows) == 3n && maximum(K.line_depth, l.rows) == 2
  foot = K.lowest_top(e)
  wrong, seen = Int[], Set{Int}()
  for y in vcat(range(0, foot, length=4n), range(foot, 0, length=3n))   # down the page, and back up at another pace
    e.scroll.offset = px(round(y))
    part = outline_pixels(w, e)
    push!(seen, K.line_depth(l.rows[l.now]))
    part == outline_pixels(w, e, afresh=true) || push!(wrong, round(Int, y))
    frame(w)   # a frame after one that painted all paints all too, and the next one only what changed
  end
  @test seen == Set(0:2)
  @test isempty(wrong)
  # With the parts folded, the line is straight, and nothing is left of where it went further in
  o = e.nodes[:outline_pane]
  for folded in (Set((2, "Part $i") for i in 1:n), Set())
    empty!(o.folded); union!(o.folded, folded)
    part = outline_pixels(w, e)
    @test length(l.rows) == (isempty(folded) ? 3n : n)
    @test part == outline_pixels(w, e, afresh=true)
    frame(w)
  end
end

@testset "When the caret moves, the outline's dot goes to it, and when you scroll it's where you read" begin
  now() = only(r.title for r in rows() if r.now)
  b = e.buf
  b.reading = false
  red = findfirst(==("Red and blue."), b.lines)
  # At the top of the page you read the first section, but the caret is in the one under it
  b.caret = b.anchor = (red, 0)
  e.scroll.offset = 0px
  frames(2)
  @test K.num(e.scroll.offset) == 0 && now() == "Colours"
  # Scrolled on till the window doesn't show the caret, the dot is where you read again
  tenth = findfirst(startswith("Line 10 of the brushes"), b.lines)
  e.scroll.offset = K.px(K.top_of_line(e, tenth) - K.num(K.READ_AT))
  frames(2)
  @test now() == "Brushes"
  # A page that you only read has no caret, and the dot is where you read
  b.caret = b.anchor = (red, 0)
  b.reading = true
  e.scroll.offset = 0px
  frames(2)
  @test now() == "Paint"
  b.reading = false
end

@testset "A scroll takes the dot from a caret that the window still shows, and a click or a key brings it back" begin
  now() = only(r.title for r in rows() if r.now)
  b = e.buf
  b.reading = false
  # The caret is near the bottom of the window, in Brushes, and the top of the window is in Paint
  first_line = findfirst(startswith("Line 1 of the brushes"), b.lines)
  e.scroll.offset = 0px
  frames(2)
  b.caret = b.anchor = (first_line, 0)
  K.touch!(e)
  frames(3)
  @test e.scroll.offset == 0px && now() == "Brushes"
  # You scroll till Paint is at the top. The window still shows the caret, but the dot is at Paint.
  paint = K.top_of_line(e, findfirst(==("## Paint"), b.lines)) - K.num(K.READ_AT)
  wheel(paint + 5)
  @test K.num(e.scroll.offset) ≈ paint + 5
  @test 0 < K.num(K.PAGE_TOP + caret_span(e)[1] - e.scroll.offset) < K.num(e.scroll.viewport)
  @test now() == "Paint"
  # The path in the top bar says the same
  @test [x.title for x in K.focus_parts(e)] == ["The plan", "Paint"]
  # It stays there in the frames after the scroll, and when the window comes to the front, which makes the caret blink again
  e.blink = time(); frames(3)
  @test now() == "Paint"
  # A key at the caret, though it doesn't move it, takes the dot back to it
  K.touch!(e); frames(3)
  @test now() == "Brushes" && [x.title for x in K.focus_parts(e)] == ["The plan", "Brushes"]
  wheel(-5)
  @test now() == "Paint"
  key(Keys.right)
  @test now() == "Brushes"
  # All the way down the page with the wheel, the dot only goes down, and it ends on the last section
  e.scroll.offset = 0px; frames(2)
  b.caret = b.anchor = (first_line, 0); K.touch!(e); frames(3)
  l = K.outline_line(e)
  wheel(30)
  seen = [l.now + l.part]
  for _ in 1:400
    was = e.scroll.offset
    wheel(30)
    e.scroll.offset == was && break
    push!(seen, l.now + l.part)
  end
  @test issorted(seen) && length(seen) > 20
  @test now() == "Done" && l.part == 1.0
end

@testset "The outline's dot is at the section at the window's top till near the foot of the page, and at the foot at the page's end" begin
  now() = only(r.title for r in rows() if r.now)
  b = e.buf
  b.reading = false
  # The caret is in a section over the window, so the dot is where you read
  red = findfirst(==("Red and blue."), b.lines)
  b.caret = b.anchor = (red, 0)
  e.scroll.offset = 0px
  frames(2)
  reach = K.page_seen(e)[3]
  done = findfirst(==("## Done"), b.lines)
  foot, tall = K.lowest_top(e), K.num(e.scroll.viewport)
  # Near the foot, the window shows all of Done, but it's still Brushes at the top that you read
  e.scroll.offset = K.px(foot - tall * K.READ_FOOT)
  frames(2)
  @test K.top_of_line(e, done) < K.num(e.scroll.offset) + tall
  @test now() == "Brushes" && !("Finished" in words())
  @test K.read_to(e)[1] ≈ K.num(e.scroll.offset) + K.num(K.READ_AT)
  # At the foot, Brushes is still at the window's top. Done can't come up there, so the dot has gone down to it.
  e.scroll.offset = K.px(foot)
  frames(2)
  @test K.top_of_line(e, done) > foot + K.num(K.READ_AT)
  @test now() == "Done" && K.outline_line(e).part == 1.0
  # The head says that you've read all of the page, and the agent and the top bar are told the same section
  @test "Finished" in words()
  @test K.section_in_view(e).title == "Done"
  @test [x.title for x in K.focus_parts(e)] == ["The plan", "Done"]
  # A click on Done puts the caret on it, so the dot goes there, though the page can't bring it up to the top
  e.scroll.offset = 0px
  frames(2)
  at = K.rect(only(r for r in rows() if r.title == "Done"))
  click((at.left + 60px, at.top + at.height / 2))
  @test until(() -> K.state_of(e, K.PageGlide).line == 0)
  frames(2)
  @test b.caret[1] == done && now() == "Done" && K.num(e.scroll.offset) ≈ reach
end

@testset "The button hides the outline, and the page's text takes its room" begin
  card = side()
  click(e.nodes[:right_panel]); slid!()
  @test !e.right && K.right_opened(e) == 0 && K.right_panel(e) == ()
  b = only(K.right_part(e))
  @test b === e.nodes[:right_panel] && b.icon == "layout-sidebar-reverse" && K.tip(b) == "Show the outline  Right ⌘\\"
  @test button_look(b)[2] == K.colours.dim   # the mouse is still on it, so it has the box of a button under the mouse
  r = K.rect(b)
  @test K.num(r.left + r.width) ≈ W - 10 atol=1
  # The text is in the middle of the room beside the sidebar, and runs past where the card was
  left = K.num(K.side_w(e))
  @test K.num(K.text_left(e) + K.text_width(e) / 2) ≈ left + (W - left) / 2 atol=2
  @test K.num(K.text_left(e) + K.text_width(e)) > K.num(card.left)
  @test drawn()[1] ≈ K.num(K.text_left(e)) atol=1
  @test drawn()[2] > K.num(card.left)
  @test !K.outline_shows(e) && e.scroll.scrollbar == ScrollbarMode.hover
  # The setting is for every window and every page: another page has no outline either, till the button shows it again
  click(b); slid!()
  @test e.right && K.right_opened(e) == 1 && only(K.right_part(e)) === b
end

"""
Press ⌘\\ with the ⌘ key at the right of the space bar, with the one at the
left, or with both. The window isn't on the screen, so `CMD_KEYS` says which.
"""
backslash(; right=false, both=false) = begin
  K.CMD_KEYS[] = both ? :both : right ? :right : :left
  w.keys |= Keys.cmd
  try onkey(w, KeyPress{Keys.backslash}(0, w)) finally (w.keys ⊻= Keys.cmd; K.CMD_KEYS[] = :left) end
  frames()
end
"End the slide of the sidebar, so it's all the way in or out"
side_slid!() = (e.slid = 0.0; frames())

@testset "⌘\\ with the right ⌘ shows and hides the panel at the right, and with the left ⌘ the sidebar" begin
  @test e.right && e.panel && K.right_opened(e) == 1
  # The button's tooltip says the key, as the sidebar's button does
  @test K.tip(e.nodes[:right_panel]) == "Hide the outline  Right ⌘\\"
  backslash(right=true); slid!()
  @test !e.right && K.right_opened(e) == 0 && e.panel
  @test K.tip(e.nodes[:right_panel]) == "Show the outline  Right ⌘\\"
  backslash(right=true); slid!()
  @test e.right && K.right_opened(e) == 1 && e.panel
  # The left ⌘ hides the sidebar and shows it again, and the outline stays
  backslash(); side_slid!()
  @test !e.panel && e.right
  backslash(); side_slid!()
  @test e.panel && e.right
  # While the sidebar has the keyboard, the right ⌘ hides the outline, and the sidebar keeps the keyboard
  K.focus_panel!(e); frames()
  @test w.focus === K.file_tree(e)
  backslash(right=true); slid!()
  @test !e.right && e.panel && w.focus === K.file_tree(e)
  backslash(right=true); slid!()
  @test e.right && K.right_opened(e) == 1
  # The left ⌘ there still hides the sidebar, and gives the keyboard back to the text
  backslash(); side_slid!()
  @test !e.panel && w.focus === e && e.right
  K.toggle_panel!(e); side_slid!()
  @test e.panel
end

@testset "⌘\\ with both ⌘ keys hides the sidebar and the outline when either shows, and else shows the two" begin
  @test e.panel && e.right
  backslash(both=true); side_slid!(); slid!()
  @test !e.panel && !e.right && K.right_opened(e) == 0
  backslash(both=true); side_slid!(); slid!()
  @test e.panel && e.right && K.right_opened(e) == 1
  # With only the outline showing, both hide, and then both show
  backslash(); side_slid!()
  @test !e.panel && e.right
  backslash(both=true); side_slid!(); slid!()
  @test !e.panel && !e.right
  backslash(both=true); side_slid!(); slid!()
  @test e.panel && e.right
  # While the sidebar has the keyboard, both hide, and the text gets the keyboard back
  K.focus_panel!(e); frames()
  @test w.focus === K.file_tree(e)
  backslash(both=true); side_slid!(); slid!()
  @test !e.panel && !e.right && w.focus === e
  backslash(both=true); side_slid!(); slid!()
  @test e.panel && e.right
  # A page with no panel at the right has only the sidebar to show and hide
  K.show_folder!(e, empty); frames()
  @test K.right_view(e) === nothing
  backslash(both=true); side_slid!()
  @test !e.panel && e.right
  backslash(both=true); side_slid!()
  @test e.panel && e.right
  K.open!(e, page); frames()
  @test K.right_view(e) isa K.OutlinePane && K.right_opened(e) == 1
end

@testset "A page with no outline, like an empty folder's, has no panel and no button" begin
  K.show_folder!(e, empty); frames()
  @test K.right_view(e) === nothing && K.right_part(e) == () && K.right_panel(e) == ()
  K.open!(e, page); frames()
  @test K.right_view(e) isa K.OutlinePane && K.right_opened(e) == 1
end

@testset "An HTML file has the headings of its page in the outline, and the page ends where the outline starts" begin
  html = joinpath(dir, "site.html")
  write(html, """<!DOCTYPE html><title>A site</title><body style="margin:0;font:16px/20px Helvetica">
    <h1>A site</h1><p>Words.</p><h2>First</h2><p>More words.</p><h2>Second</h2><p>The end.</p></body>""")
  K.open!(e, html); frames()
  b = e.nodes[(:html, html)].browser
  t0 = time()
  while (K.Browsers.loading(b) || b.view.page === nothing || time() < b.rest) && time() - t0 < 10
    sleep(0.02); frames(1)
  end
  frames()
  @test K.html_shown(e) && K.right_view(e) isa K.OutlinePane
  @test [r.title for r in rows()] == ["First", "Second"]
  card, r = K.rect(e.nodes[:outline_pane]), K.rect(b)
  @test K.num(r.left + r.width) <= K.num(card.left) && r.width == K.page_room(e)[1]
  K.open!(e, page); frames()
end

@testset "Slides have no outline" begin
  K.slides!(e); frames()
  @test K.slideshow(e) !== nothing && K.right_view(e) === nothing
  K.slides!(e); frames()
  @test K.slideshow(e) === nothing && K.right_view(e) isa K.OutlinePane
end

close(w)
