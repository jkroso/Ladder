# A request sent after SolidCraft's program has stopped must not throw.
# The reader task takes the waiting answers when the program ends, and a write
# that fails at the same moment used to throw KeyError. Run with
# `KIP_FROZEN=1 julia -t 2 -O0 --project=. test/engine_stop_test.jl`.

@use Test: @test, @testset
@use "github.com/jkroso/JSON.jl" => JSON
@use "../cad/engine" => Engines

const dir = mktempdir()
const bin = mkpath(joinpath(dir, "bin"))
# Read one line, then exit, so the next write finds a closed program.
write(joinpath(bin, "solidcraft-cli"), """
#!/bin/sh
read line
exit 0
""")
chmod(joinpath(bin, "solidcraft-cli"), 0o755)
Engines.PLACE[] = bin

const path = joinpath(dir, "part.sc")
write(path, "")

@testset "a request after the program stops does not throw" begin
  for _ in 1:40
    e = Engines.start(path)
    for _ in 1:30
      Engines.send((_, _) -> nothing, e, "tools/call", JSON.Object())
    end
    Engines.pump!(e)
    Engines.stop!(e)
  end
  @test isempty(Engines.RUNNING)
end
