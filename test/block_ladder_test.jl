# Tests for the ladder beside a block, in code/block_ladder.jl, and for the one
# question that says whether a block has levels of its own: `own_levels`, with
# `leveled_block` in code/sum_functions.jl. Any kind of block can have levels:
# a block of Julia code, a `check` block, a block that a file defines. A block
# with none of its own has two: its lines, and what they make. Code that makes
# nothing, like a block of Python, has no ladder.
# Run them with `KIP_FROZEN=1 julia -O0 --project=. test/block_ladder_test.jl`.
# They move the mouse and click in a window that isn't on the screen. Set
# `LADDER_SHOTS` to a folder, and they save pictures there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

# The folder is the test's own each time, so that two test processes that run at once don't write the same files
const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
const page = joinpath(dir, "kinds.md")
const car_file = joinpath(K.pages_dir[], "car.jl")
const bar_file = joinpath(K.pages_dir[], "progress.jl")

write(page, """
# Kinds of block

Some words before the blocks.

```julia
double(x) = 2x
double(21)
```

Words between.

```check
1 + 1 == 2
sqrt(16) == 4
```

```python
print("no levels here")
```

```car $car_file
level: graphics
time: 120
turn: 2°
bend: 40°
```

```progress $bar_file
done: 0.7
label: Framing
```
""")

const e = K.build_editor(page)
const w = Window(e, size=(1500px, 1300px))
const (; frames, at, click, shot) = drive(w, pressed=1)
w.focus = e   # the page has the keyboard, as it does in a window that's open
frames(30)

"The ladder beside a block, which the window keeps"
ladder() = e.nodes[:side_ladder]
"The first line of the first block of the page in the language `lang`"
opens(lang) = K.block_lines(e.buf, lang, 1)[1]
"Put the mouse over the block that line `i` is in, near its top left corner"
over!(i) = (r = K.block_box(e, K.codeblock(e.buf, i)); at((K.num(r.left) + 150, K.num(r.top) + 12)); frames(2))
"Put the mouse away from every block"
away!() = (at((300, 60)); frames(2))
"Put the mouse on the ladder `l`, which opens it, and wait until it has dropped down"
open_ladder!(l) = (at(l); sleep(2K.OPENS_IN); frames())

@testset "one question for every kind of block" begin
  julia, check, car = (K.leveled_block(e, opens(lang)) for lang in ("julia", "check", "car"))
  @test julia[1] isa K.JuliaCode && julia[2:3] == K.block_lines(e.buf, "julia", 1)
  @test check[1] isa K.CheckView && check[2:3] == K.block_lines(e.buf, "check", 1)
  @test car[1] isa K.FileBlock && car[2:3] == K.block_lines(e.buf, "car", 1)
  @test all(K.own_levels, (julia[1], check[1], car[1]))
  # Any line of the block finds the same part
  @test K.leveled_block(e, opens("julia") + 1)[1] === julia[1]
  # A kind of code with no levels, and the words of the page
  @test K.leveled_block(e, opens("python")) === nothing
  @test K.leveled_block(e, 1) === nothing
  # A block whose file gives it no levels has the two of any block: its lines, and what they make
  bar = K.leveled_block(e, opens("progress"))
  @test bar !== nothing && bar[1] === e.nodes[(:block, "progress", page, 1)] && K.own_levels(bar[1])
  @test K.levels(bar[1]) == K.BLOCK_LEVELS && K.level(bar[1]) == 2
  # A `columns` block holds the page's own words, so it has no ladder of its lines and what they make
  @test occursin("columns_view", string(which(K.own_levels, Tuple{K.ColumnsView}).file))
  # The document answers for the page, and a part with no levels of its own passes the question on
  @test K.own_levels(K.node!(K.Document, e, :document))
  @test !K.own_levels(ladder())
  # The top bar finds a block of Julia code by itself
  @test K.leveled_block(e, opens("julia"), code=false) === nothing
end

