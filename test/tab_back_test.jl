# Going back to a tab shows its page as it was, at once: the page keeps what its
# sums gave and how its lines were laid out while the window shows another page.
# A frame of the slide from one tab to the next paints only what moved.
# Run with `KIP_FROZEN=1 julia -t 4,1 -O0 --project=. test/tab_back_test.jl`.

@use Test: @test, @testset
@use "../main" => K
@use "../markdown" words words_in
@use "../code/page_run" page_run BACK_WAIT same_value sums_run
@use "../blocks/calc_async" CALC_GEN CALC_ASYNC calc_slot! calc_run!
@use "../blocks/view_block" embedded
@use "../editor_type" FlowStore turn_width! every_width
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl" px frame_stats scene
@use "github.com/jkroso/UI.jl/Interface/draw" frame
@use "github.com/jkroso/UI.jl/Interface/abstract" skipping
@use "github.com/jkroso/UI.jl/Interface/Semantic/ProgressBar" ProgressBar
@use "./drive" drive

const dir = realpath(mktempdir())
K.SETTINGS_FILE[] = joinpath(dir, "settings")
K.PLACE_FILE[] = joinpath(dir, "place")
CALC_ASYNC[] = true

page(name, text) = (path = joinpath(dir, name); write(path, text); path)
"A window that isn't on the screen, with the sidebar open and a tab for each of `paths`. The first one shows."
window(paths...; size=(1100px, 800px)) = begin
  e = K.build_editor(first(paths))
  w = Window(e, size=size)
  (; frames) = drive(w, slide=false)
  e.panel || K.toggle_panel!(e)
  while K.opened(e) != 1
    frames(1)
  end
  for p in (paths[2:end]..., first(paths))
    K.open!(e, p); rest(e, frames)
  end
  e, w, frames
end
"Draw frames until the page's run and the slide of the cutout are done"
rest(e, frames; limit=60) = begin
  t = time()
  while time() - t < limit
    frames(1)
    run = K.page_runs(e) ? page_run(e) : nothing
    (run !== nothing && (run.busy || run.back !== nothing)) || K.state_of(e, K.TabsState).cut_from !== nothing || return (frames(3); true)
    sleep(0.005)
  end
  false
end
"True when two pictures of the window are the same. A test that compares them itself writes out all their dots when they aren't."
alike(a, b) = a == b
"Each node that has a part of the window's picture"
nodes_in(ui, out=Any[]) = begin
  hasproperty(ui, :children) || return out
  ui.from.from === nothing || push!(out, ui.from.from)
  foreach(c -> nodes_in(c, out), ui.children)
  unique!(objectid, out)
end
"What the sum `code` of the page shows"
shows(e, code) = (x = get(e.nodes, (:inline, e.buf.path, code, 1), nothing); x isa Tuple ? x[1] : x)

@testset "a page has what its sums gave when you come back, and runs them again soon after" begin
  told = joinpath(dir, "told.txt")
  write(told, "7")
  a = page("sums.md", "# Sums\n\nFirst !`p = 2`, then !`q = p * 3`, and !`r = parse(Int, read($(repr(told)), String))`.\n\n```sheet\nS = q * 10\n```\n")
  b = page("other.md", "# Other\n\nIts !`x = 1`.\n")
  e, w, frames = window(a, b)
  run = page_run(e)
  @test shows(e, "q = p * 3") == "6" && shows(e, "r = parse(Int, read($(repr(told)), String))") == "7"

  # Nothing changed, so nothing shows that the sums ran again
  K.open!(e, b); rest(e, frames)
  K.open!(e, a)
  before = sums_run[]
  frames(1)
  @test page_run(e) === run && !K.page_busy(e)
  @test shows(e, "q = p * 3") == "6"
  @test run.back !== nothing
  sleep(BACK_WAIT)
  @test rest(e, frames)
  @test run.back === nothing && sums_run[] == before
  @test K.run_sheet(e, 1, [("S", "q * 10")])[2]

  # A file that a sum reads changed while another page showed
  K.open!(e, b); rest(e, frames)
  write(told, "8")
  K.open!(e, a)
  frames(1)
  @test shows(e, "r = parse(Int, read($(repr(told)), String))") == "7"
  sleep(BACK_WAIT)
  @test rest(e, frames)
  @test shows(e, "r = parse(Int, read($(repr(told)), String))") == "8" && sums_run[] > before

  # An edit just after you come back shows, and doesn't wait for the steps that run again
  K.open!(e, b); rest(e, frames)
  K.open!(e, a); frames(1)
  K.edit!(e.buf, (3, 0), (3, length(e.buf.lines[3])), "First !`p = 5`, then !`q = p * 3`."); K.touch!(e)
  @test rest(e, frames)
  @test shows(e, "q = p * 3") == "15"
  close(w)
