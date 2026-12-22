# Tests for the menu of each thing on a page: see page/object_menu.jl. Run
# them with `test/hot test/object_menu_test.jl`. They right-click in a window
# that isn't on the screen.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease Keys onkey
@use "github.com/jkroso/UI.jl"...
@use "github.com/jkroso/UI.jl/Interface/draw" index_rects!
@use "./drive" drive middle

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
const page = joinpath(dir, "page.md")
write(joinpath(dir, "other.md"), "# Other\n")
const TEXT = """
# Title

First words with a [link](other.md) and a [site](https://example.com) in them.

Second words, with !`width = 3`.

- one
- two
  - inside
- three

1. first
2. second

- [ ] buy milk

| a | b |
|---|---|
| 1 | 2 |
| 3 | 4 |

```julia
mutable struct Dice
  sides::Int
end
menu_items(d::Dice) = [MenuItem("Roll", () -> (d.sides = 20)), "-", "Sides" => ["12" => () -> (d.sides = 12), "8" => () -> (d.sides = 8)]]
dice = Dice(6)
```

```chart
a: 1
b: 2
```

> a quote

The end.
"""
write(page, TEXT)

const e = K.build_editor(page)
e.panel && K.toggle_panel!(e)
const w = Window(e, size=(1100px, 1400px))
const (; frames, at, click, typed, key) = drive(w, frames=3, pressed=1, latest=true)
frames()

words() = (m = K.open_menu(w); m === nothing ? nothing : K.menu_words(m))
choose(name) = (K.choose_item!(K.open_menu(w), name); frames())
right_click(place) = (at(place); onkey(w, KeyPress{Keys.mouse_right}(0, w)); onkey(w, KeyRelease{Keys.mouse_right}(0, w)); frames())
"The first line of the page that has `text`"
line(text) = findfirst(l -> occursin(text, l), e.buf.lines)
"Where the characters `text` of the page are drawn in the window: the middle of the first of them"
spot(text) = begin
  i = line(text)
  col = length(e.buf.lines[i], 1, first(findfirst(text, e.buf.lines[i]))) - 1
  it = K.item(e, i)
  f, x, y = it.content, K.num(e.origin[1]), K.num(e.origin[2] + it.top)
  if f isa K.Grid
    r = findfirst(==(i), f.rows); c = findfirst(c -> c.lo <= col <= c.hi, K.tablecells(e.buf.lines[i]))
    cx, cy = K.cell_origin(f, r, c)
    return (x + K.num(cx) + 4, y + K.num(cy) + 8)
  end
  for vl in f.lines, seg in vl.segs
    seg.col <= col < seg.col + seg.n && return (x + K.num(seg.x) + K.num(seg.w) * (col - seg.col + 0.5) / seg.n, y + K.num(f.above + vl.top) + K.num(vl.high) / 2)
  end
end
"Put the page back as it was written"
again!() = (K.close_menu!(w); K.replace_text!(e.buf, (1, 0), K.line_end(e.buf, length(e.buf.lines)), TEXT); e.buf.caret = e.buf.anchor = (1, 0); K.touch!(e); frames())

@testset "the menu of each thing on a page" begin

@testset "a paragraph" begin
  right_click(spot("First"))
  ws = words()
  @test !("Cut" in ws) && "Paste" in ws && "Turn Into  ›" in ws && "Delete Paragraph" in ws
  choose("Duplicate")
  @test count(l -> startswith(l, "First"), e.buf.lines) == 2
  again!()
  right_click(spot("First")); choose("Move Down")
  @test line("First") == line("Second") + 2 && e.buf.caret[1] == line("First")
  again!()
  right_click(spot("First")); choose("Delete Paragraph")
  @test line("First") === nothing && e.buf.lines[2] == "" && startswith(e.buf.lines[3], "Second")
  again!()
end

@testset "the items of a list" begin
  right_click(spot("one")); choose("Move Down")
  @test e.buf.lines[line("- two"):line("- one")] == ["- two", "  - inside", "- one"]
  again!()
  right_click(spot("second")); choose("Move Up")
  @test e.buf.lines[line("second"):line("first")] == ["1. second", "2. first"]
  again!()
  right_click(spot("second")); choose("Duplicate")
  @test e.buf.lines[line("second")+1] == "3. second"
  again!()
  right_click(spot("two")); choose("Delete Item")
  @test line("two") === nothing && line("inside") === nothing && line("three") == line("one") + 1
  again!()
  right_click(spot("buy"))
  @test "Done" in words()
  choose("Done")
  @test e.buf.lines[line("buy")] == "- [x] buy milk"
  right_click(spot("buy"))
  @test "✓ Done" in words()
  again!()
end

@testset "Turn Into" begin
  into(text, name) = (right_click(spot(text)); choose("Turn Into"); choose(name))
  right_click(spot("First")); choose("Turn Into")
  @test "✓ Paragraph" in words()
  again!()
  into("The end", "Heading 2"); @test line("## The end.") !== nothing
  into("The end", "Quote"); @test line("> The end.") !== nothing
  into("The end", "Callout"); @test e.buf.lines[line("The end")-1:line("The end")] == ["> [!NOTE]", "> The end."]
  into("The end", "To-do"); @test line("- [ ] The end.") !== nothing && line("[!NOTE]") === nothing
  into("The end", "Numbered List"); @test line("1. The end.") !== nothing
  into("The end", "Paragraph"); @test "The end." in e.buf.lines
  again!()
