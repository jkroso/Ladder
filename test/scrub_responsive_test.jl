# Regression tests for responsive variable scrubbing when downstream side effects
# are slow or heavy (multiple sheets, checks, CAD/extension blocks, or slow sums).
# Run with `KIP_FROZEN=1 julia -O0 --project=. test/scrub_responsive_test.jl`.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse
@use "github.com/jkroso/UI.jl"...
@use "github.com/jkroso/Prospects.jl" @def
@use GeometryBasics: Vec2
@use "./drive" drive

# A mock downstream extension block (like Beam.lad / FEA.lad) that reads page_values
# and takes noticeable time whenever its bound input changes.
@def mutable struct SlowScrubExt <: SemanticUI
  n::Int = 0
  first::Int = 0
  last::Int = 0
  lines::Vector{String} = String[]
  parts::Dict{Any,Any} = Dict{Any,Any}()
  last_input::Any = nothing
  solves::Int = 0
  ver::UInt = UInt(0)
end

K.reread!(v::SlowScrubExt, lines) = (v.lines = String.(lines); v)

const EXT_DELAY_S = Ref(0.03)

solve_ext!(v::SlowScrubExt, e) = begin
  vals = K.page_values(e)[1]
  dp = get(vals, "design_pressure", nothing)
  sp = get(vals, "span", nothing)
  key = (dp, sp)
  if v.last_input != key
    v.last_input = key
    v.solves += 1
    EXT_DELAY_S[] > 0 && sleep(EXT_DELAY_S[])
    v.ver += UInt(1)
  end
  v
end

describe(v::SlowScrubExt) = begin
  solve_ext!(v, K.editor(v))
  Box(width(grow=K.grow), height(120px), K.label("SlowScrubExt solves=$(v.solves)", 13px))
end

K.block_tick!(v::SlowScrubExt) = (solve_ext!(v, K.editor(v)); v)
K.block_names_version(::Type{SlowScrubExt}, e, n::Int) = begin
  v = get(e.nodes, (:block, "slowscrubext", e.buf.path, n), nothing)
  v isa SlowScrubExt ? v.ver : UInt(0)
end
K.block_names(::Type{SlowScrubExt}, e, lines, n::Int) = begin
  v = get(e.nodes, (:block, "slowscrubext", e.buf.path, n), nothing)
  v isa SlowScrubExt ? Tuple{String,String}[("ext_$n", string(v.solves))] : Tuple{String,String}[]
end

K.BLOCKS["slowscrubext"] = SlowScrubExt

