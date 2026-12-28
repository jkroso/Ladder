# Regression tests for the titlebar loading spinner getting stuck on off-screen
# or failed blocks (ViewBlock DesignView, RenderView, ShopDrawingView, ScriptBlock,
# failed Design refresh!, and off-screen waking sleeping blocks).
# Run with `KIP_FROZEN=1 julia -t 4,1 -O0 --project=. test/offscreen_spinner_test.jl`.

@use Test: @test, @testset
@use "../main" => K
@use "../cad/engine" => Engines
@use "../cad/design" => Designs
@use "../cad/view" => DesignViews
@use "../cad/render" => Renders
@use "../cad/drawing" => Drawings
@use "github.com/jkroso/JSON.jl" => JSON
@use "github.com/jkroso/MiniFB.jl" Window
@use "github.com/jkroso/UI.jl" px SemanticUI describe rect Box width height background
@use "github.com/jkroso/Prospects.jl" @def
@use "github.com/jkroso/URI.jl/FS" => FS
@use Colors: RGBA
@use "./drive" drive

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
K.SLEEP_FOLDER[] = joinpath(dir, "sleep_cache")

const page = joinpath(dir, "page.md")
write(page, "# Page\n\nSome text.\n")
const sc_path = joinpath(dir, "mold.sc")
write(sc_path, "")

make_engine(path; ready=Any[], waiting=Dict{Int,Any}(), stopped="") =
  Engines.Engine(String(path), nothing, nothing, "", nothing, nothing, false, nothing, 0,
                 waiting, ready, stopped, 0, ReentrantLock())

const e = K.build_editor(page)
const w = Window(e, size=(900px, 700px))
const (; frames) = drive(w, frames=2, latest=true)
frames()

@testset "off-screen ViewBlock DesignView finishes busy work and stops the spinner" begin
  pumped = Ref(false)
  eng = make_engine(sc_path; ready=Any[(m -> (pumped[] = true), JSON.Object())])
  m = Designs.Model(sc_path)
  m.readonly = true
  m.engine = eng
  m.doc = JSON.Object("revision" => 1)
  m.asked = 1
  m.props_got = 1
  m.mats_got = 1
  @test Designs.props_ready(m)
  @test Designs.busy(m)

  vb = K.ViewBlock(n=1, target=sc_path)
  K.own!(K.node!(K.Document, e, :document), vb)
  crumb = K.view_crumb(vb)
  dv = K.own!(crumb, DesignViews.DesignView(path=sc_path, readonly=true, fill=false, model=m))
  crumb.viewer = dv
  reg = K.block_registry(e)
  push!(reg, ("view", page, vb))
  try
    @test K.block_loading(vb)
    @test K.blocks_loading(e)
    @test K.title_loading(e)

    K.blocks_tick!(e)

    @test pumped[]
    @test !Designs.busy(m)
    @test m.engine === nothing
    @test !K.block_loading(vb)
    @test !K.blocks_loading(e)
    @test !K.title_loading(e)
  finally
    filter!(x -> x[3] !== vb, reg)
    Designs.close!(m)
  end
end

@testset "off-screen ViewBlock clears stale await_sums once page_run settles" begin
  vb = K.ViewBlock(n=2, target=sc_path)
  K.own!(K.node!(K.Document, e, :document), vb)
  crumb = K.view_crumb(vb)
  dv = K.own!(crumb, DesignViews.DesignView(path=sc_path, readonly=true, fill=false))
  dv.parts[:await_sums] = true
  crumb.viewer = dv
  reg = K.block_registry(e)
  push!(reg, ("view", page, vb))
  try
    @test !K.page_busy(e)
    @test K.block_loading(vb)
    @test K.title_loading(e)

    K.blocks_tick!(e)

    @test !get(dv.parts, :await_sums, false)
    @test !K.block_loading(vb)
    @test !K.title_loading(e)
  finally
    filter!(x -> x[3] !== vb, reg)
  end
end

@testset "failed initial document.inspect sets m.problem so props_ready and block_waits do not stall" begin
  q = Channel{Any}(Inf)
  eng = Engines.Engine(sc_path, nothing, nothing, "", nothing, q, false, nothing, 0,
                       Dict{Int,Any}(), Any[], "", 0, ReentrantLock())
  m = Designs.Model(sc_path)
  m.readonly = true
  m.engine = eng
  Designs.refresh!(m)
  # Simulate HTTP worker failing doc.open and failing waiting requests via finish_engine!
  Engines.finish_engine!(eng, "SolidCraft couldn't open mold.sc.")
  Designs.tick!(m)

  @test !isempty(m.problem)
  @test Designs.props_ready(m)
  @test Designs.visual_ready(m)
  @test !Designs.busy(m)
end

