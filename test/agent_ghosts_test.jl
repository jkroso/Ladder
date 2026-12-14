# Tests for what the page shows while you type to the agent in agent mode:
# the part that's selected keeps its marks, and the caret and the selection
# show as ghosts of themselves, faint and still. The agent is told of them
# with your words. See `typing_to_agent` in agent/page.jl. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/agent_ghosts_test.jl`. They draw a
# window that isn't on the screen. Set `LADDER_SHOTS` to a folder, and they
# save pictures there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl" rect save_png
@use "github.com/jkroso/UI.jl/Interface/testing" pixels
@use "./drive" drive
const px = K.px

const dir = realpath(mktempdir())
K.SETTINGS_FILE[] = joinpath(dir, "settings")
cp(joinpath(@__DIR__, "..", "app", "icon.png"), joinpath(dir, "icon.png"))
const page = joinpath(dir, "plan.md")
write(page, "# The plan\n\nWords before the first section, which run on for a while.\n\n![The icon](icon.png)\n\nThe end of it all.\n")

const e = K.build_editor(page)
const w = Window(e, size=(900px, 700px))
const (; frames, click, shot) = drive(w)
frames(w, 4)
K.focus(e)
K.agent_mode!(e)
frames(w, 4)
const pane = K.agent_pane(e)
const b = e.buf

"The picture of the window, as a matrix of colours, and how many of its pixels make a px of the window"
picture() = (path = joinpath(dir, "window.png"); save_png(path, w); ps = pixels(path); (ps, size(ps, 2) / K.num(K.window_size(e)[1])))
rgb(p) = (Int(p >> 16 & 0xff), Int(p >> 8 & 0xff), Int(p & 0xff))
far(a, c) = sum(abs.(a .- c))
"The colour of the window at the place (x, y), in px"
colour_at(x, y) = ((ps, k) = picture(); rgb(ps[round(Int, K.num(y) * k), round(Int, K.num(x) * k)]))

"Where the caret at column `col` of the line of words is: its x, and the top and the height of the caret, in px"
caret_place(col) = begin
  it = K.item(e, 3)
  f = it.content
  k, cx = K.spot(f, col)
  high = f.size * 1.25
  (e.origin[1] + cx, e.origin[2] + it.top + K.line_top(f, k) + (f.lines[k].high - high) / 2, high)
end

"How far the picture of the caret at column `col` is from the picture `none`, which has no caret: summed over each pixel of the caret's strip"
caret_ink(none, col) = begin
  (ps, k) = picture()
  x, top, high = caret_place(col)
  xs = round(Int, K.num(x) * k) .+ (-1:1)
  ys = round(Int, K.num(top) * k):round(Int, K.num(top + high) * k)
  sum(far(rgb(ps[y, x]), rgb(none[y, x])) for y in ys, x in xs)
end

"Let the window's own keyboard go nowhere, so that nothing shows the caret"
let_go!() = (w.focus = nothing; frames(w, 2))
"Give the page the keyboard, with its caret just shown again, so that it isn't between blinks"
page_keys!() = (K.focus(e); e.blink = time(); frames(w, 2))
"Give the words that you type to the agent the keyboard, as a click on them does"
agent_keys!() = (r = rect(K.pane_slot(pane)); click((r.left + 40px, r.top + r.height / 2)); frames(w, 2))

try
  @testset "Only the agent's pane beside the page counts as typing to the agent" begin
    page_keys!()
    @test !K.typing_to_agent(e)
    agent_keys!()
    @test w.focus === pane.field && K.typing_to_agent(e)
    # The field is a page of its own, and isn't typed to by itself
    @test !K.typing_to_agent(pane.field)
    let_go!()
    @test !K.typing_to_agent(e)
  end

  @testset "The caret shows as a ghost while you type to the agent" begin
    b.caret = b.anchor = (3, 10)
    b.reading = false
    let_go!()
    none = picture()[1]
    page_keys!()
    real = caret_ink(none, 10)
    agent_keys!()
    shot("ghost-caret")
    ghost = caret_ink(none, 10)
    # The ghost is there, fainter than the caret
    @test ghost > 0 && ghost < 0.7real
    # It doesn't blink: a second later it still shows
    e.blink = time() - 0.9
    frames(w, 1)
    @test caret_ink(none, 10) == ghost
    # Back on the page, the caret is as it was
    page_keys!()
    @test caret_ink(none, 10) == real
    # A page with no caret has no ghost of one
    b.reading = true
    agent_keys!()
    @test caret_ink(none, 10) == 0
    b.reading = false
  end

  @testset "The selection shows as a ghost while you type to the agent" begin
    page_keys!()
    from, to = caret_place(6)[1], caret_place(22)[1]
    spot = ((from + to) / 2, K.item(e, 3).top + e.origin[2] + 2px)   # over the words, inside the selection's box
    b.caret = b.anchor = (3, 30)
    frames(w, 2)
    bg = colour_at(spot...)
    b.anchor, b.caret = (3, 6), (3, 22)
    frames(w, 2)
    full = colour_at(spot...)
    agent_keys!()
    shot("ghost-selection")
    @test K.selecting(b)   # the agent's field takes nothing from the page
    ghost = colour_at(spot...)
    @test far(ghost, bg) > 3 && far(ghost, bg) < 0.6far(full, bg)
    page_keys!()
    @test colour_at(spot...) == full
  end

  @testset "The selected part keeps its marks while you type to the agent" begin
    b.caret = b.anchor = (5, 0)
    b.reading = false
    page_keys!()
    @test K.picked(b) == (5, 5)
    it = K.shown_pick(e)
    @test it !== nothing && it.first == 5
    agent_keys!()
    shot("ghost-part")
    @test K.shown_pick(e) === it
    # While nothing has the keyboard, the part shows nothing, as before
    let_go!()
    @test K.shown_pick(e) === nothing
  end
finally
  pane.session === nothing || K.close!(pane.session)
end
