# A page runs from the top down, in the background (code/page_run.jl): its sums,
# its sheets and the blocks that give it names are steps of one run, in the order
# of the page. A step that uses what a slow block gives waits for the block, and a
# change runs again only the steps from the first one that changed.
# Run with `KIP_FROZEN=1 julia -t 4,1 -O0 --project=. test/page_run_test.jl`.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl"...
@use "github.com/jkroso/Prospects.jl" @def
@use "./drive" drive

# A block that takes long to give the page its name, as a SolidCraft design does: it
# gives `slow` once READY is true. It takes the names that TAKES says from the page.
@def mutable struct SlowGive <: SemanticUI
  n::Int = 0
  first::Int = 0
  last::Int = 0
  lines::Vector{String} = String[]
  parts::Dict{Any,Any} = Dict{Any,Any}()
end

K.reread!(v::SlowGive, lines) = (v.lines = String.(lines); v)
describe(v::SlowGive) = Box(width(grow=K.grow), height(40px), K.label("slow", 13px))

const READY = Ref(false)
const TOOK = Ref{Any}(nothing)
const TAKES = Ref{Vector{String}}(String[])

K.BLOCKS["slowgive"] = SlowGive
K.block_names(::Type{SlowGive}, e, lines, n::Int) = READY[] ? Tuple{String,String}[("slow", "42")] : Tuple{String,String}[]
K.block_will_give(::Type{SlowGive}, e, n::Int) = ["slow"]
K.block_waits(::Type{SlowGive}, e, n::Int) = !READY[]
K.block_names_version(::Type{SlowGive}, e, n::Int) = READY[] ? UInt(1) : UInt(0)
K.block_takes(::Type{SlowGive}, e, n::Int) = TAKES[]
K.block_take!(::Type{SlowGive}, e, n::Int, values) = (TOOK[] = copy(values); nothing)

"What the `n`th sum `code` of the page of `e` shows: its text, or nothing while it has none"
shows(e, code, n=1) = (x = get(e.nodes, (:inline, e.buf.path, code, n), nothing); x isa Tuple ? x[1] : x)
made(e, code, n=1) = get(e.nodes, (:inline, e.buf.path, code, n), nothing)
went_wrong(e, code, n=1) = (x = made(e, code, n); x isa Tuple && x[2])

"Draw frames until the page's run is done, or for `limit` seconds"
settle(e, frames; limit=180) = begin
  t = time()
  while time() - t < limit
    frames(1)
    K.page_busy(e) || return true
    sleep(0.01)
  end
  false
end

"Put `text` in place of line `i` of the page of `e`"
reline!(e, i, text) = (K.edit!(e.buf, (i, 0), (i, length(e.buf.lines[i])), text); K.touch!(e))

page(name, text) = (dir = mktempdir(); path = joinpath(dir, name); write(path, text); path)

const was_async = K.CALC_ASYNC[]
K.CALC_ASYNC[] = true
try

@testset "the sums and a sheet run from the top down, in the background" begin
  path = page("linear.md", """
  # Run

  Once !`ta = time_ns()`.

  First !`a = 2`, then !`b = a * 3`, and !`c = b + 1`.

  ```sheet
  D = c * 10
  ```

  Then !`d + 1`.
  """)
  e = K.build_editor(path)
  w = Window(e, size=(1000px, 700px))
  (; frames) = drive(w)
  @test K.page_runs(e)
  @test settle(e, frames)
  @test shows(e, "a = 2") == "2"
  @test shows(e, "b = a * 3") == "6"
  @test shows(e, "c = b + 1") == "7"
  @test shows(e, "d + 1") == "71"
  @test K.run_sheet(e, 1, [("D", "c * 10")]) !== nothing

  # A change runs again only the steps from the first one that changed: the time that the first sum gave stays
  ta = shows(e, "ta = time_ns()")
  reline!(e, 5, "First !`a = 2`, then !`b = a * 3`, and !`c = b + 2`.")
  @test settle(e, frames)
  @test shows(e, "ta = time_ns()") == ta
  @test shows(e, "c = b + 2") == "8"
  @test shows(e, "d + 1") == "81"
  @test !went_wrong(e, "d + 1")
end

