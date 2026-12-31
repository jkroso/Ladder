# Tests for the levels of a `view` block, in blocks/view_block.jl. A file that
# shows itself in its own way, with `file_embed`, gives the block its levels
# when the node that it makes has a method of `levels`. The block's lines are
# the lowest level, and a line like `level: lines` says the level that the
# block shows the file at. So two blocks can show one file at two levels.
# Run them with `KIP_FROZEN=1 julia -O0 --project=. test/view_levels_test.jl`.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/URI.jl/FS" => FS
@use "github.com/jkroso/UI.jl" px SemanticUI describe rect
@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl" Window
@use "./drive" drive middle

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")

const ShapesFile = FS.File{:shapes}
const PlainFile = FS.File{:plainshapes}

"A file of shapes, which shows as its lines a level down, or as a picture of them"
@def mutable struct ShapesEmbed <: SemanticUI
  path::String = ""
  as_lines::Bool = false
end
describe(s::ShapesEmbed) = K.Box(K.label(s.as_lines ? "the lines of the shapes" : "a picture of the shapes", 12px))

"A file of shapes that shows in one way: it has no levels of its own"
@def mutable struct PlainEmbed <: SemanticUI
  path::String = ""
end
describe(s::PlainEmbed) = K.Box(K.label("the shapes", 12px))

K.file_embed(v, o::ShapesFile) = ShapesEmbed(path=string(o.path))
K.file_embed(v, o::PlainFile) = PlainEmbed(path=string(o.path))
K.levels(::ShapesEmbed) = ("the shapes' lines", "the shapes")
K.level(s::ShapesEmbed) = s.as_lines ? 1 : 2
K.level!(s::ShapesEmbed, i::Int) = (s.as_lines = i == 1; s)

write(joinpath(dir, "plan.shapes"), "circle 10\nsquare 4\n")
write(joinpath(dir, "plan.plainshapes"), "circle 10\n")
const page = joinpath(dir, "page.md")
write(page, """
# Shapes

```view
plan.shapes
```

The same file, a level down.

```view
plan.shapes
level: lines
```

```view
plan.plainshapes
```
""")

const e = K.build_editor(page)
const w = Window(e, size=(1000px, 900px))
w.focus = e
const (; frames, at, click) = drive(w, frames=3, latest=true)
frames()

const v1 = e.nodes[(:block, "view", page, 1)]
const v2 = e.nodes[(:block, "view", page, 2)]
const v3 = e.nodes[(:block, "view", page, 3)]
"The lines of the `n`th `view` block, between its fences"
block_text(n) = (span = K.block_lines(e.buf, "view", n); e.buf.lines[span[1]+1:span[2]-1])

@testset "a view block has the levels of the file that it shows" begin
  @test K.own_levels(v1) && K.own_levels(v2)
  @test K.levels(v1) == ("the text that makes this", "the shapes' lines", "the shapes")
  # With no line, the file shows at its highest level. The line `level: lines` names the level by its tag.
  @test K.level(v1) == 3 && !K.embedded(v1).as_lines
  @test K.level(v2) == 2 && K.embedded(v2).as_lines
  # A file whose view has no levels gives its block the two of any block: its lines, and the file
  @test K.embedded(v3) isa PlainEmbed && K.own_levels(v3) && K.levels(v3) == K.BLOCK_LEVELS && K.level(v3) == 2
end

@testset "a level that's chosen is a line of the block" begin
  shown = K.embedded(v1)
  K.level!(v1, 2); frames()
  @test block_text(1) == ["plan.shapes", "level: lines"]
  # The line changes the level of what the block shows, and doesn't make it again
  @test K.embedded(v1) === shown && shown.as_lines && K.level(v1) == 2
  # The highest level needs no line
  K.level!(v1, 3); frames()
  @test block_text(1) == ["plan.shapes"] && !shown.as_lines
  # A line typed by hand does the same
  span = K.block_lines(e.buf, "view", 1)
  K.edit!(e.buf, (span[1] + 1, length(e.buf.lines[span[1]+1])), (span[1] + 1, length(e.buf.lines[span[1]+1])), "\nlevel: lines")
  e.buf.caret = e.buf.anchor = (length(e.buf.lines), 0)
  frames()
  @test K.embedded(v1) === shown && shown.as_lines
  K.level!(v1, 3); frames()
  # Level 1 is the block's lines: the caret goes into them
  K.level!(v1, 1); frames()
  @test K.level(v1) == 1 && K.incode(e.buf, K.block_lines(e.buf, "view", 1)[1])
  K.level!(v1, 3); frames()
  @test K.level(v1) == 3 && block_text(1) == ["plan.shapes"]
end

