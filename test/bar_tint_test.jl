# Tests for the top bar over a web page, which takes the page's colour as a
# browser's bar does: see "the top bar over a web page" in top_bar.jl, and
# `edge_colour` in UI.jl/Interface/Web/paint.jl. Run them with
# `julia -O0 --project=. test/bar_tint_test.jl`. They write HTML files into a
# temporary folder, and show them in a window that isn't on the screen. Set
# `LADDER_SHOTS` to a folder, and they save pictures of the window there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse onscroll
@use "github.com/jkroso/UI.jl" rect popups frame save_png hittest
@use GeometryBasics: Vec2
@use "github.com/jkroso/UI.jl/Interface/testing" pixels
@use "./drive" drive
const HOLD_CMD = Sys.isapple() ? Keys.cmd : Keys.ctrl   # ⌘, which is Ctrl on Windows and Linux
const px = K.px

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")   # agent mode keeps the card's width there
file(name, text) = (path = joinpath(dir, name); write(path, text); path)

# A dark header over a light page, as many sites have
const site = file("site.html", """<!DOCTYPE html><title>A site</title>
  <body style="margin:0;background:rgb(251,250,247);font:16px/20px Helvetica">
  <header style="height:80px;background:rgb(20,40,70);color:white">A dark header</header>
  <div style="height:3000px">The article</div></body>""")
# A page that says its colour, over a gradient that has no one colour
const said = file("said.html", """<!DOCTYPE html><title>Said</title><meta name="theme-color" content="#7a1f3d">
  <body style="margin:0"><div style="height:80px;background:linear-gradient(to right, red, blue)"></div></body>""")
# A gradient along the top, and nothing said
const mixed = file("mixed.html", """<!DOCTYPE html><title>Mixed</title>
  <body style="margin:0"><div style="height:80px;background:linear-gradient(to right, red, blue)"></div></body>""")
# A page with no colour of its own is white, as a browser shows it
const plain = file("plain.html", "<title>Plain</title><body style='margin:0'><p>Words</p></body>")
const notes = file("notes.md", "# Notes\n\nSome words.\n")
# A dark page
const dark = file("dark.html", "<title>Dark</title><body style='margin:0;background:rgb(24,24,28);color:white'><p>Words</p></body>")
# Sections whose left edge uses an SVG grid and an invisible gradient overlay, as github.com does
const sections = file("sections.html", """<!DOCTYPE html><title>Sections</title>
  <body style="margin:0;background:#ffffff">
  <div style="height:300px;background:#ffffff">Top</div>
  <div style="position:relative;height:400px">
    <svg width="1000" height="400" viewBox="0 0 1000 400" style="display:block">
      <rect width="1000" height="400" fill="#f2f5f3"/>
      <path d="M0 20 H1000 M0 40 H1000 M0 60 H1000 M0 80 H1000 M0 100 H1000 M0 120 H1000 M0 140 H1000 M0 160 H1000 M0 180 H1000 M0 200 H1000" stroke="#dfe5e1" stroke-width="1"/>
    </svg>
  </div>
  <div style="position:relative;height:400px;background:rgb(20,40,70)">
    <div style="position:absolute;inset:0;width:64px;opacity:0;background:linear-gradient(to right, white, transparent)"></div>
  </div>
  <div style="height:2000px;background:#ffffff">End</div></body>""")

const e = K.build_editor(site)
const w = Window(e, size=(1000px, 800px))
const (; frames, shot, click, at) = drive(w, frames=3)
e.panel = false   # the sidebar is closed, with no slide
frames()

browser() = e.nodes[(:html, e.buf.path)].browser
"Draw frames until the page has had its last layout: a slow page rests after each layout"
settle() = (b = browser(); while time() < b.rest; sleep(0.02); frames(1) end; frames())
"The colour of the window's picture at a place in the window, as red, green and blue"
colour_at((x, y)) = begin
  path = joinpath(dir, "window.png")
  save_png(path, w)
  ps = pixels(path)
  k = size(ps, 2) / K.num(K.window_size(e)[1])   # the picture's pixels to a px of the window
  p = ps[round(Int, y * k), round(Int, x * k)]
  (Int(p >> 16 & 0xff), Int(p >> 8 & 0xff), Int(p & 0xff))