@testset "a sum can't use a name that a sum under it gives" begin
  path = page("order.md", """
  # Order

  Here !`y = z + 1`, and under it !`z = 2`.
  """)
  e = K.build_editor(path)
  w = Window(e, size=(1000px, 500px))
  (; frames) = drive(w)
  @test settle(e, frames)
  @test went_wrong(e, "y = z + 1")
  @test shows(e, "z = 2") == "2"
  reline!(e, 3, "Here !`y = z + 1`, and under it !`z = 3`.")
  @test settle(e, frames)
  @test went_wrong(e, "y = z + 1")   # z's value from the run before went before z ran again
end

@testset "a sum that uses what a slow block gives waits for it, and shows no error" begin
  READY[] = false
  TAKES[] = String[]
  path = page("slow.md", """
  # Slow

  Before !`p = 1`.

  ```slowgive
  ```

  After !`q = p + 1` and !`r = slow + 1`, then !`s = 5`.
  """)
  e = K.build_editor(path)
  w = Window(e, size=(1000px, 600px))
  (; frames) = drive(w)
  t = time()
  while time() - t < 1
    frames(1)
    sleep(0.01)
  end
  @test K.page_busy(e)
  @test shows(e, "p = 1") == "1"
  @test shows(e, "q = p + 1") == "2"         # it doesn't use `slow`, so it doesn't wait
  @test made(e, "r = slow + 1") === nothing  # it waits, with no error
  @test made(e, "s = 5") === nothing         # and so does each step under it
  @test K.run_shown(e, "r = slow + 1", 1)[2] # it's grey
  READY[] = true
  @test settle(e, frames)
  @test shows(e, "r = slow + 1") == "43"
  @test shows(e, "s = 5") == "5"
  @test !K.run_shown(e, "r = slow + 1", 1)[2]
end

@testset "a block that takes a name from a sum under it runs after that sum" begin
  READY[] = true
  TAKES[] = ["below"]
  TOOK[] = nothing
  path = page("takes.md", """
  # Takes

  ```slowgive
  ```

  Then !`below = 7mm`, and !`slow * 2`.
  """)
  e = K.build_editor(path)
  w = Window(e, size=(1000px, 500px))
  (; frames) = drive(w)
  @test settle(e, frames)
  steps = K.page_steps(e)
  @test [s.kind for s in steps] == [:sum, :block, :sum]
  @test TOOK[] isa AbstractDict && isapprox(TOOK[]["below"], 0.007)
  @test shows(e, "slow * 2") == "84"
  TAKES[] = String[]
end

@testset "code that ⌘Return ran makes the steps under it run again" begin
  path = page("below.md", """
  # Below

  ```julia
  w = 3
  ```

  Then !`t = w * time_ns()`.
  """)
  e = K.build_editor(path)
  w = Window(e, size=(1000px, 500px))
  (; frames) = drive(w)
  @test settle(e, frames)
  @test went_wrong(e, "t = w * time_ns()")   # the code hasn't run, so there's no `w`
  "Run the code on line 4 as ⌘Return does, and wait for the sum under it to run again"
  run_code() = begin
    was = made(e, "t = w * time_ns()")
    K.outcome!(e, 4:4)
    t = time()
    while time() - t < 60 && made(e, "t = w * time_ns()") === was
      frames(1)
      sleep(0.01)
    end
    settle(e, frames)
  end
  @test run_code()
  @test !went_wrong(e, "t = w * time_ns()")
  was = made(e, "t = w * time_ns()")
  @test run_code()
  @test made(e, "t = w * time_ns()") !== was
  @test !went_wrong(e, "t = w * time_ns()")
end

@testset "a sheet shows what the run gives it again, while its lines and the names over it stay the same" begin
  READY[] = true
  TAKES[] = ["below"]
  path = page("moved.md", """
  # Moved

  ```slowgive
  ```

  ```sheet
  V = slow + 1
  ```

  Then !`below = 7mm`.
  """)
  e = K.build_editor(path)
  w = Window(e, size=(1000px, 500px))
  (; frames) = drive(w)
  @test settle(e, frames)
  "What the window shows for the sheet's row"
  row() = (frames(1); K.block_layout(K.SheetBlock, e, "sheet", 6, 1)[2].results[1])
  # The block takes `below`, so it runs after that sum, and the sheet over it has no `slow`
  @test row().failed
  # With no `below`, the block runs in its place, over the sheet
  reline!(e, 10, "Then !`other = 7mm`.")
  @test settle(e, frames)
  @test !row().failed
  @test row().text == "43"
  TAKES[] = String[]
