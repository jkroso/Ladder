# Tests that the pills in a sheet's expressions, which are the names of other
# rows, are level with the brackets and signs beside them on every line. See
# `sheetseg` in blocks/sheet_view.jl. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/sheet_pills_test.jl`. They use a
# window that isn't on the screen. Set `LADDER_SHOTS` to a folder, and they
# save a picture of it there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")

# A row's height isn't a whole number of pixels, so twenty rows start at many different fractions of one
const ROWS = ["Row $n = max(2 * (thickness / 2 + cover), cover)" for n in 1:20]
const page = joinpath(dir, "page.md")
write(page, "# Section\n\n```sheet\nThickness = 60mm\nCover = 20mm\n$(join(ROWS, '\n'))\n```\n")

const e = K.build_editor(page)
const w = Window(e, size=(1200px, 900px))
const (; frames, shot) = drive(w)
frames()

"`r` and each part of the laid out window that's in it"
flat(r, out=[]) = (push!(out, r); r isa K.ConcreteText || foreach(c -> flat(c, out), r.children); out)

"""
How far the words of each line of the sheet's expressions are from level with
each other, in px. A line's words are those in its pills and those beside them.
"""
unlevel() = begin
  sheet = rect(only(c for c in K.node!(K.Document, e, :document).children if c isa K.SheetBlock))
  lines = filter(r -> r isa K.ConcreteRect && r.from isa Row && length(r.children) > 3, flat(sheet))
  map(lines) do line
    at = [K.num(r.top + r.height / 2) for r in flat(line) if r isa K.ConcreteText]
    maximum(at) - minimum(at)
  end
end

@testset "a pill is level with the brackets beside it, at a text size of $size px" for size in 14:21
  K.zoom!(e, K.zoom_for(size))
  frames()
  size == 17 && shot("sheet pills")
  off = unlevel()
  @test length(off) == length(ROWS)
  @test maximum(off, init=0.0) < 0.01
end