end
rgb(c) = round.(Int, 255 .* Float64.((c.r, c.g, c.b)))
near(a, b) = all(abs.(a .- b) .< 6)
# A place in the bar with no button or name on it: over the buttons, right of the middle
const BAR_SPOT = (680, 3)

@testset "the colour along the top of a page" begin
  Paint = K.Web.Paint
  wide = 800.0
  list(items, background=0x00000000) = (l = Paint.List(Paint.Item[items...], Paint.Link[], Paint.Words[], wide, 600.0, background, s -> nothing, "",
                                                         nothing, nothing, Paint.Clip[], Paint.Order[], nothing, 0, IdDict{Paint.Box,Tuple{Float64,Float64}}(),
                                                         IdDict{Paint.Box,Tuple{Float64,Float64,Int}}(), Paint.SAME, 0, "",
                                                         Paint.Place[], Vector{Vector{Paint.Item}}[], Ref{Any}(nothing), NTuple{4,Float64}[]); l)
  fill(x, y, w, h, c) = Paint.Fill(x, y, w, h, Paint.SQUARE, c)
  # Nothing drawn: what's under the page, or the page's own background
  @test Paint.edge_colour(list(()), 0) == 0xffffffff
  @test Paint.edge_colour(list((), 0xff102030), 0) == 0xff102030
  # A header across the page, and the page under it further down
  head = fill(0, 0, wide, 80, 0xff142846)
  @test Paint.edge_colour(list((head,)), 0) == 0xff142846
  @test Paint.edge_colour(list((head,)), 100) == 0xffffffff
  # A column in the middle that's narrower than the page leaves the colour at the sides
  @test Paint.edge_colour(list((fill(300, 0, 200, 80, 0xff000000),)), 0) == 0xffffffff
  # A colour that's half see-through is mixed with what's under it
  @test Paint.edge_colour(list((fill(0, 0, wide, 80, 0x80000000),)), 0) == 0xff7f7f7f
  # What's cut off doesn't count, and nor does what's turned. What's only moved does.
  @test Paint.edge_colour(list((Paint.Clip(0, 200, wide, 100, Paint.SQUARE), head, Paint.Unclip())), 0) == 0xffffffff
  @test Paint.edge_colour(list((Paint.Move((0.0, 1.0, -1.0, 0.0, 0.0, 0.0)), head, Paint.Unmove())), 0) == 0xffffffff
  @test Paint.edge_colour(list((Paint.Move((1.0, 0.0, 0.0, 1.0, 0.0, 100.0)), head, Paint.Unmove())), 120) == 0xff142846
  # A piece that's half see-through
  @test Paint.edge_colour(list((Paint.Layer(0.5, :normal, Paint.Effect[], nothing), fill(0, 0, wide, 80, 0xff000000), Paint.Unlayer())), 0) == 0xff808080
  # Down the page's left edge: the header beside the top of the view, and the page under it further down
  @test Paint.side_colour(list((head,)), 0, 10, 60) == 0xff142846
  @test Paint.side_colour(list((head,)), 100, 10, 60) == 0xffffffff
  # Beside the header's bottom edge it's the colour of three or more of five points down the edge
  @test Paint.side_colour(list((head,)), 40, 10, 60) == 0xff142846
  @test Paint.side_colour(list((head,)), 60, 10, 60) == 0xffffffff
  # A column in the middle leaves the colour at the edge
  @test Paint.side_colour(list((fill(300, 0, 200, 800, 0xff000000),)), 0, 10, 60) == 0xffffffff
  # What's fixed in the view stays beside it as the page scrolls
  @test Paint.side_colour(list((Paint.Pin(), head, Paint.Unpin())), 500, 10, 60) == 0xff142846
  # An invisible (opacity: 0) gradient overlay doesn't hide the colour under it
  grad_h = Paint.Backing(0, 0, wide, 80, Paint.SQUARE, Paint.Blend(:linear, false, 90.0, 0.5, 0.5, "", UInt32[0xff142846, 0xffffffff], Any[nothing, nothing]), 0, 0, wide, 80, (:no_repeat, :no_repeat), 0, 0, 16.0, C_NULL)
  @test Paint.side_colour(list((head, Paint.Layer(0.0, :normal, Paint.Effect[], nothing), grad_h, Paint.Unlayer())), 0, 10, 60) == 0xff142846
  @test Paint.edge_colour(list((head, Paint.Layer(0.0, :normal, Paint.Effect[], nothing), grad_h, Paint.Unlayer())), 0) == 0xff142846
  # A horizontal gradient has one colour down its left edge; a strong vertical rainbow has none
  @test Paint.side_colour(list((grad_h,)), 0, 10, 60) == 0xff142846
  grad_v = Paint.Backing(0, 0, wide, 80, Paint.SQUARE, Paint.Blend(:linear, false, 180.0, 0.5, 0.5, "", UInt32[0xffff0000, 0xff0000ff], Any[nothing, nothing]), 0, 0, wide, 80, (:no_repeat, :no_repeat), 0, 0, 16.0, C_NULL)
  @test Paint.side_colour(list((grad_v,)), 0, 10, 60) === nothing
  # A sticky section stays beside the tab while scrolled within its containing block
  stick = Paint.Stick(0.0, 80.0, 0.0, NaN, 0.0, 600.0)
  @test Paint.side_colour(list((stick, head, Paint.Unstick())), 300, 10, 60) == 0xff142846