end

@testset "a sheet can use the names that the page's `julia` code made, once ⌘Return ran it" begin
  path = page("code.md", """
  # Code

  ```julia
  w = 3
  twice(x) = 2x
  ```

  ```sheet
  V = twice(w) + 1
  ```
  """)
  e = K.build_editor(path)
  win = Window(e, size=(1000px, 500px))
  (; frames) = drive(win)
  @test settle(e, frames)
  "What the window shows for the sheet's row"
  row() = (frames(1); K.block_layout(K.SheetBlock, e, "sheet", 8, 1)[2].results[1])
  @test row().failed   # the code hasn't run, so there's no `w`
  was = get(e.nodes, (:sheet_run, e.buf.path, 1), nothing)
  K.outcome!(e, 4:5)
  t = time()
  while time() - t < 60 && get(e.nodes, (:sheet_run, e.buf.path, 1), nothing) === was
    frames(1)
    sleep(0.01)
  end
  @test settle(e, frames)
  @test row().text == "7"
  # What the page's values say, as a chart or a check reads them, has the names too. It's worked out in the background.
  value(name) = begin
    t = time()
    while time() - t < 60
      v = get(K.page_values(e)[1], name, nothing)
      v === nothing || return v
      frames(1)
      sleep(0.01)
    end
  end
  @test value("v") == 7
end

@testset "a name whose sum went goes from the module, and the sum that used it shows its error" begin
  path = page("gone.md", """
  # Gone

  Here !`k = 4`.

  Then !`k + 1`.
  """)
  e = K.build_editor(path)
  w = Window(e, size=(1000px, 500px))
  (; frames) = drive(w)
  @test settle(e, frames)
  @test shows(e, "k + 1") == "5"
  reline!(e, 3, "Here no more.")
  @test settle(e, frames)
  @test went_wrong(e, "k + 1")
end

@testset "a sum under a sheet follows the sheet after the window showed another file and came back" begin
  # The run starts afresh when the page shows again, and a sheet's names were kept in the page's module as the
  # names of its `julia` code are, so the sum read the value from before for good while the sheet showed the new one
  path = page("back.md", """
  # Back

  ```sheet
  Price = 3
  Total = price * 2
  ```

  It costs !`total` in all.
  """)
  other = page("other.md", "# Other\n\nWords.\n")
  e = K.build_editor(path)
  w = Window(e, size=(1000px, 500px))
  (; frames) = drive(w)
  @test settle(e, frames)
  @test shows(e, "total") == "6"
  K.open!(e, other); frames(3)
  K.open!(e, path)
  @test settle(e, frames)
  @test shows(e, "total") == "6"
  reline!(e, 4, "Price = 5")
  @test settle(e, frames)
  @test shows(e, "total") == "10"
end

@testset "a sheet running in the background keeps its own page path when another tab shows" begin
  dir = mktempdir()
  other_dir = mktempdir()
  started = joinpath(dir, "started")
  go = joinpath(dir, "go")
  write(joinpath(dir, "helper.jl"), "double(x) = 2x\n")
  path = joinpath(dir, "switch.md")
  write(path, """
  # Switch

  Gate !`begin touch($(repr(started))); while !isfile($(repr(go))); sleep(0.005); end; 1 end`.

  ```sheet
  Base = 21
  Output = @use("./helper.jl").double(base)
  ```
  """)
  e = K.build_editor(path)
  w = Window(e, size=(1000px, 500px))
  (; frames) = drive(w)
  t = time()
  while !isfile(started) && time() - t < 30
    frames(1)
    sleep(0.005)
  end
  @test isfile(started)
  run = e.states[K.PageRun]
  batch = run.batches[1]
  # Switching to a folder skips page_tick! (view != :markdown), so the batch keeps running in the background
  K.open!(e, other_dir); frames(2)
  @test e.buf.path == other_dir && !K.page_runs(e)
  touch(go)
  wait(batch.task)
  K.open!(e, path)
  @test settle(e, frames)
  got = K.run_sheet(e, 1, [("Base", "21"), ("Output", "@use(\"./helper.jl\").double(base)")])
  @test got !== nothing
  @test !got[1][2].failed
  @test got[1][2].text == "42"
end

finally
  K.CALC_ASYNC[] = was_async
end
