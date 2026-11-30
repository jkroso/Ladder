# Tests for Ladder's drawing Agent Mode protocol (`SketchView` & `CanvasView`),
# PageCard fullscreen hosting in Agent Mode, offscreen Skia `snapshot`,
# live progressive stroke animation, and Live watch idle debounce.
# Run with: `julia -O0 --project=. test/drawing_agent_test.jl`

@use Test: @test, @testset
@use "../main" => K
@use "../agent/for_agents" => Offer
@use "../agent/repl" => Repls
@use "../pasteboard" => Pasteboard
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive middle

const dir = realpath(mktempdir())
K.SETTINGS_FILE[] = joinpath(dir, "settings")
K.AGENT_LOOKS[] = joinpath(dir, "looks")
K.AGENT_MODELS["Claude"] = K.KNOWN_MODELS["Claude"]

const page = joinpath(dir, "board.md")
write(page, """
# Shared Board

```sketch
box 40,40 160,120
```

```canvas
note 0,0 Welcome
pen blue 10,10 80,40
```
""")

const e = K.build_editor(page)
const w = Window(e, size=(1280px, 860px))
const (; frames, at, press, release, click, key) = drive(w)
frames()

const sv = e.nodes[(:block, K.SKETCH, page, 1)]
const cv = e.nodes[(:block, K.CANVAS, page, 1)]

@testset "agent_shown discovery and PageCard fullscreen in Agent Mode" begin
  # Two drawing blocks on the page: interacting with one makes it active
  K.drawing_active!(e, sv)
  @test K.agent_shown(e) === sv
  K.drawing_active!(e, cv)
  @test K.agent_shown(e) === cv

  # Expanding a block takes top priority in agent_shown
  K.full!(sv, true); frames()
  @test K.agent_shown(e) === sv
  K.full!(sv, false); frames()

  # Enter Agent Mode and expand CanvasView: Agent Pane stays visible beside PageCard!
  K.agent_mode!(e); frames()
  @test K.agent_shows(e)
  @test rect(K.agent_pane(e)) !== nothing && K.num(rect(K.agent_pane(e)).width) >= 280

  K.full!(cv, true); frames()
  @test cv.full && K.full_block(e) === cv
  @test K.agent_shown(e) === cv
  # Agent pane is NOT covered by takeoff_over; PageCard hosts cv to the right of AgentPane
  ap_r = rect(K.agent_pane(e))
  ca_r = rect(cv.parts[:area])
  @test ap_r !== nothing && ca_r !== nothing
  @test K.num(ca_r.left) >= K.num(ap_r.left + ap_r.width) - 2
  @test isempty(K.takeoff_over(e))
  # TopBar keeps full room for the agent picker (Agent head) while a block fills PageCard
  flat_r(r, out=Any[]) = (push!(out, r); try foreach(c -> flat_r(c, out), r.children) catch end; out)
  heads = [r for r in flat_r(rect(e)) if hasproperty(r.from, :name) && r.from.name == "Agent head"]
  @test !isempty(heads) && K.num(heads[1].width) >= 150

  # Markdown page_context includes Offer.status of the active canvas
  _, told = K.page_context(e)
  @test occursin("Active infinite canvas block #1", told)

  K.full!(cv, false); frames()
  K.agent_mode!(e); frames()
end

