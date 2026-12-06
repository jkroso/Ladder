# Tests for a click that a part of a live block takes, like a click on a
# button of a map: the page's caret goes, as it does after Escape, and ⌘Z of
# what the click changed doesn't scroll the page to where the caret was. See
# `ontaken` in page_mouse.jl. Nor does the page scroll to the caret when a block
# gives it new values, as a survey does after each change. Run them with `KIP_FROZEN=1 julia -O0 --project=. test/caret_cleared_test.jl`.
# They click in a window that isn't on the screen.

@use Test: @test, @testset
@use "../main" => K
@use "./map_fake" => Fake
@use "github.com/jkroso/MiniFB.jl" Window KeyPress KeyRelease MouseMove Keys onkey onmouse
@use "github.com/jkroso/UI.jl" rect frame
@use "./drive" drive middle
const px = K.px
const M = K.Maps

M.HELPER[] = Fake.helper
M.FINDER[] = Fake.finder
M.OPENER[] = Fake.opener
Fake.fresh!()
K.MEDIA_CACHE[] = mktempdir()

const WATTLE = "8 Wattle Street, Brunswick VIC 3056"
const dir = mktempdir()
const page = joinpath(dir, "job.md")
write(page, """
# The job

```map
$WATTLE
```

$(join(("Paragraph $i of the job's notes." for i in 1:80), "\n\n"))

| Item | Price |
|---|---|
| Paint | 42 |

The end.
""")

const e = K.build_editor(page)
e.right = false   # the outline at the right of the page is not part of these tests
const w = Window(e, size=(1000px, 900px))
const (; frames, click, typed, key) = drive(w)
frames()
K.focus(e)
view() = e.nodes[(:block, K.MAP, page, 1)]
button(name) = click(middle(rect(view().parts[(:button, name)])))
block() = (s = K.block_lines(e.buf, K.MAP, 1); e.buf.lines[s[1]+1:s[2]-1])
"The line of the page that holds `text`"
line(text) = findfirst(l -> occursin(text, l), e.buf.lines)
"Put the caret on line `i`, as a click there does, and then scroll the page back to its top"
caret_then_top!(i, col=0) = (e.buf.caret = e.buf.anchor = (i, col); K.touch!(e); frames(); e.scroll.offset = 0px; frames(3))
"The place in the window of the middle of what line `i` shows"
spot(i) = (it = K.item(e, i); (e.origin[1] + 40px, e.origin[2] + it.top + it.tall / 2))

@testset "a click on a button of a block takes the caret off the page" begin
  far = line("Paragraph 70")
  caret_then_top!(far, 4)
  @test !K.caretless(e.buf) && e.scroll.offset == 0px
  button(:in)
  @test block() == [WATTLE, "zoom: 16"]
  @test K.caretless(e.buf) && e.buf.reading && e.scroll.offset == 0px
  # The block isn't selected as a whole, as it is after a click that nothing in it takes
  @test K.picked(e.buf) === nothing
end

@testset "⌘Z of what the button changed leaves the page where it is" begin
  key(Keys.z, Keys.cmd)
  @test block() == [WATTLE]
  @test e.scroll.offset == 0px && K.caretless(e.buf)
  # ⌘⇧Z does it again, and the page stays too
  key(Keys.z, Keys.cmd, Keys.shft)
  @test block() == [WATTLE, "zoom: 16"]
  @test e.scroll.offset == 0px && K.caretless(e.buf)
  key(Keys.z, Keys.cmd)
  @test block() == [WATTLE] && e.scroll.offset == 0px
end

@testset "a click on the text puts the caret back" begin
  i = line("Paragraph 3 ")
  click(spot(i))
  @test !K.caretless(e.buf) && e.buf.caret[1] == i
end

@testset "⌘Z of what was typed still goes to the caret" begin
  far = line("Paragraph 70")
  e.buf.caret = e.buf.anchor = (far, 0); K.touch!(e); frames()
  typed("New words. ")
  @test startswith(e.buf.lines[far], "New words. ")
  e.scroll.offset = 0px; frames(3)
  # The button's change is taken back first, with no scroll. Then the typing is, and the page goes to it.
  button(:in)
  @test K.caretless(e.buf)
  key(Keys.z, Keys.cmd)
  @test block() == [WATTLE] && e.scroll.offset == 0px && K.caretless(e.buf)
  key(Keys.z, Keys.cmd)
  @test !startswith(e.buf.lines[far], "New words. ")
  @test !K.caretless(e.buf) && e.buf.caret[1] == far && e.scroll.offset > 0px
