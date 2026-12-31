# Tests for the warm headless HTTP server pool in cad/engine.jl: session reuse,
# opening existing `.sc` files via doc.open, sandbox confinement, scaling past
# 8 concurrent sessions, and clean shutdown via stop_all!. Run with
# `julia -t 2 -O0 --project=. test/engine_http_test.jl`.

@use Test: @test, @testset, @test_throws
@use "github.com/jkroso/JSON.jl" => JSON
@use "../cad/engine" => Engines

if !Engines.available()
  @info "SolidCraft isn't on this Mac, so the HTTP engine pool tests are skipped."
else
  const dir = realpath(mktempdir())
  try
    Engines.stop_all!()

    @testset "sessions share one warm HTTP server and open existing .sc files" begin
      file = joinpath(dir, "box.sc")
      e = Engines.start(file)
      @test e.server !== nothing
      srv = e.server
      Engines.ask(e, "solid.box", JSON.Object("length" => 10, "width" => 20, "height" => 30, "name" => "Cube"))
      Engines.ask(e, "file.save", JSON.Object("path" => file))
      @test isfile(file)
      Engines.stop!(e)
      @test isempty(Engines.RUNNING) && length(Engines.SERVERS) == 1

      # Reopening the saved file reuses the same warm server
      e2 = Engines.start(file)
      @test e2.server === srv
      doc = Engines.ask(e2, "document.inspect", JSON.Object("timeline" => true, "bodies" => true))
      @test length(doc["bodies"]) == 1
      # file.save with no path saves back to `file` (doc.open set the current file)
      saved = Engines.ask(e2, "file.save")
      @test abspath(String(saved["path"])) == file
      Engines.stop!(e2)
      @test isempty(Engines.RUNNING) && length(Engines.SERVERS) == 1
    end

    @testset "sequential open/close cycles stay on one warm server" begin
      srv = only(Engines.SERVERS)
      for i in 1:12
        e = Engines.start(joinpath(dir, "seq-$i.sc"))
        @test e.server === srv
        res = Engines.ask(e, "solid.box", JSON.Object("length" => i, "width" => 5, "height" => 5))
        @test length(res["bodies"]) == 1
        Engines.stop!(e)
      end
      @test isempty(Engines.RUNNING) && length(Engines.SERVERS) == 1
    end

    @testset "more than 8 concurrent sessions scale to a second server and stay isolated" begin
      engines = [Engines.start(joinpath(dir, "c-$i.sc")) for i in 1:9]
      try
        @test length(Engines.SERVERS) == 2
        for (i, e) in enumerate(engines)
          Engines.run!(e, "solid.box", JSON.Object("length" => 10 + i, "width" => 10, "height" => 10, "name" => "Box$i"))
        end
        for (i, e) in enumerate(engines)
          doc = Engines.ask(e, "document.inspect", JSON.Object("timeline" => true, "bodies" => true))
          @test length(doc["bodies"]) == 1 && doc["timeline"][1]["name"] == "Box$i"
        end
      finally
        foreach(Engines.stop!, engines)
      end
      @test isempty(Engines.RUNNING)
    end

    @testset "sandboxed server confines file writes to its folder" begin
      box_dir = mkpath(joinpath(dir, "sandbox"))
      outside = joinpath(dir, "outside.sc")
      inside = joinpath(box_dir, "inside.sc")
      e = Engines.start(inside; sandbox=box_dir)
      try
        @test e.server !== nothing && e.server.scope == box_dir
        Engines.ask(e, "solid.box", JSON.Object("length" => 10, "width" => 10, "height" => 10))
        Engines.ask(e, "file.save", JSON.Object("path" => inside))
        @test isfile(inside)
        @test_throws ErrorException Engines.ask(e, "file.save", JSON.Object("path" => outside))
        @test !isfile(outside)
      finally
        Engines.stop!(e)
      end
    end

    @testset "idle reaper stops unused warm servers and cancels on reuse" begin
      old_limit = Engines.IDLE_LIMIT[]
      Engines.stop_all!()
      Engines.IDLE_LIMIT[] = 0.25
      try
        e1 = Engines.start(joinpath(dir, "idle1.sc"))
        srv = e1.server
        Engines.ask(e1, "solid.box", JSON.Object("length" => 5, "width" => 5, "height" => 5))
        Engines.stop!(e1)
        # Reusing before IDLE_LIMIT cancels the pending reaper
        sleep(0.08)
        e2 = Engines.start(joinpath(dir, "idle2.sc"))
        @test e2.server === srv
        sleep(0.25) # past the original timer — server must still be alive while e2 is open
        @test !srv.dead && process_running(srv.process)
        Engines.ask(e2, "solid.box", JSON.Object("length" => 6, "width" => 6, "height" => 6))
        Engines.stop!(e2)
        # Leaving it idle past IDLE_LIMIT reaps the server
        deadline = time() + 2.0
        while (!isempty(Engines.SERVERS) || process_running(srv.process)) && time() < deadline
          sleep(0.02)
        end
        @test isempty(Engines.SERVERS) && srv.dead && !process_running(srv.process)
        # Opening a new design afterwards transparently starts a fresh warm server
        e3 = Engines.start(joinpath(dir, "idle3.sc"))
        @test e3.server !== nothing && e3.server !== srv
        Engines.ask(e3, "solid.box", JSON.Object("length" => 7, "width" => 7, "height" => 7))
        Engines.stop!(e3)
      finally
        Engines.IDLE_LIMIT[] = old_limit
      end
    end

    @testset "warm! pre-starts a server reused by start, and offload! keeps busy until pumped" begin
      Engines.stop_all!()
      Engines.warm!()
      deadline = time() + 5.0
      while isempty(Engines.SERVERS) && time() < deadline
        sleep(0.01)
      end
      @test length(Engines.SERVERS) == 1
      srv = only(Engines.SERVERS)
      e = Engines.start(joinpath(dir, "warm-reuse.sc"))
      @test e.server === srv && length(Engines.SERVERS) == 1
      got = Ref{Any}(nothing)
      Engines.offload!(e, () -> (sleep(0.02); 42)) do val
        got[] = val
      end
      @test Engines.busy(e) > 0
      Engines.settle!(e)
      @test got[] == 42
      Engines.stop!(e)
    end

    @testset "stop_all! terminates every warm server" begin
      procs = [s.process for s in Engines.SERVERS]
      @test !isempty(procs)
      Engines.stop_all!()
      @test isempty(Engines.SERVERS) && isempty(Engines.RUNNING)
      sleep(0.05)
      @test all(p -> !process_running(p), procs)
    end

    if Sys.isunix()
      @testset "killing Ladder with SIGKILL also stops its warm HTTP server" begin
        script = joinpath(dir, "orphan_check.jl")
        eng_path = joinpath(@__DIR__, "..", "cad", "engine")
        write(script, string(
          "@", "use ", repr(eng_path), " => Engines\n",
          "e = Engines.start(", repr(joinpath(dir, "orphan.sc")), ")\n",
          "println(stdout, e.server.pid)\n",
          "flush(stdout)\n",
          "sleep(60)\n",
        ))
        child_cmd = addenv(`$(Base.julia_cmd()) -O0 --project=$(dirname(@__DIR__)) $script`, "KIP_FROZEN" => "1")
        p = open(pipeline(child_cmd, stderr=devnull), "r")
        server_pid = 0
        try
          line = readline(p)
          server_pid = parse(Int, strip(line))
          @test server_pid > 0
          @test ccall(:kill, Cint, (Cint, Cint), server_pid, 0) == 0
          # SIGKILL the parent Julia process directly so its atexit hooks cannot run
          kill(p, Base.SIGKILL)
          wait(p)
          deadline = time() + 5.0
          while ccall(:kill, Cint, (Cint, Cint), server_pid, 0) == 0 && time() < deadline
            sleep(0.05)
          end
          @test ccall(:kill, Cint, (Cint, Cint), server_pid, 0) != 0
        finally
          process_running(p) && try kill(p, Base.SIGKILL) catch end
          server_pid > 0 && try ccall(:kill, Cint, (Cint, Cint), server_pid, 9) catch end
        end
      end
    end
  finally
    Engines.stop_all!()
    rm(dir, recursive=true, force=true)
  end
end
