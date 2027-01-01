# Offscreen Ladder window integration tests for built-in profiles/flamegraphs
# (`FlameView`) and structured logs (`LogsView`), including levels/file_ways,
# view/filter embeds, sheets, jump-to-source, and live `profview` in Julia blocks.
# Run with `KIP_FROZEN=1 julia -O0 --project=. test/trace_view_test.jl`.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse onscroll
@use "github.com/jkroso/UI.jl" rect
@use GeometryBasics: Vec2
@use "./drive" drive
const HOLD_CMD = Sys.isapple() ? Keys.cmd : Keys.ctrl   # ⌘, which is Ctrl on Windows and Linux
const px = K.px

const dir = mktempdir()

# --- fixtures ----------------------------------------------------------------------------------

const src_jl = joinpath(dir, "work.jl")
write(src_jl, "f1(x) = x + 1\nf2(x) = f1(x) * 2\nf3(x) = f2(x) + 3\nf4(x) = f3(x) * 4\n")

const cpu_file = joinpath(dir, "sample.cpuprofile")
write(cpu_file, """
{
  "nodes": [
    {"id": 1, "callFrame": {"functionName": "(root)", "url": "", "lineNumber": -1}, "children": [2]},
    {"id": 2, "callFrame": {"functionName": "main", "url": "file://$src_jl", "lineNumber": 0}, "children": [3, 4]},
    {"id": 3, "callFrame": {"functionName": "f3", "url": "file://$src_jl", "lineNumber": 2}, "children": []},
    {"id": 4, "callFrame": {"functionName": "(garbage collector)", "url": "", "lineNumber": -1}, "children": []}
  ],
  "startTime": 1000,
  "endTime": 1400,
  "samples": [3, 3, 4, 2],
  "timeDeltas": [120, 130, 100, 50]
}
""")

const chrome_file = joinpath(dir, "chrome_trace.json")
write(chrome_file, """
{
  "traceEvents": [
    {"ph": "M", "pid": 1, "tid": 1, "name": "thread_name", "args": {"name": "Main"}},
    {"ph": "X", "pid": 1, "tid": 1, "name": "frame", "cat": "ui", "ts": 1000, "dur": 400},
    {"ph": "X", "pid": 1, "tid": 1, "name": "layout", "cat": "ui", "ts": 1050, "dur": 180},
    {"ph": "X", "pid": 1, "tid": 1, "name": "paint", "cat": "skia", "ts": 1250, "dur": 120}
  ]
}
""")

const plain_json = joinpath(dir, "plain.json")
write(plain_json, """[{"name":"Alpha","score":10},{"name":"Beta","score":20}]""")

const log_file = joinpath(dir, "app.jsonl")
write(log_file, join([
  """{"timestamp":"2026-12-06T10:00:00.000Z","level":"info","service":"api","msg":"Server listening","duration_ms":12.0}""",
  """{"timestamp":"2026-12-06T10:00:05.000Z","level":"warn","service":"auth","msg":"Slow token","duration_ms":140.0,"user":{"role":"admin"}}""",
  """{"timestamp":"2026-12-06T10:00:10.000Z","level":"error","service":"db","msg":"Timeout on query","duration_ms":480.0}""",
  """{"timestamp":"2026-12-06T10:00:15.000Z","level":"debug","service":"api","msg":"Cache hit","duration_ms":3.5}""",
], "\n") * "\n")

const start_page = joinpath(dir, "notes.md")
write(start_page, "# Notes\n\nReady.\n")

const e = K.build_editor(start_page)
const w = Window(e, size=(1200px, 800px))
const (; frames, at, press, release, click, typed, key) = drive(w)
frames()
K.focus(e)

