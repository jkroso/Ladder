# Unit tests for trace/profile.jl (parsers, call-tree aggregation, hotspots,
# search, jlprof round-trip) and trace/julia_profile.jl (live Julia Profile capture).
# Run with `KIP_FROZEN=1 julia -O0 --project=. test/trace_profile_test.jl`.

@use Test: @test, @testset
@use "../trace/profile" => P

const dir = mktempdir()

@testset "file detection and Chrome trace sniffing" begin
  @test ".cpuprofile" in P.TRACES
  @test ".folded" in P.TRACES
  @test ".stacks" in P.TRACES
  @test ".jlprof" in P.TRACES

  obj_trace = joinpath(dir, "chrome_obj.json")
  write(obj_trace, """{"traceEvents":[{"name":"layout","cat":"ui","ph":"X","ts":100,"dur":40,"pid":1,"tid":1}],"displayTimeUnit":"ms"}""")
  @test P.is_trace_json(obj_trace)
  @test P.is_trace_file(obj_trace)

  arr_trace = joinpath(dir, "chrome_arr.json")
  write(arr_trace, """[{"name":"draw","ph":"B","ts":10,"pid":1,"tid":2},{"name":"draw","ph":"E","ts":35,"pid":1,"tid":2}]""")
  @test P.is_trace_json(arr_trace)

  plain = joinpath(dir, "plain.json")
  write(plain, """{"name":"Ladder","items":[1,2,3]}""")
  @test !P.is_trace_json(plain)
  @test !P.is_trace_file(plain)

  folded_path = joinpath(dir, "sample.folded")
  write(folded_path, "main;render;draw 10\n")
  @test P.is_trace_file(folded_path)
end

@testset "folded stacks parser and call tree" begin
  text = """
  # comment line
  main;layout;wrap 30
  main;layout;measure 20
  main;draw;skia_rect 50
  main;draw;skia_rect 10
  """
  td = P.parse_folded(text; source="sample.folded")
  @test isempty(td.problem)
  @test td.unit == :samples
  @test td.total == 110.0
  @test td.kind == :folded
  @test !isempty(td.nodes)

  # Root aggregates entire total; children partition [0, 1]
  root = td.nodes[1]
  @test root.total_val == 110.0
  @test root.x0 == 0.0 && root.x1 == 1.0

  # Hotspots ranked by self time
  hs = P.hotspots(td; by=:self)
  @test hs[1].name == "skia_rect"
  @test hs[1].self_val == 60.0
  @test hs[2].name == "wrap"
  @test hs[2].self_val == 30.0

  # Hotspots ranked by total time
  ht = P.hotspots(td; by=:total)
  @test ht[1].name == "main"
  @test ht[1].total_val == 110.0

  # Search matching & non-overlapping percentage
  m = P.matching_frames(td, "layout")
  @test !isempty(m.frames)
  @test isapprox(m.pct, 50.0 / 110.0 * 100.0; atol=0.1)

  # Summary and tabular export
  s = P.trace_summary(td)
  @test s.total == 110.0
  @test s.top_name == "skia_rect"
  rows = P.hotspots_table(td)
  @test rows[1] == ["Function", "File", "Self", "Total", "%"]
  @test length(rows) >= 5
end

@testset "V8 cpuprofile parser" begin
  cpu_json = """
  {
    "nodes": [
      {"id": 1, "callFrame": {"functionName": "(root)", "url": "", "lineNumber": -1}, "children": [2]},
      {"id": 2, "callFrame": {"functionName": "main", "url": "file:///app/index.js", "lineNumber": 9}, "children": [3, 4]},
      {"id": 3, "callFrame": {"functionName": "parse", "url": "file:///app/parser.js", "lineNumber": 41}, "children": []},
      {"id": 4, "callFrame": {"functionName": "(garbage collector)", "url": "", "lineNumber": -1}, "children": []}
    ],
    "startTime": 1000,
    "endTime": 1350,
    "samples": [3, 3, 4, 2],
    "timeDeltas": [100, 120, 80, 50]
  }
  """
  td = P.parse_cpuprofile(cpu_json; source="app.cpuprofile")
  @test isempty(td.problem)
  @test td.unit == :us
  @test td.total == 350.0
  @test td.kind == :cpuprofile
  @test !isempty(td.spans)
  @test length(td.lanes) == 1

  hs = P.hotspots(td; by=:self)
  @test hs[1].name == "parse"
  @test hs[1].self_val == 220.0
  @test hs[1].file == "/app/parser.js"
  @test hs[1].line == 42   # 0-based -> 1-based

  s = P.trace_summary(td)
  @test isapprox(s.gc_pct, 80.0 / 350.0 * 100.0; atol=0.1)
