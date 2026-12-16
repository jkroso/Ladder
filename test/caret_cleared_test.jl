# Tests for a click that a part of a live block takes, like a click on a
# button of a map: the block is selected, as a click on the rest of it selects
# it, and ⌘Z of what the click changed doesn't scroll the page to where the
# caret was. What code in a line of text made has no block, so a click on it
# takes the caret off the page, as Escape does. See `ontaken` in
# page_mouse.jl. Nor does the page scroll to the caret when a block gives it
# new values, as a survey does after each change. Run them with `KIP_FROZEN=1 julia -O0 --project=. test/caret_cleared_test.jl`.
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
"The lines of the map block, from its ``` to its ```"
map_lines() = K.block_lines(e.buf, K.MAP, 1)
"True when the map block is selected, with the page's caret on it as a whole"
map_picked() = !K.caretless(e.buf) && K.picked(e.buf) == map_lines()

@testset "a click on a button of a block selects the block" begin
  far = line("Paragraph 70")
  caret_then_top!(far, 4)
  @test !K.caretless(e.buf) && e.scroll.offset == 0px
  button(:in)
  @test block() == [WATTLE, "zoom: 16"]
  # The caret went from far down the page onto the block, and the page stayed where it was
  @test map_picked() && e.scroll.offset == 0px
end

@testset "⌘Z of what the button changed leaves the page where it is" begin
  key(Keys.z, Keys.cmd)
  @test block() == [WATTLE]
  @test e.scroll.offset == 0px && map_picked()
  # ⌘⇧Z does it again, and the page stays too
  key(Keys.z, Keys.cmd, Keys.shft)
  @test block() == [WATTLE, "zoom: 16"]
  @test e.scroll.offset == 0px && map_picked()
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
  @test map_picked()
  key(Keys.z, Keys.cmd)
  @test block() == [WATTLE] && e.scroll.offset == 0px && map_picked()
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
  @test map_picked() && !K.selecting(e.buf)
  key(Keys.z, Keys.cmd)
  @test block() == [WATTLE]
end

@testset "a click with the block already selected keeps it selected" begin
  @test map_picked()
  button(:in)
  @test block() == [WATTLE, "zoom: 16"] && map_picked()
  key(Keys.z, Keys.cmd)
  @test block() == [WATTLE] && e.scroll.offset == 0px
end

@testset "a click with ⌘ held selects the block too" begin
  far = line("Paragraph 70")
  caret_then_top!(far, 4)
  click(middle(rect(view().parts[(:button, :in)])), Keys.cmd)
  @test map_picked() && e.scroll.offset == 0px
  block() == [WATTLE] || key(Keys.z, Keys.cmd)
  @test block() == [WATTLE]
end

@testset "a page with no caret has one again, on the block, after a click on its button" begin
  key(Keys.escape)
  @test K.caretless(e.buf)
  button(:in)
  @test map_picked()
  key(Keys.z, Keys.cmd)
  @test block() == [WATTLE]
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
# `Column(Checkbox(...), ...)`, as on the settings pages, select their block
# when they're clicked, so that typing (as to search a dropdown) doesn't enter
# text where the caret was in the document. One in a line of text takes the
# caret off the page.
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

"True when the page of `ue` has its caret on the block that shows the node `n`"
ui_picked(n) = begin
  k = findfirst(it -> it.content isa K.Live && K.holds(it.content.node, n), ue.layout)
  k !== nothing && !K.caretless(ue.buf) && K.picked(ue.buf) == (ue.layout[k].first, ue.layout[k].last)
end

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

@testset "clicking a Dropdown in a Box selects its block, so typing doesn't edit the paragraph" begin
  para = ui_line("First paragraph")
  before = ue.buf.lines[para]
  ui_caret!(para, 5)
  @test !K.caretless(ue.buf)
  d = find_ui(:Dropdown)
  @test d !== nothing && rect(d) !== nothing
  u.click(middle(rect(d)))
  @test d.open
  @test ui_picked(d)
  # Typing while the dropdown is open must not enter text into the document
  lines = copy(ue.buf.lines)
  u.typed("monaco")
  @test ue.buf.lines == lines
  # Escape closes the menu and leaves its block selected
  u.key(Keys.escape)
  @test !d.open && ui_picked(d)
  u.typed("z")
  @test ue.buf.lines[para] == before
end

@testset "clicking a Checkbox in a Column selects its block" begin
  para = ui_line("First paragraph")
  before = ue.buf.lines[para]
  ui_caret!(para, 3)
  @test !K.caretless(ue.buf)
  cb = find_ui(:Checkbox)
  @test cb !== nothing && rect(cb) !== nothing
  was = cb.checked
  u.click(middle(rect(cb)))
  @test cb.checked != was
  @test ui_picked(cb)
  u.typed("abc")
  @test ue.buf.lines[para] == before
end

