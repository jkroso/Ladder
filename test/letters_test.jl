# Tests for letters that aren't one character, or one after the other: emoji,
# accents, Arabic, and pairs like AV. The caret goes over each as one letter,
# and every label that Ladder draws itself shows them. Run them with
# `julia -O0 --project=. test/letters_test.jl`. With LADDER_SHOTS set to a
# folder, they save a picture of the page and one of the labels.

@use Test: @test, @testset
@use "../main" => K
@use "../cad/ink" => Ink
@use "../image/doc" => Docs
@use "../image/render" => Pictures
@use "../pages/car" => Cars
@use "../pdf/render" => PDFs
@use "../trace/flame_view" => Flames
@use "../trace/logs_view" => Logs
@use "../video/compose" => Compose
@use "../video/cut" => Cuts
@use "../video/plane" => Planes
@use "github.com/jkroso/MiniFB.jl" Window Keys
@use "github.com/jkroso/MiniFB.jl/skia" measure_width drawing
@use "github.com/jkroso/UI.jl" px skia_font save_png
@use Colors: @colorant_str
@use Skia
@use "./drive" drive

const family = "👨‍👩‍👧"
const dir = mktempdir()
K.SETTINGS_FILE[] = joinpath(dir, "settings")
const page = joinpath(dir, "letters.md")
write(page, """
# Letters

a$(family)b

AVATAR AVATAR

e\u0301a

سلام عليكم

The flag 🇦🇺 of ❤️ and 1️⃣ thing
""")

const e = K.build_editor(page)
const w = Window(e, size=(900px, 600px))
const (; frames, click, key, typed, shot) = drive(w)
line(start) = findfirst(startswith(start), e.buf.lines)
caret!(p) = (e.buf.caret = e.buf.anchor = p; K.touch!(e); frames())
flow(i) = K.item(e, i).content::K.Flow
"Where `x` px along line `i` is in the window"
along(i, x) = (it = K.item(e, i); f = it.content; (K.num(e.origin[1]) + x, K.num(e.origin[2] + it.top + K.line_top(f, 1) + f.lines[1].high / 2)))
"Where the caret is along line `i` when it's after `col` characters"
at(i, col) = K.num(K.spot(flow(i), col)[2])
frames()
K.focus(e)
frames()
shot("letters")

const words = K.Face(K.SERIF, "", 16px, K.colours.ink, false)

@testset "the characters of one letter are in one font" begin
  fonts(s) = [(part, f.family) for (part, f) in K.runs(s, words)]
  @test fonts("a$(family)b") == [("a", K.SERIF), (family, "Apple Color Emoji"), ("b", K.SERIF)]
  # macOS draws these two as emoji when it has all of their characters
  @test fonts("❤️ and 1️⃣") == [("❤️ and 1️⃣", K.SERIF)]
  @test fonts("e\u0301") == [("e\u0301", K.SERIF)]
  @test K.measure(words, "1️⃣") > 1.2K.measure(words, "1")
  @test K.num(K.measure(words, family)) ≈ K.num(K.measure(words, "😀")) atol=1
end

@testset "the caret is between the letters" begin
  i = line("AVATAR")
  # A and V are closer together in a word than they are alone, so the caret isn't as far along as A is wide
  @test at(i, 1) < at(i, 0) + K.num(K.measure(flow(i).lines[1].segs[1].face, "A")) - 0.3
  @test issorted([at(i, n) for n in 0:13]) && at(i, 13) ≈ at(i, 0) + K.num(flow(i).lines[1].segs[1].w)
  # Arabic starts at the right
  i = line("سلام")
  @test at(i, 0) > at(i, 2) > at(i, 4)
  # The places after each run of a line go on from the run before
  mixed = "The flag 🇦🇺 of"
  places = K.letter_places(words, mixed)
  @test length(places) == length(mixed) + 1 && issorted(places)
  @test last(places) ≈ K.num(K.measure(words, mixed)) atol=0.01
end

@testset "a click puts the caret at the nearest place" begin
  i = line("AVATAR")
  for n in 0:13
    click(along(i, at(i, n) + 0.2))
    @test e.buf.caret == (i, n)
  end
  # A click after an emoji goes after all of its characters
  i = line("a")
  click(along(i, at(i, 6) + 0.2))
  @test e.buf.caret == (i, 6)
  click(along(i, at(i, 1) + 0.2))
  @test e.buf.caret == (i, 1)
  i = line("سلام")
  click(along(i, at(i, 2)))
  @test e.buf.caret == (i, 2)
end

