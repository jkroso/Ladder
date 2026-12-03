# Tests for "blocks that a drag in the margin selects" (page/block_band.jl): a
# drag that starts beside the page's text draws a box, the blocks that the box
# touches are selected as whole blocks, and their handle moves them together.
# Run them with `julia -O0 --project=. test/block_band_test.jl`. They click in
# a window that isn't on the screen. Set `LADDER_SHOTS` to a folder, and they
# save pictures of the box, of the selected blocks and of a move.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse
@use "github.com/jkroso/UI.jl"...
@use GeometryBasics: Vec2
@use "./drive" drive

# The folder is the test's own each time, so that two test processes that run at once don't write the same files
const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
const page = joinpath(dir, "bands.md")
const start = """
---
title: Bands
---

# Bands

First paragraph, with a [link](https://example.com).

Second paragraph.

- one
- two

| Route | Distance |
| --- | --- |
| Lands End | 2.8 mi |

```julia
x = 1
```

```board
```

Last words."""
write(page, start)

const e = K.build_editor(page)
const w = Window(e, size=(900px, 800px))
const (; frames) = drive(w, latest=true)
frames(4)
const b = e.buf

shot(name) = haskey(ENV, "LADDER_SHOTS") &&
  save_png(joinpath(ENV["LADDER_SHOTS"], name), w.size) do ctx, size
    draw(ctx, size, scene(w))
    draw_tool(ctx, w, window_tool(w), scene(w))
  end

"The top and the bottom of line `i` in the window"
top_of(i) = K.num(e.origin[2] + K.item(e, i).top)
bottom_of(i) = (it = K.item(e, i); K.num(e.origin[2] + it.top + it.tall))
"The middle of line `i`, down the window"
mid(i) = (top_of(i) + bottom_of(i)) / 2
"A place in the margin at the left of the page's text, left of where a block's handle is, and one inside the text"
margin() = K.num(e.origin[1]) - 29
inside() = K.num(e.origin[1]) + 60

move(x, y) = begin
  x, y = convert(px, x), convert(px, y)
  w.mouse = typeof(w.mouse)(x, y)
  onmouse(w, MouseMove(Vec2{px}(x, y), w))
  nothing
end
press(x, y) = (move(x, y); w.keys |= Keys.mouse_left; onkey(w, KeyPress{Keys.mouse_left}(0, w)); frames(1))
release() = (w.keys ⊻= Keys.mouse_left; onkey(w, KeyRelease{Keys.mouse_left}(0, w)); frames(3))
key(k) = (onkey(w, KeyPress{k}(0, w)); frames(2))

"Drag from the margin beside the middle of line `i` to a place inside the text at the middle of line `j`. With `hold`, the button stays down."
band(i, j; hold=false) = begin
  press(margin(), mid(i))
  move(margin() + 20, mid(i) + 2); frames(1)
  move(inside(), mid(j)); frames(2)
  hold || release()
end

const t = K.code_picker(e)
handle() = K.page_band(e).handle
grip() = (h = handle(); (h[1] + h[3] / 2, h[2] + h[4] / 2))

"Drag the handle of the selected blocks to the height `y` of the window, and let go there"
drag_to(y) = begin
  x = grip()[1]
  press(grip()...)
  move(x, y); frames(1)
  move(x, y + 1); frames(1)
  release()
end

lines() = copy(b.lines)
reset!() = (K.edit!(b, (1, 0), K.line_end(b, length(b.lines)), start); b.caret = b.anchor = (5, 0); frames(3))

@testset "a click in the margin selects no blocks" begin
  press(margin(), mid(7)); release()
  @test K.block_selection(b) === nothing && !K.selecting(b) && b.caret[1] == 7
  @test handle() === nothing
end

@testset "a drag from the margin selects the blocks that its box touches" begin
  band(7, 9; hold=true)
  @test K.page_band(e).drawn
  @test K.block_selection(b) == (7, 9)
  @test K.selection(b) == ((7, 0), (9, length("Second paragraph.")))
  shot("band_drawn.png")
  # No handle while the box is drawn
  @test handle() === nothing
  # The box grows over the list, and the list is selected whole
  move(inside(), mid(11)); frames(2)
  @test K.block_selection(b) == (7, 12)
  # Back up, and the list isn't selected
  move(inside(), mid(7)); frames(2)
  @test K.block_selection(b) == (7, 7)
  move(inside(), mid(9)); frames(2)
  release()
  # The blocks stay selected, with a handle beside the first of them
  @test !K.page_band(e).drawn && K.block_selection(b) == (7, 9)
  @test handle() !== nothing && abs(handle()[2] - top_of(7)) < 12
  shot("band_selected.png")
end

@testset "a box that stays in the margin selects nothing" begin
  press(margin(), mid(9))
  move(margin() - 10, mid(11)); frames(2)
  @test K.page_band(e).drawn && K.block_selection(b) === nothing
  release()
  @test K.block_selection(b) === nothing