end

@testset "a selection goes with the caret" begin
  i = line("Paragraph 2 ")
  e.buf.anchor, e.buf.caret = (i, 0), (i, 9); K.touch!(e); frames()
  e.scroll.offset = 0px; frames(3)
  @test K.selecting(e.buf)
  button(:in)
  @test K.caretless(e.buf) && !K.selecting(e.buf)
  key(Keys.z, Keys.cmd)
  @test block() == [WATTLE]
end

@testset "a click with the caret already gone changes nothing more" begin
  @test K.caretless(e.buf)
  button(:in)
  @test block() == [WATTLE, "zoom: 16"] && K.caretless(e.buf)
  key(Keys.z, Keys.cmd)
  @test block() == [WATTLE] && e.scroll.offset == 0px
end

@testset "a button of the table's bar leaves the caret in the table" begin
  i = line("| Paint")
  e.buf.caret = e.buf.anchor = (i, 3); K.touch!(e); frames(3)
  rows = count(l -> startswith(l, "|"), e.buf.lines)
  click(middle(rect(e.nodes[(:table, :addrow)])))
  @test count(l -> startswith(l, "|"), e.buf.lines) == rows + 1
  @test !K.caretless(e.buf)
end

@testset "new values from a block leave the page where it is" begin
  far = line("Paragraph 70")
  caret_then_top!(far, 4)
  @test !K.caretless(e.buf) && e.scroll.offset == 0px
  # The page sees that what its blocks give has another version than the one it last worked with, as it does
  # after a design's mass or a survey's areas change
  seen = e.nodes[(:inline_seen, page)]
  e.nodes[(:inline_seen, page)] = (seen[1:4]..., seen[5] + 1)
  runs = K.sums_run[]
  frames(3)
  @test K.sums_run[] == runs + 1
  @test e.scroll.offset == 0px && e.buf.caret == (far, 4) && !K.caretless(e.buf)
end

# Components inside layouts like `Box(width(300px), Dropdown(...))` and
# `Column(Checkbox(...), ...)` — as on the settings pages — must also clear
# the caret when clicked so that typing (e.g. trying to search a dropdown)
# doesn't enter text where the caret was in the document.
const ui_page = joinpath(dir, "controls.md")
write(ui_page, """
# Controls

First paragraph of words.

```ui
Box(width(300px), Dropdown(options=["Menlo", "Monaco", "Source Code Pro"], selected=1))
```

```ui
Column(Alignment.Start, child_gap=8px,
  Checkbox(label="First option", checked=false),
  Checkbox(label="Second option", checked=true))
```

```ui
RadioGroup(labels=["One", "Two", "Three"], selected=1)
```

```ui
Slider(value=14, min=10, max=30, step=1)
```

Inline switch !`Toggle(on=false)` and inline menu !`Box(width(160px), Dropdown(options=["A", "B"], selected=1))` here.

$(join(("Extra paragraph $i." for i in 1:40), "\n\n"))
""")

const ue = K.build_editor(ui_page)
ue.right = false
const uw = Window(ue, size=(1000px, 900px))
const u = drive(uw)
u.frames()
K.focus(ue)

ui_line(text) = findfirst(l -> occursin(text, l), ue.buf.lines)
ui_caret!(i, col=0) = (ue.buf.caret = ue.buf.anchor = (i, col); K.touch!(ue); u.frames())

"Find the first SemanticUI node of type name `T` inside a Shown on `ue`"
find_ui(T::Symbol) = begin
  walk(n) = begin
    if n isa K.SemanticUI && nameof(typeof(n)) == T
      return n
    elseif n isa K.GeometricUI
      n.from isa K.SemanticUI && nameof(typeof(n.from)) == T && return n.from
      c = n.firstchild
      while c !== nothing
        found = walk(c)
        found === nothing || return found
        c = c.nextsibling
      end
    end
    nothing
  end
  for it in ue.layout
    it.content isa K.Live && it.content.node isa K.Shown || continue
    found = walk(it.content.node.value)
    found === nothing || return found
  end
  nothing
end

