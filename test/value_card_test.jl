# Tests for what a row of a sheet came to, all of it, in a card
# (page/value_card.jl): a click on a chip that shows only a part of its value,
# or a named tuple, shows the value as a tree in a card under the chip. Run
# them with `KIP_FROZEN=1 julia -O0 --project=. test/value_card_test.jl`.
# They click in a window that isn't on the screen. LADDER_SHOTS=dir saves
# pictures.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive
@use "../blocks/sheet" opens_card
@use Dates: Date

"A struct for the tree to open"
struct Hull; length; width; end

const dir = mktempdir()
const page = joinpath(dir, "ship.md")
write(page, """
# Ship

```sheet
Crew = 3
Ship = (mass = 212940kg, volume = 165070litre, area = 300m^2, bodies = (hull = (volume = 23m^3, mass = 1000kg), mast = (volume = 1m^3,)), crew = crew)
Mass = ship.mass
Small = (a = 1, b = "two")
Steps = collect(1:300)
Wall = 2m
```

The end.
""")

const e = K.build_editor(page)
const w = Window(e, size=(1000px, 700px))
const (; frames, at, click, key, shot) = drive(w, pressed=1)
frames(4)
const top = findfirst(==("```sheet"), e.buf.lines)
sheet() = K.item(e, top + 1).content
"The chip of row `r` of the sheet, when its value opens in a card"
chip(r) = get(e.nodes, (:value_chip, e.buf.path, top + r), nothing)
card_shows() = any(p -> p.key == K.VALUE_CARD, popups(w))
tree() = (p = popups(w)[findfirst(p -> p.key == K.VALUE_CARD, popups(w))]; p.content.content)
"Each row of the card's tree as it reads: its key and its value's text"
lines() = [k * v for (k, v, _) in tree().words]
"Write `text` in the place of line `i`"
rewrite!(i, text) = (K.edit!(e.buf, (i, 0), (i, length(e.buf.lines[i])), text); frames(4))

const SHIP = ["Ship: (5 fields)", "mass: 212,940kg", "volume: 165,070litre", "area: 300m²", "bodies: (2 fields)",
              "hull: (2 fields)", "volume: 23m³", "mass: 1,000kg", "mast: (1 field)", "volume: 1m³", "crew: 3"]

@testset "a row keeps its value when its chip shows only a part of it" begin
  rs = sheet().results
  @test rs[1].value === nothing
  @test rs[2].value isa NamedTuple && endswith(rs[2].text, "…")
  # A number shows all of itself, and a named tuple that fits still opens
  @test rs[3].value === nothing && rs[3].text == "212,940kg"
  @test rs[4].value == (a = 1, b = "two") && !endswith(rs[4].text, "…")
  @test rs[5].value == collect(1:300)
  @test rs[6].value === nothing
  @test chip(2) isa K.ValueChip && chip(4) isa K.ValueChip && chip(5) isa K.ValueChip
  @test chip(1) === nothing && chip(3) === nothing && chip(6) === nothing
  # The chip is the same node on the next frames, so a card stays under it
  c = chip(2)
  frames(2)
  @test chip(2) === c
  shot("value-chips")
end

@testset "a click on a named tuple shows its fields in a card" begin
  caret = e.buf.caret
  click(chip(2))
  @test card_shows()
  # The tree opens as far as about VALUE_ROWS rows go: here all of it
  @test lines() == SHIP
  # The caret stays where it was
  @test e.buf.caret == caret
  # The card stays while the window draws
  frames(4)
  @test card_shows()
  shot("value-card")
end