@testset "SketchView Offer protocol through Repl" begin
  K.drawing_active!(e, sv)
  r = Repls.Repl("TestSketch", dir; shown=() -> K.agent_shown(e), ask=(_, _) -> false)

  g, fail = Repls.run_code(r, "guide(shown)")
  @test !fail && occursin("sketch", lowercase(g)) && occursin("handwrite!", g) && occursin("snapshot", g)

  st, fail = Repls.run_code(r, "status(shown)")
  @test !fail && occursin("Active sketch block #1", st)

  out, fail = Repls.run_code(r, "info(shown)[\"shapes\"]")
  @test !fail && strip(out) == "1"

  # Geometric & pen mutations
  _, fail = Repls.run_code(r, """
  batch!(shown) do
    line!(shown, 200, 40, 320, 40; colour="red", width=3)
    arrow!(shown, 200, 80, 320, 120; colour="blue")
    oval!(shown, 350, 40, 450, 120; colour="green")
    text!(shown, "Hello", 200, 150; colour="orange", size=20)
    pen!(shown, [(10, 10), (30, 20), (50, 15)]; colour="blue", animate=false)
  end
  """)
  @test !fail
  @test length(sv.data.shapes) == 6

  # Single-step undo rolls back the entire batch!
  _, fail = Repls.run_code(r, "undo!(shown)")
  @test !fail
  frames()
  @test length(sv.data.shapes) == 1

  # Redo restores all 5 shapes
  _, fail = Repls.run_code(r, "redo!(shown)")
  @test !fail
  frames()
  @test length(sv.data.shapes) == 6

  # Move, style, delete
  _, fail = Repls.run_code(r, "move!(shown, 2, 10, 15)")
  @test !fail && sv.data.shapes[2].points[1] == (210.0, 55.0)

  _, fail = Repls.run_code(r, "style!(shown, 2; colour=\"green\", width=5)")
  @test !fail && sv.data.shapes[2].colour == :green && sv.data.shapes[2].width == 5.0

  _, fail = Repls.run_code(r, "delete!(shown, [5, 6])")
  @test !fail && length(sv.data.shapes) == 4

  # Offscreen Skia snapshot with coordinate grid
  snap_path, fail = Repls.run_code(r, "snapshot(shown; grid=true)[\"path\"]")
  @test !fail
  @test isfile(snap_path) && filesize(snap_path) > 500
  # PNG magic header
  @test read(snap_path, 8) == UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]

  # Clear & undo
  _, fail = Repls.run_code(r, "clear!(shown)")
  @test !fail && isempty(sv.data.shapes)
  _, fail = Repls.run_code(r, "undo!(shown)")
  @test !fail && (frames(); length(sv.data.shapes) == 4)
end

@testset "CanvasView Offer protocol through Repl" begin
  K.drawing_active!(e, cv)
  r = Repls.Repl("TestCanvas", dir; shown=() -> K.agent_shown(e), ask=(_, _) -> false)

  g, fail = Repls.run_code(r, "guide(shown)")
  @test !fail && occursin("infinite", lowercase(g)) && occursin("viewport", g) && occursin("handwrite!", g)

  _, fail = Repls.run_code(r, """
  batch!(shown) do
    add_note!(shown, "Play tic-tac-toe", 260, 0; colour="blue")
    add_text!(shown, "Turn 1", 0, -60; colour="red", size=24)
    join!(shown, 1, 2)
    strokes!(shown, [[(100, 100), (140, 140)], [(140, 100), (100, 140)]]; colour="red", width=3, animate=false)
  end
  """)
  @test !fail
  @test length(cv.data.cards) == 3
  @test length(cv.data.joins) == 1
  @test length(cv.data.strokes) == 3

  # Camera controls
  vp_out, fail = Repls.run_code(r, "pan_to!(shown, 120, 120; zoom=1.5)[\"zoom\"]")
  @test !fail && parse(Float64, strip(vp_out)) ≈ 1.5
  _, fail = Repls.run_code(r, "fit!(shown)")
  @test !fail

  # Snapshot of infinite canvas viewport with coordinate grid
  snap_path, fail = Repls.run_code(r, "snapshot(shown; region=(0, -80, 500, 200), grid=true)[\"path\"]")
  @test !fail && isfile(snap_path) && filesize(snap_path) > 500

  # Single-step undo rolls back entire batch!
  _, fail = Repls.run_code(r, "undo!(shown)")
  @test !fail
  frames()
  @test length(cv.data.cards) == 1 && length(cv.data.strokes) == 1 && isempty(cv.data.joins)
end

@testset "Live progressive stroke animation & single-step undo" begin
  K.drawing_active!(e, cv)
  n0 = length(cv.data.strokes)
  r = Repls.Repl("TestAnim", dir; shown=() -> K.agent_shown(e), ask=(_, _) -> false)
  out, fail = Repls.run_code(r, "strokes!(shown, [[(0, 0), (100, 0), (100, 100)], [(120, 0), (120, 100)]]; colour=\"blue\", animate=true)[\"animated\"]")
  @test !fail && strip(out) == "true"
  @test cv.animating isa K.StrokeAnimation
  @test length(cv.data.strokes) == n0   # not committed yet while animating

  # Render mid-animation frame cleanly
  frames(1)
  @test cv.animating !== nothing

  # Finishing animation commits all strokes in ONE undoable step
  K.finish_animation!(cv); frames()
  @test cv.animating === nothing
  @test length(cv.data.strokes) == n0 + 2
  K.undo!(e.buf); frames()
  @test length(cv.data.strokes) == n0
