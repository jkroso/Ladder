# Tests for the levels of a block that a file defines, in code/sum_functions.jl,
# with the `car` block of pages/car.jl: the block of the page
# pages/ladder-of-abstraction.md. The file gives its block levels of
# abstraction above its lines and its graphics. The ladder beside the block goes
# up and down them, and so does ⌘E while the block is selected or took the last
# click. The ladder in the top bar is always the page's.
# Run them with `julia -O0 --project=. test/car_block_test.jl`. They click
# and drag in a window that isn't on the screen. Set `LADDER_SHOTS` to a
# folder, and they save a picture of each level there.

@use Test: @test, @testset
@use "../main" => K
@use "../pages/car" => C
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse
@use "github.com/jkroso/UI.jl"...
@use GeometryBasics: Vec2
@use "./drive" drive

# The folder is the test's own each time, so that two test processes that run at once don't write the same files
const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
const page = joinpath(dir, "essay.md")
const car_file = joinpath(K.pages_dir[], "car.jl")
const bar_file = joinpath(K.pages_dir[], "progress.jl")

write(page, """
# A car

Some words before the block.

```car $car_file
level: graphics
time: 120
turn: 2°
bend: 40°
```

Some words after the block.

```progress $bar_file
done: 0.7
label: Framing
```
""")

const e = K.build_editor(page)
const w = Window(e, size=(900px, 1100px))
const (; frames, at, press, release, click, key, shot) = drive(w, pressed=1)
w.focus = e   # the page has the keyboard, as it does in a window that's open
frames(4)

"The view of the page's `car` block"
block() = e.nodes[(:block, "car", page, 1)]
"What the `car` block made"
car() = block().value
"The lines of the `car` block, as the page has them"
lines() = (span = K.block_lines(e.buf, "car", 1); e.buf.lines[span[1]+1:span[2]-1])
"A place in the window from a place in the world of the view of the kind `T`"
place(T, x, y; settings...) = begin
  v = C.part(car(), T; settings...)
  r = rect(v)
  k = min(K.num(r.width) / C.WIDE, K.num(r.height) / C.tall(v))
  (K.num(r.left) + x * k, K.num(r.top) + y * k)
end
"Put the caret on the `car` block as a whole"
choose!() = (s = K.block_lines(e.buf, "car", 1)[1]; e.buf.caret = e.buf.anchor = (s, 0); K.touch!(e); frames())

@testset "the model is the essay's" begin
  # The essay's own code gives these numbers of steps
  @test C.steps(2.0, 40.0) == 486
  @test C.steps(0.0, 40.0) == 401                    # a car that never turns goes straight to the right edge
  @test C.steps(2.0, 80.0) == C.MOST                 # on a tight bend it never gets there
  @test length(C.trip(2.0, 40.0)) == 486
  # The block's lines are the model, and they come back as they were
  c = C.car(["level: data", "time: 12", "turn: 6.5°", "bend: 30°", "a line of its own"])
  @test (c.level, c.way, c.time, c.turn, c.bend) == (3, 2, 12, 6.5, 30.0)
  @test C.written(c) == ["level: data", "time: 12", "turn: 6.5°", "bend: 30°", "a line of its own"]
  # Every level draws the one model
  @test all(v -> v.of === c, C.views(c))
end

@testset "the page's own ladder, until the block is chosen" begin
  @test block().state == :made
  @test car() isa C.Car
  @test K.level_part(e) isa K.Document
  @test !("Time" in [K.tag_names(e, i)[1] for i in eachindex(K.levels(e))])
  shot("car-1-graphics")
end

@testset "the block's levels" begin
  choose!()
  v = block()
  @test K.level_part(e) === v
  # The ladder in the top bar is still the page's
  @test K.whole_part(e) isa K.Document && K.levels(e) == K.MD_LEVELS && K.level(e) == 3
  @test length(K.levels(v)) == 5
  @test [K.side_names(v, i) for i in 1:5] == [("Text",), ("Graphics",), ("Time",), ("Algorithm", "Data"), ("Everything",)]
  @test K.level(v) == 2
  @test K.ways(v, 4) == ("the paths for every turning rate", "the paths for every bend of the road")
  @test isempty(K.ways(v, 2))
  for (i, k, word, kinds) in ((3, 1, "time", (C.WholeTrip,)), (4, 1, "algorithm", (C.EveryRate, C.StepsPlot)),
                              (4, 2, "data", (C.WholeTrip, C.EveryBend, C.StepsPlot)), (5, 1, "everything", (C.Everything, C.WholeTrip)))
    K.way!(v, i, k); frames(40)
    @test K.level(v) == i
    @test K.way(v, i) == k
    # The level is a line of the block, so the page opens at it again
    @test lines()[1] == "level: $word"
    @test map(typeof, C.views(car())) == kinds
    # The numbers of the model are as they were
    @test lines()[2:4] == ["time: 120", "turn: 2°", "bend: 40°"]
    shot("car-$i-$word")
  end
  # A level with two ways comes back in the way that it last showed in
  K.level!(v, 3); frames()
  K.level!(v, 4); frames()
  @test lines()[1] == "level: data"
  # ⌘⌥E shows the block's level in its other way
  K.way!(e); frames()
  @test lines()[1] == "level: algorithm"
  K.way!(e); frames()
  @test lines()[1] == "level: data" && K.level(e) == 3