@testset "a click on a row of the tree closes it or opens it" begin
  t = tree()
  bodies = findfirst(r -> r.key == "bodies", t.rows)
  click(t.lines[bodies])
  @test card_shows()
  @test lines() == [SHIP[1:4]; "bodies: (hull = (…), mast = (…))"; "crew: 3"]
  click(tree().lines[bodies])
  @test lines() == SHIP
  # ⌥ closes everything in it, and opens everything in it again
  click(tree().lines[1], Keys.opt)
  @test lines() == ["Ship: (mass = 212,940kg, volume = 165,070litre, area = 300m², … 2 more)"]
  click(tree().lines[1], Keys.opt)
  @test lines() == SHIP
  # A row that holds no more does nothing
  click(tree().lines[2])
  @test lines() == SHIP
end

@testset "the card follows the row's value" begin
  rewrite!(top + 1, "Crew = 4")
  @test card_shows()
  @test lines() == [SHIP[1:end-1]; "crew: 4"]
end

@testset "Escape closes the card" begin
  key(Keys.escape)
  @test !card_shows()
end

@testset "a new line for the row closes its card" begin
  click(chip(2))
  @test card_shows()
  rewrite!(top + 2, "Ship = (mass = 5kg, crew = crew)")
  # The chip is a new one, and the card under the old one closed
  @test !card_shows()
  click(chip(2))
  @test lines() == ["Ship: (2 fields)", "mass: 5kg", "crew: 4"]
  key(Keys.escape)
end

@testset "a long list shows its first items, then how many more there are" begin
  click(chip(5))
  @test card_shows()
  ls = lines()
  @test ls[1] == "Steps: [300 items]"
  @test ls[2] == "1: 1" && ls[201] == "200: 200"
  @test ls[end] == "… 100 more" && length(ls) == 202
  # A long tree scrolls, in a card that's no taller than VALUE_ROWS rows
  @test rect(tree()).height < (K.VALUE_ROWS + 1) * K.value_row_h(tree())
  shot("value-card-list")
  # A click on the page's text closes it
  click((60, 650))
  @test !card_shows()
end

@testset "a named tuple that fits still opens, and its string shows in quotes" begin
  click(chip(4))
  @test lines() == ["Small: (2 fields)", "a: 1", "b: \"two\""]
  key(Keys.escape)
end

@testset "a chip in the margin of a wide sheet opens its card too" begin
  path = joinpath(dir, "wide.md")
  write(path, "# Wide\n\n```sheet wide\nShip = (mass = 212940kg, volume = 165070litre, area = 300m^2, crew = 3, name = \"Container ship\")\n```\n\nThe end.\n")
  e2 = K.build_editor(path)
  e2.right = false   # the outline at the right of the page is not part of these tests
  w2 = Window(e2, size=(1800px, 900px))
  d = drive(w2, pressed=1)
  d.frames(4)
  # The results are in the margin at the right of the text
  @test K.item(e2, 4).content.right > 0px
  c = get(e2.nodes, (:value_chip, e2.buf.path, 4), nothing)
  @test c isa K.ValueChip
  d.at(c)
  @test hittest(w2) === c
  d.click(c)
  @test any(p -> p.key == K.VALUE_CARD, popups(w2))
  d.shot("value-card-wide")
end

@testset "the parts of a value" begin
  @test K.part_count(Hull(18, 4)) == 2 && K.tree_parts(Hull(18, 4)) == ["length" => 18, "width" => 4]
  @test K.one_piece(18) && K.one_piece("x") && K.one_piece(:x) && K.one_piece(nothing) && K.one_piece(Date(2026, 12, 20))
  @test K.part_count(Dict(:a => 1)) == 1 && K.tree_parts(Dict(:a => 1)) == [":a" => 1]
  @test K.tree_parts([1 2; 3 4])[2] == ("2, 1" => 3)
  @test K.value_peek((a = 1, b = (c = 2,)), 40) == "(a = 1, b = (…))"
  @test K.value_peek(collect(1:100), 20) == "[1, 2, 3, … 97 more]"
  @test !opens_card(1, "1") && opens_card((a = 1,), "(a = 1,)") && opens_card([1], repeat("1", 60)) && !opens_card((;), "NamedTuple()")
end