end

@testset "words that are selected" begin
  i = line("The end")
  e.buf.anchor, e.buf.caret = (i, 0), (i, 7); K.touch!(e); frames()
  right_click(spot("The end"))
  @test "Cut" in words() && "Copy" in words() && "Style  ›" in words()
  choose("Style"); choose("Bold")
  @test e.buf.lines[i] == "**The end**."
  again!()
end

@testset "a link, and what a sum came to" begin
  right_click(spot("link"))
  @test words()[1:4] == ["Open Link", "Copy Link", "Copy Path", "Show in Finder"]
  K.close_menu!(w); frames()
  right_click(spot("site"))
  @test words()[1:2] == ["Open Link", "Copy Link"] && !("Copy Path" in words())
  K.close_menu!(w); frames()
  right_click(spot("width"))
  @test words()[1] == "Copy Value"
  choose("Copy Value")
  @test clipboard(w) == "3"
end

@testset "a table" begin
  row(text) = e.buf.lines[line(text)]
  right_click(spot("3 | 4")); choose("Row"); choose("Row Above")
  @test e.buf.lines[line("| 3")-1] == "|  |  |" || isempty(strip(replace(e.buf.lines[line("| 3")-1], '|' => "")))
  again!()
  right_click(spot("3 | 4")); choose("Row"); choose("Delete Row")
  @test line("| 3") === nothing && line("| 1") !== nothing
  again!()
  right_click(spot("3 | 4")); choose("Column"); choose("Column Left")
  @test length(K.tablecells(row("3 |"))) == 3 && occursin(r"^\|\s*\| 3", row("3 |"))
  again!()
  right_click(spot("3 | 4")); choose("Align Column"); choose("Align Centre")
  @test startswith(e.buf.lines[line("| 1")-1], "| :---: |") || occursin(":---:", e.buf.lines[line("| 1")-1])
  again!()
end

@testset "a block that makes something" begin
  it = K.item(e, line("```chart"))
  r = rect(it.content.node)
  right_click((K.num(r.left) + 100, K.num(r.top) + 60))
  @test "Edit as Text" in words() && "Delete Chart" in words()
  choose("Edit as Text")
  @test line("```chart") < e.buf.caret[1] < line("b: 2") + 1
  again!()
end

@testset "Delete names a block that the Insert menu has no item for" begin
  # In a folder of its own, so that this page and its file don't touch the page of the window
  own = mktempdir()
  write(joinpath(own, "progress.jl"), "progress(lines) = length(lines)\n")
  text = "```d2\na -> b\n```\n\n```web\nhttps://example.com\n```\n\n```math\nx^2\n```\n\n```progress\n1\n```\n\n```chart\na: 1\n```\n"
  b = K.Buffer(path=joinpath(own, "blocks.md"), lines=String.(split(text, '\n')))
  # K.thing_name is the calendar's, which has the same name
  called(fence) = parentmodule(K.PageThing).thing_name(b, K.thing_at(b, line_of(fence)))
  line_of(fence) = findfirst(==(fence), b.lines)
  @test called("```d2") == "D2 Diagram"
  @test called("```web") == "View"
  @test called("```math") == "Formula"
  @test called("```progress") == "Progress"
  @test called("```chart") == "Chart"
end

@testset "a value of the page's own type adds its items" begin
  i = line("dice = Dice")
  right_click(spot("Dice(6)")); choose("Run the Block")
  for _ in 1:200
    sleep(0.02); frames()
    # The lines run one after another, so the lines above can have their values before this one does
    any(o -> o.last == i && o.given !== nothing, K.outcomes(e)) && break
  end
  m = K.made_workspace(e)
  o = only(o for o in K.outcomes(e) if o.last == i)
  dice = o.given
  on_it() = (r = rect(o); (K.num(r.left) + 20, K.num(r.top) + 11))
  right_click(on_it())
  @test words() == ["Copy Result", "Roll", "Sides  ›"]
  choose("Roll"); @test dice.sides == 20
  right_click(on_it()); choose("Sides"); choose("8"); @test dice.sides == 8
end

@testset "the counter of the welcome page" begin
  cp(joinpath(@__DIR__, "..", "pages", "widgets.jl"), joinpath(dir, "widgets.jl"), force=true)
  path = joinpath(dir, "counter.md")
  write(path, "# T\n\n```ui\n@use \"./widgets.jl\" Counter\nCounter()\n```\n")
  e2 = K.build_editor(path)
  w2 = Window(e2, size=(900px, 600px))
  for _ in 1:40
    frames(w2); sleep(0.02)
  end
  index = IdDict{K.SemanticUI,K.ConcreteRect}(); index_rects!(index, K.scene(w2))
  c = only(n for n in keys(index) if nameof(typeof(n)) == :Counter)
  r = index[c]
  w2.mouse = typeof(w2.mouse)(r.left + r.width / 2, r.top + r.height / 2); frames(w2)
  onkey(w2, KeyPress{Keys.mouse_right}(0, w2)); frames(w2)
  @test K.menu_words(K.open_menu(w2))[1:2] == ["Start Again", "Set To  ›"]
  K.choose_item!(K.open_menu(w2), "Set To"); frames(w2)
  K.choose_item!(K.open_menu(w2), "Ten"); frames(w2)
  @test c.count == 10
end

end