@testset "a block of Julia code" begin
  away!()
  @test ladder().of === nothing
  over!(opens("julia"))
  l = ladder()
  @test l.of isa K.JuliaCode && !l.open
  @test l.lines == K.block_lines(e.buf, "julia", 1)
  # Over the block, the ladder is small: the top bar's picture of a ladder, with no rows or tags
  small = rect(l)
  @test K.num(small.height) == K.num(K.small_tall(l.of)) <= K.num(K.LEVEL_ROW_H)
  @test K.describe(l).name == "Small ladder"
  shot("ladder-julia-small")
  # The mouse over the small ladder opens it. It drops down from the small ladder, to a row for each level, from the same top.
  open_ladder!(l)
  @test l.open && K.openness(l) == 1 && K.describe(l).name == "Side ladder"
  @test K.num(rect(l).height) == 4K.num(K.LEVEL_ROW_H) && rect(l).top == small.top
  @test [K.side_names(l.of, i) for i in 1:4] == [("Assembly",), ("LLVM",), ("Inferred",), ("Value",)]
  @test K.level(l.of) == 4
  @test K.side_tip(l.of, 3) == "Go down a level, to the inferred code of what you run. Only the results of ⌘Return change, not the code itself"
  @test K.side_tip(l.of, 4) == "This shows the value of what you run"
  shot("ladder-julia")
  was = e.buf.caret
  click(l.rungs[3]); frames(4)
  @test K.level(l.of) == 3
  @test K.code_depth(e, opens("julia") + 1) == 1
  # Only the block changed: the caret and the page's ladder are as they were
  @test e.buf.caret == was
  @test K.level_part(e) isa K.Document
  click(l.rungs[4].tags[1]); frames(4)
  @test K.code_depth(e, opens("julia") + 1) == 0
end

@testset "a check block" begin
  over!(opens("check"))
  l = ladder()
  @test l.of isa K.CheckView
  open_ladder!(l)
  @test [K.side_names(l.of, i) for i in 1:3] == [("Code",), ("Results",), ("Dots",)]
  now = K.level(l.of)
  @test now in (2, 3)
  click(l.rungs[5 - now]); frames(4)
  @test K.level(l.of) == 5 - now
  shot("ladder-check")
  # The lowest level is the block's lines, with the caret in them, and the ladder stays beside them
  click(l.rungs[1]); frames(4)
  @test K.level(l.of) == 1
  @test K.incode(e.buf, opens("check"))
  open_ladder!(l)
  @test l.of isa K.CheckView
  click(l.rungs[3]); frames(4)
  @test K.level(l.of) == 3
end

@testset "code with no levels, and a block with two" begin
  # An open ladder goes up into the small one before it goes
  over!(opens("python")); sleep(2K.OPENS_IN); frames()
  @test ladder().of === nothing
  # A block with no levels of its own has the ladder of its lines and what they make
  over!(opens("progress"))
  l = ladder()
  @test l.of isa K.FileBlock && length(l.rungs) == 2
  open_ladder!(l)
  click(l.rungs[1]); frames(4)
  @test K.level(l.of) == 1 && K.incode(e.buf, opens("progress"))
  K.level!(l.of, 2); frames(4)
  @test K.level(l.of) == 2 && !K.incode(e.buf, opens("progress") + 1)
end

@testset "a block that a file defines" begin
  over!(opens("car"))
  l = ladder()
  @test l.of isa K.FileBlock && length(l.rungs) == 5
  open_ladder!(l)
  click(l.rungs[3].tags[1]); frames(30)
  @test K.level(l.of) == 3
  @test e.buf.lines[opens("car") + 1] == "level: time"
  # The ladder goes from one block to the next with the mouse
  over!(opens("julia"))
  @test ladder().of isa K.JuliaCode && length(ladder().rungs) == 4
end

@testset "the ladder reaches under a short block" begin
  over!(opens("check"))
  l = ladder()
  box = K.block_box(e, l.lines)
  open_ladder!(l)
  @test l.open && K.num(rect(l).height) > K.num(box.height)
  # The mouse on the lowest rung is under the block's own rows, and the block keeps its ladder
  click(l.rungs[3]); frames(4)
  at(l.rungs[1]); frames(3)
  @test K.num(w.mouse[2]) > K.num(box.top + box.height)
  @test l.of isa K.CheckView && l.open