end

@testset "Chrome trace event parser (object and array, X/B/E/M)" begin
  chrome_json = """
  {
    "traceEvents": [
      {"ph": "M", "pid": 1, "tid": 1, "name": "thread_name", "args": {"name": "Main"}},
      {"ph": "M", "pid": 1, "tid": 2, "name": "thread_name", "args": {"name": "Worker"}},
      {"ph": "X", "pid": 1, "tid": 1, "name": "frame", "cat": "ui", "ts": 1000, "dur": 500},
      {"ph": "X", "pid": 1, "tid": 1, "name": "layout", "cat": "ui", "ts": 1050, "dur": 200},
      {"ph": "B", "pid": 1, "tid": 1, "name": "paint", "cat": "skia", "ts": 1300},
      {"ph": "E", "pid": 1, "tid": 1, "name": "paint", "cat": "skia", "ts": 1450},
      {"ph": "X", "pid": 1, "tid": 2, "name": "parse_bg", "cat": "worker", "ts": 1100, "dur": 300}
    ]
  }
  """
  td = P.parse_chrome_trace(chrome_json; source="chrome.json")
  @test isempty(td.problem)
  @test td.kind == :chrome
  @test td.unit == :us
  @test length(td.lanes) == 2
  @test any(l -> l.name == "Main", td.lanes)
  @test any(l -> l.name == "Worker", td.lanes)
  @test length(td.spans) == 4
  @test td.t_min == 1000.0
  @test td.t_max == 1500.0

  # Nested spans get depth > 0
  main_lane = findfirst(l -> l.name == "Main", td.lanes)
  main_spans = [sp for sp in td.spans if sp.lane == main_lane]
  @test any(sp -> sp.depth == 0, main_spans)
  @test any(sp -> sp.depth == 1, main_spans)

  # Self time of `frame` is 500 - 200 - 150 = 150
  hs = P.hotspots(td; by=:self)
  by_name = Dict(h.name => h for h in hs)
  @test by_name["parse_bg"].self_val == 300.0
  @test by_name["layout"].self_val == 200.0
  @test by_name["paint"].self_val == 150.0
  @test by_name["frame"].self_val == 150.0

  # Array form works too
  td_arr = P.parse_chrome_trace("""[{"ph":"X","pid":1,"tid":1,"name":"only","ts":0,"dur":42}]""")
  @test isempty(td_arr.problem)
  @test td_arr.total == 42.0
end

@testset "jlprof save and load round-trip" begin
  td = P.parse_folded("main;work 80\nmain;jl_gc_pool_alloc 20\n"; source="test.folded")
  out = joinpath(dir, "roundtrip.jlprof")
  P.save_jlprof(out, td)
  @test isfile(out)
  td2 = P.load_trace(out)
  @test isempty(td2.problem)
  @test td2.kind == :jlprof
  @test td2.total == 100.0
  @test length(td2.frames) == length(td.frames)
  @test P.hotspots(td2; by=:self)[1].name == "work"
end

@testset "malformed and empty inputs degrade gracefully" begin
  @test !isempty(P.parse_folded("").problem)
  @test !isempty(P.parse_cpuprofile("{not json").problem)
  @test !isempty(P.parse_chrome_trace("{\"hello\":1}").problem)
  @test !isempty(P.load_trace(joinpath(dir, "missing.cpuprofile")).problem)
end
