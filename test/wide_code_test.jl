# Tests for a block of code that's wider than the page's text: page/wide_code.jl,
# and its button beside the block in code/block_ladder.jl. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/wide_code_test.jl`. They move the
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
const LONG = "sum([" * join(1:30, ", ") * "]) == 465 && length(\"a line that is longer than the text is wide\") > 0"
write(page, """
# Checks

Some words before the block.

```check
1 + 1 == 2
$LONG
2 * 3 == 6
```

Words between the two blocks.

```js
const short = 1
const numbers = [$(join(1:25, ", "))].map((n) => n * 2).filter((n) => n % 3 === 0)
```

A short block:

```js
const a = 1
```

The end.
""")

const e = K.build_editor(page)
const w = Window(e, size=(2300px, 1000px))
const (; frames, at, click, typed, key, shot) = drive(w, pressed=1)
w.focus = e
K.plain!(e, false)
frames(30)
const v = e.nodes[(:block, "check", page, 1)]

"The first and the last line of the `check` block"
span() = K.block_lines(e.buf, "check", 1)
"The ladder beside a block, which the window keeps"
ladder() = e.nodes[:side_ladder]
"True when the node `n` shows"
shows(n) = n !== nothing && rect(n) !== nothing
"Put the mouse over the block on the lines `s` to `t`, near its top left corner"
over!((s, t)=span()) = (r = K.block_box(e, (s, t)); at((K.num(r.left) + 150, K.num(r.top) + 12)); frames(2))
"Put the caret in the lines of the `check` block, so that the page shows them, with the mouse over them"
lines!() = begin
  s = span()[1]
  e.buf.caret = e.buf.anchor = (s + 1, 0)
  K.touch!(e); frames()
  over!()
end
"How many lines of the screen line `i` of the page takes"
rows(i) = length(K.item(e, i).content.lines)
"The node of the page's text for the block of code that starts on line `s`"
block_node(s) = begin
  c = getfield(K.node!(K.Document, e, :document), :firstchild)
  while c !== nothing
    c isa K.CodeBlock && c.first == s && return c
    c = getfield(c, :nextsibling)
  end
  nothing
end
"The first and the last line of the block of JavaScript"
js() = (s = findfirst(startswith("```js"), e.buf.lines); (s, s + 3))

@testset "a block that shows what its lines make has no button for its lines" begin
  over!()
  @test ladder().of === v && !ladder().wides && !shows(ladder().wide)
end

@testset "a block whose longest line needs more than the text's width has the button" begin
  lines!()
  s, t = span()
  l = ladder()
  @test K.code_need(e, s, t) > e.width && K.widens_code(e, (s, t))
  @test l.fills && l.wides && shows(l.fill) && shows(l.wide)
  # The long line goes on under itself, and the block is as wide as the text
  @test rows(s + 2) > 1 && K.item_room(e, K.item(e, s + 2)) == (0px, e.width) && K.wide_code_at(e, s + 2) === nothing
  f, b, lr = rect(l.fill), rect(l.wide), rect(l)
  # The button is under the one that makes the lines fill the window, and the ladder is under it
  @test abs(b.left - f.left) < 0.5px && b.top >= f.top + f.height && lr.top >= b.top + b.height && abs(lr.left - b.left) < 0.5px
  @test K.wide_tip(l.wide) == "Let the code expand"
  isempty(get(ENV, "LADDER_SHOTS", "")) || shot("wide-code-before")
end

@testset "a click on the button makes the block as wide as its longest line needs" begin
  s, t = span()
  caret = e.buf.caret
  click(middle(rect(ladder().wide)))
  frames(3)
  # The setting is on the line that opens the block, so no line moves
  @test e.buf.lines[s] == "```check wide" && span() == (s, t) && e.buf.caret == caret
  s, t = span()
  code = K.wide_code_at(e, s + 2)
  @test code !== nothing && (code.first, code.last) == (s, t)
  # Every line is on one line of the screen. The block is in the middle of the text, as wide as its longest line needs.
  @test all(i -> rows(i) == 1, s:t)
  @test code.wide > e.width && code.wide <= K.table_room(e) && code.left == (e.width - code.wide) / 2
  @test abs(code.wide - K.code_need(e, s, t)) <= 2px
  @test K.item_room(e, K.item(e, s + 2)) == (code.left, code.wide)
  r = K.block_box(e, (s, t))
  @test abs(r.left - (e.origin[1] + code.left)) < 0.5px && abs(r.width - code.wide) < 0.5px
  # The line before the block and the line after it are as wide as the text
  @test K.item_room(e, K.item(e, s - 2)) == (0px, e.width) && K.item_room(e, K.item(e, t + 2)) == (0px, e.width)
  # The buttons and the ladder are beside the block's new right edge
  over!()
  l = ladder()
  @test l.wides && shows(l.wide) && rect(l.wide).left >= r.left + r.width && K.wide_tip(l.wide) == "Force the code to fit the page"
  isempty(get(ENV, "LADDER_SHOTS", "")) || shot("wide-code")
