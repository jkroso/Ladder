# Tests for a sum like !`1m in cm`, which Julia reads as in(1m, cm) and can't
# run (code/sum_functions.jl, "a value in another unit"). The sum runs as
# !`convert(cm, 1m)`, and the page's text changes to that. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/sum_convert_test.jl`.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

const dir = mktempdir()
const page = joinpath(dir, "circuit.md")
write(page, """
# Circuit

A 1 Ω resistor reads !`81mA * 1Ω in mV` for 81 mA, and a cable of !`run = 2.5km in m` drops !`3 in [1, 2, 3]`.

Wrong units stay wrong: !`1m in kg`.

The end.
""")

const e = K.build_editor(page)
const w = Window(e, size=(1000px, 700px))
const (; frames) = drive(w, pressed=1)
frames(4)
const m = K.page_module(e, page)

line(start) = e.buf.lines[findfirst(l -> startswith(l, start), e.buf.lines)]

@testset "the code of a sum with convert" begin
  @test K.with_convert(m, "81mA * 1Ω in mV") == "convert(mV, 81mA * 1Ω)"
  @test K.with_convert(m, "run = 2.5km in m") == "run = convert(m, 2.5km)"
  @test K.with_convert(m, "(150km / 2hr) in m/s") == "convert(m/s, 150km / 2hr)"
  @test K.with_convert(m, "sum(t for t in 1:3) * 1m in cm") == "convert(cm, sum(t for t in 1:3) * 1m)"
  @test K.with_convert(m, "2 * (1m in cm)") == "2 * (convert(cm, 1m))"
  # Only an `in` with a unit on its right changes
  @test K.with_convert(m, "3 in [1, 2, 3]") === nothing
  @test K.with_convert(m, "1m + 2m") === nothing
  @test K.with_convert(m, "1m in") === nothing
end

@testset "the page's text changes to convert" begin
  frames(4)
  @test occursin("!`convert(mV, 81mA * 1Ω)`", line("A 1 Ω"))
  @test occursin("!`run = convert(m, 2.5km)`", line("A 1 Ω"))
  # An `in` that Julia can run stays as it is
  @test occursin("!`3 in [1, 2, 3]`", line("A 1 Ω"))
  # The sums show their values
  @test K.made(e, "convert(mV, 81mA * 1Ω)", 1) == ("81mV", false)
  @test K.made(e, "run = convert(m, 2.5km)", 1) == ("2,500m", false)
  @test Base.invokelatest(getglobal, m, :run) == Base.invokelatest(m.eval, :(2500m))
  # A sum whose convert goes wrong too keeps its text, and the mark of what went wrong
  @test occursin("!`1m in kg`", line("Wrong units"))
  @test K.made(e, "1m in kg", 1)[2]
  # ⌘Z takes the change back
  @test !isempty(e.buf.undo)
end

@testset "a page that can't change yet waits" begin
  b = e.buf
  i = findfirst(l -> startswith(l, "The end"), b.lines)
  K.edit!(b, (i, 8), (i, 8), " !`5km in m`")
  # A frame gives the page the `fixed` of its file, so this calls what a frame calls, as a reply that the agent still writes has it
  K.converted_sum!("5km in m", "convert(m, 5km)")
  b.fixed = true
  K.convert_sums!(e)
  @test occursin("!`5km in m`", b.lines[i])
  b.fixed = false
  K.convert_sums!(e)
  @test occursin("!`convert(m, 5km)`", b.lines[i])
end

@testset "a sum with the caret in it waits until the caret leaves" begin
  b = e.buf
  i = findfirst(l -> startswith(l, "The end"), b.lines)
  K.edit!(b, (i, 8), (i, 8), " !`2m in cm`")
  b.caret = b.anchor = (i, 13)
  w.focus = e
  frames(4)
  @test occursin("!`2m in cm`", b.lines[i])
  b.caret = b.anchor = (i, 0)
  frames(4)
  @test occursin("!`convert(cm, 2m)`", b.lines[i])
  # The caret stays where it was
  @test b.caret == (i, 0)
end

@testset "a page that runs from the top down changes its text too" begin
  was = K.CALC_ASYNC[]
  K.CALC_ASYNC[] = true
  try
    path = joinpath(mktempdir(), "run.md")
    write(path, "# Run\n\nA lap of !`lap = 400m in km` takes !`lap / (5km/hr) in minute`.\n")
    ep = K.build_editor(path)
    wp = Window(ep, size=(1000px, 700px))
    (; frames) = drive(wp)
    @test K.page_runs(ep)
    t = time()
    while time() - t < 120 && (K.page_busy(ep) || occursin(" in ", ep.buf.lines[3]))
      frames(1)
      sleep(0.01)
    end
    @test ep.buf.lines[3] == "A lap of !`lap = convert(km, 400m)` takes !`convert(minute, lap / (5km/hr))`."
    shows(code) = (x = get(ep.nodes, (:inline, path, code, 1), nothing); x isa Tuple ? x[1] : x)
    @test shows("lap = convert(km, 400m)") == "0.4km"
    @test shows("convert(minute, lap / (5km/hr))") == "4.8minute"
  finally
    K.CALC_ASYNC[] = was
  end
end