"Recursively search an Editor's live node graph for a currently drawn node of type `T` (`rect(n) !== nothing`)."
find_drawn(x, ::Type{T}, seen::IdDict{Any,Bool}=IdDict{Any,Bool}()) where T = begin
  (x === nothing || x isa Union{Number,AbstractString,Symbol,Char,Bool,Function,Module,DataType}) && return nothing
  haskey(seen, x) && return nothing
  seen[x] = true
  if x isa T && rect(x) !== nothing
    return x
  end
  if x isa AbstractDict
    for v in values(x)
      hit = find_drawn(v, T, seen)
      hit === nothing || return hit
    end
  elseif x isa Union{AbstractVector,Tuple}
    for v in x
      hit = find_drawn(v, T, seen)
      hit === nothing || return hit
    end
  elseif x isa K.SemanticUI || x isa K.WaysMade || x isa K.Outcome || x isa K.Shown
    for f in (:viewer, :parts, :trees, :node, :value, :table, :browser, :crumb, :of, :tree)
      if hasproperty(x, f)
        hit = find_drawn(getproperty(x, f), T, seen)
        hit === nothing || return hit
      end
    end
  end
  nothing
end

drawn(w, ::Type{T}) where T = find_drawn(w.ui.nodes, T)

open_file(path) = begin
  K.open!(e, path)
  e.scroll.offset = 0px
  frames(3)
  only(n for n in values(e.nodes) if n isa K.FileView && n.path == path)
end

@testset "palette commands registered" begin
  @test haskey(K.COMMANDS, :profile_expression)
  @test haskey(K.COMMANDS, :profile_ladder)
  @test haskey(K.COMMANDS, :stop_profiling_ladder)
end

@testset "cpuprofile opens in FlameView with levels, zoom, modes, search and jump-to-source" begin
  fv_host = open_file(cpu_file)
  @test fv_host !== nothing
  fv = drawn(w, K.FlameView)
  @test fv !== nothing
  @test drawn(w, K.FlameCanvas) !== nothing
  @test K.levels(e)[end] == "the trace flamegraph"
  @test length(K.levels(e)) == 3   # Bytes, Text, Trace

  # Zoom into a node and reset
  td = K.flame_data(fv)
  @test length(td.nodes) >= 3
  K.focus_flame!(fv, 2)
  frames()
  @test fv.focus_node == 2
  K.reset_flame_zoom!(fv)
  frames()
  @test fv.focus_node == 0 && fv.view_x0 == 0.0 && fv.view_x1 == 1.0

  # Scroll, ⌘-scroll zoom, and horizontal pan on FlameCanvas (ev.delta is Vec2{px})
  canvas = drawn(w, K.FlameCanvas)
  at(canvas)
  onscroll(w, Vec2{px}(0px, -2px))
  frames()
  @test fv.scroll_y >= 0.0
  w.keys |= HOLD_CMD
  onscroll(w, Vec2{px}(0px, 4px))
  w.keys ⊻= HOLD_CMD
  frames()
  @test fv.view_x1 - fv.view_x0 < 1.0
  was_x0 = fv.view_x0
  onscroll(w, Vec2{px}(-3px, 0px))
  frames()
  @test fv.view_x0 >= was_x0
  K.reset_flame_zoom!(fv)
  frames()

  # Switch modes: Timeline & Hotspots
  fv.mode = :timeline
  frames()
  @test drawn(w, K.FlameCanvas) !== nothing
  fv.mode = :hotspots
  frames()
  @test drawn(w, K.HotspotItem) !== nothing
  fv.mode = :flame
  frames()

  # Search highlighting
  sb = K.flame_search_box(fv)
  sb.text = "f3"
  frames()
  @test fv.match_pct > 50.0

  # Jump to source opens work.jl at line 3
  f3_idx = findfirst(f -> f.name == "f3", td.frames)
  @test f3_idx !== nothing
  @test K.jump_to_frame!(fv, td.frames[f3_idx])
  frames()
  @test e.buf.path == src_jl
  @test e.buf.caret[1] == 3
end

@testset "Chrome trace .json defaults to Trace and switches cleanly with Tree/Table/Chart" begin
  open_file(chrome_file)
  @test drawn(w, K.FlameView) !== nothing
  ws = K.ways(e, length(K.levels(e)))
  @test length(ws) == 4
  @test ws[1] == "the trace flamegraph"
  @test K.way(e, length(K.levels(e))) == 1

  # Switch to Tree (JSONTree)
  K.way!(e, length(K.levels(e)), 2)
  frames()
  @test drawn(w, K.JSONTree) !== nothing

  # Switch back to Trace (FlameView)
  K.way!(e, length(K.levels(e)), 1)
  frames()
  @test drawn(w, K.FlameView) !== nothing

  # Ordinary .json is unaffected (3 ways, opens as JSONTree)
  open_file(plain_json)
  @test drawn(w, K.JSONTree) !== nothing
  @test length(K.ways(e, length(K.levels(e)))) == 3