end

@testset "the bar takes the colour of the page's top" begin
  @test K.html_shown(e)
  tint = K.bar_tint(e)
  @test tint !== nothing && rgb(tint) == (20, 40, 70)
  # The window's ink doesn't show on a dark colour, so the bar has the dark theme's
  inks = K.bar_inks(e)
  @test all(p -> p === K.TINT_COLOURS, inks[1:2])
  # The right end lies over the outline, which has the window's colours, as the sidebar has
  @test K.outline_shows(e) && inks[3] === nothing
  @test K.TINT_COLOURS.ink == K.NIGHT.ink && K.TINT_COLOURS.bg == tint
  @test near(colour_at(BAR_SPOT), (20, 40, 70))
  # The bar's part and the page meet with no line between them
  @test near(colour_at((680, K.num(K.TOPBAR_H) - 0.25)), (20, 40, 70))
  # The window's own colours are back after the bar: the page's colours are in use
  @test K.colours_over[] === nothing && K.colours.bg != K.TINT_COLOURS.bg
  shot("bar-tint-dark")
end

@testset "the colour changes as the page scrolls" begin
  K.Browsers.scroll!(browser(), 400)
  settle()
  @test rgb(K.bar_tint(e)) == (251, 250, 247)
  # The window's own ink shows on a light colour
  @test K.TINT_COLOURS.ink == K.colours.ink
  @test near(colour_at(BAR_SPOT), (251, 250, 247))
  shot("bar-tint-light")
  K.Browsers.scroll!(browser(), 0)
  settle()
  @test rgb(K.bar_tint(e)) == (20, 40, 70)
end

@testset "over the sidebar the bar keeps the window's colours" begin
  e.panel = true
  frames()
  inks = K.bar_inks(e)
  @test inks[1] === nothing && inks[2] === K.TINT_COLOURS && inks[3] === nothing   # the right end is over the outline
  side = K.num(K.side_w(e))
  @test near(colour_at((side / 2, 3)), rgb(K.colours.panel))
  @test near(colour_at((side + 300, 3)), (20, 40, 70))
  shot("bar-tint-sidebar")
  e.panel = false
  frames()
end