end

@testset "the lowest level is the block's lines" begin
  choose!()
  K.level!(block(), 1); frames()
  @test K.level(block()) == 1 && K.level(e) == 3
  @test K.incode(e.buf, K.block_lines(e.buf, "car", 1)[1])
  @test K.level_part(e) === block()
  shot("car-0-text")
  # A change to the lines as text makes the block again, and a step up shows the new one
  s = K.block_lines(e.buf, "car", 1)[1]
  K.edit!(e.buf, (s + 3, 0), K.line_end(e.buf, s + 3), "turn: 5°")
  K.level!(block(), 2); frames()
  @test K.level(block()) == 2
  @test !K.incode(e.buf, K.block_lines(e.buf, "car", 1)[1])
  @test car().turn == 5.0
  @test lines() == ["level: graphics", "time: 120", "turn: 5°", "bend: 40°"]
end

@testset "a click on the block keeps ⌘E on it" begin
  choose!()
  K.level!(block(), 3); frames(6)
  # A click in the words of the page gives ⌘E back to the page
  e.buf.reading = true; frames()
  @test K.level_part(e) isa K.Document
  # The mouse on the path points at a time, and a click there keeps it
  t = C.trip(car())
  at(place(C.WholeTrip, t.x[201], t.y[201]))
  @test C.moment(car()) in 195:205
  @test car().time == 120
  click(place(C.WholeTrip, t.x[201], t.y[201]))
  @test car().time in 195:205
  @test lines()[2] == "time: $(car().time)"
  # The click selected the block, and ⌘E is about the block
  @test !K.caretless(e.buf) && K.picked(e.buf) !== nothing
  @test K.level_part(e) === block()
  @test K.level(block()) == 3
  shot("car-click")
  K.level!(block(), 4); frames(40)
  @test lines()[1] == "level: data"
  @test K.level_part(e) === block()
  # A caret somewhere else on the page gives ⌘E back to the page
  e.buf.caret = e.buf.anchor = (1, 0); K.touch!(e); frames()
  @test K.level_part(e) isa K.Document
  e.buf.reading = true; frames()
  @test K.level_part(e) isa K.Document
end

@testset "the mouse steps down from the bars" begin
  choose!()
  K.way!(block(), 4, 1); frames(40)
  @test car().turn == 5.0
  # A bar stands for one turning rate: the mouse on it shows that car, and the block's own number stays
  wide = C.BARS / length(C.PLOT_RATES)
  at(place(C.StepsPlot, 65.5 * wide, 100; over=:turn))
  @test C.turn(car()) == 6.5
  @test car().turn == 5.0
  shot("car-bars")
  click(place(C.StepsPlot, 65.5 * wide, 100; over=:turn))
  @test car().turn == 6.5
  @test lines()[3] == "turn: 6.5°"
  # Away from the block, nothing is pointed at
  at((450, 40)); frames()
  @test isempty(car().pointed)
end