end

@testset "JSONL opens in LogsView with histogram, filters, JSONTree expansion, live tail and file_ways" begin
  open_file(log_file)
  lv = drawn(w, K.LogsView)
  @test lv !== nothing
  @test drawn(w, K.LogHistogramCanvas) !== nothing
  @test length(lv.matched) == 4

  # Filter by error level
  K.toggle_log_level!(lv, UInt8(K.LogLevel.error); solo=true)
  frames()
  @test length(lv.matched) == 1
  K.clear_log_filters!(lv)
  frames()
  @test length(lv.matched) == 4

  # Search nested JSON field
  K.set_log_query!(lv, "admin")
  frames()
  @test lv.matched == [2]
  K.clear_log_filters!(lv)
  frames()

  # Expand row 2 inline -> InlineLogTree backed by JSONTree
  K.toggle_log_expand!(lv, 2)
  frames()
  it = drawn(w, K.InlineLogTree)
  @test it !== nothing
  @test length(it.tree.rows) >= 4

  # Live append refresh picks up new line
  open(log_file, "a") do io
    write(io, """{"timestamp":"2026-12-06T10:00:25.000Z","level":"error","service":"api","msg":"Appended live","duration_ms":99.0}\n""")
  end
  @test K.refresh_logs!(lv.index)
  lv.dirty = true
  frames()
  @test length(lv.matched) == 5

  # Multi-way top rung: Logs -> Table -> Chart -> Tree -> Logs
  ws = K.ways(e, length(K.levels(e)))
  @test length(ws) == 4
  @test ws[1] == "the log explorer"
  K.way!(e, length(K.levels(e)), 2)   # Table
  frames()
  @test drawn(w, K.LogsView) === nothing
  K.way!(e, length(K.levels(e)), 3)   # Chart
  frames()
  @test drawn(w, K.ChartView) !== nothing
  K.way!(e, length(K.levels(e)), 4)   # Tree
  frames()
  @test drawn(w, K.JSONTree) !== nothing
  K.way!(e, length(K.levels(e)), 1)   # Back to Logs
  frames()
  @test drawn(w, K.LogsView) !== nothing
end

@testset "view embeds, sheets, and filter blocks with traces and JSONL logs" begin
  report = joinpath(dir, "postmortem.md")
  write(report, """
  # Postmortem

  ## CPU Profile

  ```view
  sample.cpuprofile
  ```

  ## App Logs

  ```view
  app.jsonl
  ```

  ## Errors Only

  ```filter
  from: app.jsonl
  where: level = error
  ```
  """)
  K.open!(e, report)
  frames()
  frames()

  @test drawn(w, K.FlameView) !== nothing
  @test drawn(w, K.LogsView) !== nothing

  # Check view embed tables & names
  ts = K.page_tables(e)
  @test any(t -> occursin("Hotspots", t.under), ts)
  @test any(t -> occursin("Logs", t.under), ts)

  # Scroll down so the filter block below the two view blocks is in the viewport
  e.scroll.offset = 700px
  frames()
  fv = drawn(w, K.FilterView)
  @test fv !== nothing
  shown = K.filter_shown!(fv)
  @test isempty(shown.data.problem)
  @test length(shown.table) == 3   # heading + 2 error rows
end

@testset "live profiling inside a julia code block renders FlameView in Outcome: $line" for line in
    ("profview(() -> sum(sin, 1:250_000); delay=0.0005, label=\"inline sum\")", "@profview sum(sin, 1:20_000_000)")
  jpage = joinpath(dir, "live_prof $(first(line)).md")
  write(jpage, """
  # Live Profile

  ```julia
  $line
  ```
  """)
  K.open!(e, jpage)
  frames()
  e.buf.caret = e.buf.anchor = (4, 0)
  @test K.run_here!(e)
  # Wait up to 10s for async Julia block run to complete
  t0 = time()
  while time() - t0 < 10.0
    frames()
    drawn(w, K.FlameView) !== nothing && break
    sleep(0.05)
  end
  @test drawn(w, K.FlameView) !== nothing
end