@testset "the sidebar's tab of a web page is a part of the page, in the colour of the page beside it" begin
  e.panel = true
  frames(); sleep(K.SLIDE_TIME); frames()
  side = K.num(K.side_w(e))
  "The colour of the cutout beside the tab that shows, between its row and the sidebar's edge"
  tab_colour() = (r = K.joined_rect(e); colour_at((side - 2, K.num(r.top + r.height / 2))))
  # The tab joins the page, as a Markdown page's does. It's beside the page's dark header, so it's dark, with the dark theme's words.
  r = K.joined_rect(e)
  @test r !== nothing && rgb(K.page_side(e, r.top, r.top + r.height)) == (20, 40, 70) && near(tab_colour(), (20, 40, 70))
  @test K.TAB_COLOURS.ink == K.NIGHT.ink && K.colours_over[] === nothing
  shot("tab-beside-header")
  # The header scrolls away, and the tab has the colour of the page that's beside it now, with the window's ink
  K.Browsers.scroll!(browser(), 400)
  settle()
  @test near(tab_colour(), (251, 250, 247)) && K.TAB_COLOURS.ink == K.colours.ink && K.colours_over[] === nothing
  shot("tab-beside-article")
  K.Browsers.scroll!(browser(), 0)
  settle()
  # A dark page
  K.open!(e, dark)
  frames()
  settle()
  sleep(K.SLIDE_TIME); frames()   # the cutout slides to the new tab
  @test near(tab_colour(), (24, 24, 28)) && K.TAB_COLOURS.ink == K.NIGHT.ink
  # SVG-backed grid sections and sections under opacity:0 overlays update the tab as the wheel scrolls
  K.open!(e, sections)
  frames()
  settle()
  sleep(K.SLIDE_TIME); frames()
  @test near(tab_colour(), (255, 255, 255))
  br = rect(browser())
  w.mouse = typeof(w.mouse)(br.left + 100px, br.top + 100px)
  onscroll(w, Vec2{px}(0px, -12px))   # scroll 360px into the SVG grid section
  settle()
  @test near(tab_colour(), (242, 245, 243)) && K.TAB_COLOURS.ink == K.colours.ink
  onscroll(w, Vec2{px}(0px, -14px))   # scroll another 420px (780px total) into the dark section under opacity:0 gradient
  settle()
  @test near(tab_colour(), (20, 40, 70)) && K.TAB_COLOURS.ink == K.NIGHT.ink
  # A Markdown page's tab has the window's colour
  K.open!(e, notes)
  frames(); sleep(K.SLIDE_TIME); frames()
  @test K.page_side(e) === nothing && near(tab_colour(), rgb(K.colours.bg))
  K.open!(e, site)
  e.panel = false
  frames()
  settle()
end

@testset "a page's theme-color" begin
  K.open!(e, said)
  frames()
  settle()
  @test rgb(K.bar_tint(e)) == (0x7a, 0x1f, 0x3d)
  @test near(colour_at(BAR_SPOT), (0x7a, 0x1f, 0x3d))
end

@testset "a page with no one colour at its top leaves the bar as it was" begin
  K.open!(e, mixed)
  frames()
  settle()
  @test K.bar_tint(e) === nothing && K.bar_inks(e) == (nothing, nothing, nothing)
  @test near(colour_at(BAR_SPOT), rgb(K.colours.bg))
  # A page with no colour of its own is white, as a browser shows it
  K.open!(e, plain)
  frames()
  settle()
  @test rgb(K.bar_tint(e)) == (255, 255, 255)
end

@testset "only a page of HTML gives the bar its colour" begin
  K.open!(e, site)
  frames()
  settle()
  @test K.bar_tint(e) !== nothing
  # ⌘E shows the file's text, and the bar has the window's colours
  was = w.keys
  w.keys |= HOLD_CMD
  onkey(w, KeyPress{Keys.e}(0, w))
  onkey(w, KeyRelease{Keys.e}(0, w))
  w.keys = was
  frames()
  @test e.buf.view == :text && K.bar_tint(e) === nothing
  @test near(colour_at(BAR_SPOT), rgb(K.colours.bg))
  K.open!(e, notes)
  frames()
  @test K.bar_tint(e) === nothing && K.bar_inks(e) == (nothing, nothing, nothing)
end

@testset "a page of HTML has no button that opens it in a web browser" begin
  K.open!(e, site)
  frames()
  @test K.html_page(e.buf) && K.outside_button(e) == ()
end

@testset "a file that the Mac opens in Ladder has no button that opens it in Ladder" begin
  K.open!(e, notes)
  frames()
  # What macOS would say for the file is kept for 5 seconds, so the test says it. K.OPENERS is another thing.
  openers = parentmodule(K.opener).OPENERS
  openers[notes] = ("/Applications/Ladder.app", time())
  @test K.outside_button(e) == () && !any(startswith("Open in "), filter(!=("Open in New Window"), K.file_menu(notes)))
  openers[notes] = ("/System/Applications/TextEdit.app", time())
  @test length(K.outside_button(e)) == 1 && K.tip(K.outside_button(e)[1]) == "Open in TextEdit" && "Open in TextEdit" in K.file_menu(notes)
  delete!(openers, notes)
end