end

@testset "the ladder drops down and goes up as the menu in the top bar does" begin
  over!(opens("julia"))
  l = ladder()
  small = rect(l)
  # Half way through its drop, it's taller than the small ladder, and not yet as tall as a row for each level
  at(l); sleep(K.OPENS_IN / 2); frames(1)
  @test l.open && 0 < K.openness(l) < 1 && K.describe(l).name == "Side ladder"
  @test K.num(small.height) < K.num(rect(l).height) < 4K.num(K.LEVEL_ROW_H) && rect(l).top == small.top
  shot("ladder-julia-dropping")
  sleep(2K.OPENS_IN); frames()
  @test l.open && K.openness(l) == 1
  # Back on the block, off the ladder, it goes up as the menu in the top bar does
  over!(opens("julia"))
  sleep(K.OPENS_IN / 2); frames(1)
  @test !l.open && 0 < K.openness(l) < 1 && K.describe(l).name == "Side ladder"
  sleep(2K.OPENS_IN); frames()
  @test K.openness(l) == 0 && K.describe(l).name == "Small ladder" && l.of isa K.JuliaCode
  # A mouse that leaves for the top bar leaves the ladder to go up, and then it goes
  open_ladder!(l)
  away!()
  @test l.of isa K.JuliaCode && !l.open
  sleep(2K.OPENS_IN); frames()
  @test l.of === nothing
end

@testset "the ladder in the top bar is the page's, with the caret on a block or in its lines" begin
  b = e.buf
  s, t = K.block_lines(b, "check", 1)
  v = K.leveled_block(e, s)[1]
  put!(p) = (b.reading = false; b.caret = b.anchor = p; K.touch!(e); frames(3))
  lit() = [n.name for n in K.level_picture(e.nodes[:mode]).children[1].children if n.name in ("Rung", "Caret rung")]
  for place in ((s, 0), (s + 1, 0))
    put!(place)
    @test K.level_part(e) === v
    @test K.whole_part(e) isa K.Document
    @test K.levels(e) == K.MD_LEVELS && K.level(e) == 3
    # The page is at its highest level, and the block's level is no business of this ladder
    @test K.caret_level(e) === nothing && isempty(K.caret_levels(e)) && isempty(lit())
    # ⌘E is about the block, so the page's ladder doesn't name it, and the block's does
    @test K.step_tip(e) == "Go down a level, to the file's text"
    @test !any(occursin("⌘E", K.stop_tip(e, i)) for i in 1:3)
    @test endswith(K.side_tip(v, K.other_level(v)), "⌘E")
    # A click takes the whole page down, and the block is where it was when the page comes up again
    click(e.nodes[:mode]); frames()
    @test b.view == :text && K.level(e) == 2 && !e.plain
    click(e.nodes[:mode]); frames()
    @test b.view == :markdown && K.level(e) == 3 && !e.plain
    away!()
  end
  # ⌘E takes the block down, and the page stays
  put!((s, 0))
  was = K.level(v)
  K.level!(e); frames()
  @test K.level(v) != was && b.view == :markdown && !e.plain
  K.level!(v, 3); frames()
  # With the caret in the page's text, a click takes the whole page down too, and ⌘E only the part under the caret
  put!((3, 0))
  @test K.level_part(e) === K.whole_part(e) && K.step_tip(e) == "Go down a level, to the file's text"
  click(e.nodes[:mode]); frames()
  @test !e.plain && b.view == :text
  click(e.nodes[:mode]); frames()
  @test !e.plain && b.view == :markdown
  K.level!(e); frames()
  @test e.plain && b.view == :markdown && K.caret_level(e) == 2
  # While only that part is down, a click brings it up, so all of the page is graphics again
  @test K.step_tip(e) == "Show the part with the caret as graphics again  ⌘E"
  click(e.nodes[:mode]); frames()
  @test !e.plain && b.view == :markdown && K.caret_level(e) == 3
  away!()
