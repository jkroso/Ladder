# When Ladder quits, it waits for the code of its pages and of its agents'
# julia tool, and code that still runs after that doesn't crash it: see `work_ended` in buffer.jl and `leave`
# in app/crash.jl.
# Run with `KIP_FROZEN=1 julia -t 4,1 -O0 --project=. test/quit_test.jl`.

@use Test: @test, @testset
@use "../buffer" LAST_RUN work_ended
@use "../shared" working!
@use "../agent/repl" => Repls

@testset "Ladder waits for the code of its pages" begin
  @test work_ended(0)
  # A run that ends in time
  LAST_RUN[] = Threads.@spawn sleep(0.3)
  @test work_ended(5)
  # One that doesn't
  LAST_RUN[] = Threads.@spawn sleep(1.5)
  @test !work_ended(0.2)
  wait(LAST_RUN[])
  @test work_ended(0)
  LAST_RUN[] = nothing
  # Other work, as the writing of a note of a sleeping block
  t = working!(Threads.@spawn sleep(1.5))
  @test !work_ended(0.2)
  @test work_ended(5)
  @test istaskdone(t)
end

@testset "Ladder waits for the code of an agent's julia tool" begin
  r = Repls.Repl("Test", mktempdir())
  asked = Dict("name" => "julia", "arguments" => Dict("code" => "sleep(1.5); 2"))
  answer = Threads.@spawn Repls.call(r, asked)
  sleep(0.3)
  @test !work_ended(0.2)
  @test fetch(answer)["content"][1]["text"] == "2"
  @test work_ended(0)
end

@testset "code that runs on when Ladder ends doesn't crash it" begin
  # Julia's exit frees the regexes that these tasks match, and one of them then crashed, about 9 times in 10
  dir = mktempdir()
  script, out = joinpath(dir, "quit.jl"), joinpath(dir, "out")
  write(script, """
    using Kip
    @use $(repr(joinpath(dirname(@__DIR__), "app", "crash"))) leave
    atexit(() -> write(ARGS[1], "atexit ran"))
    work() = while true
      r = Regex("^C\\\\d+" * string(rand(1:1000)))
      match(r, "C123")
      replace("a-b-c", r"-" => "+")
    end
    for _ in 1:3
      Threads.@spawn work()
    end
    sleep(0.5)
    leave(0)
    """)
  julia = `$(Base.julia_cmd()) --startup-file=no --project=$(dirname(@__DIR__)) --threads=4`
  for _ in 1:4
    rm(out; force=true)
    p = run(pipeline(ignorestatus(`$julia $script $out`), stderr=devnull))
    @test p.exitcode == 0
    @test p.termsignal == 0
    @test isfile(out) && read(out, String) == "atexit ran"
  end
  rm(dir; recursive=true)
end