@testset "the ladder beside the block" begin
  ladder() = e.nodes[:side_ladder]
  K.level!(block(), 2); frames(4)
  # The caret is somewhere else on the page, so ⌘E is the page's
  e.buf.caret = e.buf.anchor = (1, 0); K.touch!(e); frames()
  at((450, 60))
  @test ladder().of === nothing
  # The mouse over the block shows its ladder small, as the top bar's picture of a ladder, and no rows or tags yet
  box = K.block_box(e, K.block_lines(e.buf, "car", 1))
  at((K.num(box.left) + 200, K.num(box.top) + 100)); frames()
  l = ladder()
  @test l.of === block() && !l.open
  @test length(l.rungs) == 5
  @test K.num(rect(l).height) == K.num(K.small_tall(block()))
  shot("car-ladder-small")
  # It's as wide as the buttons that make a picture fill the window, which can be over it
  @test K.num(rect(l).width) == K.num(K.FILL_SIDE)
  # The ladder is at the right of the block, level with its top. The outline has the rest of this window, and the ladder is over its edge.
  @test K.num(rect(l).left) >= K.num(box.left + box.width)
  @test abs(K.num(rect(l).top - box.top)) <= 1
  # The mouse over the ladder opens it: it drops down, and each row has its tags, at the right, where the window has room for them
  at(l); sleep(2K.OPENS_IN); frames()
  @test l.open && !l.left
  @test hittest(w) isa Union{K.SideRung,K.SideTag}
  @test K.side_names(block(), 4) == ("Algorithm", "Data")
  @test [length(r.tags) for r in l.rungs] == [1, 1, 1, 2, 1]
  @test K.side_tip(block(), 2) == "This shows the car at one time"
  @test K.side_tip(block(), 3) == "Go up a level, to the car's path through all time"
  @test K.side_tip(block(), 4, 2) == "Go up 2 levels, to the paths for every bend of the road"
  shot("car-ladder-open")
  # A click on a tag takes the block there, and leaves the caret as it was
  was = e.buf.caret
  click(l.rungs[3].tags[1]); frames(30)
  @test K.level(block()) == 3
  @test lines()[1] == "level: time"
  @test e.buf.caret == was && !K.caretless(e.buf)
  @test K.level_part(e) isa K.Document
  @test l.of === block() && l.open
  click(l.rungs[4].tags[2]); frames(40)
  @test (K.level(block()), K.way(block(), 4)) == (4, 2)
  @test lines()[1] == "level: data"
  @test K.side_tip(block(), 4, 1) == "Show the paths for every turning rate"
  # The lowest row shows the block's lines, with the caret in them, and the ladder stays to go up again
  click(l.rungs[1]); frames(4)
  @test K.level(block()) == 1
  @test K.incode(e.buf, K.block_lines(e.buf, "car", 1)[1])
  at(l); sleep(2K.OPENS_IN); frames()
  @test l.of === block()
  shot("car-ladder-text")
  click(l.rungs[2]); frames(30)
  @test K.level(block()) == 2
  @test lines()[1] == "level: graphics"
  # Away from the block, the ladder goes up into the small one, and then it goes
  at((450, 60)); sleep(2K.OPENS_IN); frames()
  @test ladder().of === nothing

  # A window with room at the right of the block has the ladder there, and its tags at the right of it
  wide = joinpath(dir, "wide.md")
  cp(page, wide)
  e2 = K.build_editor(wide)
  w2 = Window(e2, size=(1500px, 900px))
  d2 = drive(w2, pressed=1)
  w2.focus = e2
  d2.frames(4)
  v2 = e2.nodes[(:block, "car", wide, 1)]
  box = K.block_box(e2, K.block_lines(e2.buf, "car", 1))
  d2.at((K.num(box.left) + 200, K.num(box.top) + 100)); d2.frames()
  l2 = e2.nodes[:side_ladder]
  @test l2.of === v2
  @test K.num(rect(l2).left) >= K.num(box.left + box.width)
  d2.at(l2); sleep(2K.OPENS_IN); d2.frames()
  @test l2.open && !l2.left
  d2.shot("car-ladder-beside")
  d2.click(l2.rungs[5]); d2.frames(40)
  @test K.level(v2) == 5

  # A window with no room at the right of the block at all has the ladder in the block's top right corner, and its tags at its left.
  # Its outline is shut: the ladder would be over an open one.
  e3 = K.build_editor(wide)
  e3.right = false
  w3 = Window(e3, size=(520px, 900px))
  d3 = drive(w3, pressed=1)
  w3.focus = e3
  d3.frames(4)
  box = K.block_box(e3, K.block_lines(e3.buf, "car", 1))
  d3.at((K.num(box.left) + 200, K.num(box.top) + 100)); d3.frames()
  l3 = e3.nodes[:side_ladder]
  @test l3.of isa K.FileBlock
  @test K.num(box.left) < K.num(rect(l3).left) && K.num(rect(l3).left + rect(l3).width) <= K.num(box.left + box.width)
  d3.at(l3); sleep(2K.OPENS_IN); d3.frames()
  @test l3.open && l3.left
  d3.shot("car-ladder-corner")
end

@testset "a block whose file gives it no levels has the two of any block" begin
  s = K.block_lines(e.buf, "progress", 1)[1]
  e.buf.caret = e.buf.anchor = (s, 0); K.touch!(e); frames()
  v = K.block_in_charge(e)
  @test v isa K.FileBlock && K.level_part(e) === v
  @test K.levels(v) == K.BLOCK_LEVELS && K.level(v) == 2
end
