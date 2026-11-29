# Tests for a name that the page no longer gives, in code/givers.jl and
# page/peek_cards.jl. When you delete the part of a page that gave a name its
# value, like a sum, a row of a sheet or a line of a `julia` block, the name
# goes from the page's module, and each sum and live block that uses it shows
# the error at once. Run them with
# `julia -O0 --project=. test/forget_names_test.jl`. They use windows that
# aren't on the screen.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl"...
@use "../blocks/sheet" units
@use "./drive" drive

const dir = mktempdir()
const page = joinpath(dir, "fleet.md")
const PAGE = """
# Fleet

X and one: !`x + 1`.

Each panel is !`area = 5` square metres, and two are !`twice = 2area`.

A sum over a unit's name: !`m = 3`. The wing spans !`span = 70m`.

```sheet
Wall length = 12m
Wall height = 2m
```

Walls: !`wall_height * 2`.

```julia
x = 5
y = 7
```

```ui
"live " * string(y)
```

The end.
"""
write(page, PAGE)

const e = K.build_editor(page)
const w = Window(e, size=(1000px, 1200px))
const (; frames) = drive(w)
# The `julia` block runs, as ⌘Return runs it, before the sums do
K.run_code(e, "x = 5\ny = 7")
K.run_code(e, "secret = 1")   # a name that no part of the page gives
frames()
const m = K.workspace(e)
said(code) = K.made(e, code, 1)[1]
failed(code) = K.made(e, code, 1)[2]
line(start) = findfirst(l -> startswith(l, start), e.buf.lines)
"Take `old` out of the line that starts with `start`"
cut!(start, old) = begin
  i = line(start)
  at = findfirst(old, e.buf.lines[i])
  K.edit!(e.buf, (i, at.start - 1), (i, at.stop), "")
  frames()
end
const live_key = (:live, page, "\"live \" * string(y)")

@testset "the page works before a change" begin
  @test said("x + 1") == "6" && said("twice = 2area") == "10" && said("span = 70m") == "210"
  @test said("wall_height * 2") == "4m"
  @test haskey(e.nodes, live_key)
end

@testset "a sum that gave a name goes" begin
  cut!("Each panel", "!`area = 5`")
  @test !isdefined(m, :area)
  @test failed("twice = 2area") && occursin("`area` not defined", said("twice = 2area"))
  # It comes back, and so does the value of the sum that uses it
  K.undo!(e.buf); frames()
  @test isdefined(m, :area) && said("twice = 2area") == "10"
end

@testset "a sum over a unit's name goes, and the unit is back" begin
  cut!("A sum over", "!`m = 3`")
  @test said("span = 70m") == "70m"
  @test m.m === units().m
  # The page can give the name a value of its own again
  K.undo!(e.buf); frames()
  @test said("span = 70m") == "210"
end

@testset "a row of a sheet goes" begin
  cut!("Wall height", "Wall height = 2m")
  @test !isdefined(m, :wall_height)
  @test failed("wall_height * 2")
  K.undo!(e.buf); frames()
  @test said("wall_height * 2") == "4m"
end

@testset "a line of a julia block goes" begin
  shown = e.nodes[live_key]
  cut!("y = 7", "y = 7")
  @test !isdefined(m, :y) && isdefined(m, :x)
  # The live block that uses it runs again, and shows the error
  @test e.nodes[live_key] !== shown
  @test any(p -> occursin("`y` not defined", p), K.problems)
  cut!("x = 5", "x = 5")
  # The sum over the block runs again too, though the change is under it
  @test !isdefined(m, :x) && failed("x + 1")
end

@testset "a sum that went wrong for want of a name runs again once it has one" begin
  # ⌘Return gives the name that the julia block gave before
  @test failed("x + 1")
  K.run_code(e, "x = 5")
  frames()
  @test said("x + 1") == "6"
  # With ⌘E, the sum that the caret is in shows its code, and it doesn't run while the caret is there
  e.plain = true
  K.focus(e)
  i = line("Each panel")
  at = findfirst("area = 5", e.buf.lines[i])
  e.buf.caret = e.buf.anchor = (i, at.start + 1)
  frames()
  @test K.raw_part(e.buf, i) !== nothing
  K.edit!(e.buf, (i, at.start - 1), (i, at.stop), "")
  frames()
  @test !isdefined(m, :area) && failed("twice = 2area")
  # Undo brings the sum back with the caret in it, so it doesn't run as its line is laid out. The sum
  # after it runs first and goes wrong. Then the sheet under them runs it, and the sum that went wrong follows.
  K.undo!(e.buf); frames(); frames()
  @test e.buf.lines[i] == split(PAGE, '\n')[i]
  @test K.raw_part(e.buf, i) !== nothing
  @test isdefined(m, :area) && said("twice = 2area") == "10"
  e.plain = false
end

@testset "a name that no part of the page gave stays" begin
  @test isdefined(m, :secret) && m.secret == 1
end

@testset "a window that opens the page after a part went" begin
  write(page, replace(PAGE, "Each panel is !`area = 5` square metres, and two are !`twice = 2area`." => "Two are !`twice = 2area`."))
  K.run_code(e, "area = 5")
  e2 = K.build_editor(page)
  w2 = Window(e2, size=(1000px, 1200px))
  drive(w2).frames()
  # The window before had the sum, so the name was the page's, and now it isn't
  @test K.workspace(e2) === m
  @test !isdefined(m, :area) && K.made(e2, "twice = 2area", 1)[2]
end
