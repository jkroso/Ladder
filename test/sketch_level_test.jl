# Tests for a change of level while a sketch fills the window: the lines of
# its block fill the window in its place, as text. `level_test.jl` has the
# rest of what those lines do. Run them with
# `julia -O0 --project=. test/sketch_level_test.jl`. They draw in a window that isn't
# on the screen. Set `LADDER_SHOTS` to a folder, and they save a picture of
# the page there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse
@use "github.com/jkroso/UI.jl"...
@use GeometryBasics: Vec2
@use "./drive" drive middle
const HOLD_CMD = Sys.isapple() ? Keys.cmd : Keys.ctrl   # ⌘, which is Ctrl on Windows and Linux

const dir = mktempdir()
const page = joinpath(dir, "bathroom.md")
write(page, """
# The bathroom

Some words before the drawing.

```sketch
box 100,40 300,160
oval red 120,60 200,120
```

The end.

```schedule
```

- [ ] Tile the floor
""")

const e = K.build_editor(page)
const w = Window(e, size=(1000px, 900px))
const (; frames, at, press, release, click, key, shot) = drive(w)
e.panel = true   # the sidebar shows
frames()
const v = e.nodes[(:block, K.SKETCH, page, 1)]

"Press ⌘E"
level() = (w.keys |= HOLD_CMD; onkey(w, KeyPress{Keys.e}(0, w)); w.keys ⊻= HOLD_CMD; frames())
"Click the ladder in the top bar"
# After a click, the mouse is still over the picture, so the menu of the levels has dropped down from it, with its top row where the picture was
mode() = (r = rect(e.nodes[:mode]); click((K.num(r.left + r.width - K.MODE_W / 2), K.num(r.top + r.height / 2))))
span() = K.block_lines(e.buf, K.SKETCH, 1)
"True when the lines of the sketch show as text"
astext() = (it = K.item(e, span()[1]); !(it.content isa K.Live))
"True when the lines of the block from line `s` to line `t` are all that the window shows: the lines between the two that open and close it"
alone(s, t) = K.lowered(e) == (s, t) && first(e.layout).first == s + 1 && last(e.layout).last == t - 1
"True when the sidebar shows"
sidebar() = any(n -> n.from isa K.Sidebar, K.describe(e).children[1].children)
"The names of the boxes in `node`'s layout"
box_names(node, out=String[]) = begin
  (node isa K.GeometricUI && hasproperty(node, :name)) || return out
  push!(out, node.name)
  foreach(n -> box_names(n, out), node.children)
  out
end
"True when a rung of the ladder in the top bar is coloured, as one is under the highest level"
marked() = "Rung" in box_names(K.level_picture(e.nodes[:mode]))

@testset "a click on the ladder while a sketch fills the window" begin
  s, t = span()
  @test !astext() && !marked() && sidebar()
  K.full!(v, true); frames()
  offset = e.scroll.offset
  @test v.full && K.full_block(e) === v && w.focus === v.parts[:area]
  @test K.tip(e.nodes[:mode]) == "Go down a level, to the text that makes this  ⌘E"
  shot("sketch-full.png")
  # The lines of the sketch fill the window as text, with the caret in them. Nothing else of the page shows, and no sidebar.
  mode()
  @test e.plain && !v.full && K.full_block(e) === nothing && w.focus === e
  @test e.buf.caret == e.buf.anchor == (s + 1, 0) && astext() && marked()
  @test alone(s, t) && !sidebar() && e.scroll.offset == 0px
  shot("sketch-text.png")
  # What's typed there changes the sketch
  K.type!(e, "line 10,10 50,50\n"); frames()
  @test alone(s, t + 1) && length(v.data.shapes) == 2
  # A click on the snake goes back up, and the sketch fills the window again, over the page where it was
  mode()
  @test !e.plain && v.full && K.full_block(e) === v && w.focus === v.parts[:area] && !marked()
  @test e.buf.caret == (s, 0) && K.picked(e.buf) == (s, t + 1) && K.lowered(e) === nothing
  @test length(v.data.shapes) == 3 && v.data.shapes[1].kind == :line && e.scroll.offset == offset
  # Esc puts it back in the page, where it shows as a drawing
  key(Keys.escape); key(Keys.escape)
  @test !v.full && !astext() && sidebar()
end

@testset "⌘E while a sketch fills the window" begin
  s, t = span()
  K.full!(v, true); frames()
  level()
  @test e.plain && !v.full && w.focus === e && e.buf.caret == (s + 1, 0) && alone(s, t)
  level()
  @test !e.plain && v.full && w.focus === v.parts[:area] && K.lowered(e) === nothing
  key(Keys.escape); key(Keys.escape)
  @test !v.full
end
