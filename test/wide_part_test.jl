# Tests for a picture, a sketch or another part of the page that can fill the
# window, when it's wider than the page's text. The word `wide` on the line
# that opens a block, or a line `%%wide%%` just above a picture, lets it take
# the room at each side of the text, as a table can: see `widen_part` in
# page/page_layout.jl and page/wide_table.jl. A button under the one that makes
# the part fill the window puts either in or takes it out.
# Run them with `julia -O0 --project=. test/wide_part_test.jl`. They use a
# window that isn't on the screen. Set `LADDER_SHOTS` to a folder, and they
# save pictures of it there.

@use Test: @test, @testset
@use "../main" => K
@use "github.com/jkroso/MiniFB.jl" Window Keys KeyPress KeyRelease MouseMove onkey onmouse
@use "github.com/jkroso/UI.jl"...
@use GeometryBasics: Vec2
@use "./drive" drive middle

const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
# A picture far wider than the page's text, and one narrower than it
const roof = joinpath(K.pages_dir[], "photos", "3 roof.png")
run(pipeline(`sips -z 500 1500 $roof --out $(joinpath(dir, "wide.png"))`, stdout=devnull, stderr=devnull))
run(pipeline(`sips -z 200 300 $roof --out $(joinpath(dir, "small.png"))`, stdout=devnull, stderr=devnull))

const PAGE = """
# Parts

Text above the wide picture.

![a roof](wide.png)

Text between the pictures.

![a small roof](small.png)

Text above the sketch.

```sketch
```

Text below the sketch.
"""

"A window that isn't on the screen, on a page with `text` in it"
window(text; size=(1800px, 1600px), name="page.md") = begin
  path = joinpath(dir, name)
  write(path, text)
  e = K.build_editor(path)
  e.right = false   # the outline at the right of the page is not part of these tests: see test/outline_test.jl
  w = Window(e, size=size)
  frame(w); frame(w)
  K.focus(e)
  e, w
end
const (; frames, at, click, shot) = drive()

"The line of `e` that starts with `text`"
line(e, text) = findfirst(startswith(text), e.buf.lines)

"How wide the part of the item `it` is drawn"
across(e, it) = e.width - 2it.content.left

"The part of the page that shows the item that starts on line `i`, which fills the window from its button"
fillable(e, i) = K.fills(e)[objectid(K.item(e, i).content.node)]

"True when `node` is `of`, or inside it"
within(node, of) = begin
  while node isa SemanticUI
    node === of && return true
    node = getfield(node, :parent)
  end
  false
end

@testset "a picture is as wide as the page's text, though the window has room" begin
  e, w = window(PAGE; name="plain.md")
  @test e.width < K.text_room(e)
  it = K.item(e, line(e, "![a roof]"))
  @test it.content isa K.Live && it.content.left == 0px
  @test it.content.node.w == e.width
end

@testset "with %%wide%% above it, a picture takes the room beside the text, as far as its own width" begin
  e, w = window(replace(PAGE, "![a roof]" => "%%wide%%\n![a roof]"); name="wide.md")
  shot(w, "wide picture")
  i = line(e, "![a roof]")
  it = K.item(e, i)
  room = K.table_room(e)
  # The picture is wider than the text, as wide as its own size or the room, and in the middle of the text
  @test it.content.left < 0px
  @test isapprox(K.num(across(e, it)), K.num(min(room, px(1500))), atol=0.5)
  @test isapprox(K.num(it.content.node.w), K.num(across(e, it)), atol=0.5)
  r = rect(fillable(e, i))
  @test isapprox(K.num(r.left), K.num(e.origin[1] + it.content.left), atol=0.5)
  @test isapprox(K.num(r.width), K.num(across(e, it)), atol=0.5)
  # Its height goes with its width
  @test isapprox(K.num(it.tall - 2K.LIVE_GAP), K.num(across(e, it)) / 3, atol=1)
  # The line %%wide%% takes no room: the picture's top is where it is without it
  plain, _ = window(PAGE; name="plain.md")
  @test it.top == K.item(plain, line(plain, "![a roof]")).top
  # The text is where it was, and as wide
  @test e.width == plain.width && e.origin[1] == plain.origin[1]
end

@testset "a picture narrower than the text stays as it is, with %%wide%% or without" begin
  e, w = window(replace(PAGE, "![a small roof]" => "%%wide%%\n![a small roof]"); name="small.md")
  it = K.item(e, line(e, "![a small roof]"))
  @test it.content.left == 0px && it.content.node.w == 300px
