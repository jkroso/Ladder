# Tests for ⌘Return in the expression of a row of a sheet, in code/run_code.jl
# (`run_sheet_here!`): it runs the expression, or the part of it that's
# selected, as the row runs, and shows what that comes to in a box to the
# right of the code. Run them with `KIP_FROZEN=1 julia -O0 --project=. test/sheet_run_test.jl`.
# They press keys in a window that isn't on the screen.

@use Test: @test, @testset
@use "../main" => K
K.RUN_WAIT[] = Inf   # the code runs in a thread of its own, and each result is there when the key's handler ends
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive middle

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
const page = joinpath(dir, "wall.md")
const TEXT = """
# Wall

Paint costs !`price = 3` dollars a litre.

An order is !`order = (fabrication = 4.05USD, additional_fees = 0.0USD, assembly = 41.21USD, parts = 26.08USD, shipping = 39.47USD, import_taxes = 24.97USD, goods = 71.34USD, boards = 5)`.

```sheet
Wall length = 16m
Height = 2.4m
Area = wall length * height
X = 1
Twice = x * 2
X = 5
In cm = wall length in cm
Cost = price * 2
Goods = order.goods
```

Some words.

%%wide%%
```sheet
Width = 3m
Floor = width * width
```
"""
write(page, TEXT)

const e = K.build_editor(page)
e.right = false   # the outline at the right of the page is not part of these tests
const w = Window(e, size=(1800px, 900px))
const b = e.buf
const (; frames, key, typed, click, shot) = drive(w)
frames()

line(start) = findfirst(l -> startswith(l, start), b.lines)
"The column of line `i` where `text` starts, the `n`th time it's there"
col(i, text, n=1) = (r = findall(text, b.lines[i])[n]; length(b.lines[i], 1, first(r)) - 1)

"""
Put the text back as it was, with no outcomes, and select line `i` from column
`lo` to `hi`
"""
fresh!(i, lo, hi=lo) = begin
  b.lines = String.(split(TEXT, '\n'))
  b.version = (K.stamp[] += 1)   # a new version, as an edit gives
  b.reading = false
  empty!(K.outcomes(e))
  K.focus(e)   # as a click on the page does
  b.anchor, b.caret = (i, lo), (i, hi)
  frames()
end
"Select `text` in line `i`, the `n`th time it's there"
select!(i, text, n=1) = (at = col(i, text, n); fresh!(i, at, at + length(text)))
run!() = key(Keys.enter, Keys.cmd)
"The outcome of line `i`, or nothing"
outcome(i) = (k = findfirst(o -> o.first == i, K.outcomes(e)); k === nothing ? nothing : K.outcomes(e)[k])

"Where column `c` of line `i`, a row of a sheet, is in the window: the left of it, and the top and the bottom of its screen line"
place(i, c) = begin
  it = K.item(e, i)
  s = it.content
  r = findfirst(==(i), s.rows)
  f, dx = K.cellflow(s, r, length(s.cells[r]))
  k, cx = K.spot(f, c)
  top = e.origin[2] + it.top + K.row_top(s, r) + K.line_top(f, k)
  (left=K.num(e.origin[1] + K.item_room(e, it)[1] + dx + cx), top=K.num(top), bottom=K.num(top + f.lines[k].high))
end

"True when the box `r` is to the right of column `c` of line `i`, a little way after it, and on its screen line"
beside(r, i, c) = begin
  p = place(i, c)
  isapprox(K.num(r.left), p.left + K.num(K.OUTCOME_GAP), atol=1) && K.num(r.top) >= p.top - 1 && K.num(r.top + r.height) <= p.bottom + 1
end

const area = line("Area")
const twice = line("Twice")
const cm = line("In cm")
const cost = line("Cost")
const floor = line("Floor")
const goods = line("Goods")

@testset "⌘Return in a sheet runs the part of an expression that's selected" begin
  @test K.item(e, area).content isa K.Sheet
  select!(area, "height")
  at = col(area, "height")
  run!()
  o = outcome(area)
  @test o !== nothing && !o.failed
  @test occursin("2.4", o.brief)
  @test o.cols == (at, at + length("height"))
  @test b.anchor == (area, at) && b.caret == (area, at + length("height"))   # the selection stays
  @test b.lines[area] == split(TEXT, '\n')[area]   # and the text doesn't change
  # The box is to the right of what's selected, on its line
  @test beside(rect(o), area, at + length("height"))
  # A name with a space in it, as the row writes it
  select!(area, "wall length")
  run!()
  o = outcome(area)
  @test o !== nothing && !o.failed && occursin("16", o.brief)
end

