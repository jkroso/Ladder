# Tests for a filter block and a board that are wider than the page's text. A
# block that opens with ```filter wide takes the room at each side of the
# text, as a table can. A button beside the block's top right corner puts that
# word in or takes it out. A filter is then as wide as its table's columns
# need, and a board's columns are each up to BOARD_COLUMN wide. See
# `wide_live` in page/wide_table.jl. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/wide_block_test.jl`. They use a
# window that isn't on the screen. Set `LADDER_SHOTS` to a folder, and they
# save pictures of it there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive middle

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
# A table of 8 columns of long words, which doesn't fit across the page's text, and one of 2 short columns, which does
write(joinpath(dir, "parts.csv"), join(("Column $c" for c in 1:8), ",") * "\n" *
  join((join(("\"Long words in row $r, column $c\"" for c in 1:8), ",") for r in 1:4), "\n") * "\n")
write(joinpath(dir, "small.csv"), "Name,Age\nAnn,30\nBob,41\n")

const PAGE = """
# Parts

Text above the filter.

```filter
from: parts.csv
```

Text between.

```filter
from: small.csv
```

- [ ] Dig the trench
- [ ] Lay the pipe
- [x] Order the pipe

```board
Lay the pipe | Doing
```

The end.
"""

"A window that isn't on the screen, on a page with `text` in it"
window(text; size=(1800px, 1200px), name="page.md") = begin
  path = joinpath(dir, name)
  write(path, text)
  e = K.build_editor(path)
  e.right = false   # the outline at the right of the page is not part of these tests: see test/outline_test.jl
  w = Window(e, size=size)
  frame(w); frame(w)
  K.focus(e)
  e, w
end
const (; frames, at, click, shot) = drive()

"The line of `e` that is `text`, after line `from`"
line(e, text, from=1) = findnext(==(text), e.buf.lines, from)

"How wide the part of the item `it` is drawn"
across(e, it) = e.width - 2it.content.left

"The button beside a block, which shows while the mouse is over the block"
wide_button(e) = K.node!(() -> K.WideButton(), e, :wide_table)

"A place over the item that starts on line `i`, near its top left corner"
over(e, i) = (it = K.item(e, i); (K.num(e.origin[1] + it.content.left) + 30, K.num(e.origin[2] + it.top) + 60))

@testset "a filter whose columns don't fit has the button, which lets it be as wide as its columns need" begin
  e, w = window(PAGE; name="filter.md")
  i = line(e, "```filter")
  it = K.item(e, i)
  @test it.content isa K.Live && it.content.node isa K.FilterView && it.content.left == 0px
  v = it.content.node
  need = K.filter_need(v)
  @test need > e.width + 100px
  # No button while the mouse is over the text above the filter
  at(w, (K.num(e.origin[1]) + 20, K.num(e.origin[2] + K.item(e, line(e, "Text above the filter.")).top) + 8))
  @test K.wide_table(e) === nothing
  # Over the filter, it's beside the block's top right corner
  at(w, over(e, i))
  found = K.wide_table(e)
  @test found !== nothing && found[1].first == i
  r = rect(wide_button(e))
  @test r !== nothing
  @test isapprox(K.num(r.left), K.num(e.origin[1] + e.width + K.FILL_OUT), atol=0.5)
  @test isapprox(K.num(r.top), K.num(e.origin[2] + it.top + K.LIVE_GAP), atol=0.5)
  @test K.wide_tip(wide_button(e)) == "Let the table expand"
  shot(w, "wide filter button")
  # The caret is in the text below the filter, and stays there
  below = line(e, "Text between.")
  e.buf.caret = e.buf.anchor = (below, 4)
  click(w, wide_button(e))
  @test e.buf.lines[i] == "```filter wide" && !any(==("%%wide%%"), e.buf.lines)
  @test e.buf.caret == e.buf.anchor == (below, 4)
  it = K.item(e, i)
  @test it.content.left < 0px
  @test isapprox(K.num(across(e, it)), K.num(min(K.table_room(e), need)), atol=0.5)
  # Its block is drawn as wide, and the button goes beside its new corner with no move of the mouse
  @test isapprox(K.num(rect(v).width), K.num(across(e, it)), atol=1)
  r = rect(wide_button(e))
  # A block as wide as the window lets it be has the button as near its corner as the window's edge makes it
  @test isapprox(K.num(r.left), K.num(e.origin[1] + it.content.left + across(e, it) + K.FILL_GAP), atol=0.5)
  @test K.wide_tip(wide_button(e)) == "Force the table to fit the page"
  shot(w, "wide filter")
  # A second click takes the word out, and the filter is as wide as the text again
  at(w, over(e, i))
  click(w, wide_button(e))
  @test e.buf.lines[i] == "```filter"
  @test K.item(e, i).content.left == 0px