@testset "the arrow keys, ⌫ and ⌦ go over a whole letter" begin
  i = line("a")
  caret!((i, 1))
  key(Keys.right); @test e.buf.caret == (i, 6)
  key(Keys.right); @test e.buf.caret == (i, 7)
  key(Keys.left); key(Keys.left); @test e.buf.caret == (i, 1)
  key(Keys.delete); @test e.buf.lines[i] == "ab"
  typed(family); @test e.buf.lines[i] == "a$(family)b"
  key(Keys.backspace); @test e.buf.lines[i] == "ab" && e.buf.caret == (i, 1)
  i = line("e\u0301")
  caret!((i, 0))
  key(Keys.right); @test e.buf.caret == (i, 2)
  key(Keys.backspace); @test e.buf.lines[i] == "a"
end

@testset "a selection covers Arabic, which goes from right to left" begin
  i = line("سلام")
  f = flow(i)
  wide = K.num(f.lines[1].segs[1].w)
  (left, _, right, _), = K.marks(f, 0px, 0px, (0, 4, false))
  @test 0 < right - left < wide
  (left, _, right, _), = K.marks(f, 0px, 0px, (0, 10, false))
  @test right - left ≈ wide atol=0.1
  @test !isempty(K.stretches(f, 0, 4))
end

# --- the labels that are drawn straight onto a canvas --------------------------------

const clip = Cuts.Clip(kind=:text, font_size=20.0, font="Helvetica")
const cut = Cuts.Cut(width=300, height=60)
const plane = Planes.Spot(0.0, 0.0, 300.0, 60.0, (-1.0, 1.0), (-1.0, 1.0))
"Draw `s` as each part of Ladder does that has a way of its own"
const labels = [
  "write_ink" => (ctx, s) -> K.write_ink(ctx, s, 20, 40, words),
  "a takeoff's tag" => (ctx, s) -> K.tag(ctx, (20, 50), s),
  "a pill" => (ctx, s) -> K.draw_pill_badge(ctx, s, 10, 50, (0.0, 0.0, 300.0, 60.0)),
  "a sketch" => (ctx, s) -> K.draw_shape(ctx, K.Sketches.Shape(:text, :black, [(20.0, 40.0)], s, 2.0, 0.0, 20.0), 0, 0, 1.0),
  "a log's chart" => (ctx, s) -> Logs.draw_hist_text(ctx, skia_font("Helvetica", 16px, ""), s, 20.0, 40.0, colorant"black"),
  "a flame graph" => (ctx, s) -> Flames.draw_skia_text(ctx, skia_font("Helvetica", 16px, ""), s, 20.0, 40.0, colorant"black"),
  "a drawing" => (ctx, s) -> Ink.words(ctx, s, 20, 30, 16, colorant"black"),
  "the car's page" => (ctx, s) -> Cars.say(Cars.Paper(ctx, 0.0, 0.0, 1.0), s, 20, 40, colorant"black", "Helvetica"),
  "a PDF's field" => (ctx, s) -> PDFs._draw_text_in_rect(ctx, s, 10.0, 10.0, 280.0, 40.0, PDFs._resolve_font("Helvetica", 16), 0xff000000),
  "a picture's layer" => (ctx, s) -> Pictures._draw_text_layer!(ctx, Docs.Layer(id="t", kind=:text, text=s, pos=(20.0, 10.0), font_size=20.0, color="#000000")),
  "a video's words" => (ctx, s) -> Compose._draw_styled_text!(ctx, s, clip, cut; pos=(:center, :center), bg=""),
  "a plane's label" => (ctx, s) -> Planes.words(ctx, plane, Planes.Label((0, 0), text=s, font="Helvetica", size=20, colour=:brown)),
  "a plane's label with no font" => (ctx, s) -> Planes.put(ctx, plane, Planes.Label((0, 0), text=s, size=20, colour=:brown)),
]
"The pixels of a grey picture with what `draw` draws on it"
picture(draw) = copy(drawing((300, 60); scale=(1.0, 1.0)) do ctx, _
  Skia.sk_canvas_clear(ctx, 0xffc0c0c0)
  draw(ctx)
end)

@testset "$name shows every script" for (name, draw) in labels
  shape(s) = picture(ctx -> draw(ctx, s))
  @test shape("Hi") != picture(identity)
  # Skia alone draws the same empty box for any letter that the font hasn't got
  @test shape("日日") != shape("本本")
  @test shape("😀") != shape("🎉")
  # The letters of a word of Arabic join, so it isn't its letters one by one
  @test shape("سلام") != shape("س ل ا م")
end

haskey(ENV, "LADDER_SHOTS") &&
  save_png(joinpath(ENV["LADDER_SHOTS"], "labels.png"), (620, 60cld(length(labels), 2))) do ctx, _
    Skia.sk_canvas_clear(ctx, 0xffc0c0c0)
    for (n, (_, draw)) in enumerate(labels)
      Skia.sk_canvas_save(ctx)
      Skia.sk_canvas_translate(ctx, Float32(310 * ((n - 1) % 2)), Float32(60 * ((n - 1) ÷ 2)))
      draw(ctx, "AVATAR 日本 سلام $family 🇦🇺 ❤️")
      Skia.sk_canvas_restore(ctx)
    end
  end
