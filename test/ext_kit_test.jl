# Unit tests for Ladder's shared visual-extension kit (`ext_kit.jl`).
# Run with `KIP_FROZEN=1 julia -O0 --project=. test/ext_kit_test.jl`.

@use Test: @test, @testset, @test_throws
@use "../ext_kit" => EK

@testset "LRUCache & touch_lru!" begin
  c = EK.LRUCache{String,Int}(2)
  @test EK.lru_get(c, "a") === nothing
  EK.lru_put!(c, "a", 1)
  EK.lru_put!(c, "b", 2)
  @test EK.lru_get(c, "a") == 1 # touches "a", making "b" oldest
  EK.lru_put!(c, "c", 3)
  @test EK.lru_get(c, "b") === nothing
  @test EK.lru_get(c, "a") == 1
  @test EK.lru_get(c, "c") == 3
  EK.lru_clear!(c)
  @test EK.lru_get(c, "a") === nothing

  evicted = String[]
  order = String[]
  EK.touch_lru!(order, "x", 2, k -> push!(evicted, k))
  EK.touch_lru!(order, "y", 2, k -> push!(evicted, k))
  EK.touch_lru!(order, "x", 2, k -> push!(evicted, k))
  EK.touch_lru!(order, "z", 2, k -> push!(evicted, k))
  @test evicted == ["y"]
  @test order == ["x", "z"]
end

@testset "CoalesceQueue supersedes rapid updates" begin
  q = EK.CoalesceQueue(label="test")
  gate = Channel{Bool}(1)
  delivered = Tuple{Any,Any}[]
  delivered_lock = ReentrantLock()
  ran = String[]
  ran_lock = ReentrantLock()

  runner(src) = begin
    lock(ran_lock) do; push!(ran, src) end
    src == "first" && take!(gate)
    uppercase(src)
  end
  on_done(val, err) = lock(delivered_lock) do; push!(delivered, (val, err)) end

  EK.enqueue_coalesced!(q, :doc1, "first", on_done, runner, _ -> nothing)
  # Wait until "first" has started
  deadline = time() + 5.0
  while time() < deadline
    lock(ran_lock) do; !isempty(ran) end && break
    sleep(0.01)
  end
  # Queue two rapid updates while "first" is running; "second" should be coalesced into "third"
  EK.enqueue_coalesced!(q, :doc1, "second", on_done, runner, _ -> nothing)
  EK.enqueue_coalesced!(q, :doc1, "third", on_done, runner, _ -> nothing)
  put!(gate, true)

  deadline = time() + 5.0
  while time() < deadline
    lock(delivered_lock) do; !isempty(delivered) end && break
    sleep(0.01)
  end
  @test delivered == [("THIRD", nothing)]
  @test !("second" in ran)
end

@testset "JsonWorker lazy spawn, RPC, error propagation & restart" begin
  rt = EK.find_js_runtime()
  if rt !== nothing
    dir = mktempdir()
    try
      script = joinpath(dir, "echo_worker.mjs")
      write(script, """
      import readline from "node:readline";
      const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
      rl.on("line", (line) => {
        if (!line.trim()) return;
        const req = JSON.parse(line);
        if (req.op === "crash") process.exit(1);
        if (req.op === "fail") {
          process.stdout.write(JSON.stringify({ id: req.id, ok: false, error: "boom" }) + "\\n");
          return;
        }
        process.stdout.write(JSON.stringify({ id: req.id, ok: true, data: { got: req.msg ?? null } }) + "\\n");
      });
      """)
      w = EK.JsonWorker(name="EchoTest", script_path=script, max_restarts=1)
      @test !EK.worker_running(w) # strictly lazy
      r = EK.call_worker(w, "ping", Dict("msg" => "hello"))
      @test EK.worker_running(w)
      @test r["got"] == "hello"
      @test_throws ErrorException EK.call_worker(w, "fail")
      @test EK.worker_running(w) # protocol error does not kill worker
      # Crash triggers restart cap
      @test_throws ErrorException EK.call_worker(w, "crash")
      # Subsequent healthy call restarts cleanly
      r2 = EK.call_worker(w, "ping", Dict("msg" => "recovered"))
      @test r2["got"] == "recovered"
      EK.stop_worker!(w)
      @test !EK.worker_running(w)
    finally
      rm(dir, recursive=true, force=true)
    end
  end
