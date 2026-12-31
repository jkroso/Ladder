# Tests that UI.jl's web engine knows that the app is Ladder: what it keeps from
# the web stays in Ladder's folder of caches. Run them with
# `KIP_FROZEN=1 julia -O0 --project=. test/web_app_name_test.jl`.

@use Test: @test, @testset
@use "../app/facts" caches_dir
@use "../files/remote" => Remote
@use "../files/webpage_view" => WebpageView
@use "github.com/jkroso/UI.jl/Interface/Web/app_name" APP
@use "github.com/jkroso/UI.jl/Interface/Web/files" => Webfiles

@testset "the web engine has Ladder's name and folder" begin
  @test APP[] == "Ladder"
  @test Webfiles.Files().cache == joinpath(caches_dir(), "web")
  # A page of the web in Ladder's window keeps its files there too
  @test WebpageView.web_files(nothing).cache == Webfiles.Files().cache
end