end

@testset "a wide sketch takes all the room beside the text" begin
  e, w = window(replace(PAGE, "```sketch" => "```sketch wide"); name="sketch.md")
  shot(w, "wide sketch")
  i = line(e, "```sketch")
  it = K.item(e, i)
  @test isapprox(K.num(across(e, it)), K.num(K.table_room(e)), atol=0.5)
  r = rect(fillable(e, i))
  @test isapprox(K.num(r.left), K.num(e.origin[1] + it.content.left), atol=0.5)
  @test isapprox(K.num(r.width), K.num(across(e, it)), atol=0.5)
  # The part of the sketch beside the text takes the mouse, as the rest of it does
  v = it.content.node
  y = K.num(e.origin[2] + it.top) + K.num(it.tall) / 2
  for x in (K.num(r.left) + 30, K.num(r.left + r.width) - 30)
    @test within(hittest(w, Vec2{px}(px(x), px(y))), v)
  end
  # Beside the text at the height of a paragraph, the mouse is over the page as before, not over its text
  above = line(e, "Text above the sketch")
  y = K.num(e.origin[2] + K.item(e, above).top) + 8
  at(w, (K.num(r.left) + 30, y))
  doc = K.node!(K.Document, e, :document)
  @test hittest(w) === doc && cursor(doc) === nothing
  @test !K.on_text(e, w.mouse)
  # On the text itself, it's the text's
  at(w, (K.num(e.origin[1]) + 20, y))
  @test cursor(doc) == :ibeam
end

@testset "a drag beside the text, next to a wide sketch, selects blocks" begin
  e, w = window(replace(PAGE, "```sketch" => "%%wide%%\n```sketch"); name="band.md")
  @test e.spill > 0px
  i = line(e, "Text above the sketch")
  it = K.item(e, i)
  y = K.num(e.origin[2] + it.top) + K.num(it.tall) / 2
  x = K.num(e.origin[1]) - 30
  move(x, y) = (w.mouse = typeof(w.mouse)(px(x), px(y)); onmouse(w, MouseMove(Vec2{px}(px(x), px(y)), w)))
  move(x, y); frames(w, 1)
  @test hittest(w) === K.node!(K.Document, e, :document)
  w.keys |= Keys.mouse_left; onkey(w, KeyPress{Keys.mouse_left}(0, w)); frames(w, 1)
  move(x + 20, y + 2); frames(w, 1)
  move(K.num(e.origin[1]) + 60, y); frames(w, 2)
  w.keys ⊻= Keys.mouse_left; onkey(w, KeyRelease{Keys.mouse_left}(0, w)); frames(w, 3)
  @test K.block_selection(e.buf) == (i, i)
end

"The buttons beside the part under the mouse: the one that fills the window, and the one that makes it wider"
buttons(e, i) = (f = fillable(e, i); (f.button, f.wide))

@testset "a button under the fill button lets a picture be wider, and makes it as wide as the text again" begin
  e, w = window(PAGE; name="button.md")
  i = line(e, "![a roof]")
  below = line(e, "Text between the pictures")
  e.buf.caret = e.buf.anchor = (below, 4)
  at(w, middle(rect(fillable(e, i))))
  fill, wide = buttons(e, i)
  @test wide isa K.WideButton && wide.first == i
  # It's under the button that fills the window
  f, b = rect(fill), rect(wide)
  @test f !== nothing && b !== nothing
  @test isapprox(K.num(b.left), K.num(f.left), atol=0.5) && b.top > f.top
  @test K.wide_tip(wide) == "Let the picture expand"
  shot(w, "picture button")
  click(w, wide)
  @test e.buf.lines[i] == "%%wide%%" && startswith(e.buf.lines[i+1], "![a roof]")
  it = K.item(e, i + 1)
  @test it.content.left < 0px && across(e, it) > e.width + 100px
  # The click selected the picture, and the caret stays on it, not on the line %%wide%%
  @test e.buf.caret == e.buf.anchor == (i + 1, 0) && K.picked(e.buf) == (i + 1, i + 1)
  # The buttons go beside the wider picture, with no move of the mouse
  frames(w)
  fill, wide = buttons(e, i + 1)
  r = rect(fillable(e, i + 1))
  @test isapprox(K.num(rect(fill).left), K.num(r.left + r.width + K.FILL_OUT), atol=0.5)
  @test K.wide_tip(wide) == "Force the picture to fit the page"
  shot(w, "picture button on")
  # ⌘Z takes the line out again
  K.undo!(e.buf); frames(w)
  @test startswith(e.buf.lines[i], "![a roof]") && K.item(e, i).content.left == 0px
  K.redo!(e.buf); frames(w)
  @test e.buf.lines[i] == "%%wide%%"
  # A second click takes the line out, and the picture is as wide as the text again
  at(w, middle(rect(fillable(e, i + 1))))
  click(w, buttons(e, i + 1)[2])
  @test !any(==("%%wide%%"), e.buf.lines)
  it = K.item(e, i)
  @test it.content.left == 0px && it.content.node.w == e.width