end

@testset "Viewport2D fit, pan, and cursor-anchored zoom" begin
  v = (fit=true, zoom=1.0, pan_x=0.0, pan_y=0.0, last_box=(0.0, 0.0, 400.0, 300.0), insets=(20.0, 10.0, 0.0, 0.0))
  # Wrap in mutable struct for mutating helpers
  @eval mutable struct TestViewport
    fit::Bool
    zoom::Float64
    pan_x::Float64
    pan_y::Float64
    last_box::NTuple{4,Float64}
    insets::NTuple{4,Float64}
  end
  vp = TestViewport(v...)
  vb = (0.0, 0.0, 200.0, 100.0)
  tr = EK.fit_transform(vb, vp.last_box...; insets=vp.insets, padding=10.0, fit=true)
  scale, ox, oy, _, _, _, _ = tr
  # Available box: x=10..380 (w=370), y=30..290 (h=260) -> scale = min(370/200, 260/100) = 1.85
  @test scale ≈ 1.85 atol=1e-6
  @test ox ≈ 10.0 atol=1e-6

  # Zooming around cursor (200, 150) keeps the SVG point under cursor invariant
  sx, sy = 200.0, 150.0
  svg_before = ((sx - ox) / scale, (sy - oy) / scale)
  EK.zoom_viewport!(vp, 2.0, sx, sy, vb; padding=10.0)
  @test !vp.fit
  @test vp.zoom ≈ 2.0 atol=1e-6
  tr2 = EK.fit_transform(vb, vp.last_box...; insets=vp.insets, padding=10.0, fit=vp.fit, zoom=vp.zoom, pan_x=vp.pan_x, pan_y=vp.pan_y)
  svg_after = ((sx - tr2[2]) / tr2[1], (sy - tr2[3]) / tr2[1])
  @test svg_after[1] ≈ svg_before[1] atol=1e-6
  @test svg_after[2] ≈ svg_before[2] atol=1e-6

  EK.pan_viewport!(vp, 15.0, -5.0)
  @test vp.pan_x != 0.0
  EK.fit_viewport!(vp)
  @test vp.fit && vp.zoom == 1.0 && vp.pan_x == 0.0 && vp.pan_y == 0.0
end

@testset "SvgParseCache" begin
  c = EK.SvgParseCache(max_size=2)
  svg1 = """<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 50"><rect x="0" y="0" width="100" height="50" fill="red"/></svg>"""
  svg2 = """<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 80 40"><circle cx="40" cy="20" r="15" fill="blue"/></svg>"""
  svg3 = """<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 60 60"><line x1="0" y1="0" x2="60" y2="60" stroke="black"/></svg>"""
  p1 = EK.parsed_svg_for!(c, "k1", svg1)
  @test p1 !== nothing
  @test EK.parsed_svg_for!(c, "k1", svg1) === p1
  p2 = EK.parsed_svg_for!(c, "k2", svg2)
  @test p2 !== nothing
  p3 = EK.parsed_svg_for!(c, "k3", svg3)
  @test p3 !== nothing
  @test !haskey(c.items, "k1")
  @test haskey(c.items, "k2") && haskey(c.items, "k3")
  EK.clear_svg_cache!(c)
  @test isempty(c.items)
end

@testset "PreviewQueue async deduplication and eviction" begin
  q = EK.PreviewQueue(max_jobs=2)
  gate = Channel{Bool}(1)
  done_ch = Channel{Any}(2)
  calls = Threads.Atomic{Int}(0)
  st = EK.preview_request!(q, "a", () -> (Threads.atomic_add!(calls, 1); take!(gate); 42); on_ready=(v, e) -> put!(done_ch, (v, e)))
  @test st == (:loading, nothing)
  # Duplicate request while loading does not re-spawn
  @test EK.preview_request!(q, "a", () -> (Threads.atomic_add!(calls, 1); 99)) == (:loading, nothing)
  put!(gate, true)
  val, err = take!(done_ch)
  @test val == 42 && err === nothing
  @test calls[] == 1
  @test EK.preview_request!(q, "a", () -> 99) == (:ready, 42)
  EK.preview_clear!(q)
  @test isempty(q.jobs)
end