@testset "off-screen ScriptBlock, ShopDrawingView, and RenderView complete via blocks_tick!" begin
  reg = K.block_registry(e)

  # ScriptBlock
  eng = make_engine(sc_path; ready=Any[(_ -> nothing, JSON.Object())])
  m = Designs.Model(sc_path)
  m.readonly = true
  m.engine = eng
  sb = K.ScriptBlock(n=1, next=m, answer=(Dict("output" => ""), nothing), asked=UInt(1))
  K.own!(K.node!(K.Document, e, :document), sb)
  push!(reg, ("solidcraft", page, sb))

  # ShopDrawingView
  dj = Drawings.Job(sc_path, 0.0, nothing, nothing, "", "", "failed", "", String[], Drawings.View[], true, true)
  sd = K.ShopDrawingView(n=1, target=sc_path, job=dj)
  K.own!(K.node!(K.Document, e, :document), sd)
  push!(reg, ("drawing", page, sd))

  # RenderView
  rj = Renders.Job(sc_path, String[], Dict{String,String}(), (0.0, 0.0), (100, 100), 1, "", :done,
                   nothing, nothing, false, "", String[], "failed", "", 0.0, 0.0, true,
                   Renders.Light[], nothing, (1.0, 0.0, 0.0))
  rv = K.RenderView(n=1, target=sc_path, job=rj)
  K.own!(K.node!(K.Document, e, :document), rv)
  push!(reg, ("render", page, rv))

  try
    @test K.block_loading(sb)
    @test K.block_loading(sd)
    @test K.block_loading(rv)
    @test K.blocks_loading(e)

    K.blocks_tick!(e)

    @test sb.next === nothing && !K.block_loading(sb)
    @test sd.job === nothing && !K.block_loading(sd)
    @test rv.job === nothing && !K.block_loading(rv)
    @test !K.blocks_loading(e)
  finally
    filter!(x -> !(x[3] === sb || x[3] === sd || x[3] === rv), reg)
    Designs.close!(m)
  end
end

# Off-screen waking sleeping block test
const OffSlowFile = FS.File{:offslow}
const OFF_READY = Ref(false)
@def mutable struct OffSlowEmbed <: SemanticUI
  path::String = ""
end
describe(d::OffSlowEmbed) = Box(width(grow=K.grow), height(120px), background(RGBA(0.2, 0.4, 0.6, 1.0)), K.label("off slow", 12px))
K.has_file_view(::OffSlowFile) = true
K.file_embed(v, o::OffSlowFile) = OffSlowEmbed(path=string(o.path))
K.embed_names(d::OffSlowEmbed, stem) = OFF_READY[] ? [(stem, "42")] : Tuple{String,String}[]
K.embed_names_version(d::OffSlowEmbed) = OFF_READY[] ? UInt(2) : UInt(1)
K.embed_waits(d::OffSlowEmbed) = !OFF_READY[]
K.embed_will_give(d::OffSlowEmbed, stem) = [stem]
K.embed_costly(::OffSlowEmbed) = true

@testset "off-screen sleeping block woken by :change hands over control without being visible" begin
  was_async = K.CALC_ASYNC[]
  K.CALC_ASYNC[] = true
  try
    f = joinpath(dir, "part.offslow")
    write(f, "v1\n")
    low = joinpath(dir, "low_change.md")
    write(low, "# Low\n\n" * join(("Line $i of text." for i in 1:90), "\n\n") *
               "\n\n```view\npart.offslow\n```\n\nResult: !`val = part`.\n")
    # First open creates a note with no picture (off-screen)
    OFF_READY[] = true
    e0 = K.build_editor(low)
    d0 = drive(Window(e0, size=(900px, 600px)), latest=true)
    t = time()
    file = K.note_path(low, "view", 1, K.picture_look(e0))
    while time() - t < 20 && (!isfile(file) || K.page_busy(e0))
      d0.frames(1); sleep(0.01)
    end
    @test isfile(file)
    @test rect(e0.nodes[(:block, "view", low, 1)]) === nothing

    # Second open sleeps with the note; wake it with :change while still off-screen
    OFF_READY[] = false
    e1 = K.build_editor(low)
    d1 = drive(Window(e1, size=(900px, 600px)), latest=true)
    t = time()
    while time() - t < 10 && (K.page_busy(e1) || K.sleeper(e1, "view", 1) === nothing)
      d1.frames(1); sleep(0.01)
    end
    s = K.sleeper(e1, "view", 1)
    @test s isa K.Sleeper && s.wake == :none && s.answers

    K.wake!(s, :change)
    d1.frames(3)
    @test haskey(e1.nodes, (:block, "view", low, 1))
    @test rect(e1.nodes[(:block, "view", low, 1)]) === nothing
    # Even off-screen, waking for :change must drop s.answers so the live view runs instead of stalling
    @test !s.answers
    OFF_READY[] = true
    t = time()
    while time() - t < 10 && (K.page_busy(e1) || K.blocks_loading(e1))
      d1.frames(1); sleep(0.01)
    end
    @test !K.page_busy(e1) && !K.blocks_loading(e1) && !K.title_loading(e1)
  finally
    K.CALC_ASYNC[] = was_async
  end
end