end

@testset "a picture narrower than the text has no such button" begin
  e, w = window(PAGE; name="small_button.md")
  i = line(e, "![a small roof]")
  at(w, middle(rect(fillable(e, i))))
  fill, wide = buttons(e, i)
  @test rect(fill) !== nothing
  @test wide === nothing || rect(wide) === nothing
end

@testset "a sketch has the button, and calls itself a sketch" begin
  e, w = window(PAGE; name="sketch_button.md")
  i = line(e, "```sketch")
  at(w, middle(rect(fillable(e, i))))
  _, wide = buttons(e, i)
  @test wide isa K.WideButton && rect(wide) !== nothing
  @test K.wide_tip(wide) == "Let the sketch expand"
  click(w, wide)
  @test e.buf.lines[i] == "```sketch wide"
  @test isapprox(K.num(across(e, K.item(e, i))), K.num(K.table_room(e)), atol=0.5)
end

@testset "a page that's as wide as the window has no room, so no button" begin
  e, w = window(PAGE; size=(800px, 1600px), name="narrow.md")
  @test K.table_room(e) <= e.width + 0.5px
  i = line(e, "![a roof]")
  at(w, middle(rect(fillable(e, i))))
  _, wide = buttons(e, i)
  @test wide === nothing || rect(wide) === nothing
end

@testset "a model whose line aspect: sets its shape keeps it when it's wider than the text" begin
  cp(joinpath(K.pages_dir[], "knot.stl"), joinpath(dir, "knot.stl"); force=true)
  e, w = window("""
    # A model

    ```view wide
    knot.stl
    aspect: 2:1
    ```

    The end.
    """; name="model.md")
  frames(w)
  shot(w, "wide model")
  i = line(e, "```view")
  it = K.item(e, i)
  a = across(e, it)
  @test isapprox(K.num(a), K.num(K.table_room(e)), atol=0.5)
  r = rect(fillable(e, i))
  @test isapprox(K.num(r.width), K.num(a), atol=0.5)
  # It's as tall as half its width, and the page gave it that much room
  @test isapprox(K.num(r.height), K.num(a) / 2, atol=2)
  @test isapprox(K.num(it.tall - 2K.LIVE_GAP), K.num(r.height), atol=2)
  # Its button calls it a model
  at(w, middle(rect(fillable(e, i))))
  wide = fillable(e, i).wide
  @test wide isa K.WideButton && K.wide_tip(wide) == "Force the model to fit the page"
end

@testset "a page of the web in a wide view keeps its width while the mouse moves over it" begin
  write(joinpath(dir, "look.html"), "<body style=\"margin:0\"><div style=\"height:300px\">A page</div></body>")
  e, w = window("""
    # A page of the web

    ```view wide
    look.html
    aspect: 2:1
    ```

    The end.
    """; name="web.md")
  frames(w, 6)
  it = K.item(e, line(e, "```view"))
  wide = K.num(K.table_room(e)) - 2
  b = it.content.node.browser
  r = rect(b)
  @test isapprox(K.num(b.wide), wide, atol=0.5)
  # The block's geometry is used again in these frames, and the view in it is still described
  seen = map(1:8) do i
    at(w, (K.num(r.left) + 40i, K.num(r.top) + 20i))
    (K.num(b.wide), K.num(b.high))
  end
  @test all(s -> isapprox(s[1], wide, atol=0.5) && isapprox(s[2], wide / 2, atol=1), seen)
  # The text round the block has its own width again
  @test K.num(e.width) < wide - 100
end