end

@testset "a value is the same when a run gave its like" begin
  @test same_value(1.5, 1.5) && !same_value(1, 1.0) && same_value("a", "a") && same_value([1, 2], [1, 2])
  list = [1]
  @test !same_value(list, list)   # its code can have changed it in its place
  @test same_value(ProgressBar(value=0.4), ProgressBar(value=0.4)) && !same_value(ProgressBar(value=0.4), ProgressBar(value=0.5))
end

@testset "a page and a file of code have text of two widths, and each keeps its layout" begin
  md = page("long.md", "# Long\n\n" * join(["Line $i of a page that has *some* words in it, so that it takes more than one line of the window when it's laid out.\n" for i in 1:200], "\n"))
  jl = page("code.jl", join(["value_$i(x) = x + $i" for i in 1:400], "\n"))
  e, w, frames = window(md, jl)
  e.scroll.offset = 900px; frames(3)
  layout, gen = e.layout, e.flows.gen
  K.open!(e, jl); rest(e, frames)
  @test e.flows.gen != gen
  K.open!(e, md); frames(1)
  @test e.flows.gen == gen && e.layout === layout && e.scroll.offset == 900px
  frames(1)
  @test frame_stats(w).dirty_area < 0.5   # the first frame had all of the page

  # An edit to a page counts for each width that has its layout
  K.open!(e, jl); rest(e, frames)
  K.edit!(e.buffers[md], (1, 0), (1, 6), "# Short")
  K.open!(e, md); rest(e, frames)
  saved = copy(frame(w))
  empty!(e.flows)
  @test isempty(e.flows.parked)
  frames(2)
  same = alike(copy(frame(w)), saved)
  @test same
  close(w)
end

@testset "layouts for the last few widths are kept" begin
  f = FlowStore()
  f[:a] = 1
  first_gen = f.gen
  turn_width!(f, 10px, 20px)
  @test !haskey(f, :a) && f.gen != first_gen
  f[:a] = 2
  turn_width!(f, 20px, 10px)
  @test f[:a] == 1 && f.gen == first_gen
  delete!(f, :a)
  @test !any(d -> haskey(d, :a), every_width(f))
  foreach(i -> turn_width!(f, (10i)*px, (10i + 10)*px), 1:8)
  @test length(f.parked) == 3
  gens = [f.gen; [p.gen for p in f.parked]]
  empty!(f)
  @test isempty(f.parked) && !(f.gen in gens)
end

@testset "the cutout slides to another tab with only its own room painted, and leaves nothing behind" begin
  names = [page("tab$i.md", "# Tab $i\n\nWords.\n") for i in 1:9]
  e, w, frames = window(names...)
  rest(e, frames)
  s = K.state_of(e, K.TabsState)
  for to in (names[8], names[2], names[9], names[1])
    K.open!(e, to); frames(1)
    @test s.cut_from !== nothing
    areas = Float64[]
    while s.cut_from !== nothing
      frame(w)
      push!(areas, frame_stats(w).dirty_area)
      sleep(0.008)
    end
    @test length(areas) > 3 && maximum(areas[1:end-1]) < 0.12
    rest(e, frames)
    e.blink = time()   # the caret shows in both pictures
    slid = copy(frame(w))
    saved = skipping[]
    skipping[] = false
    empty!(e.flows)
    e.blink = time()
    same = alike(copy(frame(w)), slid)
    @test same
    skipping[] = saved
    frames(2)
  end
  close(w)
end

@testset "a diagram and a table aren't painted again in a still window, and know where they are after a scroll" begin
  write(joinpath(dir, "parts.csv"), "part,price\nbolt,1\nnut,2\n")
  md = page("parts.md", "# Parts\n\n```mermaid\ngraph TD\n  A[One] --> B[Two]\n```\n\n```view\nparts.csv\n```\n\n" * join(["Line $i.\n" for i in 1:80], "\n"))
  csv = joinpath(dir, "parts.csv")
  e, w, frames = window(md, csv)
  rest(e, frames)
  e.buf.reading = true; w.focus = nothing; frames(4)
  frames(1)
  @test frame_stats(w).dirty_area == 0
  m = only(v for v in nodes_in(scene(w)) if nameof(typeof(v)) === :Mermaid)
  place = m.place
  e.scroll.offset = 40px; frames(2)
  @test m.place[1] == place[1] && m.place[2] ≈ place[2] - 40
  K.open!(e, csv); rest(e, frames); w.focus = nothing; frames(4)
  @test frame_stats(w).dirty_area == 0
  close(w)