end

@testset "a selected block shows as it reads" begin
  # The table, the code and the board: none shows its markup, and the layout is what it was
  press(margin(), mid(7)); release()
  tall = [K.num(K.item(e, i).tall) for i in (14, 18, 22)]
  band(14, 22)
  @test K.block_selection(b) == (14, 23)
  @test [K.num(K.item(e, i).tall) for i in (14, 18, 22)] == tall
  shot("band_kinds.png")
  # One block of code by itself stays as it reads too
  band(19, 19)
  @test K.block_selection(b) == (18, 20) && !K.incode(b, 19)
  # And the front matter is never selected
  band(2, 5)
  @test K.block_selection(b) == (5, 5)
end

@testset "Esc and a click end the selection" begin
  band(7, 9)
  key(Keys.escape)
  @test K.block_selection(b) === nothing && !K.selecting(b) && handle() === nothing
  # Esc while the box is drawn stops the drag: the mouse then selects neither blocks nor text
  band(7, 9; hold=true)
  key(Keys.escape)
  move(inside(), mid(11)); frames(2)
  @test !K.page_band(e).drawn && !K.selecting(b)
  release()
  @test !K.selecting(b)
  band(7, 9)
  press(inside(), mid(25)); release()
  @test K.block_selection(b) === nothing && b.caret[1] == 25
end

@testset "⌫ takes the blocks away, with one of the empty lines" begin
  band(7, 9)
  key(Keys.backspace)
  @test lines()[5:8] == ["# Bands", "", "- one", "- two"]
  @test K.block_selection(b) === nothing
  K.undo!(b); frames(2)
  @test join(lines(), "\n") == start
  reset!()
end

@testset "⌘C copies the blocks" begin
  band(7, 9)
  K.copy_selection!(e)
  @test clipboard(w) == "First paragraph, with a [link](https://example.com).\n\nSecond paragraph."
  reset!()
end

@testset "the handle moves the blocks together" begin
  band(7, 9)
  # Down, to the gap between the list and the table
  move(grip()...); frames(1)
  press(grip()...)
  @test K.dragging(t)
  move(grip()[1], top_of(14) - 3); frames(2)
  shot("band_move.png")
  release()
  @test lines()[5:13] == ["# Bands", "", "- one", "- two", "", "First paragraph, with a [link](https://example.com).", "", "Second paragraph.", ""]
  # They stay selected in their new place
  @test K.block_selection(b) == (10, 12) && handle() !== nothing
  # One ⌘Z puts them back
  K.undo!(b); frames(2)
  @test join(lines(), "\n") == start
  # Several blocks go to no place beside a block: over the right quarter of the board, they go to the nearest gap
  reset!()
  band(7, 9)
  press(grip()...)
  r = rect(only(p for p in K.shown_parts(e) if p isa K.Block && p.first == 22))
  move(K.num(r.left + r.width) - 30, K.num(r.top + r.height) - 4); frames(2)
  release()
  @test !any(startswith("```columns"), lines())
  @test lines()[end-6:end] == ["```", "", "First paragraph, with a [link](https://example.com).", "", "Second paragraph.", "", "Last words."]
  K.undo!(b); frames(2)
  reset!()
end

@testset "one selected block goes beside another, as a block with a line round it does" begin
  band(9, 9)
  @test K.block_selection(b) == (9, 9)
  press(grip()...)
  @test K.block_drag(e).sides
  r = rect(only(p for p in K.shown_parts(e) if p isa K.Block && p.first == 7))
  move(K.num(r.left + r.width) - 20, K.num(r.top + r.height / 2)); frames(2)
  release()
  @test lines()[5:13] == ["# Bands", "", "```columns", "2", "```", "", "First paragraph, with a [link](https://example.com).", "", "Second paragraph."]
  @test K.block_selection(b) == (13, 13)
  K.undo!(b); frames(2)
  reset!()
end

hover() = K.block_hover(e).at
"The middle of the handle of the block under the mouse"
hover_grip() = (h = hover()[1]; (h[1] + h[3] / 2, h[2] + h[4] / 2))