@testset "the buttons beside a view block stay while the mouse is on a tag of its ladder" begin
  e.buf.caret = e.buf.anchor = (1, 0)
  frames()
  f = K.fills(e)[objectid(v1)]
  at(middle(rect(f))); frames()
  buttons = K.fill_buttons(f)
  @test !isempty(K.fill_over(e)) && K.state_of(e, K.FillState).at[1] === f
  l = e.nodes[:side_ladder]
  at(l); sleep(2K.OPENS_IN); frames()
  @test l.of === v1 && l.open && !l.left
  tag = l.rungs[3].tags[1]
  # The tag is at the right of the buttons, so the mouse on it isn't over the block or the buttons
  @test rect(tag).left >= rect(buttons[1]).left + K.FILL_SIDE
  at(middle(rect(tag))); frames()
  @test l.open && !isempty(K.fill_over(e)) && K.state_of(e, K.FillState).at[1] === f
  # The mouse off the ladder and the block takes the buttons away
  at((5, 300)); frames()
  @test isempty(K.fill_over(e))
  # The ladder goes up into the small one again, so the next test finds it shut
  sleep(2K.OPENS_IN); frames()
end

@testset "the ladder beside a view block" begin
  e.buf.caret = e.buf.anchor = (1, 0)
  frames()
  r = rect(K.embedded(v1))
  at((r.left + r.width / 2, r.top + r.height / 2)); frames()
  l = e.nodes[:side_ladder]
  @test l.of === v1 && length(l.rungs) == 3
  # The page goes to the window's edge, so the small ladder is all on it, with no strip under it
  @test !l.past && all(c -> c.name != "Small strip", describe(l).children)
  # The mouse over the small ladder opens it. A click on the middle rung shows the file's lines.
  at(l); sleep(2K.OPENS_IN); frames()
  @test l.open
  at(middle(rect(l.rungs[2]))); frames()
  click(middle(rect(l.rungs[2]))); frames()
  @test K.embedded(v1).as_lines && block_text(1) == ["plan.shapes", "level: lines"]
  # The other block that shows the file is as it was
  @test K.embedded(v2).as_lines && block_text(2) == ["plan.shapes", "level: lines"]
end

close(w)

# Beside an agent, the page is on a card with little room at the right of its text: less than a ladder needs.
# The buttons beside a block go over the card's edge there, and the ladder is under them, not over the block.
@testset "the ladder is under the buttons beside a block of a page on a card" begin
  K.SESSION_COMMAND[] = `sh -c 'cat > /dev/null'`   # a program that stays and says nothing
  write(page, "# Shapes\n\n```view\nplan.shapes\n```\n\nWords under it.\n")
  e2 = K.build_editor(page)
  w2 = Window(e2, size=(1800px, 1000px))
  w2.focus = e2
  d = drive(w2, frames=3, latest=true)
  try
    d.frames()
    K.agent_mode(e2) || K.agent_mode!(e2)
    d.frames()
    v = e2.nodes[(:block, "view", page, 1)]
    e2.buf.caret = e2.buf.anchor = (1, 0)
    for outline in (true, false)
      K.right_on(e2) == outline || K.toggle_right!(e2)
      d.at((5, 300)); sleep(2K.OPENS_IN); d.frames()
      f = K.fills(e2)[objectid(v)]
      card = rect(K.node!(K.Page, e2, :page))
      # The card has less room beside the block than the ladder needs
      @test rect(f).left + rect(f).width + K.LADDER_OUT + K.FILL_SIDE > card.left + card.width
      d.at(middle(rect(f))); d.frames()
      l = e2.nodes[:side_ladder]
      last_button = rect(K.fill_buttons(f)[end])
      @test l.of === v && !l.open
      @test rect(l).left == last_button.left
      @test rect(l).top == last_button.top + last_button.height + K.FILL_GAP
      # The card's edge runs through the small ladder, so it has a strip under it, as the open one has
      @test l.past && describe(l).children[1].name == "Small strip"
      # The part of the ladder that's past the card's edge opens it too
      r = rect(l)
      past = (r.left + r.width - 2px, r.top + r.height / 2)
      @test past[1] > card.left + card.width
      d.at(past); sleep(2K.OPENS_IN); d.frames()
      @test l.of === v && l.open
      # Its tags are over the outline, and at its left where the window ends beside the card
      @test l.left == !outline
      tag = l.rungs[2].tags[1]
      d.at(middle(rect(tag))); d.frames()
      @test l.open
      d.click(middle(rect(tag))); d.frames()
      @test K.level(v) == 2
      K.level!(v, 3); d.frames()
    end
  finally
    K.agent_mode(e2) && K.agent_mode!(e2)
    close(w2)
    K.SESSION_COMMAND[] = nothing
  end
end