end

@testset "the mouse and the caret find the characters where they're drawn" begin
  s, t = span()
  code = K.wide_code_at(e, s)
  it = K.item(e, s + 2)
  y = K.num(e.origin[2] + it.top + it.tall / 2)
  # A click left of the text, on the block, puts the caret at the start of the line
  left = K.num(e.origin[1] + code.left) + 6
  @test left < K.num(e.origin[1]) && K.on_text(e, (px(left), px(y)))
  @test K.locate(e, (px(left), px(y))) == (s + 2, 0)
  # A click right of the text, on the end of the long line, puts the caret near the line's end
  right = K.num(e.origin[1] + code.left + code.wide) - 20
  @test right > K.num(e.origin[1] + e.width) && K.on_text(e, (px(right), px(y)))
  col = K.locate(e, (px(right), px(y)))[2]
  @test col >= length(LONG) - 3
  click((right, y)); frames(2)
  @test e.buf.caret == (s + 2, col)
  # The caret's place across the page is where the click was
  x = K.spot(it.content, col)[2]
  @test abs(K.num(e.origin[1] + x) - right) < 12
  # Past the block's edge, the mouse is beside the page's text
  @test !K.on_text(e, (px(K.num(e.origin[1] + code.left) - 30), px(y)))
  # ⌘← and ⌘→ go to the ends of the whole line, since it's on one line of the screen
  @test K.screen_edge(e, -1) == (s + 2, 0) && K.screen_edge(e, 1) == (s + 2, length(LONG))
end

@testset "what the block makes is wider with the same setting, and its lines are wide again when they show" begin
  s, t = span()
  e.buf.caret = e.buf.anchor = (1, 0)
  K.touch!(e); frames(3)
  @test K.item(e, s).content isa K.Live && K.wide_code_at(e, s + 1) === nothing
  lines!()
  @test K.wide_code_at(e, s + 1) !== nothing && rows(s + 2) == 1
end

@testset "a second click takes the setting out" begin
  lines!()
  s, t = span()
  click(middle(rect(ladder().wide)))
  frames(3)
  @test span() == (s, t) && e.buf.lines[s] == "```check" && !K.widened(e.buf, s)
  s, t = span()
  @test K.wide_code_at(e, s + 2) === nothing && rows(s + 2) > 1 && K.item_room(e, K.item(e, s + 2)) == (0px, e.width)
  # ⌘Z puts the setting back
  K.undo!(e.buf); K.touch!(e); frames(3)
  @test K.widened(e.buf, span()[1]) && rows(span()[1] + 2) == 1
  K.redo!(e.buf); K.touch!(e); frames(3)
  @test !K.widened(e.buf, span()[1])
end

@testset "a block of code with no ladder has the button by itself" begin
  s, t = js()
  e.buf.caret = e.buf.anchor = (1, 0)
  K.touch!(e); frames(2)
  @test K.leveled_block(e, s + 1) === nothing && rows(s + 2) > 1 && K.widens_code(e, (s, t))
  over!((s, t))
  l = ladder()
  @test l.of === nothing && shows(l.wide) && !shows(l.fill)
  r, b = K.block_box(e, (s, t)), rect(l.wide)
  @test b.left >= r.left + r.width && abs(b.top - r.top) < 1px
  click(middle(b)); frames(3)
  @test e.buf.lines[s] == "```js wide" && js() == (s, t)
  code = K.wide_code_at(e, s + 2)
  @test code !== nothing && (code.first, code.last) == (s, t) && rows(s + 2) == 1 && rows(s + 1) == 1
  # The lines are drawn from the block's left edge, in a box as wide as the block
  over!((s, t)); frames(2)
  box = rect(block_node(s))
  @test box !== nothing && abs(box.left - (e.origin[1] + code.left)) < 1px && abs(box.width - code.wide) < 1px
  isempty(get(ENV, "LADDER_SHOTS", "")) || shot("wide-code-js")
  # A block whose lines all fit in the text's width has no button
  short = findlast(==("```js"), e.buf.lines)
  @test short > t && !K.widens_code(e, (short, short + 2))
  over!((short, short + 2))
  @test !shows(ladder().wide)
end

# This one is last: it shows the page in other windows
@testset "a window with no room beside the text keeps the lines as wide as the text" begin
  s, t = js()
  @test K.widened(e.buf, s) && K.wide_code_at(e, s + 2) !== nothing
  small = Window(e, size=(700px, 900px))
  drive(small, pressed=1).frames(4)
  @test K.table_room(e) <= e.width + 0.5px && K.wide_code_at(e, s + 2) === nothing && rows(s + 2) > 1
  @test K.widens_code(e, (s, t))   # the button stays, to take the setting out
  big = Window(e, size=(2300px, 1000px))
  drive(big, pressed=1).frames(4)
  @test K.wide_code_at(e, s + 2) !== nothing && rows(s + 2) == 1
end
