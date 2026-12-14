# Tests for the one column of buttons beside a block that has buttons of its
# own and shows a part that can fill the window: see page/corner_buttons.jl.
# The part's buttons are at the top, the block's own are under them, and the
# block's ladder is under those. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/corner_fill_test.jl`. They move the
# mouse and click in a window that isn't on the screen. Set `LADDER_SHOTS` to
# a folder, and they save a picture of the page there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive middle

# A sketch has no buttons of its own beside its corner. Here it has one, as a block of an extension can have.
struct Tried end
const tried = Int[]
K.corner_buttons(v::K.SketchView) = v.full ? () : (K.corner_button!(v, :try, Tried(), icon="box-arrow-up", tip="Try it"),)
K.act!(v::K.SketchView, ::Tried, w) = (push!(tried, 1); handled)

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
const page = joinpath(dir, "bathroom.md")
write(page, """
# The bathroom

```sketch
box 100,40 300,160
```

The end.
""")

const e = K.build_editor(page)
const w = Window(e, size=(1500px, 900px))
const (; frames, at, click, key, shot) = drive(w, pressed=1)
w.focus = e
frames(30)
const v = e.nodes[(:block, K.SKETCH, page, 1)]

"The part of the sketch that can fill the window"
fill() = K.fills(e)[objectid(v)]
"The middle of the sketch"
over() = middle(rect(fill()))
"True when the node `n` shows"
shows(n) = n !== nothing && rect(n) !== nothing
"True when the rectangles `a` and `b` cover some of the same place"
overlap(a, b) = a.left < b.left + b.width && b.left < a.left + a.width && a.top < b.top + b.height && b.top < a.top + a.height

@testset "the mouse away from the block shows no buttons" begin
  at((300, 60)); frames()
  @test K.corner_column(e) === nothing && K.cornered(e) === nothing && isempty(K.fill_over(e))
end

@testset "one column: the part's buttons, and the block's own under them" begin
  at(over()); frames()
  found = K.corner_column(e)
  @test found !== nothing && found[1].content.node === v && found[4] === fill() && K.cornered(e) === fill()
  buttons = found[3]
  own = v.parts[(:corner, :try)]
  @test buttons[1] === fill().button && buttons[end] === own && count(b -> b isa K.CornerButton, buttons) == 1
  # A window this wide has room beside the text, so the sketch has the button that lets it be wider
  @test length(buttons) == 3 && buttons[2] isa K.WideButton
  @test all(shows, buttons)
  rs = map(rect, buttons)
  # The first is beside the top right corner of the part, and each of the rest is under the one before, with no place in two of them
  r = rect(fill())
  @test rs[1].left >= r.left + r.width && abs(rs[1].top - r.top) < 1px
  @test all(abs(rs[i].left - rs[1].left) < 0.5px && rs[i].top ≈ rs[i-1].top + rs[i-1].height + K.FILL_GAP for i in 2:length(rs))
  @test !any(overlap(rs[i], rs[j]) for i in eachindex(rs) for j in 1:i-1)
  # The part's buttons show once: its own column is not there too
  @test isempty(K.fill_over(e))
  shot("corner-fill.png")
end

@testset "the column is clear of the marks at the corners of the selected block" begin
  at(over()); frames()
  it = K.corner_column(e)[1]
  across, wide = K.item_room(e, it)
  # The marks are BLOCK_OUT out from the block's room, and their lines are 2px wide
  marks = K.num(e.origin[1] + across + wide) + K.BLOCK_OUT + 1
  @test all(K.num(rect(b).left) > marks for b in K.corner_column(e)[3])
  l = e.nodes[:side_ladder]
  @test K.num(rect(l).left) > marks
end

@testset "the ladder is under the column" begin
  at(over()); frames()
  l = e.nodes[:side_ladder]
  own = rect(v.parts[(:corner, :try)])
  @test l.of !== nothing && shows(l)
  @test rect(l).top >= own.top + own.height && abs(rect(l).left - own.left) < 0.5px
end

@testset "the mouse can go from the block to each button" begin
  at(over()); frames()
  for b in K.corner_column(e)[3]
    at(middle(rect(b))); frames()
    @test K.corner_column(e) !== nothing && shows(b) && ishovered(b)
  end
end

@testset "the column stays while the mouse is on a tag of the ladder" begin
  at(over()); frames()
  l = e.nodes[:side_ladder]
  at(l); sleep(2K.OPENS_IN); frames()
  @test l.open && !l.left
  buttons = K.corner_column(e)[3]
  tag = l.rungs[1].tags[1]
  # The tag is at the right of the column, so the mouse on it isn't over the block or the buttons
  @test rect(tag).left >= rect(buttons[1]).left + K.FILL_SIDE
  at(middle(rect(tag))); frames()
  @test l.open && ishovered(tag)
  found = K.corner_column(e)
  @test found !== nothing && found[3] == buttons && all(shows, buttons)
  # The mouse off the ladder and the block takes the column away
  at((300, 60)); frames()
  @test K.corner_column(e) === nothing
end

@testset "a click on the block's own button does what the block says" begin
  at(over()); frames()
  click(middle(rect(v.parts[(:corner, :try)]))); frames()
  @test tried == [1] && !v.full
end

@testset "a click on the first button makes the block fill the window" begin
  at(over()); frames()
  click(middle(rect(fill().button))); frames()
  @test v.full && K.full_block(e) === v && K.corner_column(e) === nothing
  # Esc chooses the arrow tool first. With that tool, it puts the sketch back in the page.
  key(Keys.escape); frames()
  v.full && (key(Keys.escape); frames())
  @test !v.full && K.full_block(e) === nothing
end

@testset "a page that can't change has only the part's buttons" begin
  # Ladder reads from the page's file whether the page can change
  chmod(page, 0o444)
  K.refresh!(e.buf)
  at((300, 60)); frames()
  at(over()); frames()
  @test e.buf.fixed && K.corner_column(e) === nothing && K.cornered(e) === nothing
  @test !isempty(K.fill_over(e)) && shows(fill().button)
  chmod(page, 0o644)
end