end

@testset "Live watch debounce & user stroke delta tracking" begin
  K.drawing_active!(e, sv)
  K.clear_user_delta!(sv)
  sv.live = true
  sv.live_pending = 0
  sv.live_due = 0.0

  # Simulate user adding a stroke
  K.note_user_change!(sv, (50.0, 60.0, 180.0, 140.0))
  @test sv.user_added == 1
  @test sv.user_bounds == (50.0, 60.0, 180.0, 140.0)
  @test sv.live_pending == 1
  @test sv.live_due > time()

  st = Offer.status(sv)
  @test occursin("Live watch is ON", st)
  @test occursin("1 new shape", st)
  @test occursin("[50, 60]–[180, 140]", st)

  # Outside Agent Mode, Live debounce does not fire
  @test K.drawing_agent_ready(e) == :off
  @test !K.tick_drawing_live!(sv; now=sv.live_due + 10.0)
  sv.live = false
end

@testset "Copy, cut, paste, duplicate, and drag-move strokes & cards" begin
  prev_pb = Pasteboard.other[]
  Sys.isapple() && (Pasteboard.other[] = Pasteboard.private_board())
  try
    # --- CanvasView: copy/paste/cut/duplicate a pen stroke ---
    K.focus(cv.parts[:area]); frames()
    n0 = length(cv.data.strokes)
    @test n0 >= 1
    orig = cv.data.strokes[1]
    orig_pts = copy(orig.points)
    cv.picked = orig
    # ⌘C then ⌘V pastes a cloned stroke offset from the original and selects it
    key(Keys.c, Keys.cmd)
    key(Keys.v, Keys.cmd)
    @test length(cv.data.strokes) == n0 + 1
    pasted = cv.data.strokes[end]
    @test cv.picked === pasted
    @test pasted.colour == orig.colour && pasted.points != orig_pts

    # ⌘D duplicates the selected stroke
    key(Keys.d, Keys.cmd)
    @test length(cv.data.strokes) == n0 + 2

    # ⌘X cuts the selected stroke, ⌘V brings it back
    key(Keys.x, Keys.cmd)
    @test length(cv.data.strokes) == n0 + 1
    key(Keys.v, Keys.cmd)
    @test length(cv.data.strokes) == n0 + 2

    # Copy/paste a card on CanvasView too
    nc0 = length(cv.data.cards)
    cv.picked = cv.data.cards[1]
    key(Keys.c, Keys.cmd)
    key(Keys.v, Keys.cmd)
    @test length(cv.data.cards) == nc0 + 1
    @test cv.picked === cv.data.cards[end] && cv.picked.content == cv.data.cards[1].content

    # --- SketchView: copy/paste/cut/duplicate a shape ---
    K.focus(sv.parts[:area]); frames()
    ns0 = length(sv.data.shapes)
    @test ns0 >= 1
    sv.picked = 1
    key(Keys.c, Keys.cmd)
    key(Keys.v, Keys.cmd)
    @test length(sv.data.shapes) == ns0 + 1
    @test sv.picked == ns0 + 1
    key(Keys.d, Keys.cmd)
    @test length(sv.data.shapes) == ns0 + 2
    key(Keys.x, Keys.cmd)
    @test length(sv.data.shapes) == ns0 + 1

    # Cross-copy: copy a line/pen from SketchView and paste onto CanvasView
    K.DrawingTools.pen!(sv, [(20, 20), (80, 40)]; colour="green", animate=false)
    sv.picked = length(sv.data.shapes)
    key(Keys.c, Keys.cmd)
    K.focus(cv.parts[:area]); frames()
    cs_before = length(cv.data.strokes)
    key(Keys.v, Keys.cmd)
    @test length(cv.data.strokes) == cs_before + 1
    @test cv.data.strokes[end].colour == :green
  finally
    Pasteboard.other[] = prev_pb
  end
end
