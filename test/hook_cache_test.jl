# KIP_FROZEN=1 julia --project=. test/hook_cache_test.jl
@use Test: @test, @testset
@use "../shared" HookCache hook_is_default

marks(editor, parent, file) = ()
marks(editor, parent, file::Val{:pdf}) = (:pdf,)
marks(editor, parent::String, file::Val{:txt}) = (:text,)

@testset "Mixed file types keep their own default and custom methods" begin
  c = HookCache(Tuple{Any,Any,Any})
  plain(parent, file) = hook_is_default(c, marks, Int, parent, file)
  for _ in 1:3
    @test plain(Int, Val{:txt})
    @test !plain(Int, Val{:pdf})
    @test !plain(String, Val{:txt})
    @test plain(String, Val{:md})
    @test plain(Int, Val{:jl})
  end
  # A new extension can replace an answer outside the two inline entries.
  @eval marks(editor, parent::Int, file::Val{:txt}) = (:new,)
  @test !plain(Int, Val{:txt})
  @test !plain(String, Val{:txt})
  @test plain(Int, Val{:jl})
  @test plain(Float64, Val{:txt})
end
