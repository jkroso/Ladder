# Tests that a page's memory is free once its tab has closed: nothing in the
# window points at the page any more. See window/free_memory.jl. Run them with
# `julia -O0 --project=. test/free_memory_test.jl`. They use windows that
# aren't on the screen.

@use "../main" => K
@use Test: @test, @testset
@use "github.com/jkroso/UI.jl" frame has_image
@use "./drive" drive

const px = K.px
const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
K.PLACE_FILE[] = joinpath(dir, "place")

"A file called `name` with `text` in it"
file(name, text) = (path = joinpath(dir, name); write(path, text); path)
"A window that isn't on the screen, on a page that stays open"
window() = begin
  e = K.build_editor(file("home.md", "# Home\n\nThis page stays open.\n"))
  w = K.window!(e, size=(1000px, 800px))
  foreach(_ -> frame(w), 1:4)
  e, w
end
"What the window of `e` keeps for the page at `path`, each by the name of its kind, without keeping it here"
kept(e, path) = begin
  out = Pair{Symbol,WeakRef}[:text => WeakRef(e.buffers[path])]
  for (k, v) in e.nodes
    names(k, path) && ismutable(v) && push!(out, k[1] => WeakRef(v))
  end
  out
end
"True when the key `k` has the path `path` in it. The module of a page's code stays, since Julia can't give one back."
names(k, path) = K.names_path(k, path) && first(k) != :page_names
"The kinds of what's still in memory"
alive(refs) = unique(Symbol[k for (k, r) in refs if r.value !== nothing])
"Show the page at `path` in a tab, close it, and give what's still in memory of it"
closed(e, w, path; before=() -> nothing) = begin
  K.open!(e, path)
  foreach(_ -> frame(w), 1:8)
  before()
  refs = kept(e, path)
  # The page is looked for in a function of its own, so no value of it stays on the stack here
  Base.invokelatest(K.close_file!, e)
  foreach(_ -> frame(w), 1:4)
  GC.gc(true); GC.gc(true)
  refs
end

const PAGE = """
# Sums

```sheet
width = 4
area = width * 3
```

The area is !`area * 2`.

```chart
name,n
a,1
b,2
```

```columns
One

---

Two
```
"""

@testset "nothing of a page stays in memory once its tab closes: $name" for (name, text) in (
    "sums.md" => PAGE,
    "code.jl" => "# check: twice(2) == 4\ntwice(n) = 2n\n",
    "table.csv" => "name,n\n" * join(("item $i,$i" for i in 1:200), "\n"),
    "page.html" => "<h1>Plans</h1><p>Some words</p>")
  e, w = window()
  path = file(name, text)
  refs = closed(e, w, path)
  @test length(refs) > 1
  @test alive(refs) == []
  @test !any(k -> names(k, path), keys(e.nodes))
  @test !any(k -> K.names_path(k, path), keys(e.flows))
end

@testset "a page that closes from the list, while another shows, goes too" begin
  e, w = window()
  one, two = file("one.csv", "a,b\n1,2\n"), file("two.jl", "x = 1\n")
  K.open!(e, one); foreach(_ -> frame(w), 1:6)
  refs = kept(e, one)
  K.open!(e, two); foreach(_ -> frame(w), 1:6)
  K.close_tab!(e, one); foreach(_ -> frame(w), 1:4)
  GC.gc(true); GC.gc(true)
  @test alive(refs) == []
  @test e.buf.path == two
end

@testset "a page with changes keeps its text" begin
  e, w = window()
  path = file("changed.md", "# Changed\n")
  refs = closed(e, w, path; before=() -> K.edit!(e.buf, (1, 9), (1, 9), " by hand"))
  @test :text in alive(refs)
  @test e.buffers[path].lines[1] == "# Changed by hand"
end

@testset "the parts that show are drawn again after a page closes" begin
  e, w = window()
  first_frame = w.ui
  closed(e, w, file("gone.md", "# Gone\n"))
  @test e.buf.path == joinpath(dir, "home.md")
  @test w.ui === first_frame && !isempty(e.layout)
end

@testset "layouts of parts of another width go, and those of other pages stay" begin
  flows = K.FlowStore()
  flows[("a", 1, :pictures, "/p.md")] = 1
  flows[("a", 1, :pictures, "/q.md")] = 2
  wide = get!(() -> K.FlowStore(false), flows, (:wide, 900px))
  wide[(:opens, ("x", "/p.md"))] = 3
  wide[(:opens, ("x", "/q.md"))] = 4
  K.forget_layouts!(flows, "/p.md")
  @test collect(keys(wide)) == [(:opens, ("x", "/q.md"))]
  @test haskey(flows, ("a", 1, :pictures, "/q.md")) && !haskey(flows, ("a", 1, :pictures, "/p.md"))