end

@testset "a filter whose columns fit across the text has no button" begin
  e, w = window(PAGE; name="small.md")
  i = line(e, "```filter", line(e, "```filter") + 1)
  @test K.filter_need(K.item(e, i).content.node) < e.width
  at(w, over(e, i))
  @test K.wide_table(e) === nothing
  @test rect(wide_button(e)) === nothing
end

@testset "a board has the button, and its columns get wider" begin
  e, w = window(PAGE; name="board.md")
  i = line(e, "```board")
  it = K.item(e, i)
  v = it.content.node
  @test v isa K.BoardView && it.content.left == 0px
  narrow = rect(v.parts[(:column, 1)]).width
  at(w, over(e, i))
  found = K.wide_table(e)
  @test found !== nothing && found[1].first == i
  @test K.wide_tip(wide_button(e)) == "Let the board expand"
  shot(w, "wide board button")
  click(w, wide_button(e))
  @test e.buf.lines[i] == "```board wide"
  it = K.item(e, i)
  @test isapprox(K.num(across(e, it)), K.num(min(K.table_room(e), K.board_need(v))), atol=0.5)
  frames(w)
  # Each column is wider, but no wider than a board's column can be
  wide = rect(v.parts[(:column, 1)]).width
  @test wide > narrow + 50px && wide <= K.BOARD_COLUMN + 0.5px
  @test K.wide_tip(wide_button(e)) == "Force the board to fit the page"
  shot(w, "wide board")
end

const DRAWN = """
# Costs

| Month | Cut | Fill |
| --- | ---: | ---: |
| Jan | 120 | 30 |
| Feb | 180 | 45 |

```chart
from: Costs
kind: bars
```

- [ ] Peg out the site
- [ ] Cut the pads

```schedule
```

The end.
"""

@testset "a chart and a schedule have the button, and take all the room beside the text" begin
  for (lang, type, name) in (("chart", K.ChartView, "chart"), ("schedule", K.ScheduleView, "schedule"))
    e, w = window(DRAWN; name="$lang.md")
    i = line(e, "```$lang")
    it = K.item(e, i)
    v = it.content.node
    @test v isa type && it.content.left == 0px
    at(w, over(e, i))
    # A chart has the button beside its corner, as a table has. A schedule can fill the window, so its button is under the one that does that.
    button() = lang == "chart" ? wide_button(e) : K.wide_button(K.fills(e)[objectid(v)])
    if lang == "chart"
      found = K.wide_table(e)
      @test found !== nothing && found[1].first == i
    else
      @test K.wide_table(e) === nothing && K.fills(e)[objectid(v)].what == (:block, v)
    end
    @test K.wide_tip(button()) == "Let the $name expand"
    click(w, button())
    @test e.buf.lines[i] == "```$lang wide"
    it = K.item(e, i)
    @test it.content.left < -100px
    @test isapprox(K.num(across(e, it)), K.num(K.table_room(e)), atol=0.5)
    frames(w)
    @test isapprox(K.num(rect(v).width), K.num(across(e, it)), atol=1)
    @test K.wide_tip(button()) == "Force the $name to fit the page"
    shot(w, "wide $lang")
    # A second click makes it as wide as the text again
    at(w, over(e, i))
    click(w, button())
    @test e.buf.lines[i] == "```$lang" && K.item(e, i).content.left == 0px
  end
