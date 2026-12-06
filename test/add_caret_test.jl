# Tests for the commands that add a caret on the line above or below each
# caret. See `add_carets!` in window/commands.jl. Run them with
# `julia -O0 --project=. test/add_caret_test.jl`. They use windows that aren't
# on the screen.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window KeyPress Keys onkey Typed ontype
@use "github.com/jkroso/UI.jl"...
@use "./drive" drive

const dir = mktempdir()
# The settings that these tests keep go to a file of their own, not to the one that Ladder uses
K.SETTINGS_FILE[] = joinpath(dir, "settings")

"A window that isn't on the screen, on a file with `text` in it"
window(text; name="notes.txt", size=(900px, 700px)) = begin
  path = joinpath(dir, name)
  write(path, text)
  e = K.build_editor(path)
  w = Window(e, size=size)
  frame(w); frame(w)
  K.focus(e)
  e, w
end

const (; key, click, press, at, release) = drive()
const cmd, ctrl, opt, shift = Keys.cmd, Keys.ctrl, Keys.opt, Keys.shft
caret!(e, w, line, col=0) = (e.buf.caret = e.buf.anchor = (line, col); K.touch!(e); frame(w))
above(w) = key(w, Keys.up, ctrl, shift)
below(w) = key(w, Keys.down, ctrl, shift)
type(w, text) = (foreach(c -> ontype(w, Typed(c, w)), text); frame(w))
"Every selection of the buffer `b`, from the top of the file"
spans(b) = sort([K.selection(b); [minmax(s...) for s in K.others(b)]])
"The place of every caret of `b`, from the top of the file"
carets(b) = sort([b.caret; last.(K.others(b))])

@testset "⌃⇧↓ adds a caret on the line below, and ⌃⇧↑ on the line above" begin
  e, w = window("one two\nthree four\nfive six\nseven eight")
  b = e.buf
  caret!(e, w, 2, 3)
  below(w)
  @test carets(b) == [(2, 3), (3, 3)] && b.caret == (3, 3)   # the new caret is the main one, so the page shows it
  below(w)
  @test carets(b) == [(2, 3), (3, 3), (4, 3)] && b.caret == (4, 3)
  below(w)                                                    # the file has no line under its last
  @test carets(b) == [(2, 3), (3, 3), (4, 3)]
  above(w)                                                    # the column of carets grows at its top
  @test carets(b) == [(1, 3), (2, 3), (3, 3), (4, 3)] && b.caret == (1, 3)
  above(w)
  @test length(carets(b)) == 4
  @test spans(b) == [(c, c) for c in carets(b)]               # each is a caret, with nothing selected
  # What's typed goes in at each of them, and one ⌘Z takes it all back
  type(w, "x")
  @test b.lines == ["onex two", "thrxee four", "fivxe six", "sevxen eight"]
  key(w, Keys.right, cmd)
  type(w, "!")
  @test b.lines == ["onex two!", "thrxee four!", "fivxe six!", "sevxen eight!"]
  key(w, Keys.z, cmd); key(w, Keys.z, cmd)
  @test b.lines == ["one two", "three four", "five six", "seven eight"] && length(carets(b)) == 4
  # Escape leaves the caret that was there first
  key(w, Keys.escape)
  @test isempty(K.others(b)) && (b.anchor, b.caret) == ((2, 3), (2, 3))
  # A key that isn't done at each caret, like ⌘↓, leaves one caret
  below(w)
  @test length(carets(b)) == 2
  key(w, Keys.down, cmd)
  @test isempty(K.others(b)) && b.caret == (4, 11)
end