@testset "with no selection it runs all of the expression" begin
  fresh!(area, col(area, "* height"))
  run!()
  o = outcome(area)
  @test o !== nothing && !o.failed && occursin("38.4", o.brief)
  @test o.cols == (col(area, "wall length"), length(b.lines[area]))
  # `in` gives a value in another unit, as it does in the row
  fresh!(cm, col(cm, "in cm"))
  run!()
  o = outcome(cm)
  @test o !== nothing && !o.failed && occursin("1,600cm", o.brief)
end

@testset "a name has the value that it has over the row" begin
  # x is 1 over Twice, and 5 after it
  select!(twice, "x")
  run!()
  o = outcome(twice)
  @test o !== nothing && !o.failed && strip(o.brief) == "1"
  # A sum over the sheet gives it a name
  select!(cost, "price")
  run!()
  o = outcome(cost)
  @test o !== nothing && !o.failed && strip(o.brief) == "3"
  # Code that isn't finished says so in the box
  at = col(area, "* height")
  fresh!(area, col(area, "wall length"), at + 1)
  run!()
  o = outcome(area)
  @test o !== nothing && o.failed
end

@testset "the box of a named tuple that's too long for it opens to a line for each field" begin
  select!(goods, "order")
  run!()
  o = outcome(goods)
  @test o !== nothing && !o.failed && startswith(o.brief, "(fabrication = 4.05 USD") && endswith(o.brief, "…")
  @test o.more && !o.open   # an arrow says that there's more to show
  shot("named tuple, closed")
  click(middle(rect(o)))
  @test o.open && rect(o.body) !== nothing
  @test [m.name for m in o.body.members] == ["fabrication", "additional_fees", "assembly", "parts", "shipping", "import_taxes", "goods", "boards"]
  @test [m.text for m in o.body.members][[1, 7, 8]] == ["4.05 USD", "71.34 USD", "5"]
  @test all(m -> rect(m) !== nothing, o.body.members)
  shot("named tuple, open")
  click(middle(rect(o)))
  @test !o.open && outcome(goods) === o
end

@testset "a sheet with its names in the margin" begin
  @test K.item(e, floor).content.left < 0px
  select!(floor, "width", 2)
  at = col(floor, "width", 2)
  run!()
  o = outcome(floor)
  @test o !== nothing && !o.failed && occursin("3", o.brief)
  @test beside(rect(o), floor, at + length("width"))
end

@testset "the box stays when the caret moves, and goes when the row changes or Escape is pressed" begin
  select!(area, "height")
  at = col(area, "height")
  run!()
  o = outcome(area)
  @test o !== nothing
  # The caret moves about in the expression, and the box stays
  b.anchor = b.caret = (area, col(area, "wall"))
  frames()
  @test outcome(area) === o && rect(o) !== nothing
  # It moves to the row's name, and the box stays
  b.anchor = b.caret = (area, 1)
  frames()
  @test outcome(area) === o && beside(rect(o), area, at + length("height"))
  # It moves to another row, and the box stays
  b.anchor = b.caret = (twice, col(twice, "x"))
  frames()
  @test outcome(area) === o && beside(rect(o), area, at + length("height"))
  # It moves outside the sheet, and the box stays
  b.anchor = b.caret = (line("Some words"), 2)
  frames()
  @test outcome(area) === o && rect(o) !== nothing
  # Editing another row keeps this row's box
  b.anchor = b.caret = (twice, length(b.lines[twice]))
  typed(" + 0")
  @test outcome(area) === o && rect(o) !== nothing
  # Running another row keeps both boxes
  b.anchor = b.caret = (twice, col(twice, "x"))
  run!()
  @test outcome(area) === o && outcome(twice) !== nothing
  # An open box stays open when the caret moves to another row
  select!(goods, "order")
  run!()
  og = outcome(goods)
  click(middle(rect(og)))
  @test og.open && rect(og.body) !== nothing
  b.anchor = b.caret = (area, col(area, "height"))
  frames()
  @test outcome(goods) === og && og.open && rect(og.body) !== nothing
  # A change to the row's own code takes its box away
  select!(area, "height")
  run!()
  b.anchor = b.caret = (area, length(b.lines[area]))
  typed("2")
  @test outcome(area) === nothing
  # Escape takes every box away
  select!(area, "height")
  run!()
  b.anchor = b.caret = (twice, col(twice, "x"))
  frames()
  key(Keys.escape)
  @test isempty(K.outcomes(e))
end

@testset "⌘Return in a row's name and ⇧Return do what they did" begin
  n = length(split(TEXT, '\n'))
  # In the name, ⌘Return starts a row when no agent waits, as Return does
  fresh!(area, 1)
  run!()
  @test isempty(K.outcomes(e)) && length(b.lines) == n + 1
  # ⇧Return in the expression starts a row too
  fresh!(area, col(area, "height"))
  key(Keys.enter, Keys.shft)
  @test isempty(K.outcomes(e)) && length(b.lines) == n + 1
end