end

const RESULTS = """
# Prices

```result
[NamedTuple{Tuple(Symbol("column_\$c") for c in 1:8)}(Tuple("Long words in row \$r, column \$c" for c in 1:8)) for r in 1:4]
```

Text between.

```result
[(name="Ann", age=30), (name="Bob", age=41)]
```

The end.
"""

@testset "a result block that shows a table has the button, which lets the table be as wide as its columns need" begin
  K.RUN_WAIT[] = Inf   # each block's code comes back before the frame goes on
  e, w = window(RESULTS; name="result.md")
  i = line(e, "```result")
  it = K.item(e, i)
  v = it.content.node
  @test v isa K.ResultBlock && isempty(v.fault) && v.node.value isa K.ValueTable && it.content.left == 0px
  t = v.node.value
  need = K.table_need(t)
  @test need > e.width + 100px
  at(w, over(e, i))
  found = K.wide_table(e)
  @test found !== nothing && found[1].first == i
  @test K.wide_tip(wide_button(e)) == "Let the table expand"
  shot(w, "wide result button")
  click(w, wide_button(e))
  @test e.buf.lines[i] == "```result wide"
  it = K.item(e, i)
  @test isapprox(K.num(across(e, it)), K.num(min(K.table_room(e), need)), atol=0.5)
  frames(w)
  # The block shows the code's new table, which is drawn as wide
  t = K.item(e, i).content.node.node.value
  @test isapprox(K.num(rect(t).width), K.num(across(e, it)), atol=1)
  @test K.wide_tip(wide_button(e)) == "Force the table to fit the page"
  shot(w, "wide result")
  at(w, over(e, i))
  click(w, wide_button(e))
  @test e.buf.lines[i] == "```result" && K.item(e, i).content.left == 0px
  # A table whose columns fit across the text has no button
  j = line(e, "```result", i + 1)
  @test K.table_need(K.item(e, j).content.node.node.value) < e.width
  at(w, over(e, j))
  @test K.wide_table(e) === nothing
end

const VIDEOS = """
# Videos

Text above the video.

```result wide
Video(t -> Plane(x=(0, 7), y=(-1, 1), width=800px, Axes()), (960px, 540px, 2s))
```

Text above the frame.

```result wide
Video(t -> Plane(x=(0, 7), y=(-1, 1), width=800px, Axes()), (960px, 540px, 2s))[1s]
```

The end.
"""

@testset "a video or a frame in a wide result block is in the middle of the text" begin
  K.RUN_WAIT[] = Inf
  e, w = window(VIDEOS; size=(2200px, 1600px), name="video.md")
  frames(w)
  shot(w, "wide result video")
  middle_of_text = K.num(e.origin[1] + e.width / 2)
  i = line(e, "```result wide")
  j = line(e, "```result wide", i + 1)
  for (k, wide) in ((i, 520 * 960 / 540), (j, 960))
    it = K.item(e, k)
    v = it.content.node
    @test v isa K.ResultBlock && v.ready && isempty(v.fault)
    r = rect(v.node.value)
    # It's wider than the text, as wide as its picture, and sticks out as far at each side of the text
    @test isapprox(K.num(r.width), wide, atol=1) && r.width > e.width
    @test isapprox(K.num(r.left + r.width / 2), middle_of_text, atol=1)
    # So the block's buttons are beside the picture, and not at the window's edge
    @test isapprox(K.num(across(e, it)), wide, atol=1)
  end
end

@testset "a page that's as wide as the window has no room, so no button" begin
  e, w = window(PAGE; size=(800px, 1200px), name="narrow.md")
  @test K.table_room(e) <= e.width + 0.5px
  for i in (line(e, "```filter"), line(e, "```board"))
    at(w, over(e, i))
    @test K.wide_table(e) === nothing
  end
end
