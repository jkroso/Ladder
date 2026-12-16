# A costly block, like a board that tscircuit compiles, sleeps behind a picture
# of itself when its page opens again: see blocks/sleep.jl. It gives the page
# the names and the tables that it gave last, and starts only when it's
# clicked, or when a file that it shows changes.
# Run with `KIP_FROZEN=1 julia -t 4,1 -O0 --project=. test/sleeping_blocks_test.jl`.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/URI.jl/FS" => FS
@use "github.com/jkroso/UI.jl" px SemanticUI describe rect Box width height background
@use Colors: RGBA
@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/MiniFB.jl" Window
@use "./drive" drive

# A file whose view takes long to start, as a board does while its compiler makes it
const SlowFile = FS.File{:slowthing}
const STARTS = Ref(0)     # how many times a view of the file was made
const READY = Ref(false)  # the view is done

@def mutable struct SlowEmbed <: SemanticUI
  path::String = ""
  turn::Float64 = 0.0     # how it's seen, as a model's camera is
end
describe(d::SlowEmbed) = Box(width(grow=K.grow), height(120px), background(RGBA(0.2, 0.5, 0.3, 1.0)), K.label("a slow thing", 12px))
K.has_file_view(::SlowFile) = true
K.file_embed(v, o::SlowFile) = (STARTS[] += 1; SlowEmbed(path=string(o.path)))
K.embed_names(d::SlowEmbed, stem) = READY[] ? [(stem, "(qty = [3, 4],)")] : Tuple{String,String}[]
K.embed_names_version(d::SlowEmbed) = READY[] ? UInt(2) : UInt(1)
K.embed_waits(d::SlowEmbed) = !READY[]
K.embed_will_give(d::SlowEmbed, stem) = [stem]
K.embed_tables(d::SlowEmbed) = READY[] ? [("parts", [["part", "qty"], ["R1", "3"], ["R2", "4"]])] : Tuple{String,Vector{Vector{String}}}[]
K.embed_costly(::SlowEmbed) = true
K.embed_state(d::SlowEmbed) = Dict("turn" => d.turn)
K.embed_state!(d::SlowEmbed, state) = (d.turn = Float64(state["turn"]); true)

"Draw frames until the page's run is done and `done()` is true, or for `limit` seconds"
settle(e, frames; limit=60, done=() -> true) = begin
  t = time()
  while time() - t < limit
    frames(1)
    !K.page_busy(e) && done() && return true
    sleep(0.01)
  end
  false
end

"The words that the rectangles under `r` draw"
words(r, out=String[]) = (r isa K.ConcreteText ? push!(out, r.from.content) : hasproperty(r, :children) && foreach(c -> words(c, out), r.children); out)

"Each rectangle under `r`, and `r`"
flat(r, out=Any[]) = (push!(out, r); hasproperty(r, :children) && foreach(c -> flat(c, out), r.children); out)

const Sleep = parentmodule(K.sleeper)

"The part of the page of `e` that shows `node`, or nothing"
part_of(e, node) = (k = findfirst(it -> it.content isa K.Live && it.content.node === node, e.layout); k === nothing ? nothing : e.layout[k])

"What the sum `code` of the page of `e` shows, or nothing while it has nothing"
shows(e, code) = (x = get(e.nodes, (:inline, e.buf.path, code, 1), nothing); x isa Tuple ? x[1] : x)

const dir = mktempdir()
K.SLEEP_FOLDER[] = joinpath(dir, "cache")
const thing = joinpath(dir, "thing.slowthing")
write(thing, "a slow thing\n")
const page = joinpath(dir, "cost.md")
write(page, "# Cost\n\n```view\nthing.slowthing\n```\n\nSo !`total = sum(thing.qty)`.\n")

"Open the page in a window of its own"
open_page() = begin
  e = K.build_editor(page)
  w = Window(e, size=(900px, 700px))
  (e, drive(w, latest=true))
end

const was_async = K.CALC_ASYNC[]
K.CALC_ASYNC[] = true
try

