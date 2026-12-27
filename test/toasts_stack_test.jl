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

      # The shadow of each toast ends before the next toast, and before the edges of the list, which cut it off
      cards = [rect(t.cards[Symbol("err", k)]) for k in 6:-1:1]
      list = only(r for r in r_expanded.children if r.from isa K.Scroll)
      reach = K.TOAST_SHADE.spread + 1.5 * K.TOAST_SHADE.blur
      down = reach + K.TOAST_SHADE.y
      @test all(c -> c.from.shadow == K.TOAST_SHADE, cards)
      @test all(c -> c.left - reach >= list.left && c.left + c.width + reach <= list.left + list.width, cards)
      @test all(((a, b),) -> a.top + a.height + down <= b.top, zip(cards, cards[2:end]))
      @test cards[1].top - reach >= list.top && cards[end].top + cards[end].height + down <= list.top + list.height
      # The buttons over the list end where the toasts do, one gap above them
      clear = rect(t.actions[:clear])
      @test clear.left + clear.width == cards[1].left + cards[1].width && clear.top + clear.height + 8px == cards[1].top
      # The toasts stay where they were in the deck
      @test cards[1].left == r_stacked.left && cards[end].top + cards[end].height == r_stacked.top + r_stacked.height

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
