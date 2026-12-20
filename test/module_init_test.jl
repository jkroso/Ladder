# Tests that a built app resets what its build left. When the app starts, it runs
# the `__init__` of each of Ladder's files. A file that takes another file's
# `__init__` through `exports...` gives that function a new method instead of
# making its own, so only the method of the last such file runs. On 2026-12-21
# windows.jl's `__init__` took the place of the palette's: the palette believed
# its font was read, and its text drew in no font at all.
# Run them with `KIP_FROZEN=1 julia -O0 --project=. test/module_init_test.jl`.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/UI.jl/Interface/fonts" => UIFonts

const ROOT = dirname(@__DIR__) * "/"

@testset "a built app resets what its build left" begin
  @testset "each file of Ladder with an __init__ owns it" begin
    borrowed = sort([replace(path, ROOT => "") for (path, m) in Kip.modules
                     if startswith(path, ROOT) && isdefined(m, :__init__) && parentmodule(getfield(m, :__init__)) !== m])
    @test isempty(borrowed)
  end

  @testset "the palette's text has its font after a built app starts" begin
    @test K.omni_font() == "Manrope"
    # The build forgets the fonts that it read, then the app runs each file's __init__
    UIFonts.__init__()
    palette = parentmodule(K.omni_font)
    Base.invokelatest(getfield(palette, :__init__))
    @test K.omni_font() == "Manrope"
    @test haskey(UIFonts._typefaces, "Manrope")
  end
end