@testset "a costly block keeps a picture of itself once it's ready and still" begin
  READY[] = true
  e, d = open_page()
  @test settle(e, d.frames)
  @test shows(e, "total = sum(thing.qty)") == "7"
  @test STARTS[] == 1
  file = K.note_path(page, "view", 1, K.picture_look(e))
  # It waits a moment after the block is ready, then the next frame takes the picture, and a task writes it
  @test settle(e, d.frames, limit=20, done=() -> isfile(file))
  note = K.read_note(file)
  @test note !== nothing
  @test isfile(note.picture)
  @test ("thing", "(qty = [3, 4],)") in note.names
  @test note.lines == ["thing.slowthing"]
  @test any(f -> f[1] == thing, note.files)
  @test length(note.tables) == 1 && note.tables[1].rows[2] == ["R1", "3"]
  @test note.wide > 0 && note.high > 100
end

@testset "the page opens again with the picture, and the block doesn't start" begin
  READY[] = false
  before = STARTS[]
  e, d = open_page()
  @test settle(e, d.frames)
  @test STARTS[] == before
  s = K.sleeper(e, "view", 1)
  @test s isa K.Sleeper && s.wake == :none
  @test rect(s.view) !== nothing
  @test !haskey(e.nodes, (:block, "view", page, 1))
  # Selected, it's a card with a shadow, as the blocks that sleep are when they're awake
  @test part_of(e, s.view) !== nothing
  @test Base.invokelatest(K.pick_look, s.view, 200.0) == :shadow
  @test !("Loading" in words(rect(s.view)))
  # The sum has what the block gave last time
  @test shows(e, "total = sum(thing.qty)") == "7"
  # And so has a table that reads the block's
  @test any(t -> t.rows == [["part", "qty"], ["R1", "3"], ["R2", "4"]], K.page_tables(e))

  @testset "a click wakes it, and its picture stays until it's ready" begin
    d.click(s.view)
    settle(e, d.frames, limit=2)
    @test STARTS[] == before + 1
    @test s.wake == :click
    @test K.sleeper(e, "view", 1) === s
    # It's laid out under the picture
    @test haskey(e.nodes, (:block, "view", page, 1))
    # The picture is still the part of the page, so the click selected it and it looks selected as before.
    # A card at its top right says that it's loading.
    it = part_of(e, s.view)
    @test it !== nothing && K.shown_pick(e) === it
    @test s.view.live === e.nodes[(:block, "view", page, 1)]
    @test "Loading" in words(rect(s.view))
    card = rect(s.view)
    ring = only(r for r in flat(card) if r isa K.ConcreteRect && hasproperty(r.from, :from) && r.from.from isa Sleep.LoadingRing)
    @test K.num(card.left + card.width) - K.num(ring.left + ring.width) < 150   # at its right
    @test K.num(ring.top - card.top) < 30                                       # and at its top
    # The steps that use what it gives don't wait for a block that was only clicked
    @test !K.page_busy(e)
    @test shows(e, "total = sum(thing.qty)") == "7"
    READY[] = true
    K.redraw_in!(e, 0)
    @test settle(e, d.frames, limit=10, done=() -> K.sleeper(e, "view", 1) === nothing)
    @test shows(e, "total = sum(thing.qty)") == "7"
  end
end

@testset "a block whose file changed starts as its page opens" begin
  READY[] = true
  before = STARTS[]
  sleep(1.1)
  write(thing, "a slow thing, changed\n")
  e, d = open_page()
  @test settle(e, d.frames)
  @test STARTS[] == before + 1
  @test K.sleeper(e, "view", 1) === nothing
end

@testset "a block that sleeps wakes when its file changes" begin
  # The page that just showed took the picture again
  e0, d0 = open_page()
  file = K.note_path(page, "view", 1, K.picture_look(e0))
  settle(e0, d0.frames, limit=20, done=() -> (n = K.read_note(file); n !== nothing && all(((f, t, z),) -> K.file_stamp(f) == (t, z), n.files)))
  e, d = open_page()
  @test settle(e, d.frames)
  s = K.sleeper(e, "view", 1)
  @test s isa K.Sleeper && s.wake == :none
  sleep(1.1)
  write(thing, "a slow thing, changed again\n")
  settle(e, d.frames, limit=3, done=() -> s.wake != :none)
  @test s.wake == :change
end