end

@testset "a block has its ladder while the part under the caret shows its text" begin
  b = e.buf
  s, t = K.block_lines(b, "check", 1)
  b.reading = false; b.caret = b.anchor = (3, 0); K.touch!(e)
  K.plain!(e, true); frames(3)
  b.caret = b.anchor = (s + 1, 2); K.touch!(e); frames(3)
  over!(s)
  l = ladder()
  @test l.of isa K.CheckView && K.level(l.of) == 1
  open_ladder!(l)
  shot("ladder-check-plain")
  # A step up from the lines shows what they make, with the caret on the block as a whole
  click(l.rungs[2]); frames(4)
  @test K.level(l.of) == 2 && !e.plain && K.picked(b) == (s, t) && K.item(e, s).content isa K.Live
  away!(); sleep(2K.OPENS_IN); frames()   # the ladder has gone up into the small one, and gone
  # The level of a block that the caret isn't in is its own, and the caret's part keeps showing its text
  b.caret = b.anchor = (3, 0); K.touch!(e)
  K.plain!(e, true); frames(3)
  over!(s); l = ladder(); open_ladder!(l)
  click(l.rungs[3]); frames(4)
  @test K.level(l.of) == 3 && e.plain && b.caret == (3, 0)
  K.plain!(e, false); frames(3)
  away!()
end

# A block with two levels, like a `build123d` block: its code and its model
struct TwoLevels
  at::Int
end
K.levels(::TwoLevels) = ["The code", "The model"]
K.level(t::TwoLevels) = t.at

@testset "the small ladder of a block with two levels is a whole ladder" begin
  # It's the top bar's picture of a ladder, with all its rungs. Two rungs, one for each level, looked cut off.
  small(at) = K.describe(K.SideLadder(of=TwoLevels(at)))
  d = small(2)
  @test d.name == "Small ladder"
  @test K.num(K.small_tall(TwoLevels(2))) == K.num((K.RUNGS - 1) * K.RUNG_GAP + 2K.RAIL_END) + 8
  rungs = d.children[2:end]
  @test length(rungs) == K.RUNGS
  # The block's level is the coloured rung: the top one at the highest level, the bottom one at the lowest
  @test findall(r -> r.name == "Rung", rungs) == [1]
  @test findall(r -> r.name == "Rung", small(1).children[2:end]) == [K.RUNGS]
end

@testset "a click on the ladder leaves the page where it is" begin
  # The caret is on the page's first line, far up the page from the block
  long = joinpath(dir, "long.md")
  write(long, "# A long page\n\n" * join(("Line $i of the words before the block." for i in 1:60), "\n\n") * "\n\n```check\n1 + 1 == 2\n```\n\nThe end.\n")
  e2 = K.build_editor(long)
  w2 = Window(e2, size=(1000px, 600px))
  (; frames, at, click) = drive(w2, pressed=1)
  w2.focus = e2
  frames(10)
  e2.buf.caret = e2.buf.anchor = (1, 0)
  s = K.block_lines(e2.buf, "check", 1)[1]
  e2.scroll.offset = px(K.num(K.item(e2, s).top) - 200)
  frames(4)
  offset, caret = e2.scroll.offset, e2.buf.caret
  @test caret[1] == 1
  r = K.block_box(e2, K.codeblock(e2.buf, s))
  at((K.num(r.left) + 150, K.num(r.top) + 12)); frames(2)
  l = e2.nodes[:side_ladder]
  @test l.of isa K.CheckView
  at(l); sleep(2K.OPENS_IN); frames()
  now = K.level(l.of)
  click(l.rungs[5 - now]); frames(4)
  @test K.level(l.of) == 5 - now
  @test e2.buf.caret == caret && e2.scroll.offset == offset
  # The lowest level puts the caret in the block's lines, and the page shows it there
  click(l.rungs[1]); frames(4)
  @test K.level(l.of) == 1 && e2.buf.caret[1] == s + 1
  @test K.num(K.item(e2, s).top) - K.num(e2.scroll.offset) < 600
  close(w2)
end