try
  dir = mktempdir()
  page = joinpath(dir, "sleepers.md")
  write(page, """
  # Sleepers

  Each sleeper is !`length = 1850mm` long, !`height = 200mm` high, and !`thickness = 60mm` thick.

  ```sheet
  Wall height = 1.4m
  Soil unit weight = 20kN/m^3
  Ka = 0.3
  Surcharge = 5kN/m^2
  Load factor = 1.5
  Bottom depth = convert(m, wall height - height / 2)
  Service pressure = convert(kPa, ka * (soil unit weight * bottom depth + surcharge))
  Design pressure = load factor * service pressure
  ```

  ```sheet
  Span = length - 100mm
  Double span = 2 * span
  ```

  ```slowscrubext
  study: primary
  ```

  ```check
  span > 0.5m
  design_pressure > 0kPa
  ```
  """)

  e = K.build_editor(page)
  w = Window(e, size=(1100px, 900px))
  (; frames, at, press, release) = drive(w, pressed=1)
  frames(3)

  prose = findfirst(l -> startswith(l, "Each sleeper"), e.buf.lines)
  ext_view() = e.nodes[(:block, "slowscrubext", page, 1)]
  sum_segs() = [seg for vl in K.item(e, prose).content.lines for seg in vl.segs if seg.atomic && seg.node === nothing]
  sum_at(k) = begin
    it = K.item(e, prose)
    found = [(seg, vl) for vl in it.content.lines for seg in vl.segs if seg.atomic && seg.node === nothing]
    seg, vl = found[k]
    (K.num(e.origin[1] + seg.x + seg.w / 2), K.num(e.origin[2] + it.top + it.content.above + vl.top + vl.high / 2))
  end
  sheet1_line = findfirst(==("```sheet"), e.buf.lines)
  sheet1() = K.item(e, sheet1_line + 1).content
  chip_at(r) = begin
    s = sheet1()
    it = K.item(e, sheet1_line + 1)
    wide = K.chip_w(K.Face(K.SHEET_FONT, K.SHEET_WEIGHT, s.size, K.colours.ink, false), s.results[r])
    (K.num(e.origin[1] + e.width - K.SHEET_X - wide / 2), K.num(e.origin[2] + it.top + K.row_top(s, r) + s.heights[r] / 2))
  end

  # Julia compiles what a change of a number runs, so the first drag isn't timed as a slow page: see `SCRUB_STALL`
  K.edit!(e.buf, (prose, 0), (prose, length(e.buf.lines[prose])), replace(e.buf.lines[prose], "1850mm" => "1851mm")); frames(2)
  K.undo!(e.buf); frames(2)

  @testset "scrubbing inline variable stays responsive while deferring slow downstream" begin
    before_solves = ext_view().solves
    start = sum_at(1)
    press(start)
    @test K.scrubbing(e)
    for k in 1:6
      at(start .+ (k * 5, 0))
    end
    # The displayed number updates live under the cursor during drag
    @test sum_segs()[1].text == "1,856mm"
    # Slow downstream extension was NOT synchronously re-solved on every intermediate drag step
    @test ext_view().solves == before_solves
    # Releasing commits the edit and updates all downstream blocks
    release()
    @test !K.scrubbing(e)
    @test occursin("!`length = 1856mm`", e.buf.lines[prose])
    @test ext_view().solves == before_solves + 1
    # One undo restores the original value
    K.undo!(e.buf); frames(2)
    @test occursin("!`length = 1850mm`", e.buf.lines[prose])
  end

  @testset "scrubbing sheet row updates row preview immediately and defers slow downstream" begin
    before_solves = ext_view().solves
    chip = chip_at(1)
    press(chip)
    for k in 1:4
      at(chip .+ (k * 5, 0))
    end
    # Sheet row chip updates immediately while dragging
    @test sheet1().results[1].text == "1.8m"
    # Slow downstream extension did NOT stall intermediate drag steps
    @test ext_view().solves == before_solves
    # Release commits and triggers downstream update once
    release()
    @test e.buf.lines[sheet1_line + 1] == "Wall height = 1.8m"
    @test ext_view().solves == before_solves + 1
    K.undo!(e.buf); frames(2)
    @test e.buf.lines[sheet1_line + 1] == "Wall height = 1.4m"
  end

  @testset "pausing mid-drag flushes downstream after settle window" begin
    before_solves = ext_view().solves
    start = sum_at(1)
    press(start)
    at(start .+ (15, 0))
    @test sum_segs()[1].text == "1,853mm"
    @test ext_view().solves == before_solves
    sleep(K.SCRUB_SETTLE + 0.08)
    frames(2)
    @test occursin("!`length = 1853mm`", e.buf.lines[prose])
    @test ext_view().solves == before_solves + 1
    release()
    K.undo!(e.buf); frames(2)
    @test occursin("!`length = 1850mm`", e.buf.lines[prose])
  end

  close(w)

  # Adaptive budget test: a page with NO heavy blocks, only a slow inline sum (> SCRUB_BUDGET)
  slow_page = joinpath(dir, "slow_sum.md")
  write(slow_page, """
  # Slow sum

  Count is !`n = 10` and slow work is !`out = (sleep(0.035); n * 2)`.
  """)
  e2 = K.build_editor(slow_page)
  w2 = Window(e2, size=(900px, 600px))
  d2 = drive(w2, pressed=1)
  d2.frames(2)

  @testset "adaptive deferral activates when a downstream frame exceeds budget" begin
    line_i = findfirst(l -> startswith(l, "Count is"), e2.buf.lines)
    it = K.item(e2, line_i)
    seg, vl = first((seg, vl) for vl in it.content.lines for seg in vl.segs if seg.atomic && seg.node === nothing)
    p0 = (K.num(e2.origin[1] + seg.x + seg.w / 2), K.num(e2.origin[2] + it.top + it.content.above + vl.top + vl.high / 2))
    d2.press(p0)
    # Two consecutive slow steps (> SCRUB_BUDGET) switch this drag to deferred preview
    d2.at(p0 .+ (5, 0))
    d2.at(p0 .+ (10, 0))
    t0 = time_ns()
    for k in 3:7
      d2.at(p0 .+ (k * 5, 0))
    end
    dt_ms = (time_ns() - t0) / 1e6
    # 5 steps with 35ms sleep each would take >= 175ms if not deferred
    @test dt_ms < 80.0
    d2.release()
    expected = 10 + K.scrub_steps(35)
    @test occursin("!`n = $expected`", e2.buf.lines[line_i])
    @test K.made(e2, "out = (sleep(0.035); n * 2)", 1)[1] == string(expected * 2)
  end

  close(w2)
finally
  delete!(K.BLOCKS, "slowscrubext")
end
