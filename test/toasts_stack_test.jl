# Tests for stacking multiple toasts into a compact deck with expand/collapse/clear-all.
# Run with `KIP_FROZEN=1 julia -O0 --threads=2,1 --project=. test/toasts_stack_test.jl`.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" KeyPress Keys onkey
@use "github.com/jkroso/UI.jl" frame rect px

@testset "Toasts stack into a deck, expand/collapse cleanly, and clear all" begin
  dir = mktempdir()
  empty!(K.TOASTS)
  try
    path = joinpath(dir, "note.md")
    write(path, "# Hello\n")
    e = K.build_editor(path)
    w = K.window!(e, title="toast stack test", size=(900px, 600px))
    try
      # 1. Single toast renders unstacked
      K.toast!(:err1, "Trace 1 is not connected", ""; in_window=e)
      K.toasts_tick!(e); frame(w)
      t = K.node!(K.Toasts, e, :toasts)
      @test !t.expanded
      r_single = rect(t)
      @test r_single !== nothing
      single_h = Float64(convert(px, r_single.height).value)
      @test single_h > 30.0

      # 2. Adding 5 more toasts keeps the stack compact (peeking deck, not 6x tall)
      for k in 2:6
        K.toast!(Symbol("err", k), "Trace $k is not connected", ""; in_window=e)
      end
      K.toasts_tick!(e); frame(w)
      @test !t.expanded
      r_stacked = rect(t)
      @test r_stacked !== nothing
      stacked_h = Float64(convert(px, r_stacked.height).value)
      @test stacked_h < single_h + 30.0   # 2 peeking steps (16px) + front card
      @test haskey(t.actions, :expand)

      # 3. Clicking the collapsed deck expands all 6 toasts inside a bounded scroll area
      onkey(t.actions[:expand], KeyPress{Keys.mouse_left}(0, w))
      @test t.expanded
      K.toasts_tick!(e); frame(w)
      r_expanded = rect(t)
      @test r_expanded !== nothing
      expanded_h = Float64(convert(px, r_expanded.height).value)
      @test expanded_h > stacked_h + 100.0
      @test expanded_h <= 560.0   # stays bounded inside 600px window
      @test haskey(t.actions, :collapse)
      @test haskey(t.actions, :clear)

      # 4. Clicking Stack collapses back to the compact deck
      onkey(t.actions[:collapse], KeyPress{Keys.mouse_left}(0, w))
      @test !t.expanded
      K.toasts_tick!(e); frame(w)
      @test Float64(convert(px, rect(t).height).value) < single_h + 30.0

      # 5. Closing the front toast leaves 5 remaining and stays collapsed
      onkey(t.closes[:err6], KeyPress{Keys.mouse_left}(0, w))
      @test length(K.toasts_in(e)) == 5
      @test !t.expanded

      # 6. Expanding and clicking Clear all removes all remaining toasts in this window
      onkey(t.actions[:expand], KeyPress{Keys.mouse_left}(0, w))
      K.toasts_tick!(e); frame(w)
      onkey(t.actions[:clear], KeyPress{Keys.mouse_left}(0, w))
      @test isempty(K.toasts_in(e))
      @test !t.expanded
    finally
      close(w)
    end
  finally
    empty!(K.TOASTS)
    rm(dir; recursive=true, force=true)
  end
end