end

@testset "the pictures of a page go with it, unless another page shows them" begin
  e, w = window()
  dot = read(joinpath(@__DIR__, "..", "app", "icon.png"))
  mine, both = joinpath(dir, "mine.png"), joinpath(dir, "both.png")
  foreach(p -> write(p, dot), (mine, both))
  a, b = file("a.md", "![]($(basename(mine)))\n\n![]($(basename(both)))\n"), file("b.md", "![]($(basename(both)))\n")
  K.open!(e, b); foreach(_ -> frame(w), 1:4)
  K.open!(e, a); foreach(_ -> frame(w), 1:4)
  @test has_image(mine) && has_image(both)
  K.close_file!(e); foreach(_ -> frame(w), 1:4)
  @test !has_image(mine)
  @test has_image(both)
end

@testset "a longer stop waits until nobody has used a window for longer" begin
  @test !K.time_to_free(0.9, 0.9, 0.02)                                  # another tab can close yet
  @test !K.time_to_free(5.0, 0.4, 0.02) && K.time_to_free(5.0, 0.5, 0.02)
  @test !K.time_to_free(60.0, 9.0, 1.0) && K.time_to_free(60.0, 10.0, 1.0)
  @test K.time_to_free(20.0, 0.0, 0.02) && !K.time_to_free(600.0, 0.0, 1.0)   # only a short stop comes while somebody works
end

Sys.islinux() && @testset "what the C library keeps goes back to Linux" begin
  # Many pieces that are too small to come from the system one by one. A few among them stay, or the library gives all of them back itself
  pieces = [Libc.malloc(60_000) for _ in 1:2000]
  foreach(p -> unsafe_store!(Ptr{UInt8}(p), 1), pieces)
  foreach(p -> ccall(:memset, Ptr{Cvoid}, (Ptr{Cvoid}, Cint, Csize_t), p, 1, 60_000), pieces)
  stay = pieces[[1:100:end; end]]
  foreach(Libc.free, setdiff(pieces, stay))
  @test K.give_back!() > 50_000_000
  foreach(Libc.free, stay)
end

@testset "the memory goes back a moment after the last of several tabs closes" begin
  @test K.give_back!() isa Int
  e, w = window()
  K.FREES[] = true
  try
    before = Base.gc_num().full_sweep
    for n in 1:3
      K.open!(e, file("many$n.md", "# Page $n\n")); frame(w)
      K.close_file!(e); frame(w)
    end
    @test K.FREEING[]
    @test Base.gc_num().full_sweep == before   # nothing stops the window as a tab closes
    @test timedwait(() -> !K.FREEING[], 90.0) == :ok   # a process that has run many tests stops for seconds
    @test Base.gc_num().full_sweep > before
  finally
    K.FREES[] = nothing
  end
end

@testset "idle memory reclamation waits for quiet, cooldown, and new allocations" begin
  quiet, every, alloc = K.IDLE_QUIET[], K.IDLE_EVERY[], K.IDLE_ALLOC[]
  try
    K.IDLE_QUIET[] = 15.0
    K.IDLE_EVERY[] = 45.0
    K.IDLE_ALLOC[] = 32 * 1024 * 1024
    @test !K.time_to_idle_free(60.0, 20.0, 0.05, 1_000_000)         # not enough allocated
    @test !K.time_to_idle_free(30.0, 20.0, 0.05, 64_000_000)        # too soon since last sweep
    @test !K.time_to_idle_free(60.0, 10.0, 0.05, 64_000_000)        # not quiet long enough
    @test !K.time_to_idle_free(60.0, 18.0, 2.0, 64_000_000)         # long pause waits 10x stop
    @test K.time_to_idle_free(60.0, 20.0, 2.0, 64_000_000)
    @test K.time_to_idle_free(45.0, 15.0, 0.05, 32 * 1024 * 1024)

    # End-to-end: watch_idle! triggers a full sweep when the window sits idle after allocating
    e, w = window()
    K.IDLE_QUIET[] = 0.2
    K.IDLE_EVERY[] = 0.2
    K.IDLE_ALLOC[] = 1_000_000
    K.FREES[] = true
    before = Base.gc_num().full_sweep
    K.watch_idle!()
    @test K.IDLE_WATCHING[]
    # Allocate > 1 MB of garbage so the idle watcher has work to collect
    _ = [Vector{UInt8}(undef, 256 * 1024) for _ in 1:8]
    @test timedwait(() -> Base.gc_num().full_sweep > before, 30.0) == :ok
  finally
    K.FREES[] = false
    timedwait(() -> !K.IDLE_WATCHING[], 5.0)
    K.IDLE_QUIET[], K.IDLE_EVERY[], K.IDLE_ALLOC[] = quiet, every, alloc
    K.FREES[] = nothing
  end
end