@testset "clicking a RadioGroup or Slider selects its block" begin
  para = ui_line("First paragraph")
  before = ue.buf.lines[para]
  rg = find_ui(:RadioGroup)
  @test rg !== nothing && rect(rg) !== nothing
  ui_caret!(para, 2)
  r = rect(rg)
  u.click((K.num(r.left + r.width * 0.8), K.num(r.top + r.height / 2)))
  @test ui_picked(rg)
  u.typed("abc")
  @test ue.buf.lines[para] == before

  sl = find_ui(:Slider)
  @test sl !== nothing && rect(sl) !== nothing
  ui_caret!(para, 2)
  u.click(middle(rect(sl)))
  @test ui_picked(sl)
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

@testset "restyle after a click on a part doesn't scroll back to the old caret" begin
  far = ui_line("Extra paragraph 35.")
  ui_caret!(far, 0)
  ue.scroll.offset = 0px; u.frames(3)
  d = find_ui(:Dropdown)
  u.click(middle(rect(d)))
  @test ui_picked(d) && ue.scroll.offset == 0px
  K.restyle!(ue); u.frames(3)
  @test ue.scroll.offset == 0px && ui_picked(d)
  u.key(Keys.escape)
end

# A model takes a drag for itself, to turn it, and takes the keyboard too. Its
# block is selected all the same, and shows the shadow round it.
cp(joinpath(K.pages_dir[], "knot.stl"), joinpath(dir, "knot.stl"); force=true)
const model_page = joinpath(dir, "model.md")
write(model_page, """
# A model

```view
knot.stl
```

$(join(("Paragraph $i below." for i in 1:60), "\n\n"))
""")

const me = K.build_editor(model_page)
me.right = false
const mw = Window(me, size=(1000px, 900px))
const m = drive(mw)
m.frames()
K.focus(me)

@testset "a drag of a model selects its block, which shows as selected while the model has the keyboard" begin
  far = findfirst(==("Paragraph 50 below."), me.buf.lines)
  me.buf.caret = me.buf.anchor = (far, 3); K.touch!(me); m.frames()
  me.scroll.offset = 0px; m.frames(3)
  i = findfirst(==("```view"), me.buf.lines)
  it = K.item(me, i)
  @test it.content isa K.Live && K.shown_pick(me) === nothing
  y = K.num(me.origin[2] + it.top + it.tall / 2)
  x = K.num(me.origin[1] + 200px)
  m.press((x, y)); m.at((x + 60, y + 20)); m.at((x + 120, y + 30)); m.release()
  m.frames(3)
  @test K.picked(me.buf) == (i, i + 2) && me.scroll.offset == 0px
  # The model has the keyboard, and its block still has the shadow round it
  @test mw.focus !== me && K.holds(it.content.node, mw.focus)
  @test K.shown_pick(me) !== nothing && K.shown_pick(me).first == i
  # The model has no caret, so its block being selected stands for one. Esc takes it away, as it takes the caret away,
  # and gives the keyboard back to the page
  m.key(Keys.escape)
  m.frames()
  @test mw.focus === me && me.buf.reading && K.shown_pick(me) === nothing
  # A click on the text puts the caret there, and nothing shows as selected
  para = findfirst(==("Paragraph 2 below."), me.buf.lines)
  p = K.item(me, para)
  m.click((K.num(me.origin[1]) + 40, K.num(me.origin[2] + p.top + p.tall / 2)))
  @test me.buf.caret[1] == para && K.shown_pick(me) === nothing
end

# ⌫ takes away the block that's selected, as it takes away a part that ↓ put the
# caret on. A part that takes a press but not the keyboard, like a button of a
# map or a rendered picture, leaves the page with the keyboard: while you typed
# to the agent, the agent's box kept it, and ⌫ went there. A part that took the
# keyboard and doesn't use ⌫, like a model after a drag, lets the block go too.

@testset "a press on a part of a block gives the page the keyboard, so ⌫ takes the block away" begin
  K.agent_mode!(e); frames(4)
  slot = rect(K.pane_slot(K.agent_pane(e)))
  click((slot.left + 40px, slot.top + slot.height / 2))
  @test K.typing_to_agent(e)
  e.scroll.offset = 0px; frames(3)
  button(:in)
  @test map_picked() && w.focus === e
  key(Keys.backspace)
  @test line(WATTLE) === nothing && w.focus === e
  # ⌘Z brings the block back
  key(Keys.z, Keys.cmd)
  @test line(WATTLE) !== nothing
end

@testset "⌫ takes away a model's block while the model has the keyboard" begin
  me.scroll.offset = 0px; m.frames(3)
  i = findfirst(==("```view"), me.buf.lines)
  it = K.item(me, i)
  y = K.num(me.origin[2] + it.top + it.tall / 2)
  x = K.num(me.origin[1] + 200px)
  m.press((x, y)); m.at((x + 60, y + 20)); m.release()
  m.frames(3)
  @test K.picked(me.buf) !== nothing && K.picked(me.buf)[1] == i && K.holds(it.content.node, mw.focus)
  m.key(Keys.backspace)
  @test !any(l -> occursin("knot.stl", l), me.buf.lines) && mw.focus === me
  m.key(Keys.z, Keys.cmd)
  @test findfirst(==("```view"), me.buf.lines) == i
end
