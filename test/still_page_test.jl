# Tests that a page which doesn't change isn't drawn again, and that what does change is.
# Run with `KIP_FROZEN=1 julia -O0 --project=. test/still_page_test.jl`. Nothing opens on the screen.

@use Test: @testset, @test
@use "../main" => K
@use "../blocks/result_block" => Results
@use "../code/givers" => Givers
@use "../code/page_import" => Imports
@use "github.com/jkroso/MiniFB.jl" Window MouseMove Keys onmouse
@use "github.com/jkroso/UI.jl" px frame_stats focus rect
@use "github.com/jkroso/UI.jl/Interface/draw" frame
@use "github.com/jkroso/UI.jl/Interface/draw" => Draw
@use "github.com/jkroso/UI.jl/Interface/abstract" skipping
@use GeometryBasics: Vec2
@use "./drive" drive
const HOLD_CMD = Sys.isapple() ? Keys.cmd : Keys.ctrl   # ⌘, which is Ctrl on Windows and Linux

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
K.PLACE_FILE[] = joinpath(dir, "place")
K.RUN_WAIT[] = Inf   # a sum's value is there when the frame that asked for it ends

"Open a page that says `text`, in a window that isn't on the screen, and run `f` with its editor, its window and its driver"
with_page(f, name, text; size=(900px, 700px)) = begin
  path = joinpath(dir, name)
  write(path, text)
  e = K.build_editor(path)
  w = Window(e; size)
  try
    d = drive(w, frames=1)
    d.frames(6)
    f(e, w, d)
  finally
    close(w)
  end
end

"Forget what the window shows, so that its next frame paints all of it"
redraw_all!(w) = delete!(Draw._snaps, objectid(w))

"The share of the window that the last frame painted"
painted(w) = frame_stats(w).dirty_area

"True when the window shows what it would if all of it were drawn afresh, but for `most` points that differ by a hair"
right(e, w; most=40, hair=4) = begin
  e.glide = false   # a caret on its way, or one that blinks, would be in another place in the second frame
  # A slow frame can draw the caret in the other half of its blink than it meant to, so it's drawn off and on again
  e.blink = time() - 0.75; frame(w)
  e.blink = time()
  shown = copy(frame(w))
  saved = skipping[]
  fresh = try
    skipping[] = false
    empty!(e.flows)
    e.blink = time()
    copy(frame(w))
  finally
    skipping[] = saved
  end
  frame(w)
  bytes(p) = reinterpret(NTuple{4,UInt8}, reinterpret(UInt32, p))
  apart = [maximum(abs.(Int.(bytes(shown[i])) .- Int.(bytes(fresh[i])))) for i in eachindex(shown) if shown[i] != fresh[i]]
  # Skia can round a colour one step up or down where the edge of what's drawn again is in another place
  isempty(apart) || maximum(apart) <= 1 || (length(apart) <= most && maximum(apart) <= hair)
end

at_words(e, line, col) = begin
  it = K.item(e, line)
  k, x = K.spot(it.content, col)
  (K.num(e.origin[1] + x), K.num(e.origin[2] + it.top + K.line_top(it.content, k) + it.content.lines[k].high / 2))
end

const WORDS = """
# A page

Some words, and [a link](https://example.com) in them, with \$x^2 + y^2\$ as well.

\$\$\\int_0^1 f(x) dx\$\$

- [ ] One thing to do
- [x] Another thing

The last line of words.
"""

@testset "a mouse that moves over the page draws nothing of it again" begin
  with_page("words.md", WORDS) do e, w, (; at, frames)
    e.buf.reading = true
    at((400, 600)); frames(3)
    for x in 300:20:420
      at((x, 600))
      @test painted(w) == 0
    end
    @test right(e, w)
  end
end

@testset "the marks of the thing under the mouse come and go, and the rest of the page isn't drawn again" begin
  table(rows) = "| Part | Mass |\n|---|---|\n" * join("| $r | $(length(r)) kg |\n" for r in rows)
  text = "# Parts\n\n" * table(("Bolt", "Nut", "Plate")) * "\nSome words.\n\n" * table(("Nut", "Washer", "Bolt")) * "\n" * join(("Line $i of the page.\n" for i in 1:60), "\n")
  with_page("marks.md", text) do e, w, (; at, frames)
    e.buf.reading = true; frames(2)
    "The middle of row `r` of the table that starts at `line`"
    row(line, r) = (it = K.item(e, line); (_, top, high) = K.named_rows(e, it)[r]; (K.num(e.origin[1]) + 40, K.num(e.origin[2] + it.top + top + high / 2)))
    first_table, second = findall(startswith("| Part"), e.buf.lines)
    at((60, 650)); frames(2)
    @test isempty(K.pointed_marks(e))
    at(row(first_table, 1)); frames(1)
    @test length(K.pointed_marks(e)) == 1      # the Bolt of the second table
    @test right(e, w)
    at(row(first_table, 1) .+ (30, 0))
    @test painted(w) < 0.1
    # Another row marks another place. Only the two marks, and what the row itself shows, are drawn again.
    at(row(first_table, 2))
    @test 0 < painted(w) < 0.3 && length(K.pointed_marks(e)) == 1
    @test right(e, w)
    # The page scrolls under the mouse, over rows of both tables and past them
    for y in 20px:20px:600px
      e.scroll.offset = y; frames(1)
      @test painted(w) < 0.3
      @test right(e, w, hair=8)
    end
    @test isempty(K.pointed_marks(e))
  end
