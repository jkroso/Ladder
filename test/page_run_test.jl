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

# A block that reads the page's values on its own, as a wire harness does: it gives `double`, twice what the page has
# for `long`. It looks only when it's asked for its names, as a block that's off the screen does.
@def mutable struct ReadsPage <: SemanticUI
  n::Int = 0
  first::Int = 0
  last::Int = 0
  lines::Vector{String} = String[]
  parts::Dict{Any,Any} = Dict{Any,Any}()
  long::Any = nothing
  version::UInt = UInt(1)
  asking::Bool = false    # it reads the page's values, which asks it for its names too
end

K.reread!(v::ReadsPage, lines) = (v.lines = String.(lines); v)
describe(v::ReadsPage) = Box(width(grow=K.grow), height(40px), K.label("reads", 13px))
K.BLOCKS["readspage"] = ReadsPage
K.block_names(::Type{ReadsPage}, e, lines, n::Int) = begin
  v = K.block_view(e, "readspage", n)
  if !v.asking
    v.asking = true
    long = try get(K.page_values(e; besides=("double",))[1], "long", nothing) finally v.asking = false end
    isequal(long, v.long) || (v.long = long; v.version += 1)
  end
  Tuple{String,String}[("double", string(2 * something(v.long, 0)))]
end
K.block_names_version(::Type{ReadsPage}, e, n::Int) = (v = get(e.nodes, (:block, "readspage", e.buf.path, n), nothing); v === nothing ? UInt(1) : v.version)

# Another one, which gives `triple`, and nothing at all until the page has a value for `long`
@def mutable struct ReadsMore <: SemanticUI
  n::Int = 0
  first::Int = 0
  last::Int = 0
  lines::Vector{String} = String[]
  parts::Dict{Any,Any} = Dict{Any,Any}()
  long::Any = nothing
  version::UInt = UInt(1)
  asking::Bool = false
end

K.reread!(v::ReadsMore, lines) = (v.lines = String.(lines); v)
describe(v::ReadsMore) = Box(width(grow=K.grow), height(40px), K.label("more", 13px))
K.BLOCKS["readsmore"] = ReadsMore
K.block_names(::Type{ReadsMore}, e, lines, n::Int) = begin
  v = K.block_view(e, "readsmore", n)
  if !v.asking
    v.asking = true
    long = try get(K.page_values(e; besides=("triple",))[1], "long", nothing) finally v.asking = false end
    isequal(long, v.long) || (v.long = long; v.version += 1)
  end
  v.long === nothing ? Tuple{String,String}[] : Tuple{String,String}[("triple", string(3 * v.long))]
end
K.block_names_version(::Type{ReadsMore}, e, n::Int) = (v = get(e.nodes, (:block, "readsmore", e.buf.path, n), nothing); v === nothing ? UInt(1) : v.version)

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
  @test shows(e, "s = 5") == "5"             # a step under it that doesn't use it shows its value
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

@testset "what uses a block that waits for a sum under it waits for the block too" begin
  READY[] = true
  TAKES[] = ["below"]
  path = page("held.md", """
  # Held

  Here !`area = 5`.

  ```slowgive
  ```

  ```sheet
  V = slow + area
  W = other + 1
  ```

  Then !`double = v * 2`, !`near = slow + area`, !`early = slow + other`, !`twin = slow + 1` and !`plain = area + 1`.

  Under !`area = 100`, !`other = 1`, !`twin = 3` and !`below = 7mm`.

  Last !`after = area + twin`.
  """)
  e = K.build_editor(path)
  w = Window(e, size=(1000px, 900px))
  (; frames) = drive(w)
  rows() = [(r.text, r.failed) for r in e.nodes[(:sheet_run, path, 1)][2]]
  @test settle(e, frames)
  @test [s.first for s in K.page_steps(e)] == [3, 13, 15, 15, 15, 15, 5, 8, 13, 13, 13, 13, 17]
  # Each has the names over it, and not those that a step under it gave before it ran
  @test rows()[1] == ("47", false)
  @test rows()[2][2]
  @test shows(e, "double = v * 2") == "94"
  @test shows(e, "near = slow + area") == "47"
  @test went_wrong(e, "early = slow + other")
  @test shows(e, "twin = slow + 1") == "43"
  @test shows(e, "plain = area + 1") == "6"
  # And the steps under them have the lowest value of each name
  @test shows(e, "after = area + twin") == "103"
  # A change over them all, and one under them
  reline!(e, 3, "Here !`area = 6`.")
  @test settle(e, frames)
  @test rows()[1] == ("48", false)
  @test shows(e, "double = v * 2") == "96"
  @test shows(e, "after = area + twin") == "103"
  reline!(e, 15, "Under !`area = 100`, !`other = 1`, !`twin = 3` and !`below = 8mm`.")
  @test settle(e, frames)
  @test isapprox(TOOK[]["below"], 0.008)
  @test shows(e, "near = slow + area") == "48"
  @test shows(e, "after = area + twin") == "103"
  TAKES[] = String[]
end

