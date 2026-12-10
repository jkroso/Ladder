# Tests for the lines of a block that fill the window from the page: the
# button over the block's ladder in code/block_ladder.jl, and `fill_lines!` in
# code/levels_view.jl. The lines show as a file of code does, with the number
# of each line beside it. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/lines_fill_test.jl`. They move the
# mouse and click in a window that isn't on the screen. Set `LADDER_SHOTS` to
# a folder, and they save pictures there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive middle

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
const page = joinpath(dir, "checks.md")
write(page, """
# Checks

Some words before the block.

```check
1 + 1 == 2
sqrt(16) == 4
2 * 3 == 6
```

The end.
""")

const e = K.build_editor(page)
const w = Window(e, size=(1500px, 1000px))
const (; frames, at, click, typed, key, shot) = drive(w, pressed=1)
w.focus = e
K.plain!(e, false)
frames(30)
const v = e.nodes[(:block, "check", page, 1)]

"The first and the last line of the block"
span() = K.block_lines(e.buf, "check", 1)
"The ladder beside a block, which the window keeps"
ladder() = e.nodes[:side_ladder]
"True when the node `n` shows"
shows(n) = n !== nothing && rect(n) !== nothing
"Put the mouse over the block, near its top left corner"
over!() = (r = K.block_box(e, span()); at((K.num(r.left) + 150, K.num(r.top) + 12)); frames(2))
"Put the caret in the lines of the block, so that the page shows them, with the mouse over them"
lines!() = begin
  s = span()[1]
  e.buf.caret = e.buf.anchor = (s + 1, 0)
  K.touch!(e); frames()
  over!()
end
"True when the line `i` of the page has the shaded background of a block of code"
shaded(i) = (it = K.item(e, i); K.describe(e, it, it.content).background == K.background(K.colours.block))
"The button that puts the lines back, or nothing while the window shows none"
back() = get(e.nodes, :lines_back, nothing)

@testset "a block that shows what its lines make has no button for its lines" begin
  over!()
  @test ladder().of === v && !ladder().fills && !shows(ladder().fill)
  @test K.lowered(e) === nothing && !K.numbers(e) && K.gutter(e) == 0px
end

@testset "a block that shows its lines has a button over its ladder" begin
  lines!()
  s, t = span()
  l = ladder()
  @test l.of === v && l.fills && K.fills_lines(e, v, (s, t)) && shows(l.fill)
  @test shaded(s) && shaded(s + 1)   # in the page, the lines have the shade of a block of code
  r, b, lr = K.block_box(e, (s, t)), rect(l.fill), rect(l)
  # The button is beside the block's top right corner, and the ladder is under it, in line with it
  @test b.left >= r.left + r.width && abs(b.top - r.top) < 1px
  @test lr.top >= b.top + b.height && abs(lr.left - b.left) < 0.5px
  # The mouse can go from the lines to the button
  at(middle(b)); frames()
  @test shows(l.fill) && ishovered(l.fill)
  shot("lines-button.png")
end