end

@testset "a calculation that finds the same again doesn't have the page measured" begin
  e, w, frames = window(page("calc.md", "# Calc\n"))
  slot = calc_slot!(e, (:a_test, 1))
  run!(key, value; options...) = begin
    calc_run!(slot, key, () -> value, e; fallback=() -> 0, options...)
    while calc_run!(slot, key, () -> value, e; fallback=() -> 0, options...)[2] == false
      sleep(0.002)
    end
    slot.done_val
  end
  @test run!(1, [1]) == [1]
  gen = CALC_GEN[]
  @test run!(2, [1]; same=isequal) == [1] && CALC_GEN[] == gen
  @test run!(3, [2]; same=isequal) == [2] && CALC_GEN[] == gen + 1
  @test run!(4, [2]) == [2] && CALC_GEN[] == gen + 2
  close(w)
end

@testset "a view of a file that isn't there looks for it, and shows it once it's there" begin
  md = page("later.md", "# Later\n\n```view\nlater.csv\n```\n")
  e, w, frames = window(md)
  rest(e, frames)
  v = e.nodes[(:block, "view", md, 1)]
  @test embedded(v) === nothing
  frames(3)
  seen = v.parts[:embed]
  @test embedded(v) === nothing && v.parts[:embed] === seen   # it isn't made again on each frame
  write(joinpath(dir, "later.csv"), "a,b\n1,2\n")
  @test (embedded(v); v.parts[:embed] !== seen)
  close(w)
end

@testset "two sums that give one name keep their own values while the page's sums run again" begin
  md = page("twice.md", "# Twice\n\nHere !`slow = (sleep(0.2); 1)`.\n\nHere !`pear = 4 + 5 + 0slow`.\n\nHere !`pear = 3 * 2 + 0slow`.\n")
  e, w, frames = window(md, page("away.md", "# Away\n"))
  rest(e, frames)
  @test K.page_values(e)[1]["pear"] == 6
  K.open!(e, joinpath(dir, "away.md")); frames(2)
  K.open!(e, md)
  seen, again, t = Set{Any}(), false, time()
  while time() < t + 20 && !(again && !page_run(e).busy)
    frames(1)
    again |= page_run(e).quiet
    push!(seen, K.page_values(e)[1]["pear"])
    sleep(0.005)
  end
  @test again && seen == Set([6])
  close(w)
end

@testset "words are counted as before" begin
  by_regex(text) = count(_ -> true, eachmatch(r"[\p{L}\p{N}][\p{L}\p{N}'’-]*", text))
  @test words(["One two", "three-four it's", "", "— 5 ½ été naïve’s x²"]) == by_regex("One two three-four it's — 5 ½ été naïve’s x²")
  letters = collect("ab1 -'’.é½中²_\t*")
  @test all(1:3000) do _
    s = String(rand(letters, rand(0:14)))
    words_in(s) == by_regex(s)
  end
  @test all(l -> words_in(l) == by_regex(l), readlines(joinpath(@__DIR__, "../pages/welcome.md")))
end

@testset "the pages of a window share the names that don't act on it" begin
  path(n) = joinpath(dir, "names$n.md")
  foreach(n -> write(path(n), "# Page $n\n"), 1:3)
  e = K.build_editor(path(1))
  usual(n) = Base.invokelatest(getglobal, K.page_module(e, path(n)), :Usual)
  value(m, n) = Base.invokelatest(getglobal, m, n)
  one, two = usual(1), usual(2)
  given = Base.invokelatest(names, one)
  @test given == Base.invokelatest(names, two) && length(given) > 400
  # A name that acts on the window acts on the one that shows the page, so each page has its own
  @test value(one, :page_theme!) !== value(two, :page_theme!)
  @test value(one, :kg) === value(two, :kg)
  # The code of one page can give a name a new meaning, and the next page doesn't have it
  a, b = K.page_module(e, path(1)), K.page_module(e, path(2))
  Core.eval(a, :(kg = 3))
  @test value(a, :kg) == 3 && value(b, :kg) === value(one, :kg)
  # A name that the window gets later, or with a new value, is in the pages that open after that
  window = K.sandbox(e)
  Core.eval(window, :(const late_name = 5))
  @test value(usual(3), :late_name) == 5
end