@testset "the order of the steps, when blocks take names from under them" begin
  R = parentmodule(K.page_steps)
  sum(line, code, name=nothing) = R.Step(:sum, line, line, code, 1, "", String[], name)
  block(line) = R.Step(:block, line, line + 1, "", 1, "slowgive", String[], nothing)
  order(steps, gives, takes) = R.run_order(steps, gives, Dict{Int,Set{String}}(k => Set(v) for (k, v) in takes))
  # Nothing under the block gives it a name
  @test order([sum(1, "a = 1", :a), block(2), sum(3, "x + 1")], [[:a], [:x], Symbol[]], [2 => ["a"]]) == [1, 2, 3]
  # What uses the block, and what uses that, wait with it. A Greek name counts too.
  @test order([block(1), sum(3, "σ = x + 1", :σ), sum(4, "σ * 2"), sum(5, "7"), sum(6, "a = 1", :a), sum(7, "8")],
              [[:x], [:σ], Symbol[], Symbol[], [:a], Symbol[]], [1 => ["a"]]) == [4, 5, 1, 2, 3, 6]
  # A sum that the block needs stays, though it uses the block
  @test order([block(1), sum(3, "b = x + 1", :b), sum(4, "a = b", :a), sum(5, "x")], [[:x], [:b], [:a], Symbol[]], [1 => ["a"]]) == [2, 3, 1, 4]
  # A `result` block's code waits for the block, and a block that only has the name in its lines doesn't
  other(line, lang) = R.Step(:block, line, line + 2, "", 1, lang, ["x + 1"], nothing)
  @test order([block(1), other(3, "slowgive"), other(6, "result"), sum(9, "a = 1", :a)], [[:x], [:y], [:z], [:a]], [1 => ["a"]]) == [2, 4, 1, 3]
  # Two blocks that each need the other: each step still runs once
  @test sort(order([block(1), block(3), sum(5, "a = y", :a), sum(6, "b = x", :b)], [[:x], [:y], [:a], [:b]], [1 => ["a"], 2 => ["b"]])) == 1:4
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
  W = 7
  ```

  Then !`below = w * 1mm`.
  """)
  e = K.build_editor(path)
  w = Window(e, size=(1000px, 500px))
  (; frames) = drive(w)
  @test settle(e, frames)
  "What the window shows for the sheet's first row"
  row() = (frames(1); K.block_layout(K.SheetBlock, e, "sheet", 6, 1)[2].results[1])
  # The block takes `below`, which uses a row of the sheet, so the sheet can't wait for the block and has no `slow`
  @test row().failed
  # With no `below`, the block runs in its place, over the sheet
  reline!(e, 11, "Then !`other = 7mm`.")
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

@testset "a block that reads a value from under it gives what it makes of the new value" begin
  text = """
  # Reads

  ```readspage
  ```

  ```sheet
  Long = 3
  Own = double + 1
  ```

  So !`own * 10`.
  """
  for background in (true, false)
    K.CALC_ASYNC[] = background
    e = K.build_editor(page("own.md", text))
    frames = background ? drive(Window(e, size=(1000px, 500px))).frames : nothing
    again() = background ? settle(e, frames) : K.settle_page!(e)
    @test again() && shows(e, "own * 10") == "70" && K.page_values(e)[1]["double"] == 6
    reline!(e, findfirst(==("Long = 3"), e.buf.lines), "Long = 5")
    @test again() && shows(e, "own * 10") == "110" && K.page_values(e)[1]["double"] == 10
    # It comes to rest: a frame more changes nothing
    runs = K.sums_run[]
    @test again() && K.sums_run[] == runs
  end
  K.CALC_ASYNC[] = true
end

@testset "two blocks in a row that read a value from under them" begin
  text = """
  # Two

  ```readspage
  ```

  ```readsmore
  ```

  ```sheet
  Long = 3
  ```
  """
  for background in (true, false)
    K.CALC_ASYNC[] = background
    e = K.build_editor(page("two.md", text))
    if background
      (; frames) = drive(Window(e, size=(1000px, 500px)))
      @test settle(e, frames)
    end
    # With no window, one look at the values works the page out
    values = K.page_values(e)[1]
    @test get(values, "double", nothing) == 6 && get(values, "triple", nothing) == 9 && !K.page_busy(e)
  end
  K.CALC_ASYNC[] = true
end

@testset "the window can read the page's values while slow code of the page runs" begin
  path = page("reads.md", """
  # Reads

  ```julia
  own = 4
  ```

  Slow: !`slow_one = (sleep(1.5); own)`.

  ```sheet
  Twice = own * 2
  ```
  """)
  e = K.build_editor(path)
  w = Window(e, size=(1000px, 500px))
  (; frames) = drive(w)
  K.run_code(e, "own = 4")
  frames(2)
  @test K.page_busy(e)
  sheet = findfirst(==("```sheet"), e.buf.lines)
  K.sheet_given(e, sheet); empty!(e.flows)   # Julia compiles it
  @test (@elapsed K.sheet_given(e, sheet)) < 0.5
  @test K.page_busy(e)
  @test settle(e, frames)
  @test shows(e, "slow_one = (sleep(1.5); own)") == "4"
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
  batch = run.batch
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

@testset "code that ends in a ! isn't the start of a sum, and the sum after it runs" begin
  path = joinpath(mktempdir(), "bang.md")
  write(path, """
  # Bang

  A block has `levels` and `level!`. Ladder shows it as it shows a `check` block.

  Call `check!` and `level!`, then !`a = 3` and `x`. Write \\!`gone` for the mark.

  | It | Is |
  |----|----|
  | `run!` | !`b = a * 2` |
  """)
  for behind in (false, true)
    K.CALC_ASYNC[] = behind
    e = K.build_editor(path)
    w = Window(e, size=(1000px, 700px))
    (; frames) = drive(w)
    empty!(K.problems)
    frames(2)
    @test settle(e, frames)
    @test [s.code for s in K.page_steps(e)] == ["a = 3", "b = a * 2"]
    @test K.made(e, "a = 3", 1) == ("3", false) && K.made(e, "b = a * 2", 1) == ("6", false)
    @test isempty(K.problems)
    close(w)
  end
  K.CALC_ASYNC[] = true
end

finally
  K.CALC_ASYNC[] = was_async
end
