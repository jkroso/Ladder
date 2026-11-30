# Tests for Ladder's drawing Agent Mode protocol (`SketchView` & `CanvasView`),
# PageCard fullscreen hosting in Agent Mode, offscreen Skia `snapshot`,
# live progressive stroke animation, and Live watch idle debounce.
# Run with: `julia -O0 --project=. test/drawing_agent_test.jl`

@use Test: @test, @testset
@use "../main" => K
@use "../agent/for_agents" => Offer
@use "../agent/repl" => Repls
@use "../pasteboard" => Pasteboard
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey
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

@testset "Select All, multi-selection, and context menu" begin
  prev_pb = Pasteboard.other[]
  Sys.isapple() && (Pasteboard.other[] = Pasteboard.private_board())
  pick_menu(name) = begin
    menu = only(p for p in popups(w) if p.key == :menu)
    k = findfirst(==(name), menu.content.items)
    k === nothing && error("Menu missing '$name': $(menu.content.items)")
    click((round(Int, menu.scene.left.value) + 40, round(Int, menu.scene.top.value) + 1 + 28 * (k - 1) + 14))
    frames()
  end
  try
    # --- CanvasView: ⌘A, Esc, full_block select_all!, right-click menu, multi copy/paste/dup/delete ---
    K.full!(cv, true); frames()
    cv.tool = :pen
    K.clear_canvas_selection!(cv)
    total_c = length(cv.data.cards)
    total_s = length(cv.data.strokes)
    @test total_c >= 1 && total_s >= 1

    # ⌘A selects every card and stroke and switches to :select
    key(Keys.a, Keys.cmd)
    @test cv.tool == :select
    @test length(K.canvas_selected(cv)) == total_c + total_s

    # Esc clears the entire multi-selection
    key(Keys.escape)
    @test isempty(K.canvas_selected(cv)) && cv.picked === nothing

    # Global select_all!(e) while fullscreen delegates to CanvasView
    K.focus(e); frames()
    K.select_all!(e); frames()
    @test length(K.canvas_selected(cv)) == total_c + total_s

    # Right-click context menu on CanvasArea shows Select All and runs it
    K.clear_canvas_selection!(cv); frames()
    r = rect(cv.parts[:area])
    mx, my = round(Int, K.num(r.left + r.width / 2)), round(Int, K.num(r.top + r.height / 2))
    at((mx, my))
    key(Keys.mouse_right)
    menu = only(p for p in popups(w) if p.key == :menu)
    @test "Select All" in menu.content.items
    pick_menu("Select All")
    @test length(K.canvas_selected(cv)) == total_c + total_s

    # Multi-selection copy + paste clones every selected card & stroke
    key(Keys.c, Keys.cmd)
    key(Keys.v, Keys.cmd)
    @test length(cv.data.cards) == 2 * total_c
    @test length(cv.data.strokes) == 2 * total_s
    @test length(K.canvas_selected(cv)) == total_c + total_s

    # Delete removes all selected items in ONE undoable step
    key(Keys.backspace)
    @test length(cv.data.cards) == total_c && length(cv.data.strokes) == total_s
    K.undo!(e.buf); frames()
    @test length(cv.data.cards) == 2 * total_c && length(cv.data.strokes) == 2 * total_s
    # Clean back to original count
    K.undo!(e.buf); frames()
    @test length(cv.data.cards) == total_c && length(cv.data.strokes) == total_s
    K.full!(cv, false); frames()

    # --- SketchView: ⌘A, Esc, full_block select_all!, right-click menu, multi copy/paste/dup/delete ---
    K.full!(sv, true); frames()
    sv.tool = :pen
    K.clear_selection!(sv)
    total_sh = length(sv.data.shapes)
    @test total_sh >= 2

    key(Keys.a, Keys.cmd)
    @test sv.tool == :select
    @test length(K.selected_indices(sv)) == total_sh

    key(Keys.escape)
    @test isempty(K.selected_indices(sv)) && sv.picked == 0

    K.focus(e); frames()
    K.select_all!(e); frames()
    @test length(K.selected_indices(sv)) == total_sh

    # Right-click context menu on SketchArea shows Select All and runs it
    K.clear_selection!(sv); frames()
    sr = rect(sv.parts[:area])
    smx, smy = round(Int, K.num(sr.left + sr.width / 2)), round(Int, K.num(sr.top + sr.height / 2))
    at((smx, smy))
    key(Keys.mouse_right)
    smenu = only(p for p in popups(w) if p.key == :menu)
    @test "Select All" in smenu.content.items
    pick_menu("Select All")
    @test length(K.selected_indices(sv)) == total_sh

    # Multi-selection duplicate + delete + single undo
    key(Keys.d, Keys.cmd)
    @test length(sv.data.shapes) == 2 * total_sh
    @test length(K.selected_indices(sv)) == total_sh
    key(Keys.backspace)
    @test length(sv.data.shapes) == total_sh
    K.undo!(e.buf); frames()
    @test length(sv.data.shapes) == 2 * total_sh
    K.undo!(e.buf); frames()
    @test length(sv.data.shapes) == total_sh
    K.full!(sv, false); frames()
  finally
    Pasteboard.other[] = prev_pb
  end