@testset "a click makes the lines fill the window, with their numbers" begin
  lines!()
  s, t = span()
  offset = e.scroll.offset
  click(middle(rect(ladder().fill))); frames()
  @test K.lowered(e) == (s, t) && K.filled(e) && e.plain
  # Only the lines of code show, and not the two lines that open and close the block
  @test K.alone_lines(e) == (s + 1, t - 1) && first(e.layout).first == s + 1 && last(e.layout).last == t - 1
  @test s < e.buf.caret[1] < t && w.focus === e
  # Each line of code has its number, counted from the block's first line of code
  @test K.numbers(e) && K.gutter(e) > K.NUMBER_GAP && K.counted(e) == 3
  # The text starts after the numbers, at the left of the window, with no sidebar beside it
  @test K.num(e.origin[1]) ≈ K.num(K.page_x(e)) + K.num(K.gutter(e)) atol=1
  @test !shows(ladder().fill) && shows(back())
  # The lines are on the page's own colour, as a file of code is, with no shade behind them
  @test !shaded(s + 1) && !shaded(t - 1)
  shot("lines-full.png")
  # What you type goes into the page's lines
  e.buf.caret = e.buf.anchor = (s + 1, 0); K.touch!(e); frames()
  typed("#")
  @test e.buf.lines[s + 1] == "#1 + 1 == 2" && K.lowered(e) == (s, t)
  key(Keys.backspace)
  @test e.buf.lines[s + 1] == "1 + 1 == 2"
  # ⌫ at the start of the code leaves the line that opens the block as it is, and so does ⌦ at the end of the code
  key(Keys.backspace)
  @test e.buf.lines[s] == "```check" && e.buf.lines[s + 1] == "1 + 1 == 2" && e.buf.caret == (s + 1, 0)
  e.buf.caret = e.buf.anchor = K.line_end(e.buf, t - 1); K.touch!(e); frames()
  key(Keys.delete)
  @test e.buf.lines[t - 1] == "2 * 3 == 6" && e.buf.lines[t] == "```" && K.lowered(e) == (s, t)
  # A line of code doesn't move past the end of the code, and the caret can't go to a line that doesn't show
  @test K.past_code!(e, :line_down) && !K.past_code!(e, :line_up) && !K.past_code!(e, :erase_back)
  key(Keys.down); frames()
  @test e.buf.caret[1] == t - 1
  e.buf.caret = e.buf.anchor = (s + 1, 0); K.touch!(e); frames()
  key(Keys.up); frames()
  @test e.buf.caret[1] == s + 1 && K.past_code!(e, :line_up)
  # All of the code, selected and deleted, leaves one empty line between the two lines of the block
  e.buf.anchor, e.buf.caret = (s + 1, 0), K.line_end(e.buf, t - 1); K.touch!(e); frames()
  key(Keys.backspace); frames()
  @test K.block_lines(e.buf, "check", 1) == (s, s + 2) && e.buf.lines[s + 1] == "" && K.alone_lines(e) == (s + 1, s + 1)
  K.undo_page!(e); frames()
  @test K.block_lines(e.buf, "check", 1) == (s, t) && e.buf.lines[s + 1] == "1 + 1 == 2"
  e.buf.caret = e.buf.anchor = (s + 1, 0); K.touch!(e); frames()
  # Esc puts the lines back among the lines of the page, which shows as it did, with the caret still in the lines
  key(Keys.escape); frames()
  @test K.lowered(e) === nothing && !e.plain && !K.numbers(e) && K.gutter(e) == 0px && !shows(back())
  @test s < e.buf.caret[1] < t && !(K.item(e, s).content isa K.Live) && first(e.layout).first == 1
  @test e.scroll.offset == offset
end

@testset "the button in the corner puts the lines back too" begin
  lines!()
  s, t = span()
  click(middle(rect(ladder().fill))); frames()
  @test K.lowered(e) == (s, t)
  b = rect(back())
  w_, _ = K.window_size(e)
  @test b.left + b.width <= w_ && b.left > w_ - 80px && b.top >= K.above_page(e)
  click(middle(b)); frames()
  @test K.lowered(e) === nothing && !e.plain && s < e.buf.caret[1] < t && w.focus === e
end

@testset "going up a level from there shows what the lines make" begin
  lines!()
  s, t = span()
  click(middle(rect(ladder().fill))); frames()
  @test K.lowered(e) == (s, t)
  K.level!(e); frames()
  @test K.lowered(e) === nothing && !e.plain && K.full_block(e) === nothing
  @test e.buf.caret == (s, 0) && K.item(e, s).content isa K.Live
end

@testset "a page that can't change keeps its lines where they are" begin
  lines!()
  s, t = span()
  @test K.fills_lines(e, v, (s, t))
  e.buf.fixed = true
  @test !K.fills_lines(e, v, (s, t))
  K.fill_lines!(e, v)
  @test K.lowered(e) === nothing
  e.buf.fixed = false
end