end

@testset "with ⌘ held, the mark on a link comes and goes with the mouse" begin
  with_page("link.md", WORDS) do e, w, (; at, frames)
    focus(e)
    at((400, 640)); frames(2)
    w.keys |= HOLD_CMD
    frames(2)
    link = findfirst("a link", e.buf.lines[3])[1]
    on = at_words(e, 3, link + 1)
    at(on)
    @test K.cmd_words(e, w.mouse) !== nothing
    @test painted(w) > 0
    @test right(e, w)
    at((400, 640))
    @test painted(w) > 0
    @test right(e, w)
    w.keys ⊻= HOLD_CMD
    frames(2)
    @test right(e, w)
  end
end

@testset "a page scrolled and typed in looks as it would if it were drawn afresh" begin
  with_page("long.md", WORDS * "\n" * join(("Line $i with \$a_{$i}\$ in it.\n\n- [ ] Task $i\n" for i in 1:60), "\n")) do e, w, (; typed, key, frames)
    focus(e)
    e.scroll.offset = 300px; frames(2)
    @test right(e, w)
    e.scroll.offset = 240px; frames(1)
    @test right(e, w)
    e.scroll.offset = 0px; frames(2)
    e.buf.caret = e.buf.anchor = (3, 4)
    typed("ab"); frames(1)
    @test right(e, w)
    key(Keys.backspace); frames(30)
    @test right(e, w)
  end
end

@testset "a line with sums is laid out again only when one of them shows something else" begin
  with_page("sums.md", "One is !`a = 2` here.\n\nTwice that is !`2a`.\n\nOther words.\n") do e, w, (; typed, frames)
    focus(e)
    text(i) = join(s.text for l in K.item(e, i).content.lines for s in l.segs)
    for _ in 1:200
      occursin("4", text(3)) && break
      sleep(0.01); frames(1)
    end
    @test occursin("4", text(3))
    before = K.item(e, 3).content
    e.buf.caret = e.buf.anchor = (5, 0)
    typed("x"); frames(2)
    @test K.item(e, 3).content === before
    two = findfirst('2', e.buf.lines[1]) - 1
    K.edit!(e.buf, (1, two), (1, two + 1), "7")
    for _ in 1:200
      occursin("14", text(3)) && break
      sleep(0.01); frames(1)
    end
    @test occursin("14", text(3))
    @test right(e, w)
  end
end

@testset "each part of a page is given the names over it, whichever asks first" begin
  text = """
  !`width = 3`

  ```sheet
  a = 1
  b = a + width
  ```

  !`high = 4`

  ```sheet
  c = b * high
  ```

  !`last = c`
  """
  with_page("names.md", text) do e, w, d
    fresh(upto, sums) = (empty!(e.flows); Givers.given_and_sums(e, upto, sums))
    lines = (1, 3, 8, 10, 14, length(e.buf.lines) + 1)
    for sums in (true, false), order in (lines, reverse(lines), (8, 1, 14, 3, 14, 10))
      want = Dict(n => fresh(n, sums) for n in lines)
      empty!(e.flows)
      for n in order
        @test Givers.given_and_sums(e, n, sums) == want[n]
      end
    end
    empty!(e.flows)
    @test first.(Givers.given_and_sums(e, 9, true)[1]) == ["width", "a", "b", "high"]
    # What one caller does to its list doesn't change the next one's
    push!(Givers.given_and_sums(e, 9, true)[1], ("odd", "1"))
    @test !("odd" in first.(Givers.given_and_sums(e, 14, true)[1]))
    @test Givers.sum_name("farm = 2GW") === :farm && Givers.sum_name("2GW") === nothing && Givers.sum_name("a[1] = 2") === nothing
  end
end

@testset "a run of the page's code is counted" begin
  with_page("runs.md", "Words.\n") do e, w, d
    n = Results.code_runs(e)
    @test Results.code_runs(e) == n
    Results.count_run!(e.buf.path)
    @test Results.code_runs(e) == n + 1
    Results.count_run!(joinpath(dir, "another.md"))
    @test Results.code_runs(e) == n + 1
    @test Imports.imports_changed(e.buf.path) == Imports.imports_changed(e.buf.path) == 0
  end
end

@testset "the command palette over a page with a table paints only what changes" begin
  text = "# Parts\n\n" * join(("Line $i of the page.\n" for i in 1:30), "\n") * "\n| part | cost |\n| --- | --- |\n" * join(("| bolt $i | $i |" for i in 1:12), "\n") * "\n"
  with_page("palette.md", text) do e, w, d
    K.toggle_palette!(e)
    @test e.popup == :commands
    settle() = for _ in 1:12; frame(w); sleep(0.05); end   # it slides up and down
    settle()
    # The bar's own caret blinks, so a frame can paint that much
    @test maximum((frame(w); painted(w)) for _ in 1:10) < 0.4 && minimum((frame(w); painted(w)) for _ in 1:10) == 0
    for _ in 1:3
      d.key(Keys.down); d.frames(3)
      shown = copy(frame(w))
      redraw_all!(w)
      apart = count(shown .!= frame(w))
      # The caret can blink between the two, and Skia smooths a corner that the edge of a painted part cuts through its own way
      @test apart < 400
    end
    K.toggle_palette!(e)
    settle()
    @test e.popup != :commands && right(e, w)
  end
end