@testset "the block under the mouse has a handle, which selects it and moves it" begin
  press(inside(), mid(25)); release()
  # Over the second paragraph, the handle is in the margin, level with its line
  move(inside(), mid(9)); frames(2)
  @test hover() !== nothing && hover()[2:3] == (9, 9)
  @test abs(hover_grip()[2] - mid(9)) < 3 && hover_grip()[1] < K.num(e.origin[1])
  shot("hover_handle.png")
  # It stays while the mouse goes left onto it, and over the list it's the list's
  move(hover_grip()...); frames(2)
  @test hover() !== nothing && hover()[2:3] == (9, 9)
  move(inside(), mid(12)); frames(2)
  @test hover()[2:3] == (11, 12)
  # The front matter has none, nor has the room between two blocks
  move(inside(), mid(2)); frames(2)
  @test hover() === nothing
  move(inside(), (bottom_of(7) + top_of(9)) / 2); frames(2)
  @test hover() === nothing
  # It goes when you type, until the mouse moves
  move(inside(), mid(9)); frames(2)
  b.caret = b.anchor = (25, 11); K.type!(e, "!"; typing=true); frames(2)
  @test hover() === nothing
  move(inside() + 1, mid(9)); frames(2)
  @test hover() !== nothing
  K.undo!(b); frames(2)
  move(inside(), mid(9)); frames(2)
  # A press on it selects the block. Let go with no move, and the block stays where it is.
  press(hover_grip()...)
  @test K.block_selection(b) == (9, 9) && K.dragging(t)
  release()
  @test K.block_selection(b) == (9, 9) && join(lines(), "\n") == start
  # Nor does it move with a move of the mouse that's too small to be a drag
  frames(2); g = grip()
  press(g...); move(g[1] + 2, g[2] + 2); frames(2); release()
  @test K.block_selection(b) == (9, 9) && join(lines(), "\n") == start
  # The block that's selected has the selection's handle, and no other
  move(inside(), mid(9)); frames(2)
  @test hover() === nothing && handle() !== nothing
  # ⌫ takes the selected block away
  key(Keys.backspace)
  @test lines()[7:9] == ["First paragraph, with a [link](https://example.com).", "", "- one"]
  K.undo!(b); frames(2)
  reset!()
  # A drag of the handle moves the block: the list goes in front of the first paragraph
  move(inside(), mid(11)); frames(2)
  g = hover_grip()   # the handle of the block under the mouse doesn't show during a drag
  press(g...)
  move(g[1], top_of(7) - 3); frames(2)
  release()
  @test lines()[5:12] == ["# Bands", "", "- one", "- two", "", "First paragraph, with a [link](https://example.com).", "", "Second paragraph."]
  @test K.block_selection(b) == (7, 8)
  K.undo!(b); frames(2)
  reset!()
end

@testset "a move of several blocks in a page with columns" begin
  doc = ["# Columns", "", "```columns", "2", "```", "", "Left words.", "", "Right words.", "", "---", "", "Under one.", "", "Under two.", "", "End."]
  ks = K.classify(doc)
  gs = K.Columns.groups(doc, ks, alone=i -> false)
  @test length(gs) == 1 && gs[1].spans == [7:7, 9:9]
  under(drop) = K.Drop(:gap, drop, true, false, 0.0, 0.0, 0.0)
  # Two plain blocks go to the gap after the last block
  got = K.rearranged(doc, ks, gs, 13, 15, under(17))
  @test last.(got)[11:end] == ["---", "", "End.", "", "Under one.", "", "Under two."]
  # And to the gap in front of the group of columns, which stays as it is
  got = K.rearranged(doc, ks, gs, 13, 15, K.Drop(:gap, 3, false, false, 0.0, 0.0, 0.0))
  @test last.(got)[1:13] == ["# Columns", "", "Under one.", "", "Under two.", "", "```columns", "2", "```", "", "Left words.", "", "Right words."]
  # A whole group goes with its `columns` block, and keeps its columns
  got = K.rearranged(doc, ks, gs, 3, 9, under(17))
  @test last.(got)[end-6:end] == ["```columns", "2", "```", "", "Left words.", "", "Right words."]
  # Both columns without their `columns` block can't go: the block would be left with nothing
  @test K.rearranged(doc, ks, gs, 7, 9, under(17)) === nothing

  # In the window, a box over both columns selects the group with its `columns` block
  K.edit!(b, (1, 0), K.line_end(b, length(b.lines)), join(doc, "\n")); b.caret = b.anchor = (1, 0); frames(4)
  press(margin(), mid(7) - 4)
  move(margin() + 20, mid(7)); frames(1)
  move(K.num(e.origin[1] + e.width) - 30, mid(7) + 4); frames(2)
  @test K.block_selection(b) == (3, 9)
  shot("band_columns.png")
  release()
  # Its handle is beside the first column, and moves the group under the last block
  @test handle() !== nothing && abs(handle()[2] - top_of(7)) < 12
  press(grip()...)
  move(grip()[1], bottom_of(17) + 6); frames(2)
  release()
  @test lines() == ["# Columns", "", "---", "", "Under one.", "", "Under two.", "", "End.", "", "```columns", "2", "```", "", "Left words.", "", "Right words."]
  @test K.block_selection(b) == (11, 17)
  K.undo!(b); frames(2)
  @test lines() == doc
  # A box over the left column only selects that column's block
  band(7, 7)
  @test K.block_selection(b) == (7, 7)
end