@testset "the path over the file's name has the bar's colours" begin
  K.open!(e, site)
  frames()
  K.level!(e, 3)   # its page: an earlier test left it at its text
  frames()
  settle()
  r = rect(e.nodes[:title])
  x, y = K.num(r.left + r.width / 2), K.num(r.top + r.height / 2)
  w.mouse = typeof(w.mouse)(px(x), px(y))
  onmouse(w, MouseMove(Vec2{px}(px(x), px(y)), w))
  frames(1)
  sleep(K.TT_WAIT + 0.05)
  frames()
  @test any(p -> p.key == :title_trail, popups(w))
  path = rect(K.state_of(e, K.TitlePathState).trail)
  @test near(colour_at((K.num(path.left) + 4, K.num(path.top + path.height / 2))), (20, 40, 70))
  shot("bar-tint-path")
  # Over a page with no colour of its own the path has the window's colours, as before
  K.open!(e, notes)
  frames()
  sleep(K.TT_WAIT + 0.05)
  frames()
  path = rect(K.state_of(e, K.TitlePathState).trail)
  any(p -> p.key == :title_trail, popups(w)) && @test near(colour_at((K.num(path.left) + 4, K.num(path.top + path.height / 2))), rgb(K.colours.bg))
end

@testset "in agent mode a web page's card runs up to the window's top with its name over the agent's pane, or with no outline starts under the bar with its name over the card" begin
  K.open!(e, site)
  frames()
  K.level!(e, 3)
  frames()
  settle()
  K.agent_mode!(e)
  frames()
  settle()
  # The mouse on the page, so the path over the name is closed
  w.mouse = typeof(w.mouse)(px(800), px(400))
  onmouse(w, MouseMove(Vec2{px}(px(800), px(400)), w))
  frames()
  @test !any(p -> p.key == :title_trail, popups(w))
  @test K.agent_shows(e) && K.name_on_pane(e) && K.card_high(e) && rgb(K.bar_tint(e)) == (20, 40, 70)
  # With the outline at the right, the card and the page run up to the window's top, as the panes do
  card = rect(e.nodes[:page_card])
  @test card.top == K.under_bar(e) == K.PAGE_CARD_GAP
  # The file's name is in the bar over the agent's pane, left of the card, in the middle of the bar's height
  title = rect(e.nodes[:title])
  @test title.left + title.width <= card.left && title.left > 200px
  @test abs(K.num(title.top + title.height / 2 - K.bar_height(e) / 2)) <= 1
  # The bar has the panes' colours, and the glass is beside the name
  @test all(p -> p === K.PANE_COLOURS, K.bar_inks(e))
  @test near(colour_at((K.num(title.left) - 4, K.num(title.top + title.height / 2))), rgb(K.glass_colour(e)))
  # The page's dark header is at the card's top, with nothing of the bar over it, and the page takes the clicks there.
  # Its words are on the header's first line, so the colours are looked at under them, still in the bar's height.
  left, wide = K.page_card_span(e)
  @test all(x -> near(colour_at((x, 36)), (20, 40, 70)), K.num(left) + 20:10:K.num(left + wide) - 20)
  over = hittest(w, Vec2{px}(left + wide / 2, 20px))
  @test !(over isa K.TopBar) && !(over isa K.BarEnd)
  # The bar's right end is on its own, over the outline, with its buttons
  ends = rect(e.nodes[:bar_end])
  @test ends.left >= card.left + card.width && ends.left + ends.width == w.size[1]
  @test hittest(w, Vec2{px}(ends.left + ends.width - 20px, 20px)) !== nothing
  # A pinned path shows with the mouse on the page. It lies between the agent's name and the button after the file's
  # name, so it covers neither, and it ends where the file's name ends.
  e.pinned = true
  frames()
  frames()
  @test K.trail_pinned(e) && any(p -> p.key == :title_trail, popups(w))
  pinned = rect(K.state_of(e, K.TitlePathState).trail)
  agent = rect(K.pane_button(K.agent_pane(e), :agent))
  title = rect(e.nodes[:title])
  @test pinned.left >= agent.left + agent.width
  @test abs(K.num(pinned.left + pinned.width - (title.left + title.width + 2px))) <= 1
  @test abs(K.num(pinned.top + pinned.height / 2 - K.bar_height(e) / 2)) <= 1
  # It has no background: the glass shows under it, as it does beside the agent's name. The file's name in the bar
  # under it isn't drawn, so it doesn't show through.
  @test near(colour_at((K.num(pinned.left) + 4, K.num(pinned.top + pinned.height / 2))), rgb(K.glass_colour(e)))
  @test K.name_covered(e)
  # The folders' names shrink to fit that room
  @test K.state_of(e, K.TitlePathState).trail.steps != K.state_of(e, K.TitlePathState).trail.all
  shot("bar-tint-agent-pinned")
  # A click on the file's name unpins the path. The mouse is still on it, so it shows as a path that the mouse is
  # over: its folders have their whole names again, no longer shrunk to the room after the agent's name.
  trail = K.state_of(e, K.TitlePathState).trail
  short = copy(trail.steps)
  click(trail.crumbs[e.buf.path])
  @test !e.pinned && any(p -> p.key == :title_trail, popups(w))
  @test !trail.centred && trail.steps != short
  unpinned = copy(trail.steps)
  shot("bar-tint-agent-unpinned")
  at((800, 400))
  frames()
  @test !any(p -> p.key == :title_trail, popups(w))
  # The path over the name lies on the glass too
  x, y = K.num(title.left + title.width / 2), K.num(title.top + title.height / 2)
  w.mouse = typeof(w.mouse)(px(x), px(y))
  onmouse(w, MouseMove(Vec2{px}(px(x), px(y)), w))
  frames(1)
  sleep(K.TT_WAIT + 0.05)
  frames()
  @test any(p -> p.key == :title_trail, popups(w))
  # It's the same path that showed just after the click unpinned it
  @test K.state_of(e, K.TitlePathState).trail.steps == unpinned
  path = rect(K.state_of(e, K.TitlePathState).trail)
  @test abs(K.num(path.top + path.height / 2 - K.bar_height(e) / 2)) <= 1
  @test near(colour_at((K.num(path.left) + 4, K.num(path.top + path.height / 2))), rgb(K.PANE_COLOURS.bg))
  shot("bar-tint-agent-path")
  w.mouse = typeof(w.mouse)(px(x), px(400))
  onmouse(w, MouseMove(Vec2{px}(px(x), px(400)), w))
  frames()
  shot("bar-tint-agent")
  # With no outline, the bar's right end lies over the card, so the card starts under the bar
  K.toggle_right!(e)
  K.state_of(e, K.RightSlide).slid = (0.0, 0.0)
  frames(3)
  @test !K.card_high(e) && rect(e.nodes[:page_card]).top == K.under_bar(e) == K.bar_height(e)
  # The file's name is back in the bar's middle, over the card, on the glass, and no longer over the agent's pane
  card, title = rect(e.nodes[:page_card]), rect(e.nodes[:title])
  @test K.web_card(e) && !K.name_on_pane(e) && all(p -> p === K.PANE_COLOURS, K.bar_inks(e))
  @test card.left <= title.left && title.left + title.width <= card.left + card.width && title.top + title.height <= card.top
  @test abs(K.num(title.left + title.width / 2 - (card.left + card.width / 2))) <= 4
  @test near(colour_at((K.num(title.left) - 4, K.num(title.top + title.height / 2))), rgb(K.glass_colour(e)))
  shot("bar-tint-agent-no-outline")
  K.toggle_right!(e)
  K.state_of(e, K.RightSlide).slid = (0.0, 0.0)
  frames(3)
  @test K.card_high(e)
  # A page of Markdown has its card near the window's top, with the file's name on the card. Its tab goes into agent mode
  # on its own.
  K.open!(e, notes)
  frames()
  @test !K.agent_shows(e)
  K.agent_mode!(e)
  frames()
  @test !K.name_on_pane(e) && rect(e.nodes[:page_card]).top == K.PAGE_CARD_GAP
  @test K.bar_inks(e)[2] === nothing
  # The bar's right end lies over the outline, so it has the panes' colours. With no outline it lies over the card, so a
  # button there under the mouse is a little darker than the page, not as dark as the panes.
  @test K.right_view(e) !== nothing && K.right_opened(e) == 1 && K.bar_inks(e)[3] === K.PANE_COLOURS
  K.toggle_right!(e)
  K.state_of(e, K.RightSlide).slid = (0.0, 0.0)
  frames(3)
  @test K.right_opened(e) == 0 && K.bar_inks(e) == (K.PANE_COLOURS, nothing, nothing)
  K.toggle_right!(e)
  K.state_of(e, K.RightSlide).slid = (0.0, 0.0)
  frames(3)
  K.agent_mode!(e)
  frames()
  @test !K.agent_shows(e)
end
