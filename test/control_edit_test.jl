# Tests for a change to the page's text that a control makes, like a slider
# or a radio button of a `ui` block that sets a value the page gives: the
# caret and the page stay where they are, as the person didn't click in the
# text. See `edit!` with `keep_caret`, and `set_page_given!` in code/givers.jl.
# Run them with `KIP_FROZEN=1 julia -O0 --project=. test/control_edit_test.jl`.
# They use a window that isn't on the screen.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
const (; frames) = drive()

@testset "edit! with keep_caret leaves the caret with its text" begin
  path = joinpath(dir, "lines.md")
  write(path, "one two three\nfour five\n")
  b = K.load(path)
  # A caret before the change stays where it is
  b.caret = b.anchor = (1, 3)
  K.edit!(b, (2, 0), (2, 4), "FOUR!"; keep_caret=true)
  @test b.lines[2] == "FOUR! five" && b.caret == (1, 3) && b.anchor == (1, 3)
  # A selection after the change, on the same line, moves with its text
  b.anchor, b.caret = (2, 6), (2, 10)
  K.edit!(b, (2, 0), (2, 5), "4"; keep_caret=true)
  @test b.lines[2] == "4 five" && (b.anchor, b.caret) == ((2, 2), (2, 6))
  # Without it, the caret goes after the new text, as it does for typing
  K.edit!(b, (1, 0), (1, 3), "ONE")
  @test b.caret == (1, 3) && b.anchor == (1, 3)
  # ⌘Z puts back the text, and the caret where it was before the change
  b.caret = b.anchor = (1, 0)
  K.edit!(b, (2, 0), (2, 1), "40"; keep_caret=true)
  b.caret = b.anchor = (1, 5)
  K.undo!(b)
  @test b.lines[2] == "4 five" && b.caret == (1, 0)
end

"A window that isn't on the screen, on a page with `text` in it"
window(text; name="page.md") = begin
  path = joinpath(dir, name)
  write(path, text)
  e = K.build_editor(path)
  e.right = false   # the outline at the right of the page is not part of these tests
  w = Window(e, size=(1400px, 800px))
  frame(w); frame(w)
  K.focus(e)
  e, w
end

const filler = join(("Paragraph $k of the page, with enough words in it to take a line or two of the window." for k in 1:40), "\n\n")

@testset "a value set by a control leaves the caret and the page where they are" begin
  e, w = window("# Ship\n\n" * filler * "\n\nThe hull is !`custom_length = 34m` long.\n\n" * filler)
  i = findfirst(contains("custom_length"), e.buf.lines)
  # The caret is at the top of the page, where the controls are, and the sum is far below
  e.buf.caret = e.buf.anchor = (1, 2); K.touch!(e); frames(w)
  @test e.scroll.offset == 0px
  caret = e.buf.caret
  @test K.set_page_given!(e, "custom_length", "40")
  frames(w)
  @test e.buf.lines[i] == "The hull is !`custom_length = 40m` long."
  @test e.buf.caret == caret && e.buf.anchor == caret
  @test e.scroll.offset == 0px
  # The page is scrolled down to its middle, away from both the caret and the sum
  e.scroll.offset = K.item(e, i).top - 1000px
  frames(w)
  before = e.scroll.offset
  @test before > 500px
  @test K.set_page_given!(e, "custom_length", "41")
  frames(w)
  @test e.buf.lines[i] == "The hull is !`custom_length = 41m` long."
  @test e.buf.caret == caret && e.scroll.offset == before
end
