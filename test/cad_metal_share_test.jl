# Verify cad/metal.jl shares MiniFB.jl's MTLDevice and MTLCommandQueue cleanly.
# Run with `KIP_FROZEN=1 julia -O0 --project=. test/cad_metal_share_test.jl`.

@use Test: @test, @testset, @test_skip
@use "../cad/metal" => CadMetal
@use "github.com/jkroso/MiniFB.jl/skia" => MiniFBSkia

const FILL_SHADER = """
#include <metal_stdlib>
using namespace metal;
kernel void fill(device float *out [[buffer(0)]], uint2 tid [[thread_position_in_grid]]) {
  if (tid.y == 0 && tid.x < 16) out[tid.x] = float(tid.x + 1);
}
"""

@testset "cad/metal shares MiniFB Metal device and queue" begin
  if !Sys.isapple() || !MiniFBSkia.metal_available()
    @test_skip "MiniFB Metal bridge unavailable on this host"
  else
    dev = MiniFBSkia.metal_device()
    q = MiniFBSkia.metal_queue()
    @test dev != C_NULL
    @test q != C_NULL

    gpu = CadMetal.card()
    @test gpu.device == dev
    @test gpu.queue == q
    @test !isempty(CadMetal.name(gpu))

    # Closing a shared Card releases only the Card's own retain and must not invalidate MiniFB's singleton.
    CadMetal.close!(gpu)
    for _ in 1:5
      tmp = CadMetal.card()
      @test tmp.device == dev
      @test tmp.queue == q
      CadMetal.close!(tmp)
    end
    @test MiniFBSkia.metal_device() == dev
    @test MiniFBSkia.metal_queue() == q

    # Acquiring a fresh Card after close! and running a compute shader + buffer allocation works cleanly.
    gpu2 = CadMetal.card()
    @test gpu2.device == dev
    @test gpu2.queue == q
    buf = CadMetal.row(gpu2, Float32, 16)
    prog = CadMetal.program(gpu2, FILL_SHADER, "fill")
    CadMetal.run!(gpu2, prog, (16, 1), [buf])
    @test CadMetal.numbers(buf) == Float32.(1:16)
    CadMetal.close!(buf)
    CadMetal.close!(prog)
    CadMetal.close!(gpu2)

    @test MiniFBSkia.metal_device() == dev
    @test MiniFBSkia.metal_queue() == q
  end
end