end

@testset "Drag-select marquee (left mouse) and middle-mouse pan" begin
  # --- CanvasView: left-drag marquee selection & middle-drag pan ---
  K.full!(cv, true); frames()
  cv.tool = :select
  K.clear_canvas_selection!(cv)
  # Ensure a known card and stroke exist and are visible
  K.DrawingTools.pen!(cv, [(260, 260), (340, 340)]; colour="red", animate=false)
  cv.zoom = 0.0; frames()   # fit board
  c1 = cv.data.cards[1]
  s_diag = cv.data.strokes[end]
  at_before = cv.at

  # Left-drag a marquee box around the diagonal stroke (260,260)-(340,340): selects it without panning
  p_start = K.window_place(cv, (240.0, 240.0))
  p_end = K.window_place(cv, (360.0, 360.0))
  press(p_start)
  at(p_end)
  @test cv.marquee !== nothing
  @test K.cursor(cv.parts[:area]) == :crosshair
  @test cv.at == at_before
  @test K.is_canvas_selected(cv, s_diag)
  release()
  @test cv.marquee === nothing && cv.grab === nothing
  @test K.is_canvas_selected(cv, s_diag)

  # Left-dragging a tiny box in the hollow corner of the diagonal stroke's AABB does NOT select it
  K.clear_canvas_selection!(cv); frames()
  press(K.window_place(cv, (325.0, 262.0)))
  at(K.window_place(cv, (338.0, 275.0)))
  release()
  @test !K.is_canvas_selected(cv, s_diag)

  # Shift+left-drag marquee adds another item to the current selection
  cv.picked = s_diag
  c_edges = K.Canvases.edges(c1, K.card_size(cv, c1))
  press(K.window_place(cv, (c_edges[1] - 12, c_edges[2] - 12)), Keys.shft)
  at(K.window_place(cv, (c_edges[3] + 12, c_edges[4] + 12)))
  release(Keys.shft)
  @test K.is_canvas_selected(cv, s_diag) && K.is_canvas_selected(cv, c1)

  # Middle-mouse drag pans the board (even while :pen tool is selected!)
  cv.tool = :pen
  z = cv.zoom
  from_at = cv.at
  r = rect(cv.parts[:area])
  m0 = (round(Int, K.num(r.left + r.width * 0.5)), round(Int, K.num(r.top + r.height * 0.5)))
  m1 = (m0[1] + 80, m0[2] - 40)
  at(m0)
  w.keys |= Keys.mouse_middle
  onkey(w, KeyPress{Keys.mouse_middle}(0, w))
  frames()
  @test cv.grab !== nothing && cv.grab[1] == :pan
  @test K.cursor(cv.parts[:area]) == :hand
  at(m1)
  @test all(cv.at .≈ (from_at[1] - 80 / z, from_at[2] + 40 / z))
  w.keys ⊻= Keys.mouse_middle
  onkey(w, KeyRelease{Keys.mouse_middle}(0, w))
  frames()
  @test cv.grab === nothing
  cv.tool = :select
  K.full!(cv, false); frames()

  # --- SketchView: left-drag marquee selection ---
  K.full!(sv, true); frames()
  sv.tool = :select
  K.clear_selection!(sv)
  n_sh = length(sv.data.shapes)
  @test n_sh >= 2
  # Drag a box covering the entire sketch coordinate space
  s = K.sketch_scale(sv)
  sp0 = (sv.box[1] + 1.0, sv.box[2] + 1.0)
  sp1 = (sv.box[1] + sv.box[3] - 1.0, sv.box[2] + sv.box[4] - 1.0)
  press(sp0)
  at(sp1)
  @test sv.marquee !== nothing
  @test K.cursor(sv.parts[:area]) == :crosshair
  @test length(K.selected_indices(sv)) == n_sh
  release()
  @test sv.marquee === nothing && sv.grab === nothing
  @test length(K.selected_indices(sv)) == n_sh
  K.full!(sv, false); frames()
end