"Find the first SemanticUI node of type name `T` inside an inline Shown on line `i` of `ue`"
find_inline_ui(i::Int, T::Symbol) = begin
  walk(n) = begin
    if n isa K.SemanticUI && nameof(typeof(n)) == T
      return n
    elseif n isa K.GeometricUI
      n.from isa K.SemanticUI && nameof(typeof(n.from)) == T && return n.from
      c = n.firstchild
      while c !== nothing
        found = walk(c)
        found === nothing || return found
        c = c.nextsibling
      end
    end
    nothing
  end
  f = K.item(ue, i).content
  for vl in f.lines, seg in vl.segs
    seg.node === nothing && continue
    seg.node.node isa K.Shown || continue
    found = walk(seg.node.node.value)
    found === nothing || return found
  end
  nothing
end

@testset "clicking a Dropdown in a Box clears the caret so typing doesn't edit the document" begin
  para = ui_line("First paragraph")
  before = ue.buf.lines[para]
  ui_caret!(para, 5)
  @test !K.caretless(ue.buf)
  d = find_ui(:Dropdown)
  @test d !== nothing && rect(d) !== nothing
  u.click(middle(rect(d)))
  @test d.open
  @test K.caretless(ue.buf) && ue.buf.reading
  # Typing while the dropdown is open must not enter text into the document
  u.typed("monaco")
  @test ue.buf.lines[para] == before
  # Escape closes the menu and still leaves the page with no caret
  u.key(Keys.escape)
  @test !d.open && K.caretless(ue.buf)
  u.typed("z")
  @test ue.buf.lines[para] == before
end

@testset "clicking a Checkbox in a Column clears the caret" begin
  para = ui_line("First paragraph")
  before = ue.buf.lines[para]
  ui_caret!(para, 3)
  @test !K.caretless(ue.buf)
  cb = find_ui(:Checkbox)
  @test cb !== nothing && rect(cb) !== nothing
  was = cb.checked
  u.click(middle(rect(cb)))
  @test cb.checked != was
  @test K.caretless(ue.buf) && ue.buf.reading
  u.typed("abc")
  @test ue.buf.lines[para] == before
end

@testset "clicking a RadioGroup or Slider clears the caret" begin
  para = ui_line("First paragraph")
  before = ue.buf.lines[para]
  rg = find_ui(:RadioGroup)
  @test rg !== nothing && rect(rg) !== nothing
  ui_caret!(para, 2)
  r = rect(rg)
  u.click((K.num(r.left + r.width * 0.8), K.num(r.top + r.height / 2)))
  @test K.caretless(ue.buf) && ue.buf.reading
  u.typed("abc")
  @test ue.buf.lines[para] == before

  sl = find_ui(:Slider)
  @test sl !== nothing && rect(sl) !== nothing
  ui_caret!(para, 2)
  u.click(middle(rect(sl)))
  @test K.caretless(ue.buf) && ue.buf.reading
  u.key(Keys.escape)
  u.typed("abc")
  @test ue.buf.lines[para] == before
end

@testset "clicking an inline component clears the caret" begin
  para = ui_line("First paragraph")
  inline_line = ui_line("Inline switch")
  before = ue.buf.lines[para]

  tog = find_inline_ui(inline_line, :Toggle)
  @test tog !== nothing && rect(tog) !== nothing
  ui_caret!(para, 2)
  u.click(middle(rect(tog)))
  @test tog.on && K.caretless(ue.buf) && ue.buf.reading
  u.typed("abc")
  @test ue.buf.lines[para] == before

  dd = find_inline_ui(inline_line, :Dropdown)
  @test dd !== nothing && rect(dd) !== nothing
  ui_caret!(para, 2)
  u.click(middle(rect(dd)))
  @test dd.open && K.caretless(ue.buf) && ue.buf.reading
  u.typed("abc")
  @test ue.buf.lines[para] == before
  u.key(Keys.escape)
end

@testset "restyle with no caret doesn't scroll back to the old caret" begin
  far = ui_line("Extra paragraph 35.")
  ui_caret!(far, 0)
  ue.scroll.offset = 0px; u.frames(3)
  d = find_ui(:Dropdown)
  u.click(middle(rect(d)))
  @test K.caretless(ue.buf) && ue.scroll.offset == 0px
  K.restyle!(ue); u.frames(3)
  @test ue.scroll.offset == 0px && K.caretless(ue.buf)
  u.key(Keys.escape)
end