@testset "↑ and ↓ move every caret" begin
  e, w = window("abcdefgh
abc
abcdefgh
abcdefgh
abcdefgh")
  b = e.buf
  caret!(e, w, 1, 6)
  below(w)
  @test carets(b) == [(1, 6), (2, 3)]
  key(w, Keys.down)
  @test carets(b) == [(2, 3), (3, 6)] && b.caret == (3, 6)   # the main caret is still the lower one
  key(w, Keys.down)                              # the caret that was on the short line is back in its column
  @test carets(b) == [(3, 6), (4, 6)]
  key(w, Keys.up); key(w, Keys.up)
  @test carets(b) == [(1, 6), (2, 3)]
  below(w)                                       # another caret goes under them, in the same column
  @test carets(b) == [(1, 6), (2, 3), (3, 6)]
  # What's typed still goes in at each of them
  key(w, Keys.down)
  type(w, "!")
  @test b.lines == ["abcdefgh", "abc!", "abcdef!gh", "abcdef!gh", "abcdefgh"]
  # ⇧ with ← or → grows the selection at each caret
  key(w, Keys.z, cmd)
  key(w, Keys.escape)
  caret!(e, w, 2, 2)
  below(w)
  key(w, Keys.right, shift)
  @test spans(b) == [((2, 2), (2, 3)), ((3, 2), (3, 3))]
  # ⇧↓ takes the upper selection as far as the lower one starts, so they become one selection, with the caret at its end
  key(w, Keys.down, shift)
  @test spans(b) == [((2, 2), (4, 3))] && (b.anchor, b.caret) == ((2, 2), (4, 3))
  key(w, Keys.down, shift)
  @test spans(b) == [((2, 2), (5, 3))] && isempty(K.others(b))
  # ⇧↑ does the same the other way, and the caret is at the top
  key(w, Keys.escape)
  caret!(e, w, 3, 4)
  below(w)
  key(w, Keys.up, shift)
  @test spans(b) == [((2, 3), (4, 4))] && (b.anchor, b.caret) == ((4, 4), (2, 3))
  # Selections that only come nearer stay apart
  caret!(e, w, 3, 1)
  below(w)
  key(w, Keys.right, shift); key(w, Keys.right, shift)
  @test spans(b) == [((3, 1), (3, 3)), ((4, 1), (4, 3))]
  # Carets that come to the same place are one caret
  key(w, Keys.escape)
  caret!(e, w, 1, 0)
  below(w)
  key(w, Keys.up)
  @test isempty(K.others(b)) && b.caret == (1, 0)
  # On the file's last line, ↓ takes a caret to the end of the line, and the carets above it still come down
  caret!(e, w, 4, 2)
  below(w)
  key(w, Keys.down)
  @test carets(b) == [(5, 2), (5, 8)]
end

@testset "a caret on a short line doesn't move the carets under it to the left" begin
  e, w = window("abcdefgh\nabc\n\nabcdefgh\nabcdefgh")
  b = e.buf
  caret!(e, w, 1, 6)
  below(w); below(w); below(w)
  @test carets(b) == [(1, 6), (2, 3), (3, 0), (4, 6)]
  # After the carets moved, each goes on from where it is
  key(w, Keys.left, cmd)
  @test carets(b) == [(1, 0), (2, 0), (3, 0), (4, 0)]
  below(w)
  @test carets(b) == [(1, 0), (2, 0), (3, 0), (4, 0), (5, 0)]
end

@testset "a selection in a line gets the same columns of the next line" begin
  e, w = window("- [x] one\n- [x] two\n\n- [x] three")
  b = e.buf
  b.anchor, b.caret = (1, 3), (1, 4)
  K.touch!(e); frame(w)
  below(w)
  @test spans(b) == [((1, 3), (1, 4)), ((2, 3), (2, 4))] && (b.anchor, b.caret) == ((2, 3), (2, 4))
  below(w)                                       # the empty line has no such columns, so it gets a caret
  @test spans(b) == [((1, 3), (1, 4)), ((2, 3), (2, 4)), ((3, 0), (3, 0))]
  below(w)                                       # under that caret, a line gets a caret too, where the selection ends
  @test last(spans(b)) == ((4, 4), (4, 4))
  key(w, Keys.escape)
  @test (b.anchor, b.caret) == ((1, 3), (1, 4))
  below(w)
  type(w, "o")
  @test b.lines == ["- [o] one", "- [o] two", "", "- [x] three"]
end

@testset "each of the places that ⌘D selected gets a caret, and a line with a caret gets no other" begin
  e, w = window("cat dog\n1234567\ncat dog\n1234567\nend")
  b = e.buf
  caret!(e, w, 1, 1)
  key(w, Keys.d, cmd); key(w, Keys.d, cmd)
  @test spans(b) == [((1, 0), (1, 3)), ((3, 0), (3, 3))]
  below(w)
  @test spans(b) == [((1, 0), (1, 3)), ((2, 0), (2, 3)), ((3, 0), (3, 3)), ((4, 0), (4, 3))]
  @test (b.anchor, b.caret) == ((4, 0), (4, 3))
  below(w)                                       # only the last of them has a free line under it
  @test length(spans(b)) == 5 && last(spans(b)) == ((5, 0), (5, 3))
end

@testset "the VS Code bundle has ⌘⌥↑ and ⌘⌥↓ too" begin
  e, w = window("one\ntwo\nthree")
  b = e.buf
  K.bundle!(e, "VS Code")
  caret!(e, w, 2, 1)
  key(w, Keys.down, cmd, opt)
  key(w, Keys.up, cmd, opt)
  @test carets(b) == [(1, 1), (2, 1), (3, 1)]
  K.bundle!(e, "Ladder")
  caret!(e, w, 2, 1)
  key(w, Keys.down, cmd, opt)                    # in the bundle called Ladder, those keys add no caret
  @test isempty(K.others(b))
  below(w)
  @test carets(b) == [(2, 1), (3, 1)]
  # The commands are in the palette's list
  @test K.palette_name(:add_caret_above) == "Add Caret Above" && haskey(K.COMMANDS, :add_caret_below)
end

@testset "in a Markdown page, a caret goes where ↓ takes the caret" begin
  long = join(("word$n" for n in 1:60), " ")
  e, w = window("# Title\n\n- one\n- two\n\n$long\n\n| A | B |\n|---|---|\n| 1 | 2 |", name="page.md", size=(500px, 700px))
  b = e.buf
  caret!(e, w, 3, 4)
  below(w)
  @test carets(b) == [(3, 4), (4, 4)]
  type(w, "!")
  @test b.lines[3:4] == ["- on!e", "- tw!o"]
  # A paragraph that takes several lines of the screen gets a caret on its next line of the screen
  caret!(e, w, 6, 3)
  below(w); below(w)
  @test length(carets(b)) == 3 && all(c -> c[1] == 6, carets(b))
  @test issorted(last.(carets(b))) && allunique(carets(b))
  # ↓ under a table that ends the page starts a new line. The command adds no line there, and no caret.
  caret!(e, w, 10, 2)
  lines, version, undos = copy(b.lines), b.version, length(b.undo)
  key(w, Keys.z, cmd)                            # so that there's something to do again
  redos = length(b.redo)
  caret!(e, w, 10, 2)
  version = b.version
  below(w)
  @test isempty(K.others(b)) && b.caret == (10, 2)
  @test b.version == version && length(b.redo) == redos && length(b.lines) == 10
  above(w)                                       # the row above the line of dashes
  @test carets(b) == [(8, 2), (10, 2)]
end

@testset "a block that shows as one thing gets no caret" begin
  e, w = window("one\n\n```d2\na -> b\n```\n\ntwo", name="diagram.md")
  b = e.buf
  caret!(e, w, 1, 1)
  below(w)
  @test carets(b) == [(1, 1), (2, 0)]
  below(w)
  @test carets(b) == [(1, 1), (2, 0)]
end

@testset "a click with ⌥ held adds a caret, and a click on a caret takes it away" begin
  e, w = window("one two three\n\nfour five six\n\nseven eight nine", name="clicks.md")
  b = e.buf
  "The place in the window of the place `p` in the text"
  point(p) = (it = K.item(e, p[1]); (e.origin[1] + K.spot(it.content, p[2])[2] + 1px, e.origin[2] + it.top + it.tall / 2))
  caret!(e, w, 1, 2)
  click(w, point((3, 5)), opt)
  @test carets(b) == [(1, 2), (3, 5)] && b.caret == (3, 5)
  click(w, point((5, 6)), opt)
  @test carets(b) == [(1, 2), (3, 5), (5, 6)]
  type(w, "!")
  @test b.lines == ["on!e two three", "", "four !five six", "", "seven !eight nine"]
  # A click with ⌥ on a caret that's there takes that caret away, and a move of the mouse then drags no other caret
  press(w, point((3, 6)), opt); at(w, point((3, 9))); release(w, opt)
  @test spans(b) == [((1, 3), (1, 3)), ((5, 7), (5, 7))]
  # The last caret stays
  click(w, point((1, 3)), opt)
  @test spans(b) == [((5, 7), (5, 7))]
  click(w, point((5, 7)), opt)
  @test spans(b) == [((5, 7), (5, 7))]
  # A drag with ⌥ held selects text at the new caret, and the caret that was there stays
  press(w, point((3, 0)), opt); at(w, point((3, 4))); release(w, opt)
  @test spans(b) == [((3, 0), (3, 4)), ((5, 7), (5, 7))]
  # A second click with ⌥ selects the word there, as a second click does
  click(w, point((1, 5)), opt)
  e.clicked = (time(), e.clicked[2], e.clicked[3])   # the second click comes at once, however long the first took to draw
  click(w, point((1, 5)), opt)
  @test spans(b) == [((1, 5), (1, 8)), ((3, 0), (3, 4)), ((5, 7), (5, 7))]
  # A click without ⌥ leaves one caret
  click(w, point((1, 0)))
  @test isempty(K.others(b)) && (b.anchor, b.caret) == ((1, 0), (1, 0))
  # ⌥ with a click on a block that shows as one thing is the block's own, and adds no caret there
  e, w = window("one\n\n```d2\na -> b\n```\n\ntwo", name="clicked-diagram.md")
  b = e.buf
  caret!(e, w, 1, 1)
  it = K.item(e, 3)
  click(w, (e.origin[1] + 40px, e.origin[2] + it.top + it.tall / 2), opt)
  @test isempty(K.others(b))
end