@testset "with the setting At once, the block starts behind its picture" begin
  e0, d0 = open_page()
  file = K.note_path(page, "view", 1, K.picture_look(e0))
  settle(e0, d0.frames, limit=20, done=() -> (n = K.read_note(file); n !== nothing && all(((f, t, z),) -> K.file_stamp(f) == (t, z), n.files)))
  READY[] = false
  before = STARTS[]
  e = K.build_editor(page)
  e.blocks_start = :at_once
  w = Window(e, size=(900px, 700px))
  d = drive(w, latest=true)
  settle(e, d.frames, limit=3)
  s = K.sleeper(e, "view", 1)
  @test s isa K.Sleeper && s.wake == :start
  @test STARTS[] == before + 1
  @test shows(e, "total = sum(thing.qty)") == "7"
  READY[] = true
  K.redraw_in!(e, 0)
  @test settle(e, d.frames, limit=10, done=() -> K.sleeper(e, "view", 1) === nothing)
end

@testset "a block below the window keeps a note with no picture, and starts when it's scrolled to" begin
  READY[] = true
  low = joinpath(dir, "low.md")
  write(low, "# Low\n\n" * join(("Line $i of words." for i in 1:80), "\n\n") * "\n\n```view\nthing.slowthing\n```\n\nSo !`low_total = sum(thing.qty)`.\n")
  e0 = K.build_editor(low)
  d0 = drive(Window(e0, size=(900px, 700px)), latest=true)
  @test settle(e0, d0.frames)
  @test rect(e0.nodes[(:block, "view", low, 1)]) === nothing
  file = K.note_path(low, "view", 1, K.picture_look(e0))
  @test settle(e0, d0.frames, limit=20, done=() -> isfile(file))
  note = K.read_note(file)
  @test note.picture == "" && note.high > 100
  @test ("thing", "(qty = [3, 4],)") in note.names

  READY[] = false
  before = STARTS[]
  e = K.build_editor(low)
  d = drive(Window(e, size=(900px, 700px)), latest=true)
  @test settle(e, d.frames)
  s = K.sleeper(e, "view", 1)
  @test s isa K.Sleeper && s.wake == :none
  @test STARTS[] == before
  @test shows(e, "low_total = sum(thing.qty)") == "7"
  # Scrolled to, it starts at once, as it has no picture to show
  e.scroll.offset = px(round(K.num(e.scroll.content_height - e.scroll.viewport)))
  # The frame that draws it wakes it, and the next one makes its view
  settle(e, d.frames, limit=3, done=() -> STARTS[] > before)
  @test s.wake == :start
  @test STARTS[] == before + 1
  READY[] = true
  K.redraw_in!(e, 0)
  @test settle(e, d.frames, limit=10, done=() -> K.sleeper(e, "view", 1) === nothing)
  @test shows(e, "low_total = sum(thing.qty)") == "7"
end

@testset "the view that wakes is seen as its picture shows it" begin
  READY[] = true
  # A changed file starts the block as its page opens
  sleep(1.1)
  write(thing, "a slow thing, turned\n")
  e0, d0 = open_page()
  @test settle(e0, d0.frames)
  live = e0.nodes[(:block, "view", page, 1)].parts[:embed][2]
  @test live.turn == 0.0
  live.turn = 42.0
  K.redraw_in!(e0, 0)
  # Turned, it has its picture taken again, with how it's seen
  file = K.note_path(page, "view", 1, K.picture_look(e0))
  @test settle(e0, d0.frames, limit=20, done=() -> (n = K.read_note(file); n !== nothing && get(n.state, "turn", 0) == 42 &&
                                                         all(((f, t, z),) -> K.file_stamp(f) == (t, z), n.files)))

  READY[] = false
  e, d = open_page()
  @test settle(e, d.frames)
  s = K.sleeper(e, "view", 1)
  @test s isa K.Sleeper && s.note.state["turn"] == 42
  d.click(s.view)
  @test settle(e, d.frames, limit=3, done=() -> s.restored)
  woke = e.nodes[(:block, "view", page, 1)].parts[:embed][2]
  @test woke !== live
  # It's turned as it was before its picture goes
  @test woke.turn == 42.0
  @test K.sleeper(e, "view", 1) === s
  READY[] = true
  K.redraw_in!(e, 0)
  @test settle(e, d.frames, limit=10, done=() -> K.sleeper(e, "view", 1) === nothing)
  @test woke.turn == 42.0
end

finally
  K.CALC_ASYNC[] = was_async
end
